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
    /// 是否纳入「我的股票池」（联动总览展示与策略执行）；`false` 表示仅保存在「我的自选股」。
    #[serde(default = "default_true_bool")]
    pub in_pool: bool,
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

fn default_role_persona() -> String {
    "default_role".into()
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
    #[serde(default = "default_role_persona")]
    pub persona_preset: String,
    #[serde(default)]
    pub custom_instruction: String,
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
    #[serde(default)]
    pub data_source: String,
    #[serde(default)]
    pub signal_engine: String,
    #[serde(default, skip_serializing_if = "std::collections::BTreeMap::is_empty")]
    pub constituent_weights: std::collections::BTreeMap<String, f64>,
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
    pub incubation_last_wall_date: String,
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
    #[serde(default)]
    pub is_builtin_example: bool,
    #[serde(default)]
    pub evidence_level: String,
    #[serde(default)]
    pub bar_count: usize,
    #[serde(default)]
    pub date_range: String,
    #[serde(default)]
    pub server_trial_count: usize,
    #[serde(default)]
    pub holdout_days: usize,
    #[serde(default)]
    pub incubation_last_error: String,
    #[serde(default)]
    pub target_symbol: String,
    #[serde(default)]
    pub universe_symbols: Vec<String>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct BlacklistEntry {
    pub symbol: String,
    #[serde(default)]
    pub name: String,
    #[serde(default)]
    pub reason: String,
}

fn default_true_bool() -> bool {
    true
}

fn default_rule_source() -> String {
    "手动立规".into()
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ConstitutionRule {
    pub id: String,
    pub text: String,
    #[serde(default = "default_rule_source")]
    pub source: String,
    #[serde(default = "default_true_bool")]
    pub enabled: bool,
    #[serde(default)]
    pub created_at: String,
}

fn default_capital_yuan() -> f64 {
    1_000_000.0
}
fn default_max_dd_limit_pct() -> f64 {
    -12.0
}
fn default_single_trade_stop_pct() -> f64 {
    -6.0
}
fn default_single_position_cap_pct() -> f64 {
    25.0
}
fn default_max_holdings() -> usize {
    5
}
fn default_ban_new_ipo_days() -> u32 {
    60
}
fn default_preferred_styles() -> Vec<String> {
    vec![
        "ETF 趋势轮动".into(),
        "低波红利防守".into(),
        "财报 PIT 排雷".into(),
    ]
}
fn default_holding_horizon() -> String {
    "中波段（10~40 交易日）".into()
}
fn default_constitution_rules() -> Vec<ConstitutionRule> {
    vec![
        ConstitutionRule {
            id: "rule_stop_loss".into(),
            text: "单笔亏到止损线就干脆认赔，绝不越跌越补硬扛。".into(),
            source: "手动立规".into(),
            enabled: true,
            created_at: "2026-12-08 09:00:00".into(),
        },
        ConstitutionRule {
            id: "rule_causal_pit".into(),
            text: "绝不拿事后才公布的财报或收盘价做“马后炮”信号。".into(),
            source: "回测失败记忆提炼".into(),
            enabled: true,
            created_at: "2026-12-08 09:00:00".into(),
        },
    ]
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct TradingConstitution {
    #[serde(default = "default_capital_yuan")]
    pub capital_yuan: f64,
    #[serde(default = "default_max_dd_limit_pct")]
    pub max_drawdown_limit_pct: f64,
    #[serde(default = "default_single_trade_stop_pct")]
    pub single_trade_stop_pct: f64,
    #[serde(default = "default_single_position_cap_pct")]
    pub single_position_cap_pct: f64,
    #[serde(default = "default_max_holdings")]
    pub max_holdings: usize,
    #[serde(default = "default_true_bool")]
    pub ban_st: bool,
    #[serde(default)]
    pub ban_bse: bool,
    #[serde(default)]
    pub ban_star: bool,
    #[serde(default)]
    pub ban_chinext: bool,
    #[serde(default)]
    pub ban_penny_stock: bool,
    #[serde(default)]
    pub ban_low_liquidity: bool,
    #[serde(default = "default_true_bool")]
    pub ban_limit_chase: bool,
    #[serde(default = "default_ban_new_ipo_days")]
    pub ban_new_ipo_days: u32,
    #[serde(default = "default_preferred_styles")]
    pub preferred_styles: Vec<String>,
    #[serde(default = "default_holding_horizon")]
    pub holding_horizon: String,
    #[serde(default)]
    pub blacklist: Vec<BlacklistEntry>,
    #[serde(default = "default_constitution_rules")]
    pub rules: Vec<ConstitutionRule>,
    #[serde(default)]
    pub updated_at: String,
}

impl Default for TradingConstitution {
    fn default() -> Self {
        Self {
            capital_yuan: default_capital_yuan(),
            max_drawdown_limit_pct: default_max_dd_limit_pct(),
            single_trade_stop_pct: default_single_trade_stop_pct(),
            single_position_cap_pct: default_single_position_cap_pct(),
            max_holdings: default_max_holdings(),
            ban_st: true,
            ban_bse: false,
            ban_star: false,
            ban_chinext: false,
            ban_penny_stock: false,
            ban_low_liquidity: false,
            ban_limit_chase: true,
            ban_new_ipo_days: default_ban_new_ipo_days(),
            preferred_styles: default_preferred_styles(),
            holding_horizon: default_holding_horizon(),
            blacklist: Vec::new(),
            rules: default_constitution_rules(),
            updated_at: String::new(),
        }
    }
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

fn default_pref_theme() -> String {
    "dark".into()
}

fn default_pref_pnl() -> String {
    "cn".into()
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct StudioPreferences {
    #[serde(default = "default_pref_theme")]
    pub theme: String, // "dark" | "light"
    #[serde(default = "default_pref_pnl")]
    pub pnl_scheme: String, // "cn" | "intl"
    #[serde(default)]
    pub onboarding_dismissed: Option<bool>,
    #[serde(default)]
    pub journey_completed: Option<bool>,
    #[serde(default)]
    pub collab_mode: Option<String>, // "ai_full" | "ai_assist" | "manual"
    #[serde(default)]
    pub window_mode: Option<String>, // "fullscreen" | "windowed"
}

/// 初始默认股票池：严格对齐 SparkData 免注册公开预览白名单的 8 只 A 股股票（免 Key 即可直接拉取真实日线）。
pub fn default_symbol_pool() -> Vec<SymbolPoolItem> {
    vec![
        SymbolPoolItem {
            symbol: "XSHG:600519".into(),
            name: "贵州茅台".into(),
            category: "公开白名单".into(),
            source: "research".into(),
            price: "—".into(),
            chg: "0.00%".into(),
            is_neg: false,
            added_at: "2026-12-08".into(),
            price_basis: String::new(),
            price_as_of: String::new(),
            in_pool: true,
        },
        SymbolPoolItem {
            symbol: "XSHE:300750".into(),
            name: "宁德时代".into(),
            category: "公开白名单".into(),
            source: "research".into(),
            price: "—".into(),
            chg: "0.00%".into(),
            is_neg: false,
            added_at: "2026-12-08".into(),
            price_basis: String::new(),
            price_as_of: String::new(),
            in_pool: true,
        },
        SymbolPoolItem {
            symbol: "XSHE:002594".into(),
            name: "比亚迪".into(),
            category: "公开白名单".into(),
            source: "research".into(),
            price: "—".into(),
            chg: "0.00%".into(),
            is_neg: false,
            added_at: "2026-12-08".into(),
            price_basis: String::new(),
            price_as_of: String::new(),
            in_pool: true,
        },
        SymbolPoolItem {
            symbol: "XSHG:601318".into(),
            name: "中国平安".into(),
            category: "公开白名单".into(),
            source: "research".into(),
            price: "—".into(),
            chg: "0.00%".into(),
            is_neg: false,
            added_at: "2026-12-08".into(),
            price_basis: String::new(),
            price_as_of: String::new(),
            in_pool: true,
        },
        SymbolPoolItem {
            symbol: "XSHG:600036".into(),
            name: "招商银行".into(),
            category: "公开白名单".into(),
            source: "research".into(),
            price: "—".into(),
            chg: "0.00%".into(),
            is_neg: false,
            added_at: "2026-12-08".into(),
            price_basis: String::new(),
            price_as_of: String::new(),
            in_pool: true,
        },
        SymbolPoolItem {
            symbol: "XSHG:688981".into(),
            name: "中芯国际".into(),
            category: "公开白名单".into(),
            source: "research".into(),
            price: "—".into(),
            chg: "0.00%".into(),
            is_neg: false,
            added_at: "2026-12-08".into(),
            price_basis: String::new(),
            price_as_of: String::new(),
            in_pool: true,
        },
        SymbolPoolItem {
            symbol: "XSHG:600276".into(),
            name: "恒瑞医药".into(),
            category: "公开白名单".into(),
            source: "research".into(),
            price: "—".into(),
            chg: "0.00%".into(),
            is_neg: false,
            added_at: "2026-12-08".into(),
            price_basis: String::new(),
            price_as_of: String::new(),
            in_pool: true,
        },
        SymbolPoolItem {
            symbol: "XSHE:300059".into(),
            name: "东方财富".into(),
            category: "公开白名单".into(),
            source: "research".into(),
            price: "—".into(),
            chg: "0.00%".into(),
            is_neg: false,
            added_at: "2026-12-08".into(),
            price_basis: String::new(),
            price_as_of: String::new(),
            in_pool: true,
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
            name: "deepseek-reasoner".into(),
            base_url: "https://api.deepseek.com/v1".into(),
            model_id: "deepseek-reasoner".into(),
            role_hint: "策略代码撰稿与深度推理".into(),
            is_local: false,
            key_configured: false,
            key_mask: "未配置（点击配置）".into(),
            latency_ms: 0,
            enabled: true,
            test_status: "untested".into(),
            last_tested_at: String::new(),
            last_test_message: String::new(),
        },
        LlmProvider {
            id: "qwen".into(),
            name: "qwen-max".into(),
            base_url: "https://dashscope.aliyuncs.com/compatible-mode/v1".into(),
            model_id: "qwen-max".into(),
            role_hint: "中文财报与红队策略审查".into(),
            is_local: false,
            key_configured: false,
            key_mask: "未配置（点击配置）".into(),
            latency_ms: 0,
            enabled: true,
            test_status: "untested".into(),
            last_tested_at: String::new(),
            last_test_message: String::new(),
        },
        LlmProvider {
            id: "kimi".into(),
            name: "moonshot-v1-128k".into(),
            base_url: "https://api.moonshot.cn/v1".into(),
            model_id: "moonshot-v1-128k".into(),
            role_hint: "长研报精读与多维信息归纳".into(),
            is_local: false,
            key_configured: false,
            key_mask: "未配置（点击配置）".into(),
            latency_ms: 0,
            enabled: true,
            test_status: "untested".into(),
            last_tested_at: String::new(),
            last_test_message: String::new(),
        },
        LlmProvider {
            id: "glm".into(),
            name: "glm-4-plus".into(),
            base_url: "https://open.bigmodel.cn/api/paas/v4".into(),
            model_id: "glm-4-plus".into(),
            role_hint: "A股规则校验与逻辑挑刺".into(),
            is_local: false,
            key_configured: false,
            key_mask: "未配置（点击配置）".into(),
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
            name: "走势看盘员".into(),
            role_desc: "看近期涨跌趋势、成交活跃度和抗跌能力".into(),
            model: String::new(),
            enabled: true,
            is_custom: false,
            sort_order: 1,
            required_module: "basic".into(),
            persona_preset: default_role_persona(),
            custom_instruction: String::new(),
        },
        ResearchExpert {
            id: "e_fin".into(),
            name: "财报体检排雷员".into(),
            role_desc: "查公司赚钱真假、欠债多少，避开业绩暴雷".into(),
            model: String::new(),
            enabled: true,
            is_custom: false,
            sort_order: 2,
            required_module: "financial".into(),
            persona_preset: default_role_persona(),
            custom_instruction: String::new(),
        },
        ResearchExpert {
            id: "e_val".into(),
            name: "股价贵不贵评估员".into(),
            role_desc: "对比历史价位，判断现在买是偏便宜还是偏贵".into(),
            model: String::new(),
            enabled: true,
            is_custom: false,
            sort_order: 3,
            required_module: "valuation".into(),
            persona_preset: default_role_persona(),
            custom_instruction: String::new(),
        },
        ResearchExpert {
            id: "e_cap".into(),
            name: "主力资金盯盘员".into(),
            role_desc: "看主力资金进出方向、两融借钱买多不多".into(),
            model: String::new(),
            enabled: true,
            is_custom: false,
            sort_order: 4,
            required_module: "capital".into(),
            persona_preset: default_role_persona(),
            custom_instruction: String::new(),
        },
        ResearchExpert {
            id: "e_res".into(),
            name: "机构看法汇总员".into(),
            role_desc: "汇总各家券商最新看法，拆解看涨看跌理由".into(),
            model: String::new(),
            enabled: true,
            is_custom: false,
            sort_order: 5,
            required_module: "research".into(),
            persona_preset: default_role_persona(),
            custom_instruction: String::new(),
        },
    ]
}

pub fn default_custom_gates() -> Vec<CustomGateSpec> {
    vec![
        CustomGateSpec {
            id: "g_ast".into(),
            name: "代码防毒与不作弊".into(),
            metric: "ast".into(),
            op: "pass".into(),
            threshold: 0.0,
            enabled: true,
            locked: true,
        },
        CustomGateSpec {
            id: "g_sharpe".into(),
            name: "新行情考得稳不稳".into(),
            metric: "oos_sharpe".into(),
            op: ">=".into(),
            threshold: 1.10,
            enabled: true,
            locked: false,
        },
        CustomGateSpec {
            id: "g_dd".into(),
            name: "最惨亏多少守住线".into(),
            metric: "max_dd".into(),
            op: "<=".into(),
            threshold: 12.0,
            enabled: true,
            locked: false,
        },
        CustomGateSpec {
            id: "g_slip".into(),
            name: "扣完手续费还能赚".into(),
            metric: "slippage_cagr".into(),
            op: ">=".into(),
            threshold: 8.0,
            enabled: true,
            locked: false,
        },
        CustomGateSpec {
            id: "g_corr".into(),
            name: "不跟老策略撞车".into(),
            metric: "corr".into(),
            op: "<=".into(),
            threshold: 0.45,
            enabled: true,
            locked: false,
        },
        CustomGateSpec {
            id: "g_dsr".into(),
            name: "防凑巧蒙对考分".into(),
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
            gates_label: "官方示例配方 · 待本机复验".into(),
            prompt_dna: "Prompt #P-018".into(),
            models: "deepseek-reasoner × qwen-max".into(),
            data_deps: "SparkData (基础行情 · 指数与板块 · 基金与 ETF)".into(),
            market_scope: "XSHG:600519 · 官方示例配方".into(),
            cagr: 18.6,
            oos_sharpe: 1.48,
            max_dd: -8.6,
            corr: 0.24,
            quota: 0,
            params: 3,
            code: r#"# SparkData Studio 确定性策略契约：跨资产波动率轮动 v2 (Prompt #P-018)
import math
from statistics import stdev

def generate_signals(bars, params):
    """基于 20 日动量与波动率倒数定权，弱市收缩防守（纯示例，非投资建议）"""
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
        vol = stdev(rets) * math.sqrt(244) if len(rets) > 2 else 0.15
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
            annual_returns: vec![],
            spark_points: vec![],
            created_at: "2026-12-07".into(),
            incubation_days: 0,
            incubation_nav: 1.0,
            incubation_max_dd: 0.0,
            incubation_last_date: String::new(),
            incubation_last_wall_date: String::new(),
            incubation_log: vec![],
            crown_verified: false,
            proven_30d: false,
            origin_tag: "官方示例配方".into(),
            community_source_id: String::new(),
            is_builtin_example: true,
            evidence_level: "BUILTIN_EXAMPLE".into(),
            bar_count: 0,
            date_range: String::new(),
            server_trial_count: 0,
            holdout_days: 0,
            incubation_last_error: String::new(),
            target_symbol: "XSHG:600519".into(),
            universe_symbols: vec![],
        },
        StrategyCard {
            id: "mr_v3".into(),
            tier: "A".into(),
            name: "非空头低波均值回归 v3".into(),
            status: "READY".into(),
            gates_label: "官方示例配方 · 待本机复验".into(),
            prompt_dna: "Prompt #P-011".into(),
            models: "deepseek-reasoner × qwen-max".into(),
            data_deps: "SparkData (基础行情 · 财务与基本面 · 估值与因子)".into(),
            market_scope: "XSHG:600519 · 震荡低吸示例".into(),
            cagr: 15.4,
            oos_sharpe: 1.36,
            max_dd: -7.4,
            corr: 0.19,
            quota: 0,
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
            annual_returns: vec![],
            spark_points: vec![],
            created_at: "2026-12-06".into(),
            incubation_days: 0,
            incubation_nav: 1.0,
            incubation_max_dd: 0.0,
            incubation_last_date: String::new(),
            incubation_last_wall_date: String::new(),
            incubation_log: vec![],
            crown_verified: false,
            proven_30d: false,
            origin_tag: "官方示例配方".into(),
            community_source_id: String::new(),
            is_builtin_example: true,
            evidence_level: "BUILTIN_EXAMPLE".into(),
            bar_count: 0,
            date_range: String::new(),
            server_trial_count: 0,
            holdout_days: 0,
            incubation_last_error: String::new(),
            target_symbol: "XSHG:600519".into(),
            universe_symbols: vec![],
        },
        StrategyCard {
            id: "div_v1".into(),
            tier: "A".into(),
            name: "红利低波防守增强 v1".into(),
            status: "READY".into(),
            gates_label: "官方示例配方 · 待本机复验".into(),
            prompt_dna: "Prompt #P-009".into(),
            models: "deepseek-reasoner 单模型".into(),
            data_deps: "SparkData (基础行情 · 基金与 ETF)".into(),
            market_scope: "XSHG:600036 · 防守底仓示例".into(),
            cagr: 11.8,
            oos_sharpe: 1.15,
            max_dd: -6.2,
            corr: 0.31,
            quota: 0,
            params: 3,
            code: r#"# SparkData Studio 确定性策略契约：红利低波防守增强 v1 (Prompt #P-009)
from statistics import mean

def generate_signals(bars, params):
    """低波红利趋势守护，跌破 40 日均线收缩防守"""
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
            annual_returns: vec![],
            spark_points: vec![],
            created_at: "2026-12-05".into(),
            incubation_days: 0,
            incubation_nav: 1.0,
            incubation_max_dd: 0.0,
            incubation_last_date: String::new(),
            incubation_last_wall_date: String::new(),
            incubation_log: vec![],
            crown_verified: false,
            proven_30d: false,
            origin_tag: "官方示例配方".into(),
            community_source_id: String::new(),
            is_builtin_example: true,
            evidence_level: "BUILTIN_EXAMPLE".into(),
            bar_count: 0,
            date_range: String::new(),
            server_trial_count: 0,
            holdout_days: 0,
            incubation_last_error: String::new(),
            target_symbol: "XSHG:600036".into(),
            universe_symbols: vec![],
        },
        StrategyCard {
            id: "sec_v1".into(),
            tier: "B".into(),
            name: "行业动量轮动实验 v1".into(),
            status: "READY".into(),
            gates_label: "官方示例配方 · 待本机复验".into(),
            prompt_dna: "Prompt #P-021".into(),
            models: "Qwen-Max × DeepSeek".into(),
            data_deps: "SparkData (基础行情 · 指数与板块)".into(),
            market_scope: "XSHE:300750 · 行业动量示例".into(),
            cagr: 14.2,
            oos_sharpe: 1.09,
            max_dd: -10.4,
            corr: 0.42,
            quota: 0,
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
            annual_returns: vec![],
            spark_points: vec![],
            created_at: "2026-12-05".into(),
            incubation_days: 0,
            incubation_nav: 1.0,
            incubation_max_dd: 0.0,
            incubation_last_date: String::new(),
            incubation_last_wall_date: String::new(),
            incubation_log: vec![],
            crown_verified: false,
            proven_30d: false,
            origin_tag: "官方示例配方".into(),
            community_source_id: String::new(),
            is_builtin_example: true,
            evidence_level: "BUILTIN_EXAMPLE".into(),
            bar_count: 0,
            date_range: String::new(),
            server_trial_count: 0,
            holdout_days: 0,
            incubation_last_error: String::new(),
            target_symbol: "XSHE:300750".into(),
            universe_symbols: vec![],
        },
        StrategyCard {
            id: "ma_base".into(),
            tier: "B".into(),
            name: "双均线趋势基线".into(),
            status: "READY".into(),
            gates_label: "官方示例配方 · 基线对照".into(),
            prompt_dna: "内置模板".into(),
            models: "Python 标准沙箱契约".into(),
            data_deps: "SparkData (基础行情)".into(),
            market_scope: "XSHG:600519 · 双均线基线".into(),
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
            annual_returns: vec![],
            spark_points: vec![],
            created_at: "2026-12-01".into(),
            incubation_days: 0,
            incubation_nav: 1.0,
            incubation_max_dd: 0.0,
            incubation_last_date: String::new(),
            incubation_last_wall_date: String::new(),
            incubation_log: vec![],
            crown_verified: false,
            proven_30d: false,
            origin_tag: "官方示例配方".into(),
            community_source_id: String::new(),
            is_builtin_example: true,
            evidence_level: "BUILTIN_EXAMPLE".into(),
            bar_count: 0,
            date_range: String::new(),
            server_trial_count: 0,
            holdout_days: 0,
            incubation_last_error: String::new(),
            target_symbol: "XSHG:600519".into(),
            universe_symbols: vec![],
        },
        StrategyCard {
            id: "hf_old".into(),
            tier: "B".into(),
            name: "高频 3 日短线反转对照".into(),
            status: "READY".into(),
            gates_label: "官方示例配方 · 摩擦反例".into(),
            prompt_dna: "Prompt #P-003".into(),
            models: "官方反例参考".into(),
            data_deps: "SparkData (基础行情)".into(),
            market_scope: "XSHG:601318 · 换手摩擦对照".into(),
            cagr: 2.1,
            oos_sharpe: 0.32,
            max_dd: -16.8,
            corr: 0.47,
            quota: 0,
            params: 5,
            code: r#"# 官方摩擦反例参考：短周期频繁换手在真实滑点与印花税下的损耗对照
def generate_signals(bars, params):
    fast = int(params.get("fast", 3))
    signals = []
    for i in range(len(bars)):
        if i < fast:
            signals.append(0.0)
        else:
            ret = bars[i]["close"] / bars[i - fast]["close"] - 1.0
            signals.append(0.80 if ret < -0.025 else 0.10)
    return signals
"#
            .into(),
            custom_gates: gates,
            annual_returns: vec![],
            spark_points: vec![],
            created_at: "2026-11-28".into(),
            incubation_days: 0,
            incubation_nav: 1.0,
            incubation_max_dd: 0.0,
            incubation_last_date: String::new(),
            incubation_last_wall_date: String::new(),
            incubation_log: vec![],
            crown_verified: false,
            proven_30d: false,
            origin_tag: "官方示例配方".into(),
            community_source_id: String::new(),
            is_builtin_example: true,
            evidence_level: "BUILTIN_EXAMPLE".into(),
            bar_count: 0,
            date_range: String::new(),
            server_trial_count: 0,
            holdout_days: 0,
            incubation_last_error: String::new(),
            target_symbol: "XSHG:601318".into(),
            universe_symbols: vec![],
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

/// 8 大现网已上线 SparkData 官方模块能力矩阵（1:1 对齐现网 `/v1/catalog/modules` 与 `/v1/billing/pricing?view=current`：8 模块 / 197 接口）。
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
            price_hint: "免费 Key 解锁全市场历史日线 · 公开白名单免 Key",
            desc: "显式前/后/不复权日线、证券基础资料、停复牌与交易日历",
        },
        Def {
            code: "financial",
            tag: "FIN",
            name: "财务与基本面",
            default_ops: 41,
            free_included: false,
            tier_label: "标准模块",
            price_hint: "按需订阅解锁（实时资费以官网为准）",
            desc: "资产负债/利润/现金流三表与公告披露日 PIT 无前视对齐",
        },
        Def {
            code: "index_sector",
            tag: "IDX",
            name: "指数与板块",
            default_ops: 35,
            free_included: false,
            tier_label: "标准模块",
            price_hint: "按需订阅解锁（实时资费以官网为准）",
            desc: "宽基指数历史成分权重、申万 SW2021 行业与概念板块",
        },
        Def {
            code: "capital",
            tag: "CAP",
            name: "资金与交易",
            default_ops: 14,
            free_included: false,
            tier_label: "标准模块",
            price_hint: "按需订阅解锁（实时资费以官网为准）",
            desc: "个股/行业/概念资金流向、融资融券、龙虎榜与股东筹码",
        },
        Def {
            code: "valuation",
            tag: "VAL",
            name: "估值与因子",
            default_ops: 12,
            free_included: false,
            tier_label: "标准模块",
            price_hint: "按需订阅解锁（实时资费以官网为准）",
            desc: "PE-TTM / PB / PS / 股息率历史分位与波动率风格因子",
        },
        Def {
            code: "fund",
            tag: "FUND",
            name: "基金与 ETF",
            default_ops: 50,
            free_included: false,
            tier_label: "标准模块",
            price_hint: "按需订阅解锁（实时资费以官网为准）",
            desc: "公募基金与场内 ETF 净值、份额、折溢价及重仓明细",
        },
        Def {
            code: "research",
            tag: "RES",
            name: "一致预期与评级",
            default_ops: 10,
            free_included: false,
            tier_label: "进阶模块",
            price_hint: "按需订阅解锁（实时资费以官网为准）",
            desc: "卖方一致预期、盈利预测与机构调研纪要（多空辩论原料）",
        },
        Def {
            code: "intraday",
            tag: "INTRA",
            name: "日内分时行情",
            default_ops: 8,
            free_included: false,
            tier_label: "进阶模块",
            price_hint: "按需订阅解锁（实时资费以官网为准）",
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

/// 默认中性客观投研档案（未同步前统一展示真实空态占位，严禁预设静态 PE/PB/ROE/雷达分或虚构价格曲线）。
pub fn default_research_report(symbol: &str, name: &str) -> Value {
    let spec = crate::ashare_rules::classify_ashare_security(symbol, name);
    let is_etf = spec.is_etf;
    let fin_rows = if is_etf {
        json!([
            {"period": "场内交易成本", "rev": "免印花税", "net": "按手 100 份", "roe": "宽基/行业分散", "ocf": "点击同步刷新量价"},
            {"period": "风险结构", "rev": "无单票暴雷", "net": "存在 Beta 波动", "roe": "需趋势过滤", "ocf": "适配波动定权"}
        ])
    } else {
        json!([])
    };
    let mut rep = json!({
        "symbol": symbol,
        "name": name,
        "sector": if is_etf { "场内 ETF · 卖出免印花税" } else { "中国 A 股观察标的 · 待采数" },
        "price": "—",
        "chg": "—",
        "is_neg": false,
        "pe": "—",
        "pe_pct": 0,
        "pb": "—",
        "pb_pct": 0,
        "roe": "—",
        "hv20": "—",
        "rv_days": "—",
        "zone_tag": "待采数（点击「开始研究」实时拉取真实 K 线计算）",
        "total_score": 0,
        "debate_mode": "pending_sync",
        "data_source": "pending_sync",
        "awake_experts": ["走势看盘员"],
        "sleeping_experts": ["财报体检排雷员", "股价贵不贵评估员", "主力资金盯盘员", "机构看法汇总员"],
        "scores": [],
        "pros": if is_etf {
            "场内 ETF 交易摩擦低且天然规避单票非系统性风险，点击上方「开始研究」即可基于真实 K 线实算量价结构与多空辩论。"
        } else {
            "当前标的尚未拉取本机真实切片，请点击「开始研究」拉取真实行情；点亮财务/估值/一致预期模块后将自动注入真实财报与估值数据。"
        },
        "risks": "严禁在未拉取真实行情与财务切片前凭空预设估值结论；请以实采 K 线与公告日 PIT 财报为准。",
        "bulls": [
            {
                "title": "待拉取真实 K 线实算量价结构 [基础行情]",
                "body": "点击「开始研究」后将由后端实时计算 MA20 / MA60 / HV20 / 近 60 日客观高低区间。",
                "module_code": "basic",
                "module_name": "基础行情",
                "expert": "走势看盘员"
            }
        ],
        "bears": [
            {
                "title": "未同步真实切片前不生成假设估值 [风控提示]",
                "body": if is_etf {
                    "ETF 仍面临市场系统性 Beta 下行风险，需配合均线趋势滤网与个人交易宪法回撤红线。"
                } else {
                    "个股存在定期报告波动与估值回撤风险，建议结合「财务与基本面」「估值与因子」模块做 PIT 交叉核验。"
                },
                "module_code": "basic",
                "module_name": "基础行情",
                "expert": "走势看盘员"
            }
        ],
        "judge": "当前为初始待采数空态，不展示任何静态兜底估值或虚构曲线；点击「开始研究」后将基于实采数据生成客观研究结论。",
        "fin_rows": fin_rows,
        "memo_thesis": "先同步真实历史行情与财务/估值切片，再结合个人交易宪法提取可量化规则。",
        "memo_quant_hint": "完成同步后可将实算趋势与波动参数一键送入 AI 策略工坊做样本外回测验真。",
        "memo": {
            "thesis": "先同步真实历史行情与财务/估值切片，再结合个人交易宪法提取可量化规则。",
            "quant_hint": "完成同步后可将实算趋势与波动参数一键送入 AI 策略工坊做样本外回测验真。"
        },
        "prices": [],
        "curve": []
    });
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

    if let Some(briefs) = rep["station_briefs"].as_array()
        && !briefs.is_empty()
    {
        md.push_str("### 附：各工位 AI 员工独立分诊摘要（真实署名）\n\n");
        for b in briefs {
            let expert = b["expert_name"].as_str().unwrap_or("投研工位");
            let model = b["model_name"].as_str().unwrap_or("");
            let persona = b["persona_label"].as_str().unwrap_or("");
            let status = b["status"].as_str().unwrap_or("ok");
            let headline = b["headline"].as_str().unwrap_or("");
            if status != "ok" {
                md.push_str(&format!(
                    "- **{expert}（{model}）**：本次分诊未返回（{headline}）\n"
                ));
                continue;
            }
            let stance_zh = match b["stance"].as_str().unwrap_or("neutral") {
                "bullish_bias" => "偏积极观察",
                "risk_alert" => "风险预警",
                _ => "中性客观",
            };
            md.push_str(&format!(
                "- **{expert} · {model}**（{persona} · {stance_zh}）：{headline}\n"
            ));
            if let Some(pts) = b["key_points"].as_array() {
                for p in pts
                    .iter()
                    .filter_map(Value::as_str)
                    .filter(|s| !s.trim().is_empty())
                {
                    md.push_str(&format!("  - 依据：{}\n", p.trim()));
                }
            }
            if let Some(flags) = b["risk_flags"].as_array() {
                for f in flags
                    .iter()
                    .filter_map(Value::as_str)
                    .filter(|s| !s.trim().is_empty())
                {
                    md.push_str(&format!("  - 风险：{}\n", f.trim()));
                }
            }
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
    if rep.get("station_briefs").is_none() {
        rep["station_briefs"] = json!([]);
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
                "expert": "走势看盘员",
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
                "expert": "走势看盘员",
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
                "expert": "财报体检排雷员",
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
                "expert": "股价贵不贵评估员 · 主力资金盯盘员",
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
