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

pub(super) const RESEARCH_STAGES: [(&str, &str); 4] = [
    ("collect_data", "采集行情与多维模块"),
    ("primary_draft", "主辨专家 6 章节深度撰写"),
    ("redteam_audit", "异构红队风险质疑与压力校验"),
    ("persist_archive", "合规净化与历史研报归档"),
];

pub(super) fn build_research_progress_snapshot(
    sym: &str,
    running: bool,
    stage_index: usize,
    detail: &str,
    elapsed_ms: i64,
) -> Value {
    let clamped = stage_index.min(RESEARCH_STAGES.len() - 1);
    let (stage_key, stage_label) = if !running && elapsed_ms == 0 {
        ("idle", "待命")
    } else {
        RESEARCH_STAGES[clamped]
    };
    let stages: Vec<Value> = RESEARCH_STAGES
        .iter()
        .enumerate()
        .map(|(idx, (k, lbl))| {
            let status = if !running && elapsed_ms == 0 {
                "pending"
            } else if !running || idx < clamped {
                "done"
            } else if idx == clamped {
                "active"
            } else {
                "pending"
            };
            json!({
                "index": idx,
                "key": k,
                "label": lbl,
                "status": status,
            })
        })
        .collect();
    json!({
        "symbol": sym,
        "running": running,
        "stage_index": clamped,
        "total_stages": RESEARCH_STAGES.len(),
        "stage_key": stage_key,
        "stage_label": stage_label,
        "detail": detail,
        "elapsed_ms": elapsed_ms,
        "stages": stages,
    })
}

fn set_research_progress(
    state: &AppState,
    sym: &str,
    running: bool,
    stage_index: usize,
    detail: &str,
    started: Instant,
) {
    let snap = build_research_progress_snapshot(
        sym,
        running,
        stage_index,
        detail,
        started.elapsed().as_millis() as i64,
    );
    if let Ok(mut guard) = state.research_progress.lock() {
        guard.insert(sym.to_owned(), snap);
    }
}

struct ResearchProgressGuard {
    state: AppState,
    symbol: String,
    started: Instant,
    completed: bool,
}

impl Drop for ResearchProgressGuard {
    fn drop(&mut self) {
        if !self.completed {
            set_research_progress(
                &self.state,
                &self.symbol,
                false,
                3,
                "本次研报任务已结束",
                self.started,
            );
        }
    }
}

#[allow(clippy::too_many_arguments)]
pub(super) fn save_research_report_and_history_in_db(
    db: &Connection,
    sym: &str,
    synced_at: &str,
    market_session: &str,
    price: &str,
    chg: &str,
    engine_mode: &str,
    report: &Value,
) -> Result<String, AppError> {
    let report_id = report["report_id"]
        .as_str()
        .filter(|s| !s.trim().is_empty())
        .map(str::to_owned)
        .unwrap_or_else(|| format!("rpt_{}", &Uuid::new_v4().simple().to_string()[..10]));
    let mut to_save = report.clone();
    if let Some(obj) = to_save.as_object_mut() {
        obj.insert("report_id".into(), json!(report_id));
        obj.insert("synced_at".into(), json!(synced_at));
        obj.insert("is_historical".into(), json!(false));
    }
    let raw = serde_json::to_string(&to_save).map_err(|_| failure())?;
    db.execute(
        "INSERT INTO research_reports(symbol,body_json,synced_at) VALUES(?1,?2,?3)
         ON CONFLICT(symbol) DO UPDATE SET body_json=excluded.body_json, synced_at=excluded.synced_at",
        params![sym, raw, synced_at],
    )
    .map_err(|_| failure())?;
    db.execute(
        "INSERT OR REPLACE INTO research_report_history(id,symbol,synced_at,market_session,price,chg,engine_mode,body_json)
         VALUES(?1,?2,?3,?4,?5,?6,?7,?8)",
        params![
            report_id,
            sym,
            synced_at,
            market_session,
            price,
            chg,
            engine_mode,
            raw
        ],
    )
    .map_err(|_| failure())?;
    db.execute(
        "DELETE FROM research_report_history
         WHERE symbol = ?1
           AND id NOT IN (
             SELECT id FROM research_report_history
             WHERE symbol = ?1
             ORDER BY synced_at DESC, rowid DESC
             LIMIT 10
           )",
        params![sym],
    )
    .map_err(|_| failure())?;
    Ok(report_id)
}

pub(super) fn load_research_history_summaries_in_db(
    db: &Connection,
    sym: &str,
) -> Result<Vec<Value>, AppError> {
    let mut stmt = db
        .prepare(
            "SELECT id, symbol, synced_at, market_session, price, chg, engine_mode, body_json
             FROM research_report_history
             WHERE symbol = ?1
             ORDER BY synced_at DESC, rowid DESC
             LIMIT 10",
        )
        .map_err(|_| failure())?;
    let rows = stmt
        .query_map(params![sym], |r| {
            let id: String = r.get(0)?;
            let symbol: String = r.get(1)?;
            let synced_at: String = r.get(2)?;
            let market_session: String = r.get(3)?;
            let price: String = r.get(4)?;
            let chg: String = r.get(5)?;
            let engine_mode: String = r.get(6)?;
            let raw: String = r.get(7)?;
            Ok((
                id,
                symbol,
                synced_at,
                market_session,
                price,
                chg,
                engine_mode,
                raw,
            ))
        })
        .map_err(|_| failure())?;
    let mut out = Vec::new();
    for row in rows {
        let (id, symbol, synced_at, market_session, price, chg, engine_mode, raw) =
            row.map_err(|_| failure())?;
        let parsed: Value = serde_json::from_str(&raw).unwrap_or(Value::Null);
        let thesis: String = parsed["memo_thesis"]
            .as_str()
            .or_else(|| parsed["judge"].as_str())
            .unwrap_or("")
            .chars()
            .take(80)
            .collect();
        out.push(json!({
            "id": id,
            "report_id": id,
            "symbol": symbol,
            "synced_at": synced_at,
            "market_session": market_session,
            "price": price,
            "chg": chg,
            "engine_mode": engine_mode,
            "debate_models": parsed["debate_models"].as_str().unwrap_or(""),
            "price_basis_label": parsed["price_basis_label"].as_str().unwrap_or(""),
            "word_count": parsed["word_count"].as_u64().unwrap_or(0),
            "data_modules_used": parsed["data_modules_used"].as_array().cloned().unwrap_or_default(),
            "thesis_preview": thesis,
        }));
    }
    Ok(out)
}

pub(super) fn load_research_history_detail_in_db(
    db: &Connection,
    sym: &str,
    report_id: &str,
) -> Result<Value, AppError> {
    let row: Option<(String, String)> = db
        .query_row(
            "SELECT body_json, synced_at FROM research_report_history WHERE symbol=?1 AND id=?2",
            params![sym, report_id],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .optional()
        .map_err(|_| failure())?;
    let (raw, synced_at) = row.ok_or_else(|| AppError::bad("not_found", "未找到该历史版本研报"))?;
    let mut report: Value = serde_json::from_str(&raw).map_err(|_| failure())?;
    if report["report_sections"]
        .as_array()
        .is_none_or(Vec::is_empty)
    {
        crate::studio_models::populate_baseline_6_sections(&mut report);
    }
    report["report_id"] = json!(report_id);
    report["synced_at"] = json!(synced_at);
    report["is_historical"] = json!(true);
    Ok(json!({
        "ok": true,
        "is_historical": true,
        "synced_at": synced_at,
        "report": report,
    }))
}

pub(super) async fn get_research_progress(
    State(state): State<AppState>,
    Path(symbol): Path<String>,
) -> Result<Json<Value>, AppError> {
    let sym = normalize_symbol(&symbol);
    let snap = state
        .research_progress
        .lock()
        .ok()
        .and_then(|g| g.get(&sym).cloned())
        .unwrap_or_else(|| build_research_progress_snapshot(&sym, false, 0, "尚未启动研报生成", 0));
    Ok(Json(snap))
}

pub(super) async fn get_research_history(
    State(state): State<AppState>,
    Path(symbol): Path<String>,
) -> Result<Json<Value>, AppError> {
    let sym = normalize_symbol(&symbol);
    let sym_q = sym.clone();
    let items = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            load_research_history_summaries_in_db(db, &sym_q)
        })
        .await?;
    Ok(Json(json!({
        "ok": true,
        "symbol": sym,
        "items": items,
    })))
}

pub(super) async fn get_research_history_detail(
    State(state): State<AppState>,
    Path((symbol, report_id)): Path<(String, String)>,
) -> Result<Json<Value>, AppError> {
    let sym = normalize_symbol(&symbol);
    let rid = report_id.trim().to_owned();
    let out = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            load_research_history_detail_in_db(db, &sym, &rid)
        })
        .await?;
    Ok(Json(out))
}

pub(super) async fn get_research_report(
    State(state): State<AppState>,
    Path(symbol): Path<String>,
) -> Result<Json<Value>, AppError> {
    let sym = normalize_symbol(&symbol);
    let market_cfg = state.config.market_key.is_some();
    let cfg = (*state.config).clone();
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
            if report["report_sections"]
                .as_array()
                .is_none_or(Vec::is_empty)
            {
                crate::studio_models::populate_baseline_6_sections(&mut report);
            }
            let hub = build_data_hub_payload(db, market_cfg)?;
            let experts: Vec<ResearchExpert> = load_json_rows(
                db,
                "SELECT body_json FROM research_experts ORDER BY sort_order ASC, id ASC",
            )?;
            let mut prs: Vec<LlmProvider> = load_json_rows(
                db,
                "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
            )?;
            studio_llm::hydrate_providers(&cfg, &mut prs);
            let annotated = annotate_experts_with_hub_and_providers(&experts, &hub, &prs);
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
            let history = load_research_history_summaries_in_db(db, &sym)?;
            Ok(json!({
                "report": report,
                "history": history,
                "synced_at": synced_at,
                "in_pool": in_pool,
                "experts": annotated
            }))
        })
        .await?;
    Ok(Json(out))
}

/// 基于真实日线计算全套量价客观指标（近 5/20/60/120/250 日涨跌幅、5/20 日均量比、距 60/250 日高点回撤、近 20 日阳线占比、MA20/MA60、HV20 与近 90 日价格曲线）。
pub(super) fn compute_bar_metrics(bars: &[DailyBar]) -> Value {
    let n = bars.len();
    if n < 2 {
        return Value::Null;
    }
    let last = bars[n - 1].close;
    let prev = bars[n - 2].close.max(1e-6);
    let chg_pct = (last / prev - 1.0) * 100.0;
    let ret_over = |k: usize| -> f64 {
        if n > k && bars[n - 1 - k].close > 0.0 {
            ((last / bars[n - 1 - k].close - 1.0) * 100.0 * 100.0).round() / 100.0
        } else if bars[0].close > 0.0 {
            ((last / bars[0].close - 1.0) * 100.0 * 100.0).round() / 100.0
        } else {
            0.0
        }
    };
    let ret_5d = ret_over(5);
    let ret_20d = ret_over(20);
    let ret_60d = ret_over(60);
    let ret_120d = ret_over(120);
    let ret_250d = ret_over(250);

    let w5 = n.min(5);
    let w20 = n.min(20);
    let w60 = n.min(60);
    let w250 = n.min(250);
    let ma20: f64 = bars[n - w20..n].iter().map(|b| b.close).sum::<f64>() / w20 as f64;
    let ma60: f64 = bars[n - w60..n].iter().map(|b| b.close).sum::<f64>() / w60 as f64;
    let vol5: f64 = bars[n - w5..n]
        .iter()
        .map(|b| b.volume.max(0.0))
        .sum::<f64>()
        / w5 as f64;
    let vol20: f64 = bars[n - w20..n]
        .iter()
        .map(|b| b.volume.max(0.0))
        .sum::<f64>()
        / w20 as f64;
    let vol_ratio_5_20 = if vol20 > 1e-6 {
        ((vol5 / vol20) * 100.0).round() / 100.0
    } else {
        1.0
    };

    let mut rets = Vec::new();
    let mut up_days = 0usize;
    let mut valid_days = 0usize;
    for k in (n - w20).max(1)..n {
        if bars[k - 1].close > 0.0 {
            let r = bars[k].close / bars[k - 1].close - 1.0;
            rets.push(r);
            valid_days += 1;
            if r > 0.0 {
                up_days += 1;
            }
        }
    }
    let up_days_20_ratio_pct = if valid_days > 0 {
        ((up_days as f64 / valid_days as f64) * 100.0 * 10.0).round() / 10.0
    } else {
        50.0
    };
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
    let low250 = bars[n - w250..n]
        .iter()
        .map(|b| b.low)
        .fold(f64::INFINITY, f64::min);
    let high250 = bars[n - w250..n]
        .iter()
        .map(|b| b.high)
        .fold(0.0_f64, f64::max);
    let dd_from_high60 = if high60 > 0.0 {
        (((last / high60) - 1.0) * 100.0 * 100.0).round() / 100.0
    } else {
        0.0
    };
    let dd_from_high250 = if high250 > 0.0 {
        (((last / high250) - 1.0) * 100.0 * 100.0).round() / 100.0
    } else {
        0.0
    };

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
        "mom20_pct": ret_20d,
        "ret_5d_pct": ret_5d,
        "ret_20d_pct": ret_20d,
        "ret_60d_pct": ret_60d,
        "ret_120d_pct": ret_120d,
        "ret_250d_pct": ret_250d,
        "vol_ratio_5_20": vol_ratio_5_20,
        "up_days_20_ratio_pct": up_days_20_ratio_pct,
        "dd_from_high60_pct": dd_from_high60,
        "dd_from_high250_pct": dd_from_high250,
        "hv20_pct": (hv20 * 10.0).round() / 10.0,
        "hv20_text": format!("{:.1}%", hv20),
        "support": fmt_px(low60),
        "resistance": fmt_px(high60),
        "low250": fmt_px(low250),
        "high250": fmt_px(high250),
        "zone_tag": format!("支撑 {} · 压力 {}", fmt_px(low60), fmt_px(high60)),
        "prices": prices,
        "bars_count": n,
        "last_date": bars[n - 1].date,
    })
}

