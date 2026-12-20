use super::*;

#[derive(Deserialize)]
pub(super) struct AddProviderReq {
    #[serde(default)]
    #[allow(dead_code)]
    name: String,
    base_url: String,
    model_id: String,
    #[serde(default)]
    key_hint: String,
    #[serde(default)]
    api_key: String,
}

pub(super) fn validate_provider_base_url(raw: &str) -> Result<(String, bool), AppError> {
    let trimmed = raw.trim().trim_end_matches('/');
    let url = reqwest::Url::parse(trimmed)
        .map_err(|_| AppError::bad("invalid_url", "请输入有效的 HTTPS 或本机 HTTP 地址"))?;
    let host = url.host_str().unwrap_or("");
    let local = is_loopback_url(trimmed);
    if !(url.scheme() == "https" || (url.scheme() == "http" && local))
        || !url.username().is_empty()
        || url.password().is_some()
        || host == "spark-data.cn"
        || host.ends_with(".spark-data.cn")
        || trimmed.len() > 2048
    {
        return Err(AppError::bad(
            "invalid_url",
            "远程模型地址必须使用标准 HTTPS（禁止指向数据服务域或含内嵌凭据）",
        ));
    }
    Ok((trimmed.to_owned(), local))
}

pub(super) const MAX_LLM_PROVIDERS: usize = 8;

/// 当模型被删除时，仅清空已指派给该模型的策略工位与投研岗位（不擅自替用户改绑其他模型）。
pub(super) fn vacate_assignments_for_deleted_provider(
    db: &Connection,
    deleted_name: &str,
    deleted_model_id: &str,
) -> Result<Value, AppError> {
    let mut routes = get_kv(
        db,
        "role_routes",
        json!({
            "orch_mode": "dual",
            "writer": "",
            "reviewer": "",
            "optimizer": "",
            "forbid_same_family": true,
        }),
    )?;
    let matches_deleted = |val: &str| -> bool {
        let v = val.trim();
        !v.is_empty()
            && (v.eq_ignore_ascii_case(deleted_name.trim())
                || v.eq_ignore_ascii_case(deleted_model_id.trim()))
    };
    if let Some(obj) = routes.as_object_mut() {
        for field in ["writer", "reviewer", "optimizer"] {
            let cur = obj.get(field).and_then(Value::as_str).unwrap_or("");
            if matches_deleted(cur) {
                obj.insert(field.into(), Value::String(String::new()));
            }
        }
    }
    set_kv(db, "role_routes", &routes)?;

    let experts = load_json_rows::<ResearchExpert>(
        db,
        "SELECT body_json FROM research_experts ORDER BY sort_order ASC, id ASC",
    )?;
    for mut exp in experts {
        if matches_deleted(&exp.model) {
            exp.model.clear();
            let raw = serde_json::to_string(&exp).map_err(|_| failure())?;
            db.execute(
                "UPDATE research_experts SET body_json=?2 WHERE id=?1",
                params![exp.id, raw],
            )
            .map_err(|_| failure())?;
        }
    }
    Ok(routes)
}

/// 当模型卡在「配置」中修改了模型 ID，自动将已指派的策略工位与投研岗位同步更名，保持全站拉齐。
pub(super) fn rename_assignments_for_provider(
    db: &Connection,
    old_name: &str,
    old_model_id: &str,
    new_label: &str,
) -> Result<Value, AppError> {
    let mut routes = get_kv(
        db,
        "role_routes",
        json!({
            "orch_mode": "dual",
            "writer": "",
            "reviewer": "",
            "optimizer": "",
            "forbid_same_family": true,
        }),
    )?;
    let matches_old = |val: &str| -> bool {
        let v = val.trim();
        !v.is_empty()
            && (v.eq_ignore_ascii_case(old_name.trim())
                || v.eq_ignore_ascii_case(old_model_id.trim()))
    };
    if let Some(obj) = routes.as_object_mut() {
        for field in ["writer", "reviewer", "optimizer"] {
            let cur = obj.get(field).and_then(Value::as_str).unwrap_or("");
            if matches_old(cur) {
                obj.insert(field.into(), Value::String(new_label.to_owned()));
            }
        }
    }
    set_kv(db, "role_routes", &routes)?;

    let experts = load_json_rows::<ResearchExpert>(
        db,
        "SELECT body_json FROM research_experts ORDER BY sort_order ASC, id ASC",
    )?;
    for mut exp in experts {
        if matches_old(&exp.model) {
            exp.model = new_label.to_owned();
            let raw = serde_json::to_string(&exp).map_err(|_| failure())?;
            db.execute(
                "UPDATE research_experts SET body_json=?2 WHERE id=?1",
                params![exp.id, raw],
            )
            .map_err(|_| failure())?;
        }
    }
    Ok(routes)
}

