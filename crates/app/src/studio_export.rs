use crate::studio_models::{MarketProfile, RiskGearConfig, RiskModule, StrategyCard};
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
    serde_json::to_string(items).unwrap_or_else(|_| "[]".into())
}

/// 导出脚手架宿主的保留顶层标识符（按词边界校验，绝不误杀 `initial` / `init_weight` 等合法变量名）。
const EXPORT_RESERVED_IDENTIFIERS: &[&str] = &[
    "REQUIRE_MANUAL_CONFIRM",
    "RiskGuard",
    "handle_data",
    "handlebar",
    "initialize",
    "init",
    "_compute_real_drawdown_pct",
    "_compute_qmt_drawdown_pct",
    "check_circuit_breaker",
    "_build_isolated_signal_fn",
    "_SD_SIGNAL_FN",
    "g",
];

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
pub fn compile_export_template(
    target: &str,
    strategy: &StrategyCard,
    gear: &RiskGearConfig,
    modules: &[RiskModule],
    profile: &MarketProfile,
) -> CompiledExport {
    let active_mods: Vec<String> = modules
        .iter()
        .filter(|m| m.enabled)
        .map(|m| sanitize_py_comment(&m.name))
        .collect();
    let risk_summary = format!(
        "风控档位：{}（净敞口顶额 {}% · 单标上限 {}% · L1/L2/L3 熔断 {:.0}%/{:.0}%/{:.0}% · 启用 {} 道防线）",
        gear.name,
        gear.max_exposure_pct,
        gear.single_cap_pct,
        gear.l1_dd_pct,
        gear.l2_dd_pct,
        gear.l3_dd_pct,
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
        "# 提示：当前卡为多标的轮动契约（generate_weights），请按标的池分别拉取 120 根历史日线构造 universe_bars 后再计算权重\n"
    } else {
        ""
    };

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

class RiskGuard:
    """由 SparkData Studio 风控中心硬编码编译（置于策略函数之后以防覆写），严禁在无保护下删改熔断阈值。"""
    GEAR_NAME = {py_gear}
    MAX_EXPOSURE_PCT = {max_exp}
    SINGLE_CAP_PCT = {single_cap}
    L1_HALVE_DD_PCT = {l1}
    L2_NO_NEW_DD_PCT = {l2}
    L3_CLEAR_DD_PCT = {l3}
    LOT_SIZE = {lot}
    T_PLUS_ONE = {t1}
    ACTIVE_DEFENSES = {py_defenses}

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
    def clamp_weight(cls, drawdown_pct: float, raw_weight: float) -> float:
        level = cls.check_circuit_breaker(drawdown_pct)
        if level == "L3_CLEAR_ALL":
            return 0.0
        capped = max(0.0, min(raw_weight, cls.SINGLE_CAP_PCT / 100.0, cls.MAX_EXPOSURE_PCT / 100.0))
        if level == "L2_BLOCK_NEW_BUY":
            return 0.0
        if level == "L1_HALVE_EXPOSURE":
            return round(capped * 0.5, 4)
        return round(capped, 4)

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

def initialize(context):
    g.strategy_id = {py_sid}
    g.quota_pct = {quota}
    g.target_symbol = "510300.SS"  # 请按个人交易标的池自行核对修改
    g.peak_portfolio_value = 0.0
    g.strategy_params = {{"lookback": 20, "stop_loss": 0.08}}
    log.info("SparkData Studio Ptrade 风控脚手架已加载：" + RiskGuard.GEAR_NAME)

def handle_data(context, data):
    dd_pct = _compute_real_drawdown_pct(context)
    level = RiskGuard.check_circuit_breaker(dd_pct)
    if level == "L3_CLEAR_ALL":
        log.warn(f"触发 L3 绝对回撤熔断（当前回撤 {{dd_pct:.2f}}% <= {{RiskGuard.L3_CLEAR_DD_PCT}}%），终止开仓并提示清仓避险")
        return

    raw_weight = 0.0
    if {has_single_fn} and _SD_SIGNAL_FN is not None:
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
            sigs = _SD_SIGNAL_FN(bars, dict(g.strategy_params))
            if sigs:
                raw_weight = float(sigs[-1]) * (g.quota_pct / 100.0)

    safe_weight = RiskGuard.clamp_weight(dd_pct, raw_weight)
    if REQUIRE_MANUAL_CONFIRM:
        log.info(
            f"[人工确认护栏] 档位={{RiskGuard.GEAR_NAME}} 回撤={{dd_pct:.2f}}% 状态={{level}} "
            f"原始信号={{raw_weight:.2%}} 风控后建议权重={{safe_weight:.2%}}"
        )
"#,
                name = safe_name,
                dna = safe_dna,
                py_gear = py_gear,
                max_exp = gear.max_exposure_pct,
                single_cap = gear.single_cap_pct,
                l1 = gear.l1_dd_pct,
                l2 = gear.l2_dd_pct,
                l3 = gear.l3_dd_pct,
                lot = profile.lot_size,
                t1 = if profile.t_plus_one { "True" } else { "False" },
                py_defenses = py_defenses,
                portfolio_notice = portfolio_notice,
                embedded_code = embedded_code,
                py_sid = py_sid,
                quota = strategy.quota,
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
                    "prompt_dna": strategy.prompt_dna,
                    "quota_pct": strategy.quota,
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
                    "single_cap_pct": gear.single_cap_pct,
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

class RiskGuard:
    """硬编码风控保险丝（置于策略函数之后以防覆写，由 SparkData Studio 风控中心编译）"""
    GEAR_NAME = {py_gear}
    MAX_EXPOSURE_PCT = {max_exp}
    SINGLE_CAP_PCT = {single_cap}
    L1_HALVE_DD_PCT = {l1}
    L2_NO_NEW_DD_PCT = {l2}
    L3_CLEAR_DD_PCT = {l3}
    LOT_SIZE = {lot}
    T_PLUS_ONE = {t1}
    ACTIVE_DEFENSES = {py_defenses}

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
    def evaluate(cls, drawdown_pct: float, target_weight: float) -> float:
        if drawdown_pct <= cls.L3_CLEAR_DD_PCT:
            return 0.0
        if drawdown_pct <= cls.L2_NO_NEW_DD_PCT:
            return 0.0
        capped = max(0.0, min(target_weight, cls.SINGLE_CAP_PCT / 100.0, cls.MAX_EXPOSURE_PCT / 100.0))
        if drawdown_pct <= cls.L1_HALVE_DD_PCT:
            return round(capped * 0.5, 4)
        return round(capped, 4)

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

def init(ContextInfo):
    ContextInfo.strategy_id = {py_sid}
    ContextInfo.quota_pct = {quota}
    ContextInfo.target_symbol = "510300.SH"  # 请按个人交易标的池自行核对修改
    ContextInfo.accid = ""  # 请在 QMT 本地策略配置中填入资金账号 ID（绝不写入密码）
    ContextInfo.peak_nav = 0.0
    ContextInfo.strategy_params = {{"lookback": 20, "stop_loss": 0.08}}
    print("[SparkData Studio QMT] 已加载硬熔断风控脚手架：", RiskGuard.GEAR_NAME, RiskGuard.ACTIVE_DEFENSES)

def handlebar(ContextInfo):
    dd_pct = _compute_qmt_drawdown_pct(ContextInfo)
    level = RiskGuard.check_level(dd_pct)
    raw_weight = 0.0

    if {has_single_fn} and _SD_SIGNAL_FN is not None:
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
                # 排除尚未收盘的最后一根当前 Bar，严格取历史已收盘切片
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
                sigs = _SD_SIGNAL_FN(bars, dict(ContextInfo.strategy_params))
                if sigs:
                    raw_weight = float(sigs[-1]) * (ContextInfo.quota_pct / 100.0)
        except Exception as exc:
            print("[SparkData Studio QMT] 读取历史 K 线失败，保守降级为 0 仓位：", exc)
            raw_weight = 0.0

    safe_weight = RiskGuard.evaluate(drawdown_pct=dd_pct, target_weight=raw_weight)
    if REQUIRE_MANUAL_CONFIRM:
        print(
            f"[人工确认护栏] 回撤={{dd_pct:.2f}}% 状态={{level}} "
            f"原始信号={{raw_weight:.2%}} 风控后建议目标权重={{safe_weight:.2%}}（待本机终端人工确认）"
        )
"#,
                name = safe_name,
                dna = safe_dna,
                py_gear = py_gear,
                max_exp = gear.max_exposure_pct,
                single_cap = gear.single_cap_pct,
                l1 = gear.l1_dd_pct,
                l2 = gear.l2_dd_pct,
                l3 = gear.l3_dd_pct,
                lot = profile.lot_size,
                t1 = if profile.t_plus_one { "True" } else { "False" },
                py_defenses = py_defenses,
                portfolio_notice = portfolio_notice,
                embedded_code = embedded_code,
                py_sid = py_sid,
                quota = strategy.quota,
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
}
