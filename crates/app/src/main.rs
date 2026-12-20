#![cfg_attr(
    all(feature = "desktop-window", target_os = "windows"),
    windows_subsystem = "windows"
)]

mod agent_memory;
mod analytics;
mod ashare_rules;
mod byod_data;
mod catalog_sync;
mod config;
mod data_gateway;
mod data_store;
#[cfg(feature = "desktop-window")]
mod desktop_window;
mod embedded_web;
mod error;
mod market;
mod market_auth;
mod model_gateway;
mod risk_policy;
mod secret_vault;
mod server;
mod settings;
mod sparkdata_v1_wire;
mod storage;
mod studio_api;
mod studio_backtest;
mod studio_community;
mod studio_export;
mod studio_llm;
mod studio_models;
mod studio_persona;
mod studio_sandbox;
mod studio_scheduler;
mod webhook;

use std::{env, fs, path::PathBuf, process::ExitCode};

#[cfg(all(feature = "desktop-window", target_os = "windows"))]
fn attach_parent_console_for_cli() {
    unsafe extern "system" {
        fn AttachConsole(dw_process_id: u32) -> i32;
    }
    const ATTACH_PARENT_PROCESS: u32 = 0xFFFF_FFFF;
    // 从终端传入 CLI 参数时附加父控制台输出；双击桌面图标时无父控制台、零黑色 CMD 框弹出。
    unsafe {
        let _ = AttachConsole(ATTACH_PARENT_PROCESS);
    }
}

fn resolve_web_root() -> Option<PathBuf> {
    let explicit_web = env::var("APP_WEB_ROOT")
        .or_else(|_| env::var("SPARKDATA_WEB_DIR"))
        .ok()
        .map(|s| s.trim().to_owned())
        .filter(|s| !s.is_empty())
        .map(PathBuf::from);
    if explicit_web.is_some() {
        explicit_web
    } else if embedded_web::has_embedded_assets() {
        None
    } else {
        Some(PathBuf::from("apps/flutter/build/web"))
    }
}

#[cfg(feature = "desktop-window")]
fn desktop_window_requested(args: &[String]) -> Option<String> {
    if !cfg!(feature = "desktop-window") {
        return None;
    }
    let no_browser_env = env::var("SPARKDATA_NO_BROWSER")
        .map(|v| v == "1" || v.eq_ignore_ascii_case("true"))
        .unwrap_or(false);
    if no_browser_env {
        return None;
    }
    match args {
        [] => Some("127.0.0.1:8787".into()),
        [flag] if flag == "--window" => Some("127.0.0.1:8787".into()),
        [cmd, rest @ ..] if cmd == "serve" => {
            let mut addr = "127.0.0.1:8787".to_owned();
            let mut want_window = false;
            let mut i = 0;
            while i < rest.len() {
                match rest[i].as_str() {
                    "--bind" if i + 1 < rest.len() => {
                        addr = rest[i + 1].clone();
                        i += 2;
                    }
                    "--window" => {
                        want_window = true;
                        i += 1;
                    }
                    "--open" | "--browser" | "--no-browser" => {
                        want_window = false;
                        i += 1;
                    }
                    _ => return None,
                }
            }
            if want_window { Some(addr) } else { None }
        }
        _ => None,
    }
}

fn main() -> ExitCode {
    let args: Vec<_> = env::args().skip(1).collect();
    #[cfg(all(feature = "desktop-window", target_os = "windows"))]
    if !args.is_empty() {
        attach_parent_console_for_cli();
    }

    #[cfg(feature = "desktop-window")]
    if let Some(addr_str) = desktop_window_requested(&args) {
        let res = addr_str
            .parse()
            .map_err(|_| "invalid bind address".to_owned())
            .and_then(|addr| {
                let cfg = config::Config::load()?;
                desktop_window::run_desktop(cfg, addr, resolve_web_root())
            });
        return match res {
            Ok(()) => ExitCode::SUCCESS,
            Err(code) => {
                eprintln!("{code}");
                ExitCode::from(1)
            }
        };
    }

    let Ok(rt) = tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
    else {
        eprintln!("runtime_init_failed");
        return ExitCode::from(1);
    };
    rt.block_on(async_main(args))
}