/// 纯函数：解析 `FinancialStatement` 近 4～8 期财务指标（同时兼容宽表指标行与科目窄表聚合行）。
pub(super) fn parse_financial_statement_periods(rows: &[Value]) -> Vec<Value> {
    #[derive(Default)]
    struct PeriodAcc {
        rev_yoy: Option<f64>,
        net_yoy: Option<f64>,
        roe: Option<f64>,
        gross_margin: Option<f64>,
        net_margin: Option<f64>,
        debt_ratio: Option<f64>,
        ocf_ratio: Option<f64>,
        rev_val: Option<f64>,
        net_val: Option<f64>,
        ocf_val: Option<f64>,
        assets_val: Option<f64>,
        liab_val: Option<f64>,
    }
    let mut by_period: std::collections::BTreeMap<String, PeriodAcc> =
        std::collections::BTreeMap::new();

    for row in rows {
        let period = extract_row_date(
            row,
            &[
                "reportDate",
                "endDate",
                "report_date",
                "end_date",
                "reportdate",
                "date",
            ],
        )
        .or_else(|| {
            row.get("reportDate")
                .or_else(|| row.get("endDate"))
                .or_else(|| row.get("report_date"))
                .or_else(|| row.get("end_date"))
                .or_else(|| row.get("reportdate"))
                .or_else(|| row.get("date"))
                .and_then(Value::as_str)
                .map(|s| s.trim().to_owned())
                .filter(|s| !s.is_empty())
        });
        let Some(period) = period else {
            continue;
        };
        let acc = by_period.entry(period).or_default();

        if acc.rev_yoy.is_none() {
            acc.rev_yoy = parse_opt_f64(
                row,
                &[
                    "revenueYoy",
                    "operatingRevenueYoy",
                    "revenue_yoy",
                    "totalOperatingRevenueYoy",
                    "or_yoy",
                ],
            );
        }
        if acc.net_yoy.is_none() {
            acc.net_yoy = parse_opt_f64(
                row,
                &[
                    "netProfitYoy",
                    "net_profit_yoy",
                    "parentNetProfitYoy",
                    "np_yoy",
                ],
            );
        }
        if acc.roe.is_none() {
            acc.roe = parse_opt_f64(
                row,
                &["roe", "roeWeighted", "roe_diluted", "roeAvg", "roe_waa"],
            );
        }
        if acc.gross_margin.is_none() {
            acc.gross_margin = parse_opt_f64(
                row,
                &[
                    "grossProfitMargin",
                    "gross_margin",
                    "grossMargin",
                    "saleGrossMargin",
                ],
            );
        }
        if acc.net_margin.is_none() {
            acc.net_margin = parse_opt_f64(
                row,
                &[
                    "netProfitMargin",
                    "net_margin",
                    "netMargin",
                    "netProfitRate",
                ],
            );
        }
        if acc.debt_ratio.is_none() {
            acc.debt_ratio = parse_opt_f64(
                row,
                &[
                    "debtToAssets",
                    "assetLiabilityRatio",
                    "debt_to_assets",
                    "debtRatio",
                ],
            );
        }
        if acc.ocf_ratio.is_none() {
            acc.ocf_ratio = parse_opt_f64(
                row,
                &["ocfToNetProfit", "ocfRatio", "netOperateCashFlowRatio"],
            );
        }

        if let Some(subj) = row
            .get("finstatementsubject")
            .or_else(|| row.get("subject"))
            .and_then(Value::as_str)
        {
            let val = parse_opt_f64(row, &["financevalue", "value", "amount"]);
            let yoy = parse_opt_f64(row, &["yoy", "yoy_pct", "growth"]);
            if subj.contains("营业总收入") || subj == "营业收入" {
                if acc.rev_yoy.is_none() {
                    acc.rev_yoy = yoy;
                }
                if acc.rev_val.is_none() {
                    acc.rev_val = val;
                }
            } else if (subj.contains("归属于母公司") && subj.contains("净利润")) || subj == "净利润"
            {
                if acc.net_yoy.is_none() {
                    acc.net_yoy = yoy;
                }
                if acc.net_val.is_none() {
                    acc.net_val = val;
                }
            } else if subj.contains("净资产收益率") || subj.eq_ignore_ascii_case("ROE") {
                if acc.roe.is_none() {
                    acc.roe = val;
                }
            } else if subj.contains("销售毛利率") || subj.contains("毛利率") {
                if acc.gross_margin.is_none() {
                    acc.gross_margin = val;
                }
            } else if subj.contains("销售净利率") || subj.contains("净利率") {
                if acc.net_margin.is_none() {
                    acc.net_margin = val;
                }
            } else if subj.contains("资产负债率") {
                if acc.debt_ratio.is_none() {
                    acc.debt_ratio = val;
                }
            } else if subj.contains("经营活动产生的现金流量净额") {
                if acc.ocf_val.is_none() {
                    acc.ocf_val = val;
                }
            } else if subj == "资产总计" || subj == "总资产" {
                if acc.assets_val.is_none() {
                    acc.assets_val = val;
                }
            } else if (subj == "负债合计" || subj == "总负债") && acc.liab_val.is_none() {
                acc.liab_val = val;
            }
        }
    }

    let mut out: Vec<(String, Value)> = by_period
        .into_iter()
        .filter_map(|(period, mut acc)| {
            if acc.net_margin.is_none()
                && let (Some(n), Some(r)) = (acc.net_val, acc.rev_val)
                && r.abs() > 1e-6
            {
                acc.net_margin = Some((n / r) * 100.0);
            }
            if acc.debt_ratio.is_none()
                && let (Some(l), Some(a)) = (acc.liab_val, acc.assets_val)
                && a.abs() > 1e-6
            {
                acc.debt_ratio = Some((l / a) * 100.0);
            }
            if acc.ocf_ratio.is_none()
                && let (Some(o), Some(n)) = (acc.ocf_val, acc.net_val)
                && n.abs() > 1e-6
            {
                acc.ocf_ratio = Some(o / n);
            }
            let has_any = acc.rev_yoy.is_some()
                || acc.net_yoy.is_some()
                || acc.roe.is_some()
                || acc.gross_margin.is_some()
                || acc.net_margin.is_some()
                || acc.debt_ratio.is_some()
                || acc.ocf_ratio.is_some();
            if !has_any {
                return None;
            }
            let val = json!({
                "period": period,
                "rev": acc.rev_yoy.map(|v| format!("{v:+.1}%")).unwrap_or_else(|| "—".into()),
                "net": acc.net_yoy.map(|v| format!("{v:+.1}%")).unwrap_or_else(|| "—".into()),
                "roe": acc.roe.map(|v| format!("{v:.1}%")).unwrap_or_else(|| "—".into()),
                "gross_margin": acc.gross_margin.map(|v| format!("{v:.1}%")).unwrap_or_else(|| "—".into()),
                "net_margin": acc.net_margin.map(|v| format!("{v:.1}%")).unwrap_or_else(|| "—".into()),
                "debt_ratio": acc.debt_ratio.map(|v| format!("{v:.1}%")).unwrap_or_else(|| "—".into()),
                "ocf": acc.ocf_ratio.map(|v| format!("{v:.2}")).unwrap_or_else(|| "—".into()),
            });
            Some((period, val))
        })
        .collect();
    out.sort_by(|a, b| b.0.cmp(&a.0));
    out.into_iter().take(8).map(|(_, v)| v).collect()
}

/// 纯函数：解析 `StockValueAnalysis` 历史估值序列并实算最新 PE-TTM / PB 分位点、PS 与股息率。
pub(super) fn parse_valuation_with_percentiles(rows: &[Value]) -> Option<Value> {
    if rows.is_empty() {
        return None;
    }
    let mut dated: Vec<(String, &Value)> = rows
        .iter()
        .enumerate()
        .map(|(i, r)| {
            let d = extract_row_date(
                r,
                &[
                    "trading_date",
                    "trade_date",
                    "date",
                    "tradingdate",
                    "end_date",
                ],
            )
            .unwrap_or_else(|| format!("0000-{i:06}"));
            (d, r)
        })
        .collect();
    dated.sort_by(|a, b| a.0.cmp(&b.0));

    let mut pe_hist = Vec::new();
    let mut pb_hist = Vec::new();
    let mut latest_pe = None;
    let mut latest_pb = None;
    let mut latest_ps = None;
    let mut latest_dv = None;
    let mut latest_date = String::new();

    for (d, r) in &dated {
        if let Some(pe) = parse_opt_f64(r, &["peTtm", "pe_ttm", "pettm", "pe_lyr", "peLyr", "pe"])
            && pe > 0.0
            && pe < 5000.0
        {
            pe_hist.push(pe);
            latest_pe = Some(pe);
        }
        if let Some(pb) = parse_opt_f64(r, &["pb", "pbMrq", "pb_mrq", "pbmrq"])
            && pb > 0.0
            && pb < 500.0
        {
            pb_hist.push(pb);
            latest_pb = Some(pb);
        }
        if let Some(ps) = parse_opt_f64(r, &["psTtm", "ps_ttm", "psttm", "ps"])
            && ps > 0.0
        {
            latest_ps = Some(ps);
        }
        if let Some(dv) = parse_opt_f64(
            r,
            &[
                "dividendYield",
                "dividend_yield",
                "dv_ttm",
                "dvTtm",
                "dividendratio",
                "dvRatio",
            ],
        ) && dv >= 0.0
        {
            latest_dv = Some(dv);
        }
        if !d.starts_with("0000-") {
            latest_date = d.clone();
        }
    }
    if latest_pe.is_none() && latest_pb.is_none() && latest_ps.is_none() && latest_dv.is_none() {
        return None;
    }
    let calc_pct = |hist: &[f64], cur: Option<f64>| -> Option<f64> {
        let cur_v = cur?;
        if hist.len() < 3 {
            return None;
        }
        let le_cnt = hist.iter().filter(|&&x| x <= cur_v).count();
        Some(((le_cnt as f64 / hist.len() as f64) * 100.0 * 10.0).round() / 10.0)
    };
    let pe_pct = calc_pct(&pe_hist, latest_pe);
    let pb_pct = calc_pct(&pb_hist, latest_pb);

    Some(json!({
        "as_of": latest_date,
        "sample_count": dated.len(),
        "pe_ttm": latest_pe,
        "pe_text": latest_pe.map(|v| format!("{v:.1}x")).unwrap_or_else(|| "—".into()),
        "pe_pct": pe_pct.map(|v| format!("历史 {v:.0}% 分位 ({}样本)", pe_hist.len())).unwrap_or_else(|| "实时单期截面".into()),
        "pb": latest_pb,
        "pb_text": latest_pb.map(|v| format!("{v:.2}x")).unwrap_or_else(|| "—".into()),
        "pb_pct": pb_pct.map(|v| format!("历史 {v:.0}% 分位 ({}样本)", pb_hist.len())).unwrap_or_else(|| "实时单期截面".into()),
        "ps_text": latest_ps.map(|v| format!("{v:.2}x")).unwrap_or_else(|| "—".into()),
        "dividend_yield_text": latest_dv.map(|v| format!("{v:.2}%")).unwrap_or_else(|| "—".into()),
    }))
}

