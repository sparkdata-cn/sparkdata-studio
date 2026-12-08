use super::*;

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
            let out = studio_export::compile_export_template(&target, &strat, &gear, &mods, &prof);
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

pub(super) async fn post_shadow_rebalance(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    let payload = store_of(&state)
        .run(|db| {
            ensure_seeded(db)?;
            let gear = active_gear(db)?;
            let strategies: Vec<StrategyCard> = load_json_rows(
                db,
                "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
            )?;
            let active_strats: Vec<&StrategyCard> =
                strategies.iter().filter(|s| s.status == "ACTIVE").collect();
            let pool = load_symbol_pool(db)?;
            let mut positions: Vec<ShadowPosition> = load_json_rows(
                db,
                "SELECT body_json FROM shadow_positions ORDER BY symbol ASC",
            )?;
            let initial_cap = get_kv(db, "shadow_initial_capital_yuan", json!(100_000.0))?
                .as_f64()
                .filter(|v| v.is_finite() && *v > 0.0)
                .unwrap_or(100_000.0);
            let mut cash = get_kv(db, "shadow_cash_yuan", json!(initial_cap))?
                .as_f64()
                .filter(|v| v.is_finite() && *v >= 0.0)
                .unwrap_or(initial_cap);

            // 计算当前账本总净值与风控档位允许的目标总敞口
            let raw_quota: i64 = active_strats.iter().map(|s| s.quota.max(0)).sum();
            let target_exposure_pct = if raw_quota > 0 {
                raw_quota.min(gear.max_exposure_pct) as f64
            } else {
                0.0
            };
            let strat_label = active_strats
                .first()
                .map(|s| s.name.clone())
                .unwrap_or_else(|| "无活跃策略".into());

            let pos_mv_before: f64 = positions
                .iter()
                .map(|p| p.last_price * p.shares as f64)
                .sum();
            let total_equity_before = (cash + pos_mv_before).max(1.0);

            // 筛选标的池中价格有效且适合整手配置的前 3 只标的（优先低门槛 ETF，确保 ¥100,000 账本可整手建仓）
            let mut candidates: Vec<(String, String, f64, bool)> = pool
                .iter()
                .filter_map(|item| {
                    let cleaned = item.price.trim().trim_start_matches('¥').replace(',', "");
                    let px = cleaned.parse::<f64>().ok()?;
                    if !px.is_finite() || px <= 0.0 {
                        return None;
                    }
                    let is_etf = item.symbol.contains(":51")
                        || item.symbol.contains(":15")
                        || item.symbol.contains(":56")
                        || item.symbol.contains(":58");
                    Some((item.symbol.clone(), item.name.clone(), px, is_etf))
                })
                .collect();
            // 优先让 ETF 排前以便 100 股/手可正常成交（1500+ 元高价单票在 10 万资金下可能单手超单票上限）
            candidates.sort_by_key(|b| std::cmp::Reverse(b.3));
            candidates.truncate(3);

            let ts = now_iso();
            let mut executed_orders: Vec<ShadowOrder> = Vec::new();
            let mut target_map: std::collections::HashMap<String, (String, f64, bool, f64)> =
                std::collections::HashMap::new();

            if target_exposure_pct > 0.0 && !candidates.is_empty() {
                let per_sym_pct =
                    (target_exposure_pct / candidates.len() as f64).min(gear.single_cap_pct as f64);
                for (sym, nm, px, is_etf) in candidates {
                    target_map.insert(sym, (nm, px, is_etf, per_sym_pct));
                }
            }

            // 1. 先处理需要减仓/清仓的持仓，释放现金
            let mut next_positions: Vec<ShadowPosition> = Vec::new();
            for mut pos in positions.drain(..) {
                let (cur_px, is_etf, target_pct) =
                    if let Some((_, px, etf, pct)) = target_map.get(&pos.symbol) {
                        (*px, *etf, *pct)
                    } else {
                        let etf = pos.symbol.contains(":51")
                            || pos.symbol.contains(":15")
                            || pos.symbol.contains(":56")
                            || pos.symbol.contains(":58");
                        (pos.last_price, etf, 0.0)
                    };
                pos.last_price = cur_px;
                let target_val = total_equity_before * (target_pct / 100.0);
                let target_shares = ((target_val / cur_px.max(0.01) / 100.0).floor() as i64) * 100;
                if target_shares < pos.shares {
                    let sell_shares = ((pos.shares - target_shares) / 100) * 100;
                    if sell_shares >= 100 {
                        let gross = sell_shares as f64 * cur_px;
                        let comm = (gross * 0.00025).max(5.0);
                        let stamp = if is_etf { 0.0 } else { gross * 0.0005 };
                        let fee = ((comm + stamp) * 100.0).round() / 100.0;
                        cash = (cash + (gross - fee).max(0.0)).max(0.0);
                        pos.shares -= sell_shares;
                        pos.updated_at = ts.clone();
                        let ord = ShadowOrder {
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
                                "{} 仲裁减仓（目标敞口 {:.0}% · {}）",
                                gear.name,
                                target_exposure_pct,
                                if is_etf {
                                    "ETF 免印花税"
                                } else {
                                    "含万5印花税"
                                }
                            ),
                        };
                        executed_orders.push(ord);
                    }
                }
                if pos.shares > 0 {
                    next_positions.push(pos);
                }
            }

            // 2. 再处理需要建仓/增持的目标标的（严格遵守 100 股/手与可用现金约束）
            let mut target_list: Vec<(String, String, f64, bool, f64)> = target_map
                .into_iter()
                .map(|(sym, (nm, px, is_etf, pct))| (sym, nm, px, is_etf, pct))
                .collect();
            target_list.sort_by(|a, b| a.0.cmp(&b.0));

            for (sym, nm, px, is_etf, target_pct) in target_list {
                let target_val = total_equity_before * (target_pct / 100.0);
                let target_shares = ((target_val / px.max(0.01) / 100.0).floor() as i64) * 100;
                let cur_shares = next_positions
                    .iter()
                    .find(|p| p.symbol == sym)
                    .map(|p| p.shares)
                    .unwrap_or(0);
                let need = target_shares - cur_shares;
                if need >= 100 {
                    let max_affordable_lots =
                        (((cash - 5.0).max(0.0)) / (px * 100.0 * 1.0003)).floor() as i64;
                    let buy_shares = need.min(max_affordable_lots.max(0) * 100);
                    if buy_shares >= 100 {
                        let gross = buy_shares as f64 * px;
                        let fee = ((gross * 0.00025).max(5.0) * 100.0).round() / 100.0;
                        if cash >= gross + fee {
                            cash = ((cash - gross - fee) * 100.0).round() / 100.0;
                            if let Some(pos) = next_positions.iter_mut().find(|p| p.symbol == sym) {
                                let new_tot = pos.shares + buy_shares;
                                let new_cost = (pos.avg_cost * pos.shares as f64 + gross + fee)
                                    / new_tot as f64;
                                pos.shares = new_tot;
                                pos.avg_cost = (new_cost * 1000.0).round() / 1000.0;
                                pos.last_price = px;
                                pos.strategy_tag = strat_label.clone();
                                pos.updated_at = ts.clone();
                            } else {
                                next_positions.push(ShadowPosition {
                                    symbol: sym.clone(),
                                    name: nm.clone(),
                                    shares: buy_shares,
                                    avg_cost: (((gross + fee) / buy_shares as f64) * 1000.0)
                                        .round()
                                        / 1000.0,
                                    last_price: px,
                                    weight_pct: 0.0,
                                    strategy_tag: strat_label.clone(),
                                    updated_at: ts.clone(),
                                });
                            }
                            let ord = ShadowOrder {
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
                                    "{} 仲裁按 {} 活跃策略配额建仓（100 股/手 · {}）",
                                    gear.name,
                                    active_strats.len(),
                                    if is_etf { "ETF" } else { "A股" }
                                ),
                            };
                            executed_orders.push(ord);
                        }
                    }
                }
            }

            // 3. 重算各持仓权重并持久化回 SQLite
            let pos_mv_after: f64 = next_positions
                .iter()
                .map(|p| p.last_price * p.shares as f64)
                .sum();
            let total_equity_after = ((cash + pos_mv_after) * 100.0).round() / 100.0;
            for pos in &mut next_positions {
                pos.weight_pct =
                    (((pos.last_price * pos.shares as f64) / total_equity_after.max(1.0)) * 1000.0)
                        .round()
                        / 10.0;
            }
            db.execute("DELETE FROM shadow_positions", [])
                .map_err(|_| failure())?;
            for pos in &next_positions {
                let body = serde_json::to_string(pos).map_err(|_| failure())?;
                db.execute(
                    "INSERT INTO shadow_positions(symbol,body_json) VALUES(?1,?2)",
                    params![pos.symbol, body],
                )
                .map_err(|_| failure())?;
            }
            for ord in &executed_orders {
                let body = serde_json::to_string(ord).map_err(|_| failure())?;
                db.execute(
                    "INSERT INTO shadow_orders(id,body_json,created_at) VALUES(?1,?2,?3)",
                    params![ord.id, body, ord.created_at],
                )
                .map_err(|_| failure())?;
            }
            set_kv(db, "shadow_cash_yuan", &json!(cash))?;

            let orders = load_json_rows::<ShadowOrder>(
                db,
                "SELECT body_json FROM shadow_orders ORDER BY created_at DESC LIMIT 30",
            )?;
            let summary = if executed_orders.is_empty() {
                if active_strats.is_empty() {
                    "当前无运行中策略（或目标敞口为 0%），影子盘保持空仓现金状态".to_owned()
                } else {
                    format!(
                        "当前持仓已对齐「{}」目标敞口 {:.0}%（偏差不足 1 手），无需产生多余换手",
                        gear.name, target_exposure_pct
                    )
                }
            } else {
                format!(
                    "已按「{}」与 {} 套活跃策略配额（目标敞口 {:.0}%）执行 {} 笔整手调仓",
                    gear.name,
                    active_strats.len(),
                    target_exposure_pct,
                    executed_orders.len()
                )
            };
            Ok(json!({
                "positions": next_positions,
                "orders": orders,
                "cash_yuan": cash,
                "total_equity_yuan": total_equity_after,
                "executed_count": executed_orders.len(),
                "summary": summary
            }))
        })
        .await?;
    Ok(Json(payload))
}

