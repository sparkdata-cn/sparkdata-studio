use crate::{
    analytics, config, error::AppError, industry_data, intelligence, market, screening,
    server::AppState, storage,
};
use axum::{
    Json, Router,
    extract::{Path, Query, State},
    routing::get,
};
use chrono::{DateTime, Duration, NaiveDate, Utc};
use rust_decimal::Decimal;
use serde::Deserialize;
use serde_json::{Value, json};
use std::{
    collections::{BTreeMap, BTreeSet},
    str::FromStr,
    time::Instant,
};

const INDICES: [(&str, &str); 4] = [
    ("XSHG:000001", "上证指数"),
    ("XSHG:000300", "沪深300"),
    ("XSHE:399001", "深证成指"),
    ("XSHE:399006", "创业板指"),
];
fn number(v: &Value) -> Option<Decimal> {
    match v {
        Value::String(s) => Decimal::from_str(s).ok(),
        Value::Number(n) => Decimal::from_str(&n.to_string()).ok(),
        _ => None,
    }
}
fn text(v: &Value) -> Option<String> {
    number(v).map(|n| n.normalize().to_string())
}
fn date(v: &Value) -> Option<String> {
    let s = v.as_str()?;
    NaiveDate::parse_from_str(s, "%Y%m%d")
        .or_else(|_| NaiveDate::parse_from_str(s, "%Y-%m-%d"))
        .ok()
        .map(|d| d.to_string())
}
pub(crate) fn watchlist(state: &AppState) -> Result<Vec<(String, String)>, AppError> {
    let path = state.config.data_dir.join("watchlist.json");
    if path.exists() {
        let raw = storage::read_json(&path)?;
        let items = raw["items"].as_array().ok_or_else(|| {
            AppError::unavailable("invalid_watchlist", "自选文件格式损坏，未替换成默认标的")
        })?;
        if items.len() > 100 {
            return Err(AppError::unavailable(
                "invalid_watchlist",
                "自选文件数量无效",
            ));
        }
        let mut seen = BTreeSet::new();
        let mut output = vec![];
        for item in items {
            let symbol = item["symbol"].as_str().unwrap_or("");
            let name = item["name"].as_str().unwrap_or("");
            if !analytics::valid_symbol(symbol)
                || name.trim().is_empty()
                || name.chars().count() > 40
                || !seen.insert(symbol.to_string())
            {
                return Err(AppError::unavailable(
                    "invalid_watchlist",
                    "自选文件内容无效，未忽略损坏记录",
                ));
            }
            output.push((symbol.to_string(), name.to_string()));
        }
        return Ok(output);
    }
    Ok(vec![
        ("XSHG:600519".into(), "贵州茅台".into()),
        ("XSHE:300750".into(), "宁德时代".into()),
        ("XSHE:002594".into(), "比亚迪".into()),
    ])
}
pub fn normalize_quotes(raw: &Value, symbols: &[(String, String)], now: DateTime<Utc>) -> Value {
    let rows = raw["data"].as_array();
    let items:Vec<_>=symbols.iter().map(|(symbol,name)|{
        let q=rows.and_then(|r|r.iter().find(|q|q["instrument_id"]==*symbol));
        let q=q.unwrap_or(&Value::Null);
        let price=number(&q["last_price"]).filter(|n|*n>Decimal::ZERO);
        let event=q["event_time"].as_str().and_then(|s|DateTime::parse_from_rfc3339(s).ok()).map(|t|t.with_timezone(&Utc));
        let status=if price.is_none()||event.is_none(){"unavailable"}else if event.is_some_and(|t|t>now+Duration::minutes(5)){"invalid_time"}else if event.is_some_and(|t|now-t>Duration::days(7)){"stale"}else{"available"};
        json!({"symbol":symbol,"name":name,"last_price":price.map(|p|p.normalize().to_string()),"change_percent":text(&q["change_percent"]),"event_time":q["event_time"],"trade_status":q["trade_status"],"status":status,"reason":if status=="available"{None}else{Some("报价缺失、时间无效或超过7个自然日；不填零")},"meta":raw["meta"]})
    }).collect();
    json!({"items":items,"as_of":raw["meta"]["generated_at"],"meta":raw["meta"],"warnings":[],"cache_hit":false})
}
async fn cache_get(state: &AppState, key: &str, seconds: u64) -> Option<Value> {
    state
        .hub_cache
        .lock()
        .await
        .get(key)
        .filter(|(t, _)| t.elapsed().as_secs() < seconds)
        .map(|(_, v)| {
            let mut v = v.clone();
            v["cache_hit"] = json!(true);
            v
        })
}
async fn cache_put(state: &AppState, key: String, value: &Value) {
    let mut cache = state.hub_cache.lock().await;
    if cache.len() > 128 {
        cache.clear()
    }
    cache.insert(key, (Instant::now(), value.clone()));
}
async fn public_quote_batch(
    state: &AppState,
    symbols: &[(String, String)],
) -> Result<Value, AppError> {
    let instruments_raw = market::public_instruments(&state.config).await?;
    let pool = market::extract_public_instruments(&instruments_raw);
    let allowed: BTreeMap<String, String> = pool
        .iter()
        .filter_map(|item| {
            let id = item["instrument_id"]
                .as_str()
                .or_else(|| item["symbol"].as_str())?
                .to_owned();
            let name = item["name"].as_str().unwrap_or(&id).to_owned();
            Some((id, name))
        })
        .collect();
    let mut items = Vec::with_capacity(symbols.len());
    for (symbol, name) in symbols {
        if !allowed.contains_key(symbol) {
            items.push(json!({
                "symbol": symbol,
                "name": name,
                "last_price": Value::Null,
                "change_percent": Value::Null,
                "event_time": Value::Null,
                "trade_status": "需免费Key",
                "status": "preview_locked",
                "reason": "免 Key 公开预览仅覆盖示例标的；配置免费 API Key 即可解锁全市场实时快照",
                "meta": instruments_raw["meta"]
            }));
            continue;
        }
        match market::public_daily_bars(&state.config, symbol).await {
            Ok(raw) => {
                let mut bars = market::extract_public_bars(&raw, symbol);
                bars.sort_by(|a, b| a.event_time.cmp(&b.event_time));
                bars.dedup_by(|a, b| a.event_time == b.event_time);
                let q = market::quote_from_bars(symbol, &bars, "CNY");
                let status = if q["last_price"].is_string() {
                    "available"
                } else {
                    "unavailable"
                };
                items.push(json!({
                    "symbol": symbol,
                    "name": allowed.get(symbol).map(String::as_str).unwrap_or(name),
                    "last_price": q["last_price"],
                    "change_percent": q["change_percent"],
                    "event_time": q["event_time"],
                    "trade_status": q["trade_status"],
                    "status": status,
                    "reason": if status == "available" { Value::Null } else { json!("公开预览日线为空") },
                    "meta": raw["meta"]
                }));
            }
            Err(e) => {
                items.push(json!({
                    "symbol": symbol,
                    "name": name,
                    "last_price": Value::Null,
                    "change_percent": Value::Null,
                    "event_time": Value::Null,
                    "trade_status": Value::Null,
                    "status": "unavailable",
                    "reason": e.message,
                    "meta": Value::Null
                }));
            }
        }
    }
    Ok(json!({
        "items": items,
        "as_of": Utc::now().to_rfc3339(),
        "mode": "public_preview",
        "warnings": [],
        "meta": instruments_raw["meta"],
        "cache_hit": false
    }))
}

