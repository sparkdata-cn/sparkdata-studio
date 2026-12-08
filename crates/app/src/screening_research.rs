//! 仅对已确认条件且由Rust再次核验满足的候选开展后台研究。
use crate::{
    config,
    error::AppError,
    research_jobs, screening,
    server::{AppState, ServerState},
    storage, workflows,
};
use axum::{
    Json, Router,
    extract::{Path, State},
    routing::get,
};
use chrono::Utc;
use serde::Deserialize;
use serde_json::{Value, json};
use std::{collections::BTreeSet, path::PathBuf};
pub(crate) const STAGES: &[(&str, &str)] = &[
    ("screen_filter", "复核选股条件"),
    ("screen_candidates", "核对公司质量"),
    ("screen_compare", "比较与风险反证"),
    ("screen_report", "候选研究结论"),
];
fn path(state: &AppState, id: &str) -> Result<PathBuf, AppError> {
    if !storage::valid_id(id) {
        return Err(AppError::bad("invalid_id", "选股研究编号无效"));
    }
    let dir = state.config.data_dir.join("screening-research");
    config::private_dir(&dir)
        .map_err(|_| AppError::unavailable("storage_failed", "无法保存选股研究"))?;
    Ok(dir.join(format!("{id}.json")))
}
pub(crate) fn read(state: &AppState, id: &str) -> Result<Value, AppError> {
    storage::read_json(&path(state, id)?)
}
fn save(state: &AppState, value: &mut Value) -> Result<(), AppError> {
    value["updated_at"] = json!(Utc::now().to_rfc3339());
    storage::write_json(&path(state, value["id"].as_str().unwrap())?, value)
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Create {
    id: String,
    criteria: Value,
    candidate_symbols: Vec<String>,
    #[serde(default)]
    question: String,
    #[serde(default = "enabled")]
    use_model: bool,
}
fn enabled() -> bool {
    true
}
async fn create(
    State(state): State<AppState>,
    Json(input): Json<Create>,
) -> Result<Json<Value>, AppError> {
    if !storage::valid_id(&input.id)
        || input.question.chars().count() > 1000
        || !sparkdata_harness::safe_text(&input.question)
        || input.candidate_symbols.is_empty()
        || input.candidate_symbols.len() > 5
        || input
            .candidate_symbols
            .iter()
            .collect::<BTreeSet<_>>()
            .len()
            != input.candidate_symbols.len()
        || input
            .candidate_symbols
            .iter()
            .any(|s| !crate::analytics::valid_symbol(s))
    {
        return Err(AppError::bad(
            "screening_research_input",
            "请选择1至5只不同的候选，并确认研究问题",
        ));
    }
    let criteria = screening::checked_request(input.criteria)?;
    let mut value;
    {
        let _lock = state.review_lock.lock().await;
        let file = path(&state, &input.id)?;
        if file.exists() {
            value = storage::read_json(&file)?;
            if value["criteria"] != criteria
                || value["requested_symbols"] != json!(input.candidate_symbols)
                || value["question"] != input.question
                || value["use_model"] != input.use_model
            {
                return Err(AppError::bad("id_conflict", "相同编号的研究内容不同"));
            }
        } else {
            value = json!({"id":input.id,"title":"条件选股研究","criteria":criteria,"requested_symbols":input.candidate_symbols,"selected_candidates":[],"question":input.question,"use_model":input.use_model,"created_at":Utc::now().to_rfc3339(),"stages":STAGES.iter().map(|(id,label)|json!({"id":id,"label":label,"status":"pending","model_status":"disabled","evidence":[],"gaps":[]})).collect::<Vec<_>>(),"notice":"只研究明确选定且重新核对满足硬条件的有限候选；不是全市场排名，不生成订单"});
            save(&state, &mut value)?;
        }
    }
    let job = research_jobs::enqueue(
        &state,
        "screening",
        &input.id,
        &input.question,
        input.use_model,
    )
    .await?;
    value["job"] = job;
    Ok(Json(value))
}
async fn get_one(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    let mut v = read(&state, &id)?;
    v["job"] = json!(research_jobs::latest(&state, "screening", &id).await?);
    Ok(Json(v))
}
async fn list(State(state): State<AppState>) -> Result<Json<Value>, AppError> {
    let root = state.config.data_dir.join("screening-research");
    if !root.exists() {
        return Ok(Json(json!({"items":[]})));
    }
    let mut items = vec![];
    for file in std::fs::read_dir(root)
        .map_err(|_| AppError::unavailable("storage_failed", "无法读取研究列表"))?
        .flatten()
    {
        if file.path().extension().is_some_and(|e| e == "json")
            && let Ok(v) = storage::read_json(&file.path())
        {
            items.push(json!({"id":v["id"],"title":v["title"],"updated_at":v["updated_at"],"candidate_count":v["selected_candidates"].as_array().map_or(0,Vec::len)}));
        }
    }
    items.sort_by(|a, b| b["updated_at"].as_str().cmp(&a["updated_at"].as_str()));
    items.truncate(100);
    Ok(Json(json!({"items":items})))
}
pub(crate) fn existing(state: &AppState, id: &str, stage: &str) -> Result<Option<Value>, AppError> {
    Ok(read(state, id)?["stages"]
        .as_array()
        .into_iter()
        .flatten()
        .find(|s| s["id"] == stage)
        .cloned())
}
pub(crate) async fn step(
    state: AppState,
    id: &str,
    stage: &str,
    use_model: bool,
    reuse: bool,
    job_token: &str,
) -> Result<Value, AppError> {
    let index = STAGES
        .iter()
        .position(|(s, _)| *s == stage)
        .ok_or_else(|| AppError::bad("invalid_stage", "选股研究步骤无效"))?;
    let mut run = read(&state, id)?;
    if run["stages"]
        .as_array()
        .unwrap()
        .iter()
        .take(index)
        .any(|s| s["status"] == "pending" || s["status"] == "running")
    {
        return Err(AppError::bad("stage_order", "请先完成前序选股核对"));
    }
    let old = run["stages"][index].clone();
    let trace_id = uuid::Uuid::new_v4().simple().to_string();
    run["stages"][index]["status"] = json!("running");
    run["stages"][index]["activity"] = json!("fetching");
    if use_model && index > 0 {
        run["stages"][index]["research_trace_id"] = json!(trace_id);
        run["stages"][index]["research_plan"] = crate::research_engine::runbook(stage);
    }
    save(&state, &mut run)?;
    let mut result;
    if index == 0 {
        let screened = match screening::run_value(state.clone(), run["criteria"].clone()).await {
            Ok(v) => v,
            Err(e) => {
                result = json!({"status":"failed","model_status":"disabled","data_status":"missing","evidence":[],"gaps":[{"operation":"screening","reason_code":e.code,"message":e.message}]});
                return finish_step(&state, &mut run, index, &mut result, job_token);
            }
        };
        let requested: Vec<_> = run["requested_symbols"].as_array().unwrap().clone();
        let selected: Vec<_> = requested
            .iter()
            .filter_map(|id| {
                screened["items"]
                    .as_array()
                    .unwrap()
                    .iter()
                    .find(|r| r["symbol"] == *id && r["state"] == "met")
                    .cloned()
            })
            .collect();
        let rejected: Vec<_> = requested
            .iter()
            .filter(|id| !selected.iter().any(|r| r["symbol"] == **id))
            .cloned()
            .collect();
        run["selected_candidates"] = json!(selected);
        run["universe"] = screened["universe"].clone();
        run["selection_changed"] = json!(rejected);
        let mut evidence = vec![];
        for row in &selected {
            for (n, check) in row["checks"].as_array().into_iter().flatten().enumerate() {
                evidence.push(json!({"evidence_id":format!("selection:{}:{}:{n}",id,row["symbol"].as_str().unwrap_or("")),"operation":"rust_screening","source":"rust_confirmed_conditions","as_of":check["basis"]["event_time"],"collected_at":Utc::now().to_rfc3339(),"data":{"symbol":row["symbol"],"name":row["name"],"metric":check["metric"],"value":check["value"],"unit":check["unit"],"status":"met"}}));
            }
        }
        evidence.push(json!({"evidence_id":format!("selection:{id}:scope"),"operation":"rust_screening","source":"rust_confirmed_conditions","as_of":Utc::now().to_rfc3339(),"data":{"name":"已核对候选范围","value":selected.len(),"unit":"只","description":format!("选定{}只，重新核对满足{}只，研究范围限于这些标的。",requested.len(),selected.len())}}));
        let gaps = if rejected.is_empty() {
            vec![]
        } else {
            vec![
                json!({"operation":"screening","reason_code":"selection_changed","message":"部分候选重新核对后不再满足或资料不足，已从研究集合移除"}),
            ]
        };
        result = json!({"status":if rejected.is_empty(){"complete"}else{"incomplete"},"data_status":"available","model_status":"not_required","evidence":evidence,"gaps":gaps,"report_markdown":format!("## 选股条件已重新核对\n\n本次选择{}只，当前满足条件{}只。后续只研究满足集合。",requested.len(),selected.len())});
    } else if run["selected_candidates"]
        .as_array()
        .is_none_or(|v| v.is_empty())
    {
        result = json!({"status":"complete","data_status":"empty","model_status":"not_required","evidence":run["stages"][0]["evidence"],"gaps":run["stages"][0]["gaps"],"report_markdown":"## 本次没有符合条件的候选\n\n重新核对后没有可研究标的，未调用模型。请调整条件或等待新的行情。"});
    } else {
        let mut packet = workflows::Packet::default();
        let mut seen = BTreeSet::new();
        for previous in run["stages"].as_array().unwrap().iter().take(index) {
            if let Some(memo) = workflows::stage_memo(previous) {
                packet.memos.push(memo);
            }
            for item in previous["evidence"].as_array().into_iter().flatten() {
                if seen.insert(item["evidence_id"].to_string()) {
                    packet.evidence.push(item.clone());
                }
            }
            packet
                .gaps
                .extend(previous["gaps"].as_array().into_iter().flatten().cloned());
        }
        if reuse {
            for item in old["evidence"].as_array().into_iter().flatten() {
                if seen.insert(item["evidence_id"].to_string()) {
                    packet.evidence.push(item.clone());
                }
            }
        }
        packet.source_notes.push(json!({"operation":"screening","reason_code":"bounded_sample","message":"只研究用户选定且重新核对通过的最多5只候选，不代表完整股票池或买入推荐"}));
        let selected = run["selected_candidates"]
            .as_array()
            .unwrap()
            .iter()
            .map(|r| {
                format!(
                    "{}（{}）",
                    r["name"].as_str().unwrap_or(""),
                    r["symbol"].as_str().unwrap_or("")
                )
            })
            .collect::<Vec<_>>()
            .join("、");
        let question = format!(
            "用户问题：{}。已核对的研究候选仅有：{selected}。不得添加研究候选或修改硬条件；可以引用同业作对照但必须标注对照身份。逐只核对公司经营/财务/估值与事件反证，给出相对优点、待核实事项、结论失效条件。不编造全市场排名、目标价、收益率或订单。",
            run["question"].as_str().unwrap_or("")
        );
        run["stages"][index]["evidence"] = json!(packet.evidence);
        run["stages"][index]["activity"] = json!("analyzing");
        save(&state, &mut run)?;
        result = workflows::finish(
            &state,
            stage,
            &question,
            use_model,
            packet,
            id,
            "条件选股研究",
            &trace_id,
            Some(job_token),
        )
        .await;
    }
    finish_step(&state, &mut run, index, &mut result, job_token)
}
fn finish_step(
    state: &AppState,
    run: &mut Value,
    index: usize,
    result: &mut Value,
    token: &str,
) -> Result<Value, AppError> {
    result["id"] = json!(STAGES[index].0);
    result["label"] = json!(STAGES[index].1);
    result["job_run_token"] = json!(token);
    result["updated_at"] = json!(Utc::now().to_rfc3339());
    run["stages"][index] = result.clone();
    save(state, run)?;
    Ok(result.clone())
}
pub fn routes() -> Router<ServerState> {
    Router::new()
        .route("/api/v1/screening/research", get(list).post(create))
        .route("/api/v1/screening/research/{id}", get(get_one))
}