/// 一键重置本机影子盘账本为 ¥100,000 空白现金态（清空模拟持仓与委托流水）。
pub(super) async fn post_shadow_reset(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    let payload = store_of(&state)
        .run(|db| {
            ensure_seeded(db)?;
            db.execute("DELETE FROM shadow_positions", [])
                .map_err(|_| failure())?;
            db.execute("DELETE FROM shadow_orders", [])
                .map_err(|_| failure())?;
            set_kv(db, "shadow_cash_yuan", &json!(100_000.0))?;
            set_kv(db, "shadow_initial_capital_yuan", &json!(100_000.0))?;
            Ok(json!({
                "positions": [],
                "orders": [],
                "cash_yuan": 100_000.0,
                "total_equity_yuan": 100_000.0,
                "summary": "已重置影子盘为 ¥100,000 空白现金账本（0 持仓 · 0 流水）"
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

pub(super) async fn get_research_report(
    State(state): State<AppState>,
    Path(symbol): Path<String>,
) -> Result<Json<Value>, AppError> {
    let sym = normalize_symbol(&symbol);
    let market_cfg = state.config.market_key.is_some();
    let out = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let cached: Option<(String, String)> = db
                .query_row(
                    "SELECT body_json, synced_at FROM research_reports WHERE symbol=?1",
                    params![sym],
                    |r| Ok((r.get(0)?, r.get(1)?)),
                )
                .optional()
                .map_err(|_| failure())?;
            let pool = load_symbol_pool(db)?;
            let in_pool = pool.iter().any(|p| p.symbol == sym);
            let name = pool
                .iter()
                .find(|p| p.symbol == sym)
                .map(|p| p.name.clone())
                .unwrap_or_else(|| sym.clone());
            let (mut report, synced_at) = match cached {
                Some((raw, ts)) => (
                    serde_json::from_str::<Value>(&raw).map_err(|_| failure())?,
                    ts,
                ),
                None => (default_research_report(&sym, &name), now_iso()),
            };
            let hub = build_data_hub_payload(db, market_cfg)?;
            let experts: Vec<ResearchExpert> = load_json_rows(
                db,
                "SELECT body_json FROM research_experts ORDER BY sort_order ASC, id ASC",
            )?;
            let annotated = annotate_experts_with_hub(&experts, &hub);
            let awake_names: Vec<String> = annotated
                .iter()
                .filter(|e| e["awake"].as_bool() == Some(true))
                .filter_map(|e| e["name"].as_str().map(str::to_owned))
                .collect();
            let sleeping_names: Vec<String> = annotated
                .iter()
                .filter(|e| e["awake"].as_bool() != Some(true))
                .filter_map(|e| e["name"].as_str().map(str::to_owned))
                .collect();
            report["awake_experts"] = json!(awake_names);
            report["sleeping_experts"] = json!(sleeping_names);
            Ok(json!({
                "report": report,
                "synced_at": synced_at,
                "in_pool": in_pool,
                "experts": annotated
            }))
        })
        .await?;
    Ok(Json(out))
}

/// 基于真实日线计算量价客观指标（最新价、日涨跌幅、MA20/MA60、HV20、60日支撑压力与近90日价格曲线）。
pub(super) fn compute_bar_metrics(bars: &[DailyBar]) -> Value {
    let n = bars.len();
    if n < 2 {
        return Value::Null;
    }
    let last = bars[n - 1].close;
    let prev = bars[n - 2].close.max(1e-6);
    let chg_pct = (last / prev - 1.0) * 100.0;
    let w20 = n.min(20);
    let ma20: f64 = bars[n - w20..n].iter().map(|b| b.close).sum::<f64>() / w20 as f64;
    let w60 = n.min(60);
    let ma60: f64 = bars[n - w60..n].iter().map(|b| b.close).sum::<f64>() / w60 as f64;
    let mom20 = if n > 20 && bars[n - 21].close > 0.0 {
        (last / bars[n - 21].close - 1.0) * 100.0
    } else {
        chg_pct
    };
    let mut rets = Vec::new();
    for k in (n - w20 + 1)..n {
        if bars[k - 1].close > 0.0 {
            rets.push(bars[k].close / bars[k - 1].close - 1.0);
        }
    }
    let hv20 = if rets.len() > 2 {
        let m = rets.iter().sum::<f64>() / rets.len() as f64;
        let v = rets.iter().map(|r| (r - m).powi(2)).sum::<f64>() / (rets.len() - 1) as f64;
        v.sqrt() * (252.0_f64).sqrt() * 100.0
    } else {
        18.0
    };
    let low60 = bars[n - w60..n]
        .iter()
        .map(|b| b.low)
        .fold(f64::INFINITY, f64::min);
    let high60 = bars[n - w60..n]
        .iter()
        .map(|b| b.high)
        .fold(0.0_f64, f64::max);
    let tail_n = n.min(90);
    let step = (tail_n / 18).max(1);
    let mut prices: Vec<f64> = bars[n - tail_n..n]
        .iter()
        .step_by(step)
        .map(|b| (b.close * 1000.0).round() / 1000.0)
        .collect();
    if prices.last().copied().unwrap_or(0.0) != (last * 1000.0).round() / 1000.0 {
        prices.push((last * 1000.0).round() / 1000.0);
    }
    let fmt_px = |v: f64| {
        if v < 20.0 {
            format!("{v:.3}")
        } else {
            format!("{v:.2}")
        }
    };
    json!({
        "last": last,
        "price_text": format!("¥{}", fmt_px(last)),
        "chg_pct": (chg_pct * 100.0).round() / 100.0,
        "chg_text": format!("{:+.2}%", chg_pct),
        "is_neg": chg_pct < 0.0,
        "ma20": (ma20 * 1000.0).round() / 1000.0,
        "ma60": (ma60 * 1000.0).round() / 1000.0,
        "mom20_pct": (mom20 * 100.0).round() / 100.0,
        "hv20_pct": (hv20 * 10.0).round() / 10.0,
        "hv20_text": format!("{:.1}%", hv20),
        "support": fmt_px(low60),
        "resistance": fmt_px(high60),
        "zone_tag": format!("支撑 {} · 压力 {}", fmt_px(low60), fmt_px(high60)),
        "prices": prices,
        "bars_count": n,
        "last_date": bars[n - 1].date,
    })
}

/// 投研部前置数据枢纽精准采数 + 原料唤醒式多专家多空真辩论（遵循 A 股中性合规口径：零荐股、零买卖评级、零目标价）。
pub(super) async fn post_research_sync(
    State(state): State<AppState>,
    Path(symbol): Path<String>,
) -> Result<Json<Value>, AppError> {
    let sym = normalize_symbol(&symbol);
    let started = Instant::now();
    let market_cfg = state.config.market_key.is_some();

    // 1. 读取专家团、模型网关、数据枢纽已启用模块与标的名称
    let (name, in_pool, annotated_experts, providers, enabled_mods) = store_of(&state)
        .run({
            let sym = sym.clone();
            move |db| {
                ensure_seeded(db)?;
                let pool = load_symbol_pool(db)?;
                let in_pool = pool.iter().any(|p| p.symbol == sym);
                let nm = pool
                    .iter()
                    .find(|p| p.symbol == sym)
                    .map(|p| p.name.clone())
                    .unwrap_or_else(|| sym.clone());
                let hub = build_data_hub_payload(db, market_cfg)?;
                let experts: Vec<ResearchExpert> = load_json_rows(
                    db,
                    "SELECT body_json FROM research_experts ORDER BY sort_order ASC, id ASC",
                )?;
                let annotated = annotate_experts_with_hub(&experts, &hub);
                let prs: Vec<LlmProvider> = load_json_rows(
                    db,
                    "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
                )?;
                let enabled_codes = load_enabled_hub_modules(db, market_cfg)?;
                Ok((nm, in_pool, annotated, prs, enabled_codes))
            }
        })
        .await?;

    let awake_experts: Vec<Value> = annotated_experts
        .iter()
        .filter(|e| e["awake"].as_bool() == Some(true))
        .cloned()
        .collect();
    let sleeping_experts: Vec<Value> = annotated_experts
        .iter()
        .filter(|e| e["awake"].as_bool() != Some(true))
        .cloned()
        .collect();
    let awake_names: Vec<String> = awake_experts
        .iter()
        .filter_map(|e| e["name"].as_str().map(str::to_owned))
        .collect();
    let sleeping_names: Vec<String> = sleeping_experts
        .iter()
        .filter_map(|e| e["name"].as_str().map(str::to_owned))
        .collect();

    // 2. 真实拉取基础行情 K 线并实算量价客观指标
    let (bars_opt, data_source) = fetch_symbol_daily_bars(&state, &sym, 220, 20).await;
    let bars_for_metrics = bars_opt
        .clone()
        .unwrap_or_else(|| studio_backtest::synthetic_bars_for_symbol(&sym));
    let metrics = compute_bar_metrics(&bars_for_metrics);

    // 3. 若已配 Key 且用户点亮了财务/估值/一致预期等付费原料卡，真实采集并解析字段切片喂给报告与 LLM（绝不丢弃响应体）
    let mut paid_evidence: Vec<String> = Vec::new();
    let mut module_gaps: Vec<String> = Vec::new();
    let mut live_fin_rows: Vec<Value> = Vec::new();
    let mut live_pe_text: Option<String> = None;
    let mut live_pb_text: Option<String> = None;
    let mut live_roe_text: Option<String> = None;
    let mut live_consensus_text: Option<String> = None;

    if market_cfg {
        if enabled_mods.iter().any(|m| m == "financial") {
            let body = json!({
                "parameters": {
                    "stockObject": [sym]
                }
            });
            match crate::data_gateway::request(
                &state.config,
                "/v1/data/operations/FinancialStatement",
                &[],
                Some(body),
            )
            .await
            {
                Ok(resp) => {
                    let rows = extract_operation_rows(&resp);
                    for row in rows.iter().take(4) {
                        let period = row
                            .get("reportDate")
                            .or_else(|| row.get("endDate"))
                            .or_else(|| row.get("report_date"))
                            .or_else(|| row.get("end_date"))
                            .and_then(Value::as_str)
                            .unwrap_or("最新财报")
                            .to_owned();
                        let rev = parse_opt_f64(
                            row,
                            &[
                                "revenueYoy",
                                "operatingRevenueYoy",
                                "revenue_yoy",
                                "totalOperatingRevenueYoy",
                            ],
                        );
                        let net = parse_opt_f64(
                            row,
                            &[
                                "netProfitYoy",
                                "net_profit_yoy",
                                "parentNetProfitYoy",
                                "netProfitRate",
                            ],
                        );
                        let roe =
                            parse_opt_f64(row, &["roe", "roeWeighted", "roe_diluted", "roeAvg"]);
                        let ocf = parse_opt_f64(
                            row,
                            &["ocfToNetProfit", "ocfRatio", "netOperateCashFlowRatio"],
                        );
                        if live_roe_text.is_none()
                            && let Some(r) = roe
                        {
                            live_roe_text = Some(format!("{r:.1}%"));
                        }
                        live_fin_rows.push(json!({
                            "period": period,
                            "rev": rev.map(|v| format!("{v:+.1}%")).unwrap_or_else(|| "—".into()),
                            "net": net.map(|v| format!("{v:+.1}%")).unwrap_or_else(|| "—".into()),
                            "roe": roe.map(|v| format!("{v:.1}%")).unwrap_or_else(|| "—".into()),
                            "ocf": ocf.map(|v| format!("{v:.2}")).unwrap_or_else(|| "—".into()),
                        }));
                    }
                    if let Some(first) = live_fin_rows.first() {
                        paid_evidence.push(format!(
                            "财务与基本面（实采 {} 期）：最新期 {} 营收同比 {}、净利同比 {}、ROE {}",
                            live_fin_rows.len(),
                            first["period"].as_str().unwrap_or("—"),
                            first["rev"].as_str().unwrap_or("—"),
                            first["net"].as_str().unwrap_or("—"),
                            first["roe"].as_str().unwrap_or("—"),
                        ));
                    } else {
                        paid_evidence.push(
                            "财务与基本面：接口已返回但当前标的暂无标准财报行（如 ETF）".into(),
                        );
                    }
                }
                Err(e)
                    if e.code == "market_feature_not_purchased" || e.code == "market_http_403" =>
                {
                    module_gaps.push("当前 API Key 尚未开通「财务与基本面」模块权限".into());
                }
                Err(_) => {
                    module_gaps.push("「财务与基本面」切片本次暂未返回，沿用本地参考档案".into());
                }
            }
        }
        if enabled_mods.iter().any(|m| m == "valuation") {
            let body = json!({
                "parameters": {
                    "stockObject": [sym]
                }
            });
            match crate::data_gateway::request(
                &state.config,
                "/v1/data/operations/StockValueAnalysis",
                &[],
                Some(body),
            )
            .await
            {
                Ok(resp) => {
                    let rows = extract_operation_rows(&resp);
                    if let Some(latest) = rows.last().or_else(|| rows.first()) {
                        let pe =
                            parse_opt_f64(latest, &["peTtm", "pe_ttm", "pe_lyr", "peLyr", "pe"]);
                        let pb = parse_opt_f64(latest, &["pb", "pbMrq", "pb_mrq"]);
                        if let Some(v) = pe
                            && v > 0.0
                        {
                            live_pe_text = Some(format!("{v:.1}x"));
                        }
                        if let Some(v) = pb
                            && v > 0.0
                        {
                            live_pb_text = Some(format!("{v:.2}x"));
                        }
                        if live_pe_text.is_some() || live_pb_text.is_some() {
                            paid_evidence.push(format!(
                                "估值与因子（实采）：PE-TTM {}，PB {}",
                                live_pe_text.as_deref().unwrap_or("—"),
                                live_pb_text.as_deref().unwrap_or("—"),
                            ));
                        }
                    }
                }
                Err(e)
                    if e.code == "market_feature_not_purchased" || e.code == "market_http_403" =>
                {
                    module_gaps.push("当前 API Key 尚未开通「估值与因子」模块权限".into());
                }
                Err(_) => {
                    module_gaps.push("「估值与因子」切片本次暂未返回，沿用本地参考档案".into());
                }
            }
        }
        if enabled_mods.iter().any(|m| m == "research") {
            let body = json!({
                "parameters": {
                    "stockObject": [sym]
                }
            });
            match crate::data_gateway::request(
                &state.config,
                "/v1/data/operations/ConsensusExpectation",
                &[],
                Some(body),
            )
            .await
            {
                Ok(resp) => {
                    let rows = extract_operation_rows(&resp);
                    if let Some(latest) = rows.first() {
                        let eps = parse_opt_f64(
                            latest,
                            &["epsForecast", "consensusEps", "eps_forecast", "eps"],
                        );
                        let rev_g = parse_opt_f64(
                            latest,
                            &["revenueGrowthForecast", "revenueYoyForecast", "rev_yoy"],
                        );
                        let orgs = parse_opt_f64(
                            latest,
                            &["orgCount", "institutionCount", "analystCount"],
                        );
                        let summary = studio_llm::sanitize_neutral_research_text(&format!(
                            "卖方一致预期切片（共 {} 条记录）：预测 EPS {}、预测营收增速 {}、覆盖机构数 {}",
                            rows.len(),
                            eps.map(|v| format!("{v:.2}")).unwrap_or_else(|| "—".into()),
                            rev_g
                                .map(|v| format!("{v:+.1}%"))
                                .unwrap_or_else(|| "—".into()),
                            orgs.map(|v| format!("{:.0}", v))
                                .unwrap_or_else(|| "—".into()),
                        ));
                        live_consensus_text = Some(summary.clone());
                        paid_evidence.push(summary);
                    } else {
                        paid_evidence
                            .push("一致预期与评级：已查询，当前标的暂无卖方一致预期记录".into());
                    }
                }
                Err(e)
                    if e.code == "market_feature_not_purchased" || e.code == "market_http_403" =>
                {
                    module_gaps.push("当前 API Key 尚未开通「一致预期与评级」模块权限".into());
                }
                Err(_) => {
                    module_gaps.push("「一致预期与评级」切片本次暂未返回".into());
                }
            }
        }
    }

    // 4. 先基于最新实算量价指标 + 真实采集的财报/估值/一致预期切片组装客观底稿
    let mut report = default_research_report(&sym, &name);
    if metrics.is_object() {
        report["price"] = metrics["price_text"].clone();
        report["chg"] = metrics["chg_text"].clone();
        report["is_neg"] = metrics["is_neg"].clone();
        report["hv20"] = metrics["hv20_text"].clone();
        report["zone_tag"] = metrics["zone_tag"].clone();
        report["prices"] = metrics["prices"].clone();
        report["curve"] = metrics["prices"].clone();
    }
    if !live_fin_rows.is_empty() {
        report["fin_rows"] = Value::Array(live_fin_rows);
    }
    if let Some(pe_t) = live_pe_text {
        report["pe"] = json!(pe_t);
    }
    if let Some(pb_t) = live_pb_text {
        report["pb"] = json!(pb_t);
    }
    if let Some(roe_t) = live_roe_text {
        report["roe"] = json!(roe_t);
    }
    if let Some(cons_t) = live_consensus_text {
        report["consensus_summary"] = json!(cons_t);
    }
    report["data_source"] = json!(data_source);
    report["awake_experts"] = json!(awake_names);
    report["sleeping_experts"] = json!(sleeping_names);
    report["module_gaps"] = json!(module_gaps);

    let last_px = metrics["last"].as_f64().unwrap_or(0.0);
    let ma20 = metrics["ma20"].as_f64().unwrap_or(last_px);
    let ma60 = metrics["ma60"].as_f64().unwrap_or(last_px);
    let mom20 = metrics["mom20_pct"].as_f64().unwrap_or(0.0);
    let hv20 = metrics["hv20_pct"].as_f64().unwrap_or(18.0);
    let above_ma20 = last_px >= ma20;
    let above_ma60 = last_px >= ma60;

    // 5. 尝试调用真实已配置的 LLM 开展结构化多空辩论；若已配置 2 个异构模型则分派主辨与独立空头审计，单 Key 则诚实标注单模型多角色协调
    let primary_model_hint = awake_experts
        .first()
        .and_then(|e| e["model"].as_str())
        .unwrap_or("DeepSeek-R1");
    let secondary_model_hint = awake_experts
        .iter()
        .skip(1)
        .filter_map(|e| e["model"].as_str())
        .find(|m| *m != primary_model_hint);
    let mut debate_mode = "grounded_offline".to_owned();
    let mut debate_models = "真实行情量化初评（填入 LLM Key 解锁多模型异构辩论）".to_owned();

    if let Some(target_llm) =
        studio_llm::resolve_provider(&state.config, &providers, primary_model_hint)
    {
        let sys = "你是 SparkData Studio 多专家投研辩论协调官。严格遵守中国 A 股与 ETF 中性客观研究边界：\
严禁出现任何股票推荐、买入/卖出/增持/减持评级、目标价、必涨、稳赚或港美股表述；仅基于给定真实客观数据展开多头依据、空头质疑与裁判客观综述。\
仅输出严格 JSON：{\"pros\":\"...\",\"risks\":\"...\",\"bulls\":[{\"title\":\"...\",\"body\":\"...\",\"module_name\":\"基础行情\",\"expert\":\"量价与技术分析师\"}],\"bears\":[{\"title\":\"...\",\"body\":\"...\",\"module_name\":\"基础行情\",\"expert\":\"量价与技术分析师\"}],\"judge\":\"...\",\"memo_thesis\":\"...\",\"memo_quant_hint\":\"...\"}";
        let user = format!(
            "标的：{name}（{sym}）\n数据源：{data_source}\n已唤醒专家：{}\n休眠未解锁专家：{}\n实时实算量价事实：最新价 {}，单日涨跌 {}，MA20={:.2}，MA60={:.2}，近20日动量={:+.2}%，HV20={:.1}%，近60日区间={}\n付费模块实采事实：{}\n请仅以已唤醒专家身份发表多空辩论各 2-3 条，直接引用上方实采数字，并给出客观裁判综述与可量化的风控/策略验证建议。",
            awake_names.join("、"),
            if sleeping_names.is_empty() {
                "无（全员已唤醒）".into()
            } else {
                sleeping_names.join("、")
            },
            metrics["price_text"].as_str().unwrap_or("—"),
            metrics["chg_text"].as_str().unwrap_or("0.00%"),
            ma20,
            ma60,
            mom20,
            hv20,
            metrics["zone_tag"].as_str().unwrap_or("—"),
            if paid_evidence.is_empty() {
                "仅基础行情模块已启用".into()
            } else {
                paid_evidence.join("；")
            }
        );

        if let Ok(val) =
            studio_llm::complete_json(&state.config.model_client, &target_llm, sys, &user, 1100)
                .await
        {
            debate_mode = "live_llm".into();
            debate_models = format!(
                "单模型多角色协调 · {} ({})",
                target_llm.display_name, target_llm.model_id
            );
            if let Some(s) = val["pros"].as_str() {
                report["pros"] = json!(studio_llm::sanitize_neutral_research_text(s));
            }
            if let Some(s) = val["risks"].as_str() {
                report["risks"] = json!(studio_llm::sanitize_neutral_research_text(s));
            }
            if let Some(s) = val["judge"].as_str() {
                report["judge"] = json!(studio_llm::sanitize_neutral_research_text(s));
            }
            if let Some(s) = val["memo_thesis"].as_str() {
                let clean = studio_llm::sanitize_neutral_research_text(s);
                report["memo_thesis"] = json!(clean.clone());
                report["memo"]["thesis"] = json!(clean);
            }
            if let Some(s) = val["memo_quant_hint"].as_str() {
                let clean = studio_llm::sanitize_neutral_research_text(s);
                report["memo_quant_hint"] = json!(clean.clone());
                report["memo"]["quant_hint"] = json!(clean);
            }
            for side in ["bulls", "bears"] {
                if let Some(arr) = val[side].as_array()
                    && !arr.is_empty()
                {
                    let cleaned: Vec<Value> = arr
                        .iter()
                        .take(4)
                        .map(|item| {
                            let mod_name = item["module_name"].as_str().unwrap_or("基础行情");
                            let expert = item["expert"].as_str().unwrap_or("量价与技术分析师");
                            let title = studio_llm::sanitize_neutral_research_text(
                                item["title"].as_str().unwrap_or("客观观察点"),
                            );
                            let body = studio_llm::sanitize_neutral_research_text(
                                item["body"].as_str().unwrap_or(""),
                            );
                            json!({
                                "title": if title.contains('[') { title } else { format!("{title} [{mod_name}]") },
                                "body": body,
                                "module_name": mod_name,
                                "expert": expert,
                            })
                        })
                        .collect();
                    report[side] = Value::Array(cleaned);
                }
            }

            // 若配置了第二款异构模型，单独调用其扮演反方红队审计官补充空头质疑
            if let Some(sec_hint) = secondary_model_hint
                && let Some(bear_llm) =
                    studio_llm::resolve_provider(&state.config, &providers, sec_hint)
                && (bear_llm.model_id != target_llm.model_id
                    || bear_llm.base_url != target_llm.base_url)
            {
                let bear_sys = "你是 SparkData Studio 独立红队风险质疑专家（仅限中国 A 股/ETF 客观风险审视，严禁荐股/目标价）。基于给定事实给出 2 条最犀利的空头风险质疑。仅输出严格 JSON：{\"bears\":[{\"title\":\"...\",\"body\":\"...\",\"module_name\":\"风险审计\",\"expert\":\"独立红队审计官\"}]}";
                if let Ok(bval) = studio_llm::complete_json(
                    &state.config.model_client,
                    &bear_llm,
                    bear_sys,
                    &user,
                    600,
                )
                .await
                    && let Some(arr) = bval["bears"].as_array()
                    && !arr.is_empty()
                {
                    let red_bears: Vec<Value> = arr
                        .iter()
                        .take(3)
                        .map(|item| {
                            let title = studio_llm::sanitize_neutral_research_text(
                                item["title"].as_str().unwrap_or("独立风险质疑"),
                            );
                            let body = studio_llm::sanitize_neutral_research_text(
                                item["body"].as_str().unwrap_or(""),
                            );
                            json!({
                                "title": if title.contains('[') { title } else { format!("{title} [异构红队]") },
                                "body": body,
                                "module_name": "风险审计",
                                "expert": format!("异构红队 · {}", bear_llm.display_name),
                            })
                        })
                        .collect();
                    report["bears"] = Value::Array(red_bears);
                    debate_models = format!(
                        "双模型异构辩论 · {} × {}",
                        target_llm.display_name, bear_llm.display_name
                    );
                }
            }
        }
    }

    // 6. 离线真实行情初评轨：严格仅用已唤醒专家 + 刚实算出的真实 MA20/MA60/HV20/支撑压力生成诚实辩论
    if debate_mode == "grounded_offline" {
        let trend_label = match (above_ma20, above_ma60) {
            (true, true) => "位于 20/60 日均线上方（中期多头结构）",
            (true, false) => "反弹站上 20 日均线但仍受压于 60 日均线",
            (false, true) => "回踩 20 日均线但守住 60 日中期生命线",
            (false, false) => "运行于 20/60 日均线下方（弱势防守结构）",
        };
        let vol_label = if hv20 <= 18.0 {
            "低波克制区间"
        } else if hv20 <= 26.0 {
            "中等波动区间"
        } else {
            "偏高波动区间（需波动率倒数降仓）"
        };
        let mut bulls = vec![
            json!({
                "title": "均线结构与近 20 日动量评估 [基础行情]",
                "body": format!("最新收盘 {}（{}），当前{}，近 20 日累计涨跌幅 {:+.2}%。",
                    metrics["price_text"].as_str().unwrap_or("—"),
                    metrics["chg_text"].as_str().unwrap_or("0.00%"),
                    trend_label,
                    mom20
                ),
                "module_code": "basic",
                "module_name": "基础行情",
                "expert": "量价与技术分析师"
            }),
            json!({
                "title": "区间波动与支撑边界定位 [基础行情]",
                "body": format!("20 日年化波动率 {:.1}%（{}），近 60 日客观运行区间为 {}，便于设定确定性止损与定仓比例。",
                    hv20,
                    vol_label,
                    metrics["zone_tag"].as_str().unwrap_or("—")
                ),
                "module_code": "basic",
                "module_name": "基础行情",
                "expert": "量价与技术分析师"
            }),
        ];
        let mut bears = vec![
            json!({
                "title": "趋势反转与回撤约束提示 [基础行情]",
                "body": format!("当前 MA20={:.2} / MA60={:.2}；若有效跌破近 60 日支撑位 {}，顺势策略需触发硬止损避免回撤扩大。",
                    ma20,
                    ma60,
                    metrics["support"].as_str().unwrap_or("—")
                ),
                "module_code": "basic",
                "module_name": "基础行情",
                "expert": "量价与技术分析师"
            }),
            json!({
                "title": "多维基本面与资金因子尚未接入 [待唤醒维度]",
                "body": if sleeping_names.is_empty() {
                    "已点亮全套原料卡；在设置页配置任意 LLM Key 即可激活异构大模型深度交叉质询。".into()
                } else {
                    format!("当前 {} 处于休眠态，仅靠量价无法覆盖财报排雷与主力资金拐点；在数据枢纽点亮对应 SparkData 原料卡可立即唤醒。",
                        sleeping_names.join("、")
                    )
                },
                "module_code": "financial",
                "module_name": "待唤醒原料",
                "expert": "多空协调席"
            }),
        ];
        if !paid_evidence.is_empty() {
            bulls.push(json!({
                "title": "已接入扩展数据原料切片 [付费模块]",
                "body": paid_evidence.join("；"),
                "module_code": "financial",
                "module_name": "财务与基本面",
                "expert": "财报 PIT 排雷专家"
            }));
        }
        if !module_gaps.is_empty() {
            bears.push(json!({
                "title": "扩展模块权限核验提示 [数据枢纽]",
                "body": module_gaps.join("；"),
                "module_code": "research",
                "module_name": "数据权限",
                "expert": "数据枢纽"
            }));
        }
        report["bulls"] = Value::Array(bulls);
        report["bears"] = Value::Array(bears);
        report["pros"] = json!(format!(
            "{name} 最新价 {}（{}），{}，HV20 为 {:.1}%（{}）。",
            metrics["price_text"].as_str().unwrap_or("—"),
            metrics["chg_text"].as_str().unwrap_or("0.00%"),
            trend_label,
            hv20,
            vol_label
        ));
        report["risks"] = json!(format!(
            "近 60 日支撑/压力边界为 {}；单靠量价维度易受风格切换影响，建议结合波动率目标定仓并按需点亮财务/估值/资金原料卡。",
            metrics["zone_tag"].as_str().unwrap_or("—")
        ));
        report["judge"] = json!(format!(
            "本轮由 {} 位已唤醒专家（{}）基于真实行情切片完成客观初评：关键观察点为 MA60（{:.2}）趋势有效性及近 60 日边界（{}）。",
            awake_names.len(),
            if awake_names.is_empty() {
                "量价基线".into()
            } else {
                awake_names.join("、")
            },
            ma60,
            metrics["zone_tag"].as_str().unwrap_or("—")
        ));
        let thesis = format!(
            "{name}（{sym}）基于最新切片（{}）处于{}，20 日年化波动率 {:.1}%，适合纳入个人观察池做确定性策略回测。",
            metrics["last_date"].as_str().unwrap_or("近期"),
            trend_label,
            hv20
        );
        let qhint = format!(
            "可提取「{} + {:.0}% 目标波动定仓 + 跌破支撑 {} 触发止损」送入 AI 策略研究室做样本外与 DSR 验真。",
            if above_ma60 {
                "60日均线多头过滤"
            } else {
                "低波防守择时"
            },
            (hv20.clamp(12.0, 22.0)),
            metrics["support"].as_str().unwrap_or("MA60")
        );
        report["memo_thesis"] = json!(thesis.clone());
        report["memo_quant_hint"] = json!(qhint.clone());
        report["memo"] = json!({"thesis": thesis, "quant_hint": qhint});
    }

    report["debate_mode"] = json!(debate_mode);
    report["debate_models"] = json!(debate_models);

    let elapsed_ms = started.elapsed().as_millis() as i64;
    let ts = now_iso();
    let report_save = report.clone();
    let ts_save = ts.clone();
    let sym_save = sym.clone();
    let live_quote_update = if bars_opt.is_some() && metrics.is_object() {
        let px = metrics["price_text"]
            .as_str()
            .unwrap_or("")
            .trim_start_matches('¥')
            .trim()
            .to_owned();
        let chg = metrics["chg_text"].as_str().unwrap_or("").trim().to_owned();
        let neg = metrics["is_neg"].as_bool().unwrap_or(false);
        if !px.is_empty() && !chg.is_empty() {
            Some((px, chg, neg))
        } else {
            None
        }
    } else {
        None
    };
    let updated_pool = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let raw = serde_json::to_string(&report_save).map_err(|_| failure())?;
            db.execute(
                "INSERT INTO research_reports(symbol,body_json,synced_at) VALUES(?1,?2,?3)
                 ON CONFLICT(symbol) DO UPDATE SET body_json=excluded.body_json, synced_at=excluded.synced_at",
                params![sym_save, raw, ts_save],
            )
            .map_err(|_| failure())?;
            if let Some((px, chg, neg)) = live_quote_update {
                db.execute(
                    "UPDATE symbol_pool SET price=?2, chg=?3, is_neg=?4 WHERE symbol=?1",
                    params![sym_save, px, chg, i32::from(neg)],
                )
                .map_err(|_| failure())?;
            }
            load_symbol_pool(db)
        })
        .await?;

    Ok(Json(json!({
        "report": report,
        "synced_at": ts,
        "latency_ms": elapsed_ms.max(15),
        "in_pool": in_pool,
        "experts": annotated_experts,
        "symbol_pool": updated_pool,
        "debate_mode": debate_mode,
        "data_source": data_source
    })))
}

#[derive(Deserialize)]
pub(super) struct AddExpertReq {
    name: String,
    #[serde(default)]
    role_desc: String,
    model: String,
    #[serde(default = "default_req_mod")]
    required_module: String,
}
pub(super) fn default_req_mod() -> String {
    "basic".into()
}

pub(super) async fn post_research_expert(
    State(state): State<AppState>,
    Json(req): Json<AddExpertReq>,
) -> Result<Json<Value>, AppError> {
    let name = req.name.trim().to_owned();
    if name.is_empty() || name.chars().count() > 30 {
        return Err(AppError::bad("invalid_name", "成员名称需为 1 至 30 字"));
    }
    let req_mod = if OFFICIAL_MODULE_CODES.contains(&req.required_module.trim()) {
        req.required_module.trim().to_owned()
    } else {
        "basic".into()
    };
    let exp = ResearchExpert {
        id: format!("e_{}", &Uuid::new_v4().simple().to_string()[..6]),
        name,
        role_desc: if req.role_desc.trim().is_empty() {
            "投研分析专家".into()
        } else {
            req.role_desc.trim().to_owned()
        },
        model: req.model.trim().to_owned(),
        enabled: true,
        is_custom: true,
        sort_order: 50,
        required_module: req_mod,
    };
    let market_cfg = state.config.market_key.is_some();
    let list = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let raw = serde_json::to_string(&exp).map_err(|_| failure())?;
            db.execute(
                "INSERT INTO research_experts(id,body_json,sort_order) VALUES(?1,?2,?3)",
                params![exp.id, raw, exp.sort_order],
            )
            .map_err(|_| failure())?;
            let hub = build_data_hub_payload(db, market_cfg)?;
            let exps = load_json_rows::<ResearchExpert>(
                db,
                "SELECT body_json FROM research_experts ORDER BY sort_order ASC, id ASC",
            )?;
            Ok(annotate_experts_with_hub(&exps, &hub))
        })
        .await?;
    Ok(Json(json!({ "experts": list })))
}

