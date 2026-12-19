use super::*;

/// 内置中国 A 股与主流场内 ETF 高频检索索引（支持 6 位代码、中文简称、拼音首字母毫秒级检索，免 Key 可用）。
pub(super) const BUILTIN_CN_SYMBOLS: &[(&str, &str, &str, &str)] = &[
    // 宽基 / 策略 / 行业 / 商品 / 债券 ETF
    ("XSHG:510300", "沪深300ETF", "ETF主仓", "hs300etf"),
    ("XSHG:510500", "中证500ETF", "ETF主仓", "zz500etf"),
    ("XSHG:512100", "中证1000ETF", "ETF主仓", "zz1000etf"),
    ("XSHG:510050", "上证50ETF", "ETF主仓", "sz50etf"),
    ("XSHG:588000", "科创50ETF", "ETF主仓", "kc50etf"),
    ("XSHE:159915", "创业板ETF", "ETF主仓", "cybetf"),
    ("XSHG:510880", "红利ETF", "红利防守", "hletf"),
    ("XSHG:512890", "红利低波ETF", "红利防守", "hldbetf"),
    ("XSHG:518880", "黄金ETF", "避险港", "hjetf"),
    ("XSHE:159934", "黄金ETF易方达", "避险港", "hjetfyfd"),
    ("XSHG:511010", "国债ETF", "避险港", "gzetf"),
    ("XSHG:511260", "十年国债ETF", "避险港", "sngzetf"),
    ("XSHG:511990", "华宝添益ETF", "避险港", "hbtyetf"),
    ("XSHG:512880", "证券ETF", "行业ETF", "zqetf"),
    ("XSHG:512800", "银行ETF", "行业ETF", "yhetf"),
    ("XSHG:512480", "半导体ETF", "行业ETF", "bdtetf"),
    ("XSHG:515030", "新能源车ETF", "行业ETF", "xnycetf"),
    ("XSHG:512010", "医药ETF", "行业ETF", "yyetf"),
    ("XSHG:512690", "酒ETF", "行业ETF", "jetf"),
    ("XSHG:512660", "军工ETF", "行业ETF", "jgetf"),
    ("XSHG:515790", "光伏ETF", "行业ETF", "gfetf"),
    ("XSHG:512400", "有色金属ETF", "行业ETF", "ysjsetf"),
    ("XSHG:515220", "煤炭ETF", "行业ETF", "mtetf"),
    ("XSHG:516160", "新能源ETF", "行业ETF", "xnyetf"),
    ("XSHE:159928", "消费ETF", "行业ETF", "xfetf"),
    ("XSHE:159995", "芯片ETF", "行业ETF", "xpetf"),
    ("XSHE:159819", "人工智能ETF", "行业ETF", "rgznetf"),
    ("XSHE:159869", "游戏ETF", "行业ETF", "yxetf"),
    ("XSHE:159949", "创业板50ETF", "ETF主仓", "cyb50etf"),
    ("XSHG:512760", "芯片ETF国泰", "行业ETF", "xpetfgt"),
    ("XSHG:560050", "A500ETF", "ETF主仓", "a500etf"),
    ("XSHE:159338", "中证A500ETF", "ETF主仓", "zza500etf"),
    // A 股核心蓝筹 / 消费 / 金融 / 科技 / 能源 / 电力 / 医药
    ("XSHG:600519", "贵州茅台", "核心个股", "gzmt"),
    ("XSHE:300750", "宁德时代", "核心个股", "ndsd"),
    ("XSHE:002594", "比亚迪", "核心个股", "byd"),
    ("XSHG:600900", "长江电力", "红利个股", "cjdl"),
    ("XSHG:600036", "招商银行", "金融蓝筹", "zsyh"),
    ("XSHG:601318", "中国平安", "金融蓝筹", "zgpa"),
    ("XSHG:601398", "工商银行", "红利个股", "gsyh"),
    ("XSHG:601288", "农业银行", "红利个股", "nyyh"),
    ("XSHG:601939", "建设银行", "红利个股", "jsyh"),
    ("XSHG:601988", "中国银行", "红利个股", "zgyh"),
    ("XSHG:600030", "中信证券", "金融蓝筹", "zxzq"),
    ("XSHE:300059", "东方财富", "金融科技", "dfcf"),
    ("XSHE:000858", "五粮液", "消费蓝筹", "wly"),
    ("XSHG:600809", "山西汾酒", "消费蓝筹", "sxfj"),
    ("XSHE:000568", "泸州老窖", "消费蓝筹", "lzlj"),
    ("XSHG:600887", "伊利股份", "消费蓝筹", "ylgf"),
    ("XSHG:603288", "海天味业", "消费蓝筹", "htwy"),
    ("XSHE:000333", "美的集团", "消费制造", "mdjt"),
    ("XSHE:000651", "格力电器", "消费制造", "gldq"),
    ("XSHG:600690", "海尔智家", "消费制造", "hezj"),
    ("XSHG:601899", "紫金矿业", "资源龙头", "zjky"),
    ("XSHG:601088", "中国神华", "红利个股", "zgsh"),
    ("XSHG:600938", "中国海油", "红利个股", "zghy"),
    ("XSHG:601857", "中国石油", "红利个股", "zgsy"),
    ("XSHG:600028", "中国石化", "红利个股", "zgsh2"),
    ("XSHG:600941", "中国移动", "红利个股", "zgyd"),
    ("XSHG:601728", "中国电信", "红利个股", "zgdx"),
    ("XSHG:600050", "中国联通", "通信蓝筹", "zglt"),
    ("XSHG:688981", "中芯国际", "科技成长", "zxgj"),
    ("XSHG:688256", "寒武纪", "科技成长", "hwj"),
    ("XSHG:688041", "海光信息", "科技成长", "hgxx"),
    ("XSHG:601138", "工业富联", "科技成长", "gyfl"),
    ("XSHE:300308", "中际旭创", "科技成长", "zjxc"),
    ("XSHE:300502", "新易盛", "科技成长", "xys"),
    ("XSHE:002475", "立讯精密", "科技成长", "lxjm"),
    ("XSHE:002415", "海康威视", "科技蓝筹", "hkws"),
    ("XSHE:002230", "科大讯飞", "科技成长", "kdxf"),
    ("XSHE:002371", "北方华创", "科技成长", "bfhc"),
    ("XSHG:688012", "中微公司", "科技成长", "zwgs"),
    ("XSHG:603501", "韦尔股份", "科技成长", "wegf"),
    ("XSHE:300274", "阳光电源", "新能源", "ygdy"),
    ("XSHG:601012", "隆基绿能", "新能源", "ljln"),
    ("XSHG:600276", "恒瑞医药", "医药蓝筹", "hryy"),
    ("XSHE:300760", "迈瑞医疗", "医药蓝筹", "mryl"),
    ("XSHG:603259", "药明康德", "医药成长", "ymkd"),
    ("XSHG:600309", "万华化学", "化工龙头", "whhx"),
    ("XSHG:600031", "三一重工", "高端制造", "syzg"),
    ("XSHG:601668", "中国建筑", "基建蓝筹", "zgjz"),
    ("XSHG:601919", "中远海控", "航运红利", "zyhk"),
    ("XSHG:600019", "宝钢股份", "周期红利", "bggf"),
    ("XSHE:000001", "平安银行", "金融蓝筹", "payh"),
    ("XSHE:000002", "万科A", "地产蓝筹", "wka"),
    ("XSHE:002714", "牧原股份", "农业龙头", "mygf"),
    ("XSHG:600104", "上汽集团", "汽车制造", "sqjt"),
    ("XSHG:601633", "长城汽车", "汽车制造", "ccqc"),
    ("XSHG:601127", "赛力斯", "汽车成长", "sls"),
    ("XSHG:600406", "国电南瑞", "电力设备", "gdnr"),
    ("XSHG:600089", "特变电工", "电力设备", "tbdg"),
];

#[derive(Deserialize)]
pub(super) struct SymbolSearchQuery {
    #[serde(default)]
    q: String,
}

