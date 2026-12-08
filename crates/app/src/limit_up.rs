use crate::{error::AppError, screening, server::AppState};
use axum::{
    Json, Router,
    extract::{Query, State},
    routing::get,
};
use chrono::{DateTime, Duration, FixedOffset, NaiveDate, NaiveDateTime, Timelike, Utc};
use rust_decimal::Decimal;
use serde::Deserialize;
use serde_json::{Value, json};
use std::{
    collections::{BTreeMap, BTreeSet},
    str::FromStr,
    time::Instant,
};

const METHOD: &str = "limit-boards-v0.12";

fn number(v: &Value) -> Option<Decimal> {
    let n = match v {
        Value::String(s) => Decimal::from_str(s).ok(),
        Value::Number(n) => Decimal::from_str(&n.to_string()).ok(),
        _ => None,
    }?;
    (n.abs() <= Decimal::from(1_000_000_000_000_i64)).then_some(n)
}
fn positive(v: &Value) -> Option<Decimal> {
    number(v).filter(|n| *n > Decimal::ZERO)
}
fn decimal(n: Option<Decimal>) -> Value {
    n.map(|n| json!(n.normalize().to_string()))
        .unwrap_or(Value::Null)
}
fn day(v: &Value) -> Option<NaiveDate> {
    let s = v.as_str()?;
    NaiveDate::parse_from_str(s, "%Y-%m-%d")
        .or_else(|_| NaiveDate::parse_from_str(s, "%Y%m%d"))
        .ok()
}
pub(crate) fn event_time(v: &Value) -> Option<DateTime<Utc>> {
    let s = v.as_str()?;
    if let Ok(t) = DateTime::parse_from_rfc3339(s) {
        return Some(t.with_timezone(&Utc));
    }
    NaiveDateTime::parse_from_str(s, "%Y-%m-%d %H:%M:%S")
        .or_else(|_| NaiveDateTime::parse_from_str(s, "%Y-%m-%d %H:%M"))
        .ok()
        .and_then(|t| {
            t.and_local_timezone(FixedOffset::east_opt(8 * 3600)?)
                .single()
        })
        .map(|t| t.with_timezone(&Utc))
}
fn symbol(code: &str) -> Option<String> {
    let (c, suffix) = code.split_once('.')?;
    if c.len() != 6 || !c.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    let exchange = match suffix {
        "SH" if c.starts_with("60") || c.starts_with("68") => "XSHG",
        "SZ" if c.starts_with("00") || c.starts_with("30") => "XSHE",
        "BJ" if c.starts_with('4') || c.starts_with('8') || c.starts_with("92") => "XBSE",
        _ => return None,
    };
    Some(format!("{exchange}:{c}"))
}
fn row_symbol(row: &Value) -> Option<String> {
    let id = screening::row_symbol(row)?;
    let (_, digits) = id.split_once(':')?;
    for field in ["stockCode", "stockcode"] {
        if let Some(bare) = row[field].as_str() {
            let clean = bare.split('.').next().unwrap_or(bare);
            if clean != digits {
                return None;
            }
        }
    }
    Some(id)
}
fn rows(raw: &Value) -> Vec<Value> {
    screening::operation_rows(raw).unwrap_or_default()
}
pub(crate) fn unique_rows(raw: &Value) -> (BTreeMap<String, Value>, BTreeSet<String>) {
    let mut map = BTreeMap::new();
    let mut conflicts = BTreeSet::new();
    for row in rows(raw) {
        if let Some(id) = row_symbol(&row) {
            if map.get(&id).is_some_and(|old| old != &row) {
                conflicts.insert(id.clone());
            }
            map.insert(id, row);
        }
    }
    for id in &conflicts {
        map.remove(id);
    }
    (map, conflicts)
}
fn prior_days(calendar: &Value, as_of: NaiveDate) -> Vec<NaiveDate> {
    let mut days = BTreeSet::new();
    for row in rows(calendar) {
        if !screening::is_index_row(&row, "000001.SH", "000001") {
            continue;
        }
        if let Some(d) = day(&row["tradingday"])
            && d < as_of
            && d >= as_of - Duration::days(40)
            && positive(&row["closeprice"]).is_some()
        {
            days.insert(d);
        }
    }
    days.into_iter().rev().take(5).collect()
}
fn completed_session(d: NaiveDate, now: DateTime<Utc>) -> bool {
    let local = now + Duration::hours(8);
    let today = local.date_naive();
    d <= today
        && today.signed_duration_since(d).num_days() <= 7
        && (d < today || local.hour() * 60 + local.minute() >= 15 * 60 + 10)
}

