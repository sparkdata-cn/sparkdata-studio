//! SparkData Studio 多模型网关凭据保护（Windows DPAPI 加密 / Unix 0o600 隔离）、统一 LLM 调用、行级代码 Diff 与中性合规输出净化。
use crate::{
    config::{self, Config, is_loopback_url},
    error::AppError,
    market::bounded_json,
    storage,
    studio_models::LlmProvider,
};
use axum::http::StatusCode;
use serde_json::{Value, json};
use std::{
    collections::HashMap,
    path::{Path, PathBuf},
    sync::{Mutex, OnceLock},
    time::{Duration, Instant},
};

fn provider_keys_lock() -> &'static Mutex<()> {
    static LOCK: OnceLock<Mutex<()>> = OnceLock::new();
    LOCK.get_or_init(|| Mutex::new(()))
}

/// 独立密文凭据路径（严禁写入 SQLite 业务表或 runtime-backups 备份）。
pub fn provider_keys_path(config_dir: &Path) -> PathBuf {
    config_dir.join("provider_keys.json")
}

/// 读取本机全部模型网关 API Key（文件不存在时返回空表）。
pub fn load_provider_keys(config_dir: &Path) -> HashMap<String, String> {
    let _guard = provider_keys_lock().lock().ok();
    load_provider_keys_unlocked(config_dir)
}

fn load_provider_keys_unlocked(config_dir: &Path) -> HashMap<String, String> {
    let path = provider_keys_path(config_dir);
    let Ok(val) = storage::read_json(&path) else {
        return HashMap::new();
    };
    val.as_object()
        .map(|obj| {
            obj.iter()
                .filter_map(|(k, v)| {
                    let s = v.as_str()?.trim();
                    if s.is_empty() {
                        return None;
                    }
                    let plain = crate::secret_vault::open_secret(s).ok()?;
                    if plain.is_empty() {
                        None
                    } else {
                        Some((k.clone(), plain))
                    }
                })
                .collect()
        })
        .unwrap_or_default()
}

/// 原子保存或清除指定模型网关 API Key（Unix 下强制 0o600 权限，进程内互斥锁防并发覆写）。
pub fn save_provider_key(
    config_dir: &Path,
    provider_id: &str,
    api_key: Option<&str>,
) -> Result<(), AppError> {
    let _guard = provider_keys_lock().lock().ok();
    config::private_dir(config_dir)
        .map_err(|_| AppError::unavailable("storage_failed", "无法初始化本机配置目录"))?;
    let mut map = load_provider_keys_unlocked(config_dir);
    match api_key.map(str::trim).filter(|s| !s.is_empty()) {
        Some(key) => {
            if key.len() > 4096
                || key.chars().any(char::is_whitespace)
                || key.chars().any(char::is_control)
            {
                return Err(AppError::bad(
                    "invalid_api_key",
                    "API Key 格式无效（不能包含空格或控制字符，长度需小于 4096）",
                ));
            }
            map.insert(provider_id.to_owned(), key.to_owned());
        }
        None => {
            map.remove(provider_id);
        }
    }
    let mut sealed_map = HashMap::with_capacity(map.len());
    for (k, plain) in &map {
        let sealed = crate::secret_vault::seal_secret(plain)
            .map_err(|_| AppError::unavailable("storage_failed", "无法封装本机模型凭据"))?;
        sealed_map.insert(k.clone(), sealed);
    }
    let val = serde_json::to_value(&sealed_map)
        .map_err(|_| AppError::unavailable("storage_failed", "无法序列化模型凭据配置"))?;
    storage::write_json(&provider_keys_path(config_dir), &val)
}

/// 生成脱敏展示掩码（严禁向前端或日志输出完整密钥）。
pub fn mask_api_key(key: &str) -> String {
    let chars: Vec<char> = key.chars().collect();
    if chars.len() <= 8 {
        return "••••已本机保护".into();
    }
    let prefix: String = chars.iter().take(3).collect();
    let suffix: String = chars.iter().rev().take(4).rev().collect();
    format!("{prefix}••••{suffix}")
}

