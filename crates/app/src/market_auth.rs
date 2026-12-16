//! SparkData 官网 OAuth 设备授权（RFC 8628）与统一市场数据认证运行态。
//! - 凭据经 `secret_vault` 加密（Windows DPAPI）或限权隔离（Unix `0o600`）保存于独立文件 `market_auth.json`；
//! - 内置单飞互斥刷新锁（`tokio::sync::Mutex`），防止并发请求重复提交旧 `refresh_token` 触发服务端全量撤销；
//! - 统一生成结构化 `upgrade_prompt` 载荷与白名单同源订阅深链，供前端弹出「登录 / 订阅 → 买完原地续跑」弹窗。

use crate::{config, error::AppError, market::bounded_json, secret_vault, storage};
use axum::http::StatusCode;
use chrono::{DateTime, Duration as ChronoDuration, Utc};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{
    fs,
    path::{Path, PathBuf},
    sync::{Arc, RwLock},
    time::{Duration, Instant},
};

pub const STUDIO_OAUTH_CLIENT_ID: &str = "sparkdata-studio";
pub const OAUTH_SCOPE: &str = "market-data:read";
pub const DEVICE_GRANT_TYPE: &str = "urn:ietf:params:oauth:grant-type:device_code";
const REFRESH_SKEW_SECS: i64 = 60;
const AUTH_FILE_NAME: &str = "market_auth.json";

/// 允许拼装至 `/plans?product=module:<code>` 的官方付费模块白名单。
pub const PAID_MODULE_WHITELIST: &[&str] = &[
    "financial",
    "index_sector",
    "capital",
    "valuation",
    "fund",
    "research",
    "intraday",
];

#[derive(Clone, Debug, Serialize, Deserialize)]
struct DiskOAuthRecord {
    access_token: String,
    refresh_token: String,
    expires_at: String,
    #[serde(default)]
    tenant_id: Option<String>,
    #[serde(default)]
    account_user_id: Option<String>,
    #[serde(default)]
    client_id: String,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
struct DiskMarketAuthFile {
    #[serde(default)]
    oauth: Option<DiskOAuthRecord>,
    #[serde(default)]
    prefer_manual_key: bool,
}

#[derive(Clone, Debug)]
pub struct OAuthCredentials {
    pub access_token: String,
    pub refresh_token: String,
    pub expires_at: DateTime<Utc>,
    pub tenant_id: Option<String>,
    pub account_user_id: Option<String>,
    pub client_id: String,
}

#[derive(Clone, Debug)]
struct PendingDeviceSession {
    session_id: String,
    device_code: String,
    user_code: String,
    verification_uri_complete: String,
    expires_at: DateTime<Utc>,
    interval_secs: u64,
    last_poll_at: Option<Instant>,
}

#[derive(Default)]
struct AuthInner {
    oauth: Option<OAuthCredentials>,
    manual_api_key: Option<String>,
    env_api_key: Option<String>,
    /// 用户显式在设置页保存手动 API Key 时置为 true；显式完成 OAuth 登录或清除手动 Key 时置为 false。
    prefer_manual_key: bool,
    pending: Option<PendingDeviceSession>,
}

pub struct MarketAuthRuntime {
    config_dir: PathBuf,
    inner: RwLock<AuthInner>,
    /// 单飞刷新互斥锁：保证并发请求绝不会持同一个旧 `refresh_token` 同时请求轮换。
    refresh_lock: tokio::sync::Mutex<()>,
}

#[derive(Debug, Clone)]
pub enum DevicePollResult {
    Pending {
        session_id: String,
        user_code: String,
        verification_uri_complete: String,
        expires_in: i64,
        interval_secs: u64,
        next_poll_ms: u64,
        message: String,
    },
    Approved {
        auth: Value,
    },
    Denied {
        message: String,
    },
    Expired {
        message: String,
    },
    NoSession,
}

impl MarketAuthRuntime {
    pub fn open(
        config_dir: &Path,
        saved_manual_key: Option<String>,
        env_api_key: Option<String>,
    ) -> Arc<Self> {
        let (oauth, saved_prefer_manual) = load_persisted_auth(config_dir);
        let prefer_manual_key =
            saved_manual_key.is_some() && (saved_prefer_manual || oauth.is_none());
        Arc::new(Self {
            config_dir: config_dir.to_path_buf(),
            inner: RwLock::new(AuthInner {
                oauth,
                manual_api_key: saved_manual_key,
                env_api_key,
                prefer_manual_key,
                pending: None,
            }),
            refresh_lock: tokio::sync::Mutex::new(()),
        })
    }

    pub fn active_mode(&self) -> &'static str {
        let guard = self.inner.read().unwrap_or_else(|e| e.into_inner());
        if guard.oauth.is_some() && !guard.prefer_manual_key {
            "oauth"
        } else if guard.manual_api_key.is_some() {
            "api_key"
        } else if guard.oauth.is_some() {
            "oauth"
        } else if guard.env_api_key.is_some() {
            "api_key"
        } else {
            "public_preview"
        }
    }

    pub fn has_auth(&self) -> bool {
        self.active_mode() != "public_preview"
    }

    /// 供 `data_gateway::scope` 生成稳定缓存作用域：OAuth 绑定 `tenant_id`，15 分钟刷新令牌后缓存依然 100% 命中。
    pub fn cache_scope_token(&self) -> String {
        let guard = self.inner.read().unwrap_or_else(|e| e.into_inner());
        let mode = if guard.oauth.is_some() && !guard.prefer_manual_key {
            "oauth"
        } else if guard.manual_api_key.is_some() {
            "manual"
        } else if guard.oauth.is_some() {
            "oauth"
        } else if guard.env_api_key.is_some() {
            "env"
        } else {
            "public"
        };
        match mode {
            "oauth" => {
                let tid = guard
                    .oauth
                    .as_ref()
                    .and_then(|o| o.tenant_id.as_deref())
                    .unwrap_or("oauth-tenant");
                format!("oauth:{tid}")
            }
            "manual" => guard.manual_api_key.clone().unwrap_or_default(),
            "env" => guard.env_api_key.clone().unwrap_or_default(),
            _ => String::new(),
        }
    }

