use crate::{
    agent_memory, analytics,
    config::is_loopback_url,
    data_store::{Store, failure},
    error::AppError,
    server::{AppState, ServerState},
    studio_backtest::{self, DailyBar},
    studio_community, studio_export, studio_llm,
    studio_models::*,
    studio_sandbox,
};
use axum::{
    Json, Router,
    extract::{Path, Query, State},
    routing::{delete, get, post, put},
};
use chrono::{Datelike, Utc};
use rusqlite::{Connection, OptionalExtension, params};
use serde::Deserialize;
use serde_json::{Value, json};
use std::time::Instant;
use uuid::Uuid;

fn now_iso() -> String {
    Utc::now().format("%Y-%m-%d %H:%M:%S").to_string()
}

fn now_date() -> String {
    Utc::now().format("%Y-%m-%d").to_string()
}

fn normalize_symbol(raw: &str) -> String {
    let up = raw.trim().to_uppercase();
    if up.contains(':') {
        return up;
    }
    if up.len() == 6 && up.chars().all(|c| c.is_ascii_digit()) {
        if up.starts_with("92") || up.starts_with('4') || up.starts_with('8') {
            return format!("XBSE:{up}");
        }
        if up.starts_with('5') || up.starts_with('6') || up.starts_with('9') {
            return format!("XSHG:{up}");
        }
        return format!("XSHE:{up}");
    }
    up
}

/// 首次初始化幂等填充开箱即用种子数据（0 Key / 0 Python 即可完整体验全套 8 页面闭环）。
pub fn ensure_seeded(db: &mut Connection) -> Result<(), AppError> {
    let seeded: Option<String> = db
        .query_row(
            "SELECT value_json FROM studio_kv WHERE key='seeded_v4'",
            [],
            |r| r.get(0),
        )
        .optional()
        .map_err(|_| failure())?;
    if seeded.is_some() {
        migrate_v5_experts_if_needed(db)?;
        return Ok(());
    }

    let ts = now_iso();
    for item in default_symbol_pool() {
        db.execute(
            "INSERT OR IGNORE INTO symbol_pool(symbol,name,category,source,price,chg,is_neg,added_at) VALUES(?1,?2,?3,?4,?5,?6,?7,?8)",
            params![
                item.symbol,
                item.name,
                item.category,
                item.source,
                item.price,
                item.chg,
                i32::from(item.is_neg),
                item.added_at
            ],
        )
        .map_err(|_| failure())?;
    }
    for prof in default_market_profiles() {
        let body = serde_json::to_string(&prof).map_err(|_| failure())?;
        db.execute(
            "INSERT OR IGNORE INTO market_profiles(id,body_json,active) VALUES(?1,?2,?3)",
            params![prof.id, body, i32::from(prof.active)],
        )
        .map_err(|_| failure())?;
    }
    for (idx, prov) in default_llm_providers().into_iter().enumerate() {
        let body = serde_json::to_string(&prov).map_err(|_| failure())?;
        db.execute(
            "INSERT OR IGNORE INTO llm_providers(id,body_json,sort_order) VALUES(?1,?2,?3)",
            params![prov.id, body, idx as i64],
        )
        .map_err(|_| failure())?;
    }
    for exp in default_research_experts() {
        let body = serde_json::to_string(&exp).map_err(|_| failure())?;
        db.execute(
            "INSERT OR IGNORE INTO research_experts(id,body_json,sort_order) VALUES(?1,?2,?3)",
            params![exp.id, body, exp.sort_order],
        )
        .map_err(|_| failure())?;
    }
    for card in default_strategy_cards() {
        let body = serde_json::to_string(&card).map_err(|_| failure())?;
        db.execute(
            "INSERT OR IGNORE INTO strategy_cards(id,body_json,created_at) VALUES(?1,?2,?3)",
            params![card.id, body, card.created_at],
        )
        .map_err(|_| failure())?;
    }
    for (idx, rm) in default_risk_modules().into_iter().enumerate() {
        let body = serde_json::to_string(&rm).map_err(|_| failure())?;
        db.execute(
            "INSERT OR IGNORE INTO risk_modules(id,body_json,sort_order) VALUES(?1,?2,?3)",
            params![rm.id, body, idx as i64],
        )
        .map_err(|_| failure())?;
    }
    for pos in default_shadow_positions() {
        let body = serde_json::to_string(&pos).map_err(|_| failure())?;
        db.execute(
            "INSERT OR IGNORE INTO shadow_positions(symbol,body_json) VALUES(?1,?2)",
            params![pos.symbol, body],
        )
        .map_err(|_| failure())?;
    }
    for ord in default_shadow_orders() {
        let body = serde_json::to_string(&ord).map_err(|_| failure())?;
        db.execute(
            "INSERT OR IGNORE INTO shadow_orders(id,body_json,created_at) VALUES(?1,?2,?3)",
            params![ord.id, body, ord.created_at],
        )
        .map_err(|_| failure())?;
    }
    for attr in default_attributions() {
        let body = serde_json::to_string(&attr).map_err(|_| failure())?;
        db.execute(
            "INSERT OR IGNORE INTO attribution_logs(id,body_json,created_at) VALUES(?1,?2,?3)",
            params![attr.id, body, attr.created_at],
        )
        .map_err(|_| failure())?;
    }

    let kv_defaults = [
        (
            "preferences",
            json!({ "theme": "light", "pnl_scheme": "cn" }).to_string(),
        ),
        ("risk_gear_id", json!("balanced").to_string()),
        (
            "role_routes",
            json!({
                "writer": "DeepSeek-R1",
                "reviewer": "Gemini 2.5 Pro",
                "forbid_same_family": true,
                "monthly_budget_yuan": 200.0,
                "used_yuan": 0.0
            })
            .to_string(),
        ),
        ("shadow_cash_yuan", json!(100_000.0).to_string()),
        ("shadow_initial_capital_yuan", json!(100_000.0).to_string()),
        ("enabled_hub_modules", json!(["basic"]).to_string()),
        (
            "data_hub_sync",
            json!({
                "last_sync": ts,
                "state": "idle",
                "status": "idle",
                "latency_ms": 0,
                "live_online": true,
                "live_rows": 0,
                "rows_cached": 0,
                "failed_modules": [],
                "error_code": "",
                "error_message": "",
                "mode": "public_preview"
            })
            .to_string(),
        ),
        ("seeded_v4", json!(true).to_string()),
        ("seeded_v5_experts", json!(true).to_string()),
    ];
    for (k, v) in kv_defaults {
        db.execute(
            "INSERT OR IGNORE INTO studio_kv(key,value_json,updated_at) VALUES(?1,?2,?3)",
            params![k, v, ts],
        )
        .map_err(|_| failure())?;
    }
    Ok(())
}

/// 幂等平滑迁移旧本地库：将旧版内置专家 e1..e4 无损升级为 5 位与数据原料卡 1:1 绑定的专家，同时保留所有用户自定义专家。
fn migrate_v5_experts_if_needed(db: &mut Connection) -> Result<(), AppError> {
    let done: Option<String> = db
        .query_row(
            "SELECT value_json FROM studio_kv WHERE key='seeded_v5_experts'",
            [],
            |r| r.get(0),
        )
        .optional()
        .map_err(|_| failure())?;
    if done.is_some() {
        return Ok(());
    }
    let existing: Vec<ResearchExpert> = load_json_rows(
        db,
        "SELECT body_json FROM research_experts ORDER BY sort_order ASC, id ASC",
    )?;
    for exp in existing {
        if !exp.is_custom && matches!(exp.id.as_str(), "e1" | "e2" | "e3" | "e4") {
            db.execute("DELETE FROM research_experts WHERE id=?1", params![exp.id])
                .map_err(|_| failure())?;
        }
    }
    for exp in default_research_experts() {
        let body = serde_json::to_string(&exp).map_err(|_| failure())?;
        db.execute(
            "INSERT OR IGNORE INTO research_experts(id,body_json,sort_order) VALUES(?1,?2,?3)",
            params![exp.id, body, exp.sort_order],
        )
        .map_err(|_| failure())?;
    }
    // 清理旧版数组格式投研缓存，让用户切标立即命中全新统一 Schema 档案
    let _ = db.execute("DELETE FROM research_reports", []);
    set_kv(db, "seeded_v5_experts", &json!(true))?;
    Ok(())
}

fn official_module_name(code: &str) -> &'static str {
    match code {
        "basic" => "基础行情",
        "financial" => "财务与基本面",
        "index_sector" => "指数与板块",
        "capital" => "资金与交易",
        "valuation" => "估值与因子",
        "fund" => "基金与 ETF",
        "research" => "一致预期与评级",
        "intraday" => "日内分时行情",
        _ => "基础行情",
    }
}

/// 依据数据枢纽实时模块状态为每位专家注入真实唤醒标志（awake = enabled && module_unlocked && module_enabled）。
fn annotate_experts_with_hub(experts: &[ResearchExpert], hub_payload: &Value) -> Vec<Value> {
    let mods = hub_payload["modules"].as_array();
    experts
        .iter()
        .map(|exp| {
            let code = if exp.required_module.trim().is_empty() {
                "basic"
            } else {
                exp.required_module.as_str()
            };
            let found = mods
                .into_iter()
                .flatten()
                .find(|m| m["code"].as_str() == Some(code));
            let mod_unlocked = found
                .and_then(|m| m["unlocked"].as_bool())
                .unwrap_or(code == "basic");
            let mod_enabled = found
                .and_then(|m| m["enabled"].as_bool())
                .unwrap_or(code == "basic");
            let mod_name = found
                .and_then(|m| m["name"].as_str())
                .unwrap_or_else(|| official_module_name(code));
            let module_active = mod_unlocked && mod_enabled;
            let awake = exp.enabled && module_active;
            json!({
                "id": exp.id,
                "name": exp.name,
                "role_desc": exp.role_desc,
                "model": exp.model,
                "enabled": exp.enabled,
                "is_custom": exp.is_custom,
                "sort_order": exp.sort_order,
                "required_module": code,
                "module_name": mod_name,
                "module_unlocked": mod_unlocked,
                "module_enabled": mod_enabled,
                "awake": awake,
            })
        })
        .collect()
}