/// 将独立 0o600 凭据状态安全映射至前端展示字段（零明文回显），并清洗旧库未测假延迟。
pub fn hydrate_providers(config: &Config, providers: &mut [LlmProvider]) {
    let keys = load_provider_keys(&config.config_dir);
    for pr in providers {
        let local = pr.is_local || is_loopback_url(&pr.base_url);
        pr.is_local = local;
        if local {
            pr.key_configured = true;
            pr.key_mask = "本机免 Key".into();
        } else {
            let matched = keys.get(&pr.id).cloned().or_else(|| {
                if config.model_base.trim_end_matches('/') == pr.base_url.trim_end_matches('/') {
                    config.model_key.clone()
                } else {
                    None
                }
            });
            match matched {
                Some(k) => {
                    pr.key_configured = true;
                    pr.key_mask = mask_api_key(&k);
                }
                None => {
                    pr.key_configured = false;
                    pr.key_mask = "未配置（点击配置 Key）".into();
                }
            }
        }

        // 旧 SQLite 库升级保护：凡无真实测试时间戳、状态非法或已清 Key 却残留 passed 的历史记录，一律回落为 untested 并清零未测假延迟
        if !matches!(pr.test_status.as_str(), "untested" | "passed" | "failed")
            || pr.last_tested_at.trim().is_empty()
            || (!local && !pr.key_configured && pr.test_status == "passed")
        {
            pr.test_status = "untested".into();
            pr.latency_ms = 0;
            pr.last_tested_at.clear();
            pr.last_test_message.clear();
        } else if pr.test_status != "passed" {
            pr.latency_ms = 0;
        }
    }
}

/// 解析后的可调用模型目标（含后端私有 Key，绝不序列化返回前端）。
#[derive(Clone, Debug)]
pub struct ResolvedLlm {
    pub display_name: String,
    pub base_url: String,
    pub model_id: String,
    pub api_key: Option<String>,
}

/// 特殊哨兵：仅用于显式「单次临时借用 AI」且工位未指派时，按顺序回退任一可用远程模型或已启用的本机 Ollama。
pub const ANY_READY_PROVIDER_SENTINEL: &str = "__any__";

/// 按模型名称或 ID 解析可真实调用的模型网关（严格尊重空工位，不越权顶替；支持已启用的本机 Ollama）。
pub fn resolve_provider(
    config: &Config,
    providers: &[LlmProvider],
    target_name_or_id: &str,
) -> Option<ResolvedLlm> {
    let keys = load_provider_keys(&config.config_dir);
    let q = target_name_or_id.trim().to_ascii_lowercase();

    // 严格遵守工位隔离：显式空工位绝不越权抓取任意远程模型顶替
    if q.is_empty() {
        return None;
    }

    if q != ANY_READY_PROVIDER_SENTINEL {
        let find_match = |pr: &&LlmProvider| {
            let id = pr.id.to_ascii_lowercase();
            let name = pr.name.to_ascii_lowercase();
            let mid = pr.model_id.to_ascii_lowercase();
            pr.enabled
                && (id == q
                    || name == q
                    || mid == q
                    || (!name.is_empty() && (name.starts_with(&q) || q.starts_with(&name))))
        };

        if let Some(pr) = providers.iter().find(find_match) {
            let local = pr.is_local || is_loopback_url(&pr.base_url);
            let key = keys.get(&pr.id).cloned().or_else(|| {
                if config.model_base.trim_end_matches('/') == pr.base_url.trim_end_matches('/') {
                    config.model_key.clone()
                } else {
                    None
                }
            });
            if local || key.is_some() {
                return Some(ResolvedLlm {
                    display_name: pr.name.clone(),
                    base_url: pr.base_url.trim_end_matches('/').to_owned(),
                    model_id: pr.model_id.clone(),
                    api_key: key,
                });
            }
            // 目标模型明确存在于列表但尚未配置 Key，严禁越权回退到其他厂商模型
            return None;
        }

        // 兼容全局环境变量/Settings 仅配置了 model_key 且名称匹配的场景
        if let Some(ref key) = config.model_key {
            let cfg_name = config.model_name.trim().to_ascii_lowercase();
            if cfg_name == q || cfg_name.starts_with(&q) || q.starts_with(&cfg_name) {
                return Some(ResolvedLlm {
                    display_name: config.model_name.clone(),
                    base_url: config.model_base.trim_end_matches('/').to_owned(),
                    model_id: config.model_name.clone(),
                    api_key: Some(key.clone()),
                });
            }
        }
        return None;
    }

    // 显式单次临时借用哨兵：优先已启用且已配 Key 的远程模型，其次已启用的本机 Ollama，再兜底全局 model_key
    for pr in providers
        .iter()
        .filter(|p| p.enabled && !p.is_local && p.test_status != "failed")
    {
        if let Some(key) = keys.get(&pr.id) {
            return Some(ResolvedLlm {
                display_name: pr.name.clone(),
                base_url: pr.base_url.trim_end_matches('/').to_owned(),
                model_id: pr.model_id.clone(),
                api_key: Some(key.clone()),
            });
        }
    }
    if let Some(pr) = providers.iter().find(|p| {
        p.enabled && (p.is_local || is_loopback_url(&p.base_url)) && p.test_status != "failed"
    }) {
        return Some(ResolvedLlm {
            display_name: pr.name.clone(),
            base_url: pr.base_url.trim_end_matches('/').to_owned(),
            model_id: pr.model_id.clone(),
            api_key: keys.get(&pr.id).cloned(),
        });
    }

    if let Some(ref key) = config.model_key {
        return Some(ResolvedLlm {
            display_name: config.model_name.clone(),
            base_url: config.model_base.trim_end_matches('/').to_owned(),
            model_id: config.model_name.clone(),
            api_key: Some(key.clone()),
        });
    }

    None
}

