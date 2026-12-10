use crate::{
    analytics::{AnalysisInput, Bar},
    config::Config,
    error::AppError,
};
use chrono::{DateTime, Datelike, Duration, NaiveDate, Timelike, Utc, Weekday};
use futures_util::StreamExt;
use rust_decimal::Decimal;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{collections::HashMap, str::FromStr};

pub async fn bounded_json(response: reqwest::Response, max: usize) -> Result<Value, AppError> {
    let mut stream = response.bytes_stream();
    let mut bytes = Vec::new();
    while let Some(chunk) = stream.next().await {
        let chunk =
            chunk.map_err(|_| AppError::unavailable("market_stream_failed", "市场数据响应中断"))?;
        if bytes.len() + chunk.len() > max {
            return Err(AppError::unavailable(
                "market_response_too_large",
                "市场数据返回超过大小限制",
            ));
        }
        bytes.extend_from_slice(&chunk);
    }
    serde_json::from_slice(&bytes)
        .map_err(|_| AppError::unavailable("market_invalid_json", "市场数据源未返回有效JSON"))
}

pub(crate) async fn fetch(
    config: &Config,
    path: &str,
    query: &[(&str, String)],
) -> Result<Value, AppError> {
    crate::data_gateway::request(config, path, query, None).await
}

/// 免 Key 公开预览示例标的的标准中文名映射。
pub fn public_instrument_name(symbol: &str) -> &'static str {
    match symbol {
        "XSHG:000001" => "上证指数",
        "XSHE:399001" => "深证成指",
        "XSHE:399006" => "创业板指",
        "XSHG:600519" => "贵州茅台",
        "XSHE:300750" => "宁德时代",
        "XSHE:002594" => "比亚迪",
        "XSHG:601318" => "中国平安",
        "XSHG:600036" => "招商银行",
        "XSHG:688981" => "中芯国际",
        "XSHG:600276" => "恒瑞医药",
        "XSHE:300059" => "东方财富",
        _ => "",
    }
}

/// 判断标的资产类别（指数 / 场内 ETF / A 股个股）。
pub fn public_instrument_asset_class(symbol: &str) -> &'static str {
    if (symbol.starts_with("XSHG:000")
        && matches!(
            symbol,
            "XSHG:000001"
                | "XSHG:000300"
                | "XSHG:000016"
                | "XSHG:000905"
                | "XSHG:000852"
                | "XSHG:000688"
                | "XSHG:000985"
        ))
        || symbol.contains(":399")
    {
        "index"
    } else if symbol.starts_with("XSHG:51")
        || symbol.starts_with("XSHG:56")
        || symbol.starts_with("XSHG:58")
        || symbol.starts_with("XSHE:15")
    {
        "etf"
    } else {
        "equity"
    }
}

/// 将 `XSHG:600519` / `XSHE:300750` / `XBSE:920001` 转为专题接口标准 `600519.SH` 格式。
pub fn exchange_dot_symbol(symbol: &str) -> String {
    if let Some((ex, code)) = symbol.split_once(':') {
        let suffix = match ex {
            "XSHG" => "SH",
            "XSHE" => "SZ",
            "XBSE" => "BJ",
            other => other,
        };
        format!("{code}.{suffix}")
    } else {
        symbol.to_owned()
    }
}

/// 中国 A 股北京时间（UTC+8）交易时段快照。
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct CnMarketSession {
    /// `"pre_market"` | `"intraday"` | `"post_close"`
    pub session: String,
    pub bj_date: String,
    pub bj_time_hm: String,
    pub is_trading_day: bool,
}

/// 判断公历日期是否为周末或固定法定休市日。
pub fn is_cn_non_trading_date(d: NaiveDate) -> bool {
    if matches!(d.weekday(), Weekday::Sat | Weekday::Sun) {
        return true;
    }
    matches!((d.month(), d.day()), (1, 1) | (5, 1..=3) | (10, 1..=7))
}

/// 按北京时间（`Asia/Shanghai`, `UTC+8`）精确判定当前 A 股三时段状态：
/// - 盘前（`pre_market`）：交易日 `00:00:00–09:29:59`
/// - 盘中（`intraday`）：交易日 `09:30:00–14:59:59`
/// - 盘后（`post_close`）：交易日 `15:00:00–23:59:59` 及周末/休市日
pub fn classify_cn_market_session(now: DateTime<Utc>) -> CnMarketSession {
    let bj = now + Duration::hours(8);
    let date = bj.date_naive();
    let bj_date = date.format("%Y-%m-%d").to_string();
    let bj_time_hm = bj.format("%H:%M").to_string();
    if is_cn_non_trading_date(date) {
        return CnMarketSession {
            session: "post_close".into(),
            bj_date,
            bj_time_hm,
            is_trading_day: false,
        };
    }
    let sec_of_day = bj.hour() * 3600 + bj.minute() * 60 + bj.second();
    let session = if sec_of_day < 9 * 3600 + 30 * 60 {
        "pre_market"
    } else if sec_of_day < 15 * 3600 {
        "intraday"
    } else {
        "post_close"
    };
    CnMarketSession {
        session: session.into(),
        bj_date,
        bj_time_hm,
        is_trading_day: true,
    }
}

/// 日内分时最新有效点快照。
#[derive(Clone, Debug)]
pub struct IntradayTickPoint {
    pub price: Decimal,
    pub open: Option<Decimal>,
    pub high: Option<Decimal>,
    pub low: Option<Decimal>,
    pub volume: Option<Decimal>,
    pub time_hm: String,
    pub event_time: String,
}

fn bar_bj_date_str(bar: &Bar) -> String {
    DateTime::parse_from_rfc3339(&bar.event_time)
        .ok()
        .map(|dt| {
            (dt.with_timezone(&Utc) + Duration::hours(8))
                .date_naive()
                .format("%Y-%m-%d")
                .to_string()
        })
        .unwrap_or_else(|| {
            bar.event_time
                .get(..10)
                .unwrap_or(&bar.event_time)
                .to_owned()
        })
}

