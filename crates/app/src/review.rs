use crate::{
    analytics,
    error::AppError,
    server::{AnalysisQuery, AppState, load_analysis},
    storage,
};
use axum::{
    Json, Router,
    extract::{Path, State},
    http::StatusCode,
    routing::{get, post},
};
use chrono::{DateTime, Datelike, Duration, NaiveDate, Utc, Weekday};
use futures_util::{StreamExt, stream};
use rust_decimal::Decimal;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{
    collections::{BTreeMap, BTreeSet},
    str::FromStr,
};

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct Rule {
    pub metric: String,
    pub min: Option<String>,
    pub max: Option<String>,
}

fn number(value: &str) -> Result<Decimal, AppError> {
    let d = Decimal::from_str(value)
        .map_err(|_| AppError::bad("invalid_number", "请输入有效十进制数值"))?;
    if d.abs() > Decimal::from(1_000_000_000u64) || d.scale() > 8 {
        return Err(AppError::bad("invalid_number", "数值超出范围或超过8位小数"));
    }
    Ok(d)
}
fn decimal_text(d: Decimal) -> String {
    d.round_dp(8).normalize().to_string()
}

pub fn validate_rules(rules: &[Rule]) -> Result<(), AppError> {
    if rules.is_empty() || rules.len() > 6 {
        return Err(AppError::bad("invalid_rules", "需要1至6条条件"));
    }
    let mut seen = BTreeSet::new();
    for r in rules {
        if !matches!(
            r.metric.as_str(),
            "close"
                | "price_ma20"
                | "price_ma60"
                | "rsi14"
                | "macd_hist"
                | "roc20"
                | "volume_ratio20"
                | "atr14"
        ) || !seen.insert(r.metric.clone())
        {
            return Err(AppError::bad("invalid_metric", "指标不受支持或重复"));
        }
        let min = r.min.as_deref().map(number).transpose()?;
        let max = r.max.as_deref().map(number).transpose()?;
        if min.is_none() && max.is_none() || min.zip(max).is_some_and(|(a, b)| a > b) {
            return Err(AppError::bad(
                "invalid_range",
                "至少设置一侧界限，且下限不得大于上限",
            ));
        }
    }
    Ok(())
}

fn check(rule: &Rule, value: Option<&str>, reason: Option<&str>, basis: Value) -> Value {
    let parsed = value.and_then(|v| Decimal::from_str(v).ok());
    let state = match parsed {
        None => "missing",
        Some(v)
            if rule
                .min
                .as_deref()
                .is_some_and(|n| v < Decimal::from_str(n).unwrap())
                || rule
                    .max
                    .as_deref()
                    .is_some_and(|n| v > Decimal::from_str(n).unwrap()) =>
        {
            "unmet"
        }
        _ => "met",
    };
    json!({"metric":rule.metric,"min":rule.min,"max":rule.max,"value":parsed.map(decimal_text),
        "state":state,"reason":if state=="missing"{Some(reason.unwrap_or("指标未取得或尚未预热"))}else{None},"basis":basis})
}

pub fn screen(snapshot: &Value, rules: &[Rule]) -> Result<Value, AppError> {
    validate_rules(rules)?;
    let checks:Vec<_>=rules.iter().map(|rule|{
        let metric=snapshot["metrics"].as_array().and_then(|rows|rows.iter().find(|m|m["id"]==rule.metric));
        let (value,reason)=if snapshot["quality"]!="available" {
            (None,Some("快照缺失或陈旧"))
        }else if rule.metric=="close" {
            (snapshot["series"].as_array().and_then(|s|s.last()).and_then(|r|r["close"].as_str()),None)
        }else if metric.is_some_and(|m|m["status"]=="available") {
            (metric.and_then(|m|m["value"].as_str()),None)
        }else {
            (None,Some("指标缺失、预热不足或已陈旧"))
        };
        check(rule,value,reason,json!({"snapshot_id":snapshot["snapshot_id"],"as_of":snapshot["as_of"],
            "evidence_ids":metric.map(|m|m["evidence_ids"].clone()).unwrap_or(json!([])),"adjustment":snapshot["adjustment"]}))
    }).collect();
    let state = if checks.iter().any(|c| c["state"] == "unmet") {
        "unmet"
    } else if checks.iter().any(|c| c["state"] == "missing") {
        "missing"
    } else {
        "met"
    };
    Ok(
        json!({"symbol":snapshot["symbol"],"name":snapshot["name"],"state":state,"checks":checks,
        "snapshot_id":snapshot["snapshot_id"],"as_of":snapshot["as_of"],"adjustment":snapshot["adjustment"]}),
    )
}

