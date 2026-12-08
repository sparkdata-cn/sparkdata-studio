//! 本机轻量记忆引擎：默认启用零下载 SQLite FTS5 全文记忆（30 秒冷启动即用），
//! 可通过环境变量 `SPARKDATA_MEMORY_MODE=vector` 按需启用本地 ONNX/BGE 向量检索增强。
use crate::{
    data_store::{self, Store},
    error::AppError,
};
#[cfg(feature = "vector-memory")]
use fastembed::{
    InitOptionsUserDefined, Pooling, TextEmbedding, TokenizerFiles, UserDefinedEmbeddingModel,
};
use rusqlite::{OptionalExtension, params};
use serde_json::{Value, json};
use std::collections::BTreeSet;
#[cfg(not(feature = "vector-memory"))]
use std::sync::Arc;
#[cfg(feature = "vector-memory")]
use std::{
    path::PathBuf,
    sync::{Arc, Mutex, OnceLock},
};

const FTS_MODEL: &str = "sqlite-fts5-v1";
#[cfg_attr(not(feature = "vector-memory"), allow(dead_code))]
const VECTOR_MODEL: &str = "bge-small-zh-v1.5-cls-l2-v1";

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum MemoryMode {
    Fts5,
    #[cfg_attr(not(feature = "vector-memory"), allow(dead_code))]
    Vector,
}

impl MemoryMode {
    #[cfg_attr(not(feature = "vector-memory"), allow(dead_code))]
    pub fn from_env() -> Self {
        match std::env::var("SPARKDATA_MEMORY_MODE")
            .unwrap_or_default()
            .trim()
            .to_ascii_lowercase()
            .as_str()
        {
            "vector" | "onnx" | "bge" => Self::Vector,
            _ => Self::Fts5,
        }
    }

    pub fn as_str(self) -> &'static str {
        match self {
            Self::Fts5 => "fts5",
            Self::Vector => "vector",
        }
    }
}

pub struct Embedder {
    mode: MemoryMode,
    #[cfg(feature = "vector-memory")]
    root: PathBuf,
    #[cfg(feature = "vector-memory")]
    model: Mutex<Option<TextEmbedding>>,
}

#[cfg(feature = "vector-memory")]
fn failed() -> AppError {
    AppError::unavailable(
        "local_embedding_unavailable",
        "向量记忆模型尚未准备就绪；默认可保持 SPARKDATA_MEMORY_MODE=fts5 零下载运行",
    )
}

#[cfg(not(feature = "vector-memory"))]
fn failed() -> AppError {
    AppError::unavailable(
        "vector_feature_disabled",
        "当前轻量发行版默认仅编译零下载 SQLite FTS5 记忆引擎；如需 ONNX 向量增强请使用 `--features vector-memory` 编译",
    )
}

#[cfg(feature = "vector-memory")]
pub fn register() -> Result<(), String> {
    static REGISTERED: OnceLock<bool> = OnceLock::new();
    // sqlite-vec官方Rust绑定使用自动扩展入口，只注册编译进程序的扩展。
    if !*REGISTERED.get_or_init(|| unsafe {
        rusqlite::ffi::sqlite3_auto_extension(Some(std::mem::transmute::<
            *const (),
            unsafe extern "C" fn(
                *mut rusqlite::ffi::sqlite3,
                *mut *mut std::ffi::c_char,
                *const rusqlite::ffi::sqlite3_api_routines,
            ) -> std::ffi::c_int,
        >(
            sqlite_vec::sqlite3_vec_init as *const ()
        ))) == 0
    }) {
        return Err("cannot initialize local vector extension".into());
    }
    Ok(())
}

#[cfg(not(feature = "vector-memory"))]
pub fn register() -> Result<(), String> {
    Ok(())
}