/// 纯函数：解析 `AStockCashFlow` 近 5～10 日主力分档净买入额与连续净流入/流出天数。
/// 铁律：严禁误将恒等于总成交额的 `totalbuyvalue` / `totalsellvalue` 当作主动买盘！
pub(super) fn parse_cash_flow_main_force(rows: &[Value]) -> Option<Value> {
    if rows.is_empty() {
        return None;
    }
    let mut daily: Vec<(String, f64, Option<f64>)> = rows
        .iter()
        .enumerate()
        .filter_map(|(i, r)| {
            let d = extract_row_date(r, &["tradingdate", "trading_date", "trade_date", "date"])
                .unwrap_or_else(|| format!("0000-{i:06}"));
            let main_net = parse_opt_f64(
                r,
                &[
                    "largenetbuyvaluedde",
                    "largeNetBuyValueDde",
                    "mainnetvalue",
                    "mainNetInflow",
                    "main_net_inflow",
                ],
            )
            .or_else(|| {
                let huge = parse_opt_f64(r, &["hugenetbuyvalue", "hugeNetBuyValue"]);
                let large = parse_opt_f64(r, &["largenetbuyvalue", "largeNetBuyValue"]);
                match (huge, large) {
                    (Some(h), Some(l)) => Some(h + l),
                    (Some(h), None) => Some(h),
                    (None, Some(l)) => Some(l),
                    (None, None) => None,
                }
            })
            .or_else(|| {
                let hb = parse_opt_f64(r, &["hugebuyvalue", "hugeBuyValue"])?;
                let hs = parse_opt_f64(r, &["hugesellvalue", "hugeSellValue"])?;
                let lb = parse_opt_f64(r, &["largebuyvalue", "largeBuyValue"]).unwrap_or(0.0);
                let ls = parse_opt_f64(r, &["largesellvalue", "largeSellValue"]).unwrap_or(0.0);
                Some((hb - hs) + (lb - ls))
            })?;
            let ratio = parse_opt_f64(
                r,
                &["largenetbuyratiodde", "largeNetBuyRatioDde", "mainNetRatio"],
            );
            Some((d, main_net, ratio))
        })
        .collect();
    if daily.is_empty() {
        return None;
    }
    daily.sort_by(|a, b| b.0.cmp(&a.0));
    daily.dedup_by(|a, b| !a.0.starts_with("0000-") && a.0 == b.0);

    let take5: Vec<_> = daily.iter().take(5).collect();
    let take10: Vec<_> = daily.iter().take(10).collect();
    let net_5d: f64 = take5.iter().map(|x| x.1).sum();
    let net_10d: f64 = take10.iter().map(|x| x.1).sum();
    let latest_net = daily[0].1;
    let latest_ratio = daily[0].2;

    let mut streak: i64 = 0;
    let first_sign = if latest_net > 0.0 {
        1
    } else if latest_net < 0.0 {
        -1
    } else {
        0
    };
    if first_sign != 0 {
        for (_, v, _) in &daily {
            if (first_sign > 0 && *v > 0.0) || (first_sign < 0 && *v < 0.0) {
                streak += first_sign;
            } else {
                break;
            }
        }
    }

    let fmt_yuan = |v: f64| -> String {
        let abs = v.abs();
        if abs >= 1e8 {
            format!("{:+.2} 亿元", v / 1e8)
        } else if abs >= 1e4 {
            format!("{:+.1} 万元", v / 1e4)
        } else {
            format!("{:+.0} 元", v)
        }
    };
    let streak_label = if streak > 0 {
        format!("连续 {streak} 个交易日主力净流入")
    } else if streak < 0 {
        format!("连续 {} 个交易日主力净流出", streak.abs())
    } else {
        "最新交易日主力净额持平".into()
    };

    Some(json!({
        "latest_date": if daily[0].0.starts_with("0000-") { "" } else { daily[0].0.as_str() },
        "days_sampled": take10.len(),
        "latest_net_yuan": latest_net,
        "latest_net_text": fmt_yuan(latest_net),
        "latest_ratio_text": latest_ratio.map(|r| format!("{r:+.2}%")).unwrap_or_else(|| "—".into()),
        "net_5d_yuan": net_5d,
        "net_5d_text": fmt_yuan(net_5d),
        "net_10d_yuan": net_10d,
        "net_10d_text": fmt_yuan(net_10d),
        "streak_days": streak,
        "streak_label": streak_label,
    }))
}

