use crate::{
    config::Config,
    data_store::{self, Store},
    error::AppError,
    server::{AppState, ServerState},
};
use axum::{
    Json, Router,
    extract::State,
    http::StatusCode,
    routing::{get, post},
};
use chrono::Utc;
use rusqlite::{OptionalExtension, params};
use serde_json::{Value, json};
use std::{
    collections::HashMap,
    future::Future,
    path::Path,
    sync::{Arc, Mutex, Weak},
};
use tokio::sync::{Mutex as AsyncMutex, Semaphore};

pub struct Runtime {
    pub store: Arc<Store>,
    gates: Mutex<HashMap<String, Weak<AsyncMutex<()>>>>,
    /// 记录公开快照弱 ETag，配合 If-None-Match 在 304 Not Modified 时零额度续期。
    etags: Mutex<HashMap<String, (String, Value)>>,
    permits: Semaphore,
    interactive_permits: Semaphore,
}
impl Runtime {
    pub fn open(root: &Path) -> Result<Arc<Self>, String> {
        Ok(Arc::new(Self {
            store: Store::open(root)?,
            gates: Mutex::new(HashMap::new()),
            etags: Mutex::new(HashMap::new()),
            permits: Semaphore::new(4),
            interactive_permits: Semaphore::new(2),
        }))
    }
    fn gate(&self, key: String) -> Arc<AsyncMutex<()>> {
        let mut gates = self.gates.lock().unwrap_or_else(|e| e.into_inner());
        if gates.len() > 1024 {
            gates.retain(|_, v| v.strong_count() > 0);
        }
        if let Some(g) = gates.get(&key).and_then(Weak::upgrade) {
            return g;
        }
        let g = Arc::new(AsyncMutex::new(()));
        gates.insert(key, Arc::downgrade(&g));
        g
    }
}
pub fn scope(config: &Config) -> String {
    let auth_scope = if config.market_auth.has_auth() {
        config.market_auth.cache_scope_token()
    } else {
        config.market_key.clone().unwrap_or_default()
    };
    data_store::hash(format!("{}:{}", config.market_base, auth_scope).as_bytes())
}

/// 清理当前认证作用域（及匿名预览作用域）下的全部本地市场缓存与失败冷却表，
/// 确保用户登录、401 重登、买完订阅或升级配额后立即续跑不被旧缓存或 15s~60s failures 冷却阻断。
pub async fn clear_scope_cache(config: &Config) {
    let sc = scope(config);
    let anon_sc = data_store::hash(format!("{}:", config.market_base).as_bytes());
    if let Ok(mut guard) = config.data_runtime.etags.lock() {
        guard.clear();
    }
    let _ = config
        .data_runtime
        .store
        .run(move |db| {
            let _ = db.execute("DELETE FROM cache WHERE scope=?1", [&sc]);
            let _ = db.execute("DELETE FROM failures WHERE scope=?1", [&sc]);
            if anon_sc != sc {
                let _ = db.execute("DELETE FROM failures WHERE scope=?1", [&anon_sc]);
            }
            Ok(())
        })
        .await;
}
pub fn contracts() -> Vec<Value> {
    serde_json::from_str(include_str!("../../../resources/data-contracts.json"))
        .expect("checked contracts")
}
pub fn is_public_path(path: &str) -> bool {
    path == "/v1/public/instruments"
        || path == "/v1/public/klines/daily"
        || path == "/v1/catalog/modules"
        || path == "/v1/catalog/operations"
        || path.starts_with("/v1/catalog/operations/")
        || path == "/v1/billing/pricing"
}

fn contract(path: &str, body: &Value) -> Value {
    let id = if path == "/v1/public/instruments" {
        Some("identity")
    } else if path == "/v1/public/klines/daily" {
        Some("bars")
    } else if path.starts_with("/v1/catalog/") {
        Some("other")
    } else if path.starts_with("/v1/instruments") {
        Some("identity")
    } else if path.ends_with("/quotes/latest") {
        Some("quotes")
    } else if path.ends_with("/bars") {
        Some("bars")
    } else if path == "/v1/content/items/query" {
        Some("news")
    } else {
        None
    };
    let op = path
        .strip_prefix("/v1/data/operations/")
        .unwrap_or(body["operation"].as_str().unwrap_or(""));
    contracts()
        .into_iter()
        .find(|c| {
            id.is_some_and(|id| c["id"] == id)
                || c["operations"]
                    .as_array()
                    .is_some_and(|a| a.iter().any(|v| v == op))
        })
        .unwrap_or_else(|| contracts().pop().unwrap())
}
/// 通用提取专题接口返回载荷中的记录行数组（递归匹配 `rows` / 顶层对象数组，不硬编码内部嵌套路径名）。
pub(crate) fn extract_rows(raw: &Value) -> Option<&Vec<Value>> {
    fn walk(node: &Value, depth: usize) -> Option<&Vec<Value>> {
        if depth > 7 {
            return None;
        }
        let obj = node.as_object()?;
        if let Some(arr) = obj.get("rows").and_then(Value::as_array) {
            return Some(arr);
        }
        if let Some(data) = obj.get("data")
            && let Some(found) = walk(data, depth + 1)
        {
            return Some(found);
        }
        for (k, v) in obj {
            if k == "meta" || k == "local_data" || k == "local_scope" {
                continue;
            }
            if v.is_object()
                && let Some(found) = walk(v, depth + 1)
            {
                return Some(found);
            }
        }
        None
    }
    walk(raw, 0)
}

