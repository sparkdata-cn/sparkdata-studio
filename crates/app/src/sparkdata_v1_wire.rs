//! SparkData `/v1/data/operations/*` 底层协议入参单一隔离适配层。
//! 全仓业务模块、前端与文档均通过高层语义函数调用，不直接拼装底层协议参数键名。

use crate::error::AppError;
use serde_json::{Map, Value, json};

/// 校验 `/v1/data/operations/*` 响应的 `data.rows` 结构化列表格式。
pub fn validate_operation_rows(raw: &Value) -> Result<&Vec<Value>, AppError> {
    raw["data"]["rows"]
        .as_array()
        .or_else(|| raw["data"]["items"].as_array())
        .or_else(|| raw["rows"].as_array())
        .ok_or_else(|| {
            AppError::unavailable("operation_rows_invalid", "结构化数据行列表格式不匹配")
        })
}

/// 构造按证券代码集合查询的 `/v1/data/operations/*` 请求体（可附带额外筛选键值）。
pub fn equity_operation_body(symbols: &[String], extra: &[(&str, Value)]) -> Value {
    let mut params = Map::new();
    params.insert("stockObject".into(), json!(symbols));
    for (k, v) in extra {
        params.insert((*k).to_owned(), v.clone());
    }
    Value::Object({
        let mut root = Map::new();
        root.insert("parameters".into(), Value::Object(params));
        root
    })
}

/// 从财报窄表行中提取标准科目名称（隔离底层协议字段名）。
pub fn extract_statement_subject(row: &Value) -> Option<&str> {
    row.get("finstatementsubject")
        .or_else(|| row.get("finStatementSubject"))
        .or_else(|| row.get("subject"))
        .and_then(Value::as_str)
}

/// 构造日内分时行情（`intraday` 模块）的接口名与标准请求体（按指数 / 场内基金 / 普通股票自动路由）。
pub fn intraday_tick_route_and_body(
    asset_kind: &str,
    dot_symbol: &str,
    trade_date: &str,
) -> (&'static str, Value) {
    let (op_name, target_key) = match asset_kind {
        "index" => ("AStockIndexTickQuote", "indexObject"),
        "etf" => ("FundShareTickQuote", "fundObject"),
        _ => ("AShareTickQuote", "stockObject"),
    };
    let body = json!({
        "parameters": {
            target_key: [dot_symbol],
            "endTime": trade_date,
            "pageNo": 1,
            "pageSize": 300
        }
    });
    (op_name, body)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn wire_adapter_builds_expected_payloads() {
        let b = equity_operation_body(
            &["600519.SH".to_owned()],
            &[("pageNo", json!(1)), ("pageSize", json!(8))],
        );
        assert_eq!(b["parameters"]["pageSize"], 8);
        assert!(b["parameters"].is_object());

        let (op, tick_body) = intraday_tick_route_and_body("etf", "510300.SH", "2026-12-10");
        assert_eq!(op, "FundShareTickQuote");
        assert_eq!(tick_body["parameters"]["endTime"], "2026-12-10");
    }
}
