//! 通用 Webhook 盘后通知推送（支持飞书 / 钉钉 / 企业微信 / 自定义 HTTP Webhook）。
//! Webhook URL 经本机凭据保护（Windows DPAPI / Unix 0o600）保存在独立私密文件中，自动排除于 SQLite 备份之外，前端仅脱敏掩码展示。
use crate::{error::AppError, server::AppState, storage};
use axum::{
    Json,
    extract::{State, rejection::JsonRejection},
};
use chrono::{Duration as ChronoDuration, Utc};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{path::PathBuf, sync::Arc, time::Duration};
use tokio::sync::Mutex;

#[derive(Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct WebhookConfig {
    pub enabled: bool,
    pub channel: String,
    pub url: Option<String>,
    #[serde(default = "default_true")]
    pub notify_rules: bool,
    #[serde(default)]
    pub notify_daily_summary: bool,
    #[serde(default)]
    pub last_status: Option<String>,
    #[serde(default)]
    pub last_sent_at: Option<String>,
    #[serde(default)]
    pub last_error: Option<String>,
    #[serde(default)]
    pub last_summary_date: Option<String>,
}

fn default_true() -> bool {
    true
}

impl Default for WebhookConfig {
    fn default() -> Self {
        Self {
            enabled: false,
            channel: "feishu".into(),
            url: None,
            notify_rules: true,
            notify_daily_summary: false,
            last_status: None,
            last_sent_at: None,
            last_error: None,
            last_summary_date: None,
        }
    }
}

pub struct Runtime {
    path: PathBuf,
    client: reqwest::Client,
    pub state: Mutex<WebhookConfig>,
}

impl Runtime {
    pub fn new(config_dir: &std::path::Path) -> Result<Arc<Self>, String> {
        let path = config_dir.join("webhook-private.json");
        let mut saved = if path.is_file() {
            storage::read_json(&path)
                .ok()
                .and_then(|v| serde_json::from_value::<WebhookConfig>(v).ok())
                .unwrap_or_default()
        } else {
            WebhookConfig::default()
        };
        saved.url = crate::secret_vault::open_opt_secret(saved.url.take());
        let client = reqwest::Client::builder()
            .redirect(reqwest::redirect::Policy::none())
            .connect_timeout(Duration::from_secs(6))
            .timeout(Duration::from_secs(12))
            .build()
            .map_err(|_| "cannot create webhook client")?;
        Ok(Arc::new(Self {
            path,
            client,
            state: Mutex::new(saved),
        }))
    }

    pub async fn public_view(&self) -> Value {
        let cfg = self.state.lock().await;
        public_json(&cfg)
    }

    pub async fn is_rule_delivery_ready(&self) -> bool {
        let cfg = self.state.lock().await;
        cfg.enabled && cfg.notify_rules && cfg.url.as_deref().is_some_and(|u| !u.is_empty())
    }

    /// 推送盯盘事件，绝不向日志打印完整 Webhook URL。
    pub async fn send_event(&self, title: &str, text: &str, kind: &str) -> Result<(), String> {
        let (channel, url) = {
            let cfg = self.state.lock().await;
            if !cfg.enabled {
                return Err("webhook_disabled".into());
            }
            let Some(url) = cfg.url.clone().filter(|u| !u.is_empty()) else {
                return Err("webhook_url_missing".into());
            };
            (cfg.channel.clone(), url)
        };
        let outcome = dispatch(&self.client, &channel, &url, title, text, kind).await;
        let mut cfg = self.state.lock().await;
        let now = Utc::now().to_rfc3339();
        match &outcome {
            Ok(()) => {
                cfg.last_status = Some("sent".into());
                cfg.last_sent_at = Some(now);
                cfg.last_error = None;
            }
            Err(err) => {
                cfg.last_status = Some("failed".into());
                cfg.last_error = Some(err.clone());
            }
        }
        let _ = persist_config(&self.path, &cfg);
        outcome
    }
}

fn persist_config(path: &std::path::Path, cfg: &WebhookConfig) -> Result<(), AppError> {
    let mut disk_cfg = cfg.clone();
    disk_cfg.url = crate::secret_vault::seal_opt_secret(&cfg.url)
        .map_err(|_| AppError::unavailable("storage_failed", "Webhook 凭据封装失败"))?;
    let val = serde_json::to_value(&disk_cfg)
        .map_err(|_| AppError::bad("invalid_webhook", "Webhook配置无效"))?;
    storage::write_json(path, &val)
}

pub fn validate_channel(channel: &str) -> bool {
    matches!(channel, "feishu" | "dingtalk" | "wecom" | "custom")
}

