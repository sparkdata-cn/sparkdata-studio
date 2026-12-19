use crate::{config::Config, error::AppError};
use axum::{
    Json, Router,
    extract::{DefaultBodyLimit, FromRef, Request, State},
    http::{HeaderMap, HeaderValue, StatusCode, Uri, header},
    middleware::{self, Next},
    response::{IntoResponse, Response},
    routing::get,
};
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
use uuid::Uuid;

pub type WindowFocusHook = Arc<dyn Fn() + Send + Sync>;
pub type WindowModeHook = Arc<dyn Fn(bool) + Send + Sync>;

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
    pub window_mode_hook: Arc<std::sync::Mutex<Option<WindowModeHook>>>,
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
            window_mode_hook: Arc::new(std::sync::Mutex::new(None)),
        }
    }

    #[allow(dead_code)]
    pub fn set_window_focus_hook(&self, hook: WindowFocusHook) {
        if let Ok(mut guard) = self.window_focus_hook.lock() {
            *guard = Some(hook);
        }
    }

    #[allow(dead_code)]
    pub fn set_window_mode_hook(&self, hook: WindowModeHook) {
        if let Ok(mut guard) = self.window_mode_hook.lock() {
            *guard = Some(hook);
        }
    }

    pub fn trigger_window_mode(&self, fullscreen: bool) -> bool {
        let hook = self.window_mode_hook.lock().ok().and_then(|g| g.clone());
        if let Some(cb) = hook {
            cb(fullscreen);
            true
        } else {
            false
        }
    }

    pub fn has_window_mode_hook(&self) -> bool {
        self.window_mode_hook
            .lock()
            .ok()
            .is_some_and(|g| g.is_some())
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

pub fn generate_session_token() -> String {
    format!("{}{}", Uuid::new_v4().simple(), Uuid::new_v4().simple())
}

fn constant_time_eq(a: &str, b: &str) -> bool {
    let ab = a.as_bytes();
    let bb = b.as_bytes();
    if ab.len() != bb.len() || ab.is_empty() {
        return false;
    }
    let mut diff = 0u8;
    for (x, y) in ab.iter().zip(bb.iter()) {
        diff |= x ^ y;
    }
    diff == 0
}

fn extract_query_token(query: Option<&str>) -> Option<String> {
    let q = query?;
    for pair in q.split('&') {
        if let Some((k, v)) = pair.split_once('=')
            && k == "token"
            && !v.is_empty()
        {
            return Some(v.to_owned());
        }
    }
    None
}

/// 校验本机 API 请求的进程会话令牌（放行单实例只读状态探针 `/api/v1/status` 与窗口唤醒 `/api/v2/system/focus`）。
pub fn verify_api_session_token(
    path: &str,
    query: Option<&str>,
    headers: &HeaderMap,
    expected: &str,
) -> bool {
    if !path.starts_with("/api/") {
        return true;
    }
    if matches!(path, "/api/v1/status" | "/api/v2/system/focus") {
        return true;
    }
    if let Some(hdr) = headers
        .get("x-studio-session")
        .and_then(|v| v.to_str().ok())
        && constant_time_eq(hdr.trim(), expected)
    {
        return true;
    }
    // EventSource 与 navigator.sendBeacon 无法附加自定义 Header，允许在租约专用端点通过 `?token=` 校验
    if matches!(
        path,
        "/api/v2/system/session-stream" | "/api/v2/system/client-leave"
    ) && let Some(q_tok) = extract_query_token(query)
    {
        return constant_time_eq(q_tok.trim(), expected);
    }
    false
}

#[derive(Clone)]
pub(crate) struct AppState {
    pub(crate) config: Arc<Config>,
    pub(crate) runtime: Arc<RwLock<Runtime>>,
    cache: Arc<Mutex<HashMap<String, (Instant, Value)>>>,
    pub(crate) hub_cache: Arc<Mutex<HashMap<String, (Instant, Value)>>>,
    #[allow(dead_code)]
    pub(crate) market_limit: Arc<Semaphore>,
    pub(crate) model_limit: Arc<Semaphore>,
    #[allow(dead_code)]
    pub(crate) batch_limit: Arc<Semaphore>,
    pub(crate) port: u16,
    pub(crate) webhook: Arc<crate::webhook::Runtime>,
    pub(crate) memory: Arc<crate::agent_memory::Embedder>,
    pub(crate) lifecycle: LifecycleController,
    pub(crate) research_progress: Arc<std::sync::Mutex<HashMap<String, Value>>>,
    pub(crate) session_token: Arc<String>,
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

    #[allow(dead_code)]
    pub(crate) fn clear_local_caches(&mut self) {
        self.cache = Arc::new(Mutex::new(HashMap::new()));
        self.hub_cache = Arc::new(Mutex::new(HashMap::new()));
    }

    #[allow(dead_code)]
    pub(crate) fn current(&self) -> Self {
        let mut state = self.clone();
        let runtime = self.runtime.read().unwrap_or_else(|e| e.into_inner());
        state.config = runtime.config.clone();
        state.cache = runtime.cache.clone();
        state.hub_cache = runtime.hub_cache.clone();
        state
    }

    #[cfg(test)]
    pub(crate) fn new_for_test(root: &std::path::Path) -> Self {
        let data_dir = root.join("data");
        let config_dir = root.join("config");
        let _ = crate::config::private_dir(&data_dir);
        let _ = crate::config::private_dir(&config_dir);
        let data_runtime =
            crate::data_gateway::Runtime::open(&data_dir).expect("open test data_runtime");
        let client = reqwest::Client::builder()
            .connect_timeout(Duration::from_millis(40))
            .timeout(Duration::from_millis(80))
            .build()
            .expect("build test client");
        let cfg = Config {
            refresh_after: 300,
            data_runtime,
            market_auth: crate::market_auth::MarketAuthRuntime::open(&config_dir, None, None),
            market_base: "http://127.0.0.1:1".into(),
            market_key: None,
            market_client: client.clone(),
            model_base: "http://127.0.0.1:1/v1".into(),
            model_name: "deepseek-reasoner".into(),
            model_key: None,
            model_client: client,
            data_dir,
            config_dir: config_dir.clone(),
            model_provider: "api".into(),
            codex_model: String::new(),
            workbuddy_model: String::new(),
            theme: "dark".into(),
            refresh_seconds: 60,
        };
        let webhook = crate::webhook::Runtime::new(&config_dir).expect("open test webhook");
        let config = Arc::new(cfg);
        let cache = Arc::new(Mutex::new(HashMap::new()));
        let hub_cache = Arc::new(Mutex::new(HashMap::new()));
        let runtime = Arc::new(RwLock::new(Runtime {
            config: config.clone(),
            cache: cache.clone(),
            hub_cache: hub_cache.clone(),
        }));
        Self {
            config,
            runtime,
            cache,
            hub_cache,
            market_limit: Arc::new(Semaphore::new(4)),
            model_limit: Arc::new(Semaphore::new(1)),
            batch_limit: Arc::new(Semaphore::new(1)),
            port: 18787,
            webhook,
            memory: crate::agent_memory::Embedder::new(),
            lifecycle: LifecycleController::new(false),
            research_progress: Arc::new(std::sync::Mutex::new(HashMap::new())),
            session_token: Arc::new(generate_session_token()),
        }
    }
}

type Cache = Arc<Mutex<HashMap<String, (Instant, Value)>>>;
pub(crate) struct Runtime {
    pub(crate) config: Arc<Config>,
    pub(crate) cache: Cache,
    pub(crate) hub_cache: Cache,
}

#[derive(Clone)]
pub(crate) struct ServerState(pub(crate) AppState);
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
    if !verify_api_session_token(
        request.uri().path(),
        request.uri().query(),
        request.headers(),
        &state.session_token,
    ) {
        return AppError::new(
            StatusCode::UNAUTHORIZED,
            "session_token_required",
            "本机工作台会话令牌缺失或已失效，请刷新页面后重试",
        )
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
        "secret_storage_mode": crate::secret_vault::storage_mode(),
        "secret_storage_label": crate::secret_vault::storage_label_zh(),
        "market": {
            "configured": state.config.has_market_auth(),
            "mode": if state.config.has_market_auth() { "authenticated" } else { "public_preview" },
            "auth_mode": state.config.market_auth.active_mode(),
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
    }))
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