#[allow(clippy::too_many_arguments)]
fn build_grounded_6_sections(
    sym: &str,
    name: &str,
    metrics: &Value,
    company_profile: &str,
    industry_text: &str,
    fin_rows: &[Value],
    val_summary: Option<&Value>,
    cap_summary: Option<&Value>,
    consensus_text: Option<&str>,
    report: &Value,
) -> Vec<Value> {
    let price = report["price"].as_str().unwrap_or("—");
    let chg = report["chg"].as_str().unwrap_or("0.00%");
    let basis_lbl = report["price_basis_label"].as_str().unwrap_or("最近收盘");
    let ma20 = metrics["ma20"].as_f64().unwrap_or(0.0);
    let ma60 = metrics["ma60"].as_f64().unwrap_or(0.0);
    let hv20 = metrics["hv20_text"].as_str().unwrap_or("—");
    let ret5 = metrics["ret_5d_pct"].as_f64().unwrap_or(0.0);
    let ret20 = metrics["ret_20d_pct"].as_f64().unwrap_or(0.0);
    let ret60 = metrics["ret_60d_pct"].as_f64().unwrap_or(0.0);
    let ret120 = metrics["ret_120d_pct"].as_f64().unwrap_or(0.0);
    let ret250 = metrics["ret_250d_pct"].as_f64().unwrap_or(0.0);
    let vol_ratio = metrics["vol_ratio_5_20"].as_f64().unwrap_or(1.0);
    let up_ratio = metrics["up_days_20_ratio_pct"].as_f64().unwrap_or(50.0);
    let dd60 = metrics["dd_from_high60_pct"].as_f64().unwrap_or(0.0);
    let dd250 = metrics["dd_from_high250_pct"].as_f64().unwrap_or(0.0);
    let zone = metrics["zone_tag"].as_str().unwrap_or("—");

    let fin_p1 = if let Some(first) = fin_rows.first() {
        format!(
            "最新披露报告期（{}）核心财务切片：营收同比 {}，归母净利同比 {}，ROE {}，毛利率 {}，净利率 {}，资产负债率 {}，经营现金流/净利比 {}（共实采 {} 个报告期序列）。",
            first["period"].as_str().unwrap_or("—"),
            first["rev"].as_str().unwrap_or("—"),
            first["net"].as_str().unwrap_or("—"),
            first["roe"].as_str().unwrap_or("—"),
            first["gross_margin"].as_str().unwrap_or("—"),
            first["net_margin"].as_str().unwrap_or("—"),
            first["debt_ratio"].as_str().unwrap_or("—"),
            first["ocf"].as_str().unwrap_or("—"),
            fin_rows.len()
        )
    } else {
        "当前未接入多期财报切片（或标的属于场内 ETF 基金），系统严格保持零编造；已开通「财务与基本面」模块的 A 股个股将自动展示近 4～8 期 PIT 财务趋势。".to_owned()
    };
    let fin_p2 = if fin_rows.len() >= 2 {
        let prev = &fin_rows[1];
        format!(
            "对比上一报告期（{}：营收同比 {} · 净利同比 {} · ROE {}），在回测中须严格以法定公告披露次一交易日（PIT）作为因子生效锚点，杜绝将期末日数据提前泄露至历史 K 线。",
            prev["period"].as_str().unwrap_or("—"),
            prev["rev"].as_str().unwrap_or("—"),
            prev["net"].as_str().unwrap_or("—"),
            prev["roe"].as_str().unwrap_or("—"),
        )
    } else {
        "在量化策略转化时，建议结合财报披露窗口静默守卫规避业绩跳空波动。".to_owned()
    };

    let val_p = if let Some(v) = val_summary {
        format!(
            "估值水位实测（截至 {}）：PE-TTM {}（{}），PB {}（{}），PS {}，股息率 {}。",
            v["as_of"].as_str().unwrap_or("最新交易日"),
            v["pe_text"].as_str().unwrap_or("—"),
            v["pe_pct"].as_str().unwrap_or("—"),
            v["pb_text"].as_str().unwrap_or("—"),
            v["pb_pct"].as_str().unwrap_or("—"),
            v["ps_text"].as_str().unwrap_or("—"),
            v["dividend_yield_text"].as_str().unwrap_or("—"),
        )
    } else {
        format!(
            "估值维度：当前记录 PE-TTM {}（{}）、PB {}（{}）；点亮「估值与因子」模块可实算长周期历史分位水位。",
            report["pe"].as_str().unwrap_or("—"),
            report["pe_pct"].as_str().unwrap_or("—"),
            report["pb"].as_str().unwrap_or("—"),
            report["pb_pct"].as_str().unwrap_or("—"),
        )
    };
    let cap_p = if let Some(c) = cap_summary {
        format!(
            "主力分档资金流向（严格按大单与超大单净额统计，剔除总成交额恒等项）：最新日主力净额 {}（占比 {}），近 5 日累计 {}，近 10 日累计 {}，{}。",
            c["latest_net_text"].as_str().unwrap_or("—"),
            c["latest_ratio_text"].as_str().unwrap_or("—"),
            c["net_5d_text"].as_str().unwrap_or("—"),
            c["net_10d_text"].as_str().unwrap_or("—"),
            c["streak_label"].as_str().unwrap_or("—"),
        )
    } else {
        "资金微观结构：尚未启用「资金流与微观结构」模块，开启后可追踪近 5～10 日主力大单净买入与连续流入/流出节奏。".to_owned()
    };
    let cons_p = consensus_text
        .filter(|s| !s.trim().is_empty())
        .map(str::to_owned)
        .unwrap_or_else(|| {
            "一致预期维度：未启用或当前标的暂无机构预测 EPS 序列（系统严格过滤一切买卖评级与目标价表述）。".to_owned()
        });

    let bull_lines: Vec<String> = report["bulls"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|b| {
            Some(format!(
                "多方观察 · {}：{}",
                b["title"].as_str()?,
                b["body"].as_str()?
            ))
        })
        .collect();
    let bear_lines: Vec<String> = report["bears"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|b| {
            Some(format!(
                "空方审视 · {}：{}",
                b["title"].as_str()?,
                b["body"].as_str()?
            ))
        })
        .collect();

    vec![
        json!({
            "id": "sec_1",
            "key": "sec_1_summary",
            "title": "一、执行摘要与标的画像",
            "module_tag": basis_lbl,
            "badge": basis_lbl,
            "expert": "首席裁判 × 行业分析师",
            "module_codes": ["basic", "index_sector"],
            "summary": report["memo_thesis"].as_str().unwrap_or(""),
            "key_metrics": [
                {"label": "最新报价", "value": format!("{price} ({chg})")},
                {"label": "价格口径", "value": basis_lbl},
                {"label": "行业/板块", "value": if industry_text.is_empty() { "A股 / 场内标的" } else { industry_text }},
                {"label": "样本长度", "value": format!("{} 根日线", metrics["bars_count"].as_u64().unwrap_or(0))},
            ],
            "metrics": [
                {"label": "最新报价", "value": format!("{price} ({chg})")},
                {"label": "价格口径", "value": basis_lbl},
                {"label": "行业/板块", "value": if industry_text.is_empty() { "A股 / 场内标的" } else { industry_text }},
                {"label": "样本长度", "value": format!("{} 根日线", metrics["bars_count"].as_u64().unwrap_or(0))},
            ],
            "paragraphs": [
                format!(
                    "{name}（{sym}）当前价格 {price}（单日 {chg}，口径：{basis_lbl}）。{}{}",
                    if industry_text.is_empty() { String::new() } else { format!("行业归属：{industry_text}。") },
                    if company_profile.is_empty() { String::new() } else { format!("主体概况：{company_profile}") }
                ),
                report["pros"].as_str().unwrap_or("").to_owned(),
            ],
            "bullets": [
                format!("数据源通道：{}", report["data_source"].as_str().unwrap_or("—")),
                format!("参会唤醒席位：{}", report["awake_experts"].as_array().map(|a| a.len()).unwrap_or(1)),
            ],
            "highlights": [
                format!("数据源通道：{}", report["data_source"].as_str().unwrap_or("—")),
                format!("参会唤醒席位：{}", report["awake_experts"].as_array().map(|a| a.len()).unwrap_or(1)),
            ],
        }),
        json!({
            "id": "sec_2",
            "key": "sec_2_price_vol",
            "title": "二、量价趋势、波动率与关键区间结构",
            "module_tag": format!("量价趋势 · HV20 {hv20}"),
            "badge": format!("HV20 {hv20}"),
            "expert": "量价与技术分析师",
            "module_codes": ["basic", "intraday"],
            "summary": format!("MA20={ma20:.2} · MA60={ma60:.2} · 5/20均量比 {vol_ratio:.2}x · {zone}"),
            "key_metrics": [
                {"label": "5D / 20D 涨跌", "value": format!("{ret5:+.2}% / {ret20:+.2}%")},
                {"label": "60D / 250D 涨跌", "value": format!("{ret60:+.2}% / {ret250:+.2}%")},
                {"label": "5/20日均量比", "value": format!("{vol_ratio:.2}x")},
                {"label": "近20日阳线占比", "value": format!("{up_ratio:.1}%")},
                {"label": "距60D/250D高点", "value": format!("{dd60:+.2}% / {dd250:+.2}%")},
                {"label": "20日年化波动", "value": hv20},
            ],
            "metrics": [
                {"label": "5D / 20D 涨跌", "value": format!("{ret5:+.2}% / {ret20:+.2}%")},
                {"label": "60D / 250D 涨跌", "value": format!("{ret60:+.2}% / {ret250:+.2}%")},
                {"label": "5/20日均量比", "value": format!("{vol_ratio:.2}x")},
                {"label": "近20日阳线占比", "value": format!("{up_ratio:.1}%")},
                {"label": "距60D/250D高点", "value": format!("{dd60:+.2}% / {dd250:+.2}%")},
                {"label": "20日年化波动", "value": hv20},
            ],
            "paragraphs": [
                format!(
                    "多周期动量切片：近 5 日 {ret5:+.2}%、近 20 日 {ret20:+.2}%、近 60 日 {ret60:+.2}%、近 120 日 {ret120:+.2}%、近 250 日 {ret250:+.2}%；当前 MA20={ma20:.2}、MA60={ma60:.2}。"
                ),
                format!(
                    "成交与波动结构：5/20 日均量比为 {vol_ratio:.2} 倍，近 20 日收阳占比 {up_ratio:.1}%，20 日年化波动率 {hv20}；当前价格距近 60 日高点回撤 {dd60:+.2}%、距 250 日高点回撤 {dd250:+.2}%，近 60 日关键边界 {zone}。"
                ),
            ],
            "bullets": [zone.to_owned(), format!("250日高低区间：{} ~ {}", metrics["low250"].as_str().unwrap_or("—"), metrics["high250"].as_str().unwrap_or("—"))],
            "highlights": [zone.to_owned(), format!("250日高低区间：{} ~ {}", metrics["low250"].as_str().unwrap_or("—"), metrics["high250"].as_str().unwrap_or("—"))],
        }),
        json!({
            "id": "sec_3",
            "key": "sec_3_financial_pit",
            "title": "三、财务质量与 PIT 趋势体检",
            "module_tag": if fin_rows.is_empty() { "待点亮财务模块".into() } else { format!("财务 PIT · 实采 {} 期", fin_rows.len()) },
            "badge": if fin_rows.is_empty() { "待点亮财务模块".into() } else { format!("实采 {} 期", fin_rows.len()) },
            "expert": "财务质量与 PIT 排雷专家",
            "module_codes": ["financial"],
            "summary": format!("ROE {} · 历史报告期 {} 期", report["roe"].as_str().unwrap_or("—"), fin_rows.len()),
            "key_metrics": [
                {"label": "最新 ROE", "value": report["roe"].as_str().unwrap_or("—")},
                {"label": "实采期数", "value": format!("{} 期", fin_rows.len())},
            ],
            "metrics": [
                {"label": "最新 ROE", "value": report["roe"].as_str().unwrap_or("—")},
                {"label": "实采期数", "value": format!("{} 期", fin_rows.len())},
            ],
            "paragraphs": [fin_p1, fin_p2],
            "bullets": ["严格遵循法定公告次日生效（PIT 无前视偏差）"],
            "highlights": ["严格遵循法定公告次日生效（PIT 无前视偏差）"],
        }),
        json!({
            "id": "sec_4",
            "key": "sec_4_val_cap_consensus",
            "title": "四、估值水位、资金流向与一致预期",
            "module_tag": format!("估值与资金 · PE {}", report["pe"].as_str().unwrap_or("—")),
            "badge": format!("PE {}", report["pe"].as_str().unwrap_or("—")),
            "expert": "估值因子 × 资金流向专家",
            "module_codes": ["valuation", "capital", "research"],
            "summary": format!("PE {} · PB {} · {}", report["pe"].as_str().unwrap_or("—"), report["pb"].as_str().unwrap_or("—"), cap_summary.and_then(|c| c["streak_label"].as_str()).unwrap_or("资金流待解锁")),
            "key_metrics": [
                {"label": "PE-TTM", "value": report["pe"].as_str().unwrap_or("—")},
                {"label": "PB", "value": report["pb"].as_str().unwrap_or("—")},
                {"label": "5日主力净额", "value": cap_summary.and_then(|c| c["net_5d_text"].as_str()).unwrap_or("—")},
                {"label": "10日主力净额", "value": cap_summary.and_then(|c| c["net_10d_text"].as_str()).unwrap_or("—")},
            ],
            "metrics": [
                {"label": "PE-TTM", "value": report["pe"].as_str().unwrap_or("—")},
                {"label": "PB", "value": report["pb"].as_str().unwrap_or("—")},
                {"label": "5日主力净额", "value": cap_summary.and_then(|c| c["net_5d_text"].as_str()).unwrap_or("—")},
                {"label": "10日主力净额", "value": cap_summary.and_then(|c| c["net_10d_text"].as_str()).unwrap_or("—")},
            ],
            "paragraphs": [val_p, cap_p, cons_p],
            "bullets": ["仅读取主力分档净额，严禁将总成交额误作主动买盘", "零买卖评级与零目标价"],
            "highlights": ["仅读取主力分档净额，严禁将总成交额误作主动买盘", "零买卖评级与零目标价"],
        }),
        json!({
            "id": "sec_5",
            "key": "sec_5_debate_judge",
            "title": "五、多空核心分歧与裁判客观综述",
            "module_tag": report["debate_mode"].as_str().unwrap_or("grounded_offline"),
            "badge": report["debate_mode"].as_str().unwrap_or("grounded_offline"),
            "expert": "多空辩论 × 独立风险裁判",
            "module_codes": ["basic", "financial", "valuation", "capital"],
            "summary": report["judge"].as_str().unwrap_or(""),
            "key_metrics": [],
            "metrics": [],
            "paragraphs": [
                if bull_lines.is_empty() { report["pros"].as_str().unwrap_or("").to_owned() } else { bull_lines.join("；") },
                if bear_lines.is_empty() { report["risks"].as_str().unwrap_or("").to_owned() } else { bear_lines.join("；") },
                format!("裁判席客观综述：{}", report["judge"].as_str().unwrap_or("")),
            ],
            "bullets": [report["debate_models"].as_str().unwrap_or("").to_owned()],
            "highlights": [report["debate_models"].as_str().unwrap_or("").to_owned()],
        }),
        json!({
            "id": "sec_6",
            "key": "sec_6_risk_quant",
            "title": "六、风险观察清单与可量化策略转化路径",
            "module_tag": "可送入策略工坊验真",
            "badge": "可送入策略工坊验真",
            "expert": "首席量化架构师",
            "module_codes": ["basic"],
            "summary": report["memo_quant_hint"].as_str().unwrap_or(""),
            "key_metrics": [],
            "metrics": [],
            "paragraphs": [
                format!("核心风险观察清单：{}", report["risks"].as_str().unwrap_or("")),
                format!("量化规则转化建议：{}", report["memo_quant_hint"].as_str().unwrap_or("")),
            ],
            "bullets": ["仅供个人量化研究参考，不构成任何投资建议"],
            "highlights": ["仅供个人量化研究参考，不构成任何投资建议"],
        }),
    ]
}

fn merge_llm_sections_with_baseline(
    llm_sections: Option<&Vec<Value>>,
    baseline: Vec<Value>,
) -> Vec<Value> {
    let Some(arr) = llm_sections else {
        return baseline;
    };
    if arr.is_empty() {
        return baseline;
    }
    baseline
        .into_iter()
        .enumerate()
        .map(|(idx, mut base_sec)| {
            let key = base_sec["key"].as_str().unwrap_or("").to_owned();
            let matched = arr
                .iter()
                .find(|s| s["key"].as_str() == Some(key.as_str()))
                .or_else(|| arr.get(idx));
            if let Some(m) = matched {
                if let Some(s) = m["summary"].as_str()
                    && !s.trim().is_empty()
                {
                    base_sec["summary"] =
                        json!(studio_llm::sanitize_neutral_research_text(s.trim()));
                }
                if let Some(paras) = m["paragraphs"].as_array() {
                    let clean_p: Vec<String> = paras
                        .iter()
                        .filter_map(Value::as_str)
                        .map(|p| studio_llm::sanitize_neutral_research_text(p.trim()))
                        .filter(|p| !p.is_empty())
                        .collect();
                    if !clean_p.is_empty() {
                        base_sec["paragraphs"] = json!(clean_p);
                    }
                }
                if let Some(hls) = m["bullets"]
                    .as_array()
                    .or_else(|| m["highlights"].as_array())
                {
                    let clean_h: Vec<String> = hls
                        .iter()
                        .filter_map(Value::as_str)
                        .map(|h| studio_llm::sanitize_neutral_research_text(h.trim()))
                        .filter(|h| !h.is_empty())
                        .collect();
                    if !clean_h.is_empty() {
                        base_sec["bullets"] = json!(clean_h);
                        base_sec["highlights"] = json!(clean_h);
                    }
                }
            }
            base_sec
        })
        .collect()
}