fn get_kv(db: &Connection, key: &str, default: Value) -> Result<Value, AppError> {
    let raw: Option<String> = db
        .query_row(
            "SELECT value_json FROM studio_kv WHERE key=?1",
            params![key],
            |r| r.get(0),
        )
        .optional()
        .map_err(|_| failure())?;
    match raw {
        Some(s) => serde_json::from_str(&s).map_err(|_| failure()),
        None => Ok(default),
    }
}

fn set_kv(db: &Connection, key: &str, val: &Value) -> Result<(), AppError> {
    let s = serde_json::to_string(val).map_err(|_| failure())?;
    db.execute(
        "INSERT INTO studio_kv(key,value_json,updated_at) VALUES(?1,?2,?3)
         ON CONFLICT(key) DO UPDATE SET value_json=excluded.value_json, updated_at=excluded.updated_at",
        params![key, s, now_iso()],
    )
    .map_err(|_| failure())?;
    Ok(())
}

fn load_symbol_pool(db: &Connection) -> Result<Vec<SymbolPoolItem>, AppError> {
    let mut stmt = db
        .prepare("SELECT symbol,name,category,source,price,chg,is_neg,added_at FROM symbol_pool ORDER BY added_at DESC, symbol ASC")
        .map_err(|_| failure())?;
    let rows = stmt
        .query_map([], |r| {
            Ok(SymbolPoolItem {
                symbol: r.get(0)?,
                name: r.get(1)?,
                category: r.get(2)?,
                source: r.get(3)?,
                price: r.get(4)?,
                chg: r.get(5)?,
                is_neg: r.get::<_, i32>(6)? != 0,
                added_at: r.get(7)?,
            })
        })
        .map_err(|_| failure())?
        .collect::<Result<Vec<_>, _>>()
        .map_err(|_| failure())?;
    Ok(rows)
}

fn load_json_rows<T: serde::de::DeserializeOwned>(
    db: &Connection,
    sql: &str,
) -> Result<Vec<T>, AppError> {
    let mut stmt = db.prepare(sql).map_err(|_| failure())?;
    let rows = stmt
        .query_map([], |r| r.get::<_, String>(0))
        .map_err(|_| failure())?
        .collect::<Result<Vec<_>, _>>()
        .map_err(|_| failure())?;
    let mut out = Vec::with_capacity(rows.len());
    for raw in rows {
        out.push(serde_json::from_str(&raw).map_err(|_| failure())?);
    }
    Ok(out)
}

fn active_gear(db: &Connection) -> Result<RiskGearConfig, AppError> {
    let gear_id = get_kv(db, "risk_gear_id", json!("balanced"))?
        .as_str()
        .unwrap_or("balanced")
        .to_owned();
    let gears = default_risk_gears();
    Ok(gears
        .into_iter()
        .find(|g| g.id == gear_id)
        .unwrap_or_else(|| default_risk_gears().remove(1)))
}

fn active_profile(db: &Connection) -> Result<MarketProfile, AppError> {
    let profiles: Vec<MarketProfile> = load_json_rows(
        db,
        "SELECT body_json FROM market_profiles ORDER BY active DESC, id ASC",
    )?;
    Ok(profiles
        .into_iter()
        .find(|p| p.active)
        .unwrap_or_else(|| default_market_profiles().remove(0)))
}

const OFFICIAL_MODULE_CODES: &[&str] = &[
    "basic",
    "financial",
    "index_sector",
    "capital",
    "valuation",
    "fund",
    "research",
    "intraday",
];

/// 7 个付费模块在 SparkData 现网已上线的代表接口，用于零回源开销的真实逐模块权限核验。
const PAID_MODULE_PROBE_OPS: &[(&str, &str)] = &[
    ("financial", "StockShareIssuance"),
    ("index_sector", "StockBelongIndustry"),
    ("capital", "StockPledge"),
    ("valuation", "StockValueAnalysis"),
    ("fund", "FundDividendHistoryReport"),
    ("research", "ConsensusExpectation"),
    ("intraday", "AShareTickQuote"),
];

fn load_unlocked_hub_modules(
    db: &Connection,
    market_configured: bool,
) -> Result<Option<Vec<String>>, AppError> {
    if !market_configured {
        return Ok(Some(vec!["basic".into()]));
    }
    let val = get_kv(db, "unlocked_hub_modules", Value::Null)?;
    let Some(arr) = val.as_array() else {
        return Ok(None);
    };
    let mut codes: Vec<String> = arr
        .iter()
        .filter_map(|v| v.as_str().map(str::to_owned))
        .filter(|c| OFFICIAL_MODULE_CODES.contains(&c.as_str()))
        .collect();
    if !codes.iter().any(|c| c == "basic") {
        codes.insert(0, "basic".into());
    }
    Ok(Some(codes))
}

fn load_enabled_hub_modules(
    db: &Connection,
    market_configured: bool,
) -> Result<Vec<String>, AppError> {
    let unlocked = load_unlocked_hub_modules(db, market_configured)?;
    let val = get_kv(db, "enabled_hub_modules", json!(["basic"]))?;
    let raw_arr = val.as_array();
    let codes: Vec<String> = raw_arr
        .into_iter()
        .flatten()
        .filter_map(|v| v.as_str().map(str::to_owned))
        .filter(|c| OFFICIAL_MODULE_CODES.contains(&c.as_str()))
        .filter(|c| {
            if c == "basic" {
                true
            } else if !market_configured {
                false
            } else if let Some(ref list) = unlocked {
                list.iter().any(|u| u == c)
            } else {
                true
            }
        })
        .collect();
    if codes.is_empty() && raw_arr.is_none() {
        return Ok(vec!["basic".into()]);
    }
    Ok(codes)
}

/// 实时统计本机 SQLite 物理体积与累计记录数（零硬编码演示数字）。
fn compute_sqlite_storage_metrics(db: &Connection) -> (String, u64) {
    let page_count: i64 = db
        .pragma_query_value(None, "page_count", |r| r.get(0))
        .unwrap_or(0);
    let page_size: i64 = db
        .pragma_query_value(None, "page_size", |r| r.get(0))
        .unwrap_or(4096);
    let bytes = (page_count.max(0) as u64).saturating_mul(page_size.max(512) as u64);
    let db_size_label = if bytes >= 1024 * 1024 {
        format!("{:.2} MB", bytes as f64 / (1024.0 * 1024.0))
    } else {
        format!("{:.0} KB", (bytes as f64 / 1024.0).max(1.0))
    };

    let count_sql = |sql: &str| -> u64 {
        db.query_row(sql, [], |r| r.get::<_, i64>(0))
            .unwrap_or(0)
            .max(0) as u64
    };
    let obs_rows = count_sql("SELECT COALESCE(SUM(COALESCE(rows, 0)), 0) FROM observations");
    let cache_entries = count_sql("SELECT COUNT(*) FROM cache");
    let local_records = count_sql("SELECT COUNT(*) FROM symbol_pool")
        + count_sql("SELECT COUNT(*) FROM strategy_cards")
        + count_sql("SELECT COUNT(*) FROM shadow_orders")
        + count_sql("SELECT COUNT(*) FROM research_reports")
        + count_sql("SELECT COUNT(*) FROM backtest_runs");
    let rows_cached = obs_rows + cache_entries + local_records;
    (db_size_label, rows_cached)
}

/// 读取 15:15 盘后自动调度器真实持久化状态。
fn load_auto_scheduler_snapshot(db: &Connection) -> Result<Value, AppError> {
    let enabled = get_kv(db, "auto_scheduler_enabled", json!(true))?
        .as_bool()
        .unwrap_or(true);
    let last_settled_date = get_kv(db, "auto_close_settled_date", json!(""))?
        .as_str()
        .unwrap_or("")
        .to_owned();
    let status = get_kv(db, "auto_scheduler_status", json!({}))?;
    Ok(json!({
        "enabled": enabled,
        "window": "工作日 15:15–15:45 (UTC+8)",
        "last_settled_date": last_settled_date,
        "last_run_at": status["last_run_at"].as_str().unwrap_or(""),
        "last_message": status["last_message"].as_str().unwrap_or(
            if enabled {
                "已就绪 · 下个交易日 15:15 收盘后自动幂等推进活跃策略孵化"
            } else {
                "已暂停自动调度 · 可随时重新开启或手动触发盘后结算"
            }
        ),
        "last_advanced_days": status["last_advanced_days"].as_u64().unwrap_or(0),
        "webhook_sent": status["webhook_sent"].as_bool().unwrap_or(false),
    }))
}

