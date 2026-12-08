#[path = "trade_images.rs"]
pub(crate) mod images;
use crate::{
    analytics,
    error::AppError,
    server::{AnalysisQuery, AppState, load_analysis},
    storage,
};
use axum::{
    Json, Router,
    extract::{Path, State},
    http::StatusCode,
    routing::{get, post, put},
};
use chrono::{DateTime, Duration, NaiveDate, Utc};
use futures_util::{StreamExt, stream};
use rust_decimal::Decimal;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{
    collections::{BTreeMap, BTreeSet},
    str::FromStr,
};

#[derive(Clone, Deserialize, Serialize, PartialEq)]
#[serde(deny_unknown_fields)]
struct TradeInput {
    id: String,
    account: String,
    symbol: String,
    name: String,
    r#type: String,
    date: String,
    shares: Option<String>,
    price: Option<String>,
    fee: Option<String>,
    amount: Option<String>,
    ratio: Option<String>,
    #[serde(default)]
    note: String,
}
#[derive(Clone, Deserialize, Serialize)]
struct Trade {
    #[serde(flatten)]
    input: TradeInput,
    created_at: String,
    voided: bool,
}
#[derive(Clone, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct PlanInput {
    account: String,
    symbol: String,
    name: String,
    status: String,
    planned_price: Option<String>,
    stop_price: Option<String>,
    target_price: Option<String>,
    max_position_pct: Option<String>,
    #[serde(default)]
    thesis: String,
}
#[derive(Clone, Deserialize, Serialize)]
struct Plan {
    #[serde(flatten)]
    input: PlanInput,
    updated_at: String,
}
#[derive(Deserialize, Serialize, Clone)]
struct Store {
    #[serde(default)]
    image_imports: BTreeMap<String, Value>,
    version: u8,
    privacy_hidden: bool,
    trades: Vec<Trade>,
    plans: Vec<Plan>,
    quotes: BTreeMap<String, Value>,
}
impl Default for Store {
    fn default() -> Self {
        Self {
            image_imports: BTreeMap::new(),
            version: 1,
            privacy_hidden: true,
            trades: vec![],
            plans: vec![],
            quotes: BTreeMap::new(),
        }
    }
}
#[derive(Default)]
struct Book {
    account: String,
    symbol: String,
    name: String,
    shares: Decimal,
    cost: Decimal,
    realized: Decimal,
    dividends: Decimal,
    fees: Decimal,
    opened_at: String,
    last_date: String,
    latest_split_date: Option<NaiveDate>,
}
fn number(s: &str) -> Result<Decimal, AppError> {
    let value = Decimal::from_str(s)
        .map_err(|_| AppError::bad("invalid_number", "请输入有效十进制数值"))?;
    if value.scale() > 8 || value.abs() > Decimal::from(1_000_000_000_000u64) || s.trim() != s {
        return Err(AppError::bad("invalid_number", "数值超出范围或超过8位小数"));
    }
    Ok(value)
}
fn text(d: Decimal) -> String {
    d.round_dp(8).normalize().to_string()
}
fn optional(value: &Option<String>) -> Result<Option<Decimal>, AppError> {
    value.as_deref().map(number).transpose()
}
fn positive(value: Option<Decimal>) -> bool {
    value.is_some_and(|x| x > Decimal::ZERO)
}
fn identity(account: &str, symbol: &str, name: &str) -> Result<(), AppError> {
    let code = symbol.split_once(':').map(|(_, c)| c).unwrap_or("");
    let supported = (symbol.starts_with("XSHG:")
        && (code.starts_with("60")
            || code.starts_with("68")
            || code.starts_with("51")
            || code.starts_with("56")
            || code.starts_with("58")))
        || (symbol.starts_with("XSHE:")
            && (code.starts_with("00")
                || code.starts_with("30")
                || code.starts_with("15")
                || code.starts_with("16")))
        || (symbol.starts_with("XBSE:")
            && (code.starts_with('4') || code.starts_with('8') || code.starts_with("92")));
    if !analytics::valid_symbol(symbol)
        || !supported
        || account.trim().is_empty()
        || account.chars().count() > 40
        || account != account.trim()
        || name.trim().is_empty()
        || name.chars().count() > 40
    {
        return Err(AppError::bad(
            "invalid_identity",
            "请填写账户、名称及人民币A股/ETF代码；不支持指数或跨币种证券",
        ));
    }
    Ok(())
}
fn validate_trade(t: &TradeInput) -> Result<(), AppError> {
    identity(&t.account, &t.symbol, &t.name)?;
    let date = NaiveDate::parse_from_str(&t.date, "%Y-%m-%d")
        .map_err(|_| AppError::bad("invalid_date", "请输入有效日期"))?;
    if date.to_string() != t.date
        || date > (Utc::now() + Duration::hours(8)).date_naive()
        || date < NaiveDate::from_ymd_opt(1990, 1, 1).unwrap()
        || !storage::valid_id(&t.id)
        || t.note.chars().count() > 1000
    {
        return Err(AppError::bad("invalid_trade", "日期、记录ID或备注无效"));
    }
    let (shares, price, fee, amount, ratio) = (
        optional(&t.shares)?,
        optional(&t.price)?,
        optional(&t.fee)?,
        optional(&t.amount)?,
        optional(&t.ratio)?,
    );
    let valid = match t.r#type.as_str() {
        "opening" => {
            positive(shares)
                && price.is_some()
                && fee.is_none()
                && amount.is_none()
                && ratio.is_none()
        }
        "buy" | "sell" => {
            positive(shares)
                && positive(price)
                && fee.is_some_and(|x| x >= Decimal::ZERO)
                && amount.is_none()
                && ratio.is_none()
        }
        "dividend" => {
            positive(amount)
                && shares.is_none()
                && price.is_none()
                && fee.is_none()
                && ratio.is_none()
        }
        "split" => {
            positive(ratio)
                && ratio.is_some_and(|x| x <= Decimal::from(1000))
                && shares.is_none()
                && price.is_none()
                && fee.is_none()
                && amount.is_none()
        }
        _ => false,
    };
    if !valid {
        return Err(AppError::bad(
            "invalid_trade_fields",
            "流水字段不完整或与类型不符；买卖费用必须明确填写，可填0",
        ));
    }
    Ok(())
}
fn checked(value: Option<Decimal>) -> Result<Decimal, AppError> {
    value
        .filter(|x| x.abs() <= Decimal::from(1_000_000_000_000_000_000u64))
        .ok_or_else(|| AppError::bad("ledger_overflow", "台账累计数值过大，无法可靠计算"))
}
fn replay(store: &Store) -> Result<BTreeMap<(String, String), Book>, AppError> {
    replay_effects(store).map(|(books, _)| books)
}
type ReplayResult = (BTreeMap<(String, String), Book>, Vec<Value>);

