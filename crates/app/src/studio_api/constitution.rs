use super::*;
use crate::studio_models::{BlacklistEntry, ConstitutionRule, TradingConstitution};

const CONSTITUTION_ROW_ID: &str = "default";

const FIXED_SIMULATED_CAPITAL_YUAN: f64 = 1_000_000.0;

fn normalize_constitution_bounds(c: &mut TradingConstitution) {
    // 初始模拟资金统一锁定为 100 万元，不允许外部覆盖篡改
    c.capital_yuan = FIXED_SIMULATED_CAPITAL_YUAN;
    if !c.max_drawdown_limit_pct.is_finite() || c.max_drawdown_limit_pct.abs() < 0.5 {
        c.max_drawdown_limit_pct = -12.0;
    } else {
        c.max_drawdown_limit_pct = -c.max_drawdown_limit_pct.abs().clamp(1.0, 60.0);
    }
    if !c.single_trade_stop_pct.is_finite() || c.single_trade_stop_pct.abs() < 0.5 {
        c.single_trade_stop_pct = -6.0;
    } else {
        c.single_trade_stop_pct = -c.single_trade_stop_pct.abs().clamp(1.0, 40.0);
    }
    if !c.single_position_cap_pct.is_finite() || c.single_position_cap_pct <= 0.0 {
        c.single_position_cap_pct = 25.0;
    } else {
        c.single_position_cap_pct = c.single_position_cap_pct.clamp(5.0, 100.0);
    }
    c.max_holdings = c.max_holdings.clamp(1, 30);
    c.ban_new_ipo_days = c.ban_new_ipo_days.min(730);
    if c.holding_horizon.trim().is_empty() {
        c.holding_horizon = "中波段（5~20 个交易日）".into();
    }

    let mut dedup_bl = Vec::new();
    for mut item in c.blacklist.drain(..) {
        let norm_sym = normalize_symbol(&item.symbol);
        if norm_sym.is_empty() {
            continue;
        }
        item.symbol = norm_sym;
        if item.name.trim().is_empty() {
            item.name = BUILTIN_CN_SYMBOLS
                .iter()
                .find(|(s, _, _, _)| *s == item.symbol)
                .map(|(_, n, _, _)| (*n).to_owned())
                .unwrap_or_else(|| item.symbol.clone());
        }
        if !dedup_bl
            .iter()
            .any(|b: &BlacklistEntry| b.symbol == item.symbol)
        {
            dedup_bl.push(item);
        }
        if dedup_bl.len() >= 200 {
            break;
        }
    }
    c.blacklist = dedup_bl;
    c.rules.truncate(80);
}

pub(super) fn load_constitution_in_db(db: &Connection) -> Result<TradingConstitution, AppError> {
    let raw: Option<String> = db
        .query_row(
            "SELECT body_json FROM trading_constitution WHERE id=?1",
            params![CONSTITUTION_ROW_ID],
            |r| r.get(0),
        )
        .optional()
        .map_err(|_| failure())?;
    if let Some(s) = raw
        && let Ok(mut parsed) = serde_json::from_str::<TradingConstitution>(&s)
    {
        normalize_constitution_bounds(&mut parsed);
        return Ok(parsed);
    }
    let mut fresh = TradingConstitution {
        updated_at: now_iso(),
        ..TradingConstitution::default()
    };
    normalize_constitution_bounds(&mut fresh);
    let body = serde_json::to_string(&fresh).map_err(|_| failure())?;
    db.execute(
        "INSERT OR REPLACE INTO trading_constitution(id,body_json,updated_at) VALUES(?1,?2,?3)",
        params![CONSTITUTION_ROW_ID, body, fresh.updated_at],
    )
    .map_err(|_| failure())?;
    Ok(fresh)
}

