use crate::{
    analytics, config::Config, error::AppError, hub, intelligence, market, model, portfolio,
    review, screening, storage, workflows,
};
use axum::{
    Json, Router,
    extract::{DefaultBodyLimit, FromRef, Path, Query, Request, State},
    http::StatusCode,
    middleware::{self, Next},
    response::{IntoResponse, Response},
    routing::{get, post},
};
use serde::Deserialize;
use serde_json::{Value, json};
use std::{
    collections::HashMap,
    net::SocketAddr,
    path::PathBuf,
    sync::{Arc, RwLock},
    time::{Duration, Instant},
};
use tokio::sync::{Mutex, Semaphore};
use tower_http::services::ServeDir;

#[derive(Clone)]
pub(crate) struct AppState {
    pub(crate) config: Arc<Config>,
    pub(crate) runtime: Arc<RwLock<Runtime>>,
    cache: Arc<Mutex<HashMap<String, (Instant, Value)>>>,
    pub(crate) hub_cache: Arc<Mutex<HashMap<String, (Instant, Value)>>>,
    pub(crate) market_limit: Arc<Semaphore>,
    pub(crate) model_limit: Arc<Semaphore>,
    pub(crate) agent_limit: Arc<Semaphore>,
    watchlist_lock: Arc<Mutex<()>>,
    pub(crate) review_lock: Arc<Mutex<()>>,
    pub(crate) batch_limit: Arc<Semaphore>,
    port: u16,
    pub(crate) webhook: Arc<crate::webhook::Runtime>,
    pub(crate) memory: Arc<crate::agent_memory::Embedder>,
}
impl AppState {
    pub(crate) fn invalidate_shared_caches(&self) {
        let mut runtime = self.runtime.write().unwrap_or_else(|e| e.into_inner());
        runtime.cache = Arc::new(Mutex::new(HashMap::new()));
        runtime.hub_cache = Arc::new(Mutex::new(HashMap::new()));
    }

    pub(crate) fn clear_local_caches(&mut self) {
        self.cache = Arc::new(Mutex::new(HashMap::new()));
        self.hub_cache = Arc::new(Mutex::new(HashMap::new()));
    }

    pub(crate) fn current(&self) -> Self {
        let mut state = self.clone();
        let runtime = self.runtime.read().unwrap_or_else(|e| e.into_inner());
        state.config = runtime.config.clone();
        state.cache = runtime.cache.clone();
        state.hub_cache = runtime.hub_cache.clone();
        state
    }
}
type Cache = Arc<Mutex<HashMap<String, (Instant, Value)>>>;
pub(crate) struct Runtime {
    pub(crate) config: Arc<Config>,
    pub(crate) cache: Cache,
    pub(crate) hub_cache: Cache,
}
#[derive(Clone)]
pub(crate) struct ServerState(AppState);
impl FromRef<ServerState> for AppState {
    fn from_ref(root: &ServerState) -> Self {
        let mut state = root.0.clone();
        let runtime = root.0.runtime.read().unwrap_or_else(|e| e.into_inner());
        state.config = runtime.config.clone();
        state.cache = runtime.cache.clone();
        state.hub_cache = runtime.hub_cache.clone();
        state
    }
}

async fn boundary(State(state): State<AppState>, request: Request, next: Next) -> Response {
    if request
        .headers()
        .get("sec-fetch-site")
        .and_then(|v| v.to_str().ok())
        == Some("cross-site")
    {
        return AppError::new(
            StatusCode::FORBIDDEN,
            "cross_site_denied",
            "不接受跨站资源请求",
        )
        .into_response();
    }
    let host = request
        .headers()
        .get("host")
        .and_then(|v| v.to_str().ok())
        .unwrap_or("");
    let allowed = [
        format!("127.0.0.1:{}", state.port),
        format!("localhost:{}", state.port),
        format!("[::1]:{}", state.port),
    ];
    if !allowed.iter().any(|h| h == host) {
        return AppError::new(StatusCode::FORBIDDEN, "host_denied", "仅接受本机开发入口")
            .into_response();
    }
    if let Some(origin) = request.headers().get("origin")
        && origin.to_str().ok() != Some(format!("http://{host}").as_str())
    {
        return AppError::new(StatusCode::FORBIDDEN, "origin_denied", "不接受跨站请求")
            .into_response();
    }
    let mut response = next.run(request).await;
    response
        .headers_mut()
        .insert("x-content-type-options", "nosniff".parse().unwrap());
    response
        .headers_mut()
        .insert("referrer-policy", "no-referrer".parse().unwrap());
    response
        .headers_mut()
        .insert("cache-control", "no-store".parse().unwrap());
    response
}

