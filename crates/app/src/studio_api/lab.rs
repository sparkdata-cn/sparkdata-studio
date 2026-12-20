use super::*;
use std::collections::HashMap;

#[derive(Deserialize)]
pub(super) struct AstCheckReq {
    code: String,
}

pub(super) async fn post_ast_check(Json(req): Json<AstCheckReq>) -> Result<Json<Value>, AppError> {
    let res = studio_sandbox::inspect_python_strategy(&req.code);
    Ok(Json(serde_json::to_value(res).map_err(|_| failure())?))
}

#[derive(Deserialize)]
pub(super) struct BacktestReq {
    #[serde(default)]
    symbol: String,
    #[serde(default = "default_kind")]
    strategy_kind: String,
    code: String,
    #[serde(default = "default_lb")]
    lookback: usize,
    #[serde(default = "default_sl")]
    stop_loss: f64,
    #[serde(default = "default_slip")]
    slippage_bps: f64,
    #[serde(default)]
    initial_capital: Option<f64>,
    #[serde(default)]
    gates: Vec<CustomGateSpec>,
    #[serde(default = "default_trial_count")]
    #[allow(dead_code)]
    trial_count: usize,
    #[serde(default)]
    data_modules: Vec<String>,
    #[serde(default)]
    timeframe: String,
    #[serde(default)]
    stress_preset: String,
    #[serde(default)]
    start_date: String,
    #[serde(default)]
    end_date: String,
}
pub(super) fn default_kind() -> String {
    "cross_asset_momentum".into()
}
pub(super) fn default_lb() -> usize {
    20
}
pub(super) fn default_sl() -> f64 {
    0.08
}
pub(super) fn default_slip() -> f64 {
    5.0
}
pub(super) fn default_trial_count() -> usize {
    1
}

/// 构造服务端回测多重假设检验账本的规范化维度键：`(排序去重标的集)|(时间周期)`。
pub(super) fn build_trial_scope_key(symbols: &[String], timeframe: &str) -> String {
    let mut sorted: Vec<String> = symbols
        .iter()
        .map(|s| crate::ashare_rules::normalize_ashare_symbol(s))
        .collect();
    sorted.sort();
    sorted.dedup();
    let tf = if timeframe.trim().is_empty() {
        "daily"
    } else {
        timeframe.trim()
    };
    format!("{}|{}", sorted.join(","), tf)
}

/// 原子递增服务端 `strategy_trial_ledger` 试错次数并返回最新累计值（彻底杜绝客户端写死 `trial_count=1` 虚增 DSR）。
pub(super) fn increment_trial_count_in_db(
    db: &Connection,
    scope_key: &str,
) -> Result<usize, AppError> {
    let ts = now_iso();
    db.execute(
        "INSERT INTO strategy_trial_ledger(scope_key, trial_count, updated_at)
         VALUES(?1, 1, ?2)
         ON CONFLICT(scope_key) DO UPDATE SET trial_count = trial_count + 1, updated_at = excluded.updated_at",
        params![scope_key, ts],
    )
    .map_err(|_| failure())?;
    let cnt: i64 = db
        .query_row(
            "SELECT trial_count FROM strategy_trial_ledger WHERE scope_key=?1",
            params![scope_key],
            |r| r.get(0),
        )
        .unwrap_or(1);
    Ok(cnt.max(1) as usize)
}

pub(super) fn lookup_symbol_name_in_db(db: &Connection, sym: &str) -> String {
    load_symbol_pool(db)
        .ok()
        .and_then(|pool| pool.into_iter().find(|p| p.symbol == sym).map(|p| p.name))
        .or_else(|| {
            BUILTIN_CN_SYMBOLS
                .iter()
                .find(|(s, _, _, _)| *s == sym)
                .map(|(_, n, _, _)| (*n).to_owned())
        })
        .unwrap_or_else(|| sym.to_owned())
}

pub(super) fn resolve_lab_symbol(raw: &str) -> String {
    if raw.trim().is_empty() {
        crate::ashare_rules::DEFAULT_PUBLIC_PREVIEW_SYMBOL.to_owned()
    } else {
        normalize_symbol(raw)
    }
}

pub(super) async fn post_backtest(
    State(state): State<AppState>,
    Json(req): Json<BacktestReq>,
) -> Result<Json<Value>, AppError> {
    let sym = resolve_lab_symbol(&req.symbol);
    let code_trim = req.code.trim().to_owned();
    let scope_key = build_trial_scope_key(std::slice::from_ref(&sym), &req.timeframe);
    let market_cfg = state.config.has_market_auth();
    let (
        profile,
        constitution,
        risk_policy,
        sym_name,
        server_trial_count,
        library_curves,
        identical_code_in_library,
        unlocked_mods,
    ) = store_of(&state)
        .run({
            let sym_q = sym.clone();
            let code_kv = code_trim.clone();
            move |db| {
                ensure_seeded(db)?;
                let prof = active_profile(db)?;
                let constitution = load_constitution_in_db(db)?;
                let risk_policy = load_active_risk_policy_in_db(db)?;
                let sym_name = lookup_symbol_name_in_db(db, &sym_q);
                let trial_cnt = increment_trial_count_in_db(db, &scope_key)?;
                let unlocked = load_unlocked_hub_modules(db, market_cfg)?;
                if !code_kv.is_empty() {
                    let _ = set_kv(db, &format!("last_bt_code:{scope_key}"), &json!(code_kv));
                }
                let cards: Vec<StrategyCard> = load_json_rows(
                    db,
                    "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
                )?;
                let mut curves = Vec::new();
                let mut identical = false;
                for c in cards.into_iter().filter(|c| c.status == "ACTIVE") {
                    if !code_trim.is_empty() && c.code.trim() == code_trim {
                        identical = true;
                    }
                    if c.spark_points.len() >= 4 {
                        curves.push(c.spark_points);
                    }
                }
                Ok((
                    prof,
                    constitution,
                    risk_policy,
                    sym_name,
                    trial_cnt,
                    curves,
                    identical,
                    unlocked,
                ))
            }
        })
        .await?;

    let mut gates = if req.gates.is_empty() {
        default_custom_gates()
    } else {
        req.gates
    };
    // 强制锁死 AST 安全闸门永远存在且启用，并约束总闸门数上限 <= 10、至少 2 道闭合闸门
    if !gates.iter().any(|g| g.metric == "ast") {
        gates.insert(0, default_custom_gates().remove(0));
    }
    gates.truncate(10);
    for g in &mut gates {
        if g.metric == "ast" {
            g.enabled = true;
            g.locked = true;
        }
    }
    let closed_cnt = gates.iter().filter(|g| g.enabled || g.locked).count();
    if closed_cnt < 2 {
        return Err(AppError::bad(
            "too_few_active_gates",
            "策略闯关至少须保留 2 道闭合闸门（含 AST 安全沙箱），请先关闭至少 1 道敞开的闸门或恢复默认",
        ));
    }

    let (real_bars, data_source, bar_upgrade_err) =
        fetch_symbol_daily_bars_checked(&state, &sym, 900, 60).await;
    if let Some(ref err) = bar_upgrade_err
        && err.is_blocking_auth_or_quota_error()
    {
        return Err(err.clone());
    }
    let raw_daily = real_bars
        .clone()
        .unwrap_or_else(|| studio_backtest::synthetic_bars_for_symbol(&sym));
    let (sliced_daily, window_label) = studio_backtest::slice_bars_by_window(
        raw_daily,
        &req.stress_preset,
        &req.start_date,
        &req.end_date,
    );
    let (mut bars_for_exec, tf_label) =
        studio_backtest::build_intraday_bars_from_daily(&sliced_daily, &req.timeframe);
    let is_intraday_derived = matches!(req.timeframe.as_str(), "intraday_60m" | "intraday_30m");
    let eff_data_source = if data_source == "synthetic_demo" {
        "synthetic_demo"
    } else if is_intraday_derived {
        match data_source {
            "sparkdata_authenticated" => "sparkdata_daily_derived_intraday",
            "local_byod" => "local_byod_derived_intraday",
            _ => "public_preview_derived_intraday",
        }
    } else {
        data_source
    };
    let modules_used = if req.data_modules.is_empty() {
        vec!["basic".to_owned()]
    } else {
        req.data_modules
    };
    let (val_pit_bars, fin_pit_bars) =
        enrich_bars_with_live_pit_factors_checked(&state, &sym, &mut bars_for_exec, &modules_used)
            .await?;
    // 检查是否显式勾选了未开通的付费数据模块，或免登试查命中非白名单标的（保留 200 诚实结果并附带结构化引导弹窗）
    let locked_paid_mod = modules_used.iter().find(|m| {
        crate::market_auth::PAID_MODULE_WHITELIST.contains(&m.as_str())
            && (!market_cfg
                || unlocked_mods
                    .as_ref()
                    .is_some_and(|u| !u.iter().any(|x| x == *m)))
    });
    let backtest_upgrade_prompt = if let Some(mod_code) = locked_paid_mod {
        let mod_zh = crate::catalog_sync::module_name_zh(mod_code).unwrap_or(mod_code);
        if market_cfg {
            Some(crate::market_auth::build_upgrade_prompt(
                "module_not_subscribed",
                &state.config.market_base,
                Some(mod_code),
                None,
                None,
            ))
        } else {
            let mut up = crate::market_auth::build_upgrade_prompt(
                "not_in_free_pool",
                &state.config.market_base,
                None,
                None,
                Some(&format!(
                    "当前策略勾选了付费数据模块「{mod_zh}」。请先免费一键登录 SparkData 账号同步已订阅模块，或在官网按需开通后切回继续回测。"
                )),
            );
            up["missing_module"] = json!(mod_code);
            up["missing_module_name"] = json!(mod_zh);
            up["upgrade_url"] = json!(crate::market_auth::build_plans_url_for_module(
                &state.config.market_base,
                Some(mod_code),
            ));
            Some(up)
        }
    } else {
        bar_upgrade_err.and_then(|e| e.upgrade_prompt)
    };
    let bars_json = serde_json::to_value(&bars_for_exec).unwrap_or(Value::Array(vec![]));
    let params_json = json!({
        "lookback": req.lookback,
        "stop_loss": req.stop_loss,
        "context": {
            "symbol": sym,
            "data_source": eff_data_source,
            "timeframe": tf_label,
            "window": window_label,
            "data_modules": modules_used,
            "factor_snapshot": {
                "mode": if val_pit_bars > 0 || fin_pit_bars > 0 {
                    "live_pit_injected"
                } else if modules_used.len() > 1 {
                    "multi_module"
                } else {
                    "price_volume_only"
                },
                "valuation_pit_bars": val_pit_bars,
                "financial_pit_bars": fin_pit_bars
            }
        }
    });

    // 在隔离 Python 沙箱子进程中真实执行用户/AI 策略代码，并做因果无未来函数差分检测（零静默降级）
    let py_exec = if req.code.trim().is_empty() {
        studio_sandbox::PythonExecOutcome {
            signal_engine: "native_archetype_preview".into(),
            signals: None,
            lookahead_clean: true,
            runtime_ms: 0,
            error: String::new(),
        }
    } else {
        studio_sandbox::execute_python_signals(&req.code, &bars_json, &params_json).await
    };

    let eff_capital = req
        .initial_capital
        .filter(|v| v.is_finite() && *v >= 1_000.0)
        .unwrap_or(constitution.capital_yuan);
    let ban_reason =
        crate::ashare_rules::check_constitution_entry_ban(&sym, &sym_name, &constitution).or_else(
            || {
                crate::ashare_rules::check_constitution_bar_filters_with_source(
                    &sym,
                    &sym_name,
                    &bars_for_exec,
                    eff_data_source,
                    true,
                    &constitution,
                )
            },
        );

    let has_fin_pit = bars_for_exec
        .iter()
        .any(|b| b.roe_pit.is_some() || b.rev_yoy_pit.is_some());
    let mut out = studio_backtest::run_backtest_with_policy(
        studio_backtest::BacktestParams {
            symbol: &sym,
            symbol_name: &sym_name,
            strategy_kind: &req.strategy_kind,
            code: &req.code,
            lookback: req.lookback,
            stop_loss: req.stop_loss,
            slippage_bps: req.slippage_bps,
            initial_capital: eff_capital,
            entry_ban_reason: ban_reason.as_deref(),
            profile: &profile,
            gates: &gates,
            bars_input: Some(bars_for_exec),
            data_source: eff_data_source,
            signal_engine: &py_exec.signal_engine,
            precomputed_signals: py_exec.signals,
            lookahead_clean: py_exec.lookahead_clean,
            sandbox_runtime_ms: py_exec.runtime_ms,
            sandbox_error: &py_exec.error,
            trial_count: server_trial_count,
            library_curves: &library_curves,
            identical_code_in_library,
        },
        Some(&constitution),
        Some(&risk_policy),
    );
    out.window_label = window_label;
    out.timeframe_label = tf_label;
    let mut val = serde_json::to_value(&out).map_err(|_| failure())?;
    val["effective_portfolio_cap_pct"] = json!(risk_policy.single_cap_pct);
    val["risk_policy_applied"] = risk_policy.to_audit_json(has_fin_pit, &[]);
    if let Some(up) = backtest_upgrade_prompt {
        val["upgrade_prompt"] = up;
    }
    let val_save = val.clone();
    let run_id = format!("bt_{}", &Uuid::new_v4().simple().to_string()[..8]);
    store_of(&state)
        .run(move |db| {
            let s = serde_json::to_string(&val_save).map_err(|_| failure())?;
            db.execute(
                "INSERT INTO backtest_runs(id,strategy_id,symbol,result_json,created_at) VALUES(?1,'lab',?2,?3,?4)",
                params![run_id, sym, s, now_iso()],
            )
            .map_err(|_| failure())?;
            Ok(())
        })
        .await?;
    Ok(Json(val))
}

#[derive(Deserialize)]
pub(super) struct LabEvolveReq {
    #[serde(default = "default_trial_count")]
    round: usize,
    #[serde(default = "default_max_rounds")]
    max_rounds: usize,
    #[serde(default)]
    symbol: String,
    #[serde(default)]
    prompt_dna: String,
    #[serde(default)]
    user_instruction: String,
    #[serde(default)]
    current_code: String,
    #[serde(default = "default_kind")]
    strategy_kind: String,
    #[serde(default)]
    data_modules: Vec<String>,
    #[serde(default = "default_orch_mode")]
    orch_mode: String,
    #[serde(default = "default_writer_name")]
    writer_model: String,
    #[serde(default = "default_reviewer_name")]
    reviewer_model: String,
    #[serde(default)]
    optimizer_model: String,
    #[serde(default)]
    prev_outcome: Option<Value>,
    #[serde(default)]
    timeframe: String,
    #[serde(default)]
    skip_trial_increment: bool,
}
pub(super) fn default_max_rounds() -> usize {
    3
}
pub(super) fn default_orch_mode() -> String {
    "multi".into()
}
pub(super) fn default_writer_name() -> String {
    String::new()
}
pub(super) fn default_reviewer_name() -> String {
    String::new()
}

/// 离线透明示范改写器（无 LLM Key 时真实生成不同参数与过滤逻辑的可运行 Python 源码，绝不重复运行同一段死代码）。
pub(super) fn offline_evolve_strategy(
    round: usize,
    strategy_kind: &str,
    data_modules: &[String],
    prev_outcome: Option<&Value>,
    current_code: &str,
) -> (String, String, usize, f64, String) {
    let mod_str = if data_modules.is_empty() {
        "基础行情".to_owned()
    } else {
        data_modules
            .iter()
            .map(|c| official_module_name(c))
            .collect::<Vec<_>>()
            .join(" · ")
    };

    let mut failed_dd = false;
    let mut failed_sharpe_or_cagr = false;
    let mut failed_corr = false;
    let mut failed_dsr = false;
    let mut sandbox_err = String::new();
    if let Some(prev) = prev_outcome {
        sandbox_err = prev["sandbox_error"].as_str().unwrap_or("").to_owned();
        if let Some(gates) = prev["gate_results"].as_array() {
            for g in gates {
                if g["passed"].as_bool() == Some(false) {
                    let id = g["id"].as_str().unwrap_or("");
                    let name = g["name"].as_str().unwrap_or("");
                    if id.contains("dd") || name.contains("回撤") {
                        failed_dd = true;
                    }
                    if id.contains("sharpe")
                        || id.contains("slip")
                        || name.contains("夏普")
                        || name.contains("收益")
                    {
                        failed_sharpe_or_cagr = true;
                    }
                    if id.contains("corr") || name.contains("相关") {
                        failed_corr = true;
                    }
                    if id.contains("dsr") || name.contains("过拟合") {
                        failed_dsr = true;
                    }
                }
            }
        }
    }

    // 第 1 轮若用户/积木已生成合法源码且无历史失败报错，优先保留其核心骨架并做规范化验证
    if round <= 1
        && prev_outcome.is_none()
        && studio_sandbox::inspect_python_strategy(current_code).passed
        && current_code.contains("return ")
        && !current_code.contains("return \"HOLD\"")
    {
        return (
            format!(
                "R1 初始实测：按当前积木/基因源码在隔离 Python 沙箱执行验证（绑定原料：{mod_str}）"
            ),
            current_code.to_owned(),
            20,
            0.08,
            strategy_kind.to_owned(),
        );
    }

    let variant = if !sandbox_err.is_empty() {
        2
    } else if failed_dd || round == 2 {
        1
    } else if failed_corr || failed_dsr || round == 3 {
        2
    } else if failed_sharpe_or_cagr || round == 4 {
        3
    } else {
        (round % 3) + 1
    };

    match variant {
        1 => (
            format!(
                "R{round} 离线推演假说：针对回撤与波动压力，加入 40 日趋势守护与 18% 波动率倒数定权，收紧止损至 6%（绑定：{mod_str}）"
            ),
            format!(
                r#"# SparkData Studio 隔离沙箱确定性策略（R{round} · 趋势守护 + 波动率倒数定权）
import math
from statistics import mean, stdev

def generate_signals(bars, params):
    """基于 {mod_str}：40日趋势过滤 + 目标波动率定权 + 严格回撤止损（纯技术演示，非投资建议）"""
    lookback = int(params.get("lookback", 16))
    stop_loss = float(params.get("stop_loss", 0.06))
    ma_guard = max(24, lookback * 2)
    signals = []
    peak = 0.0
    for i in range(len(bars)):
        px = bars[i]["close"]
        if px > peak:
            peak = px
        if i < ma_guard:
            signals.append(0.35)
            continue
        win = [bars[j]["close"] for j in range(i - ma_guard + 1, i + 1)]
        ma_slow = mean(win)
        short_win = win[-lookback:]
        rets = [short_win[k] / short_win[k - 1] - 1.0 for k in range(1, len(short_win)) if short_win[k - 1] > 0]
        vol = stdev(rets) * math.sqrt(244.0) if len(rets) > 2 else 0.16
        dd = (px / peak - 1.0) if peak > 0 else 0.0
        if dd < -stop_loss * 1.4:
            signals.append(0.10)
            peak = px
        elif px >= ma_slow:
            w = min(0.88, max(0.35, round(0.18 / max(vol, 0.10), 2)))
            signals.append(w)
        else:
            signals.append(0.20)
    return signals
"#
            ),
            16,
            0.06,
            "dividend_defense".into(),
        ),
        2 => (
            format!(
                "R{round} 离线推演假说：精简自由参数至 2 个提升 DSR 防过拟合置信度，采用 15/45 双均线自适应防守（绑定：{mod_str}）"
            ),
            format!(
                r#"# SparkData Studio 隔离沙箱确定性策略（R{round} · 极简低参数防过拟合版）
from statistics import mean

def generate_signals(bars, params):
    """基于 {mod_str}：精简双参数趋势择时，压低过拟合风险与换手摩擦（纯技术演示，非投资建议）"""
    lookback = int(params.get("lookback", 15))
    stop_loss = float(params.get("stop_loss", 0.06))
    slow_win = max(30, lookback * 3)
    signals = []
    for i in range(len(bars)):
        if i < slow_win:
            signals.append(0.45)
            continue
        fast = mean(bars[j]["close"] for j in range(i - lookback + 1, i + 1))
        slow = mean(bars[j]["close"] for j in range(i - slow_win + 1, i + 1))
        px = bars[i]["close"]
        if fast >= slow and px >= slow:
            signals.append(0.85)
        elif px < slow * (1.0 - stop_loss):
            signals.append(0.0)
        else:
            signals.append(0.30)
    return signals
"#
            ),
            15,
            0.06,
            "dividend_defense".into(),
        ),
        _ => (
            format!(
                "R{round} 离线推演假说：增强样本外夏普，结合 12 日动量斜率与 50 日多头滤网分档建仓（绑定：{mod_str}）"
            ),
            format!(
                r#"# SparkData Studio 隔离沙箱确定性策略（R{round} · 动量斜率 + 多头滤网）
import math
from statistics import mean, stdev

def generate_signals(bars, params):
    """基于 {mod_str}：中期多头过滤 + 短期动量分档定仓（纯技术演示，非投资建议）"""
    lookback = int(params.get("lookback", 12))
    stop_loss = float(params.get("stop_loss", 0.05))
    signals = []
    for i in range(len(bars)):
        if i < 50:
            signals.append(0.30)
            continue
        m50 = mean(bars[j]["close"] for j in range(i - 49, i + 1))
        px = bars[i]["close"]
        mom = px / bars[i - lookback]["close"] - 1.0 if bars[i - lookback]["close"] > 0 else 0.0
        rets = [bars[k]["close"] / bars[k - 1]["close"] - 1.0 for k in range(i - lookback + 1, i + 1) if bars[k - 1]["close"] > 0]
        vol = stdev(rets) * math.sqrt(244.0) if len(rets) > 2 else 0.15
        if px >= m50 and mom > 0.008:
            signals.append(min(0.92, round(0.17 / max(vol, 0.09), 2)))
        elif mom < -stop_loss:
            signals.append(0.0)
        elif px >= m50:
            signals.append(0.50)
        else:
            signals.append(0.15)
    return signals
"#
            ),
            12,
            0.05,
            "cross_asset_momentum".into(),
        ),
    }
}

