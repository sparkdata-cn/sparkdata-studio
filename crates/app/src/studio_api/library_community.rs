use super::*;

pub(super) async fn toggle_strategy(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    let market_cfg = state.config.has_market_auth();
    let cards = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let raw: Option<String> = db
                .query_row(
                    "SELECT body_json FROM strategy_cards WHERE id=?1",
                    params![id],
                    |r| r.get(0),
                )
                .optional()
                .map_err(|_| failure())?;
            let raw = raw.ok_or_else(|| AppError::bad("not_found", "策略卡片不存在"))?;
            let mut card: StrategyCard = serde_json::from_str(&raw).map_err(|_| failure())?;
            if card.status == "ARCHIVED" {
                return Err(AppError::bad("archived_locked", "已归档策略不可直接启动"));
            }
            if card.status == "ACTIVE" {
                card.status = "PAUSED".into();
            } else {
                // 服务端兜底核验：启用运行前校验策略依赖的付费数据模块均已在数据采集中心接通并开启
                let required_mods = extract_required_modules_from_deps(&card.data_deps);
                let enabled_mods = load_enabled_hub_modules(db, market_cfg)?;
                let missing_names: Vec<&'static str> = required_mods
                    .iter()
                    .filter(|c| c.as_str() != "basic" && !enabled_mods.iter().any(|e| e == *c))
                    .map(|c| official_module_name(c))
                    .collect();
                if !missing_names.is_empty() {
                    return Err(AppError::bad(
                        "missing_required_data_modules",
                        &format!(
                            "当前数据采集不足以支撑该策略运行（未就绪：{}），请先在「数据采集」接通并开启后再启动",
                            missing_names.join("、")
                        ),
                    ));
                }
                if card.quota <= 0 {
                    card.quota = 15;
                }
                card.status = "ACTIVE".into();
            }
            let updated = serde_json::to_string(&card).map_err(|_| failure())?;
            db.execute(
                "UPDATE strategy_cards SET body_json=?2 WHERE id=?1",
                params![card.id, updated],
            )
            .map_err(|_| failure())?;
            load_json_rows::<StrategyCard>(
                db,
                "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
            )
        })
        .await?;
    Ok(Json(json!({ "strategies": cards })))
}

pub(super) fn archive_strategy_in_db(
    db: &mut Connection,
    id: &str,
) -> Result<Vec<StrategyCard>, AppError> {
    ensure_seeded(db)?;
    let raw: Option<String> = db
        .query_row(
            "SELECT body_json FROM strategy_cards WHERE id=?1",
            params![id],
            |r| r.get(0),
        )
        .optional()
        .map_err(|_| failure())?;
    let raw = raw.ok_or_else(|| AppError::bad("not_found", "策略卡片不存在"))?;
    let mut card: StrategyCard = serde_json::from_str(&raw).map_err(|_| failure())?;
    if card.status == "ACTIVE" {
        return Err(AppError::bad(
            "active_cannot_archive",
            "运行中的策略不允许归档，请先暂停运行后再归档",
        ));
    }
    if card.status == "ARCHIVED" {
        return Err(AppError::bad("already_archived", "该策略已处于归档状态"));
    }
    card.status = "ARCHIVED".into();
    card.quota = 0;
    let updated = serde_json::to_string(&card).map_err(|_| failure())?;
    db.execute(
        "UPDATE strategy_cards SET body_json=?2 WHERE id=?1",
        params![card.id, updated],
    )
    .map_err(|_| failure())?;
    load_json_rows::<StrategyCard>(
        db,
        "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
    )
}

pub(super) fn delete_strategy_in_db(
    db: &mut Connection,
    id: &str,
) -> Result<Vec<StrategyCard>, AppError> {
    ensure_seeded(db)?;
    let raw: Option<String> = db
        .query_row(
            "SELECT body_json FROM strategy_cards WHERE id=?1",
            params![id],
            |r| r.get(0),
        )
        .optional()
        .map_err(|_| failure())?;
    let raw = raw.ok_or_else(|| AppError::bad("not_found", "策略卡片不存在"))?;
    let card: StrategyCard = serde_json::from_str(&raw).map_err(|_| failure())?;
    if card.status == "ACTIVE" {
        return Err(AppError::bad(
            "active_cannot_delete",
            "运行中的策略不允许删除，请先暂停运行后再删除",
        ));
    }
    db.execute("DELETE FROM strategy_cards WHERE id=?1", params![id])
        .map_err(|_| failure())?;
    load_json_rows::<StrategyCard>(
        db,
        "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
    )
}

pub(super) async fn archive_strategy(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    let cards = store_of(&state)
        .run(move |db| archive_strategy_in_db(db, &id))
        .await?;
    Ok(Json(json!({ "strategies": cards })))
}

pub(super) async fn delete_strategy(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    let cards = store_of(&state)
        .run(move |db| delete_strategy_in_db(db, &id))
        .await?;
    Ok(Json(json!({ "strategies": cards })))
}

#[derive(Deserialize)]
pub(super) struct RenameStrategyReq {
    name: String,
}

pub(super) fn rename_strategy_in_db(
    db: &mut Connection,
    id: &str,
    raw_name: &str,
) -> Result<(StrategyCard, Vec<StrategyCard>), AppError> {
    ensure_seeded(db)?;
    let clean = raw_name.trim();
    if clean.is_empty() {
        return Err(AppError::bad("invalid_name", "策略名称不能为空"));
    }
    if clean.chars().count() > 60 {
        return Err(AppError::bad("invalid_name", "策略名称最多 60 个字符"));
    }
    if clean.chars().any(char::is_control) {
        return Err(AppError::bad(
            "invalid_name",
            "策略名称不能包含换行或控制字符",
        ));
    }
    let raw: Option<String> = db
        .query_row(
            "SELECT body_json FROM strategy_cards WHERE id=?1",
            params![id],
            |r| r.get(0),
        )
        .optional()
        .map_err(|_| failure())?;
    let raw = raw.ok_or_else(|| AppError::bad("not_found", "策略卡片不存在"))?;
    let mut card: StrategyCard = serde_json::from_str(&raw).map_err(|_| failure())?;
    card.name = clean.to_owned();
    let updated = serde_json::to_string(&card).map_err(|_| failure())?;
    db.execute(
        "UPDATE strategy_cards SET body_json=?2 WHERE id=?1",
        params![card.id, updated],
    )
    .map_err(|_| failure())?;
    let cards = load_json_rows::<StrategyCard>(
        db,
        "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
    )?;
    Ok((card, cards))
}

/// `POST /api/v2/strategies/{id}/rename`：重命名策略卡片并即时持久化至 SQLite。
pub(super) async fn rename_strategy(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Json(req): Json<RenameStrategyReq>,
) -> Result<Json<Value>, AppError> {
    let (card, cards) = store_of(&state)
        .run(move |db| rename_strategy_in_db(db, &id, &req.name))
        .await?;
    Ok(Json(json!({
        "ok": true,
        "strategy": card,
        "strategies": cards
    })))
}

#[derive(Deserialize)]
pub(super) struct QuotaReq {
    quota: i64,
}

pub(super) async fn update_strategy_quota(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Json(req): Json<QuotaReq>,
) -> Result<Json<Value>, AppError> {
    let quota = req.quota.clamp(0, 65);
    let cards = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let raw: String = db
                .query_row(
                    "SELECT body_json FROM strategy_cards WHERE id=?1",
                    params![id],
                    |r| r.get(0),
                )
                .map_err(|_| AppError::bad("not_found", "策略卡片不存在"))?;
            let mut card: StrategyCard = serde_json::from_str(&raw).map_err(|_| failure())?;
            card.quota = quota;
            let updated = serde_json::to_string(&card).map_err(|_| failure())?;
            db.execute(
                "UPDATE strategy_cards SET body_json=?2 WHERE id=?1",
                params![card.id, updated],
            )
            .map_err(|_| failure())?;
            load_json_rows::<StrategyCard>(
                db,
                "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
            )
        })
        .await?;
    Ok(Json(json!({ "strategies": cards })))
}

/// `POST /api/v2/strategies/clean-examples`：一键清理所有未处于运行态（非 ACTIVE）的内置演示示例卡。
pub(super) async fn post_clean_builtin_examples(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    let (removed, cards) = store_of(&state)
        .run(|db| {
            ensure_seeded(db)?;
            let all: Vec<StrategyCard> = load_json_rows(
                db,
                "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
            )?;
            let mut removed = 0usize;
            for c in &all {
                if c.is_builtin_example && c.status != "ACTIVE" {
                    db.execute("DELETE FROM strategy_cards WHERE id=?1", params![c.id])
                        .map_err(|_| failure())?;
                    removed += 1;
                }
            }
            let remaining = load_json_rows::<StrategyCard>(
                db,
                "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
            )?;
            Ok((removed, remaining))
        })
        .await?;
    Ok(Json(json!({
        "ok": true,
        "removed_count": removed,
        "strategies": cards
    })))
}

// ==================== 策略数据消融、孵化追踪、脱敏分享与双卡基因融合接口 ====================

fn has_ascii_word(hay_lower: &str, word: &str) -> bool {
    hay_lower
        .split(|c: char| !c.is_ascii_alphanumeric() && c != '_')
        .any(|tok| tok == word)
}

pub(super) fn extract_required_modules_from_deps(deps: &str) -> Vec<String> {
    let mut out = vec!["basic".to_owned()];
    let lower = deps.to_ascii_lowercase();
    let pairs: [(&str, &[&str], &[&str]); 7] = [
        (
            "financial",
            &["财务", "财报", "基本面"],
            &["financial", "roe"],
        ),
        ("index_sector", &["指数", "板块", "行业"], &["index_sector"]),
        ("capital", &["资金", "两融", "龙虎榜", "主力"], &["capital"]),
        (
            "valuation",
            &["估值", "市盈率", "因子"],
            &["valuation", "pe", "pb", "pe_ttm", "pb_mrq"],
        ),
        ("fund", &["基金"], &["fund", "etf"]),
        (
            "research",
            &["一致预期", "预期", "评级", "研报", "机构"],
            &["research"],
        ),
        ("intraday", &["日内", "分时", "分钟"], &["intraday"]),
    ];
    for (code, zh_words, en_words) in pairs {
        let matched_zh = zh_words.iter().any(|w| deps.contains(w));
        let matched_en = en_words.iter().any(|w| has_ascii_word(&lower, w));
        if matched_zh || matched_en {
            out.push(code.to_owned());
        }
    }
    out
}

pub(super) fn format_module_deps_label(codes: &[String]) -> String {
    let mut ordered: Vec<&str> = Vec::new();
    for &c in OFFICIAL_MODULE_CODES {
        if codes.iter().any(|x| x == c) {
            ordered.push(official_module_name(c));
        }
    }
    if ordered.is_empty() {
        "SparkData (基础行情)".into()
    } else {
        format!("SparkData ({})", ordered.join(" · "))
    }
}

pub(super) fn infer_symbol_from_card(card: &StrategyCard) -> String {
    if !card.target_symbol.trim().is_empty() {
        return crate::ashare_rules::normalize_ashare_symbol(&card.target_symbol);
    }
    if let Some(first_u) = card.universe_symbols.iter().find(|s| !s.trim().is_empty()) {
        return crate::ashare_rules::normalize_ashare_symbol(first_u);
    }
    for token in card
        .market_scope
        .split([' ', '·', '（', '）', '(', ')', '，', ','])
    {
        let up = token.trim().to_uppercase();
        if up.starts_with("XSHG:") || up.starts_with("XSHE:") || up.starts_with("XBSE:") {
            return up;
        }
    }
    if card.name.contains("茅台") {
        "XSHG:600519".into()
    } else if card.name.contains("宁德") {
        "XSHE:300750".into()
    } else if card.name.contains("红利") {
        "XSHG:510880".into()
    } else if card.name.contains("黄金") {
        "XSHG:518880".into()
    } else if card.name.contains("创业板") {
        "XSHE:159915".into()
    } else {
        crate::ashare_rules::DEFAULT_PUBLIC_PREVIEW_SYMBOL.into()
    }
}