/// 识别模型所属厂商家族，用于“禁止同家族模型互审”防幻觉自证检测。
pub fn model_family(name: &str) -> &'static str {
    let s = name.to_ascii_lowercase();
    if s.contains("deepseek") {
        "deepseek"
    } else if s.contains("gemini") || s.contains("google") {
        "google"
    } else if s.contains("qwen") || s.contains("通义") || s.contains("dashscope") {
        "qwen"
    } else if s.contains("gpt") || s.contains("openai") || s.contains("o1") || s.contains("o3") {
        "openai"
    } else if s.contains("claude") || s.contains("anthropic") {
        "anthropic"
    } else if s.contains("doubao") || s.contains("豆包") || s.contains("volces") {
        "doubao"
    } else if s.contains("kimi") || s.contains("moonshot") {
        "moonshot"
    } else if s.contains("ollama") || s.contains("本地") {
        "local"
    } else {
        "custom"
    }
}

pub fn same_model_family(a: &str, b: &str) -> bool {
    let fa = model_family(a);
    let fb = model_family(b);
    fa != "custom" && fa == fb
}

/// 从模型返回文本中稳健提取首个合法 JSON 对象（兼容 Markdown 围栏与前置思考文本）。
pub fn extract_json_object(raw: &str) -> Option<Value> {
    let trimmed = raw.trim();
    if let Ok(v) = serde_json::from_str::<Value>(trimmed)
        && v.is_object()
    {
        return Some(v);
    }
    // 尝试剥离 ```json ... ``` 围栏
    let stripped = trimmed
        .trim_start_matches("```json")
        .trim_start_matches("```JSON")
        .trim_start_matches("```")
        .trim_end_matches("```")
        .trim();
    if let Ok(v) = serde_json::from_str::<Value>(stripped)
        && v.is_object()
    {
        return Some(v);
    }
    // 定位首尾大括号切片提取
    let start = trimmed.find('{')?;
    let end = trimmed.rfind('}')?;
    if end > start
        && let Ok(v) = serde_json::from_str::<Value>(&trimmed[start..=end])
        && v.is_object()
    {
        return Some(v);
    }
    None
}

pub fn is_thinking_model(model_id: &str) -> bool {
    let m = model_id.to_ascii_lowercase();
    m.contains("reasoner")
        || m.contains("gemini-2.5")
        || m.contains("gemini-3")
        || m.contains("gemini-4")
        || m.contains("thinking")
        || m.starts_with("o1")
        || m.starts_with("o3")
}

fn is_google_endpoint(base_url: &str) -> bool {
    let u = base_url.to_ascii_lowercase();
    u.contains("generativelanguage.googleapis.com") || u.contains("aiplatform.googleapis.com")
}

/// 思考型模型（Gemini 2.5 / DeepSeek-R1 等）的内部推理会共享 max_tokens，必须预留充足余量防止正文被截断为空。
fn effective_max_tokens(model_id: &str, requested: u32, is_ping: bool) -> u32 {
    if is_ping {
        if is_thinking_model(model_id) {
            1024
        } else {
            requested.max(128)
        }
    } else if is_thinking_model(model_id) {
        requested.max(8192)
    } else {
        requested
    }
}

