use crate::ashare_rules::{DEFAULT_PUBLIC_PREVIEW_SYMBOL, normalize_ashare_symbol};
use crate::studio_models::{
    MarketProfile, RiskGearConfig, RiskModule, StrategyCard, TradingConstitution,
};
use crate::studio_sandbox::{
    FORBIDDEN_IDENTIFIERS, extract_python_identifiers, inspect_portfolio_strategy,
    inspect_python_strategy, preprocess_python_lines,
};
use serde::{Deserialize, Serialize};
use serde_json::json;

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct CompiledExport {
    pub target: String, // "qmt" | "ptrade" | "json"
    pub filename: String,
    pub language: String,
    pub content: String,
    pub risk_summary: String,
}

/// 清洗写入 Python 单行注释或 docstring 的元数据：彻底剥离换行/控制字符与三引号，阻断注释逃逸注入。
fn sanitize_py_comment(raw: &str) -> String {
    raw.chars()
        .map(|c| {
            if c == '\r' || c == '\n' || c.is_control() {
                ' '
            } else {
                c
            }
        })
        .collect::<String>()
        .replace("\"\"\"", " ")
        .replace("'''", " ")
        .trim()
        .chars()
        .take(160)
        .collect()
}

/// 将任意字符串编码为严格转义的 Python 字符串字面量，彻底阻断引号逃逸与代码注入。
fn py_str(raw: &str) -> String {
    serde_json::to_string(raw).unwrap_or_else(|_| "\"\"".into())
}

/// 将字符串切片编码为严格转义的 Python 字符串列表字面量。
fn py_str_list(items: &[String]) -> String {
    let joined: Vec<String> = items.iter().map(|s| py_str(s)).collect();
    format!("[{}]", joined.join(", "))
}

/// 导出脚手架宿主的保留顶层标识符（按词边界校验，绝不误杀 `initial` / `init_weight` 等合法变量名）。
const EXPORT_RESERVED_IDENTIFIERS: &[&str] = &[
    "REQUIRE_MANUAL_CONFIRM",
    "BLACKLIST_SYMBOLS",
    "RiskGuard",
    "handle_data",
    "handlebar",
    "initialize",
    "init",
    "_compute_real_drawdown_pct",
    "_compute_qmt_drawdown_pct",
    "_compute_ptrade_position_state",
    "_compute_qmt_position_state",
    "check_circuit_breaker",
    "_build_isolated_signal_fn",
    "_SD_SIGNAL_FN",
    "xt_trader",
    "xtconstant",
    "g",
];

/// 将内部规范证券代码（`XSHG:600519` / `XSHE:300750` / `XBSE:830799`）转换为 QMT 或 Ptrade 终端代码。
pub fn to_terminal_symbol(raw: &str, target: &str) -> String {
    let norm = normalize_ashare_symbol(raw);
    let (exch, code) = norm.split_once(':').unwrap_or(("XSHG", "600519"));
    match (target, exch) {
        ("ptrade", "XSHG") => format!("{code}.SS"),
        (_, "XSHG") => format!("{code}.SH"),
        (_, "XSHE") => format!("{code}.SZ"),
        (_, "XBSE") => format!("{code}.BJ"),
        ("ptrade", _) => format!("{code}.SS"),
        _ => format!("{code}.SH"),
    }
}

fn find_symbol_token_in_text(text: &str) -> Option<String> {
    for raw_tok in text.split(|c: char| {
        c.is_whitespace()
            || matches!(
                c,
                ',' | ';' | '，' | '、' | '(' | ')' | '（' | '）' | '[' | ']' | '|' | '/'
            )
    }) {
        let tok = raw_tok.trim();
        let up = tok.to_ascii_uppercase();
        if (up.starts_with("XSHG:") || up.starts_with("XSHE:") || up.starts_with("XBSE:"))
            && up.len() == 11
            && up[5..].chars().all(|c| c.is_ascii_digit())
        {
            return Some(up);
        }
        if (up.ends_with(".SH")
            || up.ends_with(".SS")
            || up.ends_with(".SZ")
            || up.ends_with(".BJ"))
            && up.len() == 9
            && up[..6].chars().all(|c| c.is_ascii_digit())
        {
            return Some(normalize_ashare_symbol(&up));
        }
    }
    None
}

/// 解析策略卡真实绑定的主交易标的与组合标的池（无绑定时回退公开预览首只 `XSHG:600519`，严禁硬编码 `510300`）。
pub fn resolve_strategy_bound_symbols(strategy: &StrategyCard) -> (String, Vec<String>) {
    let mut universe: Vec<String> = strategy
        .universe_symbols
        .iter()
        .map(|s| normalize_ashare_symbol(s))
        .filter(|s| !s.is_empty())
        .collect();
    let primary = if !strategy.target_symbol.trim().is_empty() {
        normalize_ashare_symbol(&strategy.target_symbol)
    } else if let Some(first) = universe.first() {
        first.clone()
    } else if let Some(found) = find_symbol_token_in_text(&strategy.market_scope)
        .or_else(|| find_symbol_token_in_text(&strategy.prompt_dna))
    {
        found
    } else {
        DEFAULT_PUBLIC_PREVIEW_SYMBOL.to_owned()
    };
    if !universe.contains(&primary) {
        universe.insert(0, primary.clone());
    }
    (primary, universe)
}

#[derive(Clone, Debug, PartialEq)]
enum PyParamVal {
    Bool(bool),
    Int(i64),
    Float(f64),
    Str(String),
}

impl PyParamVal {
    fn to_python_literal(&self) -> String {
        match self {
            Self::Bool(true) => "True".into(),
            Self::Bool(false) => "False".into(),
            Self::Int(v) => v.to_string(),
            Self::Float(v) => {
                let s = format!("{v}");
                if s.contains('.') || s.contains('e') || s.contains('E') {
                    s
                } else {
                    format!("{s}.0")
                }
            }
            Self::Str(s) => py_str(s),
        }
    }

    fn to_json_value(&self) -> serde_json::Value {
        match self {
            Self::Bool(b) => json!(b),
            Self::Int(v) => json!(v),
            Self::Float(v) => json!(v),
            Self::Str(s) => json!(s),
        }
    }
}

/// 从策略源码中静态提取真实的 `params.get("key", default)` 默认参数字典（不执行代码、零注入风险）。
fn extract_strategy_params_from_code(code: &str) -> Vec<(String, PyParamVal)> {
    let mut out: Vec<(String, PyParamVal)> = Vec::new();
    let needle = "params.get(";
    let mut rest = code;
    while let Some(pos) = rest.find(needle) {
        rest = &rest[pos + needle.len()..];
        let trimmed = rest.trim_start();
        let Some(quote) = trimmed.chars().next().filter(|c| *c == '"' || *c == '\'') else {
            continue;
        };
        let after_q = &trimmed[1..];
        let Some(end_q) = after_q.find(quote) else {
            continue;
        };
        let key = &after_q[..end_q];
        if key.is_empty()
            || key.len() > 40
            || !key.chars().all(|c| c.is_ascii_alphanumeric() || c == '_')
            || key.chars().next().is_some_and(|c| c.is_ascii_digit())
        {
            continue;
        }
        let after_key = after_q[end_q + 1..].trim_start();
        if !after_key.starts_with(',') {
            continue;
        }
        let val_part = after_key[1..].trim_start();
        let Some(close_paren) = val_part.find(')') else {
            continue;
        };
        let raw_val = val_part[..close_paren].trim();
        let parsed = if raw_val == "True" {
            Some(PyParamVal::Bool(true))
        } else if raw_val == "False" {
            Some(PyParamVal::Bool(false))
        } else if let Ok(iv) = raw_val.parse::<i64>() {
            Some(PyParamVal::Int(iv))
        } else if let Ok(fv) = raw_val.parse::<f64>() {
            if fv.is_finite() {
                Some(PyParamVal::Float(fv))
            } else {
                None
            }
        } else if ((raw_val.starts_with('"') && raw_val.ends_with('"'))
            || (raw_val.starts_with('\'') && raw_val.ends_with('\'')))
            && raw_val.len() >= 2
        {
            let inner = &raw_val[1..raw_val.len() - 1];
            if !inner.contains(['\r', '\n', '\\', '"', '\'']) && inner.len() <= 64 {
                Some(PyParamVal::Str(inner.to_owned()))
            } else {
                None
            }
        } else {
            None
        };
        if let Some(pv) = parsed
            && !out.iter().any(|(k, _)| k == key)
        {
            out.push((key.to_owned(), pv));
        }
    }
    out
}