pub(super) fn normalize_models_for_export(raw: &str) -> String {
    let (clean, _) = sparkdata_harness::sanitize_public_export_text(raw);
    let compact: String = clean
        .split_whitespace()
        .filter(|t| !t.starts_with("http://") && !t.starts_with("https://"))
        .collect::<Vec<_>>()
        .join(" ");
    let trimmed = compact.trim();
    if trimmed.is_empty() {
        "SparkData Studio 多模型编排".into()
    } else {
        trimmed.chars().take(60).collect()
    }
}

/// 计算当前北京时间（UTC+8）挂钟自然日与允许进入盘后结算的最新已收盘交易基准日：
/// - 北京时间 `15:05` 之前：当日 A 股尚未完成收盘清算，最新允许结算的收盘日上限为前一自然日；
/// - 北京时间 `15:05` 及之后：允许结算至当日（`wall_bj_date`）。
pub(super) fn beijing_incubation_clock() -> (String, String) {
    let bj = Utc::now() + chrono::Duration::hours(8);
    let wall_bj_date = bj.format("%Y-%m-%d").to_string();
    let hm = bj.format("%H:%M").to_string();
    let max_closed_date = if hm.as_str() < "15:05" {
        (bj - chrono::Duration::days(1))
            .format("%Y-%m-%d")
            .to_string()
    } else {
        wall_bj_date.clone()
    };
    (wall_bj_date, max_closed_date)
}

/// 判定孵化行情来源是否属于可授予官方 `30 日实证` 与 `👑 王冠 SSS` 的受信任在线行情源（严格排除 `local_byod` 与 `synthetic_demo`）。
pub(super) fn is_official_incubation_source(ds: &str) -> bool {
    matches!(ds, "sparkdata_authenticated" | "sparkdata_public_preview")
}

fn normalize_strict_bar_ymd(raw: &str) -> Option<&str> {
    let s = raw.trim();
    if s.len() < 10 {
        return None;
    }
    let ymd = &s[..10];
    let b = ymd.as_bytes();
    if b[4] == b'-'
        && b[7] == b'-'
        && b[0..4].iter().all(|c| c.is_ascii_digit())
        && b[5..7].iter().all(|c| c.is_ascii_digit())
        && b[8..10].iter().all(|c| c.is_ascii_digit())
    {
        Some(ymd)
    } else {
        None
    }
}

/// 盘后孵化核心纯函数（测试辅助入口：模拟按最新 K 线对应自然日逐日推进官方验真孵化）。
#[cfg(test)]
pub(super) fn advance_card_incubation_with_bars(
    card: &mut StrategyCard,
    bars: &[DailyBar],
    signals: &[f64],
) -> (u32, bool, String) {
    let sim_day = bars
        .last()
        .and_then(|b| normalize_strict_bar_ymd(&b.date))
        .unwrap_or("2026-12-11")
        .to_owned();
    advance_card_incubation_with_bars_tagged_at(
        card,
        bars,
        signals,
        "sparkdata_authenticated",
        "python_sandbox",
        &sim_day,
        &sim_day,
    )
}

/// 零刷分盘后真实孵化状态机：
/// 1. 严禁未来日期：任何 `bar.date > max_closed_date` 的超前/未收盘 K 线一律剔除并拦截报错；
/// 2. 单自然日单步锁：同一北京挂钟自然日（`wall_bj_date`）最多结算 1 次，且单次最多推进 1 个真实收盘交易日（严禁批量灌入多日 K 线一次跳满 30 天）；
/// 3. 真实 A 股/ETF 规则撮合：校验停牌与涨跌停不可调仓约束，并按真实佣金/最低 5 元/过户费/ETF 免印花税与双边滑点扣费；
/// 4. 数据源分层验印：`local_byod` 自备 CSV/Parquet 仅作本机净值跟踪，严禁点亮官方 `proven_30d` 与 `👑 王冠 SSS`（加冕要求近 30 个结算日 100% 出自官方真实行情源）。
#[cfg(test)]
pub(super) fn advance_card_incubation_with_bars_tagged_at(
    card: &mut StrategyCard,
    bars: &[DailyBar],
    signals: &[f64],
    data_source: &str,
    signal_engine: &str,
    wall_bj_date: &str,
    max_closed_date: &str,
) -> (u32, bool, String) {
    let default_prof = default_market_profiles()
        .into_iter()
        .next()
        .unwrap_or_else(|| MarketProfile {
            id: "cn_a".into(),
            name: "中国 A 股".into(),
            t_plus_one: true,
            lot_size: 100,
            commission_bps: 2.5,
            min_commission_yuan: 5.0,
            sell_stamp_duty_bps: 5.0,
            transfer_fee_bps: 0.1,
            default_slippage_bps: 5.0,
            main_limit_pct: 10.0,
            growth_limit_pct: 20.0,
            active: true,
            summary: String::new(),
        });
    let sym_hint = infer_symbol_from_card(card);
    advance_card_incubation_with_profile_at(
        card,
        bars,
        signals,
        data_source,
        signal_engine,
        wall_bj_date,
        max_closed_date,
        &default_prof,
        &sym_hint,
        "",
    )
}

#[cfg(test)]
#[allow(clippy::too_many_arguments)]
pub(super) fn advance_card_incubation_with_profile_at(
    card: &mut StrategyCard,
    bars: &[DailyBar],
    signals: &[f64],
    data_source: &str,
    signal_engine: &str,
    wall_bj_date: &str,
    max_closed_date: &str,
    profile: &MarketProfile,
    symbol_hint: &str,
    name_hint: &str,
) -> (u32, bool, String) {
    advance_card_incubation_with_profile_and_capital_at(
        card,
        bars,
        signals,
        data_source,
        signal_engine,
        wall_bj_date,
        max_closed_date,
        profile,
        symbol_hint,
        name_hint,
        1_000_000.0,
    )
}

#[allow(clippy::too_many_arguments)]
pub(super) fn advance_card_incubation_with_profile_and_capital_at(
    card: &mut StrategyCard,
    bars: &[DailyBar],
    signals: &[f64],
    data_source: &str,
    signal_engine: &str,
    wall_bj_date: &str,
    max_closed_date: &str,
    profile: &MarketProfile,
    symbol_hint: &str,
    name_hint: &str,
    account_capital_yuan: f64,
) -> (u32, bool, String) {
    if card.status != "ACTIVE" {
        return (0, false, "仅运行中（ACTIVE）策略可累计盘后真实孵化".into());
    }
    if data_source == "synthetic_demo" {
        let err = "离线合成演示行情严禁推进 30 日实证孵化".to_owned();
        card.incubation_last_error = err.clone();
        return (0, false, err);
    }
    if bars.len() < 2 {
        return (
            0,
            false,
            "行情样本不足 2 个交易日，暂无法完成盘后结算".into(),
        );
    }
    if !wall_bj_date.is_empty() && card.incubation_last_wall_date == wall_bj_date {
        return (
            0,
            false,
            format!(
                "今日（{wall_bj_date}）已完成 1 次盘后孵化结算，单自然日最多推进 1 个真实收盘交易日"
            ),
        );
    }

    let mut saw_future_bar: Option<String> = None;
    let mut valid_closed_indices: Vec<(usize, String)> = Vec::new();
    for (i, b) in bars.iter().enumerate() {
        let Some(ymd) = normalize_strict_bar_ymd(&b.date) else {
            continue;
        };
        if !max_closed_date.is_empty() && ymd > max_closed_date {
            if saw_future_bar.is_none() {
                saw_future_bar = Some(ymd.to_owned());
            }
            continue;
        }
        if i >= 1 {
            valid_closed_indices.push((i, ymd.to_owned()));
        }
    }

    // 若数据源中混入未来日期 K 线（如手工构造未来日期的 BYOD 文件），直接拒绝整批行情以防污染基准时间轴
    if let Some(fut_dt) = saw_future_bar {
        let err = format!(
            "检测到晚于当前已收盘基准日（{max_closed_date}）的超前/未来行情日期 {fut_dt}，已拦截孵化结算"
        );
        card.incubation_last_error = err.clone();
        return (0, false, err);
    }

    let last_settled = card.incubation_last_date.clone();
    let next_target: Option<(usize, String)> = if last_settled.is_empty() {
        valid_closed_indices.last().cloned()
    } else {
        let last_ymd = normalize_strict_bar_ymd(&last_settled).unwrap_or(last_settled.as_str());
        // 单步推进铁律：即使跨越多个交易日未开机，单次结算亦仅认证最新 1 个已收盘交易日（杜绝先锚定老日期再一次跳满 30 天）
        valid_closed_indices
            .into_iter()
            .rfind(|(_, ymd)| ymd.as_str() > last_ymd)
    };

    let Some((idx, settle_ymd)) = next_target else {
        return (
            0,
            false,
            format!(
                "最近收盘日已是 {}，下一交易日收盘后可继续推进真实孵化",
                if last_settled.is_empty() {
                    bars.last().map(|b| b.date.as_str()).unwrap_or("今日")
                } else {
                    last_settled.as_str()
                }
            ),
        );
    };

    let prev_close = bars[idx - 1].close;
    let close = bars[idx].close;
    if prev_close <= 0.0 || close <= 0.0 {
        let err = "最新收盘行情价格异常（<= 0），已跳过本次结算".to_owned();
        card.incubation_last_error = err.clone();
        return (0, false, err);
    }

    card.incubation_last_error.clear();
    let mut peak_nav = card
        .incubation_log
        .iter()
        .map(|pt| pt.nav)
        .fold(1.0_f64, f64::max)
        .max(card.incubation_nav.max(1.0));
    let was_crown = card.crown_verified;
    let was_proven = card.proven_30d;

    // 昨日收盘生成的目标仓位决定今日真实涨跌收益（严格无未来函数）
    let desired_w = signals.get(idx - 1).copied().unwrap_or(0.0).clamp(0.0, 1.0);
    let prev_w = card
        .incubation_log
        .last()
        .map(|p| p.target_weight)
        .unwrap_or(0.0)
        .clamp(0.0, 1.0);
    let raw_ret = close / prev_close - 1.0;

    // 按真实 A 股/ETF 板块规则核验停牌与一字涨跌停不可调仓约束
    let sec_rule = crate::ashare_rules::classify_ashare_security(symbol_hint, name_hint);
    let limit_pct = crate::ashare_rules::resolve_effective_limit_pct(&sec_rule, profile);
    let cur_bar = &bars[idx];
    let is_suspended = cur_bar.suspended;
    let hit_limit_up = raw_ret >= limit_pct - 0.002;
    let hit_limit_down = raw_ret <= -(limit_pct - 0.002);
    let w = if is_suspended
        || (desired_w > prev_w + 1e-6 && hit_limit_up)
        || (desired_w < prev_w - 1e-6 && hit_limit_down)
    {
        prev_w
    } else {
        desired_w
    };

    // 按真实 MarketProfile 计提佣金（含最低 5 元按用户配置本金与策略配额折算）、过户费、场内 ETF 免印花税与双边滑点
    let delta_w = w - prev_w;
    let turnover_cost = if delta_w.abs() > 1e-6 {
        let base_cap = if account_capital_yuan.is_finite() && account_capital_yuan >= 10_000.0 {
            account_capital_yuan
        } else {
            1_000_000.0
        };
        let alloc_cap = (base_cap * (card.quota.max(10) as f64 / 100.0)).max(5_000.0);
        let trade_notional = delta_w.abs() * alloc_cap;
        let comm_rate = (profile.commission_bps / 10_000.0).max(0.0);
        let comm_yuan = (trade_notional * comm_rate).max(profile.min_commission_yuan.max(0.0));
        let transfer_yuan = trade_notional * (profile.transfer_fee_bps / 10_000.0).max(0.0);
        let stamp_yuan = if delta_w < 0.0 && !sec_rule.exempt_stamp_duty {
            trade_notional * (profile.sell_stamp_duty_bps / 10_000.0).max(0.0)
        } else {
            0.0
        };
        let slip_yuan = trade_notional * (profile.default_slippage_bps.clamp(0.0, 50.0) / 10_000.0);
        ((comm_yuan + transfer_yuan + stamp_yuan + slip_yuan) / alloc_cap).clamp(0.0, 0.05)
    } else {
        0.0
    };

    let strat_ret = w * raw_ret - turnover_cost;
    let next_nav =
        ((card.incubation_nav * (1.0 + strat_ret)).max(0.01) * 10000.0).round() / 10000.0;
    card.incubation_nav = next_nav;
    if next_nav > peak_nav {
        peak_nav = next_nav;
    }
    let dd = ((next_nav / peak_nav - 1.0) * 100.0 * 100.0).round() / 100.0;
    if dd < card.incubation_max_dd {
        card.incubation_max_dd = dd;
    }
    card.incubation_days = card.incubation_days.saturating_add(1);
    card.incubation_last_date = settle_ymd.clone();
    if !wall_bj_date.is_empty() {
        card.incubation_last_wall_date = wall_bj_date.to_owned();
    }
    card.incubation_log.push(IncubationPoint {
        date: settle_ymd,
        close,
        target_weight: (w * 100.0).round() / 100.0,
        daily_ret_pct: (strat_ret * 100.0 * 100.0).round() / 100.0,
        nav: next_nav,
        data_source: data_source.to_owned(),
        signal_engine: signal_engine.to_owned(),
        constituent_weights: std::collections::BTreeMap::new(),
    });
    if card.incubation_log.len() > 30 {
        let drain_n = card.incubation_log.len() - 30;
        card.incubation_log.drain(0..drain_n);
    }

    let all_30_official = is_official_incubation_source(data_source)
        && card.incubation_log.len() >= 30
        && card
            .incubation_log
            .iter()
            .rev()
            .take(30)
            .all(|pt| is_official_incubation_source(&pt.data_source));

    if card.incubation_days >= 30 && card.incubation_max_dd >= -12.0 && all_30_official {
        if card.tier == "SSS" {
            card.crown_verified = true;
            card.proven_30d = true;
        } else if card.tier == "SS" || card.tier == "S" {
            card.proven_30d = true;
        }
    }
    let newly_crowned = !was_crown && card.crown_verified;
    let newly_proven = !was_proven && card.proven_30d && !newly_crowned;
    let byod_suffix = if !is_official_incubation_source(data_source)
        || card
            .incubation_log
            .iter()
            .any(|pt| !is_official_incubation_source(&pt.data_source))
    {
        "（含本地 BYOD 自备行情记录，仅作本地净值跟踪，不计入官方 30 日实证与王冠加冕）"
    } else {
        ""
    };
    let msg = if newly_crowned {
        format!(
            "👑 恭喜！「{}」已完成 {} 个官方真实交易日盘后试炼且回撤守住红线，正式加冕王冠 SSS！",
            card.name, card.incubation_days
        )
    } else if newly_proven {
        format!(
            "🏅 恭喜！「{}」已完成 {} 个官方真实交易日盘后试炼且回撤守住红线，正式获得 30 日实证徽章！",
            card.name, card.incubation_days
        )
    } else {
        format!(
            "✓ 已完成 {} 盘后真实结算（累计 {}/30 交易日 · 孵化净值 {:.4}）{}",
            card.incubation_last_date, card.incubation_days, card.incubation_nav, byod_suffix
        )
    };
    (1, newly_crowned, msg)
}