/// 提取并脱敏上游接口返回的简明错误原因（严禁泄露任何密钥字符）。
fn sanitize_upstream_error(raw: &Value, api_key: Option<&str>) -> String {
    let msg = raw["error"]["message"]
        .as_str()
        .or_else(|| {
            raw.as_array()
                .and_then(|a| a.first())
                .and_then(|v| v["error"]["message"].as_str())
        })
        .or_else(|| raw["message"].as_str())
        .unwrap_or("")
        .replace(['\r', '\n'], " ");
    let mut cleaned = msg.trim().to_owned();
    if let Some(key) = api_key
        && !key.is_empty()
        && cleaned.contains(key)
    {
        cleaned = cleaned.replace(key, "[REDACTED]");
    }
    cleaned.chars().take(150).collect()
}

fn format_network_error(err: &reqwest::Error, is_google: bool) -> AppError {
    let msg = if err.is_timeout() {
        if is_google {
            "连接外部模型网关超时，请确认本机网络或代理已允许访问目标 API 域名"
        } else {
            "连接模型网关超时，请检查网络或代理状态"
        }
    } else if err.is_connect() {
        if is_google {
            "无法建立到外部模型网关的网络连接，请检查本机代理或 DNS 连通性"
        } else {
            "无法连接到模型网关地址，请核对 Base URL 与网络状态"
        }
    } else {
        "模型网关网络请求失败，请检查代理或 HTTPS 证书环境"
    };
    AppError::unavailable("llm_connection_failed", msg)
}

/// 从 Google 原生 generateContent 响应中提取非思考正文文本。
fn extract_google_native_text(raw: &Value) -> String {
    let parts = raw["candidates"][0]["content"]["parts"].as_array();
    let mut texts = Vec::new();
    for part in parts.into_iter().flatten() {
        if part["thought"].as_bool() == Some(true) {
            continue;
        }
        if let Some(t) = part["text"].as_str() {
            texts.push(t);
        }
    }
    texts.join("\n")
}

/// 调用 Google 原生 generateContent 接口（自动兼容 AI Studio 与 Vertex AI Express Mode 的 `AQ.` / `AIza` 密钥）。
#[allow(clippy::too_many_arguments)]
async fn complete_google_native_json(
    client: &reqwest::Client,
    model_id: &str,
    api_key: &str,
    system_prompt: &str,
    user_prompt: &str,
    max_tokens: u32,
    vertex_express: bool,
    is_ping: bool,
    timeout_override_secs: Option<u64>,
) -> Result<Value, AppError> {
    let clean_model = model_id.trim().trim_start_matches("models/");
    let url = if vertex_express {
        format!(
            "https://aiplatform.googleapis.com/v1/publishers/google/models/{clean_model}:generateContent"
        )
    } else {
        format!(
            "https://generativelanguage.googleapis.com/v1beta/models/{clean_model}:generateContent"
        )
    };
    let payload = json!({
        "systemInstruction": {
            "parts": [{ "text": system_prompt }]
        },
        "contents": [{
            "role": "user",
            "parts": [{ "text": user_prompt }]
        }],
        "generationConfig": {
            "temperature": 0.25,
            "maxOutputTokens": max_tokens,
            "responseMimeType": "application/json"
        }
    });
    let timeout_secs = if let Some(override_secs) = timeout_override_secs {
        override_secs.max(1)
    } else if is_ping {
        18
    } else if is_thinking_model(model_id) {
        90
    } else {
        45
    };
    let resp = client
        .post(&url)
        .header("x-goog-api-key", api_key)
        .timeout(Duration::from_secs(timeout_secs))
        .json(&payload)
        .send()
        .await
        .map_err(|e| format_network_error(&e, true))?;
    let status = resp.status();
    if !status.is_success() {
        let code = status.as_u16();
        let raw = bounded_json(resp, 16 * 1024).await.unwrap_or(Value::Null);
        let detail = sanitize_upstream_error(&raw, Some(api_key));
        let base_msg = match code {
            400 => "请求参数或模型配置不被接受（HTTP 400）",
            401 => "Google API Key 鉴权未通过（HTTP 401）",
            403 => "当前 Google Key 暂无该模型访问权限（HTTP 403）",
            404 => "所填 Gemini 模型 ID 不存在或不可用（HTTP 404）",
            429 => "触发免费层限流或当前模型免费配额为 0（HTTP 429）",
            _ => "Google 模型服务返回异常状态",
        };
        let full = if detail.is_empty() {
            base_msg.to_owned()
        } else {
            format!("{base_msg}：{detail}")
        };
        return Err(AppError::new(
            if code == 429 {
                StatusCode::TOO_MANY_REQUESTS
            } else {
                StatusCode::BAD_GATEWAY
            },
            &format!("llm_http_{code}"),
            &full,
        ));
    }
    let raw = bounded_json(resp, 512 * 1024).await?;
    let text = extract_google_native_text(&raw);
    extract_json_object(&text).ok_or_else(|| {
        AppError::unavailable(
            "llm_invalid_json",
            "Google 模型返回成功，但输出正文不是有效 JSON（可能被思考预算截断，请检查模型 ID）",
        )
    })
}

