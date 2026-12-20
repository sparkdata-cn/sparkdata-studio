use crate::{
    ashare_rules::{ASHARE_TRADING_DAYS_PER_YEAR, classify_ashare_security},
    studio_models::{CustomGateSpec, MarketProfile},
    studio_sandbox::{
        AstAuditResult, count_strategy_params, generate_native_signals, inspect_python_strategy,
    },
};
use chrono::Datelike;
use rust_decimal::{Decimal, prelude::*};
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct DailyBar {
    pub date: String,
    pub open: f64,
    pub high: f64,
    pub low: f64,
    pub close: f64,
    pub volume: f64,
    pub suspended: bool,
    /// 可选实采估值因子（PE-TTM，严格按交易日 <= bar.date 前向对齐，无未来函数）
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub pe_ttm: Option<f64>,
    /// 可选实采估值因子（市净率 PB，严格因果对齐）
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub pb: Option<f64>,
    /// 可选实采财务 PIT 因子（净资产收益率 ROE %，严格按公告披露日 <= bar.date 因果对齐）
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub roe_pit: Option<f64>,
    /// 可选实采财务 PIT 因子（营收同比增速 %，严格按公告披露日 <= bar.date 因果对齐）
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub rev_yoy_pit: Option<f64>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct GateEvaluation {
    pub id: String,
    pub name: String,
    pub passed: bool,
    pub locked: bool,
    /// 该闸门是否被用户设为「大门敞开」（跳过本次校验）
    #[serde(default)]
    pub skipped: bool,
    pub actual_label: String,
    pub rule_label: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct BacktestPoint {
    pub date: String,
    pub strategy_nav: f64,
    pub benchmark_nav: f64,
    pub limit_skip: bool,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct RegimeStressItem {
    pub regime: String,
    pub bars: usize,
    pub strategy_return_pct: f64,
    pub benchmark_return_pct: f64,
    pub max_dd_pct: f64,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct TierReport {
    /// 6 阶客观评级：`"B" | "A" | "S" | "SS" | "SSS"`
    pub tier: String,
    /// 下一冲刺目标：`"A" | "S" | "SS" | "SSS" | "CROWN_SSS"`
    pub next_tier: String,
    /// 0..=100 综合量化晋升评分
    pub tier_score: u32,
    /// 是否允许铸卡入库（合成演示数据或沙箱异常强制为 false）
    #[serde(default)]
    pub can_mint: bool,
    /// 证据强度阶梯：L0_SYNTHETIC_DEMO / L0_UNVERIFIED / L1_SHORT_SAMPLE / L2_DERIVED_INTRADAY / L2_LONG_DAILY / L3_DSR_SIGNIFICANT / L4_HOLDOUT_ROBUST / L5_ELITE_CAUSAL
    #[serde(default)]
    pub evidence_level: String,
    /// 是否为真实历史日线（不含合成数据与日线插值分钟线）
    pub is_real_data: bool,
    /// 是否为日线插值近似分钟线
    #[serde(default)]
    pub is_derived_bar: bool,
    /// 是否完整保留并闭合官方 6 基准闸门且未放宽阈值
    pub strict_eligible: bool,
    /// 服务端累计回测试验次数
    #[serde(default)]
    pub server_trial_count: usize,
    /// 样本外冻结盲测段交易日数
    #[serde(default)]
    pub holdout_days: usize,
    /// 触发公平性封顶、短样本封顶或合成数据禁铸时的说明原因
    pub cap_reason: String,
    /// 距离下一级尚差的具体数值差距项
    pub missing_requirements: Vec<String>,
    /// 供一键「冲刺升阶」直达 AI 策略研究室预填的精准优化提示词
    pub upgrade_prompt_hint: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct BacktestOutcome {
    pub symbol: String,
    pub market_profile: String,
    pub data_source: String,
    pub signal_engine: String,
    pub lookahead_clean: bool,
    pub sandbox_runtime_ms: u64,
    pub sandbox_error: String,
    pub slippage_bps: f64,
    #[serde(default)]
    pub initial_capital_yuan: f64,
    pub param_count: usize,
    pub ast_audit: AstAuditResult,
    pub total_return_pct: f64,
    pub cagr_pct: f64,
    pub benchmark_cagr_pct: f64,
    pub max_drawdown_pct: f64,
    #[serde(default)]
    pub train_sharpe: f64,
    #[serde(default)]
    pub val_sharpe: f64,
    #[serde(default)]
    pub train_val_sharpe: f64,
    pub oos_sharpe: f64,
    pub dsr_prob: f64,
    pub wf_oos_min_sharpe: f64,
    pub win_rate_pct: f64,
    pub corr_estimate: f64,
    /// 透明相关性计算方法标记："pearson_daily_returns" | "strategy_vs_benchmark" | "identical_code_guard"
    #[serde(default)]
    pub corr_method: String,
    #[serde(default)]
    pub corr_peer_count: usize,
    #[serde(default)]
    pub timeframe_label: String,
    #[serde(default)]
    pub window_label: String,
    #[serde(default)]
    pub date_range: String,
    #[serde(default)]
    pub bar_count: usize,
    #[serde(default)]
    pub holdout_days: usize,
    #[serde(default)]
    pub split_mode: String,
    #[serde(default)]
    pub server_trial_count: usize,
    #[serde(default)]
    pub can_mint: bool,
    #[serde(default)]
    pub evidence_level: String,
    #[serde(default)]
    pub regime_stress: Vec<RegimeStressItem>,
    pub trades_count: usize,
    pub limit_up_skips: usize,
    pub suspension_skips: usize,
    pub total_fees_yuan: f64,
    pub gate_results: Vec<GateEvaluation>,
    pub all_gates_passed: bool,
    /// 当前闸门配置是否具备冲刺 S/SS/SSS 级资格（全部 6 道官方基准闸门保留、闭合且未放宽阈值）
    #[serde(default = "default_true_flag")]
    pub sss_eligible: bool,
    /// 若触发公平性或证据强度封顶，说明具体原因
    #[serde(default)]
    pub tier_cap_reason: String,
    pub suggested_tier: String, // "B" | "A" | "S" | "SS" | "SSS"
    #[serde(default)]
    pub tier_report: TierReport,
    pub curve: Vec<BacktestPoint>,
    pub annual_returns: Vec<(String, f64)>,
}

fn default_true_flag() -> bool {
    true
}

/// 公平性核心校验纯函数：判断当前考场闸门配置是否满足标准过闸（S）及更高阶（SS / SSS）产出资格。
/// - 放水（拆除任一官方 6 基准闸门 / 设为大门敞开跳过 / 放宽任一基准阈值）=> 公平性封顶最高 A 级；
/// - 保持 6 基准完整闭合或在此基础上加严 / 新增自创闭合闸门 => 保留 S / SS / SSS 冲刺资格。
pub fn evaluate_sss_eligibility(gates: &[CustomGateSpec]) -> (bool, String) {
    let baseline = crate::studio_models::default_custom_gates();
    for base in &baseline {
        let matched = gates.iter().find(|g| {
            g.metric == base.metric || (base.metric == "slippage_cagr" && g.metric == "cagr")
        });
        let Some(found) = matched else {
            return (
                false,
                format!(
                    "已拆除官方基准闸门「{}」，公平性封顶最高 A 级（恢复默认 6 基准可解锁 S / SS / SSS）",
                    base.name
                ),
            );
        };
        if !base.locked && !found.enabled {
            return (
                false,
                format!(
                    "已将官方基准闸门「{}」设为大门敞开，公平性封顶最高 A 级（恢复默认 6 基准可解锁 S / SS / SSS）",
                    base.name
                ),
            );
        }
        let weakened = match base.op.as_str() {
            ">=" => found.threshold + 1e-6 < base.threshold,
            "<=" => found.threshold - 1e-6 > base.threshold,
            _ => false,
        };
        if weakened {
            return (
                false,
                format!(
                    "放宽了官方基准闸门「{}」阈值，公平性封顶最高 A 级（恢复默认 6 基准可解锁 S / SS / SSS）",
                    base.name
                ),
            );
        }
    }
    (true, String::new())
}

pub struct TierEvalInput<'a> {
    pub sandbox_safe: bool,
    pub strict_eligible: bool,
    pub strict_cap_reason: &'a str,
    pub data_source: &'a str,
    pub enabled_pass: usize,
    pub enabled_total: usize,
    pub all_gates_passed: bool,
    pub bar_count: usize,
    pub trades_count: usize,
    pub param_count: usize,
    pub cagr_pct: f64,
    pub oos_sharpe: f64,
    pub max_drawdown_pct: f64,
    pub dsr_prob: f64,
    pub corr_estimate: f64,
    pub wf_oos_min_sharpe: f64,
    pub regime_stress: &'a [RegimeStressItem],
}

fn build_upgrade_prompt_hint(next_tier: &str, missing: &[String]) -> String {
    if next_tier == "CROWN_SSS" {
        return "恭喜已铸造 SSS 传说级策略卡！请将其在「运行中心」设为运行中（ACTIVE），完成 30 个真实交易日盘后孵化（最大回撤守住 -12%）即可加冕 👑 王冠 SSS。".into();
    }
    let tier_zh = match next_tier {
        "A" => "A 精良级",
        "S" => "S 稀有过闸级",
        "SS" => "SS 史诗精英级",
        "SSS" => "SSS 传说稀世级",
        _ => next_tier,
    };
    let focus = missing
        .iter()
        .take(3)
        .cloned()
        .collect::<Vec<_>>()
        .join("；");
    format!(
        "冲刺 {tier_zh} 定向优化：请保留当前策略核心有效信号骨架，针对以下实测短板进行因果改进——{focus}。要求严控自由参数个数、强化弱市趋势过滤与波动率倒数定仓，严禁引入任何未来函数。"
    )
}

/// 全站唯一证据强度与 6 阶客观稀有度评估纯函数（所有单标的、多标的轮动、手搓、双卡融合、有界研发统一调用）。
pub fn evaluate_strategy_tier(input: TierEvalInput<'_>) -> TierReport {
    let is_synthetic =
        input.data_source == "synthetic_demo" || input.data_source == "mixed_live_and_demo";
    let is_derived_bar = input.data_source.ends_with("_derived_intraday");
    let is_real_data = matches!(
        input.data_source,
        "sparkdata_authenticated" | "sparkdata_public_preview" | "local_byod"
    );
    let dd_abs = input.max_drawdown_pct.abs();

    if !input.sandbox_safe {
        let reason = if !input.strict_cap_reason.is_empty()
            && input.strict_cap_reason.contains("交易宪法")
        {
            input.strict_cap_reason.to_owned()
        } else {
            "未通过 AST 安全沙箱、Python 3.10+ 隔离执行或无未来函数校验".into()
        };
        let missing = vec![reason.clone()];
        let hint = build_upgrade_prompt_hint("A", &missing);
        return TierReport {
            tier: "B".into(),
            next_tier: "A".into(),
            tier_score: 0,
            can_mint: false,
            evidence_level: "L0_UNVERIFIED".into(),
            is_real_data,
            is_derived_bar,
            strict_eligible: input.strict_eligible,
            server_trial_count: 0,
            holdout_days: 0,
            cap_reason: reason,
            missing_requirements: missing,
            upgrade_prompt_hint: hint,
        };
    }

    // 0. 离线合成演示行情硬禁铸铁律：强制 can_mint = false、L0_SYNTHETIC_DEMO、封顶 B 级预览
    if is_synthetic {
        let cap_reason =
            "离线合成演示行情（非真实历史数据），仅供界面预览，禁止铸卡入库".to_owned();
        let missing = vec![
            "请切换免 Key 公开预览白名单标的（如 XSHG:600519）、导入本地 BYOD 日线或配置 SPARKDATA_API_KEY 拉取真实历史数据后再铸卡"
                .to_owned(),
        ];
        let hint = build_upgrade_prompt_hint("A", &missing);
        return TierReport {
            tier: "B".into(),
            next_tier: "A".into(),
            tier_score: 15,
            can_mint: false,
            evidence_level: "L0_SYNTHETIC_DEMO".into(),
            is_real_data: false,
            is_derived_bar: false,
            strict_eligible: input.strict_eligible,
            server_trial_count: 0,
            holdout_days: 0,
            cap_reason,
            missing_requirements: missing,
            upgrade_prompt_hint: hint,
        };
    }

    if input.bar_count < 35 {
        let cap_reason = format!(
            "有效历史样本仅 {} 根 K 线（低于 35 根最小回测门槛），禁止铸卡入库",
            input.bar_count
        );
        let missing = vec![cap_reason.clone()];
        let hint = build_upgrade_prompt_hint("A", &missing);
        return TierReport {
            tier: "B".into(),
            next_tier: "A".into(),
            tier_score: 10,
            can_mint: false,
            evidence_level: "L0_INSUFFICIENT_BARS".into(),
            is_real_data,
            is_derived_bar,
            strict_eligible: input.strict_eligible,
            server_trial_count: 0,
            holdout_days: 0,
            cap_reason,
            missing_requirements: missing,
            upgrade_prompt_hint: hint,
        };
    }

    // 0.5 短样本真实数据（< 180 根 K 线，如免 Key 公开预览 60 根日线）：允许铸 B 级体验卡，最高硬封顶 B 级
    if !is_derived_bar && input.bar_count < 180 {
        let cap_reason = format!(
            "真实历史样本仅 {} 根 K 线（不足 180 根统计门槛），最高封顶 B 级体验卡；配置免费 SPARKDATA_API_KEY 拉取长周期日线可解锁 A 级及以上评审",
            input.bar_count
        );
        let missing = vec![cap_reason.clone()];
        let score = (30_i32
            + (input.enabled_pass as i32 * 2)
            + (input.oos_sharpe.clamp(0.0, 1.0) * 6.0) as i32)
            .clamp(22, 48) as u32;
        let hint = build_upgrade_prompt_hint("A", &missing);
        return TierReport {
            tier: "B".into(),
            next_tier: "A".into(),
            tier_score: score,
            can_mint: true,
            evidence_level: "L1_SHORT_SAMPLE".into(),
            is_real_data,
            is_derived_bar: false,
            strict_eligible: input.strict_eligible,
            server_trial_count: 0,
            holdout_days: 0,
            cap_reason,
            missing_requirements: missing,
            upgrade_prompt_hint: hint,
        };
    }

    // 1. 核查 A 级（精良·观察）门槛
    let gate_ratio_ok = input.enabled_total > 0
        && (input.enabled_pass * 6 >= input.enabled_total * 4
            || (input.enabled_pass as f64 / input.enabled_total as f64) >= 0.66 - 1e-6);
    let mut a_missing = Vec::new();
    if !gate_ratio_ok {
        a_missing.push(format!(
            "闭合闸门通过率 {}/{}（需 >= 4/6 或 66%）",
            input.enabled_pass, input.enabled_total
        ));
    }
    if input.cagr_pct + 1e-6 < 5.0 {
        a_missing.push(format!(
            "扣费年化 {:.1}% / 5.0%（差 +{:.1}%）",
            input.cagr_pct,
            (5.0 - input.cagr_pct).max(0.1)
        ));
    }
    if input.oos_sharpe + 1e-6 < 0.70 {
        a_missing.push(format!(
            "OOS 夏普 {:.2} / 0.70（差 +{:.2}）",
            input.oos_sharpe,
            (0.70 - input.oos_sharpe).max(0.01)
        ));
    }
    if dd_abs - 1e-6 > 16.0 {
        a_missing.push(format!(
            "最大回撤 -{:.1}% / -16.0%（需压缩 {:.1}%）",
            dd_abs,
            (dd_abs - 16.0).max(0.1)
        ));
    }
    if !a_missing.is_empty() {
        let score = (32_i32
            + (input.enabled_pass as i32 * 3)
            + (input.oos_sharpe.clamp(0.0, 0.7) * 10.0) as i32)
            .clamp(20, 49) as u32;
        let hint = build_upgrade_prompt_hint("A", &a_missing);
        return TierReport {
            tier: "B".into(),
            next_tier: "A".into(),
            tier_score: score,
            can_mint: true,
            evidence_level: if is_derived_bar {
                "L2_DERIVED_INTRADAY".into()
            } else {
                "L2_LONG_DAILY".into()
            },
            is_real_data,
            is_derived_bar,
            strict_eligible: input.strict_eligible,
            server_trial_count: 0,
            holdout_days: 0,
            cap_reason: String::new(),
            missing_requirements: a_missing,
            upgrade_prompt_hint: hint,
        };
    }

    // 1.5 日线插值分钟线封顶铁律：非真实分时撮合最高封顶 A 级
    if is_derived_bar {
        let reason = "当前为日线插值近似序列（非真实分时撮合），最高封顶 A 级".to_owned();
        let missing = vec![reason.clone()];
        let hint = build_upgrade_prompt_hint("S", &missing);
        return TierReport {
            tier: "A".into(),
            next_tier: "S".into(),
            tier_score: 62,
            can_mint: true,
            evidence_level: "L2_DERIVED_INTRADAY".into(),
            is_real_data: false,
            is_derived_bar: true,
            strict_eligible: input.strict_eligible,
            server_trial_count: 0,
            holdout_days: 0,
            cap_reason: reason,
            missing_requirements: missing,
            upgrade_prompt_hint: hint,
        };
    }

    // 2. 公平性封顶铁律：若拆除/敞开/放宽官方 6 基准闸门，无论指标多高最高封顶 A 级
    if !input.strict_eligible {
        let reason = if input.strict_cap_reason.is_empty() {
            "已放宽或跳过官方 6 基准闸门，公平性封顶最高 A 级（恢复默认 6 基准可解锁 S / SS / SSS）"
                .to_owned()
        } else {
            input.strict_cap_reason.to_owned()
        };
        let mut missing = vec![reason.clone()];
        if input.trades_count < 4 {
            missing.push(format!("有效成交笔数 {} / 4 笔", input.trades_count));
        }
        let hint = build_upgrade_prompt_hint("S", &missing);
        return TierReport {
            tier: "A".into(),
            next_tier: "S".into(),
            tier_score: 64,
            can_mint: true,
            evidence_level: "L2_LONG_DAILY".into(),
            is_real_data,
            is_derived_bar: false,
            strict_eligible: false,
            server_trial_count: 0,
            holdout_days: 0,
            cap_reason: reason,
            missing_requirements: missing,
            upgrade_prompt_hint: hint,
        };
    }

    // 3. 核查 S 级（稀有·过闸）门槛
    let mut s_missing = Vec::new();
    if !input.all_gates_passed {
        if input.oos_sharpe + 1e-6 < 1.10 {
            s_missing.push(format!(
                "OOS 夏普 {:.2} / 1.10（差 +{:.2}）",
                input.oos_sharpe,
                (1.10 - input.oos_sharpe).max(0.01)
            ));
        }
        if dd_abs - 1e-6 > 12.0 {
            s_missing.push(format!(
                "最大回撤 -{:.1}% / -12.0%（需压缩 {:.1}%）",
                dd_abs,
                (dd_abs - 12.0).max(0.1)
            ));
        }
        if input.cagr_pct + 1e-6 < 8.0 {
            s_missing.push(format!(
                "扣费年化 {:.1}% / 8.0%（差 +{:.1}%）",
                input.cagr_pct,
                (8.0 - input.cagr_pct).max(0.1)
            ));
        }
        if input.corr_estimate - 1e-6 > 0.45 {
            s_missing.push(format!(
                "库内相关性 {:.2} / <= 0.45（需降低 {:.2}）",
                input.corr_estimate,
                (input.corr_estimate - 0.45).max(0.01)
            ));
        }
        if input.dsr_prob + 1e-6 < 0.55 {
            s_missing.push(format!(
                "DSR 防过拟合 {:.2} / 0.55（差 +{:.2}）",
                input.dsr_prob,
                (0.55 - input.dsr_prob).max(0.01)
            ));
        }
        if s_missing.is_empty() {
            s_missing.push(format!(
                "需 100% 通过全部闭合闸门（当前 {}/{}）",
                input.enabled_pass, input.enabled_total
            ));
        }
    }
    if input.trades_count < 4 {
        s_missing.push(format!(
            "有效成交笔数 {} / 4 笔（防止极低频碰运气过闸）",
            input.trades_count
        ));
    }
    if !s_missing.is_empty() {
        let score = (52_i32 + (input.enabled_pass as i32 * 2) + (input.oos_sharpe * 3.0) as i32)
            .clamp(50, 67) as u32;
        let hint = build_upgrade_prompt_hint("S", &s_missing);
        return TierReport {
            tier: "A".into(),
            next_tier: "S".into(),
            tier_score: score,
            can_mint: true,
            evidence_level: "L2_LONG_DAILY".into(),
            is_real_data,
            is_derived_bar: false,
            strict_eligible: true,
            server_trial_count: 0,
            holdout_days: 0,
            cap_reason: String::new(),
            missing_requirements: s_missing,
            upgrade_prompt_hint: hint,
        };
    }

    // 4. 收集距离 SS 级（史诗·精英）的量化差距；BYOD 自有日线可评至 S 级，高阶 SS/SSS 提示接入 SparkData PIT 因子
    let mut ss_missing = Vec::new();
    if !is_real_data {
        ss_missing.push("需连接真实 SparkData 行情方可解锁 SS / SSS".into());
    }
    if input.data_source == "local_byod" {
        ss_missing.push(
            "本地 BYOD 自有行情最高评至 S 级；接入 SparkData 认证行情与 PIT 财务/估值因子可解锁 SS / SSS 高阶评审"
                .into(),
        );
    }
    if input.bar_count < 180 {
        ss_missing.push(format!("真实样本 K 线 {} / 180 根", input.bar_count));
    }
    if input.trades_count < 6 {
        ss_missing.push(format!("有效成交笔数 {} / 6 笔", input.trades_count));
    }
    if input.param_count > 6 {
        ss_missing.push(format!(
            "自由参数 {} / <= 6 个（需精简 {} 个）",
            input.param_count,
            input.param_count - 6
        ));
    }
    if input.oos_sharpe + 1e-6 < 1.50 {
        ss_missing.push(format!(
            "OOS 夏普 {:.2} / 1.50（差 +{:.2}）",
            input.oos_sharpe,
            (1.50 - input.oos_sharpe).max(0.01)
        ));
    }
    if input.cagr_pct + 1e-6 < 14.0 {
        ss_missing.push(format!(
            "扣费年化 {:.1}% / 14.0%（差 +{:.1}%）",
            input.cagr_pct,
            (14.0 - input.cagr_pct).max(0.1)
        ));
    }
    if dd_abs - 1e-6 > 9.5 {
        ss_missing.push(format!(
            "最大回撤 -{:.1}% / -9.5%（需压缩 {:.1}%）",
            dd_abs,
            (dd_abs - 9.5).max(0.1)
        ));
    }
    if input.dsr_prob + 1e-6 < 0.72 {
        ss_missing.push(format!(
            "DSR 防过拟合 {:.2} / 0.72（差 +{:.2}）",
            input.dsr_prob,
            (0.72 - input.dsr_prob).max(0.01)
        ));
    }
    if input.corr_estimate - 1e-6 > 0.38 {
        ss_missing.push(format!(
            "库内相关性 {:.2} / <= 0.38（需降低 {:.2}）",
            input.corr_estimate,
            (input.corr_estimate - 0.38).max(0.01)
        ));
    }
    if input.wf_oos_min_sharpe + 1e-6 < 0.65 {
        ss_missing.push(format!(
            "Walk-Forward 最弱折夏普 {:.2} / 0.65（差 +{:.2}）",
            input.wf_oos_min_sharpe,
            (0.65 - input.wf_oos_min_sharpe).max(0.01)
        ));
    }

    if !ss_missing.is_empty() {
        let cap_reason = if input.data_source == "local_byod" {
            "本地 BYOD 自有行情最高评至 S 级（接入 SparkData PIT 多模块因子可解锁 SS / SSS）".into()
        } else {
            String::new()
        };
        let score = (70_i32 + ((input.oos_sharpe - 1.1).clamp(0.0, 0.5) * 20.0) as i32)
            .clamp(68, 81) as u32;
        let hint = build_upgrade_prompt_hint("SS", &ss_missing);
        return TierReport {
            tier: "S".into(),
            next_tier: "SS".into(),
            tier_score: score,
            can_mint: true,
            evidence_level: "L3_DSR_SIGNIFICANT".into(),
            is_real_data,
            is_derived_bar: false,
            strict_eligible: true,
            server_trial_count: 0,
            holdout_days: 0,
            cap_reason,
            missing_requirements: ss_missing,
            upgrade_prompt_hint: hint,
        };
    }

    // 5. 核查 SSS 级（传说·稀世）极苛门槛
    let mut sss_missing = Vec::new();
    if input.bar_count < 240 {
        sss_missing.push(format!("真实样本 K 线 {} / 240 根", input.bar_count));
    }
    if input.trades_count < 10 {
        sss_missing.push(format!("有效成交笔数 {} / 10 笔", input.trades_count));
    }
    if input.param_count > 5 {
        sss_missing.push(format!(
            "自由参数 {} / <= 5 个（需精简 {} 个）",
            input.param_count,
            input.param_count - 5
        ));
    }
    if input.oos_sharpe + 1e-6 < 1.95 {
        sss_missing.push(format!(
            "OOS 夏普 {:.2} / 1.95（差 +{:.2}）",
            input.oos_sharpe,
            (1.95 - input.oos_sharpe).max(0.01)
        ));
    }
    if input.cagr_pct + 1e-6 < 20.0 {
        sss_missing.push(format!(
            "扣费年化 {:.1}% / 20.0%（差 +{:.1}%）",
            input.cagr_pct,
            (20.0 - input.cagr_pct).max(0.1)
        ));
    }
    if dd_abs - 1e-6 > 7.5 {
        sss_missing.push(format!(
            "最大回撤 -{:.1}% / -7.5%（需压缩 {:.1}%）",
            dd_abs,
            (dd_abs - 7.5).max(0.1)
        ));
    }
    if input.dsr_prob + 1e-6 < 0.85 {
        sss_missing.push(format!(
            "DSR 防过拟合 {:.2} / 0.85（差 +{:.2}）",
            input.dsr_prob,
            (0.85 - input.dsr_prob).max(0.01)
        ));
    }
    if input.corr_estimate - 1e-6 > 0.30 {
        sss_missing.push(format!(
            "库内相关性 {:.2} / <= 0.30（需降低 {:.2}）",
            input.corr_estimate,
            (input.corr_estimate - 0.30).max(0.01)
        ));
    }
    if input.wf_oos_min_sharpe + 1e-6 < 1.00 {
        sss_missing.push(format!(
            "Walk-Forward 最弱折夏普 {:.2} / 1.00（差 +{:.2}）",
            input.wf_oos_min_sharpe,
            (1.00 - input.wf_oos_min_sharpe).max(0.01)
        ));
    }
    if let Some(bear_seg) = input
        .regime_stress
        .iter()
        .find(|r| r.regime.contains("弱势") && r.bars > 0)
        && bear_seg.max_dd_pct.abs() - 1e-6 > 7.5
    {
        sss_missing.push(format!(
            "弱市回调段最大回撤 -{:.1}% / -7.5%（需加强弱市防守压缩 {:.1}%）",
            bear_seg.max_dd_pct.abs(),
            (bear_seg.max_dd_pct.abs() - 7.5).max(0.1)
        ));
    }

    if !sss_missing.is_empty() {
        let score = (83_i32 + ((input.oos_sharpe - 1.5).clamp(0.0, 0.5) * 20.0) as i32)
            .clamp(82, 93) as u32;
        let hint = build_upgrade_prompt_hint("SSS", &sss_missing);
        return TierReport {
            tier: "SS".into(),
            next_tier: "SSS".into(),
            tier_score: score,
            can_mint: true,
            evidence_level: "L4_HOLDOUT_ROBUST".into(),
            is_real_data: true,
            is_derived_bar: false,
            strict_eligible: true,
            server_trial_count: 0,
            holdout_days: 0,
            cap_reason: String::new(),
            missing_requirements: sss_missing,
            upgrade_prompt_hint: hint,
        };
    }

    let crown_req = vec![
        "投入本机影子盘完成 30 个真实交易日盘后连续孵化（期间最大回撤守住 -12.0%）即可加冕 👑 王冠 SSS"
            .to_owned(),
    ];
    let hint = build_upgrade_prompt_hint("CROWN_SSS", &crown_req);
    let score =
        (95_i32 + ((input.oos_sharpe - 1.95).clamp(0.0, 1.0) * 5.0) as i32).clamp(95, 100) as u32;
    TierReport {
        tier: "SSS".into(),
        next_tier: "CROWN_SSS".into(),
        tier_score: score,
        can_mint: true,
        evidence_level: "L5_ELITE_CAUSAL".into(),
        is_real_data: true,
        is_derived_bar: false,
        strict_eligible: true,
        server_trial_count: 0,
        holdout_days: 0,
        cap_reason: String::new(),
        missing_requirements: crown_req,
        upgrade_prompt_hint: hint,
    }
}

/// 计算两条净值曲线日收益率的绝对皮尔逊相关系数（供双卡基因融合评估低相关互补度）。
pub fn curve_pearson_correlation(curve_a: &[f64], curve_b: &[f64]) -> f64 {
    let target_len = curve_a.len().min(curve_b.len()).clamp(4, 60);
    if curve_a.len() < 4 || curve_b.len() < 4 {
        return 0.35;
    }
    let ra = resample_returns(curve_a, target_len);
    let rb = resample_returns(curve_b, target_len);
    let corr = pearson_abs(&ra, &rb).unwrap_or(0.35);
    (corr * 100.0).round() / 100.0
}

/// 剥离顶层白名单 import 并返回纯函数体（供嵌套作用域隔离封装，彻底杜绝多代融合或同名辅助函数冲突）。
fn split_imports_and_body(code: &str) -> (Vec<String>, String) {
    let mut imports = Vec::new();
    let mut body_lines = Vec::new();
    let mut has_entry = false;
    for line in code.lines() {
        let trimmed = line.trim();
        if trimmed.starts_with("import ") || trimmed.starts_with("from ") {
            if !imports.iter().any(|x| x == trimmed) {
                imports.push(trimmed.to_owned());
            }
            continue;
        }
        if trimmed.starts_with("def generate_signals(") {
            has_entry = true;
        }
        body_lines.push(line.to_owned());
    }
    if !has_entry {
        body_lines.push(
            "def generate_signals(bars, params):\n    return [0.4 for _ in range(len(bars))]"
                .into(),
        );
    }
    (imports, body_lines.join("\n"))
}

fn indent_python_block(code: &str, spaces: usize) -> String {
    let pad = " ".repeat(spaces);
    code.lines()
        .map(|l| {
            if l.trim().is_empty() {
                String::new()
            } else {
                format!("{pad}{l}")
            }
        })
        .collect::<Vec<_>>()
        .join("\n")
}

fn split_imports_and_rename_entry(code: &str, new_fn_name: &str) -> (Vec<String>, String) {
    let mut imports = Vec::new();
    let mut body_lines = Vec::new();
    let mut renamed = false;
    for line in code.lines() {
        let trimmed = line.trim();
        if trimmed.starts_with("import ") || trimmed.starts_with("from ") {
            if !imports.iter().any(|x| x == trimmed) {
                imports.push(trimmed.to_owned());
            }
            continue;
        }
        if !renamed && trimmed.starts_with("def generate_signals(") {
            body_lines.push(line.replacen(
                "def generate_signals(",
                &format!("def {new_fn_name}("),
                1,
            ));
            renamed = true;
        } else {
            body_lines.push(line.to_owned());
        }
    }
    if !renamed {
        body_lines.push(format!(
            "def {new_fn_name}(bars, params):\n    return [0.4 for _ in range(len(bars))]"
        ));
    }
    (imports, body_lines.join("\n"))
}

/// 构造确定性、零未来函数、AST 纯净的原料模块因果增强包装策略（严禁人为乘常数增益系数，全部由真实因子/因果滤网驱动）。
pub fn build_ablation_enhanced_code(
    base_code: &str,
    module_code: &str,
    _slice_factor: f64,
) -> String {
    let (mut imports, renamed_body) =
        split_imports_and_rename_entry(base_code, "_base_generate_signals");
    for req_imp in ["import math", "from statistics import mean, stdev"] {
        if !imports.iter().any(|x| x == req_imp) {
            imports.push(req_imp.to_owned());
        }
    }
    let overlay_block = match module_code {
        "financial" => r#"    # 叠加 [财务与基本面] 真 PIT 因子滤网（仅消费实采 roe_pit / rev_yoy_pit，严禁使用人工月份/波动规则冒充财报因子）
    out = []
    for i in range(len(bars)):
        w = max(0.0, min(1.0, float(base_sig[i])))
        roe = bars[i].get("roe_pit")
        rev = bars[i].get("rev_yoy_pit")
        if roe is not None or rev is not None:
            roe_v = float(roe) if roe is not None else 10.0
            rev_v = float(rev) if rev is not None else 5.0
            if roe_v < 5.0 or rev_v < -12.0:
                w = w * 0.35
            elif roe_v >= 15.0 and rev_v >= 5.0:
                w = min(0.95, w * 1.12)
            elif roe_v >= 10.0 and rev_v >= 0.0:
                w = min(0.92, w * 1.04)
        out.append(round(max(0.0, min(0.95, w)), 4))
    return out"#
            .to_owned(),
        "valuation" => r#"    # 叠加 [估值与因子] 真估值因子滤网（仅消费实采 pe_ttm / pb 历史滚动分位，严禁使用价格分位冒充估值因子）
    out = []
    for i in range(len(bars)):
        w = max(0.0, min(1.0, float(base_sig[i])))
        pe_now = bars[i].get("pe_ttm")
        pb_now = bars[i].get("pb")
        if pe_now is not None and float(pe_now) > 0:
            pe_v = float(pe_now)
            pe_hist = [float(bars[k]["pe_ttm"]) for k in range(max(0, i - 59), i + 1) if bars[k].get("pe_ttm") is not None and float(bars[k]["pe_ttm"]) > 0]
            if len(pe_hist) >= 10:
                lo_pe, hi_pe = min(pe_hist), max(pe_hist)
                pe_pct = (pe_v - lo_pe) / (hi_pe - lo_pe) if hi_pe > lo_pe else 0.5
                if pe_pct > 0.85 or pe_v > 55.0:
                    w = w * 0.58
                elif pe_pct < 0.30 and i >= 20 and bars[i]["close"] >= mean(bars[k]["close"] for k in range(i - 19, i + 1)):
                    w = min(0.95, w * 1.15)
            elif pe_v > 55.0:
                w = w * 0.65
        elif pb_now is not None and float(pb_now) > 0:
            pb_v = float(pb_now)
            if pb_v > 8.0:
                w = w * 0.65
            elif pb_v < 1.5:
                w = min(0.95, w * 1.08)
        out.append(round(max(0.0, min(0.95, w)), 4))
    return out"#
            .to_owned(),
        "capital" => r#"    # 叠加 [资金与交易] 因果滤网：量能中枢确认 + 放量破位快速撤退
    out = []
    for i in range(len(bars)):
        w = max(0.0, min(1.0, float(base_sig[i])))
        if i >= 20:
            v_avg = mean(bars[k].get("volume", 1.0) for k in range(i - 19, i + 1))
            v_now = bars[i].get("volume", v_avg)
            day_ret = bars[i]["close"] / bars[i - 1]["close"] - 1.0 if bars[i - 1]["close"] > 0 else 0.0
            if v_avg > 0 and v_now > v_avg * 1.65 and day_ret < -0.025:
                w = 0.0
            elif v_avg > 0 and v_now < v_avg * 0.65 and day_ret > 0.0:
                w = w * 0.78
        out.append(round(max(0.0, min(0.95, w)), 4))
    return out"#
            .to_owned(),
        _ => r#"    # 叠加 [指数与板块] 因果滤网：中期趋势斜率协同与宽基强弱过滤
    out = []
    for i in range(len(bars)):
        w = max(0.0, min(1.0, float(base_sig[i])))
        if i >= 45:
            m20 = mean(bars[k]["close"] for k in range(i - 19, i + 1))
            m45 = mean(bars[k]["close"] for k in range(i - 44, i + 1))
            if m20 < m45 * 0.985:
                w = w * 0.45
            elif m20 > m45 * 1.015:
                w = min(0.95, w * 1.08)
        out.append(round(max(0.0, min(0.95, w)), 4))
    return out"#
            .to_owned(),
    };

    format!(
        "# SparkData Studio 原料消融增强轨（模块：{module_code} · 严格因果无未来函数）\n{}\n\n{}\n\ndef generate_signals(bars, params):\n    base_sig = _base_generate_signals(bars, params)\n    if len(base_sig) < len(bars):\n        base_sig = [0.0] * (len(bars) - len(base_sig)) + list(base_sig)\n{}\n",
        imports.join("\n"),
        renamed_body,
        overlay_block
    )
}

/// 确定性双卡基因融合源码构造器（使用嵌套局部作用域彻底隔离两张父卡，支持无限代二次/多代融合且 100% AST 合法无未来函数）。
pub fn build_fused_strategy_code(
    code_a: &str,
    code_b: &str,
    weight_a: f64,
    stop_loss: f64,
) -> String {
    let wa = weight_a.clamp(0.20, 0.80);
    let wb = (1.0 - wa).clamp(0.20, 0.80);
    let sl = stop_loss.clamp(0.04, 0.18);
    let (imp_a, raw_a) = split_imports_and_body(code_a);
    let (imp_b, raw_b) = split_imports_and_body(code_b);
    let mut imports = imp_a;
    for imp in imp_b {
        if !imports.iter().any(|x| x == &imp) {
            imports.push(imp);
        }
    }
    if !imports.iter().any(|x| x == "import math") {
        imports.push("import math".into());
    }
    let body_a = indent_python_block(&raw_a, 4);
    let body_b = indent_python_block(&raw_b, 4);
    format!(
        r#"# SparkData Studio 双卡基因融合策略（权重 {wa:.2} / {wb:.2} · 确定性因果合成）
{imps}

def _sig_parent_a(bars, params):
{body_a}
    return generate_signals(bars, params)

def _sig_parent_b(bars, params):
{body_b}
    return generate_signals(bars, params)

def generate_signals(bars, params):
    """低相关双卡权重融合 + 滚动高点回撤硬护栏（纯技术演示，非投资建议）"""
    wa = float(params.get("weight_a", {wa:.2}))
    wb = max(0.0, 1.0 - wa)
    stop_loss = float(params.get("stop_loss", {sl:.2}))
    sa = _sig_parent_a(bars, params)
    sb = _sig_parent_b(bars, params)
    n = len(bars)
    if len(sa) < n:
        sa = [0.0] * (n - len(sa)) + list(sa)
    if len(sb) < n:
        sb = [0.0] * (n - len(sb)) + list(sb)
    out = []
    peak = 0.0
    for i in range(n):
        px = float(bars[i]["close"])
        if px > peak:
            peak = px
        raw_w = max(0.0, min(1.0, wa * float(sa[i]) + wb * float(sb[i])))
        if peak > 0.0 and px < peak * (1.0 - stop_loss):
            raw_w = min(raw_w, 0.25)
        out.append(round(raw_w, 4))
    return out
"#,
        imps = imports.join("\n"),
    )
}

/// 生成确定性 3 年（720 个交易日）A 股/ETF 历史行情序列（用于 0-Key / 离线环境无缝体验，亦可替换为现网真实日线）。
pub fn synthetic_bars_for_symbol(symbol: &str) -> Vec<DailyBar> {
    let seed: u64 = symbol.bytes().fold(1469598103934665603u64, |acc, b| {
        acc.wrapping_mul(1099511628211) ^ b as u64
    });
    let mut state = seed;
    let is_etf = symbol.contains(":51") || symbol.contains(":15");
    let mut px = if symbol == "XSHG:600519" {
        1420.0
    } else if symbol == "XSHE:300750" {
        195.0
    } else if is_etf {
        3.25
    } else {
        28.0
    };

    let mut bars = Vec::with_capacity(720);
    let start = chrono::NaiveDate::from_ymd_opt(2024, 1, 2).unwrap();
    let mut day = start;
    for i in 0..720 {
        while matches!(day.weekday(), chrono::Weekday::Sat | chrono::Weekday::Sun) {
            day = day.succ_opt().unwrap();
        }
        state = state
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        let u = ((state >> 32) as f64) / ((u32::MAX as f64) + 1.0); // [0, 1) 均匀分布
        // 含趋势波段 + 周期回撤，偶发一字涨停（测试涨停买不进跳过）与停牌（测试停牌顺延）
        let regime_drift = match i / 180 {
            0 => 0.00075,
            1 => -0.00025,
            2 => 0.00105,
            _ => 0.00065,
        };
        let vol = if is_etf { 0.0115 } else { 0.0185 };
        let mut ret = regime_drift + (u - 0.49) * 2.0 * vol;
        let suspended = !is_etf && i == 312;
        if !is_etf && (i == 145 || i == 488) {
            ret = 0.102; // 模拟涨停封板
        }
        let open = px * (1.0 + ret * 0.35);
        let close = if suspended {
            px
        } else {
            (px * (1.0 + ret)).max(0.5)
        };
        let high = open.max(close) * (1.0 + 0.006);
        let low = open.min(close) * (1.0 - 0.006);
        bars.push(DailyBar {
            date: day.format("%Y-%m-%d").to_string(),
            open: (open * 1000.0).round() / 1000.0,
            high: (high * 1000.0).round() / 1000.0,
            low: (low * 1000.0).round() / 1000.0,
            close: (close * 1000.0).round() / 1000.0,
            volume: if suspended {
                0.0
            } else {
                1_800_000.0 + u * 2_400_000.0
            },
            suspended,
            pe_ttm: None,
            pb: None,
            roe_pit: None,
            rev_yoy_pit: None,
        });
        px = close;
        day = day.succ_opt().unwrap();
    }
    bars
}

fn dec(v: f64) -> Decimal {
    Decimal::from_f64_retain(v).unwrap_or(Decimal::ZERO)
}

/// 标准正态分布累计概率 Φ(z) 近似（Abramowitz & Stegun 7.1.26，最大误差 < 1.5e-7）。
fn normal_cdf(z: f64) -> f64 {
    let x = z / std::f64::consts::SQRT_2;
    let sign = if x < 0.0 { -1.0 } else { 1.0 };
    let ax = x.abs();
    let t = 1.0 / (1.0 + 0.3275911 * ax);
    let y = 1.0
        - (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t
            + 0.254829592)
            * t
            * (-ax * ax).exp();
    0.5 * (1.0 + sign * y)
}

#[cfg(test)]
fn calc_sharpe(rets: &[f64]) -> f64 {
    calc_sharpe_ppy(rets, ASHARE_TRADING_DAYS_PER_YEAR)
}

fn calc_sharpe_ppy(rets: &[f64], periods_per_year: f64) -> f64 {
    if rets.len() < 10 {
        return 0.0;
    }
    let ppy = periods_per_year.max(24.0);
    let m = rets.iter().sum::<f64>() / rets.len() as f64;
    let v = rets.iter().map(|r| (r - m).powi(2)).sum::<f64>() / (rets.len() - 1) as f64;
    let sd = v.sqrt();
    if sd > 1e-6 {
        ((m - 0.02 / ppy) / sd * ppy.sqrt() * 100.0).round() / 100.0
    } else {
        0.0
    }
}

/// 计算简化 Deflated Sharpe Ratio（DSR）统计防过拟合置信概率 ∈ [0, 1]。
fn calc_dsr_prob(oos_rets: &[f64], oos_sharpe: f64, trial_count: usize, param_count: usize) -> f64 {
    calc_dsr_prob_ppy(
        oos_rets,
        oos_sharpe,
        trial_count,
        param_count,
        ASHARE_TRADING_DAYS_PER_YEAR,
    )
}

fn calc_dsr_prob_ppy(
    oos_rets: &[f64],
    oos_sharpe: f64,
    trial_count: usize,
    param_count: usize,
    periods_per_year: f64,
) -> f64 {
    if oos_rets.len() < 12 || !oos_sharpe.is_finite() {
        return 0.0;
    }
    let ppy = periods_per_year.max(24.0);
    let n = oos_rets.len() as f64;
    let mean = oos_rets.iter().sum::<f64>() / n;
    let var = oos_rets.iter().map(|r| (r - mean).powi(2)).sum::<f64>() / (n - 1.0).max(1.0);
    let sd = var.sqrt();
    if sd <= 1e-7 {
        return 0.0;
    }
    let skew = (oos_rets
        .iter()
        .map(|r| ((r - mean) / sd).powi(3))
        .sum::<f64>()
        / n)
        .clamp(-3.0, 3.0);
    let kurt = (oos_rets
        .iter()
        .map(|r| ((r - mean) / sd).powi(4))
        .sum::<f64>()
        / n
        - 3.0)
        .clamp(-2.0, 10.0);

    // 试验次数与自由参数越多，零假设下期望极值夏普 SR0 越高，对过拟合施加统计惩罚
    let eff_trials = (trial_count.max(1) + param_count.saturating_sub(2)).max(1) as f64;
    let sr0_ann = if eff_trials <= 1.0 {
        0.0
    } else {
        0.34 * (2.0 * eff_trials.ln()).sqrt()
    };
    let sr_step = oos_sharpe / ppy.sqrt();
    let years = (n / ppy).max(0.25);
    let se_ann = ((1.0 - skew * sr_step + ((kurt + 2.0) / 4.0) * sr_step * sr_step).max(0.30)
        / years)
        .sqrt();
    let z = (oos_sharpe - sr0_ann) / se_ann.max(0.25);
    ((normal_cdf(z) * 100.0).round() / 100.0).clamp(0.0, 1.0)
}

fn pearson_abs(xs: &[f64], ys: &[f64]) -> Option<f64> {
    let n = xs.len().min(ys.len());
    if n < 4 {
        return None;
    }
    let mx = xs[..n].iter().sum::<f64>() / n as f64;
    let my = ys[..n].iter().sum::<f64>() / n as f64;
    let mut num = 0.0;
    let mut dx = 0.0;
    let mut dy = 0.0;
    for i in 0..n {
        let a = xs[i] - mx;
        let b = ys[i] - my;
        num += a * b;
        dx += a * a;
        dy += b * b;
    }
    let denom = (dx * dy).sqrt();
    if denom <= 1e-9 {
        return None;
    }
    Some((num / denom).abs().clamp(0.0, 1.0))
}

fn resample_returns(navs: &[f64], points: usize) -> Vec<f64> {
    if navs.len() < 3 || points < 3 {
        return vec![];
    }
    let mut sampled = Vec::with_capacity(points);
    for i in 0..points {
        let idx = ((i * (navs.len() - 1)) / (points - 1)).min(navs.len() - 1);
        sampled.push(navs[idx]);
    }
    sampled
        .windows(2)
        .map(|w| if w[0] > 0.0 { w[1] / w[0] - 1.0 } else { 0.0 })
        .collect()
}

/// 按用户自定义起止日期或压力测试预设切片历史 K 线（严格因果，绝不重排）。
pub fn slice_bars_by_window(
    bars: Vec<DailyBar>,
    stress_preset: &str,
    start_date: &str,
    end_date: &str,
) -> (Vec<DailyBar>, String) {
    if bars.len() < 40 {
        return (bars, "全样本区间".into());
    }
    let sd = start_date.trim();
    let ed = end_date.trim();
    if stress_preset == "custom" || !sd.is_empty() || !ed.is_empty() {
        let sliced: Vec<DailyBar> = bars
            .iter()
            .filter(|b| {
                let d = b.date.get(..10).unwrap_or(b.date.as_str());
                let ok_s = sd.is_empty() || d >= sd;
                let ok_e = ed.is_empty() || d <= ed;
                ok_s && ok_e
            })
            .cloned()
            .collect();
        if sliced.len() >= 35 {
            let label = format!(
                "自定义区间 ({} ~ {})",
                sliced.first().map(|b| b.date.as_str()).unwrap_or(sd),
                sliced.last().map(|b| b.date.as_str()).unwrap_or(ed)
            );
            return (sliced, label);
        }
        return (bars, "自定义区间样本不足 35 根，已自动回退全样本".into());
    }
    match stress_preset {
        "recent_1y" => {
            let take = 250.min(bars.len());
            let start = bars.len().saturating_sub(take);
            (bars[start..].to_vec(), "近 1 年样本".into())
        }
        "bear_stress" => {
            // 自动定位历史中真实回撤最深的 140 根连续弱势压测段
            let win = 140.min(bars.len());
            let mut best_start = 0usize;
            let mut worst_dd = 0.0_f64;
            for s in 0..=bars.len().saturating_sub(win) {
                let mut peak = bars[s].close.max(0.001);
                let mut dd = 0.0_f64;
                for b in &bars[s..(s + win)] {
                    if b.close > peak {
                        peak = b.close;
                    }
                    let cur_dd = b.close / peak - 1.0;
                    if cur_dd < dd {
                        dd = cur_dd;
                    }
                }
                if dd < worst_dd {
                    worst_dd = dd;
                    best_start = s;
                }
            }
            (
                bars[best_start..(best_start + win)].to_vec(),
                format!("熊市最大回撤压测段 ({:.1}%)", worst_dd * 100.0),
            )
        }
        "volatile_stress" => {
            // 自动定位历史中已实现波动率最高的 140 根高波震荡压测段
            let win = 140.min(bars.len());
            let mut best_start = 0usize;
            let mut max_vol = -1.0_f64;
            for s in 0..=bars.len().saturating_sub(win) {
                let seg = &bars[s..(s + win)];
                let rets: Vec<f64> = seg
                    .windows(2)
                    .filter_map(|w| {
                        if w[0].close > 0.0 {
                            Some(w[1].close / w[0].close - 1.0)
                        } else {
                            None
                        }
                    })
                    .collect();
                if rets.len() < 10 {
                    continue;
                }
                let mean = rets.iter().sum::<f64>() / rets.len() as f64;
                let var = rets.iter().map(|r| (r - mean).powi(2)).sum::<f64>() / rets.len() as f64;
                let vol = var.sqrt();
                if vol > max_vol {
                    max_vol = vol;
                    best_start = s;
                }
            }
            (
                bars[best_start..(best_start + win)].to_vec(),
                format!(
                    "高波震荡压测段 (年化波 {:.1}%)",
                    max_vol * ASHARE_TRADING_DAYS_PER_YEAR.sqrt() * 100.0
                ),
            )
        }
        _ => (bars, "全样本区间".into()),
    }
}

/// 由日线确定性切分日内 60m（4 根/日）或 30m（8 根/日）仿真分时 K 线（保持日期前缀 `YYYY-MM-DD` 以严格执行 A 股 T+1 锁仓）。
pub fn build_intraday_bars_from_daily(
    daily: &[DailyBar],
    timeframe: &str,
) -> (Vec<DailyBar>, String) {
    let slots: &[&str] = match timeframe {
        "intraday_30m" => &[
            "10:00", "10:30", "11:00", "11:30", "13:30", "14:00", "14:30", "15:00",
        ],
        "intraday_60m" => &["10:30", "11:30", "14:00", "15:00"],
        _ => return (daily.to_vec(), "日线 (1D)".into()),
    };
    let take_days = 90.min(daily.len());
    let slice = &daily[daily.len().saturating_sub(take_days)..];
    let mut out = Vec::with_capacity(slice.len() * slots.len());
    for bar in slice {
        let k = slots.len() as f64;
        let mut prev_c = bar.open;
        for (idx, ts) in slots.iter().enumerate() {
            let frac = (idx + 1) as f64 / k;
            let wave = ((idx as f64 * 1.37).sin()) * (bar.high - bar.low).abs() * 0.12;
            let close = if idx + 1 == slots.len() {
                bar.close
            } else {
                (bar.open + (bar.close - bar.open) * frac + wave)
                    .clamp(bar.low.min(bar.open), bar.high.max(bar.open))
            };
            let high = prev_c.max(close) * 1.0015;
            let low = prev_c.min(close) * 0.9985;
            out.push(DailyBar {
                date: format!("{} {}", bar.date.get(..10).unwrap_or(&bar.date), ts),
                open: (prev_c * 1000.0).round() / 1000.0,
                high: (high * 1000.0).round() / 1000.0,
                low: (low * 1000.0).round() / 1000.0,
                close: (close * 1000.0).round() / 1000.0,
                volume: (bar.volume / k).round(),
                suspended: bar.suspended,
                pe_ttm: bar.pe_ttm,
                pb: bar.pb,
                roe_pit: bar.roe_pit,
                rev_yoy_pit: bar.rev_yoy_pit,
            });
            prev_c = close;
        }
    }
    let label = if timeframe == "intraday_30m" {
        "日内 30 分钟 · 日线衍生仿真 (T+1 锁仓)"
    } else {
        "日内 60 分钟 · 日线衍生仿真 (T+1 锁仓)"
    };
    (out, label.into())
}

/// 按因果 trailing 20 根市场趋势/波动率拆分牛市/震荡/弱势回调三段压力表现。
fn compute_regime_stress_breakdown(bars: &[DailyBar], navs: &[f64]) -> Vec<RegimeStressItem> {
    if bars.len() < 25 || navs.len() < bars.len() {
        return vec![];
    }
    let mut buckets: [Vec<(f64, f64)>; 3] = [vec![], vec![], vec![]];
    for i in 20..bars.len() {
        let c0 = bars[i - 20].close;
        let c1 = bars[i - 1].close;
        if c0 <= 0.0 || c1 <= 0.0 || navs[i - 1] <= 0.0 {
            continue;
        }
        let trend20 = c1 / c0 - 1.0;
        let sr = navs[i] / navs[i - 1] - 1.0;
        let br = bars[i].close / c1 - 1.0;
        let idx = if trend20 >= 0.03 {
            0 // 多头趋势段
        } else if trend20 <= -0.03 {
            2 // 弱势回调段
        } else {
            1 // 震荡拉锯段
        };
        buckets[idx].push((sr, br));
    }
    let names = ["多头趋势段", "震荡拉锯段", "弱势回调段"];
    buckets
        .iter()
        .enumerate()
        .map(|(idx, pairs)| {
            let mut s_nav = 1.0_f64;
            let mut b_nav = 1.0_f64;
            let mut peak = 1.0_f64;
            let mut dd = 0.0_f64;
            for (sr, br) in pairs {
                s_nav *= 1.0 + sr;
                b_nav *= 1.0 + br;
                if s_nav > peak {
                    peak = s_nav;
                }
                let cur_dd = (s_nav / peak - 1.0) * 100.0;
                if cur_dd < dd {
                    dd = cur_dd;
                }
            }
            RegimeStressItem {
                regime: names[idx].into(),
                bars: pairs.len(),
                strategy_return_pct: ((s_nav - 1.0) * 1000.0).round() / 10.0,
                benchmark_return_pct: ((b_nav - 1.0) * 1000.0).round() / 10.0,
                max_dd_pct: (dd * 10.0).round() / 10.0,
            }
        })
        .collect()
}

/// 真实库内相关性计算：优先与策略资产库现有策略日收益序列计算皮尔逊相关矩阵（返回相关性、诚实计算方法标记与对比策略数）。
fn calc_library_correlation(
    daily_navs: &[f64],
    bars: &[DailyBar],
    library_curves: &[Vec<f64>],
    identical_code_in_library: bool,
) -> (f64, String, usize) {
    if identical_code_in_library {
        return (0.96, "identical_code_guard".into(), library_curves.len());
    }
    let mut corrs = Vec::new();
    for curve in library_curves {
        if curve.len() < 4 {
            continue;
        }
        let lib_rets: Vec<f64> = curve
            .windows(2)
            .map(|w| if w[0] > 0.0 { w[1] / w[0] - 1.0 } else { 0.0 })
            .collect();
        let cand_rets = resample_returns(daily_navs, curve.len());
        if let Some(c) = pearson_abs(&cand_rets, &lib_rets) {
            corrs.push(c);
        }
    }
    if !corrs.is_empty() {
        let avg = corrs.iter().sum::<f64>() / corrs.len() as f64;
        return (
            (avg * 100.0).round() / 100.0,
            "pearson_daily_returns".into(),
            corrs.len(),
        );
    }
    // 兜底：无对比策略曲线时，以策略日收益率相对标的基准日收益率的绝对皮尔逊相关性度量择时独立度（满仓死拿=1.0，独立波段择时低相关）
    let mut strat_rets = Vec::new();
    let mut bench_rets = Vec::new();
    for i in 1..daily_navs.len().min(bars.len()) {
        if daily_navs[i - 1] > 0.0 && bars[i - 1].close > 0.0 {
            let sr = daily_navs[i] / daily_navs[i - 1] - 1.0;
            let br = bars[i].close / bars[i - 1].close - 1.0;
            strat_rets.push(sr);
            bench_rets.push(br);
        }
    }
    let raw = pearson_abs(&strat_rets, &bench_rets).unwrap_or(0.25);
    (
        (raw * 100.0).round() / 100.0,
        "strategy_vs_benchmark".into(),
        0,
    )
}

pub struct BacktestParams<'a> {
    pub symbol: &'a str,
    pub symbol_name: &'a str,
    pub strategy_kind: &'a str,
    pub code: &'a str,
    pub lookback: usize,
    pub stop_loss: f64,
    pub slippage_bps: f64,
    pub initial_capital: f64,
    pub entry_ban_reason: Option<&'a str>,
    pub profile: &'a MarketProfile,
    pub gates: &'a [CustomGateSpec],
    pub bars_input: Option<Vec<DailyBar>>,
    pub data_source: &'a str,
    pub signal_engine: &'a str,
    pub precomputed_signals: Option<Vec<f64>>,
    pub lookahead_clean: bool,
    pub sandbox_runtime_ms: u64,
    pub sandbox_error: &'a str,
    pub trial_count: usize,
    pub library_curves: &'a [Vec<f64>],
    pub identical_code_in_library: bool,
}

/// 按时间轴切分 Train (前 60%) / Validation (中 20%) / Holdout OOS (后 20%) 及 3 窗滚动 Walk-Forward。
fn compute_timeline_splits_and_walk_forward(
    daily_navs: &[f64],
    bars: &[DailyBar],
    distinct_days: usize,
    ppy: f64,
    sandbox_failed: bool,
) -> (f64, f64, f64, f64, f64, Vec<f64>, usize, String) {
    let n = daily_navs.len();
    if sandbox_failed || n < 12 {
        return (
            0.0,
            0.0,
            0.0,
            0.0,
            0.0,
            vec![],
            0,
            "insufficient_bars".into(),
        );
    }
    let slice_rets = |start: usize, end: usize| -> Vec<f64> {
        let s = start.max(1);
        let e = end.min(n);
        if s >= e {
            return vec![];
        }
        let mut out = Vec::with_capacity(e - s);
        for k in s..e {
            if daily_navs[k - 1] > 0.0 {
                out.push(daily_navs[k] / daily_navs[k - 1] - 1.0);
            }
        }
        out
    };

    if distinct_days >= 180 && n >= 180 {
        let train_end = (n * 60) / 100;
        let val_end = (n * 80) / 100;
        let train_rets = slice_rets(1, train_end);
        let val_rets = slice_rets(train_end, val_end);
        let train_val_rets = slice_rets(1, val_end);
        let holdout_rets = slice_rets(val_end, n);

        let train_sharpe = calc_sharpe_ppy(&train_rets, ppy);
        let val_sharpe = calc_sharpe_ppy(&val_rets, ppy);
        let train_val_sharpe = calc_sharpe_ppy(&train_val_rets, ppy);
        let oos_sharpe = calc_sharpe_ppy(&holdout_rets, ppy);

        // 真 3 窗滚动 Walk-Forward：
        // Fold 1: Train [0..40%] -> OOS [40%..60%]
        // Fold 2: Train [20..60%] -> OOS [60%..80%]
        // Fold 3: Train [40..80%] -> OOS [80%..100%]
        let w40 = (n * 40) / 100;
        let fold1 = slice_rets(w40, train_end);
        let fold2 = slice_rets(train_end, val_end);
        let fold3 = &holdout_rets;
        let wf_oos_min_sharpe = if fold1.len() >= 12 && fold2.len() >= 12 && fold3.len() >= 12 {
            let s1 = calc_sharpe_ppy(&fold1, ppy);
            let s2 = calc_sharpe_ppy(&fold2, ppy);
            let s3 = calc_sharpe_ppy(fold3, ppy);
            s1.min(s2).min(s3)
        } else {
            oos_sharpe
        };
        let holdout_days = bars[val_end.min(bars.len())..]
            .iter()
            .map(|b| b.date.get(..10).unwrap_or(b.date.as_str()))
            .collect::<std::collections::BTreeSet<_>>()
            .len();
        (
            train_sharpe,
            val_sharpe,
            train_val_sharpe,
            oos_sharpe,
            wf_oos_min_sharpe,
            holdout_rets,
            holdout_days,
            "60_20_20_walk_forward_3fold".into(),
        )
    } else {
        // 短样本（< 180 交易日）预览切分（等级由 evaluate_strategy_tier 硬封顶 B 级体验卡）
        let split = (n * 65) / 100;
        let train_rets = slice_rets(1, split);
        let oos_rets = slice_rets(split, n);
        let train_sharpe = calc_sharpe_ppy(&train_rets, ppy);
        let oos_sharpe = calc_sharpe_ppy(&oos_rets, ppy);
        let wf_min = if oos_rets.len() >= 36 {
            let seg = oos_rets.len() / 3;
            let s1 = calc_sharpe_ppy(&oos_rets[..seg], ppy);
            let s2 = calc_sharpe_ppy(&oos_rets[seg..(seg * 2)], ppy);
            let s3 = calc_sharpe_ppy(&oos_rets[(seg * 2)..], ppy);
            s1.min(s2).min(s3)
        } else {
            oos_sharpe
        };
        (
            train_sharpe,
            oos_sharpe,
            train_sharpe,
            oos_sharpe,
            wf_min,
            oos_rets,
            0,
            "short_sample_preview".into(),
        )
    }
}

/// Rust `rust_decimal` 确定性撮合回测引擎（严格遵循 A 股全板块涨跌停/ST/ETF 免印花税/T+1/停牌顺延/100 股整手与交易宪法禁买红线）。
pub fn run_backtest(p: BacktestParams<'_>) -> BacktestOutcome {
    run_backtest_with_constitution(p, None)
}

/// 带个人交易铁律逐日硬拦截的确定性撮合回测引擎（执行低价股/低成交额/涨跌停不追买/次新股硬防线）。
pub fn run_backtest_with_constitution(
    p: BacktestParams<'_>,
    constitution: Option<&crate::studio_models::TradingConstitution>,
) -> BacktestOutcome {
    run_backtest_with_policy(p, constitution, None)
}

/// 完整内环确定性撮合回测引擎：叠加个人交易铁律与活跃风控策略（单笔止损、峰值熔断、高波降仓、`g1..g6` 硬守卫与白名单 DIY 防线）。
pub fn run_backtest_with_policy(
    p: BacktestParams<'_>,
    constitution: Option<&crate::studio_models::TradingConstitution>,
    risk_policy: Option<&crate::risk_policy::ActiveRiskPolicy>,
) -> BacktestOutcome {
    let BacktestParams {
        symbol,
        symbol_name,
        strategy_kind,
        code,
        lookback,
        stop_loss,
        slippage_bps,
        initial_capital,
        entry_ban_reason,
        profile,
        gates,
        bars_input,
        data_source,
        signal_engine,
        precomputed_signals,
        lookahead_clean,
        sandbox_runtime_ms,
        sandbox_error,
        trial_count,
        library_curves,
        identical_code_in_library,
    } = p;

    let ast_audit = inspect_python_strategy(code);
    let param_count = count_strategy_params(code);
    let bars = bars_input
        .filter(|b| b.len() >= 35)
        .unwrap_or_else(|| synthetic_bars_for_symbol(symbol));
    let closes: Vec<f64> = bars.iter().map(|b| b.close).collect();

    // 严禁任何静默降级：只要传入了非空策略 code 而 signal_engine != "python_sandbox"，一律视为 sandbox_failed
    let has_code = !code.trim().is_empty();
    let allow_native_preview = !has_code && signal_engine == "native_archetype_preview";
    let sandbox_failed = (!allow_native_preview && !ast_audit.passed)
        || entry_ban_reason.is_some()
        || (has_code && signal_engine != "python_sandbox")
        || (!has_code && !allow_native_preview && precomputed_signals.is_none());
    let signals = if sandbox_failed {
        vec![0.0; bars.len()]
    } else if let Some(mut pre) = precomputed_signals {
        if pre.len() < bars.len() {
            let pad = vec![0.0; bars.len() - pre.len()];
            pre.splice(0..0, pad);
        } else if pre.len() > bars.len() {
            pre.truncate(bars.len());
        }
        pre
    } else if allow_native_preview {
        generate_native_signals(strategy_kind, &closes, lookback, stop_loss)
    } else {
        vec![0.0; bars.len()]
    };

    let eff_capital = if initial_capital.is_finite() && initial_capital >= 1_000.0 {
        initial_capital
    } else {
        1_000_000.0
    };
    let initial_cash = dec(eff_capital);
    let mut cash = initial_cash;
    let mut shares: i64 = 0;
    let mut bought_today: i64 = 0;
    let mut total_fees = Decimal::ZERO;
    let mut trades_count = 0usize;
    let mut winning_sells = 0usize;
    let mut total_sells = 0usize;
    let mut avg_cost = Decimal::ZERO;
    let mut limit_up_skips = 0usize;
    let mut suspension_skips = 0usize;

    let sec_rule = classify_ashare_security(symbol, symbol_name);
    let limit_pct = crate::ashare_rules::resolve_effective_limit_pct(&sec_rule, profile);
    let enforce_limit_susp = risk_policy
        .map(|rp| rp.enforce_limit_suspension)
        .unwrap_or(true);
    let enforce_t1 = risk_policy
        .map(|rp| rp.enforce_t_plus_one)
        .unwrap_or(profile.t_plus_one);
    let lot = profile.lot_size.max(1);
    let slip = slippage_bps.clamp(0.0, 100.0) / 10_000.0;
    let comm_rate = dec(profile.commission_bps / 10_000.0);
    let min_comm = dec(profile.min_commission_yuan);
    let stamp_rate = if sec_rule.exempt_stamp_duty {
        Decimal::ZERO
    } else {
        dec(profile.sell_stamp_duty_bps / 10_000.0)
    };
    let transfer_rate = dec(profile.transfer_fee_bps / 10_000.0);

    let base_px = bars[0].close.max(0.001);

    let mut peak_nav = 1.0_f64;
    let mut max_dd = 0.0_f64;
    let mut daily_navs = Vec::with_capacity(bars.len());
    let mut curve = Vec::new();
    let stride = (bars.len() / 60).max(1);

    let mut prev_day_close = bars[0].open.max(0.001);
    let mut prev_day_equity = initial_cash;
    let mut day_turnover_notional = Decimal::ZERO;
    for i in 0..bars.len() {
        let bar = &bars[i];
        // T+1 解锁与涨跌停参考昨收（跨交易日才切换昨收并解锁昨日买入，确保日内分钟线涨跌停与 T+1 准确）
        if i > 0 {
            let cur_day = bar.date.get(..10).unwrap_or(bar.date.as_str());
            let prev_day = bars[i - 1]
                .date
                .get(..10)
                .unwrap_or(bars[i - 1].date.as_str());
            if cur_day != prev_day {
                bought_today = 0;
                prev_day_close = bars[i - 1].close.max(0.001);
                prev_day_equity =
                    (cash + dec(bars[i - 1].close) * Decimal::from(shares)).max(Decimal::ONE);
                day_turnover_notional = Decimal::ZERO;
            }
        }
        let exec_base = if bar.open > 0.0 { bar.open } else { bar.close };
        let day_chg = if prev_day_close > 0.0 {
            exec_base / prev_day_close - 1.0
        } else {
            0.0
        };
        let mut skipped_limit_today = false;

        // 严格消除同 Bar 收盘成交前视偏差：Bar i 仅执行 Bar i-1 收盘后生成的目标仓位，并按 Bar i 开盘价撮合
        let mut target_w = if i > 0 {
            signals[i - 1].clamp(0.0, 1.0)
        } else {
            0.0
        };
        let exec_base_dec = dec(exec_base);
        let px_dec = dec(bar.close);
        let total_equity_exec = cash + exec_base_dec * Decimal::from(shares);
        let cur_weight_ratio = if total_equity_exec > Decimal::ZERO {
            ((exec_base_dec * Decimal::from(shares)) / total_equity_exec)
                .to_f64()
                .unwrap_or(0.0)
                .clamp(0.0, 1.0)
        } else {
            0.0
        };

        let mut policy_block_buy = false;
        if let Some(rp) = risk_policy
            && i > 0
        {
            let cur_nav_open = (total_equity_exec / initial_cash).to_f64().unwrap_or(1.0);
            let live_dd_pct = ((cur_nav_open / peak_nav.max(1e-6)) - 1.0) * 100.0;
            let day_ret_pct = ((total_equity_exec / prev_day_equity.max(Decimal::ONE))
                .to_f64()
                .unwrap_or(1.0)
                - 1.0)
                * 100.0;
            let hv20 = crate::ashare_rules::compute_recent_hv20(&bars, i);
            let in_earnings = crate::ashare_rules::is_earnings_announcement_window(&bars, i);
            let (adj_w, blk, _) = rp.adjust_weight_ratio(
                target_w,
                cur_weight_ratio,
                hv20,
                live_dd_pct,
                day_ret_pct,
                in_earnings,
                false,
            );
            target_w = adj_w;
            policy_block_buy = blk;
            // 单笔硬止损：浮亏触发铁律阈值时强制降仓为 0（严格走下方卖出腿，绝不穿透 T+1 与跌停板）
            if shares > 0 && avg_cost > Decimal::ZERO {
                let open_pnl_pct =
                    ((exec_base_dec / avg_cost).to_f64().unwrap_or(1.0) - 1.0) * 100.0;
                if open_pnl_pct <= rp.single_trade_stop_pct {
                    target_w = 0.0;
                    policy_block_buy = true;
                }
            }
        }

        if enforce_limit_susp && bar.suspended {
            suspension_skips += 1;
        } else if i > 0 {
            let desired_value = total_equity_exec * dec(target_w);
            let current_value = exec_base_dec * Decimal::from(shares);
            let diff = desired_value - current_value;
            let threshold = total_equity_exec * dec(0.06);

            if diff > threshold && !policy_block_buy && entry_ban_reason.is_none() {
                let const_buy_block = constitution.and_then(|c| {
                    crate::ashare_rules::is_buy_blocked_by_constitution_on_bar(
                        symbol,
                        symbol_name,
                        &bars,
                        i,
                        exec_base,
                        day_chg,
                        limit_pct,
                        c,
                    )
                });
                let hit_limit_up = enforce_limit_susp && day_chg >= limit_pct - 0.002;
                if hit_limit_up || const_buy_block.is_some() {
                    limit_up_skips += 1;
                    skipped_limit_today = true;
                } else {
                    let exec_px = dec(exec_base * (1.0 + slip));
                    let mut buy_budget_val = diff;
                    if let Some(rp) = risk_policy
                        && rp.enforce_turnover_budget
                    {
                        let max_turn = total_equity_exec * dec(rp.max_daily_turnover_pct / 100.0);
                        let rem_turn = (max_turn - day_turnover_notional).max(Decimal::ZERO);
                        buy_budget_val = buy_budget_val.min(rem_turn);
                    }
                    let max_affordable = (cash
                        / (exec_px * (Decimal::ONE + comm_rate + transfer_rate)))
                        .to_i64()
                        .unwrap_or(0);
                    let want_shares = (buy_budget_val / exec_px)
                        .to_i64()
                        .unwrap_or(0)
                        .min(max_affordable);
                    let buy_shares = (want_shares / lot) * lot;
                    if buy_shares >= lot {
                        let notional = exec_px * Decimal::from(buy_shares);
                        let comm = (notional * comm_rate).max(min_comm);
                        let fee = comm + notional * transfer_rate;
                        if cash >= notional + fee {
                            let new_total_shares = shares + buy_shares;
                            avg_cost = (avg_cost * Decimal::from(shares) + notional + fee)
                                / Decimal::from(new_total_shares);
                            cash -= notional + fee;
                            shares = new_total_shares;
                            if enforce_t1 {
                                bought_today += buy_shares;
                            }
                            day_turnover_notional += notional;
                            total_fees += fee;
                            trades_count += 1;
                        }
                    }
                }
            } else if -diff > threshold && shares > 0 {
                let sellable = if enforce_t1 {
                    (shares - bought_today).max(0)
                } else {
                    shares
                };
                if enforce_limit_susp && day_chg <= -(limit_pct - 0.002) {
                    limit_up_skips += 1;
                    skipped_limit_today = true;
                } else if sellable > 0 {
                    let exec_px = dec(exec_base * (1.0 - slip));
                    let want_sell = ((-diff) / exec_px).to_i64().unwrap_or(0).min(sellable);
                    let sell_shares = if target_w <= 0.01 || want_sell >= sellable {
                        sellable
                    } else {
                        (want_sell / lot) * lot
                    };
                    if sell_shares > 0 {
                        let notional = exec_px * Decimal::from(sell_shares);
                        let comm = (notional * comm_rate).max(min_comm);
                        let fee = comm + notional * (stamp_rate + transfer_rate);
                        cash += (notional - fee).max(Decimal::ZERO);
                        shares -= sell_shares;
                        day_turnover_notional += notional;
                        total_fees += fee;
                        trades_count += 1;
                        total_sells += 1;
                        let net_realized = (exec_px - avg_cost) * Decimal::from(sell_shares) - fee;
                        if net_realized > Decimal::ZERO {
                            winning_sells += 1;
                        }
                        if shares == 0 {
                            avg_cost = Decimal::ZERO;
                        }
                    }
                }
            }
        }

        let nav_dec = (cash + px_dec * Decimal::from(shares)) / initial_cash;
        let nav = nav_dec.to_f64().unwrap_or(1.0);
        if nav > peak_nav {
            peak_nav = nav;
        }
        let dd = (nav / peak_nav - 1.0) * 100.0;
        if dd < max_dd {
            max_dd = dd;
        }
        daily_navs.push(nav);

        if i % stride == 0 || i + 1 == bars.len() || skipped_limit_today {
            curve.push(BacktestPoint {
                date: bar.date.clone(),
                strategy_nav: (nav * 10000.0).round() / 10000.0,
                benchmark_nav: ((bar.close / base_px) * 10000.0).round() / 10000.0,
                limit_skip: skipped_limit_today,
            });
        }
    }

    let final_nav = *daily_navs.last().unwrap_or(&1.0);
    let distinct_days = bars
        .iter()
        .map(|b| b.date.get(..10).unwrap_or(b.date.as_str()))
        .collect::<std::collections::BTreeSet<_>>()
        .len()
        .max(1);
    let years = (distinct_days as f64 / ASHARE_TRADING_DAYS_PER_YEAR).max(0.25);
    let total_return_pct = ((final_nav - 1.0) * 100.0 * 100.0).round() / 100.0;
    let cagr_pct = ((final_nav.max(0.01).powf(1.0 / years) - 1.0) * 100.0 * 100.0).round() / 100.0;
    let bench_final = bars.last().map(|b| b.close / base_px).unwrap_or(1.0);
    let benchmark_cagr_pct =
        ((bench_final.max(0.01).powf(1.0 / years) - 1.0) * 100.0 * 100.0).round() / 100.0;

    // 按实际单日 bar 数自适应年化因子（日线=244，60m=976，30m=1952），消除 242/252 混用
    let bars_per_day = (bars.len() as f64 / distinct_days as f64).clamp(1.0, 16.0);
    let ppy = ASHARE_TRADING_DAYS_PER_YEAR * bars_per_day;

    let (
        train_sharpe,
        val_sharpe,
        train_val_sharpe,
        oos_sharpe,
        wf_oos_min_sharpe,
        oos_rets,
        holdout_days,
        split_mode,
    ) = compute_timeline_splits_and_walk_forward(
        &daily_navs,
        &bars,
        distinct_days,
        ppy,
        sandbox_failed,
    );

    let eff_trials = trial_count.max(1);
    let dsr_prob = if sandbox_failed {
        0.0
    } else {
        calc_dsr_prob_ppy(&oos_rets, oos_sharpe, eff_trials, param_count, ppy)
    };

    let win_rate_pct = if total_sells > 0 {
        ((winning_sells as f64 / total_sells as f64) * 1000.0).round() / 10.0
    } else {
        0.0
    };
    let (corr_estimate, corr_method, corr_peer_count) = if sandbox_failed {
        (1.0, "sandbox_failed".into(), 0)
    } else {
        calc_library_correlation(
            &daily_navs,
            &bars,
            library_curves,
            identical_code_in_library,
        )
    };
    let regime_stress = compute_regime_stress_breakdown(&bars, &daily_navs);
    let date_range = format!(
        "{} ~ {}",
        bars.first().map(|b| b.date.as_str()).unwrap_or(""),
        bars.last().map(|b| b.date.as_str()).unwrap_or("")
    );
    let bar_count = bars.len();
    let is_intraday = bars.first().map(|b| b.date.len() > 10).unwrap_or(false);
    let timeframe_label = if is_intraday {
        "日内分钟线 · 日线衍生仿真 (T+1 锁仓)".into()
    } else {
        "日线 (1D)".into()
    };

    // 评估全部 DIY 验真闸门（第 1 道安全沙箱按严格优先级校验：AST -> 交易宪法禁买 -> python_missing -> python_sandbox_error -> lookahead）
    let sandbox_safe = !sandbox_failed
        && ast_audit.passed
        && entry_ban_reason.is_none()
        && (allow_native_preview || (signal_engine == "python_sandbox" && lookahead_clean));
    let mut gate_results = Vec::new();
    let mut enabled_pass = 0usize;
    let mut enabled_total = 0usize;
    for g in gates {
        if !g.enabled && !g.locked {
            gate_results.push(GateEvaluation {
                id: g.id.clone(),
                name: g.name.clone(),
                passed: true,
                locked: false,
                skipped: true,
                actual_label: "大门敞开 · 跳过".into(),
                rule_label: "已豁免".into(),
            });
            continue;
        }
        enabled_total += 1;
        let (passed, actual_label, rule_label) = match g.metric.as_str() {
            "ast" => (
                sandbox_safe,
                if !ast_audit.passed {
                    format!("{} 项 AST 拦截", ast_audit.violations.len())
                } else if entry_ban_reason.is_some() {
                    "交易宪法禁买拦截".into()
                } else if signal_engine == "python_missing" {
                    "未检测到 Python 3.10+".into()
                } else if signal_engine == "python_sandbox_error" {
                    "沙箱运行异常".into()
                } else if signal_engine == "python_sandbox" && !lookahead_clean {
                    "未来函数拦截".into()
                } else if !sandbox_safe {
                    "沙箱未就绪拦截".into()
                } else {
                    "0 违规 · 无前视".into()
                },
                "零高危 · 无未来函数".into(),
            ),
            "oos_sharpe" => (
                oos_sharpe >= g.threshold,
                format!("{oos_sharpe:.2}"),
                format!(">= {:.2}", g.threshold),
            ),
            "max_dd" => (
                max_dd.abs() <= g.threshold,
                format!("-{:.1}%", max_dd.abs()),
                format!("<= {:.1}%", g.threshold),
            ),
            "slippage_cagr" | "cagr" => (
                cagr_pct >= g.threshold,
                format!("{cagr_pct:+.1}%"),
                format!(">= {:.1}%", g.threshold),
            ),
            "corr" => (
                corr_estimate <= g.threshold,
                format!("{corr_estimate:.2}"),
                format!("<= {:.2}", g.threshold),
            ),
            "dsr_prob" => (
                dsr_prob >= g.threshold,
                format!("{dsr_prob:.2}"),
                format!(">= {:.2}", g.threshold),
            ),
            _ => (
                win_rate_pct >= g.threshold,
                format!("{win_rate_pct:.1}%"),
                format!(">= {:.1}%", g.threshold),
            ),
        };
        if passed {
            enabled_pass += 1;
        }
        gate_results.push(GateEvaluation {
            id: g.id.clone(),
            name: g.name.clone(),
            passed,
            locked: g.locked,
            skipped: false,
            actual_label,
            rule_label,
        });
    }

    let (sss_eligible, mut strict_cap_reason) = evaluate_sss_eligibility(gates);
    if let Some(ban_msg) = entry_ban_reason {
        strict_cap_reason = ban_msg.to_owned();
    }
    let all_gates_passed = sandbox_safe && enabled_pass == enabled_total && enabled_total > 0;
    let rounded_max_dd = (max_dd * 10.0).round() / 10.0;
    let eval_bar_count = if data_source.ends_with("_derived_intraday") {
        distinct_days
    } else {
        bar_count
    };
    let mut tier_report = evaluate_strategy_tier(TierEvalInput {
        sandbox_safe,
        strict_eligible: sss_eligible,
        strict_cap_reason: &strict_cap_reason,
        data_source,
        enabled_pass,
        enabled_total,
        all_gates_passed,
        bar_count: eval_bar_count,
        trades_count,
        param_count,
        cagr_pct,
        oos_sharpe,
        max_drawdown_pct: rounded_max_dd,
        dsr_prob,
        corr_estimate,
        wf_oos_min_sharpe,
        regime_stress: &regime_stress,
    });
    tier_report.server_trial_count = eff_trials;
    tier_report.holdout_days = holdout_days;
    let tier_cap_reason = if !tier_report.cap_reason.is_empty() {
        tier_report.cap_reason.clone()
    } else {
        strict_cap_reason
    };
    let suggested_tier = tier_report.tier.clone();
    let can_mint = tier_report.can_mint;
    let evidence_level = tier_report.evidence_level.clone();
    let effective_sandbox_error = if !sandbox_error.is_empty() {
        sandbox_error.to_owned()
    } else if let Some(ban_msg) = entry_ban_reason {
        ban_msg.to_owned()
    } else {
        String::new()
    };

    // 按年份切片汇总年度收益（UTF-8 安全切片，防止异常日期导致 panic）
    let mut annual_returns = Vec::new();
    let mut yr_start_nav = 1.0;
    let mut cur_yr = bars[0].date.get(2..4).unwrap_or("26").to_string();
    for (idx, b) in bars.iter().enumerate() {
        let yr = b.date.get(2..4).unwrap_or("26");
        if yr != cur_yr {
            let prev_nav = daily_navs[idx - 1];
            let yr_ret = ((prev_nav / yr_start_nav - 1.0) * 1000.0).round() / 10.0;
            annual_returns.push((cur_yr.clone(), yr_ret));
            cur_yr = yr.to_string();
            yr_start_nav = prev_nav;
        }
    }
    let last_yr_ret = ((final_nav / yr_start_nav - 1.0) * 1000.0).round() / 10.0;
    annual_returns.push((cur_yr, last_yr_ret));

    BacktestOutcome {
        symbol: symbol.into(),
        market_profile: profile.name.clone(),
        data_source: data_source.into(),
        signal_engine: signal_engine.into(),
        lookahead_clean,
        sandbox_runtime_ms,
        sandbox_error: effective_sandbox_error,
        slippage_bps,
        initial_capital_yuan: eff_capital,
        param_count,
        ast_audit,
        total_return_pct,
        cagr_pct,
        benchmark_cagr_pct,
        max_drawdown_pct: (max_dd * 10.0).round() / 10.0,
        train_sharpe,
        val_sharpe,
        train_val_sharpe,
        oos_sharpe,
        dsr_prob,
        wf_oos_min_sharpe,
        win_rate_pct,
        corr_estimate,
        corr_method,
        corr_peer_count,
        timeframe_label,
        window_label: "全样本区间".into(),
        date_range,
        bar_count,
        holdout_days,
        split_mode,
        server_trial_count: eff_trials,
        can_mint,
        evidence_level,
        regime_stress,
        trades_count,
        limit_up_skips,
        suspension_skips,
        total_fees_yuan: (total_fees.to_f64().unwrap_or(0.0) * 100.0).round() / 100.0,
        gate_results,
        all_gates_passed,
        sss_eligible,
        tier_cap_reason,
        suggested_tier,
        tier_report,
        curve,
        annual_returns,
    }
}

/// 多标的 ETF/股票横截面轮动组合回测单标的贡献明细。
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct SymbolContribution {
    pub symbol: String,
    pub name: String,
    pub avg_weight_pct: f64,
    pub trades: usize,
    pub contrib_pct: f64,
}

/// 多标的 ETF/股票横截面轮动回测完整结果。
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct PortfolioBacktestOutcome {
    pub symbols: Vec<String>,
    pub symbol_names: Vec<String>,
    pub market_profile: String,
    pub data_source: String,
    pub signal_engine: String,
    pub lookahead_clean: bool,
    pub sandbox_runtime_ms: u64,
    pub sandbox_error: String,
    pub slippage_bps: f64,
    #[serde(default)]
    pub initial_capital_yuan: f64,
    pub param_count: usize,
    pub ast_audit: AstAuditResult,
    pub total_return_pct: f64,
    pub cagr_pct: f64,
    pub benchmark_cagr_pct: f64,
    pub max_drawdown_pct: f64,
    #[serde(default)]
    pub train_sharpe: f64,
    #[serde(default)]
    pub val_sharpe: f64,
    #[serde(default)]
    pub train_val_sharpe: f64,
    pub oos_sharpe: f64,
    #[serde(default)]
    pub wf_oos_min_sharpe: f64,
    pub dsr_prob: f64,
    pub win_rate_pct: f64,
    pub corr_estimate: f64,
    #[serde(default)]
    pub date_range: String,
    #[serde(default)]
    pub bar_count: usize,
    #[serde(default)]
    pub holdout_days: usize,
    #[serde(default)]
    pub split_mode: String,
    #[serde(default)]
    pub server_trial_count: usize,
    #[serde(default)]
    pub can_mint: bool,
    #[serde(default)]
    pub evidence_level: String,
    #[serde(default)]
    pub regime_stress: Vec<RegimeStressItem>,
    pub trades_count: usize,
    pub total_fees_yuan: f64,
    pub gate_results: Vec<GateEvaluation>,
    pub all_gates_passed: bool,
    #[serde(default = "default_true_flag")]
    pub sss_eligible: bool,
    #[serde(default)]
    pub tier_cap_reason: String,
    pub suggested_tier: String,
    #[serde(default)]
    pub tier_report: TierReport,
    pub per_symbol_contrib: Vec<SymbolContribution>,
    pub curve: Vec<BacktestPoint>,
    pub annual_returns: Vec<(String, f64)>,
}

/// Rust 原生确定性多标的动量+低波 Top-K 轮动权重生成器（仅限显式无代码 `native_archetype_preview` 模式使用）。
pub fn generate_native_rotation_weights(
    aligned: &[(String, Vec<DailyBar>)],
    lookback: usize,
    top_k: usize,
    rebalance_days: usize,
) -> Vec<std::collections::BTreeMap<String, f64>> {
    let n = aligned.first().map(|(_, b)| b.len()).unwrap_or(0);
    let lb = lookback.clamp(5, 120);
    let k = top_k.clamp(1, aligned.len().max(1));
    let reb = rebalance_days.clamp(1, 30);
    let mut out = Vec::with_capacity(n);
    let mut current: std::collections::BTreeMap<String, f64> = std::collections::BTreeMap::new();
    for i in 0..n {
        if i < lb {
            out.push(std::collections::BTreeMap::new());
            continue;
        }
        if (i - lb).is_multiple_of(reb) || current.is_empty() {
            let mut scored: Vec<(String, f64)> = Vec::new();
            for (sym, bars) in aligned {
                let p_now = bars[i].close;
                let p_prev = bars[i - lb].close;
                if p_prev <= 0.0 || p_now <= 0.0 {
                    continue;
                }
                let mom = p_now / p_prev - 1.0;
                let mut rets = Vec::with_capacity(lb);
                for j in (i - lb + 1)..=i {
                    let prev = bars[j - 1].close;
                    if prev > 0.0 {
                        rets.push(bars[j].close / prev - 1.0);
                    }
                }
                let m = if rets.is_empty() {
                    0.0
                } else {
                    rets.iter().sum::<f64>() / rets.len() as f64
                };
                let var = if rets.len() > 1 {
                    rets.iter().map(|r| (r - m).powi(2)).sum::<f64>() / (rets.len() - 1) as f64
                } else {
                    0.0002
                };
                let vol = (var.sqrt() * ASHARE_TRADING_DAYS_PER_YEAR.sqrt()).max(0.08);
                if mom > 0.0 {
                    scored.push((sym.clone(), mom / vol));
                }
            }
            scored.sort_by(|a, b| b.1.partial_cmp(&a.1).unwrap_or(std::cmp::Ordering::Equal));
            current.clear();
            let chosen = scored.into_iter().take(k).collect::<Vec<_>>();
            if !chosen.is_empty() {
                let w = (0.92 / chosen.len() as f64 * 1000.0).round() / 1000.0;
                for (sym, _) in chosen {
                    current.insert(sym, w);
                }
            }
        }
        out.push(current.clone());
    }
    out
}

pub type AlignedUniverse = (Vec<String>, Vec<String>, Vec<(String, Vec<DailyBar>)>);

/// 将多只标的的日线按公共时间窗内的**交易日并集**对齐，并对单只标的停牌缺失日做严格因果前值填充（LOCF）且标 `suspended = true`。
/// 彻底避免“一只标的停牌、其余正常标的整天被蒸发”的失真，同时保证扩展 PIT 字段绝不后向回填未来公告值。
pub fn align_universe_bars(raw: Vec<(String, String, Vec<DailyBar>)>) -> AlignedUniverse {
    if raw.is_empty() {
        return (vec![], vec![], vec![]);
    }
    let mut win_start: Option<String> = None;
    let mut win_end: Option<String> = None;
    for (_, _, bars) in &raw {
        let first_d = bars.iter().map(|b| b.date.as_str()).min();
        let last_d = bars.iter().map(|b| b.date.as_str()).max();
        let (Some(fd), Some(ld)) = (first_d, last_d) else {
            return (vec![], vec![], vec![]);
        };
        win_start = Some(match win_start {
            Some(cur) if cur.as_str() >= fd => cur,
            _ => fd.to_owned(),
        });
        win_end = Some(match win_end {
            Some(cur) if cur.as_str() <= ld => cur,
            _ => ld.to_owned(),
        });
    }
    let (Some(start_dt), Some(end_dt)) = (win_start, win_end) else {
        return (vec![], vec![], vec![]);
    };
    if start_dt > end_dt {
        return (vec![], vec![], vec![]);
    }

    let mut union_dates: std::collections::BTreeSet<String> = std::collections::BTreeSet::new();
    for (_, _, bars) in &raw {
        for b in bars {
            if b.date >= start_dt && b.date <= end_dt {
                union_dates.insert(b.date.clone());
            }
        }
    }
    let ordered_dates: Vec<String> = union_dates.into_iter().collect();
    let symbols: Vec<String> = raw.iter().map(|(s, _, _)| s.clone()).collect();
    let names: Vec<String> = raw.iter().map(|(_, n, _)| n.clone()).collect();
    let aligned: Vec<(String, Vec<DailyBar>)> = raw
        .into_iter()
        .map(|(sym, _, bars)| {
            let mut by_date: std::collections::BTreeMap<String, DailyBar> =
                std::collections::BTreeMap::new();
            for b in bars {
                by_date.insert(b.date.clone(), b);
            }
            // 在 start_dt 之前或当天寻找最近已知收盘价作为 LOCF 初始状态（绝不后向窥视未来）
            let mut last_known: Option<DailyBar> = by_date
                .range(..=start_dt.clone())
                .next_back()
                .map(|(_, b)| b.clone());
            let mut series: Vec<DailyBar> = Vec::with_capacity(ordered_dates.len());
            for dt in &ordered_dates {
                if let Some(real_bar) = by_date.get(dt) {
                    last_known = Some(real_bar.clone());
                    series.push(real_bar.clone());
                } else if let Some(prev) = &last_known {
                    series.push(DailyBar {
                        date: dt.clone(),
                        open: prev.close,
                        high: prev.close,
                        low: prev.close,
                        close: prev.close,
                        volume: 0.0,
                        suspended: true,
                        pe_ttm: prev.pe_ttm,
                        pb: prev.pb,
                        roe_pit: prev.roe_pit,
                        rev_yoy_pit: prev.rev_yoy_pit,
                    });
                }
            }
            (sym, series)
        })
        .collect();
    if aligned.iter().any(|(_, s)| s.len() != ordered_dates.len()) {
        return (vec![], vec![], vec![]);
    }
    (symbols, names, aligned)
}

pub struct PortfolioBacktestParams<'a> {
    pub symbols: &'a [String],
    pub symbol_names: &'a [String],
    pub aligned: &'a [(String, Vec<DailyBar>)],
    pub code: &'a str,
    pub lookback: usize,
    pub top_k: usize,
    pub rebalance_days: usize,
    pub slippage_bps: f64,
    pub initial_capital: f64,
    pub trial_count: usize,
    pub banned_symbols: &'a [bool],
    pub entry_ban_reason: Option<&'a str>,
    pub profile: &'a MarketProfile,
    pub gates: &'a [CustomGateSpec],
    pub data_source: &'a str,
    pub signal_engine: &'a str,
    pub precomputed_weights: Option<Vec<std::collections::BTreeMap<String, f64>>>,
    pub lookahead_clean: bool,
    pub sandbox_runtime_ms: u64,
    pub sandbox_error: &'a str,
    pub ast_audit: AstAuditResult,
    pub library_curves: &'a [Vec<f64>],
}

/// `rust_decimal` 多标的 ETF/股票横截面轮动撮合引擎（支持全板块涨跌停、ETF/LOF 免印花税、双边滑点、交易宪法禁买与 60/20/20 Walk-Forward）。
#[allow(dead_code)]
pub fn run_multi_asset_backtest(p: PortfolioBacktestParams<'_>) -> PortfolioBacktestOutcome {
    run_multi_asset_backtest_with_constitution(p, None)
}

/// 带个人交易铁律逐日硬拦截的多标的横截面轮动撮合引擎。
pub fn run_multi_asset_backtest_with_constitution(
    p: PortfolioBacktestParams<'_>,
    constitution: Option<&crate::studio_models::TradingConstitution>,
) -> PortfolioBacktestOutcome {
    run_multi_asset_backtest_with_policy(p, constitution, None)
}

/// 完整内环多标的横截面轮动撮合引擎：叠加个人交易铁律与活跃风控策略（单票上限、最多持仓、峰值熔断、单笔止损、高波降仓及 `g1..g6`）。
pub fn run_multi_asset_backtest_with_policy(
    p: PortfolioBacktestParams<'_>,
    constitution: Option<&crate::studio_models::TradingConstitution>,
    risk_policy: Option<&crate::risk_policy::ActiveRiskPolicy>,
) -> PortfolioBacktestOutcome {
    let n_days = p.aligned.first().map(|(_, b)| b.len()).unwrap_or(0);
    let n_syms = p.aligned.len();
    let param_count = count_strategy_params(p.code);
    let has_code = !p.code.trim().is_empty();
    let allow_native_preview = !has_code && p.signal_engine == "native_archetype_preview";
    let all_banned = n_syms > 0
        && p.banned_symbols.len() >= n_syms
        && p.banned_symbols[..n_syms].iter().all(|b| *b);
    let sandbox_failed = !p.ast_audit.passed
        || p.entry_ban_reason.is_some()
        || all_banned
        || (has_code && p.signal_engine != "python_sandbox")
        || (!has_code && !allow_native_preview && p.precomputed_weights.is_none());

    let weights = if sandbox_failed || n_days < 2 || n_syms == 0 {
        vec![std::collections::BTreeMap::new(); n_days]
    } else if let Some(mut pre) = p.precomputed_weights {
        if pre.len() < n_days {
            let pad = vec![std::collections::BTreeMap::new(); n_days - pre.len()];
            pre.splice(0..0, pad);
        } else if pre.len() > n_days {
            pre.truncate(n_days);
        }
        pre
    } else if allow_native_preview {
        generate_native_rotation_weights(p.aligned, p.lookback, p.top_k, p.rebalance_days)
    } else {
        vec![std::collections::BTreeMap::new(); n_days]
    };

    let eff_capital = if p.initial_capital.is_finite() && p.initial_capital >= 1_000.0 {
        p.initial_capital
    } else {
        1_000_000.0
    };
    let initial_cash = dec(eff_capital);
    let mut cash = initial_cash;
    let mut shares: Vec<i64> = vec![0; n_syms];
    let mut bought_today: Vec<i64> = vec![0; n_syms];
    let mut avg_cost: Vec<Decimal> = vec![Decimal::ZERO; n_syms];
    let mut sym_trades: Vec<usize> = vec![0; n_syms];
    let mut sym_weight_sum: Vec<f64> = vec![0.0; n_syms];
    let mut sym_pnl_yuan: Vec<f64> = vec![0.0; n_syms];
    let mut total_fees = Decimal::ZERO;
    let mut trades_count = 0usize;
    let mut winning_sells = 0usize;
    let mut total_sells = 0usize;

    let enforce_limit_susp = risk_policy
        .map(|rp| rp.enforce_limit_suspension)
        .unwrap_or(true);
    let enforce_t1 = risk_policy
        .map(|rp| rp.enforce_t_plus_one)
        .unwrap_or(p.profile.t_plus_one);
    let lot = p.profile.lot_size.max(1);
    let slip = p.slippage_bps.clamp(0.0, 100.0) / 10_000.0;
    let comm_rate = dec(p.profile.commission_bps / 10_000.0);
    let min_comm = dec(p.profile.min_commission_yuan);
    let sec_rules: Vec<_> = (0..n_syms)
        .map(|idx| {
            let sym = p.aligned[idx].0.as_str();
            let sname = p.symbol_names.get(idx).map(|s| s.as_str()).unwrap_or("");
            classify_ashare_security(sym, sname)
        })
        .collect();

    let transfer_rate = dec(p.profile.transfer_fee_bps / 10_000.0);

    let mut peak_nav = 1.0_f64;
    let mut max_dd = 0.0_f64;
    let mut prev_day_equity = initial_cash;
    let mut day_turnover_notional = Decimal::ZERO;
    let mut daily_navs = Vec::with_capacity(n_days);
    let mut daily_bench_bars = Vec::with_capacity(n_days);
    let mut curve = Vec::new();
    let stride = (n_days / 60).max(1);

    let base_closes: Vec<f64> = p
        .aligned
        .iter()
        .map(|(_, b)| b.first().map(|x| x.close.max(0.001)).unwrap_or(1.0))
        .collect();

    for i in 0..n_days {
        if i > 0 && n_syms > 0 {
            let cur_day = p.aligned[0].1[i]
                .date
                .get(..10)
                .unwrap_or(p.aligned[0].1[i].date.as_str());
            let prev_day = p.aligned[0].1[i - 1]
                .date
                .get(..10)
                .unwrap_or(p.aligned[0].1[i - 1].date.as_str());
            if cur_day != prev_day {
                bought_today.fill(0);
                let mut peq = cash;
                for (s_idx, (_, bars)) in p.aligned.iter().enumerate() {
                    peq += dec(bars[i - 1].close) * Decimal::from(shares[s_idx]);
                }
                prev_day_equity = peq.max(Decimal::ONE);
                day_turnover_notional = Decimal::ZERO;
            }
        }

        let mut total_equity_exec = cash;
        for (s_idx, (_, bars)) in p.aligned.iter().enumerate() {
            let exec_base = if bars[i].open > 0.0 {
                bars[i].open
            } else {
                bars[i].close
            };
            total_equity_exec += dec(exec_base) * Decimal::from(shares[s_idx]);
        }

        // 先卖后买释放现金；Bar i 严格执行 Bar i-1 收盘后产出的目标权重并按 Bar i 开盘价撮合，彻底消除同 Bar 前视偏差并执行 A 股 T+1 锁仓
        if i > 0 && !sandbox_failed {
            let day_w = &weights[i - 1];
            let mut desired: Vec<f64> = Vec::with_capacity(n_syms);
            let mut buy_blocked: Vec<bool> = vec![false; n_syms];
            let cur_nav_open = (total_equity_exec / initial_cash).to_f64().unwrap_or(1.0);
            let live_dd_pct = ((cur_nav_open / peak_nav.max(1e-6)) - 1.0) * 100.0;
            let day_ret_pct = ((total_equity_exec / prev_day_equity.max(Decimal::ONE))
                .to_f64()
                .unwrap_or(1.0)
                - 1.0)
                * 100.0;

            for (s_idx, (sym, bars)) in p.aligned.iter().enumerate() {
                let is_banned = p.banned_symbols.get(s_idx).copied().unwrap_or(false);
                let raw_w = if is_banned {
                    0.0
                } else {
                    day_w.get(sym).copied().unwrap_or(0.0).clamp(0.0, 1.0)
                };
                if let Some(rp) = risk_policy {
                    let exec_base = if bars[i].open > 0.0 {
                        bars[i].open
                    } else {
                        bars[i].close
                    };
                    let cur_w = if total_equity_exec > Decimal::ZERO {
                        ((dec(exec_base) * Decimal::from(shares[s_idx])) / total_equity_exec)
                            .to_f64()
                            .unwrap_or(0.0)
                            .clamp(0.0, 1.0)
                    } else {
                        0.0
                    };
                    let hv20 = crate::ashare_rules::compute_recent_hv20(bars, i);
                    let in_earnings = crate::ashare_rules::is_earnings_announcement_window(bars, i);
                    let (mut adj_w, mut blk, _) = rp.adjust_weight_ratio(
                        raw_w,
                        cur_w,
                        hv20,
                        live_dd_pct,
                        day_ret_pct,
                        in_earnings,
                        true,
                    );
                    if shares[s_idx] > 0 && avg_cost[s_idx] > Decimal::ZERO {
                        let open_pnl_pct =
                            ((dec(exec_base) / avg_cost[s_idx]).to_f64().unwrap_or(1.0) - 1.0)
                                * 100.0;
                        if open_pnl_pct <= rp.single_trade_stop_pct {
                            adj_w = 0.0;
                            blk = true;
                        }
                    }
                    desired.push(adj_w);
                    buy_blocked[s_idx] = blk;
                } else {
                    desired.push(raw_w);
                }
            }

            if let Some(rp) = risk_policy {
                // 限制最多持仓只数（按目标权重从高到低截断）
                let mut ranked: Vec<(usize, f64)> = desired
                    .iter()
                    .enumerate()
                    .filter(|(_, w)| **w > 0.0005)
                    .map(|(idx, w)| (idx, *w))
                    .collect();
                if ranked.len() > rp.max_holdings {
                    ranked.sort_by(|a, b| {
                        b.1.partial_cmp(&a.1)
                            .unwrap_or(std::cmp::Ordering::Equal)
                            .then_with(|| a.0.cmp(&b.0))
                    });
                    for (idx, _) in ranked.iter().skip(rp.max_holdings) {
                        desired[*idx] = 0.0;
                    }
                }
                let max_exp_ratio = (rp.max_exposure_pct / 100.0).clamp(0.10, 1.0);
                let sum_w: f64 = desired.iter().sum();
                if sum_w > max_exp_ratio && sum_w > 0.0 {
                    let scale = max_exp_ratio / sum_w;
                    for w in &mut desired {
                        *w *= scale;
                    }
                }
            } else {
                let sum_w: f64 = desired.iter().sum();
                if sum_w > 1.0 {
                    for w in &mut desired {
                        *w /= sum_w;
                    }
                }
            }
            for (s_idx, w) in desired.iter().enumerate() {
                sym_weight_sum[s_idx] += *w;
            }

            // 1. 卖出减仓腿
            for s_idx in 0..n_syms {
                let (_sym, bars) = &p.aligned[s_idx];
                let bar = &bars[i];
                if (enforce_limit_susp && bar.suspended) || shares[s_idx] <= 0 {
                    continue;
                }
                let sellable = if enforce_t1 {
                    (shares[s_idx] - bought_today[s_idx]).max(0)
                } else {
                    shares[s_idx]
                };
                if sellable <= 0 {
                    continue;
                }
                let exec_base = if bar.open > 0.0 { bar.open } else { bar.close };
                let prev_c = bars[i - 1].close;
                let day_chg = if prev_c > 0.0 {
                    exec_base / prev_c - 1.0
                } else {
                    0.0
                };
                let rule = &sec_rules[s_idx];
                let lim = crate::ashare_rules::resolve_effective_limit_pct(rule, p.profile);
                if enforce_limit_susp && day_chg <= -lim + 0.002 {
                    continue;
                }
                let px_dec = dec(exec_base);
                let cur_val = px_dec * Decimal::from(shares[s_idx]);
                let target_val = total_equity_exec * dec(desired[s_idx]);
                let diff = target_val - cur_val;
                if diff < -total_equity_exec * dec(0.05) {
                    let exec_px = dec(exec_base * (1.0 - slip));
                    let raw_sell = ((-diff) / exec_px).to_i64().unwrap_or(0);
                    let sell_shares = if desired[s_idx] <= 0.01 {
                        sellable
                    } else {
                        ((raw_sell / lot) * lot).min(sellable)
                    };
                    if sell_shares > 0 {
                        let gross = exec_px * Decimal::from(sell_shares);
                        let stamp_rate = if rule.exempt_stamp_duty {
                            Decimal::ZERO
                        } else {
                            dec(p.profile.sell_stamp_duty_bps / 10_000.0)
                        };
                        let comm = (gross * comm_rate).max(min_comm);
                        let fee = comm + gross * (stamp_rate + transfer_rate);
                        cash += (gross - fee).max(Decimal::ZERO);
                        day_turnover_notional += gross;
                        total_fees += fee;
                        let realized =
                            (exec_px - avg_cost[s_idx]) * Decimal::from(sell_shares) - fee;
                        sym_pnl_yuan[s_idx] += realized.to_f64().unwrap_or(0.0);
                        total_sells += 1;
                        if realized > Decimal::ZERO {
                            winning_sells += 1;
                        }
                        shares[s_idx] -= sell_shares;
                        if shares[s_idx] == 0 {
                            avg_cost[s_idx] = Decimal::ZERO;
                        }
                        trades_count += 1;
                        sym_trades[s_idx] += 1;
                    }
                }
            }

            // 2. 买入增仓腿
            for s_idx in 0..n_syms {
                let is_banned = p.banned_symbols.get(s_idx).copied().unwrap_or(false);
                if is_banned || buy_blocked[s_idx] || p.entry_ban_reason.is_some() {
                    continue;
                }
                let (sym, bars) = &p.aligned[s_idx];
                let sname = p.symbol_names.get(s_idx).map(|s| s.as_str()).unwrap_or("");
                let bar = &bars[i];
                if (enforce_limit_susp && bar.suspended) || desired[s_idx] <= 0.01 {
                    continue;
                }
                let exec_base = if bar.open > 0.0 { bar.open } else { bar.close };
                let prev_c = bars[i - 1].close;
                let day_chg = if prev_c > 0.0 {
                    exec_base / prev_c - 1.0
                } else {
                    0.0
                };
                let rule = &sec_rules[s_idx];
                let lim = crate::ashare_rules::resolve_effective_limit_pct(rule, p.profile);
                let const_buy_block = constitution.and_then(|c| {
                    crate::ashare_rules::is_buy_blocked_by_constitution_on_bar(
                        sym, sname, bars, i, exec_base, day_chg, lim, c,
                    )
                });
                if (enforce_limit_susp && day_chg >= lim - 0.002) || const_buy_block.is_some() {
                    continue;
                }
                let px_dec = dec(exec_base);
                let cur_val = px_dec * Decimal::from(shares[s_idx]);
                let target_val = total_equity_exec * dec(desired[s_idx]);
                let mut diff = target_val - cur_val;
                if let Some(rp) = risk_policy
                    && rp.enforce_turnover_budget
                {
                    let max_turn = total_equity_exec * dec(rp.max_daily_turnover_pct / 100.0);
                    let rem_turn = (max_turn - day_turnover_notional).max(Decimal::ZERO);
                    diff = diff.min(rem_turn);
                }
                if diff > total_equity_exec * dec(0.05) {
                    let exec_px = dec(exec_base * (1.0 + slip));
                    let budget = diff.min((cash - min_comm).max(Decimal::ZERO));
                    if budget > Decimal::ZERO && exec_px > Decimal::ZERO {
                        let buy_shares = ((budget / exec_px).to_i64().unwrap_or(0) / lot) * lot;
                        if buy_shares > 0 {
                            let gross = exec_px * Decimal::from(buy_shares);
                            let comm = (gross * comm_rate).max(min_comm);
                            let fee = comm + gross * transfer_rate;
                            if cash >= gross + fee {
                                let old_val = avg_cost[s_idx] * Decimal::from(shares[s_idx]);
                                shares[s_idx] += buy_shares;
                                if enforce_t1 {
                                    bought_today[s_idx] += buy_shares;
                                }
                                avg_cost[s_idx] =
                                    (old_val + gross + fee) / Decimal::from(shares[s_idx]);
                                cash = (cash - gross - fee).max(Decimal::ZERO);
                                day_turnover_notional += gross;
                                total_fees += fee;
                                trades_count += 1;
                                sym_trades[s_idx] += 1;
                            }
                        }
                    }
                }
            }
        }

        let mut end_eq = cash;
        let mut bench_sum = 0.0;
        for (s_idx, (_, bars)) in p.aligned.iter().enumerate() {
            end_eq += dec(bars[i].close) * Decimal::from(shares[s_idx]);
            bench_sum += bars[i].close / base_closes[s_idx];
        }
        let nav = (end_eq / initial_cash).to_f64().unwrap_or(1.0);
        let bench_nav = if n_syms > 0 {
            bench_sum / n_syms as f64
        } else {
            1.0
        };
        daily_navs.push(nav);
        if n_syms > 0 {
            let dt = p.aligned[0].1[i].date.clone();
            daily_bench_bars.push(DailyBar {
                date: dt,
                open: bench_nav,
                high: bench_nav,
                low: bench_nav,
                close: bench_nav,
                volume: 1_000_000.0,
                suspended: false,
                pe_ttm: None,
                pb: None,
                roe_pit: None,
                rev_yoy_pit: None,
            });
        }
        if nav > peak_nav {
            peak_nav = nav;
        }
        let dd = (nav / peak_nav - 1.0) * 100.0;
        if dd < max_dd {
            max_dd = dd;
        }
        if i % stride == 0 || i + 1 == n_days {
            curve.push(BacktestPoint {
                date: p.aligned[0].1[i].date.clone(),
                strategy_nav: (nav * 1000.0).round() / 1000.0,
                benchmark_nav: (bench_nav * 1000.0).round() / 1000.0,
                limit_skip: false,
            });
        }
    }

    // 把期末未平仓浮盈也计入单标的贡献
    for (s_idx, (_, bars)) in p.aligned.iter().enumerate() {
        if shares[s_idx] > 0
            && let Some(last) = bars.last()
        {
            let unreal = (dec(last.close) - avg_cost[s_idx]) * Decimal::from(shares[s_idx]);
            sym_pnl_yuan[s_idx] += unreal.to_f64().unwrap_or(0.0);
        }
    }

    let final_nav = daily_navs.last().copied().unwrap_or(1.0);
    let final_bench = curve.last().map(|pt| pt.benchmark_nav).unwrap_or(1.0);
    let years = (n_days as f64 / ASHARE_TRADING_DAYS_PER_YEAR).max(0.25);
    let total_return_pct = ((final_nav - 1.0) * 1000.0).round() / 10.0;
    let cagr_pct = ((final_nav.max(0.01).powf(1.0 / years) - 1.0) * 1000.0).round() / 10.0;
    let benchmark_cagr_pct =
        ((final_bench.max(0.01).powf(1.0 / years) - 1.0) * 1000.0).round() / 10.0;

    let distinct_days = if n_syms > 0 {
        p.aligned[0]
            .1
            .iter()
            .map(|b| b.date.get(..10).unwrap_or(b.date.as_str()))
            .collect::<std::collections::BTreeSet<_>>()
            .len()
    } else {
        0
    };
    let date_range = if n_syms > 0 && !p.aligned[0].1.is_empty() {
        format!(
            "{} ~ {}",
            p.aligned[0]
                .1
                .first()
                .map(|b| b.date.as_str())
                .unwrap_or(""),
            p.aligned[0].1.last().map(|b| b.date.as_str()).unwrap_or("")
        )
    } else {
        String::new()
    };
    let (
        train_sharpe,
        val_sharpe,
        train_val_sharpe,
        oos_sharpe,
        wf_oos_min_sharpe,
        oos_rets,
        holdout_days,
        split_mode,
    ) = compute_timeline_splits_and_walk_forward(
        &daily_navs,
        &daily_bench_bars,
        distinct_days,
        ASHARE_TRADING_DAYS_PER_YEAR,
        sandbox_failed,
    );
    let eff_trials = p.trial_count.max(1);
    let dsr_prob = if sandbox_failed {
        0.0
    } else {
        calc_dsr_prob(&oos_rets, oos_sharpe, eff_trials, param_count)
    };
    let win_rate_pct = if total_sells > 0 {
        ((winning_sells as f64 / total_sells as f64) * 1000.0).round() / 10.0
    } else {
        0.0
    };

    let corr_estimate = if sandbox_failed || daily_bench_bars.is_empty() {
        1.0
    } else {
        calc_library_correlation(&daily_navs, &daily_bench_bars, p.library_curves, false).0
    };
    let regime_stress = compute_regime_stress_breakdown(&daily_bench_bars, &daily_navs);

    let sandbox_safe = !sandbox_failed
        && p.ast_audit.passed
        && p.entry_ban_reason.is_none()
        && !all_banned
        && (allow_native_preview || (p.signal_engine == "python_sandbox" && p.lookahead_clean));
    let mut gate_results = Vec::new();
    let mut enabled_pass = 0usize;
    let mut enabled_total = 0usize;
    for g in p.gates {
        if !g.enabled && !g.locked {
            gate_results.push(GateEvaluation {
                id: g.id.clone(),
                name: g.name.clone(),
                passed: true,
                locked: false,
                skipped: true,
                actual_label: "大门敞开 · 跳过".into(),
                rule_label: "已豁免".into(),
            });
            continue;
        }
        enabled_total += 1;
        let (passed, actual_label, rule_label) = match g.metric.as_str() {
            "ast" => (
                sandbox_safe,
                if !p.ast_audit.passed {
                    "AST拦截".into()
                } else if p.entry_ban_reason.is_some() || all_banned {
                    "交易宪法禁买".into()
                } else if p.signal_engine == "python_missing" {
                    "未检测到Python".into()
                } else if p.signal_engine == "python_sandbox_error" {
                    "沙箱报错".into()
                } else if p.signal_engine == "python_sandbox" && !p.lookahead_clean {
                    "未来函数".into()
                } else if !sandbox_safe {
                    "沙箱未就绪".into()
                } else {
                    "因果安全".into()
                },
                "零违禁/无前视".into(),
            ),
            "oos_sharpe" => (
                oos_sharpe >= g.threshold,
                format!("{oos_sharpe:.2}"),
                format!(">= {:.2}", g.threshold),
            ),
            "max_dd" => (
                max_dd.abs() <= g.threshold,
                format!("{:.1}%", max_dd),
                format!("<= {:.1}%", g.threshold),
            ),
            "slippage_cagr" | "cagr" => (
                cagr_pct >= g.threshold,
                format!("{cagr_pct:+.1}%"),
                format!(">= {:.1}%", g.threshold),
            ),
            "corr" => (
                corr_estimate <= g.threshold,
                format!("{corr_estimate:.2}"),
                format!("<= {:.2}", g.threshold),
            ),
            "dsr_prob" => (
                dsr_prob >= g.threshold,
                format!("{dsr_prob:.2}"),
                format!(">= {:.2}", g.threshold),
            ),
            _ => (
                win_rate_pct >= g.threshold,
                format!("{win_rate_pct:.1}%"),
                format!(">= {:.1}%", g.threshold),
            ),
        };
        if passed {
            enabled_pass += 1;
        }
        gate_results.push(GateEvaluation {
            id: g.id.clone(),
            name: g.name.clone(),
            passed,
            locked: g.locked,
            skipped: false,
            actual_label,
            rule_label,
        });
    }

    let (sss_eligible, mut strict_cap_reason) = evaluate_sss_eligibility(p.gates);
    if let Some(ban_msg) = p.entry_ban_reason {
        strict_cap_reason = ban_msg.to_owned();
    } else if all_banned {
        strict_cap_reason = "组合全部候选标的均命中交易宪法禁买规则".into();
    }
    let all_gates_passed = sandbox_safe && enabled_pass == enabled_total && enabled_total > 0;
    let rounded_max_dd = (max_dd * 10.0).round() / 10.0;
    let mut tier_report = evaluate_strategy_tier(TierEvalInput {
        sandbox_safe,
        strict_eligible: sss_eligible,
        strict_cap_reason: &strict_cap_reason,
        data_source: p.data_source,
        enabled_pass,
        enabled_total,
        all_gates_passed,
        bar_count: n_days,
        trades_count,
        param_count,
        cagr_pct,
        oos_sharpe,
        max_drawdown_pct: rounded_max_dd,
        dsr_prob,
        corr_estimate,
        wf_oos_min_sharpe,
        regime_stress: &regime_stress,
    });
    tier_report.server_trial_count = eff_trials;
    tier_report.holdout_days = holdout_days;
    let tier_cap_reason = if !tier_report.cap_reason.is_empty() {
        tier_report.cap_reason.clone()
    } else {
        strict_cap_reason
    };
    let suggested_tier = tier_report.tier.clone();
    let can_mint = tier_report.can_mint;
    let evidence_level = tier_report.evidence_level.clone();
    let effective_sandbox_error = if !p.sandbox_error.is_empty() {
        p.sandbox_error.to_owned()
    } else if let Some(ban_msg) = p.entry_ban_reason {
        ban_msg.to_owned()
    } else if all_banned {
        "组合全部候选标的均命中交易宪法禁买规则".into()
    } else {
        String::new()
    };

    let per_symbol_contrib: Vec<SymbolContribution> = (0..n_syms)
        .map(|s_idx| SymbolContribution {
            symbol: p.symbols.get(s_idx).cloned().unwrap_or_default(),
            name: p
                .symbol_names
                .get(s_idx)
                .cloned()
                .unwrap_or_else(|| p.symbols.get(s_idx).cloned().unwrap_or_default()),
            avg_weight_pct: if n_days > 1 {
                ((sym_weight_sum[s_idx] / (n_days - 1) as f64) * 1000.0).round() / 10.0
            } else {
                0.0
            },
            trades: sym_trades[s_idx],
            contrib_pct: ((sym_pnl_yuan[s_idx]
                / initial_cash.to_f64().unwrap_or(500_000.0).max(1.0))
                * 1000.0)
                .round()
                / 10.0,
        })
        .collect();

    let mut annual_returns = Vec::new();
    if n_days >= 2 {
        let bars0 = &p.aligned[0].1;
        let mut yr_start_nav = 1.0;
        let mut cur_yr = bars0[0].date.get(2..4).unwrap_or("25").to_string();
        for (idx, b) in bars0.iter().enumerate() {
            let yr = b.date.get(2..4).unwrap_or("25");
            if yr != cur_yr {
                let prev_nav = daily_navs[idx.saturating_sub(1)];
                let yr_ret = ((prev_nav / yr_start_nav - 1.0) * 1000.0).round() / 10.0;
                annual_returns.push((cur_yr.clone(), yr_ret));
                cur_yr = yr.to_string();
                yr_start_nav = prev_nav;
            }
        }
        let last_yr_ret = ((final_nav / yr_start_nav - 1.0) * 1000.0).round() / 10.0;
        annual_returns.push((cur_yr, last_yr_ret));
    }

    PortfolioBacktestOutcome {
        symbols: p.symbols.to_vec(),
        symbol_names: p.symbol_names.to_vec(),
        market_profile: p.profile.name.clone(),
        data_source: p.data_source.into(),
        signal_engine: p.signal_engine.into(),
        lookahead_clean: p.lookahead_clean,
        sandbox_runtime_ms: p.sandbox_runtime_ms,
        sandbox_error: effective_sandbox_error,
        slippage_bps: p.slippage_bps,
        initial_capital_yuan: eff_capital,
        param_count,
        ast_audit: p.ast_audit,
        total_return_pct,
        cagr_pct,
        benchmark_cagr_pct,
        max_drawdown_pct: rounded_max_dd,
        train_sharpe,
        val_sharpe,
        train_val_sharpe,
        oos_sharpe,
        wf_oos_min_sharpe,
        dsr_prob,
        win_rate_pct,
        corr_estimate,
        date_range,
        bar_count: n_days,
        holdout_days,
        split_mode,
        server_trial_count: eff_trials,
        can_mint,
        evidence_level,
        regime_stress,
        trades_count,
        total_fees_yuan: (total_fees.to_f64().unwrap_or(0.0) * 100.0).round() / 100.0,
        gate_results,
        all_gates_passed,
        sss_eligible,
        tier_cap_reason,
        suggested_tier,
        tier_report,
        per_symbol_contrib,
        curve,
        annual_returns,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::studio_models::{default_custom_gates, default_market_profiles};

    fn test_params<'a>(
        symbol: &'a str,
        code: &'a str,
        slippage_bps: f64,
        profile: &'a MarketProfile,
        gates: &'a [CustomGateSpec],
    ) -> BacktestParams<'a> {
        let closes: Vec<f64> = synthetic_bars_for_symbol(symbol)
            .into_iter()
            .map(|b| b.close)
            .collect();
        let sigs = generate_native_signals("cross_asset_momentum", &closes, 20, 0.08);
        BacktestParams {
            symbol,
            symbol_name: "",
            strategy_kind: "cross_asset_momentum",
            code,
            lookback: 20,
            stop_loss: 0.08,
            slippage_bps,
            initial_capital: 500_000.0,
            entry_ban_reason: None,
            profile,
            gates,
            bars_input: None,
            data_source: "synthetic_demo",
            signal_engine: "python_sandbox",
            precomputed_signals: Some(sigs),
            lookahead_clean: true,
            sandbox_runtime_ms: 1,
            sandbox_error: "",
            trial_count: 1,
            library_curves: &[],
            identical_code_in_library: false,
        }
    }

    #[test]
    fn backtest_enforces_limit_up_skips_and_decimal_fees() {
        let profile = default_market_profiles().pop().unwrap();
        let gates = default_custom_gates();
        let clean_code = "def generate_signals(bars, params):\n    return [0.5 for _ in bars]\n";
        let out = run_backtest(test_params(
            "XSHG:600519",
            clean_code,
            5.0,
            &profile,
            &gates,
        ));
        assert!(out.ast_audit.passed);
        assert!(
            out.suspension_skips >= 1,
            "expected suspension day to be skipped"
        );
        assert!(out.trades_count > 0);
        assert!(out.total_fees_yuan > 0.0);
        assert!(!out.curve.is_empty());
        assert!(out.dsr_prob >= 0.0 && out.dsr_prob <= 1.0);
        assert!(!out.can_mint, "synthetic_demo must block minting");
        assert_eq!(out.evidence_level, "L0_SYNTHETIC_DEMO");
    }

    #[test]
    fn backtest_slippage_stress_reduces_return() {
        let profile = default_market_profiles().pop().unwrap();
        let gates = default_custom_gates();
        let clean_code = "def generate_signals(bars, params):\n    return [0.5 for _ in bars]\n";
        let low_slip = run_backtest(test_params(
            "XSHG:510300",
            clean_code,
            5.0,
            &profile,
            &gates,
        ));
        let high_slip = run_backtest(test_params(
            "XSHG:510300",
            clean_code,
            30.0,
            &profile,
            &gates,
        ));
        assert!(
            high_slip.total_return_pct <= low_slip.total_return_pct,
            "higher slippage should not improve returns: low={} high={}",
            low_slip.total_return_pct,
            high_slip.total_return_pct
        );
    }

    #[test]
    fn backtest_blocks_forging_when_ast_or_lookahead_fails() {
        let profile = default_market_profiles().pop().unwrap();
        let gates = default_custom_gates();
        let evil_code = "import os\ndef generate_signals(bars, params):\n    return []\n";
        let out = run_backtest(test_params("XSHG:510300", evil_code, 5.0, &profile, &gates));
        assert!(!out.ast_audit.passed);
        assert!(!out.all_gates_passed);
        assert!(!out.can_mint);
        assert_eq!(out.suggested_tier, "B");

        let clean_code = "def generate_signals(bars, params):\n    return [0.5 for _ in bars]\n";
        let mut leaky = test_params("XSHG:510300", clean_code, 5.0, &profile, &gates);
        leaky.lookahead_clean = false;
        let out2 = run_backtest(leaky);
        assert!(!out2.all_gates_passed);
        assert!(!out2.can_mint);
        assert!(!out2.gate_results[0].passed);
    }

    #[test]
    fn dsr_penalizes_excessive_trials_and_parameters() {
        let rets: Vec<f64> = (0..250)
            .map(|i| if i % 2 == 0 { -0.009 } else { 0.0101 })
            .collect();
        let sr = calc_sharpe(&rets);
        let dsr_clean = calc_dsr_prob(&rets, sr, 1, 2);
        let dsr_overfit = calc_dsr_prob(&rets, sr, 25, 10);
        assert!(
            dsr_clean > dsr_overfit,
            "DSR should decrease with more trials/params: sr={sr} clean={dsr_clean} overfit={dsr_overfit}"
        );
    }

    #[test]
    fn sss_fairness_blocks_opened_removed_or_weakened_baseline_gates_but_allows_stricter_diy() {
        let base = default_custom_gates();
        assert!(evaluate_sss_eligibility(&base).0);

        let mut stricter = base.clone();
        stricter.push(CustomGateSpec {
            id: "diy_win".into(),
            name: "胜率红线".into(),
            metric: "win_rate".into(),
            op: ">=".into(),
            threshold: 55.0,
            enabled: true,
            locked: false,
        });
        assert!(evaluate_sss_eligibility(&stricter).0);

        let mut opened = base.clone();
        opened[1].enabled = false;
        let (ok_open, reason_open) = evaluate_sss_eligibility(&opened);
        assert!(!ok_open);
        assert!(reason_open.contains("大门敞开"));

        let mut removed = base.clone();
        removed.retain(|g| g.metric != "max_dd");
        let (ok_rem, reason_rem) = evaluate_sss_eligibility(&removed);
        assert!(!ok_rem);
        assert!(reason_rem.contains("拆除"));

        let mut weakened = base.clone();
        weakened[1].threshold = 0.50;
        let (ok_weak, _) = evaluate_sss_eligibility(&weakened);
        assert!(!ok_weak);

        let profile = default_market_profiles().pop().unwrap();
        let clean_code = "def generate_signals(bars, params):\n    return [0.5 for _ in bars]\n";
        let mut p = test_params("XSHG:510300", clean_code, 5.0, &profile, &opened);
        p.data_source = "sparkdata_authenticated";
        let out = run_backtest(p);
        assert!(!out.sss_eligible);
        assert!(matches!(out.suggested_tier.as_str(), "B" | "A"));
        assert!(
            out.gate_results
                .iter()
                .any(|g| g.id == "g_sharpe" && g.skipped)
        );
    }

    #[test]
    fn window_slicing_regime_stress_and_intraday_t_plus_one_enforce_causality() {
        let daily = synthetic_bars_for_symbol("XSHG:510300");
        let (bear_bars, bear_label) = slice_bars_by_window(daily.clone(), "bear_stress", "", "");
        assert_eq!(bear_bars.len(), 140);
        assert!(bear_label.contains("熊市"));

        let (vol_bars, vol_label) = slice_bars_by_window(daily.clone(), "volatile_stress", "", "");
        assert_eq!(vol_bars.len(), 140);
        assert!(vol_label.contains("高波"));

        let (intra_bars, intra_label) = build_intraday_bars_from_daily(&daily, "intraday_60m");
        assert_eq!(intra_bars.len(), 90 * 4);
        assert!(intra_label.contains("60 分钟"));

        let profile = default_market_profiles().pop().unwrap();
        let gates = default_custom_gates();
        let day_flip = "def generate_signals(bars, params):\n    return [0.9 if i % 2 == 1 else 0.0 for i in range(len(bars))]\n";
        let sigs: Vec<f64> = (0..intra_bars.len())
            .map(|i| if i % 2 == 1 { 0.9 } else { 0.0 })
            .collect();
        let out = run_backtest(BacktestParams {
            symbol: "XSHG:510300",
            symbol_name: "沪深300ETF",
            strategy_kind: "dividend_defense",
            code: day_flip,
            lookback: 10,
            stop_loss: 0.08,
            slippage_bps: 5.0,
            initial_capital: 100_000.0,
            entry_ban_reason: None,
            profile: &profile,
            gates: &gates,
            bars_input: Some(intra_bars),
            data_source: "sparkdata_daily_derived_intraday",
            signal_engine: "python_sandbox",
            precomputed_signals: Some(sigs),
            lookahead_clean: true,
            sandbox_runtime_ms: 1,
            sandbox_error: "",
            trial_count: 1,
            library_curves: &[],
            identical_code_in_library: false,
        });
        assert_eq!(out.regime_stress.len(), 3);
        assert!(!out.corr_method.is_empty());
        assert!(out.timeframe_label.contains("衍生仿真"));
        assert!(matches!(out.suggested_tier.as_str(), "B" | "A"));
    }

    #[test]
    fn intraday_t_plus_one_actually_blocks_same_day_sell_with_explicit_signals() {
        let daily = synthetic_bars_for_symbol("XSHG:510300");
        let (_, intra_label) = build_intraday_bars_from_daily(&daily, "intraday_60m");
        assert!(intra_label.contains("日线衍生仿真"));
        let mk = |date: &str, px: f64| DailyBar {
            date: date.into(),
            open: px,
            high: px * 1.005,
            low: px * 0.995,
            close: px,
            volume: 100_000.0,
            suspended: false,
            pe_ttm: None,
            pb: None,
            roe_pit: None,
            rev_yoy_pit: None,
        };
        let mut short_bars = vec![
            mk("2026-01-05 10:30", 10.00),
            mk("2026-01-05 11:30", 10.00),
            mk("2026-01-05 14:00", 10.60),
            mk("2026-01-05 15:00", 10.60),
        ];
        for day in 6..=14 {
            for slot in ["10:30", "11:30", "14:00", "15:00"] {
                short_bars.push(mk(&format!("2026-01-{day:02} {slot}"), 9.90));
            }
        }
        let mut short_sigs = vec![0.0; short_bars.len()];
        short_sigs[0] = 0.95;

        let mut prof_t1 = default_market_profiles().pop().unwrap();
        prof_t1.t_plus_one = true;
        let mut prof_t0 = prof_t1.clone();
        prof_t0.t_plus_one = false;
        let gates = default_custom_gates();

        let out_t1 = run_backtest(BacktestParams {
            symbol: "XSHG:510300",
            symbol_name: "沪深300ETF",
            strategy_kind: "dividend_defense",
            code: "def generate_signals(bars, params):\n    return [0.0]*len(bars)\n",
            lookback: 5,
            stop_loss: 0.08,
            slippage_bps: 5.0,
            initial_capital: 100_000.0,
            entry_ban_reason: None,
            profile: &prof_t1,
            gates: &gates,
            bars_input: Some(short_bars.clone()),
            data_source: "sparkdata_daily_derived_intraday",
            signal_engine: "python_sandbox",
            precomputed_signals: Some(short_sigs.clone()),
            lookahead_clean: true,
            sandbox_runtime_ms: 1,
            sandbox_error: "",
            trial_count: 1,
            library_curves: &[],
            identical_code_in_library: false,
        });
        let out_t0 = run_backtest(BacktestParams {
            symbol: "XSHG:510300",
            symbol_name: "沪深300ETF",
            strategy_kind: "dividend_defense",
            code: "def generate_signals(bars, params):\n    return [0.0]*len(bars)\n",
            lookback: 5,
            stop_loss: 0.08,
            slippage_bps: 5.0,
            initial_capital: 100_000.0,
            entry_ban_reason: None,
            profile: &prof_t0,
            gates: &gates,
            bars_input: Some(short_bars),
            data_source: "sparkdata_daily_derived_intraday",
            signal_engine: "python_sandbox",
            precomputed_signals: Some(short_sigs),
            lookahead_clean: true,
            sandbox_runtime_ms: 1,
            sandbox_error: "",
            trial_count: 1,
            library_curves: &[],
            identical_code_in_library: false,
        });
        assert_eq!(out_t1.trades_count, 2);
        assert_eq!(out_t0.trades_count, 2);
        assert!(
            out_t0.total_return_pct > 4.0 && out_t1.total_return_pct < -0.5,
            "T+0 should take ~+5.5% same-day profit ({}) while T+1 is locked until day 2 ({})",
            out_t0.total_return_pct,
            out_t1.total_return_pct
        );
    }

    #[test]
    fn backtest_enforces_next_bar_execution_zero_same_bar_lookahead_and_honest_zero_win_rate() {
        let mk = |day: usize, open: f64, close: f64| DailyBar {
            date: format!("2025-02-{:02}", (day % 28) + 1),
            open,
            high: open.max(close) * 1.005,
            low: open.min(close) * 0.995,
            close,
            volume: 200_000.0,
            suspended: false,
            pe_ttm: None,
            pb: None,
            roe_pit: None,
            rev_yoy_pit: None,
        };
        let mut bars = Vec::new();
        for i in 0..45 {
            if i < 10 {
                bars.push(mk(i, 10.0, 10.0));
            } else if i == 10 {
                bars.push(mk(i, 10.0, 10.8));
            } else {
                bars.push(mk(i, 10.8, 10.8));
            }
        }
        let mut sigs = vec![0.0; 45];
        for s in &mut sigs[10..] {
            *s = 0.9;
        }
        let profile = default_market_profiles().pop().unwrap();
        let gates = default_custom_gates();
        let out = run_backtest(BacktestParams {
            symbol: "XSHG:510300",
            symbol_name: "沪深300ETF",
            strategy_kind: "dividend_defense",
            code: "def generate_signals(bars, params):\n    return [0.0]*len(bars)\n",
            lookback: 5,
            stop_loss: 0.08,
            slippage_bps: 5.0,
            initial_capital: 100_000.0,
            entry_ban_reason: None,
            profile: &profile,
            gates: &gates,
            bars_input: Some(bars),
            data_source: "synthetic_demo",
            signal_engine: "python_sandbox",
            precomputed_signals: Some(sigs),
            lookahead_clean: true,
            sandbox_runtime_ms: 1,
            sandbox_error: "",
            trial_count: 1,
            library_curves: &[],
            identical_code_in_library: false,
        });
        assert_eq!(out.trades_count, 1, "should execute buy on bar 11 at 10.8");
        assert!(
            out.total_return_pct <= 0.1,
            "next-bar execution must not capture bar 10 same-bar +8% jump, got {}%",
            out.total_return_pct
        );
        assert_eq!(
            out.win_rate_pct, 0.0,
            "zero-sell strategy must report honest 0.0% win rate instead of hardcoded 56%"
        );
    }

    #[test]
    fn six_tier_rarity_enforces_b_a_s_ss_sss_boundaries_caps_and_real_ashare_calibration() {
        // 1. B 级（普通·原坯）：AST 安全无未来函数，但未达 A 级底线
        let rep_b = evaluate_strategy_tier(TierEvalInput {
            sandbox_safe: true,
            strict_eligible: true,
            strict_cap_reason: "",
            data_source: "sparkdata_authenticated",
            enabled_pass: 3,
            enabled_total: 6,
            all_gates_passed: false,
            bar_count: 300,
            trades_count: 8,
            param_count: 3,
            cagr_pct: 3.8,
            oos_sharpe: 0.55,
            max_drawdown_pct: -18.2,
            dsr_prob: 0.35,
            corr_estimate: 0.42,
            wf_oos_min_sharpe: 0.20,
            regime_stress: &[],
        });
        assert_eq!(rep_b.tier, "B");
        assert!(rep_b.can_mint);
        assert_eq!(rep_b.evidence_level, "L2_LONG_DAILY");
        assert_eq!(rep_b.next_tier, "A");
        assert!(rep_b.missing_requirements.len() >= 3);

        // 2. A 级（精良·观察）+ 放宽闸门封顶铁律：哪怕量化指标冲天，只要 strict_eligible=false 严格封顶 A 级！
        let rep_capped_a = evaluate_strategy_tier(TierEvalInput {
            sandbox_safe: true,
            strict_eligible: false,
            strict_cap_reason: "放宽了官方基准闸门「样本外 OOS 夏普」阈值，公平性封顶最高 A 级",
            data_source: "sparkdata_authenticated",
            enabled_pass: 6,
            enabled_total: 6,
            all_gates_passed: true,
            bar_count: 500,
            trades_count: 18,
            param_count: 2,
            cagr_pct: 28.0,
            oos_sharpe: 2.40,
            max_drawdown_pct: -4.2,
            dsr_prob: 0.96,
            corr_estimate: 0.15,
            wf_oos_min_sharpe: 1.55,
            regime_stress: &[],
        });
        assert_eq!(rep_capped_a.tier, "A");
        assert_eq!(rep_capped_a.next_tier, "S");
        assert!(rep_capped_a.cap_reason.contains("最高 A 级"));

        // 3. 合成演示数据硬禁铸铁律：data_source="synthetic_demo" 强制 can_mint=false、L0_SYNTHETIC_DEMO、tier="B"！
        let rep_synthetic = evaluate_strategy_tier(TierEvalInput {
            sandbox_safe: true,
            strict_eligible: true,
            strict_cap_reason: "",
            data_source: "synthetic_demo",
            enabled_pass: 6,
            enabled_total: 6,
            all_gates_passed: true,
            bar_count: 720,
            trades_count: 20,
            param_count: 3,
            cagr_pct: 26.0,
            oos_sharpe: 2.30,
            max_drawdown_pct: -5.0,
            dsr_prob: 0.94,
            corr_estimate: 0.18,
            wf_oos_min_sharpe: 1.40,
            regime_stress: &[],
        });
        assert_eq!(rep_synthetic.tier, "B");
        assert!(!rep_synthetic.can_mint);
        assert_eq!(rep_synthetic.evidence_level, "L0_SYNTHETIC_DEMO");
        assert!(!rep_synthetic.is_real_data);
        assert!(rep_synthetic.cap_reason.contains("禁止铸卡入库"));

        // 4. SS 级（史诗·精英）与弱市超回撤拦截 SSS 校验
        let weak_bear_stress = vec![RegimeStressItem {
            regime: "弱势回调段".into(),
            bars: 85,
            strategy_return_pct: -4.2,
            benchmark_return_pct: -18.5,
            max_dd_pct: -8.4,
        }];
        let rep_ss_blocked_bear = evaluate_strategy_tier(TierEvalInput {
            sandbox_safe: true,
            strict_eligible: true,
            strict_cap_reason: "",
            data_source: "sparkdata_authenticated",
            enabled_pass: 6,
            enabled_total: 6,
            all_gates_passed: true,
            bar_count: 360,
            trades_count: 14,
            param_count: 4,
            cagr_pct: 22.5,
            oos_sharpe: 2.08,
            max_drawdown_pct: -7.2,
            dsr_prob: 0.89,
            corr_estimate: 0.24,
            wf_oos_min_sharpe: 1.15,
            regime_stress: &weak_bear_stress,
        });
        assert_eq!(rep_ss_blocked_bear.tier, "SS");
        assert_eq!(rep_ss_blocked_bear.evidence_level, "L4_HOLDOUT_ROBUST");
        assert_eq!(rep_ss_blocked_bear.next_tier, "SSS");
        assert!(
            rep_ss_blocked_bear
                .missing_requirements
                .iter()
                .any(|m| m.contains("弱市回调段最大回撤"))
        );

        // 5. 520 交易日 A 股跨牛熊序列：验证 60/20/20 盲测切分 + 3 窗滚动 Walk-Forward 下 SS 与 SSS 可客观达成
        let profile = default_market_profiles().pop().unwrap();
        let gates = default_custom_gates();
        let mut cal_bars = Vec::with_capacity(520);
        let mut px = 4.000_f64;
        let mut day = chrono::NaiveDate::from_ymd_opt(2024, 1, 2).unwrap();
        for i in 0..520 {
            while matches!(day.weekday(), chrono::Weekday::Sat | chrono::Weekday::Sun) {
                day = day.succ_opt().unwrap();
            }
            let base_ret = if (60..115).contains(&i) {
                if i % 4 == 3 { 0.0030 } else { -0.0058 }
            } else {
                let seg = i % 45;
                if seg < 14 {
                    if i % 3 == 2 { 0.0022 } else { -0.0055 }
                } else if seg < 21 {
                    if i % 2 == 0 { -0.0042 } else { 0.0045 }
                } else if i % 5 == 0 {
                    -0.0028
                } else {
                    0.0068
                }
            };
            let open = px;
            px = (px * (1.0 + base_ret)).max(1.0);
            cal_bars.push(DailyBar {
                date: day.format("%Y-%m-%d").to_string(),
                open: (open * 1000.0).round() / 1000.0,
                high: (open.max(px) * 1.004 * 1000.0).round() / 1000.0,
                low: (open.min(px) * 0.996 * 1000.0).round() / 1000.0,
                close: (px * 1000.0).round() / 1000.0,
                volume: 3_200_000.0,
                suspended: false,
                pe_ttm: None,
                pb: None,
                roe_pit: None,
                rev_yoy_pit: None,
            });
            day = day.succ_opt().unwrap();
        }

        let sss_param_code = "def generate_signals(bars, params):\n    lb = int(params.get('lookback', 8))\n    sl = float(params.get('stop_loss', 0.05))\n    return [0.0 for _ in bars]\n";
        let ss_param_code = "def generate_signals(bars, params):\n    p1 = int(params.get('p1', 8))\n    p2 = int(params.get('p2', 16))\n    p3 = float(params.get('p3', 0.05))\n    p4 = float(params.get('p4', 0.15))\n    p5 = float(params.get('p5', 0.65))\n    p6 = float(params.get('p6', 1.0))\n    return [0.0 for _ in bars]\n";
        let mut sss_sigs = Vec::with_capacity(cal_bars.len());
        let mut ss_sigs = Vec::with_capacity(cal_bars.len());
        for i in 0..cal_bars.len() {
            if i < 8 {
                sss_sigs.push(0.0);
                ss_sigs.push(0.10);
                continue;
            }
            let mom6 = cal_bars[i].close / cal_bars[i - 6].close - 1.0;
            let ma6: f64 = cal_bars[i - 5..=i].iter().map(|b| b.close).sum::<f64>() / 6.0;
            if mom6 > 0.008 && cal_bars[i].close >= ma6 {
                sss_sigs.push(0.92);
                ss_sigs.push(0.75);
            } else {
                sss_sigs.push(0.0);
                ss_sigs.push(0.05);
            }
        }

        let defensive_peer_curve = vec![1.00, 1.03, 1.03, 1.00, 1.00, 1.03, 1.03, 1.00, 1.00];
        let out_ss = run_backtest(BacktestParams {
            symbol: "XSHG:510300",
            symbol_name: "沪深300ETF",
            strategy_kind: "cross_asset_momentum",
            code: ss_param_code,
            lookback: 8,
            stop_loss: 0.05,
            slippage_bps: 5.0,
            initial_capital: 500_000.0,
            entry_ban_reason: None,
            profile: &profile,
            gates: &gates,
            bars_input: Some(cal_bars.clone()),
            data_source: "sparkdata_authenticated",
            signal_engine: "python_sandbox",
            precomputed_signals: Some(ss_sigs),
            lookahead_clean: true,
            sandbox_runtime_ms: 4,
            sandbox_error: "",
            trial_count: 1,
            library_curves: std::slice::from_ref(&defensive_peer_curve),
            identical_code_in_library: false,
        });
        assert_eq!(
            out_ss.suggested_tier,
            "SS",
            "6-param elite strategy should reach SS, got {} (missing: {:?}, sharpe={}, cagr={}, dd={}, dsr={}, corr={}, wf={})",
            out_ss.suggested_tier,
            out_ss.tier_report.missing_requirements,
            out_ss.oos_sharpe,
            out_ss.cagr_pct,
            out_ss.max_drawdown_pct,
            out_ss.dsr_prob,
            out_ss.corr_estimate,
            out_ss.wf_oos_min_sharpe
        );
        assert_eq!(out_ss.split_mode, "60_20_20_walk_forward_3fold");
        assert_eq!(out_ss.holdout_days, 104);

        let out_sss = run_backtest(BacktestParams {
            symbol: "XSHG:510300",
            symbol_name: "沪深300ETF",
            strategy_kind: "cross_asset_momentum",
            code: sss_param_code,
            lookback: 8,
            stop_loss: 0.05,
            slippage_bps: 5.0,
            initial_capital: 500_000.0,
            entry_ban_reason: None,
            profile: &profile,
            gates: &gates,
            bars_input: Some(cal_bars),
            data_source: "sparkdata_authenticated",
            signal_engine: "python_sandbox",
            precomputed_signals: Some(sss_sigs),
            lookahead_clean: true,
            sandbox_runtime_ms: 4,
            sandbox_error: "",
            trial_count: 1,
            library_curves: std::slice::from_ref(&defensive_peer_curve),
            identical_code_in_library: false,
        });
        assert_eq!(
            out_sss.suggested_tier,
            "SSS",
            "top low-param anti-drawdown strategy on real data should objectively reach SSS, got {} (missing: {:?}, sharpe={}, cagr={}, dd={}, dsr={}, corr={}, wf={})",
            out_sss.suggested_tier,
            out_sss.tier_report.missing_requirements,
            out_sss.oos_sharpe,
            out_sss.cagr_pct,
            out_sss.max_drawdown_pct,
            out_sss.dsr_prob,
            out_sss.corr_estimate,
            out_sss.wf_oos_min_sharpe
        );
        assert_eq!(out_sss.evidence_level, "L5_ELITE_CAUSAL");
        assert_eq!(out_sss.tier_report.next_tier, "CROWN_SSS");
    }

    #[test]
    fn backtest_rejects_non_empty_code_without_python_sandbox_and_allows_explicit_native_preview() {
        let profile = default_market_profiles().pop().unwrap();
        let gates = default_custom_gates();
        let code = "def generate_signals(bars, params):\n    return [0.8 for _ in bars]\n";

        // 非空策略代码且 signal_engine == "python_missing" -> 严禁静默回退原生信号，必须零成交、禁铸卡！
        let out_missing = run_backtest(BacktestParams {
            symbol: "XSHG:510300",
            symbol_name: "沪深300ETF",
            strategy_kind: "cross_asset_momentum",
            code,
            lookback: 20,
            stop_loss: 0.08,
            slippage_bps: 5.0,
            initial_capital: 100_000.0,
            entry_ban_reason: None,
            profile: &profile,
            gates: &gates,
            bars_input: None,
            data_source: "sparkdata_authenticated",
            signal_engine: "python_missing",
            precomputed_signals: None,
            lookahead_clean: false,
            sandbox_runtime_ms: 0,
            sandbox_error: "本机未检测到 Python 3.10+",
            trial_count: 1,
            library_curves: &[],
            identical_code_in_library: false,
        });
        assert_eq!(out_missing.trades_count, 0);
        assert!(!out_missing.can_mint);
        assert!(!out_missing.all_gates_passed);
        assert!(out_missing.gate_results[0].actual_label.contains("Python"));

        // 仅当空 code 且显式 signal_engine == "native_archetype_preview" 时才允许运行原生预览信号
        let out_preview = run_backtest(BacktestParams {
            symbol: "XSHG:510300",
            symbol_name: "沪深300ETF",
            strategy_kind: "cross_asset_momentum",
            code: "",
            lookback: 20,
            stop_loss: 0.08,
            slippage_bps: 5.0,
            initial_capital: 100_000.0,
            entry_ban_reason: None,
            profile: &profile,
            gates: &gates,
            bars_input: None,
            data_source: "sparkdata_public_preview",
            signal_engine: "native_archetype_preview",
            precomputed_signals: None,
            lookahead_clean: false,
            sandbox_runtime_ms: 0,
            sandbox_error: "",
            trial_count: 1,
            library_curves: &[],
            identical_code_in_library: false,
        });
        assert!(out_preview.trades_count > 0);
    }

    #[test]
    fn backtest_ast_gate_enforces_strict_four_tier_error_priority() {
        let profile = default_market_profiles().pop().unwrap();
        let gates = default_custom_gates();
        let clean_code = "def generate_signals(bars, params):\n    return [0.5 for _ in bars]\n";

        // 沙箱语法/运行期报错且 lookahead_clean=false 时，必须报「沙箱运行异常」而非误报「未来函数拦截」
        let out_err = run_backtest(BacktestParams {
            symbol: "XSHG:510300",
            symbol_name: "沪深300ETF",
            strategy_kind: "cross_asset_momentum",
            code: clean_code,
            lookback: 20,
            stop_loss: 0.08,
            slippage_bps: 5.0,
            initial_capital: 100_000.0,
            entry_ban_reason: None,
            profile: &profile,
            gates: &gates,
            bars_input: None,
            data_source: "sparkdata_authenticated",
            signal_engine: "python_sandbox_error",
            precomputed_signals: None,
            lookahead_clean: false,
            sandbox_runtime_ms: 3,
            sandbox_error: "ZeroDivisionError",
            trial_count: 1,
            library_curves: &[],
            identical_code_in_library: false,
        });
        assert_eq!(out_err.gate_results[0].actual_label, "沙箱运行异常");

        // 仅在 python_sandbox 成功且 !lookahead_clean 时才报「未来函数拦截」
        let out_lookahead = run_backtest(BacktestParams {
            symbol: "XSHG:510300",
            symbol_name: "沪深300ETF",
            strategy_kind: "cross_asset_momentum",
            code: clean_code,
            lookback: 20,
            stop_loss: 0.08,
            slippage_bps: 5.0,
            initial_capital: 100_000.0,
            entry_ban_reason: None,
            profile: &profile,
            gates: &gates,
            bars_input: None,
            data_source: "sparkdata_authenticated",
            signal_engine: "python_sandbox",
            precomputed_signals: Some(vec![0.5; 60]),
            lookahead_clean: false,
            sandbox_runtime_ms: 3,
            sandbox_error: "",
            trial_count: 1,
            library_curves: &[],
            identical_code_in_library: false,
        });
        assert_eq!(out_lookahead.gate_results[0].actual_label, "未来函数拦截");
    }

    #[test]
    fn evidence_ladder_enforces_short_sample_b_cap_derived_intraday_a_cap_and_byod_s_cap() {
        // 1) 60 根真实公开预览日线（< 180 根）：允许铸卡，最高封顶 B 级体验卡
        let short_rep = evaluate_strategy_tier(TierEvalInput {
            sandbox_safe: true,
            strict_eligible: true,
            strict_cap_reason: "",
            data_source: "sparkdata_public_preview",
            enabled_pass: 6,
            enabled_total: 6,
            all_gates_passed: true,
            bar_count: 60,
            trades_count: 10,
            param_count: 2,
            cagr_pct: 25.0,
            oos_sharpe: 2.2,
            max_drawdown_pct: -4.0,
            dsr_prob: 0.90,
            corr_estimate: 0.15,
            wf_oos_min_sharpe: 1.3,
            regime_stress: &[],
        });
        assert!(short_rep.can_mint);
        assert_eq!(short_rep.tier, "B");
        assert_eq!(short_rep.evidence_level, "L1_SHORT_SAMPLE");
        assert!(short_rep.cap_reason.contains("不足 180 根统计门槛"));

        // 2) 日线插值分钟线：剔除高阶真数据资格，最高封顶 A 级
        let derived_rep = evaluate_strategy_tier(TierEvalInput {
            sandbox_safe: true,
            strict_eligible: true,
            strict_cap_reason: "",
            data_source: "sparkdata_daily_derived_intraday",
            enabled_pass: 6,
            enabled_total: 6,
            all_gates_passed: true,
            bar_count: 360,
            trades_count: 15,
            param_count: 2,
            cagr_pct: 25.0,
            oos_sharpe: 2.2,
            max_drawdown_pct: -4.0,
            dsr_prob: 0.92,
            corr_estimate: 0.15,
            wf_oos_min_sharpe: 1.3,
            regime_stress: &[],
        });
        assert!(derived_rep.can_mint);
        assert!(derived_rep.is_derived_bar);
        assert!(!derived_rep.is_real_data);
        assert_eq!(derived_rep.tier, "A");
        assert_eq!(derived_rep.evidence_level, "L2_DERIVED_INTRADAY");
        assert!(derived_rep.cap_reason.contains("最高封顶 A 级"));

        // 3) >= 180 根本地 BYOD 日线：视为真实日线，最高可评至 S 级并提示接入 PIT 因子解锁 SS/SSS
        let byod_rep = evaluate_strategy_tier(TierEvalInput {
            sandbox_safe: true,
            strict_eligible: true,
            strict_cap_reason: "",
            data_source: "local_byod",
            enabled_pass: 6,
            enabled_total: 6,
            all_gates_passed: true,
            bar_count: 320,
            trades_count: 14,
            param_count: 2,
            cagr_pct: 24.0,
            oos_sharpe: 2.1,
            max_drawdown_pct: -5.0,
            dsr_prob: 0.90,
            corr_estimate: 0.18,
            wf_oos_min_sharpe: 1.2,
            regime_stress: &[],
        });
        assert!(byod_rep.can_mint);
        assert!(byod_rep.is_real_data);
        assert_eq!(byod_rep.tier, "S");
        assert_eq!(byod_rep.evidence_level, "L3_DSR_SIGNIFICANT");
        assert!(byod_rep.cap_reason.contains("BYOD"));
    }

    #[test]
    fn backtest_enforces_etf_stamp_duty_exemption_st_5pct_limit_and_constitution_ban() {
        let mut prof = default_market_profiles().pop().unwrap();
        prof.commission_bps = 0.0;
        prof.min_commission_yuan = 0.0;
        prof.transfer_fee_bps = 0.0;
        prof.sell_stamp_duty_bps = 5.0; // 万五卖出印花税
        let gates = default_custom_gates();

        let mk = |day: usize, open: f64, close: f64| DailyBar {
            date: format!("2025-03-{:02}", (day % 28) + 1),
            open,
            high: open.max(close) * 1.002,
            low: open.min(close) * 0.998,
            close,
            volume: 500_000.0,
            suspended: false,
            pe_ttm: None,
            pb: None,
            roe_pit: None,
            rev_yoy_pit: None,
        };
        let bars: Vec<DailyBar> = (0..40).map(|i| mk(i, 10.0, 10.0)).collect();
        let mut sigs = vec![0.0; 40];
        sigs[1] = 0.8;
        sigs[2] = 0.8;
        // i=3 信号归零触发次日全部卖出

        // 科创板 588000 ETF 与深市 159915 ETF 必须全部免征卖出印花税（0 佣金/0 过户费下总费用为 0）
        let out_etf = run_backtest(BacktestParams {
            symbol: "XSHG:588000",
            symbol_name: "科创50ETF",
            strategy_kind: "cross_asset_momentum",
            code: "def generate_signals(bars, params):\n    return [0.0]*len(bars)\n",
            lookback: 10,
            stop_loss: 0.08,
            slippage_bps: 0.0,
            initial_capital: 100_000.0,
            entry_ban_reason: None,
            profile: &prof,
            gates: &gates,
            bars_input: Some(bars.clone()),
            data_source: "sparkdata_authenticated",
            signal_engine: "python_sandbox",
            precomputed_signals: Some(sigs.clone()),
            lookahead_clean: true,
            sandbox_runtime_ms: 1,
            sandbox_error: "",
            trial_count: 1,
            library_curves: &[],
            identical_code_in_library: false,
        });
        assert_eq!(out_etf.trades_count, 2);
        assert_eq!(
            out_etf.total_fees_yuan, 0.0,
            "588xxx ETF must be exempt from stamp duty"
        );

        // 普通主板股票卖出必须征收印花税
        let out_stock = run_backtest(BacktestParams {
            symbol: "XSHG:600036",
            symbol_name: "招商银行",
            strategy_kind: "cross_asset_momentum",
            code: "def generate_signals(bars, params):\n    return [0.0]*len(bars)\n",
            lookback: 10,
            stop_loss: 0.08,
            slippage_bps: 0.0,
            initial_capital: 100_000.0,
            entry_ban_reason: None,
            profile: &prof,
            gates: &gates,
            bars_input: Some(bars.clone()),
            data_source: "sparkdata_authenticated",
            signal_engine: "python_sandbox",
            precomputed_signals: Some(sigs.clone()),
            lookahead_clean: true,
            sandbox_runtime_ms: 1,
            sandbox_error: "",
            trial_count: 1,
            library_curves: &[],
            identical_code_in_library: false,
        });
        assert!(out_stock.total_fees_yuan > 30.0);

        // 主板 ST 标的涨停阈值 5%：开盘跳空 +5.1% 必须触发涨停买不进跳过！
        let mut st_bars = bars.clone();
        st_bars[2].open = 10.51;
        st_bars[2].high = 10.51;
        st_bars[2].close = 10.51;
        let mut st_sigs = vec![0.0; 40];
        st_sigs[1] = 0.8;
        let out_st = run_backtest(BacktestParams {
            symbol: "XSHG:600123",
            symbol_name: "*ST示例",
            strategy_kind: "cross_asset_momentum",
            code: "def generate_signals(bars, params):\n    return [0.0]*len(bars)\n",
            lookback: 10,
            stop_loss: 0.08,
            slippage_bps: 0.0,
            initial_capital: 100_000.0,
            entry_ban_reason: None,
            profile: &prof,
            gates: &gates,
            bars_input: Some(st_bars),
            data_source: "sparkdata_authenticated",
            signal_engine: "python_sandbox",
            precomputed_signals: Some(st_sigs),
            lookahead_clean: true,
            sandbox_runtime_ms: 1,
            sandbox_error: "",
            trial_count: 1,
            library_curves: &[],
            identical_code_in_library: false,
        });
        assert_eq!(
            out_st.limit_up_skips, 1,
            "main-board ST +5% limit-up must skip buy"
        );

        // 命中交易宪法禁买（如 ST 禁买 / 北交所禁买 / 黑名单）：强制 0 笔买入且 can_mint=false
        let out_banned = run_backtest(BacktestParams {
            symbol: "XSHG:600123",
            symbol_name: "*ST示例",
            strategy_kind: "cross_asset_momentum",
            code: "def generate_signals(bars, params):\n    return [0.0]*len(bars)\n",
            lookback: 10,
            stop_loss: 0.08,
            slippage_bps: 0.0,
            initial_capital: 100_000.0,
            entry_ban_reason: Some("交易宪法已开启 ST 风险警示股禁买保护"),
            profile: &prof,
            gates: &gates,
            bars_input: Some(bars),
            data_source: "sparkdata_authenticated",
            signal_engine: "python_sandbox",
            precomputed_signals: Some(sigs),
            lookahead_clean: true,
            sandbox_runtime_ms: 1,
            sandbox_error: "",
            trial_count: 1,
            library_curves: &[],
            identical_code_in_library: false,
        });
        assert_eq!(out_banned.trades_count, 0);
        assert!(!out_banned.can_mint);
        assert_eq!(out_banned.gate_results[0].actual_label, "交易宪法禁买拦截");
    }

    #[test]
    fn star_and_chinext_etf_use_20pct_limit_without_false_10pct_skip() {
        let prof = default_market_profiles().remove(0);
        let gates = default_custom_gates();
        for (sym, name) in [
            ("XSHG:588000", "科创50ETF"),
            ("XSHE:159915", "创业板ETF"),
            ("XSHE:159967", "创成长ETF"),
        ] {
            let mut bars: Vec<DailyBar> = (0..40)
                .map(|i| DailyBar {
                    date: format!("2026-03-{:02}", (i % 28) + 1),
                    open: 1.0,
                    high: 1.02,
                    low: 0.99,
                    close: 1.0,
                    volume: 20_000_000.0,
                    suspended: false,
                    pe_ttm: None,
                    pb: None,
                    roe_pit: None,
                    rev_yoy_pit: None,
                })
                .collect();
            // 第 2 根开盘跳涨 +15%：20% 涨跌停 ETF 应正常成交，不得被误按 10% 拦掉
            bars[2].open = 1.15;
            bars[2].high = 1.16;
            bars[2].close = 1.15;
            let mut sigs = vec![0.0; 40];
            sigs[1] = 0.8;
            let out = run_backtest(BacktestParams {
                symbol: sym,
                symbol_name: name,
                strategy_kind: "cross_asset_momentum",
                code: "def generate_signals(bars, params):\n    return [0.0]*len(bars)\n",
                lookback: 10,
                stop_loss: 0.08,
                slippage_bps: 0.0,
                initial_capital: 100_000.0,
                entry_ban_reason: None,
                profile: &prof,
                gates: &gates,
                bars_input: Some(bars),
                data_source: "sparkdata_authenticated",
                signal_engine: "python_sandbox",
                precomputed_signals: Some(sigs),
                lookahead_clean: true,
                sandbox_runtime_ms: 1,
                sandbox_error: "",
                trial_count: 1,
                library_curves: &[],
                identical_code_in_library: false,
            });
            assert_eq!(
                out.limit_up_skips, 0,
                "{sym} +15% must not be limit-skipped"
            );
            assert!(
                out.trades_count >= 1,
                "{sym} should execute buy on +15% day"
            );
        }
    }

    #[test]
    fn align_universe_bars_uses_date_union_with_causal_locf_suspension() {
        let mk = |d: &str, px: f64, roe: Option<f64>| DailyBar {
            date: d.into(),
            open: px,
            high: px,
            low: px,
            close: px,
            volume: 1_000_000.0,
            suspended: false,
            pe_ttm: Some(15.0),
            pb: Some(2.0),
            roe_pit: roe,
            rev_yoy_pit: Some(10.0),
        };
        let a_bars = vec![
            mk("2026-01-02", 10.0, Some(12.0)),
            mk("2026-01-03", 10.5, Some(12.0)),
            mk("2026-01-04", 11.0, Some(12.0)),
            mk("2026-01-05", 11.5, Some(12.0)),
            mk("2026-01-06", 12.0, Some(12.0)),
        ];
        // B 股在 01-03、01-04、01-05 停牌缺失 3 天，复牌 01-06 才公告新 ROE = 18.0
        let b_bars = vec![
            mk("2026-01-02", 20.0, Some(12.0)),
            mk("2026-01-06", 22.0, Some(18.0)),
        ];
        let (_, _, aligned) = align_universe_bars(vec![
            ("XSHG:600519".into(), "A".into(), a_bars),
            ("XSHE:000858".into(), "B".into(), b_bars),
        ]);
        assert_eq!(aligned.len(), 2);
        assert_eq!(
            aligned[0].1.len(),
            5,
            "normal stock must keep all 5 trading days"
        );
        assert_eq!(
            aligned[1].1.len(),
            5,
            "suspended stock must fill missing days"
        );
        for idx in 1..=3 {
            let b = &aligned[1].1[idx];
            assert!(b.suspended, "missing day {idx} must be marked suspended");
            assert_eq!(b.volume, 0.0);
            assert!((b.close - 20.0).abs() < 1e-9);
            assert_eq!(
                b.roe_pit,
                Some(12.0),
                "LOCF must never leak future 18.0 ROE"
            );
        }
        assert!(!aligned[1].1[4].suspended);
        assert_eq!(aligned[1].1[4].roe_pit, Some(18.0));
    }

    #[test]
    fn net_realized_win_rate_deducts_fees_and_stop_loss_respects_limit_down() {
        let prof = default_market_profiles().remove(0);
        let gates = default_custom_gates();
        // 1) 微利但扣买卖佣金+印花税后实亏 -> 胜率必须为 0.0%
        let mut tiny_bars: Vec<DailyBar> = (0..40)
            .map(|i| DailyBar {
                date: format!("2026-04-{:02}", (i % 28) + 1),
                open: 10.0,
                high: 10.05,
                low: 9.95,
                close: 10.0,
                volume: 10_000_000.0,
                suspended: false,
                pe_ttm: None,
                pb: None,
                roe_pit: None,
                rev_yoy_pit: None,
            })
            .collect();
        tiny_bars[5].open = 10.002;
        tiny_bars[5].close = 10.002;
        let mut sigs = vec![0.0; 40];
        sigs[1] = 0.8; // Bar 2 买入 @ 10.0
        sigs[2] = 0.8;
        sigs[3] = 0.8;
        sigs[4] = 0.0; // Bar 5 卖出 @ 10.002（扣费后必亏）
        let out_fee = run_backtest(BacktestParams {
            symbol: "XSHG:600519",
            symbol_name: "贵州茅台",
            strategy_kind: "cross_asset_momentum",
            code: "def generate_signals(bars, params):\n    return [0.0]*len(bars)\n",
            lookback: 10,
            stop_loss: 0.08,
            slippage_bps: 0.0,
            initial_capital: 100_000.0,
            entry_ban_reason: None,
            profile: &prof,
            gates: &gates,
            bars_input: Some(tiny_bars),
            data_source: "sparkdata_authenticated",
            signal_engine: "python_sandbox",
            precomputed_signals: Some(sigs),
            lookahead_clean: true,
            sandbox_runtime_ms: 1,
            sandbox_error: "",
            trial_count: 1,
            library_curves: &[],
            identical_code_in_library: false,
        });
        assert_eq!(out_fee.trades_count, 2);
        assert_eq!(
            out_fee.win_rate_pct, 0.0,
            "fee-net losing sell must not be counted as a win"
        );

        // 2) 单笔硬止损遇到一字跌停封死（-10%）时，绝不穿透跌停板，必须顺延到次日可卖日
        let mut crash_bars: Vec<DailyBar> = (0..40)
            .map(|i| DailyBar {
                date: format!("2026-05-{:02}", (i % 28) + 1),
                open: 10.0,
                high: 10.0,
                low: 10.0,
                close: 10.0,
                volume: 10_000_000.0,
                suspended: false,
                pe_ttm: None,
                pb: None,
                roe_pit: None,
                rev_yoy_pit: None,
            })
            .collect();
        // Bar 2 买入 @ 10.0；Bar 3 一字跌停 @ 9.0（-10% <= -6% 止损线，但跌停封死卖不出）；Bar 4 开盘 @ 8.8（相对 9.0 为 -2.2%，可卖出）
        crash_bars[3].open = 9.0;
        crash_bars[3].close = 9.0;
        for b in crash_bars.iter_mut().skip(4) {
            b.open = 8.8;
            b.close = 8.8;
        }
        let mut hold_sigs = vec![0.8; 40];
        hold_sigs[0] = 0.0;
        let constitution = crate::studio_models::TradingConstitution::default();
        let gear = &crate::studio_models::default_risk_gears()[1];
        let mods = crate::studio_models::default_risk_modules();
        let guards = serde_json::json!([
            {"id": "g1", "on": true},
            {"id": "g2", "on": true},
            {"id": "g3", "on": true},
            {"id": "g4", "on": true},
            {"id": "g5", "on": true},
            {"id": "g6", "on": true},
        ]);
        let policy = crate::risk_policy::ActiveRiskPolicy::compile(
            gear,
            &mods,
            &guards,
            &constitution,
            &prof,
        );
        let out_stop = run_backtest_with_policy(
            BacktestParams {
                symbol: "XSHG:600519",
                symbol_name: "贵州茅台",
                strategy_kind: "cross_asset_momentum",
                code: "def generate_signals(bars, params):\n    return [0.0]*len(bars)\n",
                lookback: 10,
                stop_loss: 0.08,
                slippage_bps: 0.0,
                initial_capital: 100_000.0,
                entry_ban_reason: None,
                profile: &prof,
                gates: &gates,
                bars_input: Some(crash_bars),
                data_source: "sparkdata_authenticated",
                signal_engine: "python_sandbox",
                precomputed_signals: Some(hold_sigs),
                lookahead_clean: true,
                sandbox_runtime_ms: 1,
                sandbox_error: "",
                trial_count: 1,
                library_curves: &[],
                identical_code_in_library: false,
            },
            Some(&constitution),
            Some(&policy),
        );
        assert!(
            out_stop.limit_up_skips >= 1,
            "stop-loss on limit-down day must be skipped rather than breaching limit-down"
        );
        assert!(
            out_stop.trades_count >= 2,
            "stop-loss should execute on the next tradable bar after limit-down opens"
        );
    }
}