    /// 返回前端可安全展示的脱敏认证摘要（严禁包含任何令牌或密钥明文）。
    pub fn public_summary(&self) -> Value {
        let guard = self.inner.read().unwrap_or_else(|e| e.into_inner());
        let mode = if guard.oauth.is_some() && !guard.prefer_manual_key {
            "oauth"
        } else if guard.manual_api_key.is_some() {
            "api_key"
        } else if guard.oauth.is_some() {
            "oauth"
        } else if guard.env_api_key.is_some() {
            "api_key"
        } else {
            "public_preview"
        };
        let key_source = if mode == "api_key" {
            if guard.manual_api_key.is_some() {
                "saved_key"
            } else {
                "env_var"
            }
        } else if mode == "oauth" {
            "oauth"
        } else {
            "none"
        };
        let tenant_id = guard
            .oauth
            .as_ref()
            .and_then(|o| o.tenant_id.as_deref())
            .unwrap_or("");
        let tenant_short = if tenant_id.len() >= 8 {
            format!("{}…{}", &tenant_id[..4], &tenant_id[tenant_id.len() - 4..])
        } else {
            tenant_id.to_owned()
        };
        let oauth_expires_at = guard
            .oauth
            .as_ref()
            .map(|o| o.expires_at.to_rfc3339())
            .unwrap_or_default();
        let pending_code = guard
            .pending
            .as_ref()
            .filter(|p| p.expires_at > Utc::now())
            .map(|p| p.user_code.clone())
            .unwrap_or_default();
        json!({
            "mode": mode,
            "authenticated": mode != "public_preview",
            "key_source": key_source,
            "oauth_connected": guard.oauth.is_some(),
            "oauth_client_id": guard.oauth.as_ref().map(|o| o.client_id.as_str()).unwrap_or(STUDIO_OAUTH_CLIENT_ID),
            "oauth_expires_at": oauth_expires_at,
            "tenant_id_short": tenant_short,
            "has_manual_key": guard.manual_api_key.is_some(),
            "has_env_key": guard.env_api_key.is_some(),
            "pending_user_code": pending_code,
            "storage_mode": secret_vault::storage_mode(),
            "storage_label": secret_vault::storage_label_zh(),
        })
    }

    /// 当用户在设置页显式保存或清除手动 API Key 时同步运行态优先级并持久化落盘（重启后不回退）。
    pub fn set_manual_api_key(&self, key: Option<String>) {
        let cleaned = key.map(|s| s.trim().to_owned()).filter(|s| !s.is_empty());
        let (oauth_snapshot, prefer_manual) = {
            let mut guard = self.inner.write().unwrap_or_else(|e| e.into_inner());
            guard.prefer_manual_key = cleaned.is_some();
            guard.manual_api_key = cleaned;
            (guard.oauth.clone(), guard.prefer_manual_key)
        };
        let _ = persist_auth_file(&self.config_dir, oauth_snapshot.as_ref(), prefer_manual);
    }

    /// 测试或初始化场景显式写入 OAuth 凭据并持久化落盘。
    #[cfg(test)]
    pub fn store_oauth_for_test(&self, creds: OAuthCredentials) -> Result<(), AppError> {
        persist_auth_file(&self.config_dir, Some(&creds), false)?;
        let mut guard = self.inner.write().unwrap_or_else(|e| e.into_inner());
        guard.oauth = Some(creds);
        guard.prefer_manual_key = false;
        Ok(())
    }

    /// 动态解析当前请求可用的 Bearer Token：`Ok(Some((token, is_oauth)))` 或免登 `Ok(None)`。
    /// 若 OAuth 令牌将在 60 秒内过期，自动经单飞锁预刷新。
    pub async fn resolve_bearer(
        &self,
        client: &reqwest::Client,
        market_base: &str,
    ) -> Result<Option<(String, bool)>, AppError> {
        let mode = self.active_mode();
        match mode {
            "public_preview" => Ok(None),
            "api_key" => {
                let guard = self.inner.read().unwrap_or_else(|e| e.into_inner());
                let tok = guard
                    .manual_api_key
                    .clone()
                    .or_else(|| guard.env_api_key.clone());
                Ok(tok.map(|k| (k, false)))
            }
            "oauth" => {
                let (token_now, needs_refresh) = {
                    let guard = self.inner.read().unwrap_or_else(|e| e.into_inner());
                    let Some(ref o) = guard.oauth else {
                        return Ok(None);
                    };
                    let skew = Utc::now() + ChronoDuration::seconds(REFRESH_SKEW_SECS);
                    (o.access_token.clone(), o.expires_at <= skew)
                };
                if !needs_refresh {
                    return Ok(Some((token_now, true)));
                }
                let fresh = self
                    .refresh_oauth_single_flight(client, market_base, Some(&token_now))
                    .await?;
                Ok(Some((fresh, true)))
            }
            _ => Ok(None),
        }
    }

    /// 收到主站 HTTP 401 时触发单飞强制刷新；若其他并发协程已完成轮换则直接复用新令牌。
    pub async fn force_refresh_after_401(
        &self,
        client: &reqwest::Client,
        market_base: &str,
        failed_token: &str,
    ) -> Result<String, AppError> {
        self.refresh_oauth_single_flight(client, market_base, Some(failed_token))
            .await
    }

    async fn refresh_oauth_single_flight(
        &self,
        client: &reqwest::Client,
        market_base: &str,
        expected_old_access: Option<&str>,
    ) -> Result<String, AppError> {
        let _lock = self.refresh_lock.lock().await;
        // 双检锁：等待期间若其他并发请求已经完成令牌轮换且尚未临近过期，直接复用新令牌！
        let current = {
            let guard = self.inner.read().unwrap_or_else(|e| e.into_inner());
            guard.oauth.clone()
        };
        let Some(creds) = current else {
            return Err(oauth_reauth_error(market_base, None));
        };
        let skew = Utc::now() + ChronoDuration::seconds(REFRESH_SKEW_SECS);
        if let Some(old_tok) = expected_old_access
            && creds.access_token != old_tok
            && creds.expires_at > skew
        {
            return Ok(creds.access_token);
        }

        let token_url = format!("{}/v1/oauth/token", market_base.trim_end_matches('/'));
        let resp = client
            .post(&token_url)
            .timeout(Duration::from_secs(15))
            .form(&[
                ("client_id", creds.client_id.as_str()),
                ("grant_type", "refresh_token"),
                ("refresh_token", creds.refresh_token.as_str()),
            ])
            .send()
            .await
            .map_err(|_| {
                AppError::unavailable(
                    "oauth_refresh_network_failed",
                    "刷新官网登录授权时网络连接失败，请稍后重试",
                )
            })?;
        let status = resp.status();
        let body = bounded_json(resp, 64 * 1024).await.unwrap_or(Value::Null);
        if !status.is_success() {
            let err_code = body["error"].as_str().unwrap_or("");
            if matches!(
                err_code,
                "invalid_grant" | "access_denied" | "invalid_client" | "expired_token"
            ) || status == StatusCode::UNAUTHORIZED
            {
                self.clear_local_oauth_only();
                return Err(oauth_reauth_error(
                    market_base,
                    Some(
                        "当前 SparkData 账号授权已过期或在官网被撤销，请重新一键授权登录（本机策略与配置不会丢失）",
                    ),
                ));
            }
            return Err(AppError::unavailable(
                "oauth_refresh_failed",
                "刷新官网登录授权暂时未成功，请稍后重试",
            ));
        }

        let Some(new_access) = body["access_token"]
            .as_str()
            .map(str::trim)
            .filter(|s| !s.is_empty())
        else {
            return Err(AppError::unavailable(
                "oauth_refresh_invalid",
                "官网返回的刷新令牌格式不完整",
            ));
        };
        let Some(new_refresh) = body["refresh_token"]
            .as_str()
            .map(str::trim)
            .filter(|s| !s.is_empty())
        else {
            return Err(AppError::unavailable(
                "oauth_refresh_invalid",
                "官网返回的轮换刷新令牌缺失",
            ));
        };
        let expires_in = body["expires_in"].as_i64().unwrap_or(900).clamp(60, 86_400);
        // 若首次登录时 tenant_id 因网络抖动未采集到，则在令牌刷新时自动补采一次以稳定租户缓存隔离
        let (tenant_id, account_user_id) = if creds.tenant_id.is_none() {
            let (tid, uid) = fetch_oauth_identity(client, market_base, new_access).await;
            (
                tid.or(creds.tenant_id.clone()),
                uid.or(creds.account_user_id.clone()),
            )
        } else {
            (creds.tenant_id.clone(), creds.account_user_id.clone())
        };
        let updated = OAuthCredentials {
            access_token: new_access.to_owned(),
            refresh_token: new_refresh.to_owned(),
            expires_at: Utc::now() + ChronoDuration::seconds(expires_in),
            tenant_id,
            account_user_id,
            client_id: creds.client_id.clone(),
        };
        // 写盘前二次核验：确保未被登出清空后再落盘写回，杜绝凭据复活竞态
        let (still_present, prefer_manual) = {
            let guard = self.inner.read().unwrap_or_else(|e| e.into_inner());
            (guard.oauth.is_some(), guard.prefer_manual_key)
        };
        if !still_present {
            return Err(oauth_reauth_error(market_base, None));
        }
        persist_auth_file(&self.config_dir, Some(&updated), prefer_manual)?;
        {
            let mut guard = self.inner.write().unwrap_or_else(|e| e.into_inner());
            if guard.oauth.is_none() {
                let keep_prefer = guard.manual_api_key.is_some() && guard.prefer_manual_key;
                drop(guard);
                let _ = persist_auth_file(&self.config_dir, None, keep_prefer);
                return Err(oauth_reauth_error(market_base, None));
            }
            guard.oauth = Some(updated.clone());
        }
        Ok(updated.access_token)
    }

