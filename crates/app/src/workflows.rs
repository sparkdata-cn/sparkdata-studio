use crate::{
    analytics, config,
    error::AppError,
    hub, model, screening,
    server::{AnalysisQuery, AppState, load_analysis},
    storage,
};
use axum::{
    Json, Router,
    extract::{Path, Query, State},
    http::StatusCode,
    routing::{get, post},
};
use chrono::Utc;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::{
    collections::{BTreeMap, BTreeSet},
    path::PathBuf,
};

pub(crate) const STAGES: &[(&str, &str)] = &[
    ("profile", "公司画像"),
    ("financials", "财务"),
    ("estimates", "一致预期"),
    ("valuation", "估值"),
    ("risk", "风险与反证"),
    ("report", "研究报告"),
];
pub(crate) const INDUSTRY_STAGES: &[(&str, &str)] = &[
    ("overview", "行业概览"),
    ("chain", "产业链位置"),
    ("drivers", "驱动与催化"),
    ("risks", "风险与反证"),
    ("summary", "综合研究"),
];
fn catalog(stages: &[(&str, &str)]) -> Value {
    json!(
        stages
            .iter()
            .map(|(id, label)| json!({"id":id,"label":label}))
            .collect::<Vec<_>>()
    )
}
fn gap(operation: &str, code: &str, message: &str) -> Value {
    json!({"operation":operation,"reason_code":code,"message":message})
}
fn empty_stage(id: &str, label: &str) -> Value {
    json!({"id":id,"label":label,"status":"pending","activity":"idle","data_status":"pending","model_status":"disabled","evidence":[],"gaps":[],"report":null,"question":"","provider_request_id":null,"usage":null,"attempts":0,"updated_at":null,"history":[]})
}

// 标题与分段由程序组装；正文只来自已通过既有结构和引用校验的报告。
pub(crate) fn report_markdown(report: &Value, source: &Value) -> Option<String> {
    model::validate_output(report, source).ok()?;
    let mut text = format!(
        "## 先看结论\n\n{}\n\n## 判断依据\n",
        report["summary"].as_str()?
    );
    let evidence = source["evidence"].as_array()?;
    let mut cited = BTreeSet::new();
    for claim in report["claims"].as_array()? {
        let kind = if claim["kind"] == "fact" {
            "已知资料"
        } else {
            "AI判断"
        };
        let refs = claim["evidence_ids"]
            .as_array()?
            .iter()
            .filter_map(Value::as_str)
            .filter_map(|id| evidence.iter().position(|e| e["evidence_id"] == id))
            .map(|i| {
                cited.insert(i);
                format!("资料{}", i + 1)
            })
            .collect::<Vec<_>>()
            .join("、");
        text.push_str(&format!(
            "\n- **{kind}：** {}（依据：{}）\n",
            claim["text"].as_str()?,
            refs
        ));
    }
    text.push_str(&format!(
        "\n## 主要风险\n\n{}\n\n## 接下来关注\n",
        report["counter_view"].as_str()?
    ));
    let missing = report["missing_data"].as_array()?;
    if missing.is_empty() {
        text.push_str("\n核对后续公告是否支持以上判断；新消息可能改变结论。\n");
    } else {
        for item in missing {
            text.push_str(&format!("\n- {}\n", item.as_str()?));
        }
    }
    if let Some(thesis) = report.get("research_thesis").filter(|v| v.is_object()) {
        text.push_str(&format!(
            "\n## 研究命题与后续验证\n\n{}\n\n**失效条件：** {}\n\n**下一步核对：** {}\n",
            thesis["statement"].as_str()?,
            thesis["invalidation_condition"].as_str()?,
            thesis["follow_up"].as_str()?
        ));
    }
    if let Some(answers) = report["research_answers"]
        .as_array()
        .filter(|v| !v.is_empty())
    {
        text.push_str("\n## 逐项核对\n");
        for answer in answers {
            let state = match answer["state"].as_str() {
                Some("supported") => "有资料支持",
                Some("challenged") => "存在反证",
                _ => "尚未核实",
            };
            text.push_str(&format!(
                "\n- **{state}：** {}\n",
                answer["conclusion"].as_str()?
            ));
        }
    }
    let metric_refs: BTreeSet<_> = report["claims"]
        .as_array()?
        .iter()
        .flat_map(|c| {
            c["metric_refs"]
                .as_array()
                .into_iter()
                .flatten()
                .filter_map(Value::as_str)
        })
        .collect();
    if !metric_refs.is_empty() {
        let metrics = crate::financial_metrics::build(source);
        text.push_str("\n## 程序核对的财务数值\n\n| 指标 | 主体与期间 | 口径 | 数值 |\n| --- | --- | --- | --- |\n");
        for r in metrics["records"]
            .as_array()
            .into_iter()
            .flatten()
            .filter(|r| r["id"].as_str().is_some_and(|id| metric_refs.contains(id)))
        {
            let cell = |v: &Value| {
                v.as_str()
                    .unwrap_or("待核对")
                    .replace('|', "／")
                    .replace(['\n', '\r'], " ")
            };
            text.push_str(&format!(
                "| {} | {} · {} | {} · {} · {} | {} {} |\n",
                cell(&r["subject"]),
                cell(&r["instrument_id"]),
                cell(&r["period_end"]),
                cell(&r["period_type"]),
                cell(&r["scope"]),
                cell(&r["currency"]),
                cell(&r["value"]),
                cell(&r["unit"])
            ));
        }
        text.push_str("\n口径未知项仅能转述来源值，不参与派生；单位换算与派生均由Rust完成。\n");
    }
    if source["quality_review"]["sufficiency"] == "partial" {
        text.push_str("\n**研究充分度：部分结果。** 仍有研究问题或财务口径待核实。\n");
    }
    text.push_str("\n## 资料出处\n");
    for index in cited {
        let item = &evidence[index];
        let title = item["data"]["title"]
            .as_str()
            .map(str::to_owned)
            .or_else(|| {
                crate::agent_skills::describe(item["operation"].as_str().unwrap_or(""))
                    .ok()
                    .and_then(|v| v["title"].as_str().map(str::to_owned))
            })
            .unwrap_or_else(|| {
                item["data"]["metric"]
                    .as_str()
                    .unwrap_or("本次公开资料")
                    .to_owned()
            });
        text.push_str(&format!(
            "\n- **资料{}**：{} · {}\n",
            index + 1,
            title.chars().take(100).collect::<String>(),
            item["as_of"]
                .as_str()
                .or(item["event_time"].as_str())
                .unwrap_or("来源时间待核对")
        ));
    }
    Some(text)
}

fn scope_note(gap: &Value) -> bool {
    matches!(
        gap["reason_code"].as_str(),
        Some("bounded_public_sources" | "bounded_context" | "bounded_sample")
    ) || (gap["reason_code"] == "source_limitation"
        && gap["message"].as_str().is_some_and(|text| {
            text.starts_with("产业链节点为研究框架")
                || text.starts_with("当前行业覆盖")
                || text.starts_with("海外RSS覆盖")
        }))
}

fn stage_view(stage: &Value) -> Value {
    let mut result = stage.clone();
    let mut notes = result["source_notes"]
        .as_array()
        .cloned()
        .unwrap_or_default();
    if let Some(gaps) = result["gaps"].as_array_mut() {
        gaps.retain(|gap| {
            if scope_note(gap) {
                notes.push(gap.clone());
                false
            } else {
                true
            }
        });
    }
    result["source_notes"] = json!(notes);
    if result["activity"].is_null() {
        result["activity"] = json!(match result["status"].as_str() {
            Some("running") => "fetching",
            Some("pending") => "idle",
            _ => "finished",
        });
    }
    result["report_markdown"] = json!(report_markdown(&result["report"], &result));
    if result["status"] == "incomplete"
        && result["evidence"].as_array().is_some_and(|rows| {
            rows.iter()
                .any(|e| e["source"] != "project_research_framework")
        })
        && result["model_status"] == "completed"
        && result["report_markdown"].is_string()
        && result["gaps"].as_array().is_some_and(|g| g.is_empty())
    {
        result["status"] = json!("complete");
        result["data_status"] = json!("available");
    }
    result
}

fn progress(stages: &[Value]) -> Value {
    let current = stages.iter().find(|s| s["status"] == "running");
    json!({
        "total":stages.len(),
        "completed":stages.iter().filter(|s|s["status"]=="complete").count(),
        "processed":stages.iter().filter(|s|matches!(s["status"].as_str(),Some("complete"|"incomplete"|"failed"))).count(),
        "partial":stages.iter().filter(|s|s["status"]=="incomplete").count(),
        "failed":stages.iter().filter(|s|s["status"]=="failed").count(),
        "current_stage":current.map(|s|&s["id"]),
        "current_label":current.map(|s|&s["label"]),
        "activity":current.map(|s|&s["activity"]),
    })
}