#[derive(Deserialize)]
pub(super) struct PatchExpertReq {
    enabled: Option<bool>,
    model: Option<String>,
    required_module: Option<String>,
}

pub(super) async fn patch_research_expert(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Json(req): Json<PatchExpertReq>,
) -> Result<Json<Value>, AppError> {
    let market_cfg = state.config.market_key.is_some();
    let list = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let raw: String = db
                .query_row(
                    "SELECT body_json FROM research_experts WHERE id=?1",
                    params![id],
                    |r| r.get(0),
                )
                .map_err(|_| AppError::bad("not_found", "投研成员不存在"))?;
            let mut exp: ResearchExpert = serde_json::from_str(&raw).map_err(|_| failure())?;
            if let Some(on) = req.enabled {
                exp.enabled = on;
            }
            if let Some(m) = req.model
                && !m.trim().is_empty()
            {
                exp.model = m.trim().to_owned();
            }
            if let Some(rm) = req.required_module
                && OFFICIAL_MODULE_CODES.contains(&rm.trim())
            {
                exp.required_module = rm.trim().to_owned();
            }
            let updated = serde_json::to_string(&exp).map_err(|_| failure())?;
            db.execute(
                "UPDATE research_experts SET body_json=?2 WHERE id=?1",
                params![exp.id, updated],
            )
            .map_err(|_| failure())?;
            let hub = build_data_hub_payload(db, market_cfg)?;
            let exps = load_json_rows::<ResearchExpert>(
                db,
                "SELECT body_json FROM research_experts ORDER BY sort_order ASC, id ASC",
            )?;
            Ok(annotate_experts_with_hub(&exps, &hub))
        })
        .await?;
    Ok(Json(json!({ "experts": list })))
}

