use crate::{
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
    /// 是否使用真实 SparkData 行情（非教学合成演示数据）
    pub is_real_data: bool,
    /// 是否完整保留并闭合官方 6 基准闸门且未放宽阈值
    pub strict_eligible: bool,
    /// 触发公平性封顶或合成数据封顶时的说明原因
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
    pub param_count: usize,
    pub ast_audit: AstAuditResult,
    pub total_return_pct: f64,
    pub cagr_pct: f64,
    pub benchmark_cagr_pct: f64,
    pub max_drawdown_pct: f64,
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
    /// 若触发公平性或合成数据封顶，说明具体原因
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
        return "恭喜已铸造 SSS 传说级策略卡！请将其在「策略资产库」或「交易执行与账本」设为运行中（ACTIVE），完成 30 个真实交易日盘后孵化（最大回撤守住 -12%）即可加冕 👑 王冠 SSS。".into();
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

/// 全站唯一 6 阶客观稀有度评估纯函数（所有单标的、多标的轮动、手搓、双卡融合、有界研发统一调用）。
pub fn evaluate_strategy_tier(input: TierEvalInput<'_>) -> TierReport {
    let is_real_data = matches!(
        input.data_source,
        "sparkdata_authenticated"
            | "sparkdata_public_preview"
            | "sparkdata_daily_derived_intraday"
            | "public_preview_derived_intraday"
    );
    let dd_abs = input.max_drawdown_pct.abs();

    if !input.sandbox_safe {
        let missing = vec!["必须通过静态 AST 白名单安全审查且零未来函数信号漂移".to_owned()];
        let hint = build_upgrade_prompt_hint("A", &missing);
        return TierReport {
            tier: "B".into(),
            next_tier: "A".into(),
            tier_score: 0,
            is_real_data,
            strict_eligible: input.strict_eligible,
            cap_reason: "未通过 AST 安全沙箱或无未来函数校验".into(),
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
            is_real_data,
            strict_eligible: input.strict_eligible,
            cap_reason: String::new(),
            missing_requirements: a_missing,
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
            is_real_data,
            strict_eligible: false,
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
            is_real_data,
            strict_eligible: true,
            cap_reason: String::new(),
            missing_requirements: s_missing,
            upgrade_prompt_hint: hint,
        };
    }

    // 4. 收集距离 SS 级（史诗·精英）的量化差距，并执行教学合成数据封顶 S 级铁律
    let mut ss_missing = Vec::new();
    if !is_real_data {
        ss_missing.push(
            "需连接真实 SparkData 行情（免 Key 公开预览白名单标的或配置 API Key）方可解锁 SS / SSS"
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
        let cap_reason = if !is_real_data {
            "教学合成演示数据最高封顶 S 级（连接真实 SparkData 行情可解锁 SS / SSS）".into()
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
            is_real_data,
            strict_eligible: true,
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
            is_real_data: true,
            strict_eligible: true,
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
        is_real_data: true,
        strict_eligible: true,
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
        "financial" => r#"    # 叠加 [财务与基本面] 真 PIT 因子优先滤网（直接读取 bars[i] 实采 roe_pit / rev_yoy_pit，无财报字段的 ETF 自动回退财报季波动防护）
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
        else:
            dt = str(bars[i].get("date", ""))
            month = dt[5:7] if len(dt) >= 7 else ""
            if i >= 20:
                rets = [bars[k]["close"] / bars[k - 1]["close"] - 1.0 for k in range(i - 19, i + 1) if bars[k - 1]["close"] > 0]
                vol = stdev(rets) * math.sqrt(252.0) if len(rets) > 2 else 0.18
                if month in ("04", "08", "10") and vol > 0.24:
                    w = w * 0.55
                elif vol > 0.34:
                    w = w * 0.72
        out.append(round(max(0.0, min(0.95, w)), 4))
    return out"#
            .to_owned(),
        "valuation" => r#"    # 叠加 [估值与因子] 真估值因子优先滤网（直接读取 bars[i] 实采 pe_ttm / pb 历史滚动分位，ETF 无 PE 字段时透明回退价格温度分位）
    out = []
    for i in range(len(bars)):
        w = max(0.0, min(1.0, float(base_sig[i])))
        pe_now = bars[i].get("pe_ttm")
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
        elif i >= 60:
            win = [bars[k]["close"] for k in range(i - 59, i + 1)]
            lo = min(win)
            hi = max(win)
            pct = (win[-1] - lo) / (hi - lo) if hi > lo else 0.5
            if pct > 0.88:
                w = w * 0.60
            elif pct < 0.28 and win[-1] >= mean(win[-20:]):
                w = min(0.95, w * 1.12)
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

fn calc_sharpe(rets: &[f64]) -> f64 {
    calc_sharpe_ppy(rets, 252.0)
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
    calc_dsr_prob_ppy(oos_rets, oos_sharpe, trial_count, param_count, 252.0)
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
                    max_vol * 252.0_f64.sqrt() * 100.0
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
    pub strategy_kind: &'a str,
    pub code: &'a str,
    pub lookback: usize,
    pub stop_loss: f64,
    pub slippage_bps: f64,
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

/// Rust `rust_decimal` 确定性撮合回测引擎（严格遵循 MarketProfile：T+1 / 涨跌停跳过 / 停牌顺延 / 100 股整数手 / 佣金最低 5 元 + 印花税 + 滑点）。
pub fn run_backtest(p: BacktestParams<'_>) -> BacktestOutcome {
    let BacktestParams {
        symbol,
        strategy_kind,
        code,
        lookback,
        stop_loss,
        slippage_bps,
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

    let sandbox_failed = signal_engine == "python_sandbox_error" || !ast_audit.passed;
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
    } else {
        generate_native_signals(strategy_kind, &closes, lookback, stop_loss)
    };

    let initial_cash = dec(500_000.0);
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

    let is_etf = symbol.contains(":51") || symbol.contains(":15");
    let is_growth = symbol.contains(":300") || symbol.contains(":688");
    let limit_pct = if is_growth {
        profile.growth_limit_pct / 100.0
    } else {
        profile.main_limit_pct / 100.0
    };
    let lot = profile.lot_size.max(1);
    let slip = slippage_bps.clamp(0.0, 100.0) / 10_000.0;
    let comm_rate = dec(profile.commission_bps / 10_000.0);
    let min_comm = dec(profile.min_commission_yuan);
    let stamp_rate = if is_etf {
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
        let target_w = if i > 0 {
            signals[i - 1].clamp(0.0, 1.0)
        } else {
            0.0
        };
        let exec_base_dec = dec(exec_base);
        let px_dec = dec(bar.close);
        let total_equity_exec = cash + exec_base_dec * Decimal::from(shares);

        if bar.suspended {
            suspension_skips += 1;
        } else if i > 0 {
            let desired_value = total_equity_exec * dec(target_w);
            let current_value = exec_base_dec * Decimal::from(shares);
            let diff = desired_value - current_value;
            let threshold = total_equity_exec * dec(0.06);

            if diff > threshold {
                if day_chg >= limit_pct - 0.002 {
                    limit_up_skips += 1;
                    skipped_limit_today = true;
                } else {
                    let exec_px = dec(exec_base * (1.0 + slip));
                    let max_affordable = (cash
                        / (exec_px * (Decimal::ONE + comm_rate + transfer_rate)))
                        .to_i64()
                        .unwrap_or(0);
                    let want_shares = (diff / exec_px).to_i64().unwrap_or(0).min(max_affordable);
                    let buy_shares = (want_shares / lot) * lot;
                    if buy_shares >= lot {
                        let notional = exec_px * Decimal::from(buy_shares);
                        let comm = (notional * comm_rate).max(min_comm);
                        let fee = comm + notional * transfer_rate;
                        if cash >= notional + fee {
                            let new_total_shares = shares + buy_shares;
                            avg_cost = (avg_cost * Decimal::from(shares) + notional)
                                / Decimal::from(new_total_shares);
                            cash -= notional + fee;
                            shares = new_total_shares;
                            if profile.t_plus_one {
                                bought_today += buy_shares;
                            }
                            total_fees += fee;
                            trades_count += 1;
                        }
                    }
                }
            } else if -diff > threshold && shares > 0 {
                let sellable = if profile.t_plus_one {
                    (shares - bought_today).max(0)
                } else {
                    shares
                };
                if day_chg <= -(limit_pct - 0.002) {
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
                        total_fees += fee;
                        trades_count += 1;
                        total_sells += 1;
                        if exec_px > avg_cost {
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
    let years = (distinct_days as f64 / 242.0).max(0.25);
    let total_return_pct = ((final_nav - 1.0) * 100.0 * 100.0).round() / 100.0;
    let cagr_pct = ((final_nav.max(0.01).powf(1.0 / years) - 1.0) * 100.0 * 100.0).round() / 100.0;
    let bench_final = bars.last().map(|b| b.close / base_px).unwrap_or(1.0);
    let benchmark_cagr_pct =
        ((bench_final.max(0.01).powf(1.0 / years) - 1.0) * 100.0 * 100.0).round() / 100.0;

    // 按实际单日 bar 数自适应年化因子（日线=252，60m=1008，30m=2016），避免日内夏普与 DSR 失真
    let bars_per_day = (bars.len() as f64 / distinct_days as f64).clamp(1.0, 16.0);
    let ppy = 252.0 * bars_per_day;

    // 样本外（后 35% 交易日）夏普比率与 3 段 Walk-Forward 滚动稳健度
    let oos_start = (daily_navs.len() * 65) / 100;
    let mut oos_rets = Vec::new();
    for k in (oos_start + 1)..daily_navs.len() {
        if daily_navs[k - 1] > 0.0 {
            oos_rets.push(daily_navs[k] / daily_navs[k - 1] - 1.0);
        }
    }
    let oos_sharpe = if sandbox_failed {
        0.0
    } else {
        calc_sharpe_ppy(&oos_rets, ppy)
    };

    let wf_oos_min_sharpe = if sandbox_failed || oos_rets.len() < 36 {
        oos_sharpe
    } else {
        let seg = oos_rets.len() / 3;
        let s1 = calc_sharpe_ppy(&oos_rets[..seg], ppy);
        let s2 = calc_sharpe_ppy(&oos_rets[seg..(seg * 2)], ppy);
        let s3 = calc_sharpe_ppy(&oos_rets[(seg * 2)..], ppy);
        s1.min(s2).min(s3)
    };

    let dsr_prob = if sandbox_failed {
        0.0
    } else {
        calc_dsr_prob_ppy(&oos_rets, oos_sharpe, trial_count.max(1), param_count, ppy)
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

    // 评估全部 DIY 验真闸门（第 1 道安全沙箱强制校验 AST + 无未来函数 + 零运行期报错）
    let sandbox_safe =
        ast_audit.passed && lookahead_clean && signal_engine != "python_sandbox_error";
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
                } else if !lookahead_clean {
                    "未来函数拦截".into()
                } else if signal_engine == "python_sandbox_error" {
                    "沙箱运行异常".into()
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

    let (sss_eligible, strict_cap_reason) = evaluate_sss_eligibility(gates);
    let all_gates_passed = sandbox_safe && enabled_pass == enabled_total && enabled_total > 0;
    let rounded_max_dd = (max_dd * 10.0).round() / 10.0;
    let tier_report = evaluate_strategy_tier(TierEvalInput {
        sandbox_safe,
        strict_eligible: sss_eligible,
        strict_cap_reason: &strict_cap_reason,
        data_source,
        enabled_pass,
        enabled_total,
        all_gates_passed,
        bar_count,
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
    let tier_cap_reason = if !tier_report.cap_reason.is_empty() {
        tier_report.cap_reason.clone()
    } else {
        strict_cap_reason
    };
    let suggested_tier = tier_report.tier.clone();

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
        sandbox_error: sandbox_error.into(),
        slippage_bps,
        param_count,
        ast_audit,
        total_return_pct,
        cagr_pct,
        benchmark_cagr_pct,
        max_drawdown_pct: (max_dd * 10.0).round() / 10.0,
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
    pub param_count: usize,
    pub ast_audit: AstAuditResult,
    pub total_return_pct: f64,
    pub cagr_pct: f64,
    pub benchmark_cagr_pct: f64,
    pub max_drawdown_pct: f64,
    pub oos_sharpe: f64,
    #[serde(default)]
    pub wf_oos_min_sharpe: f64,
    pub dsr_prob: f64,
    pub win_rate_pct: f64,
    pub corr_estimate: f64,
    #[serde(default)]
    pub bar_count: usize,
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

/// Rust 原生确定性多标的动量+低波 Top-K 轮动权重生成器（当本机无 Python 时兜底）。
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
                let vol = (var.sqrt() * (252.0_f64).sqrt()).max(0.08);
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

/// 将多只标的的日线严格按共同交易日交集对齐（确保横截面多标的轮动 0 错位、0 未来函数）。
pub fn align_universe_bars(raw: Vec<(String, String, Vec<DailyBar>)>) -> AlignedUniverse {
    if raw.is_empty() {
        return (vec![], vec![], vec![]);
    }
    let mut common_dates: std::collections::BTreeSet<String> =
        raw[0].2.iter().map(|b| b.date.clone()).collect();
    for (_, _, bars) in raw.iter().skip(1) {
        let set: std::collections::BTreeSet<String> = bars.iter().map(|b| b.date.clone()).collect();
        common_dates.retain(|d| set.contains(d));
    }
    let ordered_dates: Vec<String> = common_dates.into_iter().collect();
    let symbols: Vec<String> = raw.iter().map(|(s, _, _)| s.clone()).collect();
    let names: Vec<String> = raw.iter().map(|(_, n, _)| n.clone()).collect();
    let aligned: Vec<(String, Vec<DailyBar>)> = raw
        .into_iter()
        .map(|(sym, _, bars)| {
            let map: std::collections::HashMap<String, DailyBar> =
                bars.into_iter().map(|b| (b.date.clone(), b)).collect();
            let series: Vec<DailyBar> = ordered_dates
                .iter()
                .filter_map(|d| map.get(d).cloned())
                .collect();
            (sym, series)
        })
        .collect();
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

/// `rust_decimal` 多标的 ETF/股票横截面轮动撮合引擎（支持多标的整手换仓、涨跌停跳过、ETF免印花税、双边滑点与等权基准对比）。
pub fn run_multi_asset_backtest(p: PortfolioBacktestParams<'_>) -> PortfolioBacktestOutcome {
    let n_days = p.aligned.first().map(|(_, b)| b.len()).unwrap_or(0);
    let n_syms = p.aligned.len();
    let param_count = count_strategy_params(p.code);
    let sandbox_failed = p.signal_engine == "python_sandbox_error" || !p.ast_audit.passed;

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
    } else {
        generate_native_rotation_weights(p.aligned, p.lookback, p.top_k, p.rebalance_days)
    };

    let initial_cash = dec(500_000.0);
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

    let lot = p.profile.lot_size.max(1);
    let slip = p.slippage_bps.clamp(0.0, 100.0) / 10_000.0;
    let comm_rate = dec(p.profile.commission_bps / 10_000.0);
    let min_comm = dec(p.profile.min_commission_yuan);
    let transfer_rate = dec(p.profile.transfer_fee_bps / 10_000.0);

    let mut peak_nav = 1.0_f64;
    let mut max_dd = 0.0_f64;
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
            let mut sum_w = 0.0;
            for (sym, _) in p.aligned {
                let w = day_w.get(sym).copied().unwrap_or(0.0).clamp(0.0, 1.0);
                desired.push(w);
                sum_w += w;
            }
            if sum_w > 1.0 {
                for w in &mut desired {
                    *w /= sum_w;
                }
            }
            for (s_idx, w) in desired.iter().enumerate() {
                sym_weight_sum[s_idx] += *w;
            }

            // 1. 卖出减仓腿
            for s_idx in 0..n_syms {
                let (sym, bars) = &p.aligned[s_idx];
                let bar = &bars[i];
                if bar.suspended || shares[s_idx] <= 0 {
                    continue;
                }
                let sellable = if p.profile.t_plus_one {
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
                let is_etf = sym.contains(":51") || sym.contains(":15");
                let is_growth = sym.contains(":300") || sym.contains(":688");
                let lim = if is_growth {
                    p.profile.growth_limit_pct / 100.0
                } else {
                    p.profile.main_limit_pct / 100.0
                };
                if day_chg <= -lim + 0.002 {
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
                        let stamp_rate = if is_etf {
                            Decimal::ZERO
                        } else {
                            dec(p.profile.sell_stamp_duty_bps / 10_000.0)
                        };
                        let comm = (gross * comm_rate).max(min_comm);
                        let fee = comm + gross * (stamp_rate + transfer_rate);
                        cash += (gross - fee).max(Decimal::ZERO);
                        total_fees += fee;
                        let realized =
                            (exec_px - avg_cost[s_idx]) * Decimal::from(sell_shares) - fee;
                        sym_pnl_yuan[s_idx] += realized.to_f64().unwrap_or(0.0);
                        total_sells += 1;
                        if exec_px > avg_cost[s_idx] {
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
                let (sym, bars) = &p.aligned[s_idx];
                let bar = &bars[i];
                if bar.suspended || desired[s_idx] <= 0.01 {
                    continue;
                }
                let exec_base = if bar.open > 0.0 { bar.open } else { bar.close };
                let prev_c = bars[i - 1].close;
                let day_chg = if prev_c > 0.0 {
                    exec_base / prev_c - 1.0
                } else {
                    0.0
                };
                let is_growth = sym.contains(":300") || sym.contains(":688");
                let lim = if is_growth {
                    p.profile.growth_limit_pct / 100.0
                } else {
                    p.profile.main_limit_pct / 100.0
                };
                if day_chg >= lim - 0.002 {
                    continue;
                }
                let px_dec = dec(exec_base);
                let cur_val = px_dec * Decimal::from(shares[s_idx]);
                let target_val = total_equity_exec * dec(desired[s_idx]);
                let diff = target_val - cur_val;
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
                                if p.profile.t_plus_one {
                                    bought_today[s_idx] += buy_shares;
                                }
                                avg_cost[s_idx] =
                                    (old_val + gross + fee) / Decimal::from(shares[s_idx]);
                                cash = (cash - gross - fee).max(Decimal::ZERO);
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
    let years = (n_days as f64 / 252.0).max(0.25);
    let total_return_pct = ((final_nav - 1.0) * 1000.0).round() / 10.0;
    let cagr_pct = ((final_nav.max(0.01).powf(1.0 / years) - 1.0) * 1000.0).round() / 10.0;
    let benchmark_cagr_pct =
        ((final_bench.max(0.01).powf(1.0 / years) - 1.0) * 1000.0).round() / 10.0;

    let daily_rets: Vec<f64> = daily_navs
        .windows(2)
        .map(|w| if w[0] > 0.0 { w[1] / w[0] - 1.0 } else { 0.0 })
        .collect();
    let split = (daily_rets.len() as f64 * 0.65) as usize;
    let oos_rets = if split < daily_rets.len() {
        &daily_rets[split..]
    } else {
        &daily_rets[..]
    };
    let oos_sharpe = if sandbox_failed {
        0.0
    } else {
        calc_sharpe(oos_rets)
    };
    let wf_oos_min_sharpe = if sandbox_failed || oos_rets.len() < 36 {
        oos_sharpe
    } else {
        let seg = oos_rets.len() / 3;
        let s1 = calc_sharpe(&oos_rets[..seg]);
        let s2 = calc_sharpe(&oos_rets[seg..(seg * 2)]);
        let s3 = calc_sharpe(&oos_rets[(seg * 2)..]);
        s1.min(s2).min(s3)
    };
    let dsr_prob = if sandbox_failed {
        0.0
    } else {
        calc_dsr_prob(oos_rets, oos_sharpe, 1, param_count)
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

    let sandbox_safe =
        p.ast_audit.passed && p.lookahead_clean && p.signal_engine != "python_sandbox_error";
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
                } else if !p.lookahead_clean {
                    "未来函数".into()
                } else if p.signal_engine == "python_sandbox_error" {
                    "沙箱报错".into()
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

    let (sss_eligible, strict_cap_reason) = evaluate_sss_eligibility(p.gates);
    let all_gates_passed = sandbox_safe && enabled_pass == enabled_total && enabled_total > 0;
    let rounded_max_dd = (max_dd * 10.0).round() / 10.0;
    let tier_report = evaluate_strategy_tier(TierEvalInput {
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
    let tier_cap_reason = if !tier_report.cap_reason.is_empty() {
        tier_report.cap_reason.clone()
    } else {
        strict_cap_reason
    };
    let suggested_tier = tier_report.tier.clone();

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
        sandbox_error: p.sandbox_error.into(),
        slippage_bps: p.slippage_bps,
        param_count,
        ast_audit: p.ast_audit,
        total_return_pct,
        cagr_pct,
        benchmark_cagr_pct,
        max_drawdown_pct: rounded_max_dd,
        oos_sharpe,
        wf_oos_min_sharpe,
        dsr_prob,
        win_rate_pct,
        corr_estimate,
        bar_count: n_days,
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
        BacktestParams {
            symbol,
            strategy_kind: "cross_asset_momentum",
            code,
            lookback: 20,
            stop_loss: 0.08,
            slippage_bps,
            profile,
            gates,
            bars_input: None,
            data_source: "synthetic_demo",
            signal_engine: "rust_native_fallback",
            precomputed_signals: None,
            lookahead_clean: true,
            sandbox_runtime_ms: 0,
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
        assert_eq!(out.suggested_tier, "B");

        let clean_code = "def generate_signals(bars, params):\n    return [0.5 for _ in bars]\n";
        let mut leaky = test_params("XSHG:510300", clean_code, 5.0, &profile, &gates);
        leaky.lookahead_clean = false;
        let out2 = run_backtest(leaky);
        assert!(!out2.all_gates_passed);
        assert!(!out2.gate_results[0].passed);
    }

    #[test]
    fn dsr_penalizes_excessive_trials_and_parameters() {
        // 构造真实级别年化夏普约 1.2 的日收益序列，检验试错次数与自由参数增加对 DSR 的统计折减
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

        // 额外新增第 7 道自创闸门（加严）仍允许产出 SSS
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

        // 将官方第 2 道设为「大门敞开」=> 封顶最高 S 级
        let mut opened = base.clone();
        opened[1].enabled = false;
        let (ok_open, reason_open) = evaluate_sss_eligibility(&opened);
        assert!(!ok_open);
        assert!(reason_open.contains("大门敞开"));

        // 拆除官方最大回撤闸门 => 封顶最高 S 级
        let mut removed = base.clone();
        removed.retain(|g| g.metric != "max_dd");
        let (ok_rem, reason_rem) = evaluate_sss_eligibility(&removed);
        assert!(!ok_rem);
        assert!(reason_rem.contains("拆除"));

        // 放宽 OOS 夏普阈值 => 封顶最高 S 级
        let mut weakened = base.clone();
        weakened[1].threshold = 0.50;
        let (ok_weak, _) = evaluate_sss_eligibility(&weakened);
        assert!(!ok_weak);

        // 实跑回测确认敞开的闸门返回 skipped=true 且 suggested_tier 绝不是 SSS
        let profile = default_market_profiles().pop().unwrap();
        let clean_code = "def generate_signals(bars, params):\n    return [0.5 for _ in bars]\n";
        let out = run_backtest(test_params(
            "XSHG:510300",
            clean_code,
            5.0,
            &profile,
            &opened,
        ));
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

        // 同日 10:30 买入后 11:30 试图卖出必须被 A 股 T+1 锁仓阻断
        let profile = default_market_profiles().pop().unwrap();
        let gates = default_custom_gates();
        let day_flip = "def generate_signals(bars, params):\n    return [0.9 if i % 2 == 1 else 0.0 for i in range(len(bars))]\n";
        let out = run_backtest(BacktestParams {
            symbol: "XSHG:510300",
            strategy_kind: "dividend_defense",
            code: day_flip,
            lookback: 10,
            stop_loss: 0.08,
            slippage_bps: 5.0,
            profile: &profile,
            gates: &gates,
            bars_input: Some(intra_bars),
            data_source: "synthetic_demo",
            signal_engine: "rust_native_fallback",
            precomputed_signals: None,
            lookahead_clean: true,
            sandbox_runtime_ms: 0,
            sandbox_error: "",
            trial_count: 1,
            library_curves: &[],
            identical_code_in_library: false,
        });
        assert_eq!(out.regime_stress.len(), 3);
        assert!(!out.corr_method.is_empty());
        assert!(out.timeframe_label.contains("衍生仿真"));
    }

    #[test]
    fn intraday_t_plus_one_actually_blocks_same_day_sell_with_explicit_signals() {
        let daily = synthetic_bars_for_symbol("XSHG:510300");
        let (_, intra_label) = build_intraday_bars_from_daily(&daily, "intraday_60m");
        assert!(intra_label.contains("日线衍生仿真"));
        // 构造 10 个交易日 × 4 根 60m K 线（共 40 根 >= 35 门槛），幅度均在 ±6%（不触发 10% 涨跌停）：
        // Day 1: 10.00 -> 10.00(买入) -> 10.60(同日试图卖出) -> 10.60
        // Day 2..10: 9.90(次日才允许卖出)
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
        short_sigs[0] = 0.95; // Day 1 10:30 产出买入信号 -> Day 1 11:30 开盘买入；11:30 产出 0.0 -> 14:00 试图同日卖出被 T+1 锁仓

        let mut prof_t1 = default_market_profiles().pop().unwrap();
        prof_t1.t_plus_one = true;
        let mut prof_t0 = prof_t1.clone();
        prof_t0.t_plus_one = false;
        let gates = default_custom_gates();

        let out_t1 = run_backtest(BacktestParams {
            symbol: "XSHG:510300",
            strategy_kind: "dividend_defense",
            code: "def generate_signals(bars, params):\n    return [0.0]*len(bars)\n",
            lookback: 5,
            stop_loss: 0.08,
            slippage_bps: 5.0,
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
            strategy_kind: "dividend_defense",
            code: "def generate_signals(bars, params):\n    return [0.0]*len(bars)\n",
            lookback: 5,
            stop_loss: 0.08,
            slippage_bps: 5.0,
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
        // T+0 同日 10.60 止盈约 +5.5%；T+1 锁仓被迫次日 9.90 离场约 -1.1%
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
        // Bar 10 单日大涨 +8%（10.0 -> 10.8），后续横盘在 10.8；仅在 Bar 10 收盘后发出买入信号不应吃进 Bar 10 的 +8% 涨幅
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
            strategy_kind: "dividend_defense",
            code: "def generate_signals(bars, params):\n    return [0.0]*len(bars)\n",
            lookback: 5,
            stop_loss: 0.08,
            slippage_bps: 5.0,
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

        // 3. S 级（稀有·过闸）+ 教学合成数据封顶铁律：data_source="synthetic_demo" 绝不可产出 SS/SSS！
        let rep_synthetic_s = evaluate_strategy_tier(TierEvalInput {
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
        assert_eq!(rep_synthetic_s.tier, "S");
        assert_eq!(rep_synthetic_s.next_tier, "SS");
        assert!(!rep_synthetic_s.is_real_data);
        assert!(
            rep_synthetic_s
                .missing_requirements
                .iter()
                .any(|m| m.contains("真实 SparkData 行情"))
        );

        // 4. SS 级（史诗·精英）与弱市超回撤拦截 SSS 校验
        let weak_bear_stress = vec![RegimeStressItem {
            regime: "弱势回调段".into(),
            bars: 85,
            strategy_return_pct: -4.2,
            benchmark_return_pct: -18.5,
            max_dd_pct: -8.4, // 超过 SSS 弱市 -7.5% 红线 -> 拦截在 SS！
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
        assert_eq!(rep_ss_blocked_bear.next_tier, "SSS");
        assert!(
            rep_ss_blocked_bear
                .missing_requirements
                .iter()
                .any(|m| m.contains("弱市回调段最大回撤"))
        );

        // 5. 实盘风格 A 股/宽基 ETF 序列校准：验证完整 run_backtest 引擎在含牛市、震荡、弱市熊市（回撤 >15%）的 520 交易日 A 股序列上，
        //    优秀低参防守趋势策略可真实客观跑通撮合扣费并分别达成 SS 史诗级与 SSS 传说级（证明阈值无数学死锁）！
        let profile = default_market_profiles().pop().unwrap();
        let gates = default_custom_gates();
        let mut cal_bars = Vec::with_capacity(520);
        let mut px = 4.000_f64;
        let mut day = chrono::NaiveDate::from_ymd_opt(2024, 1, 2).unwrap();
        for i in 0..520 {
            while matches!(day.weekday(), chrono::Weekday::Sat | chrono::Weekday::Sun) {
                day = day.succ_opt().unwrap();
            }
            // 构造真实风格 A 股/ETF 跨牛熊序列：包含深度弱市熊市段（i=60..115 累计下跌逾 18% 以触发弱市压力测试）与 45 日波段轮动周期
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
            strategy_kind: "cross_asset_momentum",
            code: ss_param_code,
            lookback: 8,
            stop_loss: 0.05,
            slippage_bps: 5.0,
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
            "6-param elite strategy should reach SS (and cap below SSS due to 6 params), got {} (missing: {:?}, sharpe={}, cagr={}, dd={}, dsr={}, corr={}, wf={})",
            out_ss.suggested_tier,
            out_ss.tier_report.missing_requirements,
            out_ss.oos_sharpe,
            out_ss.cagr_pct,
            out_ss.max_drawdown_pct,
            out_ss.dsr_prob,
            out_ss.corr_estimate,
            out_ss.wf_oos_min_sharpe
        );

        let out_sss = run_backtest(BacktestParams {
            symbol: "XSHG:510300",
            strategy_kind: "cross_asset_momentum",
            code: sss_param_code,
            lookback: 8,
            stop_loss: 0.05,
            slippage_bps: 5.0,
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
        assert_eq!(out_sss.tier_report.next_tier, "CROWN_SSS");
    }
}