pub(super) fn search_builtin_symbols(query: &str, existing_pool: &[SymbolPoolItem]) -> Vec<Value> {
    let q_trim = query.trim();
    let q_low = q_trim.to_ascii_lowercase();
    let mut seen = std::collections::BTreeSet::new();
    let mut results: Vec<(i32, Value)> = Vec::new();
    let in_watchlist = |sym: &str| existing_pool.iter().any(|p| p.symbol == sym);
    let in_pool = |sym: &str| existing_pool.iter().any(|p| p.symbol == sym && p.in_pool);

    for &(sym, name, cat, py) in BUILTIN_CN_SYMBOLS {
        let code = sym.split(':').next_back().unwrap_or(sym);
        let score = if q_trim.is_empty() {
            10
        } else if code == q_trim || sym.eq_ignore_ascii_case(q_trim) || name == q_trim {
            100
        } else if code.starts_with(q_trim) || name.starts_with(q_trim) || py.starts_with(&q_low) {
            80
        } else if code.contains(q_trim)
            || name.contains(q_trim)
            || py.contains(&q_low)
            || cat.contains(q_trim)
        {
            60
        } else {
            0
        };
        if score > 0 && seen.insert(sym.to_owned()) {
            results.push((
                score,
                json!({
                    "symbol": sym,
                    "code": code,
                    "name": name,
                    "category": cat,
                    "in_watchlist": in_watchlist(sym),
                    "in_pool": in_pool(sym),
                    "source": "builtin_directory",
                }),
            ));
        }
    }
    results.sort_by_key(|b| std::cmp::Reverse(b.0));
    results.into_iter().take(12).map(|(_, v)| v).collect()
}

/// 交易标的池放大镜搜索接口：支持按 6 位代码、中文简称或拼音首字母秒搜，已配置 Key 时自动联查 SparkData 全市场上市公司。
pub(super) async fn search_symbol_pool(
    State(state): State<AppState>,
    Query(query): Query<SymbolSearchQuery>,
) -> Result<Json<Value>, AppError> {
    let q = query.q.trim().to_owned();
    let existing_pool = store_of(&state)
        .run(|db| {
            ensure_seeded(db)?;
            load_symbol_pool(db)
        })
        .await?;

    let mut items = search_builtin_symbols(&q, &existing_pool);
    let mut seen: std::collections::BTreeSet<String> = items
        .iter()
        .filter_map(|v| v["symbol"].as_str().map(str::to_owned))
        .collect();

    // 若已配置 SparkData API Key 且输入了查询词，实时联查 CompanyBasicInfo 覆盖全市场 5000+ 只 A 股
    if !q.is_empty() && q.chars().count() <= 30 && state.config.has_market_auth() {
        let body = crate::sparkdata_v1_wire::equity_operation_body(
            std::slice::from_ref(&q),
            &[("pageNo", json!(1)), ("pageSize", json!(8))],
        );
        if let Ok(resp) = crate::data_gateway::request(
            &state.config,
            "/v1/data/operations/CompanyBasicInfo",
            &[],
            Some(body),
        )
        .await
        {
            for r in extract_operation_rows(&resp).into_iter().take(8) {
                let raw_code = r["stockcode"]
                    .as_str()
                    .or_else(|| r["stockCode"].as_str())
                    .or_else(|| r["code"].as_str())
                    .unwrap_or("");
                let digits = raw_code.split('.').next().unwrap_or("").trim();
                if digits.len() != 6 || !digits.bytes().all(|b| b.is_ascii_digit()) {
                    continue;
                }
                let sym = normalize_symbol(digits);
                if !analytics::valid_symbol(&sym) || !seen.insert(sym.clone()) {
                    continue;
                }
                let name = r["stockname"]
                    .as_str()
                    .or_else(|| r["stockName"].as_str())
                    .or_else(|| r["secuAbbr"].as_str())
                    .or_else(|| r["name"].as_str())
                    .unwrap_or(digits)
                    .trim();
                let cat = if digits.starts_with('5') || digits.starts_with("15") {
                    "ETF主仓"
                } else {
                    "A股个股"
                };
                let in_watchlist = existing_pool.iter().any(|p| p.symbol == sym);
                let in_pool = existing_pool.iter().any(|p| p.symbol == sym && p.in_pool);
                items.insert(
                    0,
                    json!({
                        "symbol": sym,
                        "code": digits,
                        "name": name,
                        "category": cat,
                        "in_watchlist": in_watchlist,
                        "in_pool": in_pool,
                        "source": "sparkdata_live",
                    }),
                );
            }
        }
    }

    // 若用户输入了合法 6 位数字代码但不在预设目录且未命中联查，提供标准化直录候选避免卡死
    let norm = normalize_symbol(&q);
    if !q.is_empty() && analytics::valid_symbol(&norm) && !seen.contains(&norm) {
        let code = norm.split(':').next_back().unwrap_or(&norm);
        let is_etf = code.starts_with('5') || code.starts_with("15");
        let in_watchlist = existing_pool.iter().any(|p| p.symbol == norm);
        let in_pool = existing_pool.iter().any(|p| p.symbol == norm && p.in_pool);
        items.push(json!({
            "symbol": norm,
            "code": code,
            "name": if is_etf { format!("场内ETF {code}") } else { format!("A股 {code}") },
            "category": if is_etf { "ETF主仓" } else { "自选个股" },
            "in_watchlist": in_watchlist,
            "in_pool": in_pool,
            "source": "direct_code",
        }));
    }

    items.truncate(12);
    Ok(Json(json!({
        "query": q,
        "items": items,
    })))
}

#[derive(Deserialize)]
pub(super) struct AddSymbolReq {
    symbol: String,
    name: String,
    #[serde(default = "default_cat")]
    category: String,
    #[serde(default = "default_src")]
    source: String,
    #[serde(default = "default_in_pool_true")]
    in_pool: bool,
}
pub(super) fn default_in_pool_true() -> bool {
    true
}
pub(super) fn default_cat() -> String {
    "自选标的".into()
}
pub(super) fn default_src() -> String {
    "manual".into()
}

pub(super) async fn add_symbol_pool(
    State(state): State<AppState>,
    Json(req): Json<AddSymbolReq>,
) -> Result<Json<Value>, AppError> {
    let sym = normalize_symbol(&req.symbol);
    if !analytics::valid_symbol(&sym) {
        return Err(AppError::bad(
            "invalid_symbol",
            "请输入有效的 6 位 A 股/ETF 代码或 XSHG:600519 格式",
        ));
    }
    let name = req.name.trim().to_owned();
    if name.is_empty() || name.chars().count() > 32 {
        return Err(AppError::bad("invalid_name", "标的名称需为 1 至 32 个字符"));
    }
    let cat = if req.category.trim().is_empty() {
        "自选标的".into()
    } else {
        req.category.trim().to_owned()
    };
    let src = if req.source == "research" {
        "research".to_owned()
    } else {
        "manual".to_owned()
    };
    let in_pool_int = i32::from(req.in_pool);
    let items = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            db.execute(
                "INSERT INTO symbol_pool(symbol,name,category,source,price,chg,is_neg,added_at,in_pool)
                 VALUES(?1,?2,?3,?4,'—','0.00%',0,?5,?6)
                 ON CONFLICT(symbol) DO UPDATE SET name=excluded.name, category=excluded.category, source=excluded.source, in_pool=excluded.in_pool",
                params![sym, name, cat, src, now_date(), in_pool_int],
            )
            .map_err(|_| failure())?;
            load_symbol_pool(db)
        })
        .await?;
    Ok(Json(json!({ "items": items })))
}

pub(super) async fn delete_symbol_pool(
    State(state): State<AppState>,
    Path(symbol): Path<String>,
) -> Result<Json<Value>, AppError> {
    let sym = normalize_symbol(&symbol);
    let items = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            db.execute("DELETE FROM symbol_pool WHERE symbol=?1", params![sym])
                .map_err(|_| failure())?;
            load_symbol_pool(db)
        })
        .await?;
    Ok(Json(json!({ "items": items })))
}

#[derive(Deserialize)]
pub(super) struct ToggleHubModuleReq {
    code: String,
    enabled: bool,
}