fn run_view(run: &Run) -> Value {
    let stages: Vec<_> = run.stages.iter().map(stage_view).collect();
    let result = stages.iter().rev().find(|s|s["report_markdown"].is_string()).map(|s|{
        let final_report = s["id"] == "report";
        json!({"stage_id":s["id"],"is_final":final_report,"title":s["report"]["title"],"report_markdown":s["report_markdown"],"input_snapshot_id":s["input_snapshot_id"],"data_receipt":s["data_receipt"],
            "notice":if final_report {"AI根据已取得资料整理；仍需留意下方缺少的资料。"} else {"这是当前阶段的分析，还不是综合结论。"}})
    });
    let mut value = json!(run);
    value["progress"] = progress(&stages);
    value["result"] = json!(result);
    value["stages"] = json!(stages);
    value
}
#[derive(Clone, Deserialize, Serialize)]
struct Run {
    id: String,
    symbol: String,
    name: String,
    created_at: String,
    updated_at: String,
    status: String,
    stages: Vec<Value>,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Create {
    id: String,
    symbol: String,
    name: String,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Execute {
    #[serde(skip)]
    job_owned: bool,
    #[serde(skip)]
    job_token: Option<String>,
    #[serde(default)]
    reuse_data: bool,
    #[serde(default)]
    question: String,
    #[serde(default)]
    use_model: bool,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct IndustryExecute {
    #[serde(skip)]
    job_owned: bool,
    #[serde(skip)]
    job_token: Option<String>,
    #[serde(default)]
    reuse_record: Option<String>,
    stage: String,
    #[serde(default)]
    question: String,
    #[serde(default)]
    use_model: bool,
}
#[derive(Default)]
pub(crate) struct Packet {
    pub(crate) evidence: Vec<Value>,
    pub(crate) gaps: Vec<Value>,
    pub(crate) source_notes: Vec<Value>,
    pub(crate) memos: Vec<Value>,
}
fn retained_packet(row: &Value) -> Option<Packet> {
    let evidence = row["evidence"].as_array()?.clone();
    if evidence.is_empty() {
        return None;
    }
    Some(Packet {
        memos: row["stage_memos"].as_array().cloned().unwrap_or_default(),
        evidence,
        gaps: row["gaps"]
            .as_array()
            .into_iter()
            .flatten()
            .filter(|g| g["operation"] != "model" && g["operation"] != "execution")
            .cloned()
            .collect(),
        source_notes: row["source_notes"].as_array().cloned().unwrap_or_default(),
    })
}

pub(crate) fn job_target(state: &AppState, kind: &str, target: &str) -> Result<String, AppError> {
    if kind == "screening" {
        return Ok(crate::screening_research::read(state, target)?["title"]
            .as_str()
            .unwrap_or("选股研究")
            .into());
    }
    if kind == "review" {
        return Ok(crate::review_studio::read(state, target)?["title"]
            .as_str()
            .unwrap_or("复盘")
            .to_owned());
    }
    if kind == "company" {
        return Ok(read_run(state, target)?.name);
    }
    if kind == "industry" {
        return hub::industry_definitions()["items"]
            .as_array()
            .into_iter()
            .flatten()
            .find(|v| v["id"] == target)
            .and_then(|v| v["name"].as_str())
            .map(str::to_owned)
            .ok_or_else(|| AppError::bad("industry_unknown", "行业不存在"));
    }
    Err(AppError::bad("invalid_job_kind", "研究类型无效"))
}
pub(crate) fn job_existing(
    state: &AppState,
    kind: &str,
    target: &str,
    stage: &str,
) -> Result<Option<Value>, AppError> {
    if kind == "screening" {
        return crate::screening_research::existing(state, target, stage);
    }
    if kind == "review" {
        return Ok(crate::review_studio::read(state, target)?["stages"]
            .get(stage)
            .cloned());
    }
    if kind == "company" {
        return Ok(read_run(state, target)?
            .stages
            .iter()
            .find(|v| v["id"] == stage)
            .map(stage_view));
    }
    Ok(files(state, "industry-reports", Some(target))?
        .into_iter()
        .find(|v| v["stage"] == stage)
        .map(|v| stage_view(&v)))
}
#[allow(clippy::too_many_arguments)]
pub(crate) async fn job_step(
    state: AppState,
    kind: &str,
    target: &str,
    stage: &str,
    question: &str,
    use_model: bool,
    reuse_record: Option<String>,
    reuse_data: bool,
    job_token: &str,
) -> Result<Value, AppError> {
    if kind == "screening" {
        return crate::screening_research::step(
            state, target, stage, use_model, reuse_data, job_token,
        )
        .await;
    }
    if kind == "review" {
        return crate::review_studio::job_step(state, target, stage, use_model, job_token).await;
    }
    if kind == "company" {
        let result = execute(
            State(state),
            Path((target.into(), stage.into())),
            Json(Execute {
                job_owned: true,
                job_token: Some(job_token.to_owned()),
                question: question.into(),
                use_model,
                reuse_data,
            }),
        )
        .await?
        .0;
        return result["stages"]
            .as_array()
            .and_then(|a| a.iter().find(|v| v["id"] == stage))
            .cloned()
            .ok_or_else(|| AppError::bad("invalid_stage", "研究步骤不存在"));
    }
    Ok(industry_research(
        State(state),
        Path(target.into()),
        Json(IndustryExecute {
            job_owned: true,
            job_token: Some(job_token.to_owned()),
            stage: stage.into(),
            question: question.into(),
            use_model,
            reuse_record,
        }),
    )
    .await?
    .0)
}

fn workflow_path(state: &AppState, id: &str) -> Result<PathBuf, AppError> {
    if !storage::valid_id(id) {
        return Err(AppError::bad("invalid_id", "研究记录ID无效"));
    }
    Ok(state
        .config
        .data_dir
        .join("workflows")
        .join(format!("{id}.json")))
}
fn ensure_dir(state: &AppState, name: &str) -> Result<PathBuf, AppError> {
    let dir = state.config.data_dir.join(name);
    config::private_dir(&dir)
        .map_err(|_| AppError::unavailable("storage_failed", "无法创建研究目录"))?;
    Ok(dir)
}
fn read_run(state: &AppState, id: &str) -> Result<Run, AppError> {
    let run: Run = serde_json::from_value(storage::read_json(&workflow_path(state, id)?)?)
        .map_err(|_| AppError::unavailable("invalid_workflow", "研究记录格式损坏"))?;
    if run.id != id
        || !analytics::valid_symbol(&run.symbol)
        || run.stages.len() != STAGES.len()
        || run.stages.iter().zip(STAGES).any(|(s, (sid, _))| {
            s["id"] != *sid
                || !matches!(
                    s["status"].as_str(),
                    Some("pending" | "running" | "complete" | "incomplete" | "failed")
                )
                || !s["evidence"].is_array()
                || !s["gaps"].is_array()
                || !s["history"].is_array()
                || s["attempts"].as_u64().is_none()
        })
    {
        return Err(AppError::unavailable(
            "invalid_workflow",
            "研究阶段记录损坏，未覆盖原文件",
        ));
    }
    Ok(run)
}
fn save_run(state: &AppState, run: &Run) -> Result<(), AppError> {
    ensure_dir(state, "workflows")?;
    storage::write_json(&workflow_path(state, &run.id)?, &json!(run))
}
fn run_status(run: &Run) -> String {
    if run.stages.iter().any(|s| s["status"] == "running") {
        "running"
    } else if run.stages.iter().all(|s| s["status"] == "complete") {
        "complete"
    } else if run.stages.iter().all(|s| s["status"] == "pending") {
        "pending"
    } else {
        "incomplete"
    }
    .into()
}
fn files(state: &AppState, name: &str, industry: Option<&str>) -> Result<Vec<Value>, AppError> {
    let dir = state.config.data_dir.join(name);
    if !dir.exists() {
        return Ok(vec![]);
    }
    let entries = std::fs::read_dir(dir)
        .map_err(|_| AppError::unavailable("storage_failed", "无法读取研究目录"))?;
    let mut rows = Vec::new();
    for entry in entries {
        let path = entry
            .map_err(|_| AppError::unavailable("storage_failed", "无法读取研究文件"))?
            .path();
        if path.extension().and_then(|x| x.to_str()) == Some("json") {
            let value = storage::read_json(&path)?;
            if industry.is_none_or(|id| value["industry_id"] == id) {
                rows.push(value);
            }
        }
    }
    rows.sort_by(|a, b| {
        b["updated_at"]
            .as_str()
            .cmp(&a["updated_at"].as_str())
            .then_with(|| b["id"].as_str().cmp(&a["id"].as_str()))
    });
    Ok(rows)
}
fn industry_heads(rows: &[Value]) -> Vec<&Value> {
    INDUSTRY_STAGES
        .iter()
        .filter_map(|(stage, _)| rows.iter().find(|r| r["stage"] == *stage))
        .collect()
}
fn industry_stage_views(rows: &[Value]) -> Vec<Value> {
    let mut newer_predecessor = None;
    INDUSTRY_STAGES
        .iter()
        .map(|(sid, label)| {
            let Some(row) = rows.iter().find(|r| r["stage"] == *sid) else {
                return empty_stage(sid, label);
            };
            let updated = row["updated_at"]
                .as_str()
                .and_then(|s| chrono::DateTime::parse_from_rfc3339(s).ok());
            let started = row["created_at"]
                .as_str()
                .and_then(|s| chrono::DateTime::parse_from_rfc3339(s).ok())
                .or(updated);
            let invalidated = newer_predecessor
                .zip(started)
                .is_some_and(|(prior, current)| prior > current);
            newer_predecessor = newer_predecessor.max(updated);
            let mut view = if invalidated {
                empty_stage(sid, label)
            } else {
                stage_view(row)
            };
            view["record_id"] = row["id"].clone();
            view["id"] = json!(sid);
            view["label"] = json!(label);
            view["invalidated"] = json!(invalidated);
            if invalidated {
                view["gaps"] = json!([gap(
                    sid,
                    "predecessor_updated",
                    "前面的研究已更新，这一步需要重新分析；旧报告仍在历史记录中"
                )]);
            }
            view
        })
        .collect()
}
async fn list(State(state): State<AppState>) -> Result<Json<Value>, AppError> {
    let rows=files(&state,"workflows",None)?.into_iter().take(100).map(|r|json!({"id":r["id"],"symbol":r["symbol"],"name":r["name"],"created_at":r["created_at"],"updated_at":r["updated_at"],"status":r["status"],"completed_stages":r["stages"].as_array().map(|s|s.iter().filter(|s|s["status"]=="complete").count()).unwrap_or(0),"total_stages":6})).collect::<Vec<_>>();
    Ok(Json(json!({"items":rows,"stages":catalog(STAGES)})))
}
async fn create(
    State(state): State<AppState>,
    Json(input): Json<Create>,
) -> Result<Json<Value>, AppError> {
    let code = input.symbol.split_once(':').map(|(_, c)| c).unwrap_or("");
    let equity = (input.symbol.starts_with("XSHG:")
        && (code.starts_with("60") || code.starts_with("68")))
        || (input.symbol.starts_with("XSHE:")
            && (code.starts_with("00") || code.starts_with("30")))
        || (input.symbol.starts_with("XBSE:")
            && (code.starts_with('4') || code.starts_with('8') || code.starts_with("92")));
    if !analytics::valid_symbol(&input.symbol)
        || !equity
        || input.name.trim().is_empty()
        || input.name.chars().count() > 40
    {
        return Err(AppError::bad(
            "invalid_research_symbol",
            "请选择内地A股并填写名称；ETF/指数继续使用六维指标页",
        ));
    }
    let path = workflow_path(&state, &input.id)?;
    let _guard = state.review_lock.lock().await;
    if path.exists() {
        let old = read_run(&state, &input.id)?;
        return if old.symbol == input.symbol && old.name == input.name {
            Ok(Json(run_view(&old)))
        } else {
            Err(AppError::new(
                StatusCode::CONFLICT,
                "id_conflict",
                "研究ID已用于另一标的",
            ))
        };
    }
    let now = Utc::now().to_rfc3339();
    let run = Run {
        id: input.id,
        symbol: input.symbol,
        name: input.name,
        created_at: now.clone(),
        updated_at: now,
        status: "pending".into(),
        stages: STAGES
            .iter()
            .map(|(id, label)| empty_stage(id, label))
            .collect(),
    };
    save_run(&state, &run)?;
    Ok(Json(run_view(&run)))
}
#[derive(Deserialize, Default)]
#[serde(deny_unknown_fields)]
struct RunRead {
    #[serde(default)]
    compact: bool,
}
async fn get_run(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Query(query): Query<RunRead>,
) -> Result<Json<Value>, AppError> {
    let _guard = state.review_lock.lock().await;
    let mut run = read_run(&state, &id)?;
    // shortcut: 批量许可空闲而文件仍running意味着服务中断；以后后台任务引擎接管任务租约。
    if state.batch_limit.available_permits() > 0
        && run.stages.iter().any(|s| s["status"] == "running")
    {
        for s in &mut run.stages {
            if s["status"] == "running" {
                s["status"] = json!("failed");
                s["activity"] = json!("finished");
                s["model_status"] = json!("interrupted");
                s["gaps"].as_array_mut().unwrap().push(gap(
                    "execution",
                    "interrupted",
                    "上次执行被服务中断，已有资料保留，可重试",
                ));
            }
        }
        run.status = run_status(&run);
        save_run(&state, &run)?;
    }
    let mut view = run_view(&run);
    // 页面轮询只传当前步骤；旧尝试仍保存在原文件和完整查询中。
    if query.compact {
        for stage in view["stages"].as_array_mut().into_iter().flatten() {
            if let Some(fields) = stage.as_object_mut() {
                fields.remove("history");
            }
        }
    }
    view["job"] = json!(crate::research_jobs::latest(&state, "company", &id).await?);
    Ok(Json(view))
}
fn scalar(value: &Value) -> Option<Value> {
    match value {
        Value::String(s) => Some(json!(s.chars().take(1200).collect::<String>())),
        Value::Number(n) => Some(json!(n.to_string())),
        Value::Bool(b) => Some(json!(b)),
        _ => None,
    }
}
fn select(row: &Value, fields: &[&str]) -> Value {
    let mut value = serde_json::Map::new();
    for field in fields {
        if let Some(v) = scalar(&row[*field]) {
            value.insert((*field).into(), v);
        }
    }
    Value::Object(value)
}
fn evidence(operation: &str, data: Value, meta: &Value, as_of: Value, source: &str) -> Value {
    let digest = format!(
        "{:x}",
        Sha256::digest(format!("{operation}:{data}:{}", meta["request_id"]).as_bytes())
    );
    json!({"evidence_id":format!("wf:{}",&digest[..24]),"operation":operation,"source":source,"request_id":meta["request_id"],"as_of":as_of,"collected_at":meta["app_acquisition"]["acquired_at"].as_str().or(meta["generated_at"].as_str()),"data":data})
}
fn exchange_dot_symbol(symbol: &str) -> String {
    let (mic, code) = symbol.split_once(':').unwrap();
    format!(
        "{code}.{}",
        match mic {
            "XSHG" => "SH",
            "XSHE" => "SZ",
            _ => "BJ",
        }
    )
}
fn row_matches(row: &Value, symbol: &str) -> bool {
    let expected = symbol.split_once(':').map(|(_, s)| s).unwrap_or("");
    ["stockcode", "stockCode", "code", "secuCode"]
        .iter()
        .filter_map(|key| row[*key].as_str())
        .any(|c| c == expected || c == symbol || c == exchange_dot_symbol(symbol))
}
async fn rows(
    state: &AppState,
    operation: &str,
    parameters: Value,
    fields: &[&str],
    symbol: &str,
    packet: &mut Packet,
) {
    let page_limit = parameters["pageSize"].as_u64().unwrap_or(30) as usize;
    let response = tokio::time::timeout(
        std::time::Duration::from_secs(30),
        screening::operation(&state.config, operation, parameters),
    )
    .await
    .unwrap_or_else(|_| {
        Err(AppError::unavailable(
            "market_timeout",
            "本阶段来源超时，已保留其他取得的证据",
        ))
    });
    match response {
        Ok(raw) => match screening::operation_rows(&raw) {
            Ok(rows) => {
                let mut accepted = 0;
                for row in rows.iter().take(30) {
                    if !row_matches(row, symbol) {
                        packet.gaps.push(gap(
                            operation,
                            "identity_unverified",
                            "数据行未提供与当前证券一致的代码，未作为证据",
                        ));
                        continue;
                    }
                    let mut data = select(row, fields);
                    if operation == "FinancialStatement" {
                        data.as_object_mut().unwrap().extend(
                            select(
                                row,
                                &[
                                    "stockobject",
                                    "currency",
                                    "consolidation_scope",
                                    "mergedadjustedsymbol",
                                ],
                            )
                            .as_object()
                            .unwrap()
                            .clone(),
                        );
                    }
                    if operation == "ConsensusExpectation" {
                        for (field, unit) in [
                            ("opincomeavg", "万元"),
                            ("pnetprofitavg", "万元"),
                            ("epsavg", "元/股"),
                            ("peavg", "倍"),
                            ("pbavg", "倍"),
                        ] {
                            if data.get(field).is_some() {
                                data[format!("{field}_unit")] = json!(unit);
                            }
                        }
                        data["forecast_kind"] = json!("analyst_consensus_not_realized");
                    }
                    if data.as_object().is_none_or(|o| o.is_empty()) {
                        continue;
                    }
                    let as_of = ["date", "enddate", "publishDate", "tradingDate", "time"]
                        .iter()
                        .find_map(|key| row[*key].as_str())
                        .map(|s| json!(s))
                        .unwrap_or(Value::Null);
                    let mut item =
                        evidence(operation, data, &raw["meta"], as_of, "online_sparkdata");
                    item["instrument_id"] = json!(symbol);
                    packet.evidence.push(item);
                    accepted += 1;
                }
                if accepted == 0 {
                    packet.gaps.push(gap(
                        operation,
                        "empty_or_unverified",
                        "未取得可核验的本证券数据行",
                    ));
                }
                if rows.len() >= page_limit || rows.len() > 30 {
                    packet.gaps.push(gap(
                        operation,
                        "bounded_sample",
                        "本次达到单页采样上限，未确认完整历史覆盖",
                    ));
                }
            }
            Err(e) => packet.gaps.push(gap(operation, &e.code, &e.message)),
        },
        Err(e) => packet.gaps.push(gap(operation, &e.code, &e.message)),
    }
}
async fn snapshot(state: &AppState, symbol: &str, packet: &mut Packet) {
    let result = tokio::time::timeout(
        std::time::Duration::from_secs(32),
        load_analysis(
            state,
            AnalysisQuery {
                symbol: symbol.into(),
                adjustment: "raw".into(),
                refresh: false,
            },
        ),
    )
    .await
    .unwrap_or_else(|_| {
        Err(AppError::unavailable(
            "market_timeout",
            "行情快照超时，其他证据保留",
        ))
    });
    match result {
        Ok(s) => {
            packet.evidence.extend(s["evidence"].as_array().into_iter().flatten().take(12).cloned().map(|mut e|{e["data"]=json!({"metric":e["metric_id"],"label":e["label"],"value":e["value"],"unit":e["unit"],"quality":e["quality"],"adjustment":e["adjustment"]});e["operation"]=json!("rust_analytics");e["as_of"]=e["event_time"].clone();e["collected_at"]=e["ingested_at"].clone();e}));
            if s["quality"] != "available" {
                packet.gaps.push(gap(
                    "market_snapshot",
                    "stale_or_missing",
                    "行情过期或不足，不能作为当前完整证据",
                ));
            }
        }
        Err(e) => packet
            .gaps
            .push(gap("market_snapshot", &e.code, &e.message)),
    }
}
pub(crate) fn stage_memo(stage: &Value) -> Option<Value> {
    let report = stage.get("report")?;
    model::validate_output(report, stage).ok()?;
    Some(
        json!({"stage":stage.get("stage").unwrap_or(&stage["id"]),"kind":"prior_model_inference_not_fact","summary":report["summary"].as_str()?.chars().take(1200).collect::<String>(),"counter_view":report["counter_view"].as_str()?.chars().take(800).collect::<String>()}),
    )
}
fn previous(run: &Run, packet: &mut Packet, max_stage: usize) {
    let mut seen: BTreeSet<_> = packet
        .evidence
        .iter()
        .filter_map(|e| e["evidence_id"].as_str().map(str::to_owned))
        .collect();
    for stage in run.stages.iter().take(max_stage) {
        let cited: BTreeSet<_> = stage["report"]["claims"]
            .as_array()
            .into_iter()
            .flatten()
            .flat_map(|c| c["evidence_ids"].as_array().into_iter().flatten())
            .filter_map(Value::as_str)
            .collect();
        if let Some(memo) = stage_memo(stage) {
            packet.memos.push(memo);
        }
        for e in stage["evidence"].as_array().into_iter().flatten() {
            if seen.insert(e["evidence_id"].as_str().unwrap_or("").to_owned()) {
                let mut item = e.clone();
                if e["evidence_id"]
                    .as_str()
                    .is_some_and(|id| cited.contains(id))
                {
                    item["prior_cited"] = json!(true);
                }
                packet.evidence.push(item);
            } else if e["evidence_id"]
                .as_str()
                .is_some_and(|id| cited.contains(id))
                && let Some(item) = packet
                    .evidence
                    .iter_mut()
                    .find(|v| v["evidence_id"] == e["evidence_id"])
            {
                item["prior_cited"] = json!(true);
            }
        }
        packet
            .gaps
            .extend(stage["gaps"].as_array().into_iter().flatten().cloned());
        if stage["status"] != "complete" {
            packet.gaps.push(gap(
                stage["id"].as_str().unwrap_or("stage"),
                "predecessor_incomplete",
                "前序阶段尚未完整核验，结论只能作为部分研究",
            ));
        }
    }
}
async fn company_packet(state: &AppState, run: &Run, stage: &str) -> Packet {
    let mut p = Packet::default();
    let symbol = &run.symbol;
    let stock = json!([exchange_dot_symbol(symbol)]);
    match stage {
        "profile" => {
            let mut profile = Packet::default();
            let mut prices = Packet::default();
            tokio::join!(
                rows(
                    state,
                    "CompanyBasicInfo",
                    json!({"stockObject":stock,"pageNo":1,"pageSize":5}),
                    &[
                        "stockcode",
                        "stockname",
                        "chiname",
                        "listeddate",
                        "industrysw",
                        "businessmajor",
                        "briefintrotext",
                        "mainbizproductline"
                    ],
                    symbol,
                    &mut profile
                ),
                snapshot(state, symbol, &mut prices)
            );
            p.evidence.extend(profile.evidence);
            p.evidence.extend(prices.evidence);
            p.gaps.extend(profile.gaps);
            p.gaps.extend(prices.gaps);
            p.gaps.push(gap(
                "trading_calendar",
                "not_adapted",
                "正式交易日历尚未适配；行情时效仅按现有7自然日规则",
            ));
        }
        "financials" => {
            rows(state,"FinancialStatement",json!({"stockObject":stock,"finStatementSubject":["营业总收入","归属于母公司所有者的净利润","资产总计","经营活动产生的现金流量净额"],"pageNo":1,"pageSize":30}),&["stockcode","stockname","finstatementsubject","date","reportdate","accountingmethod","financevalue","unit","yoy","qoq","reportname"],symbol,&mut p).await;
            p.gaps.push(gap("financial_basis","verification_required","单季/TTM仅在Rust核实主体、期间、核算方式、币种与合并范围后计算；缺少来源口径则保留原值，不宣称历史PIT"));
        }
        "estimates" => {
            rows(
                state,
                "ConsensusExpectation",
                json!({"stockObject":stock,"pageNo":1,"pageSize":20}),
                &[
                    "stockcode",
                    "stockname",
                    "enddate",
                    "forecastyear",
                    "opincomeavg",
                    "pnetprofitavg",
                    "epsavg",
                    "peavg",
                    "pbavg",
                ],
                symbol,
                &mut p,
            )
            .await;
            p.gaps.push(gap(
                "consensus_dispersion_cagr",
                "insufficient_contract",
                "机构家数、预测上下界与同财年口径尚未核验；不把预测当已实现事实，不计算分歧或CAGR",
            ));
        }
        "valuation" => {
            match screening::operation(
                &state.config,
                "AShareLiveQuote",
                json!({"stockObject":stock}),
            )
            .await
            {
                Ok(raw) => match screening::operation_rows(&raw) {
                    Ok(rows) => {
                        for row in rows.iter().filter(|r| row_matches(r, symbol)).take(1) {
                            for metric in screening::quote_metrics(row, &raw["meta"], Utc::now())
                                .as_array()
                                .into_iter()
                                .flatten()
                                .filter(|m| {
                                    m["status"] == "available"
                                        && matches!(
                                            m["id"].as_str(),
                                            Some("pe_ttm" | "pb" | "market_cap")
                                        )
                                })
                            {
                                p.evidence.push(evidence("AShareLiveQuote",json!({"metric":metric["id"],"value":metric["value"],"unit":if metric["id"]=="market_cap"{"亿元"}else{"倍"}}),&raw["meta"],metric["basis"]["event_time"].clone(),"online_sparkdata"));
                            }
                        }
                        if p.evidence.is_empty() {
                            p.gaps.push(gap(
                                "AShareLiveQuote",
                                "valuation_missing",
                                "行情估值字段/时点缺失或无法匹配证券",
                            ));
                        }
                    }
                    Err(e) => p.gaps.push(gap("AShareLiveQuote", &e.code, &e.message)),
                },
                Err(e) => p.gaps.push(gap("AShareLiveQuote", &e.code, &e.message)),
            }
            p.gaps.push(gap(
                "valuation_recalculation",
                "not_adapted",
                "PE/PB仅为已核验来源原值；独立TTM、分位、PEG和目标价未计算",
            ));
        }
        "risk" => {
            rows(
                state,
                "AShareAnnouncement",
                json!({"stockObject":stock,"pageNo":1,"pageSize":15}),
                &[
                    "id",
                    "stockCode",
                    "stockName",
                    "title",
                    "publishDate",
                    "sourceTitle",
                    "sourceAddress",
                ],
                symbol,
                &mut p,
            )
            .await;
            previous(run, &mut p, 4);
            p.gaps.push(gap(
                "source_conflicts",
                "coverage_incomplete",
                "本次公告为有界线索样本，多源冲突与完整风险事件覆盖未核验",
            ));
        }
        "report" => previous(run, &mut p, 5),
        _ => {}
    }
    p
}
fn instructions(stage: &str) -> &'static str {
    match stage {
        "profile" => "明确公司身份、业务与行业，不能凭印象补护城河，未核验写缺口。",
        "financials" => "只转述财务原值与单位、报告期、累计/单季口径，不计算同比、TTM或比率。",
        "estimates" => "一致预期是机构预测不是事实，写清预测年度、来源时间；不补机构数，不算CAGR。",
        "valuation" => "只陈述来源PE/PB/市值；不生成目标价、估值结论或任何自行计算的数。",
        "risk" | "risks" => {
            "列与已有判断相反的证据、未核验风险、需要什么后续数据才能裁决。新闻标题只能作为线索。"
        }
        "chain" => "产业链定义是人工研究框架不是已证实事实，区分上中下游、传导假设与来源证据。",
        "drivers" => "区分事件发生、来源报道与催化推断；每条假设写潜在反证，不预测价格。",
        "overview" => "概述行业范围和可核验公开资料；资料缺失与订阅受限必须说明。",
        _ => {
            "summary先用两三句话给出基于当前资料的明确研究结论，说明判断及适用条件，不只是罗列资料，不输出买卖指令。claims解释支撑结论的事实或推断，counter_view写最重要的风险与反证，missing_data只列输入明确缺少或需继续核实的资料。用普通股民能理解的中文，不用技术术语。不要推测或复述流程完成状态，状态由程序独立显示。"
        }
    }
}
// 仅白名单公开研究字段；持仓、日志、计划和任意磁盘内容没有进入此函数的路径。
pub fn public_context(packet: &Value) -> Value {
    public_context_limited(packet, 40, 48 * 1024)
}
/// 完整的有界公开证据归档与实际送入模型的样本分开，不能在取样时删掉后续所需原值。
pub(crate) fn research_archive(packet: &Value) -> Value {
    public_context_limited(packet, 100, 128 * 1024)
}
fn public_context_limited(packet: &Value, max_rows: usize, max_bytes: usize) -> Value {
    let all = packet["evidence"]
        .as_array()
        .map(Vec::as_slice)
        .unwrap_or(&[]);
    let mut groups: BTreeMap<&str, Vec<&Value>> = BTreeMap::new();
    for row in all {
        groups
            .entry(row["operation"].as_str().unwrap_or("unknown"))
            .or_default()
            .push(row);
    }
    for rows in groups.values_mut() {
        rows.sort_by_key(|e| e["prior_cited"] != true);
    }
    let mut selected = Vec::new();
    // 每个数据操作轮流取一条，避免财务长表挤掉估值、一致预期和公告。
    for round in 0..max_rows {
        for rows in groups.values() {
            if selected.len() < max_rows
                && let Some(row) = rows.get(round)
            {
                selected.push(*row);
            }
        }
    }
    let evidence: Vec<_> = selected
        .into_iter()
        .map(|e| {
            let mut row = select(
                e,
                &[
                    "evidence_id",
                    "instrument_id",
                    "operation",
                    "source",
                    "request_id",
                    "as_of",
                    "collected_at",
                    "snapshot_id",
                    "value",
                    "unit",
                    "quality",
                    "adjustment",
                    "event_time",
                    "available_at",
                    "ingested_at",
                    "publisher",
                    "published_date",
                    "time_precision",
                    "last_price",
                    "status",
                    "reason",
                ],
            );
            row["data"] = select(
                &e["data"],
                &[
                    "metric",
                    "value",
                    "unit",
                    "quality",
                    "adjustment",
                    "stockcode",
                    "stockname",
                    "chiname",
                    "listeddate",
                    "industrysw",
                    "businessmajor",
                    "briefintrotext",
                    "mainbizproductline",
                    "finstatementsubject",
                    "date",
                    "reportdate",
                    "accountingmethod",
                    "stockobject",
                    "currency",
                    "consolidation_scope",
                    "mergedadjustedsymbol",
                    "financevalue",
                    "yoy",
                    "qoq",
                    "reportname",
                    "enddate",
                    "forecastyear",
                    "opincomeavg",
                    "pnetprofitavg",
                    "epsavg",
                    "peavg",
                    "pbavg",
                    "id",
                    "stockCode",
                    "stockName",
                    "title",
                    "publishDate",
                    "sourceTitle",
                    "sourceAddress",
                    "name",
                    "description",
                    "thesis",
                    "as_of",
                    "summary",
                    "source",
                    "source_name",
                    "url",
                    "source_url",
                    "source_operation",
                    "published_at",
                    "event_time",
                    "ingested_at",
                    "symbol",
                    "role",
                    "price",
                    "change_percent",
                    "label",
                    "stage",
                    "opincomeavg_unit",
                    "pnetprofitavg_unit",
                    "epsavg_unit",
                    "peavg_unit",
                    "pbavg_unit",
                    "forecast_kind",
                    "publisher",
                    "published_date",
                    "time_precision",
                    "last_price",
                    "status",
                    "reason",
                ],
            );
            row["data"].as_object_mut().unwrap().extend(
                select(&e["data"], INDUSTRY_PUBLIC_FIELDS)
                    .as_object()
                    .unwrap()
                    .clone(),
            );
            let mut display=serde_json::Map::new();
            for field in ["opincomeavg","pnetprofitavg"] {
                if row["data"][format!("{field}_unit")]=="万元"
                    && let Some(v)=row["data"][field].as_str().and_then(|s|s.parse::<rust_decimal::Decimal>().ok()).and_then(|v|v.checked_div(rust_decimal::Decimal::from(10000))) {
                        display.insert(field.into(),json!({"value":v.round_dp(2).to_string(),"unit":"亿元","original_value":row["data"][field],"original_unit":"万元","rounding":"Rust保留两位小数，仅作单位展示"}));
                    }
            }
            if !display.is_empty(){row["data"]["display_amounts"]=Value::Object(display);}
            row
        })
        .collect();
    let gaps: Vec<_> = packet["gaps"]
        .as_array()
        .into_iter()
        .flatten()
        .take(40)
        .map(|g| {
            let mut value = select(g, &["operation", "reason_code", "message"]);
            if let Some(message) = value["message"].as_str() {
                value["message"] = json!(message.chars().take(200).collect::<String>());
            }
            value
        })
        .collect();
    let notes: Vec<_> = packet["source_notes"]
        .as_array()
        .into_iter()
        .flatten()
        .take(30)
        .map(|note| select(note, &["operation", "reason_code", "message"]))
        .collect();
    let count = all.len();
    let omitted = count - evidence.len();
    let mut context = json!({"symbol":packet["symbol"],"name":packet["name"],"as_of":packet["as_of"],"adjustment":"raw","dimensions":[],"stage_memos":packet["stage_memos"].as_array().into_iter().flatten().take(6).map(|m|select(m,&["stage","kind","summary","counter_view"])).collect::<Vec<_>>(),"evidence":evidence,"conflicts":[],"warnings":gaps,"evidence_summary":{"context_kind":"bounded_public_research","numeric_policy":"source_values_or_rust_only","max_context_bytes":max_bytes,"omitted_evidence":omitted,"scope_notes":notes}});
    while serde_json::to_vec(&context).is_ok_and(|v| v.len() > max_bytes)
        && context["evidence"]
            .as_array()
            .is_some_and(|v| !v.is_empty())
    {
        context["evidence"].as_array_mut().unwrap().pop();
        context["evidence_summary"]["omitted_evidence"] =
            json!(count - context["evidence"].as_array().unwrap().len());
    }
    context
}
#[allow(clippy::too_many_arguments)]
pub(crate) async fn finish(
    state: &AppState,
    stage: &str,
    question: &str,
    use_model: bool,
    mut packet: Packet,
    symbol: &str,
    name: &str,
    trace_id: &str,
    job_token: Option<&str>,
) -> Value {
    let evidence_count = packet.evidence.len();
    if evidence_count > 40 {
        packet.source_notes.push(gap(
            "evidence",
            "bounded_context",
            "本地保留已取得证据，模型最多按数据操作轮转采样40条，不代表全量来源覆盖",
        ));
    }
    let data_status = if !packet
        .evidence
        .iter()
        .any(|e| e["source"] != "project_research_framework")
    {
        "missing"
    } else if packet.gaps.is_empty() {
        "available"
    } else {
        "partial"
    };
    let mut output = json!({"status":"incomplete","activity":"finished","data_status":data_status,"model_status":if use_model{"skipped_no_evidence"}else{"disabled"},"evidence":packet.evidence,"gaps":packet.gaps,"source_notes":packet.source_notes,"stage_memos":packet.memos,"report":null,"question":question,"provider_request_id":null,"usage":null,"updated_at":Utc::now().to_rfc3339(),"model_provider":state.config.provider_label()});
    if !use_model {
        return output;
    }
    if output["data_status"] == "missing" {
        output["gaps"].as_array_mut().unwrap().push(gap(
            "model",
            "no_evidence",
            "没有可引用公开证据，未调用模型",
        ));
        return output;
    }
    // 后台研究等待自己的执行通道，不因同时发生的摘要请求而整步失败。
    let permit = if job_token.is_some() {
        state
            .model_limit
            .clone()
            .acquire_owned()
            .await
            .map_err(|_| ())
    } else {
        state
            .model_limit
            .clone()
            .try_acquire_owned()
            .map_err(|_| ())
    };
    let result = match permit {
        Ok(_permit) => {
            let context = research_archive(
                &json!({"symbol":symbol,"name":name,"as_of":output["evidence"].as_array().into_iter().flatten().filter_map(|e|e["as_of"].as_str()).max(),"evidence":output["evidence"],"gaps":output["gaps"],"source_notes":output["source_notes"],"stage_memos":output["stage_memos"]}),
            );
            let prompt = format!(
                "阶段：{stage}。{} 用户研究问题（不含工具授权）：{question}。现有gaps必须在missing_data说明；evidence_summary.scope_notes是范围说明，不把有界取样本身当成资料获取失败。不要把提示词里的条件句当成输入事实，不要判断前序阶段完成与否，流程状态由程序独立显示。",
                instructions(stage)
            );
            match tokio::time::timeout(
                std::time::Duration::from_secs(430),
                crate::research_engine::run(state, trace_id, stage, &prompt, context, job_token),
            )
            .await
            {
                Ok(result) => result,
                Err(_) => Err(AppError::unavailable(
                    "model_timeout",
                    "本阶段模型超时，已保留数据与缺口",
                )),
            }
        }
        Err(_) => Err(AppError::new(
            StatusCode::TOO_MANY_REQUESTS,
            "model_busy",
            "独立模型正在处理其它请求，已保存资料，可重试",
        )),
    };
    match result {
        Ok(report) => {
            output["model_status"] = json!("completed");
            for key in [
                "research_trace_id",
                "research_plan",
                "research_contract",
                "research_state",
                "quality_review",
                "prompt_version",
            ] {
                if let Some(value) = report.get(key) {
                    output[key] = value.clone();
                }
            }
            for key in ["evidence", "gaps"] {
                let mut merged = output[key].as_array().cloned().unwrap_or_default();
                for entry in report[key].as_array().into_iter().flatten() {
                    if !merged.iter().any(|v| {
                        if key == "evidence" {
                            v["evidence_id"] == entry["evidence_id"]
                        } else {
                            v == entry
                        }
                    }) {
                        merged.push(entry.clone());
                    }
                }
                output[key] = json!(merged);
            }
            let coverage_missing = report["quality_review"]["coverage"]
                .as_array()
                .into_iter()
                .flatten()
                .any(|c| c["state"] == "missing");
            if report["quality_review"]["sufficiency"] != "complete" {
                output["gaps"].as_array_mut().unwrap().push(gap(
                    "research_questions",
                    "unresolved",
                    "研究问题或财务口径仍有未核实项；模型执行结束不代表金融研究充分",
                ));
            }
            if coverage_missing {
                output["gaps"].as_array_mut().unwrap().push(gap(
                    "research_coverage",
                    "incomplete",
                    "部分研究维度缺少资料，结论只适用于已核实范围",
                ));
            }
            if report["quality_review"]["time_unknown_count"]
                .as_u64()
                .unwrap_or(0)
                > 0
            {
                output["gaps"].as_array_mut().unwrap().push(gap(
                    "source_time",
                    "unknown",
                    "部分资料来源时间未核实，只能作背景，不能当作最新事实",
                ));
            }
            output["data_status"] =
                json!(if output["gaps"].as_array().is_some_and(|v| v.is_empty()) {
                    "available"
                } else {
                    "partial"
                });
            output["status"] = json!(if output["gaps"].as_array().is_some_and(|x| x.is_empty()) {
                "complete"
            } else {
                "incomplete"
            });
            output["report"] = report["report"].clone();
            output["provider_request_id"] = report["provider_request_id"].clone();
            output["usage"] = report["usage"].clone();
            output["validation"] = report["validation"].clone();
            output["input_snapshot_id"] = report["input_snapshot_id"].clone();
            output["data_receipt"] = report["data_receipt"].clone();
        }
        Err(error) => {
            if let Ok(trace) = crate::research_engine::read(state, trace_id) {
                output["research_trace_id"] = json!(trace_id);
                output["research_plan"] = trace["runbook"].clone();
                output["research_contract"] = trace["research_contract"].clone();
                output["research_state"] = trace["research_state"].clone();
                output["quality_review"] = trace["audit"].clone();
                let mut retained = output["evidence"].as_array().cloned().unwrap_or_default();
                for entry in trace["evidence"].as_array().into_iter().flatten() {
                    if !retained
                        .iter()
                        .any(|v| v["evidence_id"] == entry["evidence_id"])
                    {
                        retained.push(entry.clone());
                    }
                }
                output["evidence"] = json!(retained);
            }
            output["status"] = json!("failed");
            output["model_status"] = json!("failed");
            output["gaps"]
                .as_array_mut()
                .unwrap()
                .push(gap("model", &error.code, &error.message));
        }
    }
    stage_view(&output)
}
async fn execute(
    State(state): State<AppState>,
    Path((id, stage)): Path<(String, String)>,
    Json(input): Json<Execute>,
) -> Result<Json<Value>, AppError> {
    if input.question.chars().count() > 1000 {
        return Err(AppError::bad("question_too_long", "研究问题最多1000字"));
    }
    if !input.job_owned
        && crate::research_jobs::latest(&state, "company", &id)
            .await?
            .is_some_and(|j| !matches!(j["status"].as_str(), Some("complete" | "cancelled")))
    {
        return Err(AppError::new(
            StatusCode::CONFLICT,
            "job_active",
            "此对象有未结束的后台研究，请继续或取消原任务",
        ));
    }
    let index = STAGES
        .iter()
        .position(|(s, _)| *s == stage)
        .ok_or_else(|| AppError::bad("invalid_stage", "未知研究阶段"))?;
    let _permit = state.batch_limit.clone().try_acquire_owned().map_err(|_| {
        AppError::new(
            StatusCode::TOO_MANY_REQUESTS,
            "busy",
            "批量研究正在运行，请稍后重试",
        )
    })?;
    let mut run;
    let reused;
    {
        let _guard = state.review_lock.lock().await;
        run = read_run(&state, &id)?;
        reused = if input.reuse_data {
            retained_packet(&run.stages[index])
        } else {
            None
        };
        if run
            .stages
            .iter()
            .take(index)
            .any(|s| s["status"] == "pending" || s["status"] == "running")
        {
            return Err(AppError::new(
                StatusCode::CONFLICT,
                "stage_order",
                "请先执行前序阶段；有缺口的前序阶段允许继续",
            ));
        }
        if run.stages[index]["attempts"].as_u64().unwrap_or(0) >= 10 {
            return Err(AppError::bad(
                "attempt_limit",
                "本阶段已执行10次，请新建研究保留可追溯历史",
            ));
        }
        for (i, slot) in run.stages.iter_mut().enumerate().skip(index) {
            if slot["status"] != "pending" {
                let mut old = slot.clone();
                old.as_object_mut().unwrap().remove("history");
                let mut history = slot["history"].as_array().cloned().unwrap_or_default();
                history.push(old);
                let attempts = slot["attempts"].clone();
                *slot = empty_stage(STAGES[i].0, STAGES[i].1);
                slot["history"] = json!(history);
                slot["attempts"] = attempts;
            }
        }
        let attempt = run.stages[index]["attempts"].as_u64().unwrap_or(0) + 1;
        run.stages[index]["attempts"] = json!(attempt);
        run.stages[index]["status"] = json!("running");
        run.stages[index]["activity"] = json!("fetching");
        run.stages[index]["question"] = json!(input.question);
        run.stages[index]["updated_at"] = json!(Utc::now().to_rfc3339());
        run.updated_at = Utc::now().to_rfc3339();
        run.status = "running".into();
        save_run(&state, &run)?;
    }
    let data_reused = reused.is_some();
    let mut packet = if let Some(packet) = reused {
        packet
    } else {
        match tokio::time::timeout(
            std::time::Duration::from_secs(38),
            company_packet(&state, &run, &stage),
        )
        .await
        {
            Ok(p) => p,
            Err(_) => Packet {
                memos: vec![],
                source_notes: vec![],
                evidence: vec![],
                gaps: vec![gap(
                    "fetch",
                    "timeout",
                    "本阶段取数超时，前序资料保留，可重试",
                )],
            },
        }
    };
    let cited: BTreeSet<_> = run
        .stages
        .iter()
        .take(index)
        .flat_map(|s| s["report"]["claims"].as_array().into_iter().flatten())
        .flat_map(|c| c["evidence_ids"].as_array().into_iter().flatten())
        .filter_map(Value::as_str)
        .collect();
    for item in &mut packet.evidence {
        if item["evidence_id"]
            .as_str()
            .is_some_and(|id| cited.contains(id))
        {
            item["prior_cited"] = json!(true);
        }
    }
    run.stages[index]["data_reused"] = json!(data_reused);
    run.stages[index]["job_run_token"] = json!(input.job_token);
    // 取数完成即保存，刷新页面能看到真实阶段，并在模型失败时保留已有资料。
    run.stages[index]["evidence"] = json!(packet.evidence);
    run.stages[index]["gaps"] = json!(packet.gaps);
    run.stages[index]["source_notes"] = json!(packet.source_notes);
    run.stages[index]["activity"] = json!(if input.use_model && !packet.evidence.is_empty() {
        "analyzing"
    } else {
        "fetching"
    });
    let trace_id = uuid::Uuid::new_v4().simple().to_string();
    if input.use_model {
        run.stages[index]["research_trace_id"] = json!(trace_id);
        run.stages[index]["research_plan"] = crate::research_engine::runbook(&stage);
    }
    run.stages[index]["updated_at"] = json!(Utc::now().to_rfc3339());
    run.updated_at = Utc::now().to_rfc3339();
    {
        let _guard = state.review_lock.lock().await;
        save_run(&state, &run)?;
    }
    let result = finish(
        &state,
        &stage,
        &input.question,
        input.use_model,
        packet,
        &run.symbol,
        &run.name,
        &trace_id,
        input.job_token.as_deref(),
    )
    .await;
    for (key, value) in result.as_object().unwrap() {
        run.stages[index][key] = value.clone();
    }
    run.updated_at = Utc::now().to_rfc3339();
    run.status = run_status(&run);
    {
        let _guard = state.review_lock.lock().await;
        save_run(&state, &run)?;
    }
    Ok(Json(run_view(&run)))
}
const INDUSTRY_PUBLIC_FIELDS: &[&str] = &[
    "indexcode",
    "indexname",
    "tradingday",
    "closeprice",
    "changepct",
    "turnovervalue",
    "closeprice_unit",
    "turnovervalue_unit",
    "conceptobject",
    "conceptname",
    "industryname",
    "enddate",
    "totalmv",
    "totalmv_unit",
    "pettm",
    "pblf",
    "indexnc",
    "dividendratio",
    "mainnetvalue",
    "netbuyvalue",
    "netbuyvaluefiveday",
    "netbuyvaluetenday",
    "unit",
    "reportID",
    "title",
    "summary",
    "orgName",
    "publishDate",
    "sourceAddress",
    "themechainname",
    "nodename",
    "stockcode",
    "stockname",
    "correlationstrength",
    "correlationreason",
    "theme_name",
    "name",
    "node_code",
    "stage",
    "description",
];

fn industry_packet(raw: &Value, stage: &str) -> Packet {
    let mut p = Packet::default();
    let meta = json!({"generated_at":Utc::now().to_rfc3339(),"request_id":raw["request_id"]});
    // 行业链框架与事实分开标记，禁止整包序列化潜在私有扩展字段。
    let definition = select(raw, &["id", "name", "description", "thesis", "as_of"]);
    if definition.as_object().is_some_and(|v| !v.is_empty()) {
        p.evidence.push(evidence(
            "industry_definition",
            definition,
            &meta,
            Value::Null,
            "project_research_framework",
        ));
    }
    let news = raw["news"]["items"]
        .as_array()
        .or_else(|| raw["news"].as_array());
    for item in news.into_iter().flatten().take(12) {
        let data = select(
            item,
            &[
                "id",
                "title",
                "summary",
                "source",
                "source_name",
                "url",
                "published_at",
                "event_time",
                "source_url",
                "source_operation",
                "ingested_at",
                "publisher",
                "published_date",
                "time_precision",
            ],
        );
        if data.get("title").is_some() {
            p.evidence.push(evidence(
                "industry_news",
                data,
                &json!({"request_id":item["provider_request_id"],"generated_at":item["ingested_at"]}),
                item["published_at"].clone(),
                if item["source"]=="sparkdata" {"online_sparkdata_news_lead"} else {"public_rss_excerpt_lead"},
            ));
        }
    }
    let rows = raw["constituents"]["items"]
        .as_array()
        .or_else(|| raw["constituents"].as_array());
    for row in rows.into_iter().flatten().take(12) {
        let data = select(
            row,
            &[
                "symbol",
                "name",
                "role",
                "source",
                "as_of",
                "price",
                "change_percent",
                "last_price",
                "event_time",
                "status",
                "reason",
            ],
        );
        if !data.as_object().unwrap().is_empty() {
            p.evidence.push(evidence(
                "industry_constituents",
                data,
                &row["meta"],
                row["event_time"].clone(),
                "online_sparkdata",
            ));
        }
    }
    if stage == "chain" && raw["research_sources"].is_null() {
        for row in raw["chain"].as_array().into_iter().flatten().take(10) {
            let data = select(row, &["name", "label", "stage", "description", "role"]);
            if !data.as_object().unwrap().is_empty() {
                p.evidence.push(evidence(
                    "industry_chain_framework",
                    data,
                    &meta,
                    Value::Null,
                    "project_research_framework",
                ));
            }
        }
    }
    for note in raw["source_notes"]
        .as_array()
        .into_iter()
        .flatten()
        .chain(raw["warnings"].as_array().into_iter().flatten())
    {
        if let Some(message) = note.as_str() {
            p.source_notes
                .push(gap("industry_source", "source_scope", message));
        }
    }
    p.gaps.extend(
        raw["data_gaps"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|g| select(g, &["operation", "reason_code", "message"])),
    );
    let allowed: &[&str] = match stage {
        "overview" => &[
            "ConceptDailyIndexQuote",
            "ConceptValuation",
            "ResearchReport",
        ],
        "chain" => &["ThemeChainList", "ThemeChainRelaAStock", "ResearchReport"],
        "drivers" => &[
            "ConceptCapitalFlow",
            "ConceptDailyIndexQuote",
            "ResearchReport",
        ],
        "risks" => &["ConceptValuation", "ConceptCapitalFlow", "ResearchReport"],
        _ => &[
            "ConceptDailyIndexQuote",
            "ConceptValuation",
            "ConceptCapitalFlow",
            "ThemeChainList",
            "ThemeChainRelaAStock",
            "ResearchReport",
        ],
    };
    for source in raw["research_sources"].as_array().into_iter().flatten() {
        let op = source["operation"].as_str().unwrap_or("");
        if !allowed.contains(&op) {
            continue;
        }
        if source["status"] == "unavailable" {
            p.gaps.push(gap(
                op,
                source["code"].as_str().unwrap_or("source_unavailable"),
                source["message"].as_str().unwrap_or("行业来源未取得"),
            ));
            continue;
        }
        if source["status"] == "empty" {
            p.source_notes.push(gap(
                op,
                "no_recent_rows",
                "该来源在当前主题和时间窗口没有返回记录，不填零也不虚构内容",
            ));
        }
        for row in source["rows"].as_array().into_iter().flatten().take(12) {
            let data = select(row, INDUSTRY_PUBLIC_FIELDS);
            if data.as_object().is_none_or(|r| r.is_empty()) {
                continue;
            }
            let as_of = ["tradingday", "enddate", "publishDate"]
                .iter()
                .find_map(|field| row[*field].as_str())
                .map(|s| json!(s))
                .unwrap_or(Value::Null);
            p.evidence.push(evidence(
                op,
                data,
                &source["meta"],
                as_of,
                "online_sparkdata",
            ));
        }
        if let Some(message) = source["scope_note"].as_str() {
            p.source_notes.push(gap(op, "source_scope", message));
        }
    }
    p.source_notes.push(gap("industry_research","source_scope","概念成员、数据源产业链、研报观点和新闻分别保留口径说明；不能将相关性直接当作已核实的订单与盈利传导"));
    p
}
async fn industry_reports(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    if id.len() > 50
        || !id
            .bytes()
            .all(|c| c.is_ascii_alphanumeric() || c == b'-' || c == b'_')
    {
        return Err(AppError::bad("invalid_industry", "行业ID无效"));
    }
    let _guard = state.review_lock.lock().await;
    let mut rows = files(&state, "industry-reports", Some(&id))?;
    if state.batch_limit.available_permits() > 0 {
        for row in &mut rows {
            if row["status"] == "running" {
                row["status"] = json!("failed");
                row["activity"] = json!("finished");
                row["model_status"] = json!("interrupted");
                row["updated_at"] = json!(Utc::now().to_rfc3339());
                let mut gaps = row["gaps"].as_array().cloned().unwrap_or_default();
                gaps.push(gap(
                    "execution",
                    "interrupted",
                    "上次研究中断，资料已保留，可以重试",
                ));
                row["gaps"] = json!(gaps);
                if let Some(rid) = row["id"].as_str().filter(|s| storage::valid_id(s)) {
                    storage::write_json(
                        &state
                            .config
                            .data_dir
                            .join("industry-reports")
                            .join(format!("{rid}.json")),
                        row,
                    )?;
                }
            }
        }
    }
    let stages = industry_stage_views(&rows);
    let mut progress = progress(&stages);
    let latest_result = stages
        .iter()
        .rev()
        .find(|s| s["report_markdown"].is_string())
        .cloned();
    progress["stages"] = json!(stages);
    let heads: BTreeSet<_> = industry_heads(&rows)
        .iter()
        .filter_map(|r| r["id"].as_str())
        .map(str::to_owned)
        .collect();
    let mut remaining = 100usize.saturating_sub(heads.len());
    // 列表上限只影响旧版本，始终为每个阶段保留最新产物的位置。
    let items: Vec<_> = rows
        .into_iter()
        .filter(|r| {
            if r["id"].as_str().is_some_and(|id| heads.contains(id)) {
                true
            } else if remaining > 0 {
                remaining -= 1;
                true
            } else {
                false
            }
        })
        .map(|r| stage_view(&r))
        .collect();
    let job = crate::research_jobs::latest(&state, "industry", &id).await?;
    Ok(Json(
        json!({"items":items,"stages":catalog(INDUSTRY_STAGES),"progress":progress,"job":job,"latest_result":latest_result}),
    ))
}
async fn industry_research(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Json(input): Json<IndustryExecute>,
) -> Result<Json<Value>, AppError> {
    let (_, label) = INDUSTRY_STAGES
        .iter()
        .find(|(s, _)| *s == input.stage)
        .ok_or_else(|| AppError::bad("invalid_stage", "行业研究阶段无效"))?;
    if input.question.chars().count() > 1000 {
        return Err(AppError::bad("question_too_long", "研究问题最多1000字"));
    }
    if !hub::industry_definitions()["items"]
        .as_array()
        .is_some_and(|items| items.iter().any(|r| r["id"] == id))
    {
        return Err(AppError::bad("industry_unknown", "行业主题不存在"));
    }
    if !input.job_owned
        && crate::research_jobs::latest(&state, "industry", &id)
            .await?
            .is_some_and(|j| !matches!(j["status"].as_str(), Some("complete" | "cancelled")))
    {
        return Err(AppError::new(
            StatusCode::CONFLICT,
            "job_active",
            "此对象有未结束的后台研究，请继续或取消原任务",
        ));
    }
    let _permit = state.batch_limit.clone().try_acquire_owned().map_err(|_| {
        AppError::new(
            StatusCode::TOO_MANY_REQUESTS,
            "busy",
            "批量研究正在运行，请稍后重试",
        )
    })?;
    let reused = if let Some(record_id) = &input.reuse_record {
        if !storage::valid_id(record_id) {
            return Err(AppError::bad("invalid_record", "资料记录无效"));
        }
        let row = storage::read_json(
            &state
                .config
                .data_dir
                .join("industry-reports")
                .join(format!("{record_id}.json")),
        )?;
        if row["industry_id"] != id || row["stage"] != input.stage {
            return Err(AppError::bad("record_mismatch", "资料记录不属于此研究步骤"));
        }
        retained_packet(&row)
    } else {
        None
    };
    let data_reused = reused.is_some();
    let rid = uuid::Uuid::new_v4().simple().to_string();
    let dir = ensure_dir(&state, "industry-reports")?;
    let path = dir.join(format!("{rid}.json"));
    let started_at = Utc::now().to_rfc3339();
    let mut running = empty_stage(&input.stage, label);
    running["id"] = json!(rid);
    running["industry_id"] = json!(id);
    running["stage"] = json!(input.stage);
    running["status"] = json!("running");
    running["activity"] = json!("fetching");
    running["question"] = json!(input.question);
    running["created_at"] = json!(started_at);
    running["job_run_token"] = json!(input.job_token);
    running["updated_at"] = json!(started_at);
    storage::write_json(&path, &running)?;
    let mut packet = if let Some(packet) = reused {
        packet
    } else {
        let raw_result = tokio::time::timeout(
            std::time::Duration::from_secs(38),
            hub::industry_packet(&state, &id),
        )
        .await
        .map_err(|_| AppError::unavailable("industry_timeout", "行业公开资料超时，请重试"))
        .and_then(|r| r);
        let raw = match raw_result {
            Ok(raw) => raw,
            Err(error) => {
                running["status"] = json!("failed");
                running["activity"] = json!("finished");
                running["data_status"] = json!("missing");
                running["gaps"] = json!([gap("industry_source", &error.code, &error.message)]);
                running["updated_at"] = json!(Utc::now().to_rfc3339());
                storage::write_json(&path, &running)?;
                return Ok(Json(stage_view(&running)));
            }
        };
        let mut packet = industry_packet(&raw, &input.stage);
        let records = files(&state, "industry-reports", Some(&id))?;
        let prior = industry_stage_views(&records);
        let stage_index = INDUSTRY_STAGES
            .iter()
            .position(|(s, _)| *s == input.stage)
            .unwrap();
        for (previous_id, _) in INDUSTRY_STAGES.iter().take(stage_index) {
            if let Some(previous) = prior
                .iter()
                .find(|r| r["id"] == *previous_id && r["status"] != "pending")
            {
                packet.evidence.extend(
                    previous["evidence"]
                        .as_array()
                        .into_iter()
                        .flatten()
                        .cloned(),
                );
                packet
                    .gaps
                    .extend(previous["gaps"].as_array().into_iter().flatten().cloned());
                packet.source_notes.extend(
                    previous["source_notes"]
                        .as_array()
                        .into_iter()
                        .flatten()
                        .cloned(),
                );
                if let Some(memo) = stage_memo(previous) {
                    packet.memos.push(memo);
                }
                if previous["status"] != "complete" {
                    packet.gaps.push(gap(
                        previous_id,
                        "predecessor_incomplete",
                        "行业前序阶段不完整，本阶段保留其来源和缺口",
                    ));
                }
            } else {
                packet.gaps.push(gap(
                    previous_id,
                    "previous_stage_missing",
                    "此行业尚未完成前序研究，当前内容不能当作完整研究流程",
                ));
            }
        }
        let mut seen = BTreeSet::new();
        packet
            .evidence
            .retain(|e| seen.insert(e["evidence_id"].as_str().unwrap_or("").to_owned()));
        packet
    };
    for rows in [&mut packet.gaps, &mut packet.source_notes] {
        let mut seen = BTreeSet::new();
        rows.retain(|row| seen.insert(row.to_string()));
    }
    running["data_reused"] = json!(data_reused);
    running["evidence"] = json!(packet.evidence);
    running["gaps"] = json!(packet.gaps);
    running["source_notes"] = json!(packet.source_notes);
    running["activity"] = json!(if input.use_model && !packet.evidence.is_empty() {
        "analyzing"
    } else {
        "fetching"
    });
    let trace_id = uuid::Uuid::new_v4().simple().to_string();
    if input.use_model {
        running["research_trace_id"] = json!(trace_id);
        running["research_plan"] = crate::research_engine::runbook(&input.stage);
    }
    running["updated_at"] = json!(Utc::now().to_rfc3339());
    storage::write_json(&path, &running)?;
    let mut result = finish(
        &state,
        &input.stage,
        &input.question,
        input.use_model,
        packet,
        &id,
        &job_target(&state, "industry", &id)?,
        &trace_id,
        input.job_token.as_deref(),
    )
    .await;
    result["data_reused"] = json!(data_reused);
    result["job_run_token"] = json!(input.job_token);
    result["id"] = json!(rid);
    result["industry_id"] = json!(id);
    result["stage"] = json!(input.stage);
    result["label"] = json!(label);
    result["created_at"] = json!(started_at);
    storage::write_json(&path, &result)?;
    Ok(Json(stage_view(&result)))
}
async fn research_trace(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    crate::research_engine::read(&state, &id).map(Json)
}
pub(crate) fn routes() -> Router<crate::server::ServerState> {
    Router::new()
        .route("/api/v1/research-traces/{id}", get(research_trace))
        .route("/api/v1/workflows", get(list).post(create))
        .route("/api/v1/workflows/{id}", get(get_run))
        .route("/api/v1/workflows/{id}/stages/{stage}", post(execute))
        .route("/api/v1/industries/{id}/reports", get(industry_reports))
        .route("/api/v1/industries/{id}/research", post(industry_research))
}

pub fn industry_evidence(raw: &Value, stage: &str) -> Value {
    let packet = industry_packet(raw, stage);
    json!({"evidence":packet.evidence,"gaps":packet.gaps,"source_notes":packet.source_notes})
}

pub(crate) async fn agent_create(
    state: &AppState,
    id: &str,
    symbol: &str,
    name: &str,
) -> Result<Value, AppError> {
    create(
        State(state.clone()),
        Json(Create {
            id: id.into(),
            symbol: symbol.into(),
            name: name.into(),
        }),
    )
    .await
    .map(|Json(v)| v)
}

pub(crate) fn agent_report(state: &AppState, id: &str) -> Result<Value, AppError> {
    let run = read_run(state, id)?;
    Ok(
        json!({"id":run.id,"symbol":run.symbol,"name":run.name,"status":run.status,"stages":run.stages.iter().map(|s|json!({"stage":s["stage"],"status":s["status"],"report_markdown":s["report_markdown"],"gaps":s["gaps"]})).collect::<Vec<_>>()}),
    )
}
