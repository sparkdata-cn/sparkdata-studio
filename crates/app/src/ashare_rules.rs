//! 中国 A 股与场内基金统一市场规则引擎（单标的回测、多标的横截面轮动、影子盘账本与交易宪法共用）。

use crate::{
    studio_models::{MarketProfile, TradingConstitution},
    studio_sandbox::AstAuditResult,
};
use serde::{Deserialize, Serialize};

/// 中国 A 股日频年化交易日统一基数（全站 CAGR、年化波动率、夏普比率与 DSR 唯一日频常量）。
pub const ASHARE_TRADING_DAYS_PER_YEAR: f64 = 244.0;

/// 免 Key 公开预览白名单首只默认 A 股标的（确保零配置开箱 100% 命中真实历史日线）。
pub const DEFAULT_PUBLIC_PREVIEW_SYMBOL: &str = "XSHG:600519";

/// 单只 A 股或场内 ETF/LOF 的交易制度与涨跌停/印花税判定规格。
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct SecurityRuleSpec {
    pub symbol: String,
    pub code: String,
    pub exchange: String,
    /// `"etf"` | `"bse"` | `"star"` | `"chinext"` | `"main"`
    pub board: String,
    pub is_etf: bool,
    pub is_bse: bool,
    pub is_growth: bool,
    pub is_st: bool,
    /// 日涨跌停幅度比例（如 `0.05` = 5%，`0.10` = 10%，`0.20` = 20%，`0.30` = 30%）。
    pub limit_pct: f64,
    /// 是否免征卖出印花税（场内 ETF / LOF 统一免征）。
    pub exempt_stamp_duty: bool,
    /// 最小整手申报股数/份数（默认 100）。
    pub lot_size: i64,
}

/// 将任意常见证券代码格式（`600519`、`600519.SH`、`600519.SS`、`XSHG:600519`、`920001.BJ` 等）规范化为 `XSHG:XXXXXX` / `XSHE:XXXXXX` / `XBSE:XXXXXX`。
pub fn normalize_ashare_symbol(raw: &str) -> String {
    let up = raw.trim().to_uppercase();
    if up.is_empty() {
        return up;
    }
    if let Some((ex, code)) = up.split_once(':') {
        let mapped_ex = match ex {
            "SH" | "SS" | "SSE" => "XSHG",
            "SZ" | "SZSE" => "XSHE",
            "BJ" | "BSE" => "XBSE",
            other => other,
        };
        return format!("{mapped_ex}:{}", code.trim());
    }
    if let Some((code, suffix)) = up.split_once('.') {
        let code_t = code.trim();
        let ex = match suffix.trim() {
            "SH" | "SS" | "XSHG" => Some("XSHG"),
            "SZ" | "XSHE" => Some("XSHE"),
            "BJ" | "XBSE" => Some("XBSE"),
            _ => None,
        };
        if let Some(ex_code) = ex {
            return format!("{ex_code}:{code_t}");
        }
    }
    if up.len() == 6 && up.chars().all(|c| c.is_ascii_digit()) {
        if up.starts_with("92")
            || up.starts_with("43")
            || up.starts_with("83")
            || up.starts_with("87")
            || up.starts_with('8')
            || up.starts_with('4')
        {
            return format!("XBSE:{up}");
        }
        if up.starts_with('5') || up.starts_with('6') || up.starts_with('9') {
            return format!("XSHG:{up}");
        }
        return format!("XSHE:{up}");
    }
    up
}

/// 已知实行 ±20% 涨跌停的深市创业板/双创核心场内 ETF 代码清单（与名称关键词双重兜底）。
const GROWTH_20PCT_ETF_CODES: &[&str] = &[
    "159915", "159949", "159952", "159967", "159971", "159977", "159775", "159781", "159782",
    "159783", "159786", "159788", "159792", "159601", "159605", "159607",
];