/// 底部 SparkData 全维能力矩阵专属控制接口：仅允许启停已授权/免费模块，严禁无 Key 伪造点亮付费模块。
pub(super) async fn toggle_data_hub_module(
    State(state): State<AppState>,
    Json(req): Json<ToggleHubModuleReq>,
) -> Result<Json<Value>, AppError> {
    let code = req.code.trim().to_owned();
    if !OFFICIAL_MODULE_CODES.contains(&code.as_str()) {
        return Err(AppError::bad(
            "invalid_module",
            "未知的 SparkData 数据模块编码",
        ));
    }
    let market_cfg = state.config.has_market_auth();
    let market_base = state.config.market_base.clone();
    let enable = req.enabled;
    let payload = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let unlocked_list = load_unlocked_hub_modules(db, market_cfg)?;
            let unlocked = (!market_cfg && code == "basic")
                || (market_cfg
                    && unlocked_list
                        .as_ref()
                        .map(|list| list.iter().any(|u| u == &code))
                        .unwrap_or(code == "basic"));
            if enable && !unlocked {
                let plans_url =
                    crate::market_auth::build_plans_url_for_module(&market_base, Some(&code));
                let prompt = if market_cfg {
                    crate::market_auth::build_upgrade_prompt(
                        "module_not_subscribed",
                        &market_base,
                        Some(&code),
                        None,
                        None,
                    )
                } else {
                    let mod_name = crate::catalog_sync::module_name_zh(&code).unwrap_or(&code);
                    let mut p = crate::market_auth::build_upgrade_prompt(
                        "not_in_free_pool",
                        &market_base,
                        Some(&code),
                        None,
                        Some(&format!(
                            "当前为免登公开预览模式；请先用 SparkData 账号一键登录以同步已购权益，或前往官网订阅「{mod_name}」模块。"
                        )),
                    );
                    p["missing_module"] = json!(code);
                    p["missing_module_name"] = json!(mod_name);
                    p["upgrade_url"] = json!(plans_url);
                    p
                };
                return Err(AppError::bad(
                    "module_requires_key",
                    if market_cfg {
                        "当前 SparkData 账号尚未开通该数据模块权限，请前往官网订阅后回来继续"
                    } else {
                        "当前为免登预览模式，请先用 SparkData 账号一键登录或配置 API Key"
                    },
                )
                .with_upgrade_prompt(prompt));
            }
            let mut list = load_enabled_hub_modules(db, market_cfg)?;
            let mut user_disabled = load_user_disabled_hub_modules(db)?;
            if enable {
                if !list.iter().any(|c| c == &code) {
                    list.push(code.clone());
                }
                user_disabled.retain(|c| c != &code);
            } else {
                list.retain(|c| c != &code);
                if !user_disabled.iter().any(|c| c == &code) {
                    user_disabled.push(code.clone());
                }
            }
            // 按现网 8 模块标准顺序整齐排列
            list.sort_by_key(|c| {
                OFFICIAL_MODULE_CODES
                    .iter()
                    .position(|x| x == &c.as_str())
                    .unwrap_or(99)
            });
            set_kv(db, "enabled_hub_modules", &json!(list))?;
            set_kv(db, "user_disabled_hub_modules", &json!(user_disabled))?;
            build_data_hub_payload(db, market_cfg)
        })
        .await?;
    Ok(Json(payload))
}

pub(super) fn classify_http_fault(status_code: u16) -> (&'static str, String) {
    match status_code {
        401 => (
            "http_401",
            "SparkData API Key 无效或已过期（HTTP 401），请前往设置页核对".into(),
        ),
        403 => (
            "http_403",
            "当前账号未开通所选模块权限（HTTP 403），请核对订阅模块".into(),
        ),
        429 => (
            "http_429",
            "请求触发 SparkData 频控限流（HTTP 429），请稍后重试".into(),
        ),
        500..=599 => (
            "http_5xx",
            format!("SparkData 数据源服务暂时异常（HTTP {status_code}），已切换本地快照保护"),
        ),
        _ => (
            "http_error",
            format!("SparkData 数据传输返回异常状态码（HTTP {status_code}）"),
        ),
    }
}

pub(super) fn format_pool_price(sym: &str, px: f64) -> String {
    let code = sym.split(':').next_back().unwrap_or(sym);
    if code.starts_with("51")
        || code.starts_with("56")
        || code.starts_with("58")
        || code.starts_with("15")
    {
        format!("{px:.3}")
    } else {
        format!("{px:.2}")
    }
}

pub(super) fn format_pool_chg(chg_pct: f64) -> (String, bool) {
    let rounded = (chg_pct * 100.0).round() / 100.0;
    if rounded > 0.0001 {
        (format!("+{rounded:.2}%"), false)
    } else if rounded < -0.0001 {
        (format!("{rounded:.2}%"), true)
    } else {
        ("0.00%".into(), false)
    }
}

/// 按当前北京时间时段批量刷新 `symbol_pool` 全部标的的最新价格、涨跌幅与时段口径并落盘 SQLite。
pub(super) async fn refresh_symbol_pool_quotes_core(state: &AppState) -> Result<Value, AppError> {
    let market_cfg = state.config.has_market_auth();
    let (existing_pool, unlocked_opt) = store_of(state)
        .run(move |db| {
            ensure_seeded(db)?;
            Ok((
                load_symbol_pool(db)?,
                load_unlocked_hub_modules(db, market_cfg)?,
            ))
        })
        .await?;

    let now = Utc::now();
    let session_info = crate::market::classify_cn_market_session(now);
    let default_basis = match session_info.session.as_str() {
        "pre_market" => "prev_close",
        "intraday" => "intraday",
        _ => "today_close",
    };
    if existing_pool.is_empty() {
        return Ok(json!({
            "ok": true,
            "market_session": session_info.session,
            "price_basis": default_basis,
            "price_as_of": "",
            "updated_count": 0,
            "items": []
        }));
    }

    let intraday_allowed = market_cfg
        && unlocked_opt
            .as_ref()
            .map(|list| list.iter().any(|m| m == "intraday"))
            .unwrap_or(true);
    let syms: Vec<String> = existing_pool.iter().map(|p| p.symbol.clone()).collect();
    let quote_res = crate::market::fetch_quotes_via_session_bars(
        &state.config,
        &syms,
        now,
        intraday_allowed,
        true,
    )
    .await;

    let mut updates: Vec<(String, String, String, i64, String, String)> = Vec::new();
    let mut summary_session = session_info.session.to_owned();
    let mut summary_basis = default_basis.to_owned();
    let mut summary_as_of = String::new();

    match quote_res {
        Ok(payload) => {
            if let Some(ms) = payload["market_session"].as_str()
                && !ms.is_empty()
            {
                summary_session = ms.to_owned();
            }
            if let Some(arr) = payload["data"].as_array() {
                for row in arr {
                    let Some(sym) = row["symbol"].as_str() else {
                        continue;
                    };
                    let Some(px) = row["last_price"].as_f64() else {
                        continue;
                    };
                    if px <= 0.0 || !px.is_finite() {
                        continue;
                    }
                    let chg_pct = row["change_pct"].as_f64().unwrap_or(0.0);
                    let basis = row["price_basis"]
                        .as_str()
                        .filter(|s| !s.is_empty())
                        .unwrap_or(default_basis)
                        .to_owned();
                    let as_of = row["price_as_of"].as_str().unwrap_or("").to_owned();
                    if summary_as_of.is_empty() && !as_of.is_empty() {
                        summary_basis = basis.clone();
                        summary_as_of = as_of.clone();
                    }
                    let price_str = format_pool_price(sym, px);
                    let (chg_str, is_neg) = format_pool_chg(chg_pct);
                    updates.push((
                        sym.to_owned(),
                        price_str,
                        chg_str,
                        if is_neg { 1 } else { 0 },
                        basis,
                        as_of,
                    ));
                }
            }
        }
        Err(err) if err.upgrade_prompt.is_some() => return Err(err),
        Err(_) => {}
    }

    let updated_count = updates.len();
    let updated_items = store_of(state)
        .run(move |db| {
            ensure_seeded(db)?;
            for (sym, price, chg, is_neg, basis, as_of) in updates {
                let _ = db.execute(
                    "UPDATE symbol_pool SET price=?2, chg=?3, is_neg=?4, price_basis=?5, price_as_of=?6 WHERE symbol=?1",
                    params![sym, price, chg, is_neg, basis, as_of],
                );
            }
            load_symbol_pool(db)
        })
        .await?;

    Ok(json!({
        "ok": true,
        "market_session": summary_session,
        "price_basis": summary_basis,
        "price_as_of": summary_as_of,
        "updated_count": updated_count,
        "items": updated_items
    }))
}

/// `POST /api/v2/symbol-pool/refresh-quotes`：按北京时间三时段批量刷新交易标的池价格与涨跌幅。
pub(super) async fn refresh_symbol_pool_quotes(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    let res = refresh_symbol_pool_quotes_core(&state).await?;
    Ok(Json(res))
}

