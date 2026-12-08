//! 应用操作使用既有业务入口；只有用户确认命令能执行写操作。
use crate::{data_store, error::AppError, server::AppState};
use rusqlite::{OptionalExtension, params};
use serde::Deserialize;
use serde_json::{Value, json};

pub fn definitions() -> Vec<Value> {
    let mut defs = vec![
        json!({"name":"app_read","description":"查询应用公开功能、行业目录、选股条件、自选或研究任务。不会读取私人持仓/账本/手记。","read_only":true,"parameters":{"type":"object","properties":{"view":{"type":"string","enum":["features","industries","screening_catalog","watchlist","research_jobs","research_report"]}},"required":["view"],"additionalProperties":false}}),
        json!({"name":"app_propose","description":"为应用动作创建待确认方案：增删自选、运行条件选股、创建公司或行业研究。先核对名称代码；研究会调用模型，用户确认后启动。不能确认自己的方案。","read_only":false,"parameters":{"type":"object","properties":{"action":{"type":"string","enum":["watchlist_add","watchlist_remove","company_research","industry_research","screen"]},"target":{"type":"string"},"question":{"type":"string","maxLength":1000},"criteria":{"type":"object","description":"仅screen使用，结构先app_read screening_catalog查看；{scope,symbols,rules,confirmed:true,offset:0,page_size:30}"}},"required":["action","target"],"additionalProperties":false}}),
    ];
    defs[0]["parameters"]["properties"]["id"] =
        json!({"type":"string","description":"research_report使用公司研究编号"});
    defs
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Read {
    view: String,
    #[serde(default)]
    id: Option<String>,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Proposal {
    action: String,
    target: String,
    #[serde(default)]
    question: String,
    #[serde(default)]
    criteria: Option<Value>,
}
pub async fn execute(
    app: &AppState,
    scope: &str,
    message: &str,
    tool: &str,
    args: Value,
) -> Result<Value, AppError> {
    if tool == "app_read" {
        let q: Read = serde_json::from_value(args)
            .map_err(|_| AppError::bad("app_arguments", "请选择要查看的功能"))?;
        return match q.view.as_str(){
            "features"=>Ok(json!({"read":["免Key公开预览与全市场行情","动态公开数据目录（8大模块/197+接口）","新闻","打板候选","行业目录","研究任务","当前选定附件"],"after_user_confirmation":["增删自选","条件选股","公司六阶段研究","行业五阶段研究","盯盘提醒与Webhook推送"],"create_files":["XLSX","DOCX","PDF","TXT","CSV","SVG柱状图/折线图"],"private_manual_entry":["我的股票：所选交易截图记账","复盘：选择交易并确认后进行AI复盘"],"not_available":["真实下单","任意网络/文件/系统命令","修改设置或密钥","自动读取已有私人账本"]})),
            "industries"=>Ok(crate::hub::industry_definitions()),
            "screening_catalog"=>Ok(crate::screening::catalog_value()),
            "watchlist"=>crate::server::agent_watchlist(app).await,
            "research_report"=>crate::workflows::agent_report(app,&q.id.ok_or_else(||AppError::bad("research_id","请提供公司研究编号"))?),
            "research_jobs"=>{app.config.data_runtime.store.run(|db|{let mut s=db.prepare("SELECT body FROM jobs WHERE kind IN ('company','industry','screening') ORDER BY updated DESC LIMIT 12").map_err(|_|data_store::failure())?;let rows=s.query_map([],|r|r.get::<_,String>(0)).map_err(|_|data_store::failure())?.collect::<Result<Vec<_>,_>>().map_err(|_|data_store::failure())?;Ok(json!({"items":rows.into_iter().filter_map(|s|serde_json::from_str::<Value>(&s).ok()).map(|v|json!({"id":v["id"],"kind":v["kind"],"target":v["target"],"status":v["status"],"cursor":v["cursor"],"stages":v["stages"]})).collect::<Vec<_>>()}))}).await},
            _=>Err(AppError::bad("app_view","不支持这项查看功能"))
        };
    }
    let q: Proposal = serde_json::from_value(args.clone())
        .map_err(|_| AppError::bad("app_arguments", "应用操作参数不符合要求"))?;
    if q.question.chars().count() > 1000 || !crate::agent::safe_text(&q.question) {
        return Err(AppError::bad(
            "app_question",
            "研究重点需在1000字内且不能包含密钥",
        ));
    }
    let label = match q.action.as_str() {
        "watchlist_add" | "watchlist_remove" | "company_research" => {
            if q.criteria.is_some() {
                return Err(AppError::bad("app_arguments", "这项操作不接受选股条件"));
            }
            let v = crate::agent_tools::identity(app, &q.target).await?;
            let name = v["name"]
                .as_str()
                .or_else(|| v["data"]["name"].as_str())
                .unwrap_or(&q.target);
            format!(
                "{}：{}（{}）{}",
                match q.action.as_str() {
                    "watchlist_add" => "加入自选",
                    "watchlist_remove" => "移出自选",
                    _ => "创建六步公司研究",
                },
                name,
                q.target,
                if q.action == "company_research" {
                    "；会调用本项目模型，后台完成后可在任务与资料查看"
                } else {
                    ""
                }
            )
        }
        "industry_research" => {
            if q.criteria.is_some() {
                return Err(AppError::bad("app_arguments", "行业研究不接受选股条件"));
            }
            let name = crate::workflows::job_target(app, "industry", &q.target)?;
            format!("创建五步行业研究：{name}；会调用本项目模型，可在任务与资料查看")
        }
        "screen" => {
            let c = crate::screening::checked_request(
                q.criteria
                    .clone()
                    .ok_or_else(|| AppError::bad("screen_criteria", "请先明确选股条件"))?,
            )?;
            let catalog = crate::screening::catalog_value();
            let rules = c["rules"]
                .as_array()
                .unwrap()
                .iter()
                .map(|r| {
                    let label = catalog["metrics"]
                        .as_array()
                        .unwrap()
                        .iter()
                        .find(|m| m["id"] == r["metric"])
                        .and_then(|m| m["label"].as_str())
                        .unwrap_or("指标");
                    let lower = r["min"]
                        .as_str()
                        .map(|n| {
                            format!(
                                "{}{}",
                                if r["min_inclusive"] == true {
                                    "至少"
                                } else {
                                    "大于"
                                },
                                n
                            )
                        })
                        .unwrap_or_default();
                    let upper = r["max"]
                        .as_str()
                        .map(|n| {
                            format!(
                                "{}{}",
                                if r["max_inclusive"] == true {
                                    "不超过"
                                } else {
                                    "小于"
                                },
                                n
                            )
                        })
                        .unwrap_or_default();
                    format!(
                        "{label} {lower} {upper}{}",
                        r["unit"].as_str().unwrap_or("")
                    )
                })
                .collect::<Vec<_>>()
                .join("；");
            let scope = catalog["scopes"]
                .as_array()
                .unwrap()
                .iter()
                .find(|s| s["id"] == c["scope"])
                .and_then(|s| s["label"].as_str())
                .unwrap_or("选定股票");
            format!("在{scope}中选股：{rules}。只显示满足项，资料缺失不算通过。")
        }
        _ => return Err(AppError::bad("app_action", "不支持这项应用操作")),
    };
    let code = data_store::hash(format!("{scope}:{message}:{}", args).as_bytes())[..12]
        .to_ascii_uppercase();
    let (owner, source) = (scope.to_owned(), message.to_owned());
    let code_copy = code.clone();
    let label_copy = label.clone();
    app.config.data_runtime.store.run(move|db|{
        db.execute("INSERT OR IGNORE INTO agent_app_pending(code,scope,source_id,body,label,status,expires) VALUES(?1,?2,?3,?4,?5,'pending',?6)",params![code_copy,owner,source,args.to_string(),label_copy,(chrono::Utc::now()+chrono::Duration::minutes(10)).to_rfc3339()]).map_err(|_|data_store::failure())?;Ok(())
    }).await?;
    Ok(
        json!({"confirmation_code":code,"label":label,"status":"pending","notice":"尚未执行，请用户回复 执行 确认码 或点击确认按钮。10分钟内有效"}),
    )
}
pub async fn confirm(app: &AppState, scope: &str, code: &str) -> Result<String, AppError> {
    if code.len() != 12 || !code.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err(AppError::bad(
            "app_confirmation",
            "请使用操作卡片中的完整确认码",
        ));
    }
    static LOCK: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());
    let _lock = LOCK.lock().await;
    let (owner, code) = (scope.to_owned(), code.to_ascii_uppercase());
    let (o, c) = (owner.clone(), code.clone());
    let value=app.config.data_runtime.store.run(move|db|{
        let row:Option<(String,String,String,Option<String>)>=db.query_row("SELECT body,status,expires,result FROM agent_app_pending WHERE code=?1 AND scope=?2",params![c,o],|r|Ok((r.get(0)?,r.get(1)?,r.get(2)?,r.get(3)?))).optional().map_err(|_|data_store::failure())?;
        let(body,status,expires,result)=row.ok_or_else(||AppError::bad("app_confirmation","没有找到属于当前用户的待确认操作"))?;
        if status=="complete"{return Ok(json!({"previous":result}));}
        if status!="pending"{return Err(AppError::bad("app_execution_uncertain","这项操作已处理或中断，请先到对应页面核对结果；不会自动重复执行"));}
        if expires<chrono::Utc::now().to_rfc3339(){return Err(AppError::bad("app_expired","操作已过期，请重新说明需求"));}
        db.execute("UPDATE agent_app_pending SET status='executing' WHERE code=?1 AND scope=?2",params![c,o]).map_err(|_|data_store::failure())?;
        data_store::decode(&body)
    }).await?;
    if let Some(result) = value["previous"].as_str() {
        return Ok(format!("这项操作已执行，不会重复创建。\n{result}"));
    }
    let q: Proposal = serde_json::from_value(value).map_err(|_| data_store::failure())?;
    let result=async{
        match q.action.as_str(){
            "watchlist_add"|"watchlist_remove"=>{
                let v=crate::agent_tools::identity(app,&q.target).await?;let name=v["name"].as_str().or_else(||v["data"]["name"].as_str()).unwrap_or(&q.target);
                crate::server::agent_update_watchlist(app,&q.target,name,q.action=="watchlist_add").await?;Ok(format!("已{}：{}。",if q.action=="watchlist_add"{"加入自选"}else{"移出自选"},name))
            },
            "company_research"=>{let v=crate::agent_tools::identity(app,&q.target).await?;let name=v["name"].as_str().or_else(||v["data"]["name"].as_str()).unwrap_or(&q.target);let id=data_store::hash(format!("agent-research:{owner}:{code}").as_bytes())[..32].to_owned();crate::workflows::agent_create(app,&id,&q.target,name).await?;let job=crate::research_jobs::enqueue(app,"company",&id,&q.question,true).await?;Ok(format!("已创建{name}公司研究，六个步骤将在后台运行。可在“任务与资料”查看进度和结论。任务编号：{}",job["id"].as_str().unwrap_or("")))},
            "industry_research"=>{let job=crate::research_jobs::enqueue(app,"industry",&q.target,&q.question,true).await?;Ok(format!("行业研究已排队，可在“行业研究”或“任务与资料”查看。任务编号：{}",job["id"].as_str().unwrap_or("")))},
            "screen"=>{let v=crate::screening::run_value(app.clone(),q.criteria.unwrap()).await?;let rows=v["items"].as_array().into_iter().flatten().filter(|r|r["state"]=="met"||r["status"]=="met").take(20).map(|r|format!("| {} | {} |",r["name"].as_str().unwrap_or(""),r["symbol"].as_str().unwrap_or(""))).collect::<Vec<_>>();Ok(if rows.is_empty(){"本次范围没有取得符合全部条件的股票。资料缺失不算通过。可在条件选股页调整条件与范围。".into()}else{format!("符合条件的候选（最多展示20只）：\n\n| 股票 | 代码 |\n|---|---|\n{}\n\n仅供进一步研究，不构成收益保证。",rows.join("\n"))})},
            _=>Err(AppError::bad("app_action","不支持这项操作"))
        }
    }.await;
    let (status, text) = match &result {
        Ok(t) => ("complete", t.clone()),
        Err(e) => ("failed", e.message.clone()),
    };
    app.config
        .data_runtime
        .store
        .run(move |db| {
            db.execute(
                "UPDATE agent_app_pending SET status=?1,result=?2 WHERE scope=?3 AND code=?4",
                params![status, text, owner, code],
            )
            .map_err(|_| data_store::failure())?;
            Ok(())
        })
        .await?;
    result
}