/// 调用真实 OpenAI 兼容端点并解析 JSON 对象输出（内置思考模型 max_tokens 自适应、详细报错回显与 Google AQ. 密钥原生回退）。
pub async fn complete_json(
    client: &reqwest::Client,
    target: &ResolvedLlm,
    system_prompt: &str,
    user_prompt: &str,
    max_tokens: u32,
) -> Result<Value, AppError> {
    complete_json_inner(
        client,
        target,
        system_prompt,
        user_prompt,
        max_tokens,
        false,
        None,
    )
    .await
}

/// 按调用场景显式指定超时时间（秒）的 JSON 补全入口，供策略红蓝内审与投研并发分诊分级控时。
pub async fn complete_json_with_timeout(
    client: &reqwest::Client,
    target: &ResolvedLlm,
    system_prompt: &str,
    user_prompt: &str,
    max_tokens: u32,
    timeout_secs: Option<u64>,
) -> Result<Value, AppError> {
    complete_json_inner(
        client,
        target,
        system_prompt,
        user_prompt,
        max_tokens,
        false,
        timeout_secs,
    )
    .await
}

async fn complete_json_inner(
    client: &reqwest::Client,
    target: &ResolvedLlm,
    system_prompt: &str,
    user_prompt: &str,
    requested_tokens: u32,
    is_ping: bool,
    timeout_override_secs: Option<u64>,
) -> Result<Value, AppError> {
    let max_tokens = effective_max_tokens(&target.model_id, requested_tokens, is_ping);
    let google = is_google_endpoint(&target.base_url);
    let is_aq_key = target
        .api_key
        .as_deref()
        .is_some_and(|k| k.starts_with("AQ."));

    // 若用户直接配置了 aiplatform.googleapis.com 或使用 AQ. 密钥直连 Vertex Express，优先原生调用
    if target
        .base_url
        .to_ascii_lowercase()
        .contains("aiplatform.googleapis.com")
        && let Some(ref key) = target.api_key
    {
        return complete_google_native_json(
            client,
            &target.model_id,
            key,
            system_prompt,
            user_prompt,
            max_tokens,
            true,
            is_ping,
            timeout_override_secs,
        )
        .await;
    }

    let url = format!("{}/chat/completions", target.base_url);
    let mut payload = json!({
        "model": target.model_id,
        "messages": [
            { "role": "system", "content": system_prompt },
            { "role": "user", "content": user_prompt }
        ],
        "max_tokens": max_tokens
    });
    // deepseek-reasoner 等推理模型不支持自定义 temperature，常规模型保持低温度确定性
    if !target.model_id.to_ascii_lowercase().contains("reasoner") {
        payload["temperature"] = json!(0.25);
    }
    let timeout_secs = if let Some(override_secs) = timeout_override_secs {
        override_secs.max(1)
    } else if is_ping {
        18
    } else if is_thinking_model(&target.model_id) {
        90
    } else {
        45
    };
    let mut req = client
        .post(&url)
        .timeout(Duration::from_secs(timeout_secs))
        .json(&payload);
    if let Some(ref key) = target.api_key {
        req = req.bearer_auth(key);
    }
    let resp = req
        .send()
        .await
        .map_err(|e| format_network_error(&e, google))?;
    let status = resp.status();
    if !status.is_success() {
        let code = status.as_u16();
        let raw = bounded_json(resp, 16 * 1024).await.unwrap_or(Value::Null);
        let detail = sanitize_upstream_error(&raw, target.api_key.as_deref());

        // Google 端点遇 AQ. 密钥 400/401/403/404 时，自动回退原生 AI Studio & Vertex Express 协议兼容
        if google
            && matches!(code, 400 | 401 | 403 | 404)
            && let Some(ref key) = target.api_key
            && (is_aq_key || code == 400)
        {
            if let Ok(v) = complete_google_native_json(
                client,
                &target.model_id,
                key,
                system_prompt,
                user_prompt,
                max_tokens,
                false,
                is_ping,
                timeout_override_secs,
            )
            .await
            {
                return Ok(v);
            }
            if is_aq_key
                && let Ok(v) = complete_google_native_json(
                    client,
                    &target.model_id,
                    key,
                    system_prompt,
                    user_prompt,
                    max_tokens,
                    true,
                    is_ping,
                    timeout_override_secs,
                )
                .await
            {
                return Ok(v);
            }
        }

        let base_msg = match code {
            400 => "模型请求参数不被接受（HTTP 400）",
            401 => "模型 API Key 无效或格式不匹配（HTTP 401）",
            403 => "当前 Key 暂无该模型访问权限（HTTP 403）",
            404 => "模型接口路径或模型 ID 不存在（HTTP 404）",
            429 => "模型接口触发限流或免费配额不足（HTTP 429）",
            _ => "模型网关返回异常状态，请检查接口配置",
        };
        let full = if detail.is_empty() {
            base_msg.to_owned()
        } else {
            format!("{base_msg}：{detail}")
        };
        return Err(AppError::new(
            if code == 429 {
                StatusCode::TOO_MANY_REQUESTS
            } else {
                StatusCode::BAD_GATEWAY
            },
            &format!("llm_http_{code}"),
            &full,
        ));
    }
    let raw = bounded_json(resp, 512 * 1024).await?;
    let content = raw["choices"][0]["message"]["content"]
        .as_str()
        .unwrap_or("");
    extract_json_object(content).ok_or_else(|| {
        let finish = raw["choices"][0]["finish_reason"]
            .as_str()
            .unwrap_or("unknown");
        AppError::unavailable(
            "llm_invalid_json",
            &format!(
                "模型未返回有效 JSON（finish_reason={finish}，若为 length 表示思考预算不足，可换用 flash 模型）"
            ),
        )
    })
}