/// 核心数据源连通与 8 模块权限探测引擎（供 `/api/v2/data-hub/sync` 与 `/api/v2/settings/connectivity/test-all` 共用，总耗时受 `max_total_secs` 约束）。
pub(super) async fn run_data_hub_sync_core(
    state: &AppState,
    max_total_secs: u64,
) -> Result<Value, AppError> {
    let started = Instant::now();
    let market_cfg = state.config.has_market_auth();
    let enabled_codes = store_of(state)
        .run(move |db| {
            ensure_seeded(db)?;
            load_enabled_hub_modules(db, market_cfg)
        })
        .await?;

    let step_timeout = std::time::Duration::from_secs((max_total_secs / 2).clamp(2, 4));
    let url = format!("{}/v1/public/klines/daily", state.config.market_base);

    // 并发刷新现网模块目录与基础公开行情连通性，确保总探测耗时严格 <= 8s
    let (_, pub_res) = tokio::join!(
        tokio::time::timeout(
            step_timeout,
            crate::catalog_sync::refresh_live_modules_fast(state)
        ),
        tokio::time::timeout(
            step_timeout,
            state
                .config
                .market_client
                .get(&url)
                .query(&[("symbol", "XSHG:600519")])
                .send(),
        )
    );

    let mut live_rows = 0usize;
    let mut live_ok = false;
    let mut failed_modules: Vec<String> = Vec::new();
    let mut error_code = String::new();
    let mut error_message = String::new();
    let mut synced_bench_bars: Option<(String, Vec<(String, f64)>)> = None;

    match pub_res {
        Err(_) => {
            error_code = "timeout".into();
            error_message = "连接 SparkData 数据源超时，已中断本次传输并启用本地快照保护".into();
            failed_modules = if enabled_codes.is_empty() {
                vec!["basic".into()]
            } else {
                enabled_codes.clone()
            };
        }
        Ok(Err(e)) => {
            error_code = if e.is_timeout() {
                "timeout".into()
            } else {
                "network_unreachable".into()
            };
            error_message =
                "无法连接 SparkData 数据源（网络不可达或连接中断），已启用本地快照保护".into();
            failed_modules = if enabled_codes.is_empty() {
                vec!["basic".into()]
            } else {
                enabled_codes.clone()
            };
        }
        Ok(Ok(resp)) => {
            if !resp.status().is_success() {
                let (ec, em) = classify_http_fault(resp.status().as_u16());
                error_code = ec.into();
                error_message = em;
                failed_modules = if enabled_codes.is_empty() {
                    vec!["basic".into()]
                } else {
                    enabled_codes.clone()
                };
            } else {
                match resp.json::<Value>().await {
                    Ok(body) => {
                        let bars = crate::market::extract_public_bars(&body, "XSHG:600519");
                        live_ok = true;
                        live_rows = if bars.is_empty() {
                            body["data"].as_array().map(Vec::len).unwrap_or(0)
                        } else {
                            bars.len()
                        };
                        let pairs: Vec<(String, f64)> = bars
                            .iter()
                            .filter_map(|b| {
                                let c = b.close.parse::<f64>().ok()?;
                                if c > 0.0 && c.is_finite() {
                                    let dt =
                                        b.event_time.get(..10).unwrap_or(&b.event_time).to_owned();
                                    Some((dt, c))
                                } else {
                                    None
                                }
                            })
                            .collect();
                        if pairs.len() >= 10 {
                            let start = pairs.len().saturating_sub(90);
                            synced_bench_bars =
                                Some(("XSHG:600519".into(), pairs[start..].to_vec()));
                        }
                    }
                    Err(_) => {
                        error_code = "invalid_payload".into();
                        error_message = "SparkData 响应数据结构解析异常，已保留本地快照保护".into();
                        failed_modules = if enabled_codes.is_empty() {
                            vec!["basic".into()]
                        } else {
                            enabled_codes.clone()
                        };
                    }
                }
            }
        }
    }

    // 若已登录 SparkData 账号（OAuth）或已配置 API Key，使用官方合法路由 `/v1/data-readiness` 验活，并并发按模块真实探测订阅权限
    // 铁律：HTTP 401/403 鉴权失败时严禁再塞 `basic` 冒充 1/8，必须置 `probed_unlocked = Some(vec![])`（0/8 红灯）！
    let mut probed_unlocked: Option<Vec<String>> = if market_cfg {
        None
    } else {
        Some(vec!["basic".into()])
    };
    let mut unresolved_probe_modules: Vec<String> = Vec::new();
    let probe_timeout =
        std::time::Duration::from_secs(max_total_secs.saturating_sub(2).clamp(4, 6));
    let paid_enabled: Vec<String> = enabled_codes
        .iter()
        .filter(|c| c.as_str() != "basic")
        .cloned()
        .collect();
    if live_ok && market_cfg {
        match state.config.resolve_market_bearer().await {
            Err(auth_err) => {
                error_code = auth_err.code;
                error_message = auth_err.message;
                probed_unlocked = Some(Vec::new());
                if paid_enabled.is_empty() {
                    failed_modules.push("basic".into());
                } else {
                    failed_modules.extend(paid_enabled.clone());
                }
            }
            Ok(Some((mut key, is_oauth))) => {
                let auth_url = format!("{}/v1/data-readiness", state.config.market_base);
                let mut auth_resp = tokio::time::timeout(
                    step_timeout,
                    state
                        .config
                        .market_client
                        .get(&auth_url)
                        .bearer_auth(&key)
                        .send(),
                )
                .await;
                let mut auth_reauth_failed = false;
                if let Ok(Ok(ref r)) = auth_resp
                    && r.status().as_u16() == 401
                    && is_oauth
                {
                    match state
                        .config
                        .market_auth
                        .force_refresh_after_401(
                            &state.config.market_client,
                            &state.config.market_base,
                            &key,
                        )
                        .await
                    {
                        Ok(fresh) => {
                            key = fresh;
                            auth_resp = tokio::time::timeout(
                                step_timeout,
                                state
                                    .config
                                    .market_client
                                    .get(&auth_url)
                                    .bearer_auth(&key)
                                    .send(),
                            )
                            .await;
                        }
                        Err(reauth_err) => {
                            auth_reauth_failed = true;
                            error_code = reauth_err.code;
                            error_message = reauth_err.message;
                            probed_unlocked = Some(Vec::new());
                            if paid_enabled.is_empty() {
                                failed_modules.push("basic".into());
                            } else {
                                failed_modules.extend(paid_enabled.clone());
                            }
                        }
                    }
                }
                if !auth_reauth_failed {
                    match auth_resp {
                        Ok(Ok(resp)) if resp.status().is_success() => {
                            // 凭据有效：并发对 7 大付费模块发起零回源开销的契约鉴权探测（400/2xx=已开通，403=未开通）；
                            // 对瞬态超时或 429 自动做 1 次轻量补测，且不因单路抖动整批丢弃其余已确认开通的模块结果。
                            let run_probe_batch =
                                |ops: Vec<(&'static str, &'static str)>,
                                 client: reqwest::Client,
                                 market_base: String,
                                 bearer: String,
                                 timeout: std::time::Duration| async move {
                                    let futs = ops.into_iter().map(|(mod_code, op_name)| {
                                    let client = client.clone();
                                    let op_url = format!(
                                        "{market_base}/v1/data/operations/{op_name}"
                                    );
                                    let bearer = bearer.clone();
                                    async move {
                                        let res = tokio::time::timeout(
                                            timeout,
                                            client
                                                .post(&op_url)
                                                .bearer_auth(&bearer)
                                                .json(&json!({ "parameters": { "__studio_entitlement_probe": true } }))
                                                .send(),
                                        )
                                        .await;
                                        (mod_code, op_name, res)
                                    }
                                });
                                    futures_util::future::join_all(futs).await
                                };

                            let first_results = run_probe_batch(
                                PAID_MODULE_PROBE_OPS.to_vec(),
                                state.config.market_client.clone(),
                                state.config.market_base.clone(),
                                key.clone(),
                                probe_timeout,
                            )
                            .await;
                            let mut unlocked_now = vec!["basic".to_owned()];
                            let mut any_auth_401 = false;
                            let mut retry_ops: Vec<(&'static str, &'static str)> = Vec::new();
                            for (mod_code, op_name, res) in first_results {
                                match res {
                                    Ok(Ok(r)) => {
                                        let st = r.status().as_u16();
                                        if (200..300).contains(&st) || st == 400 {
                                            unlocked_now.push(mod_code.to_owned());
                                        } else if st == 403 {
                                            // 该模块当前账号未订阅，诚实归类为未开通
                                        } else if st == 401 {
                                            any_auth_401 = true;
                                            failed_modules.push(mod_code.to_owned());
                                        } else {
                                            retry_ops.push((mod_code, op_name));
                                        }
                                    }
                                    _ => {
                                        retry_ops.push((mod_code, op_name));
                                    }
                                }
                            }
                            if !any_auth_401 && !retry_ops.is_empty() {
                                tokio::time::sleep(std::time::Duration::from_millis(320)).await;
                                let retry_results = run_probe_batch(
                                    retry_ops,
                                    state.config.market_client.clone(),
                                    state.config.market_base.clone(),
                                    key.clone(),
                                    probe_timeout,
                                )
                                .await;
                                for (mod_code, _, res) in retry_results {
                                    match res {
                                        Ok(Ok(r)) => {
                                            let st = r.status().as_u16();
                                            if (200..300).contains(&st) || st == 400 {
                                                unlocked_now.push(mod_code.to_owned());
                                            } else if st == 403 {
                                                // 未订阅
                                            } else if st == 401 {
                                                any_auth_401 = true;
                                                failed_modules.push(mod_code.to_owned());
                                            } else {
                                                unresolved_probe_modules.push(mod_code.to_owned());
                                                if paid_enabled.iter().any(|c| c == mod_code) {
                                                    let (ec, em) = classify_http_fault(st);
                                                    error_code = ec.into();
                                                    error_message = em;
                                                    failed_modules.push(mod_code.to_owned());
                                                }
                                            }
                                        }
                                        _ => {
                                            unresolved_probe_modules.push(mod_code.to_owned());
                                            if paid_enabled.iter().any(|c| c == mod_code) {
                                                error_code = "auth_probe_failed".into();
                                                error_message =
                                                    "鉴权数据通道连接中断，请检查网络或 SparkData 服务状态".into();
                                                failed_modules.push(mod_code.to_owned());
                                            }
                                        }
                                    }
                                }
                            }
                            if any_auth_401 {
                                let (ec, em) = classify_http_fault(401);
                                error_code = ec.into();
                                error_message = em;
                                if failed_modules.is_empty() {
                                    failed_modules.push("basic".into());
                                }
                                probed_unlocked = Some(Vec::new());
                            } else {
                                probed_unlocked = Some(unlocked_now);
                            }
                        }
                        Ok(Ok(resp)) => {
                            let st = resp.status().as_u16();
                            let (ec, em) = classify_http_fault(st);
                            error_code = ec.into();
                            error_message = em;
                            if st == 401 || st == 403 {
                                probed_unlocked = Some(Vec::new());
                            }
                            if paid_enabled.is_empty() {
                                failed_modules.push("basic".into());
                            } else {
                                failed_modules.extend(paid_enabled.clone());
                            }
                        }
                        _ => {
                            error_code = "auth_probe_failed".into();
                            error_message = "鉴权数据通道连接中断，请检查网络或登录授权状态".into();
                            if paid_enabled.is_empty() {
                                failed_modules.push("basic".into());
                            } else {
                                failed_modules.extend(paid_enabled.clone());
                            }
                        }
                    }
                }
            }
            Ok(None) => {}
        }
    }

    let elapsed_ms = started.elapsed().as_millis() as i64;
    let ts = now_iso();
    let mode = if market_cfg {
        "authenticated"
    } else {
        "public_preview"
    };
    let is_fault = !failed_modules.is_empty() || !live_ok;
    let hub_state = if is_fault { "fault" } else { "idle" };
    let sync_val = json!({
        "last_sync": ts,
        "last_tested_at": ts,
        "tested": true,
        "state": hub_state,
        "status": hub_state,
        "latency_ms": elapsed_ms.max(1),
        "live_online": live_ok && !is_fault,
        "live_rows": live_rows,
        "rows_cached": live_rows,
        "failed_modules": failed_modules,
        "error_code": error_code,
        "error_message": error_message,
        "mode": mode
    });
    let copy = sync_val.clone();
    let mut full_hub = store_of(state)
        .run(move |db| {
            ensure_seeded(db)?;
            if let Some(mut unlocked_list) = probed_unlocked {
                // 若存在个别模块瞬态探测未决，保留其历史已知开通态，绝不连累已确认开通的其他模块
                if !unresolved_probe_modules.is_empty()
                    && let Ok(Some(prev_unlocked)) = load_unlocked_hub_modules(db, market_cfg)
                {
                    for code in &unresolved_probe_modules {
                        if prev_unlocked.iter().any(|p| p == code)
                            && !unlocked_list.iter().any(|u| u == code)
                        {
                            unlocked_list.push(code.clone());
                        }
                    }
                }
                unlocked_list.sort_by_key(|c| {
                    OFFICIAL_MODULE_CODES
                        .iter()
                        .position(|x| x == &c.as_str())
                        .unwrap_or(99)
                });
                unlocked_list.dedup();
                set_kv(db, "unlocked_hub_modules", &json!(unlocked_list))?;
                // 自动点亮所有已开通且未被用户显式手动停用的模块；401 (0/8) 时不伪造塞入 basic
                let _ = auto_enable_unlocked_modules_in_db(db, &unlocked_list)?;
            }
            set_kv(db, "data_hub_sync", &copy)?;
            if let Some((bench_sym, pairs)) = synced_bench_bars {
                let dates: Vec<String> = pairs.iter().map(|(d, _)| d.clone()).collect();
                let closes: Vec<f64> = pairs.iter().map(|(_, c)| *c).collect();
                let _ = set_kv(
                    db,
                    "overview_benchmark_bars",
                    &json!({
                        "symbol": bench_sym,
                        "dates": dates,
                        "closes": closes,
                        "updated_at": now_iso()
                    }),
                );
            }
            build_data_hub_payload(db, market_cfg)
        })
        .await?;
    if let Some(obj) = full_hub.as_object_mut()
        && let Some(sync_obj) = sync_val.as_object()
    {
        for (k, v) in sync_obj {
            obj.insert(k.clone(), v.clone());
        }
    }
    Ok(full_hub)
}

