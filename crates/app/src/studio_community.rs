use crate::{studio_llm, studio_sandbox};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::time::Duration;

/// 官方开源社区卡牌投稿指南地址（指向本仓已存在文档，避免未建子仓前出现 404）。
pub const COMMUNITY_REPO_URL: &str =
    "https://github.com/sparkdata-cn/sparkdata-studio/blob/main/docs/COMMUNITY_CARDS.md";

/// 开源索引只读白名单地址（严格限定 HTTPS 与 256KB 上限，离线或未上线时无感回退内置精选）。
pub const COMMUNITY_INDEX_URL: &str =
    "https://raw.githubusercontent.com/sparkdata-cn/sparkdata-studio/main/cards/index.json";

/// 允许映射的现网 8 大官方 SparkData 模块代码。
const ALLOWED_MODULE_CODES: &[&str] = &[
    "basic",
    "financial",
    "index_sector",
    "capital",
    "valuation",
    "fund",
    "research",
    "intraday",
];

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct CommunityCardSpec {
    pub community_id: String,
    pub name: String,
    pub category: String,
    pub author: String,
    pub license: String,
    pub reference_tier: String,
    pub summary: String,
    pub prompt_dna: String,
    pub required_modules: Vec<String>,
    pub spark_points: Vec<f64>,
    pub code: String,
}