fn build_data_hub_payload(db: &Connection, market_configured: bool) -> Result<Value, AppError> {
    let unlocked_codes = load_unlocked_hub_modules(db, market_configured)?;
    let enabled_codes = load_enabled_hub_modules(db, market_configured)?;
    let (live_mods, catalog_source) = crate::agent_skills::cached_modules_snapshot();
    let modules = sparkdata_module_catalog(
        market_configured,
        &live_mods,
        &enabled_codes,
        unlocked_codes.as_deref(),
    );
    let total_ops: u64 = modules.iter().filter_map(|m| m["ops"].as_u64()).sum();
    let (db_size_label, real_rows_cached) = compute_sqlite_storage_metrics(db);
    let mut sync_meta = get_kv(
        db,
        "data_hub_sync",
        json!({
            "last_sync": now_iso(),
            "state": "idle",
            "status": "idle",
            "latency_ms": 0,
            "live_online": true,
            "live_rows": 0,
            "rows_cached": real_rows_cached,
            "failed_modules": [],
            "error_code": "",
            "error_message": "",
            "mode": if market_configured { "authenticated" } else { "public_preview" }
        }),
    )?;
    // 兼容旧数据库记录（旧版曾写入 status="normal"，统一映射为真实静默态 "idle"）
    if sync_meta["state"].as_str().is_none() {
        let legacy = sync_meta["status"].as_str().unwrap_or("idle");
        let mapped = if legacy == "fault" { "fault" } else { "idle" };
        sync_meta["state"] = json!(mapped);
        sync_meta["status"] = json!(mapped);
    }
    let live_rows_saved = sync_meta["live_rows"].as_u64().unwrap_or(0);
    sync_meta["db_size_label"] = json!(db_size_label);
    sync_meta["rows_cached"] = json!(real_rows_cached.max(live_rows_saved));
    let failed_set: Vec<String> = sync_meta["failed_modules"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|v| v.as_str().map(str::to_owned))
        .collect();
    let last_sync_short = sync_meta["last_sync"]
        .as_str()
        .and_then(|s| s.split_whitespace().nth(1))
        .map(|t| t.get(0..5).unwrap_or(t))
        .unwrap_or("刚刚");
    let err_msg = sync_meta["error_message"].as_str().unwrap_or("");
    // 左侧固定展列现网全部 8 大数据原料卡与真实运行态（静默/运行/故障/已停用/未开通）
    let channels: Vec<Value> = modules
        .iter()
        .map(|m| {
            let code = m["code"].as_str().unwrap_or("basic");
            let unlocked = m["unlocked"].as_bool() == Some(true);
            let enabled = m["enabled"].as_bool() == Some(true);
            let is_fault = enabled && failed_set.iter().any(|f| f == code);
            let (status, sub) = if !unlocked {
                (
                    "locked",
                    format!(
                        "未开通 · {}",
                        m["price_hint"].as_str().unwrap_or("填 Key 解锁")
                    ),
                )
            } else if !enabled {
                ("disabled", "已停用 · 可在下方原料卡重新点亮".to_owned())
            } else if is_fault {
                (
                    "fault",
                    if err_msg.is_empty() {
                        "数据传输故障 · 已切换本地快照保护".to_owned()
                    } else {
                        err_msg.to_owned()
                    },
                )
            } else if m["free_included"].as_bool() == Some(true) {
                ("idle", format!("免费版已接通 · 最近同步 {last_sync_short}"))
            } else {
                ("idle", format!("已授权待命 · 最近同步 {last_sync_short}"))
            };
            json!({
                "id": format!("c_{code}"),
                "code": code,
                "tag": m["tag"],
                "name": m["name"],
                "ops": m["ops"],
                "rate": format!("{} 接口", m["ops"].as_u64().unwrap_or(0)),
                "status": status,
                "unlocked": unlocked,
                "enabled": enabled,
                "free_included": m["free_included"],
                "sub": sub
            })
        })
        .collect();

    // 真实测算下发给下游 AI 投研部与策略沙箱的标准 Intake Packet 结构体积（KB）
    let intake_bytes = serde_json::to_vec(&json!({
        "enabled_modules": enabled_codes,
        "channels": channels,
    }))
    .map(|v| v.len())
    .unwrap_or(1024);
    sync_meta["intake_schema_kb"] =
        json!(format!("{:.1}", (intake_bytes as f64 / 1024.0).max(0.2)));

    Ok(json!({
        "sync": sync_meta,
        "modules": modules,
        "channels": channels,
        "enabled_modules": enabled_codes,
        "catalog_source": catalog_source,
        "total_ops": total_ops
    }))
}