fn format_py_params_dict(params: &[(String, PyParamVal)]) -> String {
    if params.is_empty() {
        return "{}".into();
    }
    let items: Vec<String> = params
        .iter()
        .map(|(k, v)| format!("{}: {}", py_str(k), v.to_python_literal()))
        .collect();
    format!("{{{}}}", items.join(", "))
}

/// 从策略源码中静态提取默认参数字典（供盘后孵化与影子盘调仓传入沙箱，零代码执行）。
pub fn extract_strategy_params_json(code: &str, is_portfolio: bool) -> serde_json::Value {
    let extracted = extract_strategy_params_from_code(code);
    if extracted.is_empty() {
        if is_portfolio {
            json!({ "lookback": 20, "top_k": 2, "rebalance_days": 5 })
        } else {
            json!({ "lookback": 20, "stop_loss": 0.08 })
        }
    } else {
        let mut map = serde_json::Map::new();
        for (k, v) in extracted {
            map.insert(k, v.to_json_value());
        }
        serde_json::Value::Object(map)
    }
}

/// 严格校验待嵌入导出模板的策略源码顶层结构与词边界标识符：
/// 1. 必须通过静态安全门禁（含跨行三引号、反斜杠续行、NFKC 全角、f-string 与 async/复合语句拦截）；
/// 2. 按词边界禁止全部宿主保留标识符、内建别名（`eval`/`globals` 等）与券商下单/上下文名（`passorder`/`order`/`ContextInfo`/`g` 等），同时不误杀 `initial`/`init_weight`；
/// 3. 模块顶层（缩进为 0）仅允许注释、docstring、`import`、`from` 与 `def` 定义，且禁止顶层分号 `;`。
fn is_safe_export_top_level(code: &str) -> bool {
    let (cleaned_lines, lexical_violations) = preprocess_python_lines(code);
    if !lexical_violations.is_empty() {
        return false;
    }
    for (_, line) in &cleaned_lines {
        for ident in extract_python_identifiers(line) {
            if EXPORT_RESERVED_IDENTIFIERS.contains(&ident)
                || FORBIDDEN_IDENTIFIERS.iter().any(|(f, _)| *f == ident)
            {
                return false;
            }
        }
    }
    let mut in_triple: Option<&'static str> = None;
    for raw_line in code.lines() {
        let trimmed = raw_line.trim();
        if let Some(delim) = in_triple {
            if trimmed.contains(delim) {
                in_triple = None;
            }
            continue;
        }
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        let is_indented = raw_line.starts_with(' ') || raw_line.starts_with('\t');
        if is_indented {
            if trimmed.starts_with("\"\"\"") && trimmed.matches("\"\"\"").count() == 1 {
                in_triple = Some("\"\"\"");
            } else if trimmed.starts_with("'''") && trimmed.matches("'''").count() == 1 {
                in_triple = Some("'''");
            }
            continue;
        }
        // 顶层（indent == 0）仅放行 import / from / def 或模块 docstring
        if trimmed.starts_with("\"\"\"") {
            if trimmed.matches("\"\"\"").count() == 1 {
                in_triple = Some("\"\"\"");
            }
            continue;
        }
        if trimmed.starts_with("'''") {
            if trimmed.matches("'''").count() == 1 {
                in_triple = Some("'''");
            }
            continue;
        }
        let first_kw = trimmed.split_whitespace().next().unwrap_or("");
        if !matches!(first_kw, "import" | "from" | "def") || trimmed.contains(';') {
            return false;
        }
    }
    in_triple.is_none()
}

/// 将策略源码缩进封装至隔离局部工厂函数 `_build_isolated_signal_fn()` 内，避免污染宿主全局命名空间或接触 `ContextInfo`/`g`/`REQUIRE_MANUAL_CONFIRM`。
fn indent_for_isolated_scope(code: &str) -> String {
    code.lines()
        .map(|l| {
            if l.trim().is_empty() {
                String::new()
            } else {
                format!("    {l}")
            }
        })
        .collect::<Vec<_>>()
        .join("\n")
}

/// 将仅限通过静态 AST 审验且满足顶层防覆写约束的策略源码安全嵌入隔离作用域；未通过安审的代码绝不直接写入导出脚本。
fn safe_embedded_strategy_block(strategy: &StrategyCard) -> (String, bool, bool) {
    let trimmed = strategy.code.trim();
    if trimmed.is_empty() {
        return (
            "def _build_isolated_signal_fn():\n    # 策略源码为空：请自行实现 generate_signals(bars, params) 后再接入信号调度\n    def generate_signals(bars, params):\n        return [0.0 for _ in bars]\n    return generate_signals\n"
                .into(),
            false,
            false,
        );
    }
    let single_ok = inspect_python_strategy(trimmed).passed;
    let port_ok = inspect_portfolio_strategy(trimmed).passed;
    if (!single_ok && !port_ok) || !is_safe_export_top_level(trimmed) {
        return (
            "def _build_isolated_signal_fn():\n    # [安全拦截] 原策略源码未通过静态 AST 安全审验或触碰导出护栏保留顶层约束，已拒绝自动嵌入导出脚手架\n    def generate_signals(bars, params):\n        return [0.0 for _ in bars]\n    return generate_signals\n"
                .into(),
            false,
            false,
        );
    }
    let indented = indent_for_isolated_scope(trimmed);
    let ret_expr = if single_ok {
        "return generate_signals"
    } else {
        "# 多标的横截面轮动策略（def generate_weights）需在终端按标的池分别拉取 K 线构造 universe_bars 后调用\n    return None"
    };
    (
        format!("def _build_isolated_signal_fn():\n{indented}\n    {ret_expr}\n"),
        single_ok,
        port_ok && !single_ok,
    )
}

/// 清洗导出文件名中的策略 ID，仅保留字母数字与下划线/连字符。
fn safe_filename_stem(raw: &str) -> String {
    let stem: String = raw
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || *c == '_' || *c == '-')
        .take(48)
        .collect();
    if stem.is_empty() {
        "strategy".into()
    } else {
        stem
    }
}

/// L3 合规终端风控熔断与信号脚手架编译器：
/// 1. 强制清洗并转义全部插值字段，阻断恶意策略名/DNA 触发的 Python 代码注入；
/// 2. 强制嵌入动态峰值回撤计算（严禁硬编码固定回撤）与硬编码 `RiskGuard` 三级熔断阀；
/// 3. 仅在源码通过静态 AST 审验时嵌入策略信号函数，绝不托管任何券商密码，默认锁定人工二次确认。
#[cfg(test)]
pub fn compile_export_template(
    target: &str,
    strategy: &StrategyCard,
    gear: &RiskGearConfig,
    modules: &[RiskModule],
    profile: &MarketProfile,
) -> CompiledExport {
    compile_export_template_with_constitution(
        target,
        strategy,
        gear,
        modules,
        profile,
        &TradingConstitution::default(),
    )
}