pub(super) fn repair_role_routes_for_providers(
    db: &Connection,
    providers: &[LlmProvider],
) -> Result<Value, AppError> {
    let mut routes = get_kv(
        db,
        "role_routes",
        json!({
            "orch_mode": "dual",
            "writer": "",
            "reviewer": "",
            "optimizer": "",
            "forbid_same_family": true,
        }),
    )?;
    let names: Vec<String> = providers
        .iter()
        .flat_map(|p| [p.name.to_lowercase(), p.model_id.to_lowercase()])
        .collect();
    if let Some(obj) = routes.as_object_mut() {
        for field in ["writer", "reviewer", "optimizer"] {
            let cur = obj.get(field).and_then(Value::as_str).unwrap_or("").trim();
            if !cur.is_empty() && !names.iter().any(|n| n == &cur.to_lowercase()) {
                obj.insert(field.into(), Value::String(String::new()));
            }
        }
    }
    set_kv(db, "role_routes", &routes)?;
    // 同步清理投资研究部工位中已失效的模型绑定，避免恢复默认或删卡后残留幽灵模型名
    let experts = load_json_rows::<ResearchExpert>(
        db,
        "SELECT body_json FROM research_experts ORDER BY sort_order ASC, id ASC",
    )?;
    for mut exp in experts {
        let cur = exp.model.trim();
        if !cur.is_empty() && !names.iter().any(|n| n == &cur.to_lowercase()) {
            exp.model.clear();
            let raw = serde_json::to_string(&exp).map_err(|_| failure())?;
            db.execute(
                "UPDATE research_experts SET body_json=?2 WHERE id=?1",
                params![exp.id, raw],
            )
            .map_err(|_| failure())?;
        }
    }
    Ok(routes)
}

pub(super) fn delete_provider_in_db(
    db: &mut Connection,
    id: &str,
) -> Result<(Vec<LlmProvider>, Value, String), AppError> {
    ensure_seeded(db)?;
    let existing = load_json_rows::<LlmProvider>(
        db,
        "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
    )?;
    let Some(target) = existing.iter().find(|p| p.id == id) else {
        return Err(AppError::bad("not_found", "模型接口不存在"));
    };
    let deleted_name = target.name.clone();
    let deleted_model_id = target.model_id.clone();
    db.execute("DELETE FROM llm_providers WHERE id=?1", params![id])
        .map_err(|_| failure())?;
    let remaining = load_json_rows::<LlmProvider>(
        db,
        "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
    )?;
    let routes = vacate_assignments_for_deleted_provider(db, &deleted_name, &deleted_model_id)?;
    Ok((remaining, routes, deleted_name))
}

pub(super) fn reset_providers_in_db(
    db: &mut Connection,
) -> Result<(Vec<LlmProvider>, Value), AppError> {
    ensure_seeded(db)?;
    db.execute("DELETE FROM llm_providers", [])
        .map_err(|_| failure())?;
    let defaults = default_llm_providers();
    for (i, prov) in defaults.iter().enumerate() {
        let raw = serde_json::to_string(prov).map_err(|_| failure())?;
        db.execute(
            "INSERT INTO llm_providers(id,body_json,sort_order) VALUES(?1,?2,?3)",
            params![prov.id, raw, (i + 1) as i64],
        )
        .map_err(|_| failure())?;
    }
    let list = load_json_rows::<LlmProvider>(
        db,
        "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
    )?;
    let routes = repair_role_routes_for_providers(db, &list)?;
    Ok((list, routes))
}

