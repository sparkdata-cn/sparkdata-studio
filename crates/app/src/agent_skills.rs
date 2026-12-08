//! 内置技能与动态公开市场数据目录发现。
//! 运行时通过 `GET https://spark-data.cn/v1/catalog/*` 动态发现已上线模块与接口，
//! 并在离线环境下提供精简的 8 大模块公开业务兜底。
use crate::{error::AppError, screening, server::AppState};
use serde::Deserialize;
use serde_json::{Value, json};
use sparkdata_harness::Skill;
use std::collections::HashMap;
use std::sync::{OnceLock, RwLock};

pub const BUILTIN: &[Skill] = &[
    Skill {
        id: "app-workspace",
        title: "应用与文件助手",
        version: "1.0",
        instructions: include_str!("../../../resources/skills/app-workspace/SKILL.md"),
    },
    Skill {
        id: "watch",
        title: "盯盘提醒与Webhook推送",
        version: "2.0",
        instructions: include_str!("../../../resources/skills/watch/SKILL.md"),
    },
    Skill {
        id: "research",
        title: "股票与市场研究",
        version: "3.1",
        instructions: include_str!("../../../resources/skills/research/SKILL.md"),
    },
    Skill {
        id: "memory",
        title: "本机偏好记忆",
        version: "2.0",
        instructions: include_str!("../../../resources/skills/memory/SKILL.md"),
    },
    Skill {
        id: "sparkdata-market-data",
        title: "SparkData市场数据",
        version: "3.0",
        instructions: include_str!("../../../resources/skills/sparkdata-market-data/SKILL.md"),
    },
];

/// 运行时动态目录内存缓存（由 `/v1/catalog/modules` 与 `/v1/catalog/operations?sale_status=on_sale` 填充）。
struct LiveCatalogCache {
    modules: Vec<Value>,
    operations: Vec<Value>,
    contracts: HashMap<String, Value>,
    total_count: usize,
    source: String,
}

fn live_cache() -> &'static RwLock<LiveCatalogCache> {
    static CACHE: OnceLock<RwLock<LiveCatalogCache>> = OnceLock::new();
    CACHE.get_or_init(|| {
        RwLock::new(LiveCatalogCache {
            modules: fallback_modules(),
            operations: fallback_operations(),
            contracts: HashMap::new(),
            total_count: 197,
            source: "fallback_public_summary".into(),
        })
    })
}

/// 标准公开 8 大在售模块代码到现网官方中文名映射（1:1 对齐 `/v1/billing/pricing`）。
pub fn module_name_zh(code: &str) -> Option<&'static str> {
    match code {
        "basic" | "base" => Some("基础行情"),
        "financial" => Some("财务与基本面"),
        "index_sector" | "index" => Some("指数与板块"),
        "capital" | "capital_flow" => Some("资金与交易"),
        "valuation" | "factor" => Some("估值与因子"),
        "fund" => Some("基金与 ETF"),
        "research" => Some("一致预期与评级"),
        "intraday" => Some("日内分时行情"),
        _ => None,
    }
}

/// 精简公开 8 大在售模块摘要（1:1 对齐现网 `/v1/catalog/modules` 与 `/v1/billing/pricing`，共 197 接口；运行时优先实时覆盖）。
pub fn fallback_modules() -> Vec<Value> {
    vec![
        json!({"id": "basic", "code": "basic", "name": "基础行情", "name_zh": "基础行情", "on_sale_count": 27, "operation_count": 27}),
        json!({"id": "financial", "code": "financial", "name": "财务与基本面", "name_zh": "财务与基本面", "on_sale_count": 41, "operation_count": 41}),
        json!({"id": "index_sector", "code": "index_sector", "name": "指数与板块", "name_zh": "指数与板块", "on_sale_count": 35, "operation_count": 35}),
        json!({"id": "capital", "code": "capital", "name": "资金与交易", "name_zh": "资金与交易", "on_sale_count": 14, "operation_count": 14}),
        json!({"id": "valuation", "code": "valuation", "name": "估值与因子", "name_zh": "估值与因子", "on_sale_count": 12, "operation_count": 12}),
        json!({"id": "fund", "code": "fund", "name": "基金与 ETF", "name_zh": "基金与 ETF", "on_sale_count": 50, "operation_count": 50}),
        json!({"id": "research", "code": "research", "name": "一致预期与评级", "name_zh": "一致预期与评级", "on_sale_count": 10, "operation_count": 10}),
        json!({"id": "intraday", "code": "intraday", "name": "日内分时行情", "name_zh": "日内分时行情", "on_sale_count": 8, "operation_count": 8}),
    ]
}

