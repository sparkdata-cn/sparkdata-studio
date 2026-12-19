//! Studio v2 官网 OAuth 设备授权、订阅权限实时刷新与受控系统浏览器跳转端点。

use super::*;
use crate::market_auth::{
    DevicePollResult, PAID_MODULE_WHITELIST, validate_allowed_studio_external_url,
};
use axum::extract::Query;

#[derive(Deserialize, Default)]
pub(super) struct OAuthStartReq {
    #[serde(default = "default_true")]
    open_browser: bool,
}

fn default_true() -> bool {
    true
}

#[derive(Deserialize, Default)]
pub(super) struct OAuthPollQuery {
    #[serde(default)]
    session_id: String,
}

#[derive(Deserialize, Default)]
pub(super) struct RefreshEntitlementsReq {
    #[serde(default)]
    target_module: Option<String>,
}

#[derive(Deserialize)]
pub(super) struct OpenExternalUrlReq {
    url: String,
}

/// `GET /api/v2/auth/status`：返回脱敏认证状态摘要（零明文令牌）。
pub(super) async fn get_auth_status(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    Ok(Json(state.config.market_auth.public_summary()))
}

/// `POST /api/v2/auth/oauth/start`：申请设备授权码并可选自动拉起系统默认浏览器进入官网同意页。
pub(super) async fn post_oauth_start(
    State(state): State<AppState>,
    body: Option<Json<OAuthStartReq>>,
) -> Result<Json<Value>, AppError> {
    let open_browser = body.map(|b| b.0.open_browser).unwrap_or(true);
    let mut payload = state
        .config
        .market_auth
        .start_device_login(&state.config.market_client, &state.config.market_base)
        .await?;
    let mut opened = false;
    if open_browser
        && let Some(url) = payload["verification_uri_complete"].as_str()
        && validate_allowed_studio_external_url(url, &state.config.market_base).is_some()
    {
        opened = crate::server::open_system_browser_now(url);
    }
    payload["browser_opened"] = json!(opened);
    Ok(Json(payload))
}

/// `GET /api/v2/auth/oauth/poll?session_id=...`：轮询设备授权确认状态；授权通过后立即清空匿名缓存并同步 8 大模块权限。
pub(super) async fn get_oauth_poll(
    State(state): State<AppState>,
    Query(query): Query<OAuthPollQuery>,
) -> Result<Json<Value>, AppError> {
    let outcome = state
        .config
        .market_auth
        .poll_device_login(
            &state.config.market_client,
            &state.config.market_base,
            query.session_id.trim(),
        )
        .await?;
    match outcome {
        DevicePollResult::Pending {
            session_id,
            user_code,
            verification_uri_complete,
            expires_in,
            interval_secs,
            next_poll_ms,
            message,
        } => Ok(Json(json!({
            "status": "pending",
            "session_id": session_id,
            "user_code": user_code,
            "verification_uri_complete": verification_uri_complete,
            "expires_in": expires_in,
            "interval": interval_secs,
            "next_poll_ms": next_poll_ms,
            "message": message,
        }))),
        DevicePollResult::Approved { auth } => {
            // 清理旧作用域缓存、同步探测 8 大模块真实开通权限，并自动把原生桌面窗体置顶回焦点
            crate::data_gateway::clear_scope_cache(&state.config).await;
            state.invalidate_shared_caches();
            let store = store_of(&state);
            let _ = reset_datasource_health_in_store(&store, true).await;
            let data_hub = run_data_hub_sync_core(&state, 10).await.ok();
            let _ = refresh_symbol_pool_quotes_core(&state).await;
            let _ = state.lifecycle.trigger_window_focus();
            let (unlocked_cnt, enabled_cnt, total_ops) = data_hub
                .as_ref()
                .map(|hub| {
                    let mods = hub["modules"].as_array();
                    let u = mods
                        .into_iter()
                        .flatten()
                        .filter(|m| m["unlocked"].as_bool() == Some(true))
                        .count();
                    let e = mods
                        .into_iter()
                        .flatten()
                        .filter(|m| {
                            m["unlocked"].as_bool() == Some(true)
                                && m["enabled"].as_bool() == Some(true)
                        })
                        .count();
                    let ops = hub["total_ops"].as_u64().unwrap_or(197);
                    (u, e, ops)
                })
                .unwrap_or((1, 1, 197));
            let msg = if unlocked_cnt >= 8 {
                format!(
                    "SparkData 全维账号授权成功！已自动接通全部 {enabled_cnt}/8 个数据模块（共 {total_ops} 个接口）"
                )
            } else if unlocked_cnt > 1 {
                format!(
                    "SparkData 账号授权成功！已自动接通 {enabled_cnt}/8 个已开通数据模块，其余可按需接通"
                )
            } else {
                "SparkData 免费账号授权成功，已自动接通全市场基础行情（1/8），其余深度模块可按需接通"
                    .to_owned()
            };
            Ok(Json(json!({
                "status": "approved",
                "auth": auth,
                "data_hub": data_hub,
                "message": msg,
            })))
        }
        DevicePollResult::Denied { message } => Ok(Json(json!({
            "status": "denied",
            "message": message,
        }))),
        DevicePollResult::Expired { message } => Ok(Json(json!({
            "status": "expired",
            "message": message,
        }))),
        DevicePollResult::NoSession => Ok(Json(json!({
            "status": "idle",
            "message": "当前没有进行中的登录授权会话",
        }))),
    }
}