/// 纯函数：根据北京时间三时段状态机裁切已完成日线并生成带精确口径标识的报价快照（支持注入时钟做确定性单测）。
pub fn resolve_session_bars_and_quote(
    symbol: &str,
    raw_bars: Vec<Bar>,
    session_info: &CnMarketSession,
    intraday_tick: Option<&IntradayTickPoint>,
    currency: &str,
) -> (Vec<Bar>, Value) {
    let mut bars = raw_bars;
    bars.sort_by(|a, b| a.event_time.cmp(&b.event_time));
    bars.dedup_by(|a, b| bar_bj_date_str(a) == bar_bj_date_str(b));

    let today = session_info.bj_date.as_str();
    match session_info.session.as_str() {
        "pre_market" => {
            // 盘前：严格排除当日尚未开盘的占位 K 线，仅保留上一交易日及更早的完整收盘 K 线
            bars.retain(|b| bar_bj_date_str(b).as_str() < today);
            let Some(last) = bars.last() else {
                return (bars, Value::Null);
            };
            let as_of = bar_bj_date_str(last);
            let mut q = quote_from_bars(symbol, &bars, currency);
            q["trade_status"] = json!("盘前 · 上交易日收盘");
            q["market_session"] = json!("pre_market");
            q["price_basis"] = json!("prev_close");
            q["price_basis_label"] = json!(format!("盘前 · 上交易日收盘 {as_of}"));
            q["price_as_of"] = json!(as_of);
            q["price_degraded"] = json!(false);
            q["price_notice"] = json!("");
            (bars, q)
        }
        "intraday" => {
            // 盘中：历史日线基底排除当日未收盘不完整日 K，用于昨收与均线/波动率计算
            bars.retain(|b| bar_bj_date_str(b).as_str() < today);
            let prev_bar = bars.last();
            let prev_close = prev_bar.and_then(|b| Decimal::from_str(&b.close).ok());
            let prev_date = prev_bar
                .map(bar_bj_date_str)
                .unwrap_or_else(|| today.to_owned());

            if let Some(tick) = intraday_tick.filter(|t| t.price > Decimal::ZERO) {
                let (change, change_pct) = match prev_close {
                    Some(p) if p > Decimal::ZERO => {
                        let diff = tick.price - p;
                        let pct = (diff / p * Decimal::from(100)).round_dp(2);
                        (
                            json!(diff.round_dp(4).normalize().to_string()),
                            json!(pct.normalize().to_string()),
                        )
                    }
                    _ => (Value::Null, Value::Null),
                };
                let hm = if tick.time_hm.is_empty() {
                    session_info.bj_time_hm.as_str()
                } else {
                    tick.time_hm.as_str()
                };
                let px_str = tick.price.round_dp(4).normalize().to_string();
                let q = json!({
                    "instrument_id": symbol,
                    "event_time": tick.event_time,
                    "last_price": px_str,
                    "previous_close": prev_bar.map(|b| b.close.clone()),
                    "open": tick.open.map(|v| v.normalize().to_string()),
                    "high": tick.high.map(|v| v.normalize().to_string()),
                    "low": tick.low.map(|v| v.normalize().to_string()),
                    "change": change,
                    "change_percent": change_pct,
                    "trade_status": "盘中交易",
                    "currency": currency,
                    "market_session": "intraday",
                    "price_basis": "intraday",
                    "price_basis_label": format!("盘中日内 · {hm}"),
                    "price_as_of": format!("{today} {hm}"),
                    "price_degraded": false,
                    "price_notice": "",
                });
                (bars, q)
            } else {
                // 未配 Key 或未开通 intraday 模块：严禁伪造日内价，诚实回退上一交易日收盘并置降级标记
                let mut q = quote_from_bars(symbol, &bars, currency);
                if !q.is_null() {
                    q["trade_status"] = json!("上交易日收盘");
                    q["market_session"] = json!("intraday");
                    q["price_basis"] = json!("prev_close");
                    q["price_basis_label"] = json!(format!("盘中降级 · 上日收盘 {prev_date}"));
                    q["price_as_of"] = json!(prev_date.clone());
                    q["price_degraded"] = json!(true);
                    q["price_notice"] = json!(format!(
                        "未开通日内分时模块 · 暂用上交易日收盘（{prev_date}）"
                    ));
                }
                (bars, q)
            }
        }
        _ => {
            // 盘后（15:00–23:59:59 及周末/休市日）：完整保留当日/最近已收盘日 K，绝不误删 china_today！
            bars.retain(|b| bar_bj_date_str(b).as_str() <= today);
            let has_today_bar = bars
                .last()
                .is_some_and(|b| bar_bj_date_str(b).as_str() == today);

            // 15:00–15:30 日线尚未归档空窗兜底：若当日为交易日、日线尚未落库今日 K 线且拿到了当日尾盘分时快照
            if session_info.is_trading_day
                && !has_today_bar
                && let Some(tick) = intraday_tick.filter(|t| t.price > Decimal::ZERO)
            {
                let px_str = tick.price.round_dp(4).normalize().to_string();
                let open_str = tick
                    .open
                    .map(|v| v.normalize().to_string())
                    .unwrap_or_else(|| px_str.clone());
                let high_str = tick
                    .high
                    .map(|v| v.normalize().to_string())
                    .unwrap_or_else(|| px_str.clone());
                let low_str = tick
                    .low
                    .map(|v| v.normalize().to_string())
                    .unwrap_or_else(|| px_str.clone());
                let vol_str = tick
                    .volume
                    .map(|v| v.normalize().to_string())
                    .unwrap_or_else(|| "0".into());
                let adj = bars
                    .last()
                    .map(|b| b.adjustment.clone())
                    .unwrap_or_else(|| "raw".into());
                bars.push(Bar {
                    instrument_id: symbol.to_owned(),
                    event_time: format!("{today}T07:00:00Z"),
                    open: open_str,
                    high: high_str,
                    low: low_str,
                    close: px_str,
                    volume: vol_str,
                    adjustment: adj,
                    aggregation_source: "snapshot_derived".into(),
                    timeframe: "1d".into(),
                    suspended: false,
                });
                let mut q = quote_from_bars(symbol, &bars, currency);
                q["trade_status"] = json!("已收盘（分时尾盘快照）");
                q["market_session"] = json!("post_close");
                q["price_basis"] = json!("today_close");
                q["price_basis_label"] = json!(format!("当日收盘 · {today}"));
                q["price_as_of"] = json!(today);
                q["price_degraded"] = json!(false);
                q["price_notice"] = json!("当日日线归档中 · 已用 15:00 分时尾盘收盘快照补齐");
                return (bars, q);
            }

            let Some(last) = bars.last() else {
                return (bars, Value::Null);
            };
            let last_date = bar_bj_date_str(last);
            let mut q = quote_from_bars(symbol, &bars, currency);
            let (label, notice) = if session_info.is_trading_day && last_date == today {
                (format!("当日收盘 · {last_date}"), String::new())
            } else if !session_info.is_trading_day {
                (format!("最近收盘 · {last_date}"), String::new())
            } else {
                (
                    format!("最近收盘 · {last_date}"),
                    format!("当日日线尚未归档，当前为最近已归档交易日（{last_date}）收盘数据"),
                )
            };
            q["trade_status"] = json!("已收盘");
            q["market_session"] = json!("post_close");
            q["price_basis"] = json!("today_close");
            q["price_basis_label"] = json!(label);
            q["price_as_of"] = json!(last_date);
            q["price_degraded"] = json!(false);
            q["price_notice"] = json!(notice);
            (bars, q)
        }
    }
}