pub(crate) fn open_system_browser_now(url: &str) -> bool {
    let Some(safe_url) = validate_safe_external_http_url(url) else {
        return false;
    };
    if cfg!(test)
        || std::env::var("SPARKDATA_SUPPRESS_EXTERNAL_BROWSER")
            .map(|v| v == "1" || v.eq_ignore_ascii_case("true"))
            .unwrap_or(false)
    {
        return false;
    }
    #[cfg(target_os = "windows")]
    {
        let _ = std::process::Command::new("rundll32.exe")
            .args(["url.dll,FileProtocolHandler", &safe_url])
            .spawn();
        true
    }
    #[cfg(target_os = "macos")]
    {
        let _ = std::process::Command::new("open").arg(&safe_url).spawn();
        true
    }
    #[cfg(all(unix, not(target_os = "macos")))]
    {
        let _ = std::process::Command::new("xdg-open")
            .arg(&safe_url)
            .spawn();
        true
    }
}

/// 优先以 Edge / Chrome 无框全屏 App 模式拉起本机工作台（无地址栏与标签页，25MB 单二进制即可获得全屏桌面仪式感）；
/// 若本机未安装对应浏览器，则自动平滑回退系统默认浏览器。
pub(crate) fn open_studio_app_fullscreen_now(url: &str) -> bool {
    let Some(safe_url) = validate_safe_external_http_url(url) else {
        return false;
    };
    if cfg!(test)
        || std::env::var("SPARKDATA_SUPPRESS_EXTERNAL_BROWSER")
            .map(|v| v == "1" || v.eq_ignore_ascii_case("true"))
            .unwrap_or(false)
    {
        return false;
    }
    let app_arg = format!("--app={safe_url}");
    #[cfg(target_os = "windows")]
    {
        let candidates = [
            r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
            r"C:\Program Files\Microsoft\Edge\Application\msedge.exe",
            r"C:\Program Files\Google\Chrome\Application\chrome.exe",
            r"C:\Program Files (x86)\Google\Chrome\Application\chrome.exe",
        ];
        for bin in candidates {
            if std::path::Path::new(bin).is_file()
                && std::process::Command::new(bin)
                    .args([&app_arg, "--start-fullscreen"])
                    .spawn()
                    .is_ok()
            {
                return true;
            }
        }
        return open_system_browser_now(&safe_url);
    }
    #[cfg(target_os = "macos")]
    {
        let candidates = [
            "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",
            "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
        ];
        for bin in candidates {
            if std::path::Path::new(bin).is_file()
                && std::process::Command::new(bin)
                    .args([&app_arg, "--start-fullscreen"])
                    .spawn()
                    .is_ok()
            {
                return true;
            }
        }
        return open_system_browser_now(&safe_url);
    }
    #[cfg(all(unix, not(target_os = "macos")))]
    {
        for bin in [
            "microsoft-edge",
            "google-chrome",
            "chromium",
            "chromium-browser",
        ] {
            if std::process::Command::new(bin)
                .args([&app_arg, "--start-fullscreen"])
                .spawn()
                .is_ok()
            {
                return true;
            }
        }
        open_system_browser_now(&safe_url)
    }
}

