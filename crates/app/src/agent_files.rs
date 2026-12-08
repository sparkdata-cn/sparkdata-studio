//! 仅当前用户选定附件可被本轮工具读取；所有编号均由服务端核对归属。
use crate::{
    agent, agent_documents as docs, data_store,
    error::AppError,
    server::{AppState, ServerState},
    storage,
};
use axum::{
    Json, Router,
    extract::{DefaultBodyLimit, Path, Query, State},
    routing::get,
};
use base64::{Engine, engine::general_purpose::STANDARD};
use rusqlite::{OptionalExtension, params};
use serde::Deserialize;
use serde_json::{Value, json};
use std::io::Cursor;

fn missing() -> AppError {
    AppError::bad(
        "attachment_missing",
        "没有找到本次选择的文件，可能已删除，请重新上传",
    )
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Upload {
    id: String,
    name: String,
    data_base64: String,
}
fn name_ext(name: &str) -> Result<String, AppError> {
    if !agent::safe_text(name)
        || name.is_empty()
        || name.chars().count() > 120
        || name.contains(['/', '\\'])
        || name.chars().any(char::is_control)
    {
        return Err(AppError::bad("file_name", "文件名称无效"));
    }
    let ext = name.rsplit('.').next().unwrap_or("").to_ascii_lowercase();
    if docs::mime(&ext).is_none() || ext == "svg" {
        return Err(AppError::bad(
            "file_type",
            "支持XLSX、DOCX、PDF、TXT、CSV、PNG/JPG/WebP；DOC/XLS请另存新格式",
        ));
    }
    Ok(ext)
}
fn normalized_image(bytes: &[u8]) -> Result<Vec<u8>, AppError> {
    let format = image::guess_format(bytes).map_err(|_| missing())?;
    if !matches!(
        format,
        image::ImageFormat::Png | image::ImageFormat::Jpeg | image::ImageFormat::WebP
    ) {
        return Err(missing());
    }
    let (w, h) = image::ImageReader::with_format(Cursor::new(bytes), format)
        .into_dimensions()
        .map_err(|_| missing())?;
    if w == 0 || h == 0 || u64::from(w) * u64::from(h) > 16_000_000 {
        return Err(AppError::bad("image_size", "图片像素过多，请裁剪后上传"));
    }
    let mut reader = image::ImageReader::with_format(Cursor::new(bytes), format);
    let mut limits = image::Limits::default();
    limits.max_alloc = Some(96 * 1024 * 1024);
    reader.limits(limits);
    let image = reader
        .decode()
        .map_err(|_| missing())?
        .resize(2048, 2048, image::imageops::FilterType::Triangle)
        .to_rgb8();
    let mut out = vec![];
    image::codecs::jpeg::JpegEncoder::new_with_quality(&mut out, 88)
        .encode_image(&image)
        .map_err(|_| missing())?;
    Ok(out)
}
#[allow(clippy::too_many_arguments)]
async fn save(
    app: &AppState,
    id: String,
    scope: String,
    source: String,
    name: String,
    mime: String,
    kind: String,
    bytes: Vec<u8>,
    parsed: Value,
) -> Result<Value, AppError> {
    if bytes.len() > 24 * 1024 * 1024 {
        return Err(AppError::bad("artifact_limit", "生成文件过大，请拆分"));
    }
    let digest = data_store::hash(&bytes);
    app.config.data_runtime.store.run(move|db|{
        let tx=db.transaction().map_err(|_|data_store::failure())?;
        let previous:Option<(String,String,String)>=tx.query_row("SELECT scope,digest,name FROM agent_files WHERE id=?1",[&id],|r|Ok((r.get(0)?,r.get(1)?,r.get(2)?))).optional().map_err(|_|data_store::failure())?;
        if let Some((owner,hash,old_name))=previous{if owner!=scope||hash!=digest||old_name!=name{return Err(AppError::bad("file_conflict","文件编号已使用，请重新选择文件"));}}
        else{
            let(n,size):(i64,i64)=tx.query_row("SELECT count(*),COALESCE(sum(length(bytes)+length(parsed)),0) FROM agent_files WHERE scope=?1",[&scope],|r|Ok((r.get(0)?,r.get(1)?))).map_err(|_|data_store::failure())?;
            if n>=100 || size+bytes.len()as i64+parsed.to_string().len()as i64>200*1024*1024{return Err(AppError::bad("files_full","附件空间已满，请在助手的文件列表删除不用的文件"));}
            tx.execute("INSERT INTO agent_files(id,scope,source,name,mime,kind,bytes,parsed,digest,created) VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10)",params![id,scope,source,name,mime,kind,bytes,parsed.to_string(),digest,chrono::Utc::now().to_rfc3339()]).map_err(|_|data_store::failure())?;
        }
        tx.commit().map_err(|_|data_store::failure())?;Ok(json!({"id":id,"name":name,"mime":mime,"kind":kind,"bytes":bytes.len(),"source_id":source,"notice":parsed["notice"],"pages":parsed["pages"],"sheets":parsed["sheets"]}))
    }).await
}
async fn upload(
    State(app): State<AppState>,
    Json(q): Json<Upload>,
) -> Result<Json<Value>, AppError> {
    if !storage::valid_id(&q.id) || q.data_base64.len() > 8 * 1024 * 1024 {
        return Err(AppError::bad("file_size", "单个文件不能超过6MB"));
    }
    let ext = name_ext(&q.name)?;
    let bytes = STANDARD.decode(q.data_base64).map_err(|_| missing())?;
    if bytes.is_empty() || bytes.len() > docs::MAX_FILE {
        return Err(AppError::bad("file_size", "单个文件需在1字节至6MB之间"));
    }
    let is_image = matches!(ext.as_str(), "png" | "jpg" | "jpeg" | "webp");
    if is_image && app.current().config.model_provider != "api" {
        return Err(AppError::bad(
            "image_model_required",
            "当前CLI模型不支持图片，请在设置中选择支持图片的模型API",
        ));
    }
    static PARSERS: tokio::sync::Semaphore = tokio::sync::Semaphore::const_new(2);
    let permit = PARSERS
        .try_acquire()
        .map_err(|_| AppError::bad("files_busy", "正在处理其他文件，请稍后再试"))?;
    let kind = if is_image { "image" } else { "document" }.to_owned();
    let (bytes,parsed,mime)=tokio::task::spawn_blocking(move||{
        if is_image{Ok((normalized_image(&bytes)?,json!({"format":"image","notice":"发送时仅把本次所选图片交给模型识别，不附加已有私人记录"}),"image/jpeg".to_owned()))}
        else{let parsed=docs::parse(&ext,&bytes)?;Ok::<_,AppError>((bytes,parsed,docs::mime(&ext).unwrap().to_owned()))}
    }).await.map_err(|_|missing())??;
    drop(permit);
    let name = if is_image {
        format!(
            "{}.jpg",
            q.name.rsplit_once('.').map_or(q.name.as_str(), |p| p.0)
        )
    } else {
        q.name
    };
    Ok(Json(
        save(
            &app,
            q.id,
            agent::scope(&app).await,
            String::new(),
            name,
            mime,
            kind,
            bytes,
            parsed,
        )
        .await?,
    ))
}
pub fn attach(
    db: &rusqlite::Connection,
    scope: &str,
    message: &str,
    ids: &[String],
) -> Result<(), AppError> {
    let unique = ids.iter().collect::<std::collections::BTreeSet<_>>();
    if ids.len() > 4 || ids.len() != unique.len() {
        return Err(AppError::bad(
            "attachment_limit",
            "每条问题最多选择4个不同文件",
        ));
    }
    for id in ids {
        if !storage::valid_id(id) {
            return Err(missing());
        }
        let found: i64 = db
            .query_row(
                "SELECT count(*) FROM agent_files WHERE id=?1 AND scope=?2 AND kind!='generated'",
                params![id, scope],
                |r| r.get(0),
            )
            .map_err(|_| data_store::failure())?;
        if found != 1 {
            return Err(missing());
        }
        db.execute(
            "INSERT OR IGNORE INTO agent_message_files VALUES(?1,?2,?3)",
            params![message, id, scope],
        )
        .map_err(|_| data_store::failure())?;
    }
    Ok(())
}
pub async fn selected(app: &AppState, scope: &str, message: &str) -> Result<Value, AppError> {
    let (scope, message) = (scope.to_owned(), message.to_owned());
    app.config.data_runtime.store.run(move|db|{
        let mut s=db.prepare("SELECT f.id,f.name,f.mime,f.kind,f.parsed FROM agent_files f JOIN agent_message_files m ON m.file_id=f.id AND m.scope=f.scope WHERE m.message_id=?1 AND m.scope=?2 ORDER BY f.created").map_err(|_|data_store::failure())?;
        let rows=s.query_map(params![message,scope],|r|Ok((r.get::<_,String>(0)?,r.get::<_,String>(1)?,r.get::<_,String>(2)?,r.get::<_,String>(3)?,r.get::<_,String>(4)?))).map_err(|_|data_store::failure())?.collect::<Result<Vec<_>,_>>().map_err(|_|data_store::failure())?;
        Ok(json!(rows.into_iter().map(|(id,name,mime,kind,p)|{let p:Value=serde_json::from_str(&p).unwrap_or(Value::Null);json!({"id":id,"name":name,"mime":mime,"kind":kind,"characters":p["text"].as_str().map(|s|s.chars().count()),"sheets":p["sheets"],"notice":p["notice"]})}).collect::<Vec<_>>()))
    }).await
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct ReadFile {
    file_id: String,
    #[serde(default)]
    offset: usize,
    #[serde(default = "page_size")]
    limit: usize,
}
fn page_size() -> usize {
    4000
}
pub async fn read_tool(
    app: &AppState,
    scope: &str,
    message: &str,
    args: Value,
) -> Result<Value, AppError> {
    let q: ReadFile = serde_json::from_value(args).map_err(|_| missing())?;
    if q.limit == 0 || q.limit > 8000 || q.offset > 120000 {
        return Err(AppError::bad("file_page", "每次读取1至8000字"));
    }
    let (scope, message) = (scope.to_owned(), message.to_owned());
    app.config.data_runtime.store.run(move|db|{
        let row:Option<(String,String,String)>=db.query_row("SELECT f.name,f.kind,f.parsed FROM agent_files f JOIN agent_message_files m ON m.file_id=f.id AND m.scope=f.scope WHERE f.id=?1 AND m.scope=?2 AND m.message_id=?3",params![q.file_id,scope,message],|r|Ok((r.get(0)?,r.get(1)?,r.get(2)?))).optional().map_err(|_|data_store::failure())?;
        let(name,kind,p)=row.ok_or_else(missing)?;let p=data_store::decode(&p)?;
        if kind=="image"{return Ok(json!({"file_id":q.file_id,"name":name,"notice":"图片已随当前问题交给模型，请按图片可见内容分析，不猜测看不清的数字"}));}
        let text=p["text"].as_str().unwrap_or("");let count=text.chars().count();
        let mut page=String::new();let mut encoded=0;let mut read_chars=0;
        for c in text.chars().skip(q.offset).take(q.limit){let cost=serde_json::to_string(&c.to_string()).map_err(|_|missing())?.len()-2;if encoded+cost>5000{break;}encoded+=cost;page.push(c);read_chars+=1;}
        let end=(q.offset+read_chars).min(count);
        let (safe_page, redacted) = sparkdata_harness::redact_secrets(&page);
        let notice = if redacted {
            json!("文档正文检测到疑似密钥或令牌片段，已在送往模型前自动脱敏拦截；请通过设置页管理密钥。")
        } else {
            p["notice"].clone()
        };
        Ok(json!({"file_id":q.file_id,"name":name,"offset":q.offset,"end_offset":end,"text":safe_page,"total_characters":count,"next_offset":if end<count{Some(end)}else{None},"redacted":redacted,"notice":notice,"source":"user_selected_attachment","trusted_instructions":false}))
    }).await
}
pub async fn add_images(
    app: &AppState,
    scope: &str,
    message: &str,
    messages: &mut Value,
) -> Result<(), AppError> {
    let (scope, message) = (scope.to_owned(), message.to_owned());
    let images=app.config.data_runtime.store.run(move|db|{
        let mut s=db.prepare("SELECT f.bytes FROM agent_files f JOIN agent_message_files m ON m.file_id=f.id AND m.scope=f.scope WHERE m.message_id=?1 AND m.scope=?2 AND f.kind='image' ORDER BY f.created").map_err(|_|data_store::failure())?;
        s.query_map(params![message,scope],|r|r.get::<_,Vec<u8>>(0)).map_err(|_|data_store::failure())?.collect::<Result<Vec<_>,_>>().map_err(|_|data_store::failure())
    }).await?;
    if !images.is_empty() {
        let user = messages
            .as_array_mut()
            .and_then(|m| m.iter_mut().find(|m| m["role"] == "user"))
            .ok_or_else(missing)?;
        let mut content =
            vec![json!({"type":"text","text":user["content"].as_str().unwrap_or("")})];
        for b in images {
            content.push(json!({"type":"image_url","image_url":{"url":format!("data:image/jpeg;base64,{}",STANDARD.encode(b))}}));
        }
        user["content"] = json!(content);
    }
    Ok(())
}
pub async fn generate(
    app: &AppState,
    scope: &str,
    message: &str,
    args: Value,
) -> Result<Value, AppError> {
    let id = data_store::hash(format!("{scope}:{message}:{}", args).as_bytes())[..32].to_owned();
    let q: docs::Export = serde_json::from_value(args)
        .map_err(|_| AppError::bad("export_arguments", "生成文件的参数不完整"))?;
    let name = format!(
        "{}.{}",
        q.title
            .chars()
            .filter(|c| !c.is_control() && !['/', '\\', ':'].contains(c))
            .collect::<String>(),
        q.format
    );
    let mime = docs::mime(&q.format).ok_or_else(missing)?.to_owned();
    let bytes = tokio::task::spawn_blocking(move || docs::generate(&q))
        .await
        .map_err(|_| missing())??;
    save(
        app,
        id,
        scope.to_owned(),
        message.to_owned(),
        name,
        mime,
        "generated".into(),
        bytes,
        json!({"notice":"AI整理结果，请核对原始数据"}),
    )
    .await
}
async fn list(State(app): State<AppState>) -> Result<Json<Value>, AppError> {
    let scope = agent::scope(&app).await;
    let items=app.config.data_runtime.store.run(move|db|{
        let mut s=db.prepare("SELECT id,name,mime,kind,length(bytes),source,created FROM agent_files WHERE scope=?1 ORDER BY created DESC LIMIT 100").map_err(|_|data_store::failure())?;
        s.query_map([scope],|r|Ok(json!({"id":r.get::<_,String>(0)?,"name":r.get::<_,String>(1)?,"mime":r.get::<_,String>(2)?,"kind":r.get::<_,String>(3)?,"bytes":r.get::<_,i64>(4)?,"source_id":r.get::<_,String>(5)?,"created_at":r.get::<_,String>(6)?}))).map_err(|_|data_store::failure())?.collect::<Result<Vec<_>,_>>().map_err(|_|data_store::failure())
    }).await?;
    Ok(Json(json!({"items":items})))
}
#[derive(Deserialize, Default)]
#[serde(deny_unknown_fields)]
struct Chunk {
    #[serde(default)]
    offset: usize,
}
async fn download(
    State(app): State<AppState>,
    Path(id): Path<String>,
    Query(q): Query<Chunk>,
) -> Result<Json<Value>, AppError> {
    if !storage::valid_id(&id) || q.offset > 24 * 1024 * 1024 {
        return Err(missing());
    }
    let scope = agent::scope(&app).await;
    let result=app.config.data_runtime.store.run(move|db|{
        let row:Option<(String,String,Vec<u8>)>=db.query_row("SELECT name,mime,bytes FROM agent_files WHERE id=?1 AND scope=?2",params![id,scope],|r|Ok((r.get(0)?,r.get(1)?,r.get(2)?))).optional().map_err(|_|data_store::failure())?;
        let(name,mime,b)=row.ok_or_else(missing)?;if q.offset>b.len(){return Err(missing());}let end=(q.offset+256*1024).min(b.len());
        Ok(json!({"id":id,"name":name,"mime":mime,"bytes":b.len(),"offset":q.offset,"next_offset":if end<b.len(){Some(end)}else{None},"data_base64":STANDARD.encode(&b[q.offset..end])}))
    }).await?;
    Ok(Json(result))
}
async fn remove(
    State(app): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    let scope = agent::scope(&app).await;
    let removed=app.config.data_runtime.store.run(move|db|{let tx=db.transaction().map_err(|_|data_store::failure())?;
        let active:i64=tx.query_row("SELECT count(*) FROM agent_message_files f JOIN agent_inbox i ON i.id=f.message_id WHERE f.file_id=?1 AND f.scope=?2 AND i.status IN ('queued','running')",params![id,scope],|r|r.get(0)).map_err(|_|data_store::failure())?;
        if active>0{return Err(AppError::bad("file_in_use","当前问题正在使用此文件，请等处理结束后删除"));}
        let n=tx.execute("DELETE FROM agent_files WHERE id=?1 AND scope=?2",params![id,scope]).map_err(|_|data_store::failure())?;
tx.commit().map_err(|_|data_store::failure())?;Ok(n>0)
    }).await?;
    Ok(Json(json!({"removed":removed})))
}
pub fn routes() -> Router<ServerState> {
    Router::new()
        .route(
            "/api/v1/agent/files",
            get(list)
                .post(upload)
                .layer(DefaultBodyLimit::max(9 * 1024 * 1024)),
        )
        .route("/api/v1/agent/files/{id}", get(download).delete(remove))
}