/// 投研部 6 章节深度研报生成：多维模块真实采数 + 4 阶段实时进度 + 异构双模型辩论 + 10 版本历史归档。
pub(super) async fn post_research_sync(
    State(state): State<AppState>,
    Path(symbol): Path<String>,
) -> Result<Json<Value>, AppError> {
    let sym = normalize_symbol(&symbol);
    let started = Instant::now();
    let market_cfg = state.config.market_key.is_some();

    let mut progress_guard = ResearchProgressGuard {
        state: state.clone(),
        symbol: sym.clone(),
        started,
        completed: false,
    };
    set_research_progress(
        &state,
        &sym,
        true,
        0,
        "正在读取数据枢纽权限并按北京时间时段采集日线与扩展模块…",
        started,
    );

    let cfg_clone = (*state.config).clone();
    let (name, in_pool, annotated_experts, providers, enabled_mods, unlocked_mods) =
        store_of(&state)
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
                        .unwrap_or_else(|| {
                            BUILTIN_CN_SYMBOLS
                                .iter()
                                .find(|(s, _, _, _)| *s == sym)
                                .map(|(_, n, _, _)| (*n).to_owned())
                                .unwrap_or_else(|| sym.clone())
                        });
                    let hub = build_data_hub_payload(db, market_cfg)?;
                    let experts: Vec<ResearchExpert> = load_json_rows(
                        db,
                        "SELECT body_json FROM research_experts ORDER BY sort_order ASC, id ASC",
                    )?;
                    let mut prs: Vec<LlmProvider> = load_json_rows(
                        db,
                        "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
                    )?;
                    studio_llm::hydrate_providers(&cfg_clone, &mut prs);
                    let annotated = annotate_experts_with_hub_and_providers(&experts, &hub, &prs);
                    let enabled_codes = load_enabled_hub_modules(db, market_cfg)?;
                    let unlocked_codes = load_unlocked_hub_modules(db, market_cfg)?;
                    Ok((nm, in_pool, annotated, prs, enabled_codes, unlocked_codes))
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

    let (bars_opt, data_source) = fetch_symbol_daily_bars(&state, &sym, 380, 20).await;
    let bars_for_metrics = bars_opt
        .clone()
        .unwrap_or_else(|| studio_backtest::synthetic_bars_for_symbol(&sym));
    let mut metrics = compute_bar_metrics(&bars_for_metrics);

    let intraday_allowed = market_cfg
        && unlocked_mods
            .as_ref()
            .map(|u| u.iter().any(|m| m == "intraday"))
            .unwrap_or(enabled_mods.iter().any(|m| m == "intraday"));
    let now_utc = Utc::now();
    let session_info = crate::market::classify_cn_market_session(now_utc);
    let mut market_session = session_info.session.clone();
    let mut price_basis = match session_info.session.as_str() {
        "pre_market" => "prev_close".to_owned(),
        "intraday" => "intraday".to_owned(),
        _ => "today_close".to_owned(),
    };
    let mut price_as_of = metrics["last_date"].as_str().unwrap_or("").to_owned();
    let mut price_basis_label = match session_info.session.as_str() {
        "pre_market" => format!("盘前 · 上交易日收盘 {price_as_of}"),
        _ if !session_info.is_trading_day => format!("最近收盘 · {price_as_of}"),
        _ => format!("当日收盘 · {price_as_of}"),
    };
    let mut price_degraded = false;
    let mut price_notice = String::new();

    if let Ok(live_q) = crate::market::fetch_quotes_via_session_bars(
        &state.config,
        std::slice::from_ref(&sym),
        now_utc,
        intraday_allowed,
        true,
    )
    .await
        && let Some(qrow) = live_q["data"].as_array().and_then(|a| a.first())
        && let Some(lpx) = qrow["last_price"].as_f64()
        && lpx > 0.0
    {
        let chg_p = qrow["change_pct"].as_f64().unwrap_or(0.0);
        let px_fmt = format_pool_price(&sym, lpx);
        let (chg_fmt, is_neg) = format_pool_chg(chg_p);
        metrics["last"] = json!(lpx);
        metrics["price_text"] = json!(format!("¥{px_fmt}"));
        metrics["chg_pct"] = json!((chg_p * 100.0).round() / 100.0);
        metrics["chg_text"] = json!(chg_fmt);
        metrics["is_neg"] = json!(is_neg);
        if let Some(ms) = qrow["market_session"].as_str() {
            market_session = ms.to_owned();
        }
        if let Some(pb) = qrow["price_basis"].as_str() {
            price_basis = pb.to_owned();
        }
        if let Some(pbl) = qrow["price_basis_label"].as_str() {
            price_basis_label = pbl.to_owned();
        }
        if let Some(pao) = qrow["price_as_of"].as_str() {
            price_as_of = pao.to_owned();
        }
        price_degraded = qrow["price_degraded"].as_bool().unwrap_or(false);
        price_notice = qrow["price_notice"].as_str().unwrap_or("").to_owned();
    }

    let is_etf_or_idx = sym.contains(":51")
        || sym.contains(":56")
        || sym.contains(":58")
        || sym.contains(":15")
        || sym.contains(":000300")
        || sym.contains(":399");
    let dot_sym = crate::market::exchange_dot_symbol(&sym);
    let mut paid_evidence: Vec<String> = Vec::new();
    let mut module_gaps: Vec<String> = Vec::new();
    let mut data_modules_used: Vec<String> = vec!["basic".into()];
    if price_basis == "intraday" && !price_degraded {
        data_modules_used.push("intraday".into());
    }
    let mut company_profile = String::new();
    let mut industry_text = String::new();
    let mut live_fin_rows: Vec<Value> = Vec::new();
    let mut val_summary_opt: Option<Value> = None;
    let mut cap_summary_opt: Option<Value> = None;
    let mut live_pe_text: Option<String> = None;
    let mut live_pe_pct_text: Option<String> = None;
    let mut live_pb_text: Option<String> = None;
    let mut live_pb_pct_text: Option<String> = None;
    let mut live_roe_text: Option<String> = None;
    let mut live_consensus_text: Option<String> = None;

    if market_cfg {
        if !is_etf_or_idx {
            let body = crate::sparkdata_v1_wire::equity_operation_body(
                std::slice::from_ref(&dot_sym),
                &[("pageNo", json!(1)), ("pageSize", json!(2))],
            );
            if let Ok(resp) = crate::data_gateway::request(
                &state.config,
                "/v1/data/operations/CompanyBasicInfo",
                &[],
                Some(body),
            )
            .await
                && let Some(r) = extract_operation_rows(&resp).first()
            {
                let board = r
                    .get("markettype")
                    .or_else(|| r.get("boardName"))
                    .or_else(|| r.get("exchange"))
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .trim();
                let list_dt = r
                    .get("listdate")
                    .or_else(|| r.get("listDate"))
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .trim();
                let main_biz: String = r
                    .get("mainbusiness")
                    .or_else(|| r.get("mainBusiness"))
                    .or_else(|| r.get("businessscope"))
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .trim()
                    .chars()
                    .take(90)
                    .collect();
                let mut parts = Vec::new();
                if !board.is_empty() {
                    parts.push(format!("板块：{board}"));
                }
                if !list_dt.is_empty() {
                    parts.push(format!("上市日：{list_dt}"));
                }
                if !main_biz.is_empty() {
                    parts.push(format!("主营：{main_biz}"));
                }
                if !parts.is_empty() {
                    company_profile =
                        studio_llm::sanitize_neutral_research_text(&parts.join(" · "));
                }
            }
        }

        if enabled_mods.iter().any(|m| m == "index_sector") && !is_etf_or_idx {
            let body = crate::sparkdata_v1_wire::equity_operation_body(
                std::slice::from_ref(&dot_sym),
                &[],
            );
            match crate::data_gateway::request(
                &state.config,
                "/v1/data/operations/StockBelongIndustry",
                &[],
                Some(body),
            )
            .await
            {
                Ok(resp) => {
                    let rows = extract_operation_rows(&resp);
                    let picked = rows
                        .iter()
                        .find(|r| r.to_string().contains("SW") || r.to_string().contains("申万"))
                        .or_else(|| rows.first());
                    if let Some(r) = picked {
                        let l1 = r
                            .get("firstindustryname")
                            .or_else(|| r.get("industryName1"))
                            .or_else(|| r.get("industryname"))
                            .or_else(|| r.get("industryName"))
                            .and_then(Value::as_str)
                            .unwrap_or("")
                            .trim();
                        let l2 = r
                            .get("secondindustryname")
                            .or_else(|| r.get("industryName2"))
                            .and_then(Value::as_str)
                            .unwrap_or("")
                            .trim();
                        industry_text = match (l1.is_empty(), l2.is_empty()) {
                            (false, false) => format!("申万 {l1} / {l2}"),
                            (false, true) => format!("申万 {l1}"),
                            _ => String::new(),
                        };
                        if !industry_text.is_empty() {
                            data_modules_used.push("index_sector".into());
                            paid_evidence.push(format!("行业分类（SW2021）：{industry_text}"));
                        }
                    }
                }
                Err(e)
                    if e.code == "market_feature_not_purchased" || e.code == "market_http_403" =>
                {
                    module_gaps.push("当前 API Key 尚未开通「指数与行业板块」模块权限".into());
                }
                Err(_) => {}
            }
        }

        if enabled_mods.iter().any(|m| m == "financial") {
            let body = crate::sparkdata_v1_wire::equity_operation_body(
                std::slice::from_ref(&dot_sym),
                &[("pageNo", json!(1)), ("pageSize", json!(80))],
            );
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
                    live_fin_rows = parse_financial_statement_periods(&rows);
                    if let Some(first) = live_fin_rows.first() {
                        data_modules_used.push("financial".into());
                        if let Some(r_str) = first["roe"].as_str()
                            && r_str != "—"
                        {
                            live_roe_text = Some(r_str.to_owned());
                        }
                        paid_evidence.push(format!(
                            "财务与基本面（实采 {} 期）：最新期 {} 营收同比 {}、净利同比 {}、ROE {}、毛利率 {}、资产负债率 {}、现金流/净利 {}",
                            live_fin_rows.len(),
                            first["period"].as_str().unwrap_or("—"),
                            first["rev"].as_str().unwrap_or("—"),
                            first["net"].as_str().unwrap_or("—"),
                            first["roe"].as_str().unwrap_or("—"),
                            first["gross_margin"].as_str().unwrap_or("—"),
                            first["debt_ratio"].as_str().unwrap_or("—"),
                            first["ocf"].as_str().unwrap_or("—"),
                        ));
                    } else {
                        paid_evidence.push(
                            "财务与基本面：接口已响应，当前标的暂无标准公司财报行（如场内 ETF）"
                                .into(),
                        );
                    }
                }
                Err(e)
                    if e.code == "market_feature_not_purchased" || e.code == "market_http_403" =>
                {
                    module_gaps.push("当前 API Key 尚未开通「财务与基本面」模块权限".into());
                }
                Err(_) => {
                    module_gaps.push("「财务与基本面」切片本次暂未返回".into());
                }
            }
        }

        if enabled_mods.iter().any(|m| m == "valuation") {
            let body = crate::sparkdata_v1_wire::equity_operation_body(
                std::slice::from_ref(&dot_sym),
                &[("pageNo", json!(1)), ("pageSize", json!(250))],
            );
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
                    if let Some(vs) = parse_valuation_with_percentiles(&rows) {
                        data_modules_used.push("valuation".into());
                        live_pe_text = vs["pe_text"].as_str().map(str::to_owned);
                        live_pe_pct_text = vs["pe_pct"].as_str().map(str::to_owned);
                        live_pb_text = vs["pb_text"].as_str().map(str::to_owned);
                        live_pb_pct_text = vs["pb_pct"].as_str().map(str::to_owned);
                        paid_evidence.push(format!(
                            "估值与因子（实采 {} 样本）：PE-TTM {}（{}），PB {}（{}），PS {}，股息率 {}",
                            vs["sample_count"].as_u64().unwrap_or(1),
                            vs["pe_text"].as_str().unwrap_or("—"),
                            vs["pe_pct"].as_str().unwrap_or("—"),
                            vs["pb_text"].as_str().unwrap_or("—"),
                            vs["pb_pct"].as_str().unwrap_or("—"),
                            vs["ps_text"].as_str().unwrap_or("—"),
                            vs["dividend_yield_text"].as_str().unwrap_or("—"),
                        ));
                        val_summary_opt = Some(vs);
                    }
                }
                Err(e)
                    if e.code == "market_feature_not_purchased" || e.code == "market_http_403" =>
                {
                    module_gaps.push("当前 API Key 尚未开通「估值与因子」模块权限".into());
                }
                Err(_) => {
                    module_gaps.push("「估值与因子」切片本次暂未返回".into());
                }
            }
        }

        if enabled_mods.iter().any(|m| m == "capital") && !is_etf_or_idx {
            let body = crate::sparkdata_v1_wire::equity_operation_body(
                std::slice::from_ref(&dot_sym),
                &[("pageNo", json!(1)), ("pageSize", json!(15))],
            );
            match crate::data_gateway::request(
                &state.config,
                "/v1/data/operations/AStockCashFlow",
                &[],
                Some(body),
            )
            .await
            {
                Ok(resp) => {
                    let rows = extract_operation_rows(&resp);
                    if let Some(cs) = parse_cash_flow_main_force(&rows) {
                        data_modules_used.push("capital".into());
                        paid_evidence.push(format!(
                            "主力资金流向（大单+超大单分档净额）：最新日 {}，近 5 日累计 {}，近 10 日累计 {}，{}",
                            cs["latest_net_text"].as_str().unwrap_or("—"),
                            cs["net_5d_text"].as_str().unwrap_or("—"),
                            cs["net_10d_text"].as_str().unwrap_or("—"),
                            cs["streak_label"].as_str().unwrap_or("—"),
                        ));
                        cap_summary_opt = Some(cs);
                    }
                }
                Err(e)
                    if e.code == "market_feature_not_purchased" || e.code == "market_http_403" =>
                {
                    module_gaps.push("当前 API Key 尚未开通「资金流与微观结构」模块权限".into());
                }
                Err(_) => {
                    module_gaps.push("「资金流与微观结构」切片本次暂未返回".into());
                }
            }
        }

        if enabled_mods.iter().any(|m| m == "research") && !is_etf_or_idx {
            let body = crate::sparkdata_v1_wire::equity_operation_body(
                std::slice::from_ref(&dot_sym),
                &[("pageNo", json!(1)), ("pageSize", json!(12))],
            );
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
                        data_modules_used.push("research".into());
                        let eps = parse_opt_f64(
                            latest,
                            &[
                                "epsForecast",
                                "consensusEps",
                                "eps_forecast",
                                "eps",
                                "predictEps",
                            ],
                        );
                        let rev_g = parse_opt_f64(
                            latest,
                            &[
                                "revenueGrowthForecast",
                                "revenueYoyForecast",
                                "rev_yoy",
                                "netProfitYoyForecast",
                            ],
                        );
                        let orgs = parse_opt_f64(
                            latest,
                            &[
                                "orgCount",
                                "institutionCount",
                                "analystCount",
                                "reportCount",
                            ],
                        );
                        let summary = studio_llm::sanitize_neutral_research_text(&format!(
                            "一致预期客观统计（共 {} 条年度预测记录）：预测 EPS {}、预测同比增速 {}、覆盖机构数 {} 家（已合规剔除评级与目标价）",
                            rows.len(),
                            eps.map(|v| format!("{v:.2}")).unwrap_or_else(|| "—".into()),
                            rev_g
                                .map(|v| format!("{v:+.1}%"))
                                .unwrap_or_else(|| "—".into()),
                            orgs.map(|v| format!("{v:.0}"))
                                .unwrap_or_else(|| "—".into()),
                        ));
                        live_consensus_text = Some(summary.clone());
                        paid_evidence.push(summary);
                    } else {
                        paid_evidence
                            .push("一致预期统计：已查询，当前标的暂无机构预测 EPS 记录".into());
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

    let mut report = default_research_report(&sym, &name);
    if metrics.is_object() {
        report["price"] = metrics["price_text"].clone();
        report["chg"] = metrics["chg_text"].clone();
        report["is_neg"] = metrics["is_neg"].clone();
        report["hv20"] = metrics["hv20_text"].clone();
        report["zone_tag"] = metrics["zone_tag"].clone();
        report["prices"] = metrics["prices"].clone();
        report["curve"] = metrics["prices"].clone();
        report["bar_metrics"] = metrics.clone();
    }
    report["market_session"] = json!(market_session);
    report["price_basis"] = json!(price_basis);
    report["price_basis_label"] = json!(price_basis_label);
    report["price_as_of"] = json!(price_as_of);
    report["price_degraded"] = json!(price_degraded);
    report["price_notice"] = json!(price_notice);
    if !company_profile.is_empty() {
        report["company_profile"] = json!(company_profile);
    }
    if !industry_text.is_empty() {
        report["industry"] = json!(industry_text);
    }
    if !live_fin_rows.is_empty() {
        report["fin_rows"] = Value::Array(live_fin_rows.clone());
    }
    if let Some(pe_t) = live_pe_text {
        report["pe"] = json!(pe_t);
    }
    if let Some(pe_p) = live_pe_pct_text {
        report["pe_pct"] = json!(pe_p);
    }
    if let Some(pb_t) = live_pb_text {
        report["pb"] = json!(pb_t);
    }
    if let Some(pb_p) = live_pb_pct_text {
        report["pb_pct"] = json!(pb_p);
    }
    if let Some(roe_t) = live_roe_text {
        report["roe"] = json!(roe_t);
    }
    if let Some(ref vs) = val_summary_opt {
        report["valuation_detail"] = vs.clone();
    }
    if let Some(ref cs) = cap_summary_opt {
        report["capital_flow"] = cs.clone();
    }
    if let Some(ref cons_t) = live_consensus_text {
        report["consensus_summary"] = json!(cons_t);
    }
    report["data_source"] = json!(data_source);
    report["data_modules_used"] = json!(data_modules_used);
    report["awake_experts"] = json!(awake_names);
    report["sleeping_experts"] = json!(sleeping_names);
    report["module_gaps"] = json!(module_gaps);
    let module_coverage: Vec<Value> = [
        ("basic", "基础行情与主体画像", true),
        (
            "intraday",
            "盘中日内分时",
            data_modules_used.iter().any(|c| c == "intraday"),
        ),
        (
            "index_sector",
            "申万行业分类",
            data_modules_used.iter().any(|c| c == "index_sector"),
        ),
        ("financial", "多期财务与 PIT", !live_fin_rows.is_empty()),
        ("valuation", "历史估值分位", val_summary_opt.is_some()),
        ("capital", "主力分档资金流", cap_summary_opt.is_some()),
        (
            "research",
            "机构一致预期统计",
            live_consensus_text.is_some(),
        ),
    ]
    .into_iter()
    .map(|(code, title, collected)| {
        let enabled = enabled_mods.iter().any(|m| m == code) || code == "basic";
        let detail = if collected {
            "已实采"
        } else if enabled {
            "已点亮 · 暂无样本"
        } else {
            "未点亮"
        };
        json!({
            "code": code,
            "name": title,
            "enabled": enabled,
            "covered": collected,
            "collected": collected,
            "detail": detail,
        })
    })
    .collect();
    report["module_coverage"] = Value::Array(module_coverage);

    let last_px = metrics["last"].as_f64().unwrap_or(0.0);
    let ma20 = metrics["ma20"].as_f64().unwrap_or(last_px);
    let ma60 = metrics["ma60"].as_f64().unwrap_or(last_px);
    let mom20 = metrics["mom20_pct"].as_f64().unwrap_or(0.0);
    let hv20 = metrics["hv20_pct"].as_f64().unwrap_or(18.0);
    let above_ma20 = last_px >= ma20;
    let above_ma60 = last_px >= ma60;

    set_research_progress(
        &state,
        &sym,
        true,
        1,
        "多维数据采集完毕，正在由主辨专家生成 6 章节深度研报…",
        started,
    );

    let usable_providers: Vec<LlmProvider> = providers
        .iter()
        .filter(|p| p.test_status != "failed")
        .cloned()
        .collect();
    let provider_pool = if usable_providers.is_empty() {
        &providers
    } else {
        &usable_providers
    };

    let primary_model_hint = awake_experts
        .iter()
        .find(|e| e["ready_for_live_debate"].as_bool() == Some(true))
        .or_else(|| awake_experts.first())
        .and_then(|e| e["model"].as_str())
        .unwrap_or("DeepSeek-R1");
    let secondary_model_hint = awake_experts
        .iter()
        .filter_map(|e| e["model"].as_str())
        .find(|m| *m != primary_model_hint && *m != "异构双模型");
    let mut debate_mode = "grounded_offline".to_owned();
    let mut debate_models =
        "真实行情量化深度成稿（配置并连通 LLM Key 可解锁异构双模型交叉质询）".to_owned();
    let mut llm_sections_opt: Option<Vec<Value>> = None;
    let mut custom_lab_prompt = String::new();

    if let Some(target_llm) =
        studio_llm::resolve_provider(&state.config, provider_pool, primary_model_hint)
    {
        let sys = "你是 SparkData Studio 首席多专家投研协调官。严格遵守中国 A 股与场内 ETF 中性客观研究红线：\
严禁出现任何股票推荐、买入/卖出/增持/减持评级、目标价、稳赚或港美股代码与表述；必须直接引用用户给定的真实采集数字撰写深度、详实的 6 章节投研报告。\
仅输出严格 JSON：{\
\"pros\":\"核心客观优势综述(80-150字)\",\
\"risks\":\"核心客观风险清单(80-150字)\",\
\"bulls\":[{\"title\":\"...\",\"body\":\"...\",\"module_name\":\"基础行情\",\"expert\":\"量价与技术分析师\"}],\
\"bears\":[{\"title\":\"...\",\"body\":\"...\",\"module_name\":\"风险审计\",\"expert\":\"独立风险官\"}],\
\"judge\":\"裁判席多空权重与关键观察阈值综述(100-180字)\",\
\"memo_thesis\":\"研究结论摘要(80-140字)\",\
\"memo_quant_hint\":\"可量化策略规则与止损定仓参数建议(80-140字)\",\
\"lab_hypothesis_prompt\":\"可直接送入 AI 策略工坊的单句完整策略研发指令\",\
\"report_sections\":[\
{\"key\":\"sec_1_summary\",\"summary\":\"...\",\"paragraphs\":[\"...\",\"...\"],\"highlights\":[\"...\"]},\
{\"key\":\"sec_2_price_vol\",\"summary\":\"...\",\"paragraphs\":[\"...\",\"...\"],\"highlights\":[\"...\"]},\
{\"key\":\"sec_3_financial_pit\",\"summary\":\"...\",\"paragraphs\":[\"...\",\"...\"],\"highlights\":[\"...\"]},\
{\"key\":\"sec_4_val_cap_consensus\",\"summary\":\"...\",\"paragraphs\":[\"...\",\"...\"],\"highlights\":[\"...\"]},\
{\"key\":\"sec_5_debate_judge\",\"summary\":\"...\",\"paragraphs\":[\"...\",\"...\"],\"highlights\":[\"...\"]},\
{\"key\":\"sec_6_risk_quant\",\"summary\":\"...\",\"paragraphs\":[\"...\",\"...\"],\"highlights\":[\"...\"]}\
]}";
        let user = format!(
            "标的：{name}（{sym}）\n价格口径：{price_basis_label} · 最新价 {}（{}）\n数据源：{data_source}\n行业与主体：{} {}\n已唤醒专家：{}\n休眠未解锁专家：{}\n\
全套量价事实：MA20={ma20:.2}，MA60={ma60:.2}，5D={:+.2}%，20D={:+.2}%，60D={:+.2}%，120D={:+.2}%，250D={:+.2}%，5/20均量比={:.2}x，近20日阳线占比={:.1}%，距60D/250D高点回撤={:+.2}%/{:+.2}%，HV20={hv20:.1}%，区间={}\n\
扩展模块实采事实：{}\n缺失模块说明：{}\n\
请严格按 6 大章节撰写详实客观的深度研报（每章 2 段扎实分析，未开通模块诚实写明未接入，严禁编造任何未提供的财务/估值数字）。",
            metrics["price_text"].as_str().unwrap_or("—"),
            metrics["chg_text"].as_str().unwrap_or("0.00%"),
            industry_text,
            company_profile,
            awake_names.join("、"),
            if sleeping_names.is_empty() {
                "无（全员已唤醒）".into()
            } else {
                sleeping_names.join("、")
            },
            metrics["ret_5d_pct"].as_f64().unwrap_or(0.0),
            mom20,
            metrics["ret_60d_pct"].as_f64().unwrap_or(0.0),
            metrics["ret_120d_pct"].as_f64().unwrap_or(0.0),
            metrics["ret_250d_pct"].as_f64().unwrap_or(0.0),
            metrics["vol_ratio_5_20"].as_f64().unwrap_or(1.0),
            metrics["up_days_20_ratio_pct"].as_f64().unwrap_or(50.0),
            metrics["dd_from_high60_pct"].as_f64().unwrap_or(0.0),
            metrics["dd_from_high250_pct"].as_f64().unwrap_or(0.0),
            metrics["zone_tag"].as_str().unwrap_or("—"),
            if paid_evidence.is_empty() {
                "当前仅启用基础行情模块".into()
            } else {
                paid_evidence.join("；")
            },
            if module_gaps.is_empty() {
                "无".into()
            } else {
                module_gaps.join("；")
            }
        );

        if let Ok(val) =
            studio_llm::complete_json(&state.config.model_client, &target_llm, sys, &user, 3600)
                .await
        {
            debate_mode = "live_llm".into();
            debate_models = format!(
                "单模型 6 章节深度协调 · {} ({})",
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
            if let Some(s) = val["lab_hypothesis_prompt"].as_str()
                && !s.trim().is_empty()
            {
                custom_lab_prompt = studio_llm::sanitize_neutral_research_text(s.trim());
            }
            if let Some(secs) = val["report_sections"].as_array() {
                llm_sections_opt = Some(secs.clone());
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

            set_research_progress(
                &state,
                &sym,
                true,
                2,
                "主辨初稿完成，正在执行异构红队风险质疑与因果一致性审计…",
                started,
            );
            let bear_candidate = secondary_model_hint
                .and_then(|sec_hint| {
                    studio_llm::resolve_provider(&state.config, provider_pool, sec_hint)
                })
                .filter(|b| {
                    studio_llm::model_family(&b.model_id)
                        != studio_llm::model_family(&target_llm.model_id)
                })
                .or_else(|| {
                    provider_pool
                        .iter()
                        .filter(|p| {
                            studio_llm::model_family(&p.model_id)
                                != studio_llm::model_family(&target_llm.model_id)
                        })
                        .find_map(|p| {
                            studio_llm::resolve_provider(&state.config, provider_pool, &p.name)
                        })
                });
            if let Some(bear_llm) = bear_candidate {
                let bear_sys = "你是 SparkData Studio 独立红队风险质疑专家（仅限中国 A 股/ETF 客观风险审视，严禁荐股/评级/目标价）。基于给定事实给出 3 条具有针对性的空头风险质疑与压力情景提示。仅输出严格 JSON：{\"bears\":[{\"title\":\"...\",\"body\":\"...\",\"module_name\":\"风险审计\",\"expert\":\"独立红队审计官\"}],\"risk_addendum\":\"...\"}";
                if let Ok(bval) = studio_llm::complete_json(
                    &state.config.model_client,
                    &bear_llm,
                    bear_sys,
                    &user,
                    1400,
                )
                .await
                {
                    if let Some(arr) = bval["bears"].as_array()
                        && !arr.is_empty()
                    {
                        let red_bears: Vec<Value> = arr
                            .iter()
                            .take(4)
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
                    }
                    if let Some(add) = bval["risk_addendum"].as_str()
                        && !add.trim().is_empty()
                    {
                        let clean_add = studio_llm::sanitize_neutral_research_text(add.trim());
                        let cur_risks = report["risks"].as_str().unwrap_or("");
                        report["risks"] = json!(format!("{cur_risks} 红队补充：{clean_add}"));
                    }
                    debate_mode = "heterogeneous_dual_llm".into();
                    debate_models = format!(
                        "双模型异构辩论 · {} × {}",
                        target_llm.display_name, bear_llm.display_name
                    );
                }
            }
        }
    }

    if debate_mode == "grounded_offline" {
        set_research_progress(
            &state,
            &sym,
            true,
            2,
            "正在基于实采量价与扩展模块指标执行量化多空交叉核验…",
            started,
        );
        let trend_label = match (above_ma20, above_ma60) {
            (true, true) => "位于 20/60 日均线上方（中期多头结构）",
            (true, false) => "站上 20 日均线但仍处 60 日均线下方（短期修复结构）",
            (false, true) => "回踩 20 日均线但守住 60 日均线（中期支撑观察期）",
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
                "title": "多周期均线与动量结构 [基础行情]",
                "body": format!(
                    "最新报价 {}（{}，{}），当前{}；近 5/20/60 日涨跌幅分别为 {:+.2}% / {:+.2}% / {:+.2}%，5/20 日均量比 {:.2}x。",
                    metrics["price_text"].as_str().unwrap_or("—"),
                    metrics["chg_text"].as_str().unwrap_or("0.00%"),
                    price_basis_label,
                    trend_label,
                    metrics["ret_5d_pct"].as_f64().unwrap_or(0.0),
                    mom20,
                    metrics["ret_60d_pct"].as_f64().unwrap_or(0.0),
                    metrics["vol_ratio_5_20"].as_f64().unwrap_or(1.0),
                ),
                "module_code": "basic",
                "module_name": "基础行情",
                "expert": "量价与技术分析师"
            }),
            json!({
                "title": "波动率预算与区间支撑边界 [基础行情]",
                "body": format!(
                    "20 日年化波动率 {:.1}%（{}），近 20 日阳线占比 {:.1}%，近 60 日客观运行区间 {}，便于构建确定性波动率目标仓位。",
                    hv20,
                    vol_label,
                    metrics["up_days_20_ratio_pct"].as_f64().unwrap_or(50.0),
                    metrics["zone_tag"].as_str().unwrap_or("—")
                ),
                "module_code": "basic",
                "module_name": "基础行情",
                "expert": "量价与技术分析师"
            }),
        ];
        let mut bears = vec![
            json!({
                "title": "阶段高点回撤与破位止损约束 [基础行情]",
                "body": format!(
                    "当前距近 60 日高点回撤 {:+.2}%、距 250 日高点回撤 {:+.2}%（MA20={:.2} / MA60={:.2}）；若有效跌破近 60 日支撑位 {}，趋势策略须严格执行止损降仓。",
                    metrics["dd_from_high60_pct"].as_f64().unwrap_or(0.0),
                    metrics["dd_from_high250_pct"].as_f64().unwrap_or(0.0),
                    ma20,
                    ma60,
                    metrics["support"].as_str().unwrap_or("—")
                ),
                "module_code": "basic",
                "module_name": "基础行情",
                "expert": "量价与技术分析师"
            }),
            json!({
                "title": "跨维度因子覆盖度与模型协同提示 [研究席位]",
                "body": if sleeping_names.is_empty() {
                    "已点亮全套数据原料卡；前往设置页配置并测试通过 2 款异构 LLM Key 即可激活双模型独立红队交叉辩论。".into()
                } else {
                    format!(
                        "当前 {} 处于休眠态，单靠已启用模块难以完整覆盖全维度排雷；在数据枢纽点亮对应 SparkData 模块可即时唤醒。",
                        sleeping_names.join("、")
                    )
                },
                "module_code": "financial",
                "module_name": "多维覆盖审计",
                "expert": "多空协调席"
            }),
        ];
        if !paid_evidence.is_empty() {
            bulls.push(json!({
                "title": "已点亮扩展数据模块实证切片 [多维实采]",
                "body": paid_evidence.join("；"),
                "module_code": "financial",
                "module_name": "扩展模块实采",
                "expert": "财报与多因子席位"
            }));
        }
        if !module_gaps.is_empty() {
            bears.push(json!({
                "title": "未开通模块边界提示 [数据枢纽]",
                "body": module_gaps.join("；"),
                "module_code": "research",
                "module_name": "权限边界",
                "expert": "数据枢纽"
            }));
        }
        report["bulls"] = Value::Array(bulls);
        report["bears"] = Value::Array(bears);
        report["pros"] = json!(format!(
            "{name} 最新价 {}（{}，{}），{}，5/20 日均量比 {:.2}x，HV20 为 {:.1}%（{}）。",
            metrics["price_text"].as_str().unwrap_or("—"),
            metrics["chg_text"].as_str().unwrap_or("0.00%"),
            price_basis_label,
            trend_label,
            metrics["vol_ratio_5_20"].as_f64().unwrap_or(1.0),
            hv20,
            vol_label
        ));
        report["risks"] = json!(format!(
            "当前距 60 日/250 日高点回撤分别为 {:+.2}% / {:+.2}%，近 60 日支撑/压力边界为 {}；单维度量价信号在震荡切换期存在假突破损耗，需配合硬止损与波动率定仓。",
            metrics["dd_from_high60_pct"].as_f64().unwrap_or(0.0),
            metrics["dd_from_high250_pct"].as_f64().unwrap_or(0.0),
            metrics["zone_tag"].as_str().unwrap_or("—")
        ));
        report["judge"] = json!(format!(
            "本轮由 {} 位已唤醒专家（{}）基于 {} 个已采集数据模块完成 6 章节客观成稿：核心跟踪锚点为 MA60（{:.2}）趋势有效性、5/20 日均量比（{:.2}x）及近 60 日边界（{}）。",
            awake_names.len(),
            if awake_names.is_empty() {
                "量价基线".into()
            } else {
                awake_names.join("、")
            },
            data_modules_used.len(),
            ma60,
            metrics["vol_ratio_5_20"].as_f64().unwrap_or(1.0),
            metrics["zone_tag"].as_str().unwrap_or("—")
        ));
        let thesis = format!(
            "{name}（{sym}）按「{price_basis_label}」口径处于{}，近 20 日涨跌 {:+.2}%，20 日年化波动率 {:.1}%，适合作为确定性规则策略的样本外回测检验标的。",
            trend_label, mom20, hv20
        );
        let qhint = format!(
            "建议在 AI 策略工坊采用「{} + {:.0}% 目标年化波动率倒数定权 + 跌破近 60 日支撑 {} 或高点回撤 7% 硬止损（参数 <= 4 个）」执行 Walk-Forward 与 DSR 过闸检验。",
            if above_ma60 {
                "MA20/MA60 多头趋势过滤"
            } else {
                "60日均线防守择时与超跌缩量确认"
            },
            hv20.clamp(12.0, 20.0),
            metrics["support"].as_str().unwrap_or("MA60")
        );
        report["memo_thesis"] = json!(thesis.clone());
        report["memo_quant_hint"] = json!(qhint.clone());
        report["memo"] = json!({"thesis": thesis, "quant_hint": qhint});
    }

    report["debate_mode"] = json!(debate_mode);
    report["debate_models"] = json!(debate_models);

    set_research_progress(
        &state,
        &sym,
        true,
        3,
        "正在执行 A 股中性合规净化、拼装 6 章节全文 Markdown 并归档历史版本…",
        started,
    );

    let baseline_sections = build_grounded_6_sections(
        &sym,
        &name,
        &metrics,
        &company_profile,
        &industry_text,
        &live_fin_rows,
        val_summary_opt.as_ref(),
        cap_summary_opt.as_ref(),
        live_consensus_text.as_deref(),
        &report,
    );
    let final_sections =
        merge_llm_sections_with_baseline(llm_sections_opt.as_ref(), baseline_sections);
    report["report_sections"] = Value::Array(final_sections);

    if custom_lab_prompt.is_empty() {
        custom_lab_prompt = format!(
            "针对 {name}（{sym}），构建低参数因果策略：当收盘价站上 MA60（当前 {:.2}）且 5/20 均量比温和健康时按 {:.0}% 目标波动率定权持仓，高点回撤超 7% 止损降仓，自由参数控制在 4 个以内。",
            ma60,
            hv20.clamp(12.0, 20.0)
        );
    }
    report["lab_hypothesis_prompt"] = json!(custom_lab_prompt);

    let ts = now_iso();
    let report_id = format!("rpt_{}", &Uuid::new_v4().simple().to_string()[..10]);
    report["report_id"] = json!(report_id);
    report["synced_at"] = json!(ts);
    report["is_historical"] = json!(false);
    let raw_md = crate::studio_models::build_full_markdown_from_report(&report);
    let clean_md = studio_llm::sanitize_neutral_research_text(&raw_md);
    report["word_count"] = json!(crate::studio_models::count_report_words(&clean_md));
    report["full_markdown"] = json!(clean_md);

    let elapsed_ms = started.elapsed().as_millis() as i64;
    let report_save = report.clone();
    let ts_save = ts.clone();
    let sym_save = sym.clone();
    let session_save = market_session.clone();
    let basis_save = price_basis.clone();
    let as_of_save = price_as_of.clone();
    let mode_save = debate_mode.clone();
    let price_plain = report["price"]
        .as_str()
        .unwrap_or("—")
        .trim_start_matches('¥')
        .trim()
        .to_owned();
    let chg_plain = report["chg"].as_str().unwrap_or("0.00%").trim().to_owned();
    let neg_plain = report["is_neg"].as_bool().unwrap_or(false);
    let has_real_bars = bars_opt.is_some();

    let (updated_pool, history) = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            save_research_report_and_history_in_db(
                db,
                &sym_save,
                &ts_save,
                &session_save,
                &price_plain,
                &chg_plain,
                &mode_save,
                &report_save,
            )?;
            if has_real_bars && !price_plain.is_empty() && price_plain != "—" {
                db.execute(
                    "UPDATE symbol_pool SET price=?2, chg=?3, is_neg=?4, price_basis=?5, price_as_of=?6 WHERE symbol=?1",
                    params![
                        sym_save,
                        price_plain,
                        chg_plain,
                        i32::from(neg_plain),
                        basis_save,
                        as_of_save
                    ],
                )
                .map_err(|_| failure())?;
            }
            Ok((
                load_symbol_pool(db)?,
                load_research_history_summaries_in_db(db, &sym_save)?,
            ))
        })
        .await?;

    set_research_progress(
        &state,
        &sym,
        false,
        3,
        "6 章节深度研报已完成并写入最近 10 版历史时间轴",
        started,
    );
    progress_guard.completed = true;

    Ok(Json(json!({
        "report": report,
        "history": history,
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
    let cfg = (*state.config).clone();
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
            let mut prs = load_json_rows::<LlmProvider>(
                db,
                "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
            )?;
            studio_llm::hydrate_providers(&cfg, &mut prs);
            Ok(annotate_experts_with_hub_and_providers(&exps, &hub, &prs))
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
    let cfg = (*state.config).clone();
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
            let mut prs = load_json_rows::<LlmProvider>(
                db,
                "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
            )?;
            studio_llm::hydrate_providers(&cfg, &mut prs);
            Ok(annotate_experts_with_hub_and_providers(&exps, &hub, &prs))
        })
        .await?;
    Ok(Json(json!({ "experts": list })))
}

pub(super) async fn delete_research_expert(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    let market_cfg = state.config.market_key.is_some();
    let cfg = (*state.config).clone();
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
            let mut prs = load_json_rows::<LlmProvider>(
                db,
                "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
            )?;
            studio_llm::hydrate_providers(&cfg, &mut prs);
            Ok(annotate_experts_with_hub_and_providers(&exps, &hub, &prs))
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
        latency_ms: 0,
        enabled: true,
        test_status: "untested".into(),
        last_tested_at: String::new(),
        last_test_message: String::new(),
    };
    let market_cfg = state.config.market_key.is_some();
    let cfg = (*state.config).clone();
    let (list, experts) = store_of(&state)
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
            let mut prs = load_json_rows::<LlmProvider>(
                db,
                "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
            )?;
            studio_llm::hydrate_providers(&cfg, &mut prs);
            let hub = build_data_hub_payload(db, market_cfg)?;
            let exps = load_json_rows::<ResearchExpert>(
                db,
                "SELECT body_json FROM research_experts ORDER BY sort_order ASC, id ASC",
            )?;
            let annotated = annotate_experts_with_hub_and_providers(&exps, &hub, &prs);
            Ok((prs, annotated))
        })
        .await?;
    Ok(Json(json!({ "providers": list, "experts": experts })))
}

