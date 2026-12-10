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
    collections::{HashMap, HashSet},
    net::SocketAddr,
    path::PathBuf,
    sync::{
        Arc, RwLock,
        atomic::{AtomicBool, AtomicU64, Ordering},
    },
    time::{Duration, Instant},
};
use tokio::sync::{Mutex, Notify, Semaphore};
use tower_http::services::ServeDir;

pub type WindowFocusHook = Arc<dyn Fn() + Send + Sync>;

/// 前后台生命周期、活跃前端会话租约与外部 API 调度冻结控制器（支持原生 WebView 窗体与系统浏览器双模式无缝对接）。
#[derive(Clone)]
pub struct LifecycleController {
    pub shutdown_notify: Arc<Notify>,
    pub api_frozen: Arc<AtomicBool>,
    pub active_clients: Arc<std::sync::Mutex<HashSet<String>>>,
    pub auto_exit_on_close: bool,
    pub allow_process_exit: bool,
    pub grace_generation: Arc<AtomicU64>,
    pub ever_connected: Arc<AtomicBool>,
    pub window_focus_hook: Arc<std::sync::Mutex<Option<WindowFocusHook>>>,
}

impl LifecycleController {
    pub fn new(auto_exit_on_close: bool) -> Self {
        Self {
            shutdown_notify: Arc::new(Notify::new()),
            api_frozen: Arc::new(AtomicBool::new(false)),
            active_clients: Arc::new(std::sync::Mutex::new(HashSet::new())),
            auto_exit_on_close,
            allow_process_exit: !cfg!(test),
            grace_generation: Arc::new(AtomicU64::new(0)),
            ever_connected: Arc::new(AtomicBool::new(false)),
            window_focus_hook: Arc::new(std::sync::Mutex::new(None)),
        }
    }

    #[allow(dead_code)]
    pub fn set_window_focus_hook(&self, hook: WindowFocusHook) {
        if let Ok(mut guard) = self.window_focus_hook.lock() {
            *guard = Some(hook);
        }
    }

    pub fn has_window_focus_hook(&self) -> bool {
        self.window_focus_hook
            .lock()
            .map(|g| g.is_some())
            .unwrap_or(false)
    }

    /// 取消关停宽限计时、解冻外部 API 调度，并在注册了原生窗口置顶钩子时将其前置激活。
    pub fn trigger_window_focus(&self) -> bool {
        self.grace_generation.fetch_add(1, Ordering::SeqCst);
        self.api_frozen.store(false, Ordering::SeqCst);
        let hook = self.window_focus_hook.lock().ok().and_then(|g| g.clone());
        if let Some(cb) = hook {
            cb();
            true
        } else {
            false
        }
    }

    pub fn is_api_frozen(&self) -> bool {
        self.api_frozen.load(Ordering::SeqCst)
    }

    pub fn active_client_count(&self) -> usize {
        self.active_clients
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .len()
    }

    pub fn current_grace_generation(&self) -> u64 {
        self.grace_generation.load(Ordering::SeqCst)
    }

    pub fn register_client(&self, client_id: &str) -> usize {
        self.ever_connected.store(true, Ordering::SeqCst);
        self.grace_generation.fetch_add(1, Ordering::SeqCst);
        self.api_frozen.store(false, Ordering::SeqCst);
        let mut set = self
            .active_clients
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        set.insert(client_id.to_owned());
        set.len()
    }

