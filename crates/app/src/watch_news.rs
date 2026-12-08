use crate::{
    agent_tools, data_store,
    error::AppError,
    intelligence,
    server::{AppState, ServerState},
};
use axum::{
    Json, Router,
    extract::{Query, State},
    routing::get,
};
use chrono::Utc;
use futures_util::{StreamExt, stream};
use serde::Deserialize;
use serde_json::{Value, json};
use std::collections::{BTreeMap, BTreeSet};

pub async fn company(app: &AppState, symbol: &str) -> Result<Value, AppError> {
    let info = agent_tools::identity(app, symbol).await?;
    if info["asset_class"] != "equity" {
        return Ok(json!({"symbol":symbol,"name":info["name"],"status":"not_company","items":[]}));
    }
    let name = info["name"]
        .as_str()
        .filter(|s| !s.is_empty())
        .ok_or_else(|| AppError::unavailable("company_name_missing", "暂未取得公司名称"))?;
    let packet = intelligence::spark_news(
        app,
        &intelligence::NewsQuery {
            q: name.to_owned(),
            source: "sparkdata".into(),
            ..Default::default()
        },
    )
    .await?;
    let mut items = packet["items"].as_array().cloned().unwrap_or_default();
    // 关键词响应仍须本地复核标题/摘要，不将无关结果标成公司事件。
    intelligence::filter_news(&mut items, name);
    Ok(
        json!({"symbol":symbol,"name":name,"status":if items.is_empty(){"empty"}else{"available"},"items":items,"match_method":"company_name_keyword","has_more":packet["has_more"],"meta":packet["meta"],"local_data":packet["local_data"]}),
    )
}
pub fn combine(groups: Vec<Value>) -> Value {
    let mut by_id = BTreeMap::<String, Value>::new();
    let mut companies = vec![];
    for mut group in groups {
        let company =
            json!({"symbol":group["symbol"],"name":group["name"],"method":"company_name_keyword"});
        for row in group["items"].as_array().into_iter().flatten() {
            let Some(id) = row["id"].as_str() else {
                continue;
            };
            let item = by_id.entry(id.into()).or_insert_with(|| {
                let mut v = row.clone();
                v["companies"] = json!([]);
                v
            });
            let owners = item["companies"].as_array_mut().unwrap();
            if !owners.contains(&company) {
                owners.push(company.clone());
            }
        }
        group.as_object_mut().unwrap().remove("items");
        companies.push(group);
    }
    let mut items = by_id.into_values().collect::<Vec<_>>();
    items.sort_by(|a, b| {
        let headline = |v: &Value| {
            v["companies"].as_array().into_iter().flatten().any(|c| {
                c["name"]
                    .as_str()
                    .is_some_and(|name| v["title"].as_str().unwrap_or("").contains(name))
            })
        };
        let time = |v: &Value| {
            v["published_at"]
                .as_str()
                .and_then(|s| chrono::DateTime::parse_from_rfc3339(s).ok())
                .map(|t| t.timestamp())
                .or_else(|| {
                    v["published_date"]
                        .as_str()
                        .and_then(|s| chrono::NaiveDate::parse_from_str(s, "%Y-%m-%d").ok())
                        .map(|d| d.and_hms_opt(0, 0, 0).unwrap().and_utc().timestamp())
                })
        };
        headline(b)
            .cmp(&headline(a))
            .then_with(|| time(b).cmp(&time(a)))
            .then_with(|| a["id"].as_str().cmp(&b["id"].as_str()))
    });
    companies.sort_by(|a, b| a["symbol"].as_str().cmp(&b["symbol"].as_str()));
    json!({"items":items,"companies":companies,"checked_at":Utc::now().to_rfc3339(),"notice":"近7日按公司名称匹配的新闻，标题直接提及公司优先，关联不代表已核实事件主体；每家公司检查一页，新闻缓存通常2分钟。"})
}
#[derive(Deserialize, Default)]
#[serde(default, deny_unknown_fields)]
struct Page {
    offset: usize,
}
async fn list(State(app): State<AppState>, Query(q): Query<Page>) -> Result<Json<Value>, AppError> {
    if q.offset > 140 {
        return Err(AppError::bad("invalid_page", "页码超出范围"));
    }
    let mut pairs = crate::hub::watchlist(&app)?;
    let owner = crate::agent::scope(&app).await;
    let rules=app.config.data_runtime.store.run(move|db|{
        let mut stmt=db.prepare("SELECT w.body FROM watch_rules w LEFT JOIN agent_rule_owners o ON o.rule_id=w.id WHERE o.scope IS NULL OR o.scope='local' OR o.scope=?1").map_err(|_|data_store::failure())?;
        let rows=stmt.query_map([owner],|r|r.get::<_,String>(0)).map_err(|_|data_store::failure())?.collect::<Result<Vec<_>,_>>().map_err(|_|data_store::failure())?;
        rows.iter().map(|s|data_store::decode(s)).collect::<Result<Vec<_>,_>>()
    }).await?;
    for r in rules {
        if r["enabled"] == true
            && let (Some(s), Some(n)) = (r["symbol"].as_str(), r["name"].as_str())
        {
            pairs.push((s.to_owned(), n.to_owned()));
        }
    }
    let mut seen = BTreeSet::new();
    pairs.retain(|p| seen.insert(p.0.clone()));
    pairs.sort_by(|a, b| a.0.cmp(&b.0));
    let total = pairs.len();
    let results=stream::iter(pairs.into_iter().skip(q.offset).take(6)).map(|(symbol,name)|{let app=&app;async move{
        match tokio::time::timeout(std::time::Duration::from_secs(25),company(app,&symbol)).await {
            Ok(Ok(v))=>v,
            Ok(Err(e))=>json!({"symbol":symbol,"name":name,"status":"unavailable","error":{"code":e.code,"message":e.message},"items":[]}),
            Err(_)=>json!({"symbol":symbol,"name":name,"status":"unavailable","error":{"code":"news_timeout","message":"新闻更新较慢，请稍后再试"},"items":[]})
        }
    }}).buffer_unordered(3).collect::<Vec<_>>().await;
    let mut result = combine(results);
    result["scope"] =
        json!({"total":total,"offset":q.offset,"page_size":6,"has_more":q.offset+6<total});
    Ok(Json(result))
}
pub fn routes() -> Router<ServerState> {
    Router::new().route("/api/v1/watch/news", get(list))
}