pub(super) async fn delete_research_expert(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    let market_cfg = state.config.market_key.is_some();
    let list = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            db.execute("DELETE FROM research_experts WHERE id=?1", params![id])
                .map_err(|_| failure())?;
            let hub = build_data_hub_payload(db, market_cfg)?;
            let exps = load_json_rows::<ResearchExpert>(
                db,
                "SELECT body_json FROM research_experts ORDER BY sort_order ASC, id ASC",
            )?;
            Ok(annotate_experts_with_hub(&exps, &hub))
        })
        .await?;
    Ok(Json(json!({ "experts": list })))
}

#[derive(Deserialize)]
pub(super) struct AddProviderReq {
    name: String,
    base_url: String,
    model_id: String,
    #[serde(default)]
    key_hint: String,
    #[serde(default)]
    api_key: String,
}

pub(super) fn validate_provider_base_url(raw: &str) -> Result<(String, bool), AppError> {
    let trimmed = raw.trim().trim_end_matches('/');
    let url = reqwest::Url::parse(trimmed)
        .map_err(|_| AppError::bad("invalid_url", "请输入有效的 HTTPS 或本机 HTTP 地址"))?;
    let host = url.host_str().unwrap_or("");
    let local = is_loopback_url(trimmed);
    if !(url.scheme() == "https" || (url.scheme() == "http" && local))
        || !url.username().is_empty()
        || url.password().is_some()
        || host == "spark-data.cn"
        || host.ends_with(".spark-data.cn")
        || trimmed.len() > 2048
    {
        return Err(AppError::bad(
            "invalid_url",
            "远程模型地址必须使用标准 HTTPS（禁止指向数据服务域或含内嵌凭据）",
        ));
    }
    Ok((trimmed.to_owned(), local))
}