pub(super) async fn delete_provider(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    let id_for_db = id.clone();
    let market_cfg = state.config.market_key.is_some();
    let cfg = (*state.config).clone();
    let _ = studio_llm::save_provider_key(&state.config.config_dir, &id, None);
    let (list, routes, deleted_name, experts) = store_of(&state)
        .run(move |db| {
            let (mut prs, routes, deleted_name) = delete_provider_in_db(db, &id_for_db)?;
            studio_llm::hydrate_providers(&cfg, &mut prs);
            let hub = build_data_hub_payload(db, market_cfg)?;
            let exps = load_json_rows::<ResearchExpert>(
                db,
                "SELECT body_json FROM research_experts ORDER BY sort_order ASC, id ASC",
            )?;
            let annotated = annotate_experts_with_hub_and_providers(&exps, &hub, &prs);
            Ok((prs, routes, deleted_name, annotated))
        })
        .await?;
    Ok(Json(json!({
        "providers": list,
        "role_routes": routes,
        "deleted_name": deleted_name,
        "experts": experts,
    })))
}

pub(super) async fn reset_providers(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    let market_cfg = state.config.market_key.is_some();
    let cfg = (*state.config).clone();
    let (list, routes, experts) = store_of(&state)
        .run(move |db| {
            let (mut prs, routes) = reset_providers_in_db(db)?;
            studio_llm::hydrate_providers(&cfg, &mut prs);
            let hub = build_data_hub_payload(db, market_cfg)?;
            let exps = load_json_rows::<ResearchExpert>(
                db,
                "SELECT body_json FROM research_experts ORDER BY sort_order ASC, id ASC",
            )?;
            let annotated = annotate_experts_with_hub_and_providers(&exps, &hub, &prs);
            Ok((prs, routes, annotated))
        })
        .await?;
    Ok(Json(json!({
        "providers": list,
        "role_routes": routes,
        "experts": experts,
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

    // 更改或清除凭据/模型/地址后，强制重置三态测试灯为 untested、清零历史延迟，防止旧绿灯误导
    prov.test_status = "untested".into();
    prov.latency_ms = 0;
    prov.last_tested_at.clear();
    prov.last_test_message.clear();

    // 写入 SQLite 前只存元数据与脱敏状态，绝不写入明文 Key
    let mut single = vec![prov.clone()];
    studio_llm::hydrate_providers(&state.config, &mut single);
    let updated_prov = single.remove(0);

    let market_cfg = state.config.market_key.is_some();
    let cfg = (*state.config).clone();
    let (list, experts) = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let raw = serde_json::to_string(&updated_prov).map_err(|_| failure())?;
            db.execute(
                "UPDATE llm_providers SET body_json=?2 WHERE id=?1",
                params![updated_prov.id, raw],
            )
            .map_err(|_| failure())?;
            let mut prs = load_json_rows::<LlmProvider>(
                db,
                "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
            )?;
            studio_llm::hydrate_providers(&cfg, &mut prs);
            let hub = build_data_hub_payload(db, market_cfg)?;
            let exps = load_json_rows::<ResearchExpert>(
                db,
                "SELECT body_json FROM research_experts ORDER BY sort_order ASC, id ASC",
            )?;
            let annotated = annotate_experts_with_hub_and_providers(&exps, &hub, &prs);
            Ok((prs, annotated))
        })
        .await?;
    Ok(Json(json!({ "providers": list, "experts": experts })))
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
    let mut single = vec![prov];
    studio_llm::hydrate_providers(&state.config, &mut single);
    prov = single.remove(0);

    let keys = studio_llm::load_provider_keys(&state.config.config_dir);
    let api_key = keys.get(&prov.id).cloned().or_else(|| {
        if state.config.model_base.trim_end_matches('/') == prov.base_url.trim_end_matches('/') {
            state.config.model_key.clone()
        } else {
            None
        }
    });
    let (reachable, ms, message, short_msg) =
        studio_llm::ping_provider_real(&state.config.model_client, &prov, api_key.as_deref()).await;

    let tested_at = now_iso();
    prov.test_status = if reachable {
        "passed".into()
    } else {
        "failed".into()
    };
    prov.latency_ms = if reachable { ms } else { 0 };
    prov.last_tested_at = tested_at;
    prov.last_test_message = short_msg;

    let saved_prov = prov.clone();
    let market_cfg = state.config.market_key.is_some();
    let cfg = (*state.config).clone();
    let (all_providers, annotated_experts) = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let raw = serde_json::to_string(&saved_prov).map_err(|_| failure())?;
            db.execute(
                "UPDATE llm_providers SET body_json=?2 WHERE id=?1",
                params![saved_prov.id, raw],
            )
            .map_err(|_| failure())?;
            let mut prs = load_json_rows::<LlmProvider>(
                db,
                "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
            )?;
            studio_llm::hydrate_providers(&cfg, &mut prs);
            let hub = build_data_hub_payload(db, market_cfg)?;
            let exps = load_json_rows::<ResearchExpert>(
                db,
                "SELECT body_json FROM research_experts ORDER BY sort_order ASC, id ASC",
            )?;
            let annotated = annotate_experts_with_hub_and_providers(&exps, &hub, &prs);
            Ok((prs, annotated))
        })
        .await?;

    let final_prov = all_providers
        .iter()
        .find(|p| p.id == id)
        .cloned()
        .unwrap_or(prov);

    Ok(Json(json!({
        "id": id,
        "reachable": reachable,
        "test_status": final_prov.test_status,
        "latency_ms": final_prov.latency_ms,
        "last_tested_at": final_prov.last_tested_at,
        "last_test_message": final_prov.last_test_message,
        "message": message,
        "provider": final_prov,
        "providers": all_providers,
        "experts": annotated_experts
    })))
}