fn summarize_short_ping_error(err: &AppError) -> String {
    let msg = err.message.trim();
    if err.code == "llm_http_401" || msg.contains("401") {
        "API Key 鉴权失败 (HTTP 401)".into()
    } else if err.code == "llm_http_403" || msg.contains("403") {
        "当前 Key 无该模型权限 (HTTP 403)".into()
    } else if err.code == "llm_http_404" || msg.contains("404") {
        "模型 ID 或路径不存在 (HTTP 404)".into()
    } else if err.code == "llm_http_429" || msg.contains("429") {
        "触发限流或配额不足 (HTTP 429)".into()
    } else if msg.contains("超时") {
        "连接模型网关超时".into()
    } else if msg.contains("无法连接") || msg.contains("无法建立") {
        "无法连接模型网关".into()
    } else {
        msg.chars().take(48).collect()
    }
}

/// 真实探测单个模型网关连通性（云端 <= 20s，本地 Ollama <= 4s；未配 Key 云端模型直接诚实标记未配置 API Key）。
/// 返回 `(reachable, latency_ms, full_message, short_status_message)`。
pub async fn ping_provider_real(
    client: &reqwest::Client,
    provider: &LlmProvider,
    api_key: Option<&str>,
) -> (bool, i64, String, String) {
    let started = Instant::now();
    let base = provider.base_url.trim_end_matches('/');

    if provider.is_local || is_loopback_url(base) {
        let probe_url = format!("{base}/models");
        let ok = client
            .get(&probe_url)
            .timeout(Duration::from_secs(4))
            .send()
            .await
            .is_ok_and(|r| r.status().is_success());
        let ms = if ok {
            (started.elapsed().as_millis() as i64).max(8)
        } else {
            0
        };
        let (msg, short_msg) = if ok {
            (
                format!("✓ {} 本机模型服务在线（{}ms）", provider.name, ms),
                "✓ 测试通过".into(),
            )
        } else {
            (
                format!(
                    "✕ {} 本机未检测到运行中服务（请确认 Ollama 已启动并监听 {}）",
                    provider.name, base
                ),
                "本机服务未运行".into(),
            )
        };
        return (ok, ms, msg, short_msg);
    }

    if let Some(key) = api_key.map(str::trim).filter(|s| !s.is_empty()) {
        let target = ResolvedLlm {
            display_name: provider.name.clone(),
            base_url: base.to_owned(),
            model_id: provider.model_id.clone(),
            api_key: Some(key.to_owned()),
        };
        let res = complete_json_inner(
            client,
            &target,
            "你是连通性探测函数，直接返回严格 JSON：{\"ok\":true}，无需额外解释。",
            "请返回 {\"ok\":true}",
            256,
            true,
            None,
        )
        .await;
        let ms = (started.elapsed().as_millis() as i64).max(12);
        return match res {
            Ok(_) => (
                true,
                ms,
                format!("✓ {} 真实鉴权与对话连通成功（{}ms）", provider.name, ms),
                "✓ 测试通过".into(),
            ),
            Err(e) => {
                let short_reason = summarize_short_ping_error(&e);
                (
                    false,
                    0,
                    format!("✕ {} 鉴权探测未通过：{}", provider.name, e.message),
                    short_reason,
                )
            }
        };
    }

    // 未配置 Key 的云端模型：直接标记未配置 API Key（无需阻塞外部探测）
    (
        false,
        0,
        format!(
            "✕ {} 尚未配置 API Key，请点击「配置 Key」填入有效密钥后再测试",
            provider.name
        ),
        "未配置 API Key".into(),
    )
}