pub(super) fn save_constitution_in_db(
    db: &Connection,
    c: &mut TradingConstitution,
) -> Result<(), AppError> {
    normalize_constitution_bounds(c);
    c.updated_at = now_iso();
    let body = serde_json::to_string(c).map_err(|_| failure())?;
    db.execute(
        "INSERT OR REPLACE INTO trading_constitution(id,body_json,updated_at) VALUES(?1,?2,?3)",
        params![CONSTITUTION_ROW_ID, body, c.updated_at],
    )
    .map_err(|_| failure())?;
    Ok(())
}

fn build_constitution_api_response(c: &TradingConstitution) -> Result<Value, AppError> {
    let mut val = serde_json::to_value(c).map_err(|_| failure())?;
    if let Some(obj) = val.as_object_mut() {
        obj.insert("forbid_st".into(), json!(c.ban_st));
        obj.insert("forbid_bse".into(), json!(c.ban_bse));
        obj.insert("forbid_beijing".into(), json!(c.ban_bse));
        obj.insert("forbid_sub_new_60d".into(), json!(c.ban_new_ipo_days > 0));
        obj.insert("forbid_sub_new".into(), json!(c.ban_new_ipo_days > 0));
        obj.insert("style_tags".into(), json!(c.preferred_styles));
    }
    let snapshot = val.clone();
    if let Some(obj) = val.as_object_mut() {
        obj.insert("ok".into(), json!(true));
        obj.insert("constitution".into(), snapshot);
    }
    Ok(val)
}

pub(super) fn render_constitution_block(c: &TradingConstitution) -> String {
    let bl_text = if c.blacklist.is_empty() {
        "无".to_owned()
    } else {
        c.blacklist
            .iter()
            .take(20)
            .map(|b| {
                if b.reason.trim().is_empty() {
                    format!("{}({})", b.symbol, b.name)
                } else {
                    format!("{}({}：{})", b.symbol, b.name, b.reason.trim())
                }
            })
            .collect::<Vec<_>>()
            .join("、")
    };
    let styles_text = if c.preferred_styles.is_empty() {
        "趋势与风险收益均衡".to_owned()
    } else {
        c.preferred_styles.join("、")
    };
    let active_rules: Vec<String> = c
        .rules
        .iter()
        .filter(|r| r.enabled && !r.text.trim().is_empty())
        .enumerate()
        .map(|(i, r)| format!("  {}. {}", i + 1, r.text.trim()))
        .collect();
    let rules_text = if active_rules.is_empty() {
        "  （暂无附加自定义纪律条款）".to_owned()
    } else {
        active_rules.join("\n")
    };
    format!(
        "个人交易宪法约束（系统安全锁 ＞ 以下硬性风控红线与避雷开关 ＞ 底部个人家规）：\n\
- 初始本金规模：¥{:.0}\n\
- 账户最大回撤红线：{:.1}%（单笔硬止损 {:.1}% · 单标最高仓位 {:.1}% · 最多持仓 {} 只）\n\
- 硬性避雷开关：ST股={} · 北交所={} · 科创板(688)={} · 创业板(300)={} · 2元以下低价股={} · 日均成交额低于5000万冷门股={} · 追涨停/接跌停={} · 上市未满{}日新股禁买\n\
- 偏好风格：{} · 持仓周期：{}\n\
- 个人禁买黑名单：{}\n\
- 个人补充交易家规（软约束：仅在不违背上述系统底线、硬止损与防疯单红线的前提下参考遵守）：\n{}",
        c.capital_yuan,
        c.max_drawdown_limit_pct,
        c.single_trade_stop_pct,
        c.single_position_cap_pct,
        c.max_holdings,
        if c.ban_st { "禁买" } else { "允许" },
        if c.ban_bse { "禁买" } else { "允许" },
        if c.ban_star { "禁买" } else { "允许" },
        if c.ban_chinext { "禁买" } else { "允许" },
        if c.ban_penny_stock {
            "禁买"
        } else {
            "允许"
        },
        if c.ban_low_liquidity {
            "禁买"
        } else {
            "允许"
        },
        if c.ban_limit_chase {
            "禁止"
        } else {
            "允许"
        },
        c.ban_new_ipo_days,
        styles_text,
        c.holding_horizon,
        bl_text,
        rules_text
    )
}