/// 读取当前内存缓存中的 8 大模块目录与来源标记（供数据枢纽与前端统一消费）。
pub fn cached_modules_snapshot() -> (Vec<Value>, String) {
    let guard = live_cache().read().unwrap_or_else(|e| e.into_inner());
    (guard.modules.clone(), guard.source.clone())
}

/// 解析 `/v1/catalog/modules` 响应：仅保留 `on_sale_count > 0` 且排除 `unmapped`，补齐中文名称。
pub fn normalize_catalog_modules(raw: &Value) -> Vec<Value> {
    let items = raw["data"]["items"]
        .as_array()
        .or_else(|| raw["data"]["modules"].as_array())
        .or_else(|| raw["data"].as_array())
        .or_else(|| raw["modules"].as_array());
    items
        .into_iter()
        .flatten()
        .filter_map(|m| {
            let code = m["code"]
                .as_str()
                .or_else(|| m["id"].as_str())
                .or_else(|| m["module_id"].as_str())?
                .trim();
            if code.is_empty() || code == "unmapped" {
                return None;
            }
            let count = m["on_sale_count"]
                .as_u64()
                .or_else(|| m["operation_count"].as_u64())
                .or_else(|| m["operations_count"].as_u64())
                .unwrap_or(0);
            if count == 0 {
                return None;
            }
            let name = m["name_zh"]
                .as_str()
                .or_else(|| m["name"].as_str())
                .filter(|s| !s.trim().is_empty())
                .or_else(|| module_name_zh(code))
                .unwrap_or(code);
            Some(json!({
                "id": code,
                "code": code,
                "name": name,
                "name_zh": name,
                "on_sale_count": count,
                "operation_count": count
            }))
        })
        .collect()
}