/// `POST /api/v2/auth/oauth/cancel`：取消进行中的 OAuth 设备授权会话。
pub(super) async fn post_oauth_cancel(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    state.config.market_auth.cancel_device_login();
    Ok(Json(json!({
        "ok": true,
        "status": "cancelled",
        "auth": state.config.market_auth.public_summary(),
    })))
}

/// `POST /api/v2/auth/oauth/logout`：撤销云端 OAuth 授权、擦除本机密文并重置数据枢纽状态。
pub(super) async fn post_oauth_logout(
    State(state): State<AppState>,
) -> Result<Json<Value>, AppError> {
    crate::data_gateway::clear_scope_cache(&state.config).await;
    let (revoked_remote, auth) = state
        .config
        .market_auth
        .logout_oauth(&state.config.market_client, &state.config.market_base)
        .await;
    state.invalidate_shared_caches();
    let still_auth = state.config.has_market_auth();
    let store = store_of(&state);
    let _ = reset_datasource_health_in_store(&store, still_auth).await;
    let data_hub = store
        .run(move |db| {
            ensure_seeded(db)?;
            build_data_hub_payload(db, still_auth)
        })
        .await?;
    Ok(Json(json!({
        "ok": true,
        "revoked_remote": revoked_remote,
        "auth": auth,
        "data_hub": data_hub,
        "message": if still_auth {
            "已退出 OAuth 授权，当前回退至已配置的 API Key 模式"
        } else {
            "已退出 SparkData 账号并注销本机授权，当前切换为免 Key 公开预览模式"
        },
    })))
}