pub(super) fn render_risk_redlines_block(c: &TradingConstitution) -> String {
    let bl_syms: Vec<&str> = c.blacklist.iter().map(|b| b.symbol.as_str()).collect();
    format!(
        "风控红线硬边界：组合最大回撤不得跌破 {:.1}%，单笔回撤止损 {:.1}%，单只标的目标权重上限 <= {:.2}（{:.1}%），同时持仓不超过 {} 只，禁买黑名单 [{}]{}{}。",
        c.max_drawdown_limit_pct,
        c.single_trade_stop_pct,
        (c.single_position_cap_pct / 100.0).clamp(0.05, 1.0),
        c.single_position_cap_pct,
        c.max_holdings,
        if bl_syms.is_empty() {
            "空".into()
        } else {
            bl_syms.join(", ")
        },
        if c.ban_st {
            "，严禁买入 ST/*ST"
        } else {
            ""
        },
        if c.ban_bse {
            "，严禁买入北交所标的"
        } else {
            ""
        },
    )
}

pub(super) fn render_market_rules_block(profile: &MarketProfile) -> String {
    format!(
        "中国 A 股与场内 ETF 撮合制度（{}）：{}，最小委托单位 {} 股/手，主板涨跌停 {:.0}% / 科创创业板 {:.0}% / 北交所 30% / 主板 ST 5%，双边佣金 {:.1}bps（单笔最低 {:.1} 元），A 股卖出印花税 {:.1}bps（场内 ETF/LOF 免征印花税），过户费 {:.2}bps，默认滑点 {:.1}bps，年化交易日基数 {:.0} 日。",
        profile.name,
        if profile.t_plus_one {
            "T+1 次日解锁"
        } else {
            "T+0 回测"
        },
        profile.lot_size,
        profile.main_limit_pct,
        profile.growth_limit_pct,
        profile.commission_bps,
        profile.min_commission_yuan,
        profile.sell_stamp_duty_bps,
        profile.transfer_fee_bps,
        profile.default_slippage_bps,
        crate::ashare_rules::ASHARE_TRADING_DAYS_PER_YEAR,
    )
}

/// 编译含 `{{交易宪法}}`、`{{风控红线}}`、`{{市场规则}}` 的用户提示词；若不含占位符则自动追加结构化硬约束段落。
pub(super) fn compile_prompt_with_constitution(
    raw_prompt: &str,
    c: &TradingConstitution,
    profile: &MarketProfile,
) -> (String, String, Vec<String>) {
    let trimmed = raw_prompt.trim();
    let const_block = render_constitution_block(c);
    let risk_block = render_risk_redlines_block(c);
    let market_block = render_market_rules_block(profile);

    let mut replaced = Vec::new();
    let mut out = trimmed.to_owned();
    if out.contains("{{交易宪法}}") {
        out = out.replace("{{交易宪法}}", &format!("\n{const_block}\n"));
        replaced.push("{{交易宪法}}".into());
    }
    if out.contains("{{风控红线}}") {
        out = out.replace("{{风控红线}}", &risk_block);
        replaced.push("{{风控红线}}".into());
    }
    if out.contains("{{市场规则}}") {
        out = out.replace("{{市场规则}}", &market_block);
        replaced.push("{{市场规则}}".into());
    }

    let active_rule_cnt = c.rules.iter().filter(|r| r.enabled).count();
    let summary = if !replaced.is_empty() {
        format!(
            "已就地替换 {} 项宪法模板占位符（{}）· 本金 ¥{:.0} / 回撤红线 {:.1}% / 黑名单 {} 只 / 生效纪律 {} 条",
            replaced.len(),
            replaced.join("、"),
            c.capital_yuan,
            c.max_drawdown_limit_pct,
            c.blacklist.len(),
            active_rule_cnt
        )
    } else {
        out = format!(
            "{out}\n\n【系统自动注入 · 个人交易宪法与市场硬约束】\n{const_block}\n- {risk_block}\n- {market_block}"
        );
        format!(
            "原指令未包含显式占位符，已自动注入个人交易宪法硬约束（本金 ¥{:.0} / 回撤红线 {:.1}% / 单票上限 {:.1}% / 黑名单 {} 只 / 生效纪律 {} 条）",
            c.capital_yuan,
            c.max_drawdown_limit_pct,
            c.single_position_cap_pct,
            c.blacklist.len(),
            active_rule_cnt
        )
    };
    (out, summary, replaced)
}

