//! SparkData 公开模块目录与现网官方模块名称同步（零上游词表依赖）。
//! 运行时通过 `GET https://spark-data.cn/v1/catalog/modules` 与 `/v1/billing/pricing` 动态发现已上线模块，
//! 离线环境下回退至 8 大在售模块公开摘要。

use crate::server::AppState;
use serde_json::{Value, json};
use std::collections::HashMap;
use std::sync::{OnceLock, RwLock};

struct LiveCatalogCache {
    modules: Vec<Value>,
    total_count: usize,
    source: String,
}

fn live_cache() -> &'static RwLock<LiveCatalogCache> {
    static CACHE: OnceLock<RwLock<LiveCatalogCache>> = OnceLock::new();
    CACHE.get_or_init(|| {
        RwLock::new(LiveCatalogCache {
            modules: fallback_modules(),
            total_count: 197,
            source: "fallback_public_summary".into(),
        })
    })
}

/// 标准公开 8 大在售模块代码到现网官方中文名映射。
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

/// 精简公开 8 大在售模块摘要（共 197 个结构化接口；运行时优先实时覆盖）。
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

/// 读取当前内存缓存中的 8 大模块目录与来源标记。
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

#[cfg(test)]
mod tests {
    use super::*;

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
        assert_eq!(mods[0]["name"], "基础行情");
        assert_eq!(mods[7]["name"], "估值与因子");
        let total: u64 = mods
            .iter()
            .filter_map(|m| m["on_sale_count"].as_u64())
            .sum();
        assert_eq!(total, 197);
    }
}