fn spawn_browser_delayed(url: String) {
    tokio::spawn(async move {
        tokio::time::sleep(Duration::from_millis(650)).await;
        open_studio_app_fullscreen_now(&url);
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
    };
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
        open_studio_app_fullscreen_now(&format!("http://{host_hdr}"));
        tokio::time::sleep(Duration::from_millis(120)).await;
    }
    println!(
        "SparkData Studio is already running at http://{host_hdr}; activated existing instance."
    );
    true
}

async fn serve_dir_offline_font_fallback(dir: PathBuf, tail: String) -> Response {
    let lower = tail.to_ascii_lowercase();
    let rel = if lower.contains("emoji") {
        "assets/assets/fonts/NotoEmoji.ttf"
    } else if lower.contains("mono") {
        "assets/assets/fonts/DejaVuSansMono.ttf"
    } else if lower.contains("symbol") {
        "assets/assets/fonts/DejaVuSans.ttf"
    } else {
        "assets/assets/fonts/NotoSansSC.ttf"
    };
    let candidate = dir.join(rel);
    let target = if candidate.is_file() {
        candidate
    } else {
        dir.join("assets/assets/fonts/NotoSansSC.ttf")
    };
    match tokio::fs::read(&target).await {
        Ok(bytes) => {
            let mut resp = (StatusCode::OK, bytes).into_response();
            resp.headers_mut()
                .insert(header::CONTENT_TYPE, HeaderValue::from_static("font/ttf"));
            resp
        }
        Err(_) => (StatusCode::NOT_FOUND, "local fallback font not found").into_response(),
    }
}

