use chrono::{DateTime, Utc};
use rust_decimal::{Decimal, MathematicalOps};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::{collections::BTreeSet, str::FromStr};

const ZERO: Decimal = Decimal::ZERO;
const ONE: Decimal = Decimal::ONE;
const HUNDRED: Decimal = Decimal::ONE_HUNDRED;

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct Bar {
    pub instrument_id: String,
    pub event_time: String,
    pub open: String,
    pub high: String,
    pub low: String,
    pub close: String,
    pub volume: String,
    pub adjustment: String,
    pub aggregation_source: String,
    #[serde(default)]
    pub timeframe: String,
    #[serde(default)]
    pub suspended: bool,
}

#[derive(Clone, Deserialize, Serialize)]
pub struct AnalysisInput {
    pub symbol: String,
    pub name: String,
    pub asset_class: String,
    pub adjustment: String,
    pub generated_at: String,
    pub bars: Vec<Bar>,
    #[serde(default)]
    pub quote: Value,
    #[serde(default)]
    pub sources: Vec<Value>,
    #[serde(default)]
    pub warnings: Vec<String>,
}

#[derive(Serialize)]
struct Metric {
    id: String,
    label: String,
    value: Option<String>,
    unit: String,
    status: String,
    reason: Option<String>,
    as_of: Option<String>,
    evidence_ids: Vec<String>,
    source_groups: Vec<String>,
    parameters: Value,
}

#[derive(Serialize)]
struct Signal {
    metric_id: String,
    label: String,
    weight: String,
    value: Option<String>,
    unit: String,
    status: String,
    reason: Option<String>,
    interpretation: String,
    direction: i8,
    evidence_ids: Vec<String>,
    source_groups: Vec<String>,
}

fn text(value: Decimal) -> String {
    value.round_dp(8).normalize().to_string()
}

fn decimal(raw: &str, max: Decimal) -> Result<Decimal, String> {
    let number = Decimal::from_str(raw).map_err(|_| "invalid_decimal".to_string())?;
    if number < ZERO || number > max || number.scale() > 12 {
        return Err("decimal_out_of_range".into());
    }
    Ok(number)
}

pub fn valid_symbol(symbol: &str) -> bool {
    let Some((mic, code)) = symbol.split_once(':') else {
        return false;
    };
    matches!(mic, "XSHG" | "XSHE" | "XBSE")
        && code.len() == 6
        && code.bytes().all(|x| x.is_ascii_digit())
}

fn sma(values: &[Decimal], n: usize) -> Vec<Option<Decimal>> {
    let mut sum = ZERO;
    values
        .iter()
        .enumerate()
        .map(|(i, value)| {
            sum += value;
            if i >= n {
                sum -= values[i - n];
            }
            (i + 1 >= n).then(|| sum / Decimal::from(n))
        })
        .collect()
}

fn ema(values: &[Decimal], n: usize) -> Vec<Option<Decimal>> {
    let alpha = Decimal::from(2) / Decimal::from(n + 1);
    let mut previous = None;
    let mut sum = ZERO;
    values
        .iter()
        .enumerate()
        .map(|(i, value)| {
            sum += value;
            if i + 1 < n {
                None
            } else {
                let current = previous
                    .map(|p| alpha * value + (ONE - alpha) * p)
                    .unwrap_or(sum / Decimal::from(n));
                previous = Some(current);
                Some(current)
            }
        })
        .collect()
}

fn rma(values: &[Decimal], n: usize) -> Vec<Option<Decimal>> {
    let mut previous = None;
    let mut sum = ZERO;
    values
        .iter()
        .enumerate()
        .map(|(i, value)| {
            sum += value;
            if i + 1 < n {
                None
            } else {
                let current = previous
                    .map(|p| (p * Decimal::from(n - 1) + value) / Decimal::from(n))
                    .unwrap_or(sum / Decimal::from(n));
                previous = Some(current);
                Some(current)
            }
        })
        .collect()
}