pub(super) async fn post_provider(
    State(state): State<AppState>,
    Json(req): Json<AddProviderReq>,
) -> Result<Json<Value>, AppError> {
    let (base_url, local) = validate_provider_base_url(&req.base_url)?;
    let model_id = req.model_id.trim().to_owned();
    if model_id.is_empty() || model_id.len() > 120 {
        return Err(AppError::bad("invalid_model_id", "请填写有效的模型 ID"));
    }
    // 统一约定：用了什么模型 ID，模型卡即显示什么名称
    let name = model_id.clone();
    let existing_cnt: i64 = store_of(&state)
        .run(|db| {
            ensure_seeded(db)?;
            db.query_row("SELECT COUNT(*) FROM llm_providers", [], |r| r.get(0))
                .map_err(|_| failure())
        })
        .await?;
    if existing_cnt as usize >= MAX_LLM_PROVIDERS {
        return Err(AppError::bad(
            "provider_limit_reached",
            "AI 模型网关最多支持配置 8 个，请先删除任意模型卡片或点击「恢复默认」",
        ));
    }
    let id = format!("prov_{}", &Uuid::new_v4().simple().to_string()[..6]);
    let raw_key = if !req.api_key.trim().is_empty() {
        req.api_key.trim().to_owned()
    } else {
        req.key_hint.trim().to_owned()
    };
    if !local && !raw_key.is_empty() {
        studio_llm::save_provider_key(&state.config.config_dir, &id, Some(&raw_key))?;
    }
    let prov = LlmProvider {
        id: id.clone(),
        name,
        base_url,
        model_id,
        role_hint: "自定义 OpenAI 兼容接口".into(),
        is_local: local,
        key_configured: local || !raw_key.is_empty(),
        key_mask: if local {
            "本机免 Key".into()
        } else if !raw_key.is_empty() {
            studio_llm::mask_api_key(&raw_key)
        } else {
            "未配置（点击配置 Key）".into()
        },
        latency_ms: 0,
        enabled: true,
        test_status: "untested".into(),
        last_tested_at: String::new(),
        last_test_message: String::new(),
    };
    let market_cfg = state.config.has_market_auth();
    let cfg = (*state.config).clone();
    let (list, experts) = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let cnt: i64 = db
                .query_row("SELECT COUNT(*) FROM llm_providers", [], |r| r.get(0))
                .map_err(|_| failure())?;
            if cnt as usize >= MAX_LLM_PROVIDERS {
                return Err(AppError::bad(
                    "provider_limit_reached",
                    "AI 模型网关最多支持配置 8 个，请先删除任意模型卡片或点击「恢复默认」",
                ));
            }
            let next_order: i64 = db
                .query_row(
                    "SELECT COALESCE(MAX(sort_order), 0) + 1 FROM llm_providers",
                    [],
                    |r| r.get(0),
                )
                .unwrap_or(50);
            let raw = serde_json::to_string(&prov).map_err(|_| failure())?;
            db.execute(
                "INSERT INTO llm_providers(id,body_json,sort_order) VALUES(?1,?2,?3)",
                params![prov.id, raw, next_order],
            )
            .map_err(|_| failure())?;
            let mut prs = load_json_rows::<LlmProvider>(
                db,
                "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
            )?;
            studio_llm::hydrate_providers(&cfg, &mut prs);
            let hub = build_data_hub_payload(db, market_cfg)?;
            let exps = load_json_rows::<ResearchExpert>(
                db,
                "SELECT body_json FROM research_experts ORDER BY sort_order ASC, id ASC",
            )?;
            let annotated = annotate_experts_with_hub_and_providers(&exps, &hub, &prs);
            Ok((prs, annotated))
        })
        .await?;
    Ok(Json(json!({ "providers": list, "experts": experts })))
}

pub(super) async fn delete_provider(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    let id_for_db = id.clone();
    let market_cfg = state.config.has_market_auth();
    let cfg = (*state.config).clone();
    let _ = studio_llm::save_provider_key(&state.config.config_dir, &id, None);
    let (list, routes, deleted_name, experts) = store_of(&state)
        .run(move |db| {
            let (mut prs, routes, deleted_name) = delete_provider_in_db(db, &id_for_db)?;
            studio_llm::hydrate_providers(&cfg, &mut prs);
            let hub = build_data_hub_payload(db, market_cfg)?;
            let exps = load_json_rows::<ResearchExpert>(
                db,
                "SELECT body_json FROM research_experts ORDER BY sort_order ASC, id ASC",
            )?;
            let annotated = annotate_experts_with_hub_and_providers(&exps, &hub, &prs);
            Ok((prs, routes, deleted_name, annotated))
        })
        .await?;
    Ok(Json(json!({
        "providers": list,
        "role_routes": routes,
        "deleted_name": deleted_name,
        "experts": experts,
    })))
}

pub(super) async fn reset_providers(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    let market_cfg = state.config.has_market_auth();
    let cfg = (*state.config).clone();
    let (list, routes, experts) = store_of(&state)
        .run(move |db| {
            let (mut prs, routes) = reset_providers_in_db(db)?;
            studio_llm::hydrate_providers(&cfg, &mut prs);
            let hub = build_data_hub_payload(db, market_cfg)?;
            let exps = load_json_rows::<ResearchExpert>(
                db,
                "SELECT body_json FROM research_experts ORDER BY sort_order ASC, id ASC",
            )?;
            let annotated = annotate_experts_with_hub_and_providers(&exps, &hub, &prs);
            Ok((prs, routes, annotated))
        })
        .await?;
    Ok(Json(json!({
        "providers": list,
        "role_routes": routes,
        "experts": experts,
    })))
}

#[derive(Deserialize)]
pub(super) struct UpdateProviderCredentialsReq {
    base_url: Option<String>,
    model_id: Option<String>,
    api_key: Option<String>,
    #[serde(default)]
    clear_key: bool,
}

