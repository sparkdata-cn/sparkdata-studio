use super::*;
use chrono::NaiveDate;
use std::collections::{BTreeMap, VecDeque};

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

fn parse_ymd_date(raw: &str) -> Option<NaiveDate> {
    let ymd = normalize_ymd(raw)?;
    NaiveDate::parse_from_str(&ymd, "%Y-%m-%d").ok()
}

/// 判定券商成交日与影子盘订单日是否落在严格跟单窗口 `[0, +3]` 自然日内（同日或 T+1~T+3 兼容周末，绝不跨月乱配）。
fn within_shadow_window(broker_day: Option<NaiveDate>, shadow_day: Option<NaiveDate>) -> bool {
    let (Some(bd), Some(sd)) = (broker_day, shadow_day) else {
        return false;
    };
    let delta = (bd - sd).num_days();
    (0..=3).contains(&delta)
}

#[derive(Clone, Debug)]
struct ParsedBrokerTrade {
    orig_idx: usize,
    date_raw: String,
    ymd: Option<NaiveDate>,
    symbol: String,
    name: String,
    side: &'static str,
    price: f64,
    qty: i64,
    fee: f64,
}

#[derive(Clone, Debug)]
struct FifoLot {
    orig_idx: usize,
    buy_date: Option<NaiveDate>,
    price: f64,
    remaining_qty: i64,
    fee_per_share: f64,
}

#[derive(Clone, Debug, Default)]
struct FifoRowAnnot {
    closed_qty: i64,
    realized_pnl_yuan: f64,
    hold_days: i64,
    return_pct: f64,
    participated_closed: bool,
}

#[derive(Clone, Debug)]
struct FifoAnalysis {
    row_annots: Vec<FifoRowAnnot>,
    closed_trades: usize,
    winning_trades: usize,
    win_rate_pct: f64,
    profit_factor: f64,
    realized_pnl_yuan: f64,
    total_fee_yuan: f64,
    total_notional_yuan: f64,
    fee_to_notional_bps: f64,
    avg_hold_days: f64,
    short_term_trades: usize,
    deep_loss_trades: usize,
    max_single_loss_pct: f64,
    open_lots_count: usize,
    top_loss_symbols: Vec<Value>,
}