/// 真实执行 SparkData 数据源传输校验，并在连通正常后自动联动刷新 `symbol_pool` 最新行情。
pub(super) async fn sync_data_hub(State(state): State<AppState>) -> Result<Json<Value>, AppError> {
    let mut full_hub = run_data_hub_sync_core(&state, 10).await?;
    let pool_items = if full_hub["live_online"].as_bool() == Some(true) {
        match refresh_symbol_pool_quotes_core(&state).await {
            Ok(refreshed) => refreshed["items"].clone(),
            Err(_) => {
                let list = store_of(&state)
                    .run(|db| load_symbol_pool(db))
                    .await
                    .unwrap_or_default();
                serde_json::to_value(list).unwrap_or_else(|_| json!([]))
            }
        }
    } else {
        let list = store_of(&state)
            .run(|db| load_symbol_pool(db))
            .await
            .unwrap_or_default();
        serde_json::to_value(list).unwrap_or_else(|_| json!([]))
    };
    if let Some(obj) = full_hub.as_object_mut() {
        obj.insert("symbol_pool".into(), pool_items);
    }
    Ok(Json(full_hub))
}

/// 四层透明取数链（带结构化鉴权/配额/订阅错误透传，供交互式回测、投研等入口向前端返回 `upgrade_prompt`）。
pub(super) async fn fetch_symbol_daily_bars_checked(
    state: &AppState,
    sym: &str,
    days: i64,
    min_bars: usize,
) -> (Option<Vec<DailyBar>>, &'static str, Option<AppError>) {
    let sec_rule = crate::ashare_rules::classify_ashare_security(sym, "");
    let is_etf_or_idx = sec_rule.is_etf
        || sym.contains(":000001")
        || sym.contains(":000300")
        || sym.contains(":399");

    let byod_cfg = store_of(state)
        .run(|db| load_byod_config_in_db(db))
        .await
        .unwrap_or_default();

    // 0. 用户显式开启 BYOD 优先时，优先读取本机 BYOD 日线（>= max(min_bars, 35)）
    if byod_cfg.enabled
        && byod_cfg.prefer_byod
        && let Some(mut bars) = crate::byod_data::load_byod_bars_for_symbol(
            &state.config.data_dir,
            &byod_cfg,
            sym,
            min_bars,
        )
    {
        if days > 0 && bars.len() > days as usize {
            let start = bars.len().saturating_sub(days as usize);
            bars = bars[start..].to_vec();
        }
        return (Some(bars), "local_byod", None);
    }

    let mut upgrade_err: Option<AppError> = None;

    // 1. 若已登录 SparkData 账号或已配置 API Key，优先经 data_gateway 拉取鉴权历史日线（自动命中 SQLite 缓存）
    if state.config.has_market_auth() {
        let adj = if is_etf_or_idx { "raw" } else { "forward" };
        match crate::market::input_window(&state.config, sym, adj, days).await {
            Ok(input) => {
                let parsed: Vec<DailyBar> = input
                    .bars
                    .into_iter()
                    .filter_map(|b| {
                        let close: f64 = b.close.parse().ok()?;
                        let open: f64 = b.open.parse().unwrap_or(close);
                        let high: f64 = b.high.parse().unwrap_or(close);
                        let low: f64 = b.low.parse().unwrap_or(close);
                        let volume: f64 = b.volume.parse().unwrap_or(1_000_000.0);
                        let date = b.event_time.get(0..10).unwrap_or(&b.event_time).to_owned();
                        Some(DailyBar {
                            date,
                            open,
                            high,
                            low,
                            close,
                            volume,
                            suspended: b.suspended || volume <= 0.0,
                            pe_ttm: None,
                            pb: None,
                            roe_pit: None,
                            rev_yoy_pit: None,
                        })
                    })
                    .collect();
                if parsed.len() >= min_bars {
                    if parsed.len() >= 10 {
                        let start = parsed.len().saturating_sub(90);
                        let dates: Vec<String> =
                            parsed[start..].iter().map(|b| b.date.clone()).collect();
                        let closes: Vec<f64> = parsed[start..].iter().map(|b| b.close).collect();
                        let sym_owned = sym.to_owned();
                        let _ = store_of(state)
                            .run(move |db| {
                                let existing = get_kv(db, "overview_benchmark_bars", Value::Null)?;
                                if existing.is_null()
                                    || sym_owned == "XSHG:510300"
                                    || sym_owned == "XSHG:600519"
                                {
                                    let _ = set_kv(
                                        db,
                                        "overview_benchmark_bars",
                                        &json!({
                                            "symbol": sym_owned,
                                            "dates": dates,
                                            "closes": closes,
                                            "updated_at": now_iso()
                                        }),
                                    );
                                }
                                Ok(())
                            })
                            .await;
                    }
                    return (Some(parsed), "sparkdata_authenticated", None);
                }
            }
            Err(err) if err.upgrade_prompt.is_some() => {
                upgrade_err = Some(err);
            }
            Err(_) => {}
        }
    }

    // 2. 未配云端 Key（或鉴权未命中）且 BYOD 已启用时，若本地 BYOD 存在 >= max(min_bars, 35) 根有效 K 线则直接采用
    if byod_cfg.enabled
        && let Some(mut bars) = crate::byod_data::load_byod_bars_for_symbol(
            &state.config.data_dir,
            &byod_cfg,
            sym,
            min_bars,
        )
    {
        if days > 0 && bars.len() > days as usize {
            let start = bars.len().saturating_sub(days as usize);
            bars = bars[start..].to_vec();
        }
        return (Some(bars), "local_byod", None);
    }

    // 若已登录态已收到明确的 401 重登 / 429 频控 / 403 订阅拦截，不再误退回匿名公开预览而丢失错误上下文
    if upgrade_err.is_some() {
        return (None, "synthetic_demo", upgrade_err);
    }

    // 3. 免 Key 公开预览日线
    let url = format!("{}/v1/public/klines/daily", state.config.market_base);
    if let Ok(Ok(resp)) = tokio::time::timeout(
        std::time::Duration::from_secs(6),
        state
            .config
            .market_client
            .get(&url)
            .query(&[("symbol", sym)])
            .send(),
    )
    .await
    {
        let status = resp.status();
        let retry_after = resp
            .headers()
            .get("retry-after")
            .and_then(|s| s.to_str().ok())
            .and_then(|s| s.parse::<i64>().ok())
            .unwrap_or(30);
        if status.is_success() {
            if let Ok(val) = resp.json::<Value>().await
                && let Some(arr) = val["data"]["snapshot"]["bars"]
                    .as_array()
                    .or_else(|| val["data"]["bars"].as_array())
                    .or_else(|| val["data"].as_array())
            {
                let parsed: Vec<DailyBar> = arr
                    .iter()
                    .filter_map(|row| {
                        let date = row["trading_date"]
                            .as_str()
                            .or_else(|| row["trade_date"].as_str())
                            .or_else(|| row["date"].as_str())?
                            .to_owned();
                        let close = row["close"]
                            .as_f64()
                            .or_else(|| row["close"].as_str()?.parse().ok())?;
                        let open = row["open"]
                            .as_f64()
                            .or_else(|| row["open"].as_str().and_then(|s| s.parse().ok()))
                            .unwrap_or(close);
                        let high = row["high"]
                            .as_f64()
                            .or_else(|| row["high"].as_str().and_then(|s| s.parse().ok()))
                            .unwrap_or(close);
                        let low = row["low"]
                            .as_f64()
                            .or_else(|| row["low"].as_str().and_then(|s| s.parse().ok()))
                            .unwrap_or(close);
                        let volume = row["volume"]
                            .as_f64()
                            .or_else(|| row["volume"].as_str().and_then(|s| s.parse().ok()))
                            .unwrap_or(1_000_000.0);
                        Some(DailyBar {
                            date,
                            open,
                            high,
                            low,
                            close,
                            volume,
                            suspended: volume <= 0.0,
                            pe_ttm: None,
                            pb: None,
                            roe_pit: None,
                            rev_yoy_pit: None,
                        })
                    })
                    .collect();
                if parsed.len() >= min_bars {
                    if parsed.len() >= 10 {
                        let start = parsed.len().saturating_sub(90);
                        let dates: Vec<String> =
                            parsed[start..].iter().map(|b| b.date.clone()).collect();
                        let closes: Vec<f64> = parsed[start..].iter().map(|b| b.close).collect();
                        let sym_owned = sym.to_owned();
                        let _ = store_of(state)
                            .run(move |db| {
                                let existing = get_kv(db, "overview_benchmark_bars", Value::Null)?;
                                if existing.is_null()
                                    || sym_owned == "XSHG:510300"
                                    || sym_owned == "XSHG:600519"
                                {
                                    let _ = set_kv(
                                        db,
                                        "overview_benchmark_bars",
                                        &json!({
                                            "symbol": sym_owned,
                                            "dates": dates,
                                            "closes": closes,
                                            "updated_at": now_iso()
                                        }),
                                    );
                                }
                                Ok(())
                            })
                            .await;
                    }
                    return (Some(parsed), "sparkdata_public_preview", None);
                }
            }
        } else {
            let raw = resp.json::<Value>().await.unwrap_or(Value::Null);
            let mapped = crate::data_gateway::classify_market_http_error(
                status,
                &raw,
                retry_after,
                &state.config.market_base,
                false,
            );
            if mapped.upgrade_prompt.is_some() {
                upgrade_err = Some(mapped);
            }
        }
    }

    // 4. 标的不在公开白名单或离线时，透明标注使用确定性教学演示基准序列
    (None, "synthetic_demo", upgrade_err)
}