    /// 若当前处于 OAuth 模式且缺少 `tenant_id`（首次登录网络偶发超时场景），尝试零计费补采并持久化。
    pub async fn ensure_oauth_identity(&self, client: &reqwest::Client, market_base: &str) {
        let _lock = self.refresh_lock.lock().await;
        let maybe_token = {
            let guard = self.inner.read().unwrap_or_else(|e| e.into_inner());
            guard
                .oauth
                .as_ref()
                .filter(|o| o.tenant_id.is_none())
                .map(|o| o.access_token.clone())
        };
        let Some(access_token) = maybe_token else {
            return;
        };
        let (tid, uid) = fetch_oauth_identity(client, market_base, &access_token).await;
        if tid.is_none() && uid.is_none() {
            return;
        }
        let updated_pair = {
            let mut guard = self.inner.write().unwrap_or_else(|e| e.into_inner());
            if let Some(ref mut o) = guard.oauth {
                if o.tenant_id.is_none() {
                    o.tenant_id = tid;
                }
                if o.account_user_id.is_none() {
                    o.account_user_id = uid;
                }
                Some((o.clone(), guard.prefer_manual_key))
            } else {
                None
            }
        };
        if let Some((creds, prefer_manual)) = updated_pair {
            let _ = persist_auth_file(&self.config_dir, Some(&creds), prefer_manual);
        }
    }

    /// 启动 RFC 8628 设备授权流程，返回确认码与经严格同源校验的官网授权链接（不暴露 `device_code`）。
    pub async fn start_device_login(
        &self,
        client: &reqwest::Client,
        market_base: &str,
    ) -> Result<Value, AppError> {
        let url = format!("{}/v1/oauth/device/code", market_base.trim_end_matches('/'));
        let resp = client
            .post(&url)
            .timeout(Duration::from_secs(15))
            .form(&[
                ("client_id", STUDIO_OAUTH_CLIENT_ID),
                ("scope", OAUTH_SCOPE),
            ])
            .send()
            .await
            .map_err(|_| {
                AppError::unavailable(
                    "oauth_device_network_failed",
                    "无法连接 SparkData 官网授权服务，请检查网络后重试",
                )
            })?;
        let status = resp.status();
        let body = bounded_json(resp, 64 * 1024).await.unwrap_or(Value::Null);
        if !status.is_success() {
            let err_code = body["error"].as_str().unwrap_or("");
            if err_code == "slow_down" || status == StatusCode::TOO_MANY_REQUESTS {
                return Err(AppError::new(
                    StatusCode::TOO_MANY_REQUESTS,
                    "oauth_slow_down",
                    "申请授权码过于频繁，请稍候片刻再试",
                ));
            }
            return Err(AppError::unavailable(
                "oauth_device_start_failed",
                "暂时无法发起官网 OAuth 登录授权，请稍后重试或改用手动 API Key",
            ));
        }

        let device_code = body["device_code"]
            .as_str()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .ok_or_else(|| AppError::unavailable("oauth_device_invalid", "官网未返回设备授权码"))?
            .to_owned();
        let user_code = body["user_code"]
            .as_str()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .ok_or_else(|| AppError::unavailable("oauth_device_invalid", "官网未返回确认码"))?
            .to_owned();
        let raw_uri = body["verification_uri"]
            .as_str()
            .ok_or_else(|| AppError::unavailable("oauth_device_invalid", "官网未返回授权页地址"))?;
        let verification_uri = validate_same_origin_url(raw_uri, market_base).map_err(|_| {
            AppError::unavailable(
                "oauth_origin_mismatch",
                "授权页地址与官方域名不一致，已拦截",
            )
        })?;
        let raw_complete = body["verification_uri_complete"]
            .as_str()
            .unwrap_or(&verification_uri);
        let verification_uri_complete = validate_same_origin_url(raw_complete, market_base)
            .map_err(|_| {
                AppError::unavailable(
                    "oauth_origin_mismatch",
                    "授权跳转链接与官方域名不一致，已拦截",
                )
            })?;
        let expires_in = body["expires_in"].as_i64().unwrap_or(600).clamp(60, 1800);
        let interval_secs = body["interval"].as_u64().unwrap_or(5).clamp(2, 30);
        let session_id = uuid::Uuid::new_v4().to_string();

        let pending = PendingDeviceSession {
            session_id: session_id.clone(),
            device_code,
            user_code: user_code.clone(),
            verification_uri_complete: verification_uri_complete.clone(),
            expires_at: Utc::now() + ChronoDuration::seconds(expires_in),
            interval_secs,
            last_poll_at: None,
        };
        {
            let mut guard = self.inner.write().unwrap_or_else(|e| e.into_inner());
            guard.pending = Some(pending);
        }

        Ok(json!({
            "session_id": session_id,
            "user_code": user_code,
            "verification_uri": verification_uri,
            "verification_uri_complete": verification_uri_complete,
            "expires_in": expires_in,
            "interval": interval_secs,
            "status": "pending",
        }))
    }