fn run_fifo_analysis(trades: &[ParsedBrokerTrade]) -> FifoAnalysis {
    let mut ordered_indices: Vec<usize> = (0..trades.len()).collect();
    ordered_indices.sort_by(|&a, &b| {
        let da = trades[a].ymd;
        let db = trades[b].ymd;
        da.cmp(&db).then_with(|| a.cmp(&b))
    });

    let mut queues: BTreeMap<String, VecDeque<FifoLot>> = BTreeMap::new();
    let mut row_annots = vec![FifoRowAnnot::default(); trades.len()];
    let mut symbol_names: BTreeMap<String, String> = BTreeMap::new();
    let mut symbol_realized_pnl: BTreeMap<String, (f64, usize)> = BTreeMap::new();

    let mut closed_trades = 0usize;
    let mut winning_trades = 0usize;
    let mut gross_profit = 0.0_f64;
    let mut gross_loss_abs = 0.0_f64;
    let mut realized_pnl_yuan = 0.0_f64;
    let mut total_fee_yuan = 0.0_f64;
    let mut total_notional_yuan = 0.0_f64;
    let mut total_hold_days = 0_i64;
    let mut short_term_trades = 0usize;
    let mut deep_loss_trades = 0usize;
    let mut max_single_loss_pct = 0.0_f64;

    for &idx in &ordered_indices {
        let tr = &trades[idx];
        symbol_names
            .entry(tr.symbol.clone())
            .or_insert_with(|| tr.name.clone());
        total_fee_yuan += tr.fee;
        total_notional_yuan += tr.price * tr.qty as f64;

        if tr.side == "BUY" {
            let fps = if tr.qty > 0 {
                tr.fee / tr.qty as f64
            } else {
                0.0
            };
            queues
                .entry(tr.symbol.clone())
                .or_default()
                .push_back(FifoLot {
                    orig_idx: tr.orig_idx,
                    buy_date: tr.ymd,
                    price: tr.price,
                    remaining_qty: tr.qty,
                    fee_per_share: fps,
                });
        } else {
            let Some(q) = queues.get_mut(&tr.symbol) else {
                continue;
            };
            let mut rem_sell = tr.qty;
            let sell_fps = if tr.qty > 0 {
                tr.fee / tr.qty as f64
            } else {
                0.0
            };
            let mut row_matched_qty = 0_i64;
            let mut row_cost_total = 0.0_f64;
            let mut row_pnl_total = 0.0_f64;
            let mut weighted_hold_days = 0.0_f64;

            while rem_sell > 0 {
                let Some(front) = q.front_mut() else {
                    break;
                };
                let take = rem_sell.min(front.remaining_qty);
                let buy_cost = take as f64 * (front.price + front.fee_per_share);
                let sell_net = take as f64 * (tr.price - sell_fps);
                let pnl = sell_net - buy_cost;
                let hold_d = match (front.buy_date, tr.ymd) {
                    (Some(bd), Some(sd)) => (sd - bd).num_days().max(0),
                    _ => 0,
                };
                row_matched_qty += take;
                row_cost_total += buy_cost;
                row_pnl_total += pnl;
                weighted_hold_days += hold_d as f64 * take as f64;
                row_annots[front.orig_idx].participated_closed = true;

                front.remaining_qty -= take;
                rem_sell -= take;
                if front.remaining_qty == 0 {
                    q.pop_front();
                }
            }

            if row_matched_qty > 0 {
                let avg_hold = (weighted_hold_days / row_matched_qty as f64).round() as i64;
                let ret_pct = if row_cost_total > 0.0 {
                    (row_pnl_total / row_cost_total) * 100.0
                } else {
                    0.0
                };
                row_annots[tr.orig_idx] = FifoRowAnnot {
                    closed_qty: row_matched_qty,
                    realized_pnl_yuan: (row_pnl_total * 100.0).round() / 100.0,
                    hold_days: avg_hold,
                    return_pct: (ret_pct * 100.0).round() / 100.0,
                    participated_closed: true,
                };
                closed_trades += 1;
                total_hold_days += avg_hold;
                realized_pnl_yuan += row_pnl_total;
                if row_pnl_total > 0.0 {
                    winning_trades += 1;
                    gross_profit += row_pnl_total;
                } else {
                    gross_loss_abs += row_pnl_total.abs();
                }
                if avg_hold <= 3 {
                    short_term_trades += 1;
                }
                if ret_pct <= -8.0 {
                    deep_loss_trades += 1;
                }
                if ret_pct < max_single_loss_pct {
                    max_single_loss_pct = ret_pct;
                }
                let entry = symbol_realized_pnl
                    .entry(tr.symbol.clone())
                    .or_insert((0.0, 0));
                entry.0 += row_pnl_total;
                entry.1 += 1;
            }
        }
    }

    let open_lots_count: usize = queues.values().map(|q| q.len()).sum();
    let win_rate_pct = if closed_trades > 0 {
        ((winning_trades as f64 / closed_trades as f64) * 1000.0).round() / 10.0
    } else {
        0.0
    };
    let profit_factor = if gross_loss_abs > 0.01 {
        ((gross_profit / gross_loss_abs) * 100.0).round() / 100.0
    } else if gross_profit > 0.0 {
        9.99
    } else {
        0.0
    };
    let avg_hold_days = if closed_trades > 0 {
        ((total_hold_days as f64 / closed_trades as f64) * 10.0).round() / 10.0
    } else {
        0.0
    };
    let fee_to_notional_bps = if total_notional_yuan > 0.0 {
        ((total_fee_yuan / total_notional_yuan) * 10_000.0 * 10.0).round() / 10.0
    } else {
        0.0
    };

    let mut losses: Vec<(String, f64, usize)> = symbol_realized_pnl
        .into_iter()
        .filter(|(_, (pnl, _))| *pnl < -1.0)
        .map(|(sym, (pnl, cnt))| (sym, pnl, cnt))
        .collect();
    losses.sort_by(|a, b| a.1.partial_cmp(&b.1).unwrap_or(std::cmp::Ordering::Equal));
    let top_loss_symbols: Vec<Value> = losses
        .into_iter()
        .take(3)
        .map(|(sym, pnl, cnt)| {
            let nm = symbol_names
                .get(&sym)
                .cloned()
                .unwrap_or_else(|| sym.clone());
            json!({
                "symbol": sym,
                "name": nm,
                "realized_pnl_yuan": (pnl * 100.0).round() / 100.0,
                "closed_trades": cnt,
            })
        })
        .collect();

    FifoAnalysis {
        row_annots,
        closed_trades,
        winning_trades,
        win_rate_pct,
        profit_factor,
        realized_pnl_yuan: (realized_pnl_yuan * 100.0).round() / 100.0,
        total_fee_yuan: (total_fee_yuan * 100.0).round() / 100.0,
        total_notional_yuan: (total_notional_yuan * 100.0).round() / 100.0,
        fee_to_notional_bps,
        avg_hold_days,
        short_term_trades,
        deep_loss_trades,
        max_single_loss_pct: (max_single_loss_pct * 10.0).round() / 10.0,
        open_lots_count,
        top_loss_symbols,
    }
}