async fn quote_batch(
    state: &AppState,
    symbols: &[(String, String)],
    refresh: bool,
) -> Result<Value, AppError> {
    if symbols.is_empty() {
        return Ok(json!({"items":[],"as_of":Utc::now().to_rfc3339(),"warnings":[],"meta":{}}));
    }
    if state.config.market_key.is_none() {
        return public_quote_batch(state, symbols).await;
    }
    let ids = symbols
        .iter()
        .map(|(s, _)| s.as_str())
        .collect::<Vec<_>>()
        .join(",");
    let key = format!("hub-quotes:{ids}");
    if !refresh && let Some(v) = cache_get(state, &key, 15).await {
        return Ok(v);
    }
    let raw = market::fetch(
        &state.config,
        "/v1/market-data/quotes/latest",
        &[("symbols", ids)],
    )
    .await?;
    let result = normalize_quotes(&raw, symbols, Utc::now());
    cache_put(state, key, &result).await;
    Ok(result)
}
#[derive(Deserialize, Default)]
#[serde(deny_unknown_fields)]
struct QuotesQuery {
    #[serde(default)]
    symbols: String,
    #[serde(default)]
    refresh: bool,
}

#[derive(Clone, Copy, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
enum SectorOrder {
    #[default]
    Gain,
    Loss,
}
impl SectorOrder {
    fn name(self) -> &'static str {
        match self {
            Self::Gain => "gain",
            Self::Loss => "loss",
        }
    }
    fn parameters(self) -> Value {
        // 线上字典已核对：涨跌幅→px_change_rate，升序→0，降序→1。
        json!({
            "sectorSortingField":"涨跌幅",
            "fieldSortingMethod":match self {Self::Gain=>"降序",Self::Loss=>"升序"},
            "pageNo":1,
            "pageSize":12,
        })
    }
}