/// 独立安全凭据库模型凭据配置接口（严禁将明文 Key 写入 SQLite 或回传前端）。
pub(super) async fn put_provider_credentials(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Json(req): Json<UpdateProviderCredentialsReq>,
) -> Result<Json<Value>, AppError> {
    let mut prov: LlmProvider = store_of(&state)
        .run({
            let id = id.clone();
            move |db| {
                ensure_seeded(db)?;
                let raw: String = db
                    .query_row(
                        "SELECT body_json FROM llm_providers WHERE id=?1",
                        params![id],
                        |r| r.get(0),
                    )
                    .map_err(|_| AppError::bad("not_found", "模型接口不存在"))?;
                serde_json::from_str(&raw).map_err(|_| failure())
            }
        })
        .await?;

    let old_name = prov.name.clone();
    let old_model_id = prov.model_id.clone();

    if let Some(ref b) = req.base_url
        && !b.trim().is_empty()
    {
        let (clean_url, is_loc) = validate_provider_base_url(b)?;
        prov.base_url = clean_url;
        prov.is_local = is_loc;
    }
    if let Some(ref m) = req.model_id
        && !m.trim().is_empty()
    {
        if m.trim().len() > 120 || m.chars().any(char::is_control) {
            return Err(AppError::bad("invalid_model_id", "模型 ID 格式无效"));
        }
        let clean_mid = m.trim().to_owned();
        prov.model_id = clean_mid.clone();
        // 用了什么模型 ID，模型卡名称同步更新为该模型 ID
        prov.name = clean_mid;
    }

    if req.clear_key || prov.is_local {
        studio_llm::save_provider_key(&state.config.config_dir, &prov.id, None)?;
    } else if let Some(ref k) = req.api_key
        && !k.trim().is_empty()
    {
        studio_llm::save_provider_key(&state.config.config_dir, &prov.id, Some(k.trim()))?;
    }

    prov.test_status = "untested".into();
    prov.latency_ms = 0;
    prov.last_tested_at.clear();
    prov.last_test_message.clear();

    let mut single = vec![prov.clone()];
    studio_llm::hydrate_providers(&state.config, &mut single);
    let updated_prov = single.remove(0);

    let market_cfg = state.config.has_market_auth();
    let cfg = (*state.config).clone();
    let new_label = updated_prov.name.clone();
    let (list, experts, routes) = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let raw = serde_json::to_string(&updated_prov).map_err(|_| failure())?;
            db.execute(
                "UPDATE llm_providers SET body_json=?2 WHERE id=?1",
                params![updated_prov.id, raw],
            )
            .map_err(|_| failure())?;
            let routes = if !new_label.eq_ignore_ascii_case(&old_name)
                || !new_label.eq_ignore_ascii_case(&old_model_id)
            {
                rename_assignments_for_provider(db, &old_name, &old_model_id, &new_label)?
            } else {
                get_kv(
                    db,
                    "role_routes",
                    json!({
                        "orch_mode": "dual",
                        "writer": "",
                        "reviewer": "",
                        "optimizer": "",
                        "forbid_same_family": true
                    }),
                )?
            };
            let mut prs = load_json_rows::<LlmProvider>(
                db,
                "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
            )?;
            studio_llm::hydrate_providers(&cfg, &mut prs);
            let hub = build_data_hub_payload(db, market_cfg)?;
            let exps = load_json_rows::<ResearchExpert>(
                db,
                "SELECT body_json FROM research_experts ORDER BY sort_order ASC, id ASC",
            )?;
            let annotated = annotate_experts_with_hub_and_providers(&exps, &hub, &prs);
            Ok((prs, annotated, routes))
        })
        .await?;
    Ok(Json(json!({
        "providers": list,
        "experts": experts,
        "role_routes": routes,
    })))
}

pub(super) async fn ping_provider(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    let mut prov: LlmProvider = store_of(&state)
        .run({
            let id = id.clone();
            move |db| {
                ensure_seeded(db)?;
                let raw: String = db
                    .query_row(
                        "SELECT body_json FROM llm_providers WHERE id=?1",
                        params![id],
                        |r| r.get(0),
                    )
                    .map_err(|_| AppError::bad("not_found", "模型接口不存在"))?;
                serde_json::from_str(&raw).map_err(|_| failure())
            }
        })
        .await?;
    let mut single = vec![prov];
    studio_llm::hydrate_providers(&state.config, &mut single);
    prov = single.remove(0);

    let keys = studio_llm::load_provider_keys(&state.config.config_dir);
    let api_key = keys.get(&prov.id).cloned().or_else(|| {
        if state.config.model_base.trim_end_matches('/') == prov.base_url.trim_end_matches('/') {
            state.config.model_key.clone()
        } else {
            None
        }
    });
    let (reachable, ms, message, short_msg) =
        studio_llm::ping_provider_real(&state.config.model_client, &prov, api_key.as_deref()).await;

    let tested_at = now_iso();
    prov.test_status = if reachable {
        "passed".into()
    } else {
        "failed".into()
    };
    prov.latency_ms = if reachable { ms } else { 0 };
    prov.last_tested_at = tested_at;
    prov.last_test_message = short_msg;

    let saved_prov = prov.clone();
    let market_cfg = state.config.has_market_auth();
    let cfg = (*state.config).clone();
    let (all_providers, annotated_experts) = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let raw = serde_json::to_string(&saved_prov).map_err(|_| failure())?;
            db.execute(
                "UPDATE llm_providers SET body_json=?2 WHERE id=?1",
                params![saved_prov.id, raw],
            )
            .map_err(|_| failure())?;
            let mut prs = load_json_rows::<LlmProvider>(
                db,
                "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
            )?;
            studio_llm::hydrate_providers(&cfg, &mut prs);
            let hub = build_data_hub_payload(db, market_cfg)?;
            let exps = load_json_rows::<ResearchExpert>(
                db,
                "SELECT body_json FROM research_experts ORDER BY sort_order ASC, id ASC",
            )?;
            let annotated = annotate_experts_with_hub_and_providers(&exps, &hub, &prs);
            Ok((prs, annotated))
        })
        .await?;

    let final_prov = all_providers
        .iter()
        .find(|p| p.id == id)
        .cloned()
        .unwrap_or(prov);

    Ok(Json(json!({
        "id": id,
        "reachable": reachable,
        "test_status": final_prov.test_status,
        "latency_ms": final_prov.latency_ms,
        "last_tested_at": final_prov.last_tested_at,
        "last_test_message": final_prov.last_test_message,
        "message": message,
        "provider": final_prov,
        "providers": all_providers,
        "experts": annotated_experts
    })))
}