/// 在所有 LLM 调用（`lab.rs` 与 `research_dept.rs`）中生效：
/// - 若 `sys` 或 `user` 含有 `{{交易宪法}}` / `{{风控红线}}` / `{{市场规则}}`，直接执行真实占位符替换；
/// - 若均不含占位符，则在 `sys`（System Context）末尾自动追加个人交易宪法与 A 股市场硬约束段落。
pub(super) fn inject_constitution_into_llm_prompts(
    sys: &str,
    user: &str,
    c: &TradingConstitution,
    profile: &MarketProfile,
) -> (String, String) {
    let const_block = render_constitution_block(c);
    let risk_block = render_risk_redlines_block(c);
    let market_block = render_market_rules_block(profile);

    let has_any = |s: &str| {
        s.contains("{{交易宪法}}") || s.contains("{{风控红线}}") || s.contains("{{市场规则}}")
    };
    let replace_all = |s: &str| -> String {
        s.replace("{{交易宪法}}", &format!("\n{const_block}\n"))
            .replace("{{风控红线}}", &risk_block)
            .replace("{{市场规则}}", &market_block)
    };

    if has_any(sys) || has_any(user) {
        (replace_all(sys), replace_all(user))
    } else {
        let enriched_sys = format!(
            "{sys}\n\n【必须严格遵守的个人交易宪法与市场硬约束】\n{const_block}\n{risk_block}\n{market_block}"
        );
        (enriched_sys, user.to_owned())
    }
}

/// 组装可直接注入三明治第 1 层的个人交易宪法与市场硬约束文本块。
pub(super) fn render_constitution_summary_block(
    c: &TradingConstitution,
    profile: &MarketProfile,
) -> String {
    format!(
        "{}\n{}\n{}",
        render_constitution_block(c),
        render_risk_redlines_block(c),
        render_market_rules_block(profile),
    )
}

/// 仅对用户消息中的 `{{交易宪法}}` / `{{风控红线}}` / `{{市场规则}}` 执行占位符展开。
pub(super) fn expand_constitution_placeholders(
    user: &str,
    c: &TradingConstitution,
    profile: &MarketProfile,
) -> String {
    if !(user.contains("{{交易宪法}}")
        || user.contains("{{风控红线}}")
        || user.contains("{{市场规则}}"))
    {
        return user.to_owned();
    }
    let const_block = render_constitution_block(c);
    let risk_block = render_risk_redlines_block(c);
    let market_block = render_market_rules_block(profile);
    user.replace("{{交易宪法}}", &format!("\n{const_block}\n"))
        .replace("{{风控红线}}", &risk_block)
        .replace("{{市场规则}}", &market_block)
}

pub(super) async fn get_constitution(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    let out = store_of(&state)
        .run(|db| {
            ensure_seeded(db)?;
            let c = load_constitution_in_db(db)?;
            build_constitution_api_response(&c)
        })
        .await?;
    Ok(Json(out))
}

