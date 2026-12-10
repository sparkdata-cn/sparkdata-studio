use crate::error::AppError;
use axum::http::StatusCode;
use serde_json::Value;
use std::{fs, io::Write, path::Path};

pub fn write_json(path: &Path, value: &Value) -> Result<(), AppError> {
    let temporary = path.with_extension(format!("{}.tmp", uuid::Uuid::new_v4()));
    let result = (|| {
        let mut options = fs::OpenOptions::new();
        options.write(true).create_new(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            options.mode(0o600);
        }
        let mut file = options.open(&temporary)?;
        let bytes = serde_json::to_vec_pretty(value).map_err(std::io::Error::other)?;
        file.write_all(&bytes)?;
        file.sync_all()?;
        fs::rename(&temporary, path)
    })();
    if result.is_err() {
        let _ = fs::remove_file(temporary);
        return Err(AppError::unavailable(
            "storage_failed",
            "无法保存本地研究数据",
        ));
    }
    Ok(())
}

pub fn read_json(path: &Path) -> Result<Value, AppError> {
    let text = fs::read(path).map_err(|error| {
        if error.kind() == std::io::ErrorKind::NotFound {
            AppError::new(StatusCode::NOT_FOUND, "not_found", "没有找到该快照或报告")
        } else {
            AppError::unavailable("storage_failed", "无法读取本地数据")
        }
    })?;
    serde_json::from_slice(&text)
        .map_err(|_| AppError::unavailable("invalid_stored_data", "本地文件损坏，请检查存储"))
}

#[allow(dead_code)]
pub fn valid_id(id: &str) -> bool {
    id.len() == 32 && id.bytes().all(|b| b.is_ascii_hexdigit())
}

#[allow(dead_code)]
pub fn list(dir: &Path, snapshots: bool) -> Result<Vec<Value>, AppError> {
    let entries = fs::read_dir(dir)
        .map_err(|_| AppError::unavailable("storage_failed", "无法列出本地数据"))?;
    let mut values = Vec::new();
    for entry in entries {
        let path = entry
            .map_err(|_| AppError::unavailable("storage_failed", "无法读取目录"))?
            .path();
        if path.extension().and_then(|x| x.to_str()) != Some("json") {
            continue;
        }
        let value = read_json(&path)?;
        values.push(if snapshots {
            serde_json::json!({"snapshot_id":value["snapshot_id"],"symbol":value["symbol"],"name":value["name"],
                "as_of":value["as_of"],"generated_at":value["generated_at"],"adjustment":value["adjustment"],
                "available_dimensions":value["evidence_summary"]["available_dimensions"]})
        }else{value});
    }
    values.sort_by(|a, b| b["generated_at"].as_str().cmp(&a["generated_at"].as_str()));
    values.truncate(100);
    Ok(values)
}
