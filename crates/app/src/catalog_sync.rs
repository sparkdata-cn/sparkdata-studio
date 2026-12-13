//! SparkData 公开模块目录与现网官方模块名称同步（零上游词表依赖）。
//! 运行时通过 `GET https://spark-data.cn/v1/catalog/modules` 与 `/v1/billing/pricing?view=current`
//! 动态发现已上线模块与官方中文标题，离线环境下回退至 8 大在售模块公开摘要。

use crate::server::AppState;
use serde_json::{Value, json};
use std::collections::{BTreeSet, HashMap};
use std::sync::{OnceLock, RwLock};

struct LiveCatalogCache {
    modules: Vec<Value>,
    total_count: usize,
    pricing_revision: Option<u64>,
    flagship_active: bool,
    source: String,
}

fn live_cache() -> &'static RwLock<LiveCatalogCache> {
    static CACHE: OnceLock<RwLock<LiveCatalogCache>> = OnceLock::new();
    CACHE.get_or_init(|| {
        RwLock::new(LiveCatalogCache {
            modules: fallback_modules(),
            total_count: 197,
            pricing_revision: None,
            flagship_active: false,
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
    let _ = (
        guard.total_count,
        guard.pricing_revision,
        guard.flagship_active,
    );
    (guard.modules.clone(), guard.source.clone())
}

/// 从 `/v1/catalog/operations` 单条接口契约中提取权威模块编码：
/// 严格优先读取顶层 `module`，次选 `subscription_policy.module`，绝不依赖已废弃的 `required_plan`。
pub fn extract_operation_module(op: &Value) -> Option<&str> {
    op["module"]
        .as_str()
        .or_else(|| op["subscription_policy"]["module"].as_str())
        .map(str::trim)
        .filter(|code| !code.is_empty() && *code != "unmapped")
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
                .or_else(|| m["module_id"].as_str())
                .map(str::trim)
                .filter(|s| !s.is_empty() && *s != "unmapped")
                .or_else(|| extract_operation_module(m))?;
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
                .or_else(|| m["title_zh"].as_str())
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

/// `/v1/billing/pricing` 多形态兼容解析结果（覆盖 `?view=current`、`data.modules`/`data.presets`、
/// `data.free_tier`/`data.bundles` 含 `flagship_all_in` 及旗舰下架/空集合优雅降级）。
#[derive(Debug, Default, PartialEq, Eq)]
pub struct PricingCompatSummary {
    pub module_titles: HashMap<String, String>,
    pub active_module_codes: BTreeSet<String>,
    pub flagship_active: bool,
    pub revision: Option<u64>,
}

fn is_item_on_sale(item: &Value) -> bool {
    if item["sale_enabled"].as_bool() == Some(false) {
        return false;
    }
    if item["available"].as_bool() == Some(false) || item["enabled"].as_bool() == Some(false) {
        return false;
    }
    if let Some(status) = item["status"]
        .as_str()
        .or_else(|| item["sale_status"].as_str())
        .map(|s| s.trim().to_ascii_lowercase())
        && matches!(
            status.as_str(),
            "archived" | "off_sale" | "delisted" | "disabled" | "retired"
        )
    {
        return false;
    }
    true
}

fn extract_item_code(item: &Value) -> Option<&str> {
    item["code"]
        .as_str()
        .or_else(|| item["module_id"].as_str())
        .or_else(|| item["module"].as_str())
        .or_else(|| item["id"].as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty() && *s != "unmapped")
}

fn extract_item_title(item: &Value) -> Option<&str> {
    item["title_zh"]
        .as_str()
        .or_else(|| item["name_zh"].as_str())
        .or_else(|| item["display_name_zh"].as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
}

fn collect_module_entries(
    node: &Value,
    overwrite_existing: bool,
    titles: &mut HashMap<String, String>,
    active_codes: &mut BTreeSet<String>,
) {
    if let Some(arr) = node.as_array() {
        for item in arr {
            if let Some(code) = item.as_str().map(str::trim) {
                if !code.is_empty() && code != "unmapped" {
                    active_codes.insert(code.to_owned());
                }
                continue;
            }
            let Some(code) = extract_item_code(item) else {
                continue;
            };
            let on_sale = is_item_on_sale(item);
            if on_sale {
                active_codes.insert(code.to_owned());
            }
            if let Some(title) = extract_item_title(item) {
                if overwrite_existing && on_sale {
                    titles.insert(code.to_owned(), title.to_owned());
                } else {
                    titles
                        .entry(code.to_owned())
                        .or_insert_with(|| title.to_owned());
                }
            }
        }
    } else if let Some(obj) = node.as_object() {
        for (key, item) in obj {
            let code = extract_item_code(item).unwrap_or(key.trim());
            if code.is_empty() || code == "unmapped" {
                continue;
            }
            let on_sale = is_item_on_sale(item);
            if on_sale {
                active_codes.insert(code.to_owned());
            }
            if let Some(title) = extract_item_title(item) {
                if overwrite_existing && on_sale {
                    titles.insert(code.to_owned(), title.to_owned());
                } else {
                    titles
                        .entry(code.to_owned())
                        .or_insert_with(|| title.to_owned());
                }
            }
        }
    }
}

fn collect_bundle_or_preset_list(
    node: &Value,
    titles: &mut HashMap<String, String>,
    active_codes: &mut BTreeSet<String>,
    flagship_active: &mut bool,
) {
    let items: Vec<(&str, &Value)> = if let Some(arr) = node.as_array() {
        arr.iter()
            .map(|item| (extract_item_code(item).unwrap_or(""), item))
            .collect()
    } else if let Some(obj) = node.as_object() {
        obj.iter()
            .map(|(k, v)| (extract_item_code(v).unwrap_or(k.as_str()), v))
            .collect()
    } else {
        return;
    };

    for (code, item) in items {
        let norm = code.trim().to_ascii_lowercase();
        let on_sale = is_item_on_sale(item);
        if on_sale && matches!(norm.as_str(), "flagship" | "flagship_all_in") {
            *flagship_active = true;
        }
        // 仅当组合包/预设对象内嵌模块对象数组时，作为低优先级标题兜底（不覆盖权威 data.modules）
        for field in ["included_modules", "modules"] {
            if let Some(sub) = item.get(field)
                && let Some(arr) = sub.as_array()
            {
                for m in arr {
                    if let Some(mc) = extract_item_code(m) {
                        if on_sale && is_item_on_sale(m) {
                            active_codes.insert(mc.to_owned());
                        }
                        if let Some(title) = extract_item_title(m) {
                            titles
                                .entry(mc.to_owned())
                                .or_insert_with(|| title.to_owned());
                        }
                    }
                }
            }
        }
    }
}

/// 兼容解析 `/v1/billing/pricing`（含 `?view=current`、`data.modules`、`data.free_tier`、
/// `data.presets`、`data.bundles` 及历史 `data.module_addons`/`data.plans`），任意缺失/下架/空集合均优雅降级。
pub fn parse_pricing_catalog(raw: &Value) -> PricingCompatSummary {
    let data = if raw["data"].is_object() {
        &raw["data"]
    } else {
        raw
    };
    let mut summary = PricingCompatSummary {
        revision: data["revision"]
            .as_u64()
            .or_else(|| raw["revision"].as_u64()),
        ..PricingCompatSummary::default()
    };

    // 1. 权威在售模块数组/字典（ModularPricingCatalogCurrent / ModularPricingCatalog）
    if !data["modules"].is_null() {
        collect_module_entries(
            &data["modules"],
            true,
            &mut summary.module_titles,
            &mut summary.active_module_codes,
        );
    }

    // 2. 免费基础层（兼容 `data.free_tier` 对象及其内嵌 `modules`/`included_modules`）
    if let Some(ft) = data["free_tier"].as_object()
        && is_item_on_sale(&data["free_tier"])
    {
        if let Some(code) = ft
            .get("module")
            .or_else(|| ft.get("module_code"))
            .or_else(|| ft.get("code"))
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty() && *s != "unmapped")
        {
            if module_name_zh(code).is_some() {
                summary.active_module_codes.insert(code.to_owned());
                if let Some(title) = ft
                    .get("module_title_zh")
                    .or_else(|| ft.get("name_zh"))
                    .and_then(Value::as_str)
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                {
                    summary
                        .module_titles
                        .entry(code.to_owned())
                        .or_insert_with(|| title.to_owned());
                }
            }
        } else {
            summary.active_module_codes.insert("basic".to_owned());
        }
        for field in ["modules", "included_modules"] {
            if let Some(sub) = ft.get(field) {
                collect_module_entries(
                    sub,
                    false,
                    &mut summary.module_titles,
                    &mut summary.active_module_codes,
                );
            }
        }
    }

    // 3. 预设/全量组合包（兼容 `data.presets` 与 `data.bundles`，旗舰下架或空集合优雅降级）
    for field in ["presets", "bundles"] {
        if let Some(sub) = data.get(field) {
            collect_bundle_or_preset_list(
                sub,
                &mut summary.module_titles,
                &mut summary.active_module_codes,
                &mut summary.flagship_active,
            );
        }
    }

    // 4. 历史结构向后兜底（`module_addons` / `plans`，仅填充尚未命中的模块标题）
    if !data["module_addons"].is_null() {
        collect_module_entries(
            &data["module_addons"],
            false,
            &mut summary.module_titles,
            &mut summary.active_module_codes,
        );
    }
    if let Some(plans) = data.get("plans") {
        collect_bundle_or_preset_list(
            plans,
            &mut summary.module_titles,
            &mut summary.active_module_codes,
            &mut summary.flagship_active,
        );
    }

    summary
}

/// 轻量快速刷新 8 大模块与官方中文名（限 2.5s 超时，供数据枢纽首屏与同步无阻塞调用）。
/// 优先请求精简当前视图 `/v1/billing/pricing?view=current`，异常时自动回退无参 `/v1/billing/pricing`。
pub async fn refresh_live_modules_fast(app: &AppState) -> bool {
    let mods_url = format!("{}/v1/catalog/modules", app.config.market_base);
    let pricing_current_url = format!("{}/v1/billing/pricing?view=current", app.config.market_base);
    let pricing_legacy_url = format!("{}/v1/billing/pricing", app.config.market_base);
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
            let started = std::time::Instant::now();
            match tokio::time::timeout(timeout, client.get(&pricing_current_url).send()).await {
                Ok(Ok(r)) if r.status().is_success() => r.json::<Value>().await.ok(),
                _ => {
                    let remain = timeout.saturating_sub(started.elapsed());
                    if remain.is_zero() {
                        return None;
                    }
                    match tokio::time::timeout(remain, client.get(&pricing_legacy_url).send()).await
                    {
                        Ok(Ok(r)) if r.status().is_success() => r.json::<Value>().await.ok(),
                        _ => None,
                    }
                }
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
    let mut pricing_revision = None;
    let mut flagship_active = false;
    if let Some(raw_pricing) = pricing_res {
        let summary = parse_pricing_catalog(&raw_pricing);
        pricing_revision = summary.revision;
        flagship_active = summary.flagship_active;
        for item in &mut parsed {
            if let Some(code) = item["code"].as_str()
                && let Some(title) = summary.module_titles.get(code)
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
    guard.pricing_revision = pricing_revision;
    guard.flagship_active = flagship_active;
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

    #[test]
    fn normalize_catalog_modules_parses_live_items_envelope() {
        let live_envelope = json!({
            "meta": {"schema_version": "1.0", "source": "sparkdata-control-plane"},
            "data": {
                "schema_version": "2026-10-11",
                "items": [
                    {"code": "basic", "on_sale_count": 27, "operation_count": 27, "max_rows": 10000},
                    {"code": "capital", "on_sale_count": 14, "operation_count": 14, "max_rows": 10000},
                    {"code": "financial", "on_sale_count": 41, "operation_count": 41, "max_rows": 10000},
                    {"code": "fund", "on_sale_count": 50, "operation_count": 50, "max_rows": 10000},
                    {"code": "index_sector", "on_sale_count": 35, "operation_count": 35, "max_rows": 10000},
                    {"code": "intraday", "on_sale_count": 8, "operation_count": 8, "max_rows": 10000},
                    {"code": "research", "on_sale_count": 10, "operation_count": 10, "max_rows": 10000},
                    {"code": "valuation", "on_sale_count": 12, "operation_count": 12, "max_rows": 10000}
                ]
            }
        });
        let mods = normalize_catalog_modules(&live_envelope);
        assert_eq!(mods.len(), 8);
        assert_eq!(
            mods.iter()
                .filter_map(|m| m["on_sale_count"].as_u64())
                .sum::<u64>(),
            197
        );
        assert_eq!(mods[5]["code"], "intraday");
        assert_eq!(mods[5]["name_zh"], "日内分时行情");
    }

    #[test]
    fn parse_pricing_catalog_handles_current_view_and_archived_flagship() {
        let current_active = json!({
            "data": {
                "policy_version": "modular-v1",
                "currency": "CNY",
                "revision": 4,
                "modules": [
                    {"code": "basic", "title_zh": "基础行情", "sale_enabled": true, "monthly_minor": 0},
                    {"code": "financial", "title_zh": "财务与基本面", "sale_enabled": true, "monthly_minor": 1500},
                    {"code": "index_sector", "title_zh": "指数与板块", "sale_enabled": true, "monthly_minor": 1500},
                    {"code": "capital", "title_zh": "资金与交易", "sale_enabled": true, "monthly_minor": 1500},
                    {"code": "valuation", "title_zh": "估值与因子", "sale_enabled": true, "monthly_minor": 1500},
                    {"code": "fund", "title_zh": "基金与 ETF", "sale_enabled": true, "monthly_minor": 1500},
                    {"code": "research", "title_zh": "一致预期与评级", "sale_enabled": true, "monthly_minor": 2900},
                    {"code": "intraday", "title_zh": "日内分时行情", "sale_enabled": true, "monthly_minor": 3900}
                ],
                "presets": [
                    {"code": "free", "title_zh": "免费版", "modules": [], "sale_enabled": true},
                    {"code": "flagship", "title_zh": "旗舰包", "modules": ["capital", "financial", "fund", "index_sector", "research", "valuation"], "intraday": false, "sale_enabled": true}
                ]
            }
        });
        let s1 = parse_pricing_catalog(&current_active);
        assert_eq!(s1.revision, Some(4));
        assert!(s1.flagship_active);
        assert_eq!(s1.module_titles.len(), 8);
        assert_eq!(
            s1.module_titles.get("research").map(String::as_str),
            Some("一致预期与评级")
        );

        // 旗舰预设归档下架或 presets 为空集合时必须优雅降级且不丢失模块标题
        let current_archived = json!({
            "data": {
                "revision": 6,
                "modules": [
                    {"code": "basic", "title_zh": "基础行情", "sale_enabled": true},
                    {"code": "intraday", "title_zh": "日内分时行情", "sale_enabled": true}
                ],
                "presets": [
                    {"code": "flagship", "title_zh": "旗舰包", "sale_enabled": false}
                ]
            }
        });
        let s2 = parse_pricing_catalog(&current_archived);
        assert_eq!(s2.revision, Some(6));
        assert!(!s2.flagship_active);
        assert_eq!(
            s2.module_titles.get("intraday").map(String::as_str),
            Some("日内分时行情")
        );
    }

    #[test]
    fn parse_pricing_catalog_supports_free_tier_and_bundles_with_graceful_degradation() {
        let bundles_active = json!({
            "data": {
                "revision": 7,
                "free_tier": {
                    "module": "basic",
                    "module_title_zh": "基础行情",
                    "modules": ["basic"]
                },
                "modules": [
                    {"code": "financial", "title_zh": "财务与基本面", "sale_enabled": true},
                    {"code": "index_sector", "title_zh": "指数与板块", "sale_enabled": true},
                    {"code": "capital", "title_zh": "资金与交易", "sale_enabled": true},
                    {"code": "valuation", "title_zh": "估值与因子", "sale_enabled": true},
                    {"code": "fund", "title_zh": "基金与 ETF", "sale_enabled": true},
                    {"code": "research", "title_zh": "一致预期与评级", "sale_enabled": true},
                    {"code": "intraday", "title_zh": "日内分时行情", "sale_enabled": true}
                ],
                "bundles": [
                    {
                        "code": "flagship_all_in",
                        "title_zh": "旗舰全量包",
                        "sale_enabled": true,
                        "modules": ["basic", "financial", "index_sector", "capital", "valuation", "fund", "research", "intraday"]
                    }
                ]
            }
        });
        let s_active = parse_pricing_catalog(&bundles_active);
        assert!(s_active.flagship_active);
        assert_eq!(s_active.active_module_codes.len(), 8);
        assert_eq!(
            s_active.module_titles.get("basic").map(String::as_str),
            Some("基础行情")
        );

        // 旗舰全量包下架、bundles 为空集合或 null 时均零报错优雅降级
        for degraded_bundles in [
            json!([]),
            Value::Null,
            json!([{"code": "flagship_all_in", "sale_enabled": false}]),
            json!([{"code": "flagship_all_in", "status": "off_sale"}]),
        ] {
            let payload = json!({
                "data": {
                    "free_tier": {"module": "basic", "module_title_zh": "基础行情"},
                    "modules": [
                        {"code": "financial", "title_zh": "财务与基本面", "sale_enabled": true}
                    ],
                    "bundles": degraded_bundles
                }
            });
            let s = parse_pricing_catalog(&payload);
            assert!(!s.flagship_active);
            assert!(s.active_module_codes.contains("basic"));
            assert!(s.active_module_codes.contains("financial"));
            assert_eq!(
                s.module_titles.get("financial").map(String::as_str),
                Some("财务与基本面")
            );
        }
    }

    #[test]
    fn extract_operation_module_prefers_authoritative_top_level_module() {
        // 清洗后的现网 `/v1/catalog/operations` 样本（无内部透传字段，
        // last_verified_at 为 null，顶层 module 为权威字段，required_plan 已废弃）
        let op = json!({
            "id": "sparkdata:AShareTickQuote",
            "operation": "AShareTickQuote",
            "module": "intraday",
            "required_plan": "free",
            "last_verified_at": null,
            "contract_reviewed_on": "2026-11-16",
            "subscription_policy": {
                "module": "intraday",
                "sale_status": "launch"
            }
        });
        assert_eq!(extract_operation_module(&op), Some("intraday"));

        // 顶层缺失时回退 subscription_policy.module；绝不依据 required_plan 推导
        let nested_only = json!({
            "operation": "FinancialStatement",
            "required_plan": "paid",
            "subscription_policy": { "module": "financial" }
        });
        assert_eq!(extract_operation_module(&nested_only), Some("financial"));

        let legacy_only = json!({
            "operation": "LegacyOp",
            "required_plan": "free"
        });
        assert_eq!(extract_operation_module(&legacy_only), None);

        let unmapped = json!({
            "operation": "InternalOp",
            "module": "unmapped"
        });
        assert_eq!(extract_operation_module(&unmapped), None);
    }
}