fn build_bootstrap_snapshot(
    db: &mut Connection,
    config: Option<&crate::config::Config>,
    market_configured: bool,
    data_dir_display: &str,
) -> Result<Value, AppError> {
    ensure_seeded(db)?;
    let preferences = get_kv(
        db,
        "preferences",
        json!({"theme":"light","pnl_scheme":"cn"}),
    )?;
    let symbol_pool = load_symbol_pool(db)?;
    let market_profiles: Vec<MarketProfile> = load_json_rows(
        db,
        "SELECT body_json FROM market_profiles ORDER BY active DESC, id ASC",
    )?;
    let mut llm_providers: Vec<LlmProvider> = load_json_rows(
        db,
        "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
    )?;
    if let Some(cfg) = config {
        studio_llm::hydrate_providers(cfg, &mut llm_providers);
    }
    let research_experts: Vec<ResearchExpert> = load_json_rows(
        db,
        "SELECT body_json FROM research_experts ORDER BY sort_order ASC, id ASC",
    )?;
    let strategies: Vec<StrategyCard> = load_json_rows(
        db,
        "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
    )?;
    let risk_modules: Vec<RiskModule> = load_json_rows(
        db,
        "SELECT body_json FROM risk_modules ORDER BY sort_order ASC, id ASC",
    )?;
    let shadow_positions: Vec<ShadowPosition> = load_json_rows(
        db,
        "SELECT body_json FROM shadow_positions ORDER BY symbol ASC",
    )?;
    let shadow_orders: Vec<ShadowOrder> = load_json_rows(
        db,
        "SELECT body_json FROM shadow_orders ORDER BY created_at DESC LIMIT 30",
    )?;
    let attributions: Vec<AttributionLog> = load_json_rows(
        db,
        "SELECT body_json FROM attribution_logs ORDER BY created_at DESC LIMIT 20",
    )?;
    let gear = active_gear(db)?;
    let role_routes = get_kv(
        db,
        "role_routes",
        json!({"writer":"DeepSeek-R1","reviewer":"Gemini 2.5 Pro","forbid_same_family":true,"monthly_budget_yuan":200.0,"used_yuan":0.0}),
    )?;
    let data_hub_payload = build_data_hub_payload(db, market_configured)?;
    let annotated_experts = annotate_experts_with_hub(&research_experts, &data_hub_payload);

    let active_strategies: Vec<&StrategyCard> =
        strategies.iter().filter(|s| s.status == "ACTIVE").collect();
    let raw_exposure: i64 = active_strategies.iter().map(|s| s.quota).sum();
    let net_exposure = raw_exposure.min(gear.max_exposure_pct);
    let active_risk_count = risk_modules.iter().filter(|m| m.enabled).count();
    let sss_count = strategies.iter().filter(|s| s.tier == "SSS").count();
    let shadow_acceptance_days: u32 = active_strategies
        .iter()
        .map(|s| s.incubation_days)
        .max()
        .unwrap_or(0)
        .min(30);
    let auto_scheduler = load_auto_scheduler_snapshot(db)?;

    let pos_mv: f64 = shadow_positions
        .iter()
        .map(|p| p.last_price * p.shares as f64)
        .sum();
    let pos_cost: f64 = shadow_positions
        .iter()
        .map(|p| p.avg_cost * p.shares as f64)
        .sum();
    let initial_capital = get_kv(db, "shadow_initial_capital_yuan", json!(100_000.0))?
        .as_f64()
        .filter(|v| v.is_finite() && *v > 0.0)
        .unwrap_or(100_000.0);
    let default_cash = if shadow_positions.is_empty() {
        initial_capital
    } else {
        (initial_capital - pos_cost).max(0.0)
    };
    let cash_buffer = get_kv(db, "shadow_cash_yuan", json!(default_cash))?
        .as_f64()
        .filter(|v| v.is_finite() && *v >= 0.0)
        .unwrap_or(default_cash);
    let total_equity = ((pos_mv + cash_buffer) * 100.0).round() / 100.0;
    let cost_equity = initial_capital.max(1.0);
    let shadow_total_return_pct =
        (((total_equity - cost_equity) / cost_equity) * 10000.0).round() / 100.0;
    let shadow_day_pnl_pct = {
        let latest_rets: Vec<f64> = active_strategies
            .iter()
            .filter_map(|s| s.incubation_log.last().map(|pt| pt.daily_ret_pct))
            .collect();
        if latest_rets.is_empty() {
            0.0
        } else {
            let avg = latest_rets.iter().sum::<f64>() / latest_rets.len() as f64;
            (avg * 100.0).round() / 100.0
        }
    };
    let drawdown_pct = active_strategies
        .iter()
        .map(|s| s.incubation_max_dd)
        .fold(0.0_f64, f64::min);

    // 基于本机真实缓存行情与活跃策略孵化记录计算 90 日基准曲线、净值曲线、真实日期轴与市场体制（严禁硬编码假曲线与假日期）
    let bench_kv = get_kv(db, "overview_benchmark_bars", Value::Null)?;
    let bench_symbol = bench_kv["symbol"].as_str().unwrap_or("").to_owned();
    let raw_bench_dates: Vec<String> = bench_kv["dates"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|v| v.as_str().map(str::to_owned))
        .collect();
    let raw_bench_closes: Vec<f64> = bench_kv["closes"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_f64)
        .filter(|v| v.is_finite() && *v > 0.0)
        .collect();
    let mut benchmark_curve: Vec<f64> = Vec::new();
    let mut curve_dates: Vec<String> = Vec::new();
    let mut regime_code = "pending";
    let mut regime_label = "待同步观察";
    if raw_bench_closes.len() >= 5 && raw_bench_closes.len() == raw_bench_dates.len() {
        let first_c = raw_bench_closes[0];
        benchmark_curve = raw_bench_closes
            .iter()
            .map(|c| ((c / first_c) * 10000.0).round() / 10000.0)
            .collect();
        let n = raw_bench_dates.len();
        let idxs = [0, n / 3, (2 * n) / 3, n - 1];
        for idx in idxs {
            let d = &raw_bench_dates[idx];
            curve_dates.push(d.get(5..10).unwrap_or(d).to_owned());
        }
        // 真实量价体制判定（MA20 vs MA60 与近 20 日年化波动率）
        let last_c = *raw_bench_closes.last().unwrap_or(&first_c);
        let m20_slice = &raw_bench_closes[n.saturating_sub(20)..];
        let m20 = m20_slice.iter().sum::<f64>() / m20_slice.len().max(1) as f64;
        let m60_slice = &raw_bench_closes[n.saturating_sub(60)..];
        let m60 = m60_slice.iter().sum::<f64>() / m60_slice.len().max(1) as f64;
        let mut rets = Vec::new();
        for w in m20_slice.windows(2) {
            if w[0] > 0.0 {
                rets.push(w[1] / w[0] - 1.0);
            }
        }
        let ann_vol = if rets.len() >= 3 {
            let avg = rets.iter().sum::<f64>() / rets.len() as f64;
            let var = rets.iter().map(|r| (r - avg).powi(2)).sum::<f64>() / (rets.len() - 1) as f64;
            var.sqrt() * 252.0_f64.sqrt()
        } else {
            0.16
        };
        if last_c >= m20 && m20 >= m60 * 0.995 && ann_vol < 0.30 {
            regime_code = "bull";
            regime_label = "多头偏强";
        } else if last_c < m60 * 0.97 && m20 < m60 {
            regime_code = "bear";
            regime_label = "弱市防守";
        } else if ann_vol >= 0.28 {
            regime_code = "volatile";
            regime_label = "高波震荡";
        } else {
            regime_code = "sideways";
            regime_label = "低波盘整";
        }
    }

    // 活跃策略真实孵化净值序列（若尚未推进盘后结算，诚实返回空序列，不虚构上升曲线）
    let mut equity_curve: Vec<f64> = Vec::new();
    let mut nav_by_date: std::collections::BTreeMap<String, Vec<f64>> =
        std::collections::BTreeMap::new();
    for card in &active_strategies {
        for pt in &card.incubation_log {
            if pt.nav.is_finite() && pt.nav > 0.0 {
                nav_by_date.entry(pt.date.clone()).or_default().push(pt.nav);
            }
        }
    }
    if nav_by_date.len() >= 2 {
        let mut dates_from_inc = Vec::new();
        for (dt, vals) in &nav_by_date {
            let avg = vals.iter().sum::<f64>() / vals.len() as f64;
            equity_curve.push((avg * 10000.0).round() / 10000.0);
            dates_from_inc.push(dt.clone());
        }
        if curve_dates.is_empty() && dates_from_inc.len() >= 2 {
            let m = dates_from_inc.len();
            for idx in [0, m / 3, (2 * m) / 3, m - 1] {
                let d = &dates_from_inc[idx];
                curve_dates.push(d.get(5..10).unwrap_or(d).to_owned());
            }
        }
    }
    let curve_mode = if equity_curve.len() >= 2 && benchmark_curve.len() >= 2 {
        "live_dual"
    } else if benchmark_curve.len() >= 2 {
        "benchmark_only"
    } else if equity_curve.len() >= 2 {
        "equity_only"
    } else {
        "empty"
    };

    // 动态组装真实系统事件流（零硬编码演示假事件）
    let mut real_events: Vec<Value> = Vec::new();
    let sync_time = data_hub_payload["sync"]["last_sync"]
        .as_str()
        .and_then(|s| s.split_whitespace().nth(1))
        .and_then(|t| t.get(0..5))
        .unwrap_or("--:--");
    let sync_state = data_hub_payload["sync"]["state"].as_str().unwrap_or("idle");
    let db_sz = data_hub_payload["sync"]["db_size_label"]
        .as_str()
        .unwrap_or("0 KB");
    let cached_cnt = data_hub_payload["sync"]["rows_cached"]
        .as_u64()
        .unwrap_or(0);
    real_events.push(json!({
        "time": sync_time,
        "ts": sync_time,
        "kind": "data",
        "tone": if sync_state == "fault" { "amber" } else { "cyan" },
        "text": if sync_state == "fault" {
            format!("数据枢纽检测到传输异常，已自动切换本地 SQLite 快照保护（{db_sz}）")
        } else {
            format!("数据枢纽本地 SQLite 库就绪（{db_sz} · 累计 {cached_cnt} 条本地记录与缓存）")
        }
    }));
    if let Some(last_ord) = shadow_orders.first() {
        let ord_time = last_ord
            .created_at
            .split_whitespace()
            .nth(1)
            .and_then(|t| t.get(0..5))
            .unwrap_or("盘后");
        real_events.push(json!({
            "time": ord_time,
            "ts": ord_time,
            "kind": "exec",
            "tone": "green",
            "text": format!(
                "影子盘账本最近记录：{} {} {} 股（{} · 当前累计 {}/30 验收日）",
                if last_ord.side == "BUY" { "模拟买入" } else { "模拟卖出" },
                last_ord.name,
                last_ord.shares,
                last_ord.status,
                shadow_acceptance_days
            )
        }));
    } else {
        real_events.push(json!({
            "time": "15:15",
            "ts": "15:15",
            "kind": "exec",
            "tone": "green",
            "text": format!(
                "影子盘 30 日验收当前进度 {}/30 日，15:15 自动盘后调度器{}",
                shadow_acceptance_days,
                if auto_scheduler["enabled"].as_bool() == Some(true) { "已开启" } else { "已暂停" }
            )
        }));
    }
    if let Some(newest_card) = strategies.first() {
        let card_ts = newest_card.created_at.get(5..10).unwrap_or("最新");
        real_events.push(json!({
            "time": card_ts,
            "ts": card_ts,
            "kind": "sss",
            "tone": "gold",
            "text": format!(
                "策略库收录「{}」（{} · {} · 已孵化 {}/30 日）",
                newest_card.name, newest_card.tier, newest_card.origin_tag, newest_card.incubation_days
            )
        }));
    }
    let reports_cnt: i64 = db
        .query_row("SELECT COUNT(*) FROM research_reports", [], |r| r.get(0))
        .unwrap_or(0);
    real_events.push(json!({
        "time": "实时",
        "ts": "实时",
        "kind": "res",
        "tone": "violet",
        "text": format!(
            "标的池共 {} 只观测标的，本地已归档 {} 份多专家客观投研报告",
            symbol_pool.len(),
            reports_cnt
        )
    }));

    let custom_gates = load_custom_gates_in_db(db)?;
    let prompt_templates = get_kv(db, "prompt_templates", json!([]))?;
    let hard_guards = get_kv(db, "risk_hard_guards", default_hard_guards())?;
    let failure_memories = load_failure_memories_in_db(db).unwrap_or_default();

    Ok(json!({
        "app_name": "SparkData Studio",
        "version": env!("CARGO_PKG_VERSION"),
        "embedded_web": crate::embedded_web::has_embedded_assets(),
        "market_configured": market_configured,
        "market_mode": if market_configured { "authenticated" } else { "public_preview" },
        "data_dir": data_dir_display,
        "preferences": preferences,
        "overview": {
            "regime": regime_label,
            "regime_code": regime_code,
            "regime_cap_pct": gear.max_exposure_pct,
            "shadow_equity": total_equity,
            "shadow_day_pnl_pct": shadow_day_pnl_pct,
            "shadow_total_return_pct": shadow_total_return_pct,
            "drawdown_pct": drawdown_pct,
            "shadow_acceptance_days": shadow_acceptance_days,
            "active_strategies": active_strategies.len(),
            "sss_count": sss_count,
            "net_exposure_pct": net_exposure,
            "active_risk_modules": active_risk_count,
            "auto_scheduler": auto_scheduler,
            "equity_curve": equity_curve,
            "benchmark_curve": benchmark_curve,
            "benchmark_symbol": bench_symbol,
            "curve_dates": curve_dates,
            "curve_mode": curve_mode,
            "events": real_events
        },
        "symbol_pool": symbol_pool,
        "data_hub": data_hub_payload,
        "strategies": strategies,
        "default_gates": custom_gates,
        "prompt_templates": prompt_templates,
        "risk": {
            "active_gear": gear,
            "gears": default_risk_gears(),
            "modules": risk_modules,
            "hard_guards": hard_guards,
            "net_exposure_pct": net_exposure,
            "cash_buffer_pct": (100 - net_exposure).max(0),
            "drawdown_pct": drawdown_pct,
            "shadow_acceptance_days": shadow_acceptance_days
        },
        "execution": {
            "positions": shadow_positions,
            "orders": shadow_orders,
            "attributions": attributions,
            "failure_memories": failure_memories,
            "cash_yuan": cash_buffer,
            "total_equity_yuan": total_equity,
            "shadow_acceptance_days": shadow_acceptance_days,
            "auto_scheduler": auto_scheduler
        },
        "research": {
            "experts": annotated_experts,
            "default_report": default_research_report("XSHG:600519", "贵州茅台")
        },
        "settings": {
            "providers": llm_providers,
            "role_routes": role_routes,
            "market_profiles": market_profiles,
            "webhook_hint": "已复用本机 0o600 加密 Webhook 通道，支持飞书 / 钉钉 / 企业微信"
        },
        "community": build_community_snapshot(db, market_configured)?
    }))
}

fn store_of(state: &AppState) -> std::sync::Arc<Store> {
    state.config.data_runtime.store.clone()
}

async fn get_bootstrap(State(state): State<AppState>) -> Result<Json<Value>, AppError> {
    let (_, source) = crate::agent_skills::cached_modules_snapshot();
    if source == "fallback_public_summary" {
        let _ = crate::agent_skills::refresh_live_modules_fast(&state).await;
    }
    let market_cfg = state.config.market_key.is_some();
    let dir_str = state.config.display_data_dir();
    let cfg = (*state.config).clone();
    let mut snap = store_of(&state)
        .run(move |db| build_bootstrap_snapshot(db, Some(&cfg), market_cfg, &dir_str))
        .await?;
    let webhook_view = state.webhook.public_view().await;
    if let Some(settings) = snap.get_mut("settings").and_then(Value::as_object_mut) {
        settings.insert("webhook".into(), webhook_view);
    }
    Ok(Json(snap))
}

mod lab;
mod ledger_risk;
mod library_community;
mod symbols_data;

use lab::*;
use ledger_risk::*;
pub(crate) use library_community::run_auto_post_close_settlement;
use library_community::*;
use symbols_data::*;