/// 首批内置 10 张覆盖全 8 大 SparkData 模块与主流 A 股/ETF 研究流派的开源精选策略卡（离线开箱即满，100% AST 纯净无未来函数）。
pub fn builtin_community_cards() -> Vec<CommunityCardSpec> {
    vec![
        CommunityCardSpec {
            community_id: "comm_ma_trend_01".into(),
            name: "宽基双均线趋势领航".into(),
            category: "动量趋势".into(),
            author: "@SparkData开源社区".into(),
            license: "Apache-2.0".into(),
            reference_tier: "A".into(),
            summary: "20/60 日均线斜率确认叠加滚动高点回撤减仓护栏，免费基础行情即可完整复验。".into(),
            prompt_dna: "Community #C-001 · 双均线趋势 + 滚动回撤护栏".into(),
            required_modules: vec!["basic".into()],
            spark_points: vec![1.00, 1.03, 1.02, 1.08, 1.13, 1.11, 1.18, 1.24, 1.29],
            code: r#"# 社区开源配方：宽基双均线趋势领航（Apache-2.0 · 仅作技术研究）
from statistics import mean

def generate_signals(bars, params):
    lookback = max(10, int(params.get("lookback", 20)))
    stop_loss = float(params.get("stop_loss", 0.08))
    out = []
    peak = 0.0
    for i in range(len(bars)):
        px = float(bars[i]["close"])
        if px > peak:
            peak = px
        if i < 60:
            out.append(0.25)
            continue
        m_fast = mean(bars[j]["close"] for j in range(i - lookback + 1, i + 1))
        m_slow = mean(bars[j]["close"] for j in range(i - 59, i + 1))
        w = 0.85 if (px > m_fast and m_fast > m_slow) else (0.30 if px > m_slow else 0.0)
        if peak > 0.0 and px < peak * (1.0 - stop_loss):
            w = min(w, 0.20)
        out.append(round(w, 4))
    return out
"#
            .into(),
        },
        CommunityCardSpec {
            community_id: "comm_hs300_mr_02".into(),
            name: "沪深300 超卖均值回踩".into(),
            category: "均值回归".into(),
            author: "@SparkData开源社区".into(),
            license: "Apache-2.0".into(),
            reference_tier: "S".into(),
            summary: "在 60 日均线多头约束下捕捉 10 日短期回踩低吸机会，跌破趋势线果断离场。".into(),
            prompt_dna: "Community #C-002 · 多头过滤超卖均值回踩".into(),
            required_modules: vec!["basic".into()],
            spark_points: vec![1.00, 1.04, 1.05, 1.09, 1.14, 1.17, 1.22, 1.28, 1.35],
            code: r#"# 社区开源配方：沪深300 超卖均值回踩（Apache-2.0 · 仅作技术研究）
from statistics import mean

def generate_signals(bars, params):
    out = []
    for i in range(len(bars)):
        if i < 60:
            out.append(0.0)
            continue
        closes = [float(bars[j]["close"]) for j in range(i - 59, i + 1)]
        m60 = mean(closes)
        m10 = mean(closes[-10:])
        px = closes[-1]
        if px > m60 and px < m10 * 0.988:
            out.append(0.88)
        elif px < m60 * 0.975:
            out.append(0.0)
        else:
            out.append(0.42)
    return out
"#
            .into(),
        },
        CommunityCardSpec {
            community_id: "comm_div_lowvol_03".into(),
            name: "红利低波稳健底仓".into(),
            category: "红利防守".into(),
            author: "@量化耕耘者".into(),
            license: "Apache-2.0".into(),
            reference_tier: "S".into(),
            summary: "20 日波动率倒数定权 + 40 日均线防守，并预留基金与 ETF 折溢价/股息率标准扩展字段钩子（当前自动注入财务/估值 PIT 字段，缺省回退量价防守）。".into(),
            prompt_dna: "Community #C-003 · ETF 折溢价/股息率 + 波动率倒数定权".into(),
            required_modules: vec!["basic".into(), "fund".into()],
            spark_points: vec![1.00, 1.02, 1.05, 1.08, 1.11, 1.15, 1.19, 1.23, 1.28],
            code: r#"# 社区开源配方：红利低波稳健底仓（Apache-2.0 · 仅作技术研究）
import math
from statistics import mean, stdev

def generate_signals(bars, params):
    out = []
    for i in range(len(bars)):
        if i < 40:
            out.append(0.45)
            continue
        win = [float(bars[j]["close"]) for j in range(i - 20, i + 1)]
        rets = [win[k] / win[k - 1] - 1.0 for k in range(1, len(win)) if win[k - 1] > 0]
        vol = stdev(rets) * math.sqrt(252) if len(rets) > 2 else 0.16
        m40 = mean(float(bars[j]["close"]) for j in range(i - 39, i + 1))
        base_w = min(0.90, 0.15 / max(vol, 0.08))
        # 优先读取基金与 ETF 实采折溢价/净值/股息率字段，缺省时透明回退纯量价防守
        prem = bars[i].get("premium_pct")
        nav = bars[i].get("nav")
        div_y = bars[i].get("dividend_yield")
        if prem is None and nav is not None and float(nav) > 0:
            prem = (win[-1] / float(nav) - 1.0) * 100.0
        if prem is not None:
            p_val = float(prem)
            if p_val > 1.5:
                base_w *= 0.60
            elif p_val < -0.5:
                base_w = min(0.92, base_w * 1.10)
        if div_y is not None and float(div_y) >= 3.5:
            base_w = min(0.92, base_w * 1.08)
        out.append(round(base_w if win[-1] >= m40 * 0.985 else base_w * 0.35, 4))
    return out
"#
            .into(),
        },
        CommunityCardSpec {
            community_id: "comm_fin_pit_04".into(),
            name: "财报现金流 PIT 排雷盾".into(),
            category: "财报排雷".into(),
            author: "@基本面工坊".into(),
            license: "Apache-2.0".into(),
            reference_tier: "S".into(),
            summary: "直接读取公告日 PIT 对齐的 roe_pit / rev_yoy_pit 排雷阈值，叠加密集财报季波动护栏。".into(),
            prompt_dna: "Community #C-004 · 财报 PIT (roe_pit / rev_yoy_pit) 质量护栏".into(),
            required_modules: vec!["basic".into(), "financial".into()],
            spark_points: vec![1.00, 1.03, 1.06, 1.10, 1.15, 1.18, 1.24, 1.30, 1.37],
            code: r#"# 社区开源配方：财报现金流 PIT 排雷盾（Apache-2.0 · 仅作技术研究）
import math
from statistics import mean, stdev

def generate_signals(bars, params):
    out = []
    for i in range(len(bars)):
        if i < 45:
            out.append(0.35)
            continue
        closes = [float(bars[j]["close"]) for j in range(i - 44, i + 1)]
        m20 = mean(closes[-20:])
        m45 = mean(closes)
        rets = [closes[k] / closes[k - 1] - 1.0 for k in range(25, len(closes)) if closes[k - 1] > 0]
        vol = stdev(rets) * math.sqrt(252) if len(rets) > 2 else 0.18
        roe_pit = bars[i].get("roe_pit")
        rev_yoy = bars[i].get("rev_yoy_pit")
        # 严格按公告日 PIT 注入财务字段排雷；无财报字段的 ETF 透明回退趋势+低波护栏
        if roe_pit is not None or rev_yoy is not None:
            roe_v = float(roe_pit) if roe_pit is not None else 10.0
            rev_v = float(rev_yoy) if rev_yoy is not None else 5.0
            if roe_v < 5.0 or rev_v < -12.0 or vol > 0.36:
                out.append(0.10)
            elif roe_v >= 15.0 and rev_v >= 5.0 and closes[-1] >= m45:
                out.append(0.88)
            elif roe_v >= 8.0 and m20 >= m45:
                out.append(0.65)
            else:
                out.append(0.30)
        elif vol > 0.34 or closes[-1] < m45 * 0.95:
            out.append(0.10)
        elif m20 >= m45 and vol < 0.24:
            out.append(0.85)
        else:
            out.append(0.50)
    return out
"#
            .into(),
        },
        CommunityCardSpec {
            community_id: "comm_val_temp_05".into(),
            name: "估值温度计逆向定投".into(),
            category: "估值因子".into(),
            author: "@因子实验室".into(),
            license: "Apache-2.0".into(),
            reference_tier: "A".into(),
            summary: "优先读取实采 pe_ttm / pb 滚动 90 日历史分位温度计，低估温和增配、过热高位阶梯收缩。".into(),
            prompt_dna: "Community #C-005 · pe_ttm / pb 估值历史分位温度计定权".into(),
            required_modules: vec!["basic".into(), "valuation".into()],
            spark_points: vec![1.00, 1.01, 1.05, 1.09, 1.12, 1.16, 1.20, 1.25, 1.31],
            code: r#"# 社区开源配方：估值温度计逆向定投（Apache-2.0 · 仅作技术研究）
def generate_signals(bars, params):
    out = []
    for i in range(len(bars)):
        if i < 60:
            out.append(0.50)
            continue
        start = max(0, i - 89)
        pe_now = bars[i].get("pe_ttm")
        pb_now = bars[i].get("pb")
        # 优先使用真实 pe_ttm / pb 历史滚动分位；ETF 无 PE 时自动回退 90 日价格分位
        if pe_now is not None and float(pe_now) > 0:
            pe_v = float(pe_now)
            pe_win = [float(bars[j]["pe_ttm"]) for j in range(start, i + 1) if bars[j].get("pe_ttm") is not None and float(bars[j]["pe_ttm"]) > 0]
            lo_v, hi_v = (min(pe_win), max(pe_win)) if len(pe_win) >= 10 else (10.0, 45.0)
            pos = (pe_v - lo_v) / (hi_v - lo_v) if hi_v > lo_v else 0.5
            if pe_v > 55.0:
                pos = max(pos, 0.90)
            if pb_now is not None and float(pb_now) < 1.2:
                pos = max(0.0, pos - 0.12)
        else:
            win = [float(bars[j]["close"]) for j in range(start, i + 1)]
            lo, hi = min(win), max(win)
            px = win[-1]
            pos = (px - lo) / (hi - lo) if hi > lo else 0.5
        if pos <= 0.30:
            out.append(0.88)
        elif pos >= 0.82:
            out.append(0.25)
        else:
            out.append(round(0.75 - 0.45 * pos, 4))
    return out
"#
            .into(),
        },
        CommunityCardSpec {
            community_id: "comm_sw_rot_06".into(),
            name: "申万行业强弱轮动".into(),
            category: "板块轮动".into(),
            author: "@板块观察站".into(),
            license: "Apache-2.0".into(),
            reference_tier: "A".into(),
            summary: "中短期动量斜率与趋势过滤，并预留申万行业强弱 sector_strength 标准扩展字段钩子（当前自动注入财务/估值 PIT 字段，缺省透明回退量价斜率）。".into(),
            prompt_dna: "Community #C-006 · SW2021 行业强弱 sector_strength + 动量斜率".into(),
            required_modules: vec!["basic".into(), "index_sector".into()],
            spark_points: vec![1.00, 1.06, 1.02, 1.11, 1.18, 1.15, 1.23, 1.29, 1.34],
            code: r#"# 社区开源配方：申万行业强弱轮动（Apache-2.0 · 仅作技术研究）
from statistics import mean

def generate_signals(bars, params):
    out = []
    for i in range(len(bars)):
        if i < 45:
            out.append(0.20)
            continue
        px = float(bars[i]["close"])
        px15 = float(bars[i - 15]["close"])
        mom15 = (px / px15 - 1.0) if px15 > 0 else 0.0
        m20 = mean(float(bars[j]["close"]) for j in range(i - 19, i + 1))
        m45 = mean(float(bars[j]["close"]) for j in range(i - 44, i + 1))
        sec_str = bars[i].get("sector_strength")
        idx_rel = bars[i].get("index_rel_mom")
        boost = 0.0
        if sec_str is not None:
            boost += 0.12 if float(sec_str) > 0.0 else -0.18
        if idx_rel is not None:
            boost += 0.08 if float(idx_rel) > 0.0 else -0.10
        if mom15 > 0.018 and m20 > m45 * 1.005:
            w = 0.85 + boost
        elif m20 < m45 * 0.985:
            w = 0.05
        else:
            w = 0.40 + boost * 0.5
        out.append(round(max(0.0, min(0.95, w)), 4))
    return out
"#
            .into(),
        },
        CommunityCardSpec {
            community_id: "comm_cap_flow_07".into(),
            name: "量价主力资金共振".into(),
            category: "动量趋势".into(),
            author: "@盘口数据派".into(),
            license: "Apache-2.0".into(),
            reference_tier: "S".into(),
            summary: "放量温和突破与长阴破位撤退，并预留主力资金流 net_inflow / 融资融券标准扩展字段钩子（当前自动注入财务/估值 PIT 字段，缺省回退量价共振）。".into(),
            prompt_dna: "Community #C-007 · net_inflow 主力资金流 + 量能中枢确认".into(),
            required_modules: vec!["basic".into(), "capital".into()],
            spark_points: vec![1.00, 1.05, 1.03, 1.09, 1.16, 1.14, 1.21, 1.27, 1.32],
            code: r#"# 社区开源配方：量价主力资金共振（Apache-2.0 · 仅作技术研究）
from statistics import mean

def generate_signals(bars, params):
    out = []
    for i in range(len(bars)):
        if i < 25:
            out.append(0.20)
            continue
        px = float(bars[i]["close"])
        prev = float(bars[i - 1]["close"])
        ret = (px / prev - 1.0) if prev > 0 else 0.0
        v_avg = mean(float(bars[j].get("volume", 1.0)) for j in range(i - 19, i + 1))
        v_now = float(bars[i].get("volume", v_avg))
        m20 = mean(float(bars[j]["close"]) for j in range(i - 19, i + 1))
        net_in = bars[i].get("net_inflow")
        margin_d = bars[i].get("margin_delta")
        flow_bad = (net_in is not None and float(net_in) < 0.0 and ret < -0.015)
        flow_good = (net_in is not None and float(net_in) > 0.0) or (margin_d is not None and float(margin_d) > 0.0)
        if (v_avg > 0 and v_now > v_avg * 1.60 and ret < -0.025) or flow_bad:
            out.append(0.0)
        elif px > m20 and ((v_avg > 0 and v_now > v_avg * 1.15 and ret > 0.0) or flow_good):
            out.append(0.84)
        elif px > m20:
            out.append(0.48)
        else:
            out.append(0.15)
    return out
"#
            .into(),
        },
        CommunityCardSpec {
            community_id: "comm_res_growth_08".into(),
            name: "预期修正质量成长".into(),
            category: "财报排雷".into(),
            author: "@景气度研究员".into(),
            license: "Apache-2.0".into(),
            reference_tier: "SS".into(),
            summary: "读取实采财务 PIT 字段（roe_pit / rev_yoy_pit）并预留卖方预期修正 consensus_eps_rev 标准扩展字段钩子（缺省时由财报 PIT 与趋势护栏驱动）。".into(),
            prompt_dna: "Community #C-008 · 财报 PIT 质量 + 一致预期修正因子".into(),
            required_modules: vec!["basic".into(), "financial".into(), "research".into()],
            spark_points: vec![1.00, 1.04, 1.08, 1.12, 1.17, 1.21, 1.26, 1.33, 1.40],
            code: r#"# 社区开源配方：预期修正质量成长（Apache-2.0 · 仅作技术研究）
from statistics import mean

def generate_signals(bars, params):
    out = []
    peak = 0.0
    for i in range(len(bars)):
        px = float(bars[i]["close"])
        if px > peak:
            peak = px
        if i < 50:
            out.append(0.30)
            continue
        m15 = mean(float(bars[j]["close"]) for j in range(i - 14, i + 1))
        m50 = mean(float(bars[j]["close"]) for j in range(i - 49, i + 1))
        dd = (px / peak - 1.0) if peak > 0 else 0.0
        roe_pit = bars[i].get("roe_pit")
        rev_yoy = bars[i].get("rev_yoy_pit")
        eps_rev = bars[i].get("consensus_eps_rev")
        quality_fail = (roe_pit is not None and float(roe_pit) < 6.0) or (rev_yoy is not None and float(rev_yoy) < -10.0)
        consensus_cut = eps_rev is not None and float(eps_rev) < -0.05
        consensus_up = eps_rev is not None and float(eps_rev) > 0.03
        if dd < -0.09 or quality_fail or consensus_cut:
            out.append(0.15)
        elif m15 > m50 and px > m15 * 0.99:
            out.append(0.90 if consensus_up else 0.84)
        elif px > m50:
            out.append(0.55)
        else:
            out.append(0.20)
    return out
"#
            .into(),
        },
        CommunityCardSpec {
            community_id: "comm_bal_parity_09".into(),
            name: "宽基股债低波平衡".into(),
            category: "红利防守".into(),
            author: "@全天候配置小组".into(),
            license: "Apache-2.0".into(),
            reference_tier: "SS".into(),
            summary: "目标年化波动率 10% 缩放，读取实采 pe_ttm 估值裁顶并预留 ETF 折溢价率标准扩展字段钩子（当前自动注入财务/估值 PIT 字段）。".into(),
            prompt_dna: "Community #C-009 · 目标波动率风险平价 + 估值/折溢价裁顶".into(),
            required_modules: vec!["basic".into(), "fund".into(), "valuation".into()],
            spark_points: vec![1.00, 1.02, 1.04, 1.07, 1.10, 1.13, 1.17, 1.21, 1.26],
            code: r#"# 社区开源配方：宽基股债低波平衡（Apache-2.0 · 仅作技术研究）
import math
from statistics import stdev

def generate_signals(bars, params):
    out = []
    peak = 0.0
    for i in range(len(bars)):
        px = float(bars[i]["close"])
        if px > peak:
            peak = px
        if i < 25:
            out.append(0.45)
            continue
        win = [float(bars[j]["close"]) for j in range(i - 20, i + 1)]
        rets = [win[k] / win[k - 1] - 1.0 for k in range(1, len(win)) if win[k - 1] > 0]
        vol = stdev(rets) * math.sqrt(252) if len(rets) > 2 else 0.15
        w = min(0.80, max(0.20, 0.11 / max(vol, 0.07)))
        pe_now = bars[i].get("pe_ttm")
        prem = bars[i].get("premium_pct")
        if pe_now is not None and float(pe_now) > 45.0:
            w *= 0.72
        elif pe_now is not None and 0.0 < float(pe_now) < 16.0:
            w = min(0.86, w * 1.08)
        if prem is not None and float(prem) > 1.5:
            w *= 0.75
        if peak > 0 and px < peak * 0.94:
            w = min(w, 0.25)
        out.append(round(w, 4))
    return out
"#
            .into(),
        },
        CommunityCardSpec {
            community_id: "comm_intra_guard_10".into(),
            name: "日内风控波动率护栏".into(),
            category: "均值回归".into(),
            author: "@风控算法组".into(),
            license: "Apache-2.0".into(),
            reference_tier: "A".into(),
            summary: "基于真实高低振幅扩张自动预警降仓，并预留日内均价 intraday_vwap 标准扩展字段钩子（当前自动注入财务/估值 PIT 字段，缺省回退振幅护栏）。".into(),
            prompt_dna: "Community #C-010 · intraday_vwap 偏离 + 振幅扩张风控护栏".into(),
            required_modules: vec!["basic".into(), "intraday".into()],
            spark_points: vec![1.00, 1.03, 1.04, 1.07, 1.09, 1.13, 1.16, 1.20, 1.25],
            code: r#"# 社区开源配方：日内风控波动率护栏（Apache-2.0 · 仅作技术研究）
from statistics import mean

def generate_signals(bars, params):
    out = []
    for i in range(len(bars)):
        if i < 20:
            out.append(0.35)
            continue
        hi = float(bars[i].get("high", bars[i]["close"]))
        lo = float(bars[i].get("low", bars[i]["close"]))
        px = float(bars[i]["close"])
        amp = (hi - lo) / px if px > 0 else 0.0
        vwap = bars[i].get("intraday_vwap")
        vwap_dev = ((px / float(vwap) - 1.0) if (vwap is not None and float(vwap) > 0) else 0.0)
        m20 = mean(float(bars[j]["close"]) for j in range(i - 19, i + 1))
        if amp > 0.045 or vwap_dev < -0.025:
            out.append(0.15)
        elif px >= m20 and vwap_dev >= -0.005:
            out.append(0.76)
        else:
            out.append(0.32)
    return out
"#
            .into(),
        },
    ]
}

