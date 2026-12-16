use crate::{
    config::{Config, is_loopback_url},
    error::AppError,
    server::{AppState, ServerState},
    storage,
};
use axum::{
    Json, Router,
    extract::{State, rejection::JsonRejection},
    routing::{get, post},
};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{collections::HashMap, sync::Arc};
use tokio::sync::Mutex;

#[derive(Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SavedSettings {
    pub model_provider: String,
    pub model_base: String,
    pub model_name: String,
    pub model_key: Option<String>,
    pub market_key: Option<String>,
    pub codex_model: String,
    pub workbuddy_model: String,
    pub theme: String,
    pub refresh_seconds: u64,
}

#[derive(Default, Deserialize)]
#[serde(deny_unknown_fields)]
struct SettingsPatch {
    model_provider: Option<String>,
    model_base: Option<String>,
    model_name: Option<String>,
    model_key: Option<String>,
    market_key: Option<String>,
    #[serde(default)]
    clear_model_key: bool,
    #[serde(default)]
    clear_market_key: bool,
    codex_model: Option<String>,
    workbuddy_model: Option<String>,
    theme: Option<String>,
    refresh_seconds: Option<u64>,
}

/// 一键主流大模型预设（后端单一事实源，均为标准公网或本机 loopback 端点）。
pub fn model_presets() -> Value {
    json!([
        {
            "id": "deepseek",
            "label": "DeepSeek",
            "model_base": "https://api.deepseek.com/v1",
            "model_name": "deepseek-chat",
            "key_optional": false,
            "hint": "性价比高，支持 deepseek-chat / deepseek-reasoner"
        },
        {
            "id": "qwen",
            "label": "通义千问（DashScope）",
            "model_base": "https://dashscope.aliyuncs.com/compatible-mode/v1",
            "model_name": "qwen-plus",
            "key_optional": false,
            "hint": "阿里云百炼标准公网 OpenAI 兼容端点"
        },
        {
            "id": "doubao",
            "label": "豆包（火山方舟）",
            "model_base": "https://ark.cn-beijing.volces.com/api/v3",
            "model_name": "doubao-1-5-pro-32k-250115",
            "key_optional": false,
            "hint": "支持填写火山方舟推理接入点 ID 或标准模型名"
        },
        {
            "id": "siliconflow",
            "label": "硅基流动（SiliconFlow）",
            "model_base": "https://api.siliconflow.cn/v1",
            "model_name": "deepseek-ai/DeepSeek-V3",
            "key_optional": false,
            "hint": "多模型聚合 OpenAI 兼容端点"
        },
        {
            "id": "openai",
            "label": "OpenAI",
            "model_base": "https://api.openai.com/v1",
            "model_name": "gpt-4o-mini",
            "key_optional": false,
            "hint": "OpenAI 官方标准接口"
        },
        {
            "id": "ollama",
            "label": "Ollama（本机免费模型）",
            "model_base": "http://127.0.0.1:11434/v1",
            "model_name": "qwen2.5:7b",
            "key_optional": true,
            "hint": "本机运行无需 API Key，数据零外发"
        },
        {
            "id": "custom",
            "label": "自定义 OpenAI 兼容接口",
            "model_base": "",
            "model_name": "",
            "key_optional": false,
            "hint": "手动填写任意 HTTPS（或本机 HTTP）OpenAI 兼容服务地址"
        }
    ])
}

fn invalid() -> AppError {
    AppError::bad(
        "invalid_settings",
        "设置无效，请检查地址、模型名称和刷新频率",
    )
}