    /// 轮询设备授权结果（严格遵守 `interval` 与 `slow_down` 退避，授权通过后自动核验 `/v1/cli/auth/status` 并加密落盘）。
    pub async fn poll_device_login(
        &self,
        client: &reqwest::Client,
        market_base: &str,
        session_id: &str,
    ) -> Result<DevicePollResult, AppError> {
        // 单写锁原子临界区：合并会话校验、过期判断、节流间隔检查与 last_poll_at 更新，杜绝并发双发
        let sess = {
            let mut guard = self.inner.write().unwrap_or_else(|e| e.into_inner());
            let Some(p) = guard.pending.as_mut() else {
                return Ok(DevicePollResult::NoSession);
            };
            if !session_id.is_empty() && p.session_id != session_id {
                return Ok(DevicePollResult::NoSession);
            }
            let now = Utc::now();
            if p.expires_at <= now {
                guard.pending = None;
                return Ok(DevicePollResult::Expired {
                    message: "本次授权确认码已过期，请重新点击登录获取新确认码".into(),
                });
            }
            let remain_secs = (p.expires_at - now).num_seconds().max(0);
            let min_wait = Duration::from_millis(p.interval_secs * 1000 + 150);
            if let Some(last) = p.last_poll_at {
                let elapsed = last.elapsed();
                if elapsed < min_wait {
                    let next_poll_ms = min_wait.saturating_sub(elapsed).as_millis().max(250) as u64;
                    return Ok(DevicePollResult::Pending {
                        session_id: p.session_id.clone(),
                        user_code: p.user_code.clone(),
                        verification_uri_complete: p.verification_uri_complete.clone(),
                        expires_in: remain_secs,
                        interval_secs: p.interval_secs,
                        next_poll_ms,
                        message: "正在等待官网授权确认，确认后将自动关闭小窗并登录…".into(),
                    });
                }
            }
            p.last_poll_at = Some(Instant::now());
            p.clone()
        };
        let remain_secs = (sess.expires_at - Utc::now()).num_seconds().max(0);

        let token_url = format!("{}/v1/oauth/token", market_base.trim_end_matches('/'));
        let resp = client
            .post(&token_url)
            .timeout(Duration::from_secs(15))
            .form(&[
                ("client_id", STUDIO_OAUTH_CLIENT_ID),
                ("grant_type", DEVICE_GRANT_TYPE),
                ("device_code", sess.device_code.as_str()),
            ])
            .send()
            .await
            .map_err(|_| {
                AppError::unavailable(
                    "oauth_poll_network_failed",
                    "轮询官网授权状态时网络暂时中断，将自动重试",
                )
            })?;
        let status = resp.status();
        let body = bounded_json(resp, 64 * 1024).await.unwrap_or(Value::Null);

        if !status.is_success() {
            let err_code = body["error"].as_str().unwrap_or("");
            return match err_code {
                "authorization_pending" => {
                    {
                        let mut guard = self.inner.write().unwrap_or_else(|e| e.into_inner());
                        if let Some(ref mut p) = guard.pending
                            && p.session_id == sess.session_id
                        {
                            p.last_poll_at = Some(Instant::now());
                        }
                    }
                    Ok(DevicePollResult::Pending {
                        session_id: sess.session_id,
                        user_code: sess.user_code,
                        verification_uri_complete: sess.verification_uri_complete,
                        expires_in: remain_secs,
                        interval_secs: sess.interval_secs,
                        next_poll_ms: sess.interval_secs * 1000 + 150,
                        message: "在弹出的官网小窗中点击允许后，本窗口将自动完成登录…".into(),
                    })
                }
                "slow_down" => {
                    let next_interval = (sess.interval_secs + 5).min(30);
                    {
                        let mut guard = self.inner.write().unwrap_or_else(|e| e.into_inner());
                        if let Some(ref mut p) = guard.pending
                            && p.session_id == sess.session_id
                        {
                            p.interval_secs = next_interval;
                            p.last_poll_at = Some(Instant::now());
                        }
                    }
                    Ok(DevicePollResult::Pending {
                        session_id: sess.session_id,
                        user_code: sess.user_code,
                        verification_uri_complete: sess.verification_uri_complete,
                        expires_in: remain_secs,
                        interval_secs: next_interval,
                        next_poll_ms: next_interval * 1000 + 250,
                        message: "正在温和放缓轮询间隔，等待你在浏览器完成确认…".into(),
                    })
                }
                "access_denied" => {
                    self.cancel_device_login();
                    Ok(DevicePollResult::Denied {
                        message: "你已在官网页面拒绝本次授权请求".into(),
                    })
                }
                "expired_token" | "invalid_grant" => {
                    self.cancel_device_login();
                    Ok(DevicePollResult::Expired {
                        message: "授权码已过期或失效，请重新发起一键登录".into(),
                    })
                }
                _ => Err(AppError::unavailable(
                    "oauth_poll_failed",
                    "官网授权确认返回异常状态，请重试",
                )),
            };
        }

        let access_token = body["access_token"]
            .as_str()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .ok_or_else(|| AppError::unavailable("oauth_token_invalid", "官网未返回有效访问令牌"))?
            .to_owned();
        let refresh_token = body["refresh_token"]
            .as_str()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .ok_or_else(|| AppError::unavailable("oauth_token_invalid", "官网未返回有效刷新令牌"))?
            .to_owned();
        let expires_in = body["expires_in"].as_i64().unwrap_or(900).clamp(60, 86_400);

        // 零计费查询 `/v1/cli/auth/status` 获取稳定 tenant_id（用于本机行情缓存作用域隔离）
        let (tenant_id, account_user_id) =
            fetch_oauth_identity(client, market_base, &access_token).await;

        let creds = OAuthCredentials {
            access_token,
            refresh_token,
            expires_at: Utc::now() + ChronoDuration::seconds(expires_in),
            tenant_id,
            account_user_id,
            client_id: STUDIO_OAUTH_CLIENT_ID.to_owned(),
        };
        persist_auth_file(&self.config_dir, Some(&creds), false)?;
        {
            let mut guard = self.inner.write().unwrap_or_else(|e| e.into_inner());
            guard.oauth = Some(creds);
            guard.prefer_manual_key = false;
            guard.pending = None;
        }
        Ok(DevicePollResult::Approved {
            auth: self.public_summary(),
        })
    }

    pub fn cancel_device_login(&self) {
        let mut guard = self.inner.write().unwrap_or_else(|e| e.into_inner());
        guard.pending = None;
    }

    fn clear_local_oauth_only(&self) {
        let keep_prefer = {
            let mut guard = self.inner.write().unwrap_or_else(|e| e.into_inner());
            guard.oauth = None;
            guard.pending = None;
            guard.prefer_manual_key = guard.manual_api_key.is_some();
            guard.prefer_manual_key
        };
        let _ = persist_auth_file(&self.config_dir, None, keep_prefer);
    }

    /// 退出 OAuth 登录：持单飞刷新互斥锁串行化，杜绝与后台并发令牌刷新产生“登出复活”竞态。
    pub async fn logout_oauth(&self, client: &reqwest::Client, market_base: &str) -> (bool, Value) {
        let _lock = self.refresh_lock.lock().await;
        let existing = {
            let guard = self.inner.read().unwrap_or_else(|e| e.into_inner());
            guard.oauth.clone()
        };
        let mut revoked_remote = false;
        if let Some(creds) = existing {
            let revoke_url = format!("{}/v1/oauth/revoke", market_base.trim_end_matches('/'));
            if let Ok(resp) = client
                .post(&revoke_url)
                .timeout(Duration::from_secs(10))
                .form(&[
                    ("client_id", creds.client_id.as_str()),
                    ("token", creds.refresh_token.as_str()),
                ])
                .send()
                .await
            {
                revoked_remote = resp.status().is_success();
            }
        }
        self.clear_local_oauth_only();
        (revoked_remote, self.public_summary())
    }
}

