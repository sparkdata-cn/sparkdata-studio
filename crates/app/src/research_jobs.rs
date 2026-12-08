use crate::{
    data_store::{self, decode},
    error::AppError,
    server::{AppState, ServerState},
    storage, workflows,
};
use axum::{
    Json, Router,
    extract::{Path, Query, State},
    http::StatusCode,
    routing::get,
};
use chrono::Utc;
use fs2::FileExt;
use rusqlite::{OptionalExtension, params};
use serde::Deserialize;
use serde_json::{Value, json};
use std::fs;

pub(crate) fn active(v: &Value) -> bool {
    matches!(v["status"].as_str(), Some("queued" | "running" | "pausing"))
}
pub(crate) fn signature(state: &AppState) -> String {
    let c = &state.config;
    data_store::hash(
        json!([
            crate::data_gateway::scope(c),
            c.provider_label(),
            c.model_label(),
            c.model_base,
            data_store::hash(c.model_key.as_deref().unwrap_or("").as_bytes())
        ])
        .to_string()
        .as_bytes(),
    )
}
fn decode_job(body: &str) -> Result<Value, AppError> {
    let job = decode(body)?;
    let stages = job["stages"].as_array().ok_or_else(data_store::failure)?;
    let catalog = match job["kind"].as_str() {
        Some("screening") => crate::screening_research::STAGES,
        Some("company") => workflows::STAGES,
        Some("industry") => workflows::INDUSTRY_STAGES,
        Some("review") => crate::review_studio::STAGES,
        _ => return Err(data_store::failure()),
    };
    let indices: Vec<usize> = stages
        .iter()
        .filter_map(|s| catalog.iter().position(|(id, _)| s == id))
        .collect();
    if !job.is_object()
        || !job["id"].as_str().is_some_and(storage::valid_id)
        || stages.is_empty()
        || indices.len() != stages.len()
        || indices.windows(2).any(|w| w[0] >= w[1])
        || job["cursor"]
            .as_u64()
            .is_none_or(|n| n > stages.len() as u64)
        || !job["question"].is_string()
        || !matches!(
            job["status"].as_str(),
            Some(
                "queued"
                    | "running"
                    | "pausing"
                    | "paused"
                    | "interrupted"
                    | "failed"
                    | "complete"
                    | "cancelled"
            )
        )
    {
        return Err(data_store::failure());
    }
    Ok(job)
}