/// 纯函数：本机离线解析券商交割单 CSV（兼容主流中文券商/QMT/Ptrade 导出列），
/// 自动区分「影子盘严窗口对账模式（`shadow_reconcile`）」与「冷启动独立 FIFO 行为体检模式（`standalone_fifo`）」。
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

    let mut parsed_trades: Vec<ParsedBrokerTrade> = Vec::new();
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
        let date_raw = idx_date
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
        let orig_idx = parsed_trades.len();
        parsed_trades.push(ParsedBrokerTrade {
            orig_idx,
            ymd: parse_ymd_date(&date_raw),
            date_raw,
            symbol: sym,
            name,
            side,
            price: b_price,
            qty: b_qty,
            fee: b_fee,
        });
    }

    if parsed_trades.is_empty() {
        return Err(AppError::bad(
            "no_valid_rows",
            "未解析出有效成交行，请检查价格与股数列是否为正数",
        ));
    }

    let fifo = run_fifo_analysis(&parsed_trades);
    let fifo_summary = json!({
        "closed_trades": fifo.closed_trades,
        "winning_trades": fifo.winning_trades,
        "win_rate_pct": fifo.win_rate_pct,
        "profit_factor": fifo.profit_factor,
        "realized_pnl_yuan": fifo.realized_pnl_yuan,
        "total_fee_yuan": fifo.total_fee_yuan,
        "total_notional_yuan": fifo.total_notional_yuan,
        "fee_to_notional_bps": fifo.fee_to_notional_bps,
        "avg_hold_days": fifo.avg_hold_days,
        "short_term_trades": fifo.short_term_trades,
        "deep_loss_trades": fifo.deep_loss_trades,
        "max_single_loss_pct": fifo.max_single_loss_pct,
        "open_lots_count": fifo.open_lots_count,
        "top_loss_symbols": fifo.top_loss_symbols,
    });

    let filled_shadow: Vec<(usize, &ShadowOrder, Option<NaiveDate>)> = shadow_orders
        .iter()
        .enumerate()
        .filter(|(_, o)| o.status == "FILLED")
        .map(|(idx, o)| (idx, o, parse_ymd_date(&o.created_at)))
        .collect();

    // 仅当存在影子盘成交且至少 1 笔交割单日期落在任意影子盘订单 [0, +3] 自然日窗口内时，进入影子盘对照模式
    let has_shadow_window_overlap = !filled_shadow.is_empty()
        && parsed_trades.iter().any(|tr| {
            filled_shadow
                .iter()
                .any(|(_, _, s_day)| within_shadow_window(tr.ymd, *s_day))
        });

    if !has_shadow_window_overlap {
        // ==================== 冷启动独立 FIFO 行为体检模式（绝不把全部历史交易冤枉标成计划外买单） ====================
        let mut rows = Vec::with_capacity(parsed_trades.len());
        let mut paired_rows = 0usize;
        for tr in &parsed_trades {
            let ann = &fifo.row_annots[tr.orig_idx];
            if ann.participated_closed {
                paired_rows += 1;
            }
            let st = if ann.participated_closed {
                "matched"
            } else {
                "open_position"
            };
            rows.push(json!({
                "date": tr.date_raw,
                "symbol": tr.symbol,
                "name": tr.name,
                "side": tr.side,
                "broker_price": (tr.price * 1000.0).round() / 1000.0,
                "shadow_price": Value::Null,
                "broker_qty": tr.qty,
                "shadow_qty": 0,
                "qty_diff": 0,
                "slippage_bps": Value::Null,
                "broker_fee": (tr.fee * 100.0).round() / 100.0,
                "shadow_fee": 0.0,
                "fee_diff": 0.0,
                "match_status": st,
                "fifo_realized_pnl_yuan": if ann.closed_qty > 0 { Value::from(ann.realized_pnl_yuan) } else { Value::Null },
                "fifo_hold_days": if ann.closed_qty > 0 { Value::from(ann.hold_days) } else { Value::Null },
                "fifo_return_pct": if ann.closed_qty > 0 { Value::from(ann.return_pct) } else { Value::Null },
            }));
        }
        let broker_rows = rows.len();
        let match_rate_pct = ((paired_rows as f64 / broker_rows as f64) * 1000.0).round() / 10.0;

        // 命中冻结前端 List<JsonMap> 优先分支，展示真实中文体检卡片标题
        let behavior_diagnosis = json!([
            {
                "title": "FIFO 已闭环交易",
                "count": fifo.closed_trades,
                "summary": if fifo.closed_trades > 0 {
                    format!(
                        "胜率 {:.1}% · 盈亏比 {:.2} · 扣费净盈亏 {:+.2} 元（均持 {:.1} 天）",
                        fifo.win_rate_pct, fifo.profit_factor, fifo.realized_pnl_yuan, fifo.avg_hold_days
                    )
                } else {
                    "当前交割单尚无已平仓闭环买卖对（均为单边建仓或单边减仓）".to_owned()
                }
            },
            {
                "title": "短线高频(<=3天)",
                "count": fifo.short_term_trades,
                "summary": format!(
                    "短线平仓 {} 笔 · 累计摩擦费用 {:.2} 元（费率 {:.1} bps）",
                    fifo.short_term_trades, fifo.total_fee_yuan, fifo.fee_to_notional_bps
                )
            },
            {
                "title": "重度扛单(亏>=8%)",
                "count": fifo.deep_loss_trades,
                "summary": if fifo.deep_loss_trades > 0 {
                    format!(
                        "检出 {} 笔单笔亏损达 -8% 以上（最大单笔 {:.1}%），建议锁紧单笔硬止损",
                        fifo.deep_loss_trades, fifo.max_single_loss_pct
                    )
                } else {
                    "未检出单笔亏超 -8% 的重度扛单记录，止损执行相对平稳".to_owned()
                }
            },
            {
                "title": "未平仓在手批次",
                "count": fifo.open_lots_count,
                "summary": format!(
                    "当前账单尚有 {} 笔买入批次未配对卖出（按先进先出 FIFO 核算）",
                    fifo.open_lots_count
                )
            }
        ]);

        let mut constitution_suggestions: Vec<Value> = Vec::new();
        if fifo.deep_loss_trades > 0 {
            constitution_suggestions.push(json!({
                "category": "止损铁律 · 消除重度扛单",
                "rule_text": "单笔持仓浮亏触及 -6% 硬止损线必须按收盘计划果断离场，严禁下跌补仓摊薄成本",
                "evidence": format!(
                    "FIFO 体检检出 {} 笔单笔亏损 >= 8% 的重度扛单（最大单笔 {:.1}%）",
                    fifo.deep_loss_trades, fifo.max_single_loss_pct
                ),
            }));
        }
        if fifo.short_term_trades >= 2 || fifo.fee_to_notional_bps > 15.0 {
            constitution_suggestions.push(json!({
                "category": "换手控制 · 降低短炒摩擦",
                "rule_text": "严控单日换手与无计划超短线进出，持股周期与调仓节奏须严格服从日线收盘策略信号",
                "evidence": format!(
                    "<=3 天短线平仓 {} 笔，累计交易费用 {:.2} 元（综合费率 {:.1} bps）",
                    fifo.short_term_trades, fifo.total_fee_yuan, fifo.fee_to_notional_bps
                ),
            }));
        }
        if let Some(worst) = fifo.top_loss_symbols.first() {
            let w_sym = worst["symbol"].as_str().unwrap_or("");
            let w_name = worst["name"].as_str().unwrap_or(w_sym);
            let w_pnl = worst["realized_pnl_yuan"].as_f64().unwrap_or(0.0);
            if constitution_suggestions.len() < 3 && w_pnl < -100.0 {
                constitution_suggestions.push(json!({
                    "category": "能力圈收口 · 拉黑失血标的",
                    "rule_text": format!(
                        "建议复盘后将历史持续失血标的 {}（{}）纳入个人交易铁律禁买黑名单，避免反复在同一标的踩坑",
                        w_name, w_sym
                    ),
                    "evidence": format!(
                        "该标的在交割单已闭环交易中累计扣费亏损 {:.2} 元",
                        w_pnl
                    ),
                }));
            }
        }
        if constitution_suggestions.is_empty() {
            constitution_suggestions.push(json!({
                "category": "纪律沉淀 · 衔接模拟盘闭环",
                "rule_text": "保持收盘制定次日计划并坚持单笔止损与仓位上限；后续开启本机模拟盘后可自动解锁滑点与漏单精细对账",
                "evidence": format!(
                    "本次离线 FIFO 体检共解析 {} 笔成交（闭环 {} 笔 · 费用 {:.2} 元）",
                    broker_rows, fifo.closed_trades, fifo.total_fee_yuan
                ),
            }));
        }
        constitution_suggestions.truncate(3);

        let diagnosis = if fifo.closed_trades > 0 {
            format!(
                "冷启动独立 FIFO 体检模式（无影子盘对照，不计计划外违纪）：共解析 {} 笔成交、配对 {} 笔完整买卖闭环，胜率 {:.1}%、盈亏比 {:.2}、扣费净盈亏 {:+.2} 元、平均持有 {:.1} 天（短线<=3天 {} 笔，重度扛单 {} 笔）。",
                broker_rows,
                fifo.closed_trades,
                fifo.win_rate_pct,
                fifo.profit_factor,
                fifo.realized_pnl_yuan,
                fifo.avg_hold_days,
                fifo.short_term_trades,
                fifo.deep_loss_trades
            )
        } else {
            format!(
                "冷启动独立 FIFO 体检模式（无影子盘对照，不计计划外违纪）：共解析 {} 笔单边成交（累计费用 {:.2} 元），尚未形成完整买卖闭环；待后续卖出或运行模拟盘后可进一步核算胜率与执行滑点。",
                broker_rows, fifo.total_fee_yuan
            )
        };

        return Ok(json!({
            "reconciled_at": now_iso(),
            "reconcile_mode": "standalone_fifo",
            "is_demo": false,
            "broker_rows": broker_rows,
            "matched_count": paired_rows,
            "unmatched_broker_count": 0,
            "missed_shadow_count": 0,
            "match_rate_pct": match_rate_pct,
            "avg_slippage_bps": 0.0,
            "total_broker_fee": fifo.total_fee_yuan,
            "total_shadow_fee": 0.0,
            "fee_diff_yuan": 0.0,
            "diagnosis": diagnosis,
            "behavior_diagnosis": behavior_diagnosis,
            "constitution_suggestions": constitution_suggestions,
            "fifo_summary": fifo_summary,
            "rows": rows,
        }));
    }

    // ==================== 影子盘严窗口对照模式（严格 [0, +3] 自然日窗口，彻底杜绝跨月乱配） ====================
    let mut used_shadow = vec![false; shadow_orders.len()];
    let mut rows = Vec::with_capacity(parsed_trades.len());
    let mut matched_cnt = 0usize;
    let mut slippage_list = Vec::new();
    let mut total_broker_fee = 0.0_f64;
    let mut total_shadow_fee = 0.0_f64;

    let mut unplanned_buys = 0usize;
    let mut chase_slippage_count = 0usize;
    let mut premature_exits = 0usize;

    for tr in &parsed_trades {
        total_broker_fee += tr.fee;
        let ann = &fifo.row_annots[tr.orig_idx];

        // 优先精确同日匹配，其次允许 [1, +3] 自然日内 T+1 次日开盘跟单匹配，严禁无视日期跨月乱配
        let matched_idx = filled_shadow
            .iter()
            .find(|(idx, o, s_day)| {
                !used_shadow[*idx]
                    && normalize_symbol(&o.symbol) == tr.symbol
                    && o.side.eq_ignore_ascii_case(tr.side)
                    && tr.ymd.is_some()
                    && *s_day == tr.ymd
            })
            .or_else(|| {
                filled_shadow.iter().find(|(idx, o, s_day)| {
                    !used_shadow[*idx]
                        && normalize_symbol(&o.symbol) == tr.symbol
                        && o.side.eq_ignore_ascii_case(tr.side)
                        && within_shadow_window(tr.ymd, *s_day)
                })
            })
            .map(|(idx, _, _)| *idx);

        if let Some(s_idx) = matched_idx {
            used_shadow[s_idx] = true;
            matched_cnt += 1;
            let so = &shadow_orders[s_idx];
            total_shadow_fee += so.fee;
            let s_price = so.price.max(0.0001);
            let adverse_ratio = if tr.side == "BUY" {
                (tr.price - s_price) / s_price
            } else {
                (s_price - tr.price) / s_price
            };
            let slip_bps = (adverse_ratio * 10_000.0 * 10.0).round() / 10.0;
            if slip_bps > 10.0 {
                chase_slippage_count += 1;
            }
            let shadow_day = parse_ymd_date(&so.created_at);
            if tr.side == "SELL"
                && let (Some(cd), Some(sd)) = (tr.ymd, shadow_day)
                && cd < sd
            {
                premature_exits += 1;
            }
            slippage_list.push(slip_bps);
            let qty_diff = tr.qty - so.shares;
            let fee_diff = ((tr.fee - so.fee) * 100.0).round() / 100.0;
            let status = if qty_diff == 0 {
                "matched"
            } else {
                "qty_mismatch"
            };
            rows.push(json!({
                "date": tr.date_raw,
                "symbol": tr.symbol,
                "name": tr.name,
                "side": tr.side,
                "broker_price": (tr.price * 1000.0).round() / 1000.0,
                "shadow_price": (s_price * 1000.0).round() / 1000.0,
                "broker_qty": tr.qty,
                "shadow_qty": so.shares,
                "qty_diff": qty_diff,
                "slippage_bps": slip_bps,
                "broker_fee": (tr.fee * 100.0).round() / 100.0,
                "shadow_fee": (so.fee * 100.0).round() / 100.0,
                "fee_diff": fee_diff,
                "match_status": status,
                "fifo_realized_pnl_yuan": if ann.closed_qty > 0 { Value::from(ann.realized_pnl_yuan) } else { Value::Null },
                "fifo_hold_days": if ann.closed_qty > 0 { Value::from(ann.hold_days) } else { Value::Null },
                "fifo_return_pct": if ann.closed_qty > 0 { Value::from(ann.return_pct) } else { Value::Null },
            }));
        } else {
            if tr.side == "BUY" {
                unplanned_buys += 1;
            } else {
                premature_exits += 1;
            }
            rows.push(json!({
                "date": tr.date_raw,
                "symbol": tr.symbol,
                "name": tr.name,
                "side": tr.side,
                "broker_price": (tr.price * 1000.0).round() / 1000.0,
                "shadow_price": Value::Null,
                "broker_qty": tr.qty,
                "shadow_qty": 0,
                "qty_diff": tr.qty,
                "slippage_bps": Value::Null,
                "broker_fee": (tr.fee * 100.0).round() / 100.0,
                "shadow_fee": 0.0,
                "fee_diff": (tr.fee * 100.0).round() / 100.0,
                "match_status": "unmatched_broker",
                "fifo_realized_pnl_yuan": if ann.closed_qty > 0 { Value::from(ann.realized_pnl_yuan) } else { Value::Null },
                "fifo_hold_days": if ann.closed_qty > 0 { Value::from(ann.hold_days) } else { Value::Null },
                "fifo_return_pct": if ann.closed_qty > 0 { Value::from(ann.return_pct) } else { Value::Null },
            }));
        }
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

    // 双键并出：既 100% 兼容既有单测键名，又让冻结前端精准读出追高滑点与提前下车笔数
    let behavior_diagnosis = json!({
        "unplanned_buys": unplanned_buys,
        "chase_slippage": chase_slippage_count,
        "chase_slippage_count": chase_slippage_count,
        "early_exits": premature_exits,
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
            "实盘交割单与本地影子盘在同窗口内暂未匹配（检出计划外买入 {} 笔、提前卖出 {} 笔、漏执行信号 {} 笔），请结合下方宪法反哺建议收敛盘中主观交易。",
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
        "reconcile_mode": "shadow_reconcile",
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
        "fifo_summary": fifo_summary,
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