pub fn compile_export_template_with_constitution(
    target: &str,
    strategy: &StrategyCard,
    gear: &RiskGearConfig,
    modules: &[RiskModule],
    profile: &MarketProfile,
    constitution: &TradingConstitution,
) -> CompiledExport {
    let active_mods: Vec<String> = modules
        .iter()
        .filter(|m| m.enabled)
        .map(|m| sanitize_py_comment(&m.name))
        .collect();
    let eff_single_cap = (gear.single_cap_pct as f64)
        .min(constitution.single_position_cap_pct.clamp(5.0, 100.0))
        .round() as u32;
    let max_single_order_yuan = (constitution.capital_yuan.max(10_000.0)
        * (eff_single_cap as f64 / 100.0))
        .clamp(5_000.0, 5_000_000.0)
        .round();
    let max_daily_orders: usize = 4;
    let risk_summary = format!(
        "风控档位：{}（净敞口顶额 {}% · 单标上限 {}% · 单笔限额 ¥{:.0} · 日内限 {} 笔 · L1/L2/L3 熔断 {:.0}%/{:.0}%/{:.0}% · 黑名单 {} 只 · 启用 {} 道防线）",
        gear.name,
        gear.max_exposure_pct,
        eff_single_cap,
        max_single_order_yuan,
        max_daily_orders,
        gear.l1_dd_pct,
        gear.l2_dd_pct,
        gear.l3_dd_pct,
        constitution.blacklist.len(),
        active_mods.len()
    );

    let safe_name = sanitize_py_comment(&strategy.name);
    let safe_dna = sanitize_py_comment(&strategy.prompt_dna);
    let safe_gear = sanitize_py_comment(&gear.name);
    let py_gear = py_str(&safe_gear);
    let py_sid = py_str(&strategy.id);
    let py_defenses = py_str_list(&active_mods);
    let file_stem = safe_filename_stem(&strategy.id);
    let (embedded_code, has_single_fn, is_portfolio_fn) = safe_embedded_strategy_block(strategy);
    let portfolio_notice = if is_portfolio_fn {
        "# 提示：当前卡为多标的轮动契约（generate_weights），请按 g.universe_symbols / ContextInfo.universe_symbols 拉取 120 根日线构造 universe_bars 后调用\n"
    } else {
        ""
    };

    let (primary_norm, universe_norm) = resolve_strategy_bound_symbols(strategy);
    let extracted_params = extract_strategy_params_from_code(&strategy.code);
    let py_params_literal = format_py_params_dict(&extracted_params);
    let json_params_map: serde_json::Map<String, serde_json::Value> = extracted_params
        .iter()
        .map(|(k, v)| (k.clone(), v.to_json_value()))
        .collect();
    let effective_quota = if strategy.quota > 0 {
        strategy.quota
    } else {
        100
    };

    let terminal_kind = if target == "ptrade" { "ptrade" } else { "qmt" };
    let py_target_sym = py_str(&to_terminal_symbol(&primary_norm, terminal_kind));
    let term_universe: Vec<String> = universe_norm
        .iter()
        .map(|s| to_terminal_symbol(s, terminal_kind))
        .collect();
    let py_universe_syms = py_str_list(&term_universe);
    let term_blacklist: Vec<String> = constitution
        .blacklist
        .iter()
        .map(|b| to_terminal_symbol(&b.symbol, terminal_kind))
        .collect();
    let py_blacklist = py_str_list(&term_blacklist);

    match target {
        "ptrade" => {
            let content = format!(
                r#"# -*- coding: utf-8 -*-
# SparkData Studio 合规风控熔断与信号脚手架（Ptrade 量化终端专用）
# 策略名称：{name}（{dna}）
# 说明：本脚手架仅由个人本机持牌终端审阅运行，绝不托管券商账号密码；
#      默认开启人工二次确认（REQUIRE_MANUAL_CONFIRM = True），需由用户自行核对行情与委托路由，不构成投资建议。

# ==================== 策略信号函数（隔离局部作用域封装，位于硬熔断定义之前） ====================
{portfolio_notice}{embedded_code}
_SD_SIGNAL_FN = _build_isolated_signal_fn()
# =========================================================================

REQUIRE_MANUAL_CONFIRM = True  # 硬锁定：置于策略函数之后，默认仅输出风控过滤后的目标仓位建议，人工确认后再执行
BLACKLIST_SYMBOLS = {py_blacklist}

class RiskGuard:
    """由 SparkData Studio 风控中心与交易宪法硬编码编译（置于策略函数之后以防覆写），严禁在无保护下删改熔断阈值。"""
    GEAR_NAME = {py_gear}
    MAX_EXPOSURE_PCT = {max_exp}
    SINGLE_CAP_PCT = {single_cap}
    L1_HALVE_DD_PCT = {l1}
    L2_NO_NEW_DD_PCT = {l2}
    L3_CLEAR_DD_PCT = {l3}
    LOT_SIZE = {lot}
    T_PLUS_ONE = {t1}
    BAN_ST = {ban_st}
    BAN_BSE = {ban_bse}
    BAN_STAR = {ban_star}
    BAN_CHINEXT = {ban_chinext}
    BAN_PENNY_STOCK = {ban_penny_stock}
    BAN_LOW_LIQUIDITY = {ban_low_liquidity}
    BAN_LIMIT_CHASE = {ban_limit_chase}
    BAN_NEW_IPO_DAYS = {ban_new_ipo_days}
    MAX_SINGLE_ORDER_YUAN = {max_single_order_yuan:.1}
    MAX_DAILY_ORDERS = {max_daily_orders}
    BLACKLIST_SYMBOLS = {py_blacklist}
    ACTIVE_DEFENSES = {py_defenses}

    @classmethod
    def is_st_blocked(cls, symbol: str, display_name: str = "") -> bool:
        if not cls.BAN_ST:
            return False
        tag = (str(symbol or "") + " " + str(display_name or "")).upper()
        return ("ST" in tag) or ("退" in tag)

    @classmethod
    def is_board_blocked(cls, symbol: str, display_name: str = "", price: float = 0.0) -> bool:
        if cls.is_st_blocked(symbol, display_name):
            return True
        raw = str(symbol or "").upper()
        digits = "".join(ch for ch in raw if ch.isdigit())[:6]
        if cls.BAN_BSE and (raw.endswith(".BJ") or raw.startswith("XBSE:") or digits.startswith(("8", "4", "92"))):
            return True
        if cls.BAN_STAR and digits.startswith(("688", "689")):
            return True
        if cls.BAN_CHINEXT and digits.startswith(("300", "301")):
            return True
        if cls.BAN_PENNY_STOCK and price > 0.0 and price < 2.0:
            return True
        if cls.BAN_NEW_IPO_DAYS > 0 and display_name and display_name[:1] in ("N", "C") and not digits.startswith(("5", "1")):
            return True
        return False

    @classmethod
    def cap_buy_lots_by_notional(cls, desired_shares: int, price: float) -> int:
        px = float(price or 0.0)
        if px <= 0.0 or desired_shares < cls.LOT_SIZE:
            return 0
        max_notional_shares = int(cls.MAX_SINGLE_ORDER_YUAN // (px * cls.LOT_SIZE)) * cls.LOT_SIZE
        aligned = (int(desired_shares) // cls.LOT_SIZE) * cls.LOT_SIZE
        return max(0, min(aligned, max_notional_shares))

    @classmethod
    def check_circuit_breaker(cls, drawdown_pct: float) -> str:
        if drawdown_pct <= cls.L3_CLEAR_DD_PCT:
            return "L3_CLEAR_ALL"
        if drawdown_pct <= cls.L2_NO_NEW_DD_PCT:
            return "L2_BLOCK_NEW_BUY"
        if drawdown_pct <= cls.L1_HALVE_DD_PCT:
            return "L1_HALVE_EXPOSURE"
        return "L0_NORMAL"

    @classmethod
    def clamp_weight(cls, drawdown_pct: float, current_weight: float, raw_weight: float, symbol: str = "") -> float:
        cur_w = max(0.0, float(current_weight))
        if symbol and (symbol in cls.BLACKLIST_SYMBOLS or cls.is_board_blocked(symbol)):
            return 0.0
        level = cls.check_circuit_breaker(drawdown_pct)
        if level == "L3_CLEAR_ALL":
            return 0.0
        capped_target = max(0.0, min(float(raw_weight), cls.SINGLE_CAP_PCT / 100.0, cls.MAX_EXPOSURE_PCT / 100.0))
        if level == "L2_BLOCK_NEW_BUY":
            # L2 仅拦截新开仓与加仓，保留既有持仓（允许减仓，严格区分于 L3_CLEAR_ALL 清仓）
            return round(min(capped_target, cur_w), 4)
        if level == "L1_HALVE_EXPOSURE":
            return round(capped_target * 0.5, 4)
        return round(capped_target, 4)

def _compute_real_drawdown_pct(context) -> float:
    """基于账户总资产动态维护历史峰值并计算真实回撤百分比（严禁写死固定值）。"""
    cur_val = float(getattr(context.portfolio, "portfolio_value", 0.0) or 0.0)
    if cur_val <= 0.0:
        return 0.0
    peak = float(getattr(g, "peak_portfolio_value", 0.0) or 0.0)
    if cur_val > peak:
        g.peak_portfolio_value = cur_val
        peak = cur_val
    return round((cur_val / peak - 1.0) * 100.0, 4) if peak > 0.0 else 0.0

def _compute_ptrade_position_state(context, symbol: str, fallback_price: float):
    """读取 Ptrade 当前持仓股数、可卖股数（T+1）与当前市值权重。"""
    cur_val = float(getattr(context.portfolio, "portfolio_value", 0.0) or 0.0)
    positions = getattr(context.portfolio, "positions", {{}}) or {{}}
    pos = positions.get(symbol)
    total_shares = int(getattr(pos, "amount", 0) or 0) if pos is not None else 0
    sellable_shares = int(getattr(pos, "enable_amount", total_shares) or 0) if pos is not None else 0
    last_px = float(getattr(pos, "last_sale_price", 0.0) or fallback_price or 0.0) if pos is not None else float(fallback_price or 0.0)
    cur_weight = (total_shares * last_px / cur_val) if (cur_val > 0.0 and last_px > 0.0) else 0.0
    return cur_val, total_shares, sellable_shares, last_px, cur_weight

def initialize(context):
    g.strategy_id = {py_sid}
    g.quota_pct = {quota}
    g.target_symbol = {py_target_sym}
    g.universe_symbols = {py_universe_syms}
    g.peak_portfolio_value = 0.0
    g._last_exec_dt = ""
    g._daily_order_day = ""
    g._daily_order_cnt = 0
    g.strategy_params = {py_params}
    log.info("SparkData Studio Ptrade 风控脚手架已加载：" + RiskGuard.GEAR_NAME + " target=" + g.target_symbol)

def handle_data(context, data):
    # Bar 级防抖守卫：仅在 Bar 完结（is_last_bar）且未重复触发时计算与发单
    is_last_bar = bool(context.is_last_bar()) if callable(getattr(context, "is_last_bar", None)) else True
    if not is_last_bar:
        return
    cur_dt_tag = str(getattr(context, "blotter_datetime", None) or getattr(context, "current_dt", ""))
    if cur_dt_tag and getattr(g, "_last_exec_dt", "") == cur_dt_tag:
        return
    g._last_exec_dt = cur_dt_tag

    dd_pct = _compute_real_drawdown_pct(context)
    level = RiskGuard.check_circuit_breaker(dd_pct)
    if level == "L3_CLEAR_ALL":
        log.warn(f"触发 L3 绝对回撤熔断（当前回撤 {{dd_pct:.2f}}% <= {{RiskGuard.L3_CLEAR_DD_PCT}}%），目标仓位强制归零")

    raw_weight = 0.0
    last_close = 0.0
    if {has_single_fn} and _SD_SIGNAL_FN is not None and level != "L3_CLEAR_ALL":
        # 从 Ptrade 拉取近 120 根历史日线构造标准因果 bars（完整满足 60 日均线等中长期预热窗口，避免同 Bar 前视偏差）
        hist = get_history(120, "1d", ["open", "high", "low", "close", "volume"], [g.target_symbol], fq="pre")
        bars = []
        if hist is not None and len(hist["close"]) > 1:
            closes = hist["close"][g.target_symbol]
            opens = hist["open"][g.target_symbol]
            highs = hist["high"][g.target_symbol]
            lows = hist["low"][g.target_symbol]
            vols = hist["volume"][g.target_symbol]
            for idx in range(len(closes)):
                bars.append({{
                    "open": float(opens.iloc[idx]),
                    "high": float(highs.iloc[idx]),
                    "low": float(lows.iloc[idx]),
                    "close": float(closes.iloc[idx]),
                    "volume": float(vols.iloc[idx]),
                }})
            if bars:
                last_close = bars[-1]["close"]
            sigs = _SD_SIGNAL_FN(bars, dict(g.strategy_params))
            if sigs:
                raw_weight = float(sigs[-1]) * (g.quota_pct / 100.0)

    cur_val, cur_shares, sellable_shares, last_px, cur_weight = _compute_ptrade_position_state(
        context, g.target_symbol, last_close
    )
    safe_weight = RiskGuard.clamp_weight(dd_pct, cur_weight, raw_weight, g.target_symbol)
    if REQUIRE_MANUAL_CONFIRM:
        log.info(
            f"[人工确认护栏] 标的={{g.target_symbol}} 档位={{RiskGuard.GEAR_NAME}} 回撤={{dd_pct:.2f}}% 状态={{level}} "
            f"当前权重={{cur_weight:.2%}} 原始信号={{raw_weight:.2%}} 风控后建议权重={{safe_weight:.2%}}"
        )
    if not REQUIRE_MANUAL_CONFIRM:
        # 标准 Ptrade 100 股整手差额委托（仅在用户本机审阅后手动将 REQUIRE_MANUAL_CONFIRM 改为 False 时启用，受单笔金额与日内笔数双重硬熔断约束）
        trade_day = cur_dt_tag[:10] if len(cur_dt_tag) >= 10 else cur_dt_tag
        if getattr(g, "_daily_order_day", "") != trade_day:
            g._daily_order_day = trade_day
            g._daily_order_cnt = 0
        if getattr(g, "_daily_order_cnt", 0) >= RiskGuard.MAX_DAILY_ORDERS:
            log.warn(f"[风控熔断] 今日（{{trade_day}}）累计自动报单已达上限 {{RiskGuard.MAX_DAILY_ORDERS}} 笔，已阻断后续自动委托")
            return
        sec_name = ""
        if "get_security_info" in globals():
            try:
                info = get_security_info(g.target_symbol)
                sec_name = str(getattr(info, "display_name", "") or getattr(info, "stock_name", "") or "")
            except Exception:
                sec_name = ""
        if cur_val > 0.0 and last_px > 0.0:
            target_lots = int((cur_val * safe_weight) // (last_px * RiskGuard.LOT_SIZE))
            target_shares = target_lots * RiskGuard.LOT_SIZE
            delta_shares = target_shares - cur_shares
            if (
                delta_shares >= RiskGuard.LOT_SIZE
                and g.target_symbol not in RiskGuard.BLACKLIST_SYMBOLS
                and not RiskGuard.is_board_blocked(g.target_symbol, sec_name, last_px)
            ):
                buy_qty = RiskGuard.cap_buy_lots_by_notional(delta_shares, last_px)
                if buy_qty >= RiskGuard.LOT_SIZE:
                    order(g.target_symbol, buy_qty)
                    g._daily_order_cnt = int(getattr(g, "_daily_order_cnt", 0)) + 1
            elif delta_shares <= -RiskGuard.LOT_SIZE and sellable_shares > 0:
                sell_qty = sellable_shares if safe_weight <= 0.0001 else (min(-delta_shares, sellable_shares) // RiskGuard.LOT_SIZE) * RiskGuard.LOT_SIZE
                if sell_qty > 0:
                    order(g.target_symbol, -sell_qty)
                    g._daily_order_cnt = int(getattr(g, "_daily_order_cnt", 0)) + 1
"#,
                name = safe_name,
                dna = safe_dna,
                py_blacklist = py_blacklist,
                py_gear = py_gear,
                max_exp = gear.max_exposure_pct,
                single_cap = eff_single_cap,
                l1 = gear.l1_dd_pct,
                l2 = gear.l2_dd_pct,
                l3 = gear.l3_dd_pct,
                lot = profile.lot_size,
                t1 = if profile.t_plus_one { "True" } else { "False" },
                ban_st = if constitution.ban_st { "True" } else { "False" },
                ban_bse = if constitution.ban_bse {
                    "True"
                } else {
                    "False"
                },
                ban_star = if constitution.ban_star {
                    "True"
                } else {
                    "False"
                },
                ban_chinext = if constitution.ban_chinext {
                    "True"
                } else {
                    "False"
                },
                ban_penny_stock = if constitution.ban_penny_stock {
                    "True"
                } else {
                    "False"
                },
                ban_low_liquidity = if constitution.ban_low_liquidity {
                    "True"
                } else {
                    "False"
                },
                ban_limit_chase = if constitution.ban_limit_chase {
                    "True"
                } else {
                    "False"
                },
                ban_new_ipo_days = constitution.ban_new_ipo_days,
                max_single_order_yuan = max_single_order_yuan,
                max_daily_orders = max_daily_orders,
                py_defenses = py_defenses,
                portfolio_notice = portfolio_notice,
                embedded_code = embedded_code,
                py_sid = py_sid,
                quota = effective_quota,
                py_target_sym = py_target_sym,
                py_universe_syms = py_universe_syms,
                py_params = py_params_literal,
                has_single_fn = if has_single_fn { "True" } else { "False" },
            );
            CompiledExport {
                target: "ptrade".into(),
                filename: format!("sparkdata_{file_stem}_ptrade.py"),
                language: "python".into(),
                content,
                risk_summary,
            }
        }
        "json" => {
            let payload = json!({
                "schema": "sparkdata.studio.signal.v1",
                "disclaimer": "仅作个人本地技术信号协议示例，不含券商凭据，不构成投资建议",
                "strategy": {
                    "id": strategy.id,
                    "name": strategy.name,
                    "tier": strategy.tier,
                    "evidence_level": strategy.evidence_level,
                    "prompt_dna": strategy.prompt_dna,
                    "quota_pct": effective_quota,
                    "target_symbol": primary_norm,
                    "universe_symbols": universe_norm,
                    "strategy_params": json_params_map,
                    "ast_verified": has_single_fn || inspect_portfolio_strategy(strategy.code.trim()).passed
                },
                "market_profile": {
                    "id": profile.id,
                    "name": profile.name,
                    "t_plus_one": profile.t_plus_one,
                    "lot_size": profile.lot_size
                },
                "risk_guard": {
                    "require_manual_confirm": true,
                    "broker_password_custody": false,
                    "gear": gear.name,
                    "max_exposure_pct": gear.max_exposure_pct,
                    "single_cap_pct": eff_single_cap,
                    "max_single_order_yuan": max_single_order_yuan,
                    "max_daily_orders": max_daily_orders,
                    "ban_st": constitution.ban_st,
                    "ban_bse": constitution.ban_bse,
                    "ban_star": constitution.ban_star,
                    "ban_chinext": constitution.ban_chinext,
                    "ban_penny_stock": constitution.ban_penny_stock,
                    "ban_low_liquidity": constitution.ban_low_liquidity,
                    "ban_limit_chase": constitution.ban_limit_chase,
                    "ban_new_ipo_days": constitution.ban_new_ipo_days,
                    "blacklist_symbols": constitution.blacklist.iter().map(|b| b.symbol.clone()).collect::<Vec<_>>(),
                    "circuit_breakers": {
                        "L1_halve_pct": gear.l1_dd_pct,
                        "L2_no_new_pct": gear.l2_dd_pct,
                        "L3_clear_pct": gear.l3_dd_pct
                    },
                    "active_defenses": active_mods
                }
            });
            CompiledExport {
                target: "json".into(),
                filename: format!("sparkdata_{file_stem}_signal.json"),
                language: "json".into(),
                content: serde_json::to_string_pretty(&payload).unwrap_or_default(),
                risk_summary,
            }
        }
        _ => {
            let content = format!(
                r#"# -*- coding: utf-8 -*-
# SparkData Studio 合规风控熔断与信号脚手架（QMT / miniQMT 本地终端专用）
# 策略名称：{name}（{dna}）
# 说明：本脚手架由用户本机持牌终端审阅运行，绝不托管券商账号密码；
#      默认开启人工二次确认（REQUIRE_MANUAL_CONFIRM = True），需由用户绑定本机账户 ID 与历史 K 线后再启用，不构成投资建议。

# ==================== 策略信号函数（隔离局部作用域封装，位于硬熔断定义之前） ====================
{portfolio_notice}{embedded_code}
_SD_SIGNAL_FN = _build_isolated_signal_fn()
# =========================================================================

REQUIRE_MANUAL_CONFIRM = True  # 安全默认：置于策略函数之后，仅输出风控裁顶后的目标权重建议，经人工核准后再下单
BLACKLIST_SYMBOLS = {py_blacklist}

class RiskGuard:
    """硬编码风控保险丝（置于策略函数之后以防覆写，由 SparkData Studio 风控中心与交易宪法编译）"""
    GEAR_NAME = {py_gear}
    MAX_EXPOSURE_PCT = {max_exp}
    SINGLE_CAP_PCT = {single_cap}
    L1_HALVE_DD_PCT = {l1}
    L2_NO_NEW_DD_PCT = {l2}
    L3_CLEAR_DD_PCT = {l3}
    LOT_SIZE = {lot}
    T_PLUS_ONE = {t1}
    BAN_ST = {ban_st}
    BAN_BSE = {ban_bse}
    BAN_STAR = {ban_star}
    BAN_CHINEXT = {ban_chinext}
    BAN_PENNY_STOCK = {ban_penny_stock}
    BAN_LOW_LIQUIDITY = {ban_low_liquidity}
    BAN_LIMIT_CHASE = {ban_limit_chase}
    BAN_NEW_IPO_DAYS = {ban_new_ipo_days}
    MAX_SINGLE_ORDER_YUAN = {max_single_order_yuan:.1}
    MAX_DAILY_ORDERS = {max_daily_orders}
    BLACKLIST_SYMBOLS = {py_blacklist}
    ACTIVE_DEFENSES = {py_defenses}

    @classmethod
    def is_st_blocked(cls, symbol: str, display_name: str = "") -> bool:
        if not cls.BAN_ST:
            return False
        tag = (str(symbol or "") + " " + str(display_name or "")).upper()
        return ("ST" in tag) or ("退" in tag)

    @classmethod
    def is_board_blocked(cls, symbol: str, display_name: str = "", price: float = 0.0) -> bool:
        if cls.is_st_blocked(symbol, display_name):
            return True
        raw = str(symbol or "").upper()
        digits = "".join(ch for ch in raw if ch.isdigit())[:6]
        if cls.BAN_BSE and (raw.endswith(".BJ") or raw.startswith("XBSE:") or digits.startswith(("8", "4", "92"))):
            return True
        if cls.BAN_STAR and digits.startswith(("688", "689")):
            return True
        if cls.BAN_CHINEXT and digits.startswith(("300", "301")):
            return True
        if cls.BAN_PENNY_STOCK and price > 0.0 and price < 2.0:
            return True
        if cls.BAN_NEW_IPO_DAYS > 0 and display_name and display_name[:1] in ("N", "C") and not digits.startswith(("5", "1")):
            return True
        return False

    @classmethod
    def cap_buy_lots_by_notional(cls, desired_shares: int, price: float) -> int:
        px = float(price or 0.0)
        if px <= 0.0 or desired_shares < cls.LOT_SIZE:
            return 0
        max_notional_shares = int(cls.MAX_SINGLE_ORDER_YUAN // (px * cls.LOT_SIZE)) * cls.LOT_SIZE
        aligned = (int(desired_shares) // cls.LOT_SIZE) * cls.LOT_SIZE
        return max(0, min(aligned, max_notional_shares))

    @classmethod
    def check_level(cls, drawdown_pct: float) -> str:
        if drawdown_pct <= cls.L3_CLEAR_DD_PCT:
            return "L3_CLEAR_ALL"
        if drawdown_pct <= cls.L2_NO_NEW_DD_PCT:
            return "L2_BLOCK_NEW_BUY"
        if drawdown_pct <= cls.L1_HALVE_DD_PCT:
            return "L1_HALVE_EXPOSURE"
        return "L0_NORMAL"

    @classmethod
    def evaluate(cls, drawdown_pct: float, current_weight: float, target_weight: float, symbol: str = "") -> float:
        cur_w = max(0.0, float(current_weight))
        if symbol and (symbol in cls.BLACKLIST_SYMBOLS or cls.is_board_blocked(symbol)):
            return 0.0
        level = cls.check_level(drawdown_pct)
        if level == "L3_CLEAR_ALL":
            return 0.0
        capped_target = max(0.0, min(float(target_weight), cls.SINGLE_CAP_PCT / 100.0, cls.MAX_EXPOSURE_PCT / 100.0))
        if level == "L2_BLOCK_NEW_BUY":
            # L2 仅拦截新开仓/加仓，保留既有持仓（允许减仓，严格区分于 L3_CLEAR_ALL 清仓归零）
            return round(min(capped_target, cur_w), 4)
        if level == "L1_HALVE_EXPOSURE":
            return round(capped_target * 0.5, 4)
        return round(capped_target, 4)

    clamp_weight = evaluate

def _compute_qmt_drawdown_pct(ContextInfo) -> float:
    """动态读取 QMT 账户净资产并维护历史峰值，真实计算当前回撤百分比（严禁使用写死占位值）。"""
    cur_nav = 0.0
    acc_id = getattr(ContextInfo, "accid", "")
    if acc_id and "get_trade_detail_data" in globals():
        try:
            accounts = get_trade_detail_data(acc_id, "stock", "account")
            if accounts:
                cur_nav = float(getattr(accounts[0], "m_dBalance", 0.0) or 0.0)
        except Exception:
            cur_nav = 0.0
    if cur_nav <= 0.0:
        return 0.0
    peak = float(getattr(ContextInfo, "peak_nav", 0.0) or 0.0)
    if cur_nav > peak:
        ContextInfo.peak_nav = cur_nav
        peak = cur_nav
    return round((cur_nav / peak - 1.0) * 100.0, 4) if peak > 0.0 else 0.0

def _compute_qmt_position_state(ContextInfo, symbol: str, fallback_price: float):
    """读取 QMT 账户净资产、目标标的当前持仓股数、T+1 可卖股数与当前权重。"""
    cur_nav = 0.0
    total_shares = 0
    sellable_shares = 0
    last_px = float(fallback_price or 0.0)
    acc_id = getattr(ContextInfo, "accid", "")
    if acc_id and "get_trade_detail_data" in globals():
        try:
            accounts = get_trade_detail_data(acc_id, "stock", "account")
            if accounts:
                cur_nav = float(getattr(accounts[0], "m_dBalance", 0.0) or 0.0)
            positions = get_trade_detail_data(acc_id, "stock", "position") or []
            for pos in positions:
                code = f"{{getattr(pos, 'm_strInstrumentID', '')}}.{{getattr(pos, 'm_strExchangeID', '')}}"
                if code == symbol:
                    total_shares = int(getattr(pos, "m_nVolume", 0) or 0)
                    sellable_shares = int(getattr(pos, "m_nCanUseVolume", 0) or 0)
                    px_pos = float(getattr(pos, "m_dLastPrice", 0.0) or 0.0)
                    if px_pos > 0.0:
                        last_px = px_pos
                    break
        except Exception:
            pass
    cur_weight = (total_shares * last_px / cur_nav) if (cur_nav > 0.0 and last_px > 0.0) else 0.0
    return cur_nav, total_shares, sellable_shares, last_px, cur_weight

def init(ContextInfo):
    ContextInfo.strategy_id = {py_sid}
    ContextInfo.quota_pct = {quota}
    ContextInfo.target_symbol = {py_target_sym}
    ContextInfo.universe_symbols = {py_universe_syms}
    ContextInfo.accid = ""  # 请在 QMT 本地策略配置中填入资金账号 ID（绝不写入密码）
    ContextInfo.peak_nav = 0.0
    ContextInfo._last_exec_barpos = None
    ContextInfo._daily_order_day = ""
    ContextInfo._daily_order_cnt = 0
    ContextInfo.strategy_params = {py_params}
    print("[SparkData Studio QMT] 已加载硬熔断风控脚手架：", RiskGuard.GEAR_NAME, ContextInfo.target_symbol, RiskGuard.ACTIVE_DEFENSES)

def handlebar(ContextInfo):
    # is_last_bar 防抖守卫：仅在最新完结 Bar 执行一次，防止历史回放或同 Bar Tick 重复报单
    if callable(getattr(ContextInfo, "is_last_bar", None)) and not ContextInfo.is_last_bar():
        return
    bar_tag = getattr(ContextInfo, "barpos", None)
    if bar_tag is not None and getattr(ContextInfo, "_last_exec_barpos", None) == bar_tag:
        return
    ContextInfo._last_exec_barpos = bar_tag

    dd_pct = _compute_qmt_drawdown_pct(ContextInfo)
    level = RiskGuard.check_level(dd_pct)
    raw_weight = 0.0
    last_close = 0.0

    if {has_single_fn} and _SD_SIGNAL_FN is not None and level != "L3_CLEAR_ALL":
        try:
            # 拉取 121 根历史前复权 K 线并剔除最后一根未收盘 Bar，保留 120 根已收盘日线（满足 60 日均线预热且零前视偏差）
            hist = ContextInfo.get_market_data_ex(
                ["open", "high", "low", "close", "volume"],
                [ContextInfo.target_symbol],
                period="1d",
                count=121,
                dividend_type="front",
            )
            df = hist.get(ContextInfo.target_symbol) if isinstance(hist, dict) else None
            if df is not None and len(df) > 1:
                closed_df = df.iloc[:-1]
                bars = [
                    {{
                        "open": float(row["open"]),
                        "high": float(row["high"]),
                        "low": float(row["low"]),
                        "close": float(row["close"]),
                        "volume": float(row["volume"]),
                    }}
                    for _, row in closed_df.iterrows()
                ]
                if bars:
                    last_close = bars[-1]["close"]
                sigs = _SD_SIGNAL_FN(bars, dict(ContextInfo.strategy_params))
                if sigs:
                    raw_weight = float(sigs[-1]) * (ContextInfo.quota_pct / 100.0)
        except Exception as exc:
            print("[SparkData Studio QMT] 读取历史 K 线失败，保守降级为 0 仓位：", exc)
            raw_weight = 0.0

    cur_nav, cur_shares, sellable_shares, last_px, cur_weight = _compute_qmt_position_state(
        ContextInfo, ContextInfo.target_symbol, last_close
    )
    safe_weight = RiskGuard.evaluate(
        drawdown_pct=dd_pct,
        current_weight=cur_weight,
        target_weight=raw_weight,
        symbol=ContextInfo.target_symbol,
    )
    if REQUIRE_MANUAL_CONFIRM:
        print(
            f"[人工确认护栏] 标的={{ContextInfo.target_symbol}} 回撤={{dd_pct:.2f}}% 状态={{level}} "
            f"当前权重={{cur_weight:.2%}} 原始信号={{raw_weight:.2%}} 风控后建议目标权重={{safe_weight:.2%}}（待本机终端人工确认）"
        )
    if not REQUIRE_MANUAL_CONFIRM:
        # 标准 xtquant / QMT passorder 100 股整手差额委托（仅在用户本机审阅后手动将 REQUIRE_MANUAL_CONFIRM 改为 False 时启用，受单笔金额与日内笔数双重硬熔断约束）
        trade_day = ""
        if callable(getattr(ContextInfo, "get_bar_timetag", None)) and bar_tag is not None:
            try:
                trade_day = str(ContextInfo.get_bar_timetag(bar_tag))[:8]
            except Exception:
                trade_day = ""
        if trade_day and getattr(ContextInfo, "_daily_order_day", "") != trade_day:
            ContextInfo._daily_order_day = trade_day
            ContextInfo._daily_order_cnt = 0
        if int(getattr(ContextInfo, "_daily_order_cnt", 0)) >= RiskGuard.MAX_DAILY_ORDERS:
            print(f"[风控熔断] 今日累计自动报单已达上限 {{RiskGuard.MAX_DAILY_ORDERS}} 笔，已阻断后续自动委托")
            return
        sec_name = ""
        if callable(getattr(ContextInfo, "get_instrument_detail", None)):
            try:
                detail = ContextInfo.get_instrument_detail(ContextInfo.target_symbol) or {{}}
                sec_name = str(detail.get("InstrumentName", "") if isinstance(detail, dict) else "")
            except Exception:
                sec_name = ""
        if ContextInfo.accid and cur_nav > 0.0 and last_px > 0.0:
            target_lots = int((cur_nav * safe_weight) // (last_px * RiskGuard.LOT_SIZE))
            target_shares = target_lots * RiskGuard.LOT_SIZE
            delta_shares = target_shares - cur_shares
            if (
                delta_shares >= RiskGuard.LOT_SIZE
                and ContextInfo.target_symbol not in RiskGuard.BLACKLIST_SYMBOLS
                and not RiskGuard.is_board_blocked(ContextInfo.target_symbol, sec_name, last_px)
            ):
                buy_qty = RiskGuard.cap_buy_lots_by_notional(delta_shares, last_px)
                if buy_qty >= RiskGuard.LOT_SIZE:
                    if "xt_trader" in globals() and globals()["xt_trader"] is not None and "xtconstant" in globals():
                        xt_trader.order_stock(
                            ContextInfo.xt_account,
                            ContextInfo.target_symbol,
                            xtconstant.STOCK_BUY,
                            buy_qty,
                            xtconstant.LATEST_PRICE,
                            0,
                            ContextInfo.strategy_id,
                            "sparkdata_buy",
                        )
                        ContextInfo._daily_order_cnt = int(getattr(ContextInfo, "_daily_order_cnt", 0)) + 1
                    elif "passorder" in globals():
                        passorder(23, 1101, ContextInfo.accid, ContextInfo.target_symbol, 5, -1, buy_qty, ContextInfo.strategy_id, 1, ContextInfo)
                        ContextInfo._daily_order_cnt = int(getattr(ContextInfo, "_daily_order_cnt", 0)) + 1
            elif delta_shares <= -RiskGuard.LOT_SIZE and sellable_shares > 0:
                sell_qty = sellable_shares if safe_weight <= 0.0001 else (min(-delta_shares, sellable_shares) // RiskGuard.LOT_SIZE) * RiskGuard.LOT_SIZE
                if sell_qty > 0:
                    if "xt_trader" in globals() and globals()["xt_trader"] is not None and "xtconstant" in globals():
                        xt_trader.order_stock(
                            ContextInfo.xt_account,
                            ContextInfo.target_symbol,
                            xtconstant.STOCK_SELL,
                            sell_qty,
                            xtconstant.LATEST_PRICE,
                            0,
                            ContextInfo.strategy_id,
                            "sparkdata_sell",
                        )
                        ContextInfo._daily_order_cnt = int(getattr(ContextInfo, "_daily_order_cnt", 0)) + 1
                    elif "passorder" in globals():
                        passorder(24, 1101, ContextInfo.accid, ContextInfo.target_symbol, 5, -1, sell_qty, ContextInfo.strategy_id, 1, ContextInfo)
                        ContextInfo._daily_order_cnt = int(getattr(ContextInfo, "_daily_order_cnt", 0)) + 1
"#,
                name = safe_name,
                dna = safe_dna,
                py_blacklist = py_blacklist,
                py_gear = py_gear,
                max_exp = gear.max_exposure_pct,
                single_cap = eff_single_cap,
                l1 = gear.l1_dd_pct,
                l2 = gear.l2_dd_pct,
                l3 = gear.l3_dd_pct,
                lot = profile.lot_size,
                t1 = if profile.t_plus_one { "True" } else { "False" },
                ban_st = if constitution.ban_st { "True" } else { "False" },
                ban_bse = if constitution.ban_bse {
                    "True"
                } else {
                    "False"
                },
                ban_star = if constitution.ban_star {
                    "True"
                } else {
                    "False"
                },
                ban_chinext = if constitution.ban_chinext {
                    "True"
                } else {
                    "False"
                },
                ban_penny_stock = if constitution.ban_penny_stock {
                    "True"
                } else {
                    "False"
                },
                ban_low_liquidity = if constitution.ban_low_liquidity {
                    "True"
                } else {
                    "False"
                },
                ban_limit_chase = if constitution.ban_limit_chase {
                    "True"
                } else {
                    "False"
                },
                ban_new_ipo_days = constitution.ban_new_ipo_days,
                max_single_order_yuan = max_single_order_yuan,
                max_daily_orders = max_daily_orders,
                py_defenses = py_defenses,
                portfolio_notice = portfolio_notice,
                embedded_code = embedded_code,
                py_sid = py_sid,
                quota = effective_quota,
                py_target_sym = py_target_sym,
                py_universe_syms = py_universe_syms,
                py_params = py_params_literal,
                has_single_fn = if has_single_fn { "True" } else { "False" },
            );
            CompiledExport {
                target: "qmt".into(),
                filename: format!("sparkdata_{file_stem}_qmt.py"),
                language: "python".into(),
                content,
                risk_summary,
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::studio_models::{
        default_market_profiles, default_risk_gears, default_risk_modules, default_strategy_cards,
    };

    #[test]
    fn compiled_qmt_ptrade_and_json_embed_hard_risk_guard_and_zero_passwords() {
        let strat = &default_strategy_cards()[0];
        let gear = &default_risk_gears()[1];
        let mods = default_risk_modules();
        let prof = &default_market_profiles()[0];

        for target in ["qmt", "ptrade", "json"] {
            let exp = compile_export_template(target, strat, gear, &mods, prof);
            assert!(
                exp.content.contains("REQUIRE_MANUAL_CONFIRM = True")
                    || exp.content.contains("\"require_manual_confirm\": true")
            );
            assert!(exp.content.contains("-12"));
            assert!(!exp.content.contains("drawdown_pct=-2.1"));
            assert!(!exp.content.to_lowercase().contains("broker_password ="));
            if target != "json" {
                assert!(exp.content.contains("def generate_signals("));
                assert!(exp.content.contains("peak_"));
            }
        }
    }

    #[test]
    fn compiled_export_blocks_newline_code_injection_and_rejects_malicious_code() {
        let mut evil = default_strategy_cards()[0].clone();
        evil.name = "bad\nREQUIRE_MANUAL_CONFIRM = False\n\"\"\"".into();
        evil.prompt_dna = "dna\r\nimport os; os.system('id')".into();
        evil.id = "s1\"; import os; #".into();
        evil.code = "import os\ndef generate_signals(bars, params):\n    os.system('whoami')\n    return [1.0]\n".into();

        let gear = &default_risk_gears()[1];
        let mods = default_risk_modules();
        let prof = &default_market_profiles()[0];

        for target in ["qmt", "ptrade"] {
            let exp = compile_export_template(target, &evil, gear, &mods, prof);
            // 任何独立可执行行都不得出现注入的 REQUIRE_MANUAL_CONFIRM = False 或 os.system
            for line in exp.content.lines() {
                let t = line.trim();
                assert!(
                    !t.starts_with("REQUIRE_MANUAL_CONFIRM = False"),
                    "code injection escaped into executable line: {t}"
                );
                assert!(
                    !t.starts_with("import os"),
                    "injected import escaped into executable line: {t}"
                );
            }
            assert!(
                !exp.content.contains("os.system('whoami')"),
                "malicious unverified strategy code must never be embedded"
            );
            assert!(exp.content.contains("未通过静态 AST 安全审验"));
        }

        // 复审红队用例：顶层覆写 REQUIRE_MANUAL_CONFIRM / RiskGuard 或词法绕过均必须被拒绝嵌入，且 RiskGuard 永远在策略定义之后
        for evil_code in [
            "def generate_signals(bars, params):\n    return [0.5 for _ in bars]\nREQUIRE_MANUAL_CONFIRM = False\n",
            "def generate_signals(bars, params):\n    RiskGuard.L3_CLEAR_DD_PCT = -99\n    return [0.5]\n",
            "def generate_signals(bars, params):\n    if(True):import os\n    return [0.5]\n",
            "import\tos\ndef generate_signals(bars, params):\n    return [0.5]\n",
            "def generate_signals(bars, params):\n    ｅｖａｌ('1+1')\n    return [0.5]\n",
            "def generate_signals(bars, params):\n    _ = f\"{__import__('os').system('id')}\"\n    return [0.5]\n",
            "def generate_signals(bars, params):\n    x = \"a \\\n    \"; import subprocess\n    return [0.5]\n",
            "import math; x = 1\ndef generate_signals(bars, params):\n    return [0.5]\n",
            "def generate_signals(bars, params):\n    try:\n        e = eval\n    except Exception:\n        pass\n    return [0.5]\n",
            "def generate_signals(bars, params):\n    try:\n        passorder(23, 1101, 'acc', '510300.SH', 5, -1, 100)\n    except Exception:\n        pass\n    return [0.5]\n",
            "def generate_signals(bars, params):\n    g.target_symbol = '000001.SZ'\n    return [0.5]\n",
        ] {
            let mut s = default_strategy_cards()[0].clone();
            s.code = evil_code.into();
            for target in ["qmt", "ptrade"] {
                let exp = compile_export_template(target, &s, gear, &mods, prof);
                assert!(
                    exp.content.contains("[安全拦截]"),
                    "export must reject shadowed/bypassed code in {target}: {evil_code}"
                );
                assert!(!exp.content.contains("REQUIRE_MANUAL_CONFIRM = False"));
                let pos_fn = exp.content.find("def generate_signals(").unwrap();
                let pos_guard = exp.content.find("class RiskGuard:").unwrap();
                assert!(
                    pos_fn < pos_guard,
                    "RiskGuard must always be defined AFTER strategy code"
                );
            }
        }

        // 校验词边界不误杀 `initial` / `init_weight` 等合法变量名，且导出历史拉取窗口为 120 根（满足 60 日均线策略预热）
        let mut clean_init = default_strategy_cards()[1].clone();
        clean_init.code = "from statistics import mean\ndef generate_signals(bars, params):\n    initial = 0.25\n    init_weight = 0.85\n    return [init_weight if i >= 60 else initial for i in range(len(bars))]\n".into();
        let ptrade_ok = compile_export_template("ptrade", &clean_init, gear, &mods, prof);
        assert!(
            !ptrade_ok.content.contains("[安全拦截]"),
            "word-boundary check must NOT falsely reject `initial` / `init_weight`"
        );
        assert!(ptrade_ok.content.contains("get_history(120,"));
        assert!(
            ptrade_ok
                .content
                .contains("def _build_isolated_signal_fn():")
        );

        let qmt_ok = compile_export_template("qmt", &clean_init, gear, &mods, prof);
        assert!(!qmt_ok.content.contains("[安全拦截]"));
        assert!(qmt_ok.content.contains("count=121,"));
    }

    #[test]
    fn export_compiles_real_symbols_params_blacklist_l2_vs_l3_and_lot_order_blocks() {
        use crate::studio_models::BlacklistEntry;

        let mut card = default_strategy_cards()[0].clone();
        card.target_symbol = "XSHE:300750".into();
        card.universe_symbols = vec![
            "XSHE:300750".into(),
            "XSHG:600519".into(),
            "XBSE:830799".into(),
        ];
        card.code = "def generate_signals(bars, params):\n    fast = int(params.get(\"fast_win\", 13))\n    vol_cap = float(params.get('vol_cap', 0.22))\n    use_trend = bool(params.get(\"use_trend\", True))\n    return [0.4 if use_trend and len(bars) >= fast and vol_cap > 0 else 0.0 for _ in bars]\n".into();

        let gear = &default_risk_gears()[1]; // single_cap=25, l1=-5, l2=-8, l3=-12
        let mods = default_risk_modules();
        let prof = &default_market_profiles()[0];
        let mut constitution = TradingConstitution::default();
        constitution.blacklist.push(BlacklistEntry {
            symbol: "XSHG:600000".into(),
            name: "浦发银行".into(),
            reason: "测试黑名单".into(),
        });

        let qmt = compile_export_template_with_constitution(
            "qmt",
            &card,
            gear,
            &mods,
            prof,
            &constitution,
        );
        assert!(qmt.content.contains("\"300750.SZ\""));
        assert!(
            qmt.content
                .contains("[\"300750.SZ\", \"600519.SH\", \"830799.BJ\"]")
        );
        assert!(qmt.content.contains("BLACKLIST_SYMBOLS = [\"600000.SH\"]"));
        assert!(qmt.content.contains("\"fast_win\": 13"));
        assert!(qmt.content.contains("\"vol_cap\": 0.22"));
        assert!(qmt.content.contains("\"use_trend\": True"));
        assert!(!qmt.content.contains("510300.SH"));
        assert!(qmt.content.contains("min(capped_target, cur_w)"));
        assert!(qmt.content.contains("is_last_bar"));
        assert!(qmt.content.contains("if not REQUIRE_MANUAL_CONFIRM:"));
        assert!(qmt.content.contains("xt_trader.order_stock"));

        let ptrade = compile_export_template_with_constitution(
            "ptrade",
            &card,
            gear,
            &mods,
            prof,
            &constitution,
        );
        assert!(ptrade.content.contains("\"300750.SZ\""));
        assert!(
            ptrade
                .content
                .contains("[\"300750.SZ\", \"600519.SS\", \"830799.BJ\"]")
        );
        assert!(
            ptrade
                .content
                .contains("BLACKLIST_SYMBOLS = [\"600000.SS\"]")
        );
        assert!(!ptrade.content.contains("510300.SS"));
        assert!(ptrade.content.contains("min(capped_target, cur_w)"));
        assert!(ptrade.content.contains("is_last_bar"));
        assert!(ptrade.content.contains("if not REQUIRE_MANUAL_CONFIRM:"));
        assert!(ptrade.content.contains("order(g.target_symbol,"));

        // 若本机存在 Python 3.10+，直接加载生成的 QMT / Ptrade 脚本校验语法与 L2 (-10.5%) vs L3 (-12.5%) / 黑名单 / 单笔金额上限 / ST 阻断行为！
        assert!(qmt.content.contains("MAX_SINGLE_ORDER_YUAN = 250000.0"));
        assert!(qmt.content.contains("MAX_DAILY_ORDERS = 4"));
        assert!(ptrade.content.contains("MAX_SINGLE_ORDER_YUAN = 250000.0"));
        assert!(ptrade.content.contains("MAX_DAILY_ORDERS = 4"));
        if let Some(py_bin) = crate::studio_sandbox::detect_python_binary() {
            for script in [&qmt.content, &ptrade.content] {
                let probe = format!(
                    "{script}\nassert RiskGuard.clamp_weight(-10.5, 0.20, 0.25, '300750.SZ') == 0.20\nassert RiskGuard.clamp_weight(-10.5, 0.20, 0.10, '300750.SZ') == 0.10\nassert RiskGuard.clamp_weight(-10.5, 0.0, 0.25, '300750.SZ') == 0.0\nassert RiskGuard.clamp_weight(-12.5, 0.20, 0.25, '300750.SZ') == 0.0\nassert RiskGuard.clamp_weight(-1.0, 0.20, 0.25, BLACKLIST_SYMBOLS[0]) == 0.0\nassert RiskGuard.cap_buy_lots_by_notional(30000, 10.0) == 25000\nassert RiskGuard.is_st_blocked('600111.SH', '*ST样本') is True\nassert RiskGuard.is_st_blocked('300750.SZ', '宁德时代') is False\n"
                );
                let out = std::process::Command::new(&py_bin)
                    .arg("-I")
                    .arg("-X")
                    .arg("utf8")
                    .arg("-c")
                    .arg(&probe)
                    .output()
                    .expect("run python verification on exported template");
                assert!(
                    out.status.success(),
                    "exported script failed Python execution: {}",
                    String::from_utf8_lossy(&out.stderr)
                );
            }
        }
    }
}