/// 多标的组合 30 日真实盘后孵化推进引擎：
/// - 保持全部反作弊红线（ACTIVE、禁 synthetic_demo、单自然日最多 1 步、全成分股禁未来 K 线、单步推进）；
/// - 逐成分股按真实 A 股/ETF 板块规则检查 `suspended` 停牌、一字涨停（禁止加仓）与一字跌停（禁止减仓），
///   被冻结成分股严格锁为上日持仓权重且不透支未释放现金；
/// - 逐成分股按真实 `MarketProfile`（含用户配置本金折算最低 5 元佣金、过户费、场内 ETF 免印花税、双边滑点）核算净收益。
#[allow(clippy::too_many_arguments)]
pub(super) fn advance_portfolio_card_incubation_with_profile_at(
    card: &mut StrategyCard,
    aligned: &[(String, Vec<DailyBar>)],
    weights_seq: &[std::collections::BTreeMap<String, f64>],
    data_source: &str,
    signal_engine: &str,
    wall_bj_date: &str,
    max_closed_date: &str,
    profile: &MarketProfile,
    account_capital_yuan: f64,
) -> (u32, bool, String) {
    if card.status != "ACTIVE" {
        return (0, false, "仅运行中（ACTIVE）策略可累计盘后真实孵化".into());
    }
    if data_source == "synthetic_demo" {
        let err = "离线合成演示行情严禁推进 30 日实证孵化".to_owned();
        card.incubation_last_error = err.clone();
        return (0, false, err);
    }
    let common_len = aligned.first().map(|(_, b)| b.len()).unwrap_or(0);
    if aligned.is_empty() || common_len < 2 || aligned.iter().any(|(_, b)| b.len() != common_len) {
        return (
            0,
            false,
            "组合行情样本不足 2 个共同交易日，暂无法完成盘后结算".into(),
        );
    }
    if !wall_bj_date.is_empty() && card.incubation_last_wall_date == wall_bj_date {
        return (
            0,
            false,
            format!(
                "今日（{wall_bj_date}）已完成 1 次盘后孵化结算，单自然日最多推进 1 个真实收盘交易日"
            ),
        );
    }

    // 校验所有成分股 K 线均不含超前/未来日期，防止任意成分股污染基准时间轴
    if !max_closed_date.is_empty() {
        for (_, ubars) in aligned {
            for b in ubars {
                if let Some(ymd) = normalize_strict_bar_ymd(&b.date)
                    && ymd > max_closed_date
                {
                    let err = format!(
                        "检测到晚于当前已收盘基准日（{max_closed_date}）的超前/未来行情日期 {ymd}，已拦截孵化结算"
                    );
                    card.incubation_last_error = err.clone();
                    return (0, false, err);
                }
            }
        }
    }

    let base_bars = &aligned[0].1;
    let mut valid_closed_indices: Vec<(usize, String)> = Vec::new();
    for (i, b) in base_bars.iter().enumerate() {
        let Some(ymd) = normalize_strict_bar_ymd(&b.date) else {
            continue;
        };
        if i >= 1 {
            valid_closed_indices.push((i, ymd.to_owned()));
        }
    }

    let last_settled = card.incubation_last_date.clone();
    let next_target: Option<(usize, String)> = if last_settled.is_empty() {
        valid_closed_indices.last().cloned()
    } else {
        let last_ymd = normalize_strict_bar_ymd(&last_settled).unwrap_or(last_settled.as_str());
        valid_closed_indices
            .into_iter()
            .rfind(|(_, ymd)| ymd.as_str() > last_ymd)
    };

    let Some((idx, settle_ymd)) = next_target else {
        return (
            0,
            false,
            format!(
                "最近收盘日已是 {}，下一交易日收盘后可继续推进真实孵化",
                if last_settled.is_empty() {
                    base_bars.last().map(|b| b.date.as_str()).unwrap_or("今日")
                } else {
                    last_settled.as_str()
                }
            ),
        );
    };

    let any_valid_px = aligned
        .iter()
        .any(|(_, ubars)| ubars[idx - 1].close > 0.0 && ubars[idx].close > 0.0);
    if !any_valid_px {
        let err = "组合最新收盘行情价格异常（<= 0），已跳过本次结算".to_owned();
        card.incubation_last_error = err.clone();
        return (0, false, err);
    }

    card.incubation_last_error.clear();
    let mut peak_nav = card
        .incubation_log
        .iter()
        .map(|pt| pt.nav)
        .fold(1.0_f64, f64::max)
        .max(card.incubation_nav.max(1.0));
    let was_crown = card.crown_verified;
    let was_proven = card.proven_30d;

    let normalize_wmap = |raw: Option<&std::collections::BTreeMap<String, f64>>| {
        let mut out: std::collections::BTreeMap<String, f64> = std::collections::BTreeMap::new();
        let mut sum = 0.0_f64;
        if let Some(m) = raw {
            for (usym, _) in aligned {
                let v = m.get(usym).copied().unwrap_or(0.0);
                if v.is_finite() && v > 0.0 {
                    out.insert(usym.clone(), v);
                    sum += v;
                }
            }
        }
        if sum > 1.0 {
            for val in out.values_mut() {
                *val /= sum;
            }
        }
        out
    };

    // 昨日收盘目标权重决定今日调仓与涨跌（严格无未来函数）
    let desired_map = normalize_wmap(weights_seq.get(idx - 1));
    let prev_map: std::collections::BTreeMap<String, f64> =
        if let Some(last_pt) = card.incubation_log.last() {
            if !last_pt.constituent_weights.is_empty() {
                last_pt.constituent_weights.clone()
            } else if idx >= 2 {
                normalize_wmap(weights_seq.get(idx - 2))
            } else {
                std::collections::BTreeMap::new()
            }
        } else {
            std::collections::BTreeMap::new()
        };

    struct ConstituentExec {
        symbol: String,
        prev_w: f64,
        actual_w: f64,
        raw_ret: f64,
        frozen: bool,
        exempt_stamp_duty: bool,
    }

    let mut execs: Vec<ConstituentExec> = Vec::with_capacity(aligned.len());
    for (usym, ubars) in aligned {
        let prev_w = prev_map.get(usym).copied().unwrap_or(0.0).clamp(0.0, 1.0);
        let des_w = desired_map
            .get(usym)
            .copied()
            .unwrap_or(0.0)
            .clamp(0.0, 1.0);
        let prev_c = ubars[idx - 1].close;
        let cur_c = ubars[idx].close;
        let sec_rule = crate::ashare_rules::classify_ashare_security(usym, "");
        if prev_c <= 0.0 || cur_c <= 0.0 {
            execs.push(ConstituentExec {
                symbol: usym.clone(),
                prev_w,
                actual_w: prev_w,
                raw_ret: 0.0,
                frozen: true,
                exempt_stamp_duty: sec_rule.exempt_stamp_duty,
            });
            continue;
        }
        let limit_pct = crate::ashare_rules::resolve_effective_limit_pct(&sec_rule, profile);
        let is_suspended = ubars[idx].suspended;
        let raw_ret = if is_suspended {
            0.0
        } else {
            cur_c / prev_c - 1.0
        };
        let hit_limit_up = !is_suspended && raw_ret >= limit_pct - 0.002;
        let hit_limit_down = !is_suspended && raw_ret <= -(limit_pct - 0.002);
        let frozen = is_suspended
            || (des_w > prev_w + 1e-6 && hit_limit_up)
            || (des_w < prev_w - 1e-6 && hit_limit_down);
        let actual_w = if frozen { prev_w } else { des_w };
        execs.push(ConstituentExec {
            symbol: usym.clone(),
            prev_w,
            actual_w,
            raw_ret,
            frozen,
            exempt_stamp_duty: sec_rule.exempt_stamp_duty,
        });
    }

    // 若存在停牌或一字跌停卖不出的成分股导致总权重超 1.0，按剩余可用现金等比缩放可买成分股的加仓增量（严守现金守恒）
    let total_tentative: f64 = execs.iter().map(|e| e.actual_w).sum();
    if total_tentative > 1.0 + 1e-9 {
        let base_sum: f64 = execs
            .iter()
            .map(|e| {
                if e.frozen || e.actual_w <= e.prev_w {
                    e.actual_w
                } else {
                    e.prev_w
                }
            })
            .sum();
        let buy_delta_sum: f64 = execs
            .iter()
            .filter(|e| !e.frozen && e.actual_w > e.prev_w)
            .map(|e| e.actual_w - e.prev_w)
            .sum();
        let avail_room = (1.0 - base_sum).max(0.0);
        if buy_delta_sum > 1e-9 {
            let scale = (avail_room / buy_delta_sum).clamp(0.0, 1.0);
            for e in &mut execs {
                if !e.frozen && e.actual_w > e.prev_w {
                    e.actual_w = e.prev_w + (e.actual_w - e.prev_w) * scale;
                }
            }
        }
    }

    let base_cap = if account_capital_yuan.is_finite() && account_capital_yuan >= 10_000.0 {
        account_capital_yuan
    } else {
        1_000_000.0
    };
    let alloc_cap = (base_cap * (card.quota.max(10) as f64 / 100.0)).max(5_000.0);
    let comm_rate = (profile.commission_bps / 10_000.0).max(0.0);
    let transfer_rate = (profile.transfer_fee_bps / 10_000.0).max(0.0);
    let stamp_rate = (profile.sell_stamp_duty_bps / 10_000.0).max(0.0);
    let slip_rate = profile.default_slippage_bps.clamp(0.0, 50.0) / 10_000.0;

    let mut gross_port_ret = 0.0_f64;
    let mut total_turnover_cost = 0.0_f64;
    let mut total_actual_w = 0.0_f64;
    let mut exec_weights: std::collections::BTreeMap<String, f64> =
        std::collections::BTreeMap::new();

    for e in &execs {
        let delta_w = e.actual_w - e.prev_w;
        if delta_w.abs() > 1e-6 {
            let trade_notional = delta_w.abs() * alloc_cap;
            let comm_yuan = (trade_notional * comm_rate).max(profile.min_commission_yuan.max(0.0));
            let transfer_yuan = trade_notional * transfer_rate;
            let stamp_yuan = if delta_w < 0.0 && !e.exempt_stamp_duty {
                trade_notional * stamp_rate
            } else {
                0.0
            };
            let slip_yuan = trade_notional * slip_rate;
            total_turnover_cost += (comm_yuan + transfer_yuan + stamp_yuan + slip_yuan) / alloc_cap;
        }
        gross_port_ret += e.actual_w * e.raw_ret;
        total_actual_w += e.actual_w;
        if e.actual_w > 1e-6 {
            exec_weights.insert(e.symbol.clone(), (e.actual_w * 10000.0).round() / 10000.0);
        }
    }

    let strat_ret = gross_port_ret - total_turnover_cost.clamp(0.0, 0.10);
    let next_nav =
        ((card.incubation_nav * (1.0 + strat_ret)).max(0.01) * 10000.0).round() / 10000.0;
    card.incubation_nav = next_nav;
    if next_nav > peak_nav {
        peak_nav = next_nav;
    }
    let dd = ((next_nav / peak_nav - 1.0) * 100.0 * 100.0).round() / 100.0;
    if dd < card.incubation_max_dd {
        card.incubation_max_dd = dd;
    }
    card.incubation_days = card.incubation_days.saturating_add(1);
    card.incubation_last_date = settle_ymd.clone();
    if !wall_bj_date.is_empty() {
        card.incubation_last_wall_date = wall_bj_date.to_owned();
    }
    card.incubation_log.push(IncubationPoint {
        date: settle_ymd,
        close: (next_nav * 100.0 * 100.0).round() / 100.0,
        target_weight: (total_actual_w.clamp(0.0, 1.0) * 100.0).round() / 100.0,
        daily_ret_pct: (strat_ret * 100.0 * 100.0).round() / 100.0,
        nav: next_nav,
        data_source: data_source.to_owned(),
        signal_engine: signal_engine.to_owned(),
        constituent_weights: exec_weights,
    });
    if card.incubation_log.len() > 30 {
        let drain_n = card.incubation_log.len() - 30;
        card.incubation_log.drain(0..drain_n);
    }

    let all_30_official = is_official_incubation_source(data_source)
        && card.incubation_log.len() >= 30
        && card
            .incubation_log
            .iter()
            .rev()
            .take(30)
            .all(|pt| is_official_incubation_source(&pt.data_source));

    if card.incubation_days >= 30 && card.incubation_max_dd >= -12.0 && all_30_official {
        if card.tier == "SSS" {
            card.crown_verified = true;
            card.proven_30d = true;
        } else if card.tier == "SS" || card.tier == "S" {
            card.proven_30d = true;
        }
    }
    let newly_crowned = !was_crown && card.crown_verified;
    let newly_proven = !was_proven && card.proven_30d && !newly_crowned;
    let byod_suffix = if !is_official_incubation_source(data_source)
        || card
            .incubation_log
            .iter()
            .any(|pt| !is_official_incubation_source(&pt.data_source))
    {
        "（含本地 BYOD 自备行情记录，仅作本地净值跟踪，不计入官方 30 日实证与王冠加冕）"
    } else {
        ""
    };
    let msg = if newly_crowned {
        format!(
            "👑 恭喜！「{}」已完成 {} 个官方真实交易日盘后试炼且回撤守住红线，正式加冕王冠 SSS！",
            card.name, card.incubation_days
        )
    } else if newly_proven {
        format!(
            "🏅 恭喜！「{}」已完成 {} 个官方真实交易日盘后试炼且回撤守住红线，正式获得 30 日实证徽章！",
            card.name, card.incubation_days
        )
    } else {
        format!(
            "✓ 已完成 {} 组合盘后真实结算（累计 {}/30 交易日 · 孵化净值 {:.4}）{}",
            card.incubation_last_date, card.incubation_days, card.incubation_nav, byod_suffix
        )
    };
    (1, newly_crowned, msg)
}