/// 精简常用公开专题操作兜底摘要（对齐现网 8 大公开模块）。
fn fallback_operations() -> Vec<Value> {
    vec![
        json!({
            "operation": "CompanyBasicInfo",
            "title": "上市公司基本资料",
            "title_en": "Company Basic Info",
            "category_id": "basic",
            "capability": "market_data",
            "inputs": [
                {"name": "stockObject", "type": "string_array", "required": true},
                {"name": "pageNo", "type": "number", "required": false},
                {"name": "pageSize", "type": "number", "required": false}
            ]
        }),
        json!({
            "operation": "AShareLiveQuote",
            "title": "A股实时快照行情",
            "title_en": "A-Share Live Quote",
            "category_id": "basic",
            "capability": "market_data",
            "inputs": [
                {"name": "stockObject", "type": "string_array", "required": true},
                {"name": "pageNo", "type": "number", "required": false},
                {"name": "pageSize", "type": "number", "required": false}
            ]
        }),
        json!({
            "operation": "StockDailyQuote",
            "title": "股票日行情",
            "title_en": "Stock Daily Quote",
            "category_id": "basic",
            "capability": "market_data",
            "inputs": [
                {"name": "stockObject", "type": "string_array", "required": true},
                {"name": "beginDate", "type": "date", "required": false},
                {"name": "endDate", "type": "date", "required": false},
                {"name": "pageNo", "type": "number", "required": false},
                {"name": "pageSize", "type": "number", "required": false}
            ]
        }),
        json!({
            "operation": "FinancialStatement",
            "title": "A股财务报表（支持首报与重述区分）",
            "title_en": "Financial Statement",
            "category_id": "financial",
            "capability": "market_data",
            "inputs": [
                {"name": "stockObject", "type": "string_array", "required": true},
                {"name": "finStatementSubject", "type": "string_array", "required": false},
                {"name": "beginDate", "type": "date", "required": false},
                {"name": "endDate", "type": "date", "required": false},
                {"name": "pageNo", "type": "number", "required": false},
                {"name": "pageSize", "type": "number", "required": false}
            ]
        }),
        json!({
            "operation": "FinanceReportDisclosure",
            "title": "财报实际公告披露日期（PIT 对齐）",
            "title_en": "Financial Report Disclosure Date",
            "category_id": "financial",
            "capability": "market_data",
            "inputs": [
                {"name": "stockObject", "type": "string_array", "required": true},
                {"name": "beginDate", "type": "date", "required": false},
                {"name": "endDate", "type": "date", "required": false},
                {"name": "pageNo", "type": "number", "required": false},
                {"name": "pageSize", "type": "number", "required": false}
            ]
        }),
        json!({
            "operation": "IndexConstituentStocks",
            "title": "指数历史成分股与权重",
            "title_en": "Index Constituent Stocks",
            "category_id": "index_sector",
            "capability": "market_data",
            "inputs": [
                {"name": "indexObject", "type": "string_array", "required": true},
                {"name": "endDate", "type": "date", "required": false},
                {"name": "pageNo", "type": "number", "required": false},
                {"name": "pageSize", "type": "number", "required": false}
            ]
        }),
        json!({
            "operation": "StockBelongIndustry",
            "title": "证券所属行业分类（申万采用 SW2021 标准）",
            "title_en": "Stock Industry Classification (SW2021)",
            "category_id": "index_sector",
            "capability": "market_data",
            "inputs": [
                {"name": "stockObject", "type": "string_array", "required": true},
                {"name": "standard", "type": "string", "required": false},
                {"name": "pageNo", "type": "number", "required": false},
                {"name": "pageSize", "type": "number", "required": false}
            ]
        }),
        json!({
            "operation": "IndustryCapitalFlow",
            "title": "行业资金流向（金额万元/量万股，推荐6位SW2021代码）",
            "title_en": "Industry Capital Flow",
            "category_id": "capital",
            "capability": "market_data",
            "inputs": [
                {"name": "industryObject", "type": "string_array", "required": true},
                {"name": "beginDate", "type": "date", "required": false},
                {"name": "endDate", "type": "date", "required": false},
                {"name": "pageNo", "type": "number", "required": false},
                {"name": "pageSize", "type": "number", "required": false}
            ]
        }),
        json!({
            "operation": "ConceptCapitalFlow",
            "title": "概念板块资金流向（金额万元/量万股）",
            "title_en": "Concept Capital Flow",
            "category_id": "capital",
            "capability": "market_data",
            "inputs": [
                {"name": "conceptObject", "type": "string_array", "required": false},
                {"name": "beginDate", "type": "date", "required": false},
                {"name": "endDate", "type": "date", "required": false},
                {"name": "pageNo", "type": "number", "required": false},
                {"name": "pageSize", "type": "number", "required": false}
            ]
        }),
        json!({
            "operation": "ConsensusExpectation",
            "title": "卖方一致预期与盈利预测",
            "title_en": "Consensus Expectation",
            "category_id": "research",
            "capability": "market_data",
            "inputs": [
                {"name": "stockObject", "type": "string_array", "required": true},
                {"name": "pageNo", "type": "number", "required": false},
                {"name": "pageSize", "type": "number", "required": false}
            ]
        }),
        json!({
            "operation": "AShareTickQuote",
            "title": "A股日内分钟级分时快照（非交易日返回空数组）",
            "title_en": "A-Share Intraday Minute Quote",
            "category_id": "intraday",
            "capability": "market_data",
            "inputs": [
                {"name": "stockObject", "type": "string_array", "required": true},
                {"name": "endTime", "type": "date", "required": true},
                {"name": "pageNo", "type": "number", "required": false},
                {"name": "pageSize", "type": "number", "required": false}
            ]
        }),
        json!({
            "operation": "ConceptIndexTickQuote",
            "title": "概念指数日内分钟级分时快照（非交易日返回空数组）",
            "title_en": "Concept Index Intraday Minute Quote",
            "category_id": "intraday",
            "capability": "market_data",
            "inputs": [
                {"name": "indexObject", "type": "string_array", "required": true},
                {"name": "endTime", "type": "date", "required": true},
                {"name": "pageNo", "type": "number", "required": false},
                {"name": "pageSize", "type": "number", "required": false}
            ]
        }),
    ]
}

fn normalize_live_operation(item: &Value) -> Option<Value> {
    let op = item["operation"].as_str().or_else(|| item["id"].as_str())?;
    let title = item["title"]
        .as_str()
        .or_else(|| item["name_zh"].as_str())
        .or_else(|| item["summary"].as_str())
        .unwrap_or(op);
    let title_en = item["title_en"]
        .as_str()
        .or_else(|| item["name_en"].as_str())
        .unwrap_or(op);
    let category = item["module_id"]
        .as_str()
        .or_else(|| item["module"].as_str())
        .or_else(|| item["category_id"].as_str())
        .unwrap_or("base");
    let capability = item["capability"].as_str().unwrap_or("market_data");
    let inputs = item["inputs"].as_array().cloned().unwrap_or_default();
    Some(json!({
        "operation": op,
        "title": title,
        "title_en": title_en,
        "category_id": category,
        "capability": capability,
        "inputs": inputs,
        "outputs": item["outputs"].as_array().cloned().unwrap_or_default(),
        "description": item["description"].as_str().unwrap_or(""),
    }))
}

