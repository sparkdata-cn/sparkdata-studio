#![cfg(feature = "desktop-window")]

use crate::{
    config::Config,
    server::{self, LifecycleController},
};
use std::{
    env, fs,
    net::{SocketAddr, TcpStream},
    path::{Path, PathBuf},
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, Ordering},
    },
    thread,
    time::{Duration, Instant},
};
use tao::{
    dpi::LogicalSize,
    event::{Event, WindowEvent},
    event_loop::{ControlFlow, EventLoopBuilder},
    window::{Fullscreen, Icon, WindowBuilder},
};
use wry::{NewWindowResponse, WebContext, WebViewBuilder};

/// 原生桌面窗体冷启动瞬时过渡页（< 80ms 内待本地回环引擎就绪即无缝切入工作台，彻底消除白屏闪烁）。
const INITIAL_BOOT_HTML: &str = r#"<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8" />
<title>SparkData Studio</title>
<style>
  html, body {
    margin: 0; padding: 0; width: 100%; height: 100%;
    background: #080E1C; color: #E2E8F0;
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", "PingFang SC", "Microsoft YaHei", sans-serif;
    display: flex; align-items: center; justify-content: center; user-select: none;
  }
  .box { text-align: center; }
  .logo {
    width: 48px; height: 48px; margin: 0 auto 14px; border-radius: 13px;
    background: linear-gradient(145deg, #2563EB, #1D4ED8);
    box-shadow: 0 8px 24px rgba(37, 99, 235, 0.38);
    display: flex; align-items: center; justify-content: center;
    font-weight: 800; font-size: 18px; color: #FFFFFF; letter-spacing: 0.5px;
  }
  .title { font-size: 16px; font-weight: 700; color: #F8FAFC; margin-bottom: 6px; }
  .sub { font-size: 12px; color: #94A3B8; }
</style>
</head>
<body>
  <div class="box">
    <div class="logo">SD</div>
    <div class="title">SparkData Studio</div>
    <div class="sub">正在启动本机量化与投研引擎 (127.0.0.1)…</div>
  </div>
</body>
</html>"#;

#[derive(Debug, Clone)]
enum DesktopEvent {
    BackendReady(String),
    BackendFailed(String),
    FocusWindow,
    SetFullscreen(bool),
    LoadLocalUrl(String),
    ShutdownRequested,
}

/// 纯代码生成 32×32 RGBA 品牌圆角图标（深海蓝渐变底 + 金青高光晶钻，零外部二进制文件依赖）。
fn build_brand_icon() -> Option<Icon> {
    const W: u32 = 32;
    const H: u32 = 32;
    let mut rgba = vec![0u8; (W * H * 4) as usize];
    for y in 0..H {
        for x in 0..W {
            let fx = x as f32 + 0.5;
            let fy = y as f32 + 0.5;
            // 圆角矩形裁剪（半径 7px）
            let dx = if fx < 7.0 {
                7.0 - fx
            } else if fx > 25.0 {
                fx - 25.0
            } else {
                0.0
            };
            let dy = if fy < 7.0 {
                7.0 - fy
            } else if fy > 25.0 {
                fy - 25.0
            } else {
                0.0
            };
            let dist_corner = (dx * dx + dy * dy).sqrt();
            if dist_corner > 7.2 {
                continue;
            }
            let edge_alpha = ((7.2 - dist_corner).clamp(0.0, 1.0) * 255.0) as u8;
            let t = (fy / H as f32).clamp(0.0, 1.0);
            let mut r = (32.0 * (1.0 - t) + 18.0 * t) as u8;
            let mut g = (94.0 * (1.0 - t) + 52.0 * t) as u8;
            let mut b = (196.0 * (1.0 - t) + 132.0 * t) as u8;

            // 中心星芒菱形（象征量化复验与稀世金卡）
            let cx = (fx - 16.0).abs();
            let cy = (fy - 16.0).abs();
            let diamond = cx * 1.15 + cy;
            if diamond <= 7.6 {
                let glow = ((7.6 - diamond) / 7.6).clamp(0.0, 1.0);
                r = (234.0 + 21.0 * glow) as u8;
                g = (179.0 + 62.0 * glow) as u8;
                b = (24.0 + 140.0 * glow) as u8;
            }
            let idx = ((y * W + x) * 4) as usize;
            rgba[idx] = r;
            rgba[idx + 1] = g;
            rgba[idx + 2] = b;
            rgba[idx + 3] = edge_alpha;
        }
    }
    Icon::from_rgba(rgba, W, H).ok()
}

/// 校验 URL 是否属于当前内嵌本机回环工作台（外部链接一律交由系统默认浏览器打开，绝不劫持主窗体）。
fn is_internal_studio_url(uri: &str, port: u16) -> bool {
    let trimmed = uri.trim();
    if trimmed == "about:blank"
        || trimmed.starts_with("data:")
        || trimmed.starts_with("blob:")
        || trimmed.starts_with("javascript:")
    {
        return true;
    }
    let Ok(parsed) = reqwest::Url::parse(trimmed) else {
        return false;
    };
    if parsed.scheme() != "http" {
        return false;
    }
    let is_local_host = matches!(parsed.host_str(), Some("127.0.0.1" | "localhost" | "[::1]"));
    is_local_host && parsed.port_or_known_default() == Some(port)
}

/// 解析用户系统默认下载目录并自动对重名导出文件编号（防止意外覆盖用户已有研报或策略卡）。
fn resolve_download_destination(suggested: &Path, fallback_data_dir: &Path) -> PathBuf {
    let raw_name = suggested
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("sparkdata-studio-export.dat");
    let clean_name: String = raw_name
        .chars()
        .map(|c| {
            if matches!(c, '/' | '\\' | ':' | '*' | '?' | '"' | '<' | '>' | '|') || c.is_control() {
                '_'
            } else {
                c
            }
        })
        .collect();
    let trimmed_clean = clean_name.trim().trim_end_matches('.').trim();
    let safe_name = if trimmed_clean.is_empty() || trimmed_clean == "." || trimmed_clean == ".." {
        "sparkdata-studio-export.dat".to_owned()
    } else {
        trimmed_clean.to_owned()
    };

    let base_dir = env::var_os("USERPROFILE")
        .or_else(|| env::var_os("HOME"))
        .map(PathBuf::from)
        .map(|home| home.join("Downloads"))
        .filter(|d| d.is_dir())
        .unwrap_or_else(|| fallback_data_dir.join("exports"));
    let _ = fs::create_dir_all(&base_dir);

    let initial = base_dir.join(&safe_name);
    if !initial.exists() {
        return initial;
    }
    let stem = Path::new(&safe_name)
        .file_stem()
        .and_then(|s| s.to_str())
        .filter(|s| !s.trim().is_empty())
        .unwrap_or("sparkdata-studio-export");
    let ext = Path::new(&safe_name)
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or("");
    for idx in 1..=999 {
        let candidate_name = if ext.is_empty() {
            format!("{stem} ({idx})")
        } else {
            format!("{stem} ({idx}).{ext}")
        };
        let candidate = base_dir.join(candidate_name);
        if !candidate.exists() {
            return candidate;
        }
    }
    let unique_tag = &uuid::Uuid::new_v4().simple().to_string()[..8];
    let fallback_unique = if ext.is_empty() {
        format!("{stem} ({unique_tag})")
    } else {
        format!("{stem} ({unique_tag}).{ext}")
    };
    base_dir.join(fallback_unique)
}

fn error_fallback_html(msg: &str) -> String {
    let escaped = msg
        .replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;");
    format!(
        r#"<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"/><style>
        body{{margin:0;height:100vh;background:#080E1C;color:#E2E8F0;font-family:sans-serif;display:flex;align-items:center;justify-content:center;}}
        .card{{max-width:480px;padding:24px 28px;border-radius:14px;background:#101A2E;border:1px solid #334155;}}
        h3{{margin:0 0 10px;color:#FCA5A5;font-size:16px;}} p{{margin:0;font-size:13px;line-height:1.6;color:#CBD5E1;}}
        </style></head><body><div class="card"><h3>本地服务启动未就绪</h3><p>{escaped}</p></div></body></html>"#
    )
}

/// 在操作系统主线程启动原生独立桌面窗体（Windows Edge WebView2 / macOS WKWebView），
/// 并与后台 Tokio + Axum 服务保持 100% 同步启停（点击右上角 `×` 立即优雅落盘并彻底退出后台进程释放端口）。
pub fn run_desktop(
    config: Config,
    address: SocketAddr,
    web_root: Option<PathBuf>,
) -> Result<(), String> {
    // 1. 单实例前置探测：若本机同端口已有运行中的 Studio 实例，直接将其原生窗口唤醒置顶并安静退出
    if address.ip().is_loopback() {
        let focused = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .ok()
            .map(|rt| rt.block_on(server::try_focus_existing_instance(address.port(), false)))
            .unwrap_or(false);
        if focused {
            return Ok(());
        }
    }

    let event_loop = EventLoopBuilder::<DesktopEvent>::with_user_event().build();
    let proxy = event_loop.create_proxy();

    // 原生窗体模式下关闭由 WindowEvent::CloseRequested 直接掌控（0 秒延迟立即退出），禁用 8 秒浏览器宽限计时防 F5 误触
    let lifecycle = LifecycleController::new(false);
    let proxy_for_focus = proxy.clone();
    lifecycle.set_window_focus_hook(Arc::new(move || {
        let _ = proxy_for_focus.send_event(DesktopEvent::FocusWindow);
    }));
    let proxy_for_mode = proxy.clone();
    lifecycle.set_window_mode_hook(Arc::new(move |fullscreen| {
        let _ = proxy_for_mode.send_event(DesktopEvent::SetFullscreen(fullscreen));
    }));

    let port = address.port();
    let listen_url = format!("http://{address}");
    let fallback_data_dir = config.data_dir.clone();
    let webview_profile_dir = config.data_dir.join("webview_profile");
    let _ = fs::create_dir_all(&webview_profile_dir);

    // 尊重用户上次保存的窗口模式偏好（首次默认全屏沉浸；若上次切为窗口化，冷启动直接窗口化打开）
    let start_fullscreen = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .ok()
        .map(|rt| {
            rt.block_on(crate::studio_api::load_saved_window_fullscreen(
                &config.data_runtime.store,
            ))
        })
        .unwrap_or(true);

    let win_builder = WindowBuilder::new()
        .with_title(format!(
            "SparkData Studio v{} — 策略验真 · 量化闭环",
            env!("CARGO_PKG_VERSION")
        ))
        .with_inner_size(LogicalSize::new(1440.0, 920.0))
        .with_min_inner_size(LogicalSize::new(1120.0, 720.0))
        .with_fullscreen(if start_fullscreen {
            Some(Fullscreen::Borderless(None))
        } else {
            None
        })
        .with_window_icon(build_brand_icon());

    let window = win_builder
        .build(&event_loop)
        .map_err(|_| "cannot create native desktop window".to_owned())?;

    // 2. 在独立后台线程启动内嵌 Tokio + Axum 本地回环服务，并监听主动关机信号（左下角「完全关闭系统」）
    let lifecycle_for_server = lifecycle.clone();
    let proxy_for_server = proxy.clone();
    let server_done = Arc::new(AtomicBool::new(false));
    let server_done_bg = server_done.clone();
    let server_handle: Arc<Mutex<Option<thread::JoinHandle<()>>>> = Arc::new(Mutex::new(None));

    let bg_handle = thread::Builder::new()
        .name("sparkdata-studio-server".into())
        .spawn(move || {
            let rt = match tokio::runtime::Builder::new_multi_thread()
                .enable_all()
                .build()
            {
                Ok(r) => r,
                Err(_) => {
                    let _ = proxy_for_server
                        .send_event(DesktopEvent::BackendFailed("无法初始化异步运行时".into()));
                    server_done_bg.store(true, Ordering::SeqCst);
                    return;
                }
            };
            let shutdown_watch = lifecycle_for_server.shutdown_notify.clone();
            let proxy_shutdown = proxy_for_server.clone();
            rt.spawn(async move {
                shutdown_watch.notified().await;
                let _ = proxy_shutdown.send_event(DesktopEvent::ShutdownRequested);
            });

            let res = rt.block_on(server::serve_with_lifecycle(
                config,
                address,
                web_root,
                false,
                Some(lifecycle_for_server),
            ));
            server_done_bg.store(true, Ordering::SeqCst);
            if let Err(err) = res {
                let _ = proxy_for_server.send_event(DesktopEvent::BackendFailed(err));
            } else {
                let _ = proxy_for_server.send_event(DesktopEvent::ShutdownRequested);
            }
        })
        .map_err(|_| "cannot spawn local server runtime".to_owned())?;

    if let Ok(mut guard) = server_handle.lock() {
        *guard = Some(bg_handle);
    }

    // 3. 轻量回环探活线程：一旦 127.0.0.1:8787 完成绑定立即通知主窗口切入真实 UI
    let proxy_for_probe = proxy.clone();
    let probe_url = listen_url.clone();
    let server_done_probe = server_done.clone();
    thread::spawn(move || {
        let deadline = Instant::now() + Duration::from_secs(12);
        while Instant::now() < deadline {
            if server_done_probe.load(Ordering::SeqCst) {
                return;
            }
            if TcpStream::connect_timeout(&address, Duration::from_millis(120)).is_ok() {
                let _ = proxy_for_probe.send_event(DesktopEvent::BackendReady(probe_url));
                return;
            }
            thread::sleep(Duration::from_millis(30));
        }
        let _ = proxy_for_probe.send_event(DesktopEvent::BackendFailed(
            "本地回环端口启动超时，请检查本机端口是否被安全软件拦截".into(),
        ));
    });

    // 4. 构建系统原生 WebView（若极少数精简版系统缺失 WebView2 运行时，自动平滑回退系统浏览器模式）
    let mut web_context = WebContext::new(Some(webview_profile_dir));
    let proxy_for_new_win = proxy.clone();
    let dl_fallback_dir = fallback_data_dir.clone();

    let webview_res = WebViewBuilder::new_with_web_context(&mut web_context)
        .with_html(INITIAL_BOOT_HTML)
        .with_clipboard(true)
        .with_devtools(cfg!(debug_assertions))
        .with_navigation_handler(move |uri| {
            if is_internal_studio_url(&uri, port) {
                true
            } else {
                if uri.starts_with("http://") || uri.starts_with("https://") {
                    server::open_system_browser_now(&uri);
                }
                false
            }
        })
        .with_new_window_req_handler(move |uri, _features| {
            if is_internal_studio_url(&uri, port) {
                let _ = proxy_for_new_win.send_event(DesktopEvent::LoadLocalUrl(uri));
            } else if uri.starts_with("http://") || uri.starts_with("https://") {
                server::open_system_browser_now(&uri);
            }
            NewWindowResponse::Deny
        })
        .with_download_started_handler(move |_url, dest| {
            *dest = resolve_download_destination(dest.as_path(), &dl_fallback_dir);
            true
        })
        .with_download_completed_handler(|_url, _path, _success| {})
        .build(&window);

    let webview = match webview_res {
        Ok(wv) => wv,
        Err(_) => {
            // 平滑降级兜底：隐藏空窗体、自动拉起系统默认浏览器并等待后台服务生命周期自然结束
            window.set_visible(false);
            drop(window);
            server::open_system_browser_now(&listen_url);
            if let Ok(mut guard) = server_handle.lock()
                && let Some(h) = guard.take()
            {
                let _ = h.join();
            }
            return Ok(());
        }
    };

    let shutting_down = Arc::new(AtomicBool::new(false));
    let trigger_clean_shutdown = {
        let lifecycle = lifecycle.clone();
        let server_done = server_done.clone();
        let server_handle = server_handle.clone();
        let shutting_down = shutting_down.clone();
        move || {
            if shutting_down.swap(true, Ordering::SeqCst) {
                return;
            }
            lifecycle.api_frozen.store(true, Ordering::SeqCst);
            lifecycle.shutdown_notify.notify_waiters();
            let wait_until = Instant::now() + Duration::from_millis(1800);
            while !server_done.load(Ordering::SeqCst) && Instant::now() < wait_until {
                thread::sleep(Duration::from_millis(25));
            }
            if server_done.load(Ordering::SeqCst)
                && let Ok(mut guard) = server_handle.lock()
                && let Some(h) = guard.take()
            {
                let _ = h.join();
            }
        }
    };

    // 5. 运行主线程原生窗体事件循环（event_loop.run 接管主线程并在退出时统一清理）
    event_loop.run(move |event, _, control_flow| {
        *control_flow = ControlFlow::Wait;
        match event {
            Event::UserEvent(DesktopEvent::BackendReady(url)) => {
                let _ = webview.load_url(&url);
            }
            Event::UserEvent(DesktopEvent::LoadLocalUrl(url)) => {
                let _ = webview.load_url(&url);
            }
            Event::UserEvent(DesktopEvent::BackendFailed(msg)) => {
                let _ = webview.load_html(&error_fallback_html(&msg));
            }
            Event::UserEvent(DesktopEvent::FocusWindow) => {
                window.set_minimized(false);
                window.set_visible(true);
                window.set_focus();
            }
            Event::UserEvent(DesktopEvent::SetFullscreen(full)) => {
                window.set_fullscreen(if full {
                    Some(Fullscreen::Borderless(None))
                } else {
                    None
                });
            }
            Event::UserEvent(DesktopEvent::ShutdownRequested) => {
                window.set_visible(false);
                trigger_clean_shutdown();
                *control_flow = ControlFlow::Exit;
            }
            Event::WindowEvent {
                event: WindowEvent::CloseRequested,
                ..
            } => {
                // 点击窗体右上角 `×`：0 延迟隐藏窗体，同步冻结外部 API、完成 SQLite WAL 落盘并彻底退出进程释放 8787 端口
                window.set_visible(false);
                trigger_clean_shutdown();
                *control_flow = ControlFlow::Exit;
            }
            _ => {}
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn internal_url_guard_allows_only_loopback_port_and_safe_schemes() {
        assert!(is_internal_studio_url("http://127.0.0.1:8787/", 8787));
        assert!(is_internal_studio_url(
            "http://localhost:8787/api/v2/bootstrap",
            8787
        ));
        assert!(is_internal_studio_url("http://[::1]:8787/", 8787));
        assert!(is_internal_studio_url("about:blank", 8787));
        assert!(is_internal_studio_url(
            "blob:http://127.0.0.1:8787/123",
            8787
        ));
        assert!(!is_internal_studio_url("http://127.0.0.1:9999/", 8787));
        assert!(!is_internal_studio_url("https://spark-data.cn/plans", 8787));
        assert!(!is_internal_studio_url(
            "https://github.com/sparkdata-cn/sparkdata-studio",
            8787
        ));
    }

    #[test]
    fn download_destination_sanitizes_and_deduplicates_filenames() {
        let tmp = env::temp_dir().join(format!("sd_dl_test_{}", uuid::Uuid::new_v4()));
        let _ = fs::create_dir_all(&tmp);
        let p1 = resolve_download_destination(Path::new("report:600519.md"), &tmp);
        assert!(
            p1.file_name()
                .and_then(|s| s.to_str())
                .is_some_and(|n| !n.contains(':'))
        );
        let p_dots = resolve_download_destination(Path::new(" .. "), &tmp);
        assert_eq!(
            p_dots.file_name().and_then(|s| s.to_str()),
            Some("sparkdata-studio-export.dat")
        );
        let _ = fs::remove_dir_all(&tmp);
    }
}