/// 通用提取专题接口返回载荷中的总条数（`attributes.queryfound` 或 `total`）。
#[allow(dead_code)]
pub(crate) fn extract_total(raw: &Value) -> Option<u64> {
    fn parse_u64(v: &Value) -> Option<u64> {
        v.as_u64()
            .or_else(|| v.as_str().and_then(|s| s.parse::<u64>().ok()))
    }
    fn walk(node: &Value, depth: usize) -> Option<u64> {
        if depth > 7 {
            return None;
        }
        let obj = node.as_object()?;
        if let Some(attrs) = obj.get("attributes").and_then(Value::as_object)
            && let Some(v) = attrs.get("queryfound").and_then(parse_u64)
        {
            return Some(v);
        }
        if let Some(v) = obj.get("queryfound").and_then(parse_u64) {
            return Some(v);
        }
        for (k, v) in obj {
            if k == "meta" || k == "local_data" || k == "local_scope" {
                continue;
            }
            if v.is_object()
                && let Some(found) = walk(v, depth + 1)
            {
                return Some(found);
            }
        }
        None
    }
    walk(raw, 0)
}

/// 递归检测专题接口载荷内是否存在显式 `"success": false` 失败标志。
#[allow(dead_code)]
pub(crate) fn has_failure_flag(raw: &Value) -> bool {
    fn walk(node: &Value, depth: usize) -> bool {
        if depth > 7 {
            return false;
        }
        let Some(obj) = node.as_object() else {
            return false;
        };
        if obj.get("success") == Some(&Value::Bool(false)) {
            return true;
        }
        for (k, v) in obj {
            if k == "meta" || k == "local_data" || k == "local_scope" {
                continue;
            }
            if v.is_object() && walk(v, depth + 1) {
                return true;
            }
        }
        false
    }
    walk(raw, 0)
}