pub fn validate(saved: &SavedSettings) -> Result<(), AppError> {
    if !matches!(saved.model_provider.as_str(), "api" | "codex" | "workbuddy")
        || !matches!(saved.theme.as_str(), "dark" | "light" | "system")
        || !matches!(saved.refresh_seconds, 0 | 15 | 30 | 60)
        || saved.model_name.trim().is_empty()
        || [
            &saved.model_name,
            &saved.codex_model,
            &saved.workbuddy_model,
        ]
        .iter()
        .any(|s| s.len() > 120 || s.chars().any(char::is_control) || s.starts_with('-'))
    {
        return Err(invalid());
    }
    for key in [&saved.model_key, &saved.market_key].into_iter().flatten() {
        if key.is_empty()
            || key.len() > 4096
            || key.chars().any(char::is_whitespace)
            || key.chars().any(char::is_control)
        {
            return Err(invalid());
        }
    }
    let url = reqwest::Url::parse(&saved.model_base).map_err(|_| invalid())?;
    let host = url.host_str().ok_or_else(invalid)?;
    let local = matches!(host, "localhost" | "127.0.0.1" | "[::1]");
    if !(url.scheme() == "https" || url.scheme() == "http" && local)
        || !url.username().is_empty()
        || url.password().is_some()
        || url.query().is_some()
        || url.fragment().is_some()
        || host == "spark-data.cn"
        || host.ends_with(".spark-data.cn")
        || saved.model_base.len() > 2048
        || saved.model_base.chars().any(char::is_control)
    {
        return Err(invalid());
    }
    Ok(())
}

pub fn public(config: &Config) -> Value {
    json!({
        "app_name": "SparkData Studio",
        "model_provider": config.model_provider,
        "model_base": config.model_base,
        "model_name": config.model_name,
        "model_key_configured": config.model_key.is_some(),
        "model_key_optional": config.is_local_model_base(),
        "market_key_configured": config.has_market_auth(),
        "market_mode": if config.has_market_auth() { "authenticated" } else { "public_preview" },
        "auth": config.market_auth.public_summary(),
        "codex_model": config.codex_model,
        "workbuddy_model": config.workbuddy_model,
        "theme": config.theme,
        "refresh_seconds": config.refresh_seconds,
        "market_base": config.market_base,
        "data_dir": config.display_data_dir(),
        "model_presets": model_presets(),
        "secret_storage_mode": crate::secret_vault::storage_mode(),
        "secret_storage_label": crate::secret_vault::storage_label_zh(),
        "security_notice": crate::secret_vault::security_notice_zh(),
        "version": env!("CARGO_PKG_VERSION")
    })
}

async fn read(State(state): State<AppState>) -> Json<Value> {
    Json(public(&state.config))
}