impl Embedder {
    pub fn new() -> Arc<Self> {
        #[cfg(feature = "vector-memory")]
        {
            Arc::new(Self {
                mode: MemoryMode::from_env(),
                root: std::env::var_os("APP_EMBEDDING_MODEL_DIR")
                    .map(PathBuf::from)
                    .unwrap_or_else(|| {
                        crate::config::app_home()
                            .unwrap_or_default()
                            .join("models/bge-small-zh-v1.5")
                    }),
                model: Mutex::new(None),
            })
        }
        #[cfg(not(feature = "vector-memory"))]
        {
            Arc::new(Self {
                mode: MemoryMode::Fts5,
            })
        }
    }

    pub fn mode(&self) -> MemoryMode {
        self.mode
    }

    pub fn status(&self) -> Value {
        match self.mode {
            MemoryMode::Fts5 => json!({
                "mode": "fts5",
                "model": FTS_MODEL,
                "local_only": true,
                "ready": true,
                "files_present": true,
                "loaded": true,
                "vector_optional": true
            }),
            #[cfg(feature = "vector-memory")]
            MemoryMode::Vector => json!({
                "mode": "vector",
                "model": VECTOR_MODEL,
                "dimensions": 512,
                "local_only": true,
                "files_present": self.root.join("model.onnx").is_file(),
                "loaded": self.model.try_lock().ok().is_some_and(|m| m.is_some()),
                "vector_optional": true
            }),
            #[cfg(not(feature = "vector-memory"))]
            MemoryMode::Vector => json!({
                "mode": "fts5",
                "model": FTS_MODEL,
                "local_only": true,
                "ready": true,
                "files_present": true,
                "loaded": true,
                "vector_optional": true
            }),
        }
    }

    #[cfg(feature = "vector-memory")]
    pub async fn embed(self: &Arc<Self>, text: String, query: bool) -> Result<Vec<f32>, AppError> {
        let this = self.clone();
        tokio::task::spawn_blocking(move || {
            let mut model = this.model.lock().map_err(|_| failed())?;
            if model.is_none() {
                static ORT_READY: OnceLock<bool> = OnceLock::new();
                if !*ORT_READY.get_or_init(|| {
                    let path = std::env::var_os("APP_ORT_DYLIB")
                        .map(PathBuf::from)
                        .unwrap_or_else(|| {
                            crate::config::app_home()
                                .unwrap_or_default()
                                .join("toolchains/onnxruntime/libonnxruntime.1.24.2.dylib")
                        });
                    let Ok(bytes) = std::fs::read(&path) else {
                        return false;
                    };
                    if std::env::var_os("APP_ORT_DYLIB").is_none()
                        && data_store::hash(&bytes)
                            != "0f235b39934a9c8279acfa9f206c3865276bf7db95b146f4867c6a239b9d6ded"
                    {
                        return false;
                    }
                    ort::init_from(path).is_ok_and(|builder| builder.commit())
                }) {
                    return Err(failed());
                }

                let manifest: Value = serde_json::from_str(include_str!(
                    "../../../resources/agent-embedding-model.json"
                ))
                .map_err(|_| failed())?;
                let mut files = std::collections::HashMap::new();
                for f in manifest["files"].as_array().ok_or_else(failed)? {
                    let name = f["name"].as_str().ok_or_else(failed)?;
                    let bytes = std::fs::read(this.root.join(name)).map_err(|_| failed())?;
                    if data_store::hash(&bytes) != f["sha256"].as_str().unwrap_or("") {
                        return Err(failed());
                    }
                    files.insert(name, bytes);
                }
                let user = UserDefinedEmbeddingModel::new(
                    files.remove("model.onnx").ok_or_else(failed)?,
                    TokenizerFiles {
                        tokenizer_file: files.remove("tokenizer.json").ok_or_else(failed)?,
                        config_file: files.remove("config.json").ok_or_else(failed)?,
                        special_tokens_map_file: files
                            .remove("special_tokens_map.json")
                            .ok_or_else(failed)?,
                        tokenizer_config_file: files
                            .remove("tokenizer_config.json")
                            .ok_or_else(failed)?,
                    },
                )
                .with_pooling(Pooling::Cls);
                *model = Some(
                    TextEmbedding::try_new_from_user_defined(
                        user,
                        InitOptionsUserDefined::new()
                            .with_max_length(512)
                            .with_intra_threads(2),
                    )
                    .map_err(|_| failed())?,
                );
            }
            let input = if query {
                format!("为这个句子生成表示以用于检索相关文章：{text}")
            } else {
                text
            };
            let mut result = model
                .as_mut()
                .ok_or_else(failed)?
                .embed(vec![input], Some(1))
                .map_err(|_| failed())?;
            let mut v = result.pop().ok_or_else(failed)?;
            if v.len() != 512 || v.iter().any(|x| !x.is_finite()) {
                return Err(failed());
            }
            let norm = v.iter().map(|x| x * x).sum::<f32>().sqrt();
            if norm <= 0.0 {
                return Err(failed());
            }
            for x in &mut v {
                *x /= norm;
            }
            Ok(v)
        })
        .await
        .map_err(|_| failed())?
    }

