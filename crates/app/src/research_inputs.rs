use crate::{
    config::{self, Config},
    error::AppError,
    server::{AppState, ServerState},
    storage,
};
use axum::{
    Json, Router,
    extract::{Path, State},
    routing::get,
};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::{fs, io::Write, path::Path as FsPath};

const MAX_INPUT_BYTES: usize = 512 * 1024;
fn digest(value: &Value) -> String {
    format!(
        "{:x}",
        Sha256::digest(serde_json::to_vec(value).expect("JSON value serialization"))
    )
}
fn valid_id(id: &str) -> bool {
    id.len() == 64
        && id
            .bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
}
fn corrupt() -> AppError {
    AppError::unavailable(
        "research_input_corrupt",
        "研究输入校验失败，请保留原文件并检查备份",
    )
}

pub fn receipt(id: &str, input: &Value) -> Value {
    let context = &input["context"];
    let evidence = context["evidence"].as_array().cloned().unwrap_or_default();
    let sources:Vec<_>=evidence.iter().map(|row| json!({"evidence_id":row["evidence_id"],"source":row["source"],"operation":row["operation"],"request_id":row["request_id"],"event_time":row["event_time"],"as_of":row["as_of"],"collected_at":row["collected_at"],"ingested_at":row["ingested_at"],"available_at":row["available_at"]})).collect();
    json!({"schema_version":1,"input_snapshot_id":id,"input_integrity":"sha256","input_retained":true,
        "symbol":context["symbol"],"as_of":context["as_of"],"evidence_count":evidence.len(),
        "coverage":{"kind":"captured_input_only","completeness":"not_assessed","known_warning_count":context["warnings"].as_array().map_or(0,Vec::len),"omitted_evidence":context["evidence_summary"]["omitted_evidence"]},
        "pit":{"quality":"unverified","historical_backtest_ready":false},"sources":sources,
        "model":input["model"],"provider":input["provider"],"prompt_version":input["prompt_version"],
        "notice":"已固定本次输入，不代表来源覆盖完整或具备历史PIT证据；模型重跑可能产生不同文字。"})
}

pub fn read(root: &FsPath, id: &str) -> Result<Value, AppError> {
    if !valid_id(id) {
        return Err(AppError::bad("invalid_input_id", "无效研究输入ID"));
    }
    let path = root.join(format!("{id}.json"));
    let meta = fs::symlink_metadata(&path).map_err(|error| {
        if error.kind() == std::io::ErrorKind::NotFound {
            AppError::new(
                axum::http::StatusCode::NOT_FOUND,
                "not_found",
                "没有找到该研究输入",
            )
        } else {
            corrupt()
        }
    })?;
    if !meta.file_type().is_file() || meta.len() > MAX_INPUT_BYTES as u64 {
        return Err(corrupt());
    }
    let value = storage::read_json(&path).map_err(|_| corrupt())?;
    if value["schema_version"] != 1
        || digest(&value["input"]) != id
        || value["input_snapshot_id"] != id
    {
        return Err(corrupt());
    }
    Ok(
        json!({"input_snapshot_id":id,"input":value["input"],"data_receipt":receipt(id,&value["input"])}),
    )
}

pub fn capture(config: &Config, context: &Value, request: &Value) -> Result<Value, AppError> {
    capture_version(
        config,
        context,
        request,
        crate::model::RESEARCH_PROMPT_VERSION,
    )
}
pub fn capture_version(
    config: &Config,
    context: &Value,
    request: &Value,
    prompt_version: &str,
) -> Result<Value, AppError> {
    if context["evidence"]
        .as_array()
        .is_none_or(|rows| rows.is_empty())
    {
        return Err(AppError::bad("no_evidence", "当前输入没有可保存的研究证据"));
    }
    let input = json!({"schema_version":1,"context":context,"request":request,"model":config.model_label(),"provider":config.provider_label(),"prompt_version":prompt_version,"gateway_version":"v1","app_version":env!("CARGO_PKG_VERSION")});
    let id = digest(&input);
    let root = config.data_dir.join("research-inputs");
    config::private_dir(&root)
        .map_err(|_| AppError::unavailable("storage_failed", "无法创建研究输入目录"))?;
    let value = json!({"schema_version":1,"input_snapshot_id":id,"input":input});
    let bytes = serde_json::to_vec_pretty(&value).map_err(|_| corrupt())?;
    if bytes.len() > MAX_INPUT_BYTES {
        return Err(AppError::bad(
            "research_input_too_large",
            "研究输入过大，未调用模型",
        ));
    }
    let temporary = root.join(format!("{}.tmp", uuid::Uuid::new_v4()));
    let result = (|| {
        let mut options = fs::OpenOptions::new();
        options.write(true).create_new(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            options.mode(0o600);
        }
        let mut file = options.open(&temporary)?;
        file.write_all(&bytes)?;
        file.sync_all()?;
        // hard_link只发布完整新文件，已存在的内容地址绝不被覆盖。
        match fs::hard_link(&temporary, root.join(format!("{id}.json"))) {
            Ok(()) => Ok(()),
            Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => Ok(()),
            Err(error) => Err(error),
        }
    })();
    let _ = fs::remove_file(temporary);
    result.map_err(|_| AppError::unavailable("storage_failed", "无法保存研究输入，未调用模型"))?;
    // 同名文件也必须验摘要；损坏文件不能被重跑悄悄覆盖。
    let saved = read(&root, &id)?;
    Ok(saved["data_receipt"].clone())
}
async fn get_input(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    read(&state.config.data_dir.join("research-inputs"), &id).map(Json)
}
pub(crate) fn routes() -> Router<ServerState> {
    Router::new().route("/api/v1/research-inputs/{id}", get(get_input))
}