async fn serve_dir_index_with_token(
    dir: PathBuf,
    token: Arc<String>,
    native_window: bool,
) -> Response {
    let index_path = dir.join("index.html");
    match tokio::fs::read_to_string(&index_path).await {
        Ok(html) => {
            let injected = crate::embedded_web::inject_runtime_bootstrap_into_html(
                &html,
                &token,
                native_window,
            );
            let mut resp = (StatusCode::OK, injected).into_response();
            resp.headers_mut().insert(
                header::CONTENT_TYPE,
                HeaderValue::from_static("text/html; charset=utf-8"),
            );
            resp
        }
        Err(_) => (
            StatusCode::NOT_FOUND,
            "SparkData Studio Web index.html not found; build apps/flutter first",
        )
            .into_response(),
    }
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
    let session_token = Arc::new(generate_session_token());
    let state = ServerState(AppState {
        config,
        runtime,
        cache,
        hub_cache,
        market_limit: Arc::new(Semaphore::new(4)),
        model_limit: Arc::new(Semaphore::new(1)),
        batch_limit: Arc::new(Semaphore::new(1)),
        port: address.port(),
        webhook,
        memory: crate::agent_memory::Embedder::new(),
        lifecycle,
        research_progress: Arc::new(std::sync::Mutex::new(HashMap::new())),
        session_token: session_token.clone(),
    });
    let worker_state = state.0.clone();

    let base_router = Router::new()
        .merge(crate::studio_api::routes())
        .merge(crate::settings::routes())
        .merge(crate::data_gateway::routes())
        .route("/api/v1/status", get(status))
        .route(
            "/api/{*path}",
            get(|| async { AppError::new(StatusCode::NOT_FOUND, "not_found", "接口不存在") }),
        );

    let (router_with_web, web_mode_label) = match web_root {
        Some(dir) if dir.join("index.html").is_file() => {
            let label = format!("external directory ({})", dir.display());
            let dir_root = dir.clone();
            let dir_idx = dir.clone();
            let dir_font = dir.clone();
            let tok_root = session_token.clone();
            let tok_idx = session_token.clone();
            (
                base_router
                    .route(
                        "/",
                        get(move || {
                            serve_dir_index_with_token(
                                dir_root.clone(),
                                tok_root.clone(),
                                has_custom_window,
                            )
                        }),
                    )
                    .route(
                        "/index.html",
                        get(move || {
                            serve_dir_index_with_token(
                                dir_idx.clone(),
                                tok_idx.clone(),
                                has_custom_window,
                            )
                        }),
                    )
                    .route(
                        "/assets/fonts/offline-fallback/{*tail}",
                        get(
                            move |axum::extract::Path(tail): axum::extract::Path<String>| {
                                serve_dir_offline_font_fallback(dir_font.clone(), tail)
                            },
                        ),
                    )
                    .fallback_service(ServeDir::new(dir).append_index_html_on_directories(true)),
                label,
            )
        }
        _ if crate::embedded_web::has_embedded_assets() => {
            let label = format!(
                "embedded single-binary ({} files)",
                crate::embedded_web::embedded_asset_count()
            );
            let tok_emb = session_token.clone();
            (
                base_router.fallback(move |headers: HeaderMap, uri: Uri| {
                    let tok = tok_emb.clone();
                    async move {
                        crate::embedded_web::serve_embedded_with_token(
                            headers,
                            uri,
                            &tok,
                            has_custom_window,
                        )
                        .await
                    }
                }),
                label,
            )
        }
        other => {
            let fallback_dir = other.unwrap_or_else(|| PathBuf::from("apps/flutter/build/web"));
            let label = format!("directory ({})", fallback_dir.display());
            let dir_root = fallback_dir.clone();
            let dir_idx = fallback_dir.clone();
            let dir_font = fallback_dir.clone();
            let tok_root = session_token.clone();
            let tok_idx = session_token.clone();
            (
                base_router
                    .route(
                        "/",
                        get(move || {
                            serve_dir_index_with_token(
                                dir_root.clone(),
                                tok_root.clone(),
                                has_custom_window,
                            )
                        }),
                    )
                    .route(
                        "/index.html",
                        get(move || {
                            serve_dir_index_with_token(
                                dir_idx.clone(),
                                tok_idx.clone(),
                                has_custom_window,
                            )
                        }),
                    )
                    .route(
                        "/assets/fonts/offline-fallback/{*tail}",
                        get(
                            move |axum::extract::Path(tail): axum::extract::Path<String>| {
                                serve_dir_offline_font_fallback(dir_font.clone(), tail)
                            },
                        ),
                    )
                    .fallback_service(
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
    // 仅运行 A 股 15:15 盘后自动孵化调度器（本机幂等运行，严禁任何实盘连接与无意义 500ms 空轮询）。
    crate::studio_scheduler::start(worker_state.clone());
    let listen_url = format!("http://{address}");
    println!(
        "SparkData Studio v{} listening at {listen_url} [UI: {web_mode_label}]",
        env!("CARGO_PKG_VERSION")
    );
    if open_browser && !suppress_browser {
        spawn_browser_delayed(listen_url);
    }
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

#[cfg(test)]
mod server_security_tests {
    use super::{
        generate_session_token, validate_safe_external_http_url, verify_api_session_token,
    };
    use axum::http::{HeaderMap, HeaderValue};

    #[test]
    fn browser_url_validator_blocks_non_http_and_injection_chars_while_keeping_query_ampersands() {
        assert_eq!(
            validate_safe_external_http_url(
                "https://spark-data.cn/plans?from=studio&module=financial"
            )
            .as_deref(),
            Some("https://spark-data.cn/plans?from=studio&module=financial")
        );
        assert!(validate_safe_external_http_url("http://127.0.0.1:8787").is_some());
        assert!(validate_safe_external_http_url("file:///C:/Windows/System32/calc.exe").is_none());
        assert!(validate_safe_external_http_url("javascript:alert(1)").is_none());
        assert!(validate_safe_external_http_url("cmd /c calc.exe").is_none());
        assert!(validate_safe_external_http_url("https://example.com/?a=\"&calc").is_none());
        assert!(validate_safe_external_http_url("https://example.com/\r\ncalc").is_none());
    }

    #[test]
    fn session_token_guard_blocks_unauthenticated_local_api_calls() {
        let tok = generate_session_token();
        assert_eq!(tok.len(), 64);
        let empty = HeaderMap::new();
        assert!(verify_api_session_token("/index.html", None, &empty, &tok));
        assert!(verify_api_session_token(
            "/api/v1/status",
            None,
            &empty,
            &tok
        ));
        assert!(verify_api_session_token(
            "/api/v2/system/focus",
            None,
            &empty,
            &tok
        ));
        assert!(!verify_api_session_token(
            "/api/v2/bootstrap",
            None,
            &empty,
            &tok
        ));
        assert!(!verify_api_session_token(
            "/api/v2/system/shutdown",
            None,
            &empty,
            &tok
        ));
        assert!(!verify_api_session_token(
            "/api/v1/settings",
            None,
            &empty,
            &tok
        ));

        let mut valid_hdr = HeaderMap::new();
        valid_hdr.insert("x-studio-session", HeaderValue::from_str(&tok).unwrap());
        assert!(verify_api_session_token(
            "/api/v2/bootstrap",
            None,
            &valid_hdr,
            &tok
        ));
        assert!(verify_api_session_token(
            "/api/v2/system/shutdown",
            None,
            &valid_hdr,
            &tok
        ));

        // SSE / Beacon 专用端点允许 query token，其余敏感 API 严禁走 query token
        let q = format!("client_id=abc&token={tok}");
        assert!(verify_api_session_token(
            "/api/v2/system/session-stream",
            Some(&q),
            &empty,
            &tok
        ));
        assert!(!verify_api_session_token(
            "/api/v2/system/shutdown",
            Some(&q),
            &empty,
            &tok
        ));
    }
}