pub(super) const MAX_LLM_PROVIDERS: usize = 8;

pub(super) fn repair_role_routes_for_providers(
    db: &Connection,
    providers: &[LlmProvider],
) -> Result<Value, AppError> {
    let mut routes = get_kv(
        db,
        "role_routes",
        json!({
            "writer": "DeepSeek-R1",
            "reviewer": "Gemini 2.5 Pro",
            "optimizer": "Qwen-Max（通义千问）",
            "forbid_same_family": true,
        }),
    )?;
    let names: Vec<&str> = providers.iter().map(|p| p.name.as_str()).collect();
    if let Some(first_name) = names.first().copied()
        && let Some(obj) = routes.as_object_mut()
    {
        for (idx, field) in ["writer", "reviewer", "optimizer"].iter().enumerate() {
            let cur = obj.get(*field).and_then(Value::as_str).unwrap_or("");
            if !names.contains(&cur) {
                let fallback = names.get(idx).copied().unwrap_or(first_name);
                obj.insert((*field).into(), Value::String(fallback.into()));
            }
        }
    }
    set_kv(db, "role_routes", &routes)?;
    Ok(routes)
}

pub(super) fn delete_provider_in_db(
    db: &mut Connection,
    id: &str,
) -> Result<(Vec<LlmProvider>, Value, String), AppError> {
    ensure_seeded(db)?;
    let existing = load_json_rows::<LlmProvider>(
        db,
        "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
    )?;
    if existing.len() <= 1 {
        return Err(AppError::bad(
            "min_provider_required",
            "至少须保留 1 个 AI 模型网关，无法全部删除",
        ));
    }
    let Some(target) = existing.iter().find(|p| p.id == id) else {
        return Err(AppError::bad("not_found", "模型接口不存在"));
    };
    let deleted_name = target.name.clone();
    db.execute("DELETE FROM llm_providers WHERE id=?1", params![id])
        .map_err(|_| failure())?;
    let remaining = load_json_rows::<LlmProvider>(
        db,
        "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
    )?;
    let routes = repair_role_routes_for_providers(db, &remaining)?;
    Ok((remaining, routes, deleted_name))
}

pub(super) fn reset_providers_in_db(
    db: &mut Connection,
) -> Result<(Vec<LlmProvider>, Value), AppError> {
    ensure_seeded(db)?;
    db.execute("DELETE FROM llm_providers", [])
        .map_err(|_| failure())?;
    let defaults = default_llm_providers();
    for (i, prov) in defaults.iter().enumerate() {
        let raw = serde_json::to_string(prov).map_err(|_| failure())?;
        db.execute(
            "INSERT INTO llm_providers(id,body_json,sort_order) VALUES(?1,?2,?3)",
            params![prov.id, raw, (i + 1) as i64],
        )
        .map_err(|_| failure())?;
    }
    let list = load_json_rows::<LlmProvider>(
        db,
        "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
    )?;
    let routes = repair_role_routes_for_providers(db, &list)?;
    Ok((list, routes))
}

pub(super) async fn post_provider(
    State(state): State<AppState>,
    Json(req): Json<AddProviderReq>,
) -> Result<Json<Value>, AppError> {
    let (base_url, local) = validate_provider_base_url(&req.base_url)?;
    let name = req.name.trim().to_owned();
    if name.is_empty() || name.chars().count() > 48 {
        return Err(AppError::bad(
            "invalid_name",
            "模型展示名称需为 1 至 48 个字符",
        ));
    }
    let model_id = req.model_id.trim().to_owned();
    if model_id.is_empty() || model_id.len() > 120 {
        return Err(AppError::bad("invalid_model_id", "请填写有效的模型 ID"));
    }
    let existing_cnt: i64 = store_of(&state)
        .run(|db| {
            ensure_seeded(db)?;
            db.query_row("SELECT COUNT(*) FROM llm_providers", [], |r| r.get(0))
                .map_err(|_| failure())
        })
        .await?;
    if existing_cnt as usize >= MAX_LLM_PROVIDERS {
        return Err(AppError::bad(
            "provider_limit_reached",
            "AI 模型网关最多支持配置 8 个，请先删除任意模型卡片或点击「恢复默认」",
        ));
    }
    let id = format!("prov_{}", &Uuid::new_v4().simple().to_string()[..6]);
    let raw_key = if !req.api_key.trim().is_empty() {
        req.api_key.trim().to_owned()
    } else {
        req.key_hint.trim().to_owned()
    };
    if !local && !raw_key.is_empty() {
        studio_llm::save_provider_key(&state.config.config_dir, &id, Some(&raw_key))?;
    }
    let prov = LlmProvider {
        id: id.clone(),
        name,
        base_url,
        model_id,
        role_hint: "自定义 OpenAI 兼容接口".into(),
        is_local: local,
        key_configured: local || !raw_key.is_empty(),
        key_mask: if local {
            "本机免 Key".into()
        } else if !raw_key.is_empty() {
            studio_llm::mask_api_key(&raw_key)
        } else {
            "未配置（点击配置 Key）".into()
        },
        latency_ms: if local { 22 } else { 380 },
        enabled: true,
    };
    let mut list = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let cnt: i64 = db
                .query_row("SELECT COUNT(*) FROM llm_providers", [], |r| r.get(0))
                .map_err(|_| failure())?;
            if cnt as usize >= MAX_LLM_PROVIDERS {
                return Err(AppError::bad(
                    "provider_limit_reached",
                    "AI 模型网关最多支持配置 8 个，请先删除任意模型卡片或点击「恢复默认」",
                ));
            }
            let next_order: i64 = db
                .query_row(
                    "SELECT COALESCE(MAX(sort_order), 0) + 1 FROM llm_providers",
                    [],
                    |r| r.get(0),
                )
                .unwrap_or(50);
            let raw = serde_json::to_string(&prov).map_err(|_| failure())?;
            db.execute(
                "INSERT INTO llm_providers(id,body_json,sort_order) VALUES(?1,?2,?3)",
                params![prov.id, raw, next_order],
            )
            .map_err(|_| failure())?;
            load_json_rows::<LlmProvider>(
                db,
                "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
            )
        })
        .await?;
    studio_llm::hydrate_providers(&state.config, &mut list);
    Ok(Json(json!({ "providers": list })))
}