/// 清洗并校验社区卡片（确保每条来自远程索引的配方均过 AST 静态安审且无违规词汇）。
pub fn sanitize_community_card(raw: &Value) -> Option<CommunityCardSpec> {
    let id = raw["community_id"].as_str()?.trim();
    let name = raw["name"].as_str()?.trim();
    let code = raw["code"].as_str()?.trim();
    if id.is_empty()
        || name.is_empty()
        || code.is_empty()
        || code.len() > 16 * 1024
        || code.lines().count() > 250
    {
        return None;
    }
    if !studio_sandbox::inspect_python_strategy(code).passed {
        return None;
    }
    let (clean_code, _) = sparkdata_harness::sanitize_public_export_text(code);
    let (clean_name, _) = sparkdata_harness::sanitize_public_export_text(name);
    let mut mods: Vec<String> = raw["required_modules"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|v| v.as_str().map(str::to_owned))
        .filter(|c| ALLOWED_MODULE_CODES.contains(&c.as_str()))
        .collect();
    if !mods.iter().any(|c| c == "basic") {
        mods.insert(0, "basic".into());
    }
    let spark: Vec<f64> = raw["spark_points"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_f64)
        .filter(|x| x.is_finite())
        .take(30)
        .collect();
    let tier = match raw["reference_tier"].as_str().unwrap_or("A") {
        "SSS" | "SS" | "S" | "A" | "B" => raw["reference_tier"].as_str().unwrap_or("A").to_owned(),
        _ => "A".into(),
    };
    Some(CommunityCardSpec {
        community_id: id.chars().take(40).collect(),
        name: studio_llm::sanitize_neutral_research_text(&clean_name)
            .chars()
            .take(36)
            .collect(),
        category: raw["category"]
            .as_str()
            .unwrap_or("动量趋势")
            .chars()
            .take(16)
            .collect(),
        author: raw["author"]
            .as_str()
            .unwrap_or("@开源社区贡献者")
            .chars()
            .take(28)
            .collect(),
        license: raw["license"]
            .as_str()
            .unwrap_or("Apache-2.0")
            .chars()
            .take(20)
            .collect(),
        reference_tier: tier,
        summary: studio_llm::sanitize_neutral_research_text(
            raw["summary"].as_str().unwrap_or("社区开源量化研究配方"),
        )
        .chars()
        .take(120)
        .collect(),
        prompt_dna: studio_llm::sanitize_neutral_research_text(
            raw["prompt_dna"].as_str().unwrap_or("开源社区策略配方"),
        )
        .chars()
        .take(80)
        .collect(),
        required_modules: mods,
        spark_points: if spark.len() >= 4 {
            spark
        } else {
            vec![1.0, 1.03, 1.06, 1.09, 1.13]
        },
        code: clean_code,
    })
}