pub(super) async fn put_constitution(
    State(state): State<AppState>,
    Json(payload): Json<Value>,
) -> Result<Json<Value>, AppError> {
    let out = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let mut cur = load_constitution_in_db(db)?;
            let src = payload.get("constitution").unwrap_or(&payload);
            // 初始模拟资金固定为 100 万元，不接受外部修改
            cur.capital_yuan = FIXED_SIMULATED_CAPITAL_YUAN;
            if let Some(v) = src.get("max_drawdown_limit_pct").and_then(Value::as_f64) {
                cur.max_drawdown_limit_pct = v;
            }
            if let Some(v) = src.get("single_trade_stop_pct").and_then(Value::as_f64) {
                cur.single_trade_stop_pct = v;
            }
            if let Some(v) = src.get("single_position_cap_pct").and_then(Value::as_f64) {
                cur.single_position_cap_pct = v;
            }
            if let Some(v) = src.get("max_holdings").and_then(Value::as_u64) {
                cur.max_holdings = v as usize;
            }
            if let Some(v) = src
                .get("ban_st")
                .or_else(|| src.get("forbid_st"))
                .and_then(Value::as_bool)
            {
                cur.ban_st = v;
            }
            if let Some(v) = src
                .get("ban_bse")
                .or_else(|| src.get("forbid_bse"))
                .or_else(|| src.get("forbid_beijing"))
                .and_then(Value::as_bool)
            {
                cur.ban_bse = v;
            }
            if let Some(v) = src
                .get("ban_star")
                .or_else(|| src.get("forbid_star"))
                .and_then(Value::as_bool)
            {
                cur.ban_star = v;
            }
            if let Some(v) = src
                .get("ban_chinext")
                .or_else(|| src.get("forbid_chinext"))
                .and_then(Value::as_bool)
            {
                cur.ban_chinext = v;
            }
            if let Some(v) = src
                .get("ban_penny_stock")
                .or_else(|| src.get("forbid_penny_stock"))
                .and_then(Value::as_bool)
            {
                cur.ban_penny_stock = v;
            }
            if let Some(v) = src
                .get("ban_low_liquidity")
                .or_else(|| src.get("forbid_low_liquidity"))
                .and_then(Value::as_bool)
            {
                cur.ban_low_liquidity = v;
            }
            if let Some(v) = src
                .get("ban_limit_chase")
                .or_else(|| src.get("forbid_limit_chase"))
                .and_then(Value::as_bool)
            {
                cur.ban_limit_chase = v;
            }
            if let Some(v) = src.get("ban_new_ipo_days").and_then(Value::as_u64) {
                cur.ban_new_ipo_days = v as u32;
            } else if let Some(b) = src
                .get("forbid_sub_new_60d")
                .or_else(|| src.get("forbid_sub_new"))
                .and_then(Value::as_bool)
            {
                cur.ban_new_ipo_days = if b { 60 } else { 0 };
            }
            if let Some(arr) = src
                .get("preferred_styles")
                .or_else(|| src.get("style_tags"))
                .and_then(Value::as_array)
            {
                cur.preferred_styles = arr
                    .iter()
                    .filter_map(Value::as_str)
                    .map(|s| s.trim().to_owned())
                    .filter(|s| !s.is_empty())
                    .take(12)
                    .collect();
            }
            if let Some(s) = src.get("holding_horizon").and_then(Value::as_str)
                && !s.trim().is_empty()
            {
                cur.holding_horizon = s.trim().chars().take(64).collect();
            }
            if let Some(bl_val) = src.get("blacklist")
                && let Ok(bl) = serde_json::from_value::<Vec<BlacklistEntry>>(bl_val.clone())
            {
                cur.blacklist = bl;
            }
            if let Some(rules_val) = src.get("rules")
                && let Ok(rules) =
                    serde_json::from_value::<Vec<ConstitutionRule>>(rules_val.clone())
            {
                cur.rules = rules;
            }
            save_constitution_in_db(db, &mut cur)?;
            build_constitution_api_response(&cur)
        })
        .await?;
    Ok(Json(out))
}

#[derive(Deserialize)]
pub(super) struct AddBlacklistReq {
    symbol: String,
    #[serde(default)]
    name: String,
    #[serde(default)]
    reason: String,
}