/// 四层透明取数链（兼容旧调用签名，供后台定时孵化与非交互式模块调用）。
pub(super) async fn fetch_symbol_daily_bars(
    state: &AppState,
    sym: &str,
    days: i64,
    min_bars: usize,
) -> (Option<Vec<DailyBar>>, &'static str) {
    let (bars, src, _) = fetch_symbol_daily_bars_checked(state, sym, days, min_bars).await;
    (bars, src)
}

/// 通用递归提取 SparkData `/v1/data/operations/*` 返回载荷中的记录数组（不依赖任何内部嵌套路径名）。
pub(super) fn extract_operation_rows(val: &Value) -> Vec<Value> {
    fn walk(node: &Value, depth: usize) -> Option<Vec<Value>> {
        if depth > 6 {
            return None;
        }
        match node {
            Value::Array(arr) if !arr.is_empty() && arr.iter().any(Value::is_object) => {
                Some(arr.clone())
            }
            Value::Object(map) => {
                for key in ["rows", "items", "records", "list", "data", "result"] {
                    if let Some(child) = map.get(key)
                        && let Some(found) = walk(child, depth + 1)
                    {
                        return Some(found);
                    }
                }
                for child in map.values() {
                    if (child.is_object() || child.is_array())
                        && let Some(found) = walk(child, depth + 1)
                    {
                        return Some(found);
                    }
                }
                None
            }
            _ => None,
        }
    }
    walk(val, 0).unwrap_or_default()
}