/// 识别场内 ETF 是否属于 ±20% 涨跌停的双创/科创板/创业板 ETF。
pub fn is_20pct_growth_etf(code: &str, name: &str) -> bool {
    if code.starts_with("588") || code.starts_with("589") || GROWTH_20PCT_ETF_CODES.contains(&code)
    {
        return true;
    }
    let trimmed = name.trim();
    if trimmed.is_empty() {
        return false;
    }
    trimmed.contains("科创")
        || trimmed.contains("创业板")
        || trimmed.contains("双创")
        || trimmed.contains("创50")
        || trimmed.contains("创成长")
}

/// 识别中国 A 股与场内基金的板块归属、ST 风险警示状态、涨跌停幅度及印花税豁免规则：
/// - 场内 ETF/LOF（上交所 `51xxxx`/`56xxxx`/`58xxxx`、深交所 `15xxxx`/`16xxxx`）：`is_etf = true`（统一免征卖出印花税），其中科创/创业板/双创 ETF 涨跌停 `20%`，其余默认 `10%`；
/// - 北交所（`XBSE:*` 或 `8xxxxx`/`43xxxx`/`83xxxx`/`87xxxx`/`92xxxx`）：`is_bse = true`，涨跌停 `30%`；
/// - 创业板（`300xxx`/`301xxx`）与科创板（`688xxx`/`689xxx`）：`is_growth = true`，涨跌停 `20%`；
/// - 风险警示 ST（名称含 `ST`）：`is_st = true`，沪深主板涨跌停 `5%`（双创 ST `20%`，北交所 `30%`）；
/// - 沪深主板普通 A 股（`60xxxx`/`00xxxx`）：涨跌停 `10%`。
pub fn classify_ashare_security(symbol: &str, name: &str) -> SecurityRuleSpec {
    let norm = normalize_ashare_symbol(symbol);
    let (exchange, code) = match norm.split_once(':') {
        Some((ex, c)) => (ex.to_owned(), c.to_owned()),
        None => (String::new(), norm.clone()),
    };

    let is_sse_fund = (exchange == "XSHG" || exchange.is_empty())
        && (code.starts_with("51") || code.starts_with("56") || code.starts_with("58"));
    let is_szse_fund = (exchange == "XSHE" || exchange.is_empty())
        && (code.starts_with("15") || code.starts_with("16"));
    let is_etf = is_sse_fund || is_szse_fund;

    let is_bse = !is_etf
        && (exchange == "XBSE"
            || code.starts_with('8')
            || code.starts_with("43")
            || code.starts_with("83")
            || code.starts_with("87")
            || code.starts_with("92"));

    let is_star = !is_etf && !is_bse && (code.starts_with("688") || code.starts_with("689"));
    let is_chinext = !is_etf && !is_bse && (code.starts_with("300") || code.starts_with("301"));
    let is_growth = is_star || is_chinext;

    let is_st = !is_etf && name.to_uppercase().contains("ST");

    let (board, limit_pct) = if is_etf {
        let lim = if is_20pct_growth_etf(&code, name) {
            0.20
        } else {
            0.10
        };
        ("etf".to_owned(), lim)
    } else if is_bse {
        ("bse".to_owned(), 0.30)
    } else if is_star {
        ("star".to_owned(), 0.20)
    } else if is_chinext {
        ("chinext".to_owned(), 0.20)
    } else if is_st {
        ("main".to_owned(), 0.05)
    } else {
        ("main".to_owned(), 0.10)
    };

    SecurityRuleSpec {
        symbol: norm,
        code,
        exchange,
        board,
        is_etf,
        is_bse,
        is_growth,
        is_st,
        limit_pct,
        exempt_stamp_duty: is_etf,
        lot_size: 100,
    }
}

/// 单一事实源：结合标的板块规格与市场配置计算真实生效的涨跌停比例（供单标/多标回测、模拟盘与 30 日孵化统一调用）。
pub fn resolve_effective_limit_pct(spec: &SecurityRuleSpec, profile: &MarketProfile) -> f64 {
    if spec.is_bse {
        spec.limit_pct
    } else if spec.is_etf {
        if spec.limit_pct >= 0.19 {
            (profile.growth_limit_pct / 100.0).max(0.01)
        } else {
            (profile.main_limit_pct / 100.0).max(0.01)
        }
    } else if spec.is_growth {
        (profile.growth_limit_pct / 100.0).max(0.01)
    } else if spec.is_st {
        spec.limit_pct
    } else {
        (profile.main_limit_pct / 100.0).max(0.01)
    }
}