pub fn coverage(path: &str, query: &[(&str, String)], raw: &Value) -> Result<Value, AppError> {
    let Some(rows) = raw["data"].as_array() else {
        return Ok(
            json!({"status":"not_assessed","observed_rows":extract_rows(raw).map(Vec::len)}),
        );
    };
    if path != "/v1/market-data/quotes/latest" && path != "/v1/market-data/bars" {
        return Ok(json!({"status":"page_only","observed_rows":rows.len()}));
    }
    let symbols = query
        .iter()
        .find(|(k, _)| *k == "symbols")
        .map(|(_, s)| s.split(',').collect::<std::collections::BTreeSet<_>>())
        .unwrap_or_default();
    let mut seen = std::collections::BTreeSet::new();
    let mut bar_keys = std::collections::BTreeSet::new();
    let mut times = vec![];
    let parse_bound = |name: &str| {
        query
            .iter()
            .find(|(k, _)| *k == name)
            .and_then(|(_, s)| chrono::DateTime::parse_from_rfc3339(s).ok())
    };
    let (start, end) = (parse_bound("start"), parse_bound("end"));
    for row in rows {
        let symbol = row["instrument_id"]
            .as_str()
            .ok_or_else(|| AppError::unavailable("identity_mismatch", "行情缺少证券身份"))?;
        if !symbols.contains(symbol) {
            return Err(AppError::unavailable(
                "identity_mismatch",
                "行情包含未请求的证券",
            ));
        }
        if path.ends_with("/quotes/latest") && !seen.insert(symbol) {
            return Err(AppError::unavailable(
                "quote_duplicate",
                "同一证券返回了重复报价",
            ));
        }
        if path.ends_with("/bars") {
            seen.insert(symbol);
            let time = row["event_time"]
                .as_str()
                .and_then(|s| chrono::DateTime::parse_from_rfc3339(s).ok())
                .ok_or_else(|| AppError::unavailable("bar_time_invalid", "日线缺少有效时间"))?;
            if start.is_some_and(|s| time < s) || end.is_some_and(|e| time >= e) {
                return Err(AppError::unavailable(
                    "bar_range_invalid",
                    "日线超出请求的日期范围",
                ));
            }
            if !bar_keys.insert((symbol, time.timestamp())) {
                return Err(AppError::unavailable("bar_duplicate", "日线存在重复日期"));
            }
            times.push(time);
        }
    }
    times.sort();
    let missing: Vec<_> = symbols.difference(&seen).copied().collect();
    Ok(
        json!({"status":if path.ends_with("/bars"){"observed_only"}else if missing.is_empty(){"received_requested_rows"}else{"partial"},"requested_count":symbols.len(),"received_count":seen.len(),"missing_symbols":missing,"observed_rows":rows.len(),"observed_start":times.first().map(|t|t.to_rfc3339()),"observed_end":times.last().map(|t|t.to_rfc3339()),"notice":"收到记录不等于价格有效；日线尚未用完整交易日历证明无缺口。"}),
    )
}
pub struct FetchFailure {
    pub error: AppError,
    pub retry_after: i64,
    pub request_id: Option<String>,
}
impl From<AppError> for FetchFailure {
    fn from(error: AppError) -> Self {
        Self {
            error,
            retry_after: 0,
            request_id: None,
        }
    }
}
fn stamp(mut value: Value, dataset: &str, hit: bool, created: i64, expires: i64) -> Value {
    value["local_data"] = json!({"dataset_id":dataset,"cache_hit":hit,"acquired_at":chrono::DateTime::from_timestamp_millis(created).map(|d|d.to_rfc3339()),"expires_at":chrono::DateTime::from_timestamp_millis(expires).map(|d|d.to_rfc3339()),"coverage":value.get("local_scope").cloned().unwrap_or(json!({"status":"not_assessed"})),"pit":"unverified"});
    let acquisition = json!({"dataset_id":dataset,"acquired_at":value["local_data"]["acquired_at"],"coverage":value["local_data"]["coverage"]});
    // 采集时间沿用首次成功取数时点，命中方式不进入事实指纹。
    if let Some(meta) = value.get_mut("meta").and_then(Value::as_object_mut) {
        meta.insert("app_acquisition".into(), acquisition);
    }
    value
}
/// 相同请求只执行一次，等待者复用已校验结果；失败也短暂合并，避免超时后并发重付费。
pub async fn load<F, Fut>(
    config: &Config,
    dataset: &str,
    key: &str,
    ttl: i64,
    fetch: F,
) -> Result<Value, AppError>
where
    F: FnOnce() -> Fut,
    Fut: Future<Output = Result<Value, FetchFailure>>,
{
    let scope = scope(config);
    let key = data_store::hash(key.as_bytes());
    let dataset = dataset.to_owned();
    let gate = config.data_runtime.gate(format!("{scope}:{key}"));
    let _gate = gate.lock().await;
    let min_created = config.refresh_after;
    let (s, k, d) = (scope.clone(), key.clone(), dataset.clone());
    let market_base_for_err = config.market_base.clone();
    let cached=config.data_runtime.store.run(move|db|{
        let row:Option<(String,String,i64,i64)>=db.query_row("SELECT body,digest,created,expires FROM cache WHERE scope=?1 AND key=?2 AND expires>?3 AND created>=?4",params![s,k,Utc::now().timestamp_millis(),min_created],|r|Ok((r.get(0)?,r.get(1)?,r.get(2)?,r.get(3)?))).optional().map_err(|_|data_store::failure())?;
        if let Some((body,digest,created,expires))=row{
            if data_store::hash(body.as_bytes())!=digest{return Err(AppError::unavailable("cache_corrupt","本机缓存校验失败，请检查资料状态"));}
            let value=data_store::decode(&body)?;
            db.execute("INSERT INTO observations(scope,dataset,cache_hits) VALUES(?1,?2,1) ON CONFLICT(scope,dataset) DO UPDATE SET cache_hits=cache_hits+1",params![s,d]).map_err(|_|data_store::failure())?;
            return Ok(Some((value,created,expires)));
        }
        let now_ms = Utc::now().timestamp_millis();
        let failed:Option<(String,u16,i64)>=db.query_row("SELECT code,status,until FROM failures WHERE scope=?1 AND key IN (?2,'*') AND until>?3 ORDER BY until DESC LIMIT 1",params![s,k,now_ms],|r|Ok((r.get(0)?,r.get(1)?,r.get(2)?))).optional().map_err(|_|data_store::failure())?;
        if let Some((code,status,until))=failed{
            let mut err = AppError::new(StatusCode::from_u16(status).unwrap_or(StatusCode::BAD_GATEWAY),&code,"数据源刚才未完成或正在限流，请稍后再试；已有资料保留");
            if status == 429 && matches!(code.as_str(), "market_http_429" | "rate_limited" | "free_quota_exceeded" | "free_pool_suspended") {
                let remain_secs = ((until - now_ms) / 1000).max(1);
                let reason = if code == "market_http_429" { "rate_limited" } else { code.as_str() };
                err = err.with_upgrade_prompt(crate::market_auth::build_upgrade_prompt(
                    reason,
                    &market_base_for_err,
                    None,
                    Some(remain_secs),
                    None,
                ));
            }
            return Err(err);
        }
        Ok(None)
    }).await?;
    if let Some((value, created, expires)) = cached {
        return Ok(stamp(value, &dataset, true, created, expires));
    }
    let permits = if matches!(dataset.as_str(), "quotes" | "identity" | "ranks") {
        &config.data_runtime.interactive_permits
    } else {
        &config.data_runtime.permits
    };
    let _permit = permits.acquire().await.map_err(|_| data_store::failure())?;
    match fetch().await {
        Ok(value) => {
            if !value.is_object() {
                return Err(AppError::unavailable(
                    "market_schema_invalid",
                    "数据源返回格式不符合约定",
                ));
            }
            let body = value.to_string();
            if body.len() > 8 * 1024 * 1024 {
                return Err(AppError::unavailable(
                    "response_too_large",
                    "资料超过单次大小限制",
                ));
            }
            let created = Utc::now().timestamp_millis();
            let expires = created + ttl.clamp(1, 3600) * 1000;
            let digest = data_store::hash(body.as_bytes());
            let receipt = value["local_scope"].to_string();
            let request_id = value["meta"]["request_id"].as_str().map(str::to_owned);
            let rows = value["data"]
                .as_array()
                .map(Vec::len)
                .or_else(|| extract_rows(&value).map(Vec::len));
            let (s, k, d) = (scope.clone(), key.clone(), dataset.clone());
            config.data_runtime.store.run(move|db|{
                let tx=db.transaction().map_err(|_|data_store::failure())?;
                tx.execute("INSERT OR REPLACE INTO cache(scope,key,dataset,body,digest,expires,created,bytes) VALUES(?1,?2,?3,?4,?5,?6,?7,?8)",params![s,k,d,body,digest,expires,created,body.len() as i64]).map_err(|_|data_store::failure())?;
                tx.execute("DELETE FROM failures WHERE scope=?1 AND key=?2",params![s,k]).map_err(|_|data_store::failure())?;
                tx.execute("INSERT INTO observations(scope,dataset,network_calls,last_status,last_success,request_id,rows,receipt) VALUES(?1,?2,1,?7,?3,?4,?5,?6) ON CONFLICT(scope,dataset) DO UPDATE SET network_calls=network_calls+1,last_status=excluded.last_status,last_success=excluded.last_success,last_error=NULL,request_id=excluded.request_id,rows=excluded.rows,receipt=excluded.receipt",params![s,d,Utc::now().to_rfc3339(),request_id,rows.map(|n|n as i64),receipt,if rows==Some(0){"empty"}else{"available"}]).map_err(|_|data_store::failure())?;
                loop {let (count,size):(i64,i64)=tx.query_row("SELECT count(*),COALESCE(sum(bytes),0) FROM cache",[],|r|Ok((r.get(0)?,r.get(1)?))).map_err(|_|data_store::failure())?;if count<=512&&size<=64*1024*1024{break;}tx.execute("DELETE FROM cache WHERE rowid=(SELECT rowid FROM cache ORDER BY created LIMIT 1)",[]).map_err(|_|data_store::failure())?;}
                tx.execute("DELETE FROM failures WHERE until<?1",[created]).map_err(|_|data_store::failure())?;
                tx.commit().map_err(|_|data_store::failure())?;Ok(())
            }).await?;
            Ok(stamp(value, &dataset, false, created, expires))
        }
        Err(failure) => {
            let (s, k, d) = (scope, key, dataset);
            let code = failure.error.code.clone();
            let status = failure.error.status.as_u16();
            // 需引导用户交互处理的非 429 权益/鉴权提示（401 重登、403 未订阅/白名单外、400 批量上限）
            // 不写入 failures 冷却表，确保用户买完或重登后秒级续跑零阻塞。
            let skip_failure_cooldown = failure.error.upgrade_prompt.is_some() && status != 429;
            let delay = if status == 429 {
                failure.retry_after.clamp(1, 31_536_000)
            } else {
                15
            };
            let rid = failure.request_id;
            config.data_runtime.store.run(move|db|{
                let tx=db.transaction().map_err(|_|data_store::failure())?;
                if !skip_failure_cooldown {
                    tx.execute("INSERT OR REPLACE INTO failures(scope,key,until,code,status) VALUES(?1,?2,?3,?4,?5)",params![s,if status==429{"*"}else{&k},Utc::now().timestamp_millis()+delay*1000,code,status]).map_err(|_|data_store::failure())?;
                }
                tx.execute("INSERT INTO observations(scope,dataset,network_calls,errors,last_status,last_error,request_id) VALUES(?1,?2,1,1,'error',?3,?4) ON CONFLICT(scope,dataset) DO UPDATE SET network_calls=network_calls+1,errors=errors+1,last_status='error',last_error=excluded.last_error,request_id=excluded.request_id",params![s,d,code,rid]).map_err(|_|data_store::failure())?;
                tx.commit().map_err(|_|data_store::failure())?;Ok(())
            }).await?;
            Err(failure.error)
        }
    }
}
// 客户端断开或阶段超时时，已发出的取数仍收尾并保存结果，防止下一位等待者重复回源。
pub async fn request(
    config: &Config,
    path: &str,
    query: &[(&str, String)],
    body: Option<Value>,
) -> Result<Value, AppError> {
    let config = config.clone();
    let path = path.to_owned();
    let query: Vec<(String, String)> = query
        .iter()
        .map(|(k, v)| (k.to_string(), v.clone()))
        .collect();
    tokio::spawn(async move {
        let query: Vec<(&str, String)> =
            query.iter().map(|(k, v)| (k.as_str(), v.clone())).collect();
        request_inner(&config, &path, &query, body).await
    })
    .await
    .map_err(|_| AppError::unavailable("market_task_failed", "取数任务未完成，请稍后核对"))?
}
async fn request_inner(
    config: &Config,
    path: &str,
    query: &[(&str, String)],
    body: Option<Value>,
) -> Result<Value, AppError> {
    let public_route = is_public_path(path);
    let resolved_auth = if public_route {
        None
    } else {
        let Some(auth) = config.resolve_market_bearer().await? else {
            return Err(AppError::new(
                StatusCode::UNAUTHORIZED,
                "market_key_missing",
                "当前为免登公开预览模式；请一键登录 SparkData 免费账号（¥0）解锁全市场直查",
            )
            .with_upgrade_prompt(crate::market_auth::build_upgrade_prompt(
                "market_key_missing",
                &config.market_base,
                None,
                None,
                None,
            )));
        };
        Some(auth)
    };
    if !(public_route
        || path.starts_with("/v1/instruments")
        || path.starts_with("/v1/market-data/")
        || path.starts_with("/v1/data/operations/")
        || path == "/v1/content/items/query")
    {
        return Err(AppError::bad("market_path_denied", "不支持此数据入口"));
    }
    let contract = contract(path, body.as_ref().unwrap_or(&Value::Null));
    let dataset = if path.starts_with("/v1/catalog/") {
        "catalog"
    } else if path.starts_with("/v1/public/") {
        "public_preview"
    } else {
        contract["id"].as_str().unwrap()
    };
    let ttl = if path.starts_with("/v1/catalog/") {
        600
    } else if path.starts_with("/v1/public/") {
        300
    } else {
        contract["ttl_seconds"].as_i64().unwrap()
    };
    let key_id = json!({
        "version": 1,
        "path": path,
        "query": query.iter().map(|(k, v)| (*k, v)).collect::<std::collections::BTreeMap<_, _>>(),
        "body": body
    })
    .to_string();
    let etag_key = key_id.clone();
    load(config, dataset, &key_id, ttl, || async {
        let cached_etag = if public_route && body.is_none() {
            config
                .data_runtime
                .etags
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .get(&etag_key)
                .cloned()
        } else {
            None
        };
        let build_req = |bearer: Option<&str>| {
            let mut req = if let Some(body) = &body {
                config
                    .market_client
                    .post(format!("{}{path}", config.market_base))
                    .json(body)
            } else {
                config
                    .market_client
                    .get(format!("{}{path}", config.market_base))
                    .query(query)
            };
            if let Some(tok) = bearer {
                req = req.bearer_auth(tok);
            }
            if let Some((ref tag, _)) = cached_etag {
                req = req.header("if-none-match", tag);
            }
            req
        };
        let (mut active_token, is_oauth) = match &resolved_auth {
            Some((tok, oauth)) => (Some(tok.clone()), *oauth),
            None => (None, false),
        };
        let mut response = build_req(active_token.as_deref())
            .send()
            .await
            .map_err(|_| {
                FetchFailure::from(AppError::unavailable(
                    "market_connection_failed",
                    "线上取数未确认完成；没有自动重试，请稍后核对",
                ))
            })?;
        if response.status() == StatusCode::UNAUTHORIZED
            && is_oauth
            && let Some(old_tok) = active_token.clone()
        {
            let fresh = config
                .market_auth
                .force_refresh_after_401(&config.market_client, &config.market_base, &old_tok)
                .await
                .map_err(FetchFailure::from)?;
            active_token = Some(fresh);
            response = build_req(active_token.as_deref())
                .send()
                .await
                .map_err(|_| {
                    FetchFailure::from(AppError::unavailable(
                        "market_connection_failed",
                        "刷新官网授权后重试取数失败，请稍后核对",
                    ))
                })?;
        }
        let status = response.status();
        if status == StatusCode::NOT_MODIFIED
            && let Some((_, mut cached)) = cached_etag
        {
            cached["local_scope"] = coverage(path, query, &cached)?;
            return Ok(cached);
        }
        let response_etag = response
            .headers()
            .get("etag")
            .and_then(|v| v.to_str().ok())
            .map(str::to_owned);
        let retry_after = response
            .headers()
            .get("retry-after")
            .and_then(|s| s.to_str().ok())
            .and_then(|s| {
                s.parse::<i64>().ok().or_else(|| {
                    chrono::DateTime::parse_from_rfc2822(s)
                        .ok()
                        .map(|d| d.timestamp() - Utc::now().timestamp())
                })
            })
            .unwrap_or(30);
        let mut raw = match crate::market::bounded_json(response, 8 * 1024 * 1024).await {
            Ok(v) => v,
            Err(e) if status.is_success() => return Err(e.into()),
            Err(_) => Value::Null,
        };
        if !status.is_success() {
            let err = classify_market_http_error(
                status,
                &raw,
                retry_after,
                &config.market_base,
                is_oauth,
            );
            return Err(FetchFailure {
                error: err,
                retry_after,
                request_id: raw["meta"]["request_id"].as_str().map(str::to_owned),
            });
        }
        if let Some(op) = path.strip_prefix("/v1/data/operations/") {
            if raw["data"]["operation"] != op {
                return Err(
                    AppError::unavailable("operation_mismatch", "返回资料与请求不一致").into(),
                );
            }
            crate::sparkdata_v1_wire::validate_operation_rows(&raw)?;
        } else if path.starts_with("/v1/instruments/") {
            if raw["data"]["instrument_id"] != path.trim_start_matches("/v1/instruments/") {
                return Err(AppError::unavailable("identity_mismatch", "标的身份不一致").into());
            }
        } else if !public_route && !raw["data"].is_array() {
            return Err(
                AppError::unavailable("market_schema_invalid", "市场资料不是约定的列表").into(),
            );
        }
        if let Some(tag) = response_etag {
            let mut guard = config
                .data_runtime
                .etags
                .lock()
                .unwrap_or_else(|e| e.into_inner());
            if guard.len() > 256 {
                guard.clear();
            }
            guard.insert(etag_key.clone(), (tag, raw.clone()));
        }
        raw["local_scope"] = coverage(path, query, &raw)?;
        Ok(raw)
    })
    .await
}
pub async fn overview(config: &Config) -> Result<Value, AppError> {
    let scope = scope(config);
    let catalog = contracts();
    let configured = config.has_market_auth();
    config.data_runtime.store.run(move|db|{
        let mut items=vec![];
        for mut item in catalog{
            let obs:Option<Value>=db.query_row("SELECT network_calls,cache_hits,errors,last_status,last_success,last_error,request_id,rows,receipt FROM observations WHERE scope=?1 AND dataset=?2",params![scope,item["id"].as_str()],|r|Ok(json!({"network_calls":r.get::<_,i64>(0)?,"cache_hits":r.get::<_,i64>(1)?,"errors":r.get::<_,i64>(2)?,"last_status":r.get::<_,Option<String>>(3)?,"last_success":r.get::<_,Option<String>>(4)?,"last_error":r.get::<_,Option<String>>(5)?,"request_id":r.get::<_,Option<String>>(6)?,"observed_rows":r.get::<_,Option<i64>>(7)?,"last_scope":r.get::<_,Option<String>>(8)?.and_then(|s|serde_json::from_str::<Value>(&s).ok())}))).optional().map_err(|_|data_store::failure())?;
            item["observation"]=obs.unwrap_or(json!({"last_status":"not_checked","network_calls":0,"cache_hits":0,"errors":0}));item["coverage_status"]=json!("not_assessed");item["pit_status"]=json!("unverified");items.push(item);
        }
        let(count,bytes):(i64,i64)=db.query_row("SELECT count(*),COALESCE(sum(bytes),0) FROM cache WHERE scope=?1",[scope],|r|Ok((r.get(0)?,r.get(1)?))).map_err(|_|data_store::failure())?;
        Ok(json!({"configured":configured,"items":items,"cache":{"entries":count,"bytes":bytes,"max_bytes":64*1024*1024,"max_entries":512},"generated_at":Utc::now().to_rfc3339(),"notice":"状态仅反映本机实际请求；缓存命中不等于资料完整或当前仍有权限。"}))
    }).await
}
async fn get_overview(State(state): State<AppState>) -> Result<Json<Value>, AppError> {
    overview(&state.config).await.map(Json)
}
pub fn routes() -> Router<ServerState> {
    Router::new()
        .route("/api/v1/data-runtime", get(get_overview))
        .route("/api/v1/data-runtime/cache/clear", post(clear_cache))
        .route("/api/v1/data-runtime/backup", post(backup))
}

