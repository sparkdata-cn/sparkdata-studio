use crate::{
    analytics::{AnalysisInput, Bar},
    config::Config,
    error::AppError,
};
use chrono::{Duration, Utc};
use futures_util::StreamExt;
use rust_decimal::Decimal;
use serde_json::{Value, json};
use std::str::FromStr;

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

/// 判断公开预览标的资产类别。
pub fn public_instrument_asset_class(symbol: &str) -> &'static str {
    if symbol.ends_with(":000001") && symbol.starts_with("XSHG:")
        || symbol.ends_with(":000300") && symbol.starts_with("XSHG:")
        || symbol.contains(":399")
    {
        "index"
    } else if symbol.starts_with("XSHG:51") || symbol.starts_with("XSHE:15") {
        "etf"
    } else {
        "equity"
    }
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

/// 由公开日线最后两根收盘价计算最近收盘与涨跌幅（用于免 Key 首屏预览）。
pub fn quote_from_bars(symbol: &str, bars: &[Bar], currency: &str) -> Value {
    let Some(last) = bars.last() else {
        return Value::Null;
    };
    let close = Decimal::from_str(&last.close).ok();
    let prev = if bars.len() >= 2 {
        Decimal::from_str(&bars[bars.len() - 2].close).ok()
    } else {
        None
    };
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
    let quote = quote_from_bars(symbol, &bars, currency);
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
        bars,
        quote,
        sources,
        warnings,
    })
}

pub async fn input_window(
    config: &Config,
    symbol: &str,
    adjustment: &str,
    days: i64,
) -> Result<AnalysisInput, AppError> {
    if config.market_key.is_none() {
        return input_public_preview(config, symbol, adjustment).await;
    }
    let now = Utc::now();
    let end = (now.date_naive() + Duration::days(1))
        .and_hms_opt(0, 0, 0)
        .unwrap()
        .and_utc()
        .to_rfc3339();
    let start = (now - Duration::days(days))
        .date_naive()
        .and_hms_opt(0, 0, 0)
        .unwrap()
        .and_utc()
        .to_rfc3339();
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
    let quote_args = [("symbols", symbol.to_owned())];
    let bar_args = [
        ("symbols", symbol.to_owned()),
        ("start", start),
        ("end", end),
        ("timeframe", "1d".into()),
        ("adjustment", adjustment.into()),
        ("sort", "asc".into()),
    ];
    let (quote_result, bars_result) = tokio::join!(
        fetch(config, "/v1/market-data/quotes/latest", &quote_args),
        fetch(config, "/v1/market-data/bars", &bar_args)
    );
    let mut bars_response = bars_result?;
    let mut warnings = Vec::new();
    let quote_response = match quote_result {
        Ok(v) => v,
        Err(e) => {
            warnings.push(format!("最新快照不可用：{}", e.code));
            json!({"data":[],"meta":{}})
        }
    };
    let quote = quote_response["data"]
        .as_array()
        .and_then(|items| items.iter().find(|q| q["instrument_id"] == symbol))
        .cloned()
        .unwrap_or(Value::Null);
    let policy = bar_policy(&quote, &bars_response, now);
    if let Some(minimum) = policy["refresh_after"].as_i64() {
        let mut fresh = config.clone();
        fresh.refresh_after = fresh.refresh_after.max(minimum);
        match fetch(&fresh, "/v1/market-data/bars", &bar_args).await {
            Ok(value) => bars_response = value,
            Err(_) => warnings
                .push("日线缓存取得于收盘之前，更新尚未确认；暂时仅使用此前已完成日线。".into()),
        }
    }
    let policy = bar_policy(&quote, &bars_response, now);
    let closed = policy["closed_today"] == true && policy["refresh_after"].is_null();
    let mut bars: Vec<Bar> = serde_json::from_value(bars_response["data"].clone())
        .map_err(|_| AppError::unavailable("bar_schema_mismatch", "数据源日线字段不符合契约"))?;
    let china_today = (now + Duration::hours(8)).date_naive();
    if !closed {
        let before = bars.len();
        bars.retain(|b| {
            !chrono::DateTime::parse_from_rfc3339(&b.event_time).is_ok_and(|t| {
                (t.with_timezone(&Utc) + Duration::hours(8)).date_naive() == china_today
            })
        });
        if bars.len() != before {
            warnings.push("已排除尚未确认收盘的当日日K。".into());
        }
    }
    let sources = vec![
        json!({"kind":"instrument","meta":instrument["meta"]}),
        json!({"kind":"quote","meta":quote_response["meta"]}),
        json!({"kind":"bars","meta":bars_response["meta"]}),
    ];
    Ok(AnalysisInput {
        symbol: symbol.into(),
        name: identity["name"].as_str().unwrap_or(symbol).into(),
        asset_class: asset.into(),
        adjustment: adjustment.into(),
        generated_at: Utc::now().to_rfc3339(),
        bars,
        quote: json!({
            "instrument_id":quote["instrument_id"],"event_time":quote["event_time"],"last_price":quote["last_price"],
            "change":quote["change"],"change_percent":quote["change_percent"],"trade_status":quote["trade_status"],"currency":identity["currency"]
        }),
        sources,
        warnings,
    })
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
}