fn single_day(row: &Value, expected: NaiveDate, down: bool) -> Option<bool> {
    if day(&row["begindate"]) != Some(expected)
        || day(&row["enddate"]) != Some(expected)
        || row["restorationstatus"] != "不复权"
    {
        return None;
    }
    let count = number(
        &row[if down {
            "limitdwondaysbt"
        } else {
            "limitupdaysbt"
        }],
    )?;
    let suspended = number(&row["suspendday"])?;
    let traded = number(&row["tradedays"])?;
    if suspended == Decimal::ONE && traded == Decimal::ZERO && count == Decimal::ZERO {
        return Some(false);
    }
    if suspended != Decimal::ZERO || traded != Decimal::ONE {
        return None;
    }
    match count {
        n if n == Decimal::ONE => Some(true),
        n if n == Decimal::ZERO => Some(false),
        _ => None,
    }
}
pub(crate) fn seal_amount(row: &Value, limit: Decimal, down: bool) -> Option<Decimal> {
    let (group, prefix, separator) = if down {
        ("offerGrp", "卖一价:", "CNY,卖一挂单量:")
    } else {
        ("bidGrp", "买一价:", "CNY,买一挂单量:")
    };
    let first = row[group].as_str()?.split(';').next()?;
    let (px, lots) = first.strip_prefix(prefix)?.split_once(separator)?;
    let bid = Decimal::from_str(px).ok()?;
    let lots = Decimal::from_str(lots.strip_suffix('手')?).ok()?;
    let shares = positive(&row["sharesPerHand"])?;
    if bid != limit
        || lots <= Decimal::ZERO
        || lots > Decimal::from(1_000_000_000_i64)
        || shares > Decimal::from(100_000_u32)
    {
        return None;
    }
    bid.checked_mul(lots)?.checked_mul(shares)
}