/// A 股中性合规输出净化器：过滤第三方模型可能产出的荐股、评级、目标价、广告法极限词或非适用市场敏感词。
pub fn sanitize_neutral_research_text(input: &str) -> String {
    const REPLACEMENTS: &[(&str, &str)] = &[
        ("强烈推荐", "客观观察"),
        ("强烈买入", "重点跟踪"),
        ("建议买入", "纳入观察"),
        ("建议卖出", "关注风控"),
        ("推荐买入", "纳入研究"),
        ("维持买入", "保持跟踪"),
        ("买入评级", "客观研究维度"),
        ("卖出评级", "风险观察维度"),
        ("增持评级", "偏多观察维度"),
        ("减持评级", "谨慎观察维度"),
        ("目标价", "参考区间边界"),
        ("必涨", "潜在上行波动"),
        ("稳赚", "历史回测表现"),
        ("保本", "回撤控制目标"),
        ("翻倍", "阶段弹性"),
        ("永久免费", "基础免Key体验"),
        ("零延迟", "低延迟"),
        ("最全", "丰富"),
        ("首选", "常用"),
        ("最优", "较优"),
        ("港股", "跨市场"),
        ("美股", "外部市场"),
        ("港交所", "外部交易所"),
        ("HKEX", "EXT"),
        ("00700.HK", "示例标的"),
        ("AAPL", "示例标的"),
        ("NVDA", "示例标的"),
    ];
    let mut out = input.to_owned();
    for (bad, safe) in REPLACEMENTS {
        if out.contains(bad) {
            out = out.replace(bad, safe);
        }
    }
    out
}

