//! 单二进制内嵌 Flutter Web 静态资源服务（支持编译期 Gzip 零解压直出、离线零外置目录启动与 SPA 路由回落）。
use axum::{
    http::{HeaderMap, HeaderValue, StatusCode, Uri, header},
    response::{IntoResponse, Response},
};
use flate2::read::GzDecoder;
use std::io::Read;

include!(concat!(env!("OUT_DIR"), "/embedded_web_assets.rs"));

/// 返回当前二进制是否已内嵌完整的 Flutter Web 产物（至少包含 `index.html`）。
pub fn has_embedded_assets() -> bool {
    EMBEDDED_WEB_FILES
        .iter()
        .any(|(p, _, _, _)| *p == "index.html")
}

/// 返回内嵌静态资源文件数（供启动日志与健康检查展示）。
pub fn embedded_asset_count() -> usize {
    EMBEDDED_WEB_FILES.len()
}

/// 按规范化相对路径查找内嵌文件（返回 mime、内嵌字节及是否已 Gzip 压缩），禁止路径穿越。
pub fn lookup(raw_path: &str) -> Option<(&'static str, &'static [u8], bool)> {
    let trimmed = raw_path.trim_start_matches('/');
    if trimmed.contains("..") || trimmed.contains('\\') {
        return None;
    }
    let key = if trimmed.is_empty() {
        "index.html"
    } else {
        trimmed
    };
    EMBEDDED_WEB_FILES
        .iter()
        .find(|(p, _, _, _)| *p == key)
        .map(|(_, mime, bytes, gz)| (*mime, *bytes, *gz))
}

/// 解压返回内嵌资源的原始字节（供 PDF 导出复用内嵌字体，避免二进制重复打包两份 17MB 字体）。
pub fn raw_bytes(raw_path: &str) -> Option<Vec<u8>> {
    let (_, bytes, is_gz) = lookup(raw_path)?;
    if !is_gz {
        return Some(bytes.to_vec());
    }
    let mut dec = GzDecoder::new(bytes);
    let mut out = Vec::new();
    dec.read_to_end(&mut out).ok()?;
    Some(out)
}

/// 将启动随机生成的会话令牌与宿主窗体形态注入 `index.html`（不落盘、仅当前进程有效）。
pub fn inject_runtime_bootstrap_into_html(html: &str, token: &str, native_window: bool) -> String {
    let native_js = if native_window { "true" } else { "false" };
    let snippet = format!(
        "<script>window.__STUDIO_SESSION_TOKEN__=\"{token}\";window.__STUDIO_NATIVE_WINDOW__={native_js};</script>"
    );
    if let Some(pos) = html.find("</head>") {
        let mut out = String::with_capacity(html.len() + snippet.len());
        out.push_str(&html[..pos]);
        out.push_str(&snippet);
        out.push_str(&html[pos..]);
        out
    } else {
        format!("{snippet}{html}")
    }
}

/// 兼容单参数调用签名（默认为浏览器模式 `native_window = false`）。
#[allow(dead_code)]
pub fn inject_session_token_into_html(html: &str, token: &str) -> String {
    inject_runtime_bootstrap_into_html(html, token, false)
}