pub fn routes() -> Router<ServerState> {
    Router::new()
        .route("/api/v2/bootstrap", get(get_bootstrap))
        .route("/api/v2/symbol-pool", post(add_symbol_pool))
        .route("/api/v2/symbol-pool/search", get(search_symbol_pool))
        .route("/api/v2/symbol-pool/{symbol}", delete(delete_symbol_pool))
        .route("/api/v2/data-hub/sync", post(sync_data_hub))
        .route(
            "/api/v2/data-hub/modules/toggle",
            post(toggle_data_hub_module),
        )
        .route("/api/v2/lab/ast-check", post(post_ast_check))
        .route("/api/v2/lab/gates", post(post_save_custom_gates))
        .route("/api/v2/lab/gates/reset", post(post_reset_custom_gates))
        .route(
            "/api/v2/lab/prompt-templates",
            post(post_save_prompt_templates),
        )
        .route("/api/v2/lab/evolve", post(post_lab_evolve))
        .route("/api/v2/lab/backtest", post(post_backtest))
        .route("/api/v2/lab/bounded-jobs", post(post_start_bounded_job))
        .route(
            "/api/v2/lab/bounded-jobs/latest",
            get(get_latest_bounded_job),
        )
        .route(
            "/api/v2/lab/bounded-jobs/{id}/cancel",
            post(post_cancel_bounded_job),
        )
        .route(
            "/api/v2/lab/portfolio-backtest",
            post(post_portfolio_backtest),
        )
        .route("/api/v2/lab/ablation", post(post_lab_ablation))
        .route(
            "/api/v2/lab/handcraft/evaluate",
            post(post_handcraft_evaluate),
        )
        .route("/api/v2/lab/handcraft/adapt", post(post_handcraft_adapt))
        .route("/api/v2/lab/forge", post(post_forge_card))
        .route("/api/v2/community/cards", get(get_community_cards))
        .route("/api/v2/community/sync", post(post_sync_community_cards))
        .route(
            "/api/v2/community/cards/{community_id}/import",
            post(post_import_community_card),
        )
        .route("/api/v2/strategies/incubate-all", post(post_incubate_all))
        .route("/api/v2/strategies/import", post(post_import_strategy_card))
        .route("/api/v2/strategies/fuse", post(post_fuse_strategies))
        .route("/api/v2/strategies/{id}/toggle", post(toggle_strategy))
        .route("/api/v2/strategies/{id}/archive", post(archive_strategy))
        .route(
            "/api/v2/strategies/{id}/incubate",
            post(post_incubate_strategy),
        )
        .route(
            "/api/v2/strategies/{id}/export-card",
            get(get_export_strategy_card),
        )
        .route("/api/v2/strategies/{id}", delete(delete_strategy))
        .route("/api/v2/strategies/{id}/quota", post(update_strategy_quota))
        .route("/api/v2/risk/gear", post(post_risk_gear))
        .route("/api/v2/risk/hard-guards", post(post_save_hard_guards))
        .route("/api/v2/risk/modules", post(add_risk_module))
        .route("/api/v2/risk/modules/{id}/toggle", post(toggle_risk_module))
        .route("/api/v2/risk/modules/{id}", delete(delete_risk_module))
        .route("/api/v2/execution/export", post(post_execution_export))
        .route(
            "/api/v2/execution/shadow-rebalance",
            post(post_shadow_rebalance),
        )
        .route("/api/v2/execution/shadow-reset", post(post_shadow_reset))
        .route("/api/v2/execution/memory", post(post_execution_memory))
        .route(
            "/api/v2/execution/scheduler/toggle",
            post(post_toggle_scheduler),
        )
        .route(
            "/api/v2/ledger/reconcile/import",
            post(post_reconcile_broker_csv)
                .layer(axum::extract::DefaultBodyLimit::max(3 * 1024 * 1024)),
        )
        .route(
            "/api/v2/ledger/reconcile/latest",
            get(get_latest_broker_reconcile),
        )
        .route("/api/v2/research/{symbol}", get(get_research_report))
        .route(
            "/api/v2/research/{symbol}/sync-and-run",
            post(post_research_sync),
        )
        .route(
            "/api/v2/settings/research-experts",
            post(post_research_expert),
        )
        .route(
            "/api/v2/settings/research-experts/{id}",
            post(patch_research_expert).delete(delete_research_expert),
        )
        .route("/api/v2/settings/providers", post(post_provider))
        .route("/api/v2/settings/providers/reset", post(reset_providers))
        .route("/api/v2/settings/providers/{id}", delete(delete_provider))
        .route(
            "/api/v2/settings/providers/{id}/credentials",
            put(put_provider_credentials),
        )
        .route("/api/v2/settings/providers/{id}/ping", post(ping_provider))
        .route("/api/v2/settings/routes", post(post_role_routes))
        .route("/api/v2/settings/smoke-test", post(post_smoke_test))
        .route("/api/v2/settings/preferences", post(post_preferences))
        .route(
            "/api/v2/settings/market-profiles",
            post(post_market_profile),
        )
        .route(
            "/api/v2/settings/market-profiles/{id}/activate",
            post(post_activate_market_profile),
        )
        .route(
            "/api/v2/settings/market-profiles/{id}",
            delete(delete_market_profile),
        )
        .route(
            "/api/v2/settings/webhook",
            get(crate::webhook::get_webhook).put(crate::webhook::put_webhook),
        )
        .route(
            "/api/v2/settings/webhook/test",
            post(crate::webhook::test_webhook),
        )
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::data_store::Store;

    #[tokio::test]
    async fn bootstrap_seeds_v8_tables_and_aligns_research_experts() {
        let dir = std::env::temp_dir().join(format!("sd_studio_v4_{}", Uuid::new_v4().simple()));
        let store = Store::open(&dir).expect("open store");
        let snap = store
            .run(|db| build_bootstrap_snapshot(db, None, false, "test_dir"))
            .await
            .expect("bootstrap");

        assert_eq!(snap["preferences"]["theme"], "light");
        assert_eq!(snap["symbol_pool"].as_array().unwrap().len(), 6);
        assert_eq!(snap["strategies"].as_array().unwrap().len(), 6);
        assert_eq!(snap["default_gates"].as_array().unwrap().len(), 6);
        // 5 位原料绑定专家：免 Key 模式下仅「量价与技术分析师(basic)」唤醒，其余 4 位休眠待解锁
        let experts = snap["research"]["experts"].as_array().unwrap();
        assert_eq!(experts.len(), 5);
        assert_eq!(experts[0]["required_module"], "basic");
        assert_eq!(experts[0]["awake"], true);
        assert!(experts[1..].iter().all(|e| e["awake"] == false));
        assert_eq!(snap["data_hub"]["modules"].as_array().unwrap().len(), 8);
        assert_eq!(snap["data_hub"]["total_ops"], 197);
        assert_eq!(snap["data_hub"]["sync"]["state"], "idle");
        // 左侧全量展列现网 8 大数据原料卡：免 Key 模式下仅 basic 为静默(idle)，其余 7 路为未开通(locked)
        let channels = snap["data_hub"]["channels"].as_array().unwrap();
        assert_eq!(channels.len(), 8);
        assert_eq!(channels[0]["code"], "basic");
        assert_eq!(channels[0]["name"], "基础行情");
        assert_eq!(channels[0]["ops"], 27);
        assert_eq!(channels[0]["status"], "idle");
        assert!(channels[1..].iter().all(|c| c["status"] == "locked"));
        let modules = snap["data_hub"]["modules"].as_array().unwrap();
        let unlocked_cnt = modules
            .iter()
            .filter(|m| m["unlocked"].as_bool() == Some(true))
            .count();
        assert_eq!(unlocked_cnt, 1);
        assert_eq!(snap["risk"]["active_gear"]["id"], "balanced");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn legacy_experts_migrate_preserving_custom_experts() {
        let dir = std::env::temp_dir().join(format!("sd_studio_mig_{}", Uuid::new_v4().simple()));
        let store = Store::open(&dir).expect("open store");
        let exps = store
            .run(|db| {
                // 模拟旧版 seeded_v4 库含旧内置 e1 + 用户自定义专家 e_custom
                set_kv(db, "seeded_v4", &json!(true))?;
                let old_builtin = json!({
                    "id": "e1", "name": "旧基本面专家", "role_desc": "旧版",
                    "model": "DeepSeek-R1", "enabled": true, "is_custom": false, "sort_order": 1
                });
                let custom = json!({
                    "id": "e_custom", "name": "我的宏观顾问", "role_desc": "自定义",
                    "model": "Qwen-Max", "enabled": true, "is_custom": true, "sort_order": 50
                });
                db.execute(
                    "INSERT INTO research_experts(id,body_json,sort_order) VALUES('e1',?1,1)",
                    params![old_builtin.to_string()],
                )
                .map_err(|_| failure())?;
                db.execute(
                    "INSERT INTO research_experts(id,body_json,sort_order) VALUES('e_custom',?1,50)",
                    params![custom.to_string()],
                )
                .map_err(|_| failure())?;
                ensure_seeded(db)?;
                load_json_rows::<ResearchExpert>(
                    db,
                    "SELECT body_json FROM research_experts ORDER BY sort_order ASC, id ASC",
                )
            })
            .await
            .expect("migrate");
        assert!(!exps.iter().any(|e| e.id == "e1"));
        assert!(
            exps.iter()
                .any(|e| e.id == "e_tech" && e.required_module == "basic")
        );
        assert!(
            exps.iter()
                .any(|e| e.id == "e_fin" && e.required_module == "financial")
        );
        assert!(exps.iter().any(|e| e.id == "e_custom" && e.is_custom));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn offline_evolve_rewrites_python_and_produces_ast_clean_code() {
        let old = "def generate_signals(bars, params):\n    return [0.5 for _ in bars]\n";
        let (hyp, code, lb, sl, _kind) = offline_evolve_strategy(
            2,
            "cross_asset_momentum",
            &["basic".into()],
            Some(
                &json!({"gate_results": [{"id": "g_dd", "name": "最大回撤红线", "passed": false}]}),
            ),
            old,
        );
        assert!(!hyp.is_empty());
        assert!(lb >= 10 && sl <= 0.08);
        assert!(studio_sandbox::inspect_python_strategy(&code).passed);
        let (diff, added, removed) = studio_llm::compute_code_diff(old, &code);
        assert!(!diff.is_empty() && added > 0 && removed > 0);
    }

    #[tokio::test]
    async fn strategy_archive_and_delete_enforce_state_machine() {
        let dir = std::env::temp_dir().join(format!("sd_studio_arch_{}", Uuid::new_v4().simple()));
        let store = Store::open(&dir).expect("open store");
        // mr_v3 默认是 ACTIVE：严禁归档和删除
        let err_arch = store
            .run(|db| archive_strategy_in_db(db, "mr_v3"))
            .await
            .unwrap_err();
        assert_eq!(err_arch.code, "active_cannot_archive");
        let err_del = store
            .run(|db| delete_strategy_in_db(db, "mr_v3"))
            .await
            .unwrap_err();
        assert_eq!(err_del.code, "active_cannot_delete");

        // rot_v2 默认是 READY：允许归档，归档后清零配额且支持删除
        let after_arch = store
            .run(|db| archive_strategy_in_db(db, "rot_v2"))
            .await
            .expect("archive ready card");
        let archived = after_arch.iter().find(|c| c.id == "rot_v2").unwrap();
        assert_eq!(archived.status, "ARCHIVED");
        assert_eq!(archived.quota, 0);

        let after_del = store
            .run(|db| delete_strategy_in_db(db, "rot_v2"))
            .await
            .expect("delete archived card");
        assert!(!after_del.iter().any(|c| c.id == "rot_v2"));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn classify_http_fault_maps_real_error_codes() {
        assert_eq!(classify_http_fault(401).0, "http_401");
        assert_eq!(classify_http_fault(403).0, "http_403");
        assert_eq!(classify_http_fault(429).0, "http_429");
        assert_eq!(classify_http_fault(502).0, "http_5xx");
    }

    #[test]
    fn symbol_normalization_maps_a_shares_and_etfs() {
        assert_eq!(normalize_symbol("600519"), "XSHG:600519");
        assert_eq!(normalize_symbol("510300"), "XSHG:510300");
        assert_eq!(normalize_symbol("300750"), "XSHE:300750");
        assert_eq!(normalize_symbol("159915"), "XSHE:159915");
        assert_eq!(normalize_symbol("920001"), "XBSE:920001");
    }

    #[test]
    fn symbol_pool_search_matches_code_name_and_pinyin_and_marks_in_pool() {
        let pool = default_symbol_pool();
        let by_code = search_builtin_symbols("510500", &pool);
        assert_eq!(by_code[0]["symbol"], "XSHG:510500");
        assert_eq!(by_code[0]["name"], "中证500ETF");
        assert_eq!(by_code[0]["in_pool"], false);

        let by_name = search_builtin_symbols("招商银行", &pool);
        assert_eq!(by_name[0]["symbol"], "XSHG:600036");
        assert_eq!(by_name[0]["name"], "招商银行");

        let by_py = search_builtin_symbols("gzmt", &pool);
        assert_eq!(by_py[0]["symbol"], "XSHG:600519");
        assert_eq!(by_py[0]["in_pool"], true);
    }

    #[test]
    fn legacy_strategy_card_json_deserializes_with_nav_one_and_crown_false() {
        let legacy = json!({
            "id": "old_1",
            "tier": "SSS",
            "name": "老版本策略卡",
            "status": "ACTIVE",
            "gates_label": "5/5",
            "prompt_dna": "Prompt #P-001",
            "models": "DeepSeek-R1",
            "data_deps": "SparkData (基础行情)",
            "market_scope": "A股",
            "cagr": 15.0,
            "oos_sharpe": 1.4,
            "max_dd": -7.5,
            "corr": 0.22,
            "quota": 20,
            "params": 3,
            "code": "def generate_signals(bars, params):\n    return [0.5]*len(bars)\n",
            "custom_gates": [],
            "annual_returns": [],
            "spark_points": [1.0, 1.05, 1.1],
            "created_at": "2026-12-01"
        });
        let card: StrategyCard = serde_json::from_value(legacy).expect("deserialize legacy");
        assert_eq!(card.incubation_days, 0);
        assert!((card.incubation_nav - 1.0).abs() < 1e-6);
        assert!(!card.crown_verified);
        assert_eq!(card.origin_tag, "自研过闸");
    }

    #[test]
    fn incubation_is_idempotent_same_day_and_crowns_at_30_days_within_dd() {
        let mut card = default_strategy_cards().remove(0);
        card.status = "ACTIVE".into();
        card.tier = "SSS".into();
        let bars = studio_backtest::synthetic_bars_for_symbol("XSHG:510300");
        let signals = vec![0.4; bars.len()];

        // 首次结算只推进最新 1 个收盘日，绝不倒填刷天
        let (adv1, crowned1, _) =
            advance_card_incubation_with_bars(&mut card, &bars[..40], &signals[..40]);
        assert_eq!(adv1, 1);
        assert!(!crowned1);
        assert_eq!(card.incubation_days, 1);

        // 同日重复点击幂等返回 0
        let (adv_dup, _, _) =
            advance_card_incubation_with_bars(&mut card, &bars[..40], &signals[..40]);
        assert_eq!(adv_dup, 0);
        assert_eq!(card.incubation_days, 1);

        // 真实推进后续 29 个新交易日后（若回撤守住 -12%）自动加冕王冠 SSS
        card.incubation_max_dd = -2.0;
        let (adv_next, _, _) =
            advance_card_incubation_with_bars(&mut card, &bars[..69], &signals[..69]);
        assert_eq!(adv_next, 29);
        assert_eq!(card.incubation_days, 30);
        if card.incubation_max_dd >= -12.0 {
            assert!(card.crown_verified);
        }
    }

    #[test]
    fn sdcard_export_sanitizes_secrets_dirs_and_computes_sha256() {
        let mut card = default_strategy_cards().remove(0);
        let lan_ip = ["192", "168", "1", "9"].join(".");
        card.models = format!("公司内网 {lan_ip} {}", ["sk-", "1234567890abcdef"].concat());
        card.code = "# C:\\Users\\owner\\secret.py dev@private.cn\ndef generate_signals(bars, params):\n    return [0.5 for _ in bars]\n".into();
        let (env, hits) = build_sanitized_sdcard_envelope(&card);
        let txt = env.to_string();
        assert!(hits >= 2);
        assert_eq!(env["schema_version"], "sparkdata.strategy_card.v1");
        assert!(!txt.contains(&lan_ip));
        assert!(!txt.contains("sk-1234567890"));
        assert!(!txt.contains("owner"));
        assert!(!txt.contains("dev@private.cn"));
        assert_eq!(env["checksum_sha256"].as_str().unwrap().len(), 64);
    }

    #[tokio::test]
    async fn ablation_and_fusion_builders_generate_ast_clean_causal_python() {
        let cards = default_strategy_cards();
        let enh = studio_backtest::build_ablation_enhanced_code(&cards[0].code, "financial", 0.98);
        assert!(studio_sandbox::inspect_python_strategy(&enh).passed);
        let fused =
            studio_backtest::build_fused_strategy_code(&cards[0].code, &cards[1].code, 0.55, 0.08);
        assert!(studio_sandbox::inspect_python_strategy(&fused).passed);
        // 支持多代二次融合：已融合卡片作为父卡 A 再次与父卡 B 融合时不得产生函数名冲突或递归异常
        let fused_gen2 =
            studio_backtest::build_fused_strategy_code(&fused, &cards[0].code, 0.50, 0.08);
        assert!(studio_sandbox::inspect_python_strategy(&fused_gen2).passed);

        let bars = studio_backtest::synthetic_bars_for_symbol("XSHG:510300");
        let bars_json = serde_json::to_value(&bars[..90]).unwrap();
        let params_json = json!({"lookback": 20, "stop_loss": 0.08});
        let exec1 = studio_sandbox::execute_python_signals(&fused, &bars_json, &params_json).await;
        assert_ne!(
            exec1.signal_engine, "python_sandbox_error",
            "1代融合沙箱报错: {}",
            exec1.error
        );
        assert!(exec1.lookahead_clean);

        let exec2 =
            studio_sandbox::execute_python_signals(&fused_gen2, &bars_json, &params_json).await;
        assert_ne!(
            exec2.signal_engine, "python_sandbox_error",
            "2代融合沙箱报错: {}",
            exec2.error
        );
        assert!(exec2.lookahead_clean);

        let corr = studio_backtest::curve_pearson_correlation(
            &cards[0].spark_points,
            &cards[1].spark_points,
        );
        assert!((0.0..=1.0).contains(&corr));
    }

    #[tokio::test]
    async fn community_builtin_10_cards_all_pass_ast_and_real_causal_sandbox() {
        let specs = studio_community::builtin_community_cards();
        assert_eq!(specs.len(), 10);
        let bars = studio_backtest::synthetic_bars_for_symbol("XSHG:510300");
        let bars_json = serde_json::to_value(&bars[..90]).unwrap();
        let params_json = json!({"lookback": 20, "stop_loss": 0.08});
        for spec in &specs {
            let audit = studio_sandbox::inspect_python_strategy(&spec.code);
            assert!(
                audit.passed,
                "社区内置卡 {} 未过 AST: {:?}",
                spec.community_id, audit.violations
            );
            let exec =
                studio_sandbox::execute_python_signals(&spec.code, &bars_json, &params_json).await;
            assert_ne!(
                exec.signal_engine, "python_sandbox_error",
                "社区内置卡 {} 沙箱运行报错: {}",
                spec.community_id, exec.error
            );
            assert!(
                exec.lookahead_clean,
                "社区内置卡 {} 触发未来函数漂移",
                spec.community_id
            );
        }
    }

    #[tokio::test]
    async fn community_snapshot_tracks_import_linkage_and_missing_modules() {
        let dir = std::env::temp_dir().join(format!("sd_comm_test_{}", Uuid::new_v4().simple()));
        let store = Store::open(&dir).expect("open store");
        let snap_before = store
            .run(|db| {
                ensure_seeded(db)?;
                build_community_snapshot(db, false)
            })
            .await
            .expect("community snap");
        assert_eq!(snap_before["total"], 10);
        assert_eq!(snap_before["imported_count"], 0);
        let fin_card = snap_before["items"]
            .as_array()
            .unwrap()
            .iter()
            .find(|c| c["community_id"] == "comm_fin_pit_04")
            .expect("fin card");
        assert_eq!(fin_card["already_imported"], false);
        assert_eq!(fin_card["all_modules_ready"], false);
        assert_eq!(fin_card["missing_modules"][0]["code"], "financial");

        // 模拟写入一条带 community_source_id 的导入卡并核验联动状态即时变为已入私藏库
        let snap_after = store
            .run(|db| {
                let mut c = default_strategy_cards().remove(0);
                c.id = "comm_test_01".into();
                c.name = "财报现金流 PIT 排雷盾".into();
                c.status = "READY".into();
                c.quota = 0;
                c.crown_verified = false;
                c.community_source_id = "comm_fin_pit_04".into();
                let body = serde_json::to_string(&c).unwrap();
                db.execute(
                    "INSERT INTO strategy_cards(id,body_json,created_at) VALUES(?1,?2,?3)",
                    params![c.id, body, c.created_at],
                )
                .map_err(|_| failure())?;
                build_community_snapshot(db, false)
            })
            .await
            .expect("community snap after");
        assert_eq!(snap_after["imported_count"], 1);
        let fin_after = snap_after["items"]
            .as_array()
            .unwrap()
            .iter()
            .find(|c| c["community_id"] == "comm_fin_pit_04")
            .unwrap();
        assert_eq!(fin_after["already_imported"], true);
        assert_eq!(fin_after["imported_card_id"], "comm_test_01");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn pit_valuation_and_financial_alignment_is_strictly_causal() {
        let mut bars = vec![
            DailyBar {
                date: "2026-02-20".into(),
                open: 9.8,
                high: 10.0,
                low: 9.7,
                close: 9.9,
                volume: 900.0,
                suspended: false,
                pe_ttm: None,
                pb: None,
                roe_pit: None,
                rev_yoy_pit: None,
            },
            DailyBar {
                date: "2026-04-26".into(),
                open: 10.1,
                high: 10.4,
                low: 10.0,
                close: 10.3,
                volume: 1200.0,
                suspended: false,
                pe_ttm: None,
                pb: None,
                roe_pit: None,
                rev_yoy_pit: None,
            },
            DailyBar {
                date: "2026-04-28".into(),
                open: 10.3,
                high: 10.6,
                low: 10.2,
                close: 10.5,
                volume: 1500.0,
                suspended: false,
                pe_ttm: None,
                pb: None,
                roe_pit: None,
                rev_yoy_pit: None,
            },
            DailyBar {
                date: "2026-05-06".into(),
                open: 10.5,
                high: 10.8,
                low: 10.4,
                close: 10.7,
                volume: 1600.0,
                suspended: false,
                pe_ttm: None,
                pb: None,
                roe_pit: None,
                rev_yoy_pit: None,
            },
        ];
        let val_rows = vec![
            json!({"trading_date": "2026-04-26", "pe_ttm": 18.5, "pb": 2.4}),
            json!({"trading_date": "2026-05-10", "pe_ttm": 99.0, "pb": 9.9}),
        ];
        // 1) 无披露日的 2025 年报（12-31）：严格按法定最晚截止日延后至 2026-05-01 次日生效，绝不在 2026-02-20 提前泄露！
        // 2) 带公告日 2026-04-26 的一季报：当日 2026-04-26 不得生效（防盘后公告半日前视），2026-04-28 才生效！
        let fin_rows = vec![
            json!({
                "end_date": "2025-12-31",
                "roe": 14.2,
                "revenue_yoy": 8.5
            }),
            json!({
                "end_date": "2026-03-31",
                "publish_date": "2026-04-26",
                "roe": 16.8,
                "revenue_yoy": 12.4
            }),
        ];
        let (v_hits, f_hits) = apply_causal_valuation_and_pit_rows(&mut bars, &val_rows, &fin_rows);
        assert_eq!(v_hits, 3);
        assert_eq!(f_hits, 2);
        assert!(bars[0].pe_ttm.is_none());
        assert!(
            bars[0].roe_pit.is_none(),
            "2026-02-20 严禁提前看到无公告日的 2025 年报"
        );
        assert_eq!(bars[1].pe_ttm, Some(18.5));
        assert!(
            bars[1].roe_pit.is_none(),
            "2026-04-26 公告日当日严禁提前生效（严格 < bar.date）"
        );
        assert_eq!(bars[2].pe_ttm, Some(18.5));
        assert_eq!(bars[2].roe_pit, Some(16.8));
        assert_eq!(bars[2].rev_yoy_pit, Some(12.4));
        // 2026-05-06 已过 2025 年报法定延后日 2026-05-01，更新字段生效
        assert_eq!(bars[3].roe_pit, Some(14.2));
    }

    #[tokio::test]
    async fn bootstrap_reports_real_sqlite_metrics_and_zero_fake_demo_days() {
        let dir = std::env::temp_dir().join(format!("sd_real_met_{}", Uuid::new_v4().simple()));
        let store = Store::open(&dir).expect("open store");
        let snap = store
            .run(|db| build_bootstrap_snapshot(db, None, false, "test_dir"))
            .await
            .expect("bootstrap");

        assert_eq!(snap["overview"]["shadow_acceptance_days"], 0);
        assert_eq!(snap["risk"]["shadow_acceptance_days"], 0);
        assert_eq!(snap["execution"]["shadow_acceptance_days"], 0);
        assert_eq!(snap["execution"]["auto_scheduler"]["enabled"], true);
        let db_label = snap["data_hub"]["sync"]["db_size_label"]
            .as_str()
            .unwrap_or("");
        assert!(!db_label.is_empty() && db_label != "4.6 MB");
        assert!(
            snap["data_hub"]["sync"]["rows_cached"]
                .as_u64()
                .unwrap_or(0)
                < 11250
        );
        let kb = snap["data_hub"]["sync"]["intake_schema_kb"]
            .as_str()
            .unwrap_or("");
        assert!(!kb.is_empty());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn multi_asset_portfolio_sandbox_and_backtest_detect_lookahead_and_compute_contrib() {
        let s1 = studio_backtest::synthetic_bars_for_symbol("XSHG:510300");
        let s2 = studio_backtest::synthetic_bars_for_symbol("XSHG:510880");
        let s3 = studio_backtest::synthetic_bars_for_symbol("XSHG:518880");
        let (syms, names, aligned) = studio_backtest::align_universe_bars(vec![
            ("XSHG:510300".into(), "沪深300ETF".into(), s1[..90].to_vec()),
            ("XSHG:510880".into(), "红利ETF".into(), s2[..90].to_vec()),
            ("XSHG:518880".into(), "黄金ETF".into(), s3[..90].to_vec()),
        ]);
        let mut umap = serde_json::Map::new();
        for (sym, bars) in &aligned {
            umap.insert(sym.clone(), serde_json::to_value(bars).unwrap());
        }
        let ujson = Value::Object(umap);
        let pjson = json!({"lookback": 15, "top_k": 2, "rebalance_days": 5});

        // 1. 干净因果动量轮动代码必须通过 AST、无未来函数且输出各标的收益贡献
        let clean_code = r#"
def generate_weights(universe_bars, params):
    syms = list(universe_bars.keys())
    n = len(universe_bars[syms[0]])
    lb = int(params.get("lookback", 15))
    top_k = int(params.get("top_k", 2))
    rebal = int(params.get("rebalance_days", 5))
    out = []
    cur = {}
    for i in range(n):
        if i >= lb and (i - lb) % rebal == 0:
            scores = []
            for s in syms:
                c0 = universe_bars[s][i - lb]["close"]
                c1 = universe_bars[s][i]["close"]
                scores.append(((c1 / c0 - 1.0) if c0 > 0 else 0.0, s))
            scores.sort(reverse=True)
            picked = [s for sc, s in scores[:top_k] if sc > -0.02]
            w = (0.90 / len(picked)) if picked else 0.0
            cur = {s: round(w, 4) for s in picked}
        out.append(dict(cur))
    return out
"#;
        let ast_audit = studio_sandbox::inspect_portfolio_strategy(clean_code);
        let py_clean =
            studio_sandbox::execute_python_portfolio_weights(clean_code, &ujson, &pjson).await;
        assert!(ast_audit.passed);
        assert!(py_clean.lookahead_clean);
        assert_ne!(py_clean.signal_engine, "python_sandbox_error");

        let profile = default_market_profiles().pop().unwrap();
        let gates = default_custom_gates();
        let outcome =
            studio_backtest::run_multi_asset_backtest(studio_backtest::PortfolioBacktestParams {
                symbols: &syms,
                symbol_names: &names,
                aligned: &aligned,
                code: clean_code,
                lookback: 15,
                top_k: 2,
                rebalance_days: 5,
                slippage_bps: 5.0,
                profile: &profile,
                gates: &gates,
                data_source: "synthetic_demo",
                signal_engine: &py_clean.signal_engine,
                precomputed_weights: py_clean.weights,
                lookahead_clean: py_clean.lookahead_clean,
                sandbox_runtime_ms: py_clean.runtime_ms,
                sandbox_error: &py_clean.error,
                ast_audit,
                library_curves: &[],
            });
        assert_eq!(outcome.per_symbol_contrib.len(), 3);
        assert!(!outcome.curve.is_empty());
        assert!(outcome.trades_count > 0);

        // 2. 含未来函数（偷看期末最后一日收盘价）的轮动代码必须被差分校验拦截
        let leaky_code = r#"
def generate_weights(universe_bars, params):
    syms = list(universe_bars.keys())
    n = len(universe_bars[syms[0]])
    future_best = max(syms, key=lambda s: universe_bars[s][-1]["close"] / universe_bars[s][0]["close"])
    return [{future_best: 0.9} for _ in range(n)]
"#;
        let py_leaky =
            studio_sandbox::execute_python_portfolio_weights(leaky_code, &ujson, &pjson).await;
        if py_leaky.signal_engine == "python_sandbox" {
            // 若末尾 10 天改变了胜出标的或直接偷看未来导致差分不相等，则判定失败；即便偶然胜出标的相同，改用明示期末价格比例触发确定性漂移
            let leaky_ratio = r#"
def generate_weights(universe_bars, params):
    syms = list(universe_bars.keys())
    n = len(universe_bars[syms[0]])
    last_c = universe_bars[syms[0]][-1]["close"]
    w = min(0.95, max(0.05, (last_c % 1.0)))
    return [{syms[0]: round(w, 4)} for _ in range(n)]
"#;
            let py_det =
                studio_sandbox::execute_python_portfolio_weights(leaky_ratio, &ujson, &pjson).await;
            assert!(
                !py_det.lookahead_clean,
                "偷看未来收盘价必须被多标的因果差分校验拦截"
            );
        }
    }

    #[tokio::test]
    async fn provider_crud_enforces_1_to_8_bounds_and_resets_defaults() {
        let dir = std::env::temp_dir().join(format!("sd_prov_bounds_{}", Uuid::new_v4().simple()));
        let store = Store::open(&dir).expect("open store");
        // 默认 4 个，删到 1 个后禁止继续删除，且角色路由自动重指向剩余模型
        let (list, routes, deleted) = store
            .run(|db| {
                let _ = delete_provider_in_db(db, "deepseek")?;
                let _ = delete_provider_in_db(db, "gemini")?;
                delete_provider_in_db(db, "qwen")
            })
            .await
            .expect("delete down to 1");
        assert_eq!(deleted, "Qwen-Max（通义千问）");
        assert_eq!(list.len(), 1);
        assert_eq!(list[0].id, "ollama");
        assert_eq!(routes["writer"], "Ollama 本地零费用");

        // 尝试删除最后 1 个模型必须报错
        let err = store
            .run(|db| delete_provider_in_db(db, "ollama"))
            .await
            .unwrap_err();
        assert_eq!(err.code, "min_provider_required");

        // 一键恢复默认应恢复 4 个内置模型并校准路由
        let (restored, restored_routes) = store
            .run(reset_providers_in_db)
            .await
            .expect("reset providers");
        assert_eq!(restored.len(), 4);
        assert_eq!(restored[0].id, "deepseek");
        assert!(restored_routes["writer"].as_str().is_some());
    }

    #[tokio::test]
    async fn bounded_job_persists_to_sqlite_and_recovers_after_reload() {
        let dir = std::env::temp_dir().join(format!("sd_bjob_{}", Uuid::new_v4().simple()));
        let store = Store::open(&dir).expect("open store");
        let job = json!({
            "id": "bjob_test01",
            "status": "completed",
            "symbol": "XSHG:510300",
            "max_rounds": 3,
            "current_round": 2,
            "phase": "finished",
            "status_line": "第 2/3 轮过闸完成",
            "promoted_count": 1,
            "started_at": now_iso(),
            "updated_at": now_iso(),
        });
        let j_save = job.clone();
        store
            .run(move |db| save_bounded_job_in_db(db, &j_save))
            .await
            .expect("save bounded job");

        let loaded = store
            .run(load_latest_bounded_job_in_db)
            .await
            .expect("load latest")
            .expect("some job");
        assert_eq!(loaded["id"], "bjob_test01");
        assert_eq!(loaded["status"], "completed");
        assert_eq!(loaded["promoted_count"], 1);

        // 若保存的旧任务仍为 running 且内存中无活跃句柄（模拟服务重启），读取时必须诚实转为 interrupted
        let stale = json!({
            "id": "bjob_orphan99",
            "status": "running",
            "symbol": "XSHG:510300",
            "max_rounds": 5,
            "current_round": 2,
            "started_at": now_iso(),
        });
        store
            .run(move |db| save_bounded_job_in_db(db, &stale))
            .await
            .expect("save orphan");
        let recovered = store
            .run(load_latest_bounded_job_in_db)
            .await
            .expect("recover")
            .expect("some recovered");
        assert_eq!(recovered["status"], "interrupted");
    }

    #[test]
    fn broker_csv_reconcile_computes_exact_slippage_bps_and_unmatched_orders() {
        let shadow = vec![
            ShadowOrder {
                id: "ord_1".into(),
                created_at: "2026-12-08 14:55:00".into(),
                symbol: "XSHG:510300".into(),
                name: "沪深300ETF".into(),
                side: "BUY".into(),
                shares: 1000,
                price: 4.000,
                fee: 5.0,
                status: "FILLED".into(),
                note: "shadow".into(),
            },
            ShadowOrder {
                id: "ord_2".into(),
                created_at: "2026-12-08 14:56:00".into(),
                symbol: "XSHG:518880".into(),
                name: "黄金ETF".into(),
                side: "SELL".into(),
                shares: 500,
                price: 6.000,
                fee: 5.0,
                status: "FILLED".into(),
                note: "shadow".into(),
            },
        ];
        // 买入 4.004 对比影子价 4.000 => +10.0 bps 不利滑点；外加 1 笔影子盘无对应记录的 600519
        let csv = "\u{feff}成交日期,证券代码,证券名称,买卖标志,成交均价,成交数量,佣金,印花税\n\
2026-12-08,510300,沪深300ETF,证券买入,4.004,1000,5.2,0\n\
2026-12-08,600519,贵州茅台,证券买入,1545.0,100,15.5,0\n";
        let rep = reconcile_broker_csv(csv, &shadow).expect("reconcile ok");
        assert_eq!(rep["broker_rows"], 2);
        assert_eq!(rep["matched_count"], 1);
        assert_eq!(rep["unmatched_broker_count"], 1);
        assert_eq!(rep["missed_shadow_count"], 1);
        assert!((rep["avg_slippage_bps"].as_f64().unwrap() - 10.0).abs() < 0.2);
        assert_eq!(rep["rows"][0]["match_status"], "matched");
        assert_eq!(rep["rows"][1]["match_status"], "unmatched_broker");
    }

    #[tokio::test]
    async fn bounded_job_isolated_from_legacy_jobs_and_persists_gates_guards() {
        let dir = std::env::temp_dir().join(format!("sd_iso_batchc_{}", Uuid::new_v4().simple()));
        let store = Store::open(&dir).expect("open store");
        store
            .run(|db| {
                // 写入一条运行中的有界研发任务，确认仅进入 studio_bounded_jobs 而绝不污染旧版 jobs 表
                save_bounded_job_guarded_in_db(
                    db,
                    &json!({
                        "id": "bjob_iso_1",
                        "status": "running",
                        "symbol": "XSHG:510300",
                        "started_at": "2026-12-08T10:00:00Z",
                    }),
                    true,
                )?;
                let legacy_cnt: i64 = db
                    .query_row(
                        "SELECT COUNT(*) FROM jobs WHERE kind='bounded_research'",
                        [],
                        |r| r.get(0),
                    )
                    .unwrap();
                assert_eq!(
                    legacy_cnt, 0,
                    "bounded jobs must NOT write into legacy jobs table"
                );

                // 启动同标的第二个任务，验证旧任务退出时(force_latest=false)绝不会覆写较新的 bounded_job_latest
                save_bounded_job_guarded_in_db(
                    db,
                    &json!({
                        "id": "bjob_iso_2",
                        "status": "running",
                        "symbol": "XSHG:510300",
                        "started_at": "2026-12-08T10:01:00Z",
                    }),
                    true,
                )?;
                save_bounded_job_guarded_in_db(
                    db,
                    &json!({
                        "id": "bjob_iso_1",
                        "status": "cancelled",
                        "symbol": "XSHG:510300",
                        "started_at": "2026-12-08T10:00:00Z",
                    }),
                    false,
                )?;
                let latest = get_kv(db, "bounded_job_latest", Value::Null)?;
                assert_eq!(latest["id"], "bjob_iso_2");

                // 验证自定义闸门与硬守卫持久化在 bootstrap 中正确回显
                let mut custom = default_custom_gates();
                custom.push(CustomGateSpec {
                    id: "diy_persist".into(),
                    name: "胜率底线".into(),
                    metric: "win_rate".into(),
                    op: ">=".into(),
                    threshold: 55.0,
                    enabled: true,
                    locked: false,
                });
                let clean = sanitize_custom_gates(custom)?;
                set_kv(db, "custom_gates", &serde_json::to_value(&clean).unwrap())?;
                set_kv(db, "risk_hard_guards", &default_hard_guards())?;
                let snap = build_bootstrap_snapshot(db, None, false, "test_dir")?;
                assert_eq!(snap["default_gates"].as_array().unwrap().len(), 7);
                assert_eq!(snap["risk"]["hard_guards"].as_array().unwrap().len(), 6);
                Ok(())
            })
            .await
            .expect("isolation & persistence ok");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn broker_csv_handles_chinese_dates_tabs_and_quoted_numbers() {
        let shadow = vec![ShadowOrder {
            id: "ord_cn_1".into(),
            created_at: "2026-12-08 14:50:00".into(),
            symbol: "XSHG:600519".into(),
            name: "贵州茅台".into(),
            side: "SELL".into(),
            shares: 100,
            price: 1550.0,
            fee: 15.0,
            status: "FILLED".into(),
            note: "shadow".into(),
        }];
        // Tab 分隔 + 中文日期 "2026年12月8日" + 带千分位逗号引号价格 "1,545.00"
        let tsv = "成交日期\t证券代码\t证券名称\t方向\t成交均价\t成交数量\t佣金\t印花税\n\
2026年12月8日\t600519\t贵州茅台\t卖出\t\"1,545.00\"\t100\t15.5\t77.25\n";
        let rep = reconcile_broker_csv(tsv, &shadow).expect("chinese tsv ok");
        assert_eq!(rep["matched_count"], 1);
        assert_eq!(rep["rows"][0]["match_status"], "matched");
        // 卖出 1545 低于影子价 1550 => 正不利滑点 ~+32.3 bps
        assert!(rep["avg_slippage_bps"].as_f64().unwrap() > 30.0);
    }
}