async fn async_main(args: Vec<String>) -> ExitCode {
    let result = match args.as_slice() {
        [flag] if flag == "--version" => {
            println!("sparkdata-studio {}", env!("CARGO_PKG_VERSION"));
            Ok(())
        }
        [command, path] if command == "analyze" => fs::read(path)
            .map_err(|_| "cannot read analysis input".to_string())
            .and_then(|bytes| {
                serde_json::from_slice::<analytics::AnalysisInput>(&bytes)
                    .map_err(|_| "invalid analysis input".into())
            })
            .and_then(|input| analytics::analyze(&input))
            .map(|value| println!("{value}")),
        [command, path] if command == "agent-memory-probe" => {
            match (
                config::Config::load(),
                storage::read_json(&PathBuf::from(path)),
            ) {
                (Ok(c), Ok(v)) => {
                    let embedder = agent_memory::Embedder::new();
                    let scope = v["scope"].as_str().unwrap_or("synthetic").to_owned();
                    let result = match v["action"].as_str() {
                        Some("store") => {
                            agent_memory::store(
                                &c.data_runtime.store,
                                &embedder,
                                scope,
                                v["text"].as_str().unwrap_or("").to_owned(),
                                "synthetic".into(),
                            )
                            .await
                        }
                        Some("recall") => {
                            agent_memory::recall(
                                &c.data_runtime.store,
                                &embedder,
                                scope,
                                v["text"].as_str().unwrap_or("").to_owned(),
                            )
                            .await
                        }
                        Some("forget") => {
                            agent_memory::forget(
                                &c.data_runtime.store,
                                scope,
                                v["id"].as_i64().unwrap_or(0),
                            )
                            .await
                        }
                        _ => agent_memory::list(&c.data_runtime.store, scope).await,
                    };
                    result.map(|v| println!("{v}")).map_err(|e| e.code)
                }
                _ => Err("memory_probe_input".into()),
            }
        }
        [] => run("127.0.0.1:8787", true).await,
        [flag] if flag == "--browser" || flag == "--window" => run("127.0.0.1:8787", true).await,
        [command, rest @ ..] if command == "serve" => {
            let mut address = "127.0.0.1:8787".to_owned();
            let mut open_browser = false;
            let mut i = 0;
            let mut ok = true;
            while i < rest.len() {
                match rest[i].as_str() {
                    "--bind" if i + 1 < rest.len() => {
                        address = rest[i + 1].clone();
                        i += 2;
                    }
                    "--open" | "--browser" | "--window" => {
                        open_browser = true;
                        i += 1;
                    }
                    "--no-browser" => {
                        open_browser = false;
                        i += 1;
                    }
                    _ => {
                        ok = false;
                        break;
                    }
                }
            }
            if ok {
                run(&address, open_browser).await
            } else {
                eprintln!(
                    "usage: sparkdata-studio [--version | --window | --browser | analyze INPUT.json | serve [--bind 127.0.0.1:8787] [--window|--open|--browser|--no-browser]]"
                );
                return ExitCode::from(2);
            }
        }
        _ => {
            eprintln!(
                "usage: sparkdata-studio [--version | --window | --browser | analyze INPUT.json | serve [--bind 127.0.0.1:8787] [--window|--open|--browser|--no-browser]]"
            );
            return ExitCode::from(2);
        }
    };
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(code) => {
            eprintln!("{code}");
            ExitCode::from(1)
        }
    }
}

async fn run(address: &str, open_browser: bool) -> Result<(), String> {
    let address = address.parse().map_err(|_| "invalid bind address")?;
    let config = config::Config::load()?;
    server::serve(config, address, resolve_web_root(), open_browser).await
}