/// 所有判定使用实际涨跌停价与单日统计，不从涨跌幅百分比猜测。
pub fn normalize(input: &Value, now: DateTime<Utc>) -> Value {
    let down = input["direction"] == "down";
    let limit_state = if down { "limit_down" } else { "limit_up" };
    let previous_field = if down {
        "previous_limit_down"
    } else {
        "previous_limit_up"
    };
    let rank_rows = rows(&input["rank"]);
    let as_of = rank_rows
        .iter()
        .filter(|r| r["prodCode"].as_str().and_then(symbol).is_some())
        .filter_map(|r| day(&r["marketDate"]))
        .max();
    let today = (now + Duration::hours(8)).date_naive();
    let (quotes, quote_conflicts) = unique_rows(&input["quotes"]);
    let (closing, _) = unique_rows(&input["closing"]);
    let dates = as_of
        .filter(|d| *d <= today)
        .map(|d| prior_days(&input["calendar"], d))
        .unwrap_or_default();
    let history: Vec<_> = dates
        .iter()
        .map(|d| (*d, unique_rows(&input["history"][d.to_string()]).0))
        .collect();
    let mut seen = BTreeMap::new();
    let mut rank_conflicts = BTreeSet::new();
    for row in &rank_rows {
        if let Some(id) = row["prodCode"].as_str().and_then(symbol) {
            if seen.get(&id).is_some_and(|old| *old != row) {
                rank_conflicts.insert(id.clone());
            }
            seen.insert(id, row);
        }
    }
    let mut output = vec![];
    let mut emitted = BTreeSet::new();
    for r in &rank_rows {
        let Some(id) = r["prodCode"].as_str().and_then(symbol) else {
            continue;
        };
        if !emitted.insert(id.clone()) || rank_conflicts.contains(&id) {
            continue;
        }
        if output.len() >= 100 {
            break;
        }
        let empty = Value::Null;
        let q = quotes.get(&id).unwrap_or(&empty);
        let mut t = event_time(&q["tradingTimestamp"]);
        let qday = t.map(|t| (t + Duration::hours(8)).date_naive());
        let mut last = positive(&q["latestPrice"]);
        let extreme = positive(&q[if down { "lowPrice" } else { "highPrice" }]);
        let mut limit = positive(
            &q[if down {
                "limitDownPrice"
            } else {
                "limitUpPrice"
            }],
        );
        let mut change = number(&q["changePCT"]);
        let mut turnover = number(&q["turnoverRate"]);
        let time_ok = as_of.is_some() && qday == as_of && day(&r["marketDate"]) == as_of;
        let mut status = if quote_conflicts.contains(&id) {
            "conflict"
        } else if q.is_null() || last.is_none() || !time_ok {
            "unavailable"
        } else if t.is_some_and(|t| t > now + Duration::minutes(5)) {
            "invalid_time"
        } else if qday.is_some_and(|d| today.signed_duration_since(d).num_days() > 7)
            || (qday == Some(today)
                && (now + Duration::hours(8)).hour() < 15
                && t.is_some_and(|t| now - t > Duration::minutes(15)))
        {
            "stale"
        } else {
            "available"
        };
        let coherent = match (last, extreme, limit) {
            (Some(last), Some(extreme), Some(limit)) if down => {
                last >= limit && extreme >= limit && extreme <= last
            }
            (Some(last), Some(extreme), Some(limit)) => {
                last <= limit && extreme <= limit && extreme >= last
            }
            _ => false,
        };
        let mut classification = if status != "available"
            || !coherent
            || q["tradeStatus"]
                .as_str()
                .is_some_and(|s| s.contains("停牌"))
        {
            "unknown"
        } else if last == limit {
            limit_state
        } else if extreme == limit {
            "touched"
        } else {
            "other"
        };
        // shortcut: 收盘后实时字段被清空时仅恢复收盘涨跌停；历史触板与封单须等历史盘口接入。
        let mut closing_basis = false;
        if (status == "unavailable"
            || status == "available" && (limit.is_none() || extreme.is_none()))
            && !quote_conflicts.contains(&id)
            && t.is_none_or(|t| t <= now + Duration::minutes(5))
            && !q["tradeStatus"]
                .as_str()
                .is_some_and(|s| s.contains("停牌"))
            && day(&r["marketDate"]) == as_of
            && as_of.is_some_and(|d| completed_session(d, now))
            && let Some(closed) = closing.get(&id)
            && let (Some(closed_up), Some(px)) = (
                as_of.and_then(|d| single_day(closed, d, down)),
                positive(&closed["closepricebt"]),
            )
        {
            closing_basis = true;
            classification = if closed_up {
                limit_state
            } else if down {
                "not_limit_down"
            } else {
                "not_limit_up"
            };
            status = "available";
            last = Some(px);
            limit = None;
            t = None;
            change = number(&closed["changepctbt"]);
            turnover = number(&closed["turnoverratebt"]);
        }
        let daily:Vec<Value>=history.iter().map(|(d,map)| {
            let value=map.get(&id).and_then(|row|single_day(row,*d,down));
            json!({"date":d.to_string(),"limit_up":if down{None}else{value},"limit_down":if down{value}else{None}})
        }).collect();
        let yesterday = daily.first().and_then(|d| d[limit_state].as_bool());
        let mut streak = None;
        let mut capped = false;
        if classification == limit_state && !daily.is_empty() {
            let mut count = 1;
            let mut known = true;
            let mut ended = false;
            for d in &daily {
                match d[limit_state].as_bool() {
                    Some(true) => count += 1,
                    Some(false) => {
                        ended = true;
                        break;
                    }
                    None => {
                        known = false;
                        break;
                    }
                }
            }
            if known && (ended || daily.len() == 5) {
                streak = Some(count);
                capped = !ended && daily.len() == 5;
            }
        }
        let seal = if classification == limit_state && !closing_basis {
            limit.and_then(|l| seal_amount(q, l, down))
        } else {
            None
        };
        let reason = if closing_basis {
            Some("按收盘记录核对，盘中触板和封单资料暂缺")
        } else if status == "conflict" {
            Some("同一股票出现不一致的报价，暂不判断")
        } else if status == "stale" {
            Some("报价已过期，请刷新后再看")
        } else if status == "invalid_time" {
            Some("报价时间异常，暂不判断")
        } else if status != "available" {
            Some("缺少同一天的有效报价")
        } else if limit.is_none() {
            Some("没有有效涨跌停价，可能处于不设涨跌幅限制期间")
        } else if !coherent {
            Some("价格与涨跌停价不一致，暂不判断")
        } else {
            None
        };
        output.push(json!({"symbol":id,"name":q["stockName"].as_str().or_else(||r["prodName"].as_str()).unwrap_or("未命名股票"),"rank":output.len()+1,
            "last_price":decimal(last),"limit_up_price":decimal(if down{None}else{limit}),"limit_down_price":decimal(if down{limit}else{None}),"change_percent":decimal(change),"turnover_percent":decimal(turnover),
            "classification":classification,"status":status,"reason":reason,"event_time":t.map(|t|t.to_rfc3339()),"as_of":as_of.map(|d|d.to_string()),"trade_status":if closing_basis{json!("收盘记录")}else{q["tradeStatus"].clone()},"classification_basis":if closing_basis{"daily_close_count"}else{"live_limit_price"},
            "distance_to_limit_percent":decimal(if coherent && status=="available" && !closing_basis {limit.zip(last).map(|(l,p)|if down{(p-l)/l*Decimal::from(100)}else{(l-p)/l*Decimal::from(100)})}else{None}),"seal_amount_cny":decimal(seal),"consecutive_boards":streak,"consecutive_capped":capped,"previous_limit_up":if down{None}else{yesterday},"previous_limit_down":if down{yesterday}else{None},"history":daily,
            "first_seal_time":null,"open_count":null}));
    }
    let count = |state: &str| {
        output
            .iter()
            .filter(|r| r["classification"] == state)
            .count()
    };
    let scope = if down {
        "全A股跌幅榜前100只；不是全市场跌停池"
    } else {
        "全A股涨幅榜前100只；不是全市场涨停池"
    };
    let mut warnings = vec![format!("{scope}，榜外股票可能遗漏")];
    if !quote_conflicts.is_empty() || !rank_conflicts.is_empty() {
        warnings.push("部分股票的重复数据不一致，已停止判断".into());
    }
    if dates.len() < 5 {
        warnings.push("近期历史资料不足，部分连板数暂不能确定".into());
    }
    let previous_known = output
        .iter()
        .filter(|r| r[previous_field].is_boolean())
        .count();
    let consecutive_known = output
        .iter()
        .filter(|r| r["classification"] == limit_state && r["consecutive_boards"].is_u64())
        .count();
    if output
        .iter()
        .any(|r| r["classification"] == limit_state && r["consecutive_boards"].is_null())
    {
        warnings.push("部分股票的历史记录暂缺，连板数量只统计已核对的股票".into());
    }
    if output.iter().any(|r| r["classification"] == "unknown") {
        warnings.push("部分股票缺少有效报价或涨跌停价，未计入统计".into());
    }
    let closing_count = output
        .iter()
        .filter(|r| r["classification_basis"] == "daily_close_count")
        .count();
    let live_count = output
        .iter()
        .filter(|r| {
            r["classification_basis"] == "live_limit_price" && r["classification"] != "unknown"
        })
        .count();
    if closing_count > 0 {
        warnings.push("部分实时字段暂缺，正在显示已核对的收盘记录；触板和封单资料可能暂缺".into());
    }
    let sources=std::iter::once(("MarketSectorConstituentRank",&input["rank"]))
        .chain(std::iter::once(("AShareLiveQuote",&input["quotes"])))
        .chain(std::iter::once(("IndexDailyQuote",&input["calendar"])))
        .chain(std::iter::once(("StockRangeQuotation",&input["closing"])))
        .chain(input["history"].as_object().into_iter().flat_map(|m|m.values().map(|v|("StockRangeQuotation",v))))
        .filter(|(_,v)|!v.is_null()).map(|(op,v)|json!({"operation":op,"request_id":v["meta"]["request_id"],"generated_at":v["meta"]["generated_at"],"source":"SparkData"})).collect::<Vec<_>>();
    let consecutive =
        if live_count + closing_count == 0 || (count(limit_state) > 0 && consecutive_known == 0) {
            None
        } else {
            Some(
                output
                    .iter()
                    .filter(|r| r["consecutive_boards"].as_u64().is_some_and(|n| n >= 2))
                    .count(),
            )
        };
    let previous =
        (previous_known > 0).then(|| output.iter().filter(|r| r[previous_field] == true).count());
    let touched = if live_count == 0 {
        None
    } else {
        Some(count("touched"))
    };
    let limits = (live_count + closing_count > 0).then(|| count(limit_state));
    let mut ladder = BTreeMap::<u64, usize>::new();
    for r in &output {
        if let Some(n) = r["consecutive_boards"].as_u64() {
            *ladder.entry(n).or_default() += 1;
        }
    }
    let first = if limits.is_none() || (count(limit_state) > 0 && consecutive_known == 0) {
        None
    } else {
        Some(
            output
                .iter()
                .filter(|r| r["consecutive_boards"] == 1)
                .count(),
        )
    };
    let near = (live_count > 0).then(|| {
        output
            .iter()
            .filter(|r| {
                number(&r["distance_to_limit_percent"])
                    .is_some_and(|n| n > Decimal::ZERO && n <= Decimal::ONE)
            })
            .count()
    });
    json!({"ladder":ladder.into_iter().map(|(boards,count)|json!({"boards":boards,"count":count})).collect::<Vec<_>>(),"items":output,"direction":if down{"down"}else{"up"},"summary":{"first":first,"near":near,"scanned":output.len(),"limit_up":if down{None}else{limits},"limit_down":if down{limits}else{None},"touched":touched,"consecutive":consecutive,"previous_limit_up":if down{None}else{previous},"previous_limit_down":if down{previous}else{None},"unknown":count("unknown"),"previous_checked":previous_known,"consecutive_checked":consecutive_known,"closing_records":closing_count},
        "scope":scope,"as_of":as_of.map(|d|d.to_string()),"collected_at":now.to_rfc3339(),"warnings":warnings,"sources":sources,"method_version":METHOD,"cache_hit":false,
        "missing_fields":["首次封板时间","开板次数"],"history_days":dates.iter().map(|d|d.to_string()).collect::<Vec<_>>()})
}

