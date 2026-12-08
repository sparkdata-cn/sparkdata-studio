//! 保存实际取得的收盘候选，随后核对下一交易日；不是全市场历史回测。
use crate::{
    config, data_gateway,
    error::AppError,
    limit_up, screening,
    server::{AppState, ServerState},
    storage, watch,
};
use axum::{
    Json, Router,
    extract::{Query, State},
    routing::get,
};
use chrono::{Datelike, Duration, NaiveDate, Timelike, Utc};
use rust_decimal::Decimal;
use serde::Deserialize;
use serde_json::{Value, json};
use std::path::PathBuf;
fn root(app: &AppState) -> PathBuf {
    app.config
        .data_dir
        .join("board-history")
        .join(data_gateway::scope(&app.config))
}
fn date(s: &str) -> Result<NaiveDate, AppError> {
    NaiveDate::parse_from_str(s, "%Y-%m-%d")
        .map_err(|_| AppError::bad("board_date", "请选择有效日期"))
}
fn closed(d: NaiveDate) -> bool {
    let now = Utc::now() + Duration::hours(8);
    d < now.date_naive() || (d == now.date_naive() && now.hour() * 60 + now.minute() >= 910)
}
pub fn capture(app: &AppState, packet: &Value) -> Result<(), AppError> {
    let Some(day) = packet["as_of"]
        .as_str()
        .and_then(|s| date(s).ok())
        .filter(|d| *d <= (Utc::now() + Duration::hours(8)).date_naive() && closed(*d))
    else {
        return Ok(());
    };
    if packet["direction"] != "up" || packet["refresh_status"] == "retained" {
        return Ok(());
    }
    let cohort:Vec<_>=packet["items"].as_array().into_iter().flatten().filter(|r|r["classification"]=="limit_up"&&matches!(r["trade_status"].as_str(),Some("交易结束"|"已收盘"|"收盘"|"closed"|"收盘记录"))).map(|r|json!({"symbol":r["symbol"],"name":r["name"],"close":r["last_price"],"boards":r["consecutive_boards"],"basis":r["classification_basis"]})).collect();
    if cohort.is_empty() {
        return Ok(());
    }
    let dir = root(app);
    config::private_dir(&dir)
        .map_err(|_| AppError::unavailable("board_store", "观察样本暂时无法保存"))?;
    let path = dir.join(format!("{day}.json"));
    if path.exists() {
        return Ok(());
    }
    let body = json!({"date":day.to_string(),"scope":packet["scope"],"observed_at":packet["collected_at"],"retrospective":day<(Utc::now()+Duration::hours(8)).date_naive(),"candidate_count":packet["summary"]["scanned"],"cohort":cohort,"sources":packet["sources"],"method":"recorded-close-candidates-v1"});
    storage::write_json(&path, &body)?;
    let mut files: Vec<_> = std::fs::read_dir(&dir)
        .map_err(|_| AppError::unavailable("board_store", "观察样本目录无法读取"))?
        .filter_map(Result::ok)
        .filter(|e| e.path().extension().is_some_and(|s| s == "json"))
        .collect();
    files.sort_by_key(|e| e.file_name());
    let excess = files.len().saturating_sub(60);
    for entry in files.into_iter().take(excess) {
        let _ = std::fs::remove_file(entry.path());
    }
    Ok(())
}
async fn history(State(app): State<AppState>) -> Result<Json<Value>, AppError> {
    let mut out = vec![];
    if let Ok(files) = std::fs::read_dir(root(&app)) {
        for f in files.filter_map(Result::ok) {
            if f.path().extension().is_some_and(|s| s == "json")
                && let Ok(v) = storage::read_json(&f.path())
            {
                out.push(json!({"date":v["date"],"count":v["cohort"].as_array().map(Vec::len),"observed_at":v["observed_at"]}));
            }
        }
    }
    out.sort_by(|a, b| b["date"].as_str().cmp(&a["date"].as_str()));
    Ok(Json(
        json!({"items":out,"notice":"最多保留60个已观察日期，只包含实际取得的收盘候选，不是全市场历史样本。"}),
    ))
}
pub fn compare(saved: &Value, raw: &Value, next: NaiveDate) -> Value {
    let (rows, conflicts) = limit_up::unique_rows(raw);
    let mut out = vec![];
    for original in saved["cohort"].as_array().into_iter().flatten() {
        let id = original["symbol"].as_str().unwrap_or("");
        let r = rows.get(id);
        let base = watch::number(&original["close"])
            .filter(|n| *n > Decimal::ZERO && *n < Decimal::from(1_000_000));
        let valid = !conflicts.contains(id)
            && r.is_some_and(|r| {
                r["begindate"] == next.to_string()
                    && r["enddate"] == next.to_string()
                    && r["restorationstatus"] == "不复权"
                    && watch::number(&r["tradedays"]) == Some(Decimal::ONE)
                    && watch::number(&r["suspendday"]) == Some(Decimal::ZERO)
            });
        let calc = |field: &str| {
            if valid {
                base.zip(
                    r.and_then(|r| watch::number(&r[field]))
                        .filter(|n| *n > Decimal::ZERO && *n < Decimal::from(1_000_000)),
                )
                .map(|(b, p)| {
                    ((p / b - Decimal::ONE) * Decimal::from(100))
                        .round_dp(6)
                        .normalize()
                        .to_string()
                })
            } else {
                None
            }
        };
        out.push(json!({"symbol":id,"name":original["name"],"boards":original["boards"],"previous_close":original["close"],"next_date":next.to_string(),"open_change_percent":calc("openpricebt"),"close_change_percent":calc("closepricebt"),"status":if valid&&base.is_some(){"available"}else{"missing"}}));
    }
    let known: Vec<_> = out
        .iter()
        .filter_map(|r| watch::number(&r["close_change_percent"]))
        .collect();
    let avg = if known.is_empty() {
        None
    } else {
        known
            .iter()
            .try_fold(Decimal::ZERO, |a, b| a.checked_add(*b))
            .map(|n| {
                (n / Decimal::from(known.len() as u64))
                    .round_dp(6)
                    .normalize()
                    .to_string()
            })
    };
    json!({"date":saved["date"],"next_date":next.to_string(),"scope":saved["scope"],"recorded_at":saved["observed_at"],"retrospective":saved["retrospective"],"items":out,"summary":{"sample":out.len(),"known":known.len(),"positive":known.iter().filter(|n|**n>Decimal::ZERO).count(),"negative":known.iter().filter(|n|**n<Decimal::ZERO).count(),"flat":known.iter().filter(|n|**n==Decimal::ZERO).count(),"average_close_change_percent":avg},"source":raw["meta"],"notice":"这些是已保存候选的下一交易日未复权价格表现，不是买入收益、预测概率或完整策略回测；除权分红可能影响比较。缺失与停牌不按0计入。"})
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct DayQuery {
    date: String,
}
async fn review(
    State(app): State<AppState>,
    Query(q): Query<DayQuery>,
) -> Result<Json<Value>, AppError> {
    let d = date(&q.date)?;
    let saved = storage::read_json(&root(&app).join(format!("{d}.json")))?;
    let cohort = saved["cohort"].as_array().ok_or_else(|| {
        AppError::unavailable("board_history_invalid", "已保存的样本格式无法核对")
    })?;
    let mut seen = std::collections::BTreeSet::new();
    if saved["date"] != q.date
        || cohort.is_empty()
        || cohort.len() > 100
        || cohort.iter().any(|r| {
            r["symbol"]
                .as_str()
                .is_none_or(|id| !crate::analytics::valid_symbol(id) || !seen.insert(id))
                || watch::number(&r["close"])
                    .is_none_or(|p| p <= Decimal::ZERO || p > Decimal::from(1_000_000))
        })
    {
        return Err(AppError::unavailable(
            "board_history_invalid",
            "已保存的样本格式无法核对",
        ));
    }
    let today = (Utc::now() + Duration::hours(8)).date_naive();
    let end = (d + Duration::days(20)).min(today);
    let calendar=screening::operation(&app.config,"IndexDailyQuote",json!({"indexObject":["000001.SH"],"beginDate":d.to_string(),"endDate":end.to_string(),"pageNo":1,"pageSize":100})).await?;
    let next = screening::operation_rows(&calendar)?
        .iter()
        .filter(|r| screening::is_index_row(r, "000001.SH", "000001"))
        .filter_map(|r| r["tradingday"].as_str().and_then(|s| date(s).ok()))
        .filter(|n| *n > d && *n <= end)
        .min();
    let Some(next) = next.filter(|d| closed(*d)) else {
        return Ok(Json(
            json!({"date":q.date,"status":"waiting","items":[],"notice":"下一交易日尚未收盘，或当前日期资料未取得，暂不计算表现。"}),
        ));
    };
    let ids: Vec<_> = saved["cohort"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|r| r["symbol"].as_str())
        .map(|s| {
            let (m, c) = s.split_once(':').unwrap();
            format!(
                "{c}.{}",
                match m {
                    "XSHG" => "SH",
                    "XSHE" => "SZ",
                    _ => "BJ",
                }
            )
        })
        .collect();
    let refs: Vec<_> = ids.iter().map(String::as_str).collect();
    let raw = limit_up::daily_history(&app, &refs, next, false, false).await?;
    screening::operation_rows(&raw)?;
    let mut result = compare(&saved, &raw, next);
    result["calendar_source"] = calendar["meta"].clone();
    result["calendar_notice"] = json!("交易日期取自上证日线，尚未独立核验完整交易日历");
    Ok(Json(result))
}
pub fn start(app: AppState) {
    tokio::spawn(async move {
        loop {
            let now = Utc::now() + Duration::hours(8);
            if now.weekday().number_from_monday() <= 5
                && now.hour() * 60 + now.minute() >= 910
                && now.hour() < 16
            {
                let app = app.current();
                if !root(&app)
                    .join(format!("{}.json", now.date_naive()))
                    .exists()
                {
                    let active=app.config.data_runtime.store.run(|db|db.query_row("SELECT count(*) FROM watch_rules WHERE json_extract(body,'$.kind')='board_watch' AND json_extract(body,'$.enabled')=1",[],|r|r.get::<_,i64>(0)).map_err(|_|crate::data_store::failure())).await.unwrap_or(0);
                    if active > 0 {
                        let _ = limit_up::snapshot(app).await;
                    }
                }
            }
            tokio::time::sleep(std::time::Duration::from_secs(300)).await;
        }
    });
}
pub fn routes() -> Router<ServerState> {
    Router::new()
        .route("/api/v1/limit-up/history", get(history))
        .route("/api/v1/limit-up/review", get(review))
}
