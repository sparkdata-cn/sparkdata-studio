use std::{
    env, fs,
    path::{Path, PathBuf},
    time::Duration,
};

pub const DEFAULT_MARKET_BASE: &str = "https://spark-data.cn";
pub const DEFAULT_MODEL_BASE: &str = "https://api.deepseek.com/v1";
pub const DEFAULT_MODEL_NAME: &str = "deepseek-chat";

#[derive(Clone)]
pub struct Config {
    pub refresh_after: i64,
    pub data_runtime: std::sync::Arc<crate::data_gateway::Runtime>,
    pub market_auth: std::sync::Arc<crate::market_auth::MarketAuthRuntime>,
    pub market_base: String,
    pub market_key: Option<String>,
    pub market_client: reqwest::Client,
    pub model_base: String,
    pub model_name: String,
    pub model_key: Option<String>,
    pub model_client: reqwest::Client,
    pub data_dir: PathBuf,
    pub config_dir: PathBuf,
    pub model_provider: String,
    pub codex_model: String,
    pub workbuddy_model: String,
    pub theme: String,
    pub refresh_seconds: u64,
}

fn non_empty_env(name: &str) -> Result<Option<String>, String> {
    match env::var(name) {
        Ok(raw) => {
            let value = raw.trim();
            if value.is_empty() {
                return Ok(None);
            }
            if value.len() > 4096 || value.chars().any(char::is_control) {
                return Err(format!("{name}: invalid credential value"));
            }
            Ok(Some(value.to_owned()))
        }
        Err(env::VarError::NotPresent) => Ok(None),
        Err(env::VarError::NotUnicode(_)) => Err(format!("{name}: invalid credential encoding")),
    }
}

fn key_file(variable: &str, fallback: &Path) -> Result<Option<String>, String> {
    let path = env::var_os(variable)
        .map(PathBuf::from)
        .unwrap_or_else(|| fallback.to_path_buf());
    match fs::read_to_string(path) {
        Ok(value) => {
            let value = value.trim();
            if value.is_empty() || value.len() > 4096 || value.chars().any(char::is_control) {
                return Err(format!("{variable}: invalid credential file"));
            }
            Ok(Some(value.into()))
        }
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(_) => Err(format!("{variable}: cannot read credential file")),
    }
}

fn load_credential(
    env_var: &str,
    file_var: &str,
    fallback: &Path,
) -> Result<Option<String>, String> {
    if let Some(value) = non_empty_env(env_var)? {
        return Ok(Some(value));
    }
    key_file(file_var, fallback)
}

pub fn private_dir(path: &Path) -> Result<(), String> {
    fs::create_dir_all(path).map_err(|_| "cannot create data directory")?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(path, fs::Permissions::from_mode(0o700))
            .map_err(|_| "cannot protect data directory")?;
    }
    Ok(())
}

pub fn app_home() -> Result<PathBuf, String> {
    if let Some(value) = env::var_os("SPARKDATA_STUDIO_HOME") {
        return Ok(PathBuf::from(value));
    }
    env::var_os("HOME")
        .or_else(|| env::var_os("USERPROFILE"))
        .map(|home| PathBuf::from(home).join(".sparkdata-studio"))
        .ok_or_else(|| "home directory required".into())
}

pub fn is_loopback_url(raw: &str) -> bool {
    reqwest::Url::parse(raw)
        .ok()
        .and_then(|u| u.host_str().map(str::to_owned))
        .is_some_and(|h| matches!(h.as_str(), "localhost" | "127.0.0.1" | "[::1]"))
}