fn last(values: &[Option<Decimal>]) -> Option<Decimal> {
    values.last().copied().flatten()
}

fn relative(value: Decimal, base: Decimal) -> Option<Decimal> {
    (base != ZERO).then(|| (value / base - ONE) * HUNDRED)
}

fn direction(value: Option<Decimal>, threshold: Decimal) -> i8 {
    match value {
        Some(v) if v > threshold => 1,
        Some(v) if v < -threshold => -1,
        _ => 0,
    }
}

#[allow(clippy::too_many_arguments)]
fn metric(
    id: &str,
    label: &str,
    value: Option<Decimal>,
    unit: &str,
    parameters: Value,
    groups: &[String],
    as_of: &Option<String>,
    stale: bool,
) -> Metric {
    let status = if value.is_none() {
        "insufficient_history"
    } else if stale {
        "stale"
    } else {
        "available"
    };
    Metric {
        id: id.into(),
        label: label.into(),
        value: value.map(text),
        unit: unit.into(),
        status: status.into(),
        reason: match status {
            "insufficient_history" => Some("预热样本不足或分母为零".into()),
            "stale" => Some("末个日K距获取时间超过7个自然日；缺少交易日历核验".into()),
            _ => None,
        },
        as_of: as_of.clone(),
        evidence_ids: value
            .map(|_| vec![format!("metric:{id}")])
            .unwrap_or_default(),
        source_groups: groups.to_vec(),
        parameters,
    }
}

fn signal(metric: &Metric, weight: &str, direction: i8, interpretation: &str) -> Signal {
    Signal {
        metric_id: metric.id.clone(),
        label: metric.label.clone(),
        weight: weight.into(),
        value: metric.value.clone(),
        unit: metric.unit.clone(),
        status: metric.status.clone(),
        reason: metric.reason.clone(),
        interpretation: interpretation.into(),
        direction: if metric.status == "available" {
            direction
        } else {
            0
        },
        evidence_ids: metric.evidence_ids.clone(),
        source_groups: metric.source_groups.clone(),
    }
}

fn missing(id: &str, label: &str, weight: &str, reason: &str) -> Signal {
    Signal {
        metric_id: id.into(),
        label: label.into(),
        weight: weight.into(),
        value: None,
        unit: String::new(),
        status: "unavailable".into(),
        reason: Some(reason.into()),
        interpretation: "不参与方向判断".into(),
        direction: 0,
        evidence_ids: vec![],
        source_groups: vec![],
    }
}

fn dimension(id: &str, label: &str, signals: Vec<Signal>, as_of: &Option<String>) -> Value {
    let usable: Vec<_> = signals.iter().filter(|s| s.status == "available").collect();
    let coverage: Decimal = usable
        .iter()
        .map(|s| Decimal::from_str(&s.weight).unwrap())
        .sum();
    let weighted: Decimal = usable
        .iter()
        .map(|s| Decimal::from_str(&s.weight).unwrap() * Decimal::from(s.direction))
        .sum();
    let positive = usable.iter().any(|s| s.direction > 0);
    let negative = usable.iter().any(|s| s.direction < 0);
    let status = if coverage < Decimal::new(5, 1) {
        "unavailable"
    } else if positive && negative {
        "mixed"
    } else if weighted > Decimal::new(1, 1) {
        "supportive"
    } else if weighted < Decimal::new(-1, 1) {
        "adverse"
    } else {
        "mixed"
    };
    let groups: BTreeSet<_> = usable
        .iter()
        .flat_map(|s| s.source_groups.clone())
        .collect();
    let evidence: BTreeSet<_> = usable.iter().flat_map(|s| s.evidence_ids.clone()).collect();
    let conflicts: Vec<_> = if positive && negative {
        usable
            .iter()
            .filter(|s| s.direction != 0)
            .map(|s| s.metric_id.clone())
            .collect()
    } else {
        vec![]
    };
    json!({
        "id":id,"label":label,"status":status,"coverage":text(coverage),
        "available_inputs":usable.len(),"expected_inputs":signals.len(),
        "weighted_direction": if usable.is_empty() { None } else {Some(text(weighted))},
        "signals":signals,"source_groups":groups,"evidence_ids":evidence,
        "conflicts":conflicts,"as_of":if usable.is_empty(){None}else{as_of.clone()},
        "template_version":"six-dimensions-v0.2"
    })
}