/// 静态探测策略源码依赖的 PIT 基本面/历史估值扩展模块（零代码执行，避免纯量价策略触发冗余请求）。
pub fn detect_strategy_pit_modules(code: &str) -> Vec<String> {
    let mut mods = Vec::new();
    let lower = code.to_lowercase();
    let needs_valuation = lower.contains("pe_ttm")
        || lower.contains("\"pb\"")
        || lower.contains("'pb'")
        || lower.contains("pb_mrq");
    let needs_financial = lower.contains("roe_pit") || lower.contains("rev_yoy_pit");
    if needs_valuation {
        mods.push("valuation".to_owned());
    }
    if needs_financial {
        mods.push("financial".to_owned());
    }
    mods
}

/// 严格因果计算近 20 个已收盘交易日年化波动率 `hv20`（仅读取 `bars[..end_exclusive]`，绝无未来函数）。
pub fn compute_recent_hv20(
    bars: &[crate::studio_backtest::DailyBar],
    end_exclusive: usize,
) -> Option<f64> {
    let end = end_exclusive.min(bars.len());
    if end < 6 {
        return None;
    }
    let start = end.saturating_sub(21);
    let slice = &bars[start..end];
    let mut rets = Vec::with_capacity(slice.len().saturating_sub(1));
    for w in slice.windows(2) {
        if w[0].close > 0.0 && w[1].close > 0.0 && !w[1].suspended {
            let r = w[1].close / w[0].close - 1.0;
            if r.is_finite() {
                rets.push(r);
            }
        }
    }
    if rets.len() < 5 {
        return None;
    }
    let mean = rets.iter().sum::<f64>() / rets.len() as f64;
    let var = rets.iter().map(|r| (r - mean).powi(2)).sum::<f64>() / (rets.len() - 1) as f64;
    let ann = var.max(0.0).sqrt() * ASHARE_TRADING_DAYS_PER_YEAR.sqrt();
    if ann.is_finite() { Some(ann) } else { None }
}

/// 严格因果判定当日是否命中财报 PIT 公告静默窗口 `[t, t+1]`（仅检测 `roe_pit`/`rev_yoy_pit` 相对前一根已收盘日线发生公告跳变）。
pub fn is_earnings_announcement_window(
    bars: &[crate::studio_backtest::DailyBar],
    idx: usize,
) -> bool {
    let changed_at = |k: usize| -> bool {
        if k == 0 || k >= bars.len() {
            return false;
        }
        let cur = &bars[k];
        let prev = &bars[k - 1];
        let roe_changed = match (prev.roe_pit, cur.roe_pit) {
            (Some(a), Some(b)) => (a - b).abs() > 1e-6,
            (None, Some(_)) => true,
            _ => false,
        };
        let rev_changed = match (prev.rev_yoy_pit, cur.rev_yoy_pit) {
            (Some(a), Some(b)) => (a - b).abs() > 1e-6,
            (None, Some(_)) => true,
            _ => false,
        };
        roe_changed || rev_changed
    };
    // idx 对应执行日开盘前已知的最新已收盘公告日为 idx - 1 与 idx - 2（确保无当日盘中未来信息泄露）
    if idx >= 1 && changed_at(idx - 1) {
        return true;
    }
    if idx >= 2 && changed_at(idx - 2) {
        return true;
    }
    false
}