impl Config {
    pub fn load() -> Result<Self, String> {
        let home = app_home()?;
        // 允许当前工作目录 .env 注入标准环境变量（不覆盖已显式导出的进程环境变量）。
        let _ = dotenvy::dotenv();
        let env_file = home.join("config/env");
        if env_file.exists() {
            dotenvy::from_path(&env_file).map_err(|_| "invalid application env file")?;
        }
        let market_base = env::var("SPARKDATA_BASE_URL")
            .ok()
            .map(|v| v.trim().trim_end_matches('/').to_owned())
            .filter(|v| !v.is_empty())
            .unwrap_or_else(|| DEFAULT_MARKET_BASE.into());
        if market_base != DEFAULT_MARKET_BASE {
            return Err("market origin must be https://spark-data.cn".into());
        }
        let model_base = env::var("LLM_BASE_URL")
            .ok()
            .map(|v| v.trim().trim_end_matches('/').to_owned())
            .filter(|v| !v.is_empty())
            .unwrap_or_else(|| DEFAULT_MODEL_BASE.into());
        let model_name = env::var("LLM_MODEL")
            .ok()
            .map(|v| v.trim().to_owned())
            .filter(|v| !v.is_empty())
            .unwrap_or_else(|| DEFAULT_MODEL_NAME.into());

        let market_client = reqwest::Client::builder()
            .no_proxy()
            .redirect(reqwest::redirect::Policy::none())
            .connect_timeout(Duration::from_secs(8))
            .timeout(Duration::from_secs(35))
            .build()
            .map_err(|_| "cannot create market client")?;
        let model_client = reqwest::Client::builder()
            .redirect(reqwest::redirect::Policy::none())
            .connect_timeout(Duration::from_secs(15))
            .timeout(Duration::from_secs(90))
            .build()
            .map_err(|_| "cannot create model client")?;

        let data_override = env::var_os("APP_DATA_DIR");
        let data_dir = data_override
            .clone()
            .map(PathBuf::from)
            .unwrap_or_else(|| home.join("data"));
        let config_dir = env::var_os("APP_CONFIG_DIR")
            .map(PathBuf::from)
            .unwrap_or_else(|| {
                if data_override.is_some() {
                    data_dir.join("config")
                } else {
                    home.join("config")
                }
            });
        private_dir(&data_dir)?;
        private_dir(&config_dir)?;
        for name in ["snapshots", "reports"] {
            private_dir(&data_dir.join(name))?;
        }
        let path = config_dir.join("settings.json");
        let legacy = data_dir.join("settings.json");
        if !path.exists() && legacy.is_file() {
            fs::rename(&legacy, &path).map_err(|_| "cannot migrate saved settings")?;
        }
        let mut saved: Option<crate::settings::SavedSettings> = if path.exists() {
            Some(
                serde_json::from_value(
                    crate::storage::read_json(&path).map_err(|_| "cannot read saved settings")?,
                )
                .map_err(|_| "invalid saved settings")?,
            )
        } else {
            None
        };
        if let Some(ref mut s) = saved {
            s.market_key = crate::secret_vault::open_opt_secret(s.market_key.take());
            s.model_key = crate::secret_vault::open_opt_secret(s.model_key.take());
        }
        let env_market_key = load_credential(
            "SPARKDATA_API_KEY",
            "SPARKDATA_API_KEY_FILE",
            &config_dir.join("secrets/sparkdata-api-key"),
        )?;
        let saved_manual_key = saved.as_ref().and_then(|value| value.market_key.clone());
        // 页面已保存配置优先；未保存时依次读取标准环境变量与受保护密钥文件。
        let market_key = match &saved {
            Some(value) => value.market_key.clone(),
            None => env_market_key.clone(),
        };
        let market_auth = crate::market_auth::MarketAuthRuntime::open(
            &config_dir,
            saved_manual_key,
            env_market_key,
        );
        let model_key = match &saved {
            Some(value) => value.model_key.clone(),
            None => load_credential(
                "LLM_API_KEY",
                "LLM_API_KEY_FILE",
                &config_dir.join("secrets/llm-api-key"),
            )?,
        };
        let data_runtime = crate::data_gateway::Runtime::open(&data_dir)?;
        let mut config = Self {
            refresh_after: 0,
            data_runtime,
            market_auth,
            market_base,
            model_base,
            market_key,
            model_key,
            market_client,
            model_client,
            model_name,
            data_dir,
            config_dir,
            model_provider: "api".into(),
            codex_model: String::new(),
            workbuddy_model: String::new(),
            theme: "dark".into(),
            refresh_seconds: 30,
        };
        if let Some(saved) = saved {
            config.apply(saved);
        }
        crate::settings::validate(&config.saved()).map_err(|_| "invalid settings")?;
        Ok(config)
    }