    #[cfg(not(feature = "vector-memory"))]
    #[allow(dead_code)]
    pub async fn embed(
        self: &Arc<Self>,
        _text: String,
        _query: bool,
    ) -> Result<Vec<f32>, AppError> {
        Err(failed())
    }
}

#[cfg(feature = "vector-memory")]
fn blob(v: &[f32]) -> Vec<u8> {
    v.iter().flat_map(|x| x.to_le_bytes()).collect()
}

pub fn tokens(text: &str) -> String {
    let mut words = vec![];
    let mut latin = String::new();
    for c in text.chars() {
        if c.is_ascii_alphanumeric() {
            latin.push(c.to_ascii_lowercase());
        } else {
            if !latin.is_empty() {
                words.push(std::mem::take(&mut latin));
            }
            if ('\u{3400}'..='\u{9fff}').contains(&c) {
                words.push(c.to_string());
            }
        }
    }
    if !latin.is_empty() {
        words.push(latin);
    }
    words.join(" ")
}

fn fts_overlap_score(query_tokens: &BTreeSet<String>, doc_text: &str) -> f64 {
    if query_tokens.is_empty() {
        return 0.0;
    }
    let doc_tokens: BTreeSet<String> = tokens(doc_text)
        .split_whitespace()
        .map(str::to_owned)
        .collect();
    let matched = query_tokens.intersection(&doc_tokens).count();
    if matched == 0 {
        return 0.0;
    }
    let ratio = matched as f64 / query_tokens.len().max(1) as f64;
    (0.45 + 0.55 * ratio).min(1.0)
}