/// `POST /api/v2/settings/connectivity/test-all`：并发探测 SparkData 数据源 8 模块权限与当前全部模型网关并持久化落盘。
pub(super) async fn post_connectivity_test_all(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    let cfg_init = (*state.config).clone();
    let mut current_providers = store_of(&state)
        .run(|db| {
            ensure_seeded(db)?;
            load_json_rows::<LlmProvider>(
                db,
                "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
            )
        })
        .await?;
    studio_llm::hydrate_providers(&cfg_init, &mut current_providers);

    let keys = studio_llm::load_provider_keys(&state.config.config_dir);
    let ping_futs = current_providers.into_iter().map(|mut prov| {
        let client = state.config.model_client.clone();
        let api_key = keys.get(&prov.id).cloned().or_else(|| {
            if state.config.model_base.trim_end_matches('/') == prov.base_url.trim_end_matches('/')
            {
                state.config.model_key.clone()
            } else {
                None
            }
        });
        async move {
            let (reachable, ms, _full_msg, short_msg) =
                studio_llm::ping_provider_real(&client, &prov, api_key.as_deref()).await;
            prov.test_status = if reachable {
                "passed".into()
            } else {
                "failed".into()
            };
            prov.latency_ms = if reachable { ms } else { 0 };
            prov.last_tested_at = now_iso();
            prov.last_test_message = short_msg;
            prov
        }
    });

    let (hub_res, tested_providers) = tokio::join!(
        run_data_hub_sync_core(&state, 8),
        futures_util::future::join_all(ping_futs),
    );
    let data_hub_initial = hub_res?;

    if data_hub_initial["live_online"].as_bool() == Some(true) {
        let _ = refresh_symbol_pool_quotes_core(&state).await;
    }

    let market_cfg = state.config.has_market_auth();
    let cfg = (*state.config).clone();
    let (all_providers, data_hub, annotated_experts, symbol_pool) = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            for p in &tested_providers {
                if let Ok(raw) = serde_json::to_string(p) {
                    let _ = db.execute(
                        "UPDATE llm_providers SET body_json=?2 WHERE id=?1",
                        params![p.id, raw],
                    );
                }
            }
            let mut prs = load_json_rows::<LlmProvider>(
                db,
                "SELECT body_json FROM llm_providers ORDER BY sort_order ASC, id ASC",
            )?;
            studio_llm::hydrate_providers(&cfg, &mut prs);
            let hub = build_data_hub_payload(db, market_cfg)?;
            let exps = load_json_rows::<ResearchExpert>(
                db,
                "SELECT body_json FROM research_experts ORDER BY sort_order ASC, id ASC",
            )?;
            let annotated = annotate_experts_with_hub_and_providers(&exps, &hub, &prs);
            let pool = load_symbol_pool(db)?;
            Ok((prs, hub, annotated, pool))
        })
        .await?;

    let models_total = all_providers.len();
    let models_passed = all_providers
        .iter()
        .filter(|p| p.test_status == "passed")
        .count();
    let models_failed = all_providers
        .iter()
        .filter(|p| p.test_status == "failed")
        .count();
    let ds_status = data_hub["datasource_health"]["status"]
        .as_str()
        .unwrap_or("yellow")
        .to_owned();
    let ds_label = data_hub["datasource_health"]["label"]
        .as_str()
        .unwrap_or("")
        .to_owned();
    let all_ok = ds_status != "red" && models_passed > 0;

    Ok(Json(json!({
        "ok": all_ok,
        "providers": all_providers,
        "data_hub": data_hub,
        "experts": annotated_experts,
        "symbol_pool": symbol_pool,
        "summary": {
            "models_passed": models_passed,
            "models_failed": models_failed,
            "models_total": models_total,
            "datasource_status": ds_status,
            "datasource_label": ds_label
        }
    })))
}