/// 零替身真实盘后孵化结算：
/// 严禁回退 `synthetic_bars_for_symbol` 或 `generate_native_signals("dividend_defense", ...)`！
/// 缺少真实日线或沙箱异常/未来函数失败时，诚实写入 `card.incubation_last_error` 且 `advanced = 0`（绝不推进天数、绝不加冕）。
pub(super) async fn incubate_single_card_live(
    state: &AppState,
    card: &mut StrategyCard,
) -> (u32, bool, String, &'static str) {
    let sym = infer_symbol_from_card(card);
    let is_portfolio = card.code.contains("def generate_weights");

    if !is_portfolio && !card.code.contains("def generate_signals") {
        let err = "策略源码缺少标准入口函数（def generate_signals 或 def generate_weights），已拒绝推进 30 日实证孵化".to_owned();
        card.incubation_last_error = err.clone();
        return (0, false, err, "none");
    }

    let ast = if is_portfolio {
        studio_sandbox::inspect_portfolio_strategy(&card.code)
    } else {
        studio_sandbox::inspect_python_strategy(&card.code)
    };
    if !ast.passed {
        let err = format!("AST 静态安全门禁拦截：{}", ast.violations.join("；"));
        card.incubation_last_error = err.clone();
        return (0, false, err, "none");
    }

    let pit_modules = crate::ashare_rules::detect_strategy_pit_modules(&card.code);
    let has_market_auth = state.config.has_market_auth();
    let (profile, account_capital_yuan) = store_of(state)
        .run(|db| {
            let prof = active_profile(db)?;
            let constitution = load_constitution_in_db(db).unwrap_or_default();
            let cap =
                if constitution.capital_yuan.is_finite() && constitution.capital_yuan >= 10_000.0 {
                    constitution.capital_yuan
                } else {
                    get_kv(db, "shadow_initial_capital_yuan", json!(1_000_000.0))
                        .ok()
                        .and_then(|v| v.as_f64())
                        .filter(|v| v.is_finite() && *v >= 10_000.0)
                        .unwrap_or(1_000_000.0)
                };
            Ok((prof, cap))
        })
        .await
        .unwrap_or_else(|_| (default_market_profiles().remove(0), 1_000_000.0));

    if is_portfolio {
        let (_, mut universe_syms) = studio_export::resolve_strategy_bound_symbols(card);
        if universe_syms.is_empty() {
            universe_syms.push(sym.clone());
        }
        let mut raw_series = Vec::new();
        let mut eff_ds: &'static str = "sparkdata_authenticated";
        let mut any_byod = false;
        for usym in universe_syms.iter().take(8) {
            let (b_opt, ds) = fetch_symbol_daily_bars(state, usym, 180, 15).await;
            let Some(mut b) = b_opt.filter(|v| v.len() >= 15 && ds != "synthetic_demo") else {
                let err = format!(
                    "组合标的 {usym} 未获取到真实收盘历史行情（数据源：{ds}），严禁使用离线合成行情推进 30 日孵化"
                );
                card.incubation_last_error = err.clone();
                return (0, false, err, ds);
            };
            if !pit_modules.is_empty() && has_market_auth {
                let _ =
                    enrich_bars_with_live_pit_factors_checked(state, usym, &mut b, &pit_modules)
                        .await;
            }
            any_byod |= ds == "local_byod";
            eff_ds = ds;
            raw_series.push((usym.clone(), usym.clone(), b));
        }
        if any_byod {
            eff_ds = "local_byod";
        }
        let (_, _, aligned) = studio_backtest::align_universe_bars(raw_series);
        let common_len = aligned.first().map(|(_, b)| b.len()).unwrap_or(0);
        if common_len < 15 {
            let err = "组合标的共同真实交易日不足 15 根，暂无法执行盘后孵化结算".to_owned();
            card.incubation_last_error = err.clone();
            return (0, false, err, eff_ds);
        }
        let mut umap = serde_json::Map::new();
        for (usym, ubars) in &aligned {
            umap.insert(
                usym.clone(),
                serde_json::to_value(ubars).unwrap_or(json!([])),
            );
        }
        let ujson = Value::Object(umap);
        let params_json = studio_export::extract_strategy_params_json(&card.code, true);
        let py = studio_sandbox::execute_python_portfolio_weights(&card.code, &ujson, &params_json)
            .await;
        if let Some((_, msg)) = crate::ashare_rules::classify_sandbox_rejection(
            &ast,
            &py.signal_engine,
            py.lookahead_clean,
            &py.error,
        ) {
            card.incubation_last_error = msg.clone();
            return (0, false, msg, eff_ds);
        }
        let Some(weights_seq) = py.weights else {
            let err = "隔离 Python 沙箱未返回有效组合权重序列，已中止本次孵化推进".to_owned();
            card.incubation_last_error = err.clone();
            return (0, false, err, eff_ds);
        };
        let (wall_bj, max_closed) = beijing_incubation_clock();
        let (adv, crowned, msg) = advance_portfolio_card_incubation_with_profile_at(
            card,
            &aligned,
            &weights_seq,
            eff_ds,
            &py.signal_engine,
            &wall_bj,
            &max_closed,
            &profile,
            account_capital_yuan,
        );
        return (adv, crowned, msg, eff_ds);
    }

    let (bars_opt, data_source) = fetch_symbol_daily_bars(state, &sym, 180, 15).await;
    let Some(mut bars) = bars_opt.filter(|b| b.len() >= 15 && data_source != "synthetic_demo")
    else {
        let err = format!(
            "未获取到 {sym} 真实收盘历史行情（数据源：{data_source}），严禁使用离线合成行情推进 30 日实证孵化"
        );
        card.incubation_last_error = err.clone();
        return (0, false, err, data_source);
    };
    if !pit_modules.is_empty() && has_market_auth {
        let _ =
            enrich_bars_with_live_pit_factors_checked(state, &sym, &mut bars, &pit_modules).await;
    }

    let bars_json = serde_json::to_value(&bars).unwrap_or(Value::Array(vec![]));
    let params_json = studio_export::extract_strategy_params_json(&card.code, false);
    let py = studio_sandbox::execute_python_signals(&card.code, &bars_json, &params_json).await;
    if let Some((_, msg)) = crate::ashare_rules::classify_sandbox_rejection(
        &ast,
        &py.signal_engine,
        py.lookahead_clean,
        &py.error,
    ) {
        card.incubation_last_error = msg.clone();
        return (0, false, msg, data_source);
    }
    let Some(signals) = py.signals else {
        let err = "隔离 Python 沙箱未返回有效信号序列，已中止本次孵化推进".to_owned();
        card.incubation_last_error = err.clone();
        return (0, false, err, data_source);
    };

    let (wall_bj, max_closed) = beijing_incubation_clock();
    let (adv, crowned, msg) = advance_card_incubation_with_profile_and_capital_at(
        card,
        &bars,
        &signals,
        data_source,
        &py.signal_engine,
        &wall_bj,
        &max_closed,
        &profile,
        &sym,
        "",
        account_capital_yuan,
    );
    (adv, crowned, msg, data_source)
}