/// 从 `/v1/billing/pricing` 响应提取现网模块官方中文名映射（如 `basic -> 基础行情`）。
fn extract_pricing_titles(raw: &Value) -> HashMap<String, String> {
    let mut map = HashMap::new();
    let arr = raw["data"]["module_addons"]
        .as_array()
        .or_else(|| raw["data"]["modules"].as_array())
        .or_else(|| raw["module_addons"].as_array());
    for item in arr.into_iter().flatten() {
        if let Some(code) = item["code"].as_str().or_else(|| item["module_id"].as_str())
            && let Some(title) = item["title_zh"]
                .as_str()
                .or_else(|| item["name_zh"].as_str())
                .filter(|s| !s.trim().is_empty())
        {
            map.insert(code.trim().to_owned(), title.trim().to_owned());
        }
    }
    if let Some(plans) = raw["data"]["plans"].as_array() {
        for plan in plans {
            for m in plan["included_modules"].as_array().into_iter().flatten() {
                if let Some(code) = m["code"].as_str()
                    && let Some(title) = m["title_zh"].as_str().filter(|s| !s.trim().is_empty())
                {
                    map.entry(code.trim().to_owned())
                        .or_insert_with(|| title.trim().to_owned());
                }
            }
        }
    }
    map
}

/// 轻量快速刷新 8 大模块与官方中文名（限 2.5s 超时，供数据枢纽首屏与同步无阻塞调用）。
pub async fn refresh_live_modules_fast(app: &AppState) -> bool {
    let mods_url = format!("{}/v1/catalog/modules", app.config.market_base);
    let pricing_url = format!("{}/v1/billing/pricing", app.config.market_base);
    let client = &app.config.market_client;
    let timeout = std::time::Duration::from_millis(2500);
    let (mods_res, pricing_res) = tokio::join!(
        async {
            match tokio::time::timeout(timeout, client.get(&mods_url).send()).await {
                Ok(Ok(r)) if r.status().is_success() => r.json::<Value>().await.ok(),
                _ => None,
            }
        },
        async {
            match tokio::time::timeout(timeout, client.get(&pricing_url).send()).await {
                Ok(Ok(r)) if r.status().is_success() => r.json::<Value>().await.ok(),
                _ => None,
            }
        }
    );
    let Some(raw_mods) = mods_res else {
        return false;
    };
    let mut parsed = normalize_catalog_modules(&raw_mods);
    if parsed.is_empty() {
        return false;
    }
    if let Some(raw_pricing) = pricing_res {
        let titles = extract_pricing_titles(&raw_pricing);
        for item in &mut parsed {
            if let Some(code) = item["code"].as_str()
                && let Some(title) = titles.get(code)
            {
                item["name"] = json!(title);
                item["name_zh"] = json!(title);
            }
        }
    }
    let sum: u64 = parsed
        .iter()
        .filter_map(|m| m["on_sale_count"].as_u64())
        .sum();
    let mut guard = live_cache().write().unwrap_or_else(|e| e.into_inner());
    guard.modules = parsed;
    if sum > 0 {
        guard.total_count = sum as usize;
    }
    guard.source = "live_catalog".into();
    true
}

/// 运行时动态拉取公开目录（免 Key），自动刷新内存缓存。
pub async fn refresh_live_catalog(app: &AppState) -> Value {
    let ops_query = [("sale_status", "on_sale".into()), ("limit", "300".into())];
    let (mods_res, ops_res, pricing_res) = tokio::join!(
        crate::market::fetch(&app.config, "/v1/catalog/modules", &[]),
        crate::market::fetch(&app.config, "/v1/catalog/operations", &ops_query),
        crate::market::fetch(&app.config, "/v1/billing/pricing", &[])
    );
    let pricing_titles = pricing_res
        .ok()
        .map(|v| extract_pricing_titles(&v))
        .unwrap_or_default();
    let mut guard = live_cache().write().unwrap_or_else(|e| e.into_inner());
    if let Ok(raw) = mods_res {
        let mut parsed = normalize_catalog_modules(&raw);
        for item in &mut parsed {
            if let Some(code) = item["code"].as_str()
                && let Some(title) = pricing_titles.get(code)
            {
                item["name"] = json!(title);
                item["name_zh"] = json!(title);
            }
        }
        if !parsed.is_empty() {
            let sum: u64 = parsed
                .iter()
                .filter_map(|m| m["on_sale_count"].as_u64())
                .sum();
            guard.modules = parsed;
            if sum > 0 {
                guard.total_count = sum as usize;
            }
            guard.source = "live_catalog".into();
        }
    }
    if let Ok(raw) = ops_res {
        let items = raw["data"]["items"]
            .as_array()
            .or_else(|| raw["data"].as_array())
            .cloned()
            .unwrap_or_default();
        let parsed: Vec<Value> = items.iter().filter_map(normalize_live_operation).collect();
        if !parsed.is_empty() {
            guard.total_count = parsed.len();
            guard.operations = parsed;
            guard.source = "live_catalog".into();
        }
    }
    json!({
        "source": guard.source,
        "module_count": guard.modules.len(),
        "operation_count": guard.total_count,
        "modules": guard.modules
    })
}