fn replay_effects(store: &Store) -> Result<ReplayResult, AppError> {
    let mut sorted: Vec<_> = store.trades.iter().filter(|t| !t.voided).collect();
    sorted.sort_by(|a, b| {
        (
            &a.input.date,
            a.input.r#type != "split",
            &a.created_at,
            &a.input.id,
        )
            .cmp(&(
                &b.input.date,
                b.input.r#type != "split",
                &b.created_at,
                &b.input.id,
            ))
    });
    let mut books: BTreeMap<(String, String), Book> = BTreeMap::new();
    let mut effects = vec![];
    for record in sorted {
        let t = &record.input;
        validate_trade(t)?;
        let b = books
            .entry((t.account.clone(), t.symbol.clone()))
            .or_insert_with(|| Book {
                account: t.account.clone(),
                symbol: t.symbol.clone(),
                ..Book::default()
            });
        let mut net_proceeds = None;
        let before_realized = b.realized;
        let before_dividends = b.dividends;
        let before_cost = b.cost;
        let opened_before = b.opened_at.clone();
        let shares = optional(&t.shares)?.unwrap_or_default();
        let price = optional(&t.price)?.unwrap_or_default();
        let fee = optional(&t.fee)?.unwrap_or_default();
        match t.r#type.as_str() {
            "opening" | "buy" => {
                if b.shares == Decimal::ZERO {
                    b.opened_at = t.date.clone();
                }
                b.shares = checked(b.shares.checked_add(shares))?;
                b.cost = checked(b.cost.checked_add(checked(shares.checked_mul(price))?))?;
                b.cost = checked(b.cost.checked_add(fee))?;
                b.fees = checked(b.fees.checked_add(fee))?;
            }
            "sell" => {
                if shares > b.shares {
                    return Err(AppError::new(
                        StatusCode::CONFLICT,
                        "oversell",
                        "该账户存在卖出超过当时持仓的流水；请检查日期、账户和前序记录",
                    ));
                }
                let allocated = if shares == b.shares {
                    b.cost
                } else {
                    checked(checked(b.cost.checked_div(b.shares))?.checked_mul(shares))?
                };
                let proceeds = checked(checked(shares.checked_mul(price))?.checked_sub(fee))?;
                net_proceeds = Some(proceeds);
                b.realized = checked(
                    b.realized
                        .checked_add(checked(proceeds.checked_sub(allocated))?),
                )?;
                b.cost = checked(b.cost.checked_sub(allocated))?;
                b.shares -= shares;
                if b.shares == Decimal::ZERO {
                    b.cost = Decimal::ZERO;
                }
                b.fees = checked(b.fees.checked_add(fee))?;
            }
            "dividend" => {
                if b.last_date.is_empty() {
                    return Err(AppError::bad(
                        "missing_position_history",
                        "请先补记该账户的持仓历史，再记到账分红",
                    ));
                }
                b.dividends = checked(b.dividends.checked_add(optional(&t.amount)?.unwrap()))?;
            }
            "split" => {
                if b.shares == Decimal::ZERO {
                    return Err(AppError::bad(
                        "missing_position",
                        "送转之前没有可重放的持仓；同日送转先于买卖",
                    ));
                }
                b.shares = checked(b.shares.checked_mul(optional(&t.ratio)?.unwrap()))?;
                if b.shares.scale() > 8 {
                    return Err(AppError::bad(
                        "fractional_shares",
                        "送转后数量超过8位小数，请核对实际到账数量",
                    ));
                }
                b.latest_split_date = NaiveDate::parse_from_str(&t.date, "%Y-%m-%d").ok();
            }
            _ => unreachable!(),
        }
        b.name = t.name.clone();
        b.last_date = t.date.clone();
        let sold_cost = (t.r#type == "sell").then(|| before_cost - b.cost);
        let holding_days = NaiveDate::parse_from_str(&opened_before, "%Y-%m-%d")
            .ok()
            .zip(NaiveDate::parse_from_str(&t.date, "%Y-%m-%d").ok())
            .map(|(a, b)| (b - a).num_days());
        effects.push(json!({"id":t.id,"date":t.date,"symbol":t.symbol,"name":t.name,"account":t.account,"type":t.r#type,"shares":t.shares,"price":t.price,"fee":t.fee,"amount":t.amount,"ratio":t.ratio,"note":t.note,
            "realized_pnl":if t.r#type=="sell"{Some(text(b.realized-before_realized))}else{None},"dividend":text(b.dividends-before_dividends),"allocated_cost":sold_cost.map(text),"net_proceeds":net_proceeds.map(text),"holding_days":if t.r#type=="sell"{holding_days}else{None},"source":"local_trade_record","recorded_at":record.created_at}));
    }
    if books
        .values()
        .filter(|b| b.shares > Decimal::ZERO)
        .map(|b| &b.symbol)
        .collect::<BTreeSet<_>>()
        .len()
        > 30
    {
        return Err(AppError::bad(
            "holding_limit",
            "当前版本最多记录30种在持证券",
        ));
    }
    Ok((books, effects))
}
fn load(state: &AppState) -> Result<Store, AppError> {
    let path = state.config.data_dir.join("portfolio.json");
    if !path.exists() {
        return Ok(Store::default());
    }
    let store: Store = serde_json::from_value(storage::read_json(&path)?)
        .map_err(|_| AppError::unavailable("invalid_portfolio", "本地股票台账格式损坏"))?;
    if store.version != 1 {
        return Err(AppError::unavailable(
            "unsupported_portfolio",
            "无法读取此版本的股票台账",
        ));
    }
    Ok(store)
}
fn view(store: &Store) -> Result<Value, AppError> {
    let books = replay(store)?;
    let mut holdings = Vec::new();
    let mut closed = Vec::new();
    let mut cost_total = Decimal::ZERO;
    let mut realized = Decimal::ZERO;
    let mut dividends = Decimal::ZERO;
    let mut fees = Decimal::ZERO;
    let mut covered_value = Decimal::ZERO;
    let mut covered_cost = Decimal::ZERO;
    let mut quoted_count = 0;
    for b in books.values() {
        realized = checked(realized.checked_add(b.realized))?;
        dividends = checked(dividends.checked_add(b.dividends))?;
        fees = checked(fees.checked_add(b.fees))?;
        let mut row = json!({"account":b.account,"symbol":b.symbol,"name":b.name,"shares":text(b.shares),"unit_cost":if b.shares>Decimal::ZERO {Some(text(b.cost/b.shares))}else{None},"cost_total":text(b.cost),"realized_pnl":text(b.realized),"dividends":text(b.dividends),"fees":text(b.fees),"opened_at":b.opened_at,"last_date":b.last_date});
        if b.shares == Decimal::ZERO {
            closed.push(row);
            continue;
        }
        cost_total = checked(cost_total.checked_add(b.cost))?;
        let quote = store.quotes.get(&b.symbol).cloned().unwrap_or(Value::Null);
        let quote_time = quote["as_of"]
            .as_str()
            .and_then(|s| DateTime::parse_from_rfc3339(s).ok());
        let valid_time = quote_time.is_some_and(|t| {
            t <= Utc::now() && Utc::now().signed_duration_since(t) <= Duration::days(7)
        });
        // raw价格与送转后股数必须属于同一股本口径；不能靠清缓存绕过此检查。
        let split_after_quote =
            quote_time
                .zip(b.latest_split_date)
                .is_some_and(|(time, split_date)| {
                    (time.with_timezone(&Utc) + Duration::hours(8)).date_naive() < split_date
                });
        let incompatible = valid_time && quote["state"] == "available" && split_after_quote;
        let price = if valid_time && quote["state"] == "available" && !split_after_quote {
            quote["price"]
                .as_str()
                .and_then(|s| number(s).ok())
                .filter(|x| *x > Decimal::ZERO)
        } else {
            None
        };
        let market_value = price
            .map(|p| checked(p.checked_mul(b.shares)))
            .transpose()?;
        if let Some(value) = market_value {
            covered_value = checked(covered_value.checked_add(value))?;
            covered_cost = checked(covered_cost.checked_add(b.cost))?;
            quoted_count += 1;
        }
        let pnl = market_value.map(|v| v - b.cost);
        row["price"] = json!(price.map(text));
        row["market_value"] = json!(market_value.map(text));
        row["unrealized_pnl"] = json!(pnl.map(text));
        row["unrealized_pct"] = json!(if b.cost > Decimal::ZERO {
            pnl.and_then(|p| p.checked_div(b.cost))
                .and_then(|p| p.checked_mul(Decimal::ONE_HUNDRED))
                .map(text)
        } else {
            None
        });
        row["price_as_of"] = quote["as_of"].clone();
        row["snapshot_id"] = quote["snapshot_id"].clone();
        row["quote_state"] = json!(if price.is_some() {
            "available"
        } else if incompatible {
            "corporate_action_pending"
        } else if quote["state"] == "available" {
            "stale"
        } else {
            "missing"
        });
        row["price_basis"] = json!("daily_close");
        row["source"] = quote["source"].clone();
        row["collected_at"] = quote["collected_at"].clone();
        row["quote_error"] = if incompatible {
            json!("split_after_quote")
        } else {
            quote["error_code"].clone()
        };
        row["quote_reason"] = if incompatible {
            json!(
                "报价日早于该账户最新有效送转日；等待送转当日或之后的完整未复权日K收盘价，旧报价未用于估值和预警。"
            )
        } else {
            Value::Null
        };
        row["plan"] = json!(
            store
                .plans
                .iter()
                .find(|p| p.input.account == b.account && p.input.symbol == b.symbol)
        );
        holdings.push(row);
    }
    let complete = quoted_count == holdings.len();
    for h in &mut holdings {
        let value = h["market_value"]
            .as_str()
            .and_then(|s| Decimal::from_str(s).ok());
        let weight = if complete && covered_value > Decimal::ZERO {
            value.map(|v| v / covered_value * Decimal::ONE_HUNDRED)
        } else {
            None
        };
        h["weight_pct"] = json!(weight.map(text));
        let price = h["price"].as_str().and_then(|s| number(s).ok());
        let mut alerts = Vec::new();
        for (field, code, below) in [
            ("stop_price", "stop_reached", true),
            ("target_price", "target_reached", false),
        ] {
            if let Some((p, threshold)) =
                price.zip(h["plan"][field].as_str().and_then(|s| number(s).ok()))
                && if below {
                    p <= threshold
                } else {
                    p >= threshold
                }
            {
                alerts.push(code);
            }
        }
        if let Some((w, limit)) = weight.zip(
            h["plan"]["max_position_pct"]
                .as_str()
                .and_then(|s| number(s).ok()),
        ) && w > limit
        {
            alerts.push("weight_exceeded");
        }
        h["alerts"] = json!(alerts);
    }
    Ok(
        json!({"privacy_hidden":store.privacy_hidden,"privacy":"local_only_excluded_from_model","method":"moving_average","currency":"CNY","holdings":holdings,"closed":closed,"trades":store.trades,"plans":store.plans,"image_imports":store.image_imports.values().collect::<Vec<_>>(),
        "summary":{"holding_count":holdings.len(),"quoted_count":quoted_count,"cost_total":text(cost_total),"market_value":if complete{Some(text(covered_value))}else{None},"unrealized_pnl":if complete{Some(text(covered_value-cost_total))}else{None},"covered_market_value":text(covered_value),"covered_unrealized_pnl":text(covered_value-covered_cost),"realized_pnl":text(realized),"dividends":text(dividends),"fees":text(fees)},
        "warnings":["手工台账，仅供核对；不是券商账户或真实成交确认。","固定使用移动加权成本，买入费用入成本，卖出费用扣所得，分红单列。","估值采用完整未复权日K收盘价，7个自然日过期；无现金余额，不计算账户总资产/总收益率。","同日先送转后成交，未校验交易日历、T+1与实际可售；配股、换股等复杂公司行动暂不支持。","研究不读取私人记录；只有主动上传的图片交给AI识别。"]}),
    )
}
fn save(state: &AppState, store: &Store) -> Result<Json<Value>, AppError> {
    let result = view(store)?;
    storage::write_json(&state.config.data_dir.join("portfolio.json"), &json!(store))?;
    Ok(Json(result))
}
async fn get_portfolio(State(state): State<AppState>) -> Result<Json<Value>, AppError> {
    Ok(Json(view(&load(&state)?)?))
}
/// 复盘沿用同一账本重放，周期前的记录只用于正确分摊成本。
pub(crate) fn review_ledger(state: &AppState, start: &str, end: &str) -> Result<Value, AppError> {
    let store = load(state)?;
    review_ledger_value(&serde_json::to_value(store).unwrap(), start, end)
}
pub fn review_ledger_value(value: &Value, start: &str, end: &str) -> Result<Value, AppError> {
    let mut store: Store = serde_json::from_value(value.clone())
        .map_err(|_| AppError::bad("invalid_portfolio", "交易记录格式有误"))?;
    let from = NaiveDate::parse_from_str(start, "%Y-%m-%d")
        .map_err(|_| AppError::bad("invalid_period", "开始日期有误"))?;
    let until = NaiveDate::parse_from_str(end, "%Y-%m-%d")
        .map_err(|_| AppError::bad("invalid_period", "结束日期有误"))?;
    if from > until {
        return Err(AppError::bad("invalid_period", "开始日期不能晚于结束日期"));
    }
    store.trades.retain(|t| t.input.date.as_str() <= end);
    if store.version != 1 {
        return Err(AppError::bad(
            "unsupported_portfolio",
            "无法读取此版本的交易记录",
        ));
    }
    store.quotes.retain(|_, q| {
        q["as_of"]
            .as_str()
            .and_then(|s| DateTime::parse_from_rfc3339(s).ok())
            .is_some_and(|t| (t.with_timezone(&Utc) + Duration::hours(8)).date_naive() <= until)
    });
    let (_, effects) = replay_effects(&store)?;
    let selected: Vec<_> = effects
        .into_iter()
        .filter(|e| e["date"].as_str().is_some_and(|d| d >= start && d <= end))
        .collect();
    let portfolio = view(&store)?;
    Ok(
        json!({"items":selected,"summary":review_statistics(&selected)?,"holdings":portfolio["holdings"],"privacy_hidden":store.privacy_hidden,
        "imports":store.image_imports.values().collect::<Vec<_>>(),"method":"moving_average","notice":"依据本机流水计算，不代表已核对券商账户；已实现盈亏包含分摊买入费用和本次卖出费用，现金分红单列。"}),
    )
}
pub(crate) fn review_statistics(rows: &[Value]) -> Result<Value, AppError> {
    let mut realized = Decimal::ZERO;
    let mut fees = Decimal::ZERO;
    let mut dividends = Decimal::ZERO;
    let (mut wins, mut losses, mut flat, mut buys, mut sells) =
        (0usize, 0usize, 0usize, 0usize, 0usize);
    let mut daily = BTreeMap::<String, (Decimal, Decimal, usize)>::new();
    let mut contribution = BTreeMap::<String, (String, Decimal, usize)>::new();
    let mut traded = BTreeMap::<String, (usize, usize)>::new();
    for r in rows {
        let n = |key: &str| -> Result<Decimal, AppError> {
            match &r[key] {
                Value::Null => Ok(Decimal::ZERO),
                Value::String(s) => {
                    Decimal::from_str(s).map_err(|_| AppError::bad("review_number", "复盘数值无效"))
                }
                _ => Err(AppError::bad("review_number", "复盘数值需为十进制字符串")),
            }
        };
        let pnl = n("realized_pnl")?;
        let fee = n("fee")?;
        let cash = n("dividend")?;
        realized = checked(realized.checked_add(pnl))?;
        fees = checked(fees.checked_add(fee))?;
        dividends = checked(dividends.checked_add(cash))?;
        let date = r["date"].as_str().unwrap_or("").to_owned();
        let symbol = r["symbol"].as_str().unwrap_or("").to_owned();
        let day = daily.entry(date.clone()).or_default();
        day.0 = checked(day.0.checked_add(checked(pnl.checked_add(cash))?))?;
        day.1 = checked(day.1.checked_add(fee))?;
        day.2 += 1;
        let stock = contribution.entry(symbol.clone()).or_insert((
            r["name"].as_str().unwrap_or("").to_owned(),
            Decimal::ZERO,
            0,
        ));
        stock.1 = checked(stock.1.checked_add(checked(pnl.checked_add(cash))?))?;
        stock.2 += 1;
        let directions = traded
            .entry(format!(
                "{date}:{symbol}:{}",
                r["account"].as_str().unwrap_or("")
            ))
            .or_default();
        if r["type"] == "buy" {
            buys += 1;
            directions.0 += 1;
        }
        if r["type"] == "sell" {
            sells += 1;
            directions.1 += 1;
            if pnl > Decimal::ZERO {
                wins += 1;
            } else if pnl < Decimal::ZERO {
                losses += 1;
            } else {
                flat += 1;
            }
        }
    }
    let mut cumulative = Decimal::ZERO;
    let mut timeline = vec![];
    for (date, (pnl, fee, count)) in daily {
        cumulative = checked(cumulative.checked_add(pnl))?;
        timeline.push(json!({"date":date,"pnl":text(pnl),"cumulative_realized":text(cumulative),"fees":text(fee),"count":count}));
    }
    Ok(
        json!({"records":rows.len(),"buys":buys,"sells":sells,"wins":wins,"losses":losses,"flat":flat,"profitable_sales_percent":if wins+losses==0{None}else{Some(text(Decimal::from(wins as u64)*Decimal::from(100)/Decimal::from((wins+losses) as u64)))},"realized_pnl":text(realized),"dividends":text(dividends),"fees":text(fees),"net_realized_and_dividends":text(checked(realized.checked_add(dividends))?),"timeline":timeline,"contribution":contribution.into_iter().map(|(symbol,(name,pnl,count))|json!({"symbol":symbol,"name":name,"pnl":text(pnl),"count":count})).collect::<Vec<_>>(),"same_day_two_way_count":traded.values().filter(|(buy,sell)|*buy>0&&*sell>0).count(),"account_return":null,"max_drawdown":null,"risk_adjusted_return":null,"limitations":["卖出盈利占比按卖出记录计算，排除持平，不等于完整往返交易胜率。","没有完整期初资产与出入金，不计算账户收益率、净值回撤或夏普。","同日记录没有精确成交时间时，按本机记录顺序重放；需要用户核对。"]}),
    )
}

async fn trade(
    State(state): State<AppState>,
    Json(input): Json<TradeInput>,
) -> Result<Json<Value>, AppError> {
    validate_trade(&input)?;
    let _guard = state.review_lock.lock().await;
    let mut store = load(&state)?;
    if let Some(old) = store.trades.iter().find(|t| t.input.id == input.id) {
        return if old.input == input {
            Ok(Json(view(&store)?))
        } else {
            Err(AppError::new(
                StatusCode::CONFLICT,
                "id_conflict",
                "相同ID已用于不同流水",
            ))
        };
    }
    if store.trades.len() >= 5000 {
        return Err(AppError::bad(
            "ledger_limit",
            "台账最多5000条记录，请先备份并整理",
        ));
    }
    store.trades.push(Trade {
        input,
        created_at: Utc::now().to_rfc3339(),
        voided: false,
    });
    save(&state, &store)
}
async fn void_trade(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    let _guard = state.review_lock.lock().await;
    let mut store = load(&state)?;
    let trade = store
        .trades
        .iter_mut()
        .find(|t| t.input.id == id)
        .ok_or_else(|| AppError::new(StatusCode::NOT_FOUND, "not_found", "没有找到该流水"))?;
    if trade.voided {
        return Ok(Json(view(&store)?));
    }
    trade.voided = true;
    save(&state, &store)
}
async fn plan(
    State(state): State<AppState>,
    Json(input): Json<PlanInput>,
) -> Result<Json<Value>, AppError> {
    identity(&input.account, &input.symbol, &input.name)?;
    if !matches!(
        input.status.as_str(),
        "watching" | "planned" | "holding" | "closed"
    ) || input.thesis.chars().count() > 2000
    {
        return Err(AppError::bad("invalid_plan", "计划状态或说明无效"));
    }
    for value in [&input.planned_price, &input.stop_price, &input.target_price] {
        if optional(value)?.is_some_and(|v| v <= Decimal::ZERO) {
            return Err(AppError::bad("invalid_plan", "计划价格必须大于0"));
        }
    }
    if optional(&input.max_position_pct)?
        .is_some_and(|v| v <= Decimal::ZERO || v > Decimal::ONE_HUNDRED)
        || optional(&input.stop_price)?
            .zip(optional(&input.target_price)?)
            .is_some_and(|(s, t)| s >= t)
    {
        return Err(AppError::bad(
            "invalid_plan",
            "最大仓位需大于0且不超过100%，止损价须低于目标价",
        ));
    }
    let _guard = state.review_lock.lock().await;
    let mut store = load(&state)?;
    let found = store
        .plans
        .iter()
        .position(|p| p.input.account == input.account && p.input.symbol == input.symbol);
    let plan = Plan {
        input,
        updated_at: Utc::now().to_rfc3339(),
    };
    if let Some(i) = found {
        store.plans[i] = plan;
    } else {
        if store.plans.len() >= 100 {
            return Err(AppError::bad("plan_limit", "最多100条跟踪计划"));
        }
        store.plans.push(plan);
    }
    save(&state, &store)
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Privacy {
    hidden: bool,
}
async fn privacy(
    State(state): State<AppState>,
    Json(input): Json<Privacy>,
) -> Result<Json<Value>, AppError> {
    let _guard = state.review_lock.lock().await;
    let mut store = load(&state)?;
    store.privacy_hidden = input.hidden;
    save(&state, &store)
}
async fn refresh(State(state): State<AppState>) -> Result<Json<Value>, AppError> {
    let _permit = state.batch_limit.clone().try_acquire_owned().map_err(|_| {
        AppError::new(
            StatusCode::TOO_MANY_REQUESTS,
            "busy",
            "批量任务繁忙，请稍后再试",
        )
    })?;
    let symbols: Vec<_> = replay(&load(&state)?)?
        .values()
        .filter(|b| b.shares > Decimal::ZERO)
        .map(|b| b.symbol.clone())
        .collect::<BTreeSet<_>>()
        .into_iter()
        .collect();
    let mut pending=stream::iter(symbols.clone()).map(|symbol|{let state=&state;async move{
        let result=load_analysis(state,AnalysisQuery{symbol:symbol.clone(),adjustment:"raw".into(),refresh:true}).await;
        let quote=match result {
            Ok(snapshot)=>{
                let close=snapshot["series"].as_array().and_then(|rows|rows.last()).map(|r|r["close"].clone()).unwrap_or(Value::Null);
                json!({"state":if snapshot["quality"]=="available"&&close.is_string(){"available"}else{"missing"},"price":close,"as_of":snapshot["as_of"],"collected_at":snapshot["generated_at"],"snapshot_id":snapshot["snapshot_id"],"source":"online_sparkdata","error_code":null})
            },Err(error)=>json!({"state":"missing","price":null,"error_code":error.code,"collected_at":Utc::now().to_rfc3339()})
        };(symbol,quote)
    }}).buffer_unordered(3);
    let until = tokio::time::Instant::now() + std::time::Duration::from_secs(70);
    let mut quotes = BTreeMap::new();
    while let Ok(Some((symbol, quote))) = tokio::time::timeout_at(until, pending.next()).await {
        quotes.insert(symbol, quote);
    }
    for symbol in symbols {
        quotes.entry(symbol).or_insert_with(||json!({"state":"missing","price":null,"error_code":"timeout","collected_at":Utc::now().to_rfc3339()}));
    }
    let _guard = state.review_lock.lock().await;
    let mut store = load(&state)?;
    store.quotes.extend(quotes);
    save(&state, &store)
}
pub(crate) fn routes() -> Router<crate::server::ServerState> {
    Router::new()
        .merge(images::routes())
        .route("/api/v1/portfolio", get(get_portfolio))
        .route("/api/v1/portfolio/trades", post(trade))
        .route("/api/v1/portfolio/trades/{id}/void", post(void_trade))
        .route("/api/v1/portfolio/plans", put(plan))
        .route("/api/v1/portfolio/privacy", post(privacy))
        .route("/api/v1/portfolio/refresh", post(refresh))
}