pub fn validate_url(raw: &str) -> Result<String, AppError> {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.len() > 2048 || trimmed.chars().any(char::is_control) {
        return Err(AppError::bad("invalid_webhook_url", "Webhook 地址格式无效"));
    }
    let parsed = reqwest::Url::parse(trimmed)
        .map_err(|_| AppError::bad("invalid_webhook_url", "Webhook 必须是合法 URL"))?;
    let host = parsed
        .host_str()
        .ok_or_else(|| AppError::bad("invalid_webhook_url", "Webhook 缺少有效主机名"))?;
    let local = matches!(host, "127.0.0.1" | "localhost" | "[::1]");
    if !(parsed.scheme() == "https" || (parsed.scheme() == "http" && local))
        || !parsed.username().is_empty()
        || parsed.password().is_some()
        || parsed.fragment().is_some()
        || host == "spark-data.cn"
        || host.ends_with(".spark-data.cn")
    {
        return Err(AppError::bad(
            "invalid_webhook_url",
            "Webhook 仅支持 HTTPS（或本机调试地址），且不能包含账号密码或指向数据站域名",
        ));
    }
    Ok(trimmed.to_owned())
}

/// 脱敏展示 Webhook URL，绝不向前端或日志泄露完整 Token/Secret。
pub fn mask_url(raw: &str) -> String {
    let Ok(parsed) = reqwest::Url::parse(raw) else {
        return "****".into();
    };
    let host = parsed.host_str().unwrap_or("webhook");
    let port = parsed.port().map(|p| format!(":{p}")).unwrap_or_default();
    let suffix: String = raw
        .chars()
        .rev()
        .take(4)
        .collect::<Vec<_>>()
        .into_iter()
        .rev()
        .collect();
    format!("{}://{host}{port}/...****{suffix}", parsed.scheme())
}

pub fn build_payload(channel: &str, title: &str, text: &str, kind: &str) -> Value {
    let body = format!("【SparkData Studio · {title}】\n{text}");
    match channel {
        "feishu" => json!({
            "msg_type": "text",
            "content": { "text": body }
        }),
        "dingtalk" => json!({
            "msgtype": "text",
            "text": { "content": body }
        }),
        "wecom" => json!({
            "msgtype": "text",
            "text": { "content": body }
        }),
        _ => json!({
            "source": "SparkData Studio",
            "kind": kind,
            "title": title,
            "text": text,
            "sent_at": Utc::now().to_rfc3339()
        }),
    }
}

async fn dispatch(
    client: &reqwest::Client,
    channel: &str,
    url: &str,
    title: &str,
    text: &str,
    kind: &str,
) -> Result<(), String> {
    let payload = build_payload(channel, title, text, kind);
    let resp = client
        .post(url)
        .json(&payload)
        .send()
        .await
        .map_err(|_| "Webhook 网络连接失败或超时".to_owned())?;
    let status = resp.status();
    if !status.is_success() {
        return Err(format!("Webhook 目标返回 HTTP {}", status.as_u16()));
    }
    Ok(())
}

fn public_json(cfg: &WebhookConfig) -> Value {
    json!({
        "enabled": cfg.enabled,
        "channel": cfg.channel,
        "configured": cfg.url.as_deref().is_some_and(|u| !u.is_empty()),
        "masked_url": cfg.url.as_deref().map(mask_url),
        "notify_rules": cfg.notify_rules,
        "notify_daily_summary": cfg.notify_daily_summary,
        "last_status": cfg.last_status,
        "last_sent_at": cfg.last_sent_at,
        "last_error": cfg.last_error,
        "last_summary_date": cfg.last_summary_date,
        "channels": [
            {"id": "feishu", "label": "飞书机器人 Webhook"},
            {"id": "dingtalk", "label": "钉钉自定义机器人 Webhook"},
            {"id": "wecom", "label": "企业微信群机器人 Webhook"},
            {"id": "custom", "label": "自定义 HTTP JSON Webhook"}
        ],
        "secret_storage_mode": crate::secret_vault::storage_mode(),
        "secret_storage_label": crate::secret_vault::storage_label_zh(),
        "security_notice": crate::secret_vault::security_notice_zh()
    })
}

#[derive(Default, Deserialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct WebhookPatch {
    enabled: Option<bool>,
    channel: Option<String>,
    url: Option<String>,
    #[serde(default)]
    clear_url: bool,
    notify_rules: Option<bool>,
    notify_daily_summary: Option<bool>,
}

pub(crate) async fn get_webhook(State(app): State<AppState>) -> Json<Value> {
    Json(app.webhook.public_view().await)
}