    /// 移除离开的客户端；当活跃客户端数由 `>0` 归 `0` 时立即冻结后台 API 调度，并在开启随窗自动退出时返回新宽限代次。
    pub fn unregister_client(&self, client_id: &str) -> (usize, bool, Option<u64>) {
        let mut set = self
            .active_clients
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let existed = set.remove(client_id);
        let remaining = set.len();
        drop(set);
        if existed && remaining == 0 {
            self.api_frozen.store(true, Ordering::SeqCst);
            let next_gen = self.grace_generation.fetch_add(1, Ordering::SeqCst) + 1;
            let schedule_grace = if self.auto_exit_on_close {
                Some(next_gen)
            } else {
                None
            };
            (0, true, schedule_grace)
        } else {
            (remaining, false, None)
        }
    }
}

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
    pub(crate) port: u16,
    pub(crate) webhook: Arc<crate::webhook::Runtime>,
    pub(crate) memory: Arc<crate::agent_memory::Embedder>,
    pub(crate) lifecycle: LifecycleController,
    pub(crate) research_progress: Arc<std::sync::Mutex<HashMap<String, Value>>>,
}
impl AppState {
    pub(crate) fn is_api_frozen(&self) -> bool {
        self.lifecycle.is_api_frozen()
    }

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

/// 严格校验待移交系统浏览器的 HTTP(S) URL，拒绝控制字符、空白字符、引号与非 HTTP(S) 协议，阻断命令行注入风险。
pub(crate) fn validate_safe_external_http_url(url: &str) -> Option<String> {
    let trimmed = url.trim();
    if trimmed.is_empty()
        || trimmed.len() > 2048
        || trimmed
            .chars()
            .any(|c| c.is_control() || c.is_whitespace() || matches!(c, '"' | '\'' | '`'))
    {
        return None;
    }
    let parsed = reqwest::Url::parse(trimmed).ok()?;
    if !matches!(parsed.scheme(), "http" | "https") || parsed.host_str().is_none() {
        return None;
    }
    Some(parsed.to_string())
}

pub(crate) fn open_system_browser_now(url: &str) {
    let Some(safe_url) = validate_safe_external_http_url(url) else {
        return;
    };
    #[cfg(target_os = "windows")]
    {
        // 直接调用 Win32 原生协议处理器，绕过 cmd.exe 以彻底消除 `&` 查询参数截断与 Shell 元字符命令注入（CWE-78）
        let _ = std::process::Command::new("rundll32.exe")
            .args(["url.dll,FileProtocolHandler", &safe_url])
            .spawn();
    }
    #[cfg(target_os = "macos")]
    {
        let _ = std::process::Command::new("open").arg(&safe_url).spawn();
    }
    #[cfg(all(unix, not(target_os = "macos")))]
    {
        let _ = std::process::Command::new("xdg-open")
            .arg(&safe_url)
            .spawn();
    }
}

fn spawn_browser_delayed(url: String) {
    tokio::spawn(async move {
        tokio::time::sleep(Duration::from_millis(650)).await;
        open_system_browser_now(&url);
    });
}

/// 启动绑定前 900ms 快速探测本机同端口是否已有运行中的 SparkData Studio 实例；若已运行则唤醒置顶之。
pub(crate) async fn try_focus_existing_instance(port: u16, open_browser: bool) -> bool {
    let Ok(client) = reqwest::Client::builder()
        .no_proxy()
        .redirect(reqwest::redirect::Policy::none())
        .timeout(Duration::from_millis(900))
        .build()
    else {
        return false;
    };
    let host_hdr = format!("127.0.0.1:{port}");
    let status_url = format!("http://{host_hdr}/api/v1/status");
    let Ok(resp) = client
        .get(&status_url)
        .header("Host", &host_hdr)
        .send()
        .await
    else {
        return false;
    };
    if !resp.status().is_success() {
        return false;
    }
    let Ok(body) = resp.json::<Value>().await else {
        return false;
    };
    if body["app_name"].as_str() != Some("SparkData Studio") {
        return false;
    }
    let focus_url = format!("http://{host_hdr}/api/v2/system/focus");
    let _ = client
        .post(&focus_url)
        .header("Host", &host_hdr)
        .json(&json!({}))
        .send()
        .await;
    if open_browser {
        open_system_browser_now(&format!("http://{host_hdr}"));
        tokio::time::sleep(Duration::from_millis(120)).await;
    }
    println!(
        "SparkData Studio is already running at http://{host_hdr}; activated existing instance."
    );
    true
}

pub async fn serve(
    config: Config,
    address: SocketAddr,
    web_root: Option<PathBuf>,
    open_browser: bool,
) -> Result<(), String> {
    serve_with_lifecycle(config, address, web_root, open_browser, None).await
}

pub async fn serve_with_lifecycle(
    config: Config,
    address: SocketAddr,
    web_root: Option<PathBuf>,
    open_browser: bool,
    custom_lifecycle: Option<LifecycleController>,
) -> Result<(), String> {
    let allow_container = std::env::var("SPARKDATA_ALLOW_CONTAINER_BIND")
        .map(|v| v == "1" || v.eq_ignore_ascii_case("true"))
        .unwrap_or(false);
    if !(address.ip().is_loopback() || (allow_container && address.ip().is_unspecified())) {
        return Err("SparkData Studio only supports loopback binding".into());
    }
    let suppress_browser = std::env::var("SPARKDATA_NO_BROWSER")
        .map(|v| v == "1" || v.eq_ignore_ascii_case("true"))
        .unwrap_or(false);
    let no_auto_exit = std::env::var("SPARKDATA_NO_AUTO_EXIT")
        .map(|v| v == "1" || v.eq_ignore_ascii_case("true"))
        .unwrap_or(false);
    let has_custom_window = custom_lifecycle
        .as_ref()
        .is_some_and(|lc| lc.has_window_focus_hook());
    let interactive_desktop = (open_browser && !suppress_browser) || has_custom_window;

    // 桌面交互启动时先探测单实例：若已有本机实例在线，直接唤醒旧实例并安静返回 Ok(())，彻底避免端口占用报错
    if interactive_desktop
        && address.ip().is_loopback()
        && try_focus_existing_instance(address.port(), open_browser && !suppress_browser).await
    {
        return Ok(());
    }

    let auto_exit_on_close = open_browser && !suppress_browser && !no_auto_exit;
    let lifecycle =
        custom_lifecycle.unwrap_or_else(|| LifecycleController::new(auto_exit_on_close));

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
        lifecycle,
        research_progress: Arc::new(std::sync::Mutex::new(HashMap::new())),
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
        crate::watch::start(worker_state.clone());
    }
    let listen_url = format!("http://{address}");
    println!(
        "SparkData Studio v{} listening at {listen_url} [UI: {web_mode_label}]",
        env!("CARGO_PKG_VERSION")
    );
    if open_browser && !suppress_browser {
        spawn_browser_delayed(listen_url);
    }
    // 浏览器模式下若冷启动 120 秒内始终无任何前端会话接入，自动安全退出防止孤儿后台常驻
    if worker_state.lifecycle.auto_exit_on_close {
        let cold_state = worker_state.clone();
        tokio::spawn(async move {
            tokio::time::sleep(Duration::from_secs(120)).await;
            let never_joined = !cold_state.lifecycle.ever_connected.load(Ordering::SeqCst);
            let empty_now = cold_state
                .lifecycle
                .active_clients
                .lock()
                .map(|s| s.is_empty())
                .unwrap_or(false);
            if never_joined && empty_now {
                cold_state
                    .lifecycle
                    .api_frozen
                    .store(true, Ordering::SeqCst);
                crate::studio_api::prepare_graceful_shutdown(&cold_state).await;
                cold_state.lifecycle.shutdown_notify.notify_waiters();
            }
        });
    }
    let shutdown_notify = worker_state.lifecycle.shutdown_notify.clone();
    let shutdown_worker = worker_state.clone();
    axum::serve(listener, app)
        .with_graceful_shutdown(async move {
            tokio::select! {
                _ = tokio::signal::ctrl_c() => {}
                _ = shutdown_notify.notified() => {}
            }
            shutdown_worker
                .lifecycle
                .api_frozen
                .store(true, Ordering::SeqCst);
            crate::studio_api::prepare_graceful_shutdown(&shutdown_worker).await;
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

#[cfg(test)]
mod browser_url_tests {
    use super::validate_safe_external_http_url;

    #[test]
    fn browser_url_validator_blocks_non_http_and_injection_chars_while_keeping_query_ampersands() {
        assert_eq!(
            validate_safe_external_http_url("https://spark-data.cn/plans?tier=pro&from=studio")
                .as_deref(),
            Some("https://spark-data.cn/plans?tier=pro&from=studio")
        );
        assert!(validate_safe_external_http_url("http://127.0.0.1:8787").is_some());
        assert!(validate_safe_external_http_url("file:///C:/Windows/System32/calc.exe").is_none());
        assert!(validate_safe_external_http_url("javascript:alert(1)").is_none());
        assert!(validate_safe_external_http_url("cmd /c calc.exe").is_none());
        assert!(validate_safe_external_http_url("https://example.com/?a=\"&calc").is_none());
        assert!(validate_safe_external_http_url("https://example.com/\r\ncalc").is_none());
    }
}