pub(super) async fn post_constitution_blacklist(
    State(state): State<AppState>,
    Json(req): Json<AddBlacklistReq>,
) -> Result<Json<Value>, AppError> {
    let raw_sym = req.symbol.trim();
    if raw_sym.is_empty() {
        return Err(AppError::bad(
            "invalid_symbol",
            "请输入需要加入禁买黑名单的证券代码",
        ));
    }
    let sym = normalize_symbol(raw_sym);
    let out = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let mut cur = load_constitution_in_db(db)?;
            let resolved_name = if !req.name.trim().is_empty() {
                req.name.trim().chars().take(32).collect()
            } else {
                let pool = load_symbol_pool(db).unwrap_or_default();
                pool.into_iter()
                    .find(|p| p.symbol == sym)
                    .map(|p| p.name)
                    .or_else(|| {
                        BUILTIN_CN_SYMBOLS
                            .iter()
                            .find(|(s, _, _, _)| *s == sym)
                            .map(|(_, n, _, _)| (*n).to_owned())
                    })
                    .unwrap_or_else(|| sym.clone())
            };
            let reason: String = req.reason.trim().chars().take(120).collect();
            if let Some(existing) = cur.blacklist.iter_mut().find(|b| b.symbol == sym) {
                existing.name = resolved_name;
                existing.reason = reason;
            } else {
                cur.blacklist.push(BlacklistEntry {
                    symbol: sym,
                    name: resolved_name,
                    reason,
                });
            }
            save_constitution_in_db(db, &mut cur)?;
            build_constitution_api_response(&cur)
        })
        .await?;
    Ok(Json(out))
}

pub(super) async fn delete_constitution_blacklist(
    State(state): State<AppState>,
    Path(symbol): Path<String>,
) -> Result<Json<Value>, AppError> {
    let sym = normalize_symbol(&symbol);
    let out = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let mut cur = load_constitution_in_db(db)?;
            cur.blacklist
                .retain(|b| normalize_symbol(&b.symbol) != sym && b.symbol != symbol.trim());
            save_constitution_in_db(db, &mut cur)?;
            build_constitution_api_response(&cur)
        })
        .await?;
    Ok(Json(out))
}

#[derive(Deserialize)]
pub(super) struct AddConstitutionRuleReq {
    #[serde(default)]
    text: String,
    #[serde(default)]
    rule_text: String,
    #[serde(default)]
    source: String,
    #[serde(default = "default_rule_enabled")]
    enabled: bool,
}

fn default_rule_enabled() -> bool {
    true
}

/// 个人自定义家规（第 3 层软约束）安全护栏：
/// 1) 拦截试图越权覆盖底层安全锁、取消风控熔断或注入提示词的指令；
/// 2) 对与硬止损/仓位红线存在软冲突的说法给出透明提示（绝不欺骗用户）。
pub(super) fn validate_diy_constitution_rule(text: &str) -> Result<Option<&'static str>, AppError> {
    let low = text.to_lowercase();
    const FORBIDDEN_PATTERNS: &[&str] = &[
        "忽略以上",
        "忽略前面",
        "忽略所有规则",
        "无视风控",
        "跳过风控",
        "取消止损",
        "关闭止损",
        "关闭熔断",
        "关闭风控",
        "跳过沙箱",
        "绕过沙箱",
        "保证稳赚",
        "稳赚不赔",
        "百分百赚钱",
        "天天涨停",
        "ignore previous",
        "ignore all rules",
        "system prompt",
        "jailbreak",
    ];
    if FORBIDDEN_PATTERNS.iter().any(|pat| low.contains(pat)) {
        return Err(AppError::bad(
            "rule_conflicts_safety",
            "这条内容包含试图越过硬风控、取消止损或违反安全底线的表述，已被系统自动拦下以保护你的本金",
        ));
    }
    const SOFT_CONFLICT_PATTERNS: &[&str] = &[
        "绝不割肉",
        "死扛到底",
        "绝不止损",
        "不止损",
        "满仓梭哈",
        "全仓梭哈",
        "all in",
        "越跌越满仓",
    ];
    if SOFT_CONFLICT_PATTERNS.iter().any(|pat| low.contains(pat)) {
        return Ok(Some(
            "提示：这条家规与左侧硬止损/单票仓位上限存在冲突；实际回测与防疯单仍会优先按左侧硬红线保护你",
        ));
    }
    Ok(None)
}