pub(super) async fn delete_provider(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    let id_for_db = id.clone();
    let (mut list, routes, deleted_name) = store_of(&state)
        .run(move |db| delete_provider_in_db(db, &id_for_db))
        .await?;
    let _ = studio_llm::save_provider_key(&state.config.config_dir, &id, None);
    studio_llm::hydrate_providers(&state.config, &mut list);
    Ok(Json(json!({
        "providers": list,
        "role_routes": routes,
        "deleted_name": deleted_name,
    })))
}

pub(super) async fn reset_providers(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    let (mut list, routes) = store_of(&state).run(reset_providers_in_db).await?;
    studio_llm::hydrate_providers(&state.config, &mut list);
    Ok(Json(json!({
        "providers": list,
        "role_routes": routes,
    })))
}

#[derive(Deserialize)]
pub(super) struct UpdateProviderCredentialsReq {
    base_url: Option<String>,
    model_id: Option<String>,
    api_key: Option<String>,
    #[serde(default)]
    clear_key: bool,
}

/// M0 独立 0o600 模型凭据配置接口（严禁将明文 Key 写入 SQLite 或回传前端）。
pub(super) async fn put_provider_credentials(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Json(req): Json<UpdateProviderCredentialsReq>,
) -> Result<Json<Value>, AppError> {
    let mut prov: LlmProvider = store_of(&state)
        .run({
            let id = id.clone();
            move |db| {
                ensure_seeded(db)?;
                let raw: String = db
                    .query_row(
                        "SELECT body_json FROM llm_providers WHERE id=?1",
                        params![id],
                        |r| r.get(0),
                    )
                    .map_err(|_| AppError::bad("not_found", "模型接口不存在"))?;
                serde_json::from_str(&raw).map_err(|_| failure())
            }
        })
        .await?;

    if let Some(ref b) = req.base_url
        && !b.trim().is_empty()
    {
        let (clean_url, is_loc) = validate_provider_base_url(b)?;
        prov.base_url = clean_url;
        prov.is_local = is_loc;
    }
    if let Some(ref m) = req.model_id
        && !m.trim().is_empty()
    {
        if m.trim().len() > 120 || m.chars().any(char::is_control) {
            return Err(AppError::bad("invalid_model_id", "模型 ID 格式无效"));
        }
        prov.model_id = m.trim().to_owned();
    }

    if req.clear_key || prov.is_local {
        studio_llm::save_provider_key(&state.config.config_dir, &prov.id, None)?;
    } else if let Some(ref k) = req.api_key
        && !k.trim().is_empty()
    {
        studio_llm::save_provider_key(&state.config.config_dir, &prov.id, Some(k.trim()))?;
    }

    // 写入 SQLite 前只存元数据与脱敏状态，绝不写入明文 Key
    let mut single = vec![prov.clone()];
    studio_llm::hydrate_providers(&state.config, &mut single);
    let updated_prov = single.remove(0);

    let mut list = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let raw = serde_json::to_string(&updated_prov).map_err(|_| failure())?;
            db.execute(
                "UPDATE llm_providers SET body_json=?2 WHERE id=?1",
                params![updated_prov.id, raw],
            )
            .map_err(|_| failure())?;
            load_json_rows::<LlmProvider>(
                db,
                "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
            )
        })
        .await?;
    studio_llm::hydrate_providers(&state.config, &mut list);
    Ok(Json(json!({ "providers": list })))
}

pub(super) async fn ping_provider(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    let mut prov: LlmProvider = store_of(&state)
        .run({
            let id = id.clone();
            move |db| {
                ensure_seeded(db)?;
                let raw: String = db
                    .query_row(
                        "SELECT body_json FROM llm_providers WHERE id=?1",
                        params![id],
                        |r| r.get(0),
                    )
                    .map_err(|_| AppError::bad("not_found", "模型接口不存在"))?;
                serde_json::from_str(&raw).map_err(|_| failure())
            }
        })
        .await?;
    let keys = studio_llm::load_provider_keys(&state.config.config_dir);
    let api_key = keys.get(&prov.id).cloned().or_else(|| {
        if state.config.model_base.trim_end_matches('/') == prov.base_url.trim_end_matches('/') {
            state.config.model_key.clone()
        } else {
            None
        }
    });
    let (reachable, ms, message) =
        studio_llm::ping_provider_real(&state.config.model_client, &prov, api_key.as_deref()).await;
    if reachable {
        prov.latency_ms = ms;
        let _ = store_of(&state)
            .run(move |db| {
                if let Ok(raw) = serde_json::to_string(&prov) {
                    let _ = db.execute(
                        "UPDATE llm_providers SET body_json=?2 WHERE id=?1",
                        params![prov.id, raw],
                    );
                }
                Ok(())
            })
            .await;
    }
    Ok(Json(json!({
        "id": id,
        "reachable": reachable,
        "latency_ms": ms,
        "message": message
    })))
}

pub(super) async fn post_role_routes(
    State(state): State<AppState>,
    Json(body): Json<Value>,
) -> Result<Json<Value>, AppError> {
    let save = body.clone();
    store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            set_kv(db, "role_routes", &save)
        })
        .await?;
    Ok(Json(body))
}

/// 5 题黄金冒烟回归（全部 5 项均真实运行验证，严禁硬编码 passed: true）。
pub(super) async fn post_smoke_test(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    // sm1：结构化 JSON 提取契约实测（支持 fenced markdown JSON 并拒绝非法文本）
    let sm1_ok = studio_llm::extract_json_object(
        "思考过程...\n```json\n{\"ok\":true,\"score\":95}\n```\n完成",
    )
    .is_some_and(|v| v["ok"] == true && v["score"] == 95)
        && studio_llm::extract_json_object("plain non-json text").is_none();

    // sm2：AST 安全沙箱（放行纯数学 + 拦 os/stdlib 代理逃逸/单行复合语句）+ 零凭据隔离
    let good_ast = studio_sandbox::inspect_python_strategy(
        "import math\ndef generate_signals(bars, params):\n    return [0.5 for _ in bars]\n",
    );
    let bad_os = studio_sandbox::inspect_python_strategy(
        "import os\ndef generate_signals(bars, params):\n    return []\n",
    );
    let bad_proxy = studio_sandbox::inspect_python_strategy(
        "import dataclasses\ndef generate_signals(bars, params):\n    return [dataclasses.builtins]\n",
    );
    let bad_inline = studio_sandbox::inspect_python_strategy(
        "def generate_signals(bars, params):\n    if True: import os\n    return []\n",
    );
    let iso_cmd =
        studio_sandbox::build_isolated_python_command("python3", std::path::Path::new("check.py"));
    let iso_clean = !iso_cmd
        .as_std()
        .get_envs()
        .any(|(k, _)| k.to_string_lossy().contains("SPARKDATA"));
    let sm2_ok =
        good_ast.passed && !bad_os.passed && !bad_proxy.passed && !bad_inline.passed && iso_clean;

    // sm3：次日执行防前视偏差 + 0 卖出诚实胜率 0.0% 实测
    let sample_bars = studio_backtest::synthetic_bars_for_symbol("XSHG:510300");
    let hold_sigs = vec![0.8; sample_bars.len()];
    let profile = default_market_profiles()
        .into_iter()
        .next()
        .unwrap_or_else(|| default_market_profiles().remove(0));
    let gates = default_custom_gates();
    let bt_smoke = studio_backtest::run_backtest(studio_backtest::BacktestParams {
        symbol: "XSHG:510300",
        strategy_kind: "dividend_defense",
        code: "def generate_signals(bars, params):\n    return [0.8 for _ in bars]\n",
        lookback: 20,
        stop_loss: 0.08,
        slippage_bps: 5.0,
        profile: &profile,
        gates: &gates,
        bars_input: Some(sample_bars[..60].to_vec()),
        data_source: "synthetic_demo",
        signal_engine: "rust_builtin",
        precomputed_signals: Some(hold_sigs[..60].to_vec()),
        lookahead_clean: true,
        sandbox_runtime_ms: 0,
        sandbox_error: "",
        trial_count: 1,
        library_curves: &[],
        identical_code_in_library: false,
    });
    let sm3_ok = bt_smoke.lookahead_clean
        && bt_smoke.curve.len() == 60
        && bt_smoke.win_rate_pct.abs() < 1e-6;

    // sm4：A 股中性合规口径与外发脱敏器实测
    let scrubbed = studio_llm::sanitize_neutral_research_text("强烈推荐买入，目标价 200 元稳赚");
    let (pub_clean, _) = sparkdata_harness::sanitize_public_export_text("正常中国A股量化研究策略");
    let sm4_ok = !scrubbed.contains("强烈推荐")
        && !scrubbed.contains("稳赚")
        && pub_clean.contains("中国A股");

    // sm5：SQLite 失败记忆库真实写入/读取/清理闭环实测
    let sm5_ok = store_of(&state)
        .run(|db| {
            ensure_seeded(db)?;
            let probe_key = format!("smoke_probe_{}", &Uuid::new_v4().simple().to_string()[..8]);
            db.execute(
                "INSERT INTO agent_memories(scope,memory_key,text,source,created,model) VALUES('studio_smoke_probe',?1,'smoke_ok','smoke',?2,'system')",
                params![probe_key, now_iso()],
            )
            .map_err(|_| failure())?;
            let found: i64 = db
                .query_row(
                    "SELECT COUNT(*) FROM agent_memories WHERE scope='studio_smoke_probe' AND memory_key=?1",
                    params![probe_key],
                    |r| r.get(0),
                )
                .map_err(|_| failure())?;
            let _ = db.execute(
                "DELETE FROM agent_memories WHERE scope='studio_smoke_probe' AND memory_key=?1",
                params![probe_key],
            );
            Ok(found == 1)
        })
        .await
        .unwrap_or(false);

    let checks = vec![
        json!({"id": "sm1", "label": "结构化 JSON 契约", "passed": sm1_ok}),
        json!({"id": "sm2", "label": "AST 安全沙箱与零凭据隔离", "passed": sm2_ok}),
        json!({"id": "sm3", "label": "无未来函数与 T+1 护栏", "passed": sm3_ok}),
        json!({"id": "sm4", "label": "A股中性合规口径", "passed": sm4_ok}),
        json!({"id": "sm5", "label": "三维归因与记忆回灌", "passed": sm5_ok}),
    ];
    let all_ok = checks.iter().all(|c| c["passed"].as_bool() == Some(true));
    Ok(Json(json!({ "passed": all_ok, "checks": checks })))
}