pub(super) async fn post_incubate_strategy(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    let id_q = id.clone();
    let mut card = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let raw: Option<String> = db
                .query_row(
                    "SELECT body_json FROM strategy_cards WHERE id=?1",
                    params![id_q],
                    |r| r.get(0),
                )
                .optional()
                .map_err(|_| failure())?;
            let raw = raw.ok_or_else(|| AppError::bad("not_found", "策略卡片不存在"))?;
            serde_json::from_str::<StrategyCard>(&raw).map_err(|_| failure())
        })
        .await?;

    if card.status != "ACTIVE" {
        return Err(AppError::bad(
            "strategy_not_active",
            "请先启动该策略进入影子盘运行态，再执行盘后真实孵化结算",
        ));
    }

    let (advanced_days, newly_crowned, message, data_source) =
        incubate_single_card_live(&state, &mut card).await;
    let saved = card.clone();
    let cards = store_of(&state)
        .run(move |db| {
            let body = serde_json::to_string(&saved).map_err(|_| failure())?;
            db.execute(
                "UPDATE strategy_cards SET body_json=?2 WHERE id=?1",
                params![saved.id, body],
            )
            .map_err(|_| failure())?;
            load_json_rows::<StrategyCard>(
                db,
                "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
            )
        })
        .await?;

    Ok(Json(json!({
        "id": card.id,
        "advanced_days": advanced_days,
        "newly_crowned": newly_crowned,
        "incubation_days": card.incubation_days,
        "incubation_nav": card.incubation_nav,
        "incubation_max_dd": card.incubation_max_dd,
        "incubation_last_date": card.incubation_last_date,
        "incubation_last_error": card.incubation_last_error,
        "crown_verified": card.crown_verified,
        "proven_30d": card.proven_30d,
        "data_source": data_source,
        "message": message,
        "strategies": cards
    })))
}

pub(super) async fn post_incubate_all(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    let mut all_cards = store_of(&state)
        .run(|db| {
            ensure_seeded(db)?;
            load_json_rows::<StrategyCard>(
                db,
                "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
            )
        })
        .await?;

    let mut settled_cards = 0usize;
    let mut total_days_advanced = 0u32;
    let mut newly_crowned_names: Vec<String> = Vec::new();
    let mut skipped_errors: Vec<String> = Vec::new();
    let mut updated_rows: Vec<(String, String)> = Vec::new();

    for card in &mut all_cards {
        if card.status != "ACTIVE" {
            continue;
        }
        settled_cards += 1;
        let prev_err = card.incubation_last_error.clone();
        let (adv, crowned, _, _) = incubate_single_card_live(&state, card).await;
        total_days_advanced += adv;
        if crowned {
            newly_crowned_names.push(card.name.clone());
        }
        if !card.incubation_last_error.is_empty() {
            skipped_errors.push(format!("{}：{}", card.name, card.incubation_last_error));
        }
        if adv > 0 || card.incubation_last_error != prev_err {
            let raw = serde_json::to_string(card).map_err(|_| failure())?;
            updated_rows.push((card.id.clone(), raw));
        }
    }

    let cards = store_of(&state)
        .run(move |db| {
            for (cid, body) in updated_rows {
                db.execute(
                    "UPDATE strategy_cards SET body_json=?2 WHERE id=?1",
                    params![cid, body],
                )
                .map_err(|_| failure())?;
            }
            load_json_rows::<StrategyCard>(
                db,
                "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
            )
        })
        .await?;

    let message = if !newly_crowned_names.is_empty() {
        format!(
            "👑 盘后结算完成！{} 正式加冕王冠 SSS！",
            newly_crowned_names.join("、")
        )
    } else if total_days_advanced > 0 {
        format!(
            "✓ 已完成 {settled_cards} 套运行中策略盘后结算，共推进 {total_days_advanced} 个真实交易日"
        )
    } else if settled_cards == 0 {
        "当前暂无运行中（ACTIVE）策略，请先启动至少 1 张策略卡开启盘后孵化".into()
    } else if !skipped_errors.is_empty() {
        format!(
            "盘后孵化未推进（{}）",
            skipped_errors.first().cloned().unwrap_or_default()
        )
    } else {
        format!(
            "已核对全部 {settled_cards} 套运行中策略：均已同步至最新收盘交易日，下一交易日收盘后可继续推进"
        )
    };

    Ok(Json(json!({
        "settled_cards": settled_cards,
        "total_days_advanced": total_days_advanced,
        "newly_crowned": newly_crowned_names,
        "errors": skipped_errors,
        "message": message,
        "strategies": cards
    })))
}

/// 由本机 15:15 调度器调用的幂等盘后结算引擎（严禁同日重复结算，可选经本机 L1 Webhook 发送纯统计摘要）。
/// 进程级串行互斥保护的盘后自动结算与模拟盘调仓闭环：
/// 1. 推进全部 ACTIVE 策略 30 日孵化并同步联动执行模拟盘真信号调仓；
/// 2. 15:15–15:45 窗口遇收盘日线延迟未到时暂不锁日，留给下轮自动重试；
/// 3. Webhook 推送脱敏调仓参考清单（最多前 10 条 + 其余汇总，全量经合规清洗，绝不含实盘自动下单指令）。
pub(crate) async fn run_auto_post_close_settlement_with_trigger(
    state: &AppState,
    bj_date: &str,
    force: bool,
    trigger: &str,
) -> Result<Value, AppError> {
    if !force && state.is_api_frozen() {
        return Ok(json!({ "skipped": true, "reason": "api_frozen" }));
    }
    let _exec_guard = shadow_execution_lock().lock().await;

    let bj_date_owned = bj_date.to_owned();
    let (enabled, last_settled_date, mut all_cards) = store_of(state)
        .run(move |db| {
            ensure_seeded(db)?;
            let enabled = get_kv(db, "auto_scheduler_enabled", json!(true))?
                .as_bool()
                .unwrap_or(true);
            let last_date = get_kv(db, "auto_close_settled_date", json!(""))?
                .as_str()
                .unwrap_or("")
                .to_owned();
            let cards = load_json_rows::<StrategyCard>(
                db,
                "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
            )?;
            Ok((enabled, last_date, cards))
        })
        .await?;

    if !force && !enabled {
        return Ok(json!({ "skipped": true, "reason": "scheduler_disabled" }));
    }
    if !force && last_settled_date.as_str() >= bj_date_owned.as_str() {
        return Ok(json!({
            "skipped": true,
            "reason": "already_settled_today",
            "date": bj_date_owned
        }));
    }

    let mut settled_cards = 0usize;
    let mut total_days_advanced = 0u32;
    let mut any_reached_target_date = false;
    let mut newly_crowned_names: Vec<String> = Vec::new();
    let mut updated_rows: Vec<(String, String)> = Vec::new();

    for card in &mut all_cards {
        if card.status != "ACTIVE" {
            continue;
        }
        settled_cards += 1;
        let prev_err = card.incubation_last_error.clone();
        let (adv, crowned, _, _) = incubate_single_card_live(state, card).await;
        total_days_advanced += adv;
        if card.incubation_last_date.as_str() >= bj_date_owned.as_str() {
            any_reached_target_date = true;
        }
        if crowned {
            newly_crowned_names.push(card.name.clone());
        }
        if adv > 0 || card.incubation_last_error != prev_err {
            let raw = serde_json::to_string(card).map_err(|_| failure())?;
            updated_rows.push((card.id.clone(), raw));
        }
    }

    // 15:15–15:45 实时盘后窗口若行情尚未出当日收盘 Bar（无活跃策略抵达 bj_date），暂不锁死当日幂等日期，允许下分钟重试
    let defer_lock_for_data_delay = !force
        && trigger == "auto_post_close"
        && settled_cards > 0
        && !any_reached_target_date
        && !crate::studio_scheduler::past_post_close_retry_cutoff(Utc::now(), &bj_date_owned);

    if defer_lock_for_data_delay {
        let rows_save = updated_rows;
        let _ = store_of(state)
            .run(move |db| {
                for (cid, body) in rows_save {
                    db.execute(
                        "UPDATE strategy_cards SET body_json=?2 WHERE id=?1",
                        params![cid, body],
                    )
                    .map_err(|_| failure())?;
                }
                Ok(())
            })
            .await;
        return Ok(json!({
            "skipped": true,
            "deferred": true,
            "reason": "awaiting_post_close_bars",
            "date": bj_date_owned,
            "settled_cards": settled_cards,
        }));
    }

    // 先落盘策略孵化状态，再在同一进程串行互斥锁下联动执行本地模拟盘真信号调仓
    let rows_save = updated_rows;
    store_of(state)
        .run(move |db| {
            for (cid, body) in rows_save {
                db.execute(
                    "UPDATE strategy_cards SET body_json=?2 WHERE id=?1",
                    params![cid, body],
                )
                .map_err(|_| failure())?;
            }
            Ok(())
        })
        .await?;

    let rebalance_res = if settled_cards > 0 {
        execute_shadow_rebalance_locked(state, trigger, true)
            .await
            .ok()
    } else {
        None
    };
    let rebalance_orders: Vec<ShadowOrder> = rebalance_res
        .as_ref()
        .and_then(|v| serde_json::from_value(v["executed_orders"].clone()).ok())
        .unwrap_or_default();
    let rebalance_count = rebalance_orders.len();

    let trigger_label = if trigger == "catchup" {
        "开机错峰补算"
    } else {
        "15:15 自动盘后结算"
    };
    let message = if !newly_crowned_names.is_empty() {
        format!(
            "{}完成（{}）：{} 正式加冕王冠 SSS；模拟盘联动完成 {} 笔调仓",
            trigger_label,
            bj_date_owned,
            newly_crowned_names.join("、"),
            rebalance_count
        )
    } else if total_days_advanced > 0 || rebalance_count > 0 {
        format!(
            "{}完成（{}）：已检查 {} 套运行中策略，推进 {} 个真实交易日，模拟盘联动完成 {} 笔参考调仓",
            trigger_label, bj_date_owned, settled_cards, total_days_advanced, rebalance_count
        )
    } else {
        format!(
            "{}巡检完成（{}）：{} 套运行中策略已同步至最新收盘日，当前维持现有模拟持仓",
            trigger_label, bj_date_owned, settled_cards
        )
    };

    // 若用户已在本机配置 Webhook，且存在运行中策略，推送脱敏调仓参考清单（最多前 10 条 + 其余汇总，全量过中性研究合规清洗）
    let mut webhook_sent = false;
    if settled_cards > 0 && state.webhook.is_rule_delivery_ready().await {
        let mut detail_lines: Vec<String> = Vec::new();
        if rebalance_orders.is_empty() {
            detail_lines
                .push("• 本地模拟盘参考调仓：今日信号未触发整手换手，维持现有模拟持仓。".into());
        } else {
            detail_lines.push(format!(
                "• 本地模拟盘参考调仓明细（共 {} 笔，仅展示前 {} 条）：",
                rebalance_orders.len(),
                rebalance_orders.len().min(10)
            ));
            for ord in rebalance_orders.iter().take(10) {
                let side_zh = if ord.side.eq_ignore_ascii_case("SELL") {
                    "卖出"
                } else {
                    "买入"
                };
                detail_lines.push(format!(
                    "  - {} {}({}) {} 股 · 参考价 ¥{:.2}",
                    side_zh, ord.name, ord.symbol, ord.shares, ord.price
                ));
            }
            if rebalance_orders.len() > 10 {
                detail_lines.push(format!(
                    "  - …其余 {} 笔调仓明细请在本地「账本复盘」查看",
                    rebalance_orders.len() - 10
                ));
            }
        }
        let raw_body = format!(
            "{}\n{}\n说明：以上为 SparkData Studio 本机模拟盘研究记录，未连接券商实盘通道，请核对行情后自行决策，不构成投资建议。",
            message,
            detail_lines.join("\n")
        );
        let safe_body = studio_llm::sanitize_neutral_research_text(&raw_body);
        webhook_sent = state
            .webhook
            .send_event(
                "15:15 盘后模拟调仓研究参考",
                &safe_body,
                "studio_post_close",
            )
            .await
            .is_ok();
    }

    let ts = now_iso();
    let status_val = json!({
        "last_run_at": ts,
        "last_message": message,
        "last_advanced_days": total_days_advanced,
        "settled_cards": settled_cards,
        "rebalance_executed_count": rebalance_count,
        "trigger": trigger,
        "webhook_sent": webhook_sent,
    });
    let date_save = bj_date_owned.clone();
    let status_save = status_val.clone();
    store_of(state)
        .run(move |db| {
            set_kv(db, "auto_close_settled_date", &json!(date_save))?;
            set_kv(db, "auto_scheduler_status", &status_save)?;
            Ok(())
        })
        .await?;

    Ok(json!({
        "skipped": false,
        "date": bj_date_owned,
        "trigger": trigger,
        "settled_cards": settled_cards,
        "total_days_advanced": total_days_advanced,
        "rebalance_executed_count": rebalance_count,
        "newly_crowned": newly_crowned_names,
        "webhook_sent": webhook_sent,
        "message": status_val["last_message"]
    }))
}