/// 核验标的是否命中个人交易宪法或风控防线的禁买拦截（黑名单 / ST 禁买过滤 / 北交所禁买）。
/// 返回 `Some(拦截原因)` 时禁止新开仓或铸卡。
pub fn check_constitution_entry_ban(
    symbol: &str,
    display_name: &str,
    constitution: &TradingConstitution,
) -> Option<String> {
    let spec = classify_ashare_security(symbol, display_name);
    let label = if display_name.trim().is_empty() || display_name.trim() == spec.symbol {
        spec.symbol.clone()
    } else {
        format!("{}（{}）", display_name.trim(), spec.symbol)
    };

    if let Some(entry) = constitution
        .blacklist
        .iter()
        .find(|b| normalize_ashare_symbol(&b.symbol) == spec.symbol)
    {
        let reason = if entry.reason.trim().is_empty() {
            "用户手动列入禁买黑名单"
        } else {
            entry.reason.trim()
        };
        return Some(format!(
            "个人交易宪法禁买黑名单拦截：{label}（原因：{reason}）"
        ));
    }

    if constitution.ban_st && spec.is_st {
        return Some(format!(
            "交易宪法/风控「ST 禁买过滤」拦截：{label} 属于风险警示 ST 股票，已禁止新开仓与铸卡"
        ));
    }

    if constitution.ban_bse && spec.is_bse {
        return Some(format!(
            "个人交易宪法「北交所禁买」拦截：{label} 属于北交所标的（±30% 涨跌停），当前能力圈已设为禁买"
        ));
    }

    if constitution.ban_star && spec.board == "star" {
        return Some(format!(
            "个人交易宪法「科创板禁买」拦截：{label} 属于科创板（688 开头），已按你的避雷铁律禁买"
        ));
    }

    if constitution.ban_chinext && spec.board == "chinext" {
        return Some(format!(
            "个人交易宪法「创业板禁买」拦截：{label} 属于创业板（300 开头），已按你的避雷铁律禁买"
        ));
    }

    if constitution.ban_new_ipo_days > 0 && is_new_ipo_symbol_name(&spec.symbol, display_name) {
        return Some(format!(
            "个人交易宪法「新股前 {} 日不买」拦截：{label} 带有 A 股新股上市标识（N/C 前缀），已禁止新开仓",
            constitution.ban_new_ipo_days
        ));
    }

    None
}

/// 识别 A 股法定新股简称前缀（上市首日 `N` / 注册制前 5 日 `C` 后跟中文，排除场内 ETF）。
pub fn is_new_ipo_symbol_name(symbol: &str, display_name: &str) -> bool {
    let spec = classify_ashare_security(symbol, display_name);
    if spec.is_etf {
        return false;
    }
    let trimmed = display_name.trim();
    let mut chars = trimmed.chars();
    let Some(first) = chars.next() else {
        return false;
    };
    if first != 'N' && first != 'C' {
        return false;
    }
    chars.next().is_some_and(|ch| !ch.is_ascii())
}

/// 基于真实历史日线校验低价股与冷门小成交额硬避雷开关（均以近 20 个交易日真实行情计算）。
pub fn check_constitution_bar_filters(
    symbol: &str,
    display_name: &str,
    bars: &[crate::studio_backtest::DailyBar],
    constitution: &TradingConstitution,
) -> Option<String> {
    check_constitution_bar_filters_with_source(symbol, display_name, bars, "", false, constitution)
}

/// 完整版历史日线避雷校验：叠加次新股天数核验（仅在非 60 日免 Key 短预览且请求长历史时校验总 K 线长度，避免误杀老股预览）。
pub fn check_constitution_bar_filters_with_source(
    symbol: &str,
    display_name: &str,
    bars: &[crate::studio_backtest::DailyBar],
    data_source: &str,
    requested_long_history: bool,
    constitution: &TradingConstitution,
) -> Option<String> {
    let last = bars.last()?;
    let label = if display_name.trim().is_empty() || display_name.trim() == symbol {
        symbol.to_owned()
    } else {
        format!("{}（{}）", display_name.trim(), symbol)
    };
    let spec = classify_ashare_security(symbol, display_name);
    if constitution.ban_new_ipo_days > 0 {
        if is_new_ipo_symbol_name(symbol, display_name) {
            return Some(format!(
                "个人交易宪法「新股前 {} 日不买」拦截：{label} 带有 A 股新股上市标识，已禁止新开仓",
                constitution.ban_new_ipo_days
            ));
        }
        if !spec.is_etf
            && requested_long_history
            && data_source != "sparkdata_public_preview"
            && data_source != "synthetic_demo"
            && !bars.is_empty()
            && bars.len() < constitution.ban_new_ipo_days as usize
        {
            return Some(format!(
                "个人交易宪法「新股前 {} 日不买」拦截：{label} 真实可用历史交易日仅 {} 天，不足 {} 天上市保护期",
                constitution.ban_new_ipo_days,
                bars.len(),
                constitution.ban_new_ipo_days
            ));
        }
    }
    if constitution.ban_penny_stock && last.close > 0.0 && last.close < 2.0 {
        return Some(format!(
            "个人交易宪法「2 元以下低价股禁买」拦截：{label} 最新收盘价 {:.2} 元低于 2.00 元，已禁止新开仓",
            last.close
        ));
    }
    if constitution.ban_low_liquidity && bars.len() >= 5 {
        let win = &bars[bars.len().saturating_sub(20)..];
        let valid_amounts: Vec<f64> = win
            .iter()
            .filter_map(|b| {
                let amt = b.volume * b.close;
                if amt.is_finite() && amt > 0.0 {
                    Some(amt)
                } else {
                    None
                }
            })
            .collect();
        if !valid_amounts.is_empty() {
            let avg_amt = valid_amounts.iter().sum::<f64>() / valid_amounts.len() as f64;
            if avg_amt < 50_000_000.0 {
                return Some(format!(
                    "个人交易宪法「冷门低成交股禁买」拦截：{label} 近 {} 日日均成交额约 {:.1} 万元（低于 5000 万元红线），已禁止新开仓",
                    valid_amounts.len(),
                    avg_amt / 10_000.0
                ));
            }
        }
    }
    None
}

