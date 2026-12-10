use super::*;

#[derive(Deserialize)]
pub(super) struct BrokerReconcileReq {
    pub(super) csv_text: String,
    #[serde(default)]
    pub(super) is_demo: bool,
    #[serde(default)]
    pub(super) demo_only: bool,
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
/// 与本地影子盘 `shadow_orders` 按标的与方向对齐，精确计算滑点 bps、费用偏差、四维人性行为诊断与 1~3 条交易宪法反哺建议。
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

    // 四维人性行为偏差统计
    let mut unplanned_buys = 0usize;
    let mut chase_slippage_count = 0usize;
    let mut premature_exits = 0usize;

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
            let adverse_ratio = if side == "BUY" {
                (b_price - s_price) / s_price
            } else {
                (s_price - b_price) / s_price
            };
            let slip_bps = (adverse_ratio * 10_000.0 * 10.0).round() / 10.0;
            if slip_bps > 10.0 {
                chase_slippage_count += 1;
            }
            let shadow_day = normalize_ymd(&so.created_at);
            if side == "SELL"
                && let (Some(cd), Some(sd)) = (csv_day.as_ref(), shadow_day.as_ref())
                && cd < sd
            {
                premature_exits += 1;
            }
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
            if side == "BUY" {
                unplanned_buys += 1;
            } else {
                premature_exits += 1;
            }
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

    let behavior_diagnosis = json!({
        "unplanned_buys": unplanned_buys,
        "chase_slippage_count": chase_slippage_count,
        "premature_exits": premature_exits,
        "missed_signals": missed_shadow_cnt,
    });

    let mut constitution_suggestions: Vec<Value> = Vec::new();
    if unplanned_buys > 0 {
        constitution_suggestions.push(json!({
            "category": "盘中纪律 · 禁计划外买单",
            "rule_text": "严禁盘中主观临时买入策略信号池以外的标的；所有新建仓位必须以策略收盘确认信号为准",
            "evidence": format!("本次交割单检出 {} 笔无影子盘信号对应的计划外买入成交", unplanned_buys),
        }));
    }
    if chase_slippage_count > 0 || avg_slippage_bps > 10.0 {
        let cap_bps = avg_slippage_bps.max(12.0).ceil();
        constitution_suggestions.push(json!({
            "category": "执行摩擦 · 防追高滑点",
            "rule_text": format!("委托限价偏离基准开盘价不得超过 {:.0} bps，禁止盘中追涨扫单与尾盘最后 3 分钟情绪化市价追单", cap_bps),
            "evidence": format!("检出 {} 笔成交不利滑点超 10 bps（平均滑点 {:+.1} bps）", chase_slippage_count.max(1), avg_slippage_bps),
        }));
    }
    if premature_exits > 0 && constitution_suggestions.len() < 3 {
        constitution_suggestions.push(json!({
            "category": "持仓定力 · 禁提前下车",
            "rule_text": "未触及策略离场信号、单笔硬止损（-6%）或账户回撤熔断阈值前，禁止盘中主观提前卖出清仓",
            "evidence": format!("检出 {} 笔未触发影子盘离场信号的主观提前卖出记录", premature_exits),
        }));
    }
    if missed_shadow_cnt > 0 && constitution_suggestions.len() < 3 {
        constitution_suggestions.push(json!({
            "category": "信号执行 · 消除漏单偏差",
            "rule_text": "每个交易日盘后固定核对活跃策略次日调仓清单，确保有效建仓/减仓信号零漏单执行",
            "evidence": format!("本地影子盘有 {} 笔已触发模拟成交未在实盘交割单中执行", missed_shadow_cnt),
        }));
    }
    if constitution_suggestions.is_empty() {
        constitution_suggestions.push(json!({
            "category": "执行基线 · 固化低摩擦纪律",
            "rule_text": format!(
                "保持按收盘确认信号次日限价整手执行，策略工坊回测滑点基准维持 >= {:.0} bps",
                avg_slippage_bps.abs().max(5.0).ceil()
            ),
            "evidence": format!(
                "本次 {} 笔交割单匹配率 {:.1}%，平均滑点 {:+.1} bps，执行纪律稳定",
                broker_rows, match_rate_pct, avg_slippage_bps
            ),
        }));
    }
    constitution_suggestions.truncate(3);

    let diagnosis = if matched_cnt == 0 {
        format!(
            "实盘交割单与本地影子盘暂未匹配（检出计划外买入 {} 笔、提前卖出 {} 笔、漏执行信号 {} 笔），请结合下方宪法反哺建议收敛盘中主观交易。",
            unplanned_buys, premature_exits, missed_shadow_cnt
        )
    } else if avg_slippage_bps > 12.0 {
        format!(
            "实盘平均不利滑点达 +{avg_slippage_bps:.1} bps（高滑点追单 {} 笔），建议在策略工坊将回测滑点抬高至 {:.0} bps 以上并采纳限价纪律条款。",
            chase_slippage_count,
            avg_slippage_bps.ceil()
        )
    } else if avg_slippage_bps >= 0.0 {
        format!(
            "实盘平均滑点 +{avg_slippage_bps:.1} bps 处于合理区间（费用偏差 {:+.2} 元，计划外买单 {} 笔，漏单 {} 笔），回测摩擦假设贴合实盘。",
            fee_diff_yuan, unplanned_buys, missed_shadow_cnt
        )
    } else {
        format!(
            "实盘执行优于影子盘均价（正向价差 {avg_slippage_bps:.1} bps，费用偏差 {:+.2} 元），挂单分批执行质量良好。",
            fee_diff_yuan
        )
    };

    Ok(json!({
        "reconciled_at": now_iso(),
        "is_demo": false,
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
        "behavior_diagnosis": behavior_diagnosis,
        "constitution_suggestions": constitution_suggestions,
        "rows": rows,
    }))
}

pub(super) async fn post_reconcile_broker_csv(
    State(state): State<AppState>,
    Json(req): Json<BrokerReconcileReq>,
) -> Result<Json<Value>, AppError> {
    let is_demo = req.is_demo || req.demo_only;
    let csv_text = req.csv_text;
    let report = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let orders: Vec<ShadowOrder> = load_json_rows(
                db,
                "SELECT body_json FROM shadow_orders ORDER BY created_at DESC LIMIT 120",
            )?;
            let mut rep = reconcile_broker_csv(&csv_text, &orders)?;
            rep["is_demo"] = json!(is_demo);

            // 硬红线：is_demo == true 时仅供界面演示预览，绝不污染 latest_broker_reconcile KV 与 attribution_logs 表
            if !is_demo {
                set_kv(db, "latest_broker_reconcile", &rep)?;
                let log = AttributionLog {
                    id: format!("attr_{}", &Uuid::new_v4().simple().to_string()[..6]),
                    period: format!("交割单复盘 {}", now_date()),
                    direction_bps: 0.0,
                    execution_bps: -rep["avg_slippage_bps"].as_f64().unwrap_or(0.0),
                    cost_bps: -(rep["fee_diff_yuan"].as_f64().unwrap_or(0.0) / 10.0)
                        .clamp(-30.0, 30.0),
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
            }
            Ok(rep)
        })
        .await?;
    Ok(Json(json!({
        "is_demo": is_demo,
        "report": report,
    })))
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