pub async fn store(
    db: &Arc<Store>,
    embedder: &Arc<Embedder>,
    scope: String,
    text: String,
    source: String,
) -> Result<Value, AppError> {
    if text.trim().is_empty() || text.chars().count() > 600 {
        return Err(AppError::bad("memory_length", "每条记忆需要1至600字"));
    }
    let active_model = match embedder.mode() {
        MemoryMode::Fts5 => FTS_MODEL,
        MemoryMode::Vector => VECTOR_MODEL,
    };
    let key = data_store::hash(format!("{scope}:{text}").as_bytes());
    let lookup = key.clone();
    let existing = db
        .run(move |db| {
            db.query_row(
                "SELECT id,text,created,model FROM agent_memories WHERE memory_key=?1",
                [lookup],
                |r| {
                    Ok(json!({
                        "id": r.get::<_, i64>(0)?,
                        "text": r.get::<_, String>(1)?,
                        "created_at": r.get::<_, String>(2)?,
                        "model": r.get::<_, String>(3)?
                    }))
                },
            )
            .optional()
            .map_err(|_| data_store::failure())
        })
        .await?;
    if let Some(v) = existing {
        return Ok(v);
    }
    #[cfg(feature = "vector-memory")]
    let vector = if embedder.mode() == MemoryMode::Vector {
        Some(blob(&embedder.embed(text.clone(), false).await?))
    } else {
        None
    };
    #[cfg(not(feature = "vector-memory"))]
    let vector: Option<Vec<u8>> = None;
    db.run(move |db| {
        let tx = db.transaction().map_err(|_| data_store::failure())?;
        if tx
            .query_row(
                "SELECT count(*) FROM agent_memories WHERE scope=?1",
                [&scope],
                |r| r.get::<_, i64>(0),
            )
            .map_err(|_| data_store::failure())?
            >= 200
        {
            return Err(AppError::bad(
                "memory_full",
                "已保存200条记忆，请先删除不需要的内容",
            ));
        }
        let at = chrono::Utc::now().to_rfc3339();
        tx.execute(
            "INSERT INTO agent_memories(scope,memory_key,text,source,created,model) VALUES(?1,?2,?3,?4,?5,?6) ON CONFLICT(memory_key) DO NOTHING",
            params![scope, key, text, source, at, active_model],
        )
        .map_err(|_| data_store::failure())?;
        let id: i64 = tx
            .query_row(
                "SELECT id FROM agent_memories WHERE memory_key=?1",
                [&key],
                |r| r.get(0),
            )
            .map_err(|_| data_store::failure())?;
        #[cfg(feature = "vector-memory")]
        {
            tx.execute("DELETE FROM agent_vectors WHERE rowid=?1", [id])
                .map_err(|_| data_store::failure())?;
            if let Some(vec_bytes) = vector {
                tx.execute(
                    "INSERT INTO agent_vectors(rowid,scope,embedding) VALUES(?1,?2,?3)",
                    params![id, scope, vec_bytes],
                )
                .map_err(|_| data_store::failure())?;
            }
        }
        #[cfg(not(feature = "vector-memory"))]
        let _ = vector;
        tx.execute("DELETE FROM agent_memory_fts WHERE rowid=?1", [id])
            .map_err(|_| data_store::failure())?;
        tx.execute(
            "INSERT INTO agent_memory_fts(rowid,tokens) VALUES(?1,?2)",
            params![id, tokens(&text)],
        )
        .map_err(|_| data_store::failure())?;
        tx.commit().map_err(|_| data_store::failure())?;
        Ok(json!({
            "id": id,
            "text": text,
            "created_at": at,
            "model": active_model,
            "mode": if active_model == FTS_MODEL { "fts5" } else { "vector" }
        }))
    })
    .await
}

pub async fn list(db: &Arc<Store>, scope: String) -> Result<Value, AppError> {
    db.run(move |db| {
        let mut stmt = db
            .prepare("SELECT id,text,source,created FROM agent_memories WHERE scope=?1 ORDER BY id DESC LIMIT 200")
            .map_err(|_| data_store::failure())?;
        let values = stmt
            .query_map([scope], |r| {
                Ok(json!({
                    "id": r.get::<_, i64>(0)?,
                    "text": r.get::<_, String>(1)?,
                    "source": r.get::<_, String>(2)?,
                    "created_at": r.get::<_, String>(3)?
                }))
            })
            .map_err(|_| data_store::failure())?
            .collect::<Result<Vec<_>, _>>()
            .map_err(|_| data_store::failure())?;
        Ok(json!({"items": values}))
    })
    .await
}

pub async fn forget(db: &Arc<Store>, scope: String, id: i64) -> Result<Value, AppError> {
    db.run(move |db| {
        let tx = db.transaction().map_err(|_| data_store::failure())?;
        let n = tx
            .execute(
                "DELETE FROM agent_memories WHERE id=?1 AND scope=?2",
                params![id, scope],
            )
            .map_err(|_| data_store::failure())?;
        if n > 0 {
            tx.execute(
                "INSERT INTO agent_context VALUES(?1,?2) ON CONFLICT(scope) DO UPDATE SET cutoff=excluded.cutoff",
                params![scope, chrono::Utc::now().to_rfc3339()],
            )
            .map_err(|_| data_store::failure())?;
            #[cfg(feature = "vector-memory")]
            tx.execute("DELETE FROM agent_vectors WHERE rowid=?1", [id])
                .map_err(|_| data_store::failure())?;
            tx.execute("DELETE FROM agent_memory_fts WHERE rowid=?1", [id])
                .map_err(|_| data_store::failure())?;
        }
        tx.commit().map_err(|_| data_store::failure())?;
        Ok(json!({"removed": n > 0, "id": id}))
    })
    .await
}