fn parse_any_decimal(row: &Value, keys: &[&str]) -> Option<Decimal> {
    for &k in keys {
        if let Some(v) = row.get(k) {
            if let Some(s) = v.as_str()
                && let Ok(d) = Decimal::from_str(s.trim())
            {
                return Some(d);
            }
            if let Some(n) = v.as_f64()
                && n.is_finite()
                && let Some(d) = Decimal::from_f64_retain(n)
            {
                return Some(d);
            }
        }
    }
    None
}

fn extract_tick_hm(row: &Value, bj_date: &str) -> (String, String) {
    for k in [
        "time",
        "tickTime",
        "ticktime",
        "tradeTime",
        "tradetime",
        "datetime",
        "eventTime",
        "event_time",
        "endTime",
        "endtime",
    ] {
        if let Some(raw) = row.get(k).and_then(Value::as_str) {
            let s = raw.trim();
            if s.is_empty() {
                continue;
            }
            if let Ok(dt) = DateTime::parse_from_rfc3339(s) {
                let bj = dt.with_timezone(&Utc) + Duration::hours(8);
                return (
                    bj.format("%H:%M").to_string(),
                    dt.with_timezone(&Utc).to_rfc3339(),
                );
            }
            // 提取形如 "2026-12-10 14:22:00" 或 "14:22:00" 或 "14:22" 或 "142200"
            if let Some(colon_pos) = s.find(':')
                && colon_pos >= 2
                && s.len() >= colon_pos + 3
            {
                let hh = &s[colon_pos - 2..colon_pos];
                let mm = &s[colon_pos + 1..colon_pos + 3];
                if hh.bytes().all(|b| b.is_ascii_digit()) && mm.bytes().all(|b| b.is_ascii_digit())
                {
                    let hm = format!("{hh}:{mm}");
                    let iso = format!("{bj_date}T{hh}:{mm}:00+08:00");
                    let utc_iso = DateTime::parse_from_rfc3339(&iso)
                        .map(|d| d.with_timezone(&Utc).to_rfc3339())
                        .unwrap_or(iso);
                    return (hm, utc_iso);
                }
            }
            if s.len() == 6 && s.bytes().all(|b| b.is_ascii_digit()) {
                let hh = &s[0..2];
                let mm = &s[2..4];
                let hm = format!("{hh}:{mm}");
                let iso = format!("{bj_date}T{hh}:{mm}:00+08:00");
                let utc_iso = DateTime::parse_from_rfc3339(&iso)
                    .map(|d| d.with_timezone(&Utc).to_rfc3339())
                    .unwrap_or(iso);
                return (hm, utc_iso);
            }
        }
    }
    let fallback_iso = format!("{bj_date}T15:00:00+08:00");
    let utc_iso = DateTime::parse_from_rfc3339(&fallback_iso)
        .map(|d| d.with_timezone(&Utc).to_rfc3339())
        .unwrap_or(fallback_iso);
    (String::new(), utc_iso)
}

/// 按资产类型调用现网已上线 `intraday` 模块分时接口提取最新一条有效分时快照。
/// 返回 `Ok(Some(tick))` 表示成功拿到有效分时点；`Ok(None)` 表示非交易时段或当日暂无分时行；`Err(e)` 表示未开通（403）或故障。
pub async fn fetch_intraday_latest_tick(
    config: &Config,
    symbol: &str,
    bj_date: &str,
) -> Result<Option<IntradayTickPoint>, AppError> {
    if config.market_key.is_none() {
        return Ok(None);
    }
    let asset = public_instrument_asset_class(symbol);
    let (op, obj_key) = match asset {
        "index" => ("AStockIndexTickQuote", "indexObject"),
        "etf" => ("FundShareTickQuote", "fundObject"),
        _ => ("AShareTickQuote", "stockObject"),
    };
    let dot_sym = exchange_dot_symbol(symbol);
    let body = json!({
        "parameters": {
            obj_key: [dot_sym],
            "endTime": bj_date,
            "pageNo": 1,
            "pageSize": 300
        }
    });
    let resp = crate::data_gateway::request(
        config,
        &format!("/v1/data/operations/{op}"),
        &[],
        Some(body),
    )
    .await?;
    let rows = crate::data_gateway::extract_rows(&resp)
        .cloned()
        .or_else(|| resp["data"].as_array().cloned())
        .unwrap_or_default();
    if rows.is_empty() {
        return Ok(None);
    }
    let mut best: Option<(String, IntradayTickPoint)> = None;
    let mut day_high: Option<Decimal> = None;
    let mut day_low: Option<Decimal> = None;
    let mut day_open: Option<Decimal> = None;
    for row in &rows {
        let Some(px) = parse_any_decimal(
            row,
            &[
                "price",
                "lastPrice",
                "last_price",
                "close",
                "closeprice",
                "closePrice",
                "currentPrice",
                "newPrice",
                "latestPrice",
                "latestprice",
            ],
        )
        .filter(|p| *p > Decimal::ZERO) else {
            continue;
        };
        if day_open.is_none() {
            day_open = parse_any_decimal(row, &["open", "openPrice", "openprice"]).or(Some(px));
        }
        day_high = Some(day_high.map_or(px, |h| h.max(px)));
        day_low = Some(day_low.map_or(px, |l| l.min(px)));
        let vol = parse_any_decimal(
            row,
            &["volume", "totalVolume", "totalvolume", "cumVolume", "vol"],
        );
        let (hm, evt) = extract_tick_hm(row, bj_date);
        let sort_key = if hm.is_empty() {
            "00:00".to_owned()
        } else {
            hm.clone()
        };
        let replace = match &best {
            None => true,
            Some((prev_k, _)) => sort_key >= *prev_k,
        };
        if replace {
            best = Some((
                sort_key,
                IntradayTickPoint {
                    price: px,
                    open: day_open,
                    high: day_high,
                    low: day_low,
                    volume: vol,
                    time_hm: hm,
                    event_time: evt,
                },
            ));
        }
    }
    Ok(best.map(|(_, mut pt)| {
        pt.open = pt.open.or(day_open);
        pt.high = day_high.or(pt.high);
        pt.low = day_low.or(pt.low);
        pt
    }))
}