pub(crate) async fn put_webhook(
    State(app): State<AppState>,
    body: Result<Json<WebhookPatch>, JsonRejection>,
) -> Result<Json<Value>, AppError> {
    let Json(patch) = body.map_err(|_| AppError::bad("invalid_webhook", "Webhook 参数格式无效"))?;
    if patch.clear_url && patch.url.as_deref().is_some_and(|u| !u.trim().is_empty()) {
        return Err(AppError::bad(
            "invalid_webhook",
            "不能同时设置与清除 Webhook 地址",
        ));
    }
    let mut cfg = app.webhook.state.lock().await;
    if let Some(channel) = patch.channel {
        let ch = channel.trim().to_ascii_lowercase();
        if !validate_channel(&ch) {
            return Err(AppError::bad(
                "invalid_webhook_channel",
                "仅支持 feishu / dingtalk / wecom / custom",
            ));
        }
        cfg.channel = ch;
    }
    if patch.clear_url {
        cfg.url = None;
        cfg.enabled = false;
    } else if let Some(url) = patch.url.filter(|u| !u.trim().is_empty()) {
        cfg.url = Some(validate_url(&url)?);
    }
    if let Some(enabled) = patch.enabled {
        if enabled && cfg.url.as_deref().is_none_or(str::is_empty) {
            return Err(AppError::bad(
                "webhook_url_required",
                "开启推送前请先填写 Webhook 地址",
            ));
        }
        cfg.enabled = enabled;
    }
    if let Some(v) = patch.notify_rules {
        cfg.notify_rules = v;
    }
    if let Some(v) = patch.notify_daily_summary {
        cfg.notify_daily_summary = v;
    }
    persist_config(&app.webhook.path, &cfg)?;
    Ok(Json(public_json(&cfg)))
}

#[derive(Default, Deserialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct TestPayload {
    channel: Option<String>,
    url: Option<String>,
}

pub(crate) async fn test_webhook(
    State(app): State<AppState>,
    body: Option<Json<TestPayload>>,
) -> Result<Json<Value>, AppError> {
    let input = body.map(|Json(v)| v).unwrap_or_default();
    let (channel, url) = {
        let cfg = app.webhook.state.lock().await;
        let ch = input
            .channel
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or(&cfg.channel)
            .to_ascii_lowercase();
        if !validate_channel(&ch) {
            return Err(AppError::bad(
                "invalid_webhook_channel",
                "不支持的 Webhook 渠道",
            ));
        }
        let target_url = match input
            .url
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            Some(u) => validate_url(u)?,
            None => cfg.url.clone().ok_or_else(|| {
                AppError::bad("webhook_url_missing", "请先填写并保存 Webhook 地址")
            })?,
        };
        (ch, target_url)
    };
    let time = (Utc::now() + ChronoDuration::hours(8))
        .format("%Y-%m-%d %H:%M:%S（北京时间）")
        .to_string();
    let msg = format!(
        "这是一条来自 SparkData Studio 的测试推送。\n发送时间：{time}\n用途：盯盘异动与盘后自选摘要通知，不构成投资建议。"
    );
    dispatch(
        &app.webhook.client,
        &channel,
        &url,
        "Webhook 连接测试",
        &msg,
        "test",
    )
    .await
    .map_err(|e| AppError::unavailable("webhook_test_failed", &e))?;
    {
        let mut cfg = app.webhook.state.lock().await;
        cfg.last_status = Some("test_ok".into());
        cfg.last_sent_at = Some(Utc::now().to_rfc3339());
        cfg.last_error = None;
        let _ = persist_config(&app.webhook.path, &cfg);
    }
    Ok(Json(json!({
        "ok": true,
        "channel": channel,
        "message": "测试消息已成功发送"
    })))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn webhook_validation_masking_and_payloads_enforce_safety() {
        assert!(validate_url("https://open.feishu.cn/open-apis/bot/v2/hook/abc12345").is_ok());
        assert!(validate_url("http://127.0.0.1:9000/hook").is_ok());
        assert!(validate_url("http://example.com/hook").is_err());
        assert!(validate_url("https://spark-data.cn/v1/me").is_err());
        assert!(validate_url("https://user:pass@open.feishu.cn/hook").is_err());

        let masked = mask_url("https://open.feishu.cn/open-apis/bot/v2/hook/secret-token-9876");
        assert!(masked.starts_with("https://open.feishu.cn/...****"));
        assert!(masked.ends_with("9876"));
        assert!(!masked.contains("secret-token"));

        let feishu = build_payload("feishu", "提醒", "贵州茅台触发", "rule");
        assert_eq!(feishu["msg_type"], "text");
        let ding = build_payload("dingtalk", "提醒", "贵州茅台触发", "rule");
        assert_eq!(ding["msgtype"], "text");
        let wecom = build_payload("wecom", "提醒", "贵州茅台触发", "rule");
        assert_eq!(wecom["msgtype"], "text");
        let custom = build_payload("custom", "提醒", "贵州茅台触发", "rule");
        assert_eq!(custom["source"], "SparkData Studio");
    }
}