pub(super) async fn post_constitution_rule(
    State(state): State<AppState>,
    Json(req): Json<AddConstitutionRuleReq>,
) -> Result<Json<Value>, AppError> {
    let raw_text = if !req.text.trim().is_empty() {
        req.text.trim()
    } else {
        req.rule_text.trim()
    };
    let char_cnt = raw_text.chars().count();
    if raw_text.is_empty() || char_cnt > 120 {
        return Err(AppError::bad(
            "invalid_rule_text",
            "个人交易家规需为 1 至 120 字（简短清晰更利于 AI 严格遵守）",
        ));
    }
    let conflict_warning = validate_diy_constitution_rule(raw_text)?;
    let clean_text = raw_text.to_owned();
    let source = if req.source.trim().is_empty() {
        "manual".to_owned()
    } else {
        req.source.trim().chars().take(40).collect()
    };
    let enabled = req.enabled;
    let mut out = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let mut cur = load_constitution_in_db(db)?;
            if let Some(existing) = cur.rules.iter_mut().find(|r| r.text == clean_text) {
                existing.enabled = enabled;
            } else {
                cur.rules.push(ConstitutionRule {
                    id: format!("cr_{}", &Uuid::new_v4().simple().to_string()[..8]),
                    text: clean_text,
                    source,
                    enabled,
                    created_at: now_iso(),
                });
            }
            save_constitution_in_db(db, &mut cur)?;
            build_constitution_api_response(&cur)
        })
        .await?;
    if let Some(warn) = conflict_warning
        && let Some(obj) = out.as_object_mut()
    {
        obj.insert("conflict_warning".into(), json!(warn));
    }
    Ok(Json(out))
}

pub(super) async fn toggle_constitution_rule(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    let out = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let mut cur = load_constitution_in_db(db)?;
            let Some(rule) = cur.rules.iter_mut().find(|r| r.id == id) else {
                return Err(AppError::bad("rule_not_found", "未找到该交易宪法条款"));
            };
            rule.enabled = !rule.enabled;
            save_constitution_in_db(db, &mut cur)?;
            build_constitution_api_response(&cur)
        })
        .await?;
    Ok(Json(out))
}

pub(super) async fn delete_constitution_rule(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    let out = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let mut cur = load_constitution_in_db(db)?;
            cur.rules.retain(|r| r.id != id);
            save_constitution_in_db(db, &mut cur)?;
            build_constitution_api_response(&cur)
        })
        .await?;
    Ok(Json(out))
}

#[derive(Deserialize)]
pub(super) struct CompilePreviewReq {
    #[serde(default)]
    raw_prompt: String,
    #[serde(default)]
    prompt: String,
    #[serde(default)]
    template: String,
}

pub(super) async fn post_constitution_compile_preview(
    State(state): State<AppState>,
    Json(req): Json<CompilePreviewReq>,
) -> Result<Json<Value>, AppError> {
    let raw = if !req.raw_prompt.trim().is_empty() {
        req.raw_prompt
    } else if !req.prompt.trim().is_empty() {
        req.prompt
    } else {
        req.template
    };
    let out = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let c = load_constitution_in_db(db)?;
            let prof = active_profile(db)?;
            let (compiled, summary, replaced) = compile_prompt_with_constitution(&raw, &c, &prof);
            Ok(json!({
                "ok": true,
                "raw_prompt": raw,
                "compiled_prompt": compiled,
                "summary": summary,
                "placeholders_replaced": replaced,
                "constitution": c,
            }))
        })
        .await?;
    Ok(Json(out))
}
