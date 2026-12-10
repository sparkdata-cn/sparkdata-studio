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
    gates: Vec<CustomGateSpec>,
    #[serde(default = "default_trial_count")]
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

pub(super) async fn post_backtest(
    State(state): State<AppState>,
    Json(req): Json<BacktestReq>,
) -> Result<Json<Value>, AppError> {
    let sym = normalize_symbol(&req.symbol);
    let code_trim = req.code.trim().to_owned();
    let (profile, library_curves, identical_code_in_library) = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let prof = active_profile(db)?;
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
            Ok((prof, curves, identical))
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

    let (real_bars, data_source) = fetch_symbol_daily_bars(&state, &sym, 900, 60).await;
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
    let eff_data_source = if is_intraday_derived {
        if data_source == "sparkdata_authenticated" {
            "sparkdata_daily_derived_intraday"
        } else {
            "public_preview_derived_intraday"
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
        enrich_bars_with_live_pit_factors(&state, &sym, &mut bars_for_exec, &modules_used).await;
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

    // 在隔离 Python 沙箱子进程中真实执行用户/AI 策略代码，并做因果无未来函数差分检测
    let py_exec = studio_sandbox::execute_python_signals(&req.code, &bars_json, &params_json).await;

    let mut out = studio_backtest::run_backtest(studio_backtest::BacktestParams {
        symbol: &sym,
        strategy_kind: &req.strategy_kind,
        code: &req.code,
        lookback: req.lookback,
        stop_loss: req.stop_loss,
        slippage_bps: req.slippage_bps,
        profile: &profile,
        gates: &gates,
        bars_input: Some(bars_for_exec),
        data_source: eff_data_source,
        signal_engine: &py_exec.signal_engine,
        precomputed_signals: py_exec.signals,
        lookahead_clean: py_exec.lookahead_clean,
        sandbox_runtime_ms: py_exec.runtime_ms,
        sandbox_error: &py_exec.error,
        trial_count: req.trial_count.max(1),
        library_curves: &library_curves,
        identical_code_in_library,
    });
    out.window_label = window_label;
    out.timeframe_label = tf_label;
    let val = serde_json::to_value(&out).map_err(|_| failure())?;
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
}
pub(super) fn default_max_rounds() -> usize {
    3
}
pub(super) fn default_orch_mode() -> String {
    "multi".into()
}
pub(super) fn default_writer_name() -> String {
    "DeepSeek-R1".into()
}
pub(super) fn default_reviewer_name() -> String {
    "Gemini 2.5 Pro".into()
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
        vol = stdev(rets) * math.sqrt(252.0) if len(rets) > 2 else 0.16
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
        vol = stdev(rets) * math.sqrt(252.0) if len(rets) > 2 else 0.15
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

/// M1 真闭环研发步进接口：召回 FTS5 失败记忆 → 真 LLM（或透明离线示范）提出假设并改写 Python 源码 → 红队复核 → 返回行级 Code Diff。
pub(super) async fn post_lab_evolve(
    State(state): State<AppState>,
    Json(req): Json<LabEvolveReq>,
) -> Result<Json<Value>, AppError> {
    let sym = normalize_symbol(&req.symbol);
    let round = req.round.clamp(1, 20);
    let max_rounds = req.max_rounds.clamp(1, 20);

    // 1. 若上轮未全过闸，自动提炼精简避坑教训沉淀入 SQLite FTS5 失败记忆库
    if let Some(ref prev) = req.prev_outcome
        && prev["all_gates_passed"].as_bool() == Some(false)
    {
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
        if !failed_list.is_empty() || !sb_err.is_empty() {
            let lesson = if !sb_err.is_empty() {
                format!(
                    "标的 {sym} R{} 沙箱报错：{sb_err}，需规避异常与未来函数",
                    round.saturating_sub(1).max(1)
                )
            } else {
                format!(
                    "标的 {sym} R{} 未过闸：{}（年化 {}% / 回撤 {}%），下轮应精简参数并收敛仓位波动",
                    round.saturating_sub(1).max(1),
                    failed_list.join("、"),
                    prev["cagr_pct"].as_f64().unwrap_or(0.0),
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

    // 3. 读取配置模型列表与防同家族互审设置
    let (providers, forbid_same_family) = store_of(&state)
        .run(|db| {
            ensure_seeded(db)?;
            let prs: Vec<LlmProvider> = load_json_rows(
                db,
                "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
            )?;
            let routes = get_kv(db, "role_routes", json!({"forbid_same_family": true}))?;
            Ok((prs, routes["forbid_same_family"].as_bool().unwrap_or(true)))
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

    let mut llm_mode = "offline_heuristic".to_owned();
    let mut provider_used = "离线示范推演（配置 LLM Key 激活 AI 真改写）".to_owned();
    let mut reviewer_notes = String::new();
    let hypothesis;
    let new_code;
    let suggested_lookback;
    let suggested_stop_loss;
    let suggested_kind;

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
        let sys_prompt = "你是 SparkData Studio 确定性量化策略工程师。严格遵守中国 A 股与 ETF 交易规则（T+1/涨跌停/无未来函数）。\
仅可使用 Python 纯标准数学库（math/statistics/collections），严禁导入 os/sys/requests/subprocess/open/eval/exec/getattr 等高危模块与双下划线反射。\
请保持内部推理简短凝练、避免冗长推演，直接输出精炼紧凑的严格 JSON 对象（不要任何多余解释），代码控制在 40 行以内。字段为：{\"hypothesis\":\"1-2句中文改写假说\",\"code\":\"完整可运行Python源码，必须包含 def generate_signals(bars, params): 返回与bars等长的[0.0,1.0]目标仓位浮点列表，只能使用当前及历史bars[0..=i]，禁止使用bars[i+1:]或全序列均值\",\"suggested_lookback\":18,\"suggested_stop_loss\":0.07}";
        let prev_summary = req
            .prev_outcome
            .as_ref()
            .map(|v| {
                json!({
                    "cagr_pct": v["cagr_pct"],
                    "oos_sharpe": v["oos_sharpe"],
                    "max_drawdown_pct": v["max_drawdown_pct"],
                    "dsr_prob": v["dsr_prob"],
                    "corr_estimate": v["corr_estimate"],
                    "sandbox_error": v["sandbox_error"],
                    "gate_results": v["gate_results"],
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
        let user_prompt = format!(
            "当前轮次：第 {round}/{max_rounds} 轮\n目标标的：{sym}\n已绑定 SparkData 数据原料：{mods_zh}\nPrompt 基因：{}\n用户附加指令：{}\n历史失败记忆（须避坑）：{}\n上轮回测诊断：{prev_summary}{opt_hint}\n当前源码：\n{}",
            req.prompt_dna,
            req.user_instruction,
            if memory_hits.is_empty() {
                "暂无".into()
            } else {
                memory_hits.join("；")
            },
            req.current_code
        );

        match studio_llm::complete_json(
            &state.config.model_client,
            writer,
            sys_prompt,
            &user_prompt,
            1400,
        )
        .await
        {
            Ok(val) => {
                let candidate_code = val["code"].as_str().unwrap_or("").trim().to_owned();
                let audit = studio_sandbox::inspect_python_strategy(&candidate_code);
                if audit.passed {
                    llm_mode = "live_llm".into();
                    provider_used = format!("{} ({})", writer.display_name, writer.model_id);
                    hypothesis = studio_llm::sanitize_neutral_research_text(
                        val["hypothesis"]
                            .as_str()
                            .unwrap_or("大模型已依据上轮诊断改写策略信号逻辑"),
                    );
                    new_code = candidate_code;
                    suggested_lookback = val["suggested_lookback"]
                        .as_u64()
                        .map(|v| v as usize)
                        .unwrap_or(20)
                        .clamp(5, 60);
                    suggested_stop_loss = val["suggested_stop_loss"]
                        .as_f64()
                        .unwrap_or(0.07)
                        .clamp(0.03, 0.20);
                    suggested_kind = req.strategy_kind.clone();

                    // 双/多模型模式下邀请异构红队做静态逻辑与过拟合复核
                    if let Some(ref rev) = reviewer_resolved {
                        let rev_sys = "你是独立量化红队代码审计官，检查给定 Python 策略是否存在未来函数、参数过度拟合或风控缺失。仅输出严格 JSON：{\"approved\":true,\"notes\":\"1句简明中文红队评语\"}";
                        if let Ok(rv) = studio_llm::complete_json(
                            &state.config.model_client,
                            rev,
                            rev_sys,
                            &format!("请审计以下策略代码（标的 {sym}）：\n{new_code}"),
                            240,
                        )
                        .await
                        {
                            let note = studio_llm::sanitize_neutral_research_text(
                                rv["notes"].as_str().unwrap_or("红队已完成因果边界复核"),
                            );
                            reviewer_notes = format!("[红队 · {}] {note}", rev.display_name);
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
                    hypothesis =
                        format!("{h}（注：模型输出未通过 AST 沙箱预审，已自动切换安全源码兜底）");
                    new_code = c;
                    suggested_lookback = lb;
                    suggested_stop_loss = sl;
                    suggested_kind = k;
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
                hypothesis = format!("{h}（模型调用暂不可用：{}，已透明切换离线推演）", e.message);
                new_code = c;
                suggested_lookback = lb;
                suggested_stop_loss = sl;
                suggested_kind = k;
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
                "[离线红队自检] AST 白名单 0 违规 · 自由参数 {} 个 · 因果无未来函数预检就绪",
                studio_sandbox::count_strategy_params(&new_code)
            );
        }
    }

    let (code_diff, added_lines, removed_lines) =
        studio_llm::compute_code_diff(&req.current_code, &new_code);

    Ok(Json(json!({
        "round": round,
        "max_rounds": max_rounds,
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
        "family_warning": family_warning,
        "memory_hits": memory_hits,
    })))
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
    gates_passed: Option<usize>,
    #[serde(default)]
    gates_total: Option<usize>,
    #[serde(default)]
    regime_stress: Vec<studio_backtest::RegimeStressItem>,
}

fn parse_gates_fraction(label: &str, default_total: usize, tier_hint: &str) -> (usize, usize) {
    if let Some(first) = label.split_whitespace().next()
        && let Some((p_str, t_str)) = first.split_once('/')
        && let (Ok(p), Ok(t)) = (p_str.trim().parse::<usize>(), t_str.trim().parse::<usize>())
        && t > 0
    {
        return (p.min(t), t);
    }
    let total = default_total.max(1);
    let passed = match tier_hint {
        "SSS" | "SS" | "S" => total,
        "A" => ((total * 2).div_ceil(3)).min(total),
        _ => 1.min(total),
    };
    (passed, total)
}

pub(super) async fn post_forge_card(
    State(state): State<AppState>,
    Json(req): Json<ForgeReq>,
) -> Result<Json<Value>, AppError> {
    let audit = studio_sandbox::inspect_python_strategy(&req.code);
    if !audit.passed {
        return Err(AppError::bad(
            "ast_rejected",
            "策略代码未通过 AST 安全沙箱检查，禁止铸入策略资产库",
        ));
    }
    let name = req.name.trim().to_owned();
    if name.is_empty() || name.chars().count() > 40 {
        return Err(AppError::bad("invalid_name", "策略名称需为 1 至 40 个字符"));
    }
    let id = format!("strat_{}", &Uuid::new_v4().simple().to_string()[..6]);
    let effective_gates = if req.custom_gates.is_empty() {
        default_custom_gates()
    } else {
        req.custom_gates
    };
    let closed_cnt = effective_gates
        .iter()
        .filter(|g| g.enabled || g.locked)
        .count()
        .max(1);
    let (strict_eligible, cap_reason) = studio_backtest::evaluate_sss_eligibility(&effective_gates);
    let eff_params = if req.params <= 0 {
        studio_sandbox::count_strategy_params(&req.code).max(1) as i64
    } else {
        req.params
    };
    let (parsed_passed, parsed_total) =
        parse_gates_fraction(&req.gates_label, closed_cnt, req.tier.trim());
    let gates_total = req.gates_total.unwrap_or(parsed_total).max(1);
    let gates_passed = req.gates_passed.unwrap_or(parsed_passed).min(gates_total);
    let data_source = req.data_source.as_deref().unwrap_or_else(|| {
        if req.gates_label.contains("合成") || req.market_scope.contains("合成") {
            "synthetic_demo"
        } else if state.config.market_key.is_some() {
            "sparkdata_authenticated"
        } else {
            "sparkdata_public_preview"
        }
    });
    let tier_report = studio_backtest::evaluate_strategy_tier(studio_backtest::TierEvalInput {
        sandbox_safe: audit.passed,
        strict_eligible,
        strict_cap_reason: &cap_reason,
        data_source,
        enabled_pass: gates_passed,
        enabled_total: gates_total,
        all_gates_passed: gates_passed >= gates_total,
        bar_count: req.bar_count.unwrap_or(match req.tier.as_str() {
            "SSS" => 260,
            "SS" => 200,
            _ => 180,
        }),
        trades_count: req.trades_count.unwrap_or(match req.tier.as_str() {
            "SSS" => 12,
            "SS" => 8,
            "B" => 2,
            _ => 6,
        }),
        param_count: eff_params as usize,
        cagr_pct: req.cagr,
        oos_sharpe: req.oos_sharpe,
        max_drawdown_pct: req.max_dd,
        dsr_prob: req.dsr_prob.unwrap_or(match req.tier.as_str() {
            "SSS" => 0.88,
            "SS" => 0.76,
            _ => 0.65,
        }),
        corr_estimate: req.corr,
        wf_oos_min_sharpe: req.wf_oos_min_sharpe.unwrap_or(match req.tier.as_str() {
            "SSS" => 1.05,
            "SS" => 0.70,
            _ => 0.35,
        }),
        regime_stress: &req.regime_stress,
    });
    let tier = tier_report.tier.clone();
    let deps_text = if req.data_deps.trim().is_empty() {
        "SparkData (基础行情)".into()
    } else {
        req.data_deps.trim().to_owned()
    };
    let scope_text = if req.market_scope.trim().is_empty() {
        "中国市场 · 有界研发过闸晋级".into()
    } else {
        req.market_scope.trim().to_owned()
    };
    let card = StrategyCard {
        id: id.clone(),
        tier,
        name,
        status: "READY".into(),
        gates_label: req.gates_label,
        prompt_dna: req.prompt_dna,
        models: req.models,
        data_deps: deps_text,
        market_scope: scope_text,
        cagr: req.cagr,
        oos_sharpe: req.oos_sharpe,
        max_dd: req.max_dd,
        corr: req.corr,
        quota: 15,
        params: eff_params,
        code: req.code,
        custom_gates: effective_gates,
        annual_returns: req.annual_returns,
        spark_points: if req.spark_points.is_empty() {
            vec![1.0, 1.0]
        } else {
            req.spark_points
        },
        created_at: now_date(),
        incubation_days: 0,
        incubation_nav: 1.0,
        incubation_max_dd: 0.0,
        incubation_last_date: String::new(),
        incubation_log: vec![],
        crown_verified: false,
        proven_30d: false,
        origin_tag: "自研过闸".into(),
        community_source_id: String::new(),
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

/// 在沙箱中执行单个策略代码并返回完整 BacktestOutcome（供消融 A/B 与双卡融合共用，零副作用）。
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
    let py_exec = studio_sandbox::execute_python_signals(code, &bars_json, &params_json).await;

    let _ = state;
    studio_backtest::run_backtest(studio_backtest::BacktestParams {
        symbol: sym,
        strategy_kind,
        code,
        lookback,
        stop_loss,
        slippage_bps,
        profile,
        gates,
        bars_input: Some(bars_for_run),
        data_source,
        signal_engine: &py_exec.signal_engine,
        precomputed_signals: py_exec.signals,
        lookahead_clean: py_exec.lookahead_clean,
        sandbox_runtime_ms: py_exec.runtime_ms,
        sandbox_error: &py_exec.error,
        trial_count: 1,
        library_curves,
        identical_code_in_library: false,
    })
}

#[derive(Deserialize)]
pub(super) struct LabAblationReq {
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

/// 数据原料消融 A/B 真实增益对比（已开通模块双轨真沙箱实算，负增益如实标红；未开通模块透明锁定不编造 B 组收益）。
pub(super) async fn post_lab_ablation(
    State(state): State<AppState>,
    Json(req): Json<LabAblationReq>,
) -> Result<Json<Value>, AppError> {
    let sym = normalize_symbol(&req.symbol);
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
    let market_cfg = state.config.market_key.is_some();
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

    let (bars_opt, data_source) = fetch_symbol_daily_bars(&state, &sym, 360, 60).await;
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

    if !module_unlocked {
        // AUD-01 / AUD-07：未开通模块严禁伪造当前标的 B 组收益，诚实返回锁定态与对应特征能力说明
        let feature_summary = match mod_code.as_str() {
            "financial" => "解锁 PIT 公告日财报排雷、财报披露期降仓保护与盈利质量过滤（41 接口）",
            "valuation" => "解锁 PE-TTM / PB / 股息率历史温度分位裁顶与风格因子调制（12 接口）",
            "capital" => "解锁主力资金流向、融资融券余额与放量破位快速风控撤退（14 接口）",
            _ => "解锁申万 SW2021 行业轮动强度与宽基成分股权重协同过滤（35 接口）",
        };
        return Ok(Json(json!({
            "symbol": sym,
            "compare_module": mod_code,
            "compare_module_name": mod_name,
            "module_unlocked": false,
            "module_data_mode": "locked_preview",
            "module_data_label": format!("🔒 当前账号未开通「{mod_name}」"),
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
            "honest_verdict": format!("当前账号尚未开通「{mod_name}」，系统拒绝伪造增强收益；在数据枢纽或设置页开通该模块后即可用真实数据同沙箱实测增益。")
        })));
    }

    // 已开通模块：经 data_gateway 实采目标模块切片并严格按 PIT 因果对齐注入 DailyBar（严禁人为施加固定缩放系数伪造增益）
    let mut module_data_mode = "causal_rule_overlay";
    let slice_factor = 1.0_f64;
    let mut pit_injected_bars = 0usize;
    let mut enhanced_bars = bars_opt
        .clone()
        .unwrap_or_else(|| studio_backtest::synthetic_bars_for_symbol(&sym));

    if mod_code == "financial" || mod_code == "valuation" {
        let (v_hits, f_hits) = enrich_bars_with_live_pit_factors(
            &state,
            &sym,
            &mut enhanced_bars,
            std::slice::from_ref(&mod_code),
        )
        .await;
        pit_injected_bars = if mod_code == "valuation" {
            v_hits
        } else {
            f_hits
        };
        if pit_injected_bars > 0 {
            module_data_mode = "live_module_slice";
        }
    }
    // 注：capital / index_sector 当前为截面或量价因果规则叠加（不向日频 K 线伪造注入非时序切片，亦不施加人为系数）

    let enhanced_code =
        studio_backtest::build_ablation_enhanced_code(&req.code, &mod_code, slice_factor);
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
    // 回撤绝对值变小为正改善（例如 -14% -> -9% 记为 +5.0% 收窄改善）
    let delta_dd_improve =
        ((baseline.max_drawdown_pct.abs() - enhanced.max_drawdown_pct.abs()) * 100.0).round()
            / 100.0;
    let delta_dsr = ((enhanced.dsr_prob - baseline.dsr_prob) * 100.0).round() / 100.0;
    let delta_gates = enh_passed as i64 - base_passed as i64;

    let honest_verdict = if delta_sharpe > 0.05 || delta_dd_improve > 1.0 || delta_gates > 0 {
        format!(
            "实测正增益：叠加「{mod_name}」后最大回撤变化 {:+.1}%、样本外 OOS 夏普 {:+.2}、过闸数 {:+} 道，可一键送入上方流水线继续冲刺铸卡。",
            delta_dd_improve, delta_sharpe, delta_gates
        )
    } else if delta_sharpe < -0.05 && delta_dd_improve < 0.0 {
        format!(
            "诚实负增益提示：在当前标的与参数下，直接叠加「{mod_name}」滤网导致夏普 {:+.2} 且回撤未改善，建议切换更匹配该因子的标的或让 AI 重新改写融合条件。",
            delta_sharpe
        )
    } else {
        format!(
            "实测中性结果：叠加「{mod_name}」后收益与风险波动接近基线（Δ夏普 {:+.2} · 回撤收窄 {:+.1}%），适合与多轮 AI 迭代联合验证。",
            delta_sharpe, delta_dd_improve
        )
    };

    let mode_label = if module_data_mode == "live_module_slice" {
        format!("✓ 实采「{mod_name}」PIT 切片注入（{pit_injected_bars} 根）")
    } else {
        format!("⚙ 「{mod_name}」因果规则叠加实测（非日频切片）")
    };

    Ok(Json(json!({
        "symbol": sym,
        "compare_module": mod_code,
        "compare_module_name": mod_name,
        "module_unlocked": true,
        "module_data_mode": module_data_mode,
        "module_data_label": mode_label,
        "pit_injected_bars": pit_injected_bars,
        "data_source": data_source,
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

/// 隔离 Python 沙箱鉴定手搓策略脚本，客观定级（SSS/S/A）并在安全通过时铸造「🛠 手搓原创」卡牌入库。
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
    let sym = normalize_symbol(&req.symbol);
    let lookback = req.lookback.clamp(5, 120);
    let stop_loss = req.stop_loss.clamp(0.02, 0.30);
    let slippage = req.slippage_bps.clamp(0.0, 50.0);

    let (profile, library_curves) = store_of(&state)
        .run(|db| {
            ensure_seeded(db)?;
            let prof = active_profile(db)?;
            let cards: Vec<StrategyCard> = load_json_rows(
                db,
                "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
            )?;
            let curves: Vec<Vec<f64>> = cards
                .into_iter()
                .filter(|c| c.status == "ACTIVE" && c.spark_points.len() >= 4)
                .map(|c| c.spark_points)
                .collect();
            Ok((prof, curves))
        })
        .await?;

    let gates = default_custom_gates();
    let (bars_opt, data_source) = fetch_symbol_daily_bars(&state, &sym, 360, 60).await;
    let mut bars_for_eval = bars_opt
        .clone()
        .unwrap_or_else(|| studio_backtest::synthetic_bars_for_symbol(&sym));
    let market_cfg = state.config.market_key.is_some();
    let enabled_hub_mods = store_of(&state)
        .run(move |db| load_enabled_hub_modules(db, market_cfg))
        .await
        .unwrap_or_else(|_| vec!["basic".into()]);
    let _ = enrich_bars_with_live_pit_factors(&state, &sym, &mut bars_for_eval, &enabled_hub_mods)
        .await;
    let outcome = evaluate_strategy_in_sandbox(
        &state,
        &sym,
        "dividend_defense",
        raw_code,
        lookback,
        stop_loss,
        slippage,
        Some(bars_for_eval),
        data_source,
        &profile,
        &gates,
        &library_curves,
    )
    .await;

    let can_mint = outcome.ast_audit.passed
        && outcome.lookahead_clean
        && outcome.signal_engine != "python_sandbox_error";
    let reject_reason = if !outcome.ast_audit.passed {
        format!(
            "AST 静态安全门禁拦截：{}",
            outcome.ast_audit.violations.join("；")
        )
    } else if !outcome.lookahead_clean {
        "因果一致性检测失败：截断末尾 10 根 K 线复算出现历史信号漂移（存在未来函数风险），已禁止铸卡"
            .into()
    } else if outcome.signal_engine == "python_sandbox_error" {
        format!(
            "隔离 Python 沙箱运行异常：{}",
            if outcome.sandbox_error.trim().is_empty() {
                "请检查 def generate_signals(bars, params) 语法与返回值格式"
            } else {
                outcome.sandbox_error.trim()
            }
        )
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
            incubation_log: vec![],
            crown_verified: false,
            proven_30d: false,
            origin_tag: "🛠 手搓原创".into(),
            community_source_id: String::new(),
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
        "evaluated_name": safe_name,
        "suggested_tier": if can_mint { outcome.suggested_tier.clone() } else { "REJECTED".into() },
        "tier_report": tier_report,
        "data_deps": deps_label,
        "committed_id": committed_id,
        "minted_card": minted_card_val,
        "outcome": outcome,
        "strategies": updated_strategies,
    })))
}

/// 调用用户自有模型将外部脚本（Backtrader/聚宽/QMT/通用 pandas）转译为标准因果策略契约。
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
    let (providers, role_routes) = store_of(&state)
        .run(|db| {
            ensure_seeded(db)?;
            let prs: Vec<LlmProvider> = load_json_rows(
                db,
                "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
            )?;
            let routes = get_kv(db, "role_routes", json!({"writer": "DeepSeek-R1"}))?;
            Ok((prs, routes))
        })
        .await?;
    let hint = if !req.target_model.trim().is_empty() {
        req.target_model.trim()
    } else {
        role_routes["writer"].as_str().unwrap_or("DeepSeek-R1")
    };
    let Some(provider) = studio_llm::resolve_provider(&state.config, &providers, hint) else {
        return Err(AppError::bad(
            "no_llm_configured",
            "尚未配置可用外部模型或本地 Ollama Key：请前往「模型与数据源设置」配置 Key，或直接点击「填入标准模板」按 def generate_signals(bars, params) 契约手工微调",
        ));
    };

    let sys = "你是 SparkData Studio Python 量化契约转译工程师。请将用户提供的外部策略代码（如 Backtrader/聚宽/QMT/通用 pandas）\
    精准改写为 SparkData Studio 本机沙箱标准单文件策略：\
    1) 必须定义入口函数 def generate_signals(bars, params):，输入 bars 为按时间升序的字典列表（含 open/high/low/close/volume/date），返回与 bars 等长的 [0.0~1.0] 仓位浮点数列表；\
    2) 仅允许导入 math/statistics，严禁 os/sys/requests/eval/exec/open 等危险调用，严禁使用未来函数；\
    3) 保持简洁可读（50 行以内），直接输出严格 JSON：{\"summary\":\"1句转译说明\",\"code\":\"完整可运行 Python 源码\"}";
    let usr =
        format!("请转译以下策略源码（注意去除未来函数与不可用外部依赖）：\n```python\n{raw}\n```");

    let parsed = studio_llm::complete_json(&state.config.model_client, &provider, sys, &usr, 1600)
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

    let (profile, pool_items, library_curves) = store_of(&state)
        .run(|db| {
            ensure_seeded(db)?;
            let cards: Vec<StrategyCard> = load_json_rows(
                db,
                "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
            )?;
            let curves: Vec<Vec<f64>> = cards
                .into_iter()
                .filter(|c| c.status == "ACTIVE" && c.spark_points.len() >= 4)
                .map(|c| c.spark_points)
                .collect();
            Ok((active_profile(db)?, load_symbol_pool(db)?, curves))
        })
        .await?;

    // 并发拉取多标的日线并按公共交易日交集严格对齐（缺真实数据时透明标注）
    let fetch_futs = syms.iter().map(|sym| {
        let st = state.clone();
        let sym_c = sym.clone();
        let name = pool_items
            .iter()
            .find(|p| p.symbol == sym_c)
            .map(|p| p.name.clone())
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
    let data_source = if all_live {
        if state.config.market_key.is_some() {
            "sparkdata_authenticated"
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

    let ast_audit = studio_sandbox::inspect_portfolio_strategy(raw_code);
    let py_exec =
        studio_sandbox::execute_python_portfolio_weights(raw_code, &universe_json, &params_json)
            .await;
    let gates = default_custom_gates();
    let outcome =
        studio_backtest::run_multi_asset_backtest(studio_backtest::PortfolioBacktestParams {
            symbols: &aligned_syms,
            symbol_names: &aligned_names,
            aligned: &aligned_bars,
            code: raw_code,
            lookback,
            top_k,
            rebalance_days,
            slippage_bps: slippage,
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
        });

    let can_mint = outcome.ast_audit.passed
        && outcome.lookahead_clean
        && outcome.signal_engine != "python_sandbox_error";
    let reject_reason = if !outcome.ast_audit.passed {
        format!(
            "AST 静态安全门禁拦截：{}",
            outcome.ast_audit.violations.join("；")
        )
    } else if !outcome.lookahead_clean {
        "因果一致性检测失败：截断末尾 10 根公共 K 线后历史轮动权重发生漂移（存在未来函数风险），已禁止铸卡"
            .into()
    } else if outcome.signal_engine == "python_sandbox_error" {
        format!(
            "隔离 Python 沙箱运行异常：{}",
            if outcome.sandbox_error.trim().is_empty() {
                "请检查 def generate_weights(universe_bars, params) 语法与返回字典格式"
            } else {
                outcome.sandbox_error.trim()
            }
        )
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
            incubation_log: vec![],
            crown_verified: false,
            proven_30d: false,
            origin_tag: "🌐 多标的轮动".into(),
            community_source_id: String::new(),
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
        "evaluated_name": safe_name,
        "suggested_tier": if can_mint { outcome.suggested_tier.clone() } else { "REJECTED".into() },
        "tier_report": tier_report,
        "committed_id": committed_id,
        "minted_card": minted_card_val,
        "outcome": outcome,
        "strategies": updated_strategies,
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
    let target = job["symbol"].as_str().unwrap_or("XSHG:510300");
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
    let sym = normalize_symbol(&req.symbol);
    let max_rounds = req.max_rounds.clamp(1, 20);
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

    // 在 Tokio 后台协程运行真实多轮有界研发循环，每步实时写回 SQLite
    let st_bg = state.clone();
    let job_id_bg = job_id.clone();
    let sym_bg = sym.clone();
    let mut job_state = initial_job.clone();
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

        for r in 1..=max_rounds {
            if cancel_flag.load(std::sync::atomic::Ordering::SeqCst) {
                was_cancelled = true;
                break;
            }
            if let Some(obj) = job_state.as_object_mut() {
                obj.insert("current_round".into(), json!(r));
                obj.insert("phase".into(), json!("evolving"));
                obj.insert(
                    "status_line".into(),
                    json!(format!("⚡ 第 {r}/{max_rounds} 轮 · 正在召回 FTS5 失败记忆并生成本轮改写假说与源码…")),
                );
                obj.insert("updated_at".into(), json!(now_iso()));
            }
            let snap = job_state.clone();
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
            };
            match post_lab_evolve(State(st_bg.clone()), Json(evolve_req)).await {
                Ok(Json(ev)) => {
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
                    events.push(json!({
                        "round": r,
                        "role": "system",
                        "text": ev["hypothesis"].as_str().unwrap_or("本轮源码已更新，送入隔离沙箱校验"),
                        "llm_mode": ev["llm_mode"],
                        "provider_used": ev["provider_used"],
                        "reviewer_notes": ev["reviewer_notes"],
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

            if cancel_flag.load(std::sync::atomic::Ordering::SeqCst) {
                was_cancelled = true;
                break;
            }
            if let Some(obj) = job_state.as_object_mut() {
                obj.insert("phase".into(), json!("backtesting"));
                obj.insert("current_code".into(), json!(cur_code));
                obj.insert("events".into(), json!(events));
                obj.insert(
                    "status_line".into(),
                    json!(format!("🚀 第 {r}/{max_rounds} 轮 · 隔离 Python 沙箱执行并校验 {closed_cnt} 道闭合硬闸门…")),
                );
                obj.insert("updated_at".into(), json!(now_iso()));
            }
            let snap = job_state.clone();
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
                    if let Some(obj) = job_state.as_object_mut() {
                        obj.insert("status".into(), json!("failed"));
                        obj.insert("phase".into(), json!("finished"));
                        obj.insert(
                            "status_line".into(),
                            json!(format!("第 {r} 轮回测异常：{}", err.message)),
                        );
                        obj.insert("updated_at".into(), json!(now_iso()));
                    }
                    let snap = job_state.clone();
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
            prev_outcome = Some(bt_val.clone());

            let all_passed = bt_val["all_gates_passed"].as_bool().unwrap_or(false);
            let sss_ok = bt_val["sss_eligible"].as_bool().unwrap_or(sss_eligible);
            let eng = bt_val["signal_engine"].as_str().unwrap_or("rust_native");
            let ms = bt_val["sandbox_runtime_ms"].as_u64().unwrap_or(0);
            let eng_label = match eng {
                "python_sandbox" => format!("Python 隔离沙箱 {ms}ms"),
                "python_sandbox_error" => "Python 沙箱拦截".into(),
                _ => "Rust 原生轨".into(),
            };

            if all_passed {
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
                    gates_passed: Some(pass_cnt),
                    gates_total: Some(closed_res.len().max(1)),
                    regime_stress,
                };
                let cap_note = if sss_ok {
                    ""
                } else {
                    "（自定义考场公平性封顶最高 A 级）"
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
                if let Some(obj) = job_state.as_object_mut() {
                    obj.insert("phase".into(), json!("passed"));
                    obj.insert("promoted_count".into(), json!(promoted_cnt));
                    obj.insert("last_promoted_name".into(), json!(forged_name));
                    obj.insert("last_promoted_tier".into(), json!(tier));
                    obj.insert("sss_eligible".into(), json!(sss_ok));
                    obj.insert("last_defeat_summary".into(), json!(""));
                    obj.insert("last_outcome".into(), bt_val);
                    obj.insert("events".into(), json!(events));
                    obj.insert(
                        "status_line".into(),
                        json!(format!("🏆 第 {r}/{max_rounds} 轮破闸通关（{tier} 级{cap_note}）并自动铸卡入库！")),
                    );
                    obj.insert("updated_at".into(), json!(now_iso()));
                }
                let snap = job_state.clone();
                let _ = store_of(&st_bg)
                    .run(move |db| save_bounded_job_guarded_in_db(db, &snap, false))
                    .await;
                if stop_on_pass {
                    break;
                }
            } else {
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
                let failed_summary = failed_names.join("、");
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
                if let Some(obj) = job_state.as_object_mut() {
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
                if cancel_flag.load(std::sync::atomic::Ordering::SeqCst) {
                    was_cancelled = true;
                    break;
                }
                let snap = job_state.clone();
                let _ = store_of(&st_bg)
                    .run(move |db| save_bounded_job_guarded_in_db(db, &snap, false))
                    .await;
            }
        }

        if let Some(obj) = job_state.as_object_mut()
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
        let final_snap = job_state.clone();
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