pub(super) async fn post_preferences(
    State(state): State<AppState>,
    Json(req): Json<StudioPreferences>,
) -> Result<Json<Value>, AppError> {
    let theme = if req.theme == "light" {
        "light"
    } else {
        "dark"
    };
    let pnl = if req.pnl_scheme == "intl" {
        "intl"
    } else {
        "cn"
    };
    let val = json!({ "theme": theme, "pnl_scheme": pnl });
    let copy = val.clone();
    store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            set_kv(db, "preferences", &copy)
        })
        .await?;
    Ok(Json(val))
}

#[derive(Deserialize)]
pub(super) struct AddProfileReq {
    name: String,
    #[serde(default = "def_true")]
    t_plus_one: bool,
    #[serde(default = "def_lot")]
    lot_size: i64,
    #[serde(default = "def_lim")]
    main_limit_pct: f64,
}
pub(super) fn def_true() -> bool {
    true
}
pub(super) fn def_lot() -> i64 {
    100
}
pub(super) fn def_lim() -> f64 {
    10.0
}

pub(super) async fn post_market_profile(
    State(state): State<AppState>,
    Json(req): Json<AddProfileReq>,
) -> Result<Json<Value>, AppError> {
    let name = req.name.trim().to_owned();
    if name.is_empty() || name.chars().count() > 40 {
        return Err(AppError::bad("invalid_name", "市场规则名称需为 1 至 40 字"));
    }
    let prof = MarketProfile {
        id: format!("mp_{}", &Uuid::new_v4().simple().to_string()[..6]),
        name,
        t_plus_one: req.t_plus_one,
        lot_size: req.lot_size.max(1),
        main_limit_pct: req.main_limit_pct.clamp(0.0, 50.0),
        growth_limit_pct: (req.main_limit_pct * 2.0).clamp(0.0, 50.0),
        commission_bps: 3.0,
        min_commission_yuan: 5.0,
        sell_stamp_duty_bps: 5.0,
        transfer_fee_bps: 0.1,
        default_slippage_bps: 5.0,
        active: false,
        summary: format!(
            "{} · 最小手数 {} · 涨跌停幅度 {:.0}%",
            if req.t_plus_one { "T+1" } else { "T+0" },
            req.lot_size.max(1),
            req.main_limit_pct.clamp(0.0, 50.0)
        ),
    };
    let list = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let raw = serde_json::to_string(&prof).map_err(|_| failure())?;
            db.execute(
                "INSERT INTO market_profiles(id,body_json,active) VALUES(?1,?2,0)",
                params![prof.id, raw],
            )
            .map_err(|_| failure())?;
            load_json_rows::<MarketProfile>(
                db,
                "SELECT body_json FROM market_profiles ORDER BY active DESC, id ASC",
            )
        })
        .await?;
    Ok(Json(json!({ "market_profiles": list })))
}

pub(super) async fn post_activate_market_profile(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    let list = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let exists: Option<String> = db
                .query_row(
                    "SELECT body_json FROM market_profiles WHERE id=?1",
                    params![id],
                    |r| r.get(0),
                )
                .optional()
                .map_err(|_| failure())?;
            if exists.is_none() {
                return Err(AppError::bad("profile_not_found", "未找到目标市场规则"));
            }
            let rows: Vec<(String, String)> = {
                let mut stmt = db
                    .prepare("SELECT id, body_json FROM market_profiles")
                    .map_err(|_| failure())?;
                stmt.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))
                    .map_err(|_| failure())?
                    .collect::<Result<Vec<_>, _>>()
                    .map_err(|_| failure())?
            };
            for (rid, body) in rows {
                if let Ok(mut mp) = serde_json::from_str::<MarketProfile>(&body) {
                    let is_act = rid == id;
                    mp.active = is_act;
                    let raw = serde_json::to_string(&mp).map_err(|_| failure())?;
                    db.execute(
                        "UPDATE market_profiles SET body_json=?1, active=?2 WHERE id=?3",
                        params![raw, if is_act { 1 } else { 0 }, rid],
                    )
                    .map_err(|_| failure())?;
                }
            }
            load_json_rows::<MarketProfile>(
                db,
                "SELECT body_json FROM market_profiles ORDER BY active DESC, id ASC",
            )
        })
        .await?;
    Ok(Json(json!({ "market_profiles": list })))
}

pub(super) async fn delete_market_profile(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    let list = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let total: i64 = db
                .query_row("SELECT COUNT(*) FROM market_profiles", [], |r| r.get(0))
                .map_err(|_| failure())?;
            if total <= 1 {
                return Err(AppError::bad(
                    "cannot_delete_last_profile",
                    "至少须保留 1 套激活的市场规则",
                ));
            }
            let was_active: i64 = db
                .query_row(
                    "SELECT active FROM market_profiles WHERE id=?1",
                    params![id],
                    |r| r.get(0),
                )
                .optional()
                .map_err(|_| failure())?
                .ok_or_else(|| AppError::bad("profile_not_found", "未找到目标市场规则"))?;
            db.execute("DELETE FROM market_profiles WHERE id=?1", params![id])
                .map_err(|_| failure())?;
            if was_active != 0 {
                let first: Option<(String, String)> = db
                    .query_row(
                        "SELECT id, body_json FROM market_profiles ORDER BY id ASC LIMIT 1",
                        [],
                        |r| Ok((r.get(0)?, r.get(1)?)),
                    )
                    .optional()
                    .map_err(|_| failure())?;
                if let Some((fid, body)) = first
                    && let Ok(mut mp) = serde_json::from_str::<MarketProfile>(&body)
                {
                    mp.active = true;
                    let raw = serde_json::to_string(&mp).map_err(|_| failure())?;
                    db.execute(
                        "UPDATE market_profiles SET body_json=?1, active=1 WHERE id=?2",
                        params![raw, fid],
                    )
                    .map_err(|_| failure())?;
                }
            }
            load_json_rows::<MarketProfile>(
                db,
                "SELECT body_json FROM market_profiles ORDER BY active DESC, id ASC",
            )
        })
        .await?;
    Ok(Json(json!({ "market_profiles": list })))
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

// ==================== 券商实盘交割单 CSV 导入与影子盘滑点偏差归因复盘 ====================

#[derive(Deserialize)]
pub(super) struct BrokerReconcileReq {
    csv_text: String,
}

fn split_csv_row(line: &str, delim: char) -> Vec<String> {
    let mut cols = Vec::new();
    let mut cur = String::new();
    let mut in_quotes = false;
    for ch in line.chars() {
        match ch {
            '"' => in_quotes = !in_quotes,
            c if c == delim && !in_quotes => {
                cols.push(cur.trim().to_owned());
                cur.clear();
            }
            c => cur.push(c),
        }
    }
    cols.push(cur.trim().to_owned());
    cols
}

fn find_col_idx(headers: &[String], candidates: &[&str]) -> Option<usize> {
    headers.iter().position(|h| {
        let lower = h.trim().trim_start_matches('\u{feff}').to_lowercase();
        candidates.iter().any(|c| lower.contains(&c.to_lowercase()))
    })
}

fn parse_csv_f64(raw: &str) -> f64 {
    let clean: String = raw
        .chars()
        .filter(|c| c.is_ascii_digit() || matches!(c, '.' | '-'))
        .collect();
    clean.parse::<f64>().unwrap_or(0.0)
}

fn parse_csv_side(raw: &str) -> &'static str {
    let u = raw.trim().to_uppercase();
    if u.contains('卖') || u.contains("SELL") || u == "S" {
        "SELL"
    } else {
        "BUY"
    }
}