pub fn analyze(input: &AnalysisInput) -> Result<Value, String> {
    analyze_at(input, &input.generated_at)
}
/// 历史复盘按选定时点评估指标，采集时间仍保留真实时间。
pub fn analyze_at(input: &AnalysisInput, reference_time: &str) -> Result<Value, String> {
    if !matches!(input.asset_class.as_str(), "equity" | "etf" | "index") {
        return Err("unsupported_asset_class".into());
    }
    if !valid_symbol(&input.symbol)
        || !matches!(input.adjustment.as_str(), "raw" | "forward" | "backward")
    {
        return Err("invalid_symbol_or_adjustment".into());
    }
    if input.asset_class != "equity" && input.adjustment != "raw" {
        return Err("adjustment_not_supported".into());
    }
    if input.bars.len() > 5000 {
        return Err("too_many_bars".into());
    }
    let generated =
        DateTime::parse_from_rfc3339(&input.generated_at).map_err(|_| "invalid_as_of")?;
    let reference =
        DateTime::parse_from_rfc3339(reference_time).map_err(|_| "invalid_reference_time")?;
    if reference > generated {
        return Err("future_reference_time".into());
    }
    let mut previous_time = None;
    let mut bars = Vec::new();
    let mut closes = Vec::new();
    let mut highs = Vec::new();
    let mut lows = Vec::new();
    let mut volumes = Vec::new();
    let mut warnings = input.warnings.clone();
    let mut skipped = 0;
    for bar in &input.bars {
        if bar.instrument_id != input.symbol
            || bar.adjustment != input.adjustment
            || bar.timeframe != "1d"
        {
            return Err("mixed_bar_identity".into());
        }
        if !matches!(
            bar.aggregation_source.as_str(),
            "provider" | "daily_derived" | "snapshot_derived"
        ) {
            return Err("invalid_aggregation_source".into());
        }
        let date = DateTime::parse_from_rfc3339(&bar.event_time).map_err(|_| "invalid_bar_time")?;
        if previous_time.is_some_and(|previous| date <= previous) {
            return Err("duplicate_or_unsorted_bars".into());
        }
        if date > generated || date > reference {
            return Err("future_bar".into());
        }
        previous_time = Some(date);
        let limit = Decimal::from(100_000_000u64);
        let open = decimal(&bar.open, limit)?;
        let high = decimal(&bar.high, limit)?;
        let low = decimal(&bar.low, limit)?;
        let close = decimal(&bar.close, limit)?;
        let volume = decimal(&bar.volume, Decimal::from(10_000_000_000_000_000u64))?;
        if close <= ZERO
            || open <= ZERO
            || low <= ZERO
            || high < low
            || high < open.max(close)
            || low > open.min(close)
        {
            return Err("invalid_ohlc".into());
        }
        if bar.suspended {
            skipped += 1;
            continue;
        }
        bars.push(bar.clone());
        closes.push(close);
        highs.push(high);
        lows.push(low);
        volumes.push(volume);
    }
    if skipped > 0 {
        warnings.push(format!("已剔除{skipped}根停牌Bar，窗口按有效样本计算。"));
    }
    if input.adjustment == "raw" && input.asset_class == "equity" {
        warnings.push("当前股票未复权，公司行动可能影响趋势与收益指标；可切换前复权。".into());
    }
    warnings.push("未接入交易日历完整性校验，不填充缺失交易日；本版本不能用于回测。".into());
    let as_of = bars.last().map(|b| b.event_time.clone());
    let stale = as_of.as_ref().is_some_and(|time| {
        DateTime::parse_from_rfc3339(time).is_ok_and(|t| (reference - t).num_days() > 7)
    });
    let price_group = format!("price:{}:1d:{}", input.symbol, input.adjustment);
    let volume_group = format!("volume:{}:1d", input.symbol);
    let price_groups = vec![price_group.clone()];
    let both_groups = vec![price_group, volume_group.clone()];
    let n = closes.len();
    let ma20 = sma(&closes, 20);
    let ma60 = sma(&closes, 60);
    let ema12 = ema(&closes, 12);
    let ema26 = ema(&closes, 26);
    let dif: Vec<_> = ema12
        .iter()
        .zip(&ema26)
        .map(|(a, b)| a.zip(*b).map(|(x, y)| x - y))
        .collect();
    let dif_ready: Vec<_> = dif.iter().flatten().copied().collect();
    let dea_ready = ema(&dif_ready, 9);
    let mut dea = vec![None; n.min(25)];
    dea.extend(dea_ready);
    let histogram: Vec<_> = dif
        .iter()
        .zip(&dea)
        .map(|(a, b)| a.zip(*b).map(|(x, y)| x - y))
        .collect();
    let deltas: Vec<_> = closes.windows(2).map(|w| w[1] - w[0]).collect();
    let gains = rma(
        &deltas
            .iter()
            .map(|d| d.max(&ZERO).to_owned())
            .collect::<Vec<_>>(),
        14,
    );
    let losses = rma(
        &deltas.iter().map(|d| (-d).max(ZERO)).collect::<Vec<_>>(),
        14,
    );
    let mut rsi = if n == 0 { vec![] } else { vec![None] };
    rsi.extend(gains.iter().zip(losses).map(|(gain, loss)| {
        gain.zip(loss).map(|(g, l)| {
            if g == ZERO && l == ZERO {
                Decimal::from(50)
            } else if l == ZERO {
                HUNDRED
            } else {
                HUNDRED - HUNDRED / (ONE + g / l)
            }
        })
    }));
    let tr: Vec<_> = (0..n)
        .map(|i| {
            let range = highs[i] - lows[i];
            if i == 0 {
                range
            } else {
                range
                    .max((highs[i] - closes[i - 1]).abs())
                    .max((lows[i] - closes[i - 1]).abs())
            }
        })
        .collect();
    let atr = rma(&tr, 14);
    let mut obv = Vec::new();
    let mut total = ZERO;
    for i in 0..n {
        if i > 0 {
            total += if closes[i] > closes[i - 1] {
                volumes[i]
            } else if closes[i] < closes[i - 1] {
                -volumes[i]
            } else {
                ZERO
            };
        }
        obv.push(total);
    }
    let mut upper = vec![None; n];
    let mut lower = vec![None; n];
    for i in 19..n {
        let mean = ma20[i].unwrap();
        let variance = closes[i - 19..=i]
            .iter()
            .map(|v| (*v - mean) * (*v - mean))
            .sum::<Decimal>()
            / Decimal::from(20);
        let deviation = variance.sqrt().ok_or("invalid_variance")?;
        upper[i] = Some(mean + Decimal::from(2) * deviation);
        lower[i] = Some(mean - Decimal::from(2) * deviation);
    }
    let close = closes.last().copied();
    let price_ma20 = close.zip(last(&ma20)).and_then(|(a, b)| relative(a, b));
    let price_ma60 = close.zip(last(&ma60)).and_then(|(a, b)| relative(a, b));
    let slope20 = if n >= 25 {
        last(&ma20)
            .zip(ma20[n - 6])
            .and_then(|(a, b)| relative(a, b))
    } else {
        None
    };
    let roc20 = if n > 20 {
        relative(closes[n - 1], closes[n - 21])
    } else {
        None
    };
    let volume_ratio = if n > 20 {
        let mean = volumes[n - 21..n - 1].iter().sum::<Decimal>() / Decimal::from(20);
        (mean != ZERO).then(|| volumes[n - 1] / mean)
    } else {
        None
    };
    let obv_change = (n > 20).then(|| obv[n - 1] - obv[n - 21]);
    let values = [
        (
            "price_ma20",
            "价格相对SMA20",
            price_ma20,
            "%",
            json!({"period":20}),
        ),
        (
            "sma20_slope",
            "SMA20五期斜率",
            slope20,
            "%",
            json!({"period":20,"change_period":5}),
        ),
        (
            "price_ma60",
            "价格相对SMA60",
            price_ma60,
            "%",
            json!({"period":60}),
        ),
        (
            "rsi14",
            "RSI14",
            last(&rsi),
            "点",
            json!({"period":14,"smoothing":"Wilder","flat_value":50}),
        ),
        (
            "macd_hist",
            "MACD柱",
            last(&histogram),
            "CNY",
            json!({"fast":12,"slow":26,"signal":9,"multiplier":1}),
        ),
        ("roc20", "ROC20", roc20, "%", json!({"period":20})),
        (
            "atr14",
            "ATR14",
            last(&atr),
            "CNY",
            json!({"period":14,"smoothing":"Wilder"}),
        ),
        (
            "boll_upper",
            "布林上轨",
            last(&upper),
            "CNY",
            json!({"period":20,"deviations":2,"ddof":0}),
        ),
        (
            "boll_lower",
            "布林下轨",
            last(&lower),
            "CNY",
            json!({"period":20,"deviations":2,"ddof":0}),
        ),
    ];
    let mut metrics: Vec<_> = values
        .into_iter()
        .map(|(id, label, value, unit, parameters)| {
            metric(
                id,
                label,
                value,
                unit,
                parameters,
                &price_groups,
                &as_of,
                stale,
            )
        })
        .collect();
    metrics.push(metric(
        "volume_ratio20",
        "日线相对量",
        volume_ratio,
        "倍",
        json!({"previous_bars":20,"includes_current":false}),
        &[volume_group],
        &as_of,
        stale,
    ));
    metrics.push(metric(
        "obv_change20",
        "OBV20期变化",
        obv_change,
        "股",
        json!({"period":20}),
        &both_groups,
        &as_of,
        stale,
    ));
    for period in [5, 10, 20, 60, 120, 250] {
        metrics.push(metric(
            &format!("sma{period}"),
            &format!("SMA{period}"),
            last(&sma(&closes, period)),
            "CNY",
            json!({"period":period}),
            &price_groups,
            &as_of,
            stale,
        ));
        metrics.push(metric(
            &format!("ema{period}"),
            &format!("EMA{period}"),
            last(&ema(&closes, period)),
            "CNY",
            json!({"period":period,"seed":"SMA"}),
            &price_groups,
            &as_of,
            stale,
        ));
    }
    let get = |id: &str| metrics.iter().find(|m| m.id == id).unwrap();
    let trend = dimension(
        "trend",
        "趋势",
        vec![
            signal(
                get("price_ma20"),
                "0.5",
                direction(price_ma20, Decimal::new(5, 1)),
                "±0.5%外表示位于均线上/下方",
            ),
            signal(
                get("sma20_slope"),
                "0.3",
                direction(slope20, Decimal::new(1, 1)),
                "五期变化±0.1%外判断方向",
            ),
            signal(
                get("price_ma60"),
                "0.2",
                direction(price_ma60, Decimal::new(5, 1)),
                "与中期均线交叉核验",
            ),
        ],
        &as_of,
    );
    let rsi_direction = last(&rsi)
        .map(|v| {
            if v >= Decimal::from(55) && v <= Decimal::from(70) {
                1
            } else if v < Decimal::from(45) {
                -1
            } else {
                0
            }
        })
        .unwrap_or(0);
    let momentum = dimension(
        "momentum",
        "动量",
        vec![
            signal(
                get("rsi14"),
                "0.4",
                rsi_direction,
                "55–70动量改善；低于45偏弱；高于70仅标过热待核验",
            ),
            signal(
                get("macd_hist"),
                "0.4",
                direction(last(&histogram), ZERO),
                "柱值正负，不额外制造独立证据",
            ),
            signal(
                get("roc20"),
                "0.2",
                direction(roc20, ONE),
                "20期涨跌超±1%判断方向",
            ),
        ],
        &as_of,
    );
    let price_direction = if n > 1 {
        direction(Some(closes[n - 1] - closes[n - 2]), ZERO)
    } else {
        0
    };
    let volume_direction = if volume_ratio.is_some_and(|v| v > Decimal::new(12, 1)) {
        price_direction
    } else {
        0
    };
    let flow = dimension(
        "flow",
        "量价资金",
        vec![
            signal(
                get("volume_ratio20"),
                "0.5",
                volume_direction,
                "量超前20期均量1.2倍时结合当期价格方向；不等于资金流入",
            ),
            signal(
                get("obv_change20"),
                "0.5",
                direction(obv_change, ZERO),
                "价格与量联合派生，不能作为逐笔资金证据",
            ),
        ],
        &as_of,
    );
    let financial_reason = if input.asset_class == "equity" {
        "财务报表、披露日期与单位口径尚未完成适配"
    } else {
        "ETF/指数不能直接套用单一企业财务口径"
    };
    let quality = dimension(
        "quality",
        "企业质量",
        vec![
            missing("roe", "ROE", "0.4", financial_reason),
            missing("profit_yoy", "盈利同比", "0.3", financial_reason),
            missing("cash_conversion", "现金转化", "0.3", financial_reason),
        ],
        &None,
    );
    let valuation = dimension(
        "valuation",
        "估值空间",
        vec![
            missing(
                "pe_ttm",
                "PE(TTM)",
                "0.3",
                "需要已核验的TTM、正分母和估值时点",
            ),
            missing("pb", "PB", "0.2", "需要股东权益口径与同业可比性"),
            missing(
                "valuation_percentile",
                "估值历史分位",
                "0.5",
                "缺少固定样本、历史估值序列及清洗规则",
            ),
        ],
        &None,
    );
    let macro_dimension = dimension(
        "macro",
        "宏观事件",
        vec![
            missing(
                "macro_context",
                "宏观环境",
                "0.4",
                "宏观发布时间与修订口径未接入",
            ),
            missing("filings", "公告事件", "0.4", "公告原文与事件时点未接入"),
            missing("industry_events", "行业事件", "0.2", "未取得可溯源事件"),
        ],
        &None,
    );
    let dimensions = vec![trend, momentum, flow, quality, valuation, macro_dimension];
    let mut conflicts = Vec::new();
    for d in &dimensions {
        if !d["conflicts"].as_array().unwrap().is_empty() {
            conflicts.push(json!({"dimension_id":d["id"],"message":format!("{}子指标存在方向分歧",d["label"].as_str().unwrap()),"metric_ids":d["conflicts"]}));
        }
    }
    let a = dimensions[0]["status"].as_str().unwrap();
    let b = dimensions[1]["status"].as_str().unwrap();
    if matches!(
        (a, b),
        ("supportive", "adverse") | ("adverse", "supportive")
    ) {
        conflicts.push(json!({"dimension_id":"cross","message":"趋势与动量方向相反；两个维度来自同一价格序列，不能互作独立验证","metric_ids":["price_ma20","rsi14","macd_hist"]}));
    }
    let source_groups: BTreeSet<_> = metrics
        .iter()
        .filter(|m| m.status == "available")
        .flat_map(|m| m.source_groups.clone())
        .collect();
    let mut hasher = Sha256::new();
    hasher.update(b"six-dimensions-v0.2:analytics-v0.2:");
    hasher.update(serde_json::to_vec(input).map_err(|_| "serialization_failed")?);
    if reference != generated {
        hasher.update(reference.to_rfc3339().as_bytes());
    }
    let digest = hasher.finalize();
    let snapshot_id = format!("{digest:x}")[..32].to_owned();
    let bars_request_id = input
        .sources
        .iter()
        .find(|s| s["kind"] == "bars")
        .map(|s| s["meta"]["request_id"].clone())
        .unwrap_or(Value::Null);
    let evidence_source = if input
        .sources
        .iter()
        .any(|s| s["kind"] == "bars" && s["meta"]["source"] == "sparkdata-market-data")
    {
        "sparkdata-market-data / Rust deterministic calculation"
    } else {
        "provided_input (unverified source) / Rust deterministic calculation"
    };
    let evidence:Vec<_>=metrics.iter().filter(|m|m.value.is_some()).map(|m|json!({
        "evidence_id":format!("metric:{}",m.id),"metric_id":m.id,"label":m.label,"value":m.value,"unit":m.unit,
        "event_time":m.as_of,"available_at":Value::Null,"ingested_at":input.generated_at,
        "snapshot_id":snapshot_id,"request_id":bars_request_id,"source_record_id":format!("{}:1d:{}",input.symbol,as_of.as_deref().unwrap_or("unknown")),
        "adjustment":input.adjustment,"source_groups":m.source_groups,"quality":m.status,"source":evidence_source
    })).collect();
    let series:Vec<_>=(0..n).map(|i|json!({"time":bars[i].event_time,"open":bars[i].open,"high":bars[i].high,"low":bars[i].low,
        "close":bars[i].close,"volume":bars[i].volume,"sma20":ma20[i].map(text),"sma60":ma60[i].map(text),
        "rsi14":rsi[i].map(text),"macd_hist":histogram[i].map(text),"atr14":atr[i].map(text),
        "boll_upper":upper[i].map(text),"boll_lower":lower[i].map(text)})).collect();
    let aggregation: BTreeSet<_> = bars.iter().map(|b| b.aggregation_source.clone()).collect();
    let available_dimensions = dimensions
        .iter()
        .filter(|d| d["status"] != "unavailable")
        .count();
    Ok(json!({
        "schema_version":"0.2","snapshot_id":snapshot_id,"template_version":"six-dimensions-v0.2","calculation_version":"analytics-v0.2",
        "symbol":input.symbol,"name":input.name,"asset_class":input.asset_class,"adjustment":input.adjustment,
        "generated_at":input.generated_at,"evaluation_time":reference.to_rfc3339(),"as_of":as_of,"timeframe":"1d","bars_count":n,
        "quote":input.quote,"sources":input.sources,"aggregation_source":aggregation,
        "quality":if stale{"stale"}else if n==0{"unavailable"}else{"available"},
        "metrics":metrics,"series":series,"dimensions":dimensions,"conflicts":conflicts,"evidence":evidence,
        "evidence_summary":{"available_dimensions":available_dimensions,"total_dimensions":6,"input_group_count":source_groups.len(),"source_groups":source_groups,
            "note":"同源技术指标合并记录价格/成交量输入谱系；输入组数不是统计独立证据数。"},
        "editorial":{"type":"rule_based_research_summary","mapping_version":"six-dimensions-v0.2",
            "title":"六维指标综合研判","text":format!("当前有{available_dimensions}/6个维度具备足够输入。技术变化需与企业基本面、估值及外部条件相互核验，保留冲突和缺失，等待可检查的证据。"),
            "counter_view":"价格可能提前反映经营变化，也可能只是短期扰动；现有价格与量证据不能区分这两种解释。",
            "can_submit_orders":false},
        "warnings":warnings,"cache_hit":false,"computed_at":Utc::now().to_rfc3339()
    }))
}