#[derive(Deserialize, Default)]
#[serde(deny_unknown_fields)]
struct OverviewQuery {
    #[serde(default)]
    sector_order: SectorOrder,
    #[serde(default)]
    refresh: bool,
}
fn requested(state: &AppState, raw: &str) -> Result<Vec<(String, String)>, AppError> {
    let watch = watchlist(state)?;
    if raw.is_empty() {
        return Ok(watch);
    }
    let list: Vec<_> = raw.split(',').map(str::trim).collect();
    if list.is_empty()
        || list.len() > 100
        || list.iter().any(|s| !analytics::valid_symbol(s))
        || list.iter().collect::<BTreeSet<_>>().len() != list.len()
    {
        return Err(AppError::bad(
            "invalid_symbols",
            "请输入1至100只不重复的交易所限定代码",
        ));
    }
    let mut names: BTreeMap<String, String> = watch.into_iter().collect();
    for (s, n) in INDICES {
        names.insert(s.into(), n.into());
    }
    Ok(list
        .into_iter()
        .map(|s| (s.into(), names.get(s).cloned().unwrap_or_else(|| s.into())))
        .collect())
}
async fn quotes(
    State(state): State<AppState>,
    Query(q): Query<QuotesQuery>,
) -> Result<Json<Value>, AppError> {
    Ok(Json(
        quote_batch(&state, &requested(&state, &q.symbols)?, q.refresh).await?,
    ))
}