#[derive(Clone)]
pub(super) struct LabProgressSink {
    pub store: std::sync::Arc<Store>,
    pub job_state: std::sync::Arc<tokio::sync::Mutex<Value>>,
    pub cancel_flag: std::sync::Arc<std::sync::atomic::AtomicBool>,
}

impl LabProgressSink {
    pub async fn report(&self, status_line: String, review_trace: &[Value]) {
        if self.cancel_flag.load(std::sync::atomic::Ordering::SeqCst) {
            return;
        }
        let snap = {
            let mut guard = self.job_state.lock().await;
            if let Some(obj) = guard.as_object_mut() {
                obj.insert("status_line".into(), json!(status_line));
                obj.insert("review_trace".into(), Value::Array(review_trace.to_vec()));
                obj.insert("updated_at".into(), json!(now_iso()));
            }
            guard.clone()
        };
        let _ = self
            .store
            .run(move |db| save_bounded_job_guarded_in_db(db, &snap, false))
            .await;
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(super) struct NormalizedRedReview {
    pub approved: bool,
    pub severity: &'static str, // "none" | "advisory" | "blocker"
    pub issues: Vec<String>,
    pub fix_suggestion: String,
    pub notes: String,
    pub degraded: bool,
}

fn is_lab_cancelled(flag: &Option<std::sync::Arc<std::sync::atomic::AtomicBool>>) -> bool {
    flag.as_ref()
        .is_some_and(|f| f.load(std::sync::atomic::Ordering::SeqCst))
}

pub(super) fn lab_writer_timeout_secs(model_id: &str) -> u64 {
    if studio_llm::is_thinking_model(model_id) {
        75
    } else {
        45
    }
}

pub(super) fn lab_reviewer_timeout_secs(model_id: &str) -> u64 {
    if studio_llm::is_thinking_model(model_id) {
        40
    } else {
        20
    }
}

/// 红队审查 JSON 响应归一化（分级熔断硬契约）：
/// - `approved == true` → 归一化 `severity = "none"`；
/// - `approved == false` → 仅显式 `"blocker"` 判为硬熔断，其余缺省或非标值一律归一化为 `"advisory"`；
/// - 非标 JSON / 超时降级 → `degraded = true, severity = "advisory"`，绝不误判 `"blocker"` 错杀正常流程；
/// - 全部文本字段强制经 `sanitize_neutral_research_text` 清洗。
pub(super) fn normalize_red_review_response(
    raw: Option<&Value>,
    err_msg: Option<&str>,
    reviewer_label: &str,
) -> NormalizedRedReview {
    let Some(rv) = raw else {
        let reason = studio_llm::sanitize_neutral_research_text(
            err_msg.unwrap_or("红队模型本次响应超时或未返回标准结构"),
        );
        return NormalizedRedReview {
            approved: false,
            severity: "advisory",
            issues: Vec::new(),
            fix_suggestion: String::new(),
            notes: format!(
                "红队（{reviewer_label}）本次未返回标准审查结论（{reason}），已按软建议放行交由 6 关真回测客观终裁"
            ),
            degraded: true,
        };
    };

    let raw_sev = rv["severity"].as_str().unwrap_or("").trim();
    let approved = rv["approved"]
        .as_bool()
        .unwrap_or(!raw_sev.eq_ignore_ascii_case("blocker"));
    let severity = if approved {
        "none"
    } else if raw_sev.eq_ignore_ascii_case("blocker") {
        "blocker"
    } else {
        "advisory"
    };
    let issues: Vec<String> = rv["issues"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .map(|s| studio_llm::sanitize_neutral_research_text(s.trim()))
        .filter(|s| !s.is_empty())
        .take(6)
        .collect();
    let fix_suggestion = studio_llm::sanitize_neutral_research_text(
        rv["fix_suggestion"].as_str().unwrap_or("").trim(),
    );
    let raw_notes = rv["notes"].as_str().unwrap_or("").trim();
    let notes = if raw_notes.is_empty() {
        if approved {
            "红队已完成因果边界、沙箱安全与交易铁律复核，准予放行".into()
        } else if severity == "blocker" {
            "红队发现触及未来函数、安全白名单或交易铁律的硬性违规，予以拦截".into()
        } else {
            "红队提出参数与稳健性改进建议，建议优化后交由 6 关真回测校验".into()
        }
    } else {
        studio_llm::sanitize_neutral_research_text(raw_notes)
    };
    NormalizedRedReview {
        approved,
        severity,
        issues,
        fix_suggestion,
        notes,
        degraded: false,
    }
}

/// M1 真闭环研发核心：支持同步单步（`max_inner_review_rounds = 1`）与异步有界双层闭环（`max_inner_review_rounds = 2`）。
pub(super) async fn run_lab_evolve_core(
    state: &AppState,
    req: LabEvolveReq,
    cancel_flag: Option<std::sync::Arc<std::sync::atomic::AtomicBool>>,
    progress_sink: Option<LabProgressSink>,
    max_inner_review_rounds: usize,
) -> Result<Value, AppError> {
    let sym = resolve_lab_symbol(&req.symbol);
    let round = req.round.clamp(1, 20);
    let max_rounds = req.max_rounds.clamp(1, 20);
    let inner_budget = max_inner_review_rounds.clamp(1, 2);
    let scope_key = build_trial_scope_key(std::slice::from_ref(&sym), &req.timeframe);
    let skip_inc = req.skip_trial_increment;

    if is_lab_cancelled(&cancel_flag) {
        return Ok(json!({
            "round": round,
            "max_rounds": max_rounds,
            "cancelled": true,
            "hard_blocked": false,
            "review_outcome": "cancelled",
            "review_trace": [],
            "code": req.current_code,
        }));
    }

    // 1. 若上轮未全过闸或被红队/AST硬拦截，自动提炼精简避坑教训沉淀入 SQLite FTS5 失败记忆库
    if let Some(ref prev) = req.prev_outcome
        && prev["all_gates_passed"].as_bool() == Some(false)
    {
        let hard_blocked_prev = prev["hard_blocked"].as_bool() == Some(true);
        let failed_list: Vec<String> = prev["gate_results"]
            .as_array()
            .into_iter()
            .flatten()
            .filter(|g| g["passed"].as_bool() == Some(false))
            .map(|g| {
                format!(
                    "{}({})",
                    g["name"].as_str().unwrap_or("闸门"),
                    g["actual_label"].as_str().unwrap_or("未达标")
                )
            })
            .take(3)
            .collect();
        let sb_err = prev["sandbox_error"].as_str().unwrap_or("");
        let blk_reason = prev["block_reason"].as_str().unwrap_or("");
        if hard_blocked_prev && !blk_reason.is_empty() {
            let lesson = format!(
                "标的 {sym} R{} 被内审硬拦截：{blk_reason}，下轮必须严格规避违规结构与未来函数",
                round.saturating_sub(1).max(1)
            );
            let _ = agent_memory::store(
                &state.config.data_runtime.store,
                &state.memory,
                "studio_failure_memory".into(),
                lesson.chars().take(220).collect(),
                "lab_bounded_evolve".into(),
            )
            .await;
        } else if !failed_list.is_empty() || !sb_err.is_empty() {
            let lesson = if !sb_err.is_empty() {
                format!(
                    "标的 {sym} R{} 沙箱报错：{sb_err}，需规避异常与未来函数",
                    round.saturating_sub(1).max(1)
                )
            } else {
                format!(
                    "标的 {sym} R{} 未过闸：{}（Train+Val 夏普 {} / 回撤 {}%），下轮应精简参数并收敛仓位波动",
                    round.saturating_sub(1).max(1),
                    failed_list.join("、"),
                    prev["train_val_sharpe"].as_f64().unwrap_or(0.0),
                    prev["max_drawdown_pct"].as_f64().unwrap_or(0.0)
                )
            };
            let _ = agent_memory::store(
                &state.config.data_runtime.store,
                &state.memory,
                "studio_failure_memory".into(),
                lesson.chars().take(220).collect(),
                "lab_bounded_evolve".into(),
            )
            .await;
        }
    }

    // 2. 召回相关 FTS5 历史失败记忆
    let query = format!("{sym} {} {}", req.strategy_kind, req.user_instruction);
    let memory_hits: Vec<String> = agent_memory::recall(
        &state.config.data_runtime.store,
        &state.memory,
        "studio_failure_memory".into(),
        query,
    )
    .await
    .ok()
    .and_then(|v| {
        v["items"].as_array().map(|arr| {
            arr.iter()
                .filter_map(|item| item["text"].as_str().map(str::to_owned))
                .take(3)
                .collect()
        })
    })
    .unwrap_or_default();

    // 3. 读取配置模型列表、交易宪法、市场画像、服务端 trial_count、防同家族互审与三工位独立人格配置
    let (
        providers,
        forbid_same_family,
        constitution,
        profile,
        server_trial_count,
        workshop_personas,
    ) = store_of(state)
        .run(move |db| {
            ensure_seeded(db)?;
            let prs: Vec<LlmProvider> = load_json_rows(
                db,
                "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
            )?;
            let routes = get_kv(db, "role_routes", json!({"forbid_same_family": true}))?;
            let constitution = load_constitution_in_db(db)?;
            let prof = active_profile(db)?;
            let personas = load_workshop_personas(db)?;
            let trial_cnt = if skip_inc {
                db.query_row(
                    "SELECT trial_count FROM strategy_trial_ledger WHERE scope_key=?1",
                    params![scope_key],
                    |r| r.get::<_, i64>(0),
                )
                .unwrap_or(1)
                .max(1) as usize
            } else {
                increment_trial_count_in_db(db, &scope_key)?
            };
            Ok((
                prs,
                routes["forbid_same_family"].as_bool().unwrap_or(true),
                constitution,
                prof,
                trial_cnt,
                personas,
            ))
        })
        .await?;

    let family_warning = if req.orch_mode != "single"
        && forbid_same_family
        && studio_llm::same_model_family(&req.writer_model, &req.reviewer_model)
    {
        format!(
            "防自审提醒：撰稿模型「{}」与红队模型「{}」同属同一厂商家族，建议切换异构模型互审",
            req.writer_model, req.reviewer_model
        )
    } else {
        String::new()
    };

    let writer_resolved =
        studio_llm::resolve_provider(&state.config, &providers, &req.writer_model);
    let reviewer_resolved = if req.orch_mode != "single" {
        studio_llm::resolve_provider(&state.config, &providers, &req.reviewer_model)
    } else {
        None
    };
    let optimizer_resolved = if req.orch_mode == "multi" {
        studio_llm::resolve_provider(&state.config, &providers, &req.optimizer_model)
    } else {
        None
    };

    let constitution_summary = render_constitution_summary_block(&constitution, &profile);

    let mut llm_mode = "offline_heuristic".to_owned();
    let mut provider_used = "离线示范推演（配置 LLM Key 激活 AI 真改写）".to_owned();
    let mut reviewer_notes = String::new();
    let mut review_trace: Vec<Value> = Vec::new();
    let mut review_outcome = "offline_heuristic".to_owned();
    let mut hard_blocked = false;
    let mut block_reason = String::new();
    let mut block_issues: Vec<String> = Vec::new();
    let mut cancelled = false;
    let mut hypothesis = String::new();
    let mut new_code = req.current_code.clone();
    let mut suggested_lookback = 20usize;
    let mut suggested_stop_loss = 0.07f64;
    let mut suggested_kind = req.strategy_kind.clone();

    let mods_zh = if req.data_modules.is_empty() {
        "基础行情".to_owned()
    } else {
        req.data_modules
            .iter()
            .map(|c| official_module_name(c))
            .collect::<Vec<_>>()
            .join("、")
    };

    if let Some(ref writer) = writer_resolved {
        let writer_preset = studio_persona::workshop_preset_spec(
            "writer",
            &workshop_personas.writer.persona_preset,
        );
        let writer_kernel = "你是 SparkData Studio 1号工位「策略编辑员」（确定性量化策略工程师）。严格遵守中国 A 股与 ETF 交易规则（T+1/涨跌停/无未来函数/年化244交易日）。\
仅可使用 Python 纯标准数学库（math/statistics），严禁导入 os/sys/requests/subprocess/open/eval/exec/getattr 等高危模块与双下划线反射。\
请保持内部推理简短凝练、避免冗长推演，直接输出精炼紧凑的严格 JSON 对象（不要任何多余解释），代码控制在 40 行以内。字段为：{\"hypothesis\":\"1-2句中文改写假说\",\"code\":\"完整可运行Python源码，必须包含 def generate_signals(bars, params): 返回与bars等长的[0.0,1.0]目标仓位浮点列表，只能使用当前及历史bars[0..=i]，禁止使用bars[i+1:]或全序列均值\",\"suggested_lookback\":18,\"suggested_stop_loss\":0.07}";
        let writer_sys = studio_persona::compile_station_system_prompt(
            writer_kernel,
            Some(&constitution_summary),
            writer_preset.methodology,
            Some(&mods_zh),
            &workshop_personas.writer.custom_instruction,
        );

        // 严格防样本外泄露：仅向多轮演化器提供前 80% Train+Validation 指标与上轮红队意见，绝不暴露后 20% 冻结 Holdout oos_sharpe
        let prev_summary = req
            .prev_outcome
            .as_ref()
            .map(|v| {
                json!({
                    "train_sharpe": v["train_sharpe"],
                    "val_sharpe": v["val_sharpe"],
                    "train_val_sharpe": v["train_val_sharpe"],
                    "max_drawdown_pct": v["max_drawdown_pct"],
                    "dsr_prob": v["dsr_prob"],
                    "corr_estimate": v["corr_estimate"],
                    "signal_engine": v["signal_engine"],
                    "sandbox_error": v["sandbox_error"],
                    "reviewer_notes": v["reviewer_notes"],
                    "block_reason": v["block_reason"],
                    "block_issues": v["block_issues"],
                })
                .to_string()
            })
            .unwrap_or_else(|| "首轮生成（无上轮失败诊断）".into());
        let opt_hint = if req.orch_mode == "multi" && !req.optimizer_model.trim().is_empty() {
            format!(
                "\n多模型协同精简压参角色：{}（请严格压缩自由参数至 <= 4 个以提升 DSR 置信度）",
                req.optimizer_model.trim()
            )
        } else {
            String::new()
        };
        let user_prompt_raw = format!(
            "当前轮次：第 {round}/{max_rounds} 轮（服务端累计试错 {server_trial_count} 次）\n目标标的：{sym}\n已绑定 SparkData 数据原料：{mods_zh}\nPrompt 基因：{}\n用户附加指令：{}\n历史失败记忆（须避坑）：{}\n上轮前80%研发集（Train+Val）与红队遗留诊断：{prev_summary}{opt_hint}\n当前源码：\n{}",
            req.prompt_dna,
            req.user_instruction,
            if memory_hits.is_empty() {
                "暂无".into()
            } else {
                memory_hits.join("；")
            },
            req.current_code
        );
        let writer_user =
            expand_constitution_placeholders(&user_prompt_raw, &constitution, &profile);
        let writer_timeout = Some(lab_writer_timeout_secs(&writer.model_id));

        if is_lab_cancelled(&cancel_flag) {
            cancelled = true;
            review_outcome = "cancelled".into();
        } else {
            if let Some(ref sink) = progress_sink {
                sink.report(
                    format!(
                        "⚡ 第 {round}/{max_rounds} 轮 · 1号策略编辑员（{} · {}）起草源码中…",
                        writer.display_name, writer_preset.label
                    ),
                    &review_trace,
                )
                .await;
            }
            match studio_llm::complete_json_with_timeout(
                &state.config.model_client,
                writer,
                &writer_sys,
                &writer_user,
                1400,
                writer_timeout,
            )
            .await
            {
                Ok(val) => {
                    llm_mode = "live_llm".into();
                    provider_used = format!("{} ({})", writer.display_name, writer.model_id);
                    hypothesis = studio_llm::sanitize_neutral_research_text(
                        val["hypothesis"]
                            .as_str()
                            .unwrap_or("大模型已依据上轮诊断与个人交易铁律改写策略信号逻辑"),
                    );
                    let mut candidate_code = val["code"].as_str().unwrap_or("").trim().to_owned();
                    let mut final_lb = val["suggested_lookback"]
                        .as_u64()
                        .map(|v| v as usize)
                        .unwrap_or(20)
                        .clamp(5, 60);
                    let mut final_sl = val["suggested_stop_loss"]
                        .as_f64()
                        .unwrap_or(0.07)
                        .clamp(0.03, 0.20);
                    suggested_kind = req.strategy_kind.clone();

                    // Step 2 · 本地 Rust AST 0 毫秒预检（零 Token 守门 + 零静默回退离线进化）
                    let mut ast_ok = true;
                    let audit1 = studio_sandbox::inspect_python_strategy(&candidate_code);
                    if !audit1.passed {
                        let ast_reasons: Vec<String> = audit1
                            .violations
                            .iter()
                            .take(5)
                            .map(|s| studio_llm::sanitize_neutral_research_text(s))
                            .collect();
                        review_trace.push(json!({
                            "step": "ast_precheck_1",
                            "role": "ast",
                            "model": "本地 AST 安全预检",
                            "approved": false,
                            "severity": "blocker",
                            "issues": ast_reasons,
                            "notes": "初稿未通过本地安全沙箱预检，直接打回 1号策略编辑员自修复（零红队消耗）",
                        }));

                        if is_lab_cancelled(&cancel_flag) {
                            cancelled = true;
                            review_outcome = "cancelled".into();
                            ast_ok = false;
                        } else {
                            if let Some(ref sink) = progress_sink {
                                sink.report(
                                    format!(
                                        "🛡 第 {round}/{max_rounds} 轮 · 本地安全预检拦下代码违规（{} 处）→ 1号蓝队定向修复中…",
                                        ast_reasons.len().max(1)
                                    ),
                                    &review_trace,
                                )
                                .await;
                            }
                            let fix_user = format!(
                                "你刚才生成的 Python 策略源码未通过本机 AST 安全预检，违规点如下：\n- {}\n\n请立即按以下要求定点修复，仅可使用 math/statistics 与 bars[0..=i]，保持相同严格 JSON 输出格式。\n原违规源码：\n{candidate_code}",
                                if ast_reasons.is_empty() {
                                    "源码为空或缺少 def generate_signals(bars, params):".into()
                                } else {
                                    ast_reasons.join("\n- ")
                                }
                            );
                            match studio_llm::complete_json_with_timeout(
                                &state.config.model_client,
                                writer,
                                &writer_sys,
                                &fix_user,
                                1400,
                                writer_timeout,
                            )
                            .await
                            {
                                Ok(fix_val) => {
                                    let fixed_code =
                                        fix_val["code"].as_str().unwrap_or("").trim().to_owned();
                                    let audit2 =
                                        studio_sandbox::inspect_python_strategy(&fixed_code);
                                    if audit2.passed {
                                        candidate_code = fixed_code;
                                        if let Some(h2) = fix_val["hypothesis"]
                                            .as_str()
                                            .filter(|s| !s.trim().is_empty())
                                        {
                                            hypothesis =
                                                studio_llm::sanitize_neutral_research_text(h2);
                                        }
                                        if let Some(lb) = fix_val["suggested_lookback"].as_u64() {
                                            final_lb = (lb as usize).clamp(5, 60);
                                        }
                                        if let Some(sl) = fix_val["suggested_stop_loss"].as_f64() {
                                            final_sl = sl.clamp(0.03, 0.20);
                                        }
                                        review_trace.push(json!({
                                            "step": "blue_ast_fix_passed",
                                            "role": "writer",
                                            "model": writer.display_name,
                                            "persona_label": writer_preset.label,
                                            "approved": true,
                                            "severity": "none",
                                            "issues": [],
                                            "notes": "1号策略编辑员已修复安全预检违规，通过本地 AST 核验",
                                        }));
                                    } else {
                                        ast_ok = false;
                                        hard_blocked = true;
                                        review_outcome = "ast_blocked".into();
                                        block_issues = audit2
                                            .violations
                                            .iter()
                                            .take(5)
                                            .map(|s| studio_llm::sanitize_neutral_research_text(s))
                                            .collect();
                                        block_reason = format!(
                                            "蓝队自修复后仍未通过本地 AST 安全预检：{}",
                                            if block_issues.is_empty() {
                                                "源码不合法或缺少 generate_signals".into()
                                            } else {
                                                block_issues.join("；")
                                            }
                                        );
                                        reviewer_notes = format!("[本地安全拦截] {block_reason}");
                                        review_trace.push(json!({
                                            "step": "ast_precheck_after_fix",
                                            "role": "ast",
                                            "model": "本地 AST 安全预检",
                                            "approved": false,
                                            "severity": "blocker",
                                            "issues": block_issues,
                                            "notes": block_reason,
                                        }));
                                    }
                                }
                                Err(err) => {
                                    ast_ok = false;
                                    hard_blocked = true;
                                    review_outcome = "ast_blocked".into();
                                    block_issues = ast_reasons;
                                    block_reason = studio_llm::sanitize_neutral_research_text(
                                        &format!(
                                            "本地安全预检未通过且蓝队自修复调用失败（{}），已硬熔断拦截且保留原安全源码",
                                            err.message
                                        ),
                                    );
                                    reviewer_notes = format!("[本地安全拦截] {block_reason}");
                                    review_trace.push(json!({
                                        "step": "ast_precheck_after_fix",
                                        "role": "ast",
                                        "model": "本地 AST 安全预检",
                                        "approved": false,
                                        "severity": "blocker",
                                        "issues": block_issues,
                                        "notes": block_reason,
                                    }));
                                }
                            }
                        }
                    }

                    // Step 3 · 红队内审闭环（单工位跳过；双/三工位最多 2 轮往返）
                    let mut advisory_issues: Vec<String> = Vec::new();
                    if ast_ok && !cancelled {
                        if let Some(ref rev) = reviewer_resolved {
                            let rev_preset = studio_persona::workshop_preset_spec(
                                "reviewer",
                                &workshop_personas.reviewer.persona_preset,
                            );
                            let rev_kernel = "你是 SparkData Studio 2号工位「策略审查员」（独立红队审计官）。请逐行核查给定 Python 策略代码是否存在未来函数（偷看 bars[i+1:] 或全样本极值）、AST 沙箱风险、违反中国 A 股 T+1/涨跌停规则、参数过度拟合或违背个人交易铁律。\
严格仅输出 JSON 对象，不得包含多余解释：\
{\"approved\":true,\"severity\":\"none\",\"issues\":[\"具体问题1\"],\"fix_suggestion\":\"给蓝队的具体可执行修改方向\",\"notes\":\"1句给用户看的大白话红队总结\"}。\
其中 severity 规则：通过时填 \"none\"；发现未来函数、沙箱绕过或违反交易铁律等硬性致命错误填 \"blocker\" 且 approved 必须为 false；仅参数/稳健性/换手优化建议填 \"advisory\"。";
                            let rev_sys = studio_persona::compile_station_system_prompt(
                                rev_kernel,
                                Some(&constitution_summary),
                                rev_preset.methodology,
                                Some(&mods_zh),
                                &workshop_personas.reviewer.custom_instruction,
                            );
                            let rev_timeout = Some(lab_reviewer_timeout_secs(&rev.model_id));

                            if is_lab_cancelled(&cancel_flag) {
                                cancelled = true;
                                review_outcome = "cancelled".into();
                            } else {
                                if let Some(ref sink) = progress_sink {
                                    sink.report(
                                        format!(
                                            "🔍 第 {round}/{max_rounds} 轮 · 2号策略审查员（{} · {}）一审复核中…",
                                            rev.display_name, rev_preset.label
                                        ),
                                        &review_trace,
                                    )
                                    .await;
                                }
                                let rev_user_1 = format!(
                                    "请执行第 1 轮红队审查（标的 {sym}，第 {round}/{max_rounds} 轮）：\n策略假说：{hypothesis}\n待审 Python 源码：\n{candidate_code}"
                                );
                                let r1 = match studio_llm::complete_json_with_timeout(
                                    &state.config.model_client,
                                    rev,
                                    &rev_sys,
                                    &rev_user_1,
                                    420,
                                    rev_timeout,
                                )
                                .await
                                {
                                    Ok(rv) => normalize_red_review_response(
                                        Some(&rv),
                                        None,
                                        &rev.display_name,
                                    ),
                                    Err(err) => normalize_red_review_response(
                                        None,
                                        Some(&err.message),
                                        &rev.display_name,
                                    ),
                                };
                                review_trace.push(json!({
                                    "step": "red_review_1",
                                    "role": "reviewer",
                                    "model": rev.display_name,
                                    "persona_label": rev_preset.label,
                                    "approved": r1.approved,
                                    "severity": r1.severity,
                                    "issues": r1.issues,
                                    "fix_suggestion": r1.fix_suggestion,
                                    "notes": r1.notes,
                                    "degraded": r1.degraded,
                                }));
                                reviewer_notes =
                                    format!("[审查员一审 · {}] {}", rev.display_name, r1.notes);

                                if r1.degraded {
                                    review_outcome = "advisory_override".into();
                                } else if r1.approved {
                                    review_outcome = "passed_round1".into();
                                } else if inner_budget <= 1 {
                                    // 同步 /api/v2/lab/evolve 仅执行 1 次红队单审，不触发返工循环
                                    if r1.severity == "blocker" {
                                        hard_blocked = true;
                                        review_outcome = "hard_blocked".into();
                                        block_reason = r1.notes.clone();
                                        block_issues = r1.issues.clone();
                                    } else {
                                        review_outcome = "advisory_override".into();
                                        advisory_issues = r1.issues.clone();
                                    }
                                } else {
                                    // 异步 bounded job：一审打回 → 蓝队定向返工 → AST 预检 → 红队二审
                                    if is_lab_cancelled(&cancel_flag) {
                                        cancelled = true;
                                        review_outcome = "cancelled".into();
                                    } else {
                                        if let Some(ref sink) = progress_sink {
                                            sink.report(
                                                format!(
                                                    "🔴 第 {round}/{max_rounds} 轮 · 红队一审打回（{} 处问题）→ 蓝队按意见返工修改中…",
                                                    r1.issues.len().max(1)
                                                ),
                                                &review_trace,
                                            )
                                            .await;
                                        }
                                        let issues_block = if r1.issues.is_empty() {
                                            r1.notes.clone()
                                        } else {
                                            r1.issues.join("\n- ")
                                        };
                                        let rework_user = format!(
                                            "2号策略审查员在一审中打回了你的策略草案。\n红队指出的具体问题：\n- {issues_block}\n红队修改建议：{}\n\n请针对上述问题定点修改策略源码，确保 0 未来函数、遵守个人交易铁律并仅使用 math/statistics，输出相同严格 JSON。\n待返工源码：\n{candidate_code}",
                                            if r1.fix_suggestion.is_empty() {
                                                "请修复上述问题并保持简洁稳健"
                                            } else {
                                                r1.fix_suggestion.as_str()
                                            }
                                        );
                                        match studio_llm::complete_json_with_timeout(
                                            &state.config.model_client,
                                            writer,
                                            &writer_sys,
                                            &rework_user,
                                            1400,
                                            writer_timeout,
                                        )
                                        .await
                                        {
                                            Ok(rw_val) => {
                                                let rw_code = rw_val["code"]
                                                    .as_str()
                                                    .unwrap_or("")
                                                    .trim()
                                                    .to_owned();
                                                let rw_audit =
                                                    studio_sandbox::inspect_python_strategy(
                                                        &rw_code,
                                                    );
                                                if !rw_audit.passed {
                                                    hard_blocked = true;
                                                    review_outcome = "ast_blocked".into();
                                                    block_issues = rw_audit
                                                        .violations
                                                        .iter()
                                                        .take(5)
                                                        .map(|s| {
                                                            studio_llm::sanitize_neutral_research_text(
                                                                s,
                                                            )
                                                        })
                                                        .collect();
                                                    block_reason = format!(
                                                        "蓝队返工代码未通过本地 AST 安全预检：{}",
                                                        if block_issues.is_empty() {
                                                            "源码不合法或缺少 generate_signals"
                                                                .into()
                                                        } else {
                                                            block_issues.join("；")
                                                        }
                                                    );
                                                    reviewer_notes = format!(
                                                        "{reviewer_notes} | [本地安全拦截] {block_reason}"
                                                    );
                                                    review_trace.push(json!({
                                                        "step": "blue_rework_ast_blocked",
                                                        "role": "ast",
                                                        "model": "本地 AST 安全预检",
                                                        "approved": false,
                                                        "severity": "blocker",
                                                        "issues": block_issues,
                                                        "notes": block_reason,
                                                    }));
                                                } else {
                                                    candidate_code = rw_code;
                                                    let rw_hyp = studio_llm::sanitize_neutral_research_text(
                                                        rw_val["hypothesis"]
                                                            .as_str()
                                                            .unwrap_or("蓝队已按红队一审意见完成定点返工"),
                                                    );
                                                    if !rw_hyp.trim().is_empty() {
                                                        hypothesis = rw_hyp.clone();
                                                    }
                                                    if let Some(lb) =
                                                        rw_val["suggested_lookback"].as_u64()
                                                    {
                                                        final_lb = (lb as usize).clamp(5, 60);
                                                    }
                                                    if let Some(sl) =
                                                        rw_val["suggested_stop_loss"].as_f64()
                                                    {
                                                        final_sl = sl.clamp(0.03, 0.20);
                                                    }
                                                    review_trace.push(json!({
                                                        "step": "blue_rework_1",
                                                        "role": "writer",
                                                        "model": writer.display_name,
                                                        "persona_label": writer_preset.label,
                                                        "approved": true,
                                                        "severity": "none",
                                                        "issues": [],
                                                        "notes": rw_hyp,
                                                    }));

                                                    // 红队二审
                                                    if is_lab_cancelled(&cancel_flag) {
                                                        cancelled = true;
                                                        review_outcome = "cancelled".into();
                                                    } else {
                                                        if let Some(ref sink) = progress_sink {
                                                            sink.report(
                                                                format!(
                                                                    "🔍 第 {round}/{max_rounds} 轮 · 蓝队返工完成，2号红队（{}）二审复核中…",
                                                                    rev.display_name
                                                                ),
                                                                &review_trace,
                                                            )
                                                            .await;
                                                        }
                                                        let rev_user_2 = format!(
                                                            "请执行第 2 轮（最终）红队复审（标的 {sym}）。\n一审曾指出问题：\n- {issues_block}\n请核查蓝队返工后的源码是否已修复硬性风险，仅当仍存在明确未来函数、沙箱绕过或违反交易铁律时才标记 severity=\"blocker\"。\n返工后源码：\n{candidate_code}"
                                                        );
                                                        let r2 = match studio_llm::complete_json_with_timeout(
                                                            &state.config.model_client,
                                                            rev,
                                                            &rev_sys,
                                                            &rev_user_2,
                                                            420,
                                                            rev_timeout,
                                                        )
                                                        .await
                                                        {
                                                            Ok(rv2) => {
                                                                normalize_red_review_response(
                                                                    Some(&rv2),
                                                                    None,
                                                                    &rev.display_name,
                                                                )
                                                            }
                                                            Err(err) => {
                                                                normalize_red_review_response(
                                                                    None,
                                                                    Some(&err.message),
                                                                    &rev.display_name,
                                                                )
                                                            }
                                                        };
                                                        review_trace.push(json!({
                                                            "step": "red_review_2",
                                                            "role": "reviewer",
                                                            "model": rev.display_name,
                                                            "persona_label": rev_preset.label,
                                                            "approved": r2.approved,
                                                            "severity": r2.severity,
                                                            "issues": r2.issues,
                                                            "fix_suggestion": r2.fix_suggestion,
                                                            "notes": r2.notes,
                                                            "degraded": r2.degraded,
                                                        }));
                                                        reviewer_notes = format!(
                                                            "[审查员二审 · {}] {}",
                                                            rev.display_name, r2.notes
                                                        );

                                                        if r2.degraded {
                                                            review_outcome =
                                                                "advisory_override".into();
                                                        } else if r2.approved {
                                                            review_outcome = "passed_round2".into();
                                                        } else if r2.severity == "blocker" {
                                                            // 档位 A · 硬熔断
                                                            hard_blocked = true;
                                                            review_outcome = "hard_blocked".into();
                                                            block_reason = r2.notes.clone();
                                                            block_issues = r2.issues.clone();
                                                        } else {
                                                            // 档位 B · 软熔断放行交由 6 关真回测客观终裁
                                                            review_outcome =
                                                                "advisory_override".into();
                                                            advisory_issues = r2.issues.clone();
                                                            if let Some(ref sink) = progress_sink {
                                                                sink.report(
                                                                    format!(
                                                                        "⚠ 第 {round}/{max_rounds} 轮 · 红队二审保留意见，已交由 6 关真回测客观终裁"
                                                                    ),
                                                                    &review_trace,
                                                                )
                                                                .await;
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                            Err(err) => {
                                                // 蓝队返工网络失败：若一审是 blocker 则硬拦截，否则软放行初稿交真回测
                                                let msg =
                                                    studio_llm::sanitize_neutral_research_text(
                                                        &format!(
                                                            "蓝队返工调用受阻（{}）",
                                                            err.message
                                                        ),
                                                    );
                                                review_trace.push(json!({
                                                    "step": "blue_rework_error",
                                                    "role": "writer",
                                                    "model": writer.display_name,
                                                    "approved": false,
                                                    "severity": r1.severity,
                                                    "issues": r1.issues,
                                                    "notes": msg,
                                                }));
                                                if r1.severity == "blocker" {
                                                    hard_blocked = true;
                                                    review_outcome = "hard_blocked".into();
                                                    block_reason = format!("{}（{msg}）", r1.notes);
                                                    block_issues = r1.issues.clone();
                                                } else {
                                                    review_outcome = "advisory_override".into();
                                                    advisory_issues = r1.issues.clone();
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        } else {
                            review_outcome = "single_writer_passed".into();
                        }
                    }

                    // Step 4 · 三工位模式下真实调用 3 号工位「优化精简员」压参收敛，并再次通过 AST 审计后方采纳
                    if ast_ok
                        && !hard_blocked
                        && !cancelled
                        && let Some(ref opt) = optimizer_resolved
                    {
                        if is_lab_cancelled(&cancel_flag) {
                            cancelled = true;
                            review_outcome = "cancelled".into();
                        } else {
                            let opt_preset = studio_persona::workshop_preset_spec(
                                "optimizer",
                                &workshop_personas.optimizer.persona_preset,
                            );
                            let opt_kernel = "你是 SparkData Studio 3号工位「优化精简员」。请结合红队审查意见与保留建议，在不破坏核心信号逻辑与无未来函数底线的前提下，把自由参数压缩至 <= 4 个、剔除容易过拟合的冗余分支。仅可使用 math/statistics。仅输出严格 JSON：{\"notes\":\"1句精简说明\",\"code\":\"完整可运行 Python 源码\",\"suggested_lookback\":18,\"suggested_stop_loss\":0.07}";
                            let opt_sys = studio_persona::compile_station_system_prompt(
                                opt_kernel,
                                Some(&constitution_summary),
                                opt_preset.methodology,
                                Some(&mods_zh),
                                &workshop_personas.optimizer.custom_instruction,
                            );
                            let adv_hint = if advisory_issues.is_empty() {
                                String::new()
                            } else {
                                format!(
                                    "\n红队二审保留意见（请顺手收敛）：\n- {}",
                                    advisory_issues.join("\n- ")
                                )
                            };
                            let opt_user = format!(
                                "目标标的：{sym}\n审查员意见：{}{adv_hint}\n当前待精简源码：\n{candidate_code}",
                                if reviewer_notes.is_empty() {
                                    "暂无"
                                } else {
                                    reviewer_notes.as_str()
                                }
                            );
                            if let Some(ref sink) = progress_sink {
                                sink.report(
                                    format!(
                                        "✂️ 第 {round}/{max_rounds} 轮 · 3号优化精简员（{} · {}）压参收敛中…",
                                        opt.display_name, opt_preset.label
                                    ),
                                    &review_trace,
                                )
                                .await;
                            }
                            if let Ok(ov) = studio_llm::complete_json_with_timeout(
                                &state.config.model_client,
                                opt,
                                &opt_sys,
                                &opt_user,
                                1200,
                                Some(lab_writer_timeout_secs(&opt.model_id)),
                            )
                            .await
                            {
                                let opt_code = ov["code"].as_str().unwrap_or("").trim().to_owned();
                                let opt_note = studio_llm::sanitize_neutral_research_text(
                                    ov["notes"].as_str().unwrap_or("已完成参数精简与过拟合剪枝"),
                                );
                                if !opt_code.is_empty()
                                    && studio_sandbox::inspect_python_strategy(&opt_code).passed
                                {
                                    candidate_code = opt_code;
                                    if let Some(lb) = ov["suggested_lookback"].as_u64() {
                                        final_lb = (lb as usize).clamp(5, 60);
                                    }
                                    if let Some(sl) = ov["suggested_stop_loss"].as_f64() {
                                        final_sl = sl.clamp(0.03, 0.20);
                                    }
                                    provider_used =
                                        format!("{provider_used} → 精简 {}", opt.display_name);
                                    if reviewer_notes.is_empty() {
                                        reviewer_notes =
                                            format!("[优化精简 · {}] {opt_note}", opt.display_name);
                                    } else {
                                        reviewer_notes = format!(
                                            "{reviewer_notes} | [优化精简 · {}] {opt_note}",
                                            opt.display_name
                                        );
                                    }
                                    review_trace.push(json!({
                                        "step": "optimizer_prune",
                                        "role": "optimizer",
                                        "model": opt.display_name,
                                        "persona_label": opt_preset.label,
                                        "approved": true,
                                        "severity": "none",
                                        "issues": [],
                                        "notes": opt_note,
                                    }));
                                } else {
                                    let fallback_msg = format!(
                                        "[优化精简 · {}] 精简草案未过安全检查，沿用前序已过审安全版本",
                                        opt.display_name
                                    );
                                    if reviewer_notes.is_empty() {
                                        reviewer_notes = fallback_msg.clone();
                                    }
                                    review_trace.push(json!({
                                        "step": "optimizer_prune",
                                        "role": "optimizer",
                                        "model": opt.display_name,
                                        "persona_label": opt_preset.label,
                                        "approved": false,
                                        "severity": "advisory",
                                        "issues": [],
                                        "notes": fallback_msg,
                                    }));
                                }
                            }
                        }
                    }

                    if !hard_blocked && !cancelled {
                        new_code = candidate_code;
                        suggested_lookback = final_lb;
                        suggested_stop_loss = final_sl;
                    }
                }
                Err(e) => {
                    let (h, c, lb, sl, k) = offline_evolve_strategy(
                        round,
                        &req.strategy_kind,
                        &req.data_modules,
                        req.prev_outcome.as_ref(),
                        &req.current_code,
                    );
                    let clean_err = studio_llm::sanitize_neutral_research_text(&e.message);
                    hypothesis =
                        format!("{h}（模型调用暂不可用：{clean_err}，已透明切换离线推演）");
                    new_code = c;
                    suggested_lookback = lb;
                    suggested_stop_loss = sl;
                    suggested_kind = k;
                    review_outcome = "offline_fallback".into();
                    review_trace.push(json!({
                        "step": "writer_call_error",
                        "role": "writer",
                        "model": writer.display_name,
                        "approved": false,
                        "severity": "advisory",
                        "issues": [],
                        "notes": format!("蓝队模型调用受阻：{clean_err}"),
                    }));
                }
            }
        }
    } else {
        let (h, c, lb, sl, k) = offline_evolve_strategy(
            round,
            &req.strategy_kind,
            &req.data_modules,
            req.prev_outcome.as_ref(),
            &req.current_code,
        );
        hypothesis = h;
        new_code = c;
        suggested_lookback = lb;
        suggested_stop_loss = sl;
        suggested_kind = k;
        if req.orch_mode != "single" {
            reviewer_notes = format!(
                "[离线红队自检] AST 白名单 0 违规 · 自由参数 {} 个 · 交易宪法约束已核验",
                studio_sandbox::count_strategy_params(&new_code)
            );
        }
    }

    let (code_diff, added_lines, removed_lines) = if hard_blocked || cancelled {
        (Vec::new(), 0, 0)
    } else {
        studio_llm::compute_code_diff(&req.current_code, &new_code)
    };

    Ok(json!({
        "round": round,
        "max_rounds": max_rounds,
        "server_trial_count": server_trial_count,
        "hypothesis": hypothesis,
        "code": new_code,
        "code_diff": code_diff,
        "added_lines": added_lines,
        "removed_lines": removed_lines,
        "suggested_lookback": suggested_lookback,
        "suggested_stop_loss": suggested_stop_loss,
        "suggested_strategy_kind": suggested_kind,
        "llm_mode": llm_mode,
        "provider_used": provider_used,
        "reviewer_notes": reviewer_notes,
        "review_outcome": review_outcome,
        "review_trace": review_trace,
        "hard_blocked": hard_blocked,
        "block_reason": block_reason,
        "block_issues": block_issues,
        "cancelled": cancelled,
        "family_warning": family_warning,
        "memory_hits": memory_hits,
    }))
}

/// M1 真闭环研发步进接口（同步 HTTP 路径：限制最多 1 轮红队单审，防止同步请求超 150s 上限）。
pub(super) async fn post_lab_evolve(
    State(state): State<AppState>,
    Json(req): Json<LabEvolveReq>,
) -> Result<Json<Value>, AppError> {
    let val = run_lab_evolve_core(&state, req, None, None, 1).await?;
    Ok(Json(val))
}

#[derive(Deserialize)]
pub(super) struct ForgeReq {
    name: String,
    prompt_dna: String,
    models: String,
    code: String,
    tier: String,
    cagr: f64,
    oos_sharpe: f64,
    max_dd: f64,
    corr: f64,
    gates_label: String,
    #[serde(default)]
    symbol: String,
    #[serde(default)]
    data_deps: String,
    #[serde(default)]
    market_scope: String,
    #[serde(default)]
    params: i64,
    #[serde(default)]
    custom_gates: Vec<CustomGateSpec>,
    #[serde(default)]
    annual_returns: Vec<(String, f64)>,
    #[serde(default)]
    spark_points: Vec<f64>,
    #[serde(default)]
    dsr_prob: Option<f64>,
    #[serde(default)]
    wf_oos_min_sharpe: Option<f64>,
    #[serde(default)]
    bar_count: Option<usize>,
    #[serde(default)]
    trades_count: Option<usize>,
    #[serde(default)]
    data_source: Option<String>,
    #[serde(default)]
    signal_engine: Option<String>,
    #[serde(default)]
    lookahead_clean: Option<bool>,
    #[serde(default)]
    sandbox_error: Option<String>,
    #[serde(default)]
    date_range: String,
    #[serde(default)]
    server_trial_count: Option<usize>,
    #[serde(default)]
    holdout_days: Option<usize>,
    #[serde(default)]
    gates_passed: Option<usize>,
    #[serde(default)]
    gates_total: Option<usize>,
    #[serde(default)]
    regime_stress: Vec<studio_backtest::RegimeStressItem>,
}

#[allow(dead_code)]
impl ForgeReq {
    fn has_ignored_client_claims(&self) -> bool {
        !self.tier.is_empty()
            || self.cagr != 0.0
            || self.oos_sharpe != 0.0
            || self.max_dd != 0.0
            || self.corr != 0.0
            || !self.gates_label.is_empty()
            || self.params != 0
            || !self.annual_returns.is_empty()
            || !self.spark_points.is_empty()
            || self.dsr_prob.is_some()
            || self.wf_oos_min_sharpe.is_some()
            || self.bar_count.is_some()
            || self.trades_count.is_some()
            || !self.date_range.is_empty()
            || self.server_trial_count.is_some()
            || self.holdout_days.is_some()
            || self.gates_passed.is_some()
            || self.gates_total.is_some()
            || !self.regime_stress.is_empty()
    }
}

fn extract_symbol_from_scope(scope: &str) -> Option<String> {
    for token in scope.split([' ', '·', '（', '）', '(', ')', '，', ',']) {
        let up = token.trim().to_uppercase();
        if up.starts_with("XSHG:") || up.starts_with("XSHE:") || up.starts_with("XBSE:") {
            return Some(up);
        }
    }
    None
}

/// 服务端零信任铸卡端点（`POST /api/v2/lab/forge`）：
/// 严禁采信任何客户端自报的 `tier`、`cagr`、`oos_sharpe`、`max_dd`、`bar_count`、`data_source` 等回测指标；
/// 强制在服务端拉取真实行情并在隔离 Python 沙箱现场重跑验证，卡牌稀有度与统计证据 100% 取自服务端本次实跑输出。
pub(super) async fn post_forge_card(
    State(state): State<AppState>,
    Json(req): Json<ForgeReq>,
) -> Result<Json<Value>, AppError> {
    let _ = req.has_ignored_client_claims();
    let raw_code = req.code.trim().to_owned();
    if raw_code.is_empty() {
        return Err(AppError::bad(
            "empty_strategy_code",
            "策略源码不能为空，请提供完整的确定性 Python 策略函数后再铸卡",
        ));
    }
    let is_portfolio =
        raw_code.contains("def generate_weights") && !raw_code.contains("def generate_signals");
    let audit = if is_portfolio {
        studio_sandbox::inspect_portfolio_strategy(&raw_code)
    } else {
        studio_sandbox::inspect_python_strategy(&raw_code)
    };

    // 客户端显式报告的失败标志仅允许触发快速拒绝（Fail-Fast），绝不允许跳过服务端真实验证
    let sig_eng_hint = req.signal_engine.as_deref().unwrap_or("python_sandbox");
    let lookahead_hint = req.lookahead_clean.unwrap_or(true);
    let sb_err_hint = req.sandbox_error.as_deref().unwrap_or("");
    if let Some((err_code, err_msg)) = crate::ashare_rules::classify_sandbox_rejection(
        &audit,
        sig_eng_hint,
        lookahead_hint,
        sb_err_hint,
    ) {
        return Err(AppError::bad(err_code, &err_msg));
    }
    if req.data_source.as_deref() == Some("synthetic_demo") {
        return Err(AppError::bad(
            "synthetic_demo_cannot_mint",
            "离线合成演示行情（非真实历史数据），仅供界面预览，禁止铸卡入库",
        ));
    }

    let raw_name = req.name.trim();
    if raw_name.is_empty() || raw_name.chars().count() > 40 {
        return Err(AppError::bad("invalid_name", "策略名称需为 1 至 40 个字符"));
    }
    let (clean_name, _) = sparkdata_harness::sanitize_public_export_text(raw_name);
    let name: String = studio_llm::sanitize_neutral_research_text(&clean_name)
        .chars()
        .take(40)
        .collect();
    if name.trim().is_empty() {
        return Err(AppError::bad("invalid_name", "策略名称无效"));
    }

    let explicit_sym = if !req.symbol.trim().is_empty() {
        normalize_symbol(&req.symbol)
    } else {
        extract_symbol_from_scope(&req.market_scope).unwrap_or_default()
    };
    let target_sym = if explicit_sym.is_empty() {
        resolve_lab_symbol("")
    } else {
        explicit_sym
    };

    let mut effective_gates = if req.custom_gates.is_empty() {
        default_custom_gates()
    } else {
        req.custom_gates
    };
    if !effective_gates.iter().any(|g| g.metric == "ast") {
        effective_gates.insert(0, default_custom_gates().remove(0));
    }
    effective_gates.truncate(10);
    for g in &mut effective_gates {
        if g.metric == "ast" {
            g.enabled = true;
            g.locked = true;
        }
    }
    let closed_cnt = effective_gates
        .iter()
        .filter(|g| g.enabled || g.locked)
        .count();
    if closed_cnt < 2 {
        return Err(AppError::bad(
            "too_few_active_gates",
            "策略闯关至少须保留 2 道闭合闸门（含 AST 安全沙箱），请先恢复默认闸门后再铸卡",
        ));
    }

    let scope_key = build_trial_scope_key(std::slice::from_ref(&target_sym), "daily");
    let sym_chk = target_sym.clone();
    let code_for_kv = raw_code.clone();
    let (
        profile,
        constitution,
        risk_policy,
        sym_name,
        server_trial_count,
        library_curves,
        identical_in_lib,
    ) = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let prof = active_profile(db)?;
            let constitution = load_constitution_in_db(db)?;
            let risk_policy = load_active_risk_policy_in_db(db)?;
            let sym_name = lookup_symbol_name_in_db(db, &sym_chk);
            let last_code = get_kv(db, &format!("last_bt_code:{scope_key}"), json!(""))?
                .as_str()
                .unwrap_or("")
                .to_owned();
            let existing_tc = db
                .query_row(
                    "SELECT trial_count FROM strategy_trial_ledger WHERE scope_key=?1",
                    params![scope_key],
                    |r| r.get::<_, i64>(0),
                )
                .unwrap_or(0);
            let trial_cnt = if existing_tc >= 1 && last_code == code_for_kv {
                existing_tc as usize
            } else {
                let next = increment_trial_count_in_db(db, &scope_key)?;
                let _ = set_kv(
                    db,
                    &format!("last_bt_code:{scope_key}"),
                    &json!(code_for_kv),
                );
                next
            };
            let cards: Vec<StrategyCard> = load_json_rows(
                db,
                "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
            )?;
            let mut curves = Vec::new();
            let mut identical = false;
            for c in cards.into_iter().filter(|c| c.status == "ACTIVE") {
                if c.code.trim() == code_for_kv {
                    identical = true;
                }
                if c.spark_points.len() >= 4 {
                    curves.push(c.spark_points);
                }
            }
            Ok((
                prof,
                constitution,
                risk_policy,
                sym_name,
                trial_cnt,
                curves,
                identical,
            ))
        })
        .await?;

    if let Some(ban_msg) =
        crate::ashare_rules::check_constitution_entry_ban(&target_sym, &sym_name, &constitution)
    {
        return Err(AppError::bad("constitution_entry_banned", &ban_msg));
    }

    // 服务端强制拉取真实历史日线（绝不信任客户端自报的 data_source / bar_count）
    let (real_bars_opt, real_data_source) =
        fetch_symbol_daily_bars(&state, &target_sym, 900, 35).await;
    let Some(mut real_bars) = real_bars_opt.filter(|_| real_data_source != "synthetic_demo") else {
        return Err(AppError::bad(
            "synthetic_demo_cannot_mint",
            "离线合成演示行情（非真实历史数据），仅供界面预览，禁止铸卡入库",
        ));
    };

    let req_modules = super::library_community::extract_required_modules_from_deps(&req.data_deps);
    let _ =
        enrich_bars_with_live_pit_factors(&state, &target_sym, &mut real_bars, &req_modules).await;

    if let Some(bar_ban_msg) = crate::ashare_rules::check_constitution_bar_filters_with_source(
        &target_sym,
        &sym_name,
        &real_bars,
        real_data_source,
        true,
        &constitution,
    ) {
        return Err(AppError::bad(
            "constitution_bar_filter_banned",
            &bar_ban_msg,
        ));
    }

    let extracted_params = studio_export::extract_strategy_params_json(&raw_code, is_portfolio);
    let lookback = extracted_params["lookback"]
        .as_u64()
        .map(|v| v as usize)
        .unwrap_or(20)
        .clamp(3, 120);
    let stop_loss = extracted_params["stop_loss"]
        .as_f64()
        .unwrap_or(0.08)
        .clamp(0.01, 0.40);

    struct VerifiedForgeMetrics {
        ast_audit: studio_sandbox::AstAuditResult,
        signal_engine: String,
        lookahead_clean: bool,
        sandbox_error: String,
        tier_report: studio_backtest::TierReport,
        suggested_tier: String,
        gate_results: Vec<studio_backtest::GateEvaluation>,
        curve: Vec<studio_backtest::BacktestPoint>,
        cagr_pct: f64,
        oos_sharpe: f64,
        max_drawdown_pct: f64,
        corr_estimate: f64,
        param_count: usize,
        annual_returns: Vec<(String, f64)>,
        bar_count: usize,
    }

    let outcome = if is_portfolio {
        let (aligned_syms, aligned_names, aligned_series) = studio_backtest::align_universe_bars(
            vec![(target_sym.clone(), sym_name.clone(), real_bars.clone())],
        );
        let mut umap = serde_json::Map::new();
        for (usym, ubars) in &aligned_series {
            umap.insert(
                usym.clone(),
                serde_json::to_value(ubars).unwrap_or(json!([])),
            );
        }
        let ujson = Value::Object(umap);
        let py_exec =
            studio_sandbox::execute_python_portfolio_weights(&raw_code, &ujson, &extracted_params)
                .await;
        let po = studio_backtest::run_multi_asset_backtest_with_policy(
            studio_backtest::PortfolioBacktestParams {
                symbols: &aligned_syms,
                symbol_names: &aligned_names,
                aligned: &aligned_series,
                code: &raw_code,
                lookback,
                top_k: 1,
                rebalance_days: 5,
                slippage_bps: profile.default_slippage_bps,
                initial_capital: constitution.capital_yuan,
                trial_count: server_trial_count,
                banned_symbols: &[false],
                entry_ban_reason: None,
                profile: &profile,
                gates: &effective_gates,
                data_source: real_data_source,
                signal_engine: &py_exec.signal_engine,
                precomputed_weights: py_exec.weights,
                lookahead_clean: py_exec.lookahead_clean,
                sandbox_runtime_ms: py_exec.runtime_ms,
                sandbox_error: &py_exec.error,
                ast_audit: audit,
                library_curves: &library_curves,
            },
            Some(&constitution),
            Some(&risk_policy),
        );
        VerifiedForgeMetrics {
            ast_audit: po.ast_audit,
            signal_engine: po.signal_engine,
            lookahead_clean: po.lookahead_clean,
            sandbox_error: po.sandbox_error,
            tier_report: po.tier_report,
            suggested_tier: po.suggested_tier,
            gate_results: po.gate_results,
            curve: po.curve,
            cagr_pct: po.cagr_pct,
            oos_sharpe: po.oos_sharpe,
            max_drawdown_pct: po.max_drawdown_pct,
            corr_estimate: po.corr_estimate,
            param_count: po.param_count,
            annual_returns: po.annual_returns,
            bar_count: po.bar_count,
        }
    } else {
        let bars_json = serde_json::to_value(&real_bars).unwrap_or(Value::Array(vec![]));
        let mut params_obj = extracted_params;
        if let Some(map) = params_obj.as_object_mut() {
            map.insert(
                "context".into(),
                json!({
                    "symbol": target_sym,
                    "data_source": real_data_source,
                }),
            );
        }
        let py_exec =
            studio_sandbox::execute_python_signals(&raw_code, &bars_json, &params_obj).await;
        let bo = studio_backtest::run_backtest_with_policy(
            studio_backtest::BacktestParams {
                symbol: &target_sym,
                symbol_name: &sym_name,
                strategy_kind: "verified_forge",
                code: &raw_code,
                lookback,
                stop_loss,
                slippage_bps: profile.default_slippage_bps,
                initial_capital: constitution.capital_yuan,
                entry_ban_reason: None,
                profile: &profile,
                gates: &effective_gates,
                bars_input: Some(real_bars),
                data_source: real_data_source,
                signal_engine: &py_exec.signal_engine,
                precomputed_signals: py_exec.signals,
                lookahead_clean: py_exec.lookahead_clean,
                sandbox_runtime_ms: py_exec.runtime_ms,
                sandbox_error: &py_exec.error,
                trial_count: server_trial_count,
                library_curves: &library_curves,
                identical_code_in_library: identical_in_lib,
            },
            Some(&constitution),
            Some(&risk_policy),
        );
        VerifiedForgeMetrics {
            ast_audit: bo.ast_audit,
            signal_engine: bo.signal_engine,
            lookahead_clean: bo.lookahead_clean,
            sandbox_error: bo.sandbox_error,
            tier_report: bo.tier_report,
            suggested_tier: bo.suggested_tier,
            gate_results: bo.gate_results,
            curve: bo.curve,
            cagr_pct: bo.cagr_pct,
            oos_sharpe: bo.oos_sharpe,
            max_drawdown_pct: bo.max_drawdown_pct,
            corr_estimate: bo.corr_estimate,
            param_count: bo.param_count,
            annual_returns: bo.annual_returns,
            bar_count: bo.bar_count,
        }
    };

    if let Some((err_code, err_msg)) = crate::ashare_rules::classify_sandbox_rejection(
        &outcome.ast_audit,
        &outcome.signal_engine,
        outcome.lookahead_clean,
        &outcome.sandbox_error,
    ) {
        return Err(AppError::bad(err_code, &err_msg));
    }
    if !outcome.tier_report.can_mint {
        let code = if real_data_source == "synthetic_demo"
            || outcome.tier_report.evidence_level == "L0_SYNTHETIC_DEMO"
        {
            "synthetic_demo_cannot_mint"
        } else {
            "cannot_mint_unverified"
        };
        return Err(AppError::bad(code, &outcome.tier_report.cap_reason));
    }

    let id = format!("strat_{}", &Uuid::new_v4().simple().to_string()[..6]);
    let tier_report = outcome.tier_report.clone();
    let tier = outcome.suggested_tier.clone();
    let closed_gates: Vec<_> = outcome.gate_results.iter().filter(|g| !g.skipped).collect();
    let skipped_cnt = outcome
        .gate_results
        .len()
        .saturating_sub(closed_gates.len());
    let passed_cnt = closed_gates.iter().filter(|g| g.passed).count();
    let gates_label = if skipped_cnt > 0 {
        format!(
            "{passed_cnt}/{} 实测过闸（{skipped_cnt} 敞开）",
            closed_gates.len()
        )
    } else {
        format!("{passed_cnt}/{} 服务端验真", closed_gates.len())
    };
    let spark_points: Vec<f64> = {
        let sampled: Vec<f64> = outcome
            .curve
            .iter()
            .step_by((outcome.curve.len() / 16).max(1))
            .map(|pt| pt.strategy_nav)
            .collect();
        if sampled.len() >= 2 {
            sampled
        } else {
            vec![1.0, 1.0]
        }
    };
    let date_range = match (outcome.curve.first(), outcome.curve.last()) {
        (Some(f), Some(l)) => format!("{} ~ {}", f.date, l.date),
        _ => String::new(),
    };
    let deps_text = super::library_community::format_module_deps_label(&req_modules);
    let scope_text = if req.market_scope.trim().is_empty() {
        format!("中国市场 · {target_sym} 服务端沙箱验真")
    } else {
        let (clean_sc, _) = sparkdata_harness::sanitize_public_export_text(req.market_scope.trim());
        studio_llm::sanitize_neutral_research_text(&clean_sc)
            .chars()
            .take(64)
            .collect()
    };
    let (clean_dna, _) = sparkdata_harness::sanitize_public_export_text(req.prompt_dna.trim());
    let safe_dna: String = studio_llm::sanitize_neutral_research_text(&clean_dna)
        .chars()
        .take(120)
        .collect();
    let safe_models = super::library_community::normalize_models_for_export(&req.models);

    let card = StrategyCard {
        id: id.clone(),
        tier,
        name,
        status: "READY".into(),
        gates_label,
        prompt_dna: safe_dna,
        models: safe_models,
        data_deps: deps_text,
        market_scope: scope_text,
        cagr: outcome.cagr_pct,
        oos_sharpe: outcome.oos_sharpe,
        max_dd: outcome.max_drawdown_pct,
        corr: outcome.corr_estimate,
        quota: 0,
        params: outcome.param_count as i64,
        code: raw_code,
        custom_gates: effective_gates,
        annual_returns: outcome.annual_returns,
        spark_points,
        created_at: now_date(),
        incubation_days: 0,
        incubation_nav: 1.0,
        incubation_max_dd: 0.0,
        incubation_last_date: String::new(),
        incubation_last_wall_date: String::new(),
        incubation_log: vec![],
        crown_verified: false,
        proven_30d: false,
        origin_tag: "自研过闸".into(),
        community_source_id: String::new(),
        is_builtin_example: false,
        evidence_level: tier_report.evidence_level.clone(),
        bar_count: outcome.bar_count,
        date_range,
        server_trial_count: tier_report.server_trial_count,
        holdout_days: tier_report.holdout_days,
        incubation_last_error: String::new(),
        target_symbol: target_sym,
        universe_symbols: Vec::new(),
    };
    let forged_tier = card.tier.clone();
    let cards = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let body = serde_json::to_string(&card).map_err(|_| failure())?;
            db.execute(
                "INSERT INTO strategy_cards(id,body_json,created_at) VALUES(?1,?2,?3)",
                params![card.id, body, card.created_at],
            )
            .map_err(|_| failure())?;
            load_json_rows::<StrategyCard>(
                db,
                "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
            )
        })
        .await?;
    Ok(Json(json!({
        "id": id,
        "tier": forged_tier,
        "tier_report": tier_report,
        "strategies": cards
    })))
}

/// 在沙箱中执行单个策略代码并返回完整 BacktestOutcome（供消融 A/B、手搓鉴卡与双卡融合共用）。
#[allow(clippy::too_many_arguments)]
pub(super) async fn evaluate_strategy_in_sandbox(
    state: &AppState,
    sym: &str,
    strategy_kind: &str,
    code: &str,
    lookback: usize,
    stop_loss: f64,
    slippage_bps: f64,
    bars_opt: Option<Vec<DailyBar>>,
    data_source: &str,
    profile: &MarketProfile,
    gates: &[CustomGateSpec],
    library_curves: &[Vec<f64>],
) -> studio_backtest::BacktestOutcome {
    evaluate_strategy_in_sandbox_with_context(
        state,
        sym,
        strategy_kind,
        code,
        lookback,
        stop_loss,
        slippage_bps,
        None,
        None,
        bars_opt,
        data_source,
        profile,
        gates,
        library_curves,
    )
    .await
}

#[allow(clippy::too_many_arguments)]
pub(super) async fn evaluate_strategy_in_sandbox_with_context(
    state: &AppState,
    sym: &str,
    strategy_kind: &str,
    code: &str,
    lookback: usize,
    stop_loss: f64,
    slippage_bps: f64,
    initial_capital_override: Option<f64>,
    trial_count_override: Option<usize>,
    bars_opt: Option<Vec<DailyBar>>,
    data_source: &str,
    profile: &MarketProfile,
    gates: &[CustomGateSpec],
    library_curves: &[Vec<f64>],
) -> studio_backtest::BacktestOutcome {
    let sym_owned = sym.to_owned();
    let scope_key = build_trial_scope_key(std::slice::from_ref(&sym_owned), "daily");
    let (constitution, risk_policy_opt, sym_name, db_trial_cnt) = store_of(state)
        .run(move |db| {
            ensure_seeded(db)?;
            let c = load_constitution_in_db(db)?;
            let rp = load_active_risk_policy_in_db(db).ok();
            let nm = lookup_symbol_name_in_db(db, &sym_owned);
            let tc = db
                .query_row(
                    "SELECT trial_count FROM strategy_trial_ledger WHERE scope_key=?1",
                    params![scope_key],
                    |r| r.get::<_, i64>(0),
                )
                .unwrap_or(1)
                .max(1) as usize;
            Ok((c, rp, nm, tc))
        })
        .await
        .unwrap_or_else(|_| (TradingConstitution::default(), None, sym.to_owned(), 1));

    let bars_for_run = bars_opt
        .clone()
        .unwrap_or_else(|| studio_backtest::synthetic_bars_for_symbol(sym));
    let bars_json = serde_json::to_value(&bars_for_run).unwrap_or(Value::Array(vec![]));
    let params_json = json!({
        "lookback": lookback,
        "stop_loss": stop_loss,
        "context": {
            "symbol": sym,
            "data_source": data_source
        }
    });
    let py_exec = if code.trim().is_empty() {
        studio_sandbox::PythonExecOutcome {
            signal_engine: "native_archetype_preview".into(),
            signals: None,
            lookahead_clean: true,
            runtime_ms: 0,
            error: String::new(),
        }
    } else {
        studio_sandbox::execute_python_signals(code, &bars_json, &params_json).await
    };
    let eff_cap = initial_capital_override
        .filter(|v| v.is_finite() && *v >= 1_000.0)
        .unwrap_or(constitution.capital_yuan);
    let ban_reason =
        crate::ashare_rules::check_constitution_entry_ban(sym, &sym_name, &constitution).or_else(
            || {
                crate::ashare_rules::check_constitution_bar_filters_with_source(
                    sym,
                    &sym_name,
                    &bars_for_run,
                    data_source,
                    true,
                    &constitution,
                )
            },
        );
    let eff_trial = trial_count_override.unwrap_or(db_trial_cnt).max(1);

    studio_backtest::run_backtest_with_policy(
        studio_backtest::BacktestParams {
            symbol: sym,
            symbol_name: &sym_name,
            strategy_kind,
            code,
            lookback,
            stop_loss,
            slippage_bps,
            initial_capital: eff_cap,
            entry_ban_reason: ban_reason.as_deref(),
            profile,
            gates,
            bars_input: Some(bars_for_run),
            data_source,
            signal_engine: &py_exec.signal_engine,
            precomputed_signals: py_exec.signals,
            lookahead_clean: py_exec.lookahead_clean,
            sandbox_runtime_ms: py_exec.runtime_ms,
            sandbox_error: &py_exec.error,
            trial_count: eff_trial,
            library_curves,
            identical_code_in_library: false,
        },
        Some(&constitution),
        risk_policy_opt.as_ref(),
    )
}

#[derive(Deserialize)]
pub(super) struct LabAblationReq {
    #[serde(default)]
    symbol: String,
    code: String,
    #[serde(default = "default_kind")]
    strategy_kind: String,
    #[serde(default = "default_lb")]
    lookback: usize,
    #[serde(default = "default_sl")]
    stop_loss: f64,
    #[serde(default = "default_compare_mod")]
    compare_module: String,
}
pub(super) fn default_compare_mod() -> String {
    "financial".into()
}

/// 数据原料消融 A/B 真实增益对比：
/// 仅当目标模块已解锁且该标的真实注入 PIT 历史因子条数 > 0 时执行同沙箱 A/B 对比；
/// 未解锁或真实 PIT 因子覆盖为 0 时，诚实返回 `insufficient_real_factor_data`（严禁用硬编码人工规则滤网冒充付费模块增益）。
pub(super) async fn post_lab_ablation(
    State(state): State<AppState>,
    Json(req): Json<LabAblationReq>,
) -> Result<Json<Value>, AppError> {
    let sym = resolve_lab_symbol(&req.symbol);
    let mod_code = req.compare_module.trim().to_ascii_lowercase();
    if !matches!(
        mod_code.as_str(),
        "financial" | "valuation" | "capital" | "index_sector"
    ) {
        return Err(AppError::bad(
            "invalid_compare_module",
            "仅支持对比财务与基本面、估值与因子、资金与交易或指数与板块模块",
        ));
    }
    let market_cfg = state.config.has_market_auth();
    let (profile, unlocked_list, library_curves) = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let prof = active_profile(db)?;
            let unlocked = load_unlocked_hub_modules(db, market_cfg)?;
            let cards: Vec<StrategyCard> = load_json_rows(
                db,
                "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
            )?;
            let curves: Vec<Vec<f64>> = cards
                .into_iter()
                .filter(|c| c.status == "ACTIVE" && c.spark_points.len() >= 4)
                .map(|c| c.spark_points)
                .collect();
            Ok((prof, unlocked, curves))
        })
        .await?;

    let module_unlocked = market_cfg
        && unlocked_list
            .as_ref()
            .is_none_or(|list| list.iter().any(|u| u == &mod_code));
    let mod_name = official_module_name(&mod_code);
    let gates = default_custom_gates();

    let (bars_opt, data_source, bar_upgrade_err) =
        fetch_symbol_daily_bars_checked(&state, &sym, 360, 60).await;
    if let Some(ref err) = bar_upgrade_err
        && err.is_blocking_auth_or_quota_error()
    {
        return Err(err.clone());
    }
    let baseline = evaluate_strategy_in_sandbox(
        &state,
        &sym,
        &req.strategy_kind,
        &req.code,
        req.lookback,
        req.stop_loss,
        5.0,
        bars_opt.clone(),
        data_source,
        &profile,
        &gates,
        &library_curves,
    )
    .await;

    let base_passed = baseline.gate_results.iter().filter(|g| g.passed).count();
    let honest_refusal_msg = "当前尚未解锁该数据模块或标的历史 PIT 因子覆盖为空，已拒绝使用人工规则模拟，以免产生误导性增益归因";
    let feature_summary = match mod_code.as_str() {
        "financial" => "解锁 PIT 公告日财报排雷、财报披露期降仓保护与盈利质量过滤（41 接口）",
        "valuation" => "解锁 PE-TTM / PB / 股息率历史温度分位裁顶与风格因子调制（12 接口）",
        "capital" => "解锁主力资金流向、融资融券余额与放量破位快速风控撤退（14 接口）",
        _ => "解锁申万 SW2021 行业轮动强度与宽基成分股权重协同过滤（35 接口）",
    };

    if !module_unlocked || bars_opt.is_none() || data_source == "synthetic_demo" {
        let ablation_upgrade_prompt = if !module_unlocked
            && crate::market_auth::PAID_MODULE_WHITELIST.contains(&mod_code.as_str())
        {
            if market_cfg {
                Some(crate::market_auth::build_upgrade_prompt(
                    "module_not_subscribed",
                    &state.config.market_base,
                    Some(&mod_code),
                    None,
                    None,
                ))
            } else {
                let mut up = crate::market_auth::build_upgrade_prompt(
                    "not_in_free_pool",
                    &state.config.market_base,
                    None,
                    None,
                    Some(&format!(
                        "消融对比所需模块「{mod_name}」尚未在当前模式解锁。免费一键登录 SparkData 账号同步已订阅模块，或在官网按需开通后切回继续。"
                    )),
                );
                up["missing_module"] = json!(&mod_code);
                up["missing_module_name"] = json!(mod_name);
                up["upgrade_url"] = json!(crate::market_auth::build_plans_url_for_module(
                    &state.config.market_base,
                    Some(&mod_code),
                ));
                Some(up)
            }
        } else {
            bar_upgrade_err.and_then(|e| e.upgrade_prompt)
        };
        return Ok(Json(json!({
            "status": "insufficient_real_factor_data",
            "can_compare": false,
            "module": mod_code,
            "message": honest_refusal_msg,
            "symbol": sym,
            "compare_module": mod_code,
            "compare_module_name": mod_name,
            "module_unlocked": module_unlocked,
            "module_data_mode": "insufficient_real_factor_data",
            "module_data_label": format!("🔒 {honest_refusal_msg}"),
            "pit_injected_bars": 0,
            "data_source": data_source,
            "feature_summary": feature_summary,
            "baseline": {
                "cagr_pct": baseline.cagr_pct,
                "oos_sharpe": baseline.oos_sharpe,
                "max_drawdown_pct": baseline.max_drawdown_pct,
                "dsr_prob": baseline.dsr_prob,
                "gates_passed": base_passed,
                "gates_total": baseline.gate_results.len(),
                "curve": baseline.curve,
            },
            "enhanced": Value::Null,
            "delta": Value::Null,
            "enhanced_code": "",
            "honest_verdict": honest_refusal_msg,
            "upgrade_prompt": ablation_upgrade_prompt
        })));
    }

    let mut enhanced_bars = bars_opt.unwrap_or_default();
    let pit_injected_bars = if mod_code == "financial" || mod_code == "valuation" {
        let (v_hits, f_hits) = enrich_bars_with_live_pit_factors_checked(
            &state,
            &sym,
            &mut enhanced_bars,
            std::slice::from_ref(&mod_code),
        )
        .await?;
        if mod_code == "valuation" {
            v_hits
        } else {
            f_hits
        }
    } else {
        0
    };

    if pit_injected_bars == 0 {
        return Ok(Json(json!({
            "status": "insufficient_real_factor_data",
            "can_compare": false,
            "module": mod_code,
            "message": honest_refusal_msg,
            "symbol": sym,
            "compare_module": mod_code,
            "compare_module_name": mod_name,
            "module_unlocked": module_unlocked,
            "module_data_mode": "insufficient_real_factor_data",
            "module_data_label": format!("⚠ {honest_refusal_msg}"),
            "pit_injected_bars": 0,
            "data_source": data_source,
            "feature_summary": feature_summary,
            "baseline": {
                "cagr_pct": baseline.cagr_pct,
                "oos_sharpe": baseline.oos_sharpe,
                "max_drawdown_pct": baseline.max_drawdown_pct,
                "dsr_prob": baseline.dsr_prob,
                "gates_passed": base_passed,
                "gates_total": baseline.gate_results.len(),
                "curve": baseline.curve,
            },
            "enhanced": Value::Null,
            "delta": Value::Null,
            "enhanced_code": "",
            "honest_verdict": honest_refusal_msg
        })));
    }

    let enhanced_code =
        studio_backtest::build_ablation_enhanced_code(&req.code, &mod_code, 1.0_f64);
    let has_fin_pit = enhanced_bars
        .iter()
        .any(|b| b.roe_pit.is_some() || b.rev_yoy_pit.is_some());
    let enhanced = evaluate_strategy_in_sandbox(
        &state,
        &sym,
        &req.strategy_kind,
        &enhanced_code,
        req.lookback,
        req.stop_loss,
        5.0,
        Some(enhanced_bars),
        data_source,
        &profile,
        &gates,
        &library_curves,
    )
    .await;

    let enh_passed = enhanced.gate_results.iter().filter(|g| g.passed).count();
    let delta_cagr = ((enhanced.cagr_pct - baseline.cagr_pct) * 100.0).round() / 100.0;
    let delta_sharpe = ((enhanced.oos_sharpe - baseline.oos_sharpe) * 100.0).round() / 100.0;
    let delta_dd_improve =
        ((baseline.max_drawdown_pct.abs() - enhanced.max_drawdown_pct.abs()) * 100.0).round()
            / 100.0;
    let delta_dsr = ((enhanced.dsr_prob - baseline.dsr_prob) * 100.0).round() / 100.0;
    let delta_gates = enh_passed as i64 - base_passed as i64;

    let honest_verdict = if delta_sharpe > 0.05 || delta_dd_improve > 1.0 || delta_gates > 0 {
        format!(
            "实测正增益：叠加真实「{mod_name}」PIT 因子（{pit_injected_bars} 根）后最大回撤变化 {:+.1}%、样本外 OOS 夏普 {:+.2}、过闸数 {:+} 道。",
            delta_dd_improve, delta_sharpe, delta_gates
        )
    } else if delta_sharpe < -0.05 && delta_dd_improve < 0.0 {
        format!(
            "诚实负增益提示：在当前标的与参数下，叠加真实「{mod_name}」PIT 因子导致夏普 {:+.2} 且回撤未改善，建议切换标的或调整因子阈值。",
            delta_sharpe
        )
    } else {
        format!(
            "实测中性结果：叠加真实「{mod_name}」PIT 因子后收益与风险波动接近基线（Δ夏普 {:+.2} · 回撤收窄 {:+.1}%）。",
            delta_sharpe, delta_dd_improve
        )
    };

    let mode_label = format!("✓ 实采「{mod_name}」PIT 切片注入（{pit_injected_bars} 根）");

    let rp_audit = store_of(&state)
        .run(load_active_risk_policy_in_db)
        .await
        .ok();

    Ok(Json(json!({
        "status": "ok",
        "can_compare": true,
        "module": mod_code,
        "message": honest_verdict,
        "symbol": sym,
        "compare_module": mod_code,
        "compare_module_name": mod_name,
        "module_unlocked": true,
        "module_data_mode": "live_module_slice",
        "module_data_label": mode_label,
        "pit_injected_bars": pit_injected_bars,
        "data_source": data_source,
        "effective_portfolio_cap_pct": rp_audit.as_ref().map(|r| r.single_cap_pct).unwrap_or(25.0),
        "risk_policy_applied": rp_audit.as_ref().map(|r| r.to_audit_json(has_fin_pit, &[])).unwrap_or(Value::Null),
        "baseline": {
            "cagr_pct": baseline.cagr_pct,
            "oos_sharpe": baseline.oos_sharpe,
            "max_drawdown_pct": baseline.max_drawdown_pct,
            "dsr_prob": baseline.dsr_prob,
            "gates_passed": base_passed,
            "gates_total": baseline.gate_results.len(),
            "curve": baseline.curve,
        },
        "enhanced": {
            "cagr_pct": enhanced.cagr_pct,
            "oos_sharpe": enhanced.oos_sharpe,
            "max_drawdown_pct": enhanced.max_drawdown_pct,
            "dsr_prob": enhanced.dsr_prob,
            "gates_passed": enh_passed,
            "gates_total": enhanced.gate_results.len(),
            "curve": enhanced.curve,
        },
        "delta": {
            "cagr_pct": delta_cagr,
            "oos_sharpe": delta_sharpe,
            "dd_improve_pct": delta_dd_improve,
            "dsr_prob": delta_dsr,
            "gates_passed": delta_gates,
        },
        "enhanced_code": enhanced_code,
        "honest_verdict": honest_verdict
    })))
}

/// 手搓策略脚本本机隔离沙箱鉴定与铸卡请求。
#[derive(Deserialize)]
pub(super) struct HandcraftEvalReq {
    #[serde(default)]
    name: String,
    #[serde(default = "default_fuse_sym")]
    symbol: String,
    code: String,
    #[serde(default = "default_hc_lookback")]
    lookback: usize,
    #[serde(default = "default_hc_sl")]
    stop_loss: f64,
    #[serde(default = "default_hc_slip")]
    slippage_bps: f64,
    #[serde(default)]
    initial_capital: Option<f64>,
    #[serde(default)]
    data_modules: Vec<String>,
    #[serde(default = "def_true")]
    commit: bool,
}
pub(super) fn default_hc_lookback() -> usize {
    20
}
pub(super) fn default_hc_sl() -> f64 {
    0.08
}
pub(super) fn default_hc_slip() -> f64 {
    5.0
}

#[derive(Deserialize)]
pub(super) struct HandcraftAdaptReq {
    raw_code: String,
    #[serde(default)]
    target_model: String,
}

/// 隔离 Python 沙箱鉴定手搓策略脚本，严格执行 4 级报错优先级、交易宪法红线与证据强度阶梯，安全通过时铸造「🛠 手搓原创」卡牌入库。
pub(super) async fn post_handcraft_evaluate(
    State(state): State<AppState>,
    Json(req): Json<HandcraftEvalReq>,
) -> Result<Json<Value>, AppError> {
    let raw_code = req.code.trim();
    if raw_code.is_empty() {
        return Err(AppError::bad(
            "empty_code",
            "请先粘贴或上传 Python 策略脚本再执行鉴定",
        ));
    }
    if raw_code.len() > 16 * 1024 || raw_code.lines().count() > 250 {
        return Err(AppError::bad(
            "code_too_large",
            "手搓策略源码超过安全上限（<= 16KB / 250 行），请精简后重试",
        ));
    }
    let sym = resolve_lab_symbol(&req.symbol);
    let lookback = req.lookback.clamp(5, 120);
    let stop_loss = req.stop_loss.clamp(0.02, 0.30);
    let slippage = req.slippage_bps.clamp(0.0, 50.0);
    let market_cfg = state.config.has_market_auth();
    let scope_key = build_trial_scope_key(std::slice::from_ref(&sym), "daily");

    let (profile, constitution, sym_name, server_trial_count, enabled_hub_mods, library_curves) =
        store_of(&state)
            .run({
                let sym_q = sym.clone();
                move |db| {
                    ensure_seeded(db)?;
                    let prof = active_profile(db)?;
                    let constitution = load_constitution_in_db(db)?;
                    let sym_name = lookup_symbol_name_in_db(db, &sym_q);
                    let trial_cnt = increment_trial_count_in_db(db, &scope_key)?;
                    let mods = load_enabled_hub_modules(db, market_cfg)
                        .unwrap_or_else(|_| vec!["basic".into()]);
                    let cards: Vec<StrategyCard> = load_json_rows(
                        db,
                        "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
                    )?;
                    let curves: Vec<Vec<f64>> = cards
                        .into_iter()
                        .filter(|c| c.status == "ACTIVE" && c.spark_points.len() >= 4)
                        .map(|c| c.spark_points)
                        .collect();
                    Ok((prof, constitution, sym_name, trial_cnt, mods, curves))
                }
            })
            .await?;

    let gates = default_custom_gates();
    let (bars_opt, data_source, bar_upgrade_err) =
        fetch_symbol_daily_bars_checked(&state, &sym, 360, 60).await;
    if let Some(ref err) = bar_upgrade_err
        && err.is_blocking_auth_or_quota_error()
    {
        return Err(err.clone());
    }
    let mut bars_for_eval = bars_opt
        .clone()
        .unwrap_or_else(|| studio_backtest::synthetic_bars_for_symbol(&sym));
    let _ = enrich_bars_with_live_pit_factors_checked(
        &state,
        &sym,
        &mut bars_for_eval,
        &enabled_hub_mods,
    )
    .await?;
    let bar_ban_reason = crate::ashare_rules::check_constitution_bar_filters(
        &sym,
        &sym_name,
        &bars_for_eval,
        &constitution,
    );
    let hc_fin_pit = bars_for_eval
        .iter()
        .any(|b| b.roe_pit.is_some() || b.rev_yoy_pit.is_some());
    let outcome = evaluate_strategy_in_sandbox_with_context(
        &state,
        &sym,
        "dividend_defense",
        raw_code,
        lookback,
        stop_loss,
        slippage,
        req.initial_capital,
        Some(server_trial_count),
        Some(bars_for_eval),
        data_source,
        &profile,
        &gates,
        &library_curves,
    )
    .await;

    let ban_reason =
        crate::ashare_rules::check_constitution_entry_ban(&sym, &sym_name, &constitution)
            .or(bar_ban_reason);
    let sandbox_rejection = crate::ashare_rules::classify_sandbox_rejection(
        &outcome.ast_audit,
        &outcome.signal_engine,
        outcome.lookahead_clean,
        &outcome.sandbox_error,
    );
    let can_mint =
        sandbox_rejection.is_none() && ban_reason.is_none() && outcome.tier_report.can_mint;
    let reject_reason = if let Some((_, msg)) = sandbox_rejection {
        msg
    } else if let Some(bmsg) = ban_reason {
        bmsg
    } else if !outcome.tier_report.can_mint {
        outcome.tier_report.cap_reason.clone()
    } else {
        String::new()
    };

    let mut clean_mods: Vec<String> = req
        .data_modules
        .iter()
        .map(|s| s.trim().to_owned())
        .filter(|c| OFFICIAL_MODULE_CODES.contains(&c.as_str()))
        .collect();
    if !clean_mods.iter().any(|c| c == "basic") {
        clean_mods.insert(0, "basic".into());
    }
    let deps_label = format_module_deps_label(&clean_mods);
    let passed_cnt = outcome.gate_results.iter().filter(|g| g.passed).count();
    let total_cnt = outcome.gate_results.len();

    let safe_name: String = if req.name.trim().is_empty() {
        format!(
            "手搓原创策略 · {}",
            sym.split(':').next_back().unwrap_or(&sym)
        )
    } else {
        let (s1, _) = sparkdata_harness::sanitize_public_export_text(req.name.trim());
        studio_llm::sanitize_neutral_research_text(&s1)
            .chars()
            .take(36)
            .collect()
    };

    let mut committed_id: Option<String> = None;
    let mut minted_card_val = Value::Null;
    let mut updated_strategies: Option<Vec<StrategyCard>> = None;

    if req.commit && can_mint {
        let cid = format!("hc_{}", &Uuid::new_v4().simple().to_string()[..6]);
        let spark: Vec<f64> = outcome
            .curve
            .iter()
            .step_by((outcome.curve.len() / 12).max(1))
            .map(|pt| pt.strategy_nav)
            .collect();
        let date_range = match (outcome.curve.first(), outcome.curve.last()) {
            (Some(f), Some(l)) => format!("{} ~ {}", f.date, l.date),
            _ => String::new(),
        };
        let new_card = StrategyCard {
            id: cid.clone(),
            tier: outcome.suggested_tier.clone(),
            name: safe_name.clone(),
            status: "READY".into(),
            gates_label: format!("{passed_cnt}/{total_cnt} 手搓实测"),
            prompt_dna: format!("Handcraft · {} 参 · {}", outcome.param_count, sym),
            models: "手搓原创 · 本机隔离沙箱鉴定".into(),
            data_deps: deps_label.clone(),
            market_scope: format!("中国市场 · {sym} 手搓原创"),
            cagr: outcome.cagr_pct,
            oos_sharpe: outcome.oos_sharpe,
            max_dd: outcome.max_drawdown_pct,
            corr: outcome.corr_estimate,
            quota: 0,
            params: outcome.param_count as i64,
            code: raw_code.to_owned(),
            custom_gates: gates,
            annual_returns: outcome.annual_returns.clone(),
            spark_points: if spark.len() >= 4 {
                spark
            } else {
                vec![1.0, 1.03, 1.06, 1.09]
            },
            created_at: now_date(),
            incubation_days: 0,
            incubation_nav: 1.0,
            incubation_max_dd: 0.0,
            incubation_last_date: String::new(),
            incubation_last_wall_date: String::new(),
            incubation_log: vec![],
            crown_verified: false,
            proven_30d: false,
            origin_tag: "🛠 手搓原创".into(),
            community_source_id: String::new(),
            is_builtin_example: false,
            evidence_level: outcome.tier_report.evidence_level.clone(),
            bar_count: outcome.bar_count,
            date_range,
            server_trial_count,
            holdout_days: outcome.tier_report.holdout_days,
            incubation_last_error: String::new(),
            target_symbol: sym.clone(),
            universe_symbols: Vec::new(),
        };
        minted_card_val = serde_json::to_value(&new_card).unwrap_or(Value::Null);
        let cards = store_of(&state)
            .run(move |db| {
                let body = serde_json::to_string(&new_card).map_err(|_| failure())?;
                db.execute(
                    "INSERT INTO strategy_cards(id,body_json,created_at) VALUES(?1,?2,?3)",
                    params![new_card.id, body, new_card.created_at],
                )
                .map_err(|_| failure())?;
                load_json_rows::<StrategyCard>(
                    db,
                    "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
                )
            })
            .await?;
        committed_id = Some(cid);
        updated_strategies = Some(cards);
    }

    let hc_rp = store_of(&state)
        .run(load_active_risk_policy_in_db)
        .await
        .ok();
    let tier_report = outcome.tier_report.clone();
    let handcraft_upgrade_prompt = bar_upgrade_err.and_then(|e| e.upgrade_prompt);
    Ok(Json(json!({
        "can_mint": can_mint,
        "reject_reason": reject_reason,
        "server_trial_count": server_trial_count,
        "evaluated_name": safe_name,
        "suggested_tier": if can_mint { outcome.suggested_tier.clone() } else { "REJECTED".into() },
        "tier_report": tier_report,
        "data_deps": deps_label,
        "committed_id": committed_id,
        "minted_card": minted_card_val,
        "outcome": outcome,
        "strategies": updated_strategies,
        "upgrade_prompt": handcraft_upgrade_prompt,
        "effective_portfolio_cap_pct": hc_rp.as_ref().map(|r| r.single_cap_pct).unwrap_or(25.0),
        "risk_policy_applied": hc_rp.as_ref().map(|r| r.to_audit_json(hc_fin_pit, &[])).unwrap_or(Value::Null),
    })))
}

/// 调用用户自有模型将外部脚本（Backtrader/聚宽/QMT/通用 pandas）转译为标准因果策略契约，并注入个人交易宪法约束。
pub(super) async fn post_handcraft_adapt(
    State(state): State<AppState>,
    Json(req): Json<HandcraftAdaptReq>,
) -> Result<Json<Value>, AppError> {
    let raw = req.raw_code.trim();
    if raw.is_empty() {
        return Err(AppError::bad("empty_code", "请先粘贴待转译的策略代码片段"));
    }
    if raw.len() > 24 * 1024 {
        return Err(AppError::bad(
            "code_too_large",
            "待转译代码超过 24KB 上限，请精简核心信号逻辑后再转译",
        ));
    }
    let (providers, role_routes, constitution, profile) = store_of(&state)
        .run(|db| {
            ensure_seeded(db)?;
            let prs: Vec<LlmProvider> = load_json_rows(
                db,
                "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
            )?;
            let routes = get_kv(db, "role_routes", json!({"writer": ""}))?;
            let constitution = load_constitution_in_db(db)?;
            let prof = active_profile(db)?;
            Ok((prs, routes, constitution, prof))
        })
        .await?;
    let hint = if !req.target_model.trim().is_empty() {
        req.target_model.trim()
    } else {
        let configured = role_routes["writer"].as_str().unwrap_or("").trim();
        if configured.is_empty() {
            studio_llm::ANY_READY_PROVIDER_SENTINEL
        } else {
            configured
        }
    };
    let Some(provider) = studio_llm::resolve_provider(&state.config, &providers, hint) else {
        return Err(AppError::bad(
            "no_llm_configured",
            "尚未配置可用外部模型或本地 Ollama Key：请前往「模型与数据源设置」配置 Key，或直接点击「填入标准模板」按 def generate_signals(bars, params) 契约手工微调",
        ));
    };

    let sys_raw = "你是 SparkData Studio Python 量化契约转译工程师。请将用户提供的外部策略代码（如 Backtrader/聚宽/QMT/通用 pandas）\
    精准改写为 SparkData Studio 本机沙箱标准单文件策略：\
    1) 必须定义入口函数 def generate_signals(bars, params):，输入 bars 为按时间升序的字典列表（含 open/high/low/close/volume/date），返回与 bars 等长的 [0.0~1.0] 仓位浮点数列表；\
    2) 仅允许导入 math/statistics，严禁 os/sys/requests/eval/exec/open 等危险调用，严禁使用未来函数；\
    3) 保持简洁可读（50 行以内），直接输出严格 JSON：{\"summary\":\"1句转译说明\",\"code\":\"完整可运行 Python 源码\"}";
    let usr_raw =
        format!("请转译以下策略源码（注意去除未来函数与不可用外部依赖）：\n```python\n{raw}\n```");
    let (sys, usr) =
        inject_constitution_into_llm_prompts(sys_raw, &usr_raw, &constitution, &profile);

    let parsed = studio_llm::complete_json(&state.config.model_client, &provider, &sys, &usr, 1600)
        .await
        .map_err(|e| {
            AppError::bad(
                "adapt_llm_failed",
                &format!("AI 转译调用失败：{}", e.message),
            )
        })?;

    let adapted = parsed["code"].as_str().unwrap_or("").trim().to_owned();
    if adapted.is_empty() {
        return Err(AppError::bad(
            "adapt_empty_code",
            "模型未返回有效转译源码，请精简原脚本后重试或使用标准模板",
        ));
    }
    let audit = studio_sandbox::inspect_python_strategy(&adapted);
    let summary = studio_llm::sanitize_neutral_research_text(
        parsed["summary"]
            .as_str()
            .unwrap_or("已完成标准 def generate_signals(bars, params) 契约转译"),
    );
    Ok(Json(json!({
        "adapted_code": adapted,
        "summary": summary,
        "ast_passed": audit.passed,
        "ast_violations": audit.violations,
        "provider_used": provider.display_name,
    })))
}

#[derive(Deserialize)]
pub(super) struct PortfolioBacktestReq {
    symbols: Vec<String>,
    code: String,
    #[serde(default = "default_lb")]
    lookback: usize,
    #[serde(default = "default_top_k")]
    top_k: usize,
    #[serde(default = "default_rebal_days")]
    rebalance_days: usize,
    #[serde(default = "default_slip")]
    slippage_bps: f64,
    #[serde(default)]
    initial_capital: Option<f64>,
    #[serde(default)]
    card_name: String,
    #[serde(default)]
    commit: bool,
}
pub(super) fn default_top_k() -> usize {
    2
}
pub(super) fn default_rebal_days() -> usize {
    5
}

/// 多标的 ETF/股票横截面轮动回测与铸卡入口（`def generate_weights(universe_bars, params)`）。
pub(super) async fn post_portfolio_backtest(
    State(state): State<AppState>,
    Json(req): Json<PortfolioBacktestReq>,
) -> Result<Json<Value>, AppError> {
    let mut syms: Vec<String> = Vec::new();
    for raw in &req.symbols {
        let s = normalize_symbol(raw);
        if analytics::valid_symbol(&s) && !syms.iter().any(|x| x == &s) {
            syms.push(s);
        }
    }
    if syms.len() < 2 || syms.len() > 30 {
        return Err(AppError::bad(
            "invalid_portfolio_symbols",
            "多标的横截面轮动请至少选择 2 只、最多 30 只有效 A 股或 ETF 标的",
        ));
    }
    let raw_code = req.code.trim();
    if raw_code.is_empty() {
        return Err(AppError::bad(
            "empty_code",
            "请先编写或填入标准 def generate_weights(universe_bars, params) 轮动策略代码",
        ));
    }
    if raw_code.len() > 32 * 1024 {
        return Err(AppError::bad("code_too_large", "策略代码超过 32KB 上限"));
    }

    let lookback = req.lookback.clamp(5, 120);
    let top_k = req.top_k.clamp(1, syms.len());
    let rebalance_days = req.rebalance_days.clamp(1, 60);
    let slippage = req.slippage_bps.clamp(0.0, 50.0);
    let scope_key = build_trial_scope_key(&syms, "daily");

    let (profile, constitution, risk_policy, server_trial_count, pool_items, library_curves) =
        store_of(&state)
            .run(move |db| {
                ensure_seeded(db)?;
                let constitution = load_constitution_in_db(db)?;
                let risk_policy = load_active_risk_policy_in_db(db)?;
                let trial_cnt = increment_trial_count_in_db(db, &scope_key)?;
                let cards: Vec<StrategyCard> = load_json_rows(
                    db,
                    "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
                )?;
                let curves: Vec<Vec<f64>> = cards
                    .into_iter()
                    .filter(|c| c.status == "ACTIVE" && c.spark_points.len() >= 4)
                    .map(|c| c.spark_points)
                    .collect();
                Ok((
                    active_profile(db)?,
                    constitution,
                    risk_policy,
                    trial_cnt,
                    load_symbol_pool(db)?,
                    curves,
                ))
            })
            .await?;

    // 并发拉取多标的日线并按公共交易日交集严格对齐（缺真实数据时透明标注并禁止铸卡）
    let fetch_futs = syms.iter().map(|sym| {
        let st = state.clone();
        let sym_c = sym.clone();
        let name = pool_items
            .iter()
            .find(|p| p.symbol == sym_c)
            .map(|p| p.name.clone())
            .or_else(|| {
                BUILTIN_CN_SYMBOLS
                    .iter()
                    .find(|(s, _, _, _)| *s == sym_c)
                    .map(|(_, n, _, _)| (*n).to_owned())
            })
            .unwrap_or_else(|| sym_c.clone());
        async move {
            let (bars_opt, src) = fetch_symbol_daily_bars(&st, &sym_c, 720, 60).await;
            let bars =
                bars_opt.unwrap_or_else(|| studio_backtest::synthetic_bars_for_symbol(&sym_c));
            (sym_c, name, bars, src)
        }
    });
    let fetched = futures_util::future::join_all(fetch_futs).await;
    let all_live = fetched
        .iter()
        .all(|(_, _, _, src)| *src != "synthetic_demo");
    let any_live = fetched
        .iter()
        .any(|(_, _, _, src)| *src != "synthetic_demo");
    let any_byod = fetched.iter().any(|(_, _, _, src)| *src == "local_byod");
    let data_source = if all_live {
        if state.config.has_market_auth() {
            "sparkdata_authenticated"
        } else if any_byod {
            "local_byod"
        } else {
            "sparkdata_public_preview"
        }
    } else if any_live {
        "mixed_live_and_demo"
    } else {
        "synthetic_demo"
    };

    let raw_series: Vec<(String, String, Vec<DailyBar>)> =
        fetched.into_iter().map(|(s, n, b, _)| (s, n, b)).collect();
    let (aligned_syms, aligned_names, aligned_bars) =
        studio_backtest::align_universe_bars(raw_series);
    if aligned_bars.is_empty() || aligned_bars[0].1.len() < 30 {
        return Err(AppError::bad(
            "insufficient_common_bars",
            "所选标的的公共交易日交集不足 30 根，请更换相近上市期的标的组合",
        ));
    }

    let mut banned_flags = Vec::with_capacity(aligned_syms.len());
    let mut all_banned = true;
    let mut first_ban_reason: Option<String> = None;
    for (idx, (s, nm)) in aligned_syms.iter().zip(aligned_names.iter()).enumerate() {
        let bar_ref = aligned_bars
            .get(idx)
            .map(|(_, b)| b.as_slice())
            .unwrap_or(&[]);
        let reason_opt = crate::ashare_rules::check_constitution_entry_ban(s, nm, &constitution)
            .or_else(|| {
                crate::ashare_rules::check_constitution_bar_filters_with_source(
                    s,
                    nm,
                    bar_ref,
                    data_source,
                    true,
                    &constitution,
                )
            });
        match reason_opt {
            Some(reason) => {
                if first_ban_reason.is_none() {
                    first_ban_reason = Some(reason);
                }
                banned_flags.push(true);
            }
            None => {
                all_banned = false;
                banned_flags.push(false);
            }
        }
    }
    let portfolio_ban_reason = if all_banned {
        first_ban_reason.clone()
    } else {
        None
    };

    let mut universe_map = serde_json::Map::new();
    for (sym, bars) in &aligned_bars {
        universe_map.insert(
            sym.clone(),
            serde_json::to_value(bars).unwrap_or(Value::Array(vec![])),
        );
    }
    let universe_json = Value::Object(universe_map);
    let params_json = json!({
        "lookback": lookback,
        "top_k": top_k,
        "rebalance_days": rebalance_days,
        "symbols": aligned_syms,
    });

    let eff_capital = req
        .initial_capital
        .filter(|v| v.is_finite() && *v >= 1_000.0)
        .unwrap_or(constitution.capital_yuan);
    let ast_audit = studio_sandbox::inspect_portfolio_strategy(raw_code);
    let py_exec =
        studio_sandbox::execute_python_portfolio_weights(raw_code, &universe_json, &params_json)
            .await;
    let gates = default_custom_gates();
    let port_has_fin_pit = aligned_bars.iter().any(|(_, bs)| {
        bs.iter()
            .any(|b| b.roe_pit.is_some() || b.rev_yoy_pit.is_some())
    });
    let outcome = studio_backtest::run_multi_asset_backtest_with_policy(
        studio_backtest::PortfolioBacktestParams {
            symbols: &aligned_syms,
            symbol_names: &aligned_names,
            aligned: &aligned_bars,
            code: raw_code,
            lookback,
            top_k,
            rebalance_days,
            slippage_bps: slippage,
            initial_capital: eff_capital,
            trial_count: server_trial_count,
            banned_symbols: &banned_flags,
            entry_ban_reason: portfolio_ban_reason.as_deref(),
            profile: &profile,
            gates: &gates,
            data_source,
            signal_engine: &py_exec.signal_engine,
            precomputed_weights: py_exec.weights,
            lookahead_clean: py_exec.lookahead_clean,
            sandbox_runtime_ms: py_exec.runtime_ms,
            sandbox_error: &py_exec.error,
            ast_audit,
            library_curves: &library_curves,
        },
        Some(&constitution),
        Some(&risk_policy),
    );

    let sandbox_rejection = crate::ashare_rules::classify_sandbox_rejection(
        &outcome.ast_audit,
        &outcome.signal_engine,
        outcome.lookahead_clean,
        &outcome.sandbox_error,
    );
    let can_mint = sandbox_rejection.is_none()
        && portfolio_ban_reason.is_none()
        && outcome.tier_report.can_mint;
    let reject_reason = if let Some((_, msg)) = sandbox_rejection {
        msg
    } else if let Some(bmsg) = portfolio_ban_reason {
        bmsg
    } else if !outcome.tier_report.can_mint {
        outcome.tier_report.cap_reason.clone()
    } else {
        String::new()
    };

    let safe_name: String = if req.card_name.trim().is_empty() {
        format!("多标的轮动 Top-{}（{}只）", top_k, aligned_syms.len())
    } else {
        let (s1, _) = sparkdata_harness::sanitize_public_export_text(req.card_name.trim());
        studio_llm::sanitize_neutral_research_text(&s1)
            .chars()
            .take(36)
            .collect()
    };

    let mut committed_id: Option<String> = None;
    let mut minted_card_val = Value::Null;
    let mut updated_strategies: Option<Vec<StrategyCard>> = None;

    if req.commit && can_mint {
        let cid = format!("rotm_{}", &Uuid::new_v4().simple().to_string()[..6]);
        let passed_cnt = outcome.gate_results.iter().filter(|g| g.passed).count();
        let total_cnt = outcome.gate_results.len();
        let spark: Vec<f64> = outcome
            .curve
            .iter()
            .step_by((outcome.curve.len() / 12).max(1))
            .map(|pt| pt.strategy_nav)
            .collect();
        let new_card = StrategyCard {
            id: cid.clone(),
            tier: outcome.suggested_tier.clone(),
            name: safe_name.clone(),
            status: "READY".into(),
            gates_label: format!("{passed_cnt}/{total_cnt} 轮动实测"),
            prompt_dna: format!(
                "Rotation Top-{top_k} · LB={lookback} · Rebal={rebalance_days}d · {}",
                aligned_syms.join("/")
            ),
            models: "多标的横截面轮动引擎 · 本机隔离沙箱".into(),
            data_deps: "SparkData (基础行情)".into(),
            market_scope: format!("中国市场 · {} 只标的横截面轮动", aligned_syms.len()),
            cagr: outcome.cagr_pct,
            oos_sharpe: outcome.oos_sharpe,
            max_dd: outcome.max_drawdown_pct,
            corr: outcome.corr_estimate,
            quota: 0,
            params: outcome.param_count as i64,
            code: raw_code.to_owned(),
            custom_gates: gates,
            annual_returns: outcome.annual_returns.clone(),
            spark_points: if spark.len() >= 4 {
                spark
            } else {
                vec![1.0, 1.03, 1.06, 1.09]
            },
            created_at: now_date(),
            incubation_days: 0,
            incubation_nav: 1.0,
            incubation_max_dd: 0.0,
            incubation_last_date: String::new(),
            incubation_last_wall_date: String::new(),
            incubation_log: vec![],
            crown_verified: false,
            proven_30d: false,
            origin_tag: "🌐 多标的轮动".into(),
            community_source_id: String::new(),
            is_builtin_example: false,
            evidence_level: outcome.tier_report.evidence_level.clone(),
            bar_count: outcome.bar_count,
            date_range: outcome.date_range.clone(),
            server_trial_count,
            holdout_days: outcome.tier_report.holdout_days,
            incubation_last_error: String::new(),
            target_symbol: aligned_syms.first().cloned().unwrap_or_default(),
            universe_symbols: aligned_syms.clone(),
        };
        minted_card_val = serde_json::to_value(&new_card).unwrap_or(Value::Null);
        let cards = store_of(&state)
            .run(move |db| {
                let body = serde_json::to_string(&new_card).map_err(|_| failure())?;
                db.execute(
                    "INSERT INTO strategy_cards(id,body_json,created_at) VALUES(?1,?2,?3)",
                    params![new_card.id, body, new_card.created_at],
                )
                .map_err(|_| failure())?;
                load_json_rows::<StrategyCard>(
                    db,
                    "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
                )
            })
            .await?;
        committed_id = Some(cid);
        updated_strategies = Some(cards);
    }

    let tier_report = outcome.tier_report.clone();
    Ok(Json(json!({
        "can_mint": can_mint,
        "reject_reason": reject_reason,
        "server_trial_count": server_trial_count,
        "evaluated_name": safe_name,
        "suggested_tier": if can_mint { outcome.suggested_tier.clone() } else { "REJECTED".into() },
        "tier_report": tier_report,
        "committed_id": committed_id,
        "minted_card": minted_card_val,
        "outcome": outcome,
        "strategies": updated_strategies,
        "effective_portfolio_cap_pct": risk_policy.single_cap_pct,
        "risk_policy_applied": risk_policy.to_audit_json(port_has_fin_pit, &[]),
    })))
}

// ==================== 多轮「有界研发」后端持久化异步任务引擎 ====================

fn bounded_job_cancels()
-> &'static std::sync::Mutex<HashMap<String, std::sync::Arc<std::sync::atomic::AtomicBool>>> {
    static MAP: std::sync::OnceLock<
        std::sync::Mutex<HashMap<String, std::sync::Arc<std::sync::atomic::AtomicBool>>>,
    > = std::sync::OnceLock::new();
    MAP.get_or_init(|| std::sync::Mutex::new(HashMap::new()))
}

/// 优雅关机前中止所有正在运行的有界研发后台任务并落盘状态。
pub(super) async fn cancel_all_running_bounded_jobs(state: &AppState) {
    if let Ok(guard) = bounded_job_cancels().lock() {
        for flag in guard.values() {
            flag.store(true, std::sync::atomic::Ordering::SeqCst);
        }
    }
    let _ = store_of(state)
        .run(|db| {
            let ts = now_iso();
            let _ = db.execute(
                "UPDATE studio_bounded_jobs SET status='cancelled', updated_at=?1 WHERE status='running'",
                params![ts],
            );
            if let Ok(Some(mut job)) = load_latest_bounded_job_in_db(db)
                && job["status"].as_str() == Some("running")
            {
                if let Some(obj) = job.as_object_mut() {
                    obj.insert("status".into(), json!("cancelled"));
                    obj.insert("phase".into(), json!("finished"));
                    obj.insert(
                        "status_line".into(),
                        json!("服务已优雅退出，后台有界研发任务已安全保存并中止"),
                    );
                    obj.insert("updated_at".into(), json!(now_iso()));
                }
                let _ = save_bounded_job_guarded_in_db(db, &job, false);
            }
            Ok(())
        })
        .await;
}

#[derive(Deserialize)]
pub(super) struct BoundedJobReq {
    #[serde(default)]
    symbol: String,
    #[serde(default)]
    strategy_name: String,
    #[serde(default)]
    prompt_dna: String,
    #[serde(default)]
    user_instruction: String,
    #[serde(default)]
    current_code: String,
    #[serde(default = "default_kind")]
    strategy_kind: String,
    #[serde(default)]
    data_modules: Vec<String>,
    #[serde(default = "default_orch_mode")]
    orch_mode: String,
    #[serde(default = "default_writer_name")]
    writer_model: String,
    #[serde(default = "default_reviewer_name")]
    reviewer_model: String,
    #[serde(default)]
    optimizer_model: String,
    #[serde(default)]
    models_label: String,
    #[serde(default)]
    data_deps: String,
    #[serde(default = "default_max_rounds")]
    max_rounds: usize,
    #[serde(default = "default_stop_on_pass")]
    stop_on_pass: bool,
    #[serde(default = "default_lb")]
    lookback: usize,
    #[serde(default = "default_sl")]
    stop_loss: f64,
    #[serde(default)]
    gates: Vec<CustomGateSpec>,
    #[serde(default)]
    timeframe: String,
    #[serde(default)]
    stress_preset: String,
    #[serde(default)]
    start_date: String,
    #[serde(default)]
    end_date: String,
    /// 为 `true` 时严格仅做原样沙箱回测与 6 关检验，绝不触发 `post_lab_evolve` 改写或覆写用户源码（用于人工为主模式）。
    #[serde(default)]
    verify_only: bool,
}

fn default_stop_on_pass() -> bool {
    true
}

pub(super) fn save_bounded_job_in_db(db: &mut Connection, job: &Value) -> Result<(), AppError> {
    save_bounded_job_guarded_in_db(db, job, true)
}

/// 持久化有界研发任务至专属 `studio_bounded_jobs` 表（彻底与旧版 `jobs` 表隔离），
/// 并在 `force_latest=false` 时校验 `bounded_job_latest` 仍属于同一任务 ID，防止旧任务退出时顶掉新任务。
pub(super) fn save_bounded_job_guarded_in_db(
    db: &mut Connection,
    job: &Value,
    force_latest: bool,
) -> Result<(), AppError> {
    ensure_seeded(db)?;
    let id = job["id"].as_str().unwrap_or("bjob_unknown");
    let target = job["symbol"]
        .as_str()
        .unwrap_or(crate::ashare_rules::DEFAULT_PUBLIC_PREVIEW_SYMBOL);
    let status = job["status"].as_str().unwrap_or("running");
    let now = now_iso();
    let created = job["started_at"].as_str().unwrap_or(&now);
    let body = serde_json::to_string(job).map_err(|_| failure())?;
    db.execute(
        "INSERT INTO studio_bounded_jobs(id,symbol,status,body_json,created_at,updated_at) VALUES(?1,?2,?3,?4,?5,?6)
         ON CONFLICT(id) DO UPDATE SET status=excluded.status, body_json=excluded.body_json, updated_at=excluded.updated_at",
        params![id, target, status, body, created, now],
    )
    .map_err(|_| failure())?;
    let should_update_latest = if force_latest {
        true
    } else {
        let cur = get_kv(db, "bounded_job_latest", Value::Null).unwrap_or(Value::Null);
        cur["id"].as_str().is_none_or(|cur_id| cur_id == id)
    };
    if should_update_latest {
        set_kv(db, "bounded_job_latest", job)?;
    }
    Ok(())
}

pub(super) fn load_latest_bounded_job_in_db(
    db: &mut Connection,
) -> Result<Option<Value>, AppError> {
    ensure_seeded(db)?;
    let raw: Option<String> = db
        .query_row(
            "SELECT value_json FROM studio_kv WHERE key='bounded_job_latest'",
            [],
            |r| r.get(0),
        )
        .optional()
        .map_err(|_| failure())?;
    let Some(txt) = raw else {
        return Ok(None);
    };
    let mut job: Value = serde_json::from_str(&txt).map_err(|_| failure())?;
    if job["status"].as_str() == Some("running") {
        let id = job["id"].as_str().unwrap_or("").to_owned();
        let still_alive = bounded_job_cancels()
            .lock()
            .map(|m| m.contains_key(&id))
            .unwrap_or(false);
        if !still_alive {
            if let Some(obj) = job.as_object_mut() {
                obj.insert("status".into(), Value::String("interrupted".into()));
                obj.insert("phase".into(), Value::String("finished".into()));
                obj.insert(
                    "status_line".into(),
                    Value::String(
                        "上次后台闯关因服务重启中断，已保留最后轮次状态，可一键重新启动".into(),
                    ),
                );
                obj.insert("updated_at".into(), Value::String(now_iso()));
            }
            let _ = save_bounded_job_in_db(db, &job);
        }
    }
    Ok(Some(job))
}

fn sample_spark_points_from_outcome(outcome: &Value) -> Vec<f64> {
    let pts: Vec<f64> = outcome["curve"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|p| p["strategy_nav"].as_f64())
        .collect();
    if pts.len() <= 24 {
        return pts;
    }
    let step = (pts.len() as f64) / 24.0;
    (0..24)
        .map(|i| pts[((i as f64) * step).floor() as usize].min(100.0))
        .collect()
}

pub(super) async fn post_start_bounded_job(
    State(state): State<AppState>,
    Json(req): Json<BoundedJobReq>,
) -> Result<Json<Value>, AppError> {
    let sym = resolve_lab_symbol(&req.symbol);
    let verify_only = req.verify_only;
    let max_rounds = if verify_only {
        1
    } else {
        req.max_rounds.clamp(1, 20)
    };
    let mut gates = if req.gates.is_empty() {
        default_custom_gates()
    } else {
        req.gates
    };
    if !gates.iter().any(|g| g.metric == "ast") {
        gates.insert(0, default_custom_gates().remove(0));
    }
    gates.truncate(10);
    for g in &mut gates {
        if g.metric == "ast" {
            g.enabled = true;
            g.locked = true;
        }
    }
    let closed_cnt = gates.iter().filter(|g| g.enabled || g.locked).count();
    if closed_cnt < 2 {
        return Err(AppError::bad(
            "too_few_active_gates",
            "策略闯关至少须保留 2 道闭合闸门（含 AST 安全沙箱），请先闭合至少 1 道敞开的闸门或恢复默认",
        ));
    }
    let (sss_eligible, _) = studio_backtest::evaluate_sss_eligibility(&gates);
    let job_id = format!("bjob_{}", &Uuid::new_v4().simple().to_string()[..8]);
    let started_at = now_iso();
    let base_name = if req.strategy_name.trim().is_empty() {
        "有界研发策略".to_owned()
    } else {
        req.strategy_name.trim().to_owned()
    };

    // 取消此前仍在运行中的旧有界任务，清理过期标记并同步更新专属表旧行状态，避免并发争抢与残留
    if let Ok(mut guard) = bounded_job_cancels().lock() {
        for flag in guard.values() {
            flag.store(true, std::sync::atomic::Ordering::SeqCst);
        }
        guard.clear();
        guard.insert(
            job_id.clone(),
            std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false)),
        );
    }
    let cancel_flag = bounded_job_cancels()
        .lock()
        .ok()
        .and_then(|g| g.get(&job_id).cloned())
        .unwrap_or_else(|| std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false)));

    let initial_job = json!({
        "id": job_id,
        "status": "running",
        "symbol": sym,
        "strategy_name": base_name,
        "max_rounds": max_rounds,
        "verify_only": verify_only,
        "stop_on_pass": req.stop_on_pass,
        "current_round": 0,
        "phase": "initializing",
        "status_line": format!(
            "后台任务已入队（最多 {max_rounds} 轮 · {closed_cnt}/{} 道闭合闸门 · 切页或刷新不中断）…",
            gates.len()
        ),
        "promoted_count": 0,
        "last_promoted_name": "",
        "last_promoted_tier": "",
        "sss_eligible": sss_eligible,
        "last_defeat_summary": "",
        "current_code": req.current_code,
        "last_outcome": Value::Null,
        "review_outcome": "",
        "review_trace": [],
        "hard_block_card": Value::Null,
        "events": [],
        "started_at": started_at,
        "updated_at": started_at,
    });

    let init_clone = initial_job.clone();
    store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let _ = db.execute(
                "UPDATE studio_bounded_jobs SET status='cancelled', updated_at=?1 WHERE status='running'",
                params![now_iso()],
            );
            save_bounded_job_guarded_in_db(db, &init_clone, true)
        })
        .await?;

    // 在 Tokio 后台协程运行真实多轮有界研发循环（外循环 1~3 轮 × 内循环最多 2 轮红蓝打回），每步实时写回 SQLite
    let st_bg = state.clone();
    let job_id_bg = job_id.clone();
    let sym_bg = sym.clone();
    let job_state_shared = std::sync::Arc::new(tokio::sync::Mutex::new(initial_job.clone()));
    let progress_sink = LabProgressSink {
        store: store_of(&st_bg),
        job_state: job_state_shared.clone(),
        cancel_flag: cancel_flag.clone(),
    };
    let mut cur_code = req.current_code;
    let mut cur_kind = req.strategy_kind;
    let mut cur_lookback = req.lookback;
    let mut cur_stop_loss = req.stop_loss;
    let data_modules = if req.data_modules.is_empty() {
        vec!["basic".to_owned()]
    } else {
        req.data_modules
    };
    let prompt_dna = req.prompt_dna;
    let user_instruction = req.user_instruction;
    let orch_mode = req.orch_mode;
    let writer_model = req.writer_model;
    let reviewer_model = req.reviewer_model;
    let optimizer_model = req.optimizer_model;
    let models_label = if req.models_label.trim().is_empty() {
        format!("{writer_model} × {reviewer_model}")
    } else {
        req.models_label
    };
    let data_deps = if req.data_deps.trim().is_empty() {
        "SparkData (基础行情)".into()
    } else {
        req.data_deps
    };
    let stop_on_pass = req.stop_on_pass;
    let timeframe = req.timeframe;
    let stress_preset = req.stress_preset;
    let start_date = req.start_date;
    let end_date = req.end_date;

    tokio::spawn(async move {
        let mut prev_outcome: Option<Value> = None;
        let mut promoted_cnt: usize = 0;
        let mut events: Vec<Value> = Vec::new();
        let mut was_cancelled = false;
        let mut terminated_by_hard_block = false;
        let mut consecutive_hard_blocks: usize = 0;
        let mut best_train_val_sharpe = f64::NEG_INFINITY;
        let mut best_candidate_round: usize = 0;

        for r in 1..=max_rounds {
            if cancel_flag.load(std::sync::atomic::Ordering::SeqCst) {
                was_cancelled = true;
                break;
            }
            let mut round_reviewer_notes = String::new();
            let mut round_review_outcome = String::new();
            let mut round_review_trace: Vec<Value> = Vec::new();

            if verify_only {
                events.push(json!({
                    "round": r,
                    "role": "system",
                    "text": "人工为主原样验真：已跳过 AI/离线改写，保留你的原始源码直接送入 6 关防坑检验",
                    "llm_mode": "manual_verify_only",
                    "provider_used": "本机原样验真（不改源码）",
                }));
            } else {
                let snap = {
                    let mut guard = job_state_shared.lock().await;
                    if let Some(obj) = guard.as_object_mut() {
                        obj.insert("current_round".into(), json!(r));
                        obj.insert("phase".into(), json!("evolving"));
                        obj.insert(
                            "status_line".into(),
                            json!(format!(
                                "⚡ 第 {r}/{max_rounds} 轮 · 正在召回历史经验并启动蓝红内审闭环…"
                            )),
                        );
                        obj.insert("updated_at".into(), json!(now_iso()));
                    }
                    guard.clone()
                };
                if cancel_flag.load(std::sync::atomic::Ordering::SeqCst) {
                    was_cancelled = true;
                    break;
                }
                let _ = store_of(&st_bg)
                    .run(move |db| save_bounded_job_guarded_in_db(db, &snap, false))
                    .await;

                let evolve_req = LabEvolveReq {
                    round: r,
                    max_rounds,
                    symbol: sym_bg.clone(),
                    prompt_dna: prompt_dna.clone(),
                    user_instruction: user_instruction.clone(),
                    current_code: cur_code.clone(),
                    strategy_kind: cur_kind.clone(),
                    data_modules: data_modules.clone(),
                    orch_mode: orch_mode.clone(),
                    writer_model: writer_model.clone(),
                    reviewer_model: reviewer_model.clone(),
                    optimizer_model: optimizer_model.clone(),
                    prev_outcome: prev_outcome.clone(),
                    timeframe: timeframe.clone(),
                    skip_trial_increment: true,
                };
                match run_lab_evolve_core(
                    &st_bg,
                    evolve_req,
                    Some(cancel_flag.clone()),
                    Some(progress_sink.clone()),
                    2,
                )
                .await
                {
                    Ok(ev) => {
                        if ev["cancelled"].as_bool() == Some(true) {
                            was_cancelled = true;
                            break;
                        }
                        round_reviewer_notes =
                            ev["reviewer_notes"].as_str().unwrap_or("").to_owned();
                        round_review_outcome =
                            ev["review_outcome"].as_str().unwrap_or("").to_owned();
                        round_review_trace =
                            ev["review_trace"].as_array().cloned().unwrap_or_default();

                        if ev["hard_blocked"].as_bool() == Some(true) {
                            // 档位 A 硬熔断：绝不覆写 cur_code、绝不进真回测、绝不铸卡、不增 DSR 账本
                            consecutive_hard_blocks += 1;
                            let b_reason = ev["block_reason"]
                                .as_str()
                                .unwrap_or("内审触发安全/规则硬熔断")
                                .to_owned();
                            let b_issues =
                                ev["block_issues"].as_array().cloned().unwrap_or_default();
                            events.push(json!({
                                "round": r,
                                "role": "system",
                                "text": format!(
                                    "🛑 第 {r}/{max_rounds} 轮触发硬熔断拦截（{}）：{b_reason}（已保留原安全源码，未计入回测与试错账本）",
                                    round_review_outcome
                                ),
                                "llm_mode": ev["llm_mode"],
                                "provider_used": ev["provider_used"],
                                "reviewer_notes": round_reviewer_notes,
                                "review_outcome": round_review_outcome,
                                "review_trace": round_review_trace,
                                "hard_blocked": true,
                                "block_reason": b_reason,
                                "block_issues": b_issues,
                            }));
                            prev_outcome = Some(json!({
                                "all_gates_passed": false,
                                "hard_blocked": true,
                                "review_outcome": round_review_outcome,
                                "reviewer_notes": round_reviewer_notes,
                                "block_reason": b_reason,
                                "block_issues": b_issues,
                            }));
                            let should_stop = consecutive_hard_blocks >= 2 || r >= max_rounds;
                            let hard_card = json!({
                                "round": r,
                                "review_outcome": round_review_outcome,
                                "reason": b_reason,
                                "issues": b_issues,
                                "consecutive_hard_blocks": consecutive_hard_blocks,
                            });
                            let snap = {
                                let mut guard = job_state_shared.lock().await;
                                if let Some(obj) = guard.as_object_mut() {
                                    obj.insert(
                                        "review_outcome".into(),
                                        json!(round_review_outcome),
                                    );
                                    obj.insert("review_trace".into(), json!(round_review_trace));
                                    obj.insert("hard_block_card".into(), hard_card);
                                    obj.insert("events".into(), json!(events));
                                    obj.insert(
                                        "last_defeat_summary".into(),
                                        json!(format!("安全/风控硬拦截：{b_reason}")),
                                    );
                                    if should_stop {
                                        obj.insert("status".into(), json!("completed"));
                                        obj.insert("phase".into(), json!("hard_blocked"));
                                        obj.insert(
                                            "status_line".into(),
                                            json!(format!(
                                                "🛑 第 {r}/{max_rounds} 轮连续触发安全/风控硬拦截（{consecutive_hard_blocks} 轮），已自动中止防止空烧额度"
                                            )),
                                        );
                                    } else {
                                        obj.insert("phase".into(), json!("hard_blocked"));
                                        obj.insert(
                                            "status_line".into(),
                                            json!(format!(
                                                "🛑 第 {r}/{max_rounds} 轮被内审硬拦截，已携拦截原因进入第 {} 轮重写…",
                                                r + 1
                                            )),
                                        );
                                    }
                                    obj.insert("updated_at".into(), json!(now_iso()));
                                }
                                guard.clone()
                            };
                            let _ = store_of(&st_bg)
                                .run(move |db| save_bounded_job_guarded_in_db(db, &snap, false))
                                .await;
                            if should_stop {
                                terminated_by_hard_block = true;
                                break;
                            }
                            continue;
                        }

                        consecutive_hard_blocks = 0;
                        if let Some(nc) = ev["code"].as_str()
                            && !nc.trim().is_empty()
                        {
                            cur_code = nc.trim().to_owned();
                        }
                        cur_lookback = ev["suggested_lookback"]
                            .as_u64()
                            .map(|x| x as usize)
                            .unwrap_or(cur_lookback);
                        cur_stop_loss = ev["suggested_stop_loss"].as_f64().unwrap_or(cur_stop_loss);
                        if let Some(sk) = ev["suggested_strategy_kind"].as_str() {
                            cur_kind = sk.to_owned();
                        }
                        let mut text_line = ev["hypothesis"]
                            .as_str()
                            .unwrap_or("本轮源码已更新，送入隔离沙箱校验")
                            .to_owned();
                        if round_review_outcome == "advisory_override" {
                            text_line = format!(
                                "{text_line}（⚠ 红队二审保留意见，已交由 6 关真回测客观终裁）"
                            );
                        }
                        events.push(json!({
                            "round": r,
                            "role": "system",
                            "text": text_line,
                            "llm_mode": ev["llm_mode"],
                            "provider_used": ev["provider_used"],
                            "reviewer_notes": round_reviewer_notes,
                            "review_outcome": round_review_outcome,
                            "review_trace": round_review_trace,
                            "hard_blocked": false,
                            "family_warning": ev["family_warning"],
                            "memory_count": ev["memory_hits"].as_array().map(|a| a.len()).unwrap_or(0),
                            "code_diff": ev["code_diff"],
                            "added_lines": ev["added_lines"],
                            "removed_lines": ev["removed_lines"],
                        }));
                    }
                    Err(err) => {
                        events.push(json!({
                            "round": r,
                            "role": "system",
                            "text": format!("第 {r}/{max_rounds} 轮改写调用受阻（{}），沿用当前源码进入沙箱验证", err.message),
                        }));
                    }
                }
            }

            if cancel_flag.load(std::sync::atomic::Ordering::SeqCst) {
                was_cancelled = true;
                break;
            }
            let snap = {
                let mut guard = job_state_shared.lock().await;
                if let Some(obj) = guard.as_object_mut() {
                    obj.insert("phase".into(), json!("backtesting"));
                    obj.insert("current_code".into(), json!(cur_code));
                    obj.insert("review_outcome".into(), json!(round_review_outcome));
                    obj.insert("review_trace".into(), json!(round_review_trace));
                    obj.insert("events".into(), json!(events));
                    obj.insert(
                        "status_line".into(),
                        json!(format!("🚀 第 {r}/{max_rounds} 轮 · 隔离 Python 沙箱执行并校验 {closed_cnt} 道闭合硬闸门…")),
                    );
                    obj.insert("updated_at".into(), json!(now_iso()));
                }
                guard.clone()
            };
            let _ = store_of(&st_bg)
                .run(move |db| save_bounded_job_guarded_in_db(db, &snap, false))
                .await;

            let bt_req = BacktestReq {
                symbol: sym_bg.clone(),
                strategy_kind: cur_kind.clone(),
                code: cur_code.clone(),
                lookback: cur_lookback,
                stop_loss: cur_stop_loss,
                slippage_bps: 5.0,
                initial_capital: None,
                gates: gates.clone(),
                trial_count: r,
                data_modules: data_modules.clone(),
                timeframe: timeframe.clone(),
                stress_preset: stress_preset.clone(),
                start_date: start_date.clone(),
                end_date: end_date.clone(),
            };
            let bt_val = match post_backtest(State(st_bg.clone()), Json(bt_req)).await {
                Ok(Json(v)) => v,
                Err(err) => {
                    let snap = {
                        let mut guard = job_state_shared.lock().await;
                        if let Some(obj) = guard.as_object_mut() {
                            obj.insert("status".into(), json!("failed"));
                            obj.insert("phase".into(), json!("finished"));
                            obj.insert(
                                "status_line".into(),
                                json!(format!("第 {r} 轮回测异常：{}", err.message)),
                            );
                            obj.insert("updated_at".into(), json!(now_iso()));
                        }
                        guard.clone()
                    };
                    let _ = store_of(&st_bg)
                        .run(move |db| save_bounded_job_guarded_in_db(db, &snap, false))
                        .await;
                    break;
                }
            };
            if cancel_flag.load(std::sync::atomic::Ordering::SeqCst) {
                was_cancelled = true;
                break;
            }

            // 严格仅依据前 80% 研发集（train_val_sharpe）追踪最优候选轮次，严禁偷看后 20% 冻结盲测段择优
            let cur_tv_sharpe = bt_val["train_val_sharpe"].as_f64().unwrap_or(0.0);
            if cur_tv_sharpe > best_train_val_sharpe {
                best_train_val_sharpe = cur_tv_sharpe;
                best_candidate_round = r;
            }
            {
                let mut guard = job_state_shared.lock().await;
                if let Some(obj) = guard.as_object_mut() {
                    obj.insert("best_train_val_sharpe".into(), json!(best_train_val_sharpe));
                    obj.insert("best_candidate_round".into(), json!(best_candidate_round));
                }
            }
            let mut next_prev = bt_val.clone();
            if let Some(obj) = next_prev.as_object_mut() {
                if !round_reviewer_notes.is_empty() {
                    obj.insert("reviewer_notes".into(), json!(round_reviewer_notes));
                }
                if !round_review_outcome.is_empty() {
                    obj.insert("review_outcome".into(), json!(round_review_outcome));
                }
            }
            prev_outcome = Some(next_prev);

            let all_passed = bt_val["all_gates_passed"].as_bool().unwrap_or(false);
            let can_mint = bt_val["can_mint"]
                .as_bool()
                .or_else(|| bt_val["tier_report"]["can_mint"].as_bool())
                .unwrap_or(false);
            let sss_ok = bt_val["sss_eligible"].as_bool().unwrap_or(sss_eligible);
            let eng = bt_val["signal_engine"].as_str().unwrap_or("python_sandbox");
            let ms = bt_val["sandbox_runtime_ms"].as_u64().unwrap_or(0);
            let eng_label = match eng {
                "python_sandbox" => format!("Python 隔离沙箱 {ms}ms"),
                "python_missing" => "未检测到 Python 3.10+ 运行时".into(),
                "python_sandbox_error" => "Python 沙箱运行异常".into(),
                _ => "无代码预览轨".into(),
            };

            if all_passed && can_mint {
                if cancel_flag.load(std::sync::atomic::Ordering::SeqCst) {
                    was_cancelled = true;
                    break;
                }
                let forged_name = if r == 1 {
                    base_name.clone()
                } else {
                    format!("{base_name} · R{r}")
                };
                let forged_name: String = forged_name.chars().take(40).collect();
                let mut tier = bt_val["tier_report"]["tier"]
                    .as_str()
                    .or_else(|| bt_val["suggested_tier"].as_str())
                    .unwrap_or(if sss_ok { "S" } else { "A" })
                    .to_owned();
                let gate_res = bt_val["gate_results"]
                    .as_array()
                    .cloned()
                    .unwrap_or_default();
                let closed_res: Vec<_> = gate_res
                    .iter()
                    .filter(|g| g["skipped"].as_bool() != Some(true))
                    .collect();
                let skipped_cnt = gate_res.len().saturating_sub(closed_res.len());
                let pass_cnt = closed_res
                    .iter()
                    .filter(|g| g["passed"].as_bool() == Some(true))
                    .count();
                let gates_label = if skipped_cnt > 0 {
                    format!("{pass_cnt}/{} 过闸（{skipped_cnt} 敞开）", closed_res.len())
                } else {
                    format!("{pass_cnt}/{} 全过闸", closed_res.len())
                };
                let annual_returns: Vec<(String, f64)> = bt_val["annual_returns"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(|pair| {
                        let arr = pair.as_array()?;
                        Some((arr.first()?.as_str()?.to_owned(), arr.get(1)?.as_f64()?))
                    })
                    .collect();
                let regime_stress: Vec<studio_backtest::RegimeStressItem> =
                    serde_json::from_value(bt_val["regime_stress"].clone()).unwrap_or_default();
                let spark_points = sample_spark_points_from_outcome(&bt_val);
                let curve_arr = bt_val["curve"].as_array();
                let date_range = curve_arr
                    .and_then(|a| {
                        let f = a.first()?["date"].as_str()?;
                        let l = a.last()?["date"].as_str()?;
                        Some(format!("{f} ~ {l}"))
                    })
                    .unwrap_or_default();
                let forge_req = ForgeReq {
                    name: forged_name.clone(),
                    prompt_dna: format!("策略基因 · {base_name}"),
                    models: models_label.clone(),
                    code: cur_code.clone(),
                    tier: tier.clone(),
                    cagr: bt_val["cagr_pct"].as_f64().unwrap_or(0.0),
                    oos_sharpe: bt_val["oos_sharpe"].as_f64().unwrap_or(0.0),
                    max_dd: bt_val["max_drawdown_pct"].as_f64().unwrap_or(0.0),
                    corr: bt_val["corr_estimate"].as_f64().unwrap_or(0.0),
                    gates_label,
                    symbol: sym_bg.clone(),
                    data_deps: data_deps.clone(),
                    market_scope: format!("中国市场 · {sym_bg} 后台有界研发 R{r} 过闸"),
                    params: bt_val["param_count"].as_i64().unwrap_or(3),
                    custom_gates: gates.clone(),
                    annual_returns,
                    spark_points,
                    dsr_prob: bt_val["dsr_prob"].as_f64(),
                    wf_oos_min_sharpe: bt_val["wf_oos_min_sharpe"].as_f64(),
                    bar_count: bt_val["bar_count"].as_u64().map(|n| n as usize),
                    trades_count: bt_val["trades_count"].as_u64().map(|n| n as usize),
                    data_source: bt_val["data_source"].as_str().map(ToOwned::to_owned),
                    signal_engine: bt_val["signal_engine"].as_str().map(ToOwned::to_owned),
                    lookahead_clean: bt_val["lookahead_clean"].as_bool(),
                    sandbox_error: bt_val["sandbox_error"].as_str().map(ToOwned::to_owned),
                    date_range,
                    server_trial_count: bt_val["server_trial_count"].as_u64().map(|n| n as usize),
                    holdout_days: bt_val["holdout_days"].as_u64().map(|n| n as usize),
                    gates_passed: Some(pass_cnt),
                    gates_total: Some(closed_res.len().max(1)),
                    regime_stress,
                };
                let cap_note = if !sss_ok {
                    "（自定义考场公平性封顶最高 A 级）"
                } else if tier == "B" {
                    "（短样本体验封顶 B 级）"
                } else {
                    ""
                };
                match post_forge_card(State(st_bg.clone()), Json(forge_req)).await {
                    Ok(Json(forged_val)) => {
                        if let Some(real_t) = forged_val["tier"].as_str() {
                            tier = real_t.to_owned();
                        }
                        promoted_cnt += 1;
                        events.push(json!({
                            "round": r,
                            "role": "system",
                            "text": format!(
                                "🏆 第 {r}/{max_rounds} 轮全过闸（{tier} 级{cap_note} · {eng_label} · 年化 {}% · 回撤 {}% · DSR {}），已自动铸卡「{forged_name}」入库策略资产库！",
                                bt_val["cagr_pct"], bt_val["max_drawdown_pct"], bt_val["dsr_prob"]
                            ),
                        }));
                    }
                    Err(err) => {
                        events.push(json!({
                            "round": r,
                            "role": "system",
                            "text": format!(
                                "⚠ 第 {r}/{max_rounds} 轮已过闸，但自动铸卡入库失败：{}",
                                err.message
                            ),
                        }));
                    }
                }
                if cancel_flag.load(std::sync::atomic::Ordering::SeqCst) {
                    was_cancelled = true;
                    break;
                }
                let snap = {
                    let mut guard = job_state_shared.lock().await;
                    if let Some(obj) = guard.as_object_mut() {
                        obj.insert("phase".into(), json!("passed"));
                        obj.insert("promoted_count".into(), json!(promoted_cnt));
                        obj.insert("last_promoted_name".into(), json!(forged_name));
                        obj.insert("last_promoted_tier".into(), json!(tier));
                        obj.insert("sss_eligible".into(), json!(sss_ok));
                        obj.insert("last_defeat_summary".into(), json!(""));
                        obj.insert("hard_block_card".into(), Value::Null);
                        obj.insert("last_outcome".into(), bt_val);
                        obj.insert("events".into(), json!(events));
                        obj.insert(
                            "status_line".into(),
                            json!(format!("🏆 第 {r}/{max_rounds} 轮破闸通关（{tier} 级{cap_note}）并自动铸卡入库！")),
                        );
                        obj.insert("updated_at".into(), json!(now_iso()));
                    }
                    guard.clone()
                };
                let _ = store_of(&st_bg)
                    .run(move |db| save_bounded_job_guarded_in_db(db, &snap, false))
                    .await;
                if stop_on_pass {
                    break;
                }
            } else {
                let cap_reason = bt_val["tier_report"]["cap_reason"]
                    .as_str()
                    .unwrap_or("")
                    .to_owned();
                let failed_names: Vec<String> = bt_val["gate_results"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter(|g| {
                        g["skipped"].as_bool() != Some(true) && g["passed"].as_bool() != Some(true)
                    })
                    .take(2)
                    .map(|g| {
                        format!(
                            "{}({} / 要求 {})",
                            g["name"].as_str().unwrap_or("闸门"),
                            g["actual_label"].as_str().unwrap_or("未过"),
                            g["rule_label"].as_str().unwrap_or("")
                        )
                    })
                    .collect();
                let failed_summary = if failed_names.is_empty() && !can_mint {
                    if cap_reason.is_empty() {
                        "离线合成演示行情禁止铸卡入库".to_owned()
                    } else {
                        cap_reason
                    }
                } else {
                    failed_names.join("、")
                };
                let sb_err = bt_val["sandbox_error"].as_str().unwrap_or("");
                let defeat = if sb_err.is_empty() {
                    format!("止步于 {failed_summary}")
                } else {
                    format!("止步于 {failed_summary} · {sb_err}")
                };
                events.push(json!({
                    "round": r,
                    "role": "system",
                    "text": format!(
                        "💥 第 {r}/{max_rounds} 轮闯关受阻（{eng_label} · {failed_summary}），{}",
                        if r < max_rounds {
                            format!("已沉淀失败记忆并进入第 {} 轮改写…", r + 1)
                        } else {
                            "已达有界研发上限自动收手。".into()
                        }
                    ),
                }));
                let snap = {
                    let mut guard = job_state_shared.lock().await;
                    if let Some(obj) = guard.as_object_mut() {
                        obj.insert("phase".into(), json!("blocked"));
                        obj.insert("last_defeat_summary".into(), json!(defeat));
                        obj.insert("last_outcome".into(), bt_val);
                        obj.insert("events".into(), json!(events));
                        obj.insert(
                            "status_line".into(),
                            json!(if r < max_rounds {
                                format!("💥 第 {r}/{max_rounds} 轮受阻于 {failed_summary} · 正发起第 {} 轮冲刺…", r + 1)
                            } else {
                                format!("💥 {max_rounds}/{max_rounds} 轮冲刺结束 · 未能突破 {failed_summary}（已禁止铸卡入库）")
                            }),
                        );
                        obj.insert("updated_at".into(), json!(now_iso()));
                    }
                    guard.clone()
                };
                if cancel_flag.load(std::sync::atomic::Ordering::SeqCst) {
                    was_cancelled = true;
                    break;
                }
                let _ = store_of(&st_bg)
                    .run(move |db| save_bounded_job_guarded_in_db(db, &snap, false))
                    .await;
            }
        }

        let final_snap = {
            let mut guard = job_state_shared.lock().await;
            if !terminated_by_hard_block
                && let Some(obj) = guard.as_object_mut()
                && obj.get("status").and_then(Value::as_str) == Some("running")
            {
                obj.insert(
                    "status".into(),
                    json!(if was_cancelled {
                        "cancelled"
                    } else {
                        "completed"
                    }),
                );
                obj.insert("phase".into(), json!("finished"));
                if was_cancelled {
                    let done_r = obj
                        .get("current_round")
                        .and_then(Value::as_u64)
                        .unwrap_or(0);
                    obj.insert(
                        "status_line".into(),
                        json!(format!("已手动中止后台有界研发（已完成 {done_r}/{max_rounds} 轮 · 过闸晋级 {promoted_cnt} 项）")),
                    );
                }
                obj.insert("updated_at".into(), json!(now_iso()));
            }
            guard.clone()
        };
        let _ = store_of(&st_bg)
            .run(move |db| save_bounded_job_guarded_in_db(db, &final_snap, false))
            .await;
        if let Ok(mut guard) = bounded_job_cancels().lock() {
            guard.remove(&job_id_bg);
        }
    });

    Ok(Json(json!({ "job": initial_job })))
}

pub(super) async fn get_latest_bounded_job(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    let job = store_of(&state).run(load_latest_bounded_job_in_db).await?;
    Ok(Json(json!({ "job": job })))
}

pub(super) async fn post_cancel_bounded_job(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    if let Ok(guard) = bounded_job_cancels().lock()
        && let Some(flag) = guard.get(&id)
    {
        flag.store(true, std::sync::atomic::Ordering::SeqCst);
    }
    let updated = store_of(&state)
        .run(move |db| {
            let mut job = load_latest_bounded_job_in_db(db)?.unwrap_or_else(|| json!({ "id": id }));
            if job["id"].as_str() == Some(id.as_str()) && job["status"].as_str() == Some("running")
            {
                if let Some(obj) = job.as_object_mut() {
                    obj.insert("status".into(), json!("cancelled"));
                    obj.insert("phase".into(), json!("finished"));
                    obj.insert("status_line".into(), json!("已手动中止后台有界研发任务"));
                    obj.insert("updated_at".into(), json!(now_iso()));
                }
                save_bounded_job_guarded_in_db(db, &job, false)?;
            }
            Ok(job)
        })
        .await?;
    Ok(Json(json!({ "job": updated })))
}

/// 持久化重置策略工坊最近一次过关任务：中止活动协程并清空 SQLite `bounded_job_latest`，刷新页面不再回弹旧记录。
pub(super) async fn post_reset_bounded_job(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    if let Ok(mut guard) = bounded_job_cancels().lock() {
        for flag in guard.values() {
            flag.store(true, std::sync::atomic::Ordering::SeqCst);
        }
        guard.clear();
    }
    store_of(&state)
        .run(|db| {
            ensure_seeded(db)?;
            let _ = db.execute(
                "UPDATE studio_bounded_jobs SET status='cancelled', updated_at=?1 WHERE status='running'",
                params![now_iso()],
            );
            db.execute("DELETE FROM studio_kv WHERE key='bounded_job_latest'", [])
                .map_err(|_| failure())?;
            Ok(())
        })
        .await?;
    Ok(Json(json!({ "ok": true, "job": Value::Null })))
}

// ==================== 持久化自定义考场闸门与 Prompt DNA 基因模板 ====================

#[derive(Deserialize)]
pub(super) struct SaveCustomGatesReq {
    gates: Vec<CustomGateSpec>,
}

pub(super) fn sanitize_custom_gates(
    mut gates: Vec<CustomGateSpec>,
) -> Result<Vec<CustomGateSpec>, AppError> {
    if !gates.iter().any(|g| g.metric == "ast") {
        gates.insert(0, default_custom_gates().remove(0));
    }
    gates.truncate(10);
    for g in &mut gates {
        if g.metric == "ast" {
            g.enabled = true;
            g.locked = true;
        }
    }
    if gates.len() < 3 {
        return Err(AppError::bad("too_few_gates", "考场至少须保留 3 道闸门"));
    }
    let closed_cnt = gates.iter().filter(|g| g.enabled || g.locked).count();
    if closed_cnt < 2 {
        return Err(AppError::bad(
            "too_few_active_gates",
            "策略闯关至少须保留 2 道闭合闸门（含 AST 安全沙箱）",
        ));
    }
    Ok(gates)
}

pub(super) fn load_custom_gates_in_db(
    db: &mut Connection,
) -> Result<Vec<CustomGateSpec>, AppError> {
    let raw = get_kv(db, "custom_gates", Value::Null)?;
    if let Ok(list) = serde_json::from_value::<Vec<CustomGateSpec>>(raw)
        && list.len() >= 3
        && list.iter().any(|g| g.metric == "ast")
    {
        return Ok(list);
    }
    Ok(default_custom_gates())
}

pub(super) async fn post_save_custom_gates(
    State(state): State<AppState>,
    Json(req): Json<SaveCustomGatesReq>,
) -> Result<Json<Value>, AppError> {
    let gates = sanitize_custom_gates(req.gates)?;
    let val = serde_json::to_value(&gates).map_err(|_| failure())?;
    let val_save = val.clone();
    store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            set_kv(db, "custom_gates", &val_save)
        })
        .await?;
    let (sss_eligible, tier_cap_reason) = studio_backtest::evaluate_sss_eligibility(&gates);
    Ok(Json(json!({
        "gates": val,
        "sss_eligible": sss_eligible,
        "tier_cap_reason": tier_cap_reason,
    })))
}

pub(super) async fn post_reset_custom_gates(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    let gates = default_custom_gates();
    let val = serde_json::to_value(&gates).map_err(|_| failure())?;
    let val_save = val.clone();
    store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            set_kv(db, "custom_gates", &val_save)
        })
        .await?;
    Ok(Json(json!({
        "gates": val,
        "sss_eligible": true,
        "tier_cap_reason": "",
    })))
}

#[derive(Deserialize)]
pub(super) struct SavePromptTemplatesReq {
    templates: Vec<Value>,
}

pub(super) async fn post_save_prompt_templates(
    State(state): State<AppState>,
    Json(req): Json<SavePromptTemplatesReq>,
) -> Result<Json<Value>, AppError> {
    if req.templates.len() > 30 {
        return Err(AppError::bad(
            "too_many_templates",
            "最多保存 30 份 Prompt 基因模板",
        ));
    }
    let val = Value::Array(req.templates);
    let val_save = val.clone();
    store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            set_kv(db, "prompt_templates", &val_save)
        })
        .await?;
    Ok(Json(json!({ "prompt_templates": val })))
}