pub(super) fn parse_opt_f64(row: &Value, keys: &[&str]) -> Option<f64> {
    for &k in keys {
        if let Some(v) = row.get(k) {
            if let Some(f) = v.as_f64()
                && f.is_finite()
            {
                return Some(f);
            }
            if let Some(s) = v.as_str()
                && let Ok(f) = s.trim().parse::<f64>()
                && f.is_finite()
            {
                return Some(f);
            }
        }
    }
    None
}

pub(super) fn normalize_ymd(raw: &str) -> Option<String> {
    let s = raw.trim();
    if let Some(prefix) = s.get(..10) {
        let b = prefix.as_bytes();
        if (b[4] == b'-' || b[4] == b'/')
            && (b[7] == b'-' || b[7] == b'/')
            && b[..4].iter().all(u8::is_ascii_digit)
            && b[5..7].iter().all(u8::is_ascii_digit)
            && b[8..10].iter().all(u8::is_ascii_digit)
        {
            return Some(format!(
                "{}-{}-{}",
                &prefix[..4],
                &prefix[5..7],
                &prefix[8..10]
            ));
        }
    }
    if s.len() == 8 && s.bytes().all(|c| c.is_ascii_digit()) {
        return Some(format!("{}-{}-{}", &s[..4], &s[4..6], &s[6..8]));
    }
    // 兼容中文日期（如 "2026年12月8日"）与短横线不补零（如 "2026-12-8"）
    let nums: Vec<u32> = s
        .split(|c: char| !c.is_ascii_digit())
        .filter(|p| !p.is_empty())
        .filter_map(|p| p.parse::<u32>().ok())
        .collect();
    if nums.len() >= 3
        && (1990..=2100).contains(&nums[0])
        && (1..=12).contains(&nums[1])
        && (1..=31).contains(&nums[2])
    {
        return Some(format!("{:04}-{:02}-{:02}", nums[0], nums[1], nums[2]));
    }
    None
}

pub(super) fn extract_row_date(row: &Value, keys: &[&str]) -> Option<String> {
    for &k in keys {
        if let Some(s) = row.get(k).and_then(Value::as_str)
            && let Some(d) = normalize_ymd(s)
        {
            return Some(d);
        }
    }
    None
}

/// 依据中国 A 股法定定期报告最晚披露截止日（年报 4/30、中报 8/31、一季报 4/30、三季报 10/31），
/// 为缺失披露公告日的标准报告期末日计算保守生效次日；非标准期末日直接丢弃，严防未来函数泄露。
pub(super) fn conservative_statutory_pit_date(end_date: &str) -> Option<String> {
    let nd = chrono::NaiveDate::parse_from_str(end_date, "%Y-%m-%d").ok()?;
    let y = nd.year();
    match (nd.month(), nd.day()) {
        (12, 31) => Some(format!("{:04}-05-01", y + 1)),
        (3, 31) => Some(format!("{:04}-05-01", y)),
        (6, 30) => Some(format!("{:04}-09-01", y)),
        (9, 30) => Some(format!("{:04}-11-01", y)),
        _ => None,
    }
}

/// 纯函数：严格按时间因果对齐将估值（PE-TTM/PB）与财报 PIT（严格按披露公告日 < bar.date 次日生效）前向注入 `DailyBar`，绝不产生未来函数。
pub(crate) fn apply_causal_valuation_and_pit_rows(
    bars: &mut [DailyBar],
    val_rows: &[Value],
    fin_rows: &[Value],
) -> (usize, usize) {
    bars.sort_by(|a, b| a.date.cmp(&b.date));
    let mut vals: Vec<(String, Option<f64>, Option<f64>)> = val_rows
        .iter()
        .filter_map(|r| {
            // 估值仅认交易日字段，严禁将财报报告期末日误当交易日
            let d = extract_row_date(r, &["trading_date", "trade_date", "date", "end_date"])?;
            let pe = parse_opt_f64(r, &["pe_ttm", "peTtm", "pe_lyr", "pe"]);
            let pb = parse_opt_f64(r, &["pb", "pb_mrq", "pbMrq"]);
            if pe.is_none() && pb.is_none() {
                return None;
            }
            Some((d, pe, pb))
        })
        .collect();
    vals.sort_by(|a, b| a.0.cmp(&b.0));

    let mut fins: Vec<(String, Option<f64>, Option<f64>)> = fin_rows
        .iter()
        .filter_map(|r| {
            // 严格优先使用真实披露公告日；若缺失公告日则仅对标准财报季末按法定最晚披露期延后，否则直接丢弃
            let pit_d = extract_row_date(
                r,
                &[
                    "publish_date",
                    "announce_date",
                    "notice_date",
                    "disclosure_date",
                    "report_pub_date",
                    "pub_date",
                ],
            )
            .or_else(|| {
                let end_d = extract_row_date(r, &["end_date", "report_date"])?;
                conservative_statutory_pit_date(&end_d)
            })?;
            let roe = parse_opt_f64(r, &["roe_pit", "roe", "roe_waa", "roe_diluted", "wroe"]);
            let rev_yoy = parse_opt_f64(
                r,
                &[
                    "rev_yoy_pit",
                    "revenue_yoy",
                    "or_yoy",
                    "operating_revenue_yoy",
                    "total_revenue_yoy",
                    "rev_yoy",
                ],
            );
            if roe.is_none() && rev_yoy.is_none() {
                return None;
            }
            Some((pit_d, roe, rev_yoy))
        })
        .collect();
    fins.sort_by(|a, b| a.0.cmp(&b.0));

    let mut val_hits = 0usize;
    let mut fin_hits = 0usize;
    let mut v_idx = 0usize;
    let mut f_idx = 0usize;
    let mut cur_pe: Option<f64> = None;
    let mut cur_pb: Option<f64> = None;
    let mut cur_roe: Option<f64> = None;
    let mut cur_rev: Option<f64> = None;

    for bar in bars.iter_mut() {
        while v_idx < vals.len() && vals[v_idx].0.as_str() <= bar.date.as_str() {
            if let Some(pe) = vals[v_idx].1 {
                cur_pe = Some(pe);
            }
            if let Some(pb) = vals[v_idx].2 {
                cur_pb = Some(pb);
            }
            v_idx += 1;
        }
        if cur_pe.is_some() || cur_pb.is_some() {
            bar.pe_ttm = cur_pe;
            bar.pb = cur_pb;
            val_hits += 1;
        }

        // 财报多于盘后公告披露，严格采用 `< bar.date`（次一交易日起生效），杜绝当日半日前视泄露
        while f_idx < fins.len() && fins[f_idx].0.as_str() < bar.date.as_str() {
            if let Some(roe) = fins[f_idx].1 {
                cur_roe = Some(roe);
            }
            if let Some(rev) = fins[f_idx].2 {
                cur_rev = Some(rev);
            }
            f_idx += 1;
        }
        if cur_roe.is_some() || cur_rev.is_some() {
            bar.roe_pit = cur_roe;
            bar.rev_yoy_pit = cur_rev;
            fin_hits += 1;
        }
    }
    (val_hits, fin_hits)
}