async fn status(State(state): State<AppState>) -> Json<Value> {
    let model_ready = if state.config.model_provider == "api" {
        state.config.model_key.is_some() || state.config.is_local_model_base()
    } else {
        crate::model_gateway::executable(&state.config.model_provider).is_some()
    };
    Json(json!({
        "app_name": "SparkData Studio",
        "version": env!("CARGO_PKG_VERSION"),
        "mode": "local_research",
        "market": {
            "configured": state.config.market_key.is_some(),
            "mode": if state.config.market_key.is_some() { "authenticated" } else { "public_preview" },
            "source": "online_sparkdata",
            "scope": "market_data_only"
        },
        "model": {
            "configured": model_ready,
            "name": state.config.model_label(),
            "provider": state.config.provider_label()
        },
        "memory": state.memory.status(),
        "trading_enabled": false,
        "embedded_web": crate::embedded_web::has_embedded_assets(),
        "template_version": "six-dimensions-v0.2"
    }))
}

async fn catalog_summary(State(state): State<AppState>) -> Json<Value> {
    Json(crate::agent_skills::refresh_live_catalog(&state).await)
}

fn default_watchlist() -> Value {
    json!({"items":[{"symbol":"XSHG:600519","name":"贵州茅台"},{"symbol":"XSHE:300750","name":"宁德时代"},{"symbol":"XSHE:002594","name":"比亚迪"}]})
}

