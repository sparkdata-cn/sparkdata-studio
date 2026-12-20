//! 统一内环风控执行策略引擎（`ActiveRiskPolicy`）：
//! 将风控中心档位、内置防线模块、6 道硬守卫开关、个人交易铁律及安全 DIY 规则
//! 编译为纯 Rust 确定性执行策略，统一供回测实验室、本地模拟盘与导出校验消费。

use crate::studio_models::{MarketProfile, RiskGearConfig, RiskModule, TradingConstitution};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub enum DiyCondition {
    /// 20 日年化波动率超过给定比例（如 `0.28` 表示 28%）
    Hv20Gt(f64),
    /// 账户峰值回撤深于给定负数百分比（如 `-8.0` 表示 -8%）
    DrawdownLte(f64),
    /// 账户单日涨跌幅深于给定负数百分比（如 `-3.0` 表示 -3%）
    DayLossLte(f64),
    /// 单只标的权重封顶（如 `20.0` 表示 20%）
    SingleCapLte(f64),
    /// 组合总敞口封顶（如 `60.0` 表示 60%）
    MaxExposureLte(f64),
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub enum DiyAction {
    /// 等比缩放目标权重（严格限制在 `[0.10, 0.95]`）
    ScaleWeight(f64),
    /// 冻结新开仓与加仓（允许风控减仓）
    BlockBuy,
    /// 触发清仓归零
    Clear,
    /// 将目标权重封顶至给定百分比（如 `20.0` 表示 20%）
    CapPct(f64),
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct CompiledDiyRule {
    pub id: String,
    pub name: String,
    pub condition: DiyCondition,
    pub action: DiyAction,
}

/// 实时编译的统一内环风控策略（绝无 `eval`，`enforce_live_lock` 永久锁定为 `true`）。
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ActiveRiskPolicy {
    pub gear_id: String,
    pub gear_name: String,
    /// 永久合规安全锁：禁止托管券商密码与裸奔直连自动下单，任何配置不可关闭
    pub enforce_live_lock: bool,
    /// `g1` + `rm_limit_st`：涨跌停封板与停牌拦截
    pub enforce_limit_suspension: bool,
    /// `g2` + `constitution.ban_st`：ST / 退市禁买拦截
    pub enforce_st_ban: bool,
    /// `g3` + `profile.t_plus_one`：A 股 T+1 锁仓校核
    pub enforce_t_plus_one: bool,
    /// `g4`：财报 PIT 公告日静默窗口禁买
    pub enforce_earnings_quiet: bool,
    /// `g5`：单日亏损达到阈值后冻结当日新开仓/加仓
    pub enforce_daily_loss_stop: bool,
    /// `g5` 对应的单日亏损阈值（负数百分比，如 `-3.0`）
    pub daily_stop_pct: f64,
    /// `g6`：单日双边换手预算上限
    pub enforce_turnover_budget: bool,
    /// `g6` 对应的单日最大双边换手占总资产比例（百分比，如 `50.0`）
    pub max_daily_turnover_pct: f64,
    /// `rm_single_cap`：启用单票仓位上限裁顶
    pub enforce_single_cap: bool,
    /// 生效单票上限（百分比，取档位与交易铁律更严格者）
    pub single_cap_pct: f64,
    /// 生效总敞口上限（百分比）
    pub max_exposure_pct: f64,
    /// 生效最多同时持仓只数
    pub max_holdings: usize,
    /// 生效三级峰值回撤熔断线（负数百分比：`l1 > l2 > l3`）
    pub l1_dd_pct: f64,
    pub l2_dd_pct: f64,
    pub l3_dd_pct: f64,
    /// 交易铁律单笔硬止损线（负数百分比，如 `-6.0`）
    pub single_trade_stop_pct: f64,
    /// `rm_hv_damp`：高波动率动态降仓
    pub hv20_damp_enabled: bool,
    pub hv20_threshold: f64,
    pub hv20_scale: f64,
    /// 白名单解析成功的 DIY 确定性风控规则
    pub diy_rules: Vec<CompiledDiyRule>,
    /// 无法结构化解析的自由文本防线（诚实标注为仅参考，绝不伪装拦截）
    pub advisory_only_rules: Vec<String>,
}

fn guard_is_on(hard_guards: &Value, id: &str, default_val: bool) -> bool {
    hard_guards
        .as_array()
        .and_then(|arr| arr.iter().find(|item| item["id"].as_str() == Some(id)))
        .and_then(|item| item["on"].as_bool())
        .unwrap_or(default_val)
}

fn extract_first_number(text: &str) -> Option<(f64, bool)> {
    let chars: Vec<char> = text.chars().collect();
    let mut i = 0usize;
    while i < chars.len() {
        let is_sign = (chars[i] == '-' || chars[i] == '+')
            && i + 1 < chars.len()
            && (chars[i + 1].is_ascii_digit() || chars[i + 1] == '.');
        if is_sign || chars[i].is_ascii_digit() {
            let start = i;
            if is_sign {
                i += 1;
            }
            let mut dot = false;
            while i < chars.len() {
                if chars[i].is_ascii_digit() {
                    i += 1;
                } else if chars[i] == '.' && !dot {
                    dot = true;
                    i += 1;
                } else {
                    break;
                }
            }
            let raw: String = chars[start..i].iter().collect();
            if let Ok(val) = raw.parse::<f64>()
                && val.is_finite()
            {
                let mut j = i;
                while j < chars.len() && chars[j].is_whitespace() {
                    j += 1;
                }
                let is_pct = j < chars.len() && chars[j] == '%';
                return Some((val, is_pct));
            }
        }
        i += 1;
    }
    None
}

fn parse_action_from_text(action_text: &str, action_label: &str) -> Option<DiyAction> {
    let combined = format!("{} {}", action_text.trim(), action_label.trim()).to_lowercase();
    if let Some(pos) = combined.find("scale_weight(") {
        let rest = &combined[pos + "scale_weight(".len()..];
        if let Some((num, is_pct)) = extract_first_number(rest) {
            let factor = if is_pct || num > 1.0 {
                num / 100.0
            } else {
                num
            };
            return Some(DiyAction::ScaleWeight(factor.clamp(0.10, 0.95)));
        }
    }
    if let Some(pos) = combined.find("cap(") {
        let rest = &combined[pos + "cap(".len()..];
        if let Some((num, _)) = extract_first_number(rest) {
            let pct = if num <= 1.0 && num > 0.0 {
                num * 100.0
            } else {
                num
            };
            return Some(DiyAction::CapPct(pct.clamp(5.0, 100.0)));
        }
    }
    if combined.contains("clear") || combined.contains("清仓") || combined.contains("归零") {
        return Some(DiyAction::Clear);
    }
    if combined.contains("block_buy")
        || combined.contains("禁买")
        || combined.contains("暂停开仓")
        || combined.contains("停机")
    {
        return Some(DiyAction::BlockBuy);
    }
    if combined.contains("减半") || combined.contains("降仓") || combined.contains("缩仓") {
        let factor = if combined.contains("减半") {
            0.50
        } else {
            0.65
        };
        return Some(DiyAction::ScaleWeight(factor));
    }
    None
}

fn parse_diy_rule(rm: &RiskModule) -> Option<CompiledDiyRule> {
    let expr = rm.condition_expr.trim();
    if expr.is_empty() {
        return None;
    }
    let (cond_part, explicit_action_part) = match expr.split_once("=>") {
        Some((c, a)) => (c.trim(), a.trim()),
        None => (expr, ""),
    };
    let lower = cond_part.to_lowercase();

    let (condition, default_action) = if lower.contains("hv20") || lower.contains("波动率") {
        let (num, is_pct) = extract_first_number(&lower)?;
        let thr = if is_pct || num > 1.5 {
            (num / 100.0).clamp(0.05, 1.5)
        } else {
            num.clamp(0.05, 1.5)
        };
        (DiyCondition::Hv20Gt(thr), DiyAction::ScaleWeight(0.65))
    } else if lower.contains("day_loss") || lower.contains("单日亏") || lower.contains("日亏")
    {
        let (num, _) = extract_first_number(&lower)?;
        let thr = -num.abs().clamp(0.5, 20.0);
        (DiyCondition::DayLossLte(thr), DiyAction::BlockBuy)
    } else if lower.contains("drawdown") || lower.contains("dd") || lower.contains("回撤") {
        let (num, _) = extract_first_number(&lower)?;
        let thr = -num.abs().clamp(1.0, 50.0);
        (DiyCondition::DrawdownLte(thr), DiyAction::ScaleWeight(0.50))
    } else if lower.contains("single_cap") || lower.contains("单票") || lower.contains("单标") {
        let (num, _) = extract_first_number(&lower)?;
        let pct = if num <= 1.0 && num > 0.0 {
            (num * 100.0).clamp(5.0, 100.0)
        } else {
            num.clamp(5.0, 100.0)
        };
        (DiyCondition::SingleCapLte(pct), DiyAction::CapPct(pct))
    } else if lower.contains("max_exposure") || lower.contains("总仓") || lower.contains("总敞口")
    {
        let (num, _) = extract_first_number(&lower)?;
        let pct = if num <= 1.0 && num > 0.0 {
            (num * 100.0).clamp(10.0, 100.0)
        } else {
            num.clamp(10.0, 100.0)
        };
        (DiyCondition::MaxExposureLte(pct), DiyAction::CapPct(pct))
    } else {
        return None;
    };

    let action = match condition {
        // 静态上限类 DIY 规则永久锁定为封顶语义，防止自由 action_label（如“超限降仓/清仓”）在低仓位时无条件误触发
        DiyCondition::SingleCapLte(pct) | DiyCondition::MaxExposureLte(pct) => {
            DiyAction::CapPct(pct)
        }
        _ => {
            parse_action_from_text(explicit_action_part, &rm.action_label).unwrap_or(default_action)
        }
    };

    Some(CompiledDiyRule {
        id: rm.id.clone(),
        name: rm.name.clone(),
        condition,
        action,
    })
}

impl ActiveRiskPolicy {
    pub fn compile(
        gear: &RiskGearConfig,
        modules: &[RiskModule],
        hard_guards: &Value,
        constitution: &TradingConstitution,
        profile: &MarketProfile,
    ) -> Self {
        let mod_enabled = |id: &str, default_val: bool| -> bool {
            modules
                .iter()
                .find(|m| m.id == id)
                .map(|m| m.enabled)
                .unwrap_or(default_val)
        };

        let g1 = guard_is_on(hard_guards, "g1", true);
        let g2 = guard_is_on(hard_guards, "g2", true);
        let g3 = guard_is_on(hard_guards, "g3", true);
        let g4 = guard_is_on(hard_guards, "g4", true);
        let g5 = guard_is_on(hard_guards, "g5", true);
        let g6 = guard_is_on(hard_guards, "g6", true);

        let rm_limit_st = mod_enabled("rm_limit_st", true);
        let rm_single_cap = mod_enabled("rm_single_cap", true);
        let rm_hv_damp = mod_enabled("rm_hv_damp", false);

        let mut hv20_threshold = 0.28_f64;
        let mut hv20_scale = 0.65_f64;
        if let Some(hv_mod) = modules.iter().find(|m| m.id == "rm_hv_damp")
            && let Some(parsed) = parse_diy_rule(hv_mod)
        {
            if let DiyCondition::Hv20Gt(thr) = parsed.condition {
                hv20_threshold = thr;
            }
            if let DiyAction::ScaleWeight(sc) = parsed.action {
                hv20_scale = sc;
            }
        }

        let daily_stop_pct = (match gear.id.as_str() {
            "conservative" => -2.0_f64,
            "aggressive" => -4.5_f64,
            _ => -3.0_f64,
        })
        .max((gear.l1_dd_pct * 0.5).clamp(-5.0, -1.5));

        let max_daily_turnover_pct = match gear.id.as_str() {
            "conservative" => 35.0,
            "aggressive" => 70.0,
            _ => 50.0,
        };

        let const_dd_limit = -constitution.max_drawdown_limit_pct.abs().clamp(1.0, 60.0);
        let l3_dd_pct = gear.l3_dd_pct.max(const_dd_limit);
        let l2_dd_pct = gear.l2_dd_pct.max(l3_dd_pct + 0.5).min(-0.5);
        let l1_dd_pct = gear.l1_dd_pct.max(l2_dd_pct + 0.5).min(-0.2);

        let mut single_cap_pct = (gear.single_cap_pct as f64)
            .min(constitution.single_position_cap_pct.clamp(5.0, 100.0));
        let mut max_exposure_pct = (gear.max_exposure_pct as f64).clamp(10.0, 100.0);

        let mut diy_rules = Vec::new();
        let mut advisory_only_rules = Vec::new();
        for rm in modules.iter().filter(|m| m.is_diy && m.enabled) {
            match parse_diy_rule(rm) {
                Some(rule) => {
                    match (&rule.condition, &rule.action) {
                        (DiyCondition::SingleCapLte(pct), _) => {
                            single_cap_pct = single_cap_pct.min(*pct);
                        }
                        (DiyCondition::MaxExposureLte(pct), _) => {
                            max_exposure_pct = max_exposure_pct.min(*pct);
                        }
                        _ => {}
                    }
                    diy_rules.push(rule);
                }
                None => {
                    advisory_only_rules.push(format!("{}（自由文本防线仅作参考）", rm.name));
                }
            }
        }

        Self {
            gear_id: gear.id.clone(),
            gear_name: gear.name.clone(),
            enforce_live_lock: true,
            enforce_limit_suspension: g1 || rm_limit_st,
            enforce_st_ban: g2 || constitution.ban_st,
            enforce_t_plus_one: g3 && profile.t_plus_one,
            enforce_earnings_quiet: g4,
            enforce_daily_loss_stop: g5,
            daily_stop_pct,
            enforce_turnover_budget: g6,
            max_daily_turnover_pct,
            enforce_single_cap: rm_single_cap,
            single_cap_pct,
            max_exposure_pct,
            max_holdings: constitution.max_holdings.clamp(1, 30),
            l1_dd_pct,
            l2_dd_pct,
            l3_dd_pct,
            single_trade_stop_pct: -constitution.single_trade_stop_pct.abs().clamp(1.0, 40.0),
            hv20_damp_enabled: rm_hv_damp,
            hv20_threshold,
            hv20_scale,
            diy_rules,
            advisory_only_rules,
        }
    }

    /// 评估当前峰值回撤对应的三级熔断状态（`L0_NORMAL` / `L1_HALVE` / `L2_NO_NEW` / `L3_CLEAR`）。
    pub fn circuit_breaker_level(&self, drawdown_pct: f64) -> &'static str {
        if drawdown_pct <= self.l3_dd_pct {
            "L3_CLEAR"
        } else if drawdown_pct <= self.l2_dd_pct {
            "L2_NO_NEW"
        } else if drawdown_pct <= self.l1_dd_pct {
            "L1_HALVE"
        } else {
            "L0_NORMAL"
        }
    }

    /// 计算经过波动率降仓、三级回撤熔断、单日损停机及 DIY 白名单规则裁顶后的目标权重比例（`0.0..=1.0`）与禁买标志。
    #[allow(clippy::too_many_arguments)]
    pub fn adjust_weight_ratio(
        &self,
        raw_ratio: f64,
        current_ratio: f64,
        hv20: Option<f64>,
        drawdown_pct: f64,
        day_return_pct: f64,
        is_earnings_window: bool,
        apply_single_cap: bool,
    ) -> (f64, bool, Vec<String>) {
        let mut w = raw_ratio.clamp(0.0, 1.0);
        let cur = current_ratio.clamp(0.0, 1.0);
        let mut block_new_buy = false;
        let mut hits: Vec<String> = Vec::new();

        if apply_single_cap && self.enforce_single_cap {
            let cap = (self.single_cap_pct / 100.0).clamp(0.05, 1.0);
            if w > cap {
                w = cap;
                hits.push(format!("单票上限({:.0}%)", self.single_cap_pct));
            }
        }

        if self.hv20_damp_enabled
            && let Some(vol) = hv20
            && vol > self.hv20_threshold
        {
            w *= self.hv20_scale;
            hits.push(format!(
                "高波降仓(hv20={:.1}%>{:.0}%×{:.2})",
                vol * 100.0,
                self.hv20_threshold * 100.0,
                self.hv20_scale
            ));
        }

        match self.circuit_breaker_level(drawdown_pct) {
            "L3_CLEAR" => {
                w = 0.0;
                block_new_buy = true;
                hits.push(format!("L3清仓熔断({:.1}%)", drawdown_pct));
            }
            "L2_NO_NEW" => {
                block_new_buy = true;
                if w > cur {
                    w = cur;
                }
                hits.push(format!("L2禁开新仓({:.1}%)", drawdown_pct));
            }
            "L1_HALVE" => {
                w *= 0.5;
                hits.push(format!("L1减半敞口({:.1}%)", drawdown_pct));
            }
            _ => {}
        }

        if self.enforce_daily_loss_stop && day_return_pct <= self.daily_stop_pct {
            block_new_buy = true;
            if w > cur {
                w = cur;
            }
            hits.push(format!(
                "单日损停机({:.2}%<={:.1}%)",
                day_return_pct, self.daily_stop_pct
            ));
        }

        if self.enforce_earnings_quiet && is_earnings_window {
            block_new_buy = true;
            if w > cur {
                w = cur;
            }
            hits.push("财报公告窗口静默".into());
        }

        for rule in &self.diy_rules {
            let triggered = match rule.condition {
                DiyCondition::Hv20Gt(thr) => hv20.is_some_and(|v| v > thr),
                DiyCondition::DrawdownLte(thr) => drawdown_pct <= thr,
                DiyCondition::DayLossLte(thr) => day_return_pct <= thr,
                DiyCondition::SingleCapLte(pct) => {
                    apply_single_cap && w > (pct / 100.0).clamp(0.05, 1.0)
                }
                DiyCondition::MaxExposureLte(pct) => w > (pct / 100.0).clamp(0.05, 1.0),
            };
            if !triggered {
                continue;
            }
            match rule.action {
                DiyAction::ScaleWeight(factor) => {
                    w *= factor;
                    hits.push(format!("DIY:{}×{:.2}", rule.name, factor));
                }
                DiyAction::BlockBuy => {
                    block_new_buy = true;
                    if w > cur {
                        w = cur;
                    }
                    hits.push(format!("DIY:{}(禁买)", rule.name));
                }
                DiyAction::Clear => {
                    w = 0.0;
                    block_new_buy = true;
                    hits.push(format!("DIY:{}(清仓)", rule.name));
                }
                DiyAction::CapPct(pct) => {
                    let cap = (pct / 100.0).clamp(0.05, 1.0);
                    if w > cap {
                        w = cap;
                        hits.push(format!("DIY:{}(封顶{:.0}%)", rule.name, pct));
                    }
                }
            }
        }

        if block_new_buy && w > cur {
            w = cur;
        }
        (w.clamp(0.0, 1.0), block_new_buy, hits)
    }

    /// 计算用于同日模拟盘调仓幂等判定的稳定配置指纹。
    pub fn fingerprint(&self) -> String {
        let raw = serde_json::to_string(self).unwrap_or_default();
        crate::data_store::hash(raw.as_bytes())
    }

    /// 导出结构化风控审计摘要（附加于回测与模拟盘响应体，诚实标注 `g4` 数据状态与 `advisory_only` DIY 防线）。
    pub fn to_audit_json(&self, has_financial_pit: bool, trigger_notes: &[String]) -> Value {
        let g4_status = if !self.enforce_earnings_quiet {
            "disabled"
        } else if has_financial_pit {
            "active"
        } else {
            "awaiting_financial_pit"
        };
        json!({
            "gear_id": self.gear_id,
            "gear_name": self.gear_name,
            "enforce_live_lock": true,
            "guards": {
                "g1_limit_suspension": self.enforce_limit_suspension,
                "g2_st_ban": self.enforce_st_ban,
                "g3_t_plus_one": self.enforce_t_plus_one,
                "g4_earnings_quiet": g4_status,
                "g5_daily_loss_stop_pct": if self.enforce_daily_loss_stop { Value::from(self.daily_stop_pct) } else { Value::Null },
                "g6_max_daily_turnover_pct": if self.enforce_turnover_budget { Value::from(self.max_daily_turnover_pct) } else { Value::Null },
            },
            "modules": {
                "single_cap_enabled": self.enforce_single_cap,
                "single_cap_pct": self.single_cap_pct,
                "max_exposure_pct": self.max_exposure_pct,
                "max_holdings": self.max_holdings,
                "hv20_damp_enabled": self.hv20_damp_enabled,
                "hv20_threshold_pct": (self.hv20_threshold * 100.0).round(),
                "hv20_scale": self.hv20_scale,
                "single_trade_stop_pct": self.single_trade_stop_pct,
                "l1_dd_pct": self.l1_dd_pct,
                "l2_dd_pct": self.l2_dd_pct,
                "l3_dd_pct": self.l3_dd_pct,
                "compiled_diy_rules": self.diy_rules.len(),
                "advisory_only_rules": self.advisory_only_rules,
            },
            "trigger_notes": trigger_notes,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::studio_models::{default_market_profiles, default_risk_gears, default_risk_modules};

    #[test]
    fn compiles_hv20_diy_rules_and_keeps_live_lock_immutable() {
        let gear = &default_risk_gears()[1];
        let mut mods = default_risk_modules();
        // 即使强行把 rm_live_lock 设为 false，策略引擎也必须强制锁定 true
        mods[0].enabled = false;
        // 开启高波动率动态降仓
        mods[3].enabled = true;
        mods.push(RiskModule {
            id: "rm_diy_1".into(),
            name: "严控总敞口".into(),
            category: "DIY 自建防线".into(),
            condition_expr: "max_exposure <= 50%".into(),
            action_label: "封顶".into(),
            enabled: true,
            locked: false,
            is_diy: true,
            summary: String::new(),
        });
        mods.push(RiskModule {
            id: "rm_diy_2".into(),
            name: "情绪备注".into(),
            category: "DIY 自建防线".into(),
            condition_expr: "周五下午不要乱追热点".into(),
            action_label: "提醒".into(),
            enabled: true,
            locked: false,
            is_diy: true,
            summary: String::new(),
        });
        let guards = json!([
            {"id": "g1", "on": true},
            {"id": "g2", "on": true},
            {"id": "g3", "on": true},
            {"id": "g4", "on": true},
            {"id": "g5", "on": true},
            {"id": "g6", "on": true},
        ]);
        let policy = ActiveRiskPolicy::compile(
            gear,
            &mods,
            &guards,
            &TradingConstitution::default(),
            &default_market_profiles()[0],
        );
        assert!(policy.enforce_live_lock);
        assert!(policy.hv20_damp_enabled);
        assert!((policy.max_exposure_pct - 50.0).abs() < 1e-6);
        assert_eq!(policy.diy_rules.len(), 1);
        assert_eq!(policy.advisory_only_rules.len(), 1);

        let (w_high_vol, _, hits) =
            policy.adjust_weight_ratio(0.6, 0.0, Some(0.36), 0.0, 0.0, false, false);
        assert!(
            (w_high_vol - 0.39).abs() < 0.01,
            "expected 0.6*0.65=0.39, got {w_high_vol}"
        );
        assert!(hits.iter().any(|h| h.contains("高波降仓")));

        let (w_capped, _, _) =
            policy.adjust_weight_ratio(1.0, 0.0, Some(0.36), 0.0, 0.0, false, false);
        assert!(
            (w_capped - 0.50).abs() < 0.01,
            "expected max_exposure 50% cap, got {w_capped}"
        );

        // g4 财报静默窗口禁新买但不强清既有持仓
        let (w_quiet, blocked, _) =
            policy.adjust_weight_ratio(0.8, 0.2, Some(0.15), 0.0, 0.0, true, false);
        assert!(blocked);
        assert!((w_quiet - 0.2).abs() < 1e-6);

        // g5 单日损停机冻结新开仓
        let (w_day_stop, blocked2, _) =
            policy.adjust_weight_ratio(0.8, 0.1, Some(0.15), -2.0, -3.5, false, false);
        assert!(blocked2);
        assert!((w_day_stop - 0.1).abs() < 1e-6);
    }

    #[test]
    fn static_cap_diy_rules_never_misfire_under_cap_even_with_action_label_keywords() {
        let gear = &default_risk_gears()[1];
        let mut mods = default_risk_modules();
        mods.push(RiskModule {
            id: "rm_diy_exp_scale".into(),
            name: "总仓封顶防线".into(),
            category: "DIY 自建防线".into(),
            condition_expr: "max_exposure <= 50%".into(),
            action_label: "超限降仓".into(),
            enabled: true,
            locked: false,
            is_diy: true,
            summary: String::new(),
        });
        mods.push(RiskModule {
            id: "rm_diy_single_clear".into(),
            name: "单票封顶防线".into(),
            category: "DIY 自建防线".into(),
            condition_expr: "single_cap <= 30%".into(),
            action_label: "超限清仓".into(),
            enabled: true,
            locked: false,
            is_diy: true,
            summary: String::new(),
        });
        let guards = json!([
            {"id": "g1", "on": true},
            {"id": "g2", "on": true},
            {"id": "g3", "on": true},
            {"id": "g4", "on": false},
            {"id": "g5", "on": true},
            {"id": "g6", "on": true},
        ]);
        let policy = ActiveRiskPolicy::compile(
            gear,
            &mods,
            &guards,
            &TradingConstitution::default(),
            &default_market_profiles()[0],
        );

        // 低仓位（0.20 <= 0.30 <= 0.50）绝不能被自由文案“超限降仓/超限清仓”误缩仓或清零，且不应记录误命中
        let (w_low, blocked_low, hits_low) =
            policy.adjust_weight_ratio(0.20, 0.0, Some(0.15), 0.0, 0.0, false, false);
        assert!(!blocked_low);
        assert!(
            (w_low - 0.20).abs() < 1e-6,
            "expected untouched 0.20, got {w_low}"
        );
        assert!(hits_low.is_empty(), "expected 0 hits, got {hits_low:?}");

        let (w_low_single, blocked_single, hits_single) =
            policy.adjust_weight_ratio(0.20, 0.0, Some(0.15), 0.0, 0.0, false, true);
        assert!(!blocked_single);
        assert!(
            (w_low_single - 0.20).abs() < 1e-6,
            "expected untouched 0.20 with apply_single_cap, got {w_low_single}"
        );
        assert!(
            hits_single.is_empty(),
            "expected 0 hits under single cap, got {hits_single:?}"
        );

        // 超限时准确封顶至 50%（而非降仓 65% 或清零）
        let (w_over, blocked_over, hits_over) =
            policy.adjust_weight_ratio(0.80, 0.0, Some(0.15), 0.0, 0.0, false, false);
        assert!(!blocked_over);
        assert!(
            (w_over - 0.50).abs() < 1e-6,
            "expected exact 0.50 cap, got {w_over}"
        );
        assert!(hits_over.iter().any(|h| h.contains("封顶50%")));
    }
}