#[derive(Deserialize)]
pub(super) struct ToggleSchedulerReq {
    enabled: bool,
}

pub(super) async fn post_toggle_scheduler(
    State(state): State<AppState>,
    Json(req): Json<ToggleSchedulerReq>,
) -> Result<Json<Value>, AppError> {
    let enabled = req.enabled;
    let snap = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            set_kv(db, "auto_scheduler_enabled", &json!(enabled))?;
            load_auto_scheduler_snapshot(db)
        })
        .await?;
    Ok(Json(json!({ "auto_scheduler": snap })))
}

/// 纯函数：构造零凭据、零路径脱敏的 `.sdcard.json` 导出包 + SHA-256 校验和。
pub(super) fn build_sanitized_sdcard_envelope(card: &StrategyCard) -> (Value, usize) {
    let (clean_name, h1) = sparkdata_harness::sanitize_public_export_text(&card.name);
    let (clean_dna, h2) = sparkdata_harness::sanitize_public_export_text(&card.prompt_dna);
    let (clean_code, h3) = sparkdata_harness::sanitize_public_export_text(&card.code);
    let (clean_scope, h4) = sparkdata_harness::sanitize_public_export_text(&card.market_scope);
    let clean_models = normalize_models_for_export(&card.models);
    let required_modules = extract_required_modules_from_deps(&card.data_deps);
    let deps_label = format_module_deps_label(&required_modules);

    let card_obj = json!({
        "name": studio_llm::sanitize_neutral_research_text(&clean_name),
        "tier": card.tier,
        "crown_verified": card.crown_verified,
        "proven_30d": card.proven_30d,
        "origin_tag": card.origin_tag,
        "gates_label": card.gates_label,
        "prompt_dna": studio_llm::sanitize_neutral_research_text(&clean_dna),
        "models": clean_models,
        "market_scope": studio_llm::sanitize_neutral_research_text(&clean_scope),
        "required_modules": required_modules,
        "data_deps_label": deps_label,
        "code": clean_code,
        "custom_gates": card.custom_gates,
        "annual_returns": card.annual_returns,
        "spark_points": card.spark_points,
        "verified_metrics": {
            "cagr_pct": card.cagr,
            "oos_sharpe": card.oos_sharpe,
            "max_dd_pct": card.max_dd,
            "corr": card.corr,
            "params": card.params,
            "incubation_days": card.incubation_days,
            "incubation_nav": card.incubation_nav
        }
    });
    let canonical = serde_json::to_string(&card_obj).unwrap_or_default();
    let checksum = crate::data_store::hash(canonical.as_bytes());
    let envelope = json!({
        "schema_version": "sparkdata.strategy_card.v1",
        "exported_at": now_iso(),
        "card": card_obj,
        "checksum_sha256": checksum,
        "privacy_audit": {
            "zero_credentials": true,
            "zero_local_paths": true,
            "redacted_items": h1 + h2 + h3 + h4
        },
        "disclaimer": "说明：本策略卡仅作个人量化研究与技术演示，不含任何账户凭据或实盘指令，不构成投资建议。"
    });
    (envelope, h1 + h2 + h3 + h4)
}

pub(super) async fn get_export_strategy_card(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    let card = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let raw: Option<String> = db
                .query_row(
                    "SELECT body_json FROM strategy_cards WHERE id=?1",
                    params![id],
                    |r| r.get(0),
                )
                .optional()
                .map_err(|_| failure())?;
            let raw = raw.ok_or_else(|| AppError::bad("not_found", "策略卡片不存在"))?;
            serde_json::from_str::<StrategyCard>(&raw).map_err(|_| failure())
        })
        .await?;

    let (envelope, _) = build_sanitized_sdcard_envelope(&card);
    Ok(Json(envelope))
}

#[derive(Deserialize)]
pub(super) struct ImportCardReq {
    payload: Value,
}

/// 安全导入 `.sdcard.json`（硬限大小 + 强制重跑 AST 白名单安审 + 归零运行态/王冠 + 核对缺失 SparkData 原料卡）。
pub(super) async fn post_import_strategy_card(
    State(state): State<AppState>,
    Json(req): Json<ImportCardReq>,
) -> Result<Json<Value>, AppError> {
    let serialized = serde_json::to_string(&req.payload).unwrap_or_default();
    if serialized.len() > 128 * 1024 {
        return Err(AppError::bad(
            "sdcard_too_large",
            "导入文件超过 128KB 安全上限，已拦截",
        ));
    }
    let schema = req.payload["schema_version"].as_str().unwrap_or("");
    if schema != "sparkdata.strategy_card.v1" {
        return Err(AppError::bad(
            "invalid_schema",
            "仅支持 sparkdata.strategy_card.v1 格式的 .sdcard.json 策略卡",
        ));
    }
    let card_v = &req.payload["card"];
    if !card_v.is_object() {
        return Err(AppError::bad("invalid_card", "策略卡 JSON 缺少 card 对象"));
    }
    let raw_code = card_v["code"].as_str().unwrap_or("").trim();
    if raw_code.is_empty() || raw_code.len() > 16 * 1024 || raw_code.lines().count() > 250 {
        return Err(AppError::bad(
            "invalid_code_size",
            "策略源码为空或超过安全上限（<=16KB / 250行），已拦截",
        ));
    }
    // 强制重跑 AST 安全沙箱审查，严防恶意代码注入
    let audit = studio_sandbox::inspect_python_strategy(raw_code);
    if !audit.passed {
        return Err(AppError::bad(
            "import_ast_rejected",
            &format!(
                "安全沙箱拦截：导入策略含高危语法或未授权操作（{}）",
                audit.violations.join("；")
            ),
        ));
    }
    let (clean_code, _) = sparkdata_harness::sanitize_public_export_text(raw_code);
    let raw_name = card_v["name"].as_str().unwrap_or("社区导入策略").trim();
    let (clean_name, _) = sparkdata_harness::sanitize_public_export_text(raw_name);
    let safe_name: String = studio_llm::sanitize_neutral_research_text(&clean_name)
        .chars()
        .take(36)
        .collect();
    let safe_name = if safe_name.is_empty() {
        "社区导入策略".into()
    } else {
        safe_name
    };
    let (clean_dna, _) = sparkdata_harness::sanitize_public_export_text(
        card_v["prompt_dna"].as_str().unwrap_or("社区分享基因"),
    );
    let safe_models =
        normalize_models_for_export(card_v["models"].as_str().unwrap_or("社区共创策略卡"));

    let mut req_mods: Vec<String> = card_v["required_modules"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|v| v.as_str().map(str::to_owned))
        .filter(|c| OFFICIAL_MODULE_CODES.contains(&c.as_str()))
        .collect();
    if !req_mods.iter().any(|c| c == "basic") {
        req_mods.insert(0, "basic".into());
    }
    let deps_label = format_module_deps_label(&req_mods);

    // 诚实定级铁律：任何外部 .sdcard 导入卡未经本机实测过闸前一律暂定 B 级（原坯），严禁直接虚戴高阶标与上升金线
    let orig_ref_tier = card_v["tier"].as_str().unwrap_or("待实测");
    let tier = "B".to_owned();
    let id = format!("imp_{}", &Uuid::new_v4().simple().to_string()[..6]);
    let new_card = StrategyCard {
        id: id.clone(),
        tier,
        name: safe_name,
        // AUD-02 / AUD-03：社区导入卡强制 READY、配额 0%、孵化归零、王冠归零（必须本机复验）
        status: "READY".into(),
        gates_label: format!("待本机实测定级（原标注 {orig_ref_tier} · AST 已过 · 暂列 B 原坯）"),
        prompt_dna: studio_llm::sanitize_neutral_research_text(&clean_dna)
            .chars()
            .take(80)
            .collect(),
        models: safe_models,
        data_deps: deps_label,
        market_scope: "中国市场 · 导入自 .sdcard".into(),
        cagr: 0.0,
        oos_sharpe: 0.0,
        max_dd: 0.0,
        corr: 0.0,
        quota: 0,
        params: studio_sandbox::count_strategy_params(&clean_code) as i64,
        code: clean_code,
        custom_gates: default_custom_gates(),
        annual_returns: Vec::new(),
        spark_points: vec![1.0, 1.0],
        created_at: now_date(),
        incubation_days: 0,
        incubation_nav: 1.0,
        incubation_max_dd: 0.0,
        incubation_last_date: String::new(),
        incubation_last_wall_date: String::new(),
        incubation_log: vec![],
        crown_verified: false,
        proven_30d: false,
        origin_tag: "📥 导入自 .sdcard".into(),
        community_source_id: String::new(),
        is_builtin_example: false,
        evidence_level: "UNVERIFIED_IMPORT".into(),
        bar_count: 0,
        date_range: String::new(),
        server_trial_count: 0,
        holdout_days: 0,
        incubation_last_error: String::new(),
        target_symbol: String::new(),
        universe_symbols: Vec::new(),
    };

    let market_cfg = state.config.has_market_auth();
    let req_mods_for_db = req_mods.clone();
    let (cards, missing_modules) = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let unlocked = load_unlocked_hub_modules(db, market_cfg)?;
            let missing: Vec<Value> = req_mods_for_db
                .iter()
                .filter(|c| {
                    if c.as_str() == "basic" {
                        false
                    } else if !market_cfg {
                        true
                    } else {
                        unlocked
                            .as_ref()
                            .is_some_and(|list| !list.iter().any(|u| u == *c))
                    }
                })
                .map(|c| json!({ "code": c, "name": official_module_name(c) }))
                .collect();
            let body = serde_json::to_string(&new_card).map_err(|_| failure())?;
            db.execute(
                "INSERT INTO strategy_cards(id,body_json,created_at) VALUES(?1,?2,?3)",
                params![new_card.id, body, new_card.created_at],
            )
            .map_err(|_| failure())?;
            let all = load_json_rows::<StrategyCard>(
                db,
                "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
            )?;
            Ok((all, missing))
        })
        .await?;

    Ok(Json(json!({
        "id": id,
        "ast_passed": true,
        "required_modules": req_mods,
        "missing_modules": missing_modules,
        "strategies": cards
    })))
}

