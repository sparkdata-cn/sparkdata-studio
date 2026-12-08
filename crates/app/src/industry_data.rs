use crate::{config::Config, error::AppError, screening};
use chrono::{Duration, Utc};
use futures_util::{StreamExt, stream};
use serde_json::{Value, json};
use std::collections::BTreeSet;

fn scalar_fields(row: &Value, fields: &[&str]) -> Value {
    Value::Object(
        fields
            .iter()
            .filter_map(|key| {
                let value = row.get(*key)?;
                (value.is_string() || value.is_number() || value.is_boolean())
                    .then(|| ((*key).to_string(), value.clone()))
            })
            .collect(),
    )
}

fn child_names(node: &Value, names: &mut Vec<String>, depth: usize) {
    if depth > 8 || names.len() >= 80 {
        return;
    }
    for child in node["children"].as_array().into_iter().flatten() {
        if let Some(name) = child["nodedisplayname"]
            .as_str()
            .or(child["nodename"].as_str())
            && names.len() < 80
        {
            names.push(name.to_owned());
        }
        child_names(child, names, depth + 1);
    }
}

/// 只投影已核实的公开字段，不将数据接口字典内部元数据或任意扩展交给研究模型。
pub fn normalize(operation: &str, raw: &Value) -> Result<Value, AppError> {
    let rows = screening::operation_rows(raw)?;
    let fields: &[&str] = match operation {
        "ConceptDailyIndexQuote" => &[
            "indexcode",
            "indexname",
            "tradingday",
            "closeprice",
            "changepct",
            "turnovervalue",
        ],
        "ConceptValuation" => &[
            "conceptobject",
            "industryname",
            "enddate",
            "totalmv",
            "pettm",
            "pblf",
            "indexnc",
            "dividendratio",
        ],
        "ConceptCapitalFlow" => &[
            "conceptobject",
            "conceptname",
            "tradingday",
            "mainnetvalue",
            "netbuyvalue",
            "netbuyvaluefiveday",
            "netbuyvaluetenday",
        ],
        "ResearchReport" => &[
            "reportID",
            "title",
            "summary",
            "orgName",
            "publishDate",
            "sourceAddress",
        ],
        "ThemeChainRelaAStock" => &[
            "themechainname",
            "nodename",
            "stockcode",
            "stockname",
            "correlationstrength",
            "correlationreason",
        ],
        "ThemeChainList" => &[],
        _ => {
            return Err(AppError::bad(
                "industry_operation_invalid",
                "不支持的行业研究来源",
            ));
        }
    };
    let mut values = Vec::new();
    for row in rows.iter().take(100) {
        if operation == "ThemeChainList" {
            let tree: Value = serde_json::from_str(row["themechain"].as_str().unwrap_or(""))
                .map_err(|_| {
                    AppError::unavailable("industry_chain_invalid", "产业链结构无法读取")
                })?;
            let nodes = tree["nodes"]
                .as_object()
                .ok_or_else(|| AppError::unavailable("industry_chain_invalid", "产业链缺少节点"))?;
            let theme = tree["themename"].as_str().ok_or_else(|| {
                AppError::unavailable("industry_chain_invalid", "产业链缺少主题名称")
            })?;
            let mut stages: Vec<_> = nodes.keys().collect();
            stages.sort_by_key(|stage| match stage.as_str() {
                "上游" => 0,
                "中游" => 1,
                "下游" => 2,
                _ => 3,
            });
            for stage in stages {
                let group = &nodes[stage];
                for node in group.as_array().into_iter().flatten().take(40) {
                    let Some(name) = node["nodedisplayname"]
                        .as_str()
                        .or(node["nodename"].as_str())
                    else {
                        continue;
                    };
                    let mut children = Vec::new();
                    child_names(node, &mut children, 0);
                    values.push(json!({"name":name,"node_code":node["nodecode"].as_str(),"theme_name":theme,"stage":stage,
                        "description":format!("{theme} · {stage}；子环节：{}",children.join("、")),"keywords":children,"source":"online_sparkdata"}));
                }
            }
        } else {
            let mut value = scalar_fields(row, fields);
            if value.as_object().is_none_or(|v| v.is_empty()) {
                continue;
            }
            match operation {
                "ConceptDailyIndexQuote" => {
                    value["closeprice_unit"] = json!("点");
                    value["turnovervalue_unit"] = json!("亿元");
                }
                "ConceptValuation" => {
                    value["totalmv_unit"] = json!("亿元");
                }
                "ConceptCapitalFlow" => {
                    value["unit"] =
                        json!("接口原值，未标明金额量级；仅可比较同口径方向，不换算为元");
                }
                _ => {}
            }
            values.push(value);
        }
    }
    // 多概念主题按日期交错取近期记录，避免第一个概念挤掉其他概念。
    if matches!(
        operation,
        "ConceptDailyIndexQuote" | "ConceptValuation" | "ConceptCapitalFlow"
    ) {
        let date = if operation == "ConceptValuation" {
            "enddate"
        } else {
            "tradingday"
        };
        values.sort_by(|a, b| b[date].as_str().cmp(&a[date].as_str()));
    }
    let total = crate::data_gateway::extract_total(raw);
    Ok(
        json!({"operation":operation,"status":if values.is_empty(){"empty"}else{"available"},"rows":values,
        "returned":rows.len(),"total":total,"meta":raw["meta"]}),
    )
}