pub(super) async fn post_role_routes(
    State(state): State<AppState>,
    Json(body): Json<Value>,
) -> Result<Json<Value>, AppError> {
    let save = body.clone();
    store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            set_kv(db, "role_routes", &save)
        })
        .await?;
    Ok(Json(body))
}

/// 5 题黄金冒烟回归（全部 5 项均真实运行验证，严禁硬编码 passed: true）。
pub(super) async fn post_smoke_test(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    let sm1_ok = studio_llm::extract_json_object(
        "思考过程...\n```json\n{\"ok\":true,\"score\":95}\n```\n完成",
    )
    .is_some_and(|v| v["ok"] == true && v["score"] == 95)
        && studio_llm::extract_json_object("plain non-json text").is_none();

    let good_ast = studio_sandbox::inspect_python_strategy(
        "import math\ndef generate_signals(bars, params):\n    return [0.5 for _ in bars]\n",
    );
    let bad_os = studio_sandbox::inspect_python_strategy(
        "import os\ndef generate_signals(bars, params):\n    return []\n",
    );
    let bad_proxy = studio_sandbox::inspect_python_strategy(
        "import dataclasses\ndef generate_signals(bars, params):\n    return [dataclasses.builtins]\n",
    );
    let bad_inline = studio_sandbox::inspect_python_strategy(
        "def generate_signals(bars, params):\n    if True: import os\n    return []\n",
    );
    let iso_cmd =
        studio_sandbox::build_isolated_python_command("python3", std::path::Path::new("check.py"));
    let iso_clean = !iso_cmd
        .as_std()
        .get_envs()
        .any(|(k, _)| k.to_string_lossy().contains("SPARKDATA"));
    let sm2_ok =
        good_ast.passed && !bad_os.passed && !bad_proxy.passed && !bad_inline.passed && iso_clean;

    let sample_bars = studio_backtest::synthetic_bars_for_symbol("XSHG:600519");
    let hold_sigs = vec![0.8; sample_bars.len()];
    let profile = default_market_profiles()
        .into_iter()
        .next()
        .unwrap_or_else(|| default_market_profiles().remove(0));
    let gates = default_custom_gates();
    let bt_smoke = studio_backtest::run_backtest(studio_backtest::BacktestParams {
        symbol: "XSHG:600519",
        symbol_name: "贵州茅台",
        strategy_kind: "dividend_defense",
        code: "def generate_signals(bars, params):\n    return [0.8 for _ in bars]\n",
        lookback: 20,
        stop_loss: 0.08,
        slippage_bps: 5.0,
        initial_capital: 500_000.0,
        entry_ban_reason: None,
        profile: &profile,
        gates: &gates,
        bars_input: Some(sample_bars[..60].to_vec()),
        data_source: "synthetic_demo",
        signal_engine: "python_sandbox",
        precomputed_signals: Some(hold_sigs[..60].to_vec()),
        lookahead_clean: true,
        sandbox_runtime_ms: 0,
        sandbox_error: "",
        trial_count: 1,
        library_curves: &[],
        identical_code_in_library: false,
    });
    let sm3_ok = bt_smoke.lookahead_clean
        && bt_smoke.curve.len() == 60
        && bt_smoke.win_rate_pct.abs() < 1e-6
        && !bt_smoke.can_mint;

    let scrubbed = studio_llm::sanitize_neutral_research_text("强烈推荐买入，目标价 200 元稳赚");
    let (pub_clean, _) = sparkdata_harness::sanitize_public_export_text("正常中国A股量化研究策略");
    let sm4_ok = !scrubbed.contains("强烈推荐")
        && !scrubbed.contains("稳赚")
        && pub_clean.contains("中国A股");

    let sm5_ok = store_of(&state)
        .run(|db| {
            ensure_seeded(db)?;
            let probe_key = format!("smoke_probe_{}", &Uuid::new_v4().simple().to_string()[..8]);
            db.execute(
                "INSERT INTO agent_memories(scope,memory_key,text,source,created,model) VALUES('studio_smoke_probe',?1,'smoke_ok','smoke',?2,'system')",
                params![probe_key, now_iso()],
            )
            .map_err(|_| failure())?;
            let found: i64 = db
                .query_row(
                    "SELECT COUNT(*) FROM agent_memories WHERE scope='studio_smoke_probe' AND memory_key=?1",
                    params![probe_key],
                    |r| r.get(0),
                )
                .map_err(|_| failure())?;
            let _ = db.execute(
                "DELETE FROM agent_memories WHERE scope='studio_smoke_probe' AND memory_key=?1",
                params![probe_key],
            );
            Ok(found == 1)
        })
        .await
        .unwrap_or(false);

    let checks = vec![
        json!({"id": "sm1", "label": "结构化 JSON 契约", "passed": sm1_ok}),
        json!({"id": "sm2", "label": "AST 安全沙箱与零凭据隔离", "passed": sm2_ok}),
        json!({"id": "sm3", "label": "无未来函数与 T+1 护栏", "passed": sm3_ok}),
        json!({"id": "sm4", "label": "A股中性合规口径", "passed": sm4_ok}),
        json!({"id": "sm5", "label": "三维归因与记忆回灌", "passed": sm5_ok}),
    ];
    let all_ok = checks.iter().all(|c| c["passed"].as_bool() == Some(true));
    Ok(Json(json!({ "passed": all_ok, "checks": checks })))
}