async fn fetch_oauth_identity(
    client: &reqwest::Client,
    market_base: &str,
    access_token: &str,
) -> (Option<String>, Option<String>) {
    let url = format!("{}/v1/cli/auth/status", market_base.trim_end_matches('/'));
    let Ok(resp) = client
        .get(&url)
        .timeout(Duration::from_secs(8))
        .bearer_auth(access_token)
        .send()
        .await
    else {
        return (None, None);
    };
    if !resp.status().is_success() {
        return (None, None);
    }
    let Ok(val) = bounded_json(resp, 32 * 1024).await else {
        return (None, None);
    };
    let tenant_id = val["data"]["tenant_id"]
        .as_str()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned);
    let account_user_id = val["data"]["account_user_id"]
        .as_str()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned);
    (tenant_id, account_user_id)
}

fn decode_disk_oauth_record(rec: DiskOAuthRecord) -> Option<OAuthCredentials> {
    let access_token = secret_vault::open_secret(&rec.access_token).ok()?;
    let refresh_token = secret_vault::open_secret(&rec.refresh_token).ok()?;
    if access_token.trim().is_empty() || refresh_token.trim().is_empty() {
        return None;
    }
    let expires_at = DateTime::parse_from_rfc3339(rec.expires_at.trim())
        .ok()
        .map(|d| d.with_timezone(&Utc))
        .unwrap_or_else(|| Utc::now() - ChronoDuration::seconds(1));
    let client_id = if rec.client_id.trim().is_empty() {
        STUDIO_OAUTH_CLIENT_ID.to_owned()
    } else {
        rec.client_id.trim().to_owned()
    };
    Some(OAuthCredentials {
        access_token,
        refresh_token,
        expires_at,
        tenant_id: rec.tenant_id,
        account_user_id: rec.account_user_id,
        client_id,
    })
}

fn load_persisted_auth(config_dir: &Path) -> (Option<OAuthCredentials>, bool) {
    let path = config_dir.join(AUTH_FILE_NAME);
    if !path.is_file() {
        return (None, false);
    }
    let Ok(val) = storage::read_json(&path) else {
        return (None, false);
    };
    // 兼容旧版平铺结构，同时支持新版包装结构（含持久化 prefer_manual_key 标志）
    if val.get("access_token").is_some() {
        let oauth = serde_json::from_value::<DiskOAuthRecord>(val)
            .ok()
            .and_then(decode_disk_oauth_record);
        return (oauth, false);
    }
    let Ok(file) = serde_json::from_value::<DiskMarketAuthFile>(val) else {
        return (None, false);
    };
    let oauth = file.oauth.and_then(decode_disk_oauth_record);
    (oauth, file.prefer_manual_key)
}

fn persist_auth_file(
    config_dir: &Path,
    creds: Option<&OAuthCredentials>,
    prefer_manual_key: bool,
) -> Result<(), AppError> {
    let path = config_dir.join(AUTH_FILE_NAME);
    if creds.is_none() && !prefer_manual_key {
        let _ = fs::remove_file(path);
        return Ok(());
    }
    config::private_dir(config_dir)
        .map_err(|_| AppError::unavailable("storage_failed", "无法初始化本机授权配置目录"))?;
    let oauth = match creds {
        Some(c) => {
            let sealed_access = secret_vault::seal_secret(&c.access_token)
                .map_err(|_| AppError::unavailable("storage_failed", "无法安全封装访问令牌"))?;
            let sealed_refresh = secret_vault::seal_secret(&c.refresh_token)
                .map_err(|_| AppError::unavailable("storage_failed", "无法安全封装刷新令牌"))?;
            Some(DiskOAuthRecord {
                access_token: sealed_access,
                refresh_token: sealed_refresh,
                expires_at: c.expires_at.to_rfc3339(),
                tenant_id: c.tenant_id.clone(),
                account_user_id: c.account_user_id.clone(),
                client_id: c.client_id.clone(),
            })
        }
        None => None,
    };
    let disk = DiskMarketAuthFile {
        oauth,
        prefer_manual_key,
    };
    let val = serde_json::to_value(&disk)
        .map_err(|_| AppError::unavailable("storage_failed", "无法序列化本机授权凭据"))?;
    storage::write_json(&path, &val)
}

/// 严格校验目标 URL 与期望官方基址同源（scheme + host + port 一致，且无控制字符或内嵌 userinfo）。
pub fn validate_same_origin_url(raw_url: &str, expected_base: &str) -> Result<String, String> {
    let candidate = raw_url.trim();
    if candidate.is_empty()
        || candidate.len() > 2048
        || candidate
            .chars()
            .any(|c| c.is_control() || c.is_whitespace() || matches!(c, '"' | '\'' | '`'))
    {
        return Err("invalid_url_chars".into());
    }
    let parsed = reqwest::Url::parse(candidate).map_err(|_| "invalid_url")?;
    let base = reqwest::Url::parse(expected_base.trim()).map_err(|_| "invalid_base")?;
    if !parsed.username().is_empty() || parsed.password().is_some() {
        return Err("userinfo_forbidden".into());
    }
    if parsed.scheme() != base.scheme()
        || parsed.host_str() != base.host_str()
        || parsed.port_or_known_default() != base.port_or_known_default()
    {
        return Err("origin_mismatch".into());
    }
    Ok(parsed.to_string())
}

/// 白名单校验允许由前端请求拉起系统浏览器的官方外部链接（防止开放重定向与命令注入）。
pub fn validate_allowed_studio_external_url(raw_url: &str, market_base: &str) -> Option<String> {
    let safe = validate_same_origin_url(raw_url, market_base).ok()?;
    let parsed = reqwest::Url::parse(&safe).ok()?;
    let path = parsed.path();
    let allowed = path == "/plans"
        || path.starts_with("/plans/")
        || path == "/en/plans"
        || path.starts_with("/en/plans/")
        || path == "/oauth/studio"
        || path == "/en/oauth/studio"
        || path == "/auth"
        || path == "/en/auth"
        || path == "/data"
        || path == "/api-reference"
        || path.starts_with("/console");
    if allowed { Some(safe) } else { None }
}

/// 生成带官方付费模块白名单预选参数的官网订阅深链（非白名单编码自动回退 `/plans`）。
pub fn build_plans_url_for_module(market_base: &str, module_code: Option<&str>) -> String {
    let base = market_base.trim_end_matches('/');
    if let Some(code) = module_code
        .map(str::trim)
        .filter(|c| PAID_MODULE_WHITELIST.contains(c))
    {
        format!("{base}/plans?product=module:{code}")
    } else {
        format!("{base}/plans")
    }
}

