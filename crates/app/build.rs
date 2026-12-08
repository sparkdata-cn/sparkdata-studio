//! 编译期自动内嵌 Flutter Web 静态产物（剔除调试符号与未用 WASM 变体，并做编译期 Gzip 压缩大幅瘦身）。
//! 设置 `SPARKDATA_EMBED_WEB=0` 可跳过内嵌以加速纯后端增量开发编译。
use flate2::{Compression, write::GzEncoder};
use std::{
    env, fs,
    io::Write,
    path::{Path, PathBuf},
};

/// 过滤 Flutter Web 产物中 dart2js + CanvasKit 运行期绝不加载的调试符号与备用 WASM 变体。
fn should_skip_asset(rel: &str) -> bool {
    let lower = rel.to_ascii_lowercase();
    lower.ends_with(".js.symbols")
        || lower.ends_with(".map")
        || lower.starts_with("canvaskit/skwasm")
        || lower.starts_with("canvaskit/wimp")
        || lower.starts_with("canvaskit/webparagraph/")
}

fn collect_files(root: &Path, dir: &Path, out: &mut Vec<(String, PathBuf)>) {
    println!("cargo:rerun-if-changed={}", dir.display());
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    let mut items: Vec<_> = entries.filter_map(Result::ok).collect();
    items.sort_by_key(|e| e.file_name());
    for entry in items {
        let path = entry.path();
        if path.is_dir() {
            collect_files(root, &path, out);
        } else if path.is_file()
            && let Ok(rel) = path.strip_prefix(root)
        {
            let rel_str = rel
                .components()
                .map(|c| c.as_os_str().to_string_lossy().into_owned())
                .collect::<Vec<_>>()
                .join("/");
            if should_skip_asset(&rel_str) {
                continue;
            }
            println!("cargo:rerun-if-changed={}", path.display());
            out.push((rel_str, path));
        }
    }
}

fn mime_for(rel: &str) -> &'static str {
    let lower = rel.to_ascii_lowercase();
    if lower.ends_with(".html") || lower.ends_with(".htm") {
        "text/html; charset=utf-8"
    } else if lower.ends_with(".js") || lower.ends_with(".mjs") {
        "application/javascript; charset=utf-8"
    } else if lower.ends_with(".css") {
        "text/css; charset=utf-8"
    } else if lower.ends_with(".json") || lower.ends_with(".webmanifest") {
        "application/json; charset=utf-8"
    } else if lower.ends_with(".wasm") {
        "application/wasm"
    } else if lower.ends_with(".svg") {
        "image/svg+xml"
    } else if lower.ends_with(".png") {
        "image/png"
    } else if lower.ends_with(".jpg") || lower.ends_with(".jpeg") {
        "image/jpeg"
    } else if lower.ends_with(".webp") {
        "image/webp"
    } else if lower.ends_with(".ico") {
        "image/x-icon"
    } else if lower.ends_with(".woff2") {
        "font/woff2"
    } else if lower.ends_with(".woff") {
        "font/woff"
    } else if lower.ends_with(".ttf") {
        "font/ttf"
    } else if lower.ends_with(".otf") {
        "font/otf"
    } else if lower.ends_with(".txt") || lower.ends_with(".map") {
        "text/plain; charset=utf-8"
    } else {
        "application/octet-stream"
    }
}

fn main() {
    println!("cargo:rerun-if-env-changed=SPARKDATA_EMBED_WEB");
    let skip_embed = env::var("SPARKDATA_EMBED_WEB")
        .map(|v| v == "0" || v.eq_ignore_ascii_case("false"))
        .unwrap_or(false);

    let manifest_dir = PathBuf::from(env::var("CARGO_MANIFEST_DIR").unwrap_or_default());
    let web_dir = manifest_dir.join("../../apps/flutter/build/web");
    println!("cargo:rerun-if-changed={}", web_dir.display());

    let mut files = Vec::new();
    if !skip_embed && web_dir.join("index.html").is_file() {
        collect_files(&web_dir, &web_dir, &mut files);
    }

    let out_dir = PathBuf::from(env::var("OUT_DIR").expect("OUT_DIR missing"));
    let gz_dir = out_dir.join("embedded_gz");
    let _ = fs::create_dir_all(&gz_dir);
    let dest = out_dir.join("embedded_web_assets.rs");
    let mut f = fs::File::create(&dest).expect("cannot create embedded_web_assets.rs");

    writeln!(
        f,
        "pub const EMBEDDED_WEB_FILES: &[(&str, &str, &[u8], bool)] = &["
    )
    .unwrap();
    for (idx, (rel, path)) in files.into_iter().enumerate() {
        let Ok(raw) = fs::read(&path) else {
            continue;
        };
        let mime = mime_for(&rel);
        let mut use_gz = false;
        let include_path = if raw.len() >= 512 {
            let mut enc = GzEncoder::new(Vec::new(), Compression::best());
            if enc.write_all(&raw).is_ok()
                && let Ok(gz_bytes) = enc.finish()
                && gz_bytes.len() + 64 < raw.len()
            {
                let gz_file = gz_dir.join(format!("asset_{idx}.gz"));
                if fs::write(&gz_file, &gz_bytes).is_ok() {
                    use_gz = true;
                    gz_file
                } else {
                    path.canonicalize().unwrap_or(path)
                }
            } else {
                path.canonicalize().unwrap_or(path)
            }
        } else {
            path.canonicalize().unwrap_or(path)
        };
        let abs_str = include_path.to_string_lossy();
        writeln!(
            f,
            "    ({:?}, {:?}, include_bytes!({:?}), {}),",
            rel, mime, abs_str, use_gz
        )
        .unwrap();
    }
    writeln!(f, "];").unwrap();
}