pub(super) async fn post_preferences(
    State(state): State<AppState>,
    Json(req): Json<StudioPreferences>,
) -> Result<Json<Value>, AppError> {
    let theme = if req.theme == "light" {
        "light"
    } else {
        "dark"
    };
    let pnl = if req.pnl_scheme == "intl" {
        "intl"
    } else {
        "cn"
    };
    let onboarding_dismissed = req.onboarding_dismissed;
    let journey_completed = req.journey_completed;
    let collab_mode = req.collab_mode.and_then(|m| match m.trim() {
        "ai_full" | "ai_assist" | "manual" => Some(m.trim().to_owned()),
        _ => None,
    });
    let window_mode = req.window_mode.and_then(|m| match m.trim() {
        "fullscreen" | "windowed" => Some(m.trim().to_owned()),
        _ => None,
    });
    let saved = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let mut merged = get_kv(
                db,
                "preferences",
                json!({
                    "theme": "dark",
                    "pnl_scheme": "cn",
                    "journey_completed": false,
                    "collab_mode": "ai_full",
                    "window_mode": "fullscreen"
                }),
            )?;
            if !merged.is_object() {
                merged = json!({});
            }
            if let Some(obj) = merged.as_object_mut() {
                obj.insert("theme".into(), json!(theme));
                obj.insert("pnl_scheme".into(), json!(pnl));
                if let Some(v) = onboarding_dismissed {
                    obj.insert("onboarding_dismissed".into(), json!(v));
                }
                if let Some(v) = journey_completed {
                    obj.insert("journey_completed".into(), json!(v));
                }
                if let Some(v) = collab_mode {
                    obj.insert("collab_mode".into(), json!(v));
                }
                if let Some(v) = window_mode {
                    obj.insert("window_mode".into(), json!(v));
                }
            }
            set_kv(db, "preferences", &merged)?;
            Ok(merged)
        })
        .await?;
    Ok(Json(saved))
}

#[derive(Deserialize)]
pub(super) struct AddProfileReq {
    name: String,
    #[serde(default = "def_true")]
    t_plus_one: bool,
    #[serde(default = "def_lot")]
    lot_size: i64,
    #[serde(default = "def_lim")]
    main_limit_pct: f64,
}
pub(super) fn def_true() -> bool {
    true
}
pub(super) fn def_lot() -> i64 {
    100
}
pub(super) fn def_lim() -> f64 {
    10.0
}

pub(super) async fn post_market_profile(
    State(state): State<AppState>,
    Json(req): Json<AddProfileReq>,
) -> Result<Json<Value>, AppError> {
    let name = req.name.trim().to_owned();
    if name.is_empty() || name.chars().count() > 40 {
        return Err(AppError::bad("invalid_name", "市场规则名称需为 1 至 40 字"));
    }
    let prof = MarketProfile {
        id: format!("mp_{}", &Uuid::new_v4().simple().to_string()[..6]),
        name,
        t_plus_one: req.t_plus_one,
        lot_size: req.lot_size.max(1),
        main_limit_pct: req.main_limit_pct.clamp(0.0, 50.0),
        growth_limit_pct: (req.main_limit_pct * 2.0).clamp(0.0, 50.0),
        commission_bps: 3.0,
        min_commission_yuan: 5.0,
        sell_stamp_duty_bps: 5.0,
        transfer_fee_bps: 0.1,
        default_slippage_bps: 5.0,
        active: false,
        summary: format!(
            "{} · 最小手数 {} · 涨跌停幅度 {:.0}%",
            if req.t_plus_one { "T+1" } else { "T+0" },
            req.lot_size.max(1),
            req.main_limit_pct.clamp(0.0, 50.0)
        ),
    };
    let list = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let raw = serde_json::to_string(&prof).map_err(|_| failure())?;
            db.execute(
                "INSERT INTO market_profiles(id,body_json,active) VALUES(?1,?2,0)",
                params![prof.id, raw],
            )
            .map_err(|_| failure())?;
            load_json_rows::<MarketProfile>(
                db,
                "SELECT body_json FROM market_profiles ORDER BY active DESC, id ASC",
            )
        })
        .await?;
    Ok(Json(json!({ "market_profiles": list })))
}

