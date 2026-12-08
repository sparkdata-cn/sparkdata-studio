use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct SymbolPoolItem {
    pub symbol: String,
    pub name: String,
    pub category: String,
    pub source: String, // "manual" | "research"
    pub price: String,
    pub chg: String,
    pub is_neg: bool,
    pub added_at: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct MarketProfile {
    pub id: String,
    pub name: String,
    pub t_plus_one: bool,
    pub lot_size: i64,
    pub main_limit_pct: f64,
    pub growth_limit_pct: f64,
    pub commission_bps: f64,
    pub min_commission_yuan: f64,
    pub sell_stamp_duty_bps: f64,
    pub transfer_fee_bps: f64,
    pub default_slippage_bps: f64,
    pub active: bool,
    pub summary: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct LlmProvider {
    pub id: String,
    pub name: String,
    pub base_url: String,
    pub model_id: String,
    pub role_hint: String,
    pub is_local: bool,
    pub key_configured: bool,
    pub key_mask: String,
    pub latency_ms: i64,
    pub enabled: bool,
}

fn default_basic_module() -> String {
    "basic".into()
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ResearchExpert {
    pub id: String,
    pub name: String,
    pub role_desc: String,
    pub model: String,
    pub enabled: bool,
    pub is_custom: bool,
    pub sort_order: i64,
    #[serde(default = "default_basic_module")]
    pub required_module: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct CustomGateSpec {
    pub id: String,
    pub name: String,
    pub metric: String, // "ast" | "oos_sharpe" | "max_dd" | "slippage_cagr" | "corr" | "win_rate"
    pub op: String,     // "pass" | ">=" | "<="
    pub threshold: f64,
    pub enabled: bool,
    pub locked: bool,
}

fn default_one_f64() -> f64 {
    1.0
}

fn default_origin_tag() -> String {
    "自研过闸".into()
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct IncubationPoint {
    pub date: String,
    pub close: f64,
    pub target_weight: f64,
    pub daily_ret_pct: f64,
    pub nav: f64,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct StrategyCard {
    pub id: String,
    pub tier: String, // "SSS" | "S" | "A" | "ARCH"
    pub name: String,
    pub status: String, // "ACTIVE" | "READY" | "PAUSED" | "ARCHIVED"
    pub gates_label: String,
    pub prompt_dna: String,
    pub models: String,
    pub data_deps: String,
    pub market_scope: String,
    pub cagr: f64,
    pub oos_sharpe: f64,
    pub max_dd: f64,
    pub corr: f64,
    pub quota: i64,
    pub params: i64,
    pub code: String,
    pub custom_gates: Vec<CustomGateSpec>,
    pub annual_returns: Vec<(String, f64)>,
    pub spark_points: Vec<f64>,
    pub created_at: String,
    #[serde(default)]
    pub incubation_days: u32,
    #[serde(default = "default_one_f64")]
    pub incubation_nav: f64,
    #[serde(default)]
    pub incubation_max_dd: f64,
    #[serde(default)]
    pub incubation_last_date: String,
    #[serde(default)]
    pub incubation_log: Vec<IncubationPoint>,
    #[serde(default)]
    pub crown_verified: bool,
    #[serde(default = "default_origin_tag")]
    pub origin_tag: String,
    #[serde(default)]
    pub community_source_id: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct RiskGearConfig {
    pub id: String, // "conservative" | "balanced" | "aggressive"
    pub name: String,
    pub max_exposure_pct: i64,
    pub l1_dd_pct: f64,
    pub l2_dd_pct: f64,
    pub l3_dd_pct: f64,
    pub single_cap_pct: i64,
    pub desc: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct RiskModule {
    pub id: String,
    pub name: String,
    pub category: String,
    pub condition_expr: String,
    pub action_label: String,
    pub enabled: bool,
    pub locked: bool,
    pub is_diy: bool,
    pub summary: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ShadowPosition {
    pub symbol: String,
    pub name: String,
    pub shares: i64,
    pub avg_cost: f64,
    pub last_price: f64,
    pub weight_pct: f64,
    pub strategy_tag: String,
    pub updated_at: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ShadowOrder {
    pub id: String,
    pub created_at: String,
    pub symbol: String,
    pub name: String,
    pub side: String, // "BUY" | "SELL"
    pub shares: i64,
    pub price: f64,
    pub fee: f64,
    pub status: String, // "FILLED" | "SKIPPED_LIMIT" | "REJECTED_RISK"
    pub note: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct AttributionLog {
    pub id: String,
    pub period: String,
    pub direction_bps: f64,
    pub execution_bps: f64,
    pub cost_bps: f64,
    pub summary: String,
    pub created_at: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct StudioPreferences {
    pub theme: String,      // "dark" | "light"
    pub pnl_scheme: String, // "cn" | "intl"
}

pub fn default_symbol_pool() -> Vec<SymbolPoolItem> {
    vec![
        SymbolPoolItem {
            symbol: "XSHG:510300".into(),
            name: "沪深300ETF".into(),
            category: "宽基主仓".into(),
            source: "manual".into(),
            price: "3.982".into(),
            chg: "-0.35%".into(),
            is_neg: true,
            added_at: "2026-12-06".into(),
        },
        SymbolPoolItem {
            symbol: "XSHG:518880".into(),
            name: "黄金ETF".into(),
            category: "避险资产".into(),
            source: "manual".into(),
            price: "5.842".into(),
            chg: "+0.62%".into(),
            is_neg: false,
            added_at: "2026-12-06".into(),
        },
        SymbolPoolItem {
            symbol: "XSHG:510880".into(),
            name: "红利ETF".into(),
            category: "防守主仓".into(),
            source: "manual".into(),
            price: "3.146".into(),
            chg: "+0.48%".into(),
            is_neg: false,
            added_at: "2026-12-06".into(),
        },
        SymbolPoolItem {
            symbol: "XSHG:600519".into(),
            name: "贵州茅台".into(),
            category: "核心个股".into(),
            source: "research".into(),
            price: "1542.00".into(),
            chg: "+1.42%".into(),
            is_neg: false,
            added_at: "2026-12-07".into(),
        },
        SymbolPoolItem {
            symbol: "XSHE:300750".into(),
            name: "宁德时代".into(),
            category: "核心个股".into(),
            source: "research".into(),
            price: "258.40".into(),
            chg: "+2.15%".into(),
            is_neg: false,
            added_at: "2026-12-07".into(),
        },
        SymbolPoolItem {
            symbol: "XSHE:159915".into(),
            name: "创业板ETF".into(),
            category: "弹性卫星".into(),
            source: "manual".into(),
            price: "2.186".into(),
            chg: "+0.94%".into(),
            is_neg: false,
            added_at: "2026-12-07".into(),
        },
    ]
}

pub fn default_market_profiles() -> Vec<MarketProfile> {
    vec![MarketProfile {
        id: "cn_ashare_etf".into(),
        name: "中国市场 · A股与ETF".into(),
        t_plus_one: true,
        lot_size: 100,
        main_limit_pct: 10.0,
        growth_limit_pct: 20.0,
        commission_bps: 3.0,
        min_commission_yuan: 5.0,
        sell_stamp_duty_bps: 5.0,
        transfer_fee_bps: 0.1,
        default_slippage_bps: 5.0,
        active: true,
        summary: "T+1 交割 · 100 股整数手 · 主板10%/创科20%涨跌停 · 含印花税与滑点模型".into(),
    }]
}

pub fn default_llm_providers() -> Vec<LlmProvider> {
    vec![
        LlmProvider {
            id: "deepseek".into(),
            name: "DeepSeek-R1".into(),
            base_url: "https://api.deepseek.com/v1".into(),
            model_id: "deepseek-reasoner".into(),
            role_hint: "策略代码撰稿主脑 · 高性价比推理".into(),
            is_local: false,
            key_configured: false,
            key_mask: "未配置（可点击编辑）".into(),
            latency_ms: 420,
            enabled: true,
        },
        LlmProvider {
            id: "gemini".into(),
            name: "Gemini 2.5 Pro".into(),
            base_url: "https://generativelanguage.googleapis.com/v1beta/openai".into(),
            model_id: "gemini-2.5-pro".into(),
            role_hint: "独立红队代码与合规审计".into(),
            is_local: false,
            key_configured: false,
            key_mask: "未配置（可点击编辑）".into(),
            latency_ms: 580,
            enabled: true,
        },
        LlmProvider {
            id: "qwen".into(),
            name: "Qwen-Max（通义千问）".into(),
            base_url: "https://dashscope.aliyuncs.com/compatible-mode/v1".into(),
            model_id: "qwen-max".into(),
            role_hint: "投研部中文财报与多空辩论".into(),
            is_local: false,
            key_configured: false,
            key_mask: "未配置（可点击编辑）".into(),
            latency_ms: 310,
            enabled: true,
        },
        LlmProvider {
            id: "ollama".into(),
            name: "Ollama 本地零费用".into(),
            base_url: "http://127.0.0.1:11434/v1".into(),
            model_id: "qwen2.5-coder:14b".into(),
            role_hint: "本机私有 · 离线兜底 · 0 成本".into(),
            is_local: true,
            key_configured: true,
            key_mask: "本机免 Key".into(),
            latency_ms: 18,
            enabled: true,
        },
    ]
}

pub fn default_research_experts() -> Vec<ResearchExpert> {
    vec![
        ResearchExpert {
            id: "e_tech".into(),
            name: "量价与技术分析师".into(),
            role_desc: "均线动量 · 波动率与支撑压力".into(),
            model: "DeepSeek-R1".into(),
            enabled: true,
            is_custom: false,
            sort_order: 1,
            required_module: "basic".into(),
        },
        ResearchExpert {
            id: "e_fin".into(),
            name: "财报 PIT 排雷专家".into(),
            role_desc: "三表质量 · 公告日无前视排雷".into(),
            model: "DeepSeek-R1".into(),
            enabled: true,
            is_custom: false,
            sort_order: 2,
            required_module: "financial".into(),
        },
        ResearchExpert {
            id: "e_val".into(),
            name: "估值分位分析师".into(),
            role_desc: "PE/PB 历史温度 · 风格因子".into(),
            model: "Gemini 2.5 Pro".into(),
            enabled: true,
            is_custom: false,
            sort_order: 3,
            required_module: "valuation".into(),
        },
        ResearchExpert {
            id: "e_cap".into(),
            name: "资金与筹码追踪官".into(),
            role_desc: "主力资金流 · 融资融券与量价".into(),
            model: "Qwen-Max".into(),
            enabled: true,
            is_custom: false,
            sort_order: 4,
            required_module: "capital".into(),
        },
        ResearchExpert {
            id: "e_res".into(),
            name: "机构预期辩论官".into(),
            role_desc: "一致预期修正 · 多空异构交锋".into(),
            model: "Gemini 2.5 Pro".into(),
            enabled: true,
            is_custom: false,
            sort_order: 5,
            required_module: "research".into(),
        },
    ]
}

pub fn default_custom_gates() -> Vec<CustomGateSpec> {
    vec![
        CustomGateSpec {
            id: "g_ast".into(),
            name: "AST 安全沙箱".into(),
            metric: "ast".into(),
            op: "pass".into(),
            threshold: 0.0,
            enabled: true,
            locked: true,
        },
        CustomGateSpec {
            id: "g_sharpe".into(),
            name: "样本外 OOS 夏普".into(),
            metric: "oos_sharpe".into(),
            op: ">=".into(),
            threshold: 1.10,
            enabled: true,
            locked: false,
        },
        CustomGateSpec {
            id: "g_dd".into(),
            name: "最大回撤红线".into(),
            metric: "max_dd".into(),
            op: "<=".into(),
            threshold: 12.0,
            enabled: true,
            locked: false,
        },
        CustomGateSpec {
            id: "g_slip".into(),
            name: "偏严滑点压测收益".into(),
            metric: "slippage_cagr".into(),
            op: ">=".into(),
            threshold: 8.0,
            enabled: true,
            locked: false,
        },
        CustomGateSpec {
            id: "g_corr".into(),
            name: "库内低相关性".into(),
            metric: "corr".into(),
            op: "<=".into(),
            threshold: 0.45,
            enabled: true,
            locked: false,
        },
        CustomGateSpec {
            id: "g_dsr".into(),
            name: "DSR 防过拟合".into(),
            metric: "dsr_prob".into(),
            op: ">=".into(),
            threshold: 0.55,
            enabled: true,
            locked: false,
        },
    ]
}

pub fn default_risk_gears() -> Vec<RiskGearConfig> {
    vec![
        RiskGearConfig {
            id: "conservative".into(),
            name: "保守档".into(),
            max_exposure_pct: 60,
            l1_dd_pct: -4.0,
            l2_dd_pct: -7.0,
            l3_dd_pct: -9.0,
            single_cap_pct: 20,
            desc: "偏重回撤控制与高现金缓冲，适合震荡与弱市环境".into(),
        },
        RiskGearConfig {
            id: "balanced".into(),
            name: "均衡档".into(),
            max_exposure_pct: 85,
            l1_dd_pct: -6.0,
            l2_dd_pct: -10.0,
            l3_dd_pct: -12.0,
            single_cap_pct: 25,
            desc: "兼顾趋势收益弹性与三级硬熔断保护（默认推荐）".into(),
        },
        RiskGearConfig {
            id: "aggressive".into(),
            name: "进取档".into(),
            max_exposure_pct: 95,
            l1_dd_pct: -8.0,
            l2_dd_pct: -13.0,
            l3_dd_pct: -16.0,
            single_cap_pct: 35,
            desc: "放宽多头敞口上限，仍强制保留 L3 绝对熔断底线".into(),
        },
    ]
}

pub fn default_risk_modules() -> Vec<RiskModule> {
    vec![
        RiskModule {
            id: "rm_live_lock".into(),
            name: "实盘零托管安全锁".into(),
            category: "合规红线".into(),
            condition_expr: "broker_password_custody == false && live_order_auto == false".into(),
            action_label: "强制锁定模拟盘 / 模板导出".into(),
            enabled: true,
            locked: true,
            is_diy: false,
            summary: "永久禁止托管券商密码与无风控裸奔实盘直连".into(),
        },
        RiskModule {
            id: "rm_single_cap".into(),
            name: "单标的仓位红线".into(),
            category: "集中度防控".into(),
            condition_expr: "target_weight[symbol] <= gear.single_cap_pct".into(),
            action_label: "超限等比裁顶".into(),
            enabled: true,
            locked: false,
            is_diy: false,
            summary: "防止单只标的或 ETF 过度集中放大尾部波动".into(),
        },
        RiskModule {
            id: "rm_limit_st".into(),
            name: "涨跌停与 ST 禁买过滤".into(),
            category: "交易制度".into(),
            condition_expr: "is_st == false && abs(daily_chg) < limit_pct".into(),
            action_label: "拦截挂单并顺延".into(),
            enabled: true,
            locked: false,
            is_diy: false,
            summary: "按 Market Profile 自动过滤 ST 及一字涨跌停无效委托".into(),
        },
        RiskModule {
            id: "rm_hv_damp".into(),
            name: "高波动率动态降仓".into(),
            category: "波动率目标".into(),
            condition_expr: "hv20 > 28% => scale_weight(0.65)".into(),
            action_label: "按波动率倒数降仓".into(),
            enabled: false,
            locked: false,
            is_diy: false,
            summary: "组合 20 日年化波动超阈值时自动收缩风险敞口".into(),
        },
    ]
}

pub fn default_strategy_cards() -> Vec<StrategyCard> {
    let gates = default_custom_gates();
    vec![
        StrategyCard {
            id: "rot_v2".into(),
            tier: "SSS".into(),
            name: "跨资产波动率轮动 v2".into(),
            status: "READY".into(),
            gates_label: "5/5 严苛过闸".into(),
            prompt_dna: "Prompt #P-018".into(),
            models: "DeepSeek-R1 × Gemini × Qwen".into(),
            data_deps: "SparkData (基础行情 · 指数与板块 · 基金与 ETF)".into(),
            market_scope: "多市场通用 · ETF主仓".into(),
            cagr: 18.6,
            oos_sharpe: 1.48,
            max_dd: -8.6,
            corr: 0.24,
            quota: 35,
            params: 3,
            code: r#"# SparkData Studio 确定性策略契约：跨资产波动率轮动 v2 (Prompt #P-018)
import math
from statistics import stdev

def generate_signals(bars, params):
    """基于 20 日动量与波动率倒数定权，弱市切入避险 ETF（纯示例，非投资建议）"""
    lookback = int(params.get("lookback", 20))
    stop_loss = float(params.get("stop_loss", 0.08))
    signals = []
    for i in range(len(bars)):
        if i < lookback:
            signals.append(0.0)
            continue
        win = [bars[j]["close"] for j in range(i - lookback, i + 1)]
        mom = win[-1] / win[0] - 1.0
        rets = [win[k] / win[k - 1] - 1.0 for k in range(1, len(win))]
        vol = stdev(rets) * math.sqrt(252) if len(rets) > 2 else 0.15
        if mom > 0.015 and vol < 0.30:
            weight = min(0.95, round(0.16 / max(vol, 0.08), 2))
            signals.append(weight)
        elif mom < -stop_loss:
            signals.append(0.0)
        else:
            signals.append(0.30)
    return signals
"#
            .into(),
            custom_gates: gates.clone(),
            annual_returns: vec![
                ("21".into(), 14.2),
                ("22".into(), -3.8),
                ("23".into(), 16.5),
                ("24".into(), 24.1),
                ("25".into(), 19.4),
                ("26".into(), 11.8),
            ],
            spark_points: vec![1.00, 1.06, 1.04, 1.14, 1.21, 1.29, 1.38, 1.46, 1.54],
            created_at: "2026-12-07".into(),
            incubation_days: 0,
            incubation_nav: 1.0,
            incubation_max_dd: 0.0,
            incubation_last_date: String::new(),
            incubation_log: vec![],
            crown_verified: false,
            origin_tag: "自研过闸".into(),
            community_source_id: String::new(),
        },
        StrategyCard {
            id: "mr_v3".into(),
            tier: "SSS".into(),
            name: "非空头低波均值回归 v3".into(),
            status: "ACTIVE".into(),
            gates_label: "5/5 严苛过闸".into(),
            prompt_dna: "Prompt #P-011".into(),
            models: "Gemini 2.5 Pro × DeepSeek-R1".into(),
            data_deps: "SparkData (基础行情 · 财务与基本面 · 估值与因子)".into(),
            market_scope: "多市场通用 · 震荡低吸".into(),
            cagr: 15.4,
            oos_sharpe: 1.36,
            max_dd: -7.4,
            corr: 0.19,
            quota: 25,
            params: 4,
            code: r#"# SparkData Studio 确定性策略契约：非空头低波均值回归 v3 (Prompt #P-011)
from statistics import mean

def generate_signals(bars, params):
    """60 日均线多头过滤下的短期超卖回踩均值回归（纯示例，非投资建议）"""
    ma_long = int(params.get("ma_long", 60))
    signals = []
    for i in range(len(bars)):
        if i < ma_long:
            signals.append(0.0)
            continue
        closes = [bars[j]["close"] for j in range(i - ma_long + 1, i + 1)]
        m60 = mean(closes)
        m10 = mean(closes[-10:])
        px = closes[-1]
        if px > m60 and px < m10 * 0.985:
            signals.append(0.85)
        elif px < m60 * 0.97:
            signals.append(0.0)
        else:
            signals.append(0.45)
    return signals
"#
            .into(),
            custom_gates: gates.clone(),
            annual_returns: vec![
                ("21".into(), 11.6),
                ("22".into(), 2.4),
                ("23".into(), 13.8),
                ("24".into(), 18.2),
                ("25".into(), 16.0),
                ("26".into(), 9.5),
            ],
            spark_points: vec![1.00, 1.04, 1.08, 1.12, 1.18, 1.24, 1.31, 1.38, 1.44],
            created_at: "2026-12-06".into(),
            incubation_days: 0,
            incubation_nav: 1.0,
            incubation_max_dd: 0.0,
            incubation_last_date: String::new(),
            incubation_log: vec![],
            crown_verified: false,
            origin_tag: "自研过闸".into(),
            community_source_id: String::new(),
        },
        StrategyCard {
            id: "div_v1".into(),
            tier: "S".into(),
            name: "红利低波防守增强 v1".into(),
            status: "ACTIVE".into(),
            gates_label: "自定 4/4 过闸".into(),
            prompt_dna: "Prompt #P-009".into(),
            models: "DeepSeek-R1 单模型".into(),
            data_deps: "SparkData (基础行情 · 基金与 ETF)".into(),
            market_scope: "防守底仓 · 低回撤".into(),
            cagr: 11.8,
            oos_sharpe: 1.15,
            max_dd: -6.2,
            corr: 0.31,
            quota: 20,
            params: 3,
            code: r#"# SparkData Studio 确定性策略契约：红利低波防守增强 v1 (Prompt #P-009)
from statistics import mean

def generate_signals(bars, params):
    """低波红利 ETF 趋势守护，跌破 40 日均线收缩防守"""
    signals = []
    for i in range(len(bars)):
        if i < 40:
            signals.append(0.5)
            continue
        m40 = mean(bars[j]["close"] for j in range(i - 39, i + 1))
        signals.append(0.80 if bars[i]["close"] >= m40 else 0.25)
    return signals
"#
            .into(),
            custom_gates: gates.clone(),
            annual_returns: vec![
                ("21".into(), 8.9),
                ("22".into(), 4.1),
                ("23".into(), 10.2),
                ("24".into(), 14.5),
                ("25".into(), 11.3),
                ("26".into(), 6.4),
            ],
            spark_points: vec![1.00, 1.03, 1.06, 1.10, 1.13, 1.17, 1.22, 1.26, 1.31],
            created_at: "2026-12-05".into(),
            incubation_days: 0,
            incubation_nav: 1.0,
            incubation_max_dd: 0.0,
            incubation_last_date: String::new(),
            incubation_log: vec![],
            crown_verified: false,
            origin_tag: "自研过闸".into(),
            community_source_id: String::new(),
        },
        StrategyCard {
            id: "sec_v1".into(),
            tier: "S".into(),
            name: "行业动量轮动实验 v1".into(),
            status: "ACTIVE".into(),
            gates_label: "自定 3/3 过闸".into(),
            prompt_dna: "Prompt #P-021".into(),
            models: "Qwen-Max × DeepSeek".into(),
            data_deps: "SparkData (基础行情 · 指数与板块)".into(),
            market_scope: "SW2021 行业轮动 · 孵化".into(),
            cagr: 14.2,
            oos_sharpe: 1.09,
            max_dd: -10.4,
            corr: 0.42,
            quota: 15,
            params: 4,
            code: r#"# SparkData Studio 确定性策略契约：行业动量轮动实验 v1 (Prompt #P-021)
def generate_signals(bars, params):
    signals = []
    for i in range(len(bars)):
        if i < 20:
            signals.append(0.0)
        else:
            mom = bars[i]["close"] / bars[i - 20]["close"] - 1.0
            signals.append(0.75 if mom > 0.02 else 0.0)
    return signals
"#
            .into(),
            custom_gates: gates.clone(),
            annual_returns: vec![
                ("21".into(), 16.4),
                ("22".into(), -7.2),
                ("23".into(), 9.1),
                ("24".into(), 21.8),
                ("25".into(), 13.5),
                ("26".into(), 8.2),
            ],
            spark_points: vec![1.00, 1.07, 0.99, 1.09, 1.18, 1.25, 1.32, 1.36, 1.40],
            created_at: "2026-12-05".into(),
            incubation_days: 0,
            incubation_nav: 1.0,
            incubation_max_dd: 0.0,
            incubation_last_date: String::new(),
            incubation_log: vec![],
            crown_verified: false,
            origin_tag: "自研过闸".into(),
            community_source_id: String::new(),
        },
        StrategyCard {
            id: "ma_base".into(),
            tier: "A".into(),
            name: "双均线趋势基线".into(),
            status: "PAUSED".into(),
            gates_label: "内置对照基线".into(),
            prompt_dna: "内置模板".into(),
            models: "Rust 原生引擎".into(),
            data_deps: "SparkData (基础行情)".into(),
            market_scope: "免 Python 开箱基线".into(),
            cagr: 8.4,
            oos_sharpe: 0.88,
            max_dd: -11.5,
            corr: 0.58,
            quota: 0,
            params: 2,
            code: r#"# SparkData Studio 内置对照基线：双均线趋势（10/30 日均线）
from statistics import mean

def generate_signals(bars, params):
    signals = []
    for i in range(len(bars)):
        if i < 30:
            signals.append(0.0)
            continue
        m10 = mean(bars[j]["close"] for j in range(i - 9, i + 1))
        m30 = mean(bars[j]["close"] for j in range(i - 29, i + 1))
        signals.append(1.0 if m10 > m30 else 0.0)
    return signals
"#
            .into(),
            custom_gates: gates.clone(),
            annual_returns: vec![
                ("21".into(), 9.2),
                ("22".into(), -8.4),
                ("23".into(), 4.5),
                ("24".into(), 15.2),
                ("25".into(), 7.8),
                ("26".into(), 4.1),
            ],
            spark_points: vec![1.00, 1.03, 0.96, 1.01, 1.08, 1.12, 1.16, 1.19, 1.22],
            created_at: "2026-12-01".into(),
            incubation_days: 0,
            incubation_nav: 1.0,
            incubation_max_dd: 0.0,
            incubation_last_date: String::new(),
            incubation_log: vec![],
            crown_verified: false,
            origin_tag: "内置基线".into(),
            community_source_id: String::new(),
        },
        StrategyCard {
            id: "hf_old".into(),
            tier: "ARCH".into(),
            name: "高频 3 日短线反转旧版".into(),
            status: "ARCHIVED".into(),
            gates_label: "摩擦压测退化".into(),
            prompt_dna: "Prompt #P-003".into(),
            models: "历史试验归档".into(),
            data_deps: "SparkData (基础行情)".into(),
            market_scope: "已沉淀入失败记忆库".into(),
            cagr: 2.1,
            oos_sharpe: 0.32,
            max_dd: -16.8,
            corr: 0.47,
            quota: 0,
            params: 5,
            code: "# 已归档：高换手在偏严滑点压测下净值显著衰减，仅留档溯源\n".into(),
            custom_gates: gates,
            annual_returns: vec![
                ("21".into(), 5.1),
                ("22".into(), -12.4),
                ("23".into(), -2.8),
                ("24".into(), 6.2),
                ("25".into(), 1.4),
                ("26".into(), -1.2),
            ],
            spark_points: vec![1.00, 1.02, 0.91, 0.89, 0.94, 0.95, 0.93, 0.96, 0.95],
            created_at: "2026-11-28".into(),
            incubation_days: 0,
            incubation_nav: 1.0,
            incubation_max_dd: 0.0,
            incubation_last_date: String::new(),
            incubation_log: vec![],
            crown_verified: false,
            origin_tag: "历史归档".into(),
            community_source_id: String::new(),
        },
    ]
}

pub fn default_shadow_positions() -> Vec<ShadowPosition> {
    // 诚实冷启动：零虚假演示持仓，等待用户启用策略并执行模拟调仓或盘后孵化后真实建仓
    Vec::new()
}

pub fn default_shadow_orders() -> Vec<ShadowOrder> {
    // 诚实冷启动：零虚假演示成交流水
    Vec::new()
}

pub fn default_attributions() -> Vec<AttributionLog> {
    // 诚实冷启动：零虚假历史周归因，待完成盘后结算或交割单 CSV 对账后真实生成
    Vec::new()
}

/// 8 大现网已上线 SparkData 官方模块能力矩阵（1:1 对齐现网 `/v1/catalog/modules` 与 `/v1/billing/pricing`：8 模块 / 197 接口）。
/// 免 Key 体验仅包含免费版 `basic`（基础行情 27 接口）；其余 7 大模块需填入有效 SparkData API Key 并开通对应权限后方可启用采集。
pub fn sparkdata_module_catalog(
    authenticated: bool,
    live_modules: &[Value],
    enabled_codes: &[String],
    unlocked_codes: Option<&[String]>,
) -> Vec<Value> {
    struct Def {
        code: &'static str,
        tag: &'static str,
        name: &'static str,
        default_ops: u64,
        free_included: bool,
        tier_label: &'static str,
        price_hint: &'static str,
        desc: &'static str,
    }
    const DEFS: &[Def] = &[
        Def {
            code: "basic",
            tag: "BASIC",
            name: "基础行情",
            default_ops: 27,
            free_included: true,
            tier_label: "免费版含",
            price_hint: "免费版含 · 公开示例免 Key",
            desc: "显式前/后/不复权日线、证券基础资料、停复牌与交易日历",
        },
        Def {
            code: "financial",
            tag: "FIN",
            name: "财务与基本面",
            default_ops: 41,
            free_included: false,
            tier_label: "标准模块",
            price_hint: "+¥15/月 · 填 Key 解锁",
            desc: "资产负债/利润/现金流三表与公告披露日 PIT 无前视对齐",
        },
        Def {
            code: "index_sector",
            tag: "IDX",
            name: "指数与板块",
            default_ops: 35,
            free_included: false,
            tier_label: "标准模块",
            price_hint: "+¥15/月 · 填 Key 解锁",
            desc: "宽基指数历史成分权重、申万 SW2021 行业与概念板块",
        },
        Def {
            code: "capital",
            tag: "CAP",
            name: "资金与交易",
            default_ops: 14,
            free_included: false,
            tier_label: "标准模块",
            price_hint: "+¥15/月 · 填 Key 解锁",
            desc: "个股/行业/概念资金流向、融资融券、龙虎榜与股东筹码",
        },
        Def {
            code: "valuation",
            tag: "VAL",
            name: "估值与因子",
            default_ops: 12,
            free_included: false,
            tier_label: "标准模块",
            price_hint: "+¥15/月 · 填 Key 解锁",
            desc: "PE-TTM / PB / PS / 股息率历史分位与波动率风格因子",
        },
        Def {
            code: "fund",
            tag: "FUND",
            name: "基金与 ETF",
            default_ops: 50,
            free_included: false,
            tier_label: "标准模块",
            price_hint: "+¥15/月 · 填 Key 解锁",
            desc: "公募基金与场内 ETF 净值、份额、折溢价及重仓明细",
        },
        Def {
            code: "research",
            tag: "RES",
            name: "一致预期与评级",
            default_ops: 10,
            free_included: false,
            tier_label: "进阶模块",
            price_hint: "+¥29/月 · 填 Key 解锁",
            desc: "卖方一致预期、盈利预测与机构调研纪要（多空辩论原料）",
        },
        Def {
            code: "intraday",
            tag: "INTRA",
            name: "日内分时行情",
            default_ops: 8,
            free_included: false,
            tier_label: "进阶模块",
            price_hint: "+¥39/月 · 填 Key 解锁",
            desc: "分钟级价格快照与日内成交量额，支持日内风控与精细滑点测算",
        },
    ];

    DEFS.iter()
        .map(|d| {
            let live = live_modules
                .iter()
                .find(|m| m["code"].as_str() == Some(d.code) || m["id"].as_str() == Some(d.code));
            let ops = live
                .and_then(|m| {
                    m["on_sale_count"]
                        .as_u64()
                        .or_else(|| m["operation_count"].as_u64())
                })
                .filter(|v| *v > 0)
                .unwrap_or(d.default_ops);
            let name = live
                .and_then(|m| m["name_zh"].as_str().or_else(|| m["name"].as_str()))
                .filter(|s| !s.trim().is_empty())
                .unwrap_or(d.name);
            let unlocked = if d.free_included {
                true
            } else if !authenticated {
                false
            } else if let Some(list) = unlocked_codes {
                list.iter().any(|c| c == d.code)
            } else {
                true
            };
            let enabled = unlocked && enabled_codes.iter().any(|c| c == d.code);
            json!({
                "code": d.code,
                "tag": d.tag,
                "name": name,
                "ops": ops,
                "free_included": d.free_included,
                "free_preview": d.free_included,
                "tier_label": d.tier_label,
                "price_hint": d.price_hint,
                "unlocked": unlocked,
                "enabled": enabled,
                "desc": d.desc
            })
        })
        .collect()
}

/// 默认中性客观投研档案（标准 A 股/ETF、零荐股、零买卖评级、零目标价；结构与前端 100% 统一）。
pub fn default_research_report(symbol: &str, name: &str) -> Value {
    match symbol {
        "XSHG:600519" => json!({
            "symbol": "XSHG:600519",
            "name": "贵州茅台",
            "sector": "白酒消费 · 沪深300成分",
            "price": "¥1,542.00",
            "chg": "+1.42%",
            "is_neg": false,
            "pe": "21.8x", "pe_pct": 24, "pb": "7.9x", "pb_pct": 28,
            "roe": "32.4%", "hv20": "18.2%", "rv_days": "距下次定期报告 42 天",
            "zone_tag": "支撑 1,465 · 压力 1,620",
            "total_score": 84,
            "debate_mode": "grounded_offline",
            "data_source": "sparkdata_public_preview",
            "awake_experts": ["量价与技术分析师"],
            "sleeping_experts": ["财报 PIT 排雷专家", "估值分位分析师", "资金与筹码追踪官", "机构预期辩论官"],
            "scores": [
                {"name": "盈利质量", "score": 96},
                {"name": "现金流含金量", "score": 94},
                {"name": "估值水位", "score": 82},
                {"name": "波动稳定度", "score": 78},
                {"name": "趋势动量", "score": 70}
            ],
            "pros": "历史 ROE 长期稳定，20 日年化波动率低于市场均值，估值处于近 5 年偏低分位。",
            "risks": "消费周期与批价波动影响阶段性增速斜率；中期 60 日均线走平，需关注季度合同负债与量能变化。",
            "bulls": [
                {
                    "title": "低波蓝筹特征与均线支撑 [基础行情]",
                    "body": "20 日年化波动率维持 18.2% 相对温和区间，近 60 日下方支撑位清晰，适合波动率倒数定仓观察。",
                    "module_code": "basic",
                    "module_name": "基础行情",
                    "expert": "量价与技术分析师"
                },
                {
                    "title": "盈利韧性与现金流含金量 [财务与基本面]",
                    "body": "经营现金流净额与归母净利润历史比值稳定，点亮「财务与基本面」原料卡后可自动更新最新 PIT 季报切片。",
                    "module_code": "financial",
                    "module_name": "财务与基本面",
                    "expert": "财报 PIT 排雷专家"
                },
                {
                    "title": "历史估值分位处于偏低区间 [估值与因子]",
                    "body": "PE-TTM 参考水位位于近 5 年偏低分位区间，点亮「估值与因子」原料卡后可实时跟踪历史分位变动。",
                    "module_code": "valuation",
                    "module_name": "估值与因子",
                    "expert": "估值分位分析师"
                }
            ],
            "bears": [
                {
                    "title": "中期均线仍处震荡整理区 [基础行情]",
                    "body": "价格在 60 日均线附近反复拉锯，成交量尚未持续放大，短线难以独立走出单边强趋势。",
                    "module_code": "basic",
                    "module_name": "基础行情",
                    "expert": "量价与技术分析师"
                },
                {
                    "title": "需求修复节奏存在不确定性 [一致预期与评级]",
                    "body": "商务宴请及渠道批价波动影响阶段性增速预期，点亮「一致预期与评级」可拉取最新盈利预测修正。",
                    "module_code": "research",
                    "module_name": "一致预期与评级",
                    "expert": "机构预期辩论官"
                },
                {
                    "title": "权重资金波动传导 [资金与交易]",
                    "body": "作为核心权重股易受指数整体风险偏好影响，点亮「资金与交易」可追踪主力资金净流向与融资变化。",
                    "module_code": "capital",
                    "module_name": "资金与交易",
                    "expert": "资金与筹码追踪官"
                }
            ],
            "judge": "多空核心分歧集中在「低波动高现金流底仓属性」与「短期消费增速及量能斜率」；客观观察指标为 60 日均线支撑有效性及最新季报现金流指标。",
            "fin_rows": [
                {"period": "2025E (参考预期)", "rev": "+11.2%", "net": "+12.1%", "roe": "31.8%", "ocf": "1.04"},
                {"period": "2024A", "rev": "+15.4%", "net": "+15.1%", "roe": "32.4%", "ocf": "1.06"},
                {"period": "2023A", "rev": "+18.0%", "net": "+19.2%", "roe": "34.1%", "ocf": "1.02"},
                {"period": "2022A", "rev": "+16.5%", "net": "+19.5%", "roe": "30.3%", "ocf": "0.99"}
            ],
            "memo_thesis": "现金流与 ROE 质量突出、波动率克制，适合纳入个人观察标的池结合均线过滤与波动率定仓做样本外验证。",
            "memo_quant_hint": "可提取「60 日均线多头过滤 + 18% 目标波动率倒数定仓 + 8% 追踪止损」送入 AI 策略研究室做样本外验真。",
            "memo": {
                "thesis": "现金流与 ROE 质量突出、波动率克制，适合纳入个人观察标的池结合均线过滤与波动率定仓做样本外验证。",
                "quant_hint": "可提取「60 日均线多头过滤 + 18% 目标波动率倒数定仓 + 8% 追踪止损」送入 AI 策略研究室做样本外验真。"
            },
            "prices": [1490.0, 1502.0, 1488.0, 1515.0, 1524.0, 1510.0, 1536.0, 1542.0],
            "curve": [1490.0, 1502.0, 1488.0, 1515.0, 1524.0, 1510.0, 1536.0, 1542.0]
        }),
        "XSHE:300750" => json!({
            "symbol": "XSHE:300750",
            "name": "宁德时代",
            "sector": "电力设备 · 创业板核心成分",
            "price": "¥258.40",
            "chg": "+2.15%",
            "is_neg": false,
            "pe": "22.4x", "pe_pct": 31, "pb": "4.6x", "pb_pct": 29,
            "roe": "23.8%", "hv20": "24.9%", "rv_days": "距下次定期报告 38 天",
            "zone_tag": "支撑 238 · 压力 276",
            "total_score": 82,
            "debate_mode": "grounded_offline",
            "data_source": "sparkdata_public_preview",
            "awake_experts": ["量价与技术分析师"],
            "sleeping_experts": ["财报 PIT 排雷专家", "估值分位分析师", "资金与筹码追踪官", "机构预期辩论官"],
            "scores": [
                {"name": "盈利韧性", "score": 88},
                {"name": "现金流", "score": 90},
                {"name": "估值水位", "score": 79},
                {"name": "趋势动量", "score": 86},
                {"name": "低波属性", "score": 67}
            ],
            "pros": "20 日动量表现强于宽基，站稳中短期均线区间，创业板 20% 涨跌停弹性较高。",
            "risks": "20 日年化波动率 24.9% 高于宽基均值，上游材料周期与海外贸易政策可能放大短期回撤。",
            "bulls": [
                {
                    "title": "量价趋势动量结构健康 [基础行情]",
                    "body": "站稳 20/60 日均线多头区间，近 20 日动量保持正向且量价配合顺畅。",
                    "module_code": "basic",
                    "module_name": "基础行情",
                    "expert": "量价与技术分析师"
                },
                {
                    "title": "储能与动力双轮驱动现金流 [财务与基本面]",
                    "body": "历史经营现金流充沛，点亮「财务与基本面」原料卡后可自动对齐最新 PIT 季报毛利率与现金流。",
                    "module_code": "financial",
                    "module_name": "财务与基本面",
                    "expert": "财报 PIT 排雷专家"
                },
                {
                    "title": "估值分位处于历史中低区 [估值与因子]",
                    "body": "当前 PE/PB 历史分位相对克制，点亮「估值与因子」可动态跟踪估值水位与动量共振。",
                    "module_code": "valuation",
                    "module_name": "估值与因子",
                    "expert": "估值分位分析师"
                }
            ],
            "bears": [
                {
                    "title": "高波动率放大阶段回撤 [基础行情]",
                    "body": "HV20 达 24.9% 且创业板涨跌幅上限为 20%，策略回测中必须施加波动率倒数降仓约束。",
                    "module_code": "basic",
                    "module_name": "基础行情",
                    "expert": "量价与技术分析师"
                },
                {
                    "title": "海外贸易与产能周期扰动 [一致预期与评级]",
                    "body": "外部政策与行业产能出清节奏存在阶段不确定性，点亮「一致预期与评级」可跟踪机构预期变动。",
                    "module_code": "research",
                    "module_name": "一致预期与评级",
                    "expert": "机构预期辩论官"
                },
                {
                    "title": "成长板块资金轮动较快 [资金与交易]",
                    "body": "赛道资金高低切换频繁，点亮「资金与交易」可监控主力资金流与融资余额变化。",
                    "module_code": "capital",
                    "module_name": "资金与交易",
                    "expert": "资金与筹码追踪官"
                }
            ],
            "judge": "多空分歧集中在「龙头趋势动量与盈利韧性」与「24.9% 较高波动及外部政策扰动」；重点观察 20 日均线支撑与波动率目标仓位控制。",
            "fin_rows": [
                {"period": "2025E (参考预期)", "rev": "+16.8%", "net": "+21.4%", "roe": "24.1%", "ocf": "1.36"},
                {"period": "2024A", "rev": "+8.4%", "net": "+15.8%", "roe": "23.8%", "ocf": "1.42"},
                {"period": "2023A", "rev": "+22.0%", "net": "+43.6%", "roe": "24.2%", "ocf": "1.65"},
                {"period": "2022A", "rev": "+152.1%", "net": "+92.9%", "roe": "22.7%", "ocf": "1.31"}
            ],
            "memo_thesis": "兼具趋势动量弹性与龙头现金流质量，但波动率显著高于防御蓝筹，策略设计需严控单标仓位上限与止损。",
            "memo_quant_hint": "可提取「均线多头 + 20 日波动率倒数定仓 + 2.0×波动率追踪止损」送入 AI 策略研究室检验样本外表现。",
            "memo": {
                "thesis": "兼具趋势动量弹性与龙头现金流质量，但波动率显著高于防御蓝筹，策略设计需严控单标仓位上限与止损。",
                "quant_hint": "可提取「均线多头 + 20 日波动率倒数定仓 + 2.0×波动率追踪止损」送入 AI 策略研究室检验样本外表现。"
            },
            "prices": [238.0, 241.5, 246.0, 244.2, 250.8, 253.4, 255.1, 258.4],
            "curve": [238.0, 241.5, 246.0, 244.2, 250.8, 253.4, 255.1, 258.4]
        }),
        _ => {
            let is_etf = symbol.contains(":51")
                || symbol.contains(":15")
                || symbol.contains(":56")
                || symbol.contains(":58");
            let (px_str, chg_str) = match symbol {
                "XSHG:510300" => ("¥3.982", "-0.35%"),
                "XSHG:518880" => ("¥5.842", "+0.48%"),
                "XSHG:510880" => ("¥3.146", "+0.22%"),
                "XSHE:159915" => ("¥2.186", "+0.45%"),
                _ => ("待同步", "0.00%"),
            };
            let fin_rows = if is_etf {
                json!([
                    {"period": "场内交易成本", "rev": "免印花税", "net": "按手 100 份", "roe": "宽基/行业分散", "ocf": "点击同步刷新量价"},
                    {"period": "风险结构", "rev": "无单票暴雷", "net": "存在 Beta 波动", "roe": "需趋势过滤", "ocf": "适配波动定权"}
                ])
            } else {
                json!([
                    {"period": "待实采切片", "rev": "—", "net": "—", "roe": "—", "ocf": "开通「财务与基本面」并点击同步拉取真实财报"}
                ])
            };
            json!({
                "symbol": symbol,
                "name": name,
                "sector": if is_etf { "场内 ETF · 卖出免印花税" } else { "中国 A 股观察标的 · 卖出收印花税" },
                "price": px_str,
                "chg": chg_str,
                "is_neg": chg_str.starts_with('-'),
                "pe": if is_etf { "指数估值" } else { "待实采" },
                "pe_pct": 0,
                "pb": if is_etf { "—" } else { "待实采" },
                "pb_pct": 0,
                "roe": if is_etf { "ETF 组合" } else { "待实采" },
                "hv20": "待实算",
                "rv_days": if is_etf { "宽基组合无单票财报期" } else { "关注定期报告披露窗" },
                "zone_tag": "点击「同步并开展辩论」实时拉取 K 线计算",
                "total_score": 0,
                "debate_mode": "pending_sync",
                "data_source": "pending_sync",
                "awake_experts": ["量价与技术分析师"],
                "sleeping_experts": ["财报 PIT 排雷专家", "估值分位分析师", "资金与筹码追踪官", "机构预期辩论官"],
                "scores": [
                    {"name": "量价趋势", "score": 0},
                    {"name": "波动控制", "score": 0},
                    {"name": "估值水位", "score": 0},
                    {"name": "财报质量", "score": 0},
                    {"name": "流动性", "score": 0}
                ],
                "pros": if is_etf {
                    "场内 ETF 交易摩擦低且天然规避单票非系统性风险，点击上方同步按钮即可基于真实 K 线实算量价结构与多空辩论。"
                } else {
                    "当前标的尚未拉取本机真实切片，请点击「同步并开展辩论」拉取真实行情；点亮财务/估值/一致预期模块后将自动注入真实财报与估值数据。"
                },
                "risks": "严禁在未拉取真实行情与财务切片前凭空预设估值结论；请以实采 K 线与公告日 PIT 财报为准。",
                "bulls": [
                    {
                        "title": "待拉取真实 K 线实算量价结构 [基础行情]",
                        "body": "点击「同步并开展辩论」后将由后端实时计算 MA20 / MA60 / HV20 / 支撑压力位。",
                        "module_code": "basic",
                        "module_name": "基础行情",
                        "expert": "量价与技术分析师"
                    }
                ],
                "bears": [
                    {
                        "title": "未同步真实切片前不生成假设估值 [风控提示]",
                        "body": if is_etf {
                            "ETF 仍面临市场系统性 Beta 下行风险，需配合均线趋势滤网与回撤红线。"
                        } else {
                            "个股存在定期报告波动与估值回撤风险，建议结合「财务与基本面」「估值与因子」模块做 PIT 交叉核验。"
                        },
                        "module_code": "basic",
                        "module_name": "基础行情",
                        "expert": "量价与技术分析师"
                    }
                ],
                "judge": "当前为初始待同步状态，未展示任何虚构 PE/PB/ROE 数值；点击「同步并开展辩论」后将基于实采数据生成客观研究结论。",
                "fin_rows": fin_rows,
                "memo_thesis": "先同步真实历史行情与财务/估值切片，再结合个人风控档位提取可量化规则。",
                "memo_quant_hint": "完成同步后可将实算趋势与波动参数一键送入 AI 策略研究室做样本外回测验真。",
                "memo": {
                    "thesis": "先同步真实历史行情与财务/估值切片，再结合个人风控档位提取可量化规则。",
                    "quant_hint": "完成同步后可将实算趋势与波动参数一键送入 AI 策略研究室做样本外回测验真。"
                },
                "prices": [],
                "curve": []
            })
        }
    }
}