#[derive(Deserialize)]
pub(super) struct FuseStrategiesReq {
    parent_a_id: String,
    parent_b_id: String,
    #[serde(default = "default_half")]
    weight_a: f64,
    #[serde(default)]
    name: String,
    #[serde(default = "default_fuse_mode")]
    mode: String, // "deterministic" | "ai"
    #[serde(default = "default_fuse_sym")]
    symbol: String,
    #[serde(default)]
    commit: bool,
    #[serde(default)]
    code_override: String,
}
pub(super) fn default_half() -> f64 {
    0.5
}
pub(super) fn default_fuse_mode() -> String {
    "deterministic".into()
}
pub(super) fn default_fuse_sym() -> String {
    crate::ashare_rules::DEFAULT_PUBLIC_PREVIEW_SYMBOL.into()
}

/// 双卡基因融合实验室（实算双卡相关性 + 合并数据原料配方 + 确定性/真LLM 源码融合 + 隔离 Python 沙箱实测 + 可选铸卡入库）。
pub(super) async fn post_fuse_strategies(
    State(state): State<AppState>,
    Json(req): Json<FuseStrategiesReq>,
) -> Result<Json<Value>, AppError> {
    if req.parent_a_id.trim() == req.parent_b_id.trim() {
        return Err(AppError::bad(
            "same_parent",
            "请选择两张不同的非归档策略卡进行融合",
        ));
    }
    let pa_id = req.parent_a_id.trim().to_owned();
    let pb_id = req.parent_b_id.trim().to_owned();
    let sym = if req.symbol.trim().is_empty() {
        crate::ashare_rules::DEFAULT_PUBLIC_PREVIEW_SYMBOL.to_owned()
    } else {
        normalize_symbol(&req.symbol)
    };
    let weight_a = req.weight_a.clamp(0.20, 0.80);

    let (
        parent_a,
        parent_b,
        profile,
        constitution,
        sym_name,
        providers,
        role_routes,
        library_curves,
    ) = store_of(&state)
        .run({
            let sym_q = sym.clone();
            move |db| {
                ensure_seeded(db)?;
                let cards: Vec<StrategyCard> = load_json_rows(
                    db,
                    "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
                )?;
                let a = cards
                    .iter()
                    .find(|c| c.id == pa_id)
                    .cloned()
                    .ok_or_else(|| AppError::bad("parent_a_missing", "父卡 A 不存在"))?;
                let b = cards
                    .iter()
                    .find(|c| c.id == pb_id)
                    .cloned()
                    .ok_or_else(|| AppError::bad("parent_b_missing", "父卡 B 不存在"))?;
                if a.status == "ARCHIVED" || b.status == "ARCHIVED" {
                    return Err(AppError::bad("archived_parent", "已归档策略卡不可参与融合"));
                }
                let prof = active_profile(db)?;
                let constitution = load_constitution_in_db(db)?;
                let pool = load_symbol_pool(db)?;
                let sym_name = pool
                    .iter()
                    .find(|p| p.symbol == sym_q)
                    .map(|p| p.name.clone())
                    .or_else(|| {
                        BUILTIN_CN_SYMBOLS
                            .iter()
                            .find(|(s, _, _, _)| *s == sym_q)
                            .map(|(_, n, _, _)| (*n).to_owned())
                    })
                    .unwrap_or_else(|| sym_q.clone());
                let prs: Vec<LlmProvider> = load_json_rows(
                    db,
                    "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
                )?;
                let routes = get_kv(db, "role_routes", json!({"writer": ""}))?;
                let curves: Vec<Vec<f64>> = cards
                    .into_iter()
                    .filter(|c| c.status == "ACTIVE" && c.spark_points.len() >= 4)
                    .map(|c| c.spark_points)
                    .collect();
                Ok((a, b, prof, constitution, sym_name, prs, routes, curves))
            }
        })
        .await?;

    let pair_corr =
        studio_backtest::curve_pearson_correlation(&parent_a.spark_points, &parent_b.spark_points);
    let mut merged_mods = extract_required_modules_from_deps(&parent_a.data_deps);
    for m in extract_required_modules_from_deps(&parent_b.data_deps) {
        if !merged_mods.iter().any(|x| x == &m) {
            merged_mods.push(m);
        }
    }
    let merged_deps = format_module_deps_label(&merged_mods);

    let mut fusion_mode_used = "deterministic".to_owned();
    let mut fusion_note = format!(
        "按 {:.0}% / {:.0}% 权重确定性融合两张父卡信号，并叠加滚动高点回撤止损护栏。",
        weight_a * 100.0,
        (1.0 - weight_a) * 100.0
    );
    let fused_code = if !req.code_override.trim().is_empty() {
        req.code_override.trim().to_owned()
    } else if req.mode == "ai" {
        let configured_writer = role_routes["writer"].as_str().unwrap_or("").trim();
        let writer_hint = if configured_writer.is_empty() {
            studio_llm::ANY_READY_PROVIDER_SENTINEL
        } else {
            configured_writer
        };
        if let Some(writer) = studio_llm::resolve_provider(&state.config, &providers, writer_hint) {
            let sys_raw = "你是 SparkData Studio 策略基因融合工程师。将两份 Python 策略逻辑融合为更精炼的无未来函数单文件策略（仅用 math/statistics，禁止 os/sys/requests/eval）。\
请保持简短思考并直接输出严格 JSON：{\"note\":\"1句融合说明\",\"code\":\"完整可运行 def generate_signals(bars, params): 源码（40行以内）\"}";
            let usr_raw = format!(
                "父卡A（权重{:.0}%，年化{:.1}%，回撤{:.1}%）：\n{}\n\n父卡B（权重{:.0}%，年化{:.1}%，回撤{:.1}%）：\n{}\n合并数据原料：{merged_deps}",
                weight_a * 100.0,
                parent_a.cagr,
                parent_a.max_dd,
                parent_a.code,
                (1.0 - weight_a) * 100.0,
                parent_b.cagr,
                parent_b.max_dd,
                parent_b.code
            );
            let (sys, usr) =
                inject_constitution_into_llm_prompts(sys_raw, &usr_raw, &constitution, &profile);
            match studio_llm::complete_json(&state.config.model_client, &writer, &sys, &usr, 1400)
                .await
            {
                Ok(v) => {
                    let cand = v["code"].as_str().unwrap_or("").trim().to_owned();
                    if studio_sandbox::inspect_python_strategy(&cand).passed
                        && cand.contains("def generate_signals")
                    {
                        fusion_mode_used = format!("live_llm ({})", writer.display_name);
                        fusion_note = studio_llm::sanitize_neutral_research_text(
                            v["note"].as_str().unwrap_or("AI 已完成低相关双卡基因杂交"),
                        );
                        cand
                    } else {
                        fusion_note
                            .push_str("（AI 杂交稿未过 AST 预检，已自动回退确定性安全融合）");
                        studio_backtest::build_fused_strategy_code(
                            &parent_a.code,
                            &parent_b.code,
                            weight_a,
                            0.08,
                        )
                    }
                }
                Err(_) => {
                    fusion_note.push_str("（当前模型暂不可用，已自动采用确定性安全融合）");
                    studio_backtest::build_fused_strategy_code(
                        &parent_a.code,
                        &parent_b.code,
                        weight_a,
                        0.08,
                    )
                }
            }
        } else {
            fusion_note.push_str("（未配置远程模型 Key，已采用 0 费用确定性安全融合）");
            studio_backtest::build_fused_strategy_code(
                &parent_a.code,
                &parent_b.code,
                weight_a,
                0.08,
            )
        }
    } else {
        studio_backtest::build_fused_strategy_code(&parent_a.code, &parent_b.code, weight_a, 0.08)
    };

    let gates = default_custom_gates();
    let (bars_opt, data_source) = fetch_symbol_daily_bars(&state, &sym, 360, 60).await;
    let bar_ban_reason = bars_opt.as_ref().and_then(|bars| {
        crate::ashare_rules::check_constitution_bar_filters_with_source(
            &sym,
            &sym_name,
            bars,
            data_source,
            true,
            &constitution,
        )
    });
    let outcome = evaluate_strategy_in_sandbox(
        &state,
        &sym,
        "dividend_defense",
        &fused_code,
        20,
        0.08,
        5.0,
        bars_opt,
        data_source,
        &profile,
        &gates,
        &library_curves,
    )
    .await;

    let ban_reason =
        crate::ashare_rules::check_constitution_entry_ban(&sym, &sym_name, &constitution)
            .or(bar_ban_reason);
    let sandbox_rejection = crate::ashare_rules::classify_sandbox_rejection(
        &outcome.ast_audit,
        &outcome.signal_engine,
        outcome.lookahead_clean,
        &outcome.sandbox_error,
    );
    let can_commit =
        sandbox_rejection.is_none() && outcome.tier_report.can_mint && ban_reason.is_none();
    let passed_cnt = outcome.gate_results.iter().filter(|g| g.passed).count();
    let total_cnt = outcome.gate_results.len();

    let fused_name = if req.name.trim().is_empty() {
        let a_short: String = parent_a.name.chars().take(6).collect();
        let b_short: String = parent_b.name.chars().take(6).collect();
        format!("基因融合 · {a_short}×{b_short}")
    } else {
        req.name.trim().chars().take(36).collect()
    };

    let mut committed_id: Option<String> = None;
    let mut updated_strategies: Option<Vec<StrategyCard>> = None;

    if req.commit {
        if !can_commit {
            let reason = if let Some((_, msg)) = sandbox_rejection {
                msg
            } else if let Some(bmsg) = ban_reason {
                bmsg
            } else if !outcome.tier_report.can_mint {
                outcome.tier_report.cap_reason.clone()
            } else {
                "未通过安全沙箱或证据定级校验".into()
            };
            return Err(AppError::bad(
                "fusion_sandbox_rejected",
                &format!("融合策略禁止入库（{reason}）"),
            ));
        }
        let cid = format!("fuse_{}", &Uuid::new_v4().simple().to_string()[..6]);
        let spark: Vec<f64> = outcome
            .curve
            .iter()
            .step_by((outcome.curve.len() / 12).max(1))
            .map(|pt| pt.strategy_nav)
            .collect();
        let date_range = match (outcome.curve.first(), outcome.curve.last()) {
            (Some(f), Some(l)) => format!("{} ~ {}", f.date, l.date),
            _ => String::new(),
        };
        let origin = format!("🧬 融合自 {} × {}", parent_a.name, parent_b.name);
        let new_card = StrategyCard {
            id: cid.clone(),
            tier: outcome.suggested_tier.clone(),
            name: fused_name.clone(),
            status: "READY".into(),
            gates_label: format!("{passed_cnt}/{total_cnt} 融合实测"),
            prompt_dna: format!(
                "Fusion {} × {}",
                parent_a.prompt_dna.trim_start_matches("Fusion ").trim(),
                parent_b.prompt_dna.trim_start_matches("Fusion ").trim()
            )
            .chars()
            .take(72)
            .collect(),
            models: if fusion_mode_used == "deterministic" {
                "确定性基因融合引擎".into()
            } else {
                fusion_mode_used.clone()
            },
            data_deps: merged_deps.clone(),
            market_scope: format!("中国市场 · {sym} 双卡融合"),
            cagr: outcome.cagr_pct,
            oos_sharpe: outcome.oos_sharpe,
            max_dd: outcome.max_drawdown_pct,
            corr: outcome.corr_estimate,
            quota: 0,
            params: outcome.param_count as i64,
            code: fused_code.clone(),
            custom_gates: gates,
            annual_returns: outcome.annual_returns.clone(),
            spark_points: if spark.len() >= 4 {
                spark
            } else {
                vec![1.0, 1.04, 1.08, 1.12]
            },
            created_at: now_date(),
            incubation_days: 0,
            incubation_nav: 1.0,
            incubation_max_dd: 0.0,
            incubation_last_date: String::new(),
            incubation_last_wall_date: String::new(),
            incubation_log: vec![],
            crown_verified: false,
            proven_30d: false,
            origin_tag: origin,
            community_source_id: String::new(),
            is_builtin_example: false,
            evidence_level: outcome.tier_report.evidence_level.clone(),
            bar_count: outcome.bar_count,
            date_range,
            server_trial_count: outcome.tier_report.server_trial_count,
            holdout_days: outcome.tier_report.holdout_days,
            incubation_last_error: String::new(),
            target_symbol: sym.clone(),
            universe_symbols: Vec::new(),
        };
        let cards = store_of(&state)
            .run(move |db| {
                let body = serde_json::to_string(&new_card).map_err(|_| failure())?;
                db.execute(
                    "INSERT INTO strategy_cards(id,body_json,created_at) VALUES(?1,?2,?3)",
                    params![new_card.id, body, new_card.created_at],
                )
                .map_err(|_| failure())?;
                load_json_rows::<StrategyCard>(
                    db,
                    "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
                )
            })
            .await?;
        committed_id = Some(cid);
        updated_strategies = Some(cards);
    }

    let tier_report = outcome.tier_report.clone();
    Ok(Json(json!({
        "parent_a": {
            "id": parent_a.id,
            "name": parent_a.name,
            "tier": parent_a.tier,
            "cagr": parent_a.cagr,
            "oos_sharpe": parent_a.oos_sharpe,
            "max_dd": parent_a.max_dd,
        },
        "parent_b": {
            "id": parent_b.id,
            "name": parent_b.name,
            "tier": parent_b.tier,
            "cagr": parent_b.cagr,
            "oos_sharpe": parent_b.oos_sharpe,
            "max_dd": parent_b.max_dd,
        },
        "pair_correlation": pair_corr,
        "merged_modules": merged_mods,
        "merged_data_deps": merged_deps,
        "fusion_mode_used": fusion_mode_used,
        "fusion_note": fusion_note,
        "fused_name": fused_name,
        "fused_code": fused_code,
        "can_commit": can_commit,
        "suggested_tier": if can_commit { outcome.suggested_tier.clone() } else { "REJECTED".into() },
        "tier_report": tier_report,
        "outcome": outcome,
        "committed_id": committed_id,
        "strategies": updated_strategies
    })))
}