#[derive(Clone, Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct ConditionInput {
    pub id: String,
    pub snapshot_id: String,
    pub target_date: NaiveDate,
    pub rule: Rule,
    pub reason: String,
}
#[derive(Clone, Deserialize, Serialize)]
#[serde(rename_all = "snake_case")]
enum ConditionStatus {
    Pending,
    Met,
    Unmet,
    Canceled,
}
#[derive(Clone, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct ConditionRecord {
    pub input: ConditionInput,
    pub symbol: String,
    pub name: String,
    pub created_at: DateTime<Utc>,
    status: ConditionStatus,
    outcome: Option<Value>,
}
fn deadline(date: NaiveDate, h: u32, m: u32) -> DateTime<Utc> {
    date.and_hms_opt(h, m, 0).unwrap().and_utc() - Duration::hours(8)
}

pub fn evaluate(
    record: &ConditionRecord,
    snapshot: Option<&Value>,
    now: DateTime<Utc>,
) -> Result<Value, AppError> {
    validate_rules(std::slice::from_ref(&record.input.rule))?;
    let base = json!({"checked_at":now.to_rfc3339(),"target_date":record.input.target_date});
    let result = if record.created_at >= deadline(record.input.target_date, 9, 15) {
        json!({"state":"late","reason":"该记录登记时间不早于09:15，不参与统计"})
    } else if now < deadline(record.input.target_date, 15, 10) {
        json!({"state":"not_due","reason":"目标日15:10后才核验收盘数据"})
    } else if let Some(s) = snapshot {
        let captured = s["generated_at"]
            .as_str()
            .and_then(|t| DateTime::parse_from_rfc3339(t).ok())
            .map(|t| t.with_timezone(&Utc));
        if s["symbol"] != record.symbol || s["adjustment"] != "raw" {
            json!({"state":"missing","reason":"核验标的或复权口径不匹配"})
        } else if !captured
            .is_some_and(|t| t >= deadline(record.input.target_date, 15, 10) && t <= now)
        {
            json!({"state":"missing","reason":"需要目标日收盘核验时间之后采集的快照，且不得使用未来采集数据"})
        } else {
            let bar = s["series"].as_array().and_then(|rows| {
                rows.iter().find(|r| {
                    r["time"]
                        .as_str()
                        .and_then(|t| DateTime::parse_from_rfc3339(t).ok())
                        .is_some_and(|t| {
                            (t.with_timezone(&Utc) + Duration::hours(8)).date_naive()
                                == record.input.target_date
                        })
                })
            });
            let value = bar.and_then(|r| r[&record.input.rule.metric].as_str());
            check(
                &record.input.rule,
                value,
                Some("目标日没有有效Bar或指标未预热；日期未通过交易日历核验"),
                json!({"snapshot_id":s["snapshot_id"],"event_time":bar.map(|r|r["time"].clone()),"adjustment":"raw"}),
            )
        }
    } else {
        json!({"state":"missing","reason":"数据请求失败，保留待核验"})
    };
    let mut result = result;
    result["checked_at"] = base["checked_at"].clone();
    result["target_date"] = base["target_date"].clone();
    Ok(result)
}