    pub fn saved(&self) -> crate::settings::SavedSettings {
        crate::settings::SavedSettings {
            model_provider: self.model_provider.clone(),
            model_base: self.model_base.clone(),
            model_name: self.model_name.clone(),
            model_key: self.model_key.clone(),
            market_key: self.market_key.clone(),
            codex_model: self.codex_model.clone(),
            workbuddy_model: self.workbuddy_model.clone(),
            theme: self.theme.clone(),
            refresh_seconds: self.refresh_seconds,
        }
    }

    pub fn apply(&mut self, value: crate::settings::SavedSettings) {
        self.model_provider = value.model_provider;
        self.model_base = value.model_base;
        self.model_name = value.model_name;
        self.model_key = value.model_key;
        self.market_key = value.market_key;
        self.codex_model = value.codex_model;
        self.workbuddy_model = value.workbuddy_model;
        self.theme = value.theme;
        self.refresh_seconds = value.refresh_seconds;
    }

    /// 当前是否已具备任一有效市场数据鉴权凭据（官网 OAuth 授权 或 手动/环境变量 API Key）。
    pub fn has_market_auth(&self) -> bool {
        self.market_auth.has_auth() || self.market_key.is_some()
    }

    /// 统一异步解析当前请求应携带的 Bearer Token 与是否为 OAuth 令牌。
    pub async fn resolve_market_bearer(
        &self,
    ) -> Result<Option<(String, bool)>, crate::error::AppError> {
        if self.market_auth.has_auth() {
            return self
                .market_auth
                .resolve_bearer(&self.market_client, &self.market_base)
                .await;
        }
        Ok(self.market_key.clone().map(|k| (k, false)))
    }

    pub fn is_local_model_base(&self) -> bool {
        is_loopback_url(&self.model_base)
    }

    /// 脱敏显示本地数据目录，避免在前端回显开发者或用户的完整系统绝对路径。
    pub fn display_data_dir(&self) -> String {
        if let Ok(home) = app_home()
            && let Ok(rel) = self.data_dir.strip_prefix(&home)
        {
            let tail = rel.to_string_lossy().replace('\\', "/");
            return if tail.is_empty() {
                "~/.sparkdata-studio".into()
            } else {
                format!("~/.sparkdata-studio/{tail}")
            };
        }
        let name = self
            .data_dir
            .file_name()
            .and_then(|s| s.to_str())
            .filter(|s| !s.is_empty())
            .unwrap_or("data");
        format!("<local-data>/{name}")
    }

    pub fn provider_label(&self) -> &str {
        if self.model_provider != "api" {
            return &self.model_provider;
        }
        let host = reqwest::Url::parse(&self.model_base)
            .ok()
            .and_then(|u| u.host_str().map(str::to_ascii_lowercase))
            .unwrap_or_default();
        match host.as_str() {
            "api.deepseek.com" => "deepseek",
            "dashscope.aliyuncs.com" => "dashscope",
            "ark.cn-beijing.volces.com" => "volcengine_ark",
            "api.siliconflow.cn" => "siliconflow",
            "api.openai.com" => "openai",
            "127.0.0.1" | "localhost" | "[::1]" => "ollama_local",
            _ => "openai_compatible",
        }
    }

    pub fn model_label(&self) -> &str {
        match self.model_provider.as_str() {
            "codex" => {
                if self.codex_model.is_empty() {
                    "codex-default"
                } else {
                    &self.codex_model
                }
            }
            "workbuddy" => {
                if self.workbuddy_model.is_empty() {
                    "workbuddy-default"
                } else {
                    &self.workbuddy_model
                }
            }
            _ => &self.model_name,
        }
    }
}