fn dated_status(as_of: Option<&str>, now: DateTime<Utc>) -> &'static str {
    let Some(day) = as_of.and_then(|s| NaiveDate::parse_from_str(s, "%Y-%m-%d").ok()) else {
        return "unavailable";
    };
    let today = (now + Duration::hours(8)).date_naive();
    if day > today {
        "invalid_time"
    } else if today.signed_duration_since(day).num_days() > 7 {
        "stale"
    } else {
        "available"
    }
}
fn nonnegative(v: &Value) -> Option<String> {
    number(v)
        .filter(|n| *n >= Decimal::ZERO)
        .map(|n| n.normalize().to_string())
}
pub fn normalize_overview(
    breadth: &Value,
    turnover: &Value,
    sectors: &Value,
    now: DateTime<Utc>,
) -> Value {
    let br = screening::operation_rows(breadth).unwrap_or_default();
    // 只汇总已实测的沪深市场；不把未匹配的市场代码或重复父级混入总数。
    let latest = br
        .iter()
        .filter(|r| matches!(r["secuMarketCode"].as_str(), Some("SH" | "SZ")))
        .filter_map(|r| date(&r["tradetime"]))
        .max();
    let mut markets = BTreeMap::new();
    let mut conflicts = BTreeSet::new();
    for r in &br {
        let code = r["secuMarketCode"].as_str().unwrap_or("");
        if matches!(code, "SH" | "SZ") && latest.is_some() && date(&r["tradetime"]) == latest {
            if markets.get(code).is_some_and(|prior| *prior != r) {
                conflicts.insert(code);
            }
            markets.entry(code).or_insert(r);
        }
    }
    for code in &conflicts {
        markets.remove(code);
    }
    let sum = |field: &str| -> Option<String> {
        if markets.is_empty() {
            return None;
        }
        let mut total = Decimal::ZERO;
        for r in markets.values() {
            let n = number(&r[field])?;
            if n < Decimal::ZERO || n.fract() != Decimal::ZERO {
                return None;
            }
            total = total.checked_add(n)?;
        }
        Some(total.normalize().to_string())
    };
    let values = [
        sum("upCount"),
        sum("downCount"),
        sum("flatCount"),
        sum("uplimitCount"),
        sum("downlimitCount"),
    ];
    let status = if markets.is_empty() {
        "unavailable"
    } else if markets.len() == 2 && values.iter().all(Option::is_some) {
        "available"
    } else {
        "partial"
    };
    let date_quality = dated_status(latest.as_deref(), now);
    let breadth = json!({"status":if status=="unavailable"||date_quality=="available"{status}else{date_quality},"data_status":status,"scope":"沪深两市（SH/SZ），不含北交所","rising":values[0],"falling":values[1],"flat":values[2],"limit_up":values[3],"limit_down":values[4],"as_of":latest,"time_precision":"date","markets":markets.keys().collect::<Vec<_>>(),"conflicting_markets":conflicts,"meta":breadth["meta"]});
    let tr = screening::operation_rows(turnover).unwrap_or_default();
    let last = tr.iter().max_by_key(|r| r["enddate"].as_str());
    let t = last.unwrap_or(&Value::Null);
    let history: Vec<_> = tr
        .iter()
        .map(|r| json!({"date":r["enddate"],"value":nonnegative(&r["hsjamount"]),"status":dated_status(r["enddate"].as_str(),now)}))
        .collect();
    let turnover = json!({"status":if nonnegative(&t["hsjamount"]).is_some(){dated_status(t["enddate"].as_str(),now)}else{"unavailable"},"value":nonnegative(&t["hsjamount"]),"unit":"亿元","scope":"沪深京成交额","as_of":t["enddate"],"time_precision":"date","history":history,"meta":turnover["meta"]});
    let rows = screening::operation_rows(sectors).unwrap_or_default();
    let sectors:Vec<_>=rows.iter().map(|r|json!({"id":r["prodCode"],"name":r["prodName"],"change_percent":text(&r["pxChangeRate"]),"as_of":date(&r["marketDate"]),"time_precision":"date","member_count":nonnegative(&r["memberCount"]),"status":if text(&r["pxChangeRate"]).is_none(){"unavailable"}else{dated_status(date(&r["marketDate"]).as_deref(),now)},"meta":sectors["meta"]})).collect();
    json!({"breadth":breadth,"turnover":turnover,"sectors":sectors})
}
async fn overview(
    State(state): State<AppState>,
    Query(q): Query<OverviewQuery>,
) -> Result<Json<Value>, AppError> {
    let watch = watchlist(&state)?;
    let key = format!(
        "hub-overview:{}:{}",
        q.sector_order.name(),
        serde_json::to_string(&watch).unwrap()
    );
    if !q.refresh
        && let Some(v) = cache_get(&state, &key, 60).await
    {
        return Ok(Json(v));
    }
    let indices = INDICES
        .iter()
        .map(|(s, n)| (s.to_string(), n.to_string()))
        .collect::<Vec<_>>();
    if state.config.market_key.is_none() {
        let preview_indices = vec![
            ("XSHG:000001".to_owned(), "上证指数".to_owned()),
            ("XSHE:399001".to_owned(), "深证成指".to_owned()),
            ("XSHE:399006".to_owned(), "创业板指".to_owned()),
        ];
        let (i, w, catalog_modules) = tokio::join!(
            public_quote_batch(&state, &preview_indices),
            public_quote_batch(&state, &watch),
            market::fetch(&state.config, "/v1/catalog/modules", &[])
        );
        let mut warnings = vec![];
        let i = i.unwrap_or_else(|e| {
            warnings.push(format!("公开指数预览：{}", e.message));
            json!({"items":[]})
        });
        let w = w.unwrap_or_else(|e| {
            warnings.push(format!("公开自选预览：{}", e.message));
            json!({"items":[]})
        });
        let modules = catalog_modules
            .ok()
            .map(|v| crate::agent_skills::normalize_catalog_modules(&v))
            .filter(|v| !v.is_empty())
            .unwrap_or_else(crate::agent_skills::fallback_modules);
        let value = json!({
            "mode": "public_preview",
            "preview_notice": "当前为免 Key 公开预览模式，已加载公开示例指数与自选近期日线及 8 大数据模块目录。在设置页填入免费版 SparkData API Key（¥0，20次/分、全市场直查、不限总次数）即可解锁实时行情、涨跌分布与全市场专题数据。",
            "signup_url": "https://spark-data.cn/auth?mode=signup",
            "indices": i["items"].as_array().cloned().unwrap_or_default(),
            "watchlist": w["items"].as_array().cloned().unwrap_or_default(),
            "breadth": {"status": "preview_locked", "scope": "配置免费 API Key 解锁全市场涨跌分布"},
            "turnover": {"status": "preview_locked", "unit": "亿元", "scope": "配置免费 API Key 解锁两市成交额", "history": []},
            "sectors": [],
            "catalog_modules": modules,
            "sector_order": q.sector_order.name(),
            "as_of": Utc::now().to_rfc3339(),
            "warnings": warnings,
            "cache_hit": false,
            "meta": {"source": "sparkdata_public_preview"}
        });
        cache_put(&state, key, &value).await;
        return Ok(Json(value));
    }
    let (i, w, b, t, s) = tokio::join!(
        quote_batch(&state, &indices, q.refresh),
        quote_batch(&state, &watch, q.refresh),
        screening::operation(
            &state.config,
            "MarketLimitUpDownCount",
            json!({"secuMarketCode":["SH","SZ"],"pageNo":1,"pageSize":20})
        ),
        screening::operation(
            &state.config,
            "MarketSectorTradeStats",
            json!({"pageNo":1,"pageSize":60})
        ),
        screening::operation(&state.config, "SectorRank", q.sector_order.parameters())
    );
    let mut warnings = vec![];
    let mut unpack = |name: &str, r: Result<Value, AppError>| {
        r.unwrap_or_else(|e| {
            warnings.push(format!("{name}：{} ({})", e.message, e.code));
            Value::Null
        })
    };
    let (i, w, b, t, s) = (
        unpack("指数", i),
        unpack("自选", w),
        unpack("涨跌面", b),
        unpack("成交额", t),
        unpack("板块", s),
    );
    let mut value = normalize_overview(&b, &t, &s, Utc::now());
    value["sector_order"] = json!(q.sector_order.name());
    value["sector_ranking"] = json!({
        "order":q.sector_order.name(),
        "operation":"SectorRank",
        "parameters":q.sector_order.parameters(),
        "limit":12,
        "returned":value["sectors"].as_array().map_or(0,Vec::len),
        "scope":match q.sector_order {
            SectorOrder::Gain=>"涨幅靠前的12个板块（当前返回范围）",
            SectorOrder::Loss=>"跌幅靠前的12个板块（当前返回范围）",
        },
        "meta":s["meta"],
    });
    for (name, block) in [
        ("涨跌面", &value["breadth"]),
        ("成交额", &value["turnover"]),
    ] {
        if block["status"] != "available" {
            warnings.push(format!(
                "{name}状态：{}；按各自来源日期与范围解读",
                block["status"].as_str().unwrap_or("unavailable")
            ));
        }
    }
    if value["sectors"]
        .as_array()
        .is_some_and(|rows| rows.iter().any(|r| r["status"] != "available"))
    {
        warnings.push("部分板块数据过期、时间无效或缺失".into());
    }
    value["indices"] = i["items"]
        .as_array()
        .cloned()
        .map(Value::Array)
        .unwrap_or(json!([]));
    value["watchlist"] = w["items"]
        .as_array()
        .cloned()
        .map(Value::Array)
        .unwrap_or(json!([]));
    value["as_of"] = json!(Utc::now().to_rfc3339());
    value["warnings"] = json!(warnings);
    value["cache_hit"] = json!(false);
    value["meta"] = json!({"source":"online_sparkdata","indices":i["meta"],"watchlist":w["meta"]});
    cache_put(&state, key, &value).await;
    Ok(Json(value))
}