async fn cached(state: &AppState, key: &str, seconds: u64) -> Option<Value> {
    let key = format!("{}:{key}", crate::data_gateway::scope(&state.config));
    state
        .hub_cache
        .lock()
        .await
        .get(&key)
        .filter(|(t, _)| t.elapsed().as_secs() < seconds)
        .map(|(_, v)| v.clone())
}
async fn cache(state: &AppState, key: String, value: Value) {
    let key = format!("{}:{key}", crate::data_gateway::scope(&state.config));
    let mut map = state.hub_cache.lock().await;
    if map.len() > 128 {
        map.clear();
    }
    map.insert(key, (Instant::now(), value));
}
async fn operation(state: &AppState, op: &str, parameters: Value) -> Result<Value, AppError> {
    screening::operation(&state.config, op, parameters)
        .await
        .map_err(|e| AppError::new(e.status, &e.code, "行情暂时没有读到，请稍后重试"))
}
pub fn history_complete(raw: &Value, ids: &[&str], d: NaiveDate, down: bool) -> bool {
    let (map, conflicts) = unique_rows(raw);
    !ids.is_empty()
        && conflicts.is_empty()
        && map.len() == ids.len()
        && ids.iter().all(|id| {
            symbol(id)
                .and_then(|s| map.get(&s))
                .and_then(|row| single_day(row, d, down))
                .is_some()
        })
}
pub(crate) async fn daily_history(
    state: &AppState,
    ids: &[&str],
    d: NaiveDate,
    down: bool,
    refresh: bool,
) -> Result<Value, AppError> {
    let today = (Utc::now() + Duration::hours(8)).date_naive();
    let same_day = d == today;
    let key = format!("limit-board:history:{down}:{d}:{}", ids.join(","));
    if !(same_day && refresh)
        && let Some(v) = cached(state, &key, if same_day { 60 } else { 21600 }).await
        && history_complete(&v, ids, d, down)
    {
        return Ok(v);
    }
    let mut query_state = state.clone();
    if same_day {
        // 收盘前采集的同日区间缓存不能充当完整收盘记录。
        let cutoff = d
            .and_hms_opt(15, 10, 0)
            .unwrap()
            .and_local_timezone(FixedOffset::east_opt(8 * 3600).unwrap())
            .single()
            .unwrap()
            .timestamp_millis();
        let mut config = (*state.config).clone();
        config.refresh_after = config.refresh_after.max(cutoff);
        query_state.config = std::sync::Arc::new(config);
    }
    let raw=operation(&query_state,"StockRangeQuotation",json!({"stockObject":ids,"restorationStatus":"不复权","beginDate":d.to_string(),"endDate":d.to_string(),"pageNo":1,"pageSize":100})).await?;
    screening::operation_rows(&raw)?;
    if history_complete(&raw, ids, d, down) {
        cache(state, key, raw.clone()).await;
    }
    Ok(raw)
}
/// 只保留整份同日同方向快照，不拿旧数字冒充本次成功刷新。
pub fn retain_previous(previous: &Value, current: &Value, now: DateTime<Utc>) -> Option<Value> {
    let direction = current["direction"].as_str()?;
    let key = match direction {
        "up" => "limit_up",
        "down" => "limit_down",
        _ => return None,
    };
    let collected = event_time(&previous["collected_at"])?;
    if previous["direction"] != direction
        || day(&previous["as_of"]) != day(&current["as_of"])
        || day(&current["as_of"]).is_none()
        || now < collected
        || now - collected > Duration::minutes(15)
        || current["summary"][key].is_u64()
        || !previous["summary"][key].is_u64()
    {
        return None;
    }
    let mut saved = previous.clone();
    saved["refresh_status"] = json!("retained");
    saved["cache_hit"] = json!(true);
    saved["refresh_attempted_at"] = json!(now.to_rfc3339());
    saved["refresh_warning"] =
        json!("本次报价未完整返回，暂时保留上次核对结果。下方时间仍是上次取得的时间。");
    Some(saved)
}
#[derive(Deserialize, Default)]
#[serde(rename_all = "lowercase")]
enum Direction {
    #[default]
    Up,
    Down,
}