/// `POST /api/v2/auth/refresh-entitlements`：买完订阅或升级档位回到 Studio 后一键复检权限；
/// 清本机缓存、强制重探 8 模块，若目标模块已开通则自动点亮为「采集中」以便原地续跑。
pub(super) async fn post_refresh_entitlements(
    State(state): State<AppState>,
    body: Option<Json<RefreshEntitlementsReq>>,
) -> Result<Json<Value>, AppError> {
    let target_module = body
        .and_then(|b| b.0.target_module)
        .map(|s| s.trim().to_owned())
        .filter(|s| !s.is_empty());

    // 补采偶发缺失的 tenant_id，并先清本机缓存与失败冷却表确保不读旧错误/旧快照
    state
        .config
        .market_auth
        .ensure_oauth_identity(&state.config.market_client, &state.config.market_base)
        .await;
    crate::data_gateway::clear_scope_cache(&state.config).await;
    state.invalidate_shared_caches();

    let mut data_hub = run_data_hub_sync_core(&state, 10).await?;
    let mut target_unlocked = false;
    let mut auto_enabled = false;

    if let Some(ref code) = target_module
        && PAID_MODULE_WHITELIST.contains(&code.as_str())
    {
        let unlocked_in_hub = data_hub["modules"]
            .as_array()
            .into_iter()
            .flatten()
            .any(|m| {
                m["code"].as_str() == Some(code.as_str()) && m["unlocked"].as_bool() == Some(true)
            });
        if unlocked_in_hub {
            target_unlocked = true;
            let code_owned = code.clone();
            let market_cfg = state.config.has_market_auth();
            let updated_hub = store_of(&state)
                .run(move |db| {
                    ensure_seeded(db)?;
                    let mut disabled = load_user_disabled_hub_modules(db)?;
                    disabled.retain(|c| c != &code_owned);
                    set_kv(db, "user_disabled_hub_modules", &json!(disabled))?;
                    let mut list = load_enabled_hub_modules(db, market_cfg)?;
                    if !list.iter().any(|c| c == &code_owned) {
                        list.push(code_owned);
                        list.sort_by_key(|c| {
                            OFFICIAL_MODULE_CODES
                                .iter()
                                .position(|x| x == &c.as_str())
                                .unwrap_or(99)
                        });
                        set_kv(db, "enabled_hub_modules", &json!(list))?;
                    }
                    build_data_hub_payload(db, market_cfg)
                })
                .await?;
            data_hub = updated_hub;
            auto_enabled = true;
        }
    }

    let unlocked_modules: Vec<String> = data_hub["modules"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|m| m["unlocked"].as_bool() == Some(true))
        .filter_map(|m| m["code"].as_str().map(str::to_owned))
        .collect();
    let ds_status = data_hub["datasource_health"]["status"]
        .as_str()
        .unwrap_or("yellow")
        .to_owned();
    let authenticated = state.config.has_market_auth();
    let ready_to_resume = match target_module.as_deref() {
        Some(_) => target_unlocked,
        None => authenticated && ds_status != "red",
    };
    if ready_to_resume {
        let _ = state.lifecycle.trigger_window_focus();
    }

    Ok(Json(json!({
        "ok": true,
        "authenticated": authenticated,
        "target_module": target_module,
        "target_unlocked": target_unlocked,
        "auto_enabled": auto_enabled,
        "ready_to_resume": ready_to_resume,
        "unlocked_modules": unlocked_modules,
        "auth": state.config.market_auth.public_summary(),
        "data_hub": data_hub,
        "message": if ready_to_resume {
            if let Some(ref c) = target_module
                && let Some(zh) = crate::catalog_sync::module_name_zh(c)
            {
                format!("✓ 已检测到「{zh}」模块开通并自动点亮，正在继续原操作")
            } else {
                "✓ 账号权限已同步刷新，可立即继续".to_owned()
            }
        } else if target_module.is_some() {
            "暂未检测到该模块开通生效；如刚完成支付，请稍等 3~5 秒后再次点击刷新".to_owned()
        } else {
            "暂未检测到有效授权或权限更新，请确认已在官网完成登录/支付后重试".to_owned()
        }
    })))
}

/// `POST /api/v2/system/open-external-url`：受白名单与 `X-Studio-Session` 保护的官方网页拉起接口（系统默认浏览器打开，绝不在 WebView 内嵌支付）。
pub(super) async fn post_open_external_url(
    State(state): State<AppState>,
    Json(req): Json<OpenExternalUrlReq>,
) -> Result<Json<Value>, AppError> {
    let Some(safe_url) = validate_allowed_studio_external_url(&req.url, &state.config.market_base)
    else {
        return Err(AppError::bad(
            "external_url_denied",
            "仅允许在系统浏览器打开 SparkData 官网授权与订阅页面",
        ));
    };
    let browser_opened = crate::server::open_system_browser_now(&safe_url);
    Ok(Json(json!({
        "ok": true,
        "opened_url": safe_url,
        "browser_opened": browser_opened,
    })))
}