/// 生成统一结构化前端升级/登录弹窗载荷（供 `not_in_free_pool` / `free_quota_exceeded` /
/// `module_not_subscribed` / `rate_limited` / `batch_too_large` / `oauth_reauth_required` 共用）。
pub fn build_upgrade_prompt(
    reason: &str,
    market_base: &str,
    module_code: Option<&str>,
    retry_after_secs: Option<i64>,
    detail_override: Option<&str>,
) -> Value {
    let base = market_base.trim_end_matches('/');
    let clean_mod = module_code
        .map(str::trim)
        .filter(|c| PAID_MODULE_WHITELIST.contains(c));
    let mod_name = clean_mod
        .and_then(crate::catalog_sync::module_name_zh)
        .unwrap_or("");
    match reason {
        "not_in_free_pool" | "market_key_missing" => json!({
            "kind": "login_required",
            "reason": reason,
            "title": "免费登录 SparkData 账号，解锁全市场 A 股与 ETF",
            "detail": detail_override.unwrap_or("当前为免登公开预览模式（仅含 11 只示例标的）。使用 SparkData 账号免费一键登录（¥0），即刻直查全市场历史日线并切换账号级配额。"),
            "primary_action": "oauth_login",
            "primary_label": "⚡ 用 SparkData 账号一键登录",
            "upgrade_url": format!("{base}/auth?mode=signup"),
            "missing_module": Value::Null,
            "missing_module_name": Value::Null,
            "retry_after_secs": Value::Null,
        }),
        "free_quota_exceeded" | "free_pool_suspended" => json!({
            "kind": "login_required",
            "reason": reason,
            "title": "免登公开试查额度已用完，免费登录即刻恢复",
            "detail": detail_override.unwrap_or("匿名试查按 IP 限额已达上限。免费一键登录 SparkData 账号（¥0）即可切换为账号级配额（20 次/分、全市场直查、不限总调用次数）。"),
            "primary_action": "oauth_login",
            "primary_label": "⚡ 免费登录并继续",
            "upgrade_url": format!("{base}/auth?mode=signup"),
            "missing_module": Value::Null,
            "missing_module_name": Value::Null,
            "retry_after_secs": retry_after_secs,
        }),
        "module_not_subscribed" | "feature_not_purchased" => {
            let title = if mod_name.is_empty() {
                "当前账号尚未开通该数据模块".to_owned()
            } else {
                format!("开通「{mod_name}」模块后即可继续")
            };
            let detail = detail_override.map(str::to_owned).unwrap_or_else(|| {
                if mod_name.is_empty() {
                    "该功能所需的数据模块尚未在当前账号下开通。前往官网按需订阅后，回到本窗口点击刷新即可立即继续，无需重启或重新登录。".to_owned()
                } else {
                    format!("当前账号尚未开通「{mod_name}」模块。点击下方按钮将在系统浏览器直达已预选该模块的订阅页，买完切回本窗口即可自动解锁并继续。")
                }
            });
            json!({
                "kind": "subscribe_module",
                "reason": reason,
                "title": title,
                "detail": detail,
                "primary_action": "open_plans",
                "primary_label": if mod_name.is_empty() { "前往官网开通模块 →".to_owned() } else { format!("前往官网开通「{mod_name}」→") },
                "upgrade_url": build_plans_url_for_module(base, clean_mod),
                "missing_module": clean_mod,
                "missing_module_name": if mod_name.is_empty() { Value::Null } else { json!(mod_name) },
                "retry_after_secs": Value::Null,
            })
        }
        "rate_limited" | "batch_too_large" => {
            let wait = retry_after_secs.unwrap_or(30).max(1);
            let title = if reason == "batch_too_large" {
                "当前档位单批标的数已达上限"
            } else {
                "当前档位请求速率已达上限"
            };
            let detail = detail_override.map(str::to_owned).unwrap_or_else(|| {
                if reason == "batch_too_large" {
                    "本次批量请求的标的数超出当前账号档位上限。你可以缩减单次标的数，或前往官网升级更高配额档位后回来继续。".to_owned()
                } else {
                    format!("当前账号触发频控保护，可等待 {wait} 秒后自动重试，或前往官网升级更高频率档位后立即继续。")
                }
            });
            json!({
                "kind": "upgrade_quota",
                "reason": reason,
                "title": title,
                "detail": detail,
                "primary_action": "open_plans",
                "primary_label": "前往官网升级配额档 →",
                "upgrade_url": format!("{base}/plans"),
                "missing_module": Value::Null,
                "missing_module_name": Value::Null,
                "retry_after_secs": if reason == "rate_limited" { json!(wait) } else { Value::Null },
            })
        }
        "oauth_reauth_required" => json!({
            "kind": "reauth_required",
            "reason": reason,
            "title": "官网授权已失效，请重新一键登录",
            "detail": detail_override.unwrap_or("当前 SparkData 账号授权已过期或在官网被撤销，请重新一键授权（本机策略、交易宪法与记录均安全保留）。"),
            "primary_action": "oauth_login",
            "primary_label": "⚡ 重新一键登录",
            "upgrade_url": format!("{base}/oauth/studio"),
            "missing_module": Value::Null,
            "missing_module_name": Value::Null,
            "retry_after_secs": Value::Null,
        }),
        _ => json!({
            "kind": "subscribe_module",
            "reason": reason,
            "title": "请核对 SparkData 账号权限与配额",
            "detail": detail_override.unwrap_or("当前请求受账号权限或额度限制，可前往官网核对订阅后回到本窗口继续。"),
            "primary_action": "open_plans",
            "primary_label": "前往官网查看方案 →",
            "upgrade_url": format!("{base}/plans"),
            "missing_module": clean_mod,
            "missing_module_name": if mod_name.is_empty() { Value::Null } else { json!(mod_name) },
            "retry_after_secs": retry_after_secs,
        }),
    }
}