async fn save(
    State(state): State<AppState>,
    body: Result<Json<SettingsPatch>, JsonRejection>,
) -> Result<Json<Value>, AppError> {
    let Json(patch) = body.map_err(|_| invalid())?;
    let (response, market_key_changed, has_new_market_key, store) = {
        let mut runtime = state.runtime.write().unwrap_or_else(|e| e.into_inner());
        let mut saved = runtime.config.saved();
        let prev_market_key = saved.market_key.clone();
        let base_changed = patch
            .model_base
            .as_ref()
            .is_some_and(|v| v.trim().trim_end_matches('/') != saved.model_base);
        let switching_to_local = patch
            .model_base
            .as_deref()
            .is_some_and(|v| is_loopback_url(v.trim()));
        if base_changed
            && saved.model_key.is_some()
            && patch.model_key.as_ref().is_none_or(|v| v.trim().is_empty())
            && !patch.clear_model_key
            && !switching_to_local
        {
            return Err(AppError::bad(
                "key_required_for_new_endpoint",
                "更换服务地址时请重新输入API Key，或清除原Key",
            ));
        }
        if (patch.clear_model_key
            && patch
                .model_key
                .as_ref()
                .is_some_and(|v| !v.trim().is_empty()))
            || (patch.clear_market_key
                && patch
                    .market_key
                    .as_ref()
                    .is_some_and(|v| !v.trim().is_empty()))
        {
            return Err(invalid());
        }
        macro_rules! update {
            ($field:ident) => {
                if let Some(value) = patch.$field {
                    saved.$field = value.trim().to_string();
                }
            };
        }
        update!(model_provider);
        update!(model_base);
        update!(model_name);
        update!(codex_model);
        update!(workbuddy_model);
        update!(theme);
        saved.model_base = saved.model_base.trim_end_matches('/').to_string();
        if let Some(value) = patch.refresh_seconds {
            saved.refresh_seconds = value;
        }
        // 切换至本机 Ollama 等免密端点时，自动清除原远端密钥防止跨端发送。
        let clear_model = patch.clear_model_key
            || (base_changed
                && switching_to_local
                && patch.model_key.as_ref().is_none_or(|v| v.trim().is_empty()));
        // 仅当本次请求显式传入或清除了 market_key 时才切换手动 API Key 优先级，防止保存无关配置覆盖 OAuth 登录态。
        let explicit_market_update = patch.clear_market_key
            || patch
                .market_key
                .as_ref()
                .is_some_and(|v| !v.trim().is_empty());
        for (value, clear, target) in [
            (patch.model_key, clear_model, &mut saved.model_key),
            (
                patch.market_key,
                patch.clear_market_key,
                &mut saved.market_key,
            ),
        ] {
            if clear {
                *target = None;
            } else if let Some(value) = value.filter(|v| !v.trim().is_empty()) {
                *target = Some(value.trim().into());
            }
        }
        validate(&saved)?;
        if saved.model_provider != "api"
            && crate::model_gateway::executable(&saved.model_provider).is_none()
        {
            return Err(AppError::bad(
                "cli_not_installed",
                "未检测到所选本机工具，请安装后重新检测",
            ));
        }
        let market_changed = saved.market_key != prev_market_key || explicit_market_update;
        let mut disk_saved = saved.clone();
        disk_saved.market_key =
            crate::secret_vault::seal_opt_secret(&saved.market_key).map_err(|_| invalid())?;
        disk_saved.model_key =
            crate::secret_vault::seal_opt_secret(&saved.model_key).map_err(|_| invalid())?;
        let mut config = (*runtime.config).clone();
        storage::write_json(
            &config.config_dir.join("settings.json"),
            &serde_json::to_value(&disk_saved).map_err(|_| invalid())?,
        )?;
        if explicit_market_update {
            config
                .market_auth
                .set_manual_api_key(saved.market_key.clone());
        }
        config.apply(saved);
        let has_market = config.has_market_auth();
        let response = public(&config);
        let store = config.data_runtime.store.clone();
        runtime.config = Arc::new(config);
        // 新请求与进行中的旧任务使用不同缓存，避免旧凭据的响应覆盖新配置。
        runtime.cache = Arc::new(Mutex::new(HashMap::new()));
        runtime.hub_cache = Arc::new(Mutex::new(HashMap::new()));
        (response, market_changed, has_market, store)
    };
    if market_key_changed {
        let _ =
            crate::studio_api::reset_datasource_health_in_store(&store, has_new_market_key).await;
    }
    Ok(Json(response))
}