// Shell验收驱动：只调用合成传输替身，不访问网络，不向服务端开放写缓存接口。
#[allow(dead_code)]
pub async fn probe(config: Config, input: Value) -> Result<Value, AppError> {
    use std::sync::atomic::{AtomicUsize, Ordering};
    let config = Arc::new(config);
    let calls = Arc::new(AtomicUsize::new(0));
    let mut tasks = tokio::task::JoinSet::new();
    let started = std::time::Instant::now();
    for _ in 0..input["parallel"].as_u64().unwrap_or(1).clamp(1, 32) {
        let config = config.clone();
        let input = input.clone();
        let calls = calls.clone();
        tasks.spawn(async move {
            load(
                &config,
                "quotes",
                input["key"].as_str().unwrap_or("test"),
                input["ttl"].as_i64().unwrap_or(10),
                || async {
                    calls.fetch_add(1, Ordering::SeqCst);
                    tokio::time::sleep(std::time::Duration::from_millis(
                        input["delay_ms"].as_u64().unwrap_or(0).min(500),
                    ))
                    .await;
                    if let Some(status) = input["fail_status"].as_u64() {
                        return Err(FetchFailure {
                            error: AppError::new(
                                StatusCode::from_u16(status as u16)
                                    .unwrap_or(StatusCode::BAD_GATEWAY),
                                "synthetic_failure",
                                "合成失败",
                            ),
                            retry_after: input["retry_after"].as_i64().unwrap_or(2),
                            request_id: None,
                        });
                    }
                    Ok(input["body"].clone())
                },
            )
            .await
        });
    }
    let mut results = vec![];
    while let Some(r) = tasks.join_next().await {
        results.push(match r.map_err(|_| data_store::failure())? {
            Ok(v) => json!({"ok":true,"value":v}),
            Err(e) => json!({"ok":false,"code":e.code}),
        });
    }
    Ok(
        json!({"network_calls":calls.load(Ordering::SeqCst),"elapsed_micros":started.elapsed().as_micros(),"results":results}),
    )
}