pub(crate) fn industry_definitions() -> Value {
    serde_json::from_str(include_str!("../../../resources/industries.json"))
        .expect("行业研究框架JSON无效")
}
fn steps() -> Value {
    json!([{"id":"overview","title":"行业总览","purpose":"明确行业边界、发展阶段与证据缺口","inputs":["行业研报","公开资讯","分类与成分"]},{"id":"chain","title":"产业链与技术路线","purpose":"梳理环节、技术替代与价值来源","inputs":["产业链框架","公司披露","行业观点"]},{"id":"drivers","title":"需求与驱动","purpose":"区分已披露事实、假设与待证实的催化","inputs":["行业数据","政策","订单与产能披露"]},{"id":"risks","title":"风险与反证","purpose":"寻找冲突信息及可推翻结论的条件","inputs":["公告","来源冲突","历史阶段资料"]},{"id":"summary","title":"研究总结","purpose":"汇总已完成阶段与缺口，保留引用","inputs":["前序阶段","证据清单"]}])
}
async fn industries() -> Json<Value> {
    let mut data = industry_definitions();
    for item in data["items"].as_array_mut().unwrap() {
        item["stages"] = json!([
            "行业总览",
            "产业链与技术路线",
            "需求与驱动",
            "风险与反证",
            "研究总结"
        ]);
    }
    data["warnings"] = json!(["主题与产业链只是研究框架，不是已验证结论"]);
    Json(data)
}
fn canonical(raw: &str) -> Option<String> {
    if analytics::valid_symbol(raw) {
        return Some(raw.into());
    }
    let code = raw.split('.').next()?;
    let ex = if raw.ends_with(".SH") || raw.ends_with(".XSHG") || code.starts_with('6') {
        "XSHG"
    } else if raw.ends_with(".SZ")
        || raw.ends_with(".XSHE")
        || code.starts_with('0')
        || code.starts_with('3')
    {
        "XSHE"
    } else if code.starts_with('4') || code.starts_with('8') || code.starts_with('9') {
        "XBSE"
    } else {
        return None;
    };
    let s = format!("{ex}:{code}");
    analytics::valid_symbol(&s).then_some(s)
}
pub(crate) async fn industry_packet(state: &AppState, id: &str) -> Result<Value, AppError> {
    let definitions = industry_definitions();
    let mut d = definitions["items"]
        .as_array()
        .unwrap()
        .iter()
        .find(|r| r["id"] == id)
        .cloned()
        .ok_or_else(|| AppError::bad("industry_unknown", "行业主题不存在"))?;
    let key = format!("industry:v0.7:{id}");
    if let Some(v) = cache_get(state, &key, 300).await {
        return Ok(v);
    }
    let nq = intelligence::NewsQuery {
        source: "investment_news".into(),
        q: String::new(),
        industry: d["news_industry"].as_str().unwrap_or("all").into(),
        ..Default::default()
    };
    let sq = intelligence::NewsQuery {
        source: "sparkdata".into(),
        q: d["research_keyword"].as_str().unwrap_or("").into(),
        ..Default::default()
    };
    let (rss_news, spark_news, members, research_sources) = tokio::join!(
        intelligence::news_packet(state, nq),
        intelligence::news_packet(state, sq),
        industry_data::members(&state.config, &d["concepts"]),
        industry_data::load(&state.config, &d)
    );
    let mut notes = vec![format!(
        "当前研究主题对应数据源概念：{}；产业链分类：{}。这些分类与主题范围可能不同，具体关联以接口口径为准。",
        d["concepts"]
            .as_array()
            .unwrap()
            .iter()
            .filter_map(Value::as_str)
            .collect::<Vec<_>>()
            .join("、"),
        d["theme_chains"]
            .as_array()
            .unwrap()
            .iter()
            .filter_map(Value::as_str)
            .collect::<Vec<_>>()
            .join("、")
    )];
    let mut warnings = vec![];
    let mut data_gaps = vec![];
    let mut articles = Vec::new();
    for news in [spark_news, rss_news] {
        match news {
            Ok(n) => {
                articles.extend(n["items"].as_array().into_iter().flatten().cloned());
                for w in n["warnings"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(Value::as_str)
                {
                    notes.push(w.to_owned());
                }
            }
            Err(e) => warnings.push(format!("资讯：{}", e.message)),
        }
    }
    let mut seen_news = BTreeSet::new();
    articles.retain(|item| {
        item["id"]
            .as_str()
            .is_some_and(|id| seen_news.insert(id.to_owned()))
    });
    d["news"] = json!(articles);
    d["news_scope"] = json!({"sparkdata_keyword":d["research_keyword"],"rss_industry":d["news_industry"],"notice":"海外RSS是相关大行业范围，逐篇相关性仍需核验"});
    notes.push("海外RSS是相关大行业的补充线索，不能把每篇文章都视为本主题的直接证据".into());
    let member_rows = members["rows"].as_array().cloned().unwrap_or_default();
    let pairs = normalize_members(&member_rows);
    let invalid = member_rows
        .iter()
        .filter(|r| normalize_members(std::slice::from_ref(*r)).is_empty())
        .count();
    let complete = members["complete"] == true && invalid == 0 && !pairs.is_empty();
    if !complete {
        data_gaps.push(json!({"operation":"ConceptConstituentStocks","reason_code":"members_incomplete","message":members["error"].as_str().unwrap_or("成分范围未完整取得或含无法识别的记录")}));
    }
    let mut constituents = Vec::new();
    let mut quote_errors = false;
    // 小批次并行取价，避免个别慢批次阻塞整页；失败批次仍保留成员身份。
    for group in pairs.chunks(150) {
        let replies = futures_util::future::join_all(
            group
                .chunks(50)
                .map(|chunk| quote_batch(state, chunk, false)),
        )
        .await;
        for (chunk, reply) in group.chunks(50).zip(replies) {
            match reply {
                Ok(value) => {
                    constituents.extend(value["items"].as_array().into_iter().flatten().cloned())
                }
                Err(error) => {
                    quote_errors = true;
                    warnings.push(format!("部分成分报价：{}", error.message));
                    constituents.extend(chunk.iter().map(|(symbol,name)|json!({"symbol":symbol,"name":name,"last_price":null,"change_percent":null,"event_time":null,"status":"unavailable","reason":error.message})));
                }
            }
        }
    }
    let quoted = constituents
        .iter()
        .filter(|r| r["status"] == "available")
        .count();
    if quoted < pairs.len() {
        notes.push(format!(
            "{}只成员尚无有效最新报价；成员身份仍保留，缺价不填零",
            pairs.len() - quoted
        ));
    }
    d["constituents"] = json!(constituents);
    d["coverage"] = json!({"status":if complete{"available"}else if pairs.is_empty(){"unavailable"}else{"partial"},
        "scope":"所选数据源概念的分页A股成分；不冒充完整产业链公司集合",
        "message":format!("已读{}条成分记录，识别{}只不重复A股，{}只报价可用{}",member_rows.len(),pairs.len(),quoted,if complete{"，所选概念成员已取全"}else{"，仍有成分待核对"}),
        "returned":member_rows.len(),"identified":pairs.len(),"expected":members["total"],"quoted":quoted,"complete":complete});
    d["constituents_meta"] = members["meta"].clone();
    if let Some(chain) = research_sources
        .iter()
        .find(|s| s["operation"] == "ThemeChainList" && s["status"] == "available")
    {
        d["chain"] = chain["rows"].clone();
        d["chain_source"] = json!("online_sparkdata");
    } else {
        d["chain_source"] = json!("project_research_framework");
        notes.push("产业链暂时展示研究框架，尚未作为核验事实".into());
    }
    d["research_sources"] = json!(research_sources);
    d["data_gaps"] = json!(data_gaps);
    d["source_notes"] = json!(notes);
    d["workflow"] = steps();
    d["warnings"] = json!(warnings);
    d["as_of"] = json!(Utc::now().to_rfc3339());
    if complete
        && !quote_errors
        && research_sources
            .iter()
            .all(|source| source["status"] != "unavailable")
    {
        cache_put(state, key, &d).await;
    }
    Ok(d)
}
pub fn normalize_members(rows: &[Value]) -> Vec<(String, String)> {
    // ConceptConstituentStocks使用小写stockcode/stockname，不与行业成员字段混用。
    let mut seen = BTreeSet::new();
    rows.iter()
        .filter_map(|r| {
            let code = r["stockcode"].as_str()?;
            let symbol = canonical(code)?;
            if !seen.insert(symbol.clone()) {
                return None;
            }
            Some((symbol, r["stockname"].as_str().unwrap_or(code).to_string()))
        })
        .collect()
}
async fn industry(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    Ok(Json(industry_packet(&state, &id).await?))
}
async fn saved_snapshots(State(state): State<AppState>) -> Result<Json<Value>, AppError> {
    let dir = state.config.data_dir.join("watch-snapshots");
    Ok(Json(
        json!({"items":if dir.exists(){storage::list(&dir,false)?}else{vec![]}}),
    ))
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct SaveWatch {
    symbols: Vec<String>,
}
async fn save_snapshot(
    State(state): State<AppState>,
    Json(input): Json<SaveWatch>,
) -> Result<Json<Value>, AppError> {
    if input.symbols.is_empty() {
        return Err(AppError::bad("invalid_symbols", "请选择至少一个标的"));
    }
    let pairs = requested(&state, &input.symbols.join(","))?;
    let data = quote_batch(&state, &pairs, true).await?;
    let id = uuid::Uuid::new_v4().simple().to_string();
    let now = Utc::now().to_rfc3339();
    let value = json!({"id":id,"saved_at":now,"generated_at":now,"as_of":data["as_of"],"items":data["items"],"meta":data["meta"],"scope":"explicit_watchlist","notice":"只保存当前已取得的行情快照，不补造盘中历史或逐笔成交"});
    let dir = state.config.data_dir.join("watch-snapshots");
    config::private_dir(&dir)
        .map_err(|_| AppError::unavailable("storage_failed", "无法创建快照目录"))?;
    storage::write_json(&dir.join(format!("{id}.json")), &value)?;
    Ok(Json(value))
}
pub fn sector_query(id: &str, name: &str) -> Value {
    let code = id.strip_suffix(".XBHS").unwrap_or(id);
    // 编码来自线上字典及StockBelongIndustry核验；最终还须核对返回名称。
    let (operation, lookup) = if id == "003711.XBHS" && name == "券商" {
        ("ConceptSectorConstituentRank", "15020004".to_string())
    } else if code.starts_with("GN") {
        ("ConceptSectorConstituentRank", name.to_string())
    } else if code.len() == 6 && code.bytes().all(|b| b.is_ascii_digit()) && !code.starts_with('0')
    {
        let level = if code.ends_with("0000") {
            1
        } else if code.ends_with("00") {
            2
        } else {
            3
        };
        (
            "IndustrySectorConstituentRank",
            format!("38-{level}-{code}"),
        )
    } else if code.len() == 6
        && code.is_ascii()
        && code.as_bytes()[0].is_ascii_uppercase()
        && code[1..3].bytes().all(|b| b.is_ascii_digit())
        && code.ends_with("000")
    {
        (
            "IndustrySectorConstituentRank",
            format!("22-2-{}", &code[..3]),
        )
    } else {
        ("IndustrySectorConstituentRank", name.to_string())
    };
    json!({"operation":operation,"sector_code":lookup,"expected_name":name})
}

// 以展示中的板块名精确查行业字典，不把行情板块代码当成行业字典代码。
async fn sector_members(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    if id.len() > 40 || !id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'.') {
        return Err(AppError::bad("invalid_sector", "板块无效，请刷新后重试"));
    }
    let cache_key = format!("sector-members:{id}");
    if let Some(value) = cache_get(&state, &cache_key, 300).await {
        return Ok(Json(value));
    }
    let raw = screening::operation(
        &state.config,
        "SectorRank",
        json!({"sectorSortingField":"涨跌幅","fieldSortingMethod":"降序","pageNo":1,"pageSize":100}),
    )
    .await?;
    let mut rows = screening::operation_rows(&raw)?;
    if !rows.iter().any(|row| row["prodCode"] == id) {
        // 跌幅榜成员可能不在涨幅前100；补查相同来源的另一端，仍按ID和名称精确匹配。
        let falling = screening::operation(
            &state.config,
            "SectorRank",
            json!({"sectorSortingField":"涨跌幅","fieldSortingMethod":"升序","pageNo":1,"pageSize":100}),
        )
        .await?;
        rows.extend(screening::operation_rows(&falling)?);
    }
    let sector = rows
        .iter()
        .find(|r| r["prodCode"] == id)
        .ok_or_else(|| AppError::bad("unknown_sector", "这个板块已不在当前榜单，请刷新后重试"))?;
    let name = sector["prodName"]
        .as_str()
        .ok_or_else(|| AppError::unavailable("invalid_sector", "板块名称暂缺"))?;
    let query = sector_query(&id, name);
    let op = query["operation"].as_str().unwrap();
    let value = screening::operation(
        &state.config,
        op,
        json!({"sectorCode":query["sector_code"],"pageNo":1,"pageSize":30}),
    )
    .await?;
    if !value["data"]["enum_resolutions"]
        .as_array()
        .is_some_and(|r| {
            r.iter()
                .any(|x| x["field"] == "sectorCode" && x["caption"] == name)
        })
    {
        return Err(AppError::unavailable(
            "sector_identity_unverified",
            "暂时无法确认这个板块的股票范围",
        ));
    }
    let source_rows = screening::operation_rows(&value)?;
    let now = Utc::now();
    let items:Vec<_>=source_rows.iter().filter_map(|r| {
        let symbol=canonical(r["prodCode"].as_str()?)?;
        let as_of=date(&r["marketDate"]);
        Some(json!({"symbol":symbol,"name":r["prodName"],"last_price":text(&r["lastPx"]),"change_percent":text(&r["pxChangeRate"]),"as_of":as_of,"event_time":as_of,"status":if text(&r["pxChangeRate"]).is_none(){"unavailable"}else{dated_status(as_of.as_deref(),now)},"subtitle":as_of,"source":"sparkdata","meta":value["meta"]}))
    }).collect();
    let result = json!({"id":id,"name":name,"items":items,"returned":source_rows.len(),"shown":items.len(),"total":crate::data_gateway::extract_total(&value),"notice":"展示返回的前30只股票，红涨绿跌；并非完整板块，也不代表投资建议。","operation":op,"resolved_sector":query,"meta":value["meta"]});
    cache_put(&state, cache_key, &result).await;
    Ok(Json(result))
}
pub(crate) fn routes() -> Router<crate::server::ServerState> {
    Router::new()
        .route("/api/v1/hub/overview", get(overview))
        .route("/api/v1/hub/quotes", get(quotes))
        .route("/api/v1/hub/sectors/{id}", get(sector_members))
        .route(
            "/api/v1/hub/watch-snapshots",
            get(saved_snapshots).post(save_snapshot),
        )
        .route("/api/v1/industries", get(industries))
        .route("/api/v1/industries/{id}", get(industry))
}

/// Agent只读取固定公开市场范围，不附加本机自选或账户。
pub(crate) async fn agent_market_summary(state: &AppState) -> Result<Value, AppError> {
    let symbols = INDICES
        .iter()
        .map(|(s, n)| (s.to_string(), n.to_string()))
        .collect::<Vec<_>>();
    let (quotes, breadth, turnover, sectors) = tokio::join!(
        quote_batch(state, &symbols, false),
        screening::operation(
            &state.config,
            "MarketLimitUpDownCount",
            json!({"secuMarketCode":["SH","SZ"],"pageNo":1,"pageSize":20})
        ),
        screening::operation(
            &state.config,
            "MarketSectorTradeStats",
            json!({"pageNo":1,"pageSize":60})
        ),
        screening::operation(&state.config, "SectorRank", SectorOrder::Gain.parameters())
    );
    let mut gaps = vec![];
    let mut unwrap = |name: &str, r: Result<Value, AppError>| {
        r.unwrap_or_else(|e| {
            gaps.push(format!("{name}: {}", e.message));
            Value::Null
        })
    };
    let q = unwrap("指数", quotes);
    let b = unwrap("涨跌分布", breadth);
    let t = unwrap("成交额", turnover);
    let s = unwrap("板块", sectors);
    let mut result = normalize_overview(&b, &t, &s, Utc::now());
    result["indices"] = q["items"].clone();
    result["gaps"] = json!(gaps);
    result["source"] = json!("SparkData");
    Ok(result)
}