fn read(db: &rusqlite::Connection, id: &str) -> Result<Value, AppError> {
    let s: Option<String> = db
        .query_row("SELECT body FROM jobs WHERE id=?1", [id], |r| r.get(0))
        .optional()
        .map_err(|_| data_store::failure())?;
    decode_job(
        &s.ok_or_else(|| AppError::new(StatusCode::NOT_FOUND, "job_missing", "没有找到研究任务"))?,
    )
}
fn save(db: &rusqlite::Connection, job: &mut Value) -> Result<(), AppError> {
    job["updated_at"] = json!(Utc::now().to_rfc3339());
    db.execute("INSERT INTO jobs(id,kind,target,status,body,created,updated) VALUES(?1,?2,?3,?4,?5,?6,?7) ON CONFLICT(id) DO UPDATE SET status=excluded.status,body=excluded.body,updated=excluded.updated",params![job["id"].as_str(),job["kind"].as_str(),job["target"].as_str(),job["status"].as_str(),job.to_string(),job["created_at"].as_str(),job["updated_at"].as_str()]).map_err(|_|AppError::new(StatusCode::CONFLICT,"job_conflict","该对象已有活动研究，请先处理已有任务"))?;
    Ok(())
}
fn view(mut job: Value) -> Value {
    let stages = if job["kind"] == "screening" {
        crate::screening_research::STAGES
    } else if job["kind"] == "review" {
        crate::review_studio::STAGES
    } else if job["kind"] == "company" {
        workflows::STAGES
    } else {
        workflows::INDUSTRY_STAGES
    };
    job["plan_label"] = json!(if job["stages"].as_array().is_some_and(|a| a.len() == 1) {
        stages
            .iter()
            .find(|(id, _)| job["stages"][0] == *id)
            .map(|(_, name)| format!("{name} · 单步研究"))
            .unwrap_or_else(|| "研究任务".into())
    } else {
        format!(
            "{} · 全部{}步",
            if job["kind"] == "screening" {
                "选股研究"
            } else if job["kind"] == "review" {
                "复盘"
            } else if job["kind"] == "company" {
                "公司研究"
            } else {
                "行业研究"
            },
            stages.len()
        )
    });

    job.as_object_mut().map(|v| v.remove("config_signature"));
    job
}
pub async fn latest(state: &AppState, kind: &str, target: &str) -> Result<Option<Value>, AppError> {
    let (kind, target) = (kind.to_owned(), target.to_owned());
    state.config.data_runtime.store.run(move|db|{let value:Option<String>=db.query_row("SELECT body FROM jobs WHERE kind=?1 AND target=?2 ORDER BY created DESC LIMIT 1",params![kind,target],|r|r.get(0)).optional().map_err(|_|data_store::failure())?;value.map(|s|decode_job(&s).map(view)).transpose()}).await
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Start {
    id: String,
    kind: String,
    target: String,
    #[serde(default)]
    question: String,
    #[serde(default = "enabled")]
    use_model: bool,
    #[serde(default)]
    refresh_data: bool,
    #[serde(default)]
    stage: Option<String>,
}
pub(crate) async fn enqueue_review(state: &AppState, target: &str) -> Result<Value, AppError> {
    enqueue(state, "review", target, "", true).await
}
pub(crate) async fn enqueue(
    state: &AppState,
    kind: &str,
    target: &str,
    question: &str,
    use_model: bool,
) -> Result<Value, AppError> {
    let id = data_store::hash(format!("{kind}-job:{target}").as_bytes())[..32].to_owned();
    let (_, Json(job)) = submit(
        State(state.clone()),
        Json(Start {
            id,
            kind: kind.into(),
            target: target.into(),
            question: question.into(),
            use_model,
            refresh_data: false,
            stage: None,
        }),
    )
    .await?;
    Ok(job)
}

fn enabled() -> bool {
    true
}
async fn submit(
    State(state): State<AppState>,
    Json(input): Json<Start>,
) -> Result<(StatusCode, Json<Value>), AppError> {
    if !storage::valid_id(&input.id) || input.question.chars().count() > 1000 {
        return Err(AppError::bad("invalid_job", "任务编号或问题无效"));
    }
    let name = workflows::job_target(&state, &input.kind, &input.target)?;
    let catalog = if input.kind == "screening" {
        crate::screening_research::STAGES
    } else if input.kind == "review" {
        crate::review_studio::STAGES
    } else if input.kind == "company" {
        workflows::STAGES
    } else {
        workflows::INDUSTRY_STAGES
    };
    if input
        .stage
        .as_ref()
        .is_some_and(|s| !catalog.iter().any(|(id, _)| *id == s))
    {
        return Err(AppError::bad("invalid_stage", "研究步骤无效"));
    }
    let stages: Vec<_> = catalog
        .iter()
        .filter(|(id, _)| input.stage.as_ref().is_none_or(|s| s == id))
        .map(|(id, _)| *id)
        .collect();
    let now = Utc::now().to_rfc3339();
    let sig = signature(&state);
    let mut job = json!({"id":input.id,"kind":input.kind,"target":input.target,"name":name,"question":input.question,"use_model":input.use_model,"refresh_data":input.refresh_data,"stages":stages,"cursor":0,"completed":[],"records":{},"status":"queued","current_stage":null,"error":null,"created_at":now,"updated_at":now,"config_signature":sig,"run_token":uuid::Uuid::new_v4().simple().to_string(),"refresh_after":if input.refresh_data{Utc::now().timestamp_millis()}else{0}});
    let result=state.config.data_runtime.store.run(move|db|{
        let tx=db.transaction().map_err(|_|data_store::failure())?;
        let existing:Option<String>=tx.query_row("SELECT body FROM jobs WHERE id=?1 OR (kind=?2 AND target=?3 AND status IN ('queued','running','pausing','paused','interrupted','failed')) ORDER BY CASE WHEN id=?1 THEN 0 ELSE 1 END LIMIT 1",params![input.id,input.kind,input.target],|r|r.get(0)).optional().map_err(|_|data_store::failure())?;
        if let Some(s)=existing{let old=decode_job(&s)?;for field in ["kind","target","question","use_model","refresh_data","stages"]{if old[field]!=job[field]{return Err(AppError::new(StatusCode::CONFLICT,"job_conflict","此对象已有未完成研究，请先继续或取消原任务"));}}return Ok(view(old));}
        let pending:i64=tx.query_row("SELECT count(*) FROM jobs WHERE status IN ('queued','running','pausing')",[],|r|r.get(0)).map_err(|_|data_store::failure())?;
        if pending>=32{return Err(AppError::new(StatusCode::TOO_MANY_REQUESTS,"queue_full","等待中的研究较多，请稍后再提交"));}
        save(&tx,&mut job)?;tx.commit().map_err(|_|data_store::failure())?;Ok(view(job))
    }).await?;
    Ok((StatusCode::ACCEPTED, Json(result)))
}
#[derive(Deserialize, Default)]
struct Filter {
    kind: Option<String>,
    target: Option<String>,
}
async fn list(
    State(state): State<AppState>,
    Query(q): Query<Filter>,
) -> Result<Json<Value>, AppError> {
    state.config.data_runtime.store.run(move|db|{let mut statement=db.prepare("SELECT body FROM jobs WHERE kind IN ('screening','company','industry','review') AND (?1 IS NULL OR kind=?1) AND (?2 IS NULL OR target=?2) ORDER BY created DESC LIMIT 100").map_err(|_|data_store::failure())?;let values=statement.query_map(params![q.kind,q.target],|r|r.get::<_,String>(0)).map_err(|_|data_store::failure())?.collect::<Result<Vec<_>,_>>().map_err(|_|data_store::failure())?;let items=values.into_iter().map(|s|decode_job(&s).map(view)).collect::<Result<Vec<_>,_>>()?;Ok(Json(json!({"items":items}))) }).await
}
async fn get_job(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    state
        .config
        .data_runtime
        .store
        .run(move |db| read(db, &id).map(view).map(Json))
        .await
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Action {
    action: String,
    expected_stage: Option<String>,
}
async fn action(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Json(body): Json<Action>,
) -> Result<Json<Value>, AppError> {
    let sig = signature(&state);
    state
        .config
        .data_runtime
        .store
        .run(move |db| {
            let tx = db.transaction().map_err(|_| data_store::failure())?;
            let mut job = read(&tx, &id)?;
            if let Some(expected) = &body.expected_stage {
                let cursor = job["cursor"].as_u64().unwrap_or(u64::MAX) as usize;
                if !matches!(body.action.as_str(), "resume" | "retry_data")
                    || job["stages"]
                        .as_array()
                        .and_then(|s| s.get(cursor))
                        .and_then(Value::as_str)
                        != Some(expected.as_str())
                {
                    return Err(AppError::new(
                        StatusCode::CONFLICT,
                        "job_stage_changed",
                        "这一步已经处理或研究进度已变化，请刷新后查看当前步骤",
                    ));
                }
            }
            match body.action.as_str() {
                "pause" => {
                    if job["status"] == "queued" {
                        job["status"] = json!("paused");
                    } else if job["status"] == "running" {
                        job["status"] = json!("pausing");
                    }
                }
                "cancel" => {
                    job["status"] = json!(if active(&job) && job["status"] != "queued" {
                        "pausing"
                    } else {
                        "cancelled"
                    });
                    job["cancel_requested"] = json!(true);
                }
                "refresh" => {
                    if active(&job) {
                        return Err(AppError::bad("job_active", "请先暂停当前研究"));
                    }
                    job["status"] = json!("queued");
                    job["cursor"] = json!(0);
                    job["completed"] = json!([]);
                    job["partial_stages"] = json!([]);
                    job["records"] = json!({});
                    job["refresh_data"] = json!(true);
                    job["run_token"] = json!(uuid::Uuid::new_v4().simple().to_string());
                    job["refresh_after"] = json!(Utc::now().timestamp_millis());
                    job["config_signature"] = json!(sig);
                    job["error"] = Value::Null;
                    job["cancel_requested"] = json!(false);
                }
                "resume" | "retry_data" => {
                    if matches!(
                        job["status"].as_str(),
                        Some("paused" | "interrupted" | "failed")
                    ) {
                        job["status"] = json!("queued");
                        job["error"] = Value::Null;
                        job["config_signature"] = json!(sig);
                        job["retry_fetch"] = json!(body.action == "retry_data");
                    }
                }
                _ => return Err(AppError::bad("invalid_action", "请选择暂停、继续或取消")),
            }
            save(&tx, &mut job)?;
            tx.commit().map_err(|_| data_store::failure())?;
            Ok(Json(view(job)))
        })
        .await
}

pub async fn start(state: AppState) -> Result<fs::File, String> {
    let path = state.config.data_dir.join("research-worker.lock");
    if fs::symlink_metadata(&path).is_ok_and(|m| !m.is_file()) {
        return Err("worker lock must be a regular file".into());
    }
    let mut options = fs::OpenOptions::new();
    options.create(true).read(true).write(true).truncate(false);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let lock = options
        .open(path)
        .map_err(|_| "cannot open research worker lock")?;
    lock.try_lock_exclusive()
        .map_err(|_| "this data directory already has a running service")?;
    state.config.data_runtime.store.run(|db|{
        let values={let mut s=db.prepare("SELECT body FROM jobs WHERE kind IN ('screening','company','industry','review') AND status IN ('running','pausing')").map_err(|_|data_store::failure())?;s.query_map([],|r|r.get::<_,String>(0)).map_err(|_|data_store::failure())?.collect::<Result<Vec<_>,_>>().map_err(|_|data_store::failure())?};
        for s in values{let mut job=decode_job(&s)?;job["status"]=json!("interrupted");job["error"]=json!({"code":"service_interrupted","message":"服务重启中断了上一步，请核对后继续；未自动重复调用"});save(db,&mut job)?;}Ok(())
    }).await.map_err(|e|e.message)?;
    tokio::spawn(async move {
        loop {
            let current = state.current();
            let claim = current
                .config
                .data_runtime
                .store
                .run(|db| {
                    let tx = db.transaction().map_err(|_| data_store::failure())?;
                    let raw: Option<String> = tx
                        .query_row(
                            "SELECT body FROM jobs WHERE kind IN ('screening','company','industry','review') AND status='queued' ORDER BY created LIMIT 1",
                            [],
                            |r| r.get(0),
                        )
                        .optional()
                        .map_err(|_| data_store::failure())?;
                    let Some(raw) = raw else { return Ok(None) };
                    let mut job = decode_job(&raw)?;
                    if !job["run_token"].is_string() {
                        job["run_token"] = json!(uuid::Uuid::new_v4().simple().to_string());
                    }
                    job["status"] = json!("running");
                    save(&tx, &mut job)?;
                    tx.commit().map_err(|_| data_store::failure())?;
                    Ok(Some(job))
                })
                .await;
            match claim {
                Ok(Some(job)) => {
                    if let Err(error) = run(&current, job.clone()).await {
                        let id = job["id"].as_str().unwrap_or("").to_owned();
                        let _ = current
                            .config
                            .data_runtime
                            .store
                            .run(move |db| {
                                let mut job = read(db, &id)?;
                                job["status"] = json!(if job["cancel_requested"] == true {
                                    "cancelled"
                                } else {
                                    "failed"
                                });
                                job["error"] = json!({"code":error.code,"message":error.message,"phase":if job["kind"]=="review"&&job["current_stage"]=="facts"{"data"}else{"model"}});
                                save(db, &mut job)
                            })
                            .await;
                    }
                }
                _ => tokio::time::sleep(std::time::Duration::from_millis(200)).await,
            }
        }
    });
    Ok(lock)
}
async fn run(original: &AppState, mut job: Value) -> Result<(), AppError> {
    let mut owned = original.clone();
    if job["refresh_data"] == true {
        let mut config = (*owned.config).clone();
        config.refresh_after = job["refresh_after"].as_i64().unwrap_or(0);
        owned.config = std::sync::Arc::new(config);
        owned.clear_local_caches();
    }
    if job["retry_fetch"] == true {
        owned.clear_local_caches();
    }
    let state = &owned;
    let id = job["id"]
        .as_str()
        .ok_or_else(data_store::failure)?
        .to_owned();
    if job["config_signature"] != signature(state) {
        return Err(AppError::bad(
            "job_config_changed",
            "连接配置已改变，请确认后继续研究",
        ));
    }
    let kind = job["kind"]
        .as_str()
        .ok_or_else(data_store::failure)?
        .to_owned();
    let target = job["target"]
        .as_str()
        .ok_or_else(data_store::failure)?
        .to_owned();
    let stages: Vec<String> =
        serde_json::from_value(job["stages"].clone()).map_err(|_| data_store::failure())?;
    for (index, stage) in stages
        .iter()
        .enumerate()
        .skip(job["cursor"].as_u64().unwrap_or(0) as usize)
    {
        let current_id = id.clone();
        let current_stage = stage.clone();
        job = state
            .config
            .data_runtime
            .store
            .run(move |db| {
                let mut current = read(db, &current_id)?;
                if current["status"] == "pausing" {
                    current["status"] = json!(if current["cancel_requested"] == true {
                        "cancelled"
                    } else {
                        "paused"
                    });
                } else {
                    current["current_stage"] = json!(current_stage);
                }
                save(db, &mut current)?;
                Ok(current)
            })
            .await?;
        if !active(&job) {
            return Ok(());
        }
        let existing = workflows::job_existing(state, &kind, &target, stage)?;
        let skip = existing.as_ref().is_some_and(|v| {
            v["model_status"] == "completed"
                && v["report_markdown"].is_string()
                && ((kind == "company" && job["refresh_data"] != true)
                    || (job["run_token"].is_string() && v["job_run_token"] == job["run_token"]))
        });
        let reuse = job["refresh_data"] != true && job["retry_fetch"] != true;
        let reuse_record = if reuse {
            job["records"][stage]
                .as_str()
                .map(str::to_owned)
                .or_else(|| {
                    existing
                        .as_ref()
                        .filter(|r| r["created_at"].as_str() >= job["created_at"].as_str())
                        .and_then(|r| r["id"].as_str())
                        .filter(|id| storage::valid_id(id))
                        .map(str::to_owned)
                })
        } else {
            None
        };
        let result = if skip {
            Ok(existing.clone().unwrap())
        } else {
            workflows::job_step(
                state.clone(),
                &kind,
                &target,
                stage,
                job["question"].as_str().unwrap_or(""),
                job["use_model"] == true,
                reuse_record,
                reuse,
                job["run_token"].as_str().unwrap_or(""),
            )
            .await
        };
        let result = match result {
            Ok(result) => result,
            Err(e) => return Err(e),
        };
        let analyzed = if job["use_model"] == true
            && !(kind == "review" && stage == "facts")
            && !(kind == "screening" && result["model_status"] == "not_required")
        {
            result["model_status"] == "completed" && result["report_markdown"].is_string()
        } else {
            result["status"] != "failed"
                && result["evidence"].as_array().is_some_and(|v| !v.is_empty())
        };
        let id_copy = id.clone();
        let stage = stage.clone();
        state.config.data_runtime.store.run(move|db|{
            let mut job=read(db,&id_copy)?;
            if let Some(record)=result["id"].as_str().filter(|id|storage::valid_id(id)){job["records"][&stage]=json!(record);}
            let mut partial=job["partial_stages"].as_array().cloned().unwrap_or_default();partial.retain(|v|v!=&stage);if result["status"]=="incomplete"{partial.push(json!(stage));}job["partial_stages"]=json!(partial);
            if analyzed{job["cursor"]=json!(index+1);job["retry_fetch"]=json!(false);job["completed"].as_array_mut().ok_or_else(data_store::failure)?.push(json!(stage));}
            else{job["status"]=json!(if job["cancel_requested"]==true {"cancelled"}else if job["status"]=="pausing"{"paused"}else{"failed"});job["error"]=json!({"code":result["model_status"],"phase":if result["data_status"]=="missing"{"data"}else{"model"},"message":"这一步尚未完成，已取得的资料保留。可继续分析或重新取资料。"});}
            save(db,&mut job)
        }).await?;
        if !analyzed {
            return Ok(());
        }
    }
    state.invalidate_shared_caches();
    state
        .config
        .data_runtime
        .store
        .run(move |db| {
            let mut job = read(db, &id)?;
            job["status"] = json!(if job["cancel_requested"] == true {
                "cancelled"
            } else {
                "complete"
            });
            job["current_stage"] = Value::Null;
            save(db, &mut job)
        })
        .await
}
pub fn routes() -> Router<ServerState> {
    Router::new()
        .route("/api/v1/research-jobs", get(list).post(submit))
        .route("/api/v1/research-jobs/{id}", get(get_job).post(action))
}