#[derive(Deserialize, Default)]
#[serde(deny_unknown_fields)]
struct BoardQuery {
    #[serde(default)]
    refresh: bool,
    #[serde(default)]
    direction: Direction,
}
async fn board(
    State(mut state): State<AppState>,
    Query(q): Query<BoardQuery>,
) -> Result<Json<Value>, AppError> {
    let down = matches!(q.direction, Direction::Down);
    let direction = if down { "down" } else { "up" };
    let board_key = format!("limit-board:{direction}");
    if !q.refresh
        && let Some(mut v) = cached(&state, &board_key, 15).await
    {
        v["cache_hit"] = json!(true);
        return Ok(Json(v));
    }
    let previous = cached(&state, &board_key, 900).await;
    if q.refresh {
        let mut config = (*state.config).clone();
        config.refresh_after = config.refresh_after.max(Utc::now().timestamp_millis());
        state.config = std::sync::Arc::new(config);
    }
    // 与其他批量研究共享限流，避免重复打开页面造成并发扫描。
    let _batch = state
        .market_limit
        .try_acquire()
        .map_err(|_| AppError::unavailable("busy", "正在更新其他批量资料，请稍后重试"))?;
    let rank=operation(&state,"MarketSectorConstituentRank",json!({"securitiesMarketCode":"ALLAS","componentSortingField":"px_change_rate","fieldSortingMethod":if down{"升序"}else{"降序"},"pageNo":1,"pageSize":100})).await?;
    let rr = screening::operation_rows(&rank)?;
    let ids: Vec<_> = rr
        .iter()
        .filter_map(|r| r["prodCode"].as_str())
        .filter(|s| symbol(s).is_some())
        .take(100)
        .collect();
    if ids.is_empty() {
        return Err(AppError::unavailable(
            "limit_up_empty",
            "暂时没有读到涨跌幅榜，请稍后刷新",
        ));
    }
    let mut warnings = vec![];
    let quotes = match operation(
        &state,
        "AShareLiveQuote",
        json!({"stockObject":ids,"pageNo":1,"pageSize":100}),
    )
    .await
    {
        Ok(v) => {
            screening::operation_rows(&v)?;
            v
        }
        Err(_) => {
            warnings.push("实时报价暂未更新，正在核对可用的收盘资料");
            Value::Null
        }
    };
    let as_of = rr
        .iter()
        .filter_map(|r| day(&r["marketDate"]))
        .max()
        .ok_or_else(|| {
            AppError::unavailable("limit_up_date", "涨跌幅榜没有有效日期，请稍后刷新")
        })?;
    let calendar_key = format!("limit-up:calendar:{as_of}");
    let calendar = if let Some(v) = cached(&state, &calendar_key, 21600).await {
        v
    } else {
        match operation(&state,"IndexDailyQuote",json!({"indexObject":["000001.SH"],"beginDate":(as_of-Duration::days(40)).to_string(),"endDate":as_of.to_string(),"pageNo":1,"pageSize":100})).await {
            Ok(v)=>{cache(&state,calendar_key,v.clone()).await;v},Err(_)=>{warnings.push("历史日期暂未读到，涨跌停行情仍可查看");Value::Null}
        }
    };
    let mut history = serde_json::Map::new();
    for d in prior_days(&calendar, as_of) {
        let raw = match daily_history(&state, &ids, d, down, q.refresh).await {
            Ok(v) => v,
            Err(_) => {
                warnings.push("部分历史涨跌停资料暂未读到，连板数可能不完整");
                Value::Null
            }
        };
        let unavailable = raw.is_null();
        history.insert(d.to_string(), raw);
        if unavailable {
            break;
        }
    }
    let closing = if completed_session(as_of, Utc::now()) {
        match daily_history(&state, &ids, as_of, down, q.refresh).await {
            Ok(v) => v,
            Err(_) => {
                warnings.push("最近收盘资料暂未读到，请稍后刷新");
                Value::Null
            }
        }
    } else {
        Value::Null
    };
    let mut result = normalize(
        &json!({"direction":direction,"rank":rank,"quotes":quotes,"calendar":calendar,"history":history,"closing":closing}),
        Utc::now(),
    );
    if let Some(list) = result["warnings"].as_array_mut() {
        for warning in warnings {
            if !list.contains(&json!(warning)) {
                list.push(json!(warning));
            }
        }
    }
    if let Some(saved) = previous
        .as_ref()
        .and_then(|p| retain_previous(p, &result, Utc::now()))
    {
        return Ok(Json(saved));
    }
    if let Err(e) = crate::board_review::capture(&state, &result) {
        result["warnings"]
            .as_array_mut()
            .unwrap()
            .push(json!(e.message));
    }
    cache(&state, board_key, result.clone()).await;
    Ok(Json(result))
}
pub async fn snapshot(state: AppState) -> Result<Value, AppError> {
    board(State(state), Query(BoardQuery::default()))
        .await
        .map(|v| v.0)
}
pub fn routes() -> Router<crate::server::ServerState> {
    Router::new().route("/api/v1/limit-up", get(board))
}
