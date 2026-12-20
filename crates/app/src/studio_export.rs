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
    #[serde(default)]
    pub warnings: Vec<String>,
    #[serde(default)]
    pub required_extra_fields: Vec<String>,
    #[serde(default)]
    pub supports_multi_asset: bool,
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
    "_load_guard_state",
    "_save_guard_state",
    "_align_universe_bars_py",
    "_SD_STATE_PATH",
    "_SD_PORTFOLIO_FNS",
    "_build_signal_fn",
    "_sd_json",
    "_sd_tempfile",
    "_SdPath",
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

/// 解析策略卡真实绑定的主交易标的与组合标的池（无绑定时回退公开预览首只 `XSHG:600519`）。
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

/// 静态扫描策略源码依赖的非 OHLCV 扩展字段，用于在 QMT/Ptrade 导出头部输出醒目数据接入提示。
pub fn detect_extra_factor_fields(code: &str) -> Vec<String> {
    let lower = code.to_lowercase();
    let mut out = Vec::new();
    for (needle, field) in [
        ("pe_ttm", "pe_ttm"),
        ("\"pb\"", "pb"),
        ("'pb'", "pb"),
        ("pb_mrq", "pb"),
        ("roe_pit", "roe_pit"),
        ("rev_yoy_pit", "rev_yoy_pit"),
        ("consensus_eps_rev", "consensus_eps_rev"),
    ] {
        if lower.contains(needle) && !out.iter().any(|x| x == field) {
            out.push(field.to_owned());
        }
    }
    out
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
/// 2. 按词边界禁止全部宿主保留标识符、前缀 `_build_signal_fn_` / `_SD_`、内建别名与券商下单名；
/// 3. 模块顶层（缩进为 0）仅允许注释、docstring、`import`、`from` 与 `def` 定义，且禁止顶层分号 `;`。
fn is_safe_export_top_level(code: &str) -> bool {
    let (cleaned_lines, lexical_violations) = preprocess_python_lines(code);
    if !lexical_violations.is_empty() {
        return false;
    }
    for (_, line) in &cleaned_lines {
        for ident in extract_python_identifiers(line) {
            if EXPORT_RESERVED_IDENTIFIERS.contains(&ident)
                || ident.starts_with("_build_signal_fn_")
                || ident.starts_with("_SD_")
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

/// 将策略源码缩进封装至隔离局部工厂函数内，避免污染宿主全局命名空间或接触风控常量。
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

/// 将仅限通过静态 AST 审验且满足顶层防覆写约束的策略源码安全嵌入指定工厂函数；未通过安审的代码绝不直接写入导出脚本。
fn safe_embedded_strategy_block_named(
    strategy: &StrategyCard,
    fn_name: &str,
) -> (String, bool, bool) {
    let trimmed = strategy.code.trim();
    if trimmed.is_empty() {
        return (
            format!(
                "def {fn_name}():\n    # 策略源码为空：请自行实现 generate_signals(bars, params) 后再接入信号调度\n    def generate_signals(bars, params):\n        return [0.0 for _ in bars]\n    return generate_signals\n"
            ),
            false,
            false,
        );
    }
    let single_ok = inspect_python_strategy(trimmed).passed;
    let port_ok = inspect_portfolio_strategy(trimmed).passed;
    if (!single_ok && !port_ok) || !is_safe_export_top_level(trimmed) {
        return (
            format!(
                "def {fn_name}():\n    # [安全拦截] 原策略源码未通过静态 AST 安全审验或触碰导出护栏保留顶层约束，已拒绝自动嵌入导出脚手架\n    def generate_signals(bars, params):\n        return [0.0 for _ in bars]\n    return generate_signals\n"
            ),
            false,
            false,
        );
    }
    let indented = indent_for_isolated_scope(trimmed);
    let ret_expr = if single_ok {
        "return generate_signals"
    } else {
        "return generate_weights"
    };
    (
        format!("def {fn_name}():\n{indented}\n    {ret_expr}\n"),
        single_ok,
        port_ok && !single_ok,
    )
}

fn safe_embedded_strategy_block(strategy: &StrategyCard) -> (String, bool, bool) {
    safe_embedded_strategy_block_named(strategy, "_build_isolated_signal_fn")
}

/// 清洗导出文件名与持久化状态文件名中的策略 ID，仅保留 ASCII 字母数字、下划线与连字符，彻底杜绝路径穿越。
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

/// 构建共享的 Python `RiskGuard` + 本地临时目录 JSON 持久化状态读写 + 多标的并集对齐（LOCF）基础块。
#[allow(clippy::too_many_arguments)]
fn build_shared_python_guard_block(
    py_gear: &str,
    gear: &RiskGearConfig,
    eff_single_cap: u32,
    max_single_order_yuan: f64,
    max_daily_orders: usize,
    profile: &MarketProfile,
    constitution: &TradingConstitution,
    py_blacklist: &str,
    py_defenses: &str,
    state_file_stem: &str,
) -> String {
    let safe_stem = safe_filename_stem(state_file_stem);
    let state_filename = format!("sparkdata_guard_state_{safe_stem}.json");
    format!(
        r#"import json as _sd_json
import tempfile as _sd_tempfile
from pathlib import Path as _SdPath

REQUIRE_MANUAL_CONFIRM = True  # 硬锁定：置于策略函数之后，默认仅输出风控过滤后的目标仓位建议，人工确认后再执行
BLACKLIST_SYMBOLS = {py_blacklist}
_SD_STATE_PATH = str(_SdPath(_sd_tempfile.gettempdir()) / {py_state_filename})

def _load_guard_state(path=None) -> dict:
    """从本机临时目录加载持久化的峰值净值与当日报单计数；只读/受限云端终端优雅降级为内存态。"""
    try:
        p = _SdPath(_SD_STATE_PATH if path is None else path)
        if p.is_file():
            data = _sd_json.loads(p.read_text(encoding="utf-8"))
            if isinstance(data, dict):
                return data
    except Exception as exc:
        print("[SparkData Studio RiskGuard] 状态文件读取降级为内存态：", exc)
    return {{}}

def _save_guard_state(state: dict, path=None) -> None:
    """持久化峰值净值与当日报单计数，防止终端重启重置 L1/L2/L3 熔断与日内笔数限额。"""
    try:
        p = _SdPath(_SD_STATE_PATH if path is None else path)
        p.write_text(_sd_json.dumps(state, ensure_ascii=False), encoding="utf-8")
    except Exception as exc:
        print("[SparkData Studio RiskGuard] 状态文件持久化跳过（保持内存风控有效）：", exc)

def _align_universe_bars_py(raw_map: dict) -> dict:
    """按公共时间窗交易日并集对齐多标的日线，对单标停牌缺失日做前值延续（LOCF）并标记 suspended=True。"""
    non_empty = {{s: b for s, b in raw_map.items() if isinstance(b, list) and len(b) > 0}}
    if not non_empty:
        return {{}}
    starts = [min(str(x.get("date", "")) for x in bs) for bs in non_empty.values()]
    ends = [max(str(x.get("date", "")) for x in bs) for bs in non_empty.values()]
    win_start, win_end = max(starts), min(ends)
    if not win_start or win_start > win_end:
        return non_empty
    all_dates = sorted({{
        str(x.get("date", ""))
        for bs in non_empty.values()
        for x in bs
        if win_start <= str(x.get("date", "")) <= win_end
    }})
    aligned = {{}}
    for sym, bs in non_empty.items():
        by_dt = {{str(x.get("date", "")): x for x in bs}}
        prior = [x for x in bs if str(x.get("date", "")) <= win_start]
        last_bar = dict(prior[-1]) if prior else dict(bs[0])
        series = []
        for dt in all_dates:
            if dt in by_dt:
                last_bar = dict(by_dt[dt])
                series.append(last_bar)
            else:
                px = float(last_bar.get("close", 0.0) or 0.0)
                series.append({{
                    "date": dt,
                    "open": px,
                    "high": px,
                    "low": px,
                    "close": px,
                    "volume": 0.0,
                    "suspended": True,
                }})
        aligned[sym] = series
    return aligned

class RiskGuard:
    """由 SparkData Studio 风控中心与交易宪法硬编码编译（置于策略函数之后以防覆写），严禁在无保护下删改熔断阈值。"""
    GEAR_NAME = {py_gear}
    MAX_EXPOSURE_PCT = {max_exp}
    SINGLE_CAP_PCT = {single_cap}
    MAX_HOLDINGS = {max_holdings}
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
    GROWTH_20PCT_ETF_CODES = (
        "159915", "159949", "159952", "159967", "159971", "159977",
        "159775", "159781", "159782", "159783", "159786", "159788",
        "159792", "159601", "159605", "159607",
    )

    @classmethod
    def resolve_limit_pct(cls, symbol: str, display_name: str = "") -> float:
        raw = str(symbol or "").upper()
        digits = "".join(ch for ch in raw if ch.isdigit())[:6]
        is_etf = digits.startswith(("51", "56", "58", "15", "16"))
        if is_etf:
            if digits.startswith(("588", "589")) or digits in cls.GROWTH_20PCT_ETF_CODES or any(
                kw in str(display_name or "") for kw in ("科创", "创业板", "双创", "创50", "创成长")
            ):
                return 0.20
            return 0.10
        if raw.endswith(".BJ") or raw.startswith("XBSE:") or digits.startswith(("8", "4", "92")):
            return 0.30
        if digits.startswith(("688", "689", "300", "301")):
            return 0.20
        tag = (raw + " " + str(display_name or "")).upper()
        if ("ST" in tag) or ("退" in tag):
            return 0.05
        return 0.10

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
    def is_bar_buy_blocked(cls, bars: list, symbol: str = "", display_name: str = "") -> bool:
        """实装低成交额冷门股拦截（BAN_LOW_LIQUIDITY）与涨跌停不追高拦截（BAN_LIMIT_CHASE）。"""
        if not bars:
            return False
        if cls.BAN_LOW_LIQUIDITY and len(bars) >= 5:
            win = bars[-20:]
            amts = []
            for b in win:
                vol = float(b.get("volume", 0.0) or 0.0)
                px = float(b.get("close", 0.0) or 0.0)
                if vol > 0.0 and px > 0.0:
                    amts.append(vol * px)
            if len(amts) >= 5 and (sum(amts) / len(amts)) < 50_000_000.0:
                return True
        if cls.BAN_LIMIT_CHASE and len(bars) >= 2:
            lim = cls.resolve_limit_pct(symbol, display_name)
            for k in (len(bars) - 1, len(bars) - 2):
                if k >= 1:
                    c_prev = float(bars[k - 1].get("close", 0.0) or 0.0)
                    c_cur = float(bars[k].get("close", 0.0) or 0.0)
                    if c_prev > 0.0:
                        chg = c_cur / c_prev - 1.0
                        if chg >= lim - 0.005 or chg <= -(lim - 0.005):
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

    check_level = check_circuit_breaker

    @classmethod
    def clamp_weight(cls, drawdown_pct: float, current_weight: float, raw_weight: float, symbol: str = "", display_name: str = "") -> float:
        cur_w = max(0.0, float(current_weight))
        if symbol and (symbol in cls.BLACKLIST_SYMBOLS or cls.is_board_blocked(symbol, display_name)):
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

    evaluate = clamp_weight"#,
        py_blacklist = py_blacklist,
        py_state_filename = py_str(&state_filename),
        py_gear = py_gear,
        max_exp = gear.max_exposure_pct,
        single_cap = eff_single_cap,
        max_holdings = constitution.max_holdings.clamp(1, 30),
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
    )
}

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

/// L3 合规终端风控熔断与信号脚手架编译器（完整支持单标 `generate_signals` 与多标轮动 `generate_weights`）：
/// 1. 强制清洗并转义全部插值字段，阻断代码注入；
/// 2. 嵌入持久化动态峰值回撤计算、实装 `BAN_LOW_LIQUIDITY`/`BAN_LIMIT_CHASE` 与动态板块涨跌停；
/// 3. 静态检测非 OHLCV 高阶因子依赖并输出醒目警示，永久锁定默认人工确认。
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

    let extra_fields = detect_extra_factor_fields(&strategy.code);
    let mut warnings: Vec<String> = Vec::new();
    let extra_notice = if !extra_fields.is_empty() {
        let w = format!(
            "本策略读取高阶扩展字段 [{}]，QMT/Ptrade 基础日线接口仅含 OHLCV，实盘启用前请补充接入对应基本面或估值数据",
            extra_fields.join(", ")
        );
        warnings.push(w.clone());
        format!("# [高阶因子依赖提示] {w}\n")
    } else {
        String::new()
    };

    let risk_summary = format!(
        "风控档位：{}（净敞口顶额 {}% · 单标上限 {}% · 单笔限额 ¥{:.0} · 日内限 {} 笔 · L1/L2/L3 熔断 {:.0}%/{:.0}%/{:.0}% · 黑名单 {} 只 · 启用 {} 道防线{}）",
        gear.name,
        gear.max_exposure_pct,
        eff_single_cap,
        max_single_order_yuan,
        max_daily_orders,
        gear.l1_dd_pct,
        gear.l2_dd_pct,
        gear.l3_dd_pct,
        constitution.blacklist.len(),
        active_mods.len(),
        if extra_fields.is_empty() {
            String::new()
        } else {
            format!(" · 高阶字段依赖：{}", extra_fields.join("/"))
        }
    );

    let safe_name = sanitize_py_comment(&strategy.name);
    let safe_dna = sanitize_py_comment(&strategy.prompt_dna);
    let safe_gear = sanitize_py_comment(&gear.name);
    let py_gear = py_str(&safe_gear);
    let py_sid = py_str(&strategy.id);
    let py_defenses = py_str_list(&active_mods);
    let file_stem = safe_filename_stem(&strategy.id);
    let (embedded_code, has_single_fn, is_portfolio_fn) = safe_embedded_strategy_block(strategy);
    if !has_single_fn && !is_portfolio_fn {
        warnings.push("原策略源码未通过静态 AST 安全审验或为空，已拒绝自动嵌入执行代码".into());
    }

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

    let shared_guard = build_shared_python_guard_block(
        &py_gear,
        gear,
        eff_single_cap,
        max_single_order_yuan,
        max_daily_orders,
        profile,
        constitution,
        &py_blacklist,
        &py_defenses,
        &file_stem,
    );

    match target {
        "ptrade" => {
            let content = format!(
                r#"# -*- coding: utf-8 -*-
# SparkData Studio 合规风控熔断与信号脚手架（Ptrade 量化终端专用）
# 策略名称：{name}（{dna}）
# 说明：本脚手架仅由个人本机持牌终端审阅运行，绝不托管券商账号密码；
#      默认开启人工二次确认（REQUIRE_MANUAL_CONFIRM = True），需由用户自行核对行情与委托路由，不构成投资建议。
{extra_notice}
# ==================== 策略信号函数（隔离局部作用域封装，位于硬熔断定义之前） ====================
{embedded_code}
_SD_SIGNAL_FN = _build_isolated_signal_fn()
# =========================================================================

{shared_guard}

def _compute_real_drawdown_pct(context) -> float:
    """基于账户总资产与持久化峰值维护历史峰值并计算真实回撤百分比（防终端重启归零）。"""
    cur_val = float(getattr(context.portfolio, "portfolio_value", 0.0) or 0.0)
    if cur_val <= 0.0:
        return 0.0
    st = _load_guard_state()
    peak = max(float(getattr(g, "peak_portfolio_value", 0.0) or 0.0), float(st.get("peak_nav", 0.0) or 0.0))
    if cur_val > peak:
        peak = cur_val
        st["peak_nav"] = peak
        _save_guard_state(st)
    g.peak_portfolio_value = peak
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
    st = _load_guard_state()
    g.strategy_id = {py_sid}
    g.quota_pct = {quota}
    g.target_symbol = {py_target_sym}
    g.universe_symbols = {py_universe_syms}
    g.is_portfolio_mode = {is_port_py}
    g.peak_portfolio_value = float(st.get("peak_nav", 0.0) or 0.0)
    g._last_exec_dt = ""
    g._daily_order_day = str(st.get("daily_order_day", "") or "")
    g._daily_order_cnt = int(st.get("daily_order_cnt", 0) or 0)
    g.strategy_params = {py_params}
    log.info("SparkData Studio Ptrade 风控脚手架已加载：" + RiskGuard.GEAR_NAME + " mode=" + ("portfolio" if g.is_portfolio_mode else "single"))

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

    target_syms = list(g.universe_symbols) if g.is_portfolio_mode else [g.target_symbol]
    bars_by_sym = {{}}
    raw_weights = {{}}
    if ({has_single_fn} or {is_port_py}) and _SD_SIGNAL_FN is not None and level != "L3_CLEAR_ALL":
        hist = get_history(120, "1d", ["open", "high", "low", "close", "volume"], target_syms, fq="pre")
        if hist is not None and len(hist["close"]) > 1:
            for sym in target_syms:
                try:
                    closes = hist["close"][sym]
                    opens = hist["open"][sym]
                    highs = hist["high"][sym]
                    lows = hist["low"][sym]
                    vols = hist["volume"][sym]
                    idx_dates = getattr(closes, "index", range(len(closes)))
                    series = []
                    for i in range(len(closes)):
                        series.append({{
                            "date": str(idx_dates[i])[:10],
                            "open": float(opens.iloc[i]),
                            "high": float(highs.iloc[i]),
                            "low": float(lows.iloc[i]),
                            "close": float(closes.iloc[i]),
                            "volume": float(vols.iloc[i]),
                        }})
                    if series:
                        bars_by_sym[sym] = series
                except Exception:
                    continue
        if g.is_portfolio_mode and bars_by_sym:
            aligned_u = _align_universe_bars_py(bars_by_sym)
            w_seq = _SD_SIGNAL_FN(aligned_u, dict(g.strategy_params))
            if w_seq and isinstance(w_seq[-1], dict):
                for sym, w_val in w_seq[-1].items():
                    raw_weights[sym] = max(0.0, float(w_val or 0.0)) * (g.quota_pct / 100.0)
        elif not g.is_portfolio_mode and g.target_symbol in bars_by_sym:
            sigs = _SD_SIGNAL_FN(bars_by_sym[g.target_symbol], dict(g.strategy_params))
            if sigs:
                raw_weights[g.target_symbol] = max(0.0, float(sigs[-1] or 0.0)) * (g.quota_pct / 100.0)

    safe_weights = {{}}
    pos_states = {{}}
    sec_names = {{}}
    for sym in target_syms:
        sec_name = ""
        if "get_security_info" in globals():
            try:
                info = get_security_info(sym)
                sec_name = str(getattr(info, "display_name", "") or getattr(info, "stock_name", "") or "")
            except Exception:
                sec_name = ""
        sec_names[sym] = sec_name
        last_close = bars_by_sym[sym][-1]["close"] if sym in bars_by_sym and bars_by_sym[sym] else 0.0
        cur_val, cur_shares, sellable_shares, last_px, cur_weight = _compute_ptrade_position_state(
            context, sym, last_close
        )
        pos_states[sym] = (cur_val, cur_shares, sellable_shares, last_px, cur_weight)
        w = RiskGuard.clamp_weight(dd_pct, cur_weight, raw_weights.get(sym, 0.0), sym, sec_name)
        if w > cur_weight and RiskGuard.is_bar_buy_blocked(bars_by_sym.get(sym, []), sym, sec_name):
            w = cur_weight
        safe_weights[sym] = w

    # 组合最多持仓只数与总敞口封顶
    ranked = sorted([(k, v) for k, v in safe_weights.items() if v > 0.0005], key=lambda kv: kv[1], reverse=True)
    for k, _ in ranked[RiskGuard.MAX_HOLDINGS:]:
        safe_weights[k] = 0.0
    tot_w = sum(safe_weights.values())
    max_exp_r = RiskGuard.MAX_EXPOSURE_PCT / 100.0
    if tot_w > max_exp_r and tot_w > 0.0:
        sc = max_exp_r / tot_w
        for k in list(safe_weights.keys()):
            safe_weights[k] = round(safe_weights[k] * sc, 4)

    if REQUIRE_MANUAL_CONFIRM:
        log.info(
            f"[人工确认护栏] 档位={{RiskGuard.GEAR_NAME}} 回撤={{dd_pct:.2f}}% 状态={{level}} 建议目标权重={{safe_weights}}"
        )
    if not REQUIRE_MANUAL_CONFIRM:
        # 标准 Ptrade 100 股整手先卖后买差额委托（受单笔金额、日内笔数持久化与风控拦截约束）
        trade_day = cur_dt_tag[:10] if len(cur_dt_tag) >= 10 else cur_dt_tag
        st = _load_guard_state()
        if str(st.get("daily_order_day", g._daily_order_day)) != trade_day:
            g._daily_order_day = trade_day
            g._daily_order_cnt = 0
        else:
            g._daily_order_cnt = max(int(getattr(g, "_daily_order_cnt", 0)), int(st.get("daily_order_cnt", 0) or 0))

        # 1) 先卖后买释放现金
        for sym in target_syms:
            if g._daily_order_cnt >= RiskGuard.MAX_DAILY_ORDERS:
                log.warn(f"[风控熔断] 今日（{{trade_day}}）累计自动报单已达上限 {{RiskGuard.MAX_DAILY_ORDERS}} 笔，已阻断后续自动委托")
                break
            cur_val, cur_shares, sellable_shares, last_px, _ = pos_states[sym]
            if cur_val <= 0.0 or last_px <= 0.0 or sellable_shares <= 0:
                continue
            target_shares = int((cur_val * safe_weights.get(sym, 0.0)) // (last_px * RiskGuard.LOT_SIZE)) * RiskGuard.LOT_SIZE
            delta_shares = target_shares - cur_shares
            if delta_shares <= -RiskGuard.LOT_SIZE:
                sell_qty = sellable_shares if safe_weights.get(sym, 0.0) <= 0.0001 else (min(-delta_shares, sellable_shares) // RiskGuard.LOT_SIZE) * RiskGuard.LOT_SIZE
                if sell_qty > 0:
                    order(sym, -sell_qty)
                    g._daily_order_cnt += 1
                    st["daily_order_day"] = trade_day
                    st["daily_order_cnt"] = g._daily_order_cnt
                    st["peak_nav"] = max(float(st.get("peak_nav", 0.0) or 0.0), float(getattr(g, "peak_portfolio_value", 0.0) or 0.0))
                    _save_guard_state(st)

        # 2) 买入建仓腿
        for sym in target_syms:
            if g._daily_order_cnt >= RiskGuard.MAX_DAILY_ORDERS:
                log.warn(f"[风控熔断] 今日（{{trade_day}}）累计自动报单已达上限 {{RiskGuard.MAX_DAILY_ORDERS}} 笔，已阻断后续自动委托")
                break
            cur_val, cur_shares, _, last_px, _ = pos_states[sym]
            if cur_val <= 0.0 or last_px <= 0.0:
                continue
            sec_name = ""
            if "get_security_info" in globals():
                try:
                    info = get_security_info(sym)
                    sec_name = str(getattr(info, "display_name", "") or getattr(info, "stock_name", "") or "")
                except Exception:
                    sec_name = ""
            target_shares = int((cur_val * safe_weights.get(sym, 0.0)) // (last_px * RiskGuard.LOT_SIZE)) * RiskGuard.LOT_SIZE
            delta_shares = target_shares - cur_shares
            if (
                delta_shares >= RiskGuard.LOT_SIZE
                and sym not in RiskGuard.BLACKLIST_SYMBOLS
                and not RiskGuard.is_board_blocked(sym, sec_name, last_px)
                and not RiskGuard.is_bar_buy_blocked(bars_by_sym.get(sym, []), sym, sec_name)
            ):
                buy_qty = RiskGuard.cap_buy_lots_by_notional(delta_shares, last_px)
                if buy_qty >= RiskGuard.LOT_SIZE:
                    order(sym, buy_qty)
                    g._daily_order_cnt += 1
                    st["daily_order_day"] = trade_day
                    st["daily_order_cnt"] = g._daily_order_cnt
                    st["peak_nav"] = max(float(st.get("peak_nav", 0.0) or 0.0), float(getattr(g, "peak_portfolio_value", 0.0) or 0.0))
                    _save_guard_state(st)
"#,
                name = safe_name,
                dna = safe_dna,
                extra_notice = extra_notice,
                embedded_code = embedded_code,
                shared_guard = shared_guard,
                py_sid = py_sid,
                quota = effective_quota,
                py_target_sym = py_target_sym,
                py_universe_syms = py_universe_syms,
                is_port_py = if is_portfolio_fn { "True" } else { "False" },
                py_params = py_params_literal,
                has_single_fn = if has_single_fn { "True" } else { "False" },
            );
            CompiledExport {
                target: "ptrade".into(),
                filename: format!("sparkdata_{file_stem}_ptrade.py"),
                language: "python".into(),
                content,
                risk_summary,
                warnings,
                required_extra_fields: extra_fields,
                supports_multi_asset: is_portfolio_fn,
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
                    "supports_multi_asset": is_portfolio_fn,
                    "strategy_params": json_params_map,
                    "required_extra_fields": extra_fields,
                    "ast_verified": has_single_fn || is_portfolio_fn,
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
                    "max_holdings": constitution.max_holdings.clamp(1, 30),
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
                },
                "warnings": warnings,
            });
            CompiledExport {
                target: "json".into(),
                filename: format!("sparkdata_{file_stem}_signal.json"),
                language: "json".into(),
                content: serde_json::to_string_pretty(&payload).unwrap_or_default(),
                risk_summary,
                warnings,
                required_extra_fields: extra_fields,
                supports_multi_asset: is_portfolio_fn,
            }
        }
        _ => {
            let content = format!(
                r#"# -*- coding: utf-8 -*-
# SparkData Studio 合规风控熔断与信号脚手架（QMT / miniQMT 本地终端专用）
# 策略名称：{name}（{dna}）
# 说明：本脚手架由用户本机持牌终端审阅运行，绝不托管券商账号密码；
#      默认开启人工二次确认（REQUIRE_MANUAL_CONFIRM = True），需由用户绑定本机账户 ID 与历史 K 线后再启用，不构成投资建议。
{extra_notice}
# ==================== 策略信号函数（隔离局部作用域封装，位于硬熔断定义之前） ====================
{embedded_code}
_SD_SIGNAL_FN = _build_isolated_signal_fn()
# =========================================================================

{shared_guard}

def _compute_qmt_drawdown_pct(ContextInfo) -> float:
    """动态读取 QMT 账户净资产并与本机持久化历史峰值对齐，防止重启清零熔断防线。"""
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
    st = _load_guard_state()
    peak = max(float(getattr(ContextInfo, "peak_nav", 0.0) or 0.0), float(st.get("peak_nav", 0.0) or 0.0))
    if cur_nav > peak:
        peak = cur_nav
        st["peak_nav"] = peak
        _save_guard_state(st)
    ContextInfo.peak_nav = peak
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
    st = _load_guard_state()
    ContextInfo.strategy_id = {py_sid}
    ContextInfo.quota_pct = {quota}
    ContextInfo.target_symbol = {py_target_sym}
    ContextInfo.universe_symbols = {py_universe_syms}
    ContextInfo.is_portfolio_mode = {is_port_py}
    ContextInfo.accid = ""  # 请在 QMT 本地策略配置中填入资金账号 ID（绝不写入密码）
    ContextInfo.peak_nav = float(st.get("peak_nav", 0.0) or 0.0)
    ContextInfo._last_exec_barpos = None
    ContextInfo._daily_order_day = str(st.get("daily_order_day", "") or "")
    ContextInfo._daily_order_cnt = int(st.get("daily_order_cnt", 0) or 0)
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
    target_syms = list(ContextInfo.universe_symbols) if ContextInfo.is_portfolio_mode else [ContextInfo.target_symbol]
    bars_by_sym = {{}}
    raw_weights = {{}}

    if ({has_single_fn} or {is_port_py}) and _SD_SIGNAL_FN is not None and level != "L3_CLEAR_ALL":
        try:
            # 拉取 121 根历史前复权 K 线并剔除最后一根未收盘 Bar，保留 120 根已收盘日线（零前视偏差）
            hist = ContextInfo.get_market_data_ex(
                ["open", "high", "low", "close", "volume"],
                target_syms,
                period="1d",
                count=121,
                dividend_type="front",
            )
            if isinstance(hist, dict):
                for sym in target_syms:
                    df = hist.get(sym)
                    if df is not None and len(df) > 1:
                        closed_df = df.iloc[:-1]
                        bars_by_sym[sym] = [
                            {{
                                "date": str(idx_dt)[:10],
                                "open": float(row["open"]),
                                "high": float(row["high"]),
                                "low": float(row["low"]),
                                "close": float(row["close"]),
                                "volume": float(row["volume"]),
                            }}
                            for idx_dt, row in closed_df.iterrows()
                        ]
            if ContextInfo.is_portfolio_mode and bars_by_sym:
                aligned_u = _align_universe_bars_py(bars_by_sym)
                w_seq = _SD_SIGNAL_FN(aligned_u, dict(ContextInfo.strategy_params))
                if w_seq and isinstance(w_seq[-1], dict):
                    for sym, w_val in w_seq[-1].items():
                        raw_weights[sym] = max(0.0, float(w_val or 0.0)) * (ContextInfo.quota_pct / 100.0)
            elif not ContextInfo.is_portfolio_mode and ContextInfo.target_symbol in bars_by_sym:
                sigs = _SD_SIGNAL_FN(bars_by_sym[ContextInfo.target_symbol], dict(ContextInfo.strategy_params))
                if sigs:
                    raw_weights[ContextInfo.target_symbol] = max(0.0, float(sigs[-1] or 0.0)) * (ContextInfo.quota_pct / 100.0)
        except Exception as exc:
            print("[SparkData Studio QMT] 读取历史 K 线失败，保守降级为 0 仓位：", exc)
            raw_weights = {{}}

    safe_weights = {{}}
    pos_states = {{}}
    sec_names = {{}}
    for sym in target_syms:
        sec_name = ""
        if callable(getattr(ContextInfo, "get_instrument_detail", None)):
            try:
                detail = ContextInfo.get_instrument_detail(sym) or {{}}
                sec_name = str(detail.get("InstrumentName", "") if isinstance(detail, dict) else "")
            except Exception:
                sec_name = ""
        sec_names[sym] = sec_name
        last_close = bars_by_sym[sym][-1]["close"] if sym in bars_by_sym and bars_by_sym[sym] else 0.0
        cur_nav, cur_shares, sellable_shares, last_px, cur_weight = _compute_qmt_position_state(
            ContextInfo, sym, last_close
        )
        pos_states[sym] = (cur_nav, cur_shares, sellable_shares, last_px, cur_weight)
        w = RiskGuard.evaluate(
            drawdown_pct=dd_pct,
            current_weight=cur_weight,
            raw_weight=raw_weights.get(sym, 0.0),
            symbol=sym,
            display_name=sec_name,
        )
        if w > cur_weight and RiskGuard.is_bar_buy_blocked(bars_by_sym.get(sym, []), sym, sec_name):
            w = cur_weight
        safe_weights[sym] = w

    ranked = sorted([(k, v) for k, v in safe_weights.items() if v > 0.0005], key=lambda kv: kv[1], reverse=True)
    for k, _ in ranked[RiskGuard.MAX_HOLDINGS:]:
        safe_weights[k] = 0.0
    tot_w = sum(safe_weights.values())
    max_exp_r = RiskGuard.MAX_EXPOSURE_PCT / 100.0
    if tot_w > max_exp_r and tot_w > 0.0:
        sc = max_exp_r / tot_w
        for k in list(safe_weights.keys()):
            safe_weights[k] = round(safe_weights[k] * sc, 4)

    if REQUIRE_MANUAL_CONFIRM:
        print(
            f"[人工确认护栏] 回撤={{dd_pct:.2f}}% 状态={{level}} 风控后建议目标权重={{safe_weights}}（待本机终端人工确认）"
        )
    if not REQUIRE_MANUAL_CONFIRM:
        # 标准 xtquant / QMT passorder 100 股整手先卖后买差额委托（受单笔金额、持久化日内笔数与风控硬熔断约束）
        trade_day = ""
        if callable(getattr(ContextInfo, "get_bar_timetag", None)) and bar_tag is not None:
            try:
                trade_day = str(ContextInfo.get_bar_timetag(bar_tag))[:8]
            except Exception:
                trade_day = ""
        st = _load_guard_state()
        if trade_day and str(st.get("daily_order_day", ContextInfo._daily_order_day)) != trade_day:
            ContextInfo._daily_order_day = trade_day
            ContextInfo._daily_order_cnt = 0
        else:
            ContextInfo._daily_order_cnt = max(int(getattr(ContextInfo, "_daily_order_cnt", 0)), int(st.get("daily_order_cnt", 0) or 0))

        # 1) 先卖后买释放资金
        for sym in target_syms:
            if ContextInfo._daily_order_cnt >= RiskGuard.MAX_DAILY_ORDERS:
                print(f"[风控熔断] 今日累计自动报单已达上限 {{RiskGuard.MAX_DAILY_ORDERS}} 笔，已阻断后续自动委托")
                break
            cur_nav, cur_shares, sellable_shares, last_px, _ = pos_states[sym]
            if not ContextInfo.accid or cur_nav <= 0.0 or last_px <= 0.0 or sellable_shares <= 0:
                continue
            target_shares = int((cur_nav * safe_weights.get(sym, 0.0)) // (last_px * RiskGuard.LOT_SIZE)) * RiskGuard.LOT_SIZE
            delta_shares = target_shares - cur_shares
            if delta_shares <= -RiskGuard.LOT_SIZE:
                sell_qty = sellable_shares if safe_weights.get(sym, 0.0) <= 0.0001 else (min(-delta_shares, sellable_shares) // RiskGuard.LOT_SIZE) * RiskGuard.LOT_SIZE
                if sell_qty > 0:
                    if "xt_trader" in globals() and globals()["xt_trader"] is not None and "xtconstant" in globals():
                        xt_trader.order_stock(
                            ContextInfo.xt_account,
                            sym,
                            xtconstant.STOCK_SELL,
                            sell_qty,
                            xtconstant.LATEST_PRICE,
                            0,
                            ContextInfo.strategy_id,
                            "sparkdata_sell",
                        )
                        ContextInfo._daily_order_cnt += 1
                    elif "passorder" in globals():
                        passorder(24, 1101, ContextInfo.accid, sym, 5, -1, sell_qty, ContextInfo.strategy_id, 1, ContextInfo)
                        ContextInfo._daily_order_cnt += 1
                    st["daily_order_day"] = trade_day
                    st["daily_order_cnt"] = ContextInfo._daily_order_cnt
                    st["peak_nav"] = max(float(st.get("peak_nav", 0.0) or 0.0), float(getattr(ContextInfo, "peak_nav", 0.0) or 0.0))
                    _save_guard_state(st)

        # 2) 买入建仓腿
        for sym in target_syms:
            if ContextInfo._daily_order_cnt >= RiskGuard.MAX_DAILY_ORDERS:
                print(f"[风控熔断] 今日累计自动报单已达上限 {{RiskGuard.MAX_DAILY_ORDERS}} 笔，已阻断后续自动委托")
                break
            cur_nav, cur_shares, _, last_px, _ = pos_states[sym]
            if not ContextInfo.accid or cur_nav <= 0.0 or last_px <= 0.0:
                continue
            sec_name = ""
            if callable(getattr(ContextInfo, "get_instrument_detail", None)):
                try:
                    detail = ContextInfo.get_instrument_detail(sym) or {{}}
                    sec_name = str(detail.get("InstrumentName", "") if isinstance(detail, dict) else "")
                except Exception:
                    sec_name = ""
            target_shares = int((cur_nav * safe_weights.get(sym, 0.0)) // (last_px * RiskGuard.LOT_SIZE)) * RiskGuard.LOT_SIZE
            delta_shares = target_shares - cur_shares
            if (
                delta_shares >= RiskGuard.LOT_SIZE
                and sym not in RiskGuard.BLACKLIST_SYMBOLS
                and not RiskGuard.is_board_blocked(sym, sec_name, last_px)
                and not RiskGuard.is_bar_buy_blocked(bars_by_sym.get(sym, []), sym, sec_name)
            ):
                buy_qty = RiskGuard.cap_buy_lots_by_notional(delta_shares, last_px)
                if buy_qty >= RiskGuard.LOT_SIZE:
                    if "xt_trader" in globals() and globals()["xt_trader"] is not None and "xtconstant" in globals():
                        xt_trader.order_stock(
                            ContextInfo.xt_account,
                            sym,
                            xtconstant.STOCK_BUY,
                            buy_qty,
                            xtconstant.LATEST_PRICE,
                            0,
                            ContextInfo.strategy_id,
                            "sparkdata_buy",
                        )
                        ContextInfo._daily_order_cnt += 1
                    elif "passorder" in globals():
                        passorder(23, 1101, ContextInfo.accid, sym, 5, -1, buy_qty, ContextInfo.strategy_id, 1, ContextInfo)
                        ContextInfo._daily_order_cnt += 1
                    st["daily_order_day"] = trade_day
                    st["daily_order_cnt"] = ContextInfo._daily_order_cnt
                    st["peak_nav"] = max(float(st.get("peak_nav", 0.0) or 0.0), float(getattr(ContextInfo, "peak_nav", 0.0) or 0.0))
                    _save_guard_state(st)
"#,
                name = safe_name,
                dna = safe_dna,
                extra_notice = extra_notice,
                embedded_code = embedded_code,
                shared_guard = shared_guard,
                py_sid = py_sid,
                quota = effective_quota,
                py_target_sym = py_target_sym,
                py_universe_syms = py_universe_syms,
                is_port_py = if is_portfolio_fn { "True" } else { "False" },
                py_params = py_params_literal,
                has_single_fn = if has_single_fn { "True" } else { "False" },
            );
            CompiledExport {
                target: "qmt".into(),
                filename: format!("sparkdata_{file_stem}_qmt.py"),
                language: "python".into(),
                content,
                risk_summary,
                warnings,
                required_extra_fields: extra_fields,
                supports_multi_asset: is_portfolio_fn,
            }
        }
    }
}

/// 多策略联合单脚本导出编译器（彻底解决同账户运行多个独立脚本互相覆写持仓冲突）：
/// - 逐卡执行静态 AST 与顶层防覆写安全审验，被拒卡片写入 `warnings` 绝不嵌入；全员被拒返回 `Err`；
/// - 将每张安全策略卡封装在独立局部工厂 `_build_signal_fn_0().._build_signal_fn_k()`，统一合并净额权重、
///   共享同一持久化 `peak_nav` 与 `MAX_DAILY_ORDERS`，先卖后买一次轧差调仓。
pub fn compile_portfolio_export_template(
    target: &str,
    strategies: &[StrategyCard],
    gear: &RiskGearConfig,
    modules: &[RiskModule],
    profile: &MarketProfile,
    constitution: &TradingConstitution,
) -> Result<CompiledExport, String> {
    if strategies.is_empty() {
        return Err("没有可用于联合导出的策略卡".into());
    }
    if strategies.len() > 12 {
        return Err("单次联合导出最多合并 12 张策略卡".into());
    }

    let terminal_kind = if target == "ptrade" { "ptrade" } else { "qmt" };
    let mut warnings: Vec<String> = Vec::new();
    let mut all_extra_fields: Vec<String> = Vec::new();
    let mut all_term_symbols: Vec<String> = Vec::new();
    let mut fn_blocks: Vec<String> = Vec::new();
    let mut registry_entries: Vec<String> = Vec::new();
    let mut json_entries: Vec<serde_json::Value> = Vec::new();

    for (idx, strat) in strategies.iter().enumerate() {
        let fn_name = format!("_build_signal_fn_{idx}");
        let (block, single_ok, port_ok) = safe_embedded_strategy_block_named(strat, &fn_name);
        if !single_ok && !port_ok {
            warnings.push(format!(
                "策略「{}」（{}）未通过静态 AST 或顶层护栏审验，已从联合脚本中安全排除",
                sanitize_py_comment(&strat.name),
                strat.id
            ));
            continue;
        }
        for f in detect_extra_factor_fields(&strat.code) {
            if !all_extra_fields.contains(&f) {
                all_extra_fields.push(f);
            }
        }
        let (primary_norm, universe_norm) = resolve_strategy_bound_symbols(strat);
        let term_primary = to_terminal_symbol(&primary_norm, terminal_kind);
        let term_universe: Vec<String> = universe_norm
            .iter()
            .map(|s| to_terminal_symbol(s, terminal_kind))
            .collect();
        for s in &term_universe {
            if !all_term_symbols.contains(s) {
                all_term_symbols.push(s.clone());
            }
        }
        let params = extract_strategy_params_from_code(&strat.code);
        let py_params = format_py_params_dict(&params);
        let quota = if strat.quota > 0 { strat.quota } else { 25 };
        fn_blocks.push(block);
        registry_entries.push(format!(
            "    {{\"id\": {}, \"name\": {}, \"quota_pct\": {}, \"is_portfolio\": {}, \"primary\": {}, \"universe\": {}, \"params\": {}, \"fn\": {}()}},",
            py_str(&strat.id),
            py_str(&sanitize_py_comment(&strat.name)),
            quota,
            if port_ok { "True" } else { "False" },
            py_str(&term_primary),
            py_str_list(&term_universe),
            py_params,
            fn_name
        ));
        json_entries.push(json!({
            "id": strat.id,
            "name": strat.name,
            "quota_pct": quota,
            "supports_multi_asset": port_ok,
            "target_symbol": primary_norm,
            "universe_symbols": universe_norm,
            "ast_verified": true,
        }));
    }

    if fn_blocks.is_empty() {
        return Err("所选策略卡全部未通过静态 AST 安全审验，已拒绝生成联合导出脚本".into());
    }
    if !all_extra_fields.is_empty() {
        warnings.push(format!(
            "联合策略依赖高阶扩展字段 [{}]，QMT/Ptrade 基础日线仅含 OHLCV，实盘启用前请补充接入对应数据",
            all_extra_fields.join(", ")
        ));
    }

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
    let max_daily_orders: usize = (fn_blocks.len() * 2).clamp(4, 12);
    let risk_summary = format!(
        "多策略联合单脚本（合并 {} 套安全策略 · 共享账户净值与持久化熔断 · 单标上限 {}% · 总敞口 {}% · 日内限 {} 笔）",
        fn_blocks.len(),
        eff_single_cap,
        gear.max_exposure_pct,
        max_daily_orders
    );

    if target == "json" {
        let payload = json!({
            "schema": "sparkdata.studio.portfolio_signal.v1",
            "disclaimer": "仅作个人本地多策略联合技术信号协议示例，不含券商凭据，不构成投资建议",
            "strategies": json_entries,
            "required_extra_fields": all_extra_fields,
            "warnings": warnings,
            "risk_guard": {
                "require_manual_confirm": true,
                "broker_password_custody": false,
                "gear": gear.name,
                "max_exposure_pct": gear.max_exposure_pct,
                "single_cap_pct": eff_single_cap,
                "max_holdings": constitution.max_holdings.clamp(1, 30),
                "max_single_order_yuan": max_single_order_yuan,
                "max_daily_orders": max_daily_orders,
                "circuit_breakers": {
                    "L1_halve_pct": gear.l1_dd_pct,
                    "L2_no_new_pct": gear.l2_dd_pct,
                    "L3_clear_pct": gear.l3_dd_pct
                }
            }
        });
        return Ok(CompiledExport {
            target: "json".into(),
            filename: "sparkdata_portfolio_unified_signal.json".into(),
            language: "json".into(),
            content: serde_json::to_string_pretty(&payload).unwrap_or_default(),
            risk_summary,
            warnings,
            required_extra_fields: all_extra_fields,
            supports_multi_asset: true,
        });
    }

    let safe_gear = sanitize_py_comment(&gear.name);
    let py_gear = py_str(&safe_gear);
    let py_defenses = py_str_list(&active_mods);
    let term_blacklist: Vec<String> = constitution
        .blacklist
        .iter()
        .map(|b| to_terminal_symbol(&b.symbol, terminal_kind))
        .collect();
    let py_blacklist = py_str_list(&term_blacklist);
    let py_all_syms = py_str_list(&all_term_symbols);
    let shared_guard = build_shared_python_guard_block(
        &py_gear,
        gear,
        eff_single_cap,
        max_single_order_yuan,
        max_daily_orders,
        profile,
        constitution,
        &py_blacklist,
        &py_defenses,
        "portfolio_unified",
    );
    let extra_notice = if all_extra_fields.is_empty() {
        String::new()
    } else {
        format!(
            "# [高阶因子依赖提示] 联合策略读取 [{}]，基础日线仅含 OHLCV，实盘前请补齐对应字段\n",
            all_extra_fields.join(", ")
        )
    };
    let embedded_all = fn_blocks.join("\n");
    let registry_py = format!("_SD_PORTFOLIO_FNS = [\n{}\n]", registry_entries.join("\n"));

    let content = if target == "ptrade" {
        format!(
            r#"# -*- coding: utf-8 -*-
# SparkData Studio 多策略联合单脚本风控脚手架（Ptrade 专用 · 防多脚本互覆写持仓）
# 说明：合并 {cnt} 套已过 AST 审验策略卡，共享同一账户净值、同一持久化峰值回撤与日内报单限额，默认人工确认。
{extra_notice}
# ==================== 多策略独立隔离工厂（位于硬熔断定义之前） ====================
{embedded_all}
{registry_py}
# =========================================================================

{shared_guard}

def _compute_real_drawdown_pct(context) -> float:
    cur_val = float(getattr(context.portfolio, "portfolio_value", 0.0) or 0.0)
    if cur_val <= 0.0:
        return 0.0
    st = _load_guard_state()
    peak = max(float(getattr(g, "peak_portfolio_value", 0.0) or 0.0), float(st.get("peak_nav", 0.0) or 0.0))
    if cur_val > peak:
        peak = cur_val
        st["peak_nav"] = peak
        _save_guard_state(st)
    g.peak_portfolio_value = peak
    return round((cur_val / peak - 1.0) * 100.0, 4) if peak > 0.0 else 0.0

def _compute_ptrade_position_state(context, symbol: str, fallback_price: float):
    cur_val = float(getattr(context.portfolio, "portfolio_value", 0.0) or 0.0)
    positions = getattr(context.portfolio, "positions", {{}}) or {{}}
    pos = positions.get(symbol)
    total_shares = int(getattr(pos, "amount", 0) or 0) if pos is not None else 0
    sellable_shares = int(getattr(pos, "enable_amount", total_shares) or 0) if pos is not None else 0
    last_px = float(getattr(pos, "last_sale_price", 0.0) or fallback_price or 0.0) if pos is not None else float(fallback_price or 0.0)
    cur_weight = (total_shares * last_px / cur_val) if (cur_val > 0.0 and last_px > 0.0) else 0.0
    return cur_val, total_shares, sellable_shares, last_px, cur_weight

def initialize(context):
    st = _load_guard_state()
    g.all_symbols = {py_all_syms}
    g.peak_portfolio_value = float(st.get("peak_nav", 0.0) or 0.0)
    g._last_exec_dt = ""
    g._daily_order_day = str(st.get("daily_order_day", "") or "")
    g._daily_order_cnt = int(st.get("daily_order_cnt", 0) or 0)
    log.info("SparkData Studio Ptrade 多策略联合脚手架已加载，合并策略数=" + str(len(_SD_PORTFOLIO_FNS)))

def handle_data(context, data):
    is_last_bar = bool(context.is_last_bar()) if callable(getattr(context, "is_last_bar", None)) else True
    if not is_last_bar:
        return
    cur_dt_tag = str(getattr(context, "blotter_datetime", None) or getattr(context, "current_dt", ""))
    if cur_dt_tag and getattr(g, "_last_exec_dt", "") == cur_dt_tag:
        return
    g._last_exec_dt = cur_dt_tag

    dd_pct = _compute_real_drawdown_pct(context)
    level = RiskGuard.check_circuit_breaker(dd_pct)
    bars_by_sym = {{}}
    combined_raw = {{}}
    if level != "L3_CLEAR_ALL" and g.all_symbols:
        hist = get_history(120, "1d", ["open", "high", "low", "close", "volume"], g.all_symbols, fq="pre")
        if hist is not None and len(hist["close"]) > 1:
            for sym in g.all_symbols:
                try:
                    closes = hist["close"][sym]
                    opens = hist["open"][sym]
                    highs = hist["high"][sym]
                    lows = hist["low"][sym]
                    vols = hist["volume"][sym]
                    idx_dates = getattr(closes, "index", range(len(closes)))
                    bars_by_sym[sym] = [
                        {{
                            "date": str(idx_dates[i])[:10],
                            "open": float(opens.iloc[i]),
                            "high": float(highs.iloc[i]),
                            "low": float(lows.iloc[i]),
                            "close": float(closes.iloc[i]),
                            "volume": float(vols.iloc[i]),
                        }}
                        for i in range(len(closes))
                    ]
                except Exception:
                    continue
        for spec in _SD_PORTFOLIO_FNS:
            fn = spec["fn"]
            q = float(spec["quota_pct"]) / 100.0
            try:
                if spec["is_portfolio"]:
                    sub_raw = {{s: bars_by_sym[s] for s in spec["universe"] if s in bars_by_sym}}
                    if sub_raw:
                        w_seq = fn(_align_universe_bars_py(sub_raw), dict(spec["params"]))
                        if w_seq and isinstance(w_seq[-1], dict):
                            for s, wv in w_seq[-1].items():
                                combined_raw[s] = combined_raw.get(s, 0.0) + max(0.0, float(wv or 0.0)) * q
                else:
                    psym = spec["primary"]
                    if psym in bars_by_sym:
                        sigs = fn(bars_by_sym[psym], dict(spec["params"]))
                        if sigs:
                            combined_raw[psym] = combined_raw.get(psym, 0.0) + max(0.0, float(sigs[-1] or 0.0)) * q
            except Exception as exc:
                log.warn("联合子策略执行跳过：" + spec["id"] + " err=" + str(exc))

    safe_weights = {{}}
    pos_states = {{}}
    sec_names = {{}}
    for sym in g.all_symbols:
        sec_name = ""
        if "get_security_info" in globals():
            try:
                info = get_security_info(sym)
                sec_name = str(getattr(info, "display_name", "") or getattr(info, "stock_name", "") or "")
            except Exception:
                sec_name = ""
        sec_names[sym] = sec_name
        last_close = bars_by_sym[sym][-1]["close"] if sym in bars_by_sym and bars_by_sym[sym] else 0.0
        cur_val, cur_shares, sellable_shares, last_px, cur_weight = _compute_ptrade_position_state(context, sym, last_close)
        pos_states[sym] = (cur_val, cur_shares, sellable_shares, last_px, cur_weight)
        w = RiskGuard.clamp_weight(dd_pct, cur_weight, combined_raw.get(sym, 0.0), sym, sec_name)
        if w > cur_weight and RiskGuard.is_bar_buy_blocked(bars_by_sym.get(sym, []), sym, sec_name):
            w = cur_weight
        safe_weights[sym] = w

    ranked = sorted([(k, v) for k, v in safe_weights.items() if v > 0.0005], key=lambda kv: kv[1], reverse=True)
    for k, _ in ranked[RiskGuard.MAX_HOLDINGS:]:
        safe_weights[k] = 0.0
    tot_w = sum(safe_weights.values())
    max_exp_r = RiskGuard.MAX_EXPOSURE_PCT / 100.0
    if tot_w > max_exp_r and tot_w > 0.0:
        sc = max_exp_r / tot_w
        for k in list(safe_weights.keys()):
            safe_weights[k] = round(safe_weights[k] * sc, 4)

    if REQUIRE_MANUAL_CONFIRM:
        log.info(f"[多策略人工确认护栏] 回撤={{dd_pct:.2f}}% 状态={{level}} 联合轧差建议权重={{safe_weights}}")
    if not REQUIRE_MANUAL_CONFIRM:
        trade_day = cur_dt_tag[:10] if len(cur_dt_tag) >= 10 else cur_dt_tag
        st = _load_guard_state()
        if str(st.get("daily_order_day", g._daily_order_day)) != trade_day:
            g._daily_order_day = trade_day
            g._daily_order_cnt = 0
        else:
            g._daily_order_cnt = max(int(g._daily_order_cnt), int(st.get("daily_order_cnt", 0) or 0))
        for sym in g.all_symbols:
            if g._daily_order_cnt >= RiskGuard.MAX_DAILY_ORDERS:
                break
            cur_val, cur_shares, sellable_shares, last_px, _ = pos_states[sym]
            if cur_val <= 0.0 or last_px <= 0.0 or sellable_shares <= 0:
                continue
            target_shares = int((cur_val * safe_weights.get(sym, 0.0)) // (last_px * RiskGuard.LOT_SIZE)) * RiskGuard.LOT_SIZE
            delta_shares = target_shares - cur_shares
            if delta_shares <= -RiskGuard.LOT_SIZE:
                sell_qty = sellable_shares if safe_weights.get(sym, 0.0) <= 0.0001 else (min(-delta_shares, sellable_shares) // RiskGuard.LOT_SIZE) * RiskGuard.LOT_SIZE
                if sell_qty > 0:
                    order(sym, -sell_qty)
                    g._daily_order_cnt += 1
                    st["daily_order_day"] = trade_day
                    st["daily_order_cnt"] = g._daily_order_cnt
                    st["peak_nav"] = max(float(st.get("peak_nav", 0.0) or 0.0), float(getattr(g, "peak_portfolio_value", 0.0) or 0.0))
                    _save_guard_state(st)
        for sym in g.all_symbols:
            if g._daily_order_cnt >= RiskGuard.MAX_DAILY_ORDERS:
                break
            cur_val, cur_shares, _, last_px, _ = pos_states[sym]
            if cur_val <= 0.0 or last_px <= 0.0:
                continue
            sec_name = sec_names.get(sym, "")
            if not sec_name and "get_security_info" in globals():
                try:
                    info = get_security_info(sym)
                    sec_name = str(getattr(info, "display_name", "") or getattr(info, "stock_name", "") or "")
                except Exception:
                    sec_name = ""
            target_shares = int((cur_val * safe_weights.get(sym, 0.0)) // (last_px * RiskGuard.LOT_SIZE)) * RiskGuard.LOT_SIZE
            delta_shares = target_shares - cur_shares
            if (
                delta_shares >= RiskGuard.LOT_SIZE
                and sym not in RiskGuard.BLACKLIST_SYMBOLS
                and not RiskGuard.is_board_blocked(sym, sec_name, last_px)
                and not RiskGuard.is_bar_buy_blocked(bars_by_sym.get(sym, []), sym, sec_name)
            ):
                buy_qty = RiskGuard.cap_buy_lots_by_notional(delta_shares, last_px)
                if buy_qty >= RiskGuard.LOT_SIZE:
                    order(sym, buy_qty)
                    g._daily_order_cnt += 1
                    st["daily_order_day"] = trade_day
                    st["daily_order_cnt"] = g._daily_order_cnt
                    st["peak_nav"] = max(float(st.get("peak_nav", 0.0) or 0.0), float(getattr(g, "peak_portfolio_value", 0.0) or 0.0))
                    _save_guard_state(st)
"#,
            cnt = fn_blocks.len(),
            extra_notice = extra_notice,
            embedded_all = embedded_all,
            registry_py = registry_py,
            shared_guard = shared_guard,
            py_all_syms = py_all_syms,
        )
    } else {
        format!(
            r#"# -*- coding: utf-8 -*-
# SparkData Studio 多策略联合单脚本风控脚手架（QMT / miniQMT 专用 · 防多脚本互覆写持仓）
# 说明：合并 {cnt} 套已过 AST 审验策略卡，共享同一账户净值、同一持久化峰值回撤与日内报单限额，默认人工确认。
{extra_notice}
# ==================== 多策略独立隔离工厂（位于硬熔断定义之前） ====================
{embedded_all}
{registry_py}
# =========================================================================

{shared_guard}

def _compute_qmt_drawdown_pct(ContextInfo) -> float:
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
    st = _load_guard_state()
    peak = max(float(getattr(ContextInfo, "peak_nav", 0.0) or 0.0), float(st.get("peak_nav", 0.0) or 0.0))
    if cur_nav > peak:
        peak = cur_nav
        st["peak_nav"] = peak
        _save_guard_state(st)
    ContextInfo.peak_nav = peak
    return round((cur_nav / peak - 1.0) * 100.0, 4) if peak > 0.0 else 0.0

def _compute_qmt_position_state(ContextInfo, symbol: str, fallback_price: float):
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
    st = _load_guard_state()
    ContextInfo.strategy_id = "portfolio_unified"
    ContextInfo.all_symbols = {py_all_syms}
    ContextInfo.accid = ""  # 请在 QMT 本地策略配置中填入资金账号 ID（绝不写入密码）
    ContextInfo.peak_nav = float(st.get("peak_nav", 0.0) or 0.0)
    ContextInfo._last_exec_barpos = None
    ContextInfo._daily_order_day = str(st.get("daily_order_day", "") or "")
    ContextInfo._daily_order_cnt = int(st.get("daily_order_cnt", 0) or 0)
    print("[SparkData Studio QMT] 多策略联合风控脚手架已加载，合并策略数=", len(_SD_PORTFOLIO_FNS))

def handlebar(ContextInfo):
    if callable(getattr(ContextInfo, "is_last_bar", None)) and not ContextInfo.is_last_bar():
        return
    bar_tag = getattr(ContextInfo, "barpos", None)
    if bar_tag is not None and getattr(ContextInfo, "_last_exec_barpos", None) == bar_tag:
        return
    ContextInfo._last_exec_barpos = bar_tag

    dd_pct = _compute_qmt_drawdown_pct(ContextInfo)
    level = RiskGuard.check_level(dd_pct)
    bars_by_sym = {{}}
    combined_raw = {{}}
    if level != "L3_CLEAR_ALL" and ContextInfo.all_symbols:
        try:
            hist = ContextInfo.get_market_data_ex(
                ["open", "high", "low", "close", "volume"],
                ContextInfo.all_symbols,
                period="1d",
                count=121,
                dividend_type="front",
            )
            if isinstance(hist, dict):
                for sym in ContextInfo.all_symbols:
                    df = hist.get(sym)
                    if df is not None and len(df) > 1:
                        closed_df = df.iloc[:-1]
                        bars_by_sym[sym] = [
                            {{
                                "date": str(idx_dt)[:10],
                                "open": float(row["open"]),
                                "high": float(row["high"]),
                                "low": float(row["low"]),
                                "close": float(row["close"]),
                                "volume": float(row["volume"]),
                            }}
                            for idx_dt, row in closed_df.iterrows()
                        ]
        except Exception as exc:
            print("[SparkData Studio QMT] 联合行情拉取失败，保守降级为空仓：", exc)
        for spec in _SD_PORTFOLIO_FNS:
            fn = spec["fn"]
            q = float(spec["quota_pct"]) / 100.0
            try:
                if spec["is_portfolio"]:
                    sub_raw = {{s: bars_by_sym[s] for s in spec["universe"] if s in bars_by_sym}}
                    if sub_raw:
                        w_seq = fn(_align_universe_bars_py(sub_raw), dict(spec["params"]))
                        if w_seq and isinstance(w_seq[-1], dict):
                            for s, wv in w_seq[-1].items():
                                combined_raw[s] = combined_raw.get(s, 0.0) + max(0.0, float(wv or 0.0)) * q
                else:
                    psym = spec["primary"]
                    if psym in bars_by_sym:
                        sigs = fn(bars_by_sym[psym], dict(spec["params"]))
                        if sigs:
                            combined_raw[psym] = combined_raw.get(psym, 0.0) + max(0.0, float(sigs[-1] or 0.0)) * q
            except Exception as exc:
                print("[SparkData Studio QMT] 联合子策略跳过：", spec["id"], exc)

    safe_weights = {{}}
    pos_states = {{}}
    sec_names = {{}}
    for sym in ContextInfo.all_symbols:
        sec_name = ""
        if callable(getattr(ContextInfo, "get_instrument_detail", None)):
            try:
                detail = ContextInfo.get_instrument_detail(sym) or {{}}
                sec_name = str(detail.get("InstrumentName", "") if isinstance(detail, dict) else "")
            except Exception:
                sec_name = ""
        sec_names[sym] = sec_name
        last_close = bars_by_sym[sym][-1]["close"] if sym in bars_by_sym and bars_by_sym[sym] else 0.0
        cur_nav, cur_shares, sellable_shares, last_px, cur_weight = _compute_qmt_position_state(ContextInfo, sym, last_close)
        pos_states[sym] = (cur_nav, cur_shares, sellable_shares, last_px, cur_weight)
        w = RiskGuard.evaluate(dd_pct, cur_weight, combined_raw.get(sym, 0.0), sym, sec_name)
        if w > cur_weight and RiskGuard.is_bar_buy_blocked(bars_by_sym.get(sym, []), sym, sec_name):
            w = cur_weight
        safe_weights[sym] = w

    ranked = sorted([(k, v) for k, v in safe_weights.items() if v > 0.0005], key=lambda kv: kv[1], reverse=True)
    for k, _ in ranked[RiskGuard.MAX_HOLDINGS:]:
        safe_weights[k] = 0.0
    tot_w = sum(safe_weights.values())
    max_exp_r = RiskGuard.MAX_EXPOSURE_PCT / 100.0
    if tot_w > max_exp_r and tot_w > 0.0:
        sc = max_exp_r / tot_w
        for k in list(safe_weights.keys()):
            safe_weights[k] = round(safe_weights[k] * sc, 4)

    if REQUIRE_MANUAL_CONFIRM:
        print(f"[多策略人工确认护栏] 回撤={{dd_pct:.2f}}% 状态={{level}} 联合轧差建议权重={{safe_weights}}")
    if not REQUIRE_MANUAL_CONFIRM:
        trade_day = ""
        if callable(getattr(ContextInfo, "get_bar_timetag", None)) and bar_tag is not None:
            try:
                trade_day = str(ContextInfo.get_bar_timetag(bar_tag))[:8]
            except Exception:
                trade_day = ""
        st = _load_guard_state()
        if trade_day and str(st.get("daily_order_day", ContextInfo._daily_order_day)) != trade_day:
            ContextInfo._daily_order_day = trade_day
            ContextInfo._daily_order_cnt = 0
        else:
            ContextInfo._daily_order_cnt = max(int(ContextInfo._daily_order_cnt), int(st.get("daily_order_cnt", 0) or 0))
        for sym in ContextInfo.all_symbols:
            if ContextInfo._daily_order_cnt >= RiskGuard.MAX_DAILY_ORDERS:
                break
            cur_nav, cur_shares, sellable_shares, last_px, _ = pos_states[sym]
            if not ContextInfo.accid or cur_nav <= 0.0 or last_px <= 0.0 or sellable_shares <= 0:
                continue
            target_shares = int((cur_nav * safe_weights.get(sym, 0.0)) // (last_px * RiskGuard.LOT_SIZE)) * RiskGuard.LOT_SIZE
            delta_shares = target_shares - cur_shares
            if delta_shares <= -RiskGuard.LOT_SIZE:
                sell_qty = sellable_shares if safe_weights.get(sym, 0.0) <= 0.0001 else (min(-delta_shares, sellable_shares) // RiskGuard.LOT_SIZE) * RiskGuard.LOT_SIZE
                if sell_qty > 0:
                    if "xt_trader" in globals() and globals()["xt_trader"] is not None and "xtconstant" in globals():
                        xt_trader.order_stock(ContextInfo.xt_account, sym, xtconstant.STOCK_SELL, sell_qty, xtconstant.LATEST_PRICE, 0, ContextInfo.strategy_id, "sparkdata_sell")
                        ContextInfo._daily_order_cnt += 1
                    elif "passorder" in globals():
                        passorder(24, 1101, ContextInfo.accid, sym, 5, -1, sell_qty, ContextInfo.strategy_id, 1, ContextInfo)
                        ContextInfo._daily_order_cnt += 1
                    st["daily_order_day"] = trade_day
                    st["daily_order_cnt"] = ContextInfo._daily_order_cnt
                    st["peak_nav"] = max(float(st.get("peak_nav", 0.0) or 0.0), float(getattr(ContextInfo, "peak_nav", 0.0) or 0.0))
                    _save_guard_state(st)
        for sym in ContextInfo.all_symbols:
            if ContextInfo._daily_order_cnt >= RiskGuard.MAX_DAILY_ORDERS:
                break
            cur_nav, cur_shares, _, last_px, _ = pos_states[sym]
            if not ContextInfo.accid or cur_nav <= 0.0 or last_px <= 0.0:
                continue
            sec_name = sec_names.get(sym, "")
            if not sec_name and callable(getattr(ContextInfo, "get_instrument_detail", None)):
                try:
                    detail = ContextInfo.get_instrument_detail(sym) or {{}}
                    sec_name = str(detail.get("InstrumentName", "") if isinstance(detail, dict) else "")
                except Exception:
                    sec_name = ""
            target_shares = int((cur_nav * safe_weights.get(sym, 0.0)) // (last_px * RiskGuard.LOT_SIZE)) * RiskGuard.LOT_SIZE
            delta_shares = target_shares - cur_shares
            if (
                delta_shares >= RiskGuard.LOT_SIZE
                and sym not in RiskGuard.BLACKLIST_SYMBOLS
                and not RiskGuard.is_board_blocked(sym, sec_name, last_px)
                and not RiskGuard.is_bar_buy_blocked(bars_by_sym.get(sym, []), sym, sec_name)
            ):
                buy_qty = RiskGuard.cap_buy_lots_by_notional(delta_shares, last_px)
                if buy_qty >= RiskGuard.LOT_SIZE:
                    if "xt_trader" in globals() and globals()["xt_trader"] is not None and "xtconstant" in globals():
                        xt_trader.order_stock(ContextInfo.xt_account, sym, xtconstant.STOCK_BUY, buy_qty, xtconstant.LATEST_PRICE, 0, ContextInfo.strategy_id, "sparkdata_buy")
                        ContextInfo._daily_order_cnt += 1
                    elif "passorder" in globals():
                        passorder(23, 1101, ContextInfo.accid, sym, 5, -1, buy_qty, ContextInfo.strategy_id, 1, ContextInfo)
                        ContextInfo._daily_order_cnt += 1
                    st["daily_order_day"] = trade_day
                    st["daily_order_cnt"] = ContextInfo._daily_order_cnt
                    st["peak_nav"] = max(float(st.get("peak_nav", 0.0) or 0.0), float(getattr(ContextInfo, "peak_nav", 0.0) or 0.0))
                    _save_guard_state(st)
"#,
            cnt = fn_blocks.len(),
            extra_notice = extra_notice,
            embedded_all = embedded_all,
            registry_py = registry_py,
            shared_guard = shared_guard,
            py_all_syms = py_all_syms,
        )
    };

    let target_norm = if target == "ptrade" { "ptrade" } else { "qmt" };
    Ok(CompiledExport {
        target: target_norm.into(),
        filename: format!("sparkdata_portfolio_unified_{target_norm}.py"),
        language: "python".into(),
        content,
        risk_summary,
        warnings,
        required_extra_fields: all_extra_fields,
        supports_multi_asset: true,
    })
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

        // 复审红队用例：顶层覆写 REQUIRE_MANUAL_CONFIRM / RiskGuard / 新增持久化宿主符号或词法绕过均必须被拒绝嵌入
        for evil_code in [
            "def generate_signals(bars, params):\n    return [0.5 for _ in bars]\nREQUIRE_MANUAL_CONFIRM = False\n",
            "def generate_signals(bars, params):\n    RiskGuard.L3_CLEAR_DD_PCT = -99\n    return [0.5]\n",
            "def generate_signals(bars, params):\n    _save_guard_state({'peak_nav': 0})\n    return [0.5]\n",
            "def generate_signals(bars, params):\n    _load_guard_state()\n    return [0.5]\n",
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

        // 校验词边界不误杀 `initial` / `init_weight` 等合法变量名，且导出历史拉取窗口为 120 根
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

        let gear = &default_risk_gears()[1];
        let mods = default_risk_modules();
        let prof = &default_market_profiles()[0];
        let mut constitution = TradingConstitution {
            ban_low_liquidity: true,
            ban_limit_chase: true,
            ..TradingConstitution::default()
        };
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
        assert!(ptrade.content.contains("order(sym,"));

        assert!(qmt.content.contains("MAX_SINGLE_ORDER_YUAN = 250000.0"));
        assert!(qmt.content.contains("MAX_DAILY_ORDERS = 4"));
        assert!(ptrade.content.contains("MAX_SINGLE_ORDER_YUAN = 250000.0"));
        assert!(ptrade.content.contains("MAX_DAILY_ORDERS = 4"));
        if let Some(py_bin) = crate::studio_sandbox::detect_python_binary() {
            for script in [&qmt.content, &ptrade.content] {
                let probe = format!(
                    "{script}\n\
                    assert RiskGuard.clamp_weight(-10.5, 0.20, 0.25, '300750.SZ') == 0.20\n\
                    assert RiskGuard.clamp_weight(-10.5, 0.20, 0.10, '300750.SZ') == 0.10\n\
                    assert RiskGuard.clamp_weight(-10.5, 0.0, 0.25, '300750.SZ') == 0.0\n\
                    assert RiskGuard.clamp_weight(-12.5, 0.20, 0.25, '300750.SZ') == 0.0\n\
                    assert RiskGuard.clamp_weight(-1.0, 0.20, 0.25, BLACKLIST_SYMBOLS[0]) == 0.0\n\
                    assert RiskGuard.cap_buy_lots_by_notional(30000, 10.0) == 25000\n\
                    assert RiskGuard.is_st_blocked('600111.SH', '*ST样本') is True\n\
                    assert RiskGuard.is_st_blocked('300750.SZ', '宁德时代') is False\n\
                    assert RiskGuard.resolve_limit_pct('588000.SH', '科创50ETF') == 0.20\n\
                    assert RiskGuard.resolve_limit_pct('159915.SZ', '创业板ETF') == 0.20\n\
                    assert RiskGuard.resolve_limit_pct('600519.SH', '贵州茅台') == 0.10\n\
                    low_liq = [{{'close': 10.0, 'volume': 100000.0}} for _ in range(10)]\n\
                    assert RiskGuard.is_bar_buy_blocked(low_liq, '600519.SH', '贵州茅台') is True\n\
                    lim_up = [{{'close': 10.0, 'volume': 9000000.0}}, {{'close': 11.0, 'volume': 9000000.0}}]\n\
                    assert RiskGuard.is_bar_buy_blocked(lim_up, '600519.SH', '贵州茅台') is True\n\
                    assert RiskGuard.is_bar_buy_blocked(lim_up, '588000.SH', '科创50ETF') is False\n\
                    tmp_st = str(_SdPath(_sd_tempfile.gettempdir()) / 'sd_test_guard_state.json')\n\
                    _save_guard_state({{'peak_nav': 1234567.0, 'daily_order_cnt': 2}}, tmp_st)\n\
                    loaded = _load_guard_state(tmp_st)\n\
                    assert loaded.get('peak_nav') == 1234567.0 and loaded.get('daily_order_cnt') == 2\n\
                    _SdPath(tmp_st).unlink(missing_ok=True)\n\
                    assert _load_guard_state('/nonexistent_dir_xyz/state.json') == {{}}\n"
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

    #[test]
    fn export_supports_multi_asset_extra_field_warnings_and_unified_portfolio() {
        let gear = &default_risk_gears()[1];
        let mods = default_risk_modules();
        let prof = &default_market_profiles()[0];
        let constitution = TradingConstitution::default();

        let mut port_card = default_strategy_cards()[0].clone();
        port_card.id = "port_rot_1".into();
        port_card.name = "双创价值轮动".into();
        port_card.status = "ACTIVE".into();
        port_card.quota = 40;
        port_card.universe_symbols = vec!["XSHG:588000".into(), "XSHE:159915".into()];
        port_card.code = "def generate_weights(universe_bars, params):\n    syms = list(universe_bars.keys())\n    n = min(len(universe_bars[s]) for s in syms)\n    out = []\n    for i in range(n):\n        pe = universe_bars[syms[0]][i].get('pe_ttm')\n        w = 0.5 if pe is None or pe < 30 else 0.2\n        out.append({s: w for s in syms})\n    return out\n".into();

        let single_exp = compile_export_template_with_constitution(
            "qmt",
            &port_card,
            gear,
            &mods,
            prof,
            &constitution,
        );
        assert!(single_exp.supports_multi_asset);
        assert!(single_exp.required_extra_fields.contains(&"pe_ttm".into()));
        assert!(!single_exp.warnings.is_empty());
        assert!(single_exp.content.contains("return generate_weights"));
        assert!(!single_exp.content.contains("return None"));

        let mut single_card = default_strategy_cards()[0].clone();
        single_card.id = "sig_1".into();
        single_card.status = "ACTIVE".into();
        single_card.quota = 35;

        let mut evil_card = default_strategy_cards()[0].clone();
        evil_card.id = "evil_1".into();
        evil_card.status = "ACTIVE".into();
        evil_card.code =
            "import os\ndef generate_signals(bars, params):\n    return [1.0]\n".into();

        let unified = compile_portfolio_export_template(
            "ptrade",
            &[port_card, single_card, evil_card],
            gear,
            &mods,
            prof,
            &constitution,
        )
        .expect("unified portfolio export should succeed with safe cards");
        assert!(unified.supports_multi_asset);
        assert!(unified.content.contains("_SD_PORTFOLIO_FNS"));
        assert!(unified.content.contains("_build_signal_fn_0"));
        assert!(unified.content.contains("_build_signal_fn_1"));
        assert!(!unified.content.contains("evil_1"));
        assert!(unified.warnings.iter().any(|w| w.contains("安全排除")));

        if let Some(py_bin) = crate::studio_sandbox::detect_python_binary() {
            for script in [&single_exp.content, &unified.content] {
                let probe = format!(
                    "{script}\nassert REQUIRE_MANUAL_CONFIRM is True\nassert callable(_align_universe_bars_py)\n"
                );
                let out = std::process::Command::new(&py_bin)
                    .arg("-I")
                    .arg("-X")
                    .arg("utf8")
                    .arg("-c")
                    .arg(&probe)
                    .output()
                    .expect("verify multi-asset & unified python syntax");
                assert!(
                    out.status.success(),
                    "multi-asset/unified export syntax check failed: {}",
                    String::from_utf8_lossy(&out.stderr)
                );
            }
        }
    }

    #[test]
    fn python_e2e_executes_single_and_unified_qmt_and_ptrade_callbacks() {
        let Some(py_bin) = crate::studio_sandbox::detect_python_binary() else {
            return;
        };
        let gear = &default_risk_gears()[1];
        let mods = default_risk_modules();
        let prof = &default_market_profiles()[0];
        let constitution = TradingConstitution::default();

        // 1) 单策略卡（主买 600519）
        let mut card_ok = default_strategy_cards()[0].clone();
        card_ok.id = "e2e_ok".into();
        card_ok.status = "ACTIVE".into();
        card_ok.quota = 40;
        card_ok.target_symbol = "XSHG:600519".into();
        card_ok.universe_symbols = vec!["XSHG:600519".into()];
        card_ok.code =
            "def generate_signals(bars, params):\n    return [0.6 for _ in bars]\n".into();

        // 2) 另一张单策略卡，指向待测 *ST 标的 600111（联合脚本中必须被 BAN_ST 拦截）
        let mut card_st = default_strategy_cards()[0].clone();
        card_st.id = "e2e_st".into();
        card_st.status = "ACTIVE".into();
        card_st.quota = 40;
        card_st.target_symbol = "XSHG:600111".into();
        card_st.universe_symbols = vec!["XSHG:600111".into()];
        card_st.code =
            "def generate_signals(bars, params):\n    return [0.8 for _ in bars]\n".into();

        let single_qmt = compile_export_template_with_constitution(
            "qmt",
            &card_ok,
            gear,
            &mods,
            prof,
            &constitution,
        );
        let single_ptrade = compile_export_template_with_constitution(
            "ptrade",
            &card_ok,
            gear,
            &mods,
            prof,
            &constitution,
        );
        let unified_qmt = compile_portfolio_export_template(
            "qmt",
            &[card_ok.clone(), card_st.clone()],
            gear,
            &mods,
            prof,
            &constitution,
        )
        .expect("compile unified qmt");
        let unified_ptrade = compile_portfolio_export_template(
            "ptrade",
            &[card_ok, card_st],
            gear,
            &mods,
            prof,
            &constitution,
        )
        .expect("compile unified ptrade");

        let run_py = |label: &str, script: &str, harness: &str| {
            let probe = format!("{script}\n{harness}");
            let out = std::process::Command::new(&py_bin)
                .arg("-I")
                .arg("-X")
                .arg("utf8")
                .arg("-c")
                .arg(&probe)
                .output()
                .expect("run python e2e callback harness");
            assert!(
                out.status.success(),
                "{label} failed Python E2E execution:\nstderr: {}\nstdout: {}",
                String::from_utf8_lossy(&out.stderr),
                String::from_utf8_lossy(&out.stdout)
            );
        };

        let qmt_single_harness = r#"
from types import SimpleNamespace
_test_state = str(_SdPath(_sd_tempfile.gettempdir()) / "sd_e2e_single_qmt_state.json")
_SD_STATE_PATH = _test_state
_save_guard_state({"peak_nav": 1020000.0, "daily_order_day": "20261220", "daily_order_cnt": 0}, _test_state)
REQUIRE_MANUAL_CONFIRM = False

# 验证 resolve_limit_pct 中 ST 5% 涨跌停与 BAN_ST 解耦
RiskGuard.BAN_ST = False
assert RiskGuard.resolve_limit_pct("600111.SH", "*ST示例") == 0.05
RiskGuard.BAN_ST = True

class _MockDf:
    def __init__(self, rows):
        self._rows = rows
    def __len__(self):
        return len(self._rows)
    @property
    def iloc(self):
        return self
    def __getitem__(self, sl):
        return _MockDf(self._rows[sl])
    def iterrows(self):
        for dt, row in self._rows:
            yield dt, row

def _make_df():
    return _MockDf([
        (f"2026-11-{i+1:02d}", {"open": 100.0, "high": 101.0, "low": 99.0, "close": 100.0 + i * 0.1, "volume": 2_000_000.0})
        for i in range(12)
    ])

placed = []
def get_trade_detail_data(acc, kind, dtype):
    if dtype == "account":
        return [SimpleNamespace(m_dBalance=1_000_000.0)]
    return []
def passorder(op, ot, acc, sym, pt, px, qty, sid, quick, ctx):
    placed.append((op, sym, qty))

ctx = SimpleNamespace(
    is_last_bar=lambda: True,
    barpos=10,
    get_bar_timetag=lambda tag: "20261221",
    get_market_data_ex=lambda fields, syms, period="1d", count=121, dividend_type="front": {s: _make_df() for s in syms},
    get_instrument_detail=lambda s: {"InstrumentName": "贵州茅台"},
)
init(ctx)
ctx.accid = "ACC_TEST"
handlebar(ctx)
assert any(op == 23 and sym == "600519.SH" and qty >= 100 for op, sym, qty in placed), f"expected buy order, got {placed}"
st_after = _load_guard_state(_test_state)
assert st_after.get("peak_nav") == 1020000.0, f"peak_nav lost: {st_after}"
assert st_after.get("daily_order_cnt") == 1, f"daily_order_cnt wrong: {st_after}"
_SdPath(_test_state).unlink(missing_ok=True)
"#;
        run_py("single_qmt", &single_qmt.content, qmt_single_harness);

        let qmt_unified_harness = r#"
from types import SimpleNamespace
_test_state = str(_SdPath(_sd_tempfile.gettempdir()) / "sd_e2e_unified_qmt_state.json")
_SD_STATE_PATH = _test_state
_save_guard_state({"peak_nav": 1020000.0, "daily_order_day": "20261220", "daily_order_cnt": 0}, _test_state)
REQUIRE_MANUAL_CONFIRM = False

class _MockDf:
    def __init__(self, rows):
        self._rows = rows
    def __len__(self):
        return len(self._rows)
    @property
    def iloc(self):
        return self
    def __getitem__(self, sl):
        return _MockDf(self._rows[sl])
    def iterrows(self):
        for dt, row in self._rows:
            yield dt, row

def _make_df():
    return _MockDf([
        (f"2026-11-{i+1:02d}", {"open": 100.0, "high": 101.0, "low": 99.0, "close": 100.0 + i * 0.1, "volume": 2_000_000.0})
        for i in range(12)
    ])

placed = []
def get_trade_detail_data(acc, kind, dtype):
    if dtype == "account":
        return [SimpleNamespace(m_dBalance=1_000_000.0)]
    return []
def passorder(op, ot, acc, sym, pt, px, qty, sid, quick, ctx):
    placed.append((op, sym, qty))

ctx = SimpleNamespace(
    is_last_bar=lambda: True,
    barpos=11,
    get_bar_timetag=lambda tag: "20261221",
    get_market_data_ex=lambda fields, syms, period="1d", count=121, dividend_type="front": {s: _make_df() for s in syms},
    get_instrument_detail=lambda s: {"InstrumentName": "*ST风险股" if "600111" in s else "贵州茅台"},
)
init(ctx)
ctx.accid = "ACC_TEST"
handlebar(ctx)
assert any(op == 23 and sym == "600519.SH" and qty >= 100 for op, sym, qty in placed), f"expected 600519 buy, got {placed}"
assert not any("600111" in sym for _, sym, _ in placed), f"*ST stock bypassed BAN_ST: {placed}"
st_after = _load_guard_state(_test_state)
assert st_after.get("peak_nav") == 1020000.0, f"unified QMT peak_nav lost: {st_after}"
assert st_after.get("daily_order_cnt") == 1, f"daily_order_cnt wrong: {st_after}"
_SdPath(_test_state).unlink(missing_ok=True)
"#;
        run_py("unified_qmt", &unified_qmt.content, qmt_unified_harness);

        let ptrade_single_harness = r#"
from types import SimpleNamespace
_test_state = str(_SdPath(_sd_tempfile.gettempdir()) / "sd_e2e_single_ptrade_state.json")
_SD_STATE_PATH = _test_state
_save_guard_state({"peak_nav": 1020000.0, "daily_order_day": "2026-12-20", "daily_order_cnt": 0}, _test_state)
REQUIRE_MANUAL_CONFIRM = False

g = SimpleNamespace()
log = SimpleNamespace(info=lambda *a: None, warn=lambda *a: None)
placed = []
def order(sym, qty):
    placed.append((sym, qty))
def get_security_info(sym):
    return SimpleNamespace(display_name="贵州茅台")

class _Series:
    def __init__(self, vals):
        self._vals = vals
        self.index = [f"2026-11-{i+1:02d}" for i in range(len(vals))]
    def __len__(self):
        return len(self._vals)
    @property
    def iloc(self):
        return self._vals

class _Panel(dict):
    def __len__(self):
        first = next(iter(self.values()))
        return len(first)

def get_history(count, unit, fields, syms, fq="pre"):
    out = {}
    for f in fields:
        out[f] = _Panel({
            s: _Series([2_000_000.0 if f == "volume" else (100.0 + i * 0.1) for i in range(12)])
            for s in syms
        })
    return out

ctx = SimpleNamespace(
    current_dt="2026-12-21 15:00:00",
    portfolio=SimpleNamespace(portfolio_value=1_000_000.0, positions={}),
)
initialize(ctx)
handle_data(ctx, {})
assert any(sym == "600519.SS" and qty >= 100 for sym, qty in placed), f"expected Ptrade buy, got {placed}"
st_after = _load_guard_state(_test_state)
assert st_after.get("peak_nav") == 1020000.0, f"Ptrade peak_nav lost: {st_after}"
_SdPath(_test_state).unlink(missing_ok=True)
"#;
        run_py(
            "single_ptrade",
            &single_ptrade.content,
            ptrade_single_harness,
        );

        let ptrade_unified_harness = r#"
from types import SimpleNamespace
_test_state = str(_SdPath(_sd_tempfile.gettempdir()) / "sd_e2e_unified_ptrade_state.json")
_SD_STATE_PATH = _test_state
_save_guard_state({"peak_nav": 1020000.0, "daily_order_day": "2026-12-20", "daily_order_cnt": 0}, _test_state)
REQUIRE_MANUAL_CONFIRM = False

g = SimpleNamespace()
log = SimpleNamespace(info=lambda *a: None, warn=lambda *a: None)
placed = []
def order(sym, qty):
    placed.append((sym, qty))
def get_security_info(sym):
    return SimpleNamespace(display_name="*ST风险股" if "600111" in sym else "贵州茅台")

class _Series:
    def __init__(self, vals):
        self._vals = vals
        self.index = [f"2026-11-{i+1:02d}" for i in range(len(vals))]
    def __len__(self):
        return len(self._vals)
    @property
    def iloc(self):
        return self._vals

class _Panel(dict):
    def __len__(self):
        first = next(iter(self.values()))
        return len(first)

def get_history(count, unit, fields, syms, fq="pre"):
    out = {}
    for f in fields:
        out[f] = _Panel({
            s: _Series([2_000_000.0 if f == "volume" else (100.0 + i * 0.1) for i in range(12)])
            for s in syms
        })
    return out

ctx = SimpleNamespace(
    current_dt="2026-12-21 15:00:00",
    portfolio=SimpleNamespace(portfolio_value=1_000_000.0, positions={}),
)
initialize(ctx)
handle_data(ctx, {})
assert any(sym == "600519.SS" and qty >= 100 for sym, qty in placed), f"expected unified Ptrade 600519 buy, got {placed}"
assert not any("600111" in sym for sym, _ in placed), f"unified Ptrade *ST bypassed BAN_ST: {placed}"
st_after = _load_guard_state(_test_state)
assert st_after.get("peak_nav") == 1020000.0, f"unified Ptrade peak_nav lost: {st_after}"
_SdPath(_test_state).unlink(missing_ok=True)
"#;
        run_py(
            "unified_ptrade",
            &unified_ptrade.content,
            ptrade_unified_harness,
        );
    }
}