async fn clear_cache(State(state): State<AppState>) -> Result<Json<Value>, AppError> {
    let scope = scope(&state.config);
    let result = state
        .config
        .data_runtime
        .store
        .run(move |db| {
            let removed = db
                .execute("DELETE FROM cache WHERE scope=?1", [&scope])
                .map_err(|_| data_store::failure())?;
            let _ = db.execute("DELETE FROM failures WHERE scope=?1", [&scope]);
            Ok(Json(json!({
                "removed": removed,
                "notice": "已清理本机市场缓存与冷却记录，报告、凭证和账本保持不变。"
            })))
        })
        .await?;
    state.invalidate_shared_caches();
    Ok(result)
}
async fn backup(State(state): State<AppState>) -> Result<Json<Value>, AppError> {
    let dir = state.config.data_dir.join("runtime-backups");
    crate::config::private_dir(&dir).map_err(|_| data_store::failure())?;
    let path = dir.join(format!("runtime-{}.sqlite3", uuid::Uuid::new_v4().simple()));
    let mut options = std::fs::OpenOptions::new();
    options.create_new(true).write(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    options.open(&path).map_err(|_| data_store::failure())?;
    let file_name = path
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("runtime.sqlite3")
        .to_owned();
    state.config.data_runtime.store.run(move|db|{db.execute("VACUUM INTO ?1",[path.to_string_lossy().into_owned()]).map_err(|_|data_store::failure())?;Ok(Json(json!({"path":format!("runtime-backups/{file_name}"),"scope":"cache_jobs_watch_and_agent","notice":"已备份本机缓存、研究任务、盯盘记录、助手对话和本机记忆。API 密钥与 Webhook 凭据不在此备份中；报告、资料凭证和私人账本需另行备份。"})))}).await
}

pub(crate) fn classify_market_http_error(
    status: StatusCode,
    raw: &Value,
    retry_after: i64,
    market_base: &str,
    is_oauth: bool,
) -> AppError {
    let problem_code = raw["code"].as_str().unwrap_or("");
    let raw_mod = raw["module"]
        .as_str()
        .map(str::trim)
        .filter(|s| !s.is_empty());
    if problem_code == "feature_not_purchased" || problem_code == "module_not_subscribed" {
        let mod_label = raw_mod.and_then(crate::catalog_sync::module_name_zh);
        let plans_url = crate::market_auth::build_plans_url_for_module(market_base, raw_mod);
        let msg = match mod_label {
            Some(name) => {
                format!("当前账号未开通「{name}」数据模块，请在 {plans_url} 查看对应模块权限")
            }
            None => format!("当前账号未开通该数据模块，请在 {plans_url} 查看对应模块权限"),
        };
        AppError::new(StatusCode::FORBIDDEN, "market_feature_not_purchased", &msg)
            .with_upgrade_prompt(crate::market_auth::build_upgrade_prompt(
                "module_not_subscribed",
                market_base,
                raw_mod,
                None,
                None,
            ))
    } else if problem_code == "not_in_free_pool" {
        let msg = "该标的不在免 Key 公开预览白名单内；请前往 https://spark-data.cn/auth?mode=signup 或一键登录免费账号解锁全市场直查";
        AppError::new(StatusCode::FORBIDDEN, "not_in_free_pool", msg).with_upgrade_prompt(
            crate::market_auth::build_upgrade_prompt(
                "not_in_free_pool",
                market_base,
                None,
                None,
                None,
            ),
        )
    } else if problem_code == "free_quota_exceeded" || problem_code == "free_pool_suspended" {
        let msg = format!(
            "当前匿名公开预览额度已达上限，请等待 {retry_after} 秒后再试，或免费登录 SparkData 账号切换为账号级配额"
        );
        AppError::new(StatusCode::TOO_MANY_REQUESTS, "free_quota_exceeded", &msg)
            .with_upgrade_prompt(crate::market_auth::build_upgrade_prompt(
                "free_quota_exceeded",
                market_base,
                None,
                Some(retry_after),
                None,
            ))
    } else if problem_code == "rate_limited" || status == StatusCode::TOO_MANY_REQUESTS {
        let msg = format!(
            "当前触发请求频率上限，请至少等待 {retry_after} 秒后再试，或前往官网升级更高频率档位"
        );
        AppError::new(StatusCode::TOO_MANY_REQUESTS, "market_http_429", &msg).with_upgrade_prompt(
            crate::market_auth::build_upgrade_prompt(
                "rate_limited",
                market_base,
                None,
                Some(retry_after),
                None,
            ),
        )
    } else if problem_code == "batch_too_large" {
        let msg = raw["detail"]
            .as_str()
            .unwrap_or("单批请求的标的数超出当前账号档位上限，请缩减标的数或升级配额档位");
        AppError::new(StatusCode::BAD_REQUEST, "batch_too_large", msg).with_upgrade_prompt(
            crate::market_auth::build_upgrade_prompt(
                "batch_too_large",
                market_base,
                None,
                None,
                None,
            ),
        )
    } else if status == StatusCode::UNAUTHORIZED {
        if is_oauth {
            crate::market_auth::oauth_reauth_error(market_base, None)
        } else {
            AppError::new(
                StatusCode::UNAUTHORIZED,
                "market_http_401",
                "API Key 无效、已过期或已吊销，请在设置页更新密钥或改用官网一键登录",
            )
            .with_upgrade_prompt(crate::market_auth::build_upgrade_prompt(
                "oauth_reauth_required",
                market_base,
                None,
                None,
                Some("当前 API Key 无效、已过期或已吊销，可点击下方按钮改用官网 OAuth 一键登录，或在设置页更新密钥。"),
            ))
        }
    } else if status == StatusCode::FORBIDDEN {
        AppError::new(
            StatusCode::FORBIDDEN,
            "market_http_403",
            "当前账号暂无该接口访问权限，请检查模块订阅状态",
        )
        .with_upgrade_prompt(crate::market_auth::build_upgrade_prompt(
            "module_not_subscribed",
            market_base,
            raw_mod,
            None,
            None,
        ))
    } else if status == StatusCode::BAD_REQUEST {
        AppError::new(
            StatusCode::BAD_REQUEST,
            "market_http_400",
            raw["detail"]
                .as_str()
                .unwrap_or("请求参数不符合接口契约，请检查标的代码与日期格式"),
        )
    } else {
        AppError::new(
            StatusCode::BAD_GATEWAY,
            &format!("market_http_{}", status.as_u16()),
            "市场资料暂未取得，请稍后重试或查看资料状态",
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn public_path_allows_catalog_and_pricing_endpoints() {
        assert!(is_public_path("/v1/catalog/modules"));
        assert!(is_public_path("/v1/catalog/operations"));
        assert!(is_public_path("/v1/catalog/operations/AShareTickQuote"));
        assert!(is_public_path("/v1/billing/pricing"));
        assert!(!is_public_path("/v1/data/operations/FinancialStatement"));
    }

    #[test]
    fn error_mapper_guides_module_not_subscribed_and_signup_urls() {
        let base = "https://spark-data.cn";
        let mod_err = classify_market_http_error(
            StatusCode::FORBIDDEN,
            &json!({"code": "module_not_subscribed", "module": "financial"}),
            30,
            base,
            true,
        );
        assert_eq!(mod_err.code, "market_feature_not_purchased");
        assert!(mod_err.message.contains("财务与基本面"));
        assert!(
            mod_err
                .message
                .contains("https://spark-data.cn/plans?product=module:financial")
        );
        let prompt = mod_err.upgrade_prompt.expect("module upgrade prompt");
        assert_eq!(prompt["kind"], "subscribe_module");
        assert_eq!(prompt["missing_module"], "financial");
        assert_eq!(
            prompt["upgrade_url"],
            "https://spark-data.cn/plans?product=module:financial"
        );

        let free_err = classify_market_http_error(
            StatusCode::FORBIDDEN,
            &json!({"code": "not_in_free_pool"}),
            30,
            base,
            false,
        );
        assert_eq!(free_err.code, "not_in_free_pool");
        assert!(
            free_err
                .message
                .contains("https://spark-data.cn/auth?mode=signup")
        );
        let free_prompt = free_err.upgrade_prompt.expect("login upgrade prompt");
        assert_eq!(free_prompt["kind"], "login_required");
        assert_eq!(free_prompt["primary_action"], "oauth_login");

        let rate_err = classify_market_http_error(
            StatusCode::TOO_MANY_REQUESTS,
            &json!({"code": "rate_limited"}),
            25,
            base,
            true,
        );
        assert_eq!(rate_err.code, "market_http_429");
        let rate_prompt = rate_err.upgrade_prompt.expect("rate upgrade prompt");
        assert_eq!(rate_prompt["kind"], "upgrade_quota");
        assert_eq!(rate_prompt["retry_after_secs"], 25);
    }
}