#[derive(Deserialize, Default)]
#[serde(deny_unknown_fields)]
pub struct CatalogRequest {
    #[serde(default)]
    pub query: String,
    #[serde(default)]
    pub category: String,
    #[serde(default)]
    pub offset: usize,
    pub limit: Option<usize>,
}

pub fn catalog_page(input: CatalogRequest) -> Result<Value, AppError> {
    let limit = input.limit.unwrap_or(20);
    if input.query.chars().count() > 120 || input.offset > 1000 || !(1..=50).contains(&limit) {
        return Err(AppError::bad("invalid_query", "目录查询或分页超出限制"));
    }
    let guard = live_cache().read().unwrap_or_else(|e| e.into_inner());
    let categories = &guard.modules;
    if !input.category.is_empty() && !categories.iter().any(|c| c["id"] == input.category) {
        return Err(AppError::bad(
            "invalid_category",
            "数据分类不存在，请先查看目录分类",
        ));
    }
    let query = input.query.trim().to_lowercase();
    let mut terms: Vec<String> = query
        .split(|c: char| c.is_whitespace() || "，、,;/".contains(c))
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
        .collect();
    for (words, operations) in [
        (vec!["股息", "红利", "分红"], vec!["dividend", "bonus"]),
        (
            vec!["盈利", "利润", "现金流", "财务", "roe", "负债"],
            vec![
                "financialstatement",
                "financialanalysis",
                "financereportdisclosure",
            ],
        ),
        (
            vec!["估值", "低估", "pe", "pb"],
            vec!["valuation", "asharelivequote"],
        ),
        (
            vec!["行业", "申万", "板块"],
            vec!["industry", "stockbelongindustry"],
        ),
        (
            vec!["资金", "主力", "流入"],
            vec!["capitalflow", "industrycapitalflow", "conceptcapitalflow"],
        ),
        (vec!["预期", "预测", "评级"], vec!["consensusexpectation"]),
        (vec!["分时", "日内", "分钟"], vec!["tickquote", "intraday"]),
    ] {
        if words.iter().any(|w| query.contains(w)) {
            terms.extend(operations.iter().map(|s| s.to_string()));
        }
    }
    let mut items: Vec<(usize, Value)> = guard
        .operations
        .iter()
        .filter(|o| {
            input.category.is_empty()
                || o["category_id"].as_str().is_some_and(|c| {
                    c == input.category || c.starts_with(&format!("{}/", input.category))
                })
        })
        .filter_map(|o| {
            let hay = format!(
                "{} {} {} {}",
                o["operation"].as_str().unwrap_or(""),
                o["title"].as_str().unwrap_or(""),
                o["title_en"].as_str().unwrap_or(""),
                o["category_id"].as_str().unwrap_or("")
            )
            .to_lowercase();
            let score = if query.is_empty() {
                1
            } else {
                terms.iter().filter(|t| hay.contains(t.as_str())).count()
                    + usize::from(hay.contains(&query)) * 3
            };
            (score > 0).then(|| {
                let req_inputs: Vec<Value> = o["inputs"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter(|i| i["required"] == true)
                    .map(|i| i["name"].clone())
                    .collect();
                (
                    score,
                    json!({
                        "operation": o["operation"],
                        "title": o["title"],
                        "category_id": o["category_id"],
                        "capability": o["capability"],
                        "required_inputs": req_inputs
                    }),
                )
            })
        })
        .collect();
    items.sort_by_key(|b| std::cmp::Reverse(b.0));
    let total = items.len();
    Ok(json!({
        "items": items.into_iter().skip(input.offset).take(limit).map(|(_, v)| v).collect::<Vec<_>>(),
        "matching_count": total,
        "offset": input.offset,
        "next_offset": if input.offset + limit < total { Some(input.offset + limit) } else { None },
        "catalog_count": guard.total_count,
        "categories": categories,
        "source": guard.source,
        "notice": "接口目录由 SparkData 公开目录动态同步，不代表当前账号权限；调用专题接口前请先读取契约。"
    }))
}

pub async fn catalog_page_live(app: &AppState, input: CatalogRequest) -> Result<Value, AppError> {
    let needs_refresh = {
        let guard = live_cache().read().unwrap_or_else(|e| e.into_inner());
        guard.source != "live_catalog"
    };
    if needs_refresh {
        let _ = refresh_live_catalog(app).await;
    }
    catalog_page(input)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SkillReference {
    pub skill: String,
    #[serde(default)]
    pub section: String,
    #[serde(default)]
    pub offset: usize,
}

pub fn read_reference(input: SkillReference) -> Result<Value, AppError> {
    let text = if input.skill == "sparkdata-market-data" && input.section == "operations" {
        // 不再静态平铺全量操作参数清单，返回动态目录使用引导与 8 大模块概览。
        let guard = live_cache().read().unwrap_or_else(|e| e.into_inner());
        let summary = guard
            .modules
            .iter()
            .map(|m| {
                format!(
                    "- {} (`{}`): {} 项在售接口",
                    m["name_zh"].as_str().unwrap_or(""),
                    m["id"].as_str().unwrap_or(""),
                    m["operation_count"].as_u64().unwrap_or(0)
                )
            })
            .collect::<Vec<_>>()
            .join("\n");
        let dynamic_doc = format!(
            "# SparkData 公开数据目录（动态同步）\n\n已上线 {} 大模块 / {} 个在售接口：\n{}\n\n请调用 `search_data_catalog`（或 `sparkdata_catalog`）实时检索，并用 `describe_operation`（或 `sparkdata_describe`）读取精确参数与单位契约。",
            guard.modules.len(),
            guard.total_count,
            summary
        );
        let lines: Vec<String> = dynamic_doc.lines().map(str::to_owned).collect();
        if input.offset > lines.len() {
            return Err(AppError::bad("skill_offset", "章节页码超出范围"));
        }
        let end = (input.offset + 80).min(lines.len());
        return Ok(json!({
            "skill": input.skill,
            "section": input.section,
            "offset": input.offset,
            "next_offset": if end < lines.len() { Some(end) } else { None },
            "text": lines[input.offset..end].join("\n"),
            "notice": "内置说明不是额外工具权限；请以动态目录接口返回为准"
        }));
    } else if input.section.is_empty() || input.section == "instructions" {
        BUILTIN
            .iter()
            .find(|s| s.id == input.skill)
            .map(|s| s.instructions)
            .ok_or_else(|| AppError::bad("skill_not_found", "内置技能不存在"))?
    } else {
        return Err(AppError::bad(
            "skill_section_not_found",
            "内置技能章节不存在",
        ));
    };
    let lines: Vec<_> = text.lines().collect();
    if input.offset > lines.len() {
        return Err(AppError::bad("skill_offset", "章节页码超出范围"));
    }
    let end = (input.offset + 80).min(lines.len());
    Ok(json!({
        "skill": input.skill,
        "section": input.section,
        "offset": input.offset,
        "next_offset": if end < lines.len() { Some(end) } else { None },
        "text": lines[input.offset..end].join("\n"),
        "notice": "内置说明不是额外工具权限；仅当前注册工具可执行"
    }))
}

pub(crate) fn allow_repeat(tool: &str, args: &Value, trace: &[Value]) -> bool {
    if tool == "read_evidence" {
        return trace
            .iter()
            .filter(|t| t["kind"] == "tool" && t["tool"] == tool && t["arguments"] == *args)
            .count()
            < 2;
    }
    let last = trace
        .iter()
        .rev()
        .find(|t| t["kind"] == "tool" && t["tool"] == tool && t["arguments"] == *args);
    matches!(tool, "sparkdata_query" | "query_operation")
        && last.is_some_and(|t| t["error_code"] == "describe_required")
        && trace.iter().any(|t| {
            matches!(
                t["tool"].as_str(),
                Some("sparkdata_describe" | "describe_operation")
            ) && t["status"] == "complete"
                && t["arguments"]["operation"] == args["operation"]
        })
}

pub(crate) fn category_name(id: &str) -> String {
    let guard = live_cache().read().unwrap_or_else(|e| e.into_inner());
    guard
        .modules
        .iter()
        .find(|c| c["id"] == id)
        .and_then(|c| c["name_zh"].as_str())
        .unwrap_or("相关资料")
        .into()
}

pub fn describe(operation: &str) -> Result<Value, AppError> {
    if operation.is_empty() || !operation.bytes().all(|b| b.is_ascii_alphanumeric()) {
        return Err(AppError::bad("operation_not_allowed", "数据操作名无效"));
    }
    let guard = live_cache().read().unwrap_or_else(|e| e.into_inner());
    if let Some(cached) = guard.contracts.get(operation) {
        return Ok(cached.clone());
    }
    guard
        .operations
        .iter()
        .find(|o| o["operation"] == operation)
        .cloned()
        .ok_or_else(|| {
            AppError::bad(
                "operation_not_allowed",
                "数据操作未在当前公开目录中，请先检索实时在售目录",
            )
        })
}

/// 优先调用免 Key `GET /v1/catalog/operations/{operation}` 获取精确参数与单位契约，离线时回退本地摘要。
pub async fn describe_live(app: &AppState, operation: &str) -> Result<Value, AppError> {
    if operation.is_empty() || !operation.bytes().all(|b| b.is_ascii_alphanumeric()) {
        return Err(AppError::bad("operation_not_allowed", "数据操作名无效"));
    }
    if let Ok(raw) = crate::market::fetch(
        &app.config,
        &format!("/v1/catalog/operations/{operation}"),
        &[],
    )
    .await
    {
        let node = if raw["data"].is_object() {
            &raw["data"]
        } else {
            &raw
        };
        if let Some(parsed) = normalize_live_operation(node) {
            let mut guard = live_cache().write().unwrap_or_else(|e| e.into_inner());
            guard.contracts.insert(operation.to_owned(), parsed.clone());
            return Ok(parsed);
        }
    }
    describe(operation)
}

pub fn parameters(operation: &str, mut params: Value) -> Result<Value, AppError> {
    let d = describe(operation)?;
    let fields = d["inputs"].as_array().cloned().unwrap_or_default();
    let values = params
        .as_object_mut()
        .ok_or_else(|| AppError::bad("data_parameters", "数据参数必须为对象"))?;
    // 若动态契约包含完整字段定义则逐字段强校验；同时强制执行分页安全上限。
    for field in &fields {
        let Some(name) = field["name"].as_str() else {
            continue;
        };
        if name == "pageSize" {
            values.entry(name).or_insert(json!(20));
        }
        if name == "pageNo" {
            values.entry(name).or_insert(json!(1));
        }
        if field["required"] == true && !values.contains_key(name) {
            return Err(AppError::bad(
                "data_required_parameter",
                &format!("缺少参数：{name}"),
            ));
        }
    }
    for (name, value) in values.iter() {
        if !fields.is_empty() {
            let f = fields
                .iter()
                .find(|f| f["name"] == *name)
                .ok_or_else(|| AppError::bad("data_unknown_parameter", "数据参数不在契约中"))?;
            let ty = f["type"].as_str().unwrap_or("string");
            let scalar = |v: &Value, t: &str| match t {
                "string" => v
                    .as_str()
                    .is_some_and(|s| !s.trim().is_empty() && s.chars().count() <= 200),
                "date" => v.as_str().is_some_and(|s| {
                    chrono::NaiveDate::parse_from_str(s, "%Y-%m-%d").is_ok()
                        || chrono::NaiveDate::parse_from_str(s, "%Y%m%d").is_ok()
                        || chrono::DateTime::parse_from_rfc3339(s).is_ok()
                }),
                "number" | "integer" => {
                    v.as_f64().is_some_and(|n| n.is_finite() && n.abs() <= 1e12)
                }
                _ => !v.is_null(),
            };
            let valid = if let Some(t) = ty.strip_suffix("_array") {
                value.as_array().is_some_and(|a| {
                    !a.is_empty()
                        && a.len() <= if name == "stockObject" { 5 } else { 20 }
                        && a.iter().all(|v| scalar(v, t))
                })
            } else {
                scalar(value, ty)
            };
            if !valid {
                return Err(AppError::bad(
                    "data_parameter_limit",
                    "数据参数类型或数量超出限制",
                ));
            }
        }
        if (name == "pageSize" && value.as_u64().is_none_or(|n| n == 0 || n > 20))
            || (name == "pageNo" && value.as_u64().is_none_or(|n| n == 0 || n > 10))
        {
            return Err(AppError::bad(
                "data_parameter_limit",
                "分页参数超出安全上限（最多每页20行、10页）",
            ));
        }
    }
    Ok(params)
}

pub async fn query(
    app: &AppState,
    source_id: &str,
    operation: &str,
    params: Value,
) -> Result<Value, AppError> {
    let _ = describe_live(app, operation).await?;
    let params = parameters(operation, params)?;
    let id = source_id.to_owned();
    let op = operation.to_owned();
    let described = app
        .config
        .data_runtime
        .store
        .run(move |db| {
            let trace: String = db
                .query_row("SELECT trace FROM agent_inbox WHERE id=?1", [id], |r| {
                    r.get(0)
                })
                .map_err(|_| crate::data_store::failure())?;
            let trace = crate::data_store::decode(&trace)?;
            Ok(trace.as_array().into_iter().flatten().any(|t| {
                matches!(
                    t["tool"].as_str(),
                    Some("sparkdata_describe" | "describe_operation")
                ) && t["status"] == "complete"
                    && t["arguments"]["operation"] == op
            }))
        })
        .await?;
    if !described {
        return Err(AppError::bad(
            "describe_required",
            "请先在本轮读取该数据的参数契约（describe_operation / sparkdata_describe）",
        ));
    }
    query_described(app, operation, params).await
}

/// 调用方必须已在本轮成功读过契约；公开入口仍执行自己的前置校验与行数截断保护。
pub(crate) async fn query_described(
    app: &AppState,
    operation: &str,
    params: Value,
) -> Result<Value, AppError> {
    let d = describe_live(app, operation).await?;
    let params = parameters(operation, params)?;
    if d["capability"] == "content" {
        crate::data_gateway::request(
            &app.config,
            "/v1/content/items/query",
            &[],
            Some(json!({"operation": operation, "parameters": params})),
        )
        .await
    } else {
        let raw = screening::operation(&app.config, operation, params).await?;
        let rows = screening::operation_rows(&raw)?;
        let truncated = rows.len() > 20;
        Ok(json!({
            "operation": operation,
            "items": rows.iter().take(20).collect::<Vec<_>>(),
            "returned_rows": rows.len().min(20),
            "total_page_rows": rows.len(),
            "truncated": truncated,
            "meta": raw["meta"],
            "local_data": raw["local_data"],
            "notice": "本页为受控截断后的原始结构化数据（最多20行/页），需核对时间、单位与口径；非交易日分时返回空列表属正常行为。"
        }))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fallback_catalog_is_sanitized_and_contains_8_modules() {
        let page = catalog_page(CatalogRequest::default()).expect("catalog page");
        assert_eq!(page["catalog_count"], 197);
        let categories = page["categories"].as_array().unwrap();
        assert_eq!(categories.len(), 8);
        assert!(page["items"].as_array().unwrap().len() >= 10);
        let expected_codes = [
            "basic",
            "capital",
            "financial",
            "fund",
            "index_sector",
            "intraday",
            "research",
            "valuation",
        ];
        for cat in categories {
            let code = cat["code"].as_str().unwrap_or_default();
            assert!(expected_codes.contains(&code), "unexpected module: {code}");
            let on_sale = cat["on_sale_count"].as_u64().unwrap_or(0);
            let total = cat["operation_count"].as_u64().unwrap_or(0);
            assert!(on_sale > 0);
            assert_eq!(on_sale, total);
        }
    }

    #[test]
    fn normalize_catalog_modules_filters_unmapped_and_fills_chinese_names() {
        let live_raw = json!({
            "data": [
                {"code": "basic", "on_sale_count": 27, "operation_count": 27},
                {"code": "capital", "on_sale_count": 14, "operation_count": 14},
                {"code": "financial", "on_sale_count": 41, "operation_count": 41},
                {"code": "fund", "on_sale_count": 50, "operation_count": 50},
                {"code": "index_sector", "on_sale_count": 35, "operation_count": 35},
                {"code": "intraday", "on_sale_count": 8, "operation_count": 8},
                {"code": "research", "on_sale_count": 10, "operation_count": 10},
                {"code": "valuation", "on_sale_count": 12, "operation_count": 12},
                {"code": "unmapped", "on_sale_count": 0, "operation_count": 3}
            ]
        });
        let mods = normalize_catalog_modules(&live_raw);
        assert_eq!(mods.len(), 8);
        assert!(mods.iter().all(|m| m["code"] != "unmapped"));
        assert!(
            mods.iter()
                .all(|m| m["name"].as_str().is_some_and(|s| !s.is_empty()))
        );
        assert_eq!(mods[0]["name"], "基础行情");
        assert_eq!(mods[4]["name"], "指数与板块");
        assert_eq!(mods[7]["name"], "估值与因子");
        let total: u64 = mods
            .iter()
            .filter_map(|m| m["on_sale_count"].as_u64())
            .sum();
        assert_eq!(total, 197);
    }
}