/// 从 `/v1/public/instruments` 响应中兼容提取公开白名单标的数组（兼容纯字符串数组与对象数组）。
pub fn extract_public_instruments(raw: &Value) -> Vec<Value> {
    let arr = raw["data"]["instruments"]
        .as_array()
        .or_else(|| raw["data"].as_array())
        .or_else(|| raw["instruments"].as_array());
    arr.into_iter()
        .flatten()
        .filter_map(|item| {
            if let Some(sym) = item.as_str() {
                let mapped = public_instrument_name(sym);
                let name = if mapped.is_empty() { sym } else { mapped };
                return Some(json!({
                    "instrument_id": sym,
                    "symbol": sym,
                    "name": name,
                    "asset_class": public_instrument_asset_class(sym),
                    "currency": "CNY"
                }));
            }
            let sym = item["instrument_id"]
                .as_str()
                .or_else(|| item["symbol"].as_str())?;
            let mapped = public_instrument_name(sym);
            let name = item["name"]
                .as_str()
                .filter(|s| !s.trim().is_empty())
                .unwrap_or(if mapped.is_empty() { sym } else { mapped });
            let asset = item["asset_class"]
                .as_str()
                .filter(|s| matches!(*s, "equity" | "etf" | "index"))
                .unwrap_or_else(|| public_instrument_asset_class(sym));
            let currency = item["currency"].as_str().unwrap_or("CNY");
            Some(json!({
                "instrument_id": sym,
                "symbol": sym,
                "name": name,
                "asset_class": asset,
                "currency": currency
            }))
        })
        .collect()
}

fn value_decimal_str(v: &Value) -> Option<String> {
    match v {
        Value::String(s) if !s.trim().is_empty() => Some(s.trim().to_owned()),
        Value::Number(n) => Some(n.to_string()),
        _ => None,
    }
}

/// 从 `/v1/public/klines/daily` 响应中兼容提取公开日线 Bar 列表（兼容 `data.snapshot.bars` 与对象缺失默认字段）。
pub fn extract_public_bars(raw: &Value, symbol: &str) -> Vec<Bar> {
    let list = raw["data"]["snapshot"]["bars"]
        .as_array()
        .or_else(|| raw["data"]["bars"].as_array())
        .or_else(|| raw["snapshot"]["bars"].as_array())
        .or_else(|| raw["data"].as_array())
        .or_else(|| raw["bars"].as_array());
    list.into_iter()
        .flatten()
        .filter_map(|item| {
            let event_time = item["event_time"]
                .as_str()
                .filter(|s| !s.trim().is_empty())
                .map(str::to_owned)
                .or_else(|| {
                    item["trading_date"]
                        .as_str()
                        .filter(|s| !s.trim().is_empty())
                        .map(|d| format!("{d}T00:00:00Z"))
                })?;
            let open = value_decimal_str(&item["open"])?;
            let high = value_decimal_str(&item["high"])?;
            let low = value_decimal_str(&item["low"])?;
            let close = value_decimal_str(&item["close"])?;
            let volume = value_decimal_str(&item["volume"]).unwrap_or_else(|| "0".into());
            let instrument_id = item["instrument_id"]
                .as_str()
                .filter(|s| !s.trim().is_empty())
                .unwrap_or(symbol)
                .to_owned();
            let adjustment = item["adjustment"]
                .as_str()
                .filter(|s| matches!(*s, "raw" | "forward" | "backward"))
                .unwrap_or("raw")
                .to_owned();
            let aggregation_source = item["aggregation_source"]
                .as_str()
                .filter(|s| matches!(*s, "provider" | "daily_derived" | "snapshot_derived"))
                .unwrap_or("provider")
                .to_owned();
            let timeframe = item["timeframe"]
                .as_str()
                .filter(|s| !s.trim().is_empty())
                .unwrap_or("1d")
                .to_owned();
            let suspended = item["suspended"].as_bool().unwrap_or(false);
            Some(Bar {
                instrument_id,
                event_time,
                open,
                high,
                low,
                close,
                volume,
                adjustment,
                aggregation_source,
                timeframe,
                suspended,
            })
        })
        .collect()
}

pub async fn public_instruments(config: &Config) -> Result<Value, AppError> {
    fetch(config, "/v1/public/instruments", &[]).await
}

pub async fn public_daily_bars(config: &Config, symbol: &str) -> Result<Value, AppError> {
    fetch(
        config,
        "/v1/public/klines/daily",
        &[("symbol", symbol.to_owned())],
    )
    .await
}

/// 由公开日线最后两根收盘价计算最近收盘与涨跌幅（用于免 Key 首屏预览及收盘快照合成）。
pub fn quote_from_bars(symbol: &str, bars: &[Bar], currency: &str) -> Value {
    let Some(last) = bars.last() else {
        return Value::Null;
    };
    let close = Decimal::from_str(&last.close).ok();
    let prev_bar = if bars.len() >= 2 {
        Some(&bars[bars.len() - 2])
    } else {
        None
    };
    let prev = prev_bar.and_then(|b| Decimal::from_str(&b.close).ok());
    let (change, change_pct) = match (close, prev) {
        (Some(c), Some(p)) if p > Decimal::ZERO => {
            let diff = c - p;
            let pct = (diff / p * Decimal::from(100)).round_dp(2);
            (
                json!(diff.round_dp(4).normalize().to_string()),
                json!(pct.normalize().to_string()),
            )
        }
        _ => (Value::Null, Value::Null),
    };
    json!({
        "instrument_id": symbol,
        "event_time": last.event_time,
        "last_price": last.close,
        "previous_close": prev_bar.map(|b| b.close.clone()),
        "open": last.open,
        "high": last.high,
        "low": last.low,
        "change": change,
        "change_percent": change_pct,
        "trade_status": "公开预览收盘",
        "currency": currency,
    })
}

pub async fn input(
    config: &Config,
    symbol: &str,
    adjustment: &str,
) -> Result<AnalysisInput, AppError> {
    input_window(config, symbol, adjustment, 550).await
}

/// 收盘前取得的当日日线不能因为新的报价显示收盘就被当成完整日线。
pub fn bar_policy(quote: &Value, bars: &Value, now: chrono::DateTime<Utc>) -> Value {
    let today = (now + Duration::hours(8)).date_naive();
    let time = quote["event_time"]
        .as_str()
        .and_then(|s| chrono::DateTime::parse_from_rfc3339(s).ok())
        .map(|d| d.with_timezone(&Utc));
    let closed = quote["trade_status"]
        .as_str()
        .is_some_and(|s| s.contains("结束") || s.contains("收盘"))
        && time.is_some_and(|t| {
            (t + Duration::hours(8)).date_naive() == today && t <= now + Duration::minutes(5)
        });
    let has_today = bars["data"].as_array().into_iter().flatten().any(|b| {
        b["event_time"]
            .as_str()
            .and_then(|s| chrono::DateTime::parse_from_rfc3339(s).ok())
            .is_some_and(|t| (t.with_timezone(&Utc) + Duration::hours(8)).date_naive() == today)
    });
    let acquired = bars["local_data"]["acquired_at"]
        .as_str()
        .and_then(|s| chrono::DateTime::parse_from_rfc3339(s).ok())
        .map(|d| d.with_timezone(&Utc));
    let refresh = if closed && has_today && acquired.zip(time).is_none_or(|(a, t)| a < t) {
        time.map(|t| t.timestamp_millis())
    } else {
        None
    };
    json!({"closed_today":closed,"refresh_after":refresh})
}

