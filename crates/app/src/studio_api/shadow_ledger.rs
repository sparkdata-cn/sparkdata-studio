use super::*;
use crate::ashare_rules::{
    check_constitution_entry_ban, classify_ashare_security, classify_sandbox_rejection,
    compute_recent_hv20, detect_strategy_pit_modules, is_earnings_announcement_window,
    resolve_effective_limit_pct,
};
use serde::Serialize;
use std::collections::{BTreeMap, HashMap, HashSet};

#[derive(Deserialize)]
pub(super) struct GearReq {
    gear_id: String,
}

pub(super) async fn post_risk_gear(
    State(state): State<AppState>,
    Json(req): Json<GearReq>,
) -> Result<Json<Value>, AppError> {
    if !matches!(
        req.gear_id.as_str(),
        "conservative" | "balanced" | "aggressive"
    ) {
        return Err(AppError::bad("invalid_gear", "无效风控档位"));
    }
    let gid = req.gear_id;
    let out = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            set_kv(db, "risk_gear_id", &json!(gid))?;
            let gear = active_gear(db)?;
            Ok(json!({ "active_gear": gear }))
        })
        .await?;
    Ok(Json(out))
}

#[derive(Deserialize)]
pub(super) struct AddRiskModuleReq {
    name: String,
    #[serde(default = "default_rm_cat")]
    category: String,
    condition_expr: String,
    action_label: String,
    #[serde(default)]
    summary: String,
}

pub(super) fn default_rm_cat() -> String {
    "DIY 自建防线".into()
}

pub(super) async fn add_risk_module(
    State(state): State<AppState>,
    Json(req): Json<AddRiskModuleReq>,
) -> Result<Json<Value>, AppError> {
    let name = req.name.trim().to_owned();
    if name.is_empty() || name.chars().count() > 36 {
        return Err(AppError::bad("invalid_name", "防线名称需为 1 至 36 字"));
    }
    let cond = req.condition_expr.trim().to_owned();
    let act = req.action_label.trim().to_owned();
    if cond.is_empty() || act.is_empty() {
        return Err(AppError::bad("invalid_rule", "请填写触发条件与风控动作"));
    }
    let rm = RiskModule {
        id: format!("rm_diy_{}", &Uuid::new_v4().simple().to_string()[..6]),
        name,
        category: req.category,
        condition_expr: cond,
        action_label: act,
        enabled: true,
        locked: false,
        is_diy: true,
        summary: if req.summary.trim().is_empty() {
            "用户自定义风控防线模块，信号出仓前由纯代码引擎校验".into()
        } else {
            req.summary.trim().to_owned()
        },
    };
    let mods = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let body = serde_json::to_string(&rm).map_err(|_| failure())?;
            db.execute(
                "INSERT INTO risk_modules(id,body_json,sort_order) VALUES(?1,?2,99)",
                params![rm.id, body],
            )
            .map_err(|_| failure())?;
            load_json_rows::<RiskModule>(
                db,
                "SELECT body_json FROM risk_modules ORDER BY sort_order ASC, id ASC",
            )
        })
        .await?;
    Ok(Json(json!({ "modules": mods })))
}

pub(super) async fn toggle_risk_module(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    let mods = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let raw: String = db
                .query_row(
                    "SELECT body_json FROM risk_modules WHERE id=?1",
                    params![id],
                    |r| r.get(0),
                )
                .map_err(|_| AppError::bad("not_found", "风控模块不存在"))?;
            let mut rm: RiskModule = serde_json::from_str(&raw).map_err(|_| failure())?;
            if rm.locked || rm.id == "rm_live_lock" {
                return Err(AppError::bad("locked_module", "合规底层安全锁不可关闭"));
            }
            rm.enabled = !rm.enabled;
            let body = serde_json::to_string(&rm).map_err(|_| failure())?;
            db.execute(
                "UPDATE risk_modules SET body_json=?2 WHERE id=?1",
                params![rm.id, body],
            )
            .map_err(|_| failure())?;
            load_json_rows::<RiskModule>(
                db,
                "SELECT body_json FROM risk_modules ORDER BY sort_order ASC, id ASC",
            )
        })
        .await?;
    Ok(Json(json!({ "modules": mods })))
}

pub(super) async fn delete_risk_module(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    let mods = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let raw: Option<String> = db
                .query_row(
                    "SELECT body_json FROM risk_modules WHERE id=?1",
                    params![id],
                    |r| r.get(0),
                )
                .optional()
                .map_err(|_| failure())?;
            if let Some(r) = raw {
                let rm: RiskModule = serde_json::from_str(&r).map_err(|_| failure())?;
                if !rm.is_diy || rm.locked || rm.id == "rm_live_lock" {
                    return Err(AppError::bad(
                        "cannot_delete_builtin",
                        "内置核心防线仅支持启停，不可删除",
                    ));
                }
            }
            db.execute("DELETE FROM risk_modules WHERE id=?1", params![id])
                .map_err(|_| failure())?;
            load_json_rows::<RiskModule>(
                db,
                "SELECT body_json FROM risk_modules ORDER BY sort_order ASC, id ASC",
            )
        })
        .await?;
    Ok(Json(json!({ "modules": mods })))
}

pub(super) fn default_hard_guards() -> Value {
    json!([
        {"id": "g1", "name": "涨跌停 / 停牌", "tag": "已开启", "on": true, "warn": false},
        {"id": "g2", "name": "ST / 退市排雷", "tag": "已开启", "on": true, "warn": false},
        {"id": "g3", "name": "T+1 锁仓校核", "tag": "A股规则", "on": true, "warn": false},
        {"id": "g4", "name": "财报窗口静默", "tag": "按公告日", "on": true, "warn": false},
        {"id": "g5", "name": "单日损停机", "tag": "按档位", "on": true, "warn": false},
        {"id": "g6", "name": "换手摩擦预算", "tag": "实测扣费", "on": true, "warn": false},
    ])
}

#[derive(Deserialize)]
pub(super) struct SaveHardGuardsReq {
    hard_guards: Vec<Value>,
}

pub(super) async fn post_save_hard_guards(
    State(state): State<AppState>,
    Json(req): Json<SaveHardGuardsReq>,
) -> Result<Json<Value>, AppError> {
    if req.hard_guards.is_empty() || req.hard_guards.len() > 20 {
        return Err(AppError::bad(
            "invalid_hard_guards",
            "底层硬守卫配置数量无效",
        ));
    }
    let val = Value::Array(req.hard_guards);
    let val_save = val.clone();
    store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            set_kv(db, "risk_hard_guards", &val_save)
        })
        .await?;
    Ok(Json(json!({ "hard_guards": val })))
}

#[derive(Deserialize)]
pub(super) struct ExportReq {
    target: String, // "qmt" | "ptrade" | "json"
    strategy_id: String,
}

#[derive(Deserialize)]
pub(super) struct PortfolioExportReq {
    pub(super) target: String, // "qmt" | "ptrade" | "json"
    #[serde(default)]
    pub(super) strategy_ids: Vec<String>,
}

pub(super) async fn post_execution_export(
    State(state): State<AppState>,
    Json(req): Json<ExportReq>,
) -> Result<Json<Value>, AppError> {
    let target = req.target;
    let sid = req.strategy_id;
    let compiled = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let strategies: Vec<StrategyCard> = load_json_rows(
                db,
                "SELECT body_json FROM strategy_cards ORDER BY created_at DESC",
            )?;
            let gear = active_gear(db)?;
            let mods: Vec<RiskModule> = load_json_rows(
                db,
                "SELECT body_json FROM risk_modules ORDER BY sort_order ASC",
            )?;
            let prof = active_profile(db)?;
            let constitution = load_constitution_in_db(db)?;

            if sid == "__ALL_ACTIVE__" {
                let active: Vec<StrategyCard> = strategies
                    .into_iter()
                    .filter(|s| s.status == "ACTIVE")
                    .collect();
                if active.is_empty() {
                    return Err(AppError::bad(
                        "no_active_strategies",
                        "当前没有运行中（ACTIVE）的策略卡，请先启用至少 1 张策略卡后再执行联合导出",
                    ));
                }
                if active.len() > 12 {
                    return Err(AppError::bad(
                        "too_many_strategies",
                        "单次联合导出最多合并 12 张活跃策略卡，请精简后再导出",
                    ));
                }
                let out = studio_export::compile_portfolio_export_template(
                    &target,
                    &active,
                    &gear,
                    &mods,
                    &prof,
                    &constitution,
                )
                .map_err(|msg| AppError::bad("all_strategies_blocked", &msg))?;
                let hist_id = format!("exp_{}", &Uuid::new_v4().simple().to_string()[..8]);
                let hist = json!({
                    "id": hist_id,
                    "target": out.target,
                    "strategy_id": "__ALL_ACTIVE__",
                    "filename": out.filename,
                    "risk_gear": gear.name,
                    "strategy_count": active.len(),
                });
                let s = serde_json::to_string(&hist).map_err(|_| failure())?;
                db.execute(
                    "INSERT INTO export_history(id,body_json,created_at) VALUES(?1,?2,?3)",
                    params![hist_id, s, now_iso()],
                )
                .map_err(|_| failure())?;
                return Ok(out);
            }

            let strat = strategies
                .into_iter()
                .find(|s| s.id == sid)
                .or_else(|| default_strategy_cards().into_iter().next())
                .ok_or_else(|| AppError::bad("not_found", "未找到对应策略"))?;
            let out = studio_export::compile_export_template_with_constitution(
                &target,
                &strat,
                &gear,
                &mods,
                &prof,
                &constitution,
            );
            let hist_id = format!("exp_{}", &Uuid::new_v4().simple().to_string()[..8]);
            let hist = json!({
                "id": hist_id,
                "target": out.target,
                "strategy_id": strat.id,
                "filename": out.filename,
                "risk_gear": gear.name
            });
            let s = serde_json::to_string(&hist).map_err(|_| failure())?;
            db.execute(
                "INSERT INTO export_history(id,body_json,created_at) VALUES(?1,?2,?3)",
                params![hist_id, s, now_iso()],
            )
            .map_err(|_| failure())?;
            Ok(out)
        })
        .await?;
    Ok(Json(serde_json::to_value(compiled).map_err(|_| failure())?))
}

