//! 财务原值、期间和派生计算的唯一入口；未知口径不参与计算。
use chrono::{Datelike, NaiveDate};
use rust_decimal::Decimal;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, BTreeSet};

pub const VERSION: &str = "financial-metrics-v1";

fn text<'a>(value: &'a Value, key: &str) -> &'a str {
    value[key].as_str().unwrap_or("")
}
pub fn decimal(v: &Value) -> Option<Decimal> {
    match v {
        Value::String(s) => s.parse().ok(),
        Value::Number(n) => n.to_string().parse().ok(),
        _ => None,
    }
}
fn date(s: &str) -> Option<NaiveDate> {
    ["%Y-%m-%d", "%Y%m%d"]
        .into_iter()
        .find_map(|f| NaiveDate::parse_from_str(s, f).ok())
}
fn unit(s: &str) -> Option<Decimal> {
    Some(Decimal::from(match s {
        "元" => 1_i64,
        "万元" => 10_000,
        "百万元" => 1_000_000,
        "亿元" => 100_000_000,
        "十亿元" => 1_000_000_000,
        _ => return None,
    }))
}
fn subject(s: &str) -> Option<(&'static str, bool)> {
    Some(match s {
        "营业总收入" => ("total_revenue", true),
        "营业收入" => ("revenue", true),
        "归属于母公司所有者的净利润" | "归属母公司净利润" => {
            ("parent_net_profit", true)
        }
        "净利润" => ("net_profit", true),
        "经营活动产生的现金流量净额" => ("operating_cash_flow", true),
        "资产总计" | "资产总额" => ("total_assets", false),
        "负债合计" => ("total_liabilities", false),
        _ => return None,
    })
}
fn scope(d: &Value) -> &str {
    let s = d["consolidation_scope"]
        .as_str()
        .or(d["mergedadjustedsymbol"].as_str())
        .unwrap_or("");
    match s {
        "consolidated" | "合并报表" => "consolidated",
        "parent" | "母公司报表" => "parent",
        _ => "unknown",
    }
}
fn id(value: &Value) -> String {
    format!("M{:x}", Sha256::digest(value.to_string()))
}