async fn input_public_preview(
    config: &Config,
    symbol: &str,
    adjustment: &str,
) -> Result<AnalysisInput, AppError> {
    let instruments_raw = public_instruments(config).await?;
    let instruments = extract_public_instruments(&instruments_raw);
    let identity = instruments
        .iter()
        .find(|item| {
            item["instrument_id"].as_str() == Some(symbol)
                || item["symbol"].as_str() == Some(symbol)
        })
        .cloned()
        .ok_or_else(|| {
            AppError::new(
                axum::http::StatusCode::FORBIDDEN,
                "not_in_free_pool",
                "该标的不在免 Key 公开预览白名单内；请前往 https://spark-data.cn/auth?mode=signup 免费领取 API Key 解锁全市场直查",
            )
        })?;
    let bars_raw = public_daily_bars(config, symbol).await?;
    let mut bars = extract_public_bars(&bars_raw, symbol);
    bars.sort_by(|a, b| a.event_time.cmp(&b.event_time));
    bars.dedup_by(|a, b| a.event_time == b.event_time);
    let name = identity["name"].as_str().unwrap_or(symbol).to_owned();
    let asset = identity["asset_class"]
        .as_str()
        .filter(|s| matches!(*s, "equity" | "etf" | "index"))
        .unwrap_or_else(|| public_instrument_asset_class(symbol))
        .to_owned();
    let currency = identity["currency"].as_str().unwrap_or("CNY");
    let mut warnings = vec![
        "当前为免 Key 公开预览模式（展示示例标的近期不复权日线）。在设置页配置免费版 SparkData API Key（¥0）即可解锁全市场直查、实时快照与前/后复权。".to_owned(),
    ];
    if adjustment != "raw" {
        warnings.push("免 Key 公开预览仅提供不复权日线，已自动按 raw 展示。".to_owned());
    }
    let session_info = classify_cn_market_session(Utc::now());
    let (resolved_bars, quote) =
        resolve_session_bars_and_quote(symbol, bars, &session_info, None, currency);
    let sources = vec![
        json!({"kind": "public_instruments", "meta": instruments_raw["meta"]}),
        json!({"kind": "public_klines_daily", "meta": bars_raw["meta"]}),
    ];
    Ok(AnalysisInput {
        symbol: symbol.into(),
        name,
        asset_class: asset,
        adjustment: "raw".into(),
        generated_at: Utc::now().to_rfc3339(),
        bars: resolved_bars,
        quote,
        sources,
        warnings,
    })
}

/// 按北京时间（UTC+8）计算日线请求的 `[start, end)` UTC 时间范围与收盘后缓存失效阈值。
fn session_bar_window_bounds(
    now: DateTime<Utc>,
    session_info: &CnMarketSession,
    days: i64,
    force_refresh: bool,
) -> (String, String, Option<i64>) {
    let bj_today = NaiveDate::parse_from_str(&session_info.bj_date, "%Y-%m-%d")
        .unwrap_or_else(|_| (now + Duration::hours(8)).date_naive());
    let bj_today_start_utc = bj_today.and_hms_opt(0, 0, 0).unwrap().and_utc() - Duration::hours(8);
    let bj_tomorrow_start_utc = bj_today_start_utc + Duration::days(1);
    let end_utc = if session_info.session == "pre_market" {
        bj_today_start_utc
    } else {
        bj_tomorrow_start_utc
    };
    let start_utc = bj_today_start_utc - Duration::days(days.max(10));
    let min_refresh_ms = if force_refresh {
        Some(now.timestamp_millis().saturating_sub(2_000))
    } else if session_info.is_trading_day && session_info.session == "post_close" {
        // 交易日盘后（>= 15:00）：强制绕过当日 15:00 收盘之前写入的盘中旧日线缓存
        let bj_close_utc = bj_today_start_utc + Duration::hours(15);
        Some(bj_close_utc.timestamp_millis())
    } else {
        None
    };
    (start_utc.to_rfc3339(), end_utc.to_rfc3339(), min_refresh_ms)
}

pub async fn input_window(
    config: &Config,
    symbol: &str,
    adjustment: &str,
    days: i64,
) -> Result<AnalysisInput, AppError> {
    input_window_with_options(config, symbol, adjustment, days, Utc::now(), true, false).await
}

pub async fn input_window_with_options(
    config: &Config,
    symbol: &str,
    adjustment: &str,
    days: i64,
    now: DateTime<Utc>,
    intraday_allowed: bool,
    force_refresh: bool,
) -> Result<AnalysisInput, AppError> {
    if config.market_key.is_none() {
        return input_public_preview(config, symbol, adjustment).await;
    }
    let session_info = classify_cn_market_session(now);
    let (start, end, min_refresh_ms) =
        session_bar_window_bounds(now, &session_info, days, force_refresh);

    let instrument = fetch(config, &format!("/v1/instruments/{symbol}"), &[]).await?;
    let identity = &instrument["data"];
    if identity["instrument_id"] != symbol {
        return Err(AppError::unavailable(
            "identity_mismatch",
            "数据源返回的标的身份不一致",
        ));
    }
    let asset = identity["asset_class"].as_str().unwrap_or("");
    if !matches!(asset, "equity" | "etf" | "index") {
        return Err(AppError::bad(
            "unsupported_asset",
            "当前只支持股票、ETF、指数",
        ));
    }
    if asset != "equity" && adjustment != "raw" {
        return Err(AppError::bad(
            "adjustment_not_supported",
            "ETF和指数仅支持未复权",
        ));
    }
    let bar_args = [
        ("symbols", symbol.to_owned()),
        ("start", start),
        ("end", end),
        ("timeframe", "1d".into()),
        ("adjustment", adjustment.into()),
        ("sort", "asc".into()),
    ];
    let mut fetch_cfg = config.clone();
    if let Some(min_ms) = min_refresh_ms {
        fetch_cfg.refresh_after = fetch_cfg.refresh_after.max(min_ms);
    }
    let bars_response = fetch(&fetch_cfg, "/v1/market-data/bars", &bar_args).await?;
    let mut warnings = Vec::new();
    let raw_bars: Vec<Bar> = serde_json::from_value(bars_response["data"].clone())
        .map_err(|_| AppError::unavailable("bar_schema_mismatch", "数据源日线字段不符合契约"))?;

    let has_today_bar = raw_bars
        .iter()
        .any(|b| bar_bj_date_str(b) == session_info.bj_date);
    let need_intraday = intraday_allowed
        && (session_info.session == "intraday"
            || (session_info.is_trading_day
                && session_info.session == "post_close"
                && !has_today_bar));

    let tick_opt = if need_intraday {
        let mut tick_cfg = config.clone();
        if force_refresh {
            tick_cfg.refresh_after = tick_cfg
                .refresh_after
                .max(now.timestamp_millis().saturating_sub(2_000));
        }
        fetch_intraday_latest_tick(&tick_cfg, symbol, &session_info.bj_date)
            .await
            .unwrap_or_default()
    } else {
        None
    };

    let currency = identity["currency"].as_str().unwrap_or("CNY");
    let before_len = raw_bars.len();
    let (bars, quote) = resolve_session_bars_and_quote(
        symbol,
        raw_bars,
        &session_info,
        tick_opt.as_ref(),
        currency,
    );
    if session_info.session != "post_close" && bars.len() < before_len {
        warnings.push("盘前/盘中历史日线基底已排除尚未收盘的当日日K。".into());
    }
    if quote["price_degraded"].as_bool() == Some(true)
        && let Some(notice) = quote["price_notice"].as_str()
        && !notice.is_empty()
    {
        warnings.push(notice.to_owned());
    }
    let sources = vec![
        json!({"kind": "instrument", "meta": instrument["meta"]}),
        json!({"kind": "bars", "meta": bars_response["meta"]}),
    ];
    Ok(AnalysisInput {
        symbol: symbol.into(),
        name: identity["name"].as_str().unwrap_or(symbol).into(),
        asset_class: asset.into(),
        adjustment: adjustment.into(),
        generated_at: Utc::now().to_rfc3339(),
        bars,
        quote,
        sources,
        warnings,
    })
}