/// 当用户已配置 API Key 且启用估值/财务模块、且标的为个股（非 ETF/指数）时，经本地缓存 data_gateway 实采并按 PIT 因果对齐注入 DailyBar。
/// 为真实历史日线注入因果 PIT 财务与估值因子；当遇到 401 重登、403 未订阅模块或 429 频控时透传结构化 `AppError`。
pub(super) async fn enrich_bars_with_live_pit_factors_checked(
    state: &AppState,
    sym: &str,
    bars: &mut [DailyBar],
    modules: &[String],
) -> Result<(usize, usize), AppError> {
    if !state.config.has_market_auth() || bars.is_empty() {
        return Ok((0, 0));
    }
    let sec_rule = crate::ashare_rules::classify_ashare_security(sym, "");
    let is_etf_or_idx = sec_rule.is_etf
        || sym.contains(":000001")
        || sym.contains(":000300")
        || sym.contains(":399");
    if is_etf_or_idx {
        return Ok((0, 0));
    }
    let mut val_rows = Vec::new();
    let mut fin_rows = Vec::new();

    let dot_sym = crate::market::exchange_dot_symbol(sym);
    if modules.iter().any(|m| m == "valuation") {
        let body =
            crate::sparkdata_v1_wire::equity_operation_body(std::slice::from_ref(&dot_sym), &[]);
        match crate::data_gateway::request(
            &state.config,
            "/v1/data/operations/StockValueAnalysis",
            &[],
            Some(body),
        )
        .await
        {
            Ok(resp) => val_rows = extract_operation_rows(&resp),
            Err(err) if err.upgrade_prompt.is_some() => return Err(err),
            Err(_) => {}
        }
    }
    if modules.iter().any(|m| m == "financial") {
        let body = crate::sparkdata_v1_wire::equity_operation_body(&[dot_sym], &[]);
        match crate::data_gateway::request(
            &state.config,
            "/v1/data/operations/FinancialStatement",
            &[],
            Some(body),
        )
        .await
        {
            Ok(resp) => fin_rows = extract_operation_rows(&resp),
            Err(err) if err.upgrade_prompt.is_some() => return Err(err),
            Err(_) => {}
        }
    }
    Ok(apply_causal_valuation_and_pit_rows(
        bars, &val_rows, &fin_rows,
    ))
}

pub(super) async fn enrich_bars_with_live_pit_factors(
    state: &AppState,
    sym: &str,
    bars: &mut [DailyBar],
    modules: &[String],
) -> (usize, usize) {
    enrich_bars_with_live_pit_factors_checked(state, sym, bars, modules)
        .await
        .unwrap_or((0, 0))
}

// ── BYOD 本地 CSV / Parquet 开放数据适配器接口 ──

pub(super) fn load_byod_config_in_db(
    db: &Connection,
) -> Result<crate::byod_data::ByodConfig, AppError> {
    let raw = get_kv(db, "byod_config", Value::Null)?;
    if raw.is_null() {
        return Ok(crate::byod_data::ByodConfig::default());
    }
    Ok(serde_json::from_value(raw).unwrap_or_default())
}

pub(super) fn save_byod_config_in_db(
    db: &Connection,
    cfg: &crate::byod_data::ByodConfig,
) -> Result<(), AppError> {
    let val = serde_json::to_value(cfg).map_err(|_| failure())?;
    set_kv(db, "byod_config", &val)
}

pub(super) fn build_byod_snapshot_for_db(
    db: &Connection,
    data_dir: Option<&std::path::Path>,
) -> Result<Value, AppError> {
    let cfg = load_byod_config_in_db(db)?;
    let resolved_dir = data_dir.map(std::path::Path::to_path_buf).or_else(|| {
        db.path().filter(|p| !p.is_empty()).and_then(|p| {
            std::path::Path::new(p)
                .parent()
                .map(std::path::Path::to_path_buf)
        })
    });
    let snap = if let Some(ref dir) = resolved_dir {
        crate::byod_data::build_byod_snapshot(dir, &cfg)
    } else {
        crate::byod_data::ByodSnapshot {
            enabled: cfg.enabled,
            prefer_byod: cfg.prefer_byod,
            dir_display: crate::byod_data::sanitize_byod_dir_display(cfg.external_dir.as_deref()),
            symbols_count: 0,
            items: Vec::new(),
        }
    };
    serde_json::to_value(snap).map_err(|_| failure())
}

/// `GET /api/v2/data-hub/byod`：读取本地 BYOD 目录与已导入 CSV/Parquet 标的列表。
pub(super) async fn get_data_hub_byod(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    let data_dir = state.config.data_dir.clone();
    let payload = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            build_byod_snapshot_for_db(db, Some(&data_dir))
        })
        .await?;
    Ok(Json(payload))
}

#[derive(Deserialize)]
pub(super) struct ConfigureByodReq {
    #[serde(default, alias = "directory", alias = "path")]
    pub dir_path: Option<String>,
    #[serde(default)]
    pub enabled: bool,
    #[serde(default)]
    pub prefer_byod: Option<bool>,
}

/// `POST /api/v2/data-hub/byod/configure`：配置本地 BYOD 开关与挂载目录（严格拦截路径穿越与系统敏感目录，回显脱敏名称）。
pub(super) async fn post_configure_byod(
    State(state): State<AppState>,
    Json(req): Json<ConfigureByodReq>,
) -> Result<Json<Value>, AppError> {
    let validated_dir = match req.dir_path.as_deref().map(str::trim) {
        Some("") | None => None,
        Some(raw) => {
            let canon = crate::byod_data::validate_safe_byod_dir(raw, &state.config.config_dir)?;
            Some(canon.to_string_lossy().into_owned())
        }
    };
    let data_dir = state.config.data_dir.clone();
    let enabled = req.enabled;
    let prefer_opt = req.prefer_byod;
    let clear_dir = req.dir_path.as_deref().is_some_and(|s| s.trim().is_empty());
    let payload = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let mut cfg = load_byod_config_in_db(db)?;
            cfg.enabled = enabled;
            if let Some(p) = prefer_opt {
                cfg.prefer_byod = p;
            }
            if clear_dir {
                cfg.external_dir = None;
            } else if validated_dir.is_some() {
                cfg.external_dir = validated_dir;
            }
            cfg.updated_at = now_iso();
            save_byod_config_in_db(db, &cfg)?;
            build_byod_snapshot_for_db(db, Some(&data_dir))
        })
        .await?;
    Ok(Json(payload))
}

#[derive(Deserialize)]
pub(super) struct ImportByodCsvReq {
    pub symbol: String,
    #[serde(default)]
    pub name: String,
    pub csv_text: String,
}

/// `POST /api/v2/data-hub/byod/import-csv`：解析并保存用户导入的标准日线 CSV 至 `data_dir/byod/`，自动开启 BYOD。
pub(super) async fn post_import_byod_csv(
    State(state): State<AppState>,
    Json(req): Json<ImportByodCsvReq>,
) -> Result<Json<Value>, AppError> {
    let item = crate::byod_data::import_byod_csv_to_data_dir(
        &state.config.data_dir,
        &req.symbol,
        &req.name,
        &req.csv_text,
    )?;
    let data_dir = state.config.data_dir.clone();
    let snap = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let mut cfg = load_byod_config_in_db(db)?;
            cfg.enabled = true;
            cfg.updated_at = now_iso();
            save_byod_config_in_db(db, &cfg)?;
            build_byod_snapshot_for_db(db, Some(&data_dir))
        })
        .await?;
    Ok(Json(json!({
        "ok": true,
        "imported": item,
        "byod": snap
    })))
}

/// `DELETE /api/v2/data-hub/byod/{symbol}`：删除 `data_dir/byod/` 下指定标的的已导入 CSV。
pub(super) async fn delete_data_hub_byod_symbol(
    State(state): State<AppState>,
    Path(symbol): Path<String>,
) -> Result<Json<Value>, AppError> {
    let removed =
        crate::byod_data::delete_byod_symbol_from_data_dir(&state.config.data_dir, &symbol)?;
    let data_dir = state.config.data_dir.clone();
    let snap = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            build_byod_snapshot_for_db(db, Some(&data_dir))
        })
        .await?;
    Ok(Json(json!({
        "ok": true,
        "removed": removed,
        "byod": snap
    })))
}

/// `DELETE /api/v2/data-hub/byod`：停用并清除外部 BYOD 目录挂载（保留用户已显式导入本机的数据文件或按需停用）。
pub(super) async fn delete_clear_byod_mount(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    let data_dir = state.config.data_dir.clone();
    let snap = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let mut cfg = load_byod_config_in_db(db)?;
            cfg.enabled = false;
            cfg.external_dir = None;
            cfg.prefer_byod = false;
            cfg.updated_at = now_iso();
            save_byod_config_in_db(db, &cfg)?;
            build_byod_snapshot_for_db(db, Some(&data_dir))
        })
        .await?;
    Ok(Json(json!({
        "ok": true,
        "byod": snap
    })))
}