pub async fn recall(
    db: &Arc<Store>,
    embedder: &Arc<Embedder>,
    scope: String,
    query: String,
) -> Result<Value, AppError> {
    if query.chars().count() > 1000 {
        return Err(AppError::bad("query_too_long", "记忆查询过长"));
    }
    let copy = scope.clone();
    let count = db
        .run(move |db| {
            db.query_row(
                "SELECT count(*) FROM agent_memories WHERE scope=?1",
                [copy],
                |r| r.get::<_, i64>(0),
            )
            .map_err(|_| data_store::failure())
        })
        .await?;
    let method = match embedder.mode() {
        MemoryMode::Fts5 => "local_fts5",
        MemoryMode::Vector => "local_vector_keyword",
    };
    if count == 0 {
        return Ok(json!({"items": [], "method": method, "mode": embedder.mode().as_str()}));
    }

    if embedder.mode() == MemoryMode::Fts5 {
        return db
            .run(move |db| {
                let query_terms: Vec<String> = tokens(&query)
                    .split_whitespace()
                    .take(80)
                    .map(str::to_owned)
                    .collect();
                if query_terms.is_empty() {
                    return Ok(json!({"items": [], "method": "local_fts5", "model": FTS_MODEL}));
                }
                let fts_expr = query_terms
                    .iter()
                    .map(|s| format!("\"{s}\""))
                    .collect::<Vec<_>>()
                    .join(" OR ");
                let term_set: BTreeSet<String> = query_terms.into_iter().collect();
                let mut stmt = db
                    .prepare("SELECT m.id,m.text,m.created FROM agent_memory_fts f JOIN agent_memories m ON m.id=f.rowid WHERE agent_memory_fts MATCH ?1 AND m.scope=?2 LIMIT 24")
                    .map_err(|_| data_store::failure())?;
                let rows = stmt
                    .query_map(params![fts_expr, scope], |r| {
                        Ok((
                            r.get::<_, i64>(0)?,
                            r.get::<_, String>(1)?,
                            r.get::<_, String>(2)?,
                        ))
                    })
                    .map_err(|_| data_store::failure())?
                    .collect::<Result<Vec<_>, _>>()
                    .map_err(|_| data_store::failure())?;
                let mut scored: Vec<(i64, String, String, f64)> = rows
                    .into_iter()
                    .map(|(id, text, created)| {
                        let s = fts_overlap_score(&term_set, &text);
                        (id, text, created, s)
                    })
                    .filter(|(_, _, _, s)| *s >= 0.45)
                    .collect();
                scored.sort_by(|a, b| b.3.total_cmp(&a.3).then_with(|| b.0.cmp(&a.0)));
                let out: Vec<Value> = scored
                    .into_iter()
                    .take(4)
                    .map(|(id, text, created, score)| {
                        json!({
                            "id": id,
                            "text": text,
                            "created_at": created,
                            "score": score,
                            "kind": "user_memory_not_market_fact"
                        })
                    })
                    .collect();
                Ok(json!({"items": out, "method": "local_fts5", "model": FTS_MODEL}))
            })
            .await;
    }

    // 可选增强模式：本地 ONNX/BGE 向量 + FTS5 混合检索
    #[cfg(not(feature = "vector-memory"))]
    {
        let _ = (scope, query);
        Err(failed())
    }
    #[cfg(feature = "vector-memory")]
    {
        let vector = blob(&embedder.embed(query.clone(), true).await?);
        db.run(move |db| {
            let mut stmt = db
                .prepare("SELECT rowid,distance FROM agent_vectors WHERE embedding MATCH ?1 AND scope=?2 AND k=12")
                .map_err(|_| data_store::failure())?;
            let mut hits = stmt
                .query_map(params![vector, scope], |r| {
                    Ok((r.get::<_, i64>(0)?, 1.0 - r.get::<_, f64>(1)?))
                })
                .map_err(|_| data_store::failure())?
                .collect::<Result<Vec<_>, _>>()
                .map_err(|_| data_store::failure())?;
            let terms = tokens(&query)
                .split_whitespace()
                .take(80)
                .map(|s| format!("\"{s}\""))
                .collect::<Vec<_>>()
                .join(" OR ");
            if !terms.is_empty() {
                let mut fts = db
                    .prepare("SELECT m.id FROM agent_memory_fts f JOIN agent_memories m ON m.id=f.rowid WHERE agent_memory_fts MATCH ?1 AND m.scope=?2 LIMIT 12")
                    .map_err(|_| data_store::failure())?;
                let matches = fts
                    .query_map(params![terms, scope], |r| r.get::<_, i64>(0))
                    .map_err(|_| data_store::failure())?
                    .collect::<Result<Vec<_>, _>>()
                    .map_err(|_| data_store::failure())?;
                for id in matches {
                    if let Some(v) = hits.iter_mut().find(|(k, _)| *k == id) {
                        v.1 += 0.08;
                    } else {
                        hits.push((id, 0.45));
                    }
                }
            }
            hits.sort_by(|a, b| b.1.total_cmp(&a.1));
            let mut out = vec![];
            for (id, score) in hits.into_iter().filter(|(_, s)| *s >= 0.45).take(4) {
                let row: Option<(String, String, String)> = db
                    .query_row(
                        "SELECT text,created,model FROM agent_memories WHERE id=?1 AND scope=?2",
                        params![id, scope],
                        |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
                    )
                    .optional()
                    .map_err(|_| data_store::failure())?;
                if let Some((text, created, model)) = row {
                    if model != VECTOR_MODEL {
                        return Err(AppError::unavailable(
                            "memory_model_mismatch",
                            "记忆模型版本不同，需要重新建立记忆索引",
                        ));
                    }
                    out.push(json!({
                        "id": id,
                        "text": text,
                        "created_at": created,
                        "score": score,
                        "kind": "user_memory_not_market_fact"
                    }));
                }
            }
            Ok(json!({"items": out, "method": "local_vector_keyword", "model": VECTOR_MODEL}))
        })
        .await
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn default_fts5_memory_works_without_onnx_download() {
        let dir = std::env::temp_dir().join(format!(
            "sparkdata-studio-fts5-{}",
            uuid::Uuid::new_v4().simple()
        ));
        let store_db = Store::open(&dir).expect("open sqlite store");
        let embedder = Embedder::new();
        assert_eq!(embedder.status()["mode"], "fts5");
        assert_eq!(embedder.status()["ready"], true);

        let saved = store(
            &store_db,
            &embedder,
            "local".into(),
            "我主要关注中线高股息银行和沪深300低估值标的".into(),
            "test".into(),
        )
        .await
        .expect("store fts5 memory");
        let id = saved["id"].as_i64().unwrap();

        let listed = list(&store_db, "local".into()).await.expect("list");
        assert_eq!(listed["items"].as_array().unwrap().len(), 1);

        let recalled = recall(&store_db, &embedder, "local".into(), "高股息 银行".into())
            .await
            .expect("recall");
        assert_eq!(recalled["method"], "local_fts5");
        assert_eq!(recalled["items"].as_array().unwrap().len(), 1);
        assert_eq!(recalled["items"][0]["id"], id);

        let forgot = forget(&store_db, "local".into(), id).await.expect("forget");
        assert_eq!(forgot["removed"], true);
        let _ = std::fs::remove_dir_all(&dir);
    }
}
