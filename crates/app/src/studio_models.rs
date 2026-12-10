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
    #[serde(default)]
    pub price_basis: String,
    #[serde(default)]
    pub price_as_of: String,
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

pub fn default_untested_status() -> String {
    "untested".into()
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
    #[serde(default = "default_untested_status")]
    pub test_status: String, // "untested" | "passed" | "failed"
    #[serde(default)]
    pub last_tested_at: String,
    #[serde(default)]
    pub last_test_message: String,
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
    pub tier: String, // "B" | "A" | "S" | "SS" | "SSS"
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
    #[serde(default)]
    pub proven_30d: bool,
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
            price_basis: String::new(),
            price_as_of: String::new(),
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
            price_basis: String::new(),
            price_as_of: String::new(),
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
            price_basis: String::new(),
            price_as_of: String::new(),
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
            price_basis: String::new(),
            price_as_of: String::new(),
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
            price_basis: String::new(),
            price_as_of: String::new(),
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
            price_basis: String::new(),
            price_as_of: String::new(),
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
            latency_ms: 0,
            enabled: true,
            test_status: "untested".into(),
            last_tested_at: String::new(),
            last_test_message: String::new(),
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
            latency_ms: 0,
            enabled: true,
            test_status: "untested".into(),
            last_tested_at: String::new(),
            last_test_message: String::new(),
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
            latency_ms: 0,
            enabled: true,
            test_status: "untested".into(),
            last_tested_at: String::new(),
            last_test_message: String::new(),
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
            latency_ms: 0,
            enabled: true,
            test_status: "untested".into(),
            last_tested_at: String::new(),
            last_test_message: String::new(),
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
            tier: "S".into(),
            name: "跨资产波动率轮动 v2".into(),
            status: "READY".into(),
            gates_label: "6/6 标准过闸".into(),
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
            proven_30d: false,
            origin_tag: "自研过闸".into(),
            community_source_id: String::new(),
        },
        StrategyCard {
            id: "mr_v3".into(),
            tier: "A".into(),
            name: "非空头低波均值回归 v3".into(),
            status: "ACTIVE".into(),
            gates_label: "5/6 精良观察".into(),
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
            proven_30d: false,
            origin_tag: "自研过闸".into(),
            community_source_id: String::new(),
        },
        StrategyCard {
            id: "div_v1".into(),
            tier: "A".into(),
            name: "红利低波防守增强 v1".into(),
            status: "ACTIVE".into(),
            gates_label: "4/6 精良观察".into(),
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
            proven_30d: false,
            origin_tag: "自研过闸".into(),
            community_source_id: String::new(),
        },
        StrategyCard {
            id: "sec_v1".into(),
            tier: "B".into(),
            name: "行业动量轮动实验 v1".into(),
            status: "ACTIVE".into(),
            gates_label: "3/6 原坯待磨".into(),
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
            proven_30d: false,
            origin_tag: "自研过闸".into(),
            community_source_id: String::new(),
        },
        StrategyCard {
            id: "ma_base".into(),
            tier: "B".into(),
            name: "双均线趋势基线".into(),
            status: "PAUSED".into(),
            gates_label: "内置对照原坯".into(),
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
            proven_30d: false,
            origin_tag: "内置基线".into(),
            community_source_id: String::new(),
        },
        StrategyCard {
            id: "hf_old".into(),
            tier: "B".into(),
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
            proven_30d: false,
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
                if authenticated {
                    unlocked_codes.is_none_or(|list| list.iter().any(|c| c == d.code))
                } else {
                    true
                }
            } else if !authenticated {
                false
            } else if let Some(list) = unlocked_codes {
                list.iter().any(|c| c == d.code)
            } else {
                false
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

/// 默认中性客观投研档案（标准 A 股/ETF、零荐股、零买卖评级、零目标价；结构与前端 100% 统一，内置规范 6 章节基线）。
pub fn default_research_report(symbol: &str, name: &str) -> Value {
    let mut rep = match symbol {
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
    };
    populate_baseline_6_sections(&mut rep);
    rep
}

/// 统计研报总字数（中文字符 + 连续英数单词计数）。
pub fn count_report_words(markdown: &str) -> usize {
    let mut cnt = 0usize;
    let mut in_ascii_word = false;
    for ch in markdown.chars() {
        if ch.is_ascii_alphanumeric() {
            if !in_ascii_word {
                cnt += 1;
                in_ascii_word = true;
            }
        } else {
            in_ascii_word = false;
            if !ch.is_whitespace() && !matches!(ch, '#' | '|' | '-' | '*' | '>' | '`') {
                cnt += 1;
            }
        }
    }
    cnt
}

/// 由结构化 6 章节研报对象统一渲染完整长版 Markdown 档案（附精简中性技术说明）。
pub fn build_full_markdown_from_report(rep: &Value) -> String {
    let sym = rep["symbol"].as_str().unwrap_or("—");
    let name = rep["name"].as_str().unwrap_or(sym);
    let sector = rep["sector"].as_str().unwrap_or("中国 A 股 / 场内 ETF");
    let price = rep["price"].as_str().unwrap_or("—");
    let chg = rep["chg"].as_str().unwrap_or("0.00%");
    let basis_label = rep["price_basis_label"]
        .as_str()
        .filter(|s| !s.is_empty())
        .unwrap_or("历史参考快照");
    let engine_label = rep["engine_label"]
        .as_str()
        .or_else(|| rep["debate_models"].as_str())
        .filter(|s| !s.is_empty())
        .unwrap_or("量化数据研报");
    let data_src = rep["data_source"].as_str().unwrap_or("sparkdata");

    let mut md = String::with_capacity(4096);
    md.push_str(&format!("# {name}（{sym}）多模块客观投研档案\n\n"));
    md.push_str("| 维度 | 事实记录 |\n| --- | --- |\n");
    md.push_str(&format!("| 标的身份 | {name}（`{sym}`） · {sector} |\n"));
    md.push_str(&format!(
        "| 最新行情与口径 | {price}（{chg}） · {basis_label} |\n"
    ));
    md.push_str(&format!("| 研报生成引擎 | {engine_label} |\n"));
    md.push_str(&format!("| 数据源通道 | `{data_src}` |\n"));
    if let Some(cov) = rep["module_coverage"].as_array()
        && !cov.is_empty()
    {
        let tags: Vec<String> = cov
            .iter()
            .map(|c| {
                let is_cov = c["covered"]
                    .as_bool()
                    .or_else(|| c["collected"].as_bool())
                    .unwrap_or(false);
                let mark = if is_cov { "✓" } else { "○" };
                let nm = c["name"].as_str().unwrap_or("");
                let dt = c["detail"].as_str().unwrap_or("");
                if dt.is_empty() {
                    format!("{mark} {nm}")
                } else {
                    format!("{mark} {nm}（{dt}）")
                }
            })
            .collect();
        md.push_str(&format!("| 数据模块覆盖 | {} |\n", tags.join(" · ")));
    }
    md.push('\n');

    if let Some(sections) = rep["report_sections"].as_array() {
        for sec in sections {
            let title = sec["title"].as_str().unwrap_or("章节");
            let tag = sec["module_tag"]
                .as_str()
                .or_else(|| sec["badge"].as_str())
                .unwrap_or("");
            let expert = sec["expert"].as_str().unwrap_or("");
            md.push_str(&format!("## {title}\n\n"));
            if !tag.is_empty() || !expert.is_empty() {
                md.push_str(&format!("> 数据维度：{tag} ｜ 执笔角色：{expert}\n\n"));
            }
            if let Some(metrics) = sec["key_metrics"]
                .as_array()
                .or_else(|| sec["metrics"].as_array())
                && !metrics.is_empty()
            {
                let caps: Vec<String> = metrics
                    .iter()
                    .filter_map(|m| {
                        let l = m["label"].as_str()?;
                        let v = m["value"].as_str()?;
                        Some(format!("**{l}**：{v}"))
                    })
                    .collect();
                if !caps.is_empty() {
                    md.push_str(&format!("{}\n\n", caps.join(" ｜ ")));
                }
            }
            if let Some(paras) = sec["paragraphs"].as_array() {
                for p in paras.iter().filter_map(Value::as_str) {
                    if !p.trim().is_empty() {
                        md.push_str(p.trim());
                        md.push_str("\n\n");
                    }
                }
            }
            if let Some(bullets) = sec["bullets"]
                .as_array()
                .or_else(|| sec["highlights"].as_array())
                && !bullets.is_empty()
            {
                for b in bullets.iter().filter_map(Value::as_str) {
                    if !b.trim().is_empty() {
                        md.push_str(&format!("- {}\n", b.trim()));
                    }
                }
                md.push('\n');
            }
        }
    }

    if let Some(fin_rows) = rep["fin_rows"].as_array()
        && !fin_rows.is_empty()
    {
        md.push_str("### 附：财务与结构指标切片表\n\n");
        md.push_str("| 报告期 / 维度 | 营收同比 | 归母净利同比 | ROE | 现金流/净利比 |\n");
        md.push_str("| --- | --- | --- | --- | --- |\n");
        for r in fin_rows {
            md.push_str(&format!(
                "| {} | {} | {} | {} | {} |\n",
                r["period"].as_str().unwrap_or("—"),
                r["rev"].as_str().unwrap_or("—"),
                r["net"].as_str().unwrap_or("—"),
                r["roe"].as_str().unwrap_or("—"),
                r["ocf"].as_str().unwrap_or("—"),
            ));
        }
        md.push('\n');
    }

    if let Some(hint) = rep["lab_hypothesis_prompt"]
        .as_str()
        .filter(|s| !s.trim().is_empty())
    {
        md.push_str("### 可量化回测验证假设（AI 策略研究室联动）\n\n");
        md.push_str(&format!("```text\n{}\n```\n\n", hint.trim()));
    }

    md.push_str("---\n\n说明：本文仅讨论数据接口与开发工程实践，示例代码与标的仅作技术演示，不构成投资建议。\n");
    md
}

/// 为冷启动默认投研报告补齐规范 6 章节、模块覆盖芯片组、完整 Markdown 与价格口径基线。
pub fn populate_baseline_6_sections(rep: &mut Value) {
    let sym = rep["symbol"].as_str().unwrap_or("XSHG:600519").to_owned();
    let name = rep["name"].as_str().unwrap_or(&sym).to_owned();
    let sector = rep["sector"]
        .as_str()
        .unwrap_or("中国 A 股观察标的")
        .to_owned();
    let price = rep["price"].as_str().unwrap_or("待同步").to_owned();
    let chg = rep["chg"].as_str().unwrap_or("0.00%").to_owned();
    let hv20 = rep["hv20"].as_str().unwrap_or("待实算").to_owned();
    let zone = rep["zone_tag"].as_str().unwrap_or("待同步").to_owned();
    let pe = rep["pe"].as_str().unwrap_or("—").to_owned();
    let pb = rep["pb"].as_str().unwrap_or("—").to_owned();
    let roe = rep["roe"].as_str().unwrap_or("—").to_owned();
    let pros = rep["pros"].as_str().unwrap_or("").to_owned();
    let risks = rep["risks"].as_str().unwrap_or("").to_owned();
    let judge = rep["judge"].as_str().unwrap_or("").to_owned();
    let thesis = rep["memo_thesis"].as_str().unwrap_or("").to_owned();
    let qhint = rep["memo_quant_hint"].as_str().unwrap_or("").to_owned();
    let is_pending = rep["debate_mode"].as_str() == Some("pending_sync");

    if rep.get("market_session").is_none() {
        rep["market_session"] = json!("post_close");
    }
    if rep.get("price_basis").is_none() {
        rep["price_basis"] = json!(if is_pending {
            "pending_sync"
        } else {
            "today_close"
        });
    }
    if rep.get("price_basis_label").is_none() {
        rep["price_basis_label"] = json!(if is_pending {
            "待点击同步拉取最新行情"
        } else {
            "公开预览基线收盘"
        });
    }
    if rep.get("price_as_of").is_none() {
        rep["price_as_of"] = json!(if is_pending { "" } else { "2026-12-07" });
    }
    if rep.get("price_degraded").is_none() {
        rep["price_degraded"] = json!(false);
    }
    if rep.get("price_notice").is_none() {
        rep["price_notice"] = json!("");
    }
    if rep.get("engine_mode").is_none() {
        rep["engine_mode"] = rep["debate_mode"].clone();
    }
    if rep.get("engine_label").is_none() {
        rep["engine_label"] = json!(if is_pending {
            "待同步实采"
        } else {
            "量化数据研报（配置并测通 LLM 解锁深度自然语言论述）"
        });
    }
    if rep.get("data_modules_used").is_none() {
        rep["data_modules_used"] = json!(["basic"]);
    }
    if rep.get("module_coverage").is_none() {
        rep["module_coverage"] = json!([
            {"code": "basic", "name": "基础行情", "covered": !is_pending, "collected": !is_pending, "status": if is_pending { "pending" } else { "collected" }, "detail": if is_pending { "待同步" } else { "公开日线基线" }},
            {"code": "index_sector", "name": "指数与板块", "covered": false, "collected": false, "status": "skipped_unlit", "detail": "未点亮"},
            {"code": "financial", "name": "财务与基本面", "covered": false, "collected": false, "status": "skipped_unlit", "detail": "未点亮"},
            {"code": "valuation", "name": "估值与因子", "covered": false, "collected": false, "status": "skipped_unlit", "detail": "未点亮"},
            {"code": "capital", "name": "资金与交易", "covered": false, "collected": false, "status": "skipped_unlit", "detail": "未点亮"},
            {"code": "research", "name": "一致预期与评级", "covered": false, "collected": false, "status": "skipped_unlit", "detail": "未点亮"}
        ]);
    }
    if rep.get("lab_hypothesis_prompt").is_none() {
        rep["lab_hypothesis_prompt"] = json!(format!(
            "针对 {name}（{sym}）构建确定性因果量化策略：{}",
            if qhint.is_empty() {
                "采用 20/60 日均线多头过滤叠加 20 日年化波动率倒数定权，跌破近 60 日支撑位执行硬止损，严格遵守 A 股 T+1 与无未来函数约束。"
            } else {
                qhint.as_str()
            }
        ));
    }
    if rep.get("report_sections").is_none() {
        let bull_bullets: Vec<String> = rep["bulls"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|b| {
                let t = b["title"].as_str()?;
                let d = b["body"].as_str().unwrap_or("");
                Some(format!("多方观察 · {t}：{d}"))
            })
            .collect();
        let bear_bullets: Vec<String> = rep["bears"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|b| {
                let t = b["title"].as_str()?;
                let d = b["body"].as_str().unwrap_or("");
                Some(format!("空方审视 · {t}：{d}"))
            })
            .collect();
        let mut debate_bullets = bull_bullets;
        debate_bullets.extend(bear_bullets);

        rep["report_sections"] = json!([
            {
                "id": "sec_1_summary",
                "title": "一、执行摘要与标的画像",
                "module_tag": "基础行情 · 画像",
                "expert": "量价与技术分析师",
                "summary": if pros.is_empty() { format!("{name}（{sym}）客观基线档案") } else { pros.clone() },
                "paragraphs": [
                    format!("{name}（{sym}）归属维度为「{sector}」，当前记录参考价格 {price}（涨跌幅 {chg}）。本档案为冷启动客观基线，点击右上角「重采并启动辩论」即可按当前北京时间交易时段拉取最新真实行情与已点亮模块数据。"),
                    if thesis.is_empty() { "研究视角聚焦于如何将标的特征转化为可回测、有风控边界的确定性量化规则，不做任何主观涨跌预测。".into() } else { thesis.clone() }
                ],
                "bullets": [
                    format!("标的定位：{name}（{sym}） · {sector}"),
                    format!("当前快照：{price}（{chg}）"),
                    "研究原则：仅基于实采客观数据提取策略因子，零主观荐股与零目标价"
                ],
                "key_metrics": [
                    {"label": "参考价格", "value": price},
                    {"label": "涨跌幅", "value": chg},
                    {"label": "所属分类", "value": sector}
                ]
            },
            {
                "id": "sec_2_price_vol",
                "title": "二、量价趋势、波动率与关键区间结构",
                "module_tag": "基础行情 · 量价",
                "expert": "量价与技术分析师",
                "summary": format!("20 日年化波动率 {hv20} · {zone}"),
                "paragraphs": [
                    format!("量价结构层面，当前 20 日年化波动率记录为 {hv20}，客观价格区间锚定于「{zone}」。触发实时重采后，后端将自动补全近 5/20/60/120/250 日多周期涨跌幅、5/20 日均量比、近 20 日阳线占比及距阶段高点回撤幅度。"),
                    "在个人量化交易系统中，波动率与区间支撑位直接决定单标的仓位上限与硬止损触发距离。"
                ],
                "bullets": [
                    format!("已实现波动率（HV20）：{hv20}"),
                    format!("近 60 日关键区间：{zone}"),
                    "点击同步后将按盘前 / 盘中 / 盘后北京时间状态机自动校准最新 K 线与分时口径"
                ],
                "key_metrics": [
                    {"label": "HV20 年化波", "value": hv20},
                    {"label": "关键区间", "value": zone}
                ]
            },
            {
                "id": "sec_3_financial_pit",
                "title": "三、财务质量与 PIT 趋势体检",
                "module_tag": "财务与基本面",
                "expert": "财报 PIT 排雷专家",
                "summary": format!("参考 ROE {roe} · 在数据枢纽点亮「财务与基本面」可实采近 4～8 期 PIT 报表"),
                "paragraphs": [
                    "财务基本面分析严格遵循公告披露日（Point-in-Time, PIT）对齐原则，区分报告期末日与实际公告披露日，杜绝在回测与研究中提前偷看未披露财报。",
                    "当前尚未执行实时付费模块拉取；在「数据枢纽」开通并点亮「财务与基本面」模块后，重采将自动提取近 4～8 个报告期的营收同比、归母净利同比、ROE、利润率、资产负债率及经营现金流含金量趋势。"
                ],
                "bullets": [
                    format!("基线 ROE 记录：{roe}"),
                    "防未来函数约束：财报因子仅在真实披露公告日次一交易日起生效",
                    "未点亮模块严格保持诚实留白，绝不编造未采财务数字"
                ],
                "key_metrics": [
                    {"label": "ROE 参考", "value": roe},
                    {"label": "PIT 状态", "value": "待点亮实采"}
                ]
            },
            {
                "id": "sec_4_val_cap_cons",
                "title": "四、估值水位、资金流向与一致预期",
                "module_tag": "估值 · 资金 · 预期",
                "expert": "估值分位分析师 · 资金与筹码追踪官",
                "summary": format!("PE {pe} / PB {pb} · 点亮估值/资金/预期模块可实算历史分位与主力分档净流向"),
                "paragraphs": [
                    format!("当前估值基线显示 PE 为 {pe}、PB 为 {pb}。在数据枢纽点亮「估值与因子」后，系统将基于历史估值序列实算真实 PE/PB 历史分位，替代静态参考值。"),
                    "点亮「资金与交易」与「一致预期与评级」模块后，系统将进一步采集近 5～10 日主力分档净买入额（超大单+大单净额）与连续净流入天数，以及多年度机构盈利预测覆盖概况（全程经合规净化过滤任何评级与目标价字眼）。"
                ],
                "bullets": [
                    format!("估值快照：PE {pe} ｜ PB {pb}"),
                    "主力资金口径：严格采信超大单+大单分档净买入额，绝不将双边总成交额误读为主动买盘",
                    "一致预期口径：仅提取客观盈利预测增速与覆盖机构家数，0 评级诱导"
                ],
                "key_metrics": [
                    {"label": "PE 参考", "value": pe},
                    {"label": "PB 参考", "value": pb}
                ]
            },
            {
                "id": "sec_5_debate_judge",
                "title": "五、多空核心分歧与裁判客观综述",
                "module_tag": "多空异构交锋",
                "expert": "多空协调裁判席",
                "summary": if judge.is_empty() { "多空双方围绕趋势持续性与波动回撤边界展开客观交叉审视".into() } else { judge.clone() },
                "paragraphs": [
                    if judge.is_empty() { "多空交锋聚焦于当前量价趋势结构的稳定性与潜在回撤风险。".into() } else { judge.clone() },
                    "当您在「模型与数据源设置」中配置并测通 ≥ 2 个异构大模型后，系统将自动分派主笔模型与独立红队模型开展无自审幻觉的深度异构辩论。"
                ],
                "bullets": debate_bullets,
                "key_metrics": [
                    {"label": "辩论引擎", "value": "量化基线待唤醒 LLM"}
                ]
            },
            {
                "id": "sec_6_actionable",
                "title": "六、风险观察清单与可量化策略转化路径",
                "module_tag": "风控 · 策略转化",
                "expert": "量化策略转化官",
                "summary": if qhint.is_empty() { "提取均线趋势过滤与波动率倒数定仓规则送入 AI 策略研究室样本外回测".into() } else { qhint.clone() },
                "paragraphs": [
                    if risks.is_empty() { "任何单维度指标均存在阶段失效可能，必须配合最大回撤硬红线与单标的仓位上限执行。".into() } else { risks.clone() },
                    format!("策略转化路径：{} 可直接点击下方「提取逻辑送入 AI 策略研究室」一键带入当前标的、已采数据模块与结构化策略假设进行沙箱回测验真。", if qhint.is_empty() { "建议以中期均线作为多头环境滤网，按 20 日已实现波动率倒数动态缩放目标仓位。" } else { qhint.as_str() })
                ],
                "bullets": [
                    "趋势失效保护：跌破关键均线或近 60 日区间支撑边界时果断收缩敞口",
                    "仓位风控联动：单票敞口严格受「风控中心」当前激活档位硬红线约束",
                    "闭环验证：一切逻辑须经样本外 OOS 夏普、偏严滑点压测与 DSR 防过拟合闸门实测"
                ],
                "key_metrics": [
                    {"label": "转化目标", "value": "AI 策略研究室沙箱验真"},
                    {"label": "制度约束", "value": "A股 T+1 · 整手 · 滑点税费"}
                ]
            }
        ]);
    }
    let full_md = build_full_markdown_from_report(rep);
    let wc = count_report_words(&full_md);
    rep["word_count"] = json!(wc);
    rep["full_markdown"] = json!(full_md);
}