/// 多策略联合单脚本导出：将 `1..=12` 张活跃策略卡合并编译为单份防冲突风控脚本（共享账户总净值、共享峰值持久化与日内笔数上限）。
pub(super) async fn post_execution_export_portfolio(
    State(state): State<AppState>,
    Json(req): Json<PortfolioExportReq>,
) -> Result<Json<Value>, AppError> {
    let target = req.target;
    let wanted_ids = req.strategy_ids;
    let compiled = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let all_cards: Vec<StrategyCard> = load_json_rows(
                db,
                "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
            )?;
            let selected: Vec<StrategyCard> = if wanted_ids.is_empty() {
                all_cards
                    .into_iter()
                    .filter(|s| s.status == "ACTIVE")
                    .collect()
            } else {
                if wanted_ids.len() > 12 {
                    return Err(AppError::bad(
                        "too_many_strategies",
                        "单次联合导出最多合并 12 张策略卡",
                    ));
                }
                let wanted_set: HashSet<&str> = wanted_ids.iter().map(String::as_str).collect();
                all_cards
                    .into_iter()
                    .filter(|s| wanted_set.contains(s.id.as_str()))
                    .collect()
            };
            if selected.is_empty() {
                return Err(AppError::bad(
                    "no_active_strategies",
                    "未找到可联合导出的活跃策略卡，请先启用至少 1 张策略卡",
                ));
            }
            if selected.len() > 12 {
                return Err(AppError::bad(
                    "too_many_strategies",
                    "单次联合导出最多合并 12 张策略卡",
                ));
            }
            let gear = active_gear(db)?;
            let mods: Vec<RiskModule> = load_json_rows(
                db,
                "SELECT body_json FROM risk_modules ORDER BY sort_order ASC",
            )?;
            let prof = active_profile(db)?;
            let constitution = load_constitution_in_db(db)?;
            let out = studio_export::compile_portfolio_export_template(
                &target,
                &selected,
                &gear,
                &mods,
                &prof,
                &constitution,
            )
            .map_err(|msg| AppError::bad("all_strategies_blocked", &msg))?;
            let hist_id = format!("exp_{}", &Uuid::new_v4().simple().to_string()[..8]);
            let hist = json!({
                "id": hist_id,
                "target": out.target,
                "strategy_id": "__PORTFOLIO__",
                "filename": out.filename,
                "risk_gear": gear.name,
                "strategy_count": selected.len(),
            });
            let s = serde_json::to_string(&hist).map_err(|_| failure())?;
            db.execute(
                "INSERT INTO export_history(id,body_json,created_at) VALUES(?1,?2,?3)",
                params![hist_id, s, now_iso()],
            )
            .map_err(|_| failure())?;
            Ok(out)
        })
        .await?;
    Ok(Json(serde_json::to_value(compiled).map_err(|_| failure())?))
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub(super) struct StrategySubPosition {
    pub symbol: String,
    pub name: String,
    pub shares: i64,
    pub avg_cost: f64,
    pub last_price: f64,
    #[serde(default)]
    pub bought_today_ymd: String,
    #[serde(default)]
    pub bought_today_shares: i64,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub(super) struct StrategySubLedger {
    pub strategy_id: String,
    pub strategy_name: String,
    pub quota_pct: f64,
    pub allocated_capital_yuan: f64,
    pub cash_yuan: f64,
    pub positions: Vec<StrategySubPosition>,
    pub total_equity_yuan: f64,
    pub peak_equity_yuan: f64,
    pub drawdown_pct: f64,
    pub realized_pnl_yuan: f64,
    pub unrealized_pnl_yuan: f64,
    pub total_fees_yuan: f64,
    pub trades_count: usize,
    pub updated_at: String,
}

pub(super) fn load_strategy_ledgers_in_db(
    db: &mut Connection,
) -> Result<Vec<StrategySubLedger>, AppError> {
    let raw = get_kv(db, "shadow_strategy_ledgers", json!([]))?;
    Ok(serde_json::from_value(raw).unwrap_or_default())
}

/// 查询模拟盘策略级子账本与逐策略精确盈亏归因。
pub(super) async fn get_strategy_ledgers(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    let payload = store_of(&state)
        .run(|db| {
            ensure_seeded(db)?;
            let ledgers = load_strategy_ledgers_in_db(db)?;
            let initial_cap = get_kv(db, "shadow_initial_capital_yuan", json!(1_000_000.0))?
                .as_f64()
                .unwrap_or(1_000_000.0);
            let peak_eq = get_kv(db, "shadow_peak_equity_yuan", json!(initial_cap))?
                .as_f64()
                .unwrap_or(initial_cap);
            Ok(json!({
                "strategy_ledgers": ledgers,
                "initial_capital_yuan": initial_cap,
                "peak_equity_yuan": peak_eq,
                "rounding_note": "总账本按跨策略合并净额 100 股整手轧差，与各策略子账本股数之和允许存在 < 1 手合理舍入差",
            }))
        })
        .await?;
    Ok(Json(payload))
}

fn lookup_symbol_display_name(sym: &str, pool: &[SymbolPoolItem]) -> String {
    pool.iter()
        .find(|p| p.symbol == sym)
        .map(|p| p.name.clone())
        .or_else(|| {
            BUILTIN_CN_SYMBOLS
                .iter()
                .find(|(s, _, _, _)| *s == sym)
                .map(|(_, n, _, _)| (*n).to_owned())
        })
        .unwrap_or_else(|| sym.to_owned())
}

#[derive(Clone, Debug)]
struct ShadowBarSnap {
    name: String,
    close: f64,
    prev_close: f64,
    date: String,
    suspended: bool,
    day_chg: f64,
    hv20: Option<f64>,
    in_earnings: bool,
    has_fin_pit: bool,
}

fn build_bar_snap(name: String, bars: &[DailyBar]) -> Option<ShadowBarSnap> {
    let last = bars.last()?;
    let prev_close = if bars.len() >= 2 {
        bars[bars.len() - 2].close.max(0.001)
    } else {
        last.open.max(last.close).max(0.001)
    };
    let day_chg = if prev_close > 0.0 && last.close > 0.0 {
        last.close / prev_close - 1.0
    } else {
        0.0
    };
    let hv20 = compute_recent_hv20(bars, bars.len());
    let in_earnings = is_earnings_announcement_window(bars, bars.len());
    let has_fin_pit = bars
        .iter()
        .any(|b| b.roe_pit.is_some() || b.rev_yoy_pit.is_some());
    Some(ShadowBarSnap {
        name,
        close: last.close,
        prev_close,
        date: last.date.get(..10).unwrap_or(&last.date).to_owned(),
        suspended: last.suspended || last.volume <= 0.0,
        day_chg,
        hv20,
        in_earnings,
        has_fin_pit,
    })
}

fn compute_rebalance_fingerprint(
    today_ymd: &str,
    active_cards: &[StrategyCard],
    gear_id: &str,
    constitution: &TradingConstitution,
    profile_id: &str,
    policy_fp: &str,
) -> String {
    let card_parts: Vec<Value> = active_cards
        .iter()
        .map(|c| {
            json!({
                "id": c.id,
                "quota": c.quota,
                "target_symbol": c.target_symbol,
                "universe_symbols": c.universe_symbols,
                "code_hash": crate::data_store::hash(c.code.as_bytes()),
            })
        })
        .collect();
    let payload = json!({
        "today_ymd": today_ymd,
        "cards": card_parts,
        "gear_id": gear_id,
        "constitution": constitution,
        "profile_id": profile_id,
        "policy_fp": policy_fp,
    });
    crate::data_store::hash(payload.to_string().as_bytes())
}

/// 同步更新各活跃策略的独立子账本（严格服从同一账户级裁顶缩放系数、T+1、停牌/跌停、100 股整手、滑点与税费规则）。
#[allow(clippy::too_many_arguments)]
fn update_strategy_sub_ledgers(
    existing: Vec<StrategySubLedger>,
    active_cards: &[StrategyCard],
    card_raw_weights: &HashMap<String, BTreeMap<String, f64>>,
    sym_scale_factors: &HashMap<String, f64>,
    buy_blocked_syms: &HashSet<String>,
    symbol_market: &HashMap<String, ShadowBarSnap>,
    profile: &MarketProfile,
    risk_policy: &ActiveRiskPolicy,
    initial_cap: f64,
    today_ymd: &str,
    ts: &str,
    slip: f64,
) -> Vec<StrategySubLedger> {
    let mut by_id: HashMap<String, StrategySubLedger> = existing
        .into_iter()
        .map(|l| (l.strategy_id.clone(), l))
        .collect();
    let total_quota: f64 = active_cards
        .iter()
        .map(|c| (c.quota.max(0) as f64).clamp(0.0, 100.0))
        .sum::<f64>()
        .max(100.0);

    let lot = profile.lot_size.max(100);
    let comm_rate = (profile.commission_bps / 10_000.0).max(0.0);
    let min_comm = profile.min_commission_yuan.max(0.0);
    let transfer_rate = (profile.transfer_fee_bps / 10_000.0).max(0.0);
    let sell_stamp_rate = (profile.sell_stamp_duty_bps / 10_000.0).max(0.0);

    let mut out = Vec::with_capacity(active_cards.len());
    for card in active_cards {
        let q_pct = (card.quota.max(0) as f64).clamp(0.0, 100.0);
        let alloc_cap =
            ((initial_cap * (q_pct / total_quota)).max(10_000.0) * 100.0).round() / 100.0;
        let mut ledger = by_id.remove(&card.id).unwrap_or_else(|| StrategySubLedger {
            strategy_id: card.id.clone(),
            strategy_name: card.name.clone(),
            quota_pct: q_pct,
            allocated_capital_yuan: alloc_cap,
            cash_yuan: alloc_cap,
            positions: Vec::new(),
            total_equity_yuan: alloc_cap,
            peak_equity_yuan: alloc_cap,
            drawdown_pct: 0.0,
            realized_pnl_yuan: 0.0,
            unrealized_pnl_yuan: 0.0,
            total_fees_yuan: 0.0,
            trades_count: 0,
            updated_at: ts.to_owned(),
        });
        ledger.strategy_name = card.name.clone();
        ledger.quota_pct = q_pct;

        for pos in &mut ledger.positions {
            if let Some(snap) = symbol_market.get(&pos.symbol)
                && snap.close > 0.0
            {
                pos.last_price = snap.close;
            }
            if pos.bought_today_ymd != today_ymd {
                pos.bought_today_ymd.clear();
                pos.bought_today_shares = 0;
            }
        }
        let pos_mv_before: f64 = ledger
            .positions
            .iter()
            .map(|p| p.last_price * p.shares as f64)
            .sum();
        let eq_before = (ledger.cash_yuan + pos_mv_before).max(1.0);

        let raw_map = card_raw_weights.get(&card.id);
        let mut target_ratio_by_sym: BTreeMap<String, f64> = BTreeMap::new();
        if let Some(rmap) = raw_map {
            for (sym, raw_pct_of_account) in rmap {
                let scale = sym_scale_factors.get(sym).copied().unwrap_or(0.0);
                // 折算为占本策略分配子资金的目标比例（0..=1）
                let scaled_account_pct = raw_pct_of_account * scale;
                let sub_ratio = if q_pct > 0.0 {
                    (scaled_account_pct / q_pct).clamp(0.0, 1.0)
                } else {
                    0.0
                };
                if sub_ratio > 0.0005 {
                    target_ratio_by_sym.insert(sym.clone(), sub_ratio);
                }
            }
        }

        // 1. 子账本卖出腿
        let mut next_pos = Vec::new();
        for mut pos in ledger.positions.drain(..) {
            let snap = symbol_market.get(&pos.symbol);
            let cur_px = snap.map(|s| s.close).unwrap_or(pos.last_price).max(0.01);
            let target_r = target_ratio_by_sym.get(&pos.symbol).copied().unwrap_or(0.0);
            let target_val = eq_before * target_r;
            let target_shares = ((target_val / cur_px / lot as f64).floor() as i64) * lot;
            if target_shares < pos.shares {
                let sec_rule = classify_ashare_security(&pos.symbol, &pos.name);
                let lim = resolve_effective_limit_pct(&sec_rule, profile);
                let blocked_sell = risk_policy.enforce_limit_suspension
                    && snap.is_some_and(|s| s.suspended || s.day_chg <= -(lim - 0.002));
                let sellable = if risk_policy.enforce_t_plus_one {
                    (pos.shares - pos.bought_today_shares).max(0)
                } else {
                    pos.shares
                };
                if !blocked_sell && sellable > 0 {
                    let want_reduce = pos.shares - target_shares;
                    let sell_shares = if target_shares == 0 {
                        sellable
                    } else {
                        (want_reduce.min(sellable) / lot) * lot
                    };
                    if sell_shares > 0 {
                        let exec_px = (cur_px * (1.0 - slip)).max(0.01);
                        let gross = sell_shares as f64 * exec_px;
                        let comm = (gross * comm_rate).max(min_comm);
                        let stamp = if sec_rule.exempt_stamp_duty {
                            0.0
                        } else {
                            gross * sell_stamp_rate
                        };
                        let fee = ((comm + stamp + gross * transfer_rate) * 100.0).round() / 100.0;
                        ledger.cash_yuan =
                            ((ledger.cash_yuan + (gross - fee).max(0.0)) * 100.0).round() / 100.0;
                        let realized = (exec_px - pos.avg_cost) * sell_shares as f64 - fee;
                        ledger.realized_pnl_yuan =
                            ((ledger.realized_pnl_yuan + realized) * 100.0).round() / 100.0;
                        ledger.total_fees_yuan =
                            ((ledger.total_fees_yuan + fee) * 100.0).round() / 100.0;
                        ledger.trades_count += 1;
                        pos.shares -= sell_shares;
                    }
                }
            }
            if pos.shares > 0 {
                next_pos.push(pos);
            }
        }

        // 2. 子账本买入腿
        for (sym, target_r) in &target_ratio_by_sym {
            if buy_blocked_syms.contains(sym) {
                continue;
            }
            let Some(snap) = symbol_market.get(sym) else {
                continue;
            };
            if snap.close <= 0.0 || (risk_policy.enforce_limit_suspension && snap.suspended) {
                continue;
            }
            let cur_shares = next_pos
                .iter()
                .find(|p| &p.symbol == sym)
                .map(|p| p.shares)
                .unwrap_or(0);
            let exec_px = snap.close * (1.0 + slip);
            let target_val = eq_before * target_r;
            let target_shares = ((target_val / exec_px / lot as f64).floor() as i64) * lot;
            let need = target_shares - cur_shares;
            if need >= lot {
                let per_lot_cost = exec_px * lot as f64 * (1.0 + comm_rate + transfer_rate);
                let max_lots = (((ledger.cash_yuan - min_comm).max(0.0)) / per_lot_cost.max(0.01))
                    .floor() as i64;
                let buy_shares = need.min(max_lots.max(0) * lot);
                if buy_shares >= lot {
                    let gross = buy_shares as f64 * exec_px;
                    let comm = (gross * comm_rate).max(min_comm);
                    let fee = ((comm + gross * transfer_rate) * 100.0).round() / 100.0;
                    if ledger.cash_yuan >= gross + fee {
                        ledger.cash_yuan =
                            ((ledger.cash_yuan - gross - fee) * 100.0).round() / 100.0;
                        ledger.total_fees_yuan =
                            ((ledger.total_fees_yuan + fee) * 100.0).round() / 100.0;
                        ledger.trades_count += 1;
                        if let Some(pos) = next_pos.iter_mut().find(|p| &p.symbol == sym) {
                            let new_tot = pos.shares + buy_shares;
                            let new_cost =
                                (pos.avg_cost * pos.shares as f64 + gross + fee) / new_tot as f64;
                            pos.shares = new_tot;
                            pos.avg_cost = (new_cost * 1000.0).round() / 1000.0;
                            pos.last_price = snap.close;
                            pos.bought_today_ymd = today_ymd.to_owned();
                            pos.bought_today_shares += buy_shares;
                        } else {
                            next_pos.push(StrategySubPosition {
                                symbol: sym.clone(),
                                name: snap.name.clone(),
                                shares: buy_shares,
                                avg_cost: (((gross + fee) / buy_shares as f64) * 1000.0).round()
                                    / 1000.0,
                                last_price: snap.close,
                                bought_today_ymd: today_ymd.to_owned(),
                                bought_today_shares: buy_shares,
                            });
                        }
                    }
                }
            }
        }

        let pos_mv_after: f64 = next_pos
            .iter()
            .map(|p| p.last_price * p.shares as f64)
            .sum();
        let unreal: f64 = next_pos
            .iter()
            .map(|p| (p.last_price - p.avg_cost) * p.shares as f64)
            .sum();
        let eq_after = ((ledger.cash_yuan + pos_mv_after) * 100.0).round() / 100.0;
        let peak = ledger
            .peak_equity_yuan
            .max(eq_before)
            .max(eq_after)
            .max(ledger.allocated_capital_yuan);
        let dd = (((eq_after / peak.max(1.0)) - 1.0) * 100.0).clamp(-99.0, 0.0);
        ledger.positions = next_pos;
        ledger.total_equity_yuan = eq_after;
        ledger.peak_equity_yuan = (peak * 100.0).round() / 100.0;
        ledger.drawdown_pct = (dd * 100.0).round() / 100.0;
        ledger.unrealized_pnl_yuan = (unreal * 100.0).round() / 100.0;
        ledger.updated_at = ts.to_owned();
        out.push(ledger);
    }
    out
}

/// 本机影子盘真实策略信号调仓入口（HTTP 路由处理函数，自动获取进程串行互斥锁防止并发竞态）。
pub(super) async fn post_shadow_rebalance(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    let _guard = shadow_execution_lock().lock().await;
    let out = execute_shadow_rebalance_locked(&state, "manual", false).await?;
    Ok(Json(out))
}

/// 在调用方已持有 `shadow_execution_lock()` 前提下执行影子盘真实信号调仓：
/// - 注入 PIT 财报与历史估值因子（无云端鉴权安全跳过）；
/// - 按持久化历史峰值 `shadow_peak_equity_yuan` 计算真实回撤并执行 `ActiveRiskPolicy`（`g1..g6`、`rm_hv_damp`、DIY 白名单、L1/L2/L3 熔断）；
/// - 卖出腿强制拦截停牌、跌停封死与 T+1 锁仓，双边扣滑点与真实 A 股/ETF 税费；
/// - 同步维护策略级子账本 `shadow_strategy_ledgers` 与同日幂等指纹。
pub(super) async fn execute_shadow_rebalance_locked(
    state: &AppState,
    trigger: &str,
    force: bool,
) -> Result<Value, AppError> {
    let (
        gear,
        profile,
        constitution,
        risk_policy,
        active_cards,
        pool,
        mut positions,
        prior_orders,
        initial_cap,
        mut cash,
        saved_peak_eq,
        saved_prev_eq,
        saved_fingerprint,
        existing_ledgers,
    ) = store_of(state)
        .run(|db| {
            ensure_seeded(db)?;
            let gear = active_gear(db)?;
            let profile = active_profile(db)?;
            let constitution = load_constitution_in_db(db)?;
            let risk_policy = load_active_risk_policy_in_db(db)?;
            let strategies: Vec<StrategyCard> = load_json_rows(
                db,
                "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
            )?;
            let active_cards: Vec<StrategyCard> = strategies
                .into_iter()
                .filter(|s| s.status == "ACTIVE")
                .collect();
            let pool = load_symbol_pool(db)?;
            let positions: Vec<ShadowPosition> = load_json_rows(
                db,
                "SELECT body_json FROM shadow_positions ORDER BY symbol ASC",
            )?;
            let prior_orders: Vec<ShadowOrder> = load_json_rows(
                db,
                "SELECT body_json FROM shadow_orders ORDER BY created_at DESC LIMIT 120",
            )?;
            let default_cap = constitution.capital_yuan.max(10_000.0);
            let initial_cap = get_kv(db, "shadow_initial_capital_yuan", json!(default_cap))?
                .as_f64()
                .filter(|v| v.is_finite() && *v > 0.0)
                .unwrap_or(default_cap);
            let cash = get_kv(db, "shadow_cash_yuan", json!(initial_cap))?
                .as_f64()
                .filter(|v| v.is_finite() && *v >= 0.0)
                .unwrap_or(initial_cap);
            let saved_peak_eq = get_kv(db, "shadow_peak_equity_yuan", json!(initial_cap))?
                .as_f64()
                .filter(|v| v.is_finite() && *v > 0.0)
                .unwrap_or(initial_cap);
            let saved_prev_eq = get_kv(db, "shadow_prev_equity_yuan", Value::Null)?
                .as_f64()
                .filter(|v| v.is_finite() && *v > 0.0);
            let saved_fingerprint = get_kv(db, "shadow_last_rebalance_fingerprint", json!(""))?
                .as_str()
                .unwrap_or("")
                .to_owned();
            let existing_ledgers = load_strategy_ledgers_in_db(db)?;
            Ok((
                gear,
                profile,
                constitution,
                risk_policy,
                active_cards,
                pool,
                positions,
                prior_orders,
                initial_cap,
                cash,
                saved_peak_eq,
                saved_prev_eq,
                saved_fingerprint,
                existing_ledgers,
            ))
        })
        .await?;

    let has_market_auth = state.config.has_market_auth();
    let held_symbols: HashSet<String> = positions
        .iter()
        .filter(|p| p.shares > 0)
        .map(|p| p.symbol.clone())
        .collect();
    let mut buy_blocked_symbols: HashSet<String> = HashSet::new();
    let mut skipped_cards: Vec<Value> = Vec::new();
    let mut pit_notices: Vec<String> = Vec::new();
    let mut raw_target_pct: BTreeMap<String, f64> = BTreeMap::new();
    let mut card_raw_weights: HashMap<String, BTreeMap<String, f64>> = HashMap::new();
    let mut symbol_tags: BTreeMap<String, Vec<String>> = BTreeMap::new();
    let mut symbol_market: HashMap<String, ShadowBarSnap> = HashMap::new();

    for card in &active_cards {
        let quota_pct = if card.quota > 0 {
            (card.quota as f64).clamp(1.0, 100.0)
        } else {
            skipped_cards.push(json!({
                "id": card.id,
                "name": card.name,
                "reason": "策略卡当前分配仓位配额为 0%",
            }));
            continue;
        };

        let is_portfolio = card.code.contains("def generate_weights(")
            && !card.code.contains("def generate_signals(");
        let ast_audit = if is_portfolio {
            studio_sandbox::inspect_portfolio_strategy(&card.code)
        } else {
            studio_sandbox::inspect_python_strategy(&card.code)
        };
        if !ast_audit.passed {
            skipped_cards.push(json!({
                "id": card.id,
                "name": card.name,
                "reason": format!("AST 静态安全门禁拦截：{}", ast_audit.violations.join("；")),
            }));
            continue;
        }

        let pit_modules = detect_strategy_pit_modules(&card.code);
        let (primary_sym, mut universe_syms) = studio_export::resolve_strategy_bound_symbols(card);

        if is_portfolio {
            if universe_syms.len() < 2 {
                for item in &pool {
                    // 严格隔离股票池与自选股：模拟盘组合兜底仅从已确认入池（in_pool=true）的标的补齐
                    if !item.in_pool {
                        continue;
                    }
                    if !universe_syms.contains(&item.symbol) {
                        universe_syms.push(item.symbol.clone());
                    }
                    if universe_syms.len() >= 3 {
                        break;
                    }
                }
            }
            let mut raw_series = Vec::new();
            let mut missing_sym_reason: Option<String> = None;
            for sym in universe_syms.iter().take(8) {
                let nm = lookup_symbol_display_name(sym, &pool);
                let (bars_opt, ds) = fetch_symbol_daily_bars(state, sym, 260, 15).await;
                let Some(mut bars) = bars_opt.filter(|b| b.len() >= 35 && ds != "synthetic_demo")
                else {
                    missing_sym_reason = Some(format!(
                        "组合标的 {sym}（{nm}）缺少真实历史日线（拒绝离线合成演示行情调仓）"
                    ));
                    break;
                };
                if !pit_modules.is_empty() {
                    if has_market_auth {
                        if let Ok((v_hits, f_hits)) = enrich_bars_with_live_pit_factors_checked(
                            state,
                            sym,
                            &mut bars,
                            &pit_modules,
                        )
                        .await
                            && v_hits == 0
                            && f_hits == 0
                        {
                            pit_notices.push(format!(
                                "「{}」标的 {} 未命中云端估值/财报 PIT 切片（可能未开通对应数据模块）",
                                card.name, sym
                            ));
                        }
                    } else {
                        pit_notices.push(format!(
                            "「{}」依赖高阶 PIT 因子，当前未登录云端高阶数据，已安全跳过在线因子注入",
                            card.name
                        ));
                    }
                }
                if let Some(snap) = build_bar_snap(nm.clone(), &bars) {
                    symbol_market.insert(sym.clone(), snap);
                }
                raw_series.push((sym.clone(), nm, bars));
            }
            if let Some(reason) = missing_sym_reason {
                skipped_cards.push(json!({
                    "id": card.id,
                    "name": card.name,
                    "reason": reason,
                }));
                continue;
            }
            let (_, _, aligned) = studio_backtest::align_universe_bars(raw_series);
            if aligned.first().map(|(_, b)| b.len()).unwrap_or(0) < 35 {
                skipped_cards.push(json!({
                    "id": card.id,
                    "name": card.name,
                    "reason": "多标的共同真实交易日不足 35 根，无法安全计算横截面信号",
                }));
                continue;
            }
            let mut umap = serde_json::Map::new();
            for (sym, sbars) in &aligned {
                umap.insert(
                    sym.clone(),
                    serde_json::to_value(sbars).unwrap_or(json!([])),
                );
            }
            let ujson = Value::Object(umap);
            let pjson = studio_export::extract_strategy_params_json(&card.code, true);
            let py =
                studio_sandbox::execute_python_portfolio_weights(&card.code, &ujson, &pjson).await;
            if let Some((_, msg)) = classify_sandbox_rejection(
                &ast_audit,
                &py.signal_engine,
                py.lookahead_clean,
                &py.error,
            ) {
                skipped_cards.push(json!({
                    "id": card.id,
                    "name": card.name,
                    "reason": msg,
                }));
                continue;
            }
            let Some(last_weights) = py.weights.as_ref().and_then(|w| w.last()) else {
                skipped_cards.push(json!({
                    "id": card.id,
                    "name": card.name,
                    "reason": "隔离 Python 沙箱未返回有效组合权重序列",
                }));
                continue;
            };
            for (sym, w) in last_weights {
                let clamped_w = w.clamp(0.0, 1.0);
                if clamped_w <= 0.0001 {
                    continue;
                }
                let nm = lookup_symbol_display_name(sym, &pool);
                if check_constitution_entry_ban(sym, &nm, &constitution).is_some() {
                    continue;
                }
                if let Some((_, sym_bars)) = aligned.iter().find(|(s, _)| s == sym) {
                    let bar_filter_hit =
                        crate::ashare_rules::check_constitution_bar_filters_with_source(
                            sym,
                            &nm,
                            sym_bars,
                            "",
                            false,
                            &constitution,
                        )
                        .is_some();
                    let buy_bar_hit = if sym_bars.len() >= 2 {
                        let last_idx = sym_bars.len() - 1;
                        let sec_r = classify_ashare_security(sym, &nm);
                        let lim = resolve_effective_limit_pct(&sec_r, &profile);
                        let prev_c = sym_bars[last_idx - 1].close.max(0.001);
                        let exec_b = sym_bars[last_idx].close;
                        let chg = exec_b / prev_c - 1.0;
                        crate::ashare_rules::is_buy_blocked_by_constitution_on_bar(
                            sym,
                            &nm,
                            sym_bars,
                            last_idx,
                            exec_b,
                            chg,
                            lim,
                            &constitution,
                        )
                        .is_some()
                    } else {
                        false
                    };
                    if bar_filter_hit || buy_bar_hit {
                        buy_blocked_symbols.insert(sym.clone());
                        if !held_symbols.contains(sym) {
                            continue;
                        }
                    }
                }
                let contrib = clamped_w * quota_pct;
                *raw_target_pct.entry(sym.clone()).or_insert(0.0) += contrib;
                *card_raw_weights
                    .entry(card.id.clone())
                    .or_default()
                    .entry(sym.clone())
                    .or_insert(0.0) += contrib;
                let tags = symbol_tags.entry(sym.clone()).or_default();
                if !tags.contains(&card.name) {
                    tags.push(card.name.clone());
                }
            }
        } else {
            let nm = lookup_symbol_display_name(&primary_sym, &pool);
            if let Some(ban_reason) = check_constitution_entry_ban(&primary_sym, &nm, &constitution)
            {
                skipped_cards.push(json!({
                    "id": card.id,
                    "name": card.name,
                    "reason": ban_reason,
                }));
                continue;
            }
            let (bars_opt, ds) = fetch_symbol_daily_bars(state, &primary_sym, 260, 15).await;
            let Some(mut bars) = bars_opt.filter(|b| b.len() >= 35 && ds != "synthetic_demo")
            else {
                skipped_cards.push(json!({
                    "id": card.id,
                    "name": card.name,
                    "reason": format!(
                        "标的 {primary_sym}（{nm}）未获取到真实历史日线（拒绝使用离线合成行情调仓），请配置 SPARKDATA_API_KEY、导入 BYOD 日线或选用公开白名单标的"
                    ),
                }));
                continue;
            };
            if !pit_modules.is_empty() {
                if has_market_auth {
                    if let Ok((v_hits, f_hits)) = enrich_bars_with_live_pit_factors_checked(
                        state,
                        &primary_sym,
                        &mut bars,
                        &pit_modules,
                    )
                    .await
                        && v_hits == 0
                        && f_hits == 0
                    {
                        pit_notices.push(format!(
                            "「{}」标的 {} 未命中云端估值/财报 PIT 切片（可能未开通对应数据模块）",
                            card.name, primary_sym
                        ));
                    }
                } else {
                    pit_notices.push(format!(
                        "「{}」依赖高阶 PIT 因子，当前未登录云端高阶数据，已安全跳过在线因子注入",
                        card.name
                    ));
                }
            }
            if let Some(snap) = build_bar_snap(nm.clone(), &bars) {
                symbol_market.insert(primary_sym.clone(), snap);
            }
            let bar_ban_opt = crate::ashare_rules::check_constitution_bar_filters_with_source(
                &primary_sym,
                &nm,
                &bars,
                ds,
                true,
                &constitution,
            );
            if let Some(bar_ban) = bar_ban_opt {
                buy_blocked_symbols.insert(primary_sym.clone());
                if !held_symbols.contains(&primary_sym) {
                    skipped_cards.push(json!({
                        "id": card.id,
                        "name": card.name,
                        "reason": bar_ban,
                    }));
                    continue;
                }
            }
            let single_buy_blocked_today = if bars.len() >= 2 {
                let last_idx = bars.len() - 1;
                let sec_r = classify_ashare_security(&primary_sym, &nm);
                let lim = resolve_effective_limit_pct(&sec_r, &profile);
                let prev_c = bars[last_idx - 1].close.max(0.001);
                let exec_b = bars[last_idx].close;
                let chg = exec_b / prev_c - 1.0;
                crate::ashare_rules::is_buy_blocked_by_constitution_on_bar(
                    &primary_sym,
                    &nm,
                    &bars,
                    last_idx,
                    exec_b,
                    chg,
                    lim,
                    &constitution,
                )
                .is_some()
            } else {
                false
            };
            if single_buy_blocked_today {
                buy_blocked_symbols.insert(primary_sym.clone());
            }
            let bars_json = serde_json::to_value(&bars).unwrap_or(json!([]));
            let params_json = studio_export::extract_strategy_params_json(&card.code, false);
            let py =
                studio_sandbox::execute_python_signals(&card.code, &bars_json, &params_json).await;
            if let Some((_, msg)) = classify_sandbox_rejection(
                &ast_audit,
                &py.signal_engine,
                py.lookahead_clean,
                &py.error,
            ) {
                skipped_cards.push(json!({
                    "id": card.id,
                    "name": card.name,
                    "reason": msg,
                }));
                continue;
            }
            let Some(last_sig) = py
                .signals
                .as_ref()
                .and_then(|s| s.last().copied())
                .map(|v| v.clamp(0.0, 1.0))
            else {
                skipped_cards.push(json!({
                    "id": card.id,
                    "name": card.name,
                    "reason": "隔离 Python 沙箱未返回有效信号序列",
                }));
                continue;
            };
            if let Some(snap) = build_bar_snap(nm, &bars) {
                symbol_market.insert(primary_sym.clone(), snap);
            }
            if last_sig > 0.0001
                && (!buy_blocked_symbols.contains(&primary_sym)
                    || held_symbols.contains(&primary_sym))
            {
                let contrib = last_sig * quota_pct;
                *raw_target_pct.entry(primary_sym.clone()).or_insert(0.0) += contrib;
                *card_raw_weights
                    .entry(card.id.clone())
                    .or_default()
                    .entry(primary_sym.clone())
                    .or_insert(0.0) += contrib;
                let tags = symbol_tags.entry(primary_sym).or_default();
                if !tags.contains(&card.name) {
                    tags.push(card.name.clone());
                }
            }
        }
    }

    // 为当前已持有但本轮无活跃信号的仓位刷新真实收盘价与停牌/涨跌停快照
    for pos in &mut positions {
        if !symbol_market.contains_key(&pos.symbol) {
            if let (Some(bars), ds) = fetch_symbol_daily_bars(state, &pos.symbol, 40, 10).await
                && ds != "synthetic_demo"
                && let Some(snap) = build_bar_snap(pos.name.clone(), &bars)
                && snap.close > 0.0
            {
                pos.last_price = snap.close;
                symbol_market.insert(pos.symbol.clone(), snap);
            }
        } else if let Some(snap) = symbol_market.get(&pos.symbol)
            && snap.close > 0.0
        {
            pos.last_price = snap.close;
        }
    }

    let today_ymd = symbol_market
        .values()
        .map(|s| s.date.clone())
        .max()
        .unwrap_or_else(now_date);

    let policy_fp = risk_policy.fingerprint();
    let cur_fingerprint = compute_rebalance_fingerprint(
        &today_ymd,
        &active_cards,
        &gear.id,
        &constitution,
        &profile.id,
        &policy_fp,
    );

    let pos_mv_before: f64 = positions
        .iter()
        .map(|p| p.last_price * p.shares as f64)
        .sum();
    let total_equity_before = ((cash + pos_mv_before) * 100.0).round() / 100.0;
    let peak_before = saved_peak_eq
        .max(total_equity_before)
        .max(initial_cap)
        .max(1.0);
    let account_dd_pct =
        ((((total_equity_before / peak_before) - 1.0) * 100.0).clamp(-99.0, 0.0) * 100.0).round()
            / 100.0;
    let prev_equity_est = saved_prev_eq.unwrap_or_else(|| {
        let prev_mv: f64 = positions
            .iter()
            .map(|p| {
                let prev_px = symbol_market
                    .get(&p.symbol)
                    .map(|s| s.prev_close)
                    .unwrap_or(p.last_price);
                prev_px * p.shares as f64
            })
            .sum();
        (cash + prev_mv).max(1.0)
    });
    let day_return_pct = ((total_equity_before / prev_equity_est.max(1.0)) - 1.0) * 100.0;
    let cb_level = risk_policy.circuit_breaker_level(account_dd_pct);
    let has_any_fin_pit = symbol_market.values().any(|s| s.has_fin_pit);
    let slip_bps = profile.default_slippage_bps.clamp(0.0, 50.0);
    let slip = slip_bps / 10_000.0;

    // 同交易日重复手动调仓幂等闸门（策略/铁律/风控/市场配置均未变化时跳过重复无效换手）
    if !force
        && trigger == "manual"
        && !saved_fingerprint.is_empty()
        && saved_fingerprint == cur_fingerprint
    {
        let mut notes = pit_notices;
        notes.push(format!(
            "基准日 {today_ymd} 同配置已完成调仓（幂等防刷已跳过重复换手）"
        ));
        return Ok(json!({
            "positions": positions,
            "orders": prior_orders.into_iter().take(30).collect::<Vec<_>>(),
            "cash_yuan": cash,
            "total_equity_yuan": total_equity_before,
            "peak_equity_yuan": (peak_before * 100.0).round() / 100.0,
            "account_dd_pct": account_dd_pct,
            "circuit_breaker_level": cb_level,
            "slippage_bps": slip_bps,
            "executed_count": 0,
            "idempotent_skipped": true,
            "skipped_cards": skipped_cards,
            "t1_locked_notes": Vec::<String>::new(),
            "risk_policy_applied": risk_policy.to_audit_json(has_any_fin_pit, &notes),
            "strategy_ledgers": existing_ledgers,
            "summary": format!(
                "基准日 {today_ymd} 同配置已完成本轮模拟盘调仓，无需重复换手（调整策略或风控开关后可立即重新核算）"
            ),
        }));
    }

    // 经 ActiveRiskPolicy（三级历史峰值回撤熔断、单票上限、高波降仓、单日损停机、财报公告静默、DIY 白名单与总敞口/最多持仓）联合裁顶
    let mut risk_trigger_notes: Vec<String> = pit_notices;
    let cur_weight_by_sym: HashMap<String, f64> = positions
        .iter()
        .map(|p| {
            let w = (p.last_price * p.shares as f64) / total_equity_before.max(1.0);
            (p.symbol.clone(), w.clamp(0.0, 1.0))
        })
        .collect();

    let mut ranked_targets: Vec<(String, f64)> = Vec::new();
    for (sym, raw_pct) in &raw_target_pct {
        if *raw_pct <= 0.05 {
            continue;
        }
        let snap = symbol_market.get(sym);
        let cur_r = cur_weight_by_sym.get(sym).copied().unwrap_or(0.0);
        let (adj_r, blk_buy, hits) = risk_policy.adjust_weight_ratio(
            (*raw_pct / 100.0).clamp(0.0, 1.0),
            cur_r,
            snap.and_then(|s| s.hv20),
            account_dd_pct,
            day_return_pct,
            snap.is_some_and(|s| s.in_earnings),
            true,
        );
        if blk_buy {
            buy_blocked_symbols.insert(sym.clone());
        }
        for h in hits {
            let note = format!("{sym}: {h}");
            if !risk_trigger_notes.contains(&note) && risk_trigger_notes.len() < 16 {
                risk_trigger_notes.push(note);
            }
        }
        // 单笔硬止损检查（模拟盘已持仓标的浮亏触及铁律止损线则目标仓位归 0，卖出腿仍服从 T+1 与跌停板）
        let mut final_pct = adj_r * 100.0;
        if let Some(pos) = positions.iter().find(|p| &p.symbol == sym && p.shares > 0)
            && pos.avg_cost > 0.0
        {
            let cur_px = snap.map(|s| s.close).unwrap_or(pos.last_price);
            let pnl_pct = ((cur_px / pos.avg_cost) - 1.0) * 100.0;
            if pnl_pct <= risk_policy.single_trade_stop_pct {
                final_pct = 0.0;
                buy_blocked_symbols.insert(sym.clone());
                risk_trigger_notes.push(format!(
                    "{sym}: 单笔硬止损({:.1}%<={:.1}%)",
                    pnl_pct, risk_policy.single_trade_stop_pct
                ));
            }
        }
        if final_pct > 0.05 {
            ranked_targets.push((sym.clone(), final_pct));
        }
    }

    ranked_targets.sort_by(|a, b| {
        b.1.partial_cmp(&a.1)
            .unwrap_or(std::cmp::Ordering::Equal)
            .then_with(|| a.0.cmp(&b.0))
    });
    ranked_targets.truncate(risk_policy.max_holdings);

    let sum_pct: f64 = ranked_targets.iter().map(|(_, p)| *p).sum();
    if sum_pct > risk_policy.max_exposure_pct && sum_pct > 0.0 {
        let scale = risk_policy.max_exposure_pct / sum_pct;
        for (_, pct) in &mut ranked_targets {
            *pct *= scale;
        }
    }
    let final_target_pct: HashMap<String, f64> = ranked_targets.into_iter().collect();
    let target_exposure_pct: f64 = final_target_pct.values().sum();

    // 计算各标的裁顶缩放系数，供策略级子账本按同一裁顶口径同步记账
    let mut sym_scale_factors: HashMap<String, f64> = HashMap::new();
    for (sym, raw_pct) in &raw_target_pct {
        let fin = final_target_pct.get(sym).copied().unwrap_or(0.0);
        let ratio = if *raw_pct > 0.0001 {
            (fin / *raw_pct).clamp(0.0, 1.0)
        } else {
            0.0
        };
        sym_scale_factors.insert(sym.clone(), ratio);
    }

    let ts = now_iso();
    let lot = profile.lot_size.max(100);
    let comm_rate = (profile.commission_bps / 10_000.0).max(0.0);
    let min_comm = profile.min_commission_yuan.max(0.0);
    let transfer_rate = (profile.transfer_fee_bps / 10_000.0).max(0.0);
    let sell_stamp_rate = (profile.sell_stamp_duty_bps / 10_000.0).max(0.0);

    let mut executed_orders: Vec<ShadowOrder> = Vec::new();
    let mut t1_locked_notes: Vec<String> = Vec::new();
    let mut day_turnover_yuan = 0.0_f64;

    // 1. 卖出/减仓腿（严格遵守停牌拦截、跌停封死拦截、A 股 T+1 次日解锁、双边滑点与 ETF 免印花税）
    let mut next_positions: Vec<ShadowPosition> = Vec::new();
    for mut pos in positions.drain(..) {
        let snap = symbol_market.get(&pos.symbol);
        let cur_px = snap.map(|s| s.close).unwrap_or(pos.last_price).max(0.01);
        let target_pct = final_target_pct.get(&pos.symbol).copied().unwrap_or(0.0);
        let target_val = total_equity_before * (target_pct / 100.0);
        let target_shares = ((target_val / cur_px / lot as f64).floor() as i64) * lot;

        if target_shares < pos.shares {
            let sec_rule = classify_ashare_security(&pos.symbol, &pos.name);
            let lim = resolve_effective_limit_pct(&sec_rule, &profile);
            if risk_policy.enforce_limit_suspension && snap.is_some_and(|s| s.suspended) {
                t1_locked_notes.push(format!("{} 停牌锁仓无法卖出", pos.symbol));
            } else if risk_policy.enforce_limit_suspension
                && snap.is_some_and(|s| s.day_chg <= -(lim - 0.002))
            {
                t1_locked_notes.push(format!("{} 跌停封死无法卖出", pos.symbol));
            } else {
                let bought_same_day: i64 = if risk_policy.enforce_t_plus_one {
                    prior_orders
                        .iter()
                        .filter(|o| {
                            o.status == "FILLED"
                                && o.side.eq_ignore_ascii_case("BUY")
                                && normalize_symbol(&o.symbol) == pos.symbol
                                && (normalize_ymd(&o.created_at).as_deref()
                                    == Some(today_ymd.as_str())
                                    || o.note.contains(&today_ymd))
                        })
                        .map(|o| o.shares.max(0))
                        .sum()
                } else {
                    0
                };
                let sellable = if risk_policy.enforce_t_plus_one {
                    (pos.shares - bought_same_day).max(0)
                } else {
                    pos.shares
                };
                let want_reduce = pos.shares - target_shares;
                let sell_shares = if target_shares == 0 {
                    sellable
                } else {
                    ((want_reduce.min(sellable)) / lot) * lot
                };
                if want_reduce >= lot && sellable == 0 {
                    t1_locked_notes.push(format!("{} T+1 当日买入锁仓", pos.symbol));
                } else if sell_shares > 0 {
                    let exec_px = ((cur_px * (1.0 - slip)).max(0.01) * 1000.0).round() / 1000.0;
                    let gross = sell_shares as f64 * exec_px;
                    let comm = (gross * comm_rate).max(min_comm);
                    let stamp = if sec_rule.exempt_stamp_duty {
                        0.0
                    } else {
                        gross * sell_stamp_rate
                    };
                    let fee = ((comm + stamp + gross * transfer_rate) * 100.0).round() / 100.0;
                    cash = ((cash + (gross - fee).max(0.0)) * 100.0).round() / 100.0;
                    day_turnover_yuan += gross;
                    pos.shares -= sell_shares;
                    pos.updated_at = ts.clone();
                    executed_orders.push(ShadowOrder {
                        id: format!("ord_{}", &Uuid::new_v4().simple().to_string()[..8]),
                        created_at: ts.clone(),
                        symbol: pos.symbol.clone(),
                        name: pos.name.clone(),
                        side: "SELL".into(),
                        shares: sell_shares,
                        price: exec_px,
                        fee,
                        status: "FILLED".into(),
                        note: format!(
                            "真信号调仓卖出（基准日 {} · 滑点 {:.1}bps · 目标权重 {:.1}% · {}）",
                            today_ymd,
                            slip_bps,
                            target_pct,
                            if sec_rule.exempt_stamp_duty {
                                "场内基金免印花税"
                            } else {
                                "A股标准印花税"
                            }
                        ),
                    });
                }
            }
        }
        if pos.shares > 0 {
            next_positions.push(pos);
        }
    }

    // 2. 买入/建仓腿（L2/L3 熔断与单日损停机拦截新开仓，遵循 g6 换手摩擦预算、双边滑点、黑名单/ST/北交所与 100 股整手）
    let mut buy_keys: Vec<String> = final_target_pct.keys().cloned().collect();
    buy_keys.sort();
    let global_buy_blocked = matches!(cb_level, "L2_NO_NEW" | "L3_CLEAR")
        || (risk_policy.enforce_daily_loss_stop && day_return_pct <= risk_policy.daily_stop_pct);
    if !global_buy_blocked {
        let max_turnover_yuan = if risk_policy.enforce_turnover_budget {
            total_equity_before * (risk_policy.max_daily_turnover_pct / 100.0)
        } else {
            f64::INFINITY
        };
        for sym in buy_keys {
            let target_pct = final_target_pct.get(&sym).copied().unwrap_or(0.0);
            let Some(snap) = symbol_market.get(&sym) else {
                continue;
            };
            if snap.close <= 0.0
                || (risk_policy.enforce_limit_suspension && snap.suspended)
                || buy_blocked_symbols.contains(&sym)
                || check_constitution_entry_ban(&sym, &snap.name, &constitution).is_some()
            {
                continue;
            }
            let cur_shares = next_positions
                .iter()
                .find(|p| p.symbol == sym)
                .map(|p| p.shares)
                .unwrap_or(0);
            let exec_px = ((snap.close * (1.0 + slip)).max(0.01) * 1000.0).round() / 1000.0;
            let target_val = total_equity_before * (target_pct / 100.0);
            let target_shares = ((target_val / exec_px / lot as f64).floor() as i64) * lot;
            let mut need = target_shares - cur_shares;
            if risk_policy.enforce_turnover_budget {
                let rem_turn = (max_turnover_yuan - day_turnover_yuan).max(0.0);
                let max_turn_lots = ((rem_turn / (exec_px * lot as f64)).floor() as i64).max(0);
                need = need.min(max_turn_lots * lot);
            }
            if need >= lot {
                let per_lot_cost = exec_px * (lot as f64) * (1.0 + comm_rate + transfer_rate);
                let max_affordable_lots =
                    (((cash - min_comm).max(0.0)) / per_lot_cost.max(0.01)).floor() as i64;
                let buy_shares = need.min(max_affordable_lots.max(0) * lot);
                if buy_shares >= lot {
                    let sec_rule = classify_ashare_security(&sym, &snap.name);
                    let gross = buy_shares as f64 * exec_px;
                    let comm = (gross * comm_rate).max(min_comm);
                    let fee = ((comm + gross * transfer_rate) * 100.0).round() / 100.0;
                    if cash >= gross + fee {
                        cash = ((cash - gross - fee) * 100.0).round() / 100.0;
                        day_turnover_yuan += gross;
                        let tag = symbol_tags
                            .get(&sym)
                            .map(|v| v.join(" + "))
                            .unwrap_or_else(|| "活跃策略".into());
                        if let Some(pos) = next_positions.iter_mut().find(|p| p.symbol == sym) {
                            let new_tot = pos.shares + buy_shares;
                            let new_cost =
                                (pos.avg_cost * pos.shares as f64 + gross + fee) / new_tot as f64;
                            pos.shares = new_tot;
                            pos.avg_cost = (new_cost * 1000.0).round() / 1000.0;
                            pos.last_price = snap.close;
                            pos.strategy_tag = tag;
                            pos.updated_at = ts.clone();
                        } else {
                            next_positions.push(ShadowPosition {
                                symbol: sym.clone(),
                                name: snap.name.clone(),
                                shares: buy_shares,
                                avg_cost: (((gross + fee) / buy_shares as f64) * 1000.0).round()
                                    / 1000.0,
                                last_price: snap.close,
                                weight_pct: 0.0,
                                strategy_tag: tag,
                                updated_at: ts.clone(),
                            });
                        }
                        executed_orders.push(ShadowOrder {
                            id: format!("ord_{}", &Uuid::new_v4().simple().to_string()[..8]),
                            created_at: ts.clone(),
                            symbol: sym.clone(),
                            name: snap.name.clone(),
                            side: "BUY".into(),
                            shares: buy_shares,
                            price: exec_px,
                            fee,
                            status: "FILLED".into(),
                            note: format!(
                                "真信号调仓买入（基准日 {} · 滑点 {:.1}bps · {} · {} 股/手 · {}）",
                                snap.date, slip_bps, gear.name, lot, sec_rule.board
                            ),
                        });
                    }
                }
            }
        }
    }

    let pos_mv_after: f64 = next_positions
        .iter()
        .map(|p| p.last_price * p.shares as f64)
        .sum();
    let total_equity_after = ((cash + pos_mv_after) * 100.0).round() / 100.0;
    let peak_after = (peak_before.max(total_equity_after) * 100.0).round() / 100.0;
    let final_dd_pct =
        ((((total_equity_after / peak_after.max(1.0)) - 1.0) * 100.0).clamp(-99.0, 0.0) * 100.0)
            .round()
            / 100.0;
    for pos in &mut next_positions {
        pos.weight_pct =
            (((pos.last_price * pos.shares as f64) / total_equity_after.max(1.0)) * 1000.0).round()
                / 10.0;
    }

    let updated_ledgers = update_strategy_sub_ledgers(
        existing_ledgers,
        &active_cards,
        &card_raw_weights,
        &sym_scale_factors,
        &buy_blocked_symbols,
        &symbol_market,
        &profile,
        &risk_policy,
        initial_cap,
        &today_ymd,
        &ts,
        slip,
    );

    let executed_count = executed_orders.len();
    let active_count = active_cards.len();
    let skipped_count = skipped_cards.len();
    let summary = if active_count == 0 {
        "当前无运行中（ACTIVE）策略卡，请先在策略资产库启用已验证策略卡后再执行真信号调仓"
            .to_owned()
    } else if executed_count == 0 && skipped_count == active_count {
        format!(
            "全部 {} 张活跃策略卡因缺少真实日线或沙箱门禁被跳过，未生成任何替身委托",
            skipped_count
        )
    } else if executed_count == 0 {
        let extra = if !t1_locked_notes.is_empty() {
            format!("（{}）", t1_locked_notes.join("；"))
        } else {
            String::new()
        };
        format!(
            "已评估 {} 张活跃策略真实信号（目标总敞口 {:.1}% · 熔断态 {} · 跳过 {} 张），当前仓位偏差不足 1 手或无需额外换手{}",
            active_count, target_exposure_pct, cb_level, skipped_count, extra
        )
    } else {
        format!(
            "已基于真实收盘信号与风控策略（「{}」目标敞口 {:.1}% · 滑点 {:.1}bps · 跳过 {} 张）完成 {} 笔整手调仓",
            gear.name, target_exposure_pct, slip_bps, skipped_count, executed_count
        )
    };

    let next_pos_save = next_positions.clone();
    let exec_ord_save = executed_orders.clone();
    let ledgers_save = updated_ledgers.clone();
    let fp_save = cur_fingerprint;
    let today_save = today_ymd.clone();
    let orders = store_of(state)
        .run(move |db| {
            ensure_seeded(db)?;
            db.execute("DELETE FROM shadow_positions", [])
                .map_err(|_| failure())?;
            for pos in &next_pos_save {
                let body = serde_json::to_string(pos).map_err(|_| failure())?;
                db.execute(
                    "INSERT INTO shadow_positions(symbol,body_json) VALUES(?1,?2)",
                    params![pos.symbol, body],
                )
                .map_err(|_| failure())?;
            }
            for ord in &exec_ord_save {
                let body = serde_json::to_string(ord).map_err(|_| failure())?;
                db.execute(
                    "INSERT INTO shadow_orders(id,body_json,created_at) VALUES(?1,?2,?3)",
                    params![ord.id, body, ord.created_at],
                )
                .map_err(|_| failure())?;
            }
            set_kv(db, "shadow_cash_yuan", &json!(cash))?;
            set_kv(db, "shadow_peak_equity_yuan", &json!(peak_after))?;
            set_kv(db, "shadow_prev_equity_yuan", &json!(total_equity_after))?;
            set_kv(db, "shadow_last_rebalance_date", &json!(today_save))?;
            set_kv(db, "shadow_last_rebalance_fingerprint", &json!(fp_save))?;
            set_kv(db, "shadow_strategy_ledgers", &json!(ledgers_save))?;
            load_json_rows::<ShadowOrder>(
                db,
                "SELECT body_json FROM shadow_orders ORDER BY created_at DESC LIMIT 30",
            )
        })
        .await?;

    Ok(json!({
        "positions": next_positions,
        "orders": orders,
        "executed_orders": executed_orders,
        "cash_yuan": cash,
        "total_equity_yuan": total_equity_after,
        "peak_equity_yuan": peak_after,
        "account_dd_pct": final_dd_pct,
        "circuit_breaker_level": cb_level,
        "slippage_bps": slip_bps,
        "executed_count": executed_count,
        "idempotent_skipped": false,
        "skipped_cards": skipped_cards,
        "t1_locked_notes": t1_locked_notes,
        "risk_policy_applied": risk_policy.to_audit_json(has_any_fin_pit, &risk_trigger_notes),
        "strategy_ledgers": updated_ledgers,
        "summary": summary
    }))
}

/// 一键重置本机影子盘账本为个人交易宪法设定的初始本金空白现金态（清空持仓、流水、峰值、昨收、幂等指纹与子账本）。
pub(super) async fn post_shadow_reset(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    let _guard = shadow_execution_lock().lock().await;
    let payload = store_of(&state)
        .run(|db| {
            ensure_seeded(db)?;
            let constitution = load_constitution_in_db(db)?;
            let cap = constitution.capital_yuan.max(10_000.0);
            db.execute("DELETE FROM shadow_positions", [])
                .map_err(|_| failure())?;
            db.execute("DELETE FROM shadow_orders", [])
                .map_err(|_| failure())?;
            set_kv(db, "shadow_cash_yuan", &json!(cap))?;
            set_kv(db, "shadow_initial_capital_yuan", &json!(cap))?;
            set_kv(db, "shadow_peak_equity_yuan", &json!(cap))?;
            set_kv(db, "shadow_prev_equity_yuan", &json!(cap))?;
            set_kv(db, "shadow_last_rebalance_date", &json!(""))?;
            set_kv(db, "shadow_last_rebalance_fingerprint", &json!(""))?;
            set_kv(db, "shadow_strategy_ledgers", &json!([]))?;
            Ok(json!({
                "positions": [],
                "orders": [],
                "cash_yuan": cap,
                "total_equity_yuan": cap,
                "peak_equity_yuan": cap,
                "strategy_ledgers": [],
                "summary": format!("已按交易宪法本金重置影子盘为 ¥{cap:.0} 空白现金账本（0 持仓 · 0 流水 · 峰值与子账本已同步归位）")
            }))
        })
        .await?;
    Ok(Json(payload))
}

#[derive(Deserialize)]
pub(super) struct MemorySaveReq {
    text: String,
}

pub(super) fn load_failure_memories_in_db(db: &mut Connection) -> Result<Vec<Value>, AppError> {
    let mut stmt = db
        .prepare(
            "SELECT id, text, source, created FROM agent_memories WHERE scope='studio_failure_memory' ORDER BY id DESC LIMIT 20",
        )
        .map_err(|_| failure())?;
    let rows = stmt
        .query_map([], |r| {
            Ok(json!({
                "id": r.get::<_, i64>(0)?,
                "text": r.get::<_, String>(1)?,
                "source": r.get::<_, String>(2)?,
                "created": r.get::<_, String>(3)?,
            }))
        })
        .map_err(|_| failure())?
        .collect::<Result<Vec<_>, _>>()
        .map_err(|_| failure())?;
    Ok(rows)
}

pub(super) async fn post_execution_memory(
    State(state): State<AppState>,
    Json(req): Json<MemorySaveReq>,
) -> Result<Json<Value>, AppError> {
    let text = req.text.trim().to_owned();
    if text.is_empty() || text.chars().count() > 500 {
        return Err(AppError::bad("invalid_memory", "失败记忆需为 1 至 500 字"));
    }
    let mut res = agent_memory::store(
        &state.config.data_runtime.store,
        &state.memory,
        "studio_failure_memory".into(),
        text,
        "execution_attribution".into(),
    )
    .await?;
    let memories = store_of(&state)
        .run(load_failure_memories_in_db)
        .await
        .unwrap_or_default();
    if let Some(obj) = res.as_object_mut() {
        obj.insert("failure_memories".into(), Value::Array(memories));
    }
    Ok(Json(res))
}