#[derive(Clone, Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
struct JournalInput {
    id: String,
    symbol: String,
    date: NaiveDate,
    return_pct: Option<String>,
    setup: String,
    followed_plan: bool,
    note: String,
    snapshot_id: Option<String>,
}
#[derive(Clone, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct JournalRecord {
    input: JournalInput,
    created_at: DateTime<Utc>,
    archived: bool,
}
#[derive(Default, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Store {
    schema_version: u8,
    #[serde(default)]
    privacy_hidden: bool,
    conditions: Vec<ConditionRecord>,
    journal: Vec<JournalRecord>,
}
fn load(state: &AppState) -> Result<Store, AppError> {
    let path = state.config.data_dir.join("review.json");
    if !path.exists() {
        return Ok(Store {
            schema_version: 1,
            ..Default::default()
        });
    }
    let store: Store = serde_json::from_value(storage::read_json(&path)?).map_err(|_| {
        AppError::unavailable("review_store_invalid", "复盘文件结构无效，未覆盖原记录")
    })?;
    if store.schema_version != 1 {
        return Err(AppError::unavailable(
            "review_store_version",
            "不支持的复盘存储版本",
        ));
    }
    Ok(store)
}
fn save(state: &AppState, store: &Store) -> Result<(), AppError> {
    storage::write_json(
        &state.config.data_dir.join("review.json"),
        &serde_json::to_value(store)
            .map_err(|_| AppError::unavailable("serialization_failed", "无法保存复盘"))?,
    )
}
fn get_snapshot(state: &AppState, id: &str) -> Result<Value, AppError> {
    if !storage::valid_id(id) {
        return Err(AppError::bad("invalid_snapshot", "无效快照ID"));
    }
    storage::read_json(
        &state
            .config
            .data_dir
            .join("snapshots")
            .join(format!("{id}.json")),
    )
}
fn conflict(code: &str, message: &str) -> AppError {
    AppError::new(StatusCode::CONFLICT, code, message)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct CandidateRequest {
    symbols: Vec<String>,
    rules: Vec<Rule>,
}
async fn candidates(
    State(state): State<AppState>,
    Json(request): Json<CandidateRequest>,
) -> Result<Json<Value>, AppError> {
    validate_rules(&request.rules)?;
    let symbols: BTreeSet<_> = request.symbols.iter().cloned().collect();
    // shortcut: 单轮限10只；扩大范围时增加分页核验。
    if symbols.is_empty()
        || symbols.len() > 10
        || symbols.len() != request.symbols.len()
        || symbols.iter().any(|s| !analytics::valid_symbol(s))
    {
        return Err(AppError::bad(
            "invalid_symbols",
            "候选范围须为1至10只不重复的有效标的",
        ));
    }
    let _permit = state.batch_limit.clone().try_acquire_owned().map_err(|_| {
        AppError::new(
            StatusCode::TOO_MANY_REQUESTS,
            "batch_busy",
            "已有批量核验，请等待完成",
        )
    })?;
    let snapshots = batch_snapshots(&state, symbols.iter().cloned().collect()).await;
    let rows:Vec<_>=symbols.iter().map(|symbol|{
        match snapshots.get(symbol) {
            Some(Ok(snapshot))=>screen(snapshot,&request.rules).unwrap(),
            result=>json!({"symbol":symbol,"name":symbol,"state":"missing","checks":request.rules.iter().map(|r|check(r,None,Some("行情未取得"),json!({}))).collect::<Vec<_>>(),
                "reason":result.map(|r|r.as_ref().err().map(String::as_str).unwrap_or("unknown")).unwrap_or("batch_deadline"),"snapshot_id":Value::Null})
        }
    }).collect();
    Ok(Json(
        json!({"items":rows,"scope":"explicit_symbols","as_of":Utc::now().to_rfc3339(),"note":"逐项条件核对，按代码排序；不代表全市场，不是收益排名"}),
    ))
}

async fn batch_snapshots(
    state: &AppState,
    symbols: Vec<String>,
) -> BTreeMap<String, Result<Value, String>> {
    let mut futures = stream::iter(symbols)
        .map(|symbol| async move {
            let value = load_analysis(
                state,
                AnalysisQuery {
                    symbol: symbol.clone(),
                    adjustment: "raw".into(),
                    refresh: false,
                },
            )
            .await
            .map_err(|e| e.code);
            (symbol, value)
        })
        .buffer_unordered(3);
    let until = tokio::time::Instant::now() + std::time::Duration::from_secs(70);
    let mut results = BTreeMap::new();
    while let Ok(Some((symbol, value))) = tokio::time::timeout_at(until, futures.next()).await {
        results.insert(symbol, value);
    }
    results
}

async fn conditions(State(state): State<AppState>) -> Result<Json<Value>, AppError> {
    let store = load(&state)?;
    let resolved: Vec<_> = store
        .conditions
        .iter()
        .filter(|r| matches!(r.status, ConditionStatus::Met | ConditionStatus::Unmet))
        .collect();
    let met = resolved
        .iter()
        .filter(|r| matches!(r.status, ConditionStatus::Met))
        .count();
    let rate = (!resolved.is_empty()).then(|| {
        decimal_text(Decimal::from(met) * Decimal::ONE_HUNDRED / Decimal::from(resolved.len()))
    });
    Ok(Json(
        json!({"items":store.conditions,"stats":{"resolved":resolved.len(),"met":met,"match_rate_percent":rate},"calendar_verified":false}),
    ))
}
async fn create_condition(
    State(state): State<AppState>,
    Json(input): Json<ConditionInput>,
) -> Result<Json<Value>, AppError> {
    validate_rules(std::slice::from_ref(&input.rule))?;
    if !storage::valid_id(&input.id)
        || !matches!(input.rule.metric.as_str(), "close" | "rsi14" | "macd_hist")
        || input.reason.trim().is_empty()
        || input.reason.chars().count() > 1000
    {
        return Err(AppError::bad("invalid_condition", "无效ID、验证指标或理由"));
    }
    let snapshot = get_snapshot(&state, &input.snapshot_id)?;
    let _guard = state.review_lock.lock().await;
    let mut store = load(&state)?;
    if let Some(old) = store.conditions.iter().find(|r| r.input.id == input.id) {
        return if old.input == input {
            Ok(Json(json!(old)))
        } else {
            Err(conflict("id_conflict", "相同ID已用于不同内容"))
        };
    }
    let now = Utc::now();
    let today = (now + Duration::hours(8)).date_naive();
    // shortcut: 只过滤周末；接入正式交易日历后再校验节假日。
    if input.target_date < today
        || now >= deadline(input.target_date, 9, 15)
        || input.target_date > today + Duration::days(90)
        || matches!(input.target_date.weekday(), Weekday::Sat | Weekday::Sun)
    {
        return Err(AppError::bad(
            "invalid_target_date",
            "请选择90天内尚未到09:15锁定点的工作日；节假日仍需确认",
        ));
    }
    if snapshot["adjustment"] != "raw" {
        return Err(AppError::bad(
            "raw_required",
            "请使用未复权快照创建验证条件",
        ));
    }
    let as_of = DateTime::parse_from_rfc3339(snapshot["as_of"].as_str().unwrap_or(""))
        .map_err(|_| AppError::bad("invalid_snapshot", "快照没有有效数据时点"))?;
    let captured = DateTime::parse_from_rfc3339(snapshot["generated_at"].as_str().unwrap_or(""))
        .map_err(|_| AppError::bad("invalid_snapshot", "快照没有有效采集时间"))?;
    if as_of.date_naive() >= input.target_date
        || captured >= deadline(input.target_date, 9, 15)
        || captured > now
    {
        return Err(AppError::bad(
            "future_evidence",
            "基准快照必须早于目标日锁定时间",
        ));
    }
    if store.conditions.len() >= 500 {
        return Err(AppError::bad("record_limit", "验证记录已达500条上限"));
    }
    let record = ConditionRecord {
        symbol: snapshot["symbol"]
            .as_str()
            .ok_or_else(|| AppError::bad("invalid_snapshot", "快照缺标的"))?
            .into(),
        name: snapshot["name"].as_str().unwrap_or("").into(),
        input,
        created_at: now,
        status: ConditionStatus::Pending,
        outcome: None,
    };
    store.conditions.push(record.clone());
    save(&state, &store)?;
    Ok(Json(json!(record)))
}
async fn cancel_condition(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    let _guard = state.review_lock.lock().await;
    let mut store = load(&state)?;
    let row = store
        .conditions
        .iter_mut()
        .find(|r| r.input.id == id)
        .ok_or_else(|| AppError::new(StatusCode::NOT_FOUND, "not_found", "验证记录不存在"))?;
    if matches!(row.status, ConditionStatus::Canceled) {
        return Ok(Json(json!(row)));
    }
    if Utc::now() >= deadline(row.input.target_date, 9, 15) {
        return Err(conflict(
            "condition_locked",
            "目标日09:15后锁定，不能作废或改写",
        ));
    }
    row.status = ConditionStatus::Canceled;
    let result = json!(row);
    save(&state, &store)?;
    Ok(Json(result))
}
async fn evaluate_conditions(State(state): State<AppState>) -> Result<Json<Value>, AppError> {
    let now = Utc::now();
    let mut pending: Vec<_> = load(&state)?
        .conditions
        .into_iter()
        .filter(|r| {
            matches!(r.status, ConditionStatus::Pending)
                && now >= deadline(r.input.target_date, 15, 10)
        })
        .collect();
    // 缺数据也记录尝试时间，避免前十只长期失败使后续记录永远轮不到。
    pending.sort_by_key(|r| {
        r.outcome
            .as_ref()
            .and_then(|o| o["checked_at"].as_str())
            .unwrap_or("")
            .to_owned()
    });
    pending.truncate(100);
    let mut seen = BTreeSet::new();
    let symbols: Vec<_> = pending
        .iter()
        .filter(|r| seen.insert(r.symbol.clone()))
        .map(|r| r.symbol.clone())
        .take(10)
        .collect();
    let selected: BTreeSet<_> = symbols.iter().cloned().collect();
    let _permit = state.batch_limit.clone().try_acquire_owned().map_err(|_| {
        AppError::new(
            StatusCode::TOO_MANY_REQUESTS,
            "batch_busy",
            "已有批量核验，请等待完成",
        )
    })?;
    let snapshots = batch_snapshots(&state, symbols).await;
    let _guard = state.review_lock.lock().await;
    let mut store = load(&state)?;
    let mut checked = 0;
    for row in &mut store.conditions {
        if !matches!(row.status, ConditionStatus::Pending)
            || !pending.iter().any(|r| r.input.id == row.input.id)
        {
            continue;
        }
        if !selected.contains(&row.symbol) {
            continue;
        }
        let outcome = evaluate(
            row,
            snapshots.get(&row.symbol).and_then(|r| r.as_ref().ok()),
            Utc::now(),
        )?;
        row.status = match outcome["state"].as_str() {
            Some("met") => ConditionStatus::Met,
            Some("unmet") => ConditionStatus::Unmet,
            _ => ConditionStatus::Pending,
        };
        row.outcome = Some(outcome);
        checked += 1;
    }
    save(&state, &store)?;
    Ok(Json(
        json!({"checked":checked,"items":store.conditions,"note":"缺数据不记失败；每轮最多核验10个标的，剩余记录可再次核验"}),
    ))
}

fn statistics(records: &[&JournalRecord]) -> Value {
    let values: Vec<_> = records
        .iter()
        .filter_map(|r| {
            r.input
                .return_pct
                .as_deref()
                .and_then(|v| Decimal::from_str(v).ok())
        })
        .collect();
    let wins = values.iter().filter(|v| **v > Decimal::ZERO).count();
    let losses = values.iter().filter(|v| **v < Decimal::ZERO).count();
    json!({"count":records.len(),"covered":values.len(),"wins":wins,"losses":losses,"flat":values.len()-wins-losses,"missing":records.len()-values.len(),
        "win_rate_percent":(wins+losses>0).then(||decimal_text(Decimal::from(wins)*Decimal::ONE_HUNDRED/Decimal::from(wins+losses))),
        "average_return_pct":(!values.is_empty()).then(||decimal_text(values.iter().sum::<Decimal>()/Decimal::from(values.len()))),
        "best_return_pct":values.iter().max().copied().map(decimal_text),"worst_return_pct":values.iter().min().copied().map(decimal_text)})
}
async fn journal(State(state): State<AppState>) -> Result<Json<Value>, AppError> {
    let store = load(&state)?;
    let active: Vec<_> = store.journal.iter().filter(|r| !r.archived).collect();
    let mut groups: BTreeMap<String, Vec<&JournalRecord>> = BTreeMap::new();
    for r in &active {
        groups.entry(r.input.setup.clone()).or_default().push(r);
    }
    Ok(Json(
        json!({"items":store.journal,"privacy_hidden":store.privacy_hidden,"stats":statistics(&active),"groups":groups.iter().map(|(name,rows)|json!({"setup":name,"stats":statistics(rows)})).collect::<Vec<_>>(),
        "privacy":"local_only_excluded_from_model","source":"manual_user_records","notice":"手工记录，不代表券商成交；关联快照仅作复查资料，不代表入场时可得。"}),
    ))
}
async fn create_journal(
    State(state): State<AppState>,
    Json(input): Json<JournalInput>,
) -> Result<Json<Value>, AppError> {
    if !storage::valid_id(&input.id)
        || !analytics::valid_symbol(&input.symbol)
        || input.date > (Utc::now() + Duration::hours(8)).date_naive()
        || input.setup.trim().is_empty()
        || input.setup.chars().count() > 40
        || input.note.chars().count() > 2000
    {
        return Err(AppError::bad(
            "invalid_journal",
            "日期、标的、方法或备注无效",
        ));
    }
    if let Some(value) = input.return_pct.as_deref() {
        let value = number(value)?;
        if value < Decimal::from(-100) || value > Decimal::from(10_000) {
            return Err(AppError::bad(
                "invalid_return",
                "手工收益率须在-100至10000%之间",
            ));
        }
    }
    if let Some(id) = &input.snapshot_id {
        let s = get_snapshot(&state, id)?;
        if s["symbol"] != input.symbol {
            return Err(AppError::bad("snapshot_mismatch", "关联快照不属于所选标的"));
        }
    }
    let _guard = state.review_lock.lock().await;
    let mut store = load(&state)?;
    if let Some(old) = store.journal.iter().find(|r| r.input.id == input.id) {
        return if old.input == input {
            Ok(Json(json!(old)))
        } else {
            Err(conflict("id_conflict", "相同ID已用于不同内容"))
        };
    }
    if store.journal.len() >= 2000 {
        return Err(AppError::bad("record_limit", "日志已达2000条上限"));
    }
    let record = JournalRecord {
        input,
        created_at: Utc::now(),
        archived: false,
    };
    store.journal.push(record.clone());
    save(&state, &store)?;
    Ok(Json(json!(record)))
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct ArchiveRequest {
    archived: bool,
}
async fn archive_journal(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Json(body): Json<ArchiveRequest>,
) -> Result<Json<Value>, AppError> {
    let _guard = state.review_lock.lock().await;
    let mut store = load(&state)?;
    let row = store
        .journal
        .iter_mut()
        .find(|r| r.input.id == id)
        .ok_or_else(|| AppError::new(StatusCode::NOT_FOUND, "not_found", "日志不存在"))?;
    row.archived = body.archived;
    let result = json!(row);
    save(&state, &store)?;
    Ok(Json(result))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct PrivacyRequest {
    hidden: bool,
}
async fn privacy(
    State(state): State<AppState>,
    Json(body): Json<PrivacyRequest>,
) -> Result<Json<Value>, AppError> {
    let _guard = state.review_lock.lock().await;
    let mut store = load(&state)?;
    store.privacy_hidden = body.hidden;
    save(&state, &store)?;
    Ok(Json(json!({"privacy_hidden":body.hidden})))
}

pub fn routes() -> Router<crate::server::ServerState> {
    Router::new()
        .route("/api/v1/candidates", post(candidates))
        .route(
            "/api/v1/review/conditions",
            get(conditions).post(create_condition),
        )
        .route(
            "/api/v1/review/conditions/evaluate",
            post(evaluate_conditions),
        )
        .route(
            "/api/v1/review/conditions/{id}/cancel",
            post(cancel_condition),
        )
        .route("/api/v1/review/journal", get(journal).post(create_journal))
        .route("/api/v1/review/privacy", post(privacy))
        .route("/api/v1/review/journal/{id}/archive", post(archive_journal))
}