/// 逐日无未来函数买入腿硬避雷校验器（统一用于单标回测、多标回测及模拟盘调仓）：
/// 严格只读取 `bars[..idx]` 历史信息与当根 `exec_base / day_chg`，绝不泄露未来收盘价。
#[allow(clippy::too_many_arguments)]
pub fn is_buy_blocked_by_constitution_on_bar(
    symbol: &str,
    display_name: &str,
    bars: &[crate::studio_backtest::DailyBar],
    idx: usize,
    exec_base: f64,
    day_chg: f64,
    limit_pct: f64,
    constitution: &TradingConstitution,
) -> Option<&'static str> {
    if constitution.ban_new_ipo_days > 0 && is_new_ipo_symbol_name(symbol, display_name) {
        return Some("ban_new_ipo");
    }
    let prev_close = if idx > 0 {
        bars[idx - 1].close
    } else {
        exec_base
    };
    if constitution.ban_penny_stock
        && ((exec_base > 0.0 && exec_base < 2.0) || (prev_close > 0.0 && prev_close < 2.0))
    {
        return Some("ban_penny_stock");
    }
    if constitution.ban_limit_chase {
        // 当日开盘涨停/逼近涨停或跌停均禁买
        if day_chg >= limit_pct - 0.005 || day_chg <= -(limit_pct - 0.005) {
            return Some("ban_limit_chase");
        }
        // 昨日收盘已封涨停（连续拉板追高）禁买
        if idx >= 2 {
            let prev2_c = bars[idx - 2].close;
            if prev2_c > 0.0 && (bars[idx - 1].close / prev2_c - 1.0) >= limit_pct - 0.005 {
                return Some("ban_limit_chase");
            }
        }
    }
    if constitution.ban_low_liquidity && idx >= 5 {
        let start = idx.saturating_sub(20);
        let win = &bars[start..idx];
        let mut sum = 0.0;
        let mut cnt = 0usize;
        for b in win {
            let amt = b.volume * b.close;
            if amt.is_finite() && amt > 0.0 {
                sum += amt;
                cnt += 1;
            }
        }
        if cnt >= 5 && (sum / cnt as f64) < 50_000_000.0 {
            return Some("ban_low_liquidity");
        }
    }
    None
}

