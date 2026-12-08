//! 打板只检测连续有效快照；不把采样序列当作逐笔委托或全天事件记录。
use crate::{error::AppError, limit_up, screening, server::AppState, watch};
use chrono::{DateTime, Duration, Utc};
use rust_decimal::Decimal;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{collections::BTreeSet, str::FromStr};

#[derive(Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Options {
    pub events: Vec<String>,
    pub seal_drop_percent: Option<String>,
    pub cooldown_seconds: u64,
}
pub fn validate(r: &watch::Rule) -> Result<(), AppError> {
    let invalid = || {
        AppError::bad(
            "board_options",
            "请核对打板事件、临近幅度、挂单下降幅度和提醒频率",
        )
    };
    let o = r.board.as_ref().ok_or_else(invalid)?;
    let unique: BTreeSet<_> = o.events.iter().collect();
    if o.events.is_empty()
        || unique.len() != o.events.len()
        || o.events.iter().any(|s| {
            !matches!(
                s.as_str(),
                "near" | "sealed" | "opened" | "resealed" | "seal_drop"
            )
        })
        || !matches!(o.cooldown_seconds, 60 | 300 | 1800)
        || r.threshold
            .as_deref()
            .and_then(|s| Decimal::from_str(s).ok())
            .is_none_or(|n| n <= Decimal::ZERO || n > Decimal::from(5))
        || o.events.iter().any(|s| s == "seal_drop") != o.seal_drop_percent.is_some()
        || o.seal_drop_percent.as_deref().is_some_and(|s| {
            Decimal::from_str(s).map_or(true, |v| {
                v <= Decimal::ZERO || v >= Decimal::from(100) || v.scale() > 4
            })
        })
    {
        return Err(invalid());
    }
    Ok(())
}
pub fn event_label(key: &str) -> &str {
    match key {
        "near" => "接近涨停",
        "sealed" => "观察到封板",
        "opened" => "观察到开板",
        "resealed" => "观察到回封",
        "seal_drop" => "涨停挂单减少",
        _ => "打板观察",
    }
}
pub fn description(r: &watch::Rule) -> String {
    let Some(o) = &r.board else {
        return "打板监控".into();
    };
    let events = ["near", "sealed", "opened", "resealed", "seal_drop"]
        .iter()
        .filter(|key| o.events.iter().any(|event| event == **key))
        .map(|s| match *s {
            "near" => format!("距涨停≤{}%", r.threshold.as_deref().unwrap_or("")),
            "seal_drop" => format!(
                "挂单较本段高点减少≥{}%",
                o.seal_drop_percent.as_deref().unwrap_or("")
            ),
            _ => event_label(s).to_owned(),
        })
        .collect::<Vec<_>>()
        .join("、");
    format!("{events}；同类提醒至少间隔{}分钟", o.cooldown_seconds / 60)
}
fn text(n: Decimal) -> String {
    n.round_dp(8).normalize().to_string()
}
pub fn quote_rows(raw: &Value, symbols: &[String]) -> Value {
    let (rows, conflicts) = limit_up::unique_rows(raw);
    json!(symbols.iter().map(|id|{
        if conflicts.contains(id) {return json!({"instrument_id":id,"quality":"conflict"});}
        let Some(r)=rows.get(id) else {return json!({"instrument_id":id,"quality":"missing"});};
        let limit=watch::number(&r["limitUpPrice"]).filter(|n|*n>Decimal::ZERO&&*n<=Decimal::from(1_000_000));
        json!({"instrument_id":id,"name":r["stockName"],"last_price":r["latestPrice"],"high":r["highPrice"],"low":r["lowPrice"],"previous_close":r["prevClosePrice"],"open":r["openPrice"],"change_percent":r["changePCT"],"limit_up_price":limit.map(text),"seal_amount_cny":limit.and_then(|n|limit_up::seal_amount(r,n,false)).map(text),"turnover_percent":r["turnoverRate"],"volume_ratio":r["volumeRate"],"event_time":limit_up::event_time(&r["tradingTimestamp"]).map(|t|t.to_rfc3339()),"trade_status":r["tradeStatus"],"meta":raw["meta"],"quality":"observed","source_operation":"AShareLiveQuote"})
    }).collect::<Vec<_>>())
}
pub async fn fetch(app: &AppState, symbols: &[String]) -> Result<Value, AppError> {
    let ids: Vec<_> = symbols
        .iter()
        .map(|s| {
            let (m, c) = s.split_once(':').unwrap_or(("", ""));
            format!(
                "{c}.{}",
                match m {
                    "XSHG" => "SH",
                    "XSHE" => "SZ",
                    _ => "BJ",
                }
            )
        })
        .collect();
    let raw = screening::operation(
        &app.config,
        "AShareLiveQuote",
        json!({"stockObject":ids,"pageNo":1,"pageSize":100}),
    )
    .await?;
    screening::operation_rows(&raw)?;
    Ok(quote_rows(&raw, symbols))
}
pub fn evaluate(
    r: &watch::Rule,
    previous: &Value,
    q: &Value,
    now: DateTime<Utc>,
) -> Result<Value, AppError> {
    validate(r)?;
    let o = r.board.as_ref().unwrap();
    let mut s = previous.clone();
    if !s.is_object() {
        s = json!({});
    }
    s["checked_at"] = json!(now.to_rfc3339());
    let mut events = vec![];
    let limit = watch::number(&q["limit_up_price"])
        .filter(|n| *n > Decimal::ZERO && *n <= Decimal::from(1_000_000));
    let price = watch::number(&q["last_price"]);
    let coherent = limit.zip(price).is_some_and(|(l, p)| {
        p > Decimal::ZERO && p <= l && watch::number(&q["high"]).is_none_or(|h| h >= p && h <= l)
    });
    if !watch::quote_ok(q, now)
        || !coherent
        || matches!(q["quality"].as_str(), Some("conflict" | "missing"))
    {
        s["status"] = json!(if watch::session(now).is_none() {
            "resting"
        } else {
            "waiting_board"
        });
        s["board_contiguous"] = json!(false);
        return Ok(json!({"state":s,"events":events}));
    }
    let stamp = watch::time(&q["event_time"]).unwrap();
    if watch::time(&s["last_time"]).is_some_and(|t| stamp <= t) {
        return Ok(json!({"state":s,"events":events}));
    }
    let (limit, price) = (limit.unwrap(), price.unwrap());
    let current_day = (stamp + Duration::hours(8)).date_naive().to_string();
    if s["board_day"] != current_day {
        s["open_count"] = json!(0);
        s["reseal_count"] = json!(0);
        s["first_observed_seal"] = Value::Null;
        s["event_times"] = json!({});
    }
    let gap = s["board_contiguous"] != true
        || s["last_limit"] != text(limit)
        || watch::time(&s["last_time"]).is_none_or(|t| {
            stamp - t > Duration::seconds(90) || watch::session(t) != watch::session(stamp)
        });
    let amount = watch::number(&q["seal_amount_cny"])
        .filter(|n| *n > Decimal::ZERO && *n <= Decimal::from(1_000_000_000_000_i64));
    let sealed = price == limit && amount.is_some();
    let mode = if sealed {
        "sealed"
    } else if price < limit {
        "open"
    } else {
        "unconfirmed"
    };
    let prior_mode = s["board_mode"].as_str().unwrap_or("").to_owned();
    let distance = (limit - price) / limit * Decimal::from(100);
    let near =
        price < limit && distance <= Decimal::from_str(r.threshold.as_deref().unwrap()).unwrap();
    let initial = s["last_time"].is_null();
    let mut signals: Vec<(&str, Value, &str)> = vec![];
    if near && (initial || (!gap && s["near"] != true)) {
        signals.push((
            "near",
            json!(text(distance)),
            if initial {
                "首次观察已接近涨停，并不代表刚刚冲板。"
            } else {
                "连续快照中价格进入你设定的临近范围。"
            },
        ));
    }
    if sealed && (initial || (!gap && prior_mode != "sealed")) {
        let reseal = !gap && s["observed_open"] == true;
        if reseal {
            s["reseal_count"] = json!(s["reseal_count"].as_u64().unwrap_or(0) + 1);
        }
        if s["first_observed_seal"].is_null() {
            s["first_observed_seal"] = json!(stamp.to_rfc3339());
        }
        signals.push((
            if reseal { "resealed" } else { "sealed" },
            q["seal_amount_cny"].clone(),
            if initial {
                "开始观察时已在涨停价且有有效买一挂单，不代表全天首次封板。"
            } else if reseal {
                "本机先观察到开板，连续报价中再次回到涨停价且有买一挂单。"
            } else {
                "连续快照中到达涨停价且有有效买一挂单；不是逐笔确认的首次封板。"
            },
        ));
        s["observed_open"] = json!(false);
    }
    if !gap && prior_mode == "sealed" && price < limit {
        s["open_count"] = json!(s["open_count"].as_u64().unwrap_or(0) + 1);
        s["observed_open"] = json!(true);
        signals.push((
            "opened",
            json!(text(price)),
            "本机连续观察到此前封板、现在价格低于涨停价；未采到的变化不会补算。",
        ));
    }
    if gap {
        s["observed_open"] = json!(false);
        s["seal_peak"] = Value::Null;
        s["drop_hit"] = json!(false);
    }
    if sealed {
        if prior_mode != "sealed" {
            s["seal_peak"] = Value::Null;
            s["drop_hit"] = json!(false);
        }
        let a = amount.unwrap();
        let peak = watch::number(&s["seal_peak"]).unwrap_or(a).max(a);
        let drop = (peak - a) / peak * Decimal::from(100);
        let hit = o
            .seal_drop_percent
            .as_deref()
            .and_then(|v| Decimal::from_str(v).ok())
            .is_some_and(|v| drop >= v);
        if !gap && prior_mode == "sealed" && hit && s["drop_hit"] != true {
            signals.push((
                "seal_drop",
                json!(text(drop)),
                "涨停价买一挂单金额较本段观察高点下降；无法区分成交、撤单或补单，不代表一定开板。",
            ));
        }
        s["seal_peak"] = json!(text(peak));
        s["drop_hit"] = json!(hit);
        s["seal_drop_percent"] = json!(text(drop));
    } else {
        s["seal_peak"] = Value::Null;
        s["drop_hit"] = json!(false);
        s["seal_drop_percent"] = Value::Null;
    }
    if !s["event_times"].is_object() {
        s["event_times"] = json!({});
    }
    for (key, value, reason) in signals {
        if !o.events.iter().any(|e| e == key)
            || watch::time(&s["event_times"][key])
                .is_some_and(|t| now - t < Duration::seconds(o.cooldown_seconds as i64))
        {
            continue;
        }
        let mut e = watch::event(r, q, now, value, reason);
        e["event_type"] = json!(key);
        e["observed_unit"] = json!(if matches!(key, "near" | "seal_drop") {
            "%"
        } else {
            "元"
        });
        e["title"] = json!(event_label(key));
        e["threshold"] = if key == "near" {
            json!(r.threshold)
        } else if key == "seal_drop" {
            json!(o.seal_drop_percent)
        } else {
            Value::Null
        };
        e["previous_quote"] = previous["last_quote"].clone();
        e["sample_notice"] = json!("15秒采样，仅代表本机观察，非全天逐笔记录");
        e["rule_version"] = json!("board-watch-v1");
        events.push(e);
        s["event_times"][key] = json!(now.to_rfc3339());
    }
    s["board_day"] = json!(current_day);
    s["board_mode"] = json!(mode);
    s["board_contiguous"] = json!(mode != "unconfirmed");
    s["last_time"] = json!(stamp.to_rfc3339());
    s["last_price"] = json!(text(price));
    s["last_limit"] = json!(text(limit));
    s["last_quote"] = q.clone();
    s["near"] = json!(near);
    s["distance_percent"] = json!(text(distance));
    s["seal_amount_cny"] = q["seal_amount_cny"].clone();
    s["status"] = json!(if mode == "unconfirmed" {
        "waiting_board"
    } else {
        "watching"
    });
    s["error"] = Value::Null;
    Ok(json!({"state":s,"events":events}))
}