/// 纯 Rust 行级 LCS Diff：计算旧源码与新源码的紧凑变更列表与增删行统计。
pub fn compute_code_diff(old_code: &str, new_code: &str) -> (Vec<Value>, usize, usize) {
    let a: Vec<&str> = old_code.lines().collect();
    let b: Vec<&str> = new_code.lines().collect();
    let n = a.len();
    let m = b.len();

    let mut dp = vec![vec![0usize; m + 1]; n + 1];
    for i in (0..n).rev() {
        for j in (0..m).rev() {
            dp[i][j] = if a[i] == b[j] {
                dp[i + 1][j + 1] + 1
            } else {
                dp[i + 1][j].max(dp[i][j + 1])
            };
        }
    }

    let mut raw_ops: Vec<(&'static str, &str)> = Vec::new();
    let (mut i, mut j) = (0, 0);
    let mut added = 0usize;
    let mut removed = 0usize;
    while i < n && j < m {
        if a[i] == b[j] {
            raw_ops.push(("ctx", a[i]));
            i += 1;
            j += 1;
        } else if dp[i + 1][j] >= dp[i][j + 1] {
            raw_ops.push(("del", a[i]));
            removed += 1;
            i += 1;
        } else {
            raw_ops.push(("add", b[j]));
            added += 1;
            j += 1;
        }
    }
    while i < n {
        raw_ops.push(("del", a[i]));
        removed += 1;
        i += 1;
    }
    while j < m {
        raw_ops.push(("add", b[j]));
        added += 1;
        j += 1;
    }

    // 仅保留变更行及前后 1 行上下文，避免 UI 卡片冗长
    let mut keep = vec![false; raw_ops.len()];
    for (idx, (kind, _)) in raw_ops.iter().enumerate() {
        if *kind != "ctx" {
            keep[idx] = true;
            if idx > 0 {
                keep[idx - 1] = true;
            }
            if idx + 1 < raw_ops.len() {
                keep[idx + 1] = true;
            }
        }
    }

    let mut out = Vec::new();
    for (idx, (kind, line)) in raw_ops.into_iter().enumerate() {
        if keep[idx] && out.len() < 48 {
            out.push(json!({ "kind": kind, "line": line }));
        }
    }
    (out, added, removed)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn provider_keys_persist_with_0600_and_mask_never_leaks_plaintext() {
        let dir = std::env::temp_dir().join(format!(
            "sparkdata-studio-keys-{}",
            uuid::Uuid::new_v4().simple()
        ));
        let secret = "demo_key_1234567890_abcdef";
        save_provider_key(&dir, "deepseek", Some(secret)).expect("save key");

        let loaded = load_provider_keys(&dir);
        assert_eq!(loaded.get("deepseek").map(String::as_str), Some(secret));

        let mask = mask_api_key(secret);
        assert!(!mask.contains(secret));
        assert!(mask.contains("••••"));
        assert!(mask.ends_with("cdef"));

        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mode = std::fs::metadata(provider_keys_path(&dir))
                .expect("metadata")
                .permissions()
                .mode()
                & 0o777;
            assert_eq!(mode, 0o600);
        }

        save_provider_key(&dir, "deepseek", None).expect("clear key");
        assert!(load_provider_keys(&dir).is_empty());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn extract_json_object_handles_fences_and_reasoning() {
        let fenced = "思考完毕：\n```json\n{\"hypothesis\":\"控回撤\",\"code\":\"def generate_signals(bars, params):\\n    return [0.5]*len(bars)\"}\n```";
        let val = extract_json_object(fenced).expect("parse fenced json");
        assert_eq!(val["hypothesis"], "控回撤");
    }

    #[test]
    fn compute_code_diff_tracks_added_and_removed_lines() {
        let old_code =
            "def generate_signals(bars, params):\n    lb = 20\n    return [0.5 for _ in bars]\n";
        let new_code = "def generate_signals(bars, params):\n    lb = 15\n    sl = 0.06\n    return [0.5 for _ in bars]\n";
        let (lines, added, removed) = compute_code_diff(old_code, new_code);
        assert_eq!(added, 2);
        assert_eq!(removed, 1);
        assert!(
            lines
                .iter()
                .any(|l| l["kind"] == "add" && l["line"] == "    lb = 15")
        );
        assert!(
            lines
                .iter()
                .any(|l| l["kind"] == "del" && l["line"] == "    lb = 20")
        );
    }

    #[test]
    fn neutral_research_sanitizer_neutralizes_forbidden_terms() {
        let dirty = "强烈推荐，给予买入评级，目标价 2000 元，稳赚不赔，对标港股龙头";
        let clean = sanitize_neutral_research_text(dirty);
        assert!(!clean.contains("强烈推荐"));
        assert!(!clean.contains("买入评级"));
        assert!(!clean.contains("目标价"));
        assert!(!clean.contains("稳赚"));
        assert!(!clean.contains("港股"));
    }

    #[test]
    fn gemini_thinking_budget_and_native_extraction_work_cleanly() {
        assert_eq!(effective_max_tokens("gemini-2.5-flash", 256, true), 1024);
        assert_eq!(effective_max_tokens("gemini-2.5-pro", 1100, false), 8192);
        assert_eq!(effective_max_tokens("deepseek-reasoner", 1400, false), 8192);
        assert_eq!(effective_max_tokens("qwen-max", 256, true), 256);

        let raw = json!({
            "candidates": [{
                "content": {
                    "parts": [
                        { "thought": true, "text": "internal chain of thought..." },
                        { "text": "{\"ok\":true}" }
                    ]
                }
            }]
        });
        assert_eq!(extract_google_native_text(&raw), "{\"ok\":true}");

        let err_raw = json!({"error": {"message": "Invalid key secret_demo_xyz in header"}});
        let safe = sanitize_upstream_error(&err_raw, Some("secret_demo_xyz"));
        assert!(!safe.contains("secret_demo_xyz"));
        assert!(safe.contains("[REDACTED]"));
    }
}