/// 只接收已通过公开字段投影的证据，不接受模型提供的公式或数值。
pub fn build(snapshot: &Value) -> Value {
    let mut records = vec![];
    let mut gaps = vec![];
    for e in snapshot["evidence"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|e| e["operation"] == "FinancialStatement")
    {
        let d = &e["data"];
        let Some((metric, flow)) = subject(text(d, "finstatementsubject")) else {
            continue;
        };
        let source_object = text(d, "stockobject");
        let source_instrument = source_object.split_once('.').and_then(|(code, exchange)| {
            let prefix = match exchange {
                "SH" => "XSHG",
                "SZ" => "XSHE",
                "BJ" => "XBSE",
                _ => return None,
            };
            (code.len() == 6 && code.chars().all(|c| c.is_ascii_digit()))
                .then(|| format!("{prefix}:{code}"))
        });
        let instrument = d["symbol"]
            .as_str()
            .or(e["instrument_id"].as_str())
            .or(source_instrument.as_deref())
            .or(snapshot["symbol"].as_str())
            .unwrap_or("");
        // 接口明确带证券代码时不允许借用任务主体掩盖错配。
        let code = text(d, "stockcode");
        if !code.is_empty() && !instrument.ends_with(code) {
            gaps.push(json!({"code":"financial_subject_mismatch","evidence_id":e["evidence_id"]}));
            continue;
        }
        let Some(end) = date(text(d, "date")) else {
            gaps.push(json!({"code":"financial_period_unknown","evidence_id":e["evidence_id"]}));
            continue;
        };
        let quarter = match (end.month(), end.day()) {
            (3, 31) => 1,
            (6, 30) => 2,
            (9, 30) => 3,
            (12, 31) => 4,
            _ => 0,
        };
        let kind = if !flow {
            "instant"
        } else {
            match text(d, "accountingmethod") {
                "累计值" | "累计" | "ytd" => "ytd",
                "单季值" | "单季" | "quarter" => "quarter",
                _ => "unknown",
            }
        };
        let amount = decimal(&d["financevalue"])
            .and_then(|v| unit(text(d, "unit")).and_then(|u| v.checked_mul(u)));
        let currency = match text(d, "currency") {
            "CNY" | "RMB" | "人民币" => "CNY",
            _ => "unknown",
        };
        let valid = amount.is_some()
            && !instrument.is_empty()
            && quarter > 0
            && kind != "unknown"
            && scope(d) != "unknown"
            && currency != "unknown";
        let source_value = amount.is_some() && !instrument.is_empty() && quarter > 0;
        let mut r = json!({"metric_id":metric,"instrument_id":instrument,"subject":d["finstatementsubject"],"value":amount.map(|v|v.normalize().to_string()),"unit":"元","currency":currency,"period_end":end.to_string(),"period_type":kind,"scope":scope(d),"year":end.year(),"quarter":quarter,"status":if valid{"available"}else if source_value{"source_value"}else{"insufficient"},"source_evidence_ids":[e["evidence_id"]],"original_value":d["financevalue"],"original_unit":d["unit"],"formula_version":VERSION,"formula":"source_unit_normalization","available_at":e["available_at"],"field":"financevalue"});
        r["id"] = json!(id(&r));
        if !valid {
            gaps.push(json!({"code":"financial_basis_unknown","evidence_id":e["evidence_id"],"message":"主体、期间、核算口径、合并范围或金额单位未核实，未参与派生计算"}));
        }
        records.push(r);
    }
    // 同期同科目的多个版本不按返回顺序择优；完全相同原值可以合并引用。
    let mut groups: BTreeMap<String, Vec<usize>> = BTreeMap::new();
    for (i, r) in records
        .iter()
        .enumerate()
        .filter(|(_, r)| r["status"] == "available")
    {
        groups
            .entry(
                json!([
                    r["instrument_id"],
                    r["metric_id"],
                    r["period_end"],
                    r["period_type"],
                    r["scope"]
                ])
                .to_string(),
            )
            .or_default()
            .push(i);
    }
    for indices in groups.values().filter(|v| v.len() > 1) {
        let values: BTreeSet<_> = indices
            .iter()
            .map(|i| records[*i]["value"].to_string())
            .collect();
        if values.len() > 1 {
            for i in indices {
                records[*i]["status"] = json!("revision_conflict");
            }
            gaps.push(json!({"code":"financial_revision_conflict","message":"同口径同期间出现不同原值，未选择未经核验的修订版本"}));
        } else {
            for i in &indices[1..] {
                records[*i]["status"] = json!("duplicate");
            }
        }
    }
    let originals = records.clone();
    let find = |r: &Value, year: i64, q: i64, kind: &str, metric: &str| -> Option<&Value> {
        originals.iter().find(|p| {
            p["status"] == "available"
                && p["instrument_id"] == r["instrument_id"]
                && p["scope"] == r["scope"]
                && p["metric_id"] == metric
                && p["year"] == year
                && p["quarter"] == q
                && p["period_type"] == kind
        })
    };
    let mut derived = vec![];
    for r in originals
        .iter()
        .filter(|r| r["status"] == "available" && r["period_type"] == "ytd")
    {
        let (year, q) = (r["year"].as_i64().unwrap(), r["quarter"].as_i64().unwrap());
        let metric = text(r, "metric_id");
        if q == 1 {
            derived.push(derive(
                r,
                "quarter",
                "quarter_from_ytd",
                decimal(&r["value"]),
                &[r],
            ));
        } else if let Some(p) = find(r, year, q - 1, "ytd", metric) {
            derived.push(derive(
                r,
                "quarter",
                "quarter_from_ytd",
                decimal(&r["value"]).and_then(|v| v.checked_sub(decimal(&p["value"])?)),
                &[r, p],
            ));
        }
        if q == 4 {
            derived.push(derive(
                r,
                "ttm",
                "annual_as_ttm",
                decimal(&r["value"]),
                &[r],
            ));
        } else if let (Some(annual), Some(prior)) = (
            find(r, year - 1, 4, "ytd", metric),
            find(r, year - 1, q, "ytd", metric),
        ) {
            derived.push(derive(
                r,
                "ttm",
                "annual_plus_ytd_minus_prior_ytd",
                decimal(&annual["value"])
                    .and_then(|v| v.checked_add(decimal(&r["value"])?))
                    .and_then(|v| v.checked_sub(decimal(&prior["value"])?)),
                &[annual, r, prior],
            ));
        }
    }
    records.extend(derived);
    let periods = records.clone();
    for r in periods.iter().filter(|r| r["status"] == "available") {
        let prior = periods.iter().find(|p| {
            p["status"] == "available"
                && p["instrument_id"] == r["instrument_id"]
                && p["scope"] == r["scope"]
                && p["metric_id"] == r["metric_id"]
                && p["period_type"] == r["period_type"]
                && p["year"].as_i64() == r["year"].as_i64().map(|y| y - 1)
                && p["quarter"] == r["quarter"]
        });
        if let Some(p) = prior
            && let (Some(v), Some(base)) = (decimal(&r["value"]), decimal(&p["value"]))
        {
            let status = if base == Decimal::ZERO {
                "zero_base"
            } else if base < Decimal::ZERO && v >= Decimal::ZERO {
                "turned_profitable"
            } else if base < Decimal::ZERO {
                "negative_base"
            } else if v < Decimal::ZERO {
                "turned_loss"
            } else {
                "available"
            };
            let mut growth = derive(
                r,
                text(r, "period_type"),
                "yoy",
                if status == "available" {
                    v.checked_sub(base)
                        .and_then(|n| n.checked_div(base))
                        .and_then(|n| n.checked_mul(Decimal::from(100)))
                } else {
                    None
                },
                &[r, p],
            );
            growth["metric_id"] = json!(format!("{}_yoy", text(r, "metric_id")));
            growth["unit"] = json!("%");
            growth["status"] = json!(status);
            growth["id"] = json!(id(&growth));
            records.push(growth);
        }
    }
    let mut checks = vec![];
    for profit in originals.iter().filter(|r| {
        r["status"] == "available"
            && r["metric_id"] == "parent_net_profit"
            && r["period_type"] == "ytd"
    }) {
        if let Some(cash) = find(
            profit,
            profit["year"].as_i64().unwrap(),
            profit["quarter"].as_i64().unwrap(),
            "ytd",
            "operating_cash_flow",
        ) && let (Some(p), Some(c)) = (decimal(&profit["value"]), decimal(&cash["value"]))
        {
            checks.push(json!({"kind":"profit_cashflow","state":if p>Decimal::ZERO && c<Decimal::ZERO{"divergent"}else{"observed"},"metric_refs":[profit["id"],cash["id"]],"notice":"现金流与归母利润口径不同，只作同期间背离线索，不据此认定财务违规"}));
        }
    }
    json!({"version":VERSION,"records":records,"checks":checks,"gaps":gaps,"pit_verified":false})
}
fn derive(
    r: &Value,
    kind: &str,
    formula: &str,
    value: Option<Decimal>,
    inputs: &[&Value],
) -> Value {
    let mut out = r.clone();
    for key in [
        "original_value",
        "original_unit",
        "field",
        "available_at",
        "id",
    ] {
        out.as_object_mut().unwrap().remove(key);
    }
    let refs: BTreeSet<_> = inputs
        .iter()
        .flat_map(|r| {
            r["source_evidence_ids"]
                .as_array()
                .into_iter()
                .flatten()
                .filter_map(Value::as_str)
        })
        .collect();
    out["value"] = json!(value.map(|v| v.round_dp(6).normalize().to_string()));
    out["period_type"] = json!(kind);
    out["formula"] = json!(formula);
    out["status"] = json!(if value.is_some() {
        "available"
    } else {
        "arithmetic_unavailable"
    });
    out["source_evidence_ids"] = json!(refs);
    out["input_metric_refs"] = json!(inputs.iter().map(|r| &r["id"]).collect::<Vec<_>>());
    out["id"] = json!(id(&out));
    out
}