/// 合并内置 10 张精选与已缓存的开源远程卡，并实时计算每张卡的「是否已入私藏库」与「缺失 SparkData 原料卡」。
pub(super) fn build_community_snapshot(
    db: &mut Connection,
    market_cfg: bool,
) -> Result<Value, AppError> {
    let unlocked = load_unlocked_hub_modules(db, market_cfg)?;
    let my_cards: Vec<StrategyCard> = load_json_rows(
        db,
        "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
    )?;
    let cached_remote = get_kv(db, "community_remote_cards", json!(null))?;
    let mut all_specs = studio_community::builtin_community_cards();
    let mut source = "builtin_curated";
    let mut synced_at = String::new();
    if let Some(arr) = cached_remote["items"].as_array() {
        let mut added = 0usize;
        for raw in arr {
            if let Some(spec) = studio_community::sanitize_community_card(raw)
                && !all_specs
                    .iter()
                    .any(|x| x.community_id == spec.community_id)
            {
                all_specs.push(spec);
                added += 1;
            }
        }
        if added > 0 || cached_remote["synced"].as_bool() == Some(true) {
            source = "github_synced";
            synced_at = cached_remote["synced_at"].as_str().unwrap_or("").to_owned();
        }
    }

    let mut imported_count = 0usize;
    let items: Vec<Value> = all_specs
        .into_iter()
        .map(|spec| {
            let matched = my_cards.iter().find(|c| {
                c.status != "ARCHIVED"
                    && (c.community_source_id == spec.community_id || c.name == spec.name)
            });
            let already_imported = matched.is_some();
            if already_imported {
                imported_count += 1;
            }
            let imported_card_id = matched.map(|c| c.id.clone()).unwrap_or_default();
            let req_names: Vec<&'static str> = spec
                .required_modules
                .iter()
                .map(|c| official_module_name(c))
                .collect();
            let missing_mods: Vec<Value> = spec
                .required_modules
                .iter()
                .filter(|c| {
                    if c.as_str() == "basic" {
                        false
                    } else if !market_cfg {
                        true
                    } else {
                        unlocked.as_ref().is_some_and(|set| !set.contains(c))
                    }
                })
                .map(|c| json!({ "code": c, "name": official_module_name(c) }))
                .collect();
            let free_ready = spec.required_modules.iter().all(|c| c == "basic");
            json!({
                "community_id": spec.community_id,
                "name": spec.name,
                "category": spec.category,
                "author": spec.author,
                "license": spec.license,
                "reference_tier": spec.reference_tier,
                "summary": spec.summary,
                "prompt_dna": spec.prompt_dna,
                "required_modules": spec.required_modules,
                "required_module_names": req_names,
                "missing_modules": missing_mods,
                "all_modules_ready": missing_mods.is_empty(),
                "free_ready": free_ready,
                "spark_points": spec.spark_points,
                "code": spec.code,
                "already_imported": already_imported,
                "imported_card_id": imported_card_id,
            })
        })
        .collect();

    Ok(json!({
        "source": source,
        "repo_url": studio_community::COMMUNITY_REPO_URL,
        "synced_at": synced_at,
        "total": items.len(),
        "imported_count": imported_count,
        "items": items,
    }))
}

pub(super) async fn get_community_cards(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    let market_cfg = state.config.has_market_auth();
    let snap = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            build_community_snapshot(db, market_cfg)
        })
        .await?;
    Ok(Json(snap))
}

pub(super) async fn post_import_community_card(
    State(state): State<AppState>,
    Path(community_id): Path<String>,
) -> Result<Json<Value>, AppError> {
    let cid_target = community_id.trim().to_owned();
    let market_cfg = state.config.has_market_auth();
    let res = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let snap = build_community_snapshot(db, market_cfg)?;
            let found = snap["items"]
                .as_array()
                .and_then(|arr| {
                    arr.iter()
                        .find(|it| it["community_id"].as_str() == Some(&cid_target))
                })
                .cloned()
                .ok_or_else(|| {
                    AppError::bad("community_card_not_found", "未找到对应的社区开源卡牌")
                })?;

            // 若私藏库中已存在同一社区卡，直接幂等返回既有卡 ID，避免重复堆积
            if found["already_imported"].as_bool() == Some(true)
                && let Some(existing_id) = found["imported_card_id"].as_str()
                && !existing_id.is_empty()
            {
                let cards: Vec<StrategyCard> = load_json_rows(
                    db,
                    "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
                )?;
                return Ok(json!({
                    "id": existing_id,
                    "already_existed": true,
                    "missing_modules": found["missing_modules"],
                    "strategies": cards,
                    "community": snap,
                }));
            }

            let raw_code = found["code"].as_str().unwrap_or("");
            let audit = studio_sandbox::inspect_python_strategy(raw_code);
            if !audit.passed {
                return Err(AppError::bad(
                    "community_ast_rejected",
                    &format!(
                        "本机 AST 安全沙箱拦截该社区脚本：{}",
                        audit.violations.join("；")
                    ),
                ));
            }
            let (clean_code, _) = sparkdata_harness::sanitize_public_export_text(raw_code);
            let req_mods: Vec<String> = found["required_modules"]
                .as_array()
                .into_iter()
                .flatten()
                .filter_map(|v| v.as_str().map(str::to_owned))
                .collect();
            let deps_label = format_module_deps_label(&req_mods);
            let author = found["author"].as_str().unwrap_or("@开源社区");
            let ref_tier = found["reference_tier"].as_str().unwrap_or("参考");
            let new_id = format!("comm_{}", &Uuid::new_v4().simple().to_string()[..6]);
            let new_card = StrategyCard {
                id: new_id.clone(),
                // 诚实定级铁律：社区克隆卡未经本机回测过闸前统一暂定 B 级（原坯）、平直线，杜绝未验真先戴高阶标
                tier: "B".into(),
                name: found["name"].as_str().unwrap_or("社区开源策略").to_owned(),
                // 强制安全初始态：待启动、配额 0%、孵化归零、王冠归零
                status: "READY".into(),
                gates_label: format!(
                    "待本机实测定级（社区参考 {ref_tier} · AST 已过 · 暂列 B 原坯）"
                ),
                prompt_dna: found["prompt_dna"]
                    .as_str()
                    .unwrap_or("开源社区策略配方")
                    .to_owned(),
                models: format!(
                    "社区开源配方 · {}",
                    found["license"].as_str().unwrap_or("Apache-2.0")
                ),
                data_deps: deps_label,
                market_scope: format!(
                    "中国市场 · {} 社区开源",
                    found["category"].as_str().unwrap_or("量化研究")
                ),
                cagr: 0.0,
                oos_sharpe: 0.0,
                max_dd: 0.0,
                corr: 0.0,
                quota: 0,
                params: studio_sandbox::count_strategy_params(&clean_code) as i64,
                code: clean_code,
                custom_gates: default_custom_gates(),
                annual_returns: Vec::new(),
                spark_points: vec![1.0, 1.0],
                created_at: now_date(),
                incubation_days: 0,
                incubation_nav: 1.0,
                incubation_max_dd: 0.0,
                incubation_last_date: String::new(),
                incubation_last_wall_date: String::new(),
                incubation_log: vec![],
                crown_verified: false,
                proven_30d: false,
                origin_tag: format!("🌐 社区卡牌库 · {author}"),
                community_source_id: cid_target,
                is_builtin_example: false,
                evidence_level: "UNVERIFIED_IMPORT".into(),
                bar_count: 0,
                date_range: String::new(),
                server_trial_count: 0,
                holdout_days: 0,
                incubation_last_error: String::new(),
                target_symbol: String::new(),
                universe_symbols: Vec::new(),
            };
            let body = serde_json::to_string(&new_card).map_err(|_| failure())?;
            db.execute(
                "INSERT INTO strategy_cards(id,body_json,created_at) VALUES(?1,?2,?3)",
                params![new_card.id, body, new_card.created_at],
            )
            .map_err(|_| failure())?;

            let cards: Vec<StrategyCard> = load_json_rows(
                db,
                "SELECT body_json FROM strategy_cards ORDER BY created_at DESC, id ASC",
            )?;
            let updated_comm = build_community_snapshot(db, market_cfg)?;
            Ok(json!({
                "id": new_id,
                "already_existed": false,
                "missing_modules": found["missing_modules"],
                "strategies": cards,
                "community": updated_comm,
            }))
        })
        .await?;
    Ok(Json(res))
}

pub(super) async fn post_sync_community_cards(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    let market_cfg = state.config.has_market_auth();
    match studio_community::fetch_remote_community_index(&state.config.model_client).await {
        Ok(remote_items) => {
            let count = remote_items.len();
            let payload = json!({
                "synced": true,
                "synced_at": now_iso(),
                "items": remote_items,
            });
            let snap = store_of(&state)
                .run(move |db| {
                    ensure_seeded(db)?;
                    set_kv(db, "community_remote_cards", &payload)?;
                    build_community_snapshot(db, market_cfg)
                })
                .await?;
            Ok(Json(json!({
                "synced_remote": true,
                "message": format!("✓ 已从官方开源索引同步 {count} 张社区配方卡（全部通过本机 AST 安审）"),
                "community": snap,
            })))
        }
        Err(_) => {
            let snap = store_of(&state)
                .run(move |db| {
                    ensure_seeded(db)?;
                    build_community_snapshot(db, market_cfg)
                })
                .await?;
            Ok(Json(json!({
                "synced_remote": false,
                "message": "当前处于离线模式或远程开源索引尚未发布，已为您展示内置 10 张官方精选开源卡",
                "community": snap,
            })))
        }
    }
}