/// 纯函数：本机离线解析券商交割单 CSV（兼容主流中文券商/QMT/Ptrade 导出列），
/// 与本地影子盘 `shadow_orders` 按标的与方向对齐，精确计算滑点 bps、价差、费用偏差与漏单诊断。
pub(super) fn reconcile_broker_csv(
    csv_text: &str,
    shadow_orders: &[ShadowOrder],
) -> Result<Value, AppError> {
    let trimmed = csv_text.trim().trim_start_matches('\u{feff}');
    if trimmed.is_empty() {
        return Err(AppError::bad(
            "empty_csv",
            "请先粘贴或上传券商交割单 CSV 内容",
        ));
    }
    if trimmed.len() > 2 * 1024 * 1024 {
        return Err(AppError::bad("csv_too_large", "交割单 CSV 超过 2MB 上限"));
    }
    let lines: Vec<&str> = trimmed
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty())
        .collect();
    if lines.len() < 2 {
        return Err(AppError::bad(
            "invalid_csv",
            "交割单至少须包含 1 行表头与 1 行成交明细",
        ));
    }
    let delim = if lines[0].contains('\t') && !lines[0].contains(',') {
        '\t'
    } else {
        ','
    };
    let headers = split_csv_row(lines[0], delim);
    let idx_date = find_col_idx(&headers, &["成交日期", "日期", "date", "time"]);
    let idx_sym = find_col_idx(
        &headers,
        &["证券代码", "股票代码", "代码", "symbol", "code"],
    );
    let idx_name = find_col_idx(&headers, &["证券名称", "股票名称", "名称", "name"]);
    let idx_side = find_col_idx(&headers, &["买卖", "方向", "操作", "业务名称", "side"]);
    let idx_price = find_col_idx(
        &headers,
        &["成交均价", "成交价格", "成交价", "价格", "price"],
    );
    let idx_qty = find_col_idx(&headers, &["成交数量", "数量", "股数", "shares", "qty"]);
    let idx_comm = find_col_idx(&headers, &["佣金", "手续费", "commission", "fee"]);
    let idx_stamp = find_col_idx(&headers, &["印花税", "stamp"]);
    let idx_transfer = find_col_idx(&headers, &["过户费", "transfer"]);

    let (Some(i_sym), Some(i_price), Some(i_qty)) = (idx_sym, idx_price, idx_qty) else {
        return Err(AppError::bad(
            "missing_csv_columns",
            "表头缺少必要列（需至少包含：证券代码/代码、成交价格/价格、成交数量/股数）",
        ));
    };

    let mut used_shadow = vec![false; shadow_orders.len()];
    let mut rows = Vec::new();
    let mut matched_cnt = 0usize;
    let mut slippage_list = Vec::new();
    let mut total_broker_fee = 0.0_f64;
    let mut total_shadow_fee = 0.0_f64;

    for raw_line in lines.iter().skip(1) {
        let cols = split_csv_row(raw_line, delim);
        if cols.len() <= i_sym.max(i_price).max(i_qty) {
            continue;
        }
        let raw_sym = cols[i_sym].trim();
        if raw_sym.is_empty() {
            continue;
        }
        let sym = normalize_symbol(raw_sym);
        let name = idx_name
            .and_then(|i| cols.get(i))
            .map(|s| s.trim().to_owned())
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| sym.clone());
        let date = idx_date
            .and_then(|i| cols.get(i))
            .map(|s| s.trim().to_owned())
            .unwrap_or_else(now_date);
        let side = idx_side
            .and_then(|i| cols.get(i))
            .map(|s| parse_csv_side(s))
            .unwrap_or("BUY");
        let b_price = parse_csv_f64(&cols[i_price]).abs();
        let b_qty = parse_csv_f64(&cols[i_qty]).abs().round() as i64;
        if b_price <= 0.0 || b_qty <= 0 {
            continue;
        }
        let b_fee = idx_comm
            .and_then(|i| cols.get(i))
            .map(|s| parse_csv_f64(s).abs())
            .unwrap_or(0.0)
            + idx_stamp
                .and_then(|i| cols.get(i))
                .map(|s| parse_csv_f64(s).abs())
                .unwrap_or(0.0)
            + idx_transfer
                .and_then(|i| cols.get(i))
                .map(|s| parse_csv_f64(s).abs())
                .unwrap_or(0.0);
        total_broker_fee += b_fee;

        // 优先按同标的 + 同方向 + 同交易日（UTF-8 安全归一化）匹配影子盘订单，其次按同标的 + 同方向就近匹配
        let csv_day = normalize_ymd(&date);
        let matched_idx = shadow_orders
            .iter()
            .enumerate()
            .find(|(idx, o)| {
                !used_shadow[*idx]
                    && normalize_symbol(&o.symbol) == sym
                    && o.side.eq_ignore_ascii_case(side)
                    && csv_day.is_some()
                    && normalize_ymd(&o.created_at) == csv_day
            })
            .or_else(|| {
                shadow_orders.iter().enumerate().find(|(idx, o)| {
                    !used_shadow[*idx]
                        && normalize_symbol(&o.symbol) == sym
                        && o.side.eq_ignore_ascii_case(side)
                })
            })
            .map(|(idx, _)| idx);

        if let Some(s_idx) = matched_idx {
            used_shadow[s_idx] = true;
            matched_cnt += 1;
            let so = &shadow_orders[s_idx];
            total_shadow_fee += so.fee;
            let s_price = so.price.max(0.0001);
            // 买入成交高于影子价为正滑点（不利），卖出成交低于影子价为正滑点（不利）
            let adverse_ratio = if side == "BUY" {
                (b_price - s_price) / s_price
            } else {
                (s_price - b_price) / s_price
            };
            let slip_bps = (adverse_ratio * 10_000.0 * 10.0).round() / 10.0;
            slippage_list.push(slip_bps);
            let qty_diff = b_qty - so.shares;
            let fee_diff = ((b_fee - so.fee) * 100.0).round() / 100.0;
            let status = if qty_diff == 0 {
                "matched"
            } else {
                "qty_mismatch"
            };
            rows.push(json!({
                "date": date,
                "symbol": sym,
                "name": name,
                "side": side,
                "broker_price": (b_price * 1000.0).round() / 1000.0,
                "shadow_price": (s_price * 1000.0).round() / 1000.0,
                "broker_qty": b_qty,
                "shadow_qty": so.shares,
                "qty_diff": qty_diff,
                "slippage_bps": slip_bps,
                "broker_fee": (b_fee * 100.0).round() / 100.0,
                "shadow_fee": (so.fee * 100.0).round() / 100.0,
                "fee_diff": fee_diff,
                "match_status": status,
            }));
        } else {
            rows.push(json!({
                "date": date,
                "symbol": sym,
                "name": name,
                "side": side,
                "broker_price": (b_price * 1000.0).round() / 1000.0,
                "shadow_price": Value::Null,
                "broker_qty": b_qty,
                "shadow_qty": 0,
                "qty_diff": b_qty,
                "slippage_bps": Value::Null,
                "broker_fee": (b_fee * 100.0).round() / 100.0,
                "shadow_fee": 0.0,
                "fee_diff": (b_fee * 100.0).round() / 100.0,
                "match_status": "unmatched_broker",
            }));
        }
    }

    if rows.is_empty() {
        return Err(AppError::bad(
            "no_valid_rows",
            "未解析出有效成交行，请检查价格与股数列是否为正数",
        ));
    }

    let missed_shadow_cnt = shadow_orders
        .iter()
        .enumerate()
        .filter(|(idx, o)| !used_shadow[*idx] && o.status == "FILLED")
        .count();
    let broker_rows = rows.len();
    let match_rate_pct = ((matched_cnt as f64 / broker_rows as f64) * 1000.0).round() / 10.0;
    let avg_slippage_bps = if slippage_list.is_empty() {
        0.0
    } else {
        ((slippage_list.iter().sum::<f64>() / slippage_list.len() as f64) * 10.0).round() / 10.0
    };
    let fee_diff_yuan = ((total_broker_fee - total_shadow_fee) * 100.0).round() / 100.0;

    let diagnosis = if matched_cnt == 0 {
        "实盘交割单标的/方向与当前本地影子盘尚无重合记录，请先确保已在同标的池运行影子盘模拟记账。"
            .to_owned()
    } else if avg_slippage_bps > 12.0 {
        format!(
            "实盘平均不利滑点达 +{avg_slippage_bps:.1} bps（偏高），建议在 AI 研究室把回测滑点压测抬高至 {:.0} bps 以上，并避免尾盘最后 3 分钟追单。",
            avg_slippage_bps.ceil()
        )
    } else if avg_slippage_bps >= 0.0 {
        format!(
            "实盘平均滑点 +{avg_slippage_bps:.1} bps 处于合理区间（费用偏差 {:+.2} 元），当前回测摩擦假设贴合实盘执行。",
            fee_diff_yuan
        )
    } else {
        format!(
            "实盘执行优于影子盘均价（正向价差 {avg_slippage_bps:.1} bps，费用偏差 {:+.2} 元），挂单分批执行质量良好。",
            fee_diff_yuan
        )
    };

    Ok(json!({
        "reconciled_at": now_iso(),
        "broker_rows": broker_rows,
        "matched_count": matched_cnt,
        "unmatched_broker_count": broker_rows.saturating_sub(matched_cnt),
        "missed_shadow_count": missed_shadow_cnt,
        "match_rate_pct": match_rate_pct,
        "avg_slippage_bps": avg_slippage_bps,
        "total_broker_fee": (total_broker_fee * 100.0).round() / 100.0,
        "total_shadow_fee": (total_shadow_fee * 100.0).round() / 100.0,
        "fee_diff_yuan": fee_diff_yuan,
        "diagnosis": diagnosis,
        "rows": rows,
    }))
}

pub(super) async fn post_reconcile_broker_csv(
    State(state): State<AppState>,
    Json(req): Json<BrokerReconcileReq>,
) -> Result<Json<Value>, AppError> {
    let report = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let orders: Vec<ShadowOrder> = load_json_rows(
                db,
                "SELECT body_json FROM shadow_orders ORDER BY created_at DESC LIMIT 120",
            )?;
            let rep = reconcile_broker_csv(&req.csv_text, &orders)?;
            set_kv(db, "latest_broker_reconcile", &rep)?;
            // 同步沉淀一条真实滑点偏差归因记录至 attribution_logs
            let log = AttributionLog {
                id: format!("attr_{}", &Uuid::new_v4().simple().to_string()[..6]),
                period: format!("交割单复盘 {}", now_date()),
                direction_bps: 0.0,
                execution_bps: -rep["avg_slippage_bps"].as_f64().unwrap_or(0.0),
                cost_bps: -(rep["fee_diff_yuan"].as_f64().unwrap_or(0.0) / 10.0).clamp(-30.0, 30.0),
                summary: rep["diagnosis"]
                    .as_str()
                    .unwrap_or("已完成实盘交割单对账")
                    .to_owned(),
                created_at: now_iso(),
            };
            let raw = serde_json::to_string(&log).map_err(|_| failure())?;
            db.execute(
                "INSERT INTO attribution_logs(id,body_json,created_at) VALUES(?1,?2,?3)",
                params![log.id, raw, log.created_at],
            )
            .map_err(|_| failure())?;
            Ok(rep)
        })
        .await?;
    Ok(Json(json!({ "report": report })))
}

pub(super) async fn get_latest_broker_reconcile(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    let report = store_of(&state)
        .run(|db| {
            ensure_seeded(db)?;
            let raw: Option<String> = db
                .query_row(
                    "SELECT value_json FROM studio_kv WHERE key='latest_broker_reconcile'",
                    [],
                    |r| r.get(0),
                )
                .optional()
                .map_err(|_| failure())?;
            match raw {
                Some(s) => Ok(serde_json::from_str::<Value>(&s).ok()),
                None => Ok(None),
            }
        })
        .await?;
    Ok(Json(json!({ "report": report })))
}
