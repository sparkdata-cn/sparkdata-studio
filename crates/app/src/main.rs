#![cfg_attr(
    all(feature = "desktop-window", target_os = "windows"),
    windows_subsystem = "windows"
)]

mod agent;
mod agent_app_tools;
mod agent_documents;
mod agent_files;
mod agent_memory;
mod agent_skills;
mod agent_tools;
mod analytics;
mod board_review;
mod board_watch;
mod config;
mod data_gateway;
mod data_store;
#[cfg(feature = "desktop-window")]
mod desktop_window;
mod embedded_web;
mod error;
mod financial_metrics;
mod harness_probe;
mod hub;
mod industry_data;
mod intelligence;
mod limit_up;
mod market;
mod model;
mod model_gateway;
mod portfolio;
mod research_engine;
mod research_inputs;
mod research_jobs;
mod research_protocol;
mod review;
mod review_studio;
mod screening;
mod screening_research;
mod server;
mod settings;
mod storage;
mod studio_api;
mod studio_backtest;
mod studio_community;
mod studio_export;
mod studio_llm;
mod studio_models;
mod studio_sandbox;
mod studio_scheduler;
mod watch;
mod watch_news;
mod webhook;
mod workflows;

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
        [command,format,path] if command=="document-read"=>fs::read(path).map_err(|_|"document_read".to_owned()).and_then(|b|agent_documents::parse(format,&b).map(|v|println!("{v}")).map_err(|e|e.code)),
        [command,input,output] if command=="document-create"=>storage::read_json(&PathBuf::from(input)).and_then(|v|serde_json::from_value::<agent_documents::Export>(v).map_err(|_|error::AppError::bad("document_arguments","参数无效"))).and_then(|q|agent_documents::generate(&q)).and_then(|b|fs::write(output,b).map_err(|_|error::AppError::bad("document_write","无法写入测试文件"))).map_err(|e|e.code),
        [command,path,start,end] if command=="review-ledger"=>storage::read_json(&PathBuf::from(path)).and_then(|v|portfolio::review_ledger_value(&v,start,end)).map(|v|println!("{v}")).map_err(|e|e.code),
        [command,path] if command=="review-trade-timing"=>storage::read_json(&PathBuf::from(path)).map(|v|println!("{}",review_studio::trade_timing(&v["selected"],&v["market"]))).map_err(|e|e.code),
        [command,path] if command=="review-model-context"=>storage::read_json(&PathBuf::from(path)).map(|v|println!("{}",review_studio::trade_model_context(&v))).map_err(|e|e.code),
        [command,path,source] if command=="review-commentary-check"=>match (storage::read_json(&PathBuf::from(path)),storage::read_json(&PathBuf::from(source))) {(Ok(raw),Ok(source))=>review_studio::parse_trade_comment(&raw,&source).map(|v|println!("{v}")).map_err(|e|e.code),_=>Err("invalid_input".into())},
        [command,path] if command=="review-selection"=>storage::read_json(&PathBuf::from(path)).and_then(|v|{let ids:Vec<String>=serde_json::from_value(v["ids"].clone()).map_err(|_|error::AppError::bad("ids","编号无效"))?;review_studio::private_selection(&v["ledger"],&ids)}).map(|v|println!("{v}")).map_err(|e|e.code),
        [command,path,start,end] if command=="review-stock"=>storage::read_json(&PathBuf::from(path)).and_then(|v|{let input:analytics::AnalysisInput=serde_json::from_value(v).map_err(|_|error::AppError::bad("input","行情无效"))?;let a=chrono::NaiveDate::parse_from_str(start,"%Y-%m-%d").map_err(|_|error::AppError::bad("date","日期无效"))?;let b=chrono::NaiveDate::parse_from_str(end,"%Y-%m-%d").map_err(|_|error::AppError::bad("date","日期无效"))?;review_studio::stock_period(input,a,b)}).map(|v|println!("{v}")).map_err(|e|e.code),
        [command,path] if command=="harness-run"=>match storage::read_json(&PathBuf::from(path)){Ok(v)=>{let out=harness_probe::run(v).await;println!("{out}");Ok(())},Err(e)=>Err(e.code)},
        [command,path] if command=="research-archive"=>storage::read_json(&PathBuf::from(path)).map(|v|println!("{}",workflows::research_archive(&v))).map_err(|e|e.code),
        [command,path] if command=="research-initial-context"=>storage::read_json(&PathBuf::from(path)).map(|v|println!("{}",research_engine::initial_context(&v))).map_err(|e|e.code),
        [command,path] if command=="research-audit"=>storage::read_json(&PathBuf::from(path)).and_then(|v|research_engine::audit(&v["report"],&v["snapshot"],&research_engine::runbook(v["stage"].as_str().unwrap_or("report")))).map(|v|println!("{v}")).map_err(|e|e.code),
        [command,path] if command=="financial-metrics"=>storage::read_json(&PathBuf::from(path)).map(|v|println!("{}",financial_metrics::build(&v))).map_err(|e|e.code),
        [command,path] if command=="research-status"=>storage::read_json(&PathBuf::from(path)).map(|v|println!("{}",research_protocol::status(&v["snapshot"],v["stage"].as_str().unwrap_or("report")))).map_err(|e|e.code),
        [command,path] if command=="agent-skill-check"=>storage::read_json(&PathBuf::from(path)).and_then(|v| match v["action"].as_str(){
            Some("catalog")=>agent_skills::catalog_page(agent_skills::CatalogRequest {query:v["query"].as_str().unwrap_or("").into(),category:v["category"].as_str().unwrap_or("").into(),offset:v["offset"].as_u64().unwrap_or(0) as usize,limit:v["limit"].as_u64().map(|n|n as usize)}),
            Some("reference")=>agent_skills::read_reference(agent_skills::SkillReference{skill:v["skill"].as_str().unwrap_or("").into(),section:v["section"].as_str().unwrap_or("").into(),offset:v["offset"].as_u64().unwrap_or(0) as usize}),
            Some("describe")=>agent_skills::describe(v["operation"].as_str().unwrap_or("")),
            Some("parameters")=>agent_skills::parameters(v["operation"].as_str().unwrap_or(""),v["parameters"].clone()),
            Some("news")=>Ok(watch_news::combine(v["groups"].as_array().cloned().unwrap_or_default())),
            _=>Ok(sparkdata_harness::skill_catalog(agent_skills::BUILTIN))
        }).map(|v|println!("{v}")).map_err(|e|e.code),
        [command,path] if command=="data-cache-fixture"=>match (config::Config::load(),storage::read_json(&PathBuf::from(path))) {
            (Ok(c),Ok(v))=>{
                let key=serde_json::json!({"version":1,"path":v["path"],"query":v.get("query").cloned().unwrap_or(serde_json::json!({})),"body":v["body"]}).to_string();
                data_gateway::load(&c,"synthetic",&key,3600,||async{Ok(v["response"].clone())}).await.map(|_|println!("seeded")).map_err(|e|e.code)
            },_=>Err("fixture_input".into())
        },

        [command,path] if command=="agent-ingest"=>match (config::Config::load(),storage::read_json(&PathBuf::from(path))){
            (Ok(c),Ok(v))=>match chrono::DateTime::parse_from_rfc3339(v["now"].as_str().unwrap_or("")){
                Ok(at)=>{let mut outcome=Ok(());for msg in agent::incoming(&v["state"],&v["response"],at.with_timezone(&chrono::Utc)){if let Err(e)=agent::enqueue(&c.data_runtime.store,msg).await{outcome=Err(e.code);break;}}outcome},Err(_)=>Err("invalid_time".into())
            },_=>Err("invalid_input".into())
        },
        [command,path] if command=="agent-incoming"=>storage::read_json(&PathBuf::from(path)).and_then(|v|{
            let at=chrono::DateTime::parse_from_rfc3339(v["now"].as_str().unwrap_or("")).map_err(|_|error::AppError::bad("invalid_time","时间无效"))?.with_timezone(&chrono::Utc);
            Ok(serde_json::json!({"messages":agent::incoming(&v["state"],&v["response"],at).iter().map(|m|serde_json::json!({"id":m.id,"scope":m.scope,"text":m.text})).collect::<Vec<_>>()}))
        }).map(|v|println!("{v}")).map_err(|e|e.code),
        [command,path] if command=="agent-decision"=>storage::read_json(&PathBuf::from(path)).and_then(|v|agent::decision(&v)).map(|_|println!("valid")).map_err(|e|e.code),
        [command,path] if command=="agent-memory-probe"=>{
            match (config::Config::load(),storage::read_json(&PathBuf::from(path))){(Ok(c),Ok(v))=>{
                let embedder=agent_memory::Embedder::new();let scope=v["scope"].as_str().unwrap_or("synthetic").to_owned();
                let result=match v["action"].as_str(){
                    Some("store")=>agent_memory::store(&c.data_runtime.store,&embedder,scope,v["text"].as_str().unwrap_or("").to_owned(),"synthetic".into()).await,
                    Some("recall")=>agent_memory::recall(&c.data_runtime.store,&embedder,scope,v["text"].as_str().unwrap_or("").to_owned()).await,
                    Some("forget")=>agent_memory::forget(&c.data_runtime.store,scope,v["id"].as_i64().unwrap_or(0)).await,
                    _=>agent_memory::list(&c.data_runtime.store,scope).await
                };result.map(|v|println!("{v}")).map_err(|e|e.code)
            },_=>Err("memory_probe_input".into())}
        },
        [command,path] if command=="board-quotes-normalize"=>storage::read_json(&PathBuf::from(path)).map(|v|{let ids:Vec<String>=v["symbols"].as_array().into_iter().flatten().filter_map(|s|s.as_str().map(str::to_owned)).collect();println!("{}",board_watch::quote_rows(&v["raw"],&ids));}).map_err(|e|e.code),
        [command, path] if command == "board-compare" => storage::read_json(&PathBuf::from(path)).and_then(|v|{let d=chrono::NaiveDate::parse_from_str(v["next_date"].as_str().unwrap_or(""),"%Y-%m-%d").map_err(|_|error::AppError::bad("date","日期无效"))?;Ok(board_review::compare(&v["saved"],&v["raw"],d))}).map(|v|println!("{v}")).map_err(|e|e.code),
        [command, path] if command == "watch-context" => storage::read_json(&PathBuf::from(path))
            .map(|v| println!("{}", watch::explanation_context(&v)))
            .map_err(|e| e.code),
        [command, path] if command == "watch-evaluate" => storage::read_json(&PathBuf::from(path))
            .and_then(|v| {
                let r: watch::Rule = serde_json::from_value(v["rule"].clone())
                    .map_err(|_| error::AppError::bad("invalid_rule", "规则格式无效"))?;
                let now = chrono::DateTime::parse_from_rfc3339(v["now"].as_str().unwrap_or(""))
                    .map_err(|_| error::AppError::bad("invalid_time", "时间无效"))?
                    .with_timezone(&chrono::Utc);
                if r.kind == "announcement" {
                    watch::announcements(&r, &v["state"], &v["rows"], now)
                } else {
                    watch::evaluate(&r, &v["state"], &v["quote"], now)
                }
            })
            .map(|v| println!("{v}"))
            .map_err(|e| e.code),
        [command, path, now] if command == "bar-cache-policy" => match (
            storage::read_json(&PathBuf::from(path)),
            chrono::DateTime::parse_from_rfc3339(now),
        ) {
            (Ok(v), Ok(now)) => {
                println!(
                    "{}",
                    market::bar_policy(&v["quote"], &v["bars"], now.with_timezone(&chrono::Utc))
                );
                Ok(())
            }
            _ => Err("invalid_input".into()),
        },
        [command, path] if command == "data-coverage" => storage::read_json(&PathBuf::from(path))
            .and_then(|v| {
                let q: Vec<(&str, String)> = v["query"]
                    .as_object()
                    .into_iter()
                    .flat_map(|m| m.iter())
                    .map(|(k, v)| (k.as_str(), v.as_str().unwrap_or("").to_owned()))
                    .collect();
                data_gateway::coverage(v["path"].as_str().unwrap_or(""), &q, &v["response"])
            })
            .map(|v| println!("{v}"))
            .map_err(|e| e.code),
        [command, path] if command == "data-runtime-probe" => {
            match (
                config::Config::load(),
                storage::read_json(&PathBuf::from(path)),
            ) {
                (Ok(config), Ok(input)) => data_gateway::probe(config, input)
                    .await
                    .map(|v| println!("{v}"))
                    .map_err(|e| e.code),
                _ => Err("probe_input_invalid".into()),
            }
        }
        [command, path] if command == "research-input-capture" => {
            let config = config::Config::load();
            config.and_then(|config|storage::read_json(&PathBuf::from(path)).map_err(|e|e.code).and_then(|snapshot| {
                let context=model::research_context(&snapshot);
                let request=serde_json::json!({"messages":[{"role":"user","content":context.to_string()}]});
                research_inputs::capture(&config,&context,&request).map(|value|println!("{value}")).map_err(|e|e.code)
            }))
        }
        [command, provider, path] if command == "model-cli-parse" => fs::read_to_string(path)
            .map_err(|_| "cannot read cli fixture".to_string())
            .and_then(|text| model_gateway::parse_cli(provider, &text).map_err(|e| e.code))
            .map(|value| println!("{value}")),
        [command, stage, path] if command == "industry-evidence" => {
            storage::read_json(&PathBuf::from(path))
                .map(|raw| println!("{}", workflows::industry_evidence(&raw, stage)))
                .map_err(|error| error.code)
        }
        [command, operation, path] if command == "industry-source-normalize" => {
            storage::read_json(&PathBuf::from(path))
                .and_then(|raw| industry_data::normalize(operation, &raw))
                .map(|value| println!("{value}"))
                .map_err(|error| error.code)
        }
        [command,path,now] if command=="limit-up-retain"=>storage::read_json(&PathBuf::from(path)).and_then(|v| {
            let at=chrono::DateTime::parse_from_rfc3339(now).map_err(|_|error::AppError::bad("invalid_time","时间无效"))?.with_timezone(&chrono::Utc);
            Ok(limit_up::retain_previous(&v["previous"],&v["current"],at).unwrap_or(serde_json::Value::Null))
        }).map(|v|println!("{v}")).map_err(|e|e.code),
        [command,path] if command=="limit-up-history-check"=>storage::read_json(&PathBuf::from(path)).map(|v| {
            let ids=v["ids"].as_array().into_iter().flatten().filter_map(|s|s.as_str()).collect::<Vec<_>>();
            let valid=chrono::NaiveDate::parse_from_str(v["date"].as_str().unwrap_or(""),"%Y-%m-%d").is_ok_and(|d|limit_up::history_complete(&v["raw"],&ids,d,v["direction"]=="down"));
            println!("{}",serde_json::json!({"complete":valid}));
        }).map_err(|e|e.code),
        [command, path, now] if command == "limit-up-normalize" => {
            match (
                storage::read_json(&PathBuf::from(path)),
                chrono::DateTime::parse_from_rfc3339(now),
            ) {
                (Ok(v), Ok(n)) => {
                    println!("{}", limit_up::normalize(&v, n.with_timezone(&chrono::Utc)));
                    Ok(())
                }
                _ => Err("invalid_limit_up_input".into()),
            }
        }
        [command, query, text] if command == "news-match" => {
            println!("{}", intelligence::news_matches(query, text));
            Ok(())
        }
        [command, query, path] if command == "news-filter" => {
            storage::read_json(&PathBuf::from(path))
                .and_then(|value| {
                    let mut items = value.as_array().cloned().ok_or_else(|| {
                        error::AppError::bad("invalid_news_items", "资讯须为数组")
                    })?;
                    intelligence::filter_news(&mut items, query);
                    Ok(serde_json::json!(items))
                })
                .map(|value| println!("{value}"))
                .map_err(|e| e.code)
        }
        [command, id, name] if command == "sector-query" => {
            println!("{}", hub::sector_query(id, name));
            Ok(())
        }
        [command, query] if command == "news-keywords" => {
            println!("{}", serde_json::json!(intelligence::news_keywords(query)));
            Ok(())
        }
        [command, path] if command == "trade-image-completion" => {
            storage::read_json(&PathBuf::from(path))
                .and_then(|v| portfolio::images::completion(&v))
                .map(|v| println!("{v}"))
                .map_err(|e| e.code)
        }
        [command, path, scope] if command == "screening-index-page" => {
            match storage::read_json(&PathBuf::from(path)) {
                Ok(v) => screening::index_page(&v, scope)
                    .map(|v| println!("{v}"))
                    .map_err(|e| e.code),
                Err(e) => Err(e.code),
            }
        }
        [command, path] if command == "workflow-context" || command == "news-context" => {
            storage::read_json(&PathBuf::from(path))
                .map(|v| {
                    println!(
                        "{}",
                        if command == "workflow-context" {
                            workflows::public_context(&v)
                        } else {
                            intelligence::digest_context(&v)
                        }
                    )
                })
                .map_err(|e| e.code)
        }
        [command, path, bundle] if command == "news-validate" || command == "news-completion" => {
            match (
                storage::read_json(&PathBuf::from(path)),
                storage::read_json(&PathBuf::from(bundle)),
            ) {
                (Ok(v), Ok(b)) => {
                    if command == "news-validate" {
                        intelligence::validate_digest(&v, &b).map_err(|e| e.code)
                    } else {
                        intelligence::parse_digest_completion(&v, &b)
                            .map(|v| println!("{v}"))
                            .map_err(|e| e.code)
                    }
                }
                _ => Err("invalid_news_input".into()),
            }
        }
        [command, source, path, now] if command == "news-parse" => {
            match (
                fs::read_to_string(path),
                chrono::DateTime::parse_from_rfc3339(now),
            ) {
                (Ok(xml), Ok(n)) => {
                    intelligence::parse_feed(source, &xml, n.with_timezone(&chrono::Utc))
                        .map(|v| println!("{v}"))
                        .map_err(|e| e.code)
                }
                _ => Err("invalid_news_input".into()),
            }
        }
        [command, path, symbols, now] if command == "hub-quotes" => {
            match (
                storage::read_json(&PathBuf::from(path)),
                chrono::DateTime::parse_from_rfc3339(now),
            ) {
                (Ok(raw), Ok(n)) => {
                    let ids = symbols
                        .split(',')
                        .map(|s| (s.to_string(), s.to_string()))
                        .collect::<Vec<_>>();
                    println!(
                        "{}",
                        hub::normalize_quotes(&raw, &ids, n.with_timezone(&chrono::Utc))
                    );
                    Ok(())
                }
                _ => Err("invalid_hub_input".into()),
            }
        }
        [command, breadth, turnover, sectors, now] if command == "hub-overview" => {
            match (
                storage::read_json(&PathBuf::from(breadth)),
                storage::read_json(&PathBuf::from(turnover)),
                storage::read_json(&PathBuf::from(sectors)),
                chrono::DateTime::parse_from_rfc3339(now),
            ) {
                (Ok(b), Ok(t), Ok(s), Ok(n)) => {
                    println!(
                        "{}",
                        hub::normalize_overview(&b, &t, &s, n.with_timezone(&chrono::Utc))
                    );
                    Ok(())
                }
                _ => Err("invalid_hub_input".into()),
            }
        }
        [command, path] if command == "hub-members" => {
            match storage::read_json(&PathBuf::from(path)) {
                Ok(v) => {
                    if let Some(rows) = v.as_array() {
                        println!("{}", serde_json::json!(hub::normalize_members(rows)));
                        Ok(())
                    } else {
                        Err("invalid_members".into())
                    }
                }
                Err(e) => Err(e.code),
            }
        }
        [command, path]
            if matches!(
                command.as_str(),
                "screening-validate" | "screening-completion"
            ) =>
        {
            match storage::read_json(&PathBuf::from(path)) {
                Ok(value) => {
                    let result = if command == "screening-validate" {
                        screening::validate_plan(&value)
                    } else {
                        screening::parse_completion(&value)
                    };
                    result.map(|v| println!("{v}")).map_err(|e| e.code)
                }
                Err(e) => Err(e.code),
            }
        }
        [command, snapshot, rules] if command == "screening-check" => {
            let snapshot = storage::read_json(&PathBuf::from(snapshot));
            let rules = fs::read(rules)
                .ok()
                .and_then(|b| serde_json::from_slice::<Vec<screening::ScreeningRule>>(&b).ok());
            match (snapshot, rules) {
                (Ok(s), Some(r)) => screening::screen(&s, &r)
                    .map(|v| println!("{v}"))
                    .map_err(|e| e.code),
                _ => Err("invalid_screening_input".into()),
            }
        }
        [command, row, meta, now] if command == "screening-quote" => {
            match (
                storage::read_json(&PathBuf::from(row)),
                storage::read_json(&PathBuf::from(meta)),
                chrono::DateTime::parse_from_rfc3339(now),
            ) {
                (Ok(r), Ok(m), Ok(n)) => {
                    println!(
                        "{}",
                        screening::quote_metrics(&r, &m, n.with_timezone(&chrono::Utc))
                    );
                    Ok(())
                }
                _ => Err("invalid_screening_input".into()),
            }
        }
        [flag] if flag == "--version" => {
            println!("sparkdata-studio {}", env!("CARGO_PKG_VERSION"));
            Ok(())
        }
        [command, path] if command == "analyze" => {
            let result = fs::read(path)
                .map_err(|_| "cannot read analysis input".to_string())
                .and_then(|bytes| {
                    serde_json::from_slice::<analytics::AnalysisInput>(&bytes)
                        .map_err(|_| "invalid analysis input".into())
                })
                .and_then(|input| analytics::analyze(&input));
            match result {
                Ok(value) => {
                    println!("{value}");
                    Ok(())
                }
                Err(error) => Err(error),
            }
        }
        [command, output, snapshot]
            if matches!(command.as_str(), "validate-report" | "validate-completion") =>
        {
            let value = storage::read_json(&PathBuf::from(output));
            let snapshot = storage::read_json(&PathBuf::from(snapshot));
            match (value, snapshot) {
                (Ok(value), Ok(snapshot)) => {
                    if command == "validate-completion" {
                        model::parse_completion(&value, &snapshot)
                            .map(|_| ())
                            .map_err(|e| e.code)
                    } else {
                        model::validate_output(&value, &snapshot).map_err(|e| e.code)
                    }
                }
                _ => Err("cannot read report fixtures".into()),
            }
        }
        [command, snapshot, rules] if command == "review-check" => {
            let snapshot = storage::read_json(&PathBuf::from(snapshot));
            let rules = std::fs::read(rules)
                .ok()
                .and_then(|b| serde_json::from_slice::<Vec<review::Rule>>(&b).ok());
            match (snapshot, rules) {
                (Ok(s), Some(r)) => match review::screen(&s, &r) {
                    Ok(v) => {
                        println!("{v}");
                        Ok(())
                    }
                    Err(e) => Err(e.code),
                },
                _ => Err("invalid_review_input".into()),
            }
        }
        [command, record, snapshot, now] if command == "review-evaluate" => {
            let record = std::fs::read(record)
                .ok()
                .and_then(|b| serde_json::from_slice::<review::ConditionRecord>(&b).ok());
            let snapshot = storage::read_json(&PathBuf::from(snapshot));
            let now = chrono::DateTime::parse_from_rfc3339(now);
            match (record, snapshot, now) {
                (Some(r), Ok(s), Ok(n)) => {
                    match review::evaluate(&r, Some(&s), n.with_timezone(&chrono::Utc)) {
                        Ok(v) => {
                            println!("{v}");
                            Ok(())
                        }
                        Err(e) => Err(e.code),
                    }
                }
                _ => Err("invalid_review_input".into()),
            }
        }
        [command,path] if command=="model-cited-context"=>storage::read_json(&PathBuf::from(path)).map(|v|println!("{}",model::cited_context(&v))).map_err(|e|e.code),
        [command,path,snapshot] if command=="model-cited-completion"=>match (storage::read_json(&PathBuf::from(path)),storage::read_json(&PathBuf::from(snapshot))) {
            (Ok(raw),Ok(input))=>model::parse_cited_completion(&raw,&input).map(|v|println!("{v}")).map_err(|e|e.code),_=>Err("invalid_input".into())
        },
        [command, path] if command == "model-context" => {
            match storage::read_json(&PathBuf::from(path)) {
                Ok(snapshot) => {
                    println!("{}", model::research_context(&snapshot));
                    Ok(())
                }
                Err(e) => Err(e.code),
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
                    "usage: sparkdata-studio [--version | --window | --browser | serve [--bind 127.0.0.1:8787] [--window|--open|--browser|--no-browser]]"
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