/// 统一北京时间分时段批量行情快照引擎（单批 `/v1/market-data/bars` + 盘中 `intraday` 分时叠加 + 免 Key 公开预览回退）。
/// 返回格式完全兼容旧 `quotes` 列表（`data: [...]`, `meta: {...}`）并附加 `market_session`, `price_basis`, `price_as_of`。
pub async fn fetch_quotes_via_session_bars(
    config: &Config,
    symbols: &[String],
    now: DateTime<Utc>,
    intraday_allowed: bool,
    force_refresh: bool,
) -> Result<Value, AppError> {
    let session_info = classify_cn_market_session(now);
    let mut unique_syms: Vec<String> = Vec::new();
    for s in symbols {
        let trimmed = s.trim();
        if !trimmed.is_empty() && !unique_syms.iter().any(|x| x == trimmed) {
            unique_syms.push(trimmed.to_owned());
        }
    }
    if unique_syms.is_empty() {
        return Ok(json!({
            "data": [],
            "meta": { "generated_at": now.to_rfc3339() },
            "market_session": session_info.session,
            "price_basis": if session_info.session == "pre_market" { "prev_close" } else if session_info.session == "intraday" { "intraday" } else { "today_close" },
            "price_as_of": session_info.bj_date,
        }));
    }

    // 1. 免 Key 公开预览模式
    if config.market_key.is_none() {
        let mut pub_cfg = config.clone();
        if force_refresh {
            pub_cfg.refresh_after = pub_cfg
                .refresh_after
                .max(now.timestamp_millis().saturating_sub(2_000));
        }
        let instruments_raw = public_instruments(&pub_cfg).await?;
        let pool = extract_public_instruments(&instruments_raw);
        let allowed: std::collections::BTreeSet<String> = pool
            .iter()
            .filter_map(|it| {
                it["instrument_id"]
                    .as_str()
                    .or_else(|| it["symbol"].as_str())
                    .map(str::to_owned)
            })
            .collect();
        let mut data_rows = Vec::new();
        for sym in &unique_syms {
            if !allowed.contains(sym) {
                continue;
            }
            if let Ok(raw) = public_daily_bars(&pub_cfg, sym).await {
                let bars = extract_public_bars(&raw, sym);
                let (_, q) = resolve_session_bars_and_quote(sym, bars, &session_info, None, "CNY");
                if !q.is_null() {
                    data_rows.push(q);
                }
            }
        }
        let sample_basis = data_rows
            .first()
            .and_then(|q| q["price_basis"].as_str())
            .unwrap_or(if session_info.session == "pre_market" {
                "prev_close"
            } else {
                "today_close"
            })
            .to_owned();
        let sample_as_of = data_rows
            .first()
            .and_then(|q| q["price_as_of"].as_str())
            .unwrap_or(&session_info.bj_date)
            .to_owned();
        return Ok(json!({
            "data": data_rows,
            "meta": {
                "generated_at": now.to_rfc3339(),
                "mode": "public_preview",
                "upstream_meta": instruments_raw["meta"],
            },
            "market_session": session_info.session,
            "price_basis": sample_basis,
            "price_as_of": sample_as_of,
        }));
    }

    // 2. 已配置 SparkData API Key：单批（每块最多 20 只，适配免费版单批上限）拉取 raw 不复权日线
    let (start, end, min_refresh_ms) =
        session_bar_window_bounds(now, &session_info, 16, force_refresh);
    let mut fetch_cfg = config.clone();
    if let Some(min_ms) = min_refresh_ms {
        fetch_cfg.refresh_after = fetch_cfg.refresh_after.max(min_ms);
    }

    let mut grouped_bars: HashMap<String, Vec<Bar>> = HashMap::new();
    let mut last_meta = json!({ "generated_at": now.to_rfc3339() });
    let mut first_fatal_err: Option<AppError> = None;

    for chunk in unique_syms.chunks(20) {
        let joined = chunk.join(",");
        let bar_args = [
            ("symbols", joined),
            ("start", start.clone()),
            ("end", end.clone()),
            ("timeframe", "1d".into()),
            ("adjustment", "raw".into()),
            ("sort", "asc".into()),
        ];
        match fetch(&fetch_cfg, "/v1/market-data/bars", &bar_args).await {
            Ok(resp) => {
                if resp["meta"].is_object() {
                    last_meta = resp["meta"].clone();
                    if last_meta["generated_at"].is_null() {
                        last_meta["generated_at"] = json!(now.to_rfc3339());
                    }
                }
                if let Ok(parsed) = serde_json::from_value::<Vec<Bar>>(resp["data"].clone()) {
                    for bar in parsed {
                        grouped_bars
                            .entry(bar.instrument_id.clone())
                            .or_default()
                            .push(bar);
                    }
                }
            }
            Err(e) if e.status.as_u16() == 400 && chunk.len() > 1 => {
                // 若单批中个别自录代码无效触发 400，逐只安全降级重试，避免单只异常阻断全池刷新
                for single in chunk {
                    let single_args = [
                        ("symbols", single.clone()),
                        ("start", start.clone()),
                        ("end", end.clone()),
                        ("timeframe", "1d".into()),
                        ("adjustment", "raw".into()),
                        ("sort", "asc".into()),
                    ];
                    if let Ok(resp) = fetch(&fetch_cfg, "/v1/market-data/bars", &single_args).await
                        && let Ok(parsed) = serde_json::from_value::<Vec<Bar>>(resp["data"].clone())
                    {
                        for bar in parsed {
                            grouped_bars
                                .entry(bar.instrument_id.clone())
                                .or_default()
                                .push(bar);
                        }
                    }
                }
            }
            Err(e) => {
                if first_fatal_err.is_none() {
                    first_fatal_err = Some(e);
                }
            }
        }
    }

    if grouped_bars.is_empty()
        && let Some(err) = first_fatal_err
    {
        return Err(err);
    }

    // 3. 若处于盘中（或交易日盘后日线尚未落库）且允许 intraday，按标的补充日内分时（遇 403 自动短路免重复请求）
    let mut can_try_intraday = intraday_allowed;
    let mut data_rows = Vec::with_capacity(unique_syms.len());
    for sym in &unique_syms {
        let sym_bars = grouped_bars.remove(sym).unwrap_or_default();
        if sym_bars.is_empty() {
            continue;
        }
        let has_today_bar = sym_bars
            .iter()
            .any(|b| bar_bj_date_str(b) == session_info.bj_date);
        let should_fetch_tick = can_try_intraday
            && (session_info.session == "intraday"
                || (session_info.is_trading_day
                    && session_info.session == "post_close"
                    && !has_today_bar));
        let tick_opt = if should_fetch_tick {
            match fetch_intraday_latest_tick(&fetch_cfg, sym, &session_info.bj_date).await {
                Ok(t) => t,
                Err(e)
                    if e.code == "market_feature_not_purchased"
                        || e.code == "market_http_403"
                        || e.status.as_u16() == 403 =>
                {
                    can_try_intraday = false;
                    None
                }
                Err(_) => None,
            }
        } else {
            None
        };
        let (_, q) =
            resolve_session_bars_and_quote(sym, sym_bars, &session_info, tick_opt.as_ref(), "CNY");
        if !q.is_null() {
            data_rows.push(q);
        }
    }

    if last_meta["generated_at"].is_null() {
        last_meta["generated_at"] = json!(now.to_rfc3339());
    }
    let summary_basis = data_rows
        .first()
        .and_then(|q| q["price_basis"].as_str())
        .unwrap_or(match session_info.session.as_str() {
            "pre_market" => "prev_close",
            "intraday" => "intraday",
            _ => "today_close",
        })
        .to_owned();
    let summary_as_of = data_rows
        .first()
        .and_then(|q| q["price_as_of"].as_str())
        .unwrap_or(&session_info.bj_date)
        .to_owned();

    Ok(json!({
        "data": data_rows,
        "meta": last_meta,
        "market_session": session_info.session,
        "price_basis": summary_basis,
        "price_as_of": summary_as_of,
    }))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::analytics;

    #[test]
    fn public_preview_parsers_match_live_api_payloads() {
        let instruments_raw = json!({
            "data": {
                "instruments": [
                    "XSHG:000001", "XSHE:399001", "XSHE:399006",
                    "XSHG:600519", "XSHE:300750", "XSHE:002594",
                    "XSHG:601318", "XSHG:600036", "XSHG:688981",
                    "XSHG:600276", "XSHE:300059"
                ]
            },
            "meta": {"request_id": "req-pub-inst"}
        });
        let list = extract_public_instruments(&instruments_raw);
        assert_eq!(list.len(), 11);
        assert_eq!(list[0]["instrument_id"], "XSHG:000001");
        assert_eq!(list[0]["name"], "上证指数");
        assert_eq!(list[0]["asset_class"], "index");
        assert_eq!(list[3]["instrument_id"], "XSHG:600519");
        assert_eq!(list[3]["name"], "贵州茅台");
        assert_eq!(list[3]["asset_class"], "equity");

        let bars_raw = json!({
            "data": {
                "snapshot": {
                    "as_of": "2026-09-07T00:00:00Z",
                    "bars": [
                        {
                            "close": "1310.00",
                            "event_time": "2026-09-03T00:00:00Z",
                            "high": "1320.00",
                            "low": "1290.00",
                            "open": "1300.00",
                            "suspended": false,
                            "trading_date": "2026-09-03",
                            "turnover": "5120000000",
                            "volume": "3900000"
                        },
                        {
                            "close": "1330",
                            "event_time": "2026-09-04T00:00:00Z",
                            "high": "1338.86",
                            "low": "1295.6",
                            "open": "1295.88",
                            "suspended": false,
                            "trading_date": "2026-09-04",
                            "turnover": "6022594729",
                            "volume": "4541564"
                        }
                    ]
                }
            },
            "meta": {"request_id": "req-pub-bars"}
        });
        let bars = extract_public_bars(&bars_raw, "XSHG:600519");
        assert_eq!(bars.len(), 2);
        assert_eq!(bars[1].instrument_id, "XSHG:600519");
        assert_eq!(bars[1].adjustment, "raw");
        assert_eq!(bars[1].aggregation_source, "provider");
        assert_eq!(bars[1].timeframe, "1d");
        assert_eq!(bars[1].close, "1330");

        let quote = quote_from_bars("XSHG:600519", &bars, "CNY");
        assert_eq!(quote["last_price"], "1330");
        assert_eq!(quote["change"], "20");
        assert_eq!(quote["change_percent"], "1.53");

        let input = AnalysisInput {
            symbol: "XSHG:600519".into(),
            name: "贵州茅台".into(),
            asset_class: "equity".into(),
            adjustment: "raw".into(),
            generated_at: "2026-09-08T00:00:00Z".into(),
            bars,
            quote,
            sources: vec![],
            warnings: vec![],
        };
        let analyzed = analytics::analyze(&input).expect("public bars should pass analytics");
        assert_eq!(analyzed["symbol"], "XSHG:600519");
        assert_eq!(analyzed["bars_count"], 2);
    }

    fn mk_bar(date: &str, open: &str, high: &str, low: &str, close: &str) -> Bar {
        Bar {
            instrument_id: "XSHG:600519".into(),
            event_time: format!("{date}T00:00:00Z"),
            open: open.into(),
            high: high.into(),
            low: low.into(),
            close: close.into(),
            volume: "3500000".into(),
            adjustment: "raw".into(),
            aggregation_source: "provider".into(),
            timeframe: "1d".into(),
            suspended: false,
        }
    }

    #[test]
    fn beijing_session_clock_and_four_windows_never_drop_post_close_today_bar() {
        use chrono::TimeZone;

        let sample_bars = vec![
            mk_bar("2026-12-08", "1500.00", "1512.00", "1495.00", "1510.00"),
            mk_bar("2026-12-09", "1510.00", "1525.00", "1506.00", "1520.00"),
            mk_bar("2026-12-10", "1522.00", "1555.00", "1518.00", "1550.40"),
        ];

        // 1) 北京时间 2026-12-10 08:30（UTC 00:30，周四盘前）：取上一交易日 12-09 收盘 1520.00
        let utc_pre = Utc.with_ymd_and_hms(2026, 12, 10, 0, 30, 0).unwrap();
        let sess_pre = classify_cn_market_session(utc_pre);
        assert_eq!(sess_pre.session, "pre_market");
        assert!(sess_pre.is_trading_day);
        let (bars_pre, q_pre) = resolve_session_bars_and_quote(
            "XSHG:600519",
            sample_bars.clone(),
            &sess_pre,
            None,
            "CNY",
        );
        assert_eq!(bars_pre.len(), 2);
        assert_eq!(q_pre["last_price"], "1520.00");
        assert_eq!(q_pre["price_basis"], "prev_close");
        assert_eq!(q_pre["price_as_of"], "2026-12-09");
        assert!(
            q_pre["price_basis_label"]
                .as_str()
                .unwrap()
                .contains("盘前 · 上交易日收盘 2026-12-09")
        );

        // 2a) 北京时间 2026-12-10 10:45（UTC 02:45，盘中已开通 intraday）：基底排除今日未完日 K，报价用日内分时对照昨收 1520 算涨跌幅
        let utc_intra = Utc.with_ymd_and_hms(2026, 12, 10, 2, 45, 0).unwrap();
        let sess_intra = classify_cn_market_session(utc_intra);
        assert_eq!(sess_intra.session, "intraday");
        let tick = IntradayTickPoint {
            price: Decimal::from_str("1535.20").unwrap(),
            open: Some(Decimal::from_str("1522.00").unwrap()),
            high: Some(Decimal::from_str("1538.00").unwrap()),
            low: Some(Decimal::from_str("1519.00").unwrap()),
            volume: Some(Decimal::from(1800000)),
            time_hm: "10:45".into(),
            event_time: "2026-12-10T02:45:00Z".into(),
        };
        let (bars_intra, q_intra) = resolve_session_bars_and_quote(
            "XSHG:600519",
            sample_bars.clone(),
            &sess_intra,
            Some(&tick),
            "CNY",
        );
        assert_eq!(bars_intra.len(), 2, "盘中历史日线基底必须排除未收盘当日日K");
        assert_eq!(q_intra["last_price"], "1535.2");
        assert_eq!(q_intra["change_percent"], "1");
        assert_eq!(q_intra["price_basis"], "intraday");
        assert_eq!(q_intra["price_degraded"], false);
        assert_eq!(q_intra["price_basis_label"], "盘中日内 · 10:45");

        // 2b) 北京时间 2026-12-10 10:45（盘中但未开通 intraday）：严禁伪造日内价，诚实回退 12-09 收盘并置 price_degraded=true
        let (bars_deg, q_deg) = resolve_session_bars_and_quote(
            "XSHG:600519",
            sample_bars.clone(),
            &sess_intra,
            None,
            "CNY",
        );
        assert_eq!(bars_deg.len(), 2);
        assert_eq!(q_deg["last_price"], "1520.00");
        assert_eq!(q_deg["price_basis"], "prev_close");
        assert_eq!(q_deg["price_degraded"], true);
        assert!(
            q_deg["price_notice"]
                .as_str()
                .unwrap()
                .contains("未开通日内分时模块")
        );

        // 3a) 北京时间 2026-12-10 15:10（UTC 07:10，盘后日线尚未落库但有 15:00 尾盘分时兜底）
        let utc_post_early = Utc.with_ymd_and_hms(2026, 12, 10, 7, 10, 0).unwrap();
        let sess_post_early = classify_cn_market_session(utc_post_early);
        assert_eq!(sess_post_early.session, "post_close");
        let close_tick = IntradayTickPoint {
            price: Decimal::from_str("1550.40").unwrap(),
            open: Some(Decimal::from_str("1522.00").unwrap()),
            high: Some(Decimal::from_str("1555.00").unwrap()),
            low: Some(Decimal::from_str("1518.00").unwrap()),
            volume: Some(Decimal::from(3500000)),
            time_hm: "15:00".into(),
            event_time: "2026-12-10T07:00:00Z".into(),
        };
        let (bars_fallback, q_fallback) = resolve_session_bars_and_quote(
            "XSHG:600519",
            sample_bars[..2].to_vec(),
            &sess_post_early,
            Some(&close_tick),
            "CNY",
        );
        assert_eq!(bars_fallback.len(), 3);
        assert_eq!(q_fallback["last_price"], "1550.4");
        assert_eq!(q_fallback["change_percent"], "2");
        assert_eq!(q_fallback["price_basis"], "today_close");

        // 3b) 北京时间 2026-12-10 17:20（UTC 09:20，盘后日线已归档）：绝不误删今日收盘日 K！
        let utc_post = Utc.with_ymd_and_hms(2026, 12, 10, 9, 20, 0).unwrap();
        let sess_post = classify_cn_market_session(utc_post);
        assert_eq!(sess_post.session, "post_close");
        let (_, _, refresh_ms) = session_bar_window_bounds(utc_post, &sess_post, 30, false);
        assert!(
            refresh_ms.is_some(),
            "交易日盘后采数必须携带 15:00 收盘后 refresh_after 阈值"
        );
        let (bars_post, q_post) = resolve_session_bars_and_quote(
            "XSHG:600519",
            sample_bars.clone(),
            &sess_post,
            None,
            "CNY",
        );
        assert_eq!(
            bars_post.len(),
            3,
            "盘后必须完整保留今日收盘日 K，绝不可误删"
        );
        assert_eq!(q_post["last_price"], "1550.40");
        assert_eq!(q_post["change_percent"], "2");
        assert_eq!(q_post["price_basis"], "today_close");
        assert_eq!(q_post["price_basis_label"], "当日收盘 · 2026-12-10");

        // 4) 北京时间 2026-12-12 14:00（UTC 06:00，周六休市日）：保留最近收盘日 K 并标注最近收盘
        let utc_sat = Utc.with_ymd_and_hms(2026, 12, 12, 6, 0, 0).unwrap();
        let sess_sat = classify_cn_market_session(utc_sat);
        assert_eq!(sess_sat.session, "post_close");
        assert!(!sess_sat.is_trading_day);
        let (bars_sat, q_sat) =
            resolve_session_bars_and_quote("XSHG:600519", sample_bars, &sess_sat, None, "CNY");
        assert_eq!(bars_sat.len(), 3);
        assert_eq!(q_sat["last_price"], "1550.40");
        assert_eq!(q_sat["price_basis"], "today_close");
        assert_eq!(q_sat["price_basis_label"], "最近收盘 · 2026-12-10");
    }
}