/// 全站统一的隔离 Python 沙箱错误分类与优先级判定器：
/// 1) `!audit.passed` -> `("ast_rejected", "AST 静态安全门禁拦截：...")`
/// 2) `signal_engine == "python_missing"` -> `("python_missing", "本机未检测到 Python 3.10+ 运行时：...")`
/// 3) `signal_engine == "python_sandbox_error"`（或其它非 `python_sandbox` 异常引擎）-> `("python_sandbox_error", "隔离 Python 沙箱运行异常：{sandbox_error}")`
/// 4) 仅当 `signal_engine == "python_sandbox" && !lookahead_clean` 时 -> `("lookahead_detected", "因果一致性检测失败：截断末尾 10 根 K 线复算出现历史信号漂移（疑似未来函数），已禁止铸卡")`
pub fn classify_sandbox_rejection(
    audit: &AstAuditResult,
    signal_engine: &str,
    lookahead_clean: bool,
    sandbox_error: &str,
) -> Option<(&'static str, String)> {
    if !audit.passed {
        let detail = if audit.violations.is_empty() {
            "包含未授权模块导入或受限语法".to_owned()
        } else {
            audit.violations.join("；")
        };
        return Some(("ast_rejected", format!("AST 静态安全门禁拦截：{detail}")));
    }
    if signal_engine == "python_missing" {
        let detail = if sandbox_error.trim().is_empty() {
            "请安装 Python 3.10+ 并确保 python3 或 python 已加入系统 PATH"
        } else {
            sandbox_error.trim()
        };
        return Some((
            "python_missing",
            format!("本机未检测到 Python 3.10+ 运行时：{detail}"),
        ));
    }
    if signal_engine == "python_sandbox_error" || signal_engine != "python_sandbox" {
        let detail = if sandbox_error.trim().is_empty() {
            "策略脚本运行异常，请检查入口函数签名、语法与返回值格式"
        } else {
            sandbox_error.trim()
        };
        return Some((
            "python_sandbox_error",
            format!("隔离 Python 沙箱运行异常：{detail}"),
        ));
    }
    if !lookahead_clean {
        return Some((
            "lookahead_detected",
            "因果一致性检测失败：截断末尾 10 根 K 线复算出现历史信号漂移（疑似未来函数），已禁止铸卡"
                .into(),
        ));
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::studio_models::BlacklistEntry;

    #[test]
    fn classifies_etf_lof_stamp_duty_exemption_and_star_etf_20pct() {
        for (sym, name, expected_lim) in [
            ("XSHG:510300", "沪深300ETF", 0.10),
            ("XSHG:560050", "A500ETF", 0.10),
            ("XSHG:588000", "科创50ETF", 0.20),
            ("XSHE:159915", "创业板ETF", 0.20),
            ("XSHE:159967", "创成长ETF", 0.20),
            ("XSHE:159123", "双创龙头ETF", 0.20),
            ("XSHE:161725", "白酒LOF", 0.10),
        ] {
            let spec = classify_ashare_security(sym, name);
            assert!(spec.is_etf, "{sym} should be ETF/LOF");
            assert!(
                spec.exempt_stamp_duty,
                "{sym} must be exempt from stamp duty"
            );
            assert!(
                (spec.limit_pct - expected_lim).abs() < 1e-9,
                "{sym} limit mismatch: {}",
                spec.limit_pct
            );
        }
    }

    #[test]
    fn classifies_bse_chinext_300_301_star_688_689_and_st_boards() {
        // 北交所 30%
        for sym in [
            "XBSE:920001",
            "830799",
            "430047",
            "870299",
            "920118",
            "835185.BJ",
        ] {
            let spec = classify_ashare_security(sym, "北交示例");
            assert!(spec.is_bse, "{sym} should be BSE");
            assert!(!spec.exempt_stamp_duty);
            assert!((spec.limit_pct - 0.30).abs() < 1e-9);
        }

        // 创业板 300/301 与科创板 688/689 -> 20%
        for sym in ["XSHE:300750", "XSHE:301269", "XSHG:688981", "XSHG:689009"] {
            let spec = classify_ashare_security(sym, "成长示例");
            assert!(spec.is_growth, "{sym} should be growth board");
            assert!((spec.limit_pct - 0.20).abs() < 1e-9);
        }

        // 主板 ST 5% vs 双创 ST 20% vs 北交所 ST 30%
        let main_st = classify_ashare_security("XSHG:600123", "*ST示例");
        assert!(main_st.is_st);
        assert!((main_st.limit_pct - 0.05).abs() < 1e-9);

        let growth_st = classify_ashare_security("XSHE:301001", "ST创例");
        assert!(growth_st.is_st && growth_st.is_growth);
        assert!((growth_st.limit_pct - 0.20).abs() < 1e-9);

        let bse_st = classify_ashare_security("XBSE:830001", "*ST北例");
        assert!(bse_st.is_st && bse_st.is_bse);
        assert!((bse_st.limit_pct - 0.30).abs() < 1e-9);

        // 沪深主板普通股 10%
        let main_eq = classify_ashare_security("XSHG:600519", "贵州茅台");
        assert!(!main_eq.is_etf && !main_eq.is_st && !main_eq.is_growth && !main_eq.is_bse);
        assert!((main_eq.limit_pct - 0.10).abs() < 1e-9);
    }

    #[test]
    fn constitution_entry_ban_enforces_blacklist_st_and_bse() {
        let mut c = TradingConstitution {
            ban_st: true,
            ban_bse: true,
            ..TradingConstitution::default()
        };
        c.blacklist.push(BlacklistEntry {
            symbol: "XSHG:600000".into(),
            name: "浦发银行".into(),
            reason: "历史复盘亏损黑名单".into(),
        });

        let bl_res = check_constitution_entry_ban("600000.SH", "浦发银行", &c);
        assert!(bl_res.is_some_and(|r| r.contains("禁买黑名单")));

        let st_res = check_constitution_entry_ban("XSHE:000999", "ST示例", &c);
        assert!(st_res.is_some_and(|r| r.contains("ST 禁买过滤")));

        let bse_res = check_constitution_entry_ban("XBSE:920001", "北证示例", &c);
        assert!(bse_res.is_some_and(|r| r.contains("北交所禁买")));

        assert!(check_constitution_entry_ban("XSHG:600519", "贵州茅台", &c).is_none());

        c.ban_star = true;
        c.ban_chinext = true;
        assert!(
            check_constitution_entry_ban("XSHG:688981", "中芯国际", &c)
                .is_some_and(|r| r.contains("科创板禁买"))
        );
        assert!(
            check_constitution_entry_ban("XSHE:300750", "宁德时代", &c)
                .is_some_and(|r| r.contains("创业板禁买"))
        );
    }

    #[test]
    fn sandbox_rejection_priority_never_misreports_runtime_error_as_lookahead() {
        let bad_ast = AstAuditResult {
            passed: false,
            violations: vec!["禁止导入 os".into()],
            imports: vec![],
            has_signal_fn: false,
        };
        let ok_ast = AstAuditResult {
            passed: true,
            violations: vec![],
            imports: vec![],
            has_signal_fn: true,
        };

        // 1. AST 静态拦截最高优
        let (c1, r1) =
            classify_sandbox_rejection(&bad_ast, "python_sandbox_error", false, "SyntaxError")
                .unwrap();
        assert_eq!(c1, "ast_rejected");
        assert!(r1.starts_with("AST 静态安全门禁拦截："));

        // 2. python_missing 次高优（即使 lookahead_clean=false 也绝不报未来函数）
        let (c2, r2) = classify_sandbox_rejection(&ok_ast, "python_missing", false, "").unwrap();
        assert_eq!(c2, "python_missing");
        assert!(r2.starts_with("本机未检测到 Python 3.10+ 运行时："));

        // 3. python_sandbox_error 第三优先（绝不误报未来函数）
        let (c3, r3) = classify_sandbox_rejection(
            &ok_ast,
            "python_sandbox_error",
            false,
            "ZeroDivisionError: division by zero",
        )
        .unwrap();
        assert_eq!(c3, "python_sandbox_error");
        assert!(r3.starts_with("隔离 Python 沙箱运行异常："));
        assert!(r3.contains("ZeroDivisionError"));

        // 4. 仅当 python_sandbox 真正执行成功但 lookahead_clean=false 时才报因果未来函数
        let (c4, r4) = classify_sandbox_rejection(&ok_ast, "python_sandbox", false, "").unwrap();
        assert_eq!(c4, "lookahead_detected");
        assert!(r4.starts_with("因果一致性检测失败："));

        // 5. 全部通过返回 None
        assert!(classify_sandbox_rejection(&ok_ast, "python_sandbox", true, "").is_none());
    }
}