/// Axum fallback 处理器：优先匹配精确静态文件，为 `index.html` 注入进程会话令牌，浏览器支持 gzip 时对其他静态资源零开销直出。
pub async fn serve_embedded_with_token(
    headers: HeaderMap,
    uri: Uri,
    token: &str,
    native_window: bool,
) -> Response {
    let accepts_gzip = headers
        .get(header::ACCEPT_ENCODING)
        .and_then(|v| v.to_str().ok())
        .is_some_and(|v| v.contains("gzip"));
    let path = uri.path();
    let trimmed = path.trim_start_matches('/');
    let is_index_req = trimmed.is_empty() || trimmed == "index.html";
    if trimmed.starts_with("assets/fonts/offline-fallback/") {
        let lower = trimmed.to_ascii_lowercase();
        let fallback_key = if lower.contains("emoji") {
            "assets/assets/fonts/NotoEmoji.ttf"
        } else if lower.contains("mono") {
            "assets/assets/fonts/DejaVuSansMono.ttf"
        } else if lower.contains("symbol") {
            "assets/assets/fonts/DejaVuSans.ttf"
        } else {
            "assets/assets/fonts/NotoSansSC.ttf"
        };
        if let Some((mime, bytes, is_gz)) =
            lookup(fallback_key).or_else(|| lookup("assets/assets/fonts/NotoSansSC.ttf"))
        {
            return build_asset_response(mime, bytes, is_gz, accepts_gzip);
        }
    }
    if !is_index_req && let Some((mime, bytes, is_gz)) = lookup(path) {
        return build_asset_response(mime, bytes, is_gz, accepts_gzip);
    }
    let last_seg = path.rsplit('/').next().unwrap_or("");
    if !is_index_req && !last_seg.is_empty() && last_seg.contains('.') {
        return (StatusCode::NOT_FOUND, "embedded asset not found").into_response();
    }
    if let Some(plain) = raw_bytes("index.html") {
        let html = String::from_utf8_lossy(&plain);
        let injected = inject_runtime_bootstrap_into_html(&html, token, native_window);
        let mut resp = (StatusCode::OK, injected).into_response();
        resp.headers_mut().insert(
            header::CONTENT_TYPE,
            HeaderValue::from_static("text/html; charset=utf-8"),
        );
        return resp;
    }
    (
        StatusCode::NOT_FOUND,
        "SparkData Studio Web 静态资源未内嵌，请先执行 flutter build web 或设置 APP_WEB_ROOT",
    )
        .into_response()
}

fn build_asset_response(
    mime: &'static str,
    bytes: &'static [u8],
    is_gz: bool,
    accepts_gzip: bool,
) -> Response {
    let mut resp = if is_gz && accepts_gzip {
        let mut r = (StatusCode::OK, bytes).into_response();
        r.headers_mut()
            .insert(header::CONTENT_ENCODING, HeaderValue::from_static("gzip"));
        r.headers_mut()
            .insert(header::VARY, HeaderValue::from_static("Accept-Encoding"));
        r
    } else if is_gz {
        let mut dec = GzDecoder::new(bytes);
        let mut plain = Vec::new();
        if dec.read_to_end(&mut plain).is_ok() {
            (StatusCode::OK, plain).into_response()
        } else {
            (StatusCode::INTERNAL_SERVER_ERROR, "asset decode error").into_response()
        }
    } else {
        (StatusCode::OK, bytes).into_response()
    };
    if let Ok(val) = HeaderValue::from_str(mime) {
        resp.headers_mut().insert(header::CONTENT_TYPE, val);
    }
    resp
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lookup_blocks_path_traversal() {
        assert!(lookup("../Cargo.toml").is_none());
        assert!(lookup("/../../etc/passwd").is_none());
        assert!(lookup(r"..\Cargo.toml").is_none());
        assert!(lookup(r"assets\..\secret").is_none());
    }

    #[test]
    fn inject_runtime_bootstrap_injects_session_token_and_native_window_flag() {
        let html = "<!doctype html><html><head><title>Studio</title></head><body></body></html>";
        let web_injected = inject_runtime_bootstrap_into_html(html, "tok_abc", false);
        assert!(web_injected.contains(r#"window.__STUDIO_SESSION_TOKEN__="tok_abc";"#));
        assert!(web_injected.contains("window.__STUDIO_NATIVE_WINDOW__=false;"));
        assert!(web_injected.contains("</script></head>"));

        let native_injected = inject_runtime_bootstrap_into_html(html, "tok_xyz", true);
        assert!(native_injected.contains(r#"window.__STUDIO_SESSION_TOKEN__="tok_xyz";"#));
        assert!(native_injected.contains("window.__STUDIO_NATIVE_WINDOW__=true;"));
    }

    #[test]
    fn embedded_asset_probe_is_consistent() {
        if has_embedded_assets() {
            assert!(embedded_asset_count() >= 1);
            let (mime, bytes, _) = lookup("/").expect("root should resolve to index.html");
            assert!(mime.starts_with("text/html"));
            assert!(!bytes.is_empty());
            let plain = raw_bytes("/").expect("raw index.html");
            assert!(!plain.is_empty());
            if let Some(font) = raw_bytes("assets/assets/fonts/NotoSansSC.ttf") {
                assert!(
                    font.len() > 1_000_000,
                    "embedded font should gunzip cleanly"
                );
            }
        } else {
            assert_eq!(embedded_asset_count(), 0);
        }
    }
}