/// `POST /api/v2/settings/connectivity/test-all`：并发探测 SparkData 数据源 8 模块权限与当前全部模型网关并持久化落盘。
pub(super) async fn post_connectivity_test_all(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    let cfg_init = (*state.config).clone();
    let mut current_providers = store_of(&state)
        .run(|db| {
            ensure_seeded(db)?;
            load_json_rows::<LlmProvider>(
                db,
                "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
            )
        })
        .await?;
    studio_llm::hydrate_providers(&cfg_init, &mut current_providers);

    let keys = studio_llm::load_provider_keys(&state.config.config_dir);
    let ping_futs = current_providers.into_iter().map(|mut prov| {
        let client = state.config.model_client.clone();
        let api_key = keys.get(&prov.id).cloned().or_else(|| {
            if state.config.model_base.trim_end_matches('/') == prov.base_url.trim_end_matches('/')
            {
                state.config.model_key.clone()
            } else {
                None
            }
        });
        async move {
            let (reachable, ms, _full_msg, short_msg) =
                studio_llm::ping_provider_real(&client, &prov, api_key.as_deref()).await;
            prov.test_status = if reachable {
                "passed".into()
            } else {
                "failed".into()
            };
            prov.latency_ms = if reachable { ms } else { 0 };
            prov.last_tested_at = now_iso();
            prov.last_test_message = short_msg;
            prov
        }
    });

    let (hub_res, tested_providers) = tokio::join!(
        run_data_hub_sync_core(&state, 8),
        futures_util::future::join_all(ping_futs),
    );
    let data_hub_initial = hub_res?;

    if data_hub_initial["live_online"].as_bool() == Some(true) {
        let _ = refresh_symbol_pool_quotes_core(&state).await;
    }

    let market_cfg = state.config.market_key.is_some();
    let cfg = (*state.config).clone();
    let (all_providers, data_hub, annotated_experts, symbol_pool) = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            for p in &tested_providers {
                if let Ok(raw) = serde_json::to_string(p) {
                    let _ = db.execute(
                        "UPDATE llm_providers SET body_json=?2 WHERE id=?1",
                        params![p.id, raw],
                    );
                }
            }
            let mut prs = load_json_rows::<LlmProvider>(
                db,
                "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
            )?;
            studio_llm::hydrate_providers(&cfg, &mut prs);
            let hub = build_data_hub_payload(db, market_cfg)?;
            let exps = load_json_rows::<ResearchExpert>(
                db,
                "SELECT body_json FROM research_experts ORDER BY sort_order ASC, id ASC",
            )?;
            let annotated = annotate_experts_with_hub_and_providers(&exps, &hub, &prs);
            let pool = load_symbol_pool(db)?;
            Ok((prs, hub, annotated, pool))
        })
        .await?;

    let models_total = all_providers.len();
    let models_passed = all_providers
        .iter()
        .filter(|p| p.test_status == "passed")
        .count();
    let models_failed = all_providers
        .iter()
        .filter(|p| p.test_status == "failed")
        .count();
    let ds_status = data_hub["datasource_health"]["status"]
        .as_str()
        .unwrap_or("yellow")
        .to_owned();
    let ds_label = data_hub["datasource_health"]["label"]
        .as_str()
        .unwrap_or("")
        .to_owned();
    let all_ok = ds_status != "red" && models_passed > 0;

    Ok(Json(json!({
        "ok": all_ok,
        "providers": all_providers,
        "data_hub": data_hub,
        "experts": annotated_experts,
        "symbol_pool": symbol_pool,
        "summary": {
            "models_passed": models_passed,
            "models_failed": models_failed,
            "models_total": models_total,
            "datasource_status": ds_status,
            "datasource_label": ds_label
        }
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