async fn detect() -> Json<Value> {
    Json(crate::model_gateway::detect().await)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct TestRequest {
    target: String,
}

async fn test(
    State(state): State<AppState>,
    body: Result<Json<TestRequest>, JsonRejection>,
) -> Result<Json<Value>, AppError> {
    let Json(body) = body.map_err(|_| invalid())?;
    match body.target.as_str() {
        "model" => {
            let _permit = state
                .model_limit
                .clone()
                .try_acquire_owned()
                .map_err(|_| AppError::bad("model_busy", "模型正在处理任务，请稍后测试"))?;
            let raw = crate::model_gateway::complete(
                &state.config,
                json!({
                    "max_tokens": 80,
                    "messages": [{"role": "user", "content": "连接测试：仅返回JSON对象 {\"ok\":true}，不要调用工具。"}],
                    "response_format": {"type": "json_object"}
                }),
                64 * 1024,
            )
            .await?;
            let content = raw["choices"][0]["message"]["content"]
                .as_str()
                .unwrap_or("");
            let value: Value = serde_json::from_str(content).map_err(|_| {
                AppError::unavailable("model_test_invalid", "已连接，但模型未返回有效JSON")
            })?;
            if value["ok"] != true {
                return Err(AppError::unavailable(
                    "model_test_invalid",
                    "已连接，但模型未通过响应格式测试",
                ));
            }
            Ok(Json(
                json!({"ok": true, "target": body.target, "message": "模型连接正常"}),
            ))
        }
        "market" => {
            if state.config.has_market_auth() {
                crate::market::fetch(&state.config, "/v1/instruments/XSHG:600519", &[]).await?;
                Ok(Json(
                    json!({"ok": true, "target": body.target, "mode": "authenticated", "auth_mode": state.config.market_auth.active_mode(), "message": "SparkData 鉴权连通正常"}),
                ))
            } else {
                crate::market::fetch(&state.config, "/v1/public/instruments", &[]).await?;
                Ok(Json(
                    json!({"ok": true, "target": body.target, "mode": "public_preview", "message": "免 Key 公开预览连通正常（注册免费 API Key 可解锁全市场直查）"}),
                ))
            }
        }
        _ => Err(invalid()),
    }
}

pub(crate) fn routes() -> Router<ServerState> {
    Router::new()
        .route("/api/v1/settings", get(read).put(save))
        .route("/api/v1/settings/detect", get(detect))
        .route("/api/v1/settings/test", post(test))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn unrelated_settings_save_never_overwrites_active_oauth_mode() {
        let dir = std::env::temp_dir().join(format!(
            "sd-settings-oauth-{}",
            uuid::Uuid::new_v4().simple()
        ));
        let state = AppState::new_for_test(&dir);

        // 1) 先在设置页显式保存一个手动 API Key -> 切入 api_key 模式
        let patch_key: SettingsPatch = serde_json::from_value(json!({
            "market_key": "manual_demo_key_save"
        }))
        .unwrap();
        let Json(r1) = save(State(state.clone()), Ok(Json(patch_key)))
            .await
            .unwrap();
        assert_eq!(r1["auth"]["mode"], "api_key");

        // 2) 用户完成 OAuth 登录 -> 切入 oauth 模式
        let current_auth = state.runtime.read().unwrap().config.market_auth.clone();
        current_auth
            .store_oauth_for_test(crate::market_auth::OAuthCredentials {
                access_token: "sda_settings_tok".into(),
                refresh_token: "sdr_settings_tok".into(),
                expires_at: chrono::Utc::now() + chrono::Duration::minutes(15),
                tenant_id: Some("tenant-settings-1234".into()),
                account_user_id: None,
                client_id: crate::market_auth::STUDIO_OAUTH_CLIENT_ID.into(),
            })
            .unwrap();
        assert_eq!(current_auth.active_mode(), "oauth");

        // 3) 保存无关配置（仅改 refresh_seconds / theme）-> 绝不可覆盖为旧手动 Key，必须保持 oauth
        let patch_unrelated: SettingsPatch = serde_json::from_value(json!({
            "refresh_seconds": 60,
            "theme": "dark"
        }))
        .unwrap();
        let Json(r2) = save(State(state.clone()), Ok(Json(patch_unrelated)))
            .await
            .unwrap();
        assert_eq!(r2["auth"]["mode"], "oauth");
        assert_eq!(
            state
                .runtime
                .read()
                .unwrap()
                .config
                .market_auth
                .active_mode(),
            "oauth"
        );

        // 4) 显式清除手动 Key -> 仍保持 oauth 模式
        let patch_clear: SettingsPatch = serde_json::from_value(json!({
            "clear_market_key": true
        }))
        .unwrap();
        let Json(r3) = save(State(state), Ok(Json(patch_clear))).await.unwrap();
        assert_eq!(r3["auth"]["mode"], "oauth");

        let _ = std::fs::remove_dir_all(&dir);
    }
}