pub fn oauth_reauth_error(market_base: &str, detail_override: Option<&str>) -> AppError {
    let msg = detail_override.unwrap_or("当前 SparkData 账号授权已失效，请重新一键登录");
    AppError::new(StatusCode::UNAUTHORIZED, "oauth_reauth_required", msg).with_upgrade_prompt(
        build_upgrade_prompt("oauth_reauth_required", market_base, None, None, Some(msg)),
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::{Router, routing::post};
    use std::sync::atomic::{AtomicUsize, Ordering};

    #[test]
    fn same_origin_and_external_url_whitelists_block_open_redirects_and_injections() {
        let base = "https://spark-data.cn";
        assert!(
            validate_same_origin_url(
                "https://spark-data.cn/oauth/studio?user_code=ABCD-1234",
                base
            )
            .is_ok()
        );
        assert!(validate_same_origin_url("https://evil.example/oauth/studio", base).is_err());
        assert!(
            validate_same_origin_url("https://user:pass@spark-data.cn/oauth/studio", base).is_err()
        );
        assert!(validate_same_origin_url("http://spark-data.cn/oauth/studio", base).is_err());
        assert!(validate_same_origin_url("https://spark-data.cn/plans\r\ncalc", base).is_err());

        assert_eq!(
            build_plans_url_for_module(base, Some("financial")),
            "https://spark-data.cn/plans?product=module:financial"
        );
        assert_eq!(
            build_plans_url_for_module(base, Some("financial&evil=1")),
            "https://spark-data.cn/plans"
        );
        assert_eq!(
            validate_allowed_studio_external_url(
                "https://spark-data.cn/plans?product=module:capital",
                base
            )
            .as_deref(),
            Some("https://spark-data.cn/plans?product=module:capital")
        );
        assert!(
            validate_allowed_studio_external_url("https://spark-data.cn/admin", base).is_none()
        );
        assert!(validate_allowed_studio_external_url("https://other.cn/plans", base).is_none());
    }

    #[test]
    fn upgrade_prompts_cover_all_conversion_and_reauth_flows() {
        let base = "https://spark-data.cn";
        let p_mod =
            build_upgrade_prompt("module_not_subscribed", base, Some("financial"), None, None);
        assert_eq!(p_mod["kind"], "subscribe_module");
        assert_eq!(
            p_mod["upgrade_url"],
            "https://spark-data.cn/plans?product=module:financial"
        );
        assert_eq!(p_mod["missing_module"], "financial");
        assert_eq!(p_mod["missing_module_name"], "财务与基本面");

        let p_free = build_upgrade_prompt("not_in_free_pool", base, None, None, None);
        assert_eq!(p_free["kind"], "login_required");
        assert_eq!(p_free["primary_action"], "oauth_login");

        let p_rate = build_upgrade_prompt("rate_limited", base, None, Some(42), None);
        assert_eq!(p_rate["kind"], "upgrade_quota");
        assert_eq!(p_rate["retry_after_secs"], 42);
        assert_eq!(p_rate["upgrade_url"], "https://spark-data.cn/plans");
    }

    #[tokio::test]
    async fn single_flight_refresh_executes_exactly_once_under_concurrency_and_keeps_cache_scope_stable()
     {
        let refresh_hits = Arc::new(AtomicUsize::new(0));
        let hits_clone = refresh_hits.clone();
        let app = Router::new().route(
            "/v1/oauth/token",
            post(move || {
                let c = hits_clone.clone();
                async move {
                    tokio::time::sleep(Duration::from_millis(40)).await;
                    let n = c.fetch_add(1, Ordering::SeqCst) + 1;
                    axum::Json(json!({
                        "access_token": format!("sda_fresh_token_{n}"),
                        "refresh_token": format!("sdr_fresh_refresh_{n}"),
                        "token_type": "Bearer",
                        "expires_in": 900,
                        "scope": "market-data:read"
                    }))
                }
            }),
        );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server_task = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let root = std::env::temp_dir().join(format!("sd-oauth-test-{}", uuid::Uuid::new_v4()));
        let auth = MarketAuthRuntime::open(&root, None, Some("spk_env_fallback".into()));
        auth.store_oauth_for_test(OAuthCredentials {
            access_token: "sda_expiring_old".into(),
            refresh_token: "sdr_initial_old".into(),
            expires_at: Utc::now() + ChronoDuration::seconds(10),
            tenant_id: Some("11111111-2222-3333-4444-555555555555".into()),
            account_user_id: Some("user-01".into()),
            client_id: STUDIO_OAUTH_CLIENT_ID.into(),
        })
        .unwrap();

        // 显式 OAuth 必须优先于环境变量 API Key，且缓存作用域绑定稳定 tenant_id
        assert_eq!(auth.active_mode(), "oauth");
        let scope_before = auth.cache_scope_token();
        assert_eq!(scope_before, "oauth:11111111-2222-3333-4444-555555555555");

        let client = reqwest::Client::new();
        let base = format!("http://{addr}");
        let mut futs = Vec::new();
        for _ in 0..10 {
            let a = auth.clone();
            let cl = client.clone();
            let b = base.clone();
            futs.push(tokio::spawn(async move { a.resolve_bearer(&cl, &b).await }));
        }
        for f in futs {
            let res = f.await.unwrap().unwrap().unwrap();
            assert_eq!(res.0, "sda_fresh_token_1");
            assert!(res.1);
        }
        assert_eq!(refresh_hits.load(Ordering::SeqCst), 1);
        // 令牌轮换后缓存作用域保持不变，不令本机行情缓存失效
        assert_eq!(auth.cache_scope_token(), scope_before);

        // 重启后可从受保护文件恢复最新轮换令牌（绝不暴露明文在 public_summary）
        let reloaded = MarketAuthRuntime::open(&root, None, None);
        assert_eq!(reloaded.active_mode(), "oauth");
        let summary_str = reloaded.public_summary().to_string();
        assert!(!summary_str.contains("sda_fresh_token_1"));
        assert!(!summary_str.contains("sdr_fresh_refresh_1"));

        server_task.abort();
        let _ = fs::remove_dir_all(&root);
    }

    #[tokio::test]
    async fn terminal_refresh_error_wipes_dead_oauth_and_emits_reauth_upgrade_prompt() {
        let app = Router::new().route(
            "/v1/oauth/token",
            post(|| async {
                (
                    StatusCode::BAD_REQUEST,
                    axum::Json(json!({"error": "invalid_grant"})),
                )
            }),
        );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server_task = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let root = std::env::temp_dir().join(format!("sd-oauth-revoke-{}", uuid::Uuid::new_v4()));
        let auth = MarketAuthRuntime::open(&root, None, None);
        auth.store_oauth_for_test(OAuthCredentials {
            access_token: "sda_dead_old".into(),
            refresh_token: "sdr_dead_old".into(),
            expires_at: Utc::now() - ChronoDuration::seconds(10),
            tenant_id: Some("tenant-dead".into()),
            account_user_id: None,
            client_id: STUDIO_OAUTH_CLIENT_ID.into(),
        })
        .unwrap();
        assert!(root.join(AUTH_FILE_NAME).is_file());

        let client = reqwest::Client::new();
        let base = format!("http://{addr}");
        let err = auth
            .force_refresh_after_401(&client, &base, "sda_dead_old")
            .await
            .expect_err("must return reauth error");
        assert_eq!(err.code, "oauth_reauth_required");
        let prompt = err.upgrade_prompt.expect("reauth upgrade prompt");
        assert_eq!(prompt["kind"], "reauth_required");
        assert_eq!(prompt["primary_action"], "oauth_login");
        assert_eq!(auth.active_mode(), "public_preview");
        assert!(!root.join(AUTH_FILE_NAME).exists());

        server_task.abort();
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn manual_key_preference_persists_across_reload_and_clears_on_oauth() {
        let root = std::env::temp_dir().join(format!("sd-oauth-pref-{}", uuid::Uuid::new_v4()));
        let auth = MarketAuthRuntime::open(&root, Some("manual_demo_key_1".into()), None);
        // 1) 初始仅有手动 Key -> api_key
        assert_eq!(auth.active_mode(), "api_key");

        // 2) 完成 OAuth 登录 -> 切换为 oauth 且重启保持 oauth
        auth.store_oauth_for_test(OAuthCredentials {
            access_token: "sda_pref_tok".into(),
            refresh_token: "sdr_pref_tok".into(),
            expires_at: Utc::now() + ChronoDuration::minutes(15),
            tenant_id: Some("tenant-pref-1234".into()),
            account_user_id: None,
            client_id: STUDIO_OAUTH_CLIENT_ID.into(),
        })
        .unwrap();
        assert_eq!(auth.active_mode(), "oauth");
        let reloaded_oauth = MarketAuthRuntime::open(&root, Some("manual_demo_key_1".into()), None);
        assert_eq!(reloaded_oauth.active_mode(), "oauth");

        // 3) 显式在设置页保存手动 Key -> 切至 api_key 且持久化，重启后仍保持 api_key（不再静默回退 OAuth）
        reloaded_oauth.set_manual_api_key(Some("manual_demo_key_2".into()));
        assert_eq!(reloaded_oauth.active_mode(), "api_key");
        let reloaded_manual =
            MarketAuthRuntime::open(&root, Some("manual_demo_key_2".into()), None);
        assert_eq!(reloaded_manual.active_mode(), "api_key");

        // 4) 清除手动 Key -> 优雅回退至仍在磁盘的 OAuth 登录态
        reloaded_manual.set_manual_api_key(None);
        assert_eq!(reloaded_manual.active_mode(), "oauth");
        let reloaded_after_clear = MarketAuthRuntime::open(&root, None, None);
        assert_eq!(reloaded_after_clear.active_mode(), "oauth");

        let _ = fs::remove_dir_all(&root);
    }

    #[tokio::test]
    async fn logout_oauth_serializes_with_inflight_refresh_and_never_resurrects_credentials() {
        let app = Router::new()
            .route(
                "/v1/oauth/token",
                post(|| async {
                    tokio::time::sleep(Duration::from_millis(120)).await;
                    axum::Json(json!({
                        "access_token": "sda_raced_fresh",
                        "refresh_token": "sdr_raced_fresh",
                        "expires_in": 900
                    }))
                }),
            )
            .route(
                "/v1/oauth/revoke",
                post(|| async { axum::Json(json!({"ok": true})) }),
            );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server_task = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let root = std::env::temp_dir().join(format!("sd-oauth-race-{}", uuid::Uuid::new_v4()));
        let auth = MarketAuthRuntime::open(&root, None, None);
        auth.store_oauth_for_test(OAuthCredentials {
            access_token: "sda_old_race".into(),
            refresh_token: "sdr_old_race".into(),
            expires_at: Utc::now() + ChronoDuration::seconds(10),
            tenant_id: Some("tenant-race-9999".into()),
            account_user_id: None,
            client_id: STUDIO_OAUTH_CLIENT_ID.into(),
        })
        .unwrap();

        let client = reqwest::Client::new();
        let base = format!("http://{addr}");
        let auth_r = auth.clone();
        let cl_r = client.clone();
        let base_r = base.clone();
        let refresh_task = tokio::spawn(async move { auth_r.resolve_bearer(&cl_r, &base_r).await });

        tokio::time::sleep(Duration::from_millis(20)).await;
        let (revoked, summary) = auth.logout_oauth(&client, &base).await;
        let _ = refresh_task.await;

        assert!(revoked);
        assert_eq!(summary["mode"], "public_preview");
        assert_eq!(auth.active_mode(), "public_preview");
        assert!(!auth.has_auth());
        let reloaded = MarketAuthRuntime::open(&root, None, None);
        assert_eq!(reloaded.active_mode(), "public_preview");
        assert!(!reloaded.has_auth());

        server_task.abort();
        let _ = fs::remove_dir_all(&root);
    }

    #[tokio::test]
    async fn ensure_oauth_identity_backfills_missing_tenant_id_and_updates_cache_scope() {
        let app = Router::new().route(
            "/v1/cli/auth/status",
            axum::routing::get(|| async {
                axum::Json(json!({
                    "data": {
                        "tenant_id": "tenant_backfilled_7788",
                        "account_user_id": "usr_backfilled_1"
                    }
                }))
            }),
        );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server_task = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let root = std::env::temp_dir().join(format!("sd-oauth-id-{}", uuid::Uuid::new_v4()));
        let auth = MarketAuthRuntime::open(&root, None, None);
        auth.store_oauth_for_test(OAuthCredentials {
            access_token: "sda_noid_tok".into(),
            refresh_token: "sdr_noid_tok".into(),
            expires_at: Utc::now() + ChronoDuration::minutes(15),
            tenant_id: None,
            account_user_id: None,
            client_id: STUDIO_OAUTH_CLIENT_ID.into(),
        })
        .unwrap();
        assert_eq!(auth.cache_scope_token(), "oauth:oauth-tenant");

        let client = reqwest::Client::new();
        let base = format!("http://{addr}");
        auth.ensure_oauth_identity(&client, &base).await;
        assert_eq!(auth.cache_scope_token(), "oauth:tenant_backfilled_7788");
        assert_eq!(auth.public_summary()["tenant_id_short"], "tena…7788");

        server_task.abort();
        let _ = fs::remove_dir_all(&root);
    }

    #[tokio::test]
    async fn poll_device_login_throttles_locally_with_precise_next_poll_ms_and_avoids_slow_down() {
        use std::sync::atomic::{AtomicUsize, Ordering};
        let token_hits = Arc::new(AtomicUsize::new(0));
        let hits_clone = token_hits.clone();
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let base = format!("http://{addr}");
        let base_for_code = base.clone();
        let app = Router::new()
            .route(
                "/v1/oauth/device/code",
                post(move || {
                    let b = base_for_code.clone();
                    async move {
                        axum::Json(json!({
                            "device_code": "dev_throttle_1",
                            "user_code": "THRT-1234",
                            "verification_uri": format!("{b}/oauth/studio"),
                            "verification_uri_complete": format!("{b}/oauth/studio?user_code=THRT-1234"),
                            "expires_in": 600,
                            "interval": 5
                        }))
                    }
                }),
            )
            .route(
                "/v1/oauth/token",
                post(move || {
                    let c = hits_clone.clone();
                    async move {
                        c.fetch_add(1, Ordering::SeqCst);
                        (
                            StatusCode::BAD_REQUEST,
                            axum::Json(json!({"error": "authorization_pending"})),
                        )
                    }
                }),
            );
        let server_task = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let root = std::env::temp_dir().join(format!("sd-oauth-thrt-{}", uuid::Uuid::new_v4()));
        let auth = MarketAuthRuntime::open(&root, None, None);
        let client = reqwest::Client::new();

        let started = auth.start_device_login(&client, &base).await.unwrap();
        let sid = started["session_id"].as_str().unwrap().to_owned();

        // 首次轮询直达服务端并获得 5150ms 的安全间隔建议
        let r1 = auth.poll_device_login(&client, &base, &sid).await.unwrap();
        match r1 {
            DevicePollResult::Pending {
                interval_secs,
                next_poll_ms,
                ..
            } => {
                assert_eq!(interval_secs, 5);
                assert_eq!(next_poll_ms, 5150);
            }
            other => panic!("expected pending, got {other:?}"),
        }
        assert_eq!(token_hits.load(Ordering::SeqCst), 1);

        // 紧接着窗口聚焦二次轮询 -> 本地直接返回剩余精确毫秒数，绝不重复撞击服务端触发 slow_down
        let r2 = auth.poll_device_login(&client, &base, &sid).await.unwrap();
        match r2 {
            DevicePollResult::Pending {
                interval_secs,
                next_poll_ms,
                ..
            } => {
                assert_eq!(interval_secs, 5);
                assert!((250..=5150).contains(&next_poll_ms));
            }
            other => panic!("expected throttled pending, got {other:?}"),
        }
        assert_eq!(token_hits.load(Ordering::SeqCst), 1);

        server_task.abort();
        let _ = fs::remove_dir_all(&root);
    }
}