pub async fn load(config: &Config, definition: &Value) -> Vec<Value> {
    let today = (Utc::now() + Duration::hours(8)).date_naive();
    let begin = (today - Duration::days(30)).to_string();
    let end = today.to_string();
    let concepts = &definition["concepts"];
    let page_size = 30 * concepts.as_array().map_or(1, Vec::len).min(3);
    let themes = &definition["theme_chains"];
    let requests = vec![
        (
            "ConceptDailyIndexQuote",
            json!({"indexObject":concepts,"beginDate":begin,"endDate":end,"pageNo":1,"pageSize":page_size}),
        ),
        (
            "ConceptValuation",
            json!({"conceptObject":concepts,"beginDate":begin,"endDate":end,"pageNo":"1","pageSize":page_size.to_string()}),
        ),
        (
            "ConceptCapitalFlow",
            json!({"conceptObject":concepts,"beginDate":begin,"endDate":end,"pageNo":"1","pageSize":page_size.to_string()}),
        ),
        (
            "ResearchReport",
            json!({"keyWord":definition["research_keyword"],"beginDate":(today-Duration::days(90)).to_string(),"endDate":end,"pageNo":1,"pageSize":12}),
        ),
        (
            "ThemeChainList",
            json!({"themeChainObject":themes,"pageNo":1,"pageSize":100}),
        ),
        (
            "ThemeChainRelaAStock",
            json!({"themeChainObject":themes,"pageNo":1,"pageSize":100}),
        ),
    ];
    let requests: Vec<(String, Value)> = requests
        .into_iter()
        .map(|(op, parameters)| (op.to_owned(), parameters))
        .collect();
    let mut result:Vec<Value>=stream::iter(requests).map(|(operation,parameters)|async move {
        let raw=screening::operation(config,&operation,parameters).await;
        match raw.and_then(|raw| normalize(&operation,&raw)) {
            Ok(mut source)=>{
                let field=match operation.as_str() {"ConceptDailyIndexQuote"=>"indexname","ConceptValuation"=>"industryname","ConceptCapitalFlow"=>"conceptname","ThemeChainList"=>"theme_name","ThemeChainRelaAStock"=>"themechainname",_=>""};
                if !field.is_empty() {
                    let allowed=if operation.starts_with("Theme"){themes}else{concepts};
                    let mismatch=source["rows"].as_array().unwrap().iter().any(|r|!allowed.as_array().is_some_and(|names|names.contains(&r[field])));
                    if mismatch {return json!({"operation":operation,"status":"unavailable","rows":[],"code":"industry_identity_mismatch","message":"来源返回了其他主题，未混入研究"})}
                }
                source["scope_note"]=json!("按当前主题及日期窗口取近期样本；不代表全部历史资料");source
            },
            Err(error)=>json!({"operation":operation,"status":"unavailable","rows":[],"code":error.code,"message":error.message}),
        }
    }).buffer_unordered(3).collect().await;
    result.sort_by(|a, b| a["operation"].as_str().cmp(&b["operation"].as_str()));
    result
}

/// 分页取完整概念成员；失败时保留已读页面并报告缺口。
pub async fn members(config: &Config, concepts: &Value) -> Value {
    let mut rows = Vec::new();
    let mut ids = Vec::new();
    let mut seen = BTreeSet::new();
    let mut total = None;
    let mut error = None;
    let mut complete = false;
    for page in 1..=20 {
        let raw = match screening::operation(
            config,
            "ConceptConstituentStocks",
            json!({"conceptObject":concepts,"pageNo":page,"pageSize":100}),
        )
        .await
        {
            Ok(v) => v,
            Err(e) => {
                error = Some(e.message);
                break;
            }
        };
        let part = match screening::operation_rows(&raw) {
            Ok(v) => v,
            Err(e) => {
                error = Some(e.message);
                break;
            }
        };
        let size = part.len();
        let count = crate::data_gateway::extract_total(&raw);
        if total.is_some() && count != total {
            error = Some("分页期间成分数量变化，请重新读取".to_owned());
            break;
        }
        total = count;
        ids.push(raw["meta"]["request_id"].clone());
        let previous = rows.len();
        for row in part {
            if seen.insert(format!("{}:{}", row["conceptcode"], row["stockcode"])) {
                rows.push(row);
            }
        }
        if rows.len() == previous && size > 0 {
            error = Some("成分页重复，未确认完整范围".to_owned());
            break;
        }
        if size < 100 || total.is_some_and(|n| rows.len() as u64 >= n) {
            complete = total.is_none_or(|n| rows.len() as u64 == n);
            break;
        }
    }
    json!({"rows":rows,"complete":complete,"total":total,"error":error,"meta":{"request_ids":ids,"source":"online_sparkdata_ConceptConstituentStocks"}})
}