async fn watchlist(State(state): State<AppState>) -> Result<Json<Value>, AppError> {
    let path = state.config.data_dir.join("watchlist.json");
    if path.exists() {
        Ok(Json(storage::read_json(&path)?))
    } else {
        Ok(Json(default_watchlist()))
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Watchlist {
    items: Vec<WatchItem>,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct WatchItem {
    symbol: String,
    name: String,
}

async fn put_watchlist(
    State(state): State<AppState>,
    Json(body): Json<Watchlist>,
) -> Result<Json<Value>, AppError> {
    if body.items.is_empty() || body.items.len() > 30 {
        return Err(AppError::bad("invalid_watchlist", "自选需要1至30只标的"));
    }
    let mut seen = std::collections::BTreeSet::new();
    let mut rows = Vec::new();
    for item in body.items {
        if !analytics::valid_symbol(&item.symbol)
            || item.name.trim().is_empty()
            || item.name.chars().count() > 40
            || !seen.insert(item.symbol.clone())
        {
            return Err(AppError::bad(
                "invalid_watchlist",
                "标的代码、名称无效或存在重复",
            ));
        }
        rows.push(json!({"symbol":item.symbol,"name":item.name.trim()}));
    }
    let value = json!({"items":rows});
    let _guard = state.watchlist_lock.lock().await;
    storage::write_json(&state.config.data_dir.join("watchlist.json"), &value)?;
    Ok(Json(value))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct AnalysisQuery {
    pub(crate) symbol: String,
    #[serde(default = "raw")]
    pub(crate) adjustment: String,
    #[serde(default)]
    pub(crate) refresh: bool,
}
fn raw() -> String {
    "raw".into()
}

async fn analysis(
    State(state): State<AppState>,
    Query(query): Query<AnalysisQuery>,
) -> Result<Json<Value>, AppError> {
    Ok(Json(load_analysis(&state, query).await?))
}

pub(crate) async fn load_analysis(
    state: &AppState,
    query: AnalysisQuery,
) -> Result<Value, AppError> {
    if !analytics::valid_symbol(&query.symbol)
        || !matches!(query.adjustment.as_str(), "raw" | "forward" | "backward")
    {
        return Err(AppError::bad(
            "invalid_query",
            "使用交易所限定标的和有效复权口径",
        ));
    }
    let key = format!("{}:{}", query.symbol, query.adjustment);
    if !query.refresh {
        let cache = state.cache.lock().await;
        if let Some((time, value)) = cache.get(&key)
            && time.elapsed() < Duration::from_secs(60)
        {
            let mut value = value.clone();
            value["cache_hit"] = json!(true);
            return Ok(value);
        }
    }
    let _permit = state
        .market_limit
        .clone()
        .try_acquire_owned()
        .map_err(|_| {
            AppError::new(
                StatusCode::TOO_MANY_REQUESTS,
                "busy",
                "行情任务繁忙，请稍后重试",
            )
        })?;
    let input = market::input(&state.config, &query.symbol, &query.adjustment).await?;
    let value = analytics::analyze(&input).map_err(|code| {
        AppError::new(
            StatusCode::BAD_GATEWAY,
            &code,
            "数据校验未通过，未生成误导性六维结果",
        )
    })?;
    let id = value["snapshot_id"].as_str().unwrap();
    storage::write_json(
        &state
            .config
            .data_dir
            .join("snapshots")
            .join(format!("{id}.json")),
        &value,
    )?;
    let mut cache = state.cache.lock().await;
    if cache.len() > 100 {
        cache.clear();
    }
    cache.insert(key, (Instant::now(), value.clone()));
    Ok(value)
}

async fn snapshots(State(state): State<AppState>) -> Result<Json<Value>, AppError> {
    Ok(Json(
        json!({"items":storage::list(&state.config.data_dir.join("snapshots"),true)?}),
    ))
}
async fn snapshot(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    if !storage::valid_id(&id) {
        return Err(AppError::bad("invalid_id", "无效快照ID"));
    }
    Ok(Json(storage::read_json(
        &state
            .config
            .data_dir
            .join("snapshots")
            .join(format!("{id}.json")),
    )?))
}
async fn reports(State(state): State<AppState>) -> Result<Json<Value>, AppError> {
    Ok(Json(
        json!({"items":storage::list(&state.config.data_dir.join("reports"),false)?}),
    ))
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct ResearchRequest {
    snapshot_id: String,
    question: String,
}

async fn research(
    State(state): State<AppState>,
    Json(request): Json<ResearchRequest>,
) -> Result<Json<Value>, AppError> {
    if !storage::valid_id(&request.snapshot_id)
        || request.question.trim().is_empty()
        || request.question.chars().count() > 1000
    {
        return Err(AppError::bad(
            "invalid_research",
            "请选择快照，并输入1至1000字问题",
        ));
    }
    let _permit = state.model_limit.clone().try_acquire_owned().map_err(|_| {
        AppError::new(
            StatusCode::TOO_MANY_REQUESTS,
            "model_busy",
            "已有研究正在运行，请等待完成",
        )
    })?;
    let snapshot = storage::read_json(
        &state
            .config
            .data_dir
            .join("snapshots")
            .join(format!("{}.json", request.snapshot_id)),
    )?;
    let report = model::research(&state.config, &snapshot, &request.question).await?;
    storage::write_json(
        &state
            .config
            .data_dir
            .join("reports")
            .join(format!("{}.json", report["id"].as_str().unwrap())),
        &report,
    )?;
    Ok(Json(report))
}

fn spawn_browser_delayed(url: String) {
    tokio::spawn(async move {
        tokio::time::sleep(Duration::from_millis(650)).await;
        #[cfg(target_os = "windows")]
        {
            let _ = std::process::Command::new("cmd")
                .args(["/C", "start", "", &url])
                .spawn();
        }
        #[cfg(target_os = "macos")]
        {
            let _ = std::process::Command::new("open").arg(&url).spawn();
        }
        #[cfg(all(unix, not(target_os = "macos")))]
        {
            let _ = std::process::Command::new("xdg-open").arg(&url).spawn();
        }
    });
}

pub async fn serve(
    config: Config,
    address: SocketAddr,
    web_root: Option<PathBuf>,
    open_browser: bool,
) -> Result<(), String> {
    let allow_container = std::env::var("SPARKDATA_ALLOW_CONTAINER_BIND")
        .map(|v| v == "1" || v.eq_ignore_ascii_case("true"))
        .unwrap_or(false);
    if !(address.ip().is_loopback() || (allow_container && address.ip().is_unspecified())) {
        return Err("SparkData Studio only supports loopback binding".into());
    }
    let webhook = crate::webhook::Runtime::new(&config.config_dir)?;
    let config = Arc::new(config);
    let cache = Arc::new(Mutex::new(HashMap::new()));
    let hub_cache = Arc::new(Mutex::new(HashMap::new()));
    let runtime = Arc::new(RwLock::new(Runtime {
        config: config.clone(),
        cache: cache.clone(),
        hub_cache: hub_cache.clone(),
    }));
    let state = ServerState(AppState {
        config,
        runtime,
        cache,
        hub_cache,
        market_limit: Arc::new(Semaphore::new(4)),
        model_limit: Arc::new(Semaphore::new(1)),
        agent_limit: Arc::new(Semaphore::new(1)),
        watchlist_lock: Arc::new(Mutex::new(())),
        review_lock: Arc::new(Mutex::new(())),
        batch_limit: Arc::new(Semaphore::new(1)),
        port: address.port(),
        webhook,
        memory: crate::agent_memory::Embedder::new(),
    });
    let worker_state = state.0.clone();
    let base_router = Router::new()
        .merge(crate::studio_api::routes())
        .merge(crate::settings::routes())
        .merge(crate::watch::routes())
        .merge(crate::webhook::routes())
        .merge(crate::watch_news::routes())
        .merge(crate::agent::routes())
        .merge(crate::data_gateway::routes())
        .merge(crate::research_jobs::routes())
        .merge(crate::research_inputs::routes())
        .merge(hub::routes())
        .merge(crate::limit_up::routes())
        .merge(crate::board_review::routes())
        .merge(intelligence::routes())
        .merge(workflows::routes())
        .merge(crate::screening_research::routes())
        .merge(crate::agent_files::routes())
        .merge(portfolio::routes())
        .merge(screening::routes())
        .merge(review::routes())
        .merge(crate::review_studio::routes())
        .route("/api/v1/status", get(status))
        .route("/api/v1/catalog/summary", get(catalog_summary))
        .route("/api/v1/watchlist", get(watchlist).put(put_watchlist))
        .route("/api/v1/analysis", get(analysis))
        .route("/api/v1/snapshots", get(snapshots))
        .route("/api/v1/snapshots/{id}", get(snapshot))
        .route("/api/v1/reports", get(reports))
        .route("/api/v1/research", post(research))
        .route(
            "/api/{*path}",
            get(|| async { AppError::new(StatusCode::NOT_FOUND, "not_found", "接口不存在") }),
        );

    let (router_with_web, web_mode_label) = match web_root {
        Some(dir) if dir.join("index.html").is_file() => {
            let label = format!("external directory ({})", dir.display());
            (
                base_router
                    .fallback_service(ServeDir::new(dir).append_index_html_on_directories(true)),
                label,
            )
        }
        _ if crate::embedded_web::has_embedded_assets() => {
            let label = format!(
                "embedded single-binary ({} files)",
                crate::embedded_web::embedded_asset_count()
            );
            (
                base_router.fallback(crate::embedded_web::serve_embedded),
                label,
            )
        }
        other => {
            let fallback_dir = other.unwrap_or_else(|| PathBuf::from("apps/flutter/build/web"));
            let label = format!("directory ({})", fallback_dir.display());
            (
                base_router.fallback_service(
                    ServeDir::new(fallback_dir).append_index_html_on_directories(true),
                ),
                label,
            )
        }
    };

    let app = router_with_web
        .layer(DefaultBodyLimit::max(256 * 1024))
        .layer(middleware::from_fn_with_state(state.clone(), boundary))
        .with_state(state);
    let listener = tokio::net::TcpListener::bind(address)
        .await
        .map_err(|_| "cannot bind local server")?;
    let _worker_guard = crate::research_jobs::start(worker_state.clone()).await?;
    crate::agent::start(worker_state.clone()).await?;
    // 启动内置 A 股 15:15 盘后自动孵化调度器（本机幂等运行，严禁任何实盘连接）。
    crate::studio_scheduler::start(worker_state.clone());
    // 旧版盘中监控后台任务默认关闭，仅在显式开启兼容开关时运行。
    if std::env::var("SPARKDATA_ENABLE_LEGACY_WATCH").is_ok_and(|v| v == "1") {
        crate::board_review::start(worker_state.clone());
        crate::watch::start(worker_state);
    }
    let listen_url = format!("http://{address}");
    println!(
        "SparkData Studio v{} listening at {listen_url} [UI: {web_mode_label}]",
        env!("CARGO_PKG_VERSION")
    );
    let suppress_browser = std::env::var("SPARKDATA_NO_BROWSER")
        .map(|v| v == "1" || v.eq_ignore_ascii_case("true"))
        .unwrap_or(false);
    if open_browser && !suppress_browser {
        spawn_browser_delayed(listen_url);
    }
    axum::serve(listener, app)
        .with_graceful_shutdown(async {
            let _ = tokio::signal::ctrl_c().await;
        })
        .await
        .map_err(|_| "server failed".into())
}

/// 自选写入沿用同一锁，避免助手覆盖用户刚修改的列表。
pub(crate) async fn agent_watchlist(state: &AppState) -> Result<Value, AppError> {
    watchlist(State(state.clone())).await.map(|Json(v)| v)
}
pub(crate) async fn agent_update_watchlist(
    state: &AppState,
    symbol: &str,
    name: &str,
    add: bool,
) -> Result<Value, AppError> {
    if !analytics::valid_symbol(symbol) || name.is_empty() || name.chars().count() > 40 {
        return Err(AppError::bad("invalid_watchlist", "股票身份无效"));
    }
    let _guard = state.watchlist_lock.lock().await;
    let mut value = agent_watchlist(state).await?;
    let rows = value["items"]
        .as_array_mut()
        .ok_or_else(|| AppError::bad("invalid_watchlist", "自选文件损坏，请检查"))?;
    if add {
        if !rows.iter().any(|r| r["symbol"] == symbol) {
            if rows.len() >= 30 {
                return Err(AppError::bad("watchlist_full", "自选最多30只"));
            }
            rows.push(json!({"symbol":symbol,"name":name}));
        }
    } else {
        if rows.len() == 1 && rows[0]["symbol"] == symbol {
            return Err(AppError::bad("watchlist_empty", "请至少保留一只自选"));
        }
        rows.retain(|r| r["symbol"] != symbol);
    }
    storage::write_json(&state.config.data_dir.join("watchlist.json"), &value)?;
    Ok(value)
}