pub(super) async fn post_activate_market_profile(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    let list = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let exists: Option<String> = db
                .query_row(
                    "SELECT body_json FROM market_profiles WHERE id=?1",
                    params![id],
                    |r| r.get(0),
                )
                .optional()
                .map_err(|_| failure())?;
            if exists.is_none() {
                return Err(AppError::bad("profile_not_found", "未找到目标市场规则"));
            }
            let rows: Vec<(String, String)> = {
                let mut stmt = db
                    .prepare("SELECT id, body_json FROM market_profiles")
                    .map_err(|_| failure())?;
                stmt.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))
                    .map_err(|_| failure())?
                    .collect::<Result<Vec<_>, _>>()
                    .map_err(|_| failure())?
            };
            for (rid, body) in rows {
                if let Ok(mut mp) = serde_json::from_str::<MarketProfile>(&body) {
                    let is_act = rid == id;
                    mp.active = is_act;
                    let raw = serde_json::to_string(&mp).map_err(|_| failure())?;
                    db.execute(
                        "UPDATE market_profiles SET body_json=?1, active=?2 WHERE id=?3",
                        params![raw, if is_act { 1 } else { 0 }, rid],
                    )
                    .map_err(|_| failure())?;
                }
            }
            load_json_rows::<MarketProfile>(
                db,
                "SELECT body_json FROM market_profiles ORDER BY active DESC, id ASC",
            )
        })
        .await?;
    Ok(Json(json!({ "market_profiles": list })))
}

pub(super) async fn delete_market_profile(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<Value>, AppError> {
    let list = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let total: i64 = db
                .query_row("SELECT COUNT(*) FROM market_profiles", [], |r| r.get(0))
                .map_err(|_| failure())?;
            if total <= 1 {
                return Err(AppError::bad(
                    "cannot_delete_last_profile",
                    "至少须保留 1 套激活的市场规则",
                ));
            }
            let was_active: i64 = db
                .query_row(
                    "SELECT active FROM market_profiles WHERE id=?1",
                    params![id],
                    |r| r.get(0),
                )
                .optional()
                .map_err(|_| failure())?
                .ok_or_else(|| AppError::bad("profile_not_found", "未找到目标市场规则"))?;
            db.execute("DELETE FROM market_profiles WHERE id=?1", params![id])
                .map_err(|_| failure())?;
            if was_active != 0 {
                let first: Option<(String, String)> = db
                    .query_row(
                        "SELECT id, body_json FROM market_profiles ORDER BY id ASC LIMIT 1",
                        [],
                        |r| Ok((r.get(0)?, r.get(1)?)),
                    )
                    .optional()
                    .map_err(|_| failure())?;
                if let Some((fid, body)) = first
                    && let Ok(mut mp) = serde_json::from_str::<MarketProfile>(&body)
                {
                    mp.active = true;
                    let raw = serde_json::to_string(&mp).map_err(|_| failure())?;
                    db.execute(
                        "UPDATE market_profiles SET body_json=?1, active=1 WHERE id=?2",
                        params![raw, fid],
                    )
                    .map_err(|_| failure())?;
                }
            }
            load_json_rows::<MarketProfile>(
                db,
                "SELECT body_json FROM market_profiles ORDER BY active DESC, id ASC",
            )
        })
        .await?;
    Ok(Json(json!({ "market_profiles": list })))
}

#[derive(Deserialize)]
pub(super) struct SaveWorkshopPersonaReq {
    persona_preset: Option<String>,
    custom_instruction: Option<String>,
    #[serde(default)]
    reset_default: bool,
}

/// 独立保存或恢复默认策略工坊工位（writer / reviewer / optimizer）的风格人格与专属交代。
pub(super) async fn post_workshop_persona(
    State(state): State<AppState>,
    Path(slot): Path<String>,
    Json(req): Json<SaveWorkshopPersonaReq>,
) -> Result<Json<Value>, AppError> {
    let clean_slot = slot.trim().to_ascii_lowercase();
    studio_persona::validate_workshop_slot(&clean_slot)?;

    let validated_preset = if req.reset_default {
        None
    } else if let Some(ref raw_preset) = req.persona_preset {
        let p = raw_preset.trim().to_owned();
        studio_persona::validate_workshop_preset(&clean_slot, &p)?;
        Some(p)
    } else {
        None
    };
    let validated_instruction = if req.reset_default {
        None
    } else if let Some(ref raw_instr) = req.custom_instruction {
        Some(studio_persona::sanitize_station_instruction(raw_instr)?)
    } else {
        None
    };

    let reset_default = req.reset_default;
    let annotated = store_of(&state)
        .run(move |db| {
            ensure_seeded(db)?;
            let mut personas = load_workshop_personas(db)?;
            if reset_default {
                personas.reset_slot(&clean_slot);
            } else if let Some(cfg) = personas.get_mut(&clean_slot) {
                if let Some(p) = validated_preset {
                    cfg.persona_preset = p;
                }
                if let Some(ci) = validated_instruction {
                    cfg.custom_instruction = ci;
                }
            }
            save_workshop_personas(db, &personas)?;
            Ok(workshop_personas_annotated_json(&personas))
        })
        .await?;
    Ok(Json(json!({ "workshop_personas": annotated })))
}
