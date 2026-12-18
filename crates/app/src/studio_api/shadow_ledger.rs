use super::*;
use crate::ashare_rules::{
    check_constitution_entry_ban, classify_ashare_security, classify_sandbox_rejection,
};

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
            if rm.locked {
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
                if !rm.is_diy {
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
            let strat = strategies
                .into_iter()
                .find(|s| s.id == sid)
                .or_else(|| default_strategy_cards().into_iter().next())
                .ok_or_else(|| AppError::bad("not_found", "未找到对应策略"))?;
            let gear = active_gear(db)?;
            let mods: Vec<RiskModule> = load_json_rows(
                db,
                "SELECT body_json FROM risk_modules ORDER BY sort_order ASC",
            )?;
            let prof = active_profile(db)?;
            let constitution = load_constitution_in_db(db)?;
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

/// 本机影子盘真实策略信号调仓：
/// 遍历所有 `status == "ACTIVE"` 策略卡 -> 拉取绑定标的真实历史日线（拒绝 `synthetic_demo`）->
/// 隔离 Python 沙箱计算最新一根已收盘 K 线真实信号 -> 经 `TradingConstitution`（黑名单/ST/北交所/单票上限/最多持仓）与 `RiskGearConfig` 裁顶 ->
/// 按 A 股 100 股整手、T+1 锁仓与全板块佣金/印花税规则生成模拟委托；异常或无真数据卡片记入 `skipped_cards`。
pub(super) async fn post_shadow_rebalance(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    let (
        gear,
        profile,
        constitution,
        active_cards,
        pool,
        mut positions,
        prior_orders,
        initial_cap,
        mut cash,
    ) = store_of(&state)
        .run(|db| {
            ensure_seeded(db)?;
            let gear = active_gear(db)?;
            let profile = active_profile(db)?;
            let constitution = load_constitution_in_db(db)?;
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
            Ok((
                gear,
                profile,
                constitution,
                active_cards,
                pool,
                positions,
                prior_orders,
                initial_cap,
                cash,
            ))
        })
        .await?;

    let held_symbols: std::collections::HashSet<String> = positions
        .iter()
        .filter(|p| p.shares > 0)
        .map(|p| p.symbol.clone())
        .collect();
    let mut buy_blocked_symbols: std::collections::HashSet<String> =
        std::collections::HashSet::new();
    let mut skipped_cards: Vec<Value> = Vec::new();
    let mut raw_target_pct: std::collections::BTreeMap<String, f64> =
        std::collections::BTreeMap::new();
    let mut symbol_tags: std::collections::BTreeMap<String, Vec<String>> =
        std::collections::BTreeMap::new();
    let mut symbol_market: std::collections::HashMap<String, (String, f64, String)> =
        std::collections::HashMap::new();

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
                let (bars_opt, ds) = fetch_symbol_daily_bars(&state, sym, 260, 15).await;
                let Some(bars) = bars_opt.filter(|b| b.len() >= 35 && ds != "synthetic_demo")
                else {
                    missing_sym_reason = Some(format!(
                        "组合标的 {sym}（{nm}）缺少真实历史日线（拒绝离线合成演示行情调仓）"
                    ));
                    break;
                };
                if let Some(last_b) = bars.last() {
                    symbol_market.insert(
                        sym.clone(),
                        (
                            nm.clone(),
                            last_b.close,
                            last_b.date.get(..10).unwrap_or(&last_b.date).to_owned(),
                        ),
                    );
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
                            sec_r.limit_pct,
                            &constitution,
                        )
                        .is_some()
                    } else {
                        false
                    };
                    if bar_filter_hit || buy_bar_hit {
                        buy_blocked_symbols.insert(sym.clone());
                        // 未持仓标的在禁买日不写入 raw_target_pct（避免挤占持仓名额）；
                        // 已持仓标的照常写入以维持目标权重，绝不触发卖出腿在涨停日反向强行清仓！
                        if !held_symbols.contains(sym) {
                            continue;
                        }
                    }
                }
                *raw_target_pct.entry(sym.clone()).or_insert(0.0) += clamped_w * quota_pct;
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
            let (bars_opt, ds) = fetch_symbol_daily_bars(&state, &primary_sym, 260, 15).await;
            let Some(bars) = bars_opt.filter(|b| b.len() >= 35 && ds != "synthetic_demo") else {
                skipped_cards.push(json!({
                    "id": card.id,
                    "name": card.name,
                    "reason": format!(
                        "标的 {primary_sym}（{nm}）未获取到真实历史日线（拒绝使用离线合成行情调仓），请配置 SPARKDATA_API_KEY、导入 BYOD 日线或选用公开白名单标的"
                    ),
                }));
                continue;
            };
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
                    sec_r.limit_pct,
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
            if let Some(last_b) = bars.last() {
                symbol_market.insert(
                    primary_sym.clone(),
                    (
                        nm,
                        last_b.close,
                        last_b.date.get(..10).unwrap_or(&last_b.date).to_owned(),
                    ),
                );
            }
            // 仅对未持仓标的在禁买日跳过写入 raw_target_pct；已持仓标的照常写入以防卖出腿在涨停日误清仓
            if last_sig > 0.0001
                && (!buy_blocked_symbols.contains(&primary_sym)
                    || held_symbols.contains(&primary_sym))
            {
                *raw_target_pct.entry(primary_sym.clone()).or_insert(0.0) += last_sig * quota_pct;
                let tags = symbol_tags.entry(primary_sym).or_default();
                if !tags.contains(&card.name) {
                    tags.push(card.name.clone());
                }
            }
        }
    }

    // 为当前已持有但本轮无活跃信号的仓位尝试刷新真实收盘价，以便估值与按信号平仓
    for pos in &mut positions {
        if !symbol_market.contains_key(&pos.symbol) {
            if let (Some(bars), ds) = fetch_symbol_daily_bars(&state, &pos.symbol, 40, 10).await
                && ds != "synthetic_demo"
                && let Some(last_b) = bars.last()
                && last_b.close > 0.0
            {
                pos.last_price = last_b.close;
                symbol_market.insert(
                    pos.symbol.clone(),
                    (
                        pos.name.clone(),
                        last_b.close,
                        last_b.date.get(..10).unwrap_or(&last_b.date).to_owned(),
                    ),
                );
            }
        } else if let Some((_, px, _)) = symbol_market.get(&pos.symbol)
            && *px > 0.0
        {
            pos.last_price = *px;
        }
    }

    let pos_mv_before: f64 = positions
        .iter()
        .map(|p| p.last_price * p.shares as f64)
        .sum();
    let total_equity_before = (cash + pos_mv_before).max(1.0);
    let account_dd_pct = ((total_equity_before / initial_cap.max(1.0)) - 1.0) * 100.0;

    // 经 TradingConstitution（单票上限、最多持仓只数、最大回撤红线）与 RiskGearConfig 三级熔断联合裁顶
    let single_cap_pct =
        (gear.single_cap_pct as f64).min(constitution.single_position_cap_pct.clamp(5.0, 100.0));
    let max_exposure_pct = gear.max_exposure_pct as f64;
    let max_holdings = constitution.max_holdings.clamp(1, 30);
    let const_dd_limit = -constitution.max_drawdown_limit_pct.abs();
    let l3_triggered = account_dd_pct <= gear.l3_dd_pct || account_dd_pct <= const_dd_limit;
    let l2_triggered = !l3_triggered && account_dd_pct <= gear.l2_dd_pct;
    let l1_triggered = !l3_triggered && !l2_triggered && account_dd_pct <= gear.l1_dd_pct;

    let mut ranked_targets: Vec<(String, f64)> = if l3_triggered {
        Vec::new()
    } else {
        raw_target_pct
            .into_iter()
            .filter(|(_, pct)| *pct > 0.05)
            .map(|(sym, pct)| {
                let mut capped = pct.min(single_cap_pct);
                if l1_triggered {
                    capped *= 0.5;
                }
                (sym, capped)
            })
            .collect()
    };
    ranked_targets.sort_by(|a, b| b.1.partial_cmp(&a.1).unwrap_or(std::cmp::Ordering::Equal));
    ranked_targets.truncate(max_holdings);

    let sum_pct: f64 = ranked_targets.iter().map(|(_, p)| *p).sum();
    if sum_pct > max_exposure_pct && sum_pct > 0.0 {
        let scale = max_exposure_pct / sum_pct;
        for (_, pct) in &mut ranked_targets {
            *pct *= scale;
        }
    }
    let final_target_pct: std::collections::HashMap<String, f64> =
        ranked_targets.into_iter().collect();
    let target_exposure_pct: f64 = final_target_pct.values().sum();

    let today_ymd = symbol_market
        .values()
        .map(|(_, _, dt)| dt.clone())
        .max()
        .unwrap_or_else(now_date);
    let ts = now_iso();
    let lot = profile.lot_size.max(100);
    let comm_rate = (profile.commission_bps / 10_000.0).max(0.0);
    let min_comm = profile.min_commission_yuan.max(0.0);
    let transfer_rate = (profile.transfer_fee_bps / 10_000.0).max(0.0);
    let sell_stamp_rate = (profile.sell_stamp_duty_bps / 10_000.0).max(0.0);

    let mut executed_orders: Vec<ShadowOrder> = Vec::new();
    let mut t1_locked_notes: Vec<String> = Vec::new();

    // 1. 卖出/减仓腿（严格遵守 A 股 T+1 次日解锁与场内 ETF/LOF 免征印花税）
    let mut next_positions: Vec<ShadowPosition> = Vec::new();
    for mut pos in positions.drain(..) {
        let cur_px = pos.last_price.max(0.01);
        let target_pct = final_target_pct.get(&pos.symbol).copied().unwrap_or(0.0);
        let target_val = total_equity_before * (target_pct / 100.0);
        let target_shares = ((target_val / cur_px / lot as f64).floor() as i64) * lot;

        if target_shares < pos.shares {
            let bought_same_day: i64 = if profile.t_plus_one {
                prior_orders
                    .iter()
                    .filter(|o| {
                        o.status == "FILLED"
                            && o.side.eq_ignore_ascii_case("BUY")
                            && normalize_symbol(&o.symbol) == pos.symbol
                            && (normalize_ymd(&o.created_at).as_deref() == Some(today_ymd.as_str())
                                || o.note.contains(&today_ymd))
                    })
                    .map(|o| o.shares.max(0))
                    .sum()
            } else {
                0
            };
            let sellable = if profile.t_plus_one {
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
                let sec_rule = classify_ashare_security(&pos.symbol, &pos.name);
                let gross = sell_shares as f64 * cur_px;
                let comm = (gross * comm_rate).max(min_comm);
                let stamp = if sec_rule.exempt_stamp_duty {
                    0.0
                } else {
                    gross * sell_stamp_rate
                };
                let fee = ((comm + stamp + gross * transfer_rate) * 100.0).round() / 100.0;
                cash = ((cash + (gross - fee).max(0.0)) * 100.0).round() / 100.0;
                pos.shares -= sell_shares;
                pos.updated_at = ts.clone();
                executed_orders.push(ShadowOrder {
                    id: format!("ord_{}", &Uuid::new_v4().simple().to_string()[..8]),
                    created_at: ts.clone(),
                    symbol: pos.symbol.clone(),
                    name: pos.name.clone(),
                    side: "SELL".into(),
                    shares: sell_shares,
                    price: cur_px,
                    fee,
                    status: "FILLED".into(),
                    note: format!(
                        "真信号调仓卖出（基准日 {} · 目标权重 {:.1}% · {}）",
                        today_ymd,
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
        if pos.shares > 0 {
            next_positions.push(pos);
        }
    }

    // 2. 买入/建仓腿（L2 熔断拦截一切新开仓/加仓，严格校验交易宪法黑名单/ST/北交所与 100 股整手资金门槛）
    let mut buy_keys: Vec<String> = final_target_pct.keys().cloned().collect();
    buy_keys.sort();
    if !l2_triggered && !l3_triggered {
        for sym in buy_keys {
            let target_pct = final_target_pct.get(&sym).copied().unwrap_or(0.0);
            let Some((nm, px, bar_dt)) = symbol_market.get(&sym).cloned() else {
                continue;
            };
            if px <= 0.0
                || buy_blocked_symbols.contains(&sym)
                || check_constitution_entry_ban(&sym, &nm, &constitution).is_some()
            {
                continue;
            }
            let cur_shares = next_positions
                .iter()
                .find(|p| p.symbol == sym)
                .map(|p| p.shares)
                .unwrap_or(0);
            let target_val = total_equity_before * (target_pct / 100.0);
            let target_shares = ((target_val / px / lot as f64).floor() as i64) * lot;
            let need = target_shares - cur_shares;
            if need >= lot {
                let per_lot_cost = px * (lot as f64) * (1.0 + comm_rate + transfer_rate);
                let max_affordable_lots =
                    (((cash - min_comm).max(0.0)) / per_lot_cost.max(0.01)).floor() as i64;
                let buy_shares = need.min(max_affordable_lots.max(0) * lot);
                if buy_shares >= lot {
                    let sec_rule = classify_ashare_security(&sym, &nm);
                    let gross = buy_shares as f64 * px;
                    let comm = (gross * comm_rate).max(min_comm);
                    let fee = ((comm + gross * transfer_rate) * 100.0).round() / 100.0;
                    if cash >= gross + fee {
                        cash = ((cash - gross - fee) * 100.0).round() / 100.0;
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
                            pos.last_price = px;
                            pos.strategy_tag = tag;
                            pos.updated_at = ts.clone();
                        } else {
                            next_positions.push(ShadowPosition {
                                symbol: sym.clone(),
                                name: nm.clone(),
                                shares: buy_shares,
                                avg_cost: (((gross + fee) / buy_shares as f64) * 1000.0).round()
                                    / 1000.0,
                                last_price: px,
                                weight_pct: 0.0,
                                strategy_tag: tag,
                                updated_at: ts.clone(),
                            });
                        }
                        executed_orders.push(ShadowOrder {
                            id: format!("ord_{}", &Uuid::new_v4().simple().to_string()[..8]),
                            created_at: ts.clone(),
                            symbol: sym,
                            name: nm,
                            side: "BUY".into(),
                            shares: buy_shares,
                            price: px,
                            fee,
                            status: "FILLED".into(),
                            note: format!(
                                "真信号调仓买入（基准日 {} · {} · {} 股/手 · {}）",
                                bar_dt, gear.name, lot, sec_rule.board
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
    for pos in &mut next_positions {
        pos.weight_pct =
            (((pos.last_price * pos.shares as f64) / total_equity_after.max(1.0)) * 1000.0).round()
                / 10.0;
    }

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
            "已评估 {} 张活跃策略真实信号（目标总敞口 {:.1}% · 跳过 {} 张），当前仓位偏差不足 1 手或无需额外换手{}",
            active_count, target_exposure_pct, skipped_count, extra
        )
    } else {
        format!(
            "已基于真实收盘信号与交易宪法（「{}」目标敞口 {:.1}% · 跳过 {} 张）完成 {} 笔整手调仓",
            gear.name, target_exposure_pct, skipped_count, executed_count
        )
    };

    let next_pos_save = next_positions.clone();
    let exec_ord_save = executed_orders;
    let orders = store_of(&state)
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
            load_json_rows::<ShadowOrder>(
                db,
                "SELECT body_json FROM shadow_orders ORDER BY created_at DESC LIMIT 30",
            )
        })
        .await?;

    Ok(Json(json!({
        "positions": next_positions,
        "orders": orders,
        "cash_yuan": cash,
        "total_equity_yuan": total_equity_after,
        "executed_count": executed_count,
        "skipped_cards": skipped_cards,
        "summary": summary
    })))
}

/// 一键重置本机影子盘账本为个人交易宪法设定的初始本金空白现金态（清空模拟持仓与委托流水）。
pub(super) async fn post_shadow_reset(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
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
            Ok(json!({
                "positions": [],
                "orders": [],
                "cash_yuan": cap,
                "total_equity_yuan": cap,
                "summary": format!("已按交易宪法本金重置影子盘为 ¥{cap:.0} 空白现金账本（0 持仓 · 0 流水）")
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