/// 仅向预设白名单 HTTPS 开源只读索引拉取最新社区卡（10s 超时、<= 256KB、不上传任何本机数据）。
pub async fn fetch_remote_community_index(
    client: &reqwest::Client,
) -> Result<Vec<CommunityCardSpec>, String> {
    if !COMMUNITY_INDEX_URL.starts_with("https://raw.githubusercontent.com/sparkdata-cn/") {
        return Err("远程社区索引不在官方 HTTPS 白名单内".into());
    }
    let resp = client
        .get(COMMUNITY_INDEX_URL)
        .timeout(Duration::from_secs(10))
        .send()
        .await
        .map_err(|e| format!("无法连接开源索引：{e}"))?;
    if !resp.status().is_success() {
        return Err(format!(
            "远程索引暂不可用（HTTP {}）",
            resp.status().as_u16()
        ));
    }
    let bytes = resp
        .bytes()
        .await
        .map_err(|e| format!("读取开源索引失败：{e}"))?;
    if bytes.len() > 256 * 1024 {
        return Err("远程开源索引超过 256KB 安全上限，已拦截".into());
    }
    let val: Value =
        serde_json::from_slice(&bytes).map_err(|_| "远程开源索引 JSON 格式无效".to_owned())?;
    let arr = val["items"]
        .as_array()
        .or_else(|| val.as_array())
        .ok_or_else(|| "远程索引缺少 items 数组".to_owned())?;
    let valid: Vec<CommunityCardSpec> = arr.iter().filter_map(sanitize_community_card).collect();
    if valid.is_empty() {
        return Err("远程索引未包含通过 AST 安全审查的有效策略卡".into());
    }
    Ok(valid)
}
