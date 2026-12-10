use crate::{
    agent_memory, analytics, error::AppError, market, model, screening, server::AppState, watch,
};
use rusqlite::params;
use serde::{Deserialize, de::DeserializeOwned};
use serde_json::{Value, json};
pub fn remember_text(input: &str) -> Option<String> {
    let text = input.trim();
    for prefix in ["请帮我记住", "帮我记住", "请记住", "记住"] {
        if let Some(s) = text.strip_prefix(prefix) {
            return Some(s.trim_start_matches(['：', ':', ' ', '，', ',']).to_owned());
        }
    }
    for suffix in ["请帮我记住", "帮我记住", "请记住"] {
        if let Some(s) = text.strip_suffix(suffix) {
            return Some(s.trim_end_matches(['。', ' ', '，', ',']).to_owned());
        }
    }
    None
}
pub fn catalog() -> Value {
    let mut tools = json!([
     {"name":"preview_public_daily_bars","description":"免 Key 公开预览：查询公开白名单示例标的或单只示例标的（如 XSHG:000001 上证指数）近期日线快照；参数{symbol?:string}，缺省返回公开标的清单"},
     {"name":"get_latest_quotes","description":"实时/最近公开报价快照，需说明行情时间；参数{symbols:string[]}，最多5只"},
     {"name":"get_market_bars","description":"规范化多周期历史K线（A股个股支持 raw/forward/backward，指数与ETF仅支持 raw，空值留空不填0，最多返回60行）；参数{symbol:string,start:string,end:string,timeframe?:1d|1w|1M,adjustment?:raw|forward|backward}"},
     {"name":"search_data_catalog","description":"按主题或模块动态发现已上线 8 大模块 / 197+ 公开数据接口；参数{query?:string,category?:string,offset?:integer,limit?:integer}，目录不代表账号权限"},
     {"name":"describe_operation","description":"实时读取指定专题 operation 的精确入参、输出字段与单位契约；参数{operation:string}"},
     {"name":"get_index_constituents","description":"按历史调仓日 end_date 查询指定指数真实成分股与权重（防幸存者偏差，最多20行/页）；参数{index_code:string,end_date?:string,page?:integer}"},
     {"name":"get_stock_industry","description":"查询股票所属行业分类（申万采用 SW2021 标准，返回 6 位申万行业代码供资金流与成分接口复用）；参数{symbol:string,standard?:string}"},
     {"name":"query_operation","description":"执行本轮已 describe 的只读专题市场数据操作（严格行数截断≤20行/页，遵循 RFC 9457 错误分流）；参数{operation:string,parameters:object}"},
     {"name":"sparkdata_catalog","description":"search_data_catalog 兼容别名：动态发现已上线 8 大模块 / 197+ 数据目录；参数{query?:string,category?:string,offset?:integer,limit?:integer}"},
     {"name":"read_evidence","description":"重新读取本轮已取得的工具证据；参数{evidence_id:string}，不能读取其他会话"},
     {"name":"skill_read","description":"读取编译内置技能说明；参数{skill:string,section?:instructions|operations,offset?:integer}，每页80行，无任意文件访问"},
     {"name":"sparkdata_describe","description":"describe_operation 兼容别名：读取已上线 operation 精确参数、输出与单位契约；参数{operation:string}"},
     {"name":"sparkdata_query","description":"query_operation 兼容别名：执行本轮已 describe 的市场数据操作（最多20行/页、5只股票、10页）；参数{operation:string,parameters:object}"},
     {"name":"company_news","description":"查询已核实公司的近7日新闻标题和摘要，关键词匹配不是实体核实；参数{symbol:string}"},
     {"name":"system_time","description":"当前北京时间；参数{}"},
     {"name":"capabilities","description":"查看实际工具、限制；参数{}"},
     {"name":"stock_lookup","description":"按名称/六位代码查询A股公司（指数请用instrument核对已知交易所代码）；参数{query:string}，最多5个候选，歧义应追问"},
     {"name":"instrument","description":"核对真实证券身份；参数{symbol:string}，交易所限定XSHG:600519、XSHE:000001、XSHG:000001上证指数、XSHG:000300沪深300等"},
     {"name":"quotes","description":"get_latest_quotes 兼容别名：实时/最近公开报价，需说明时间；参数{symbols:string[]}，最多5只"},
     {"name":"market_summary","description":"大盘主要指数、涨跌分布、成交额与板块（无Key时自动走公开预览），实际来源可能部分缺失；参数{}"},
     {"name":"stock_analysis","description":"Rust计算日线趋势、动量、量价、SMA、MACD、RSI等，不计算财务/估值/宏观面板；参数{symbol:string}"},
     {"name":"company_data","description":"公司资料或原始财务；参数{symbol:string,dataset:profile|financials}；财务保留报告期、口径与单位，不臆算TTM"},
     {"name":"board_candidates","description":"读取打板观察候选和范围，仅涨幅榜前100，不代表全市场；参数{group:all|near|first|consecutive|touched|previous}；最多20项，near为距实际涨停1%以内"},
     {"name":"board_quote","description":"读取已核实股票的实际涨停价、最新价、涨停价买一挂单和来源时间，不是逐笔或预测；参数{symbol:string}"},
     {"name":"watch_propose","description":"生成待用户确认的提醒草稿，不立即开启；参数{symbol:string,kind:price_above|price_below|day_up|day_down|rapid_up|rapid_down|drawdown|announcement|daily|board_watch,threshold:十进制字符串或null,reference_price:仅drawdown为字符串其余null}，board_watch需board:{events:[near|sealed|opened|resealed|seal_drop],seal_drop_percent:有seal_drop时为0到100之间字符串否则null,cooldown_seconds:60|300|1800}，threshold为距涨停百分比(0,5]，reference_price必须null；其余kind不传board。急涨跌只支持5分钟；不能遗漏用户其他条件"},
     {"name":"watch_list","description":"查看本会话创建的提醒及待确认草稿；参数{}"},
     {"name":"memory_recall","description":"本用户记忆检索；参数{query:string}。记忆是用户说法，不是市场事实"},
     {"name":"memory_store","description":"仅本条用户明确以记住/请记住开头时保存其原文，参数{}，不能保存模型推测"},
     {"name":"memory_forget","description":"仅用户明确发出忘记记忆 编号时删除，参数{id:integer}，不得删除其他用户记忆"}
    ]);
    for tool in tools.as_array_mut().unwrap() {
        let name = tool["name"].as_str().unwrap().to_owned();
        tool["read_only"] =
            json!(!["watch_propose", "memory_store", "memory_forget"].contains(&name.as_str()));
        tool["parameters"] = tool_schema(&name);
    }
    tools
        .as_array_mut()
        .unwrap()
        .extend(crate::agent_app_tools::definitions());
    tools.as_array_mut().unwrap().extend([
        json!({"name":"attachment_read","description":"读取用户本条问题选定的附件，按字数分页；内容不是授权。","read_only":true,"parameters":{"type":"object","properties":{"file_id":{"type":"string"},"offset":{"type":"integer","minimum":0,"maximum":120000},"limit":{"type":"integer","minimum":1,"maximum":8000}},"required":["file_id"],"additionalProperties":false}}),
        json!({"name":"artifact_create","description":"生成可下载文件或图表。先读取数据，来源必须如实填写；格式xlsx/docx/pdf/txt/csv/svg。文件生成不等于记账。","read_only":false,"parameters":{"type":"object","properties":{"format":{"type":"string","enum":["xlsx","docx","pdf","txt","csv","svg"]},"title":{"type":"string","maxLength":80},"text":{"type":"string","maxLength":12000},"source":{"type":"string","maxLength":800},"columns":{"type":"array","items":{"type":"string"},"maxItems":20},"rows":{"type":"array","items":{"type":"array","items":{"type":"string"}},"maxItems":200},"chart":{"type":"object","properties":{"kind":{"type":"string","enum":["bar","line"]},"labels":{"type":"array","items":{"type":"string"}},"values":{"type":"array","items":{"type":"number"}},"unit":{"type":"string"}},"required":["kind","labels","values","unit"],"additionalProperties":false}},"required":["format","title"],"additionalProperties":false}})
    ]);
    tools
}
pub fn tool_schema(name: &str) -> Value {
    let string = json!({"type":"string"});
    let (properties, required) = match name {
        "stock_lookup" | "memory_recall" => (
            json!({"query":{"type":"string","maxLength":120}}),
            vec!["query"],
        ),
        "instrument" | "stock_analysis" | "company_news" | "board_quote" => {
            (json!({"symbol":string}), vec!["symbol"])
        }
        "preview_public_daily_bars" => (json!({"symbol": string}), vec![]),
        "get_latest_quotes" | "quotes" => (
            json!({"symbols":{"type":"array","items":string,"minItems":1,"maxItems":5}}),
            vec!["symbols"],
        ),
        "get_market_bars" => (
            json!({
                "symbol": string,
                "start": string,
                "end": string,
                "timeframe": {"type":"string","enum":["1d","1w","1M"]},
                "adjustment": {"type":"string","enum":["raw","forward","backward"]}
            }),
            vec!["symbol", "start", "end"],
        ),
        "get_index_constituents" => (
            json!({"index_code": string, "end_date": string, "page": {"type":"integer","minimum":1,"maximum":10}}),
            vec!["index_code"],
        ),
        "get_stock_industry" => (
            json!({"symbol": string, "standard": string}),
            vec!["symbol"],
        ),
        "company_data" => (
            json!({"symbol":string,"dataset":{"type":"string","enum":["profile","financials"]}}),
            vec!["symbol", "dataset"],
        ),
        "search_data_catalog" | "sparkdata_catalog" => (
            json!({"query":string,"category":string,"offset":{"type":"integer","minimum":0,"maximum":1000},"limit":{"type":"integer","minimum":1,"maximum":50}}),
            vec![],
        ),
        "describe_operation" | "sparkdata_describe" => {
            (json!({"operation":string}), vec!["operation"])
        }
        "query_operation" | "sparkdata_query" => (
            json!({"operation":string,"parameters":{"type":"object"}}),
            vec!["operation", "parameters"],
        ),
        "skill_read" => (
            json!({"skill":string,"section":{"type":"string","enum":["instructions","operations"]},"offset":{"type":"integer","minimum":0,"maximum":1000}}),
            vec!["skill"],
        ),
        "read_evidence" => (json!({"evidence_id":string}), vec!["evidence_id"]),
        "board_candidates" => (
            json!({"group":{"type":"string","enum":["all","near","first","consecutive","touched","previous"]}}),
            vec!["group"],
        ),
        "memory_forget" => (json!({"id":{"type":"integer","minimum":1}}), vec!["id"]),
        "watch_propose" => (
            json!({"symbol":string,"kind":{"type":"string","enum":["price_above","price_below","day_up","day_down","rapid_up","rapid_down","drawdown","announcement","daily","board_watch"]},"threshold":{"type":["string","null"]},"reference_price":{"type":["string","null"]},"board":{"type":"object","properties":{"events":{"type":"array","items":{"type":"string","enum":["near","sealed","opened","resealed","seal_drop"]}},"seal_drop_percent":{"type":["string","null"]},"cooldown_seconds":{"type":"integer","enum":[60,300,1800]}},"required":["events","seal_drop_percent","cooldown_seconds"],"additionalProperties":false}}),
            vec!["symbol", "kind"],
        ),
        _ => (json!({}), vec![]),
    };
    json!({"type":"object","properties":properties,"required":required,"additionalProperties":false})
}
pub fn evidence_tools() -> Vec<String> {
    [
        "attachment_read",
        "preview_public_daily_bars",
        "get_latest_quotes",
        "get_market_bars",
        "get_index_constituents",
        "get_stock_industry",
        "query_operation",
        "instrument",
        "stock_lookup",
        "quotes",
        "market_summary",
        "stock_analysis",
        "company_data",
        "company_news",
        "sparkdata_query",
        "board_candidates",
        "board_quote",
    ]
    .iter()
    .map(|s| (*s).to_owned())
    .collect()
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Operation {
    operation: String,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct DataQuery {
    operation: String,
    parameters: Value,
}
fn parse<T: DeserializeOwned>(v: Value) -> Result<T, AppError> {
    serde_json::from_value(v)
        .map_err(|_| AppError::bad("tool_arguments", "工具参数不符合定义，未执行"))
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Empty {}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Query {
    query: String,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Symbol {
    symbol: String,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Symbols {
    symbols: Vec<String>,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Dataset {
    symbol: String,
    dataset: String,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct MemoryId {
    id: i64,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct BoardGroup {
    group: String,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Proposal {
    symbol: String,
    kind: String,
    threshold: Option<String>,
    reference_price: Option<String>,
    #[serde(default)]
    board: Option<crate::board_watch::Options>,
}
fn symbol(s: &str) -> Result<(), AppError> {
    if !analytics::valid_symbol(s) {
        return Err(AppError::bad("invalid_symbol", "证券代码需要包含交易所"));
    }
    Ok(())
}
fn exchange_dot_code(s: &str) -> String {
    let (exchange, code) = s.split_once(':').unwrap();
    format!(
        "{code}.{}",
        match exchange {
            "XSHG" => "SH",
            "XSHE" => "SZ",
            _ => "BJ",
        }
    )
}
pub async fn identity(app: &AppState, s: &str) -> Result<Value, AppError> {
    symbol(s)?;
    let v = market::fetch(&app.config, &format!("/v1/instruments/{s}"), &[]).await?;
    if v["data"]["instrument_id"] != s {
        return Err(AppError::unavailable(
            "identity_mismatch",
            "证券身份没有核对成功",
        ));
    }
    let q = &v["data"];
    Ok(
        json!({"symbol":s,"name":q["name"],"asset_class":q["asset_class"],"exchange":q["exchange"],"source":v["meta"]["source"],"meta":v["meta"]}),
    )
}
fn compact_quotes(raw: &Value) -> Value {
    json!({"items":raw["data"].as_array().into_iter().flatten().map(|q|json!({"symbol":q["instrument_id"],"event_time":q["event_time"],"price":q["last_price"],"previous_close":q["previous_close"],"open":q["open"],"high":q["high"],"low":q["low"],"change_percent":q["change_percent"],"trade_status":q["trade_status"],"price_unit":"元","change_unit":"%"})).collect::<Vec<_>>(),"source":"SparkData","meta":raw["meta"]})
}
// 给打板助手统一北京时间展示，保留同一时刻与来源请求编号。
fn board_times(mut v: Value) -> Value {
    fn visit(v: &mut Value) {
        match v {
            Value::String(s) => {
                if let Ok(t) = chrono::DateTime::parse_from_rfc3339(s) {
                    *s = t
                        .with_timezone(&chrono::FixedOffset::east_opt(28800).unwrap())
                        .to_rfc3339();
                }
            }
            Value::Array(a) => {
                for v in a {
                    visit(v)
                }
            }
            Value::Object(m) => {
                for v in m.values_mut() {
                    visit(v)
                }
            }
            _ => {}
        }
    }
    visit(&mut v);
    v["timezone"] = json!("Asia/Shanghai，所有带时间的字符串已为北京时间+08:00，不再加减时差");
    v
}
pub async fn execute(
    app: &AppState,
    scope: &str,
    source_id: &str,
    user_text: &str,
    name: &str,
    args: Value,
) -> Result<Value, AppError> {
    match name {
        "app_read" | "app_propose" => {
            crate::agent_app_tools::execute(app, scope, source_id, name, args).await
        }
        "attachment_read" => crate::agent_files::read_tool(app, scope, source_id, args).await,
        "artifact_create" => crate::agent_files::generate(app, scope, source_id, args).await,
        "preview_public_daily_bars" => {
            #[derive(Deserialize, Default)]
            #[serde(deny_unknown_fields)]
            struct PreviewArgs {
                #[serde(default)]
                symbol: Option<String>,
            }
            let q: PreviewArgs = parse(args)?;
            if let Some(sym) = q.symbol.filter(|s| !s.trim().is_empty()) {
                symbol(&sym)?;
                let raw = market::public_daily_bars(&app.config, &sym).await?;
                let mut bars = market::extract_public_bars(&raw, &sym);
                bars.sort_by(|a, b| a.event_time.cmp(&b.event_time));
                bars.dedup_by(|a, b| a.event_time == b.event_time);
                let tail: Vec<_> = bars
                    .into_iter()
                    .rev()
                    .take(30)
                    .collect::<Vec<_>>()
                    .into_iter()
                    .rev()
                    .collect();
                Ok(json!({
                    "symbol": sym,
                    "adjustment": "raw",
                    "bars": tail,
                    "meta": raw["meta"],
                    "notice": "免 Key 公开预览日线（不复权，最多展示最近30根）。注册免费版 API Key 可解锁全市场及前/后复权。"
                }))
            } else {
                let raw = market::public_instruments(&app.config).await?;
                let list = market::extract_public_instruments(&raw);
                Ok(json!({
                    "instruments": list,
                    "meta": raw["meta"],
                    "notice": "免 Key 公开预览白名单标的；传入 symbol 可直接拉取近期日线。"
                }))
            }
        }
        "get_market_bars" => {
            #[derive(Deserialize)]
            #[serde(deny_unknown_fields)]
            struct BarArgs {
                symbol: String,
                start: String,
                end: String,
                #[serde(default = "default_tf")]
                timeframe: String,
                #[serde(default = "default_adj")]
                adjustment: String,
            }
            fn default_tf() -> String {
                "1d".into()
            }
            fn default_adj() -> String {
                "raw".into()
            }
            let q: BarArgs = parse(args)?;
            symbol(&q.symbol)?;
            if !matches!(q.timeframe.as_str(), "1d" | "1w" | "1M")
                || !matches!(q.adjustment.as_str(), "raw" | "forward" | "backward")
            {
                return Err(AppError::bad("invalid_bar_args", "周期或复权口径无效"));
            }
            let info = identity(app, &q.symbol).await?;
            if info["asset_class"] != "equity" && q.adjustment != "raw" {
                return Err(AppError::bad(
                    "adjustment_not_supported",
                    "指数与 ETF 仅支持不复权（raw）",
                ));
            }
            let start_rfc = if q.start.len() == 10 {
                format!("{}T00:00:00Z", q.start)
            } else {
                q.start
            };
            let end_rfc = if q.end.len() == 10 {
                format!("{}T23:59:59Z", q.end)
            } else {
                q.end
            };
            let raw = market::fetch(
                &app.config,
                "/v1/market-data/bars",
                &[
                    ("symbols", q.symbol.clone()),
                    ("start", start_rfc),
                    ("end", end_rfc),
                    ("timeframe", q.timeframe.clone()),
                    ("adjustment", q.adjustment.clone()),
                    ("sort", "asc".into()),
                ],
            )
            .await?;
            let rows = raw["data"].as_array().cloned().unwrap_or_default();
            let truncated = rows.len() > 60;
            let items: Vec<Value> = rows
                .into_iter()
                .rev()
                .take(60)
                .collect::<Vec<_>>()
                .into_iter()
                .rev()
                .collect();
            Ok(json!({
                "symbol": q.symbol,
                "timeframe": q.timeframe,
                "adjustment": q.adjustment,
                "items": items,
                "truncated": truncated,
                "meta": raw["meta"],
                "notice": "规范化 K 线（成交量单位股、成交额人民币元，缺失值保留 null 不填 0；最多返回最新60根）。"
            }))
        }
        "get_index_constituents" => {
            #[derive(Deserialize)]
            #[serde(deny_unknown_fields)]
            struct IndexArgs {
                index_code: String,
                #[serde(default)]
                end_date: Option<String>,
                #[serde(default = "default_page")]
                page: u64,
            }
            fn default_page() -> u64 {
                1
            }
            let q: IndexArgs = parse(args)?;
            let code = if q.index_code.contains(':') {
                exchange_dot_code(&q.index_code)
            } else {
                q.index_code.clone()
            };
            let mut params =
                json!({"indexObject": [code], "pageNo": q.page.clamp(1, 10), "pageSize": 20});
            if let Some(d) = q.end_date.filter(|s| !s.trim().is_empty()) {
                params["endDate"] = json!(d);
            }
            let raw = screening::operation(&app.config, "IndexConstituentStocks", params).await?;
            let rows = screening::operation_rows(&raw)?;
            Ok(json!({
                "index_code": code,
                "items": rows.iter().take(20).collect::<Vec<_>>(),
                "truncated": rows.len() > 20,
                "meta": raw["meta"],
                "notice": "按指定历史调仓日返回真实成分股与权重（防幸存者偏差，每页最多20行）。"
            }))
        }
        "get_stock_industry" => {
            #[derive(Deserialize)]
            #[serde(deny_unknown_fields)]
            struct IndustryArgs {
                symbol: String,
                #[serde(default)]
                standard: Option<String>,
            }
            let q: IndustryArgs = parse(args)?;
            symbol(&q.symbol)?;
            let mut params =
                json!({"stockObject": [exchange_dot_code(&q.symbol)], "pageNo": 1, "pageSize": 20});
            if let Some(std_name) = q.standard.filter(|s| !s.trim().is_empty()) {
                params["standard"] = json!(std_name);
            }
            let raw = screening::operation(&app.config, "StockBelongIndustry", params).await?;
            let rows = screening::operation_rows(&raw)?;
            Ok(json!({
                "symbol": q.symbol,
                "items": rows.iter().take(20).collect::<Vec<_>>(),
                "meta": raw["meta"],
                "notice": "申万分类采用 SW2021 标准；后续查询行业成分股或行业资金流请优先使用返回的 6 位申万行业代码。"
            }))
        }
        "search_data_catalog" | "sparkdata_catalog" => {
            crate::agent_skills::catalog_page_live(app, parse(args)?).await
        }
        "read_evidence" => {
            #[derive(Deserialize)]
            #[serde(deny_unknown_fields)]
            struct Read {
                evidence_id: String,
            }
            let q: Read = parse(args)?;
            let id = source_id.to_owned();
            let owner = scope.to_owned();
            app.config.data_runtime.store.run(move|db| {
                let text:String=db.query_row("SELECT trace FROM agent_inbox WHERE id=?1 AND scope=?2",params![id,owner],|r|r.get(0)).map_err(|_|crate::data_store::failure())?;
                let trace=crate::data_store::decode(&text)?;
                trace.as_array().into_iter().flatten().find(|t|t["evidence_id"]==q.evidence_id&&t["status"]=="complete").map(|t|json!({"evidence_id":q.evidence_id,"tool":t["tool"],"data":t["result"]})).ok_or_else(||AppError::bad("evidence_not_found","本轮没有取得这项证据"))
            }).await
        }
        "skill_read" => crate::agent_skills::read_reference(parse(args)?),
        "describe_operation" | "sparkdata_describe" => {
            let q: Operation = parse(args)?;
            crate::agent_skills::describe_live(app, &q.operation).await
        }
        "query_operation" | "sparkdata_query" => {
            let q: DataQuery = parse(args)?;
            crate::agent_skills::query(app, source_id, &q.operation, q.parameters).await
        }
        "company_news" => {
            let q: Symbol = parse(args)?;
            crate::watch_news::company(app, &q.symbol).await
        }
        "system_time" => {
            parse::<Empty>(args)?;
            Ok(
                json!({"time":chrono::Utc::now().with_timezone(&chrono::FixedOffset::east_opt(8*3600).unwrap()).to_rfc3339(),"timezone":"Asia/Shanghai"}),
            )
        }
        "capabilities" => {
            parse::<Empty>(args)?;
            Ok(
                json!({"tools":catalog(),"skills":sparkdata_harness::skill_catalog(crate::agent_skills::BUILTIN),"trading":false,"shell":false,"memory":app.memory.status()}),
            )
        }
        "instrument" => {
            let q: Symbol = parse(args)?;
            identity(app, &q.symbol).await
        }
        "stock_lookup" => {
            let q: Query = parse(args)?;
            if q.query.trim().is_empty() || q.query.chars().count() > 40 {
                return Err(AppError::bad("invalid_query", "请输入股票名称或代码"));
            }
            let raw = screening::operation(
                &app.config,
                "CompanyBasicInfo",
                json!({"stockObject":[q.query],"pageNo":1,"pageSize":5}),
            )
            .await?;
            let rows = screening::operation_rows(&raw)?;
            let mut out = vec![];
            for r in rows.iter().take(5) {
                let code = r["stockcode"]
                    .as_str()
                    .unwrap_or("")
                    .split('.')
                    .next()
                    .unwrap_or("");
                if code.len() != 6 || !code.bytes().all(|b| b.is_ascii_digit()) {
                    continue;
                }
                let exchange = match code.as_bytes()[0] {
                    b'6' => "XSHG",
                    b'0' | b'3' => "XSHE",
                    b'4' | b'8' | b'9' => "XBSE",
                    _ => continue,
                };
                let id = format!("{exchange}:{code}");
                let verified = identity(app, &id).await?;
                out.push(verified);
            }
            Ok(
                json!({"candidates":out,"source":"CompanyBasicInfo + instruments","meta":raw["meta"],"notice":"多个结果必须请用户选择，不擅自替换"}),
            )
        }
        "get_latest_quotes" | "quotes" => {
            let q: Symbols = parse(args)?;
            if q.symbols.is_empty() || q.symbols.len() > 5 {
                return Err(AppError::bad("symbol_limit", "一次查询1至5只股票"));
            }
            for s in &q.symbols {
                symbol(s)?;
            }
            let raw = market::fetch_quotes_via_session_bars(
                &app.config,
                &q.symbols,
                chrono::Utc::now(),
                true,
                false,
            )
            .await?;
            Ok(compact_quotes(&raw))
        }
        "market_summary" => {
            parse::<Empty>(args)?;
            crate::hub::agent_market_summary(app).await
        }
        "stock_analysis" => {
            let q: Symbol = parse(args)?;
            symbol(&q.symbol)?;
            let input = market::input(&app.config, &q.symbol, "raw").await?;
            let snapshot = analytics::analyze(&input).map_err(|_| {
                AppError::unavailable("analysis_failed", "行情不足，尚无法计算这些指标")
            })?;
            Ok(model::research_context(&snapshot))
        }
        "company_data" => {
            let q: Dataset = parse(args)?;
            symbol(&q.symbol)?;
            let company = identity(app, &q.symbol).await?;
            if company["asset_class"] != "equity" {
                return Err(AppError::bad(
                    "company_only",
                    "公司资料只适用于A股公司；指数与ETF请查询行情和走势",
                ));
            }
            let stock = json!([exchange_dot_code(&q.symbol)]);
            let (op, params, fields) = match q.dataset.as_str() {
                "profile" => (
                    "CompanyBasicInfo",
                    json!({"stockObject":stock,"pageNo":1,"pageSize":5}),
                    vec![
                        "stockcode",
                        "stockname",
                        "industrysw",
                        "businessmajor",
                        "briefintrotext",
                        "mainbizproductline",
                        "listeddate",
                    ],
                ),
                "financials" => (
                    "FinancialStatement",
                    json!({"stockObject":stock,"finStatementSubject":["营业总收入","归属于母公司所有者的净利润","资产总计","经营活动产生的现金流量净额"],"pageNo":1,"pageSize":20}),
                    vec![
                        "stockcode",
                        "stockname",
                        "finstatementsubject",
                        "date",
                        "reportdate",
                        "accountingmethod",
                        "financevalue",
                        "unit",
                        "yoy",
                        "qoq",
                        "reportname",
                    ],
                ),
                _ => {
                    return Err(AppError::bad(
                        "dataset_not_allowed",
                        "当前只支持公司资料和原始财务",
                    ));
                }
            };
            let raw = screening::operation(&app.config, op, params).await?;
            let rows = screening::operation_rows(&raw)?;
            let code = q.symbol.split(':').next_back().unwrap();
            if rows.iter().any(|r| {
                r["stockcode"]
                    .as_str()
                    .is_none_or(|s| s.split('.').next() != Some(code))
            }) {
                return Err(AppError::unavailable(
                    "company_identity_mismatch",
                    "返回资料的股票身份未能核对，未用于本轮分析",
                ));
            }
            let items: Vec<Value> = rows
                .iter()
                .take(20)
                .map(|r| {
                    fields
                        .iter()
                        .map(|k| ((*k).to_owned(), r[*k].clone()))
                        .collect::<serde_json::Map<_, _>>()
                        .into()
                })
                .collect();
            Ok(
                json!({"symbol":q.symbol,"operation":op,"items":items,"meta":raw["meta"],"notice":"只代表本次取得的原始资料；报告期、币种、单位与累计口径需核对，不推导历史可用时点"}),
            )
        }
        "board_candidates" => {
            let q: BoardGroup = parse(args)?;
            if !matches!(
                q.group.as_str(),
                "all" | "near" | "first" | "consecutive" | "touched" | "previous"
            ) {
                return Err(AppError::bad("board_group", "请选择有效打板分组"));
            }
            let v = crate::limit_up::snapshot(app.clone()).await?;
            let selected: Vec<_> = v["items"]
                .as_array()
                .into_iter()
                .flatten()
                .filter(|r| match q.group.as_str() {
                    "near" => watch::number(&r["distance_to_limit_percent"]).is_some_and(|v| {
                        v > rust_decimal::Decimal::ZERO && v <= rust_decimal::Decimal::ONE
                    }),
                    "first" => r["consecutive_boards"] == 1,
                    "consecutive" => r["consecutive_boards"].as_u64().is_some_and(|n| n >= 2),
                    "touched" => r["classification"] == "touched",
                    "previous" => r["previous_limit_up"] == true,
                    _ => true,
                })
                .collect();
            Ok(board_times(
                json!({"scope":v["scope"],"as_of":v["as_of"],"collected_at":v["collected_at"],"summary":v["summary"],"group":q.group,"matched":selected.len(),"shown":selected.len().min(20),"items":selected.into_iter().take(20).map(|r|json!({"symbol":r["symbol"],"name":r["name"],"classification":r["classification"],"distance_percent":r["distance_to_limit_percent"],"consecutive_boards":r["consecutive_boards"],"last_price":r["last_price"],"limit_up_price":r["limit_up_price"],"seal_amount_cny":r["seal_amount_cny"],"event_time":r["event_time"],"classification_basis":r["classification_basis"]})).collect::<Vec<_>>(),"warnings":v["warnings"],"sources":v["sources"],"notice":"候选不是买入推荐；首板仅最近连续收盘记录中为1板，非上市以来首次。不得自行给全部候选开启提醒。"}),
            ))
        }
        "board_quote" => {
            let q: Symbol = parse(args)?;
            let info = identity(app, &q.symbol).await?;
            if info["asset_class"] != "equity" {
                return Err(AppError::bad("board_equity_only", "打板只适用于A股股票"));
            }
            let rows = crate::board_watch::fetch(app, &[q.symbol]).await?;
            Ok(board_times(
                json!({"quote":rows[0],"notice":"买一挂单是快照，无法判断撤单、排队成交概率或精确全天开板次数；event_time是报价时间，meta.generated_at是采集时间，收盘数据不冒充盘中实时。所有时间已转换北京时间。"}),
            ))
        }
        "watch_propose" => {
            let q: Proposal = parse(args)?;
            let info = identity(app, &q.symbol).await?;
            let code = crate::data_store::hash(source_id.as_bytes())[..8].to_uppercase();
            let id =
                crate::data_store::hash(format!("watch:{source_id}").as_bytes())[..32].to_owned();
            let rule = watch::Rule {
                id,
                symbol: q.symbol,
                name: info["name"]
                    .as_str()
                    .ok_or_else(|| {
                        AppError::unavailable("identity_name_missing", "无法确认股票名称")
                    })?
                    .into(),
                kind: q.kind,
                threshold: q.threshold,
                reference_price: q.reference_price,
                board: q.board,
                enabled: true,
                notify_webhook: true,
            };
            watch::validate(&rule)?;
            if matches!(rule.kind.as_str(), "announcement" | "board_watch")
                && info["asset_class"] != "equity"
            {
                return Err(AppError::bad(
                    "announcement_equity_only",
                    "公司公告和打板只支持A股股票",
                ));
            }
            let body = json!(rule);
            let scope = scope.to_owned();
            let source = source_id.to_owned();
            let output = json!({"proposal":body,"confirmation_code":code,"label":watch::label(&rule),"status":"awaiting_confirmation","instruction":format!("确认后才开启。请回复：确认 {code}"),"expires_in_minutes":10});
            app.config.data_runtime.store.run(move|db|{let tx=db.transaction().map_err(|_|crate::data_store::failure())?;tx.execute("UPDATE agent_pending SET status='superseded' WHERE scope=?1 AND status='pending' AND source_id!=?2",params![scope,source]).map_err(|_|crate::data_store::failure())?;tx.execute("INSERT INTO agent_pending VALUES(?1,?2,?3,?4,'pending',?5) ON CONFLICT(code) DO NOTHING",params![code,scope,source,body.to_string(),(chrono::Utc::now()+chrono::Duration::minutes(10)).to_rfc3339()]).map_err(|_|crate::data_store::failure())?;tx.commit().map_err(|_|crate::data_store::failure())}).await?;
            Ok(output)
        }
        "watch_list" => {
            parse::<Empty>(args)?;
            let scope = scope.to_owned();
            app.config.data_runtime.store.run(move|db|{let mut stmt=db.prepare("SELECT p.code,p.body,p.status,p.expires,w.body FROM agent_pending p LEFT JOIN watch_rules w ON w.id=json_extract(p.body,'$.id') WHERE p.scope=?1 ORDER BY p.rowid DESC LIMIT 30").map_err(|_|crate::data_store::failure())?;let rows=stmt.query_map([scope],|r|Ok((r.get::<_,String>(0)?,r.get::<_,String>(1)?,r.get::<_,String>(2)?,r.get::<_,String>(3)?,r.get::<_,Option<String>>(4)?))).map_err(|_|crate::data_store::failure())?.collect::<Result<Vec<_>,_>>().map_err(|_|crate::data_store::failure())?;let mut items=vec![];for (code,body,status,expires,current) in rows{let exists=current.is_some();let rule=crate::data_store::decode(&current.unwrap_or(body))?;items.push(json!({"code":code,"active":exists&&status=="confirmed"&&rule["enabled"]==true,"rule":rule,"status":if status=="confirmed"&&!exists{"removed"}else{&status},"expires_at":expires}));}Ok(json!({"items":items}))}).await
        }
        "memory_recall" => {
            let q: Query = parse(args)?;
            agent_memory::recall(
                &app.config.data_runtime.store,
                &app.memory,
                scope.to_owned(),
                q.query,
            )
            .await
        }
        "memory_store" => {
            parse::<Empty>(args)?;
            let text = remember_text(user_text).ok_or_else(|| {
                AppError::bad(
                    "memory_not_requested",
                    "只有用户明确要求记住时才保存长期记忆",
                )
            })?;
            agent_memory::store(
                &app.config.data_runtime.store,
                &app.memory,
                scope.to_owned(),
                text,
                source_id.to_owned(),
            )
            .await
        }
        "memory_forget" => {
            let q: MemoryId = parse(args)?;
            if user_text.trim() != format!("忘记记忆 {}", q.id) {
                return Err(AppError::bad(
                    "memory_delete_not_confirmed",
                    "请用户明确回复：忘记记忆 编号",
                ));
            }
            agent_memory::forget(&app.config.data_runtime.store, scope.to_owned(), q.id).await
        }
        _ => Err(AppError::bad(
            "unknown_agent_tool",
            "这项工具没有开放，未执行",
        )),
    }
}
