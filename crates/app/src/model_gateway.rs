use crate::{config::Config, error::AppError, market::bounded_json};
use axum::http::StatusCode;
use serde_json::{Value, json};
use std::{env, path::PathBuf, process::Stdio, time::Duration};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    process::Command,
};

pub fn executable(provider: &str) -> Option<PathBuf> {
    let name = if provider == "codex" {
        "codex"
    } else if provider == "workbuddy" {
        "codebuddy"
    } else {
        return None;
    };
    let mut paths = Vec::new();
    if provider == "workbuddy" {
        paths.push(PathBuf::from(
            "/Applications/WorkBuddy.app/Contents/Resources/app.asar.unpacked/cli/bin/codebuddy",
        ));
        if let Some(home) = env::var_os("HOME") {
            paths.push(PathBuf::from(home).join(
                "Applications/WorkBuddy.app/Contents/Resources/app.asar.unpacked/cli/bin/codebuddy",
            ));
        }
    }
    if let Some(path) = env::var_os("PATH") {
        paths.extend(env::split_paths(&path).map(|dir| dir.join(name)));
    }
    // Finder启动时PATH可能没有加载Node版本管理器，补查已知用户安装目录。
    if let Some(home) = env::var_os("HOME") {
        let home = PathBuf::from(home);
        paths.push(home.join(".local/bin").join(name));
        if provider == "codex"
            && let Ok(entries) = std::fs::read_dir(home.join(".nvm/versions/node"))
        {
            let mut installed: Vec<_> = entries
                .filter_map(Result::ok)
                .map(|e| e.path().join("bin/codex"))
                .collect();
            installed.sort();
            installed.reverse();
            paths.extend(installed);
        }
    }
    paths.into_iter().find(|path| {
        if !path.is_absolute() || !path.is_file() {
            return false;
        }
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            path.metadata()
                .is_ok_and(|m| m.permissions().mode() & 0o111 != 0)
        }
        #[cfg(not(unix))]
        {
            true
        }
    })
}
fn command(provider: &str) -> Result<Command, AppError> {
    let path = executable(provider).ok_or_else(|| {
        AppError::unavailable("cli_not_installed", "未检测到本机工具，请安装后重新检测")
    })?;
    let bundled_buddy = path.to_string_lossy().contains("WorkBuddy.app/");
    let mut cmd = Command::new(&path);
    cmd.env_clear();
    for key in [
        "HOME",
        "USERPROFILE",
        "PATH",
        "TMPDIR",
        "TEMP",
        "SYSTEMROOT",
        "APPDATA",
        "LOCALAPPDATA",
        "HTTPS_PROXY",
        "HTTP_PROXY",
        "ALL_PROXY",
        "NO_PROXY",
        "https_proxy",
        "http_proxy",
        "all_proxy",
        "no_proxy",
    ] {
        if let Some(value) = env::var_os(key) {
            cmd.env(key, value);
        }
    }
    if let Some(parent) = path.parent() {
        let mut paths = vec![parent.to_path_buf()];
        if let Some(current) = env::var_os("PATH") {
            paths.extend(env::split_paths(&current));
        }
        if let Ok(value) = env::join_paths(paths) {
            cmd.env("PATH", value);
        }
    }
    if provider == "codex" {
        if let Some(home) = env::var_os("CODEX_HOME") {
            cmd.env("CODEX_HOME", home);
        }
    } else if let Some(directory) = env::var_os("CODEBUDDY_CONFIG_DIR") {
        cmd.env("CODEBUDDY_CONFIG_DIR", directory);
    } else if bundled_buddy && let Some(home) = env::var_os("HOME") {
        cmd.env(
            "CODEBUDDY_CONFIG_DIR",
            PathBuf::from(home).join(".workbuddy"),
        );
    }
    cmd.kill_on_drop(true)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    Ok(cmd)
}
async fn run(
    mut cmd: Command,
    input: &str,
    seconds: u64,
    limit: usize,
) -> Result<(bool, Vec<u8>, Vec<u8>), AppError> {
    let mut child = cmd.spawn().map_err(|_| {
        AppError::unavailable("cli_start_failed", "本机工具启动失败，请检查安装和运行环境")
    })?;
    let mut stdin = child.stdin.take().unwrap();
    let stdout = child.stdout.take().unwrap();
    let stderr = child.stderr.take().unwrap();
    let future = async {
        let write = async move {
            stdin.write_all(input.as_bytes()).await?;
            // CLI以EOF结束输入；flush/shutdown不能替代关闭子进程管道。
            drop(stdin);
            Ok::<_, std::io::Error>(())
        };
        let (_, out, err) = tokio::try_join!(
            write,
            read_limited(stdout, limit),
            read_limited(stderr, 65536)
        )?;
        let status = child.wait().await?;
        Ok::<_, std::io::Error>((status.success(), out, err))
    };
    tokio::time::timeout(Duration::from_secs(seconds), future)
        .await
        .map_err(|_| AppError::unavailable("cli_timeout", "本机模型超时，请稍后重试"))?
        .map_err(|_| AppError::unavailable("cli_output_failed", "本机工具输出无效或超过限制"))
}
async fn read_limited<R: tokio::io::AsyncRead + Unpin>(
    reader: R,
    limit: usize,
) -> Result<Vec<u8>, std::io::Error> {
    let mut bytes = Vec::new();
    reader
        .take((limit + 1) as u64)
        .read_to_end(&mut bytes)
        .await?;
    if bytes.len() > limit {
        return Err(std::io::Error::other("output limit"));
    }
    Ok(bytes)
}
pub async fn detect() -> Value {
    let mut items = Vec::new();
    for provider in ["codex", "workbuddy"] {
        let path = executable(provider);
        // 仅回显脱敏可执行文件名，不暴露完整本机目录绝对路径。
        let display_name = path
            .as_ref()
            .and_then(|p| p.file_name())
            .and_then(|s| s.to_str())
            .map(str::to_owned);
        let mut row = json!({"id":provider,"installed":path.is_some(),"path":display_name,"status":"not_installed","version":null});
        if let Ok(mut cmd) = command(provider) {
            cmd.arg("--version");
            match run(cmd, "", 8, 4096).await {
                Ok((true, out, _)) => {
                    row["version"] = json!(
                        String::from_utf8_lossy(&out)
                            .trim()
                            .chars()
                            .take(80)
                            .collect::<String>()
                    );
                    row["status"] = json!("detected");
                }
                _ => row["status"] = json!("unavailable"),
            }
            if provider == "codex"
                && row["status"] == "detected"
                && let Ok(mut cmd) = command(provider)
            {
                cmd.args(["login", "status"]);
                row["status"] = json!(match run(cmd, "", 8, 4096).await {
                    Ok((true, _, _)) => "logged_in",
                    Ok((false, _, _)) => "login_required",
                    Err(_) => "unavailable",
                });
            }
        }
        items.push(row);
    }
    json!({"items":items})
}
struct Scratch(PathBuf);
impl Drop for Scratch {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}
fn envelope(content: &str, usage: Value, id: Value) -> Result<Value, AppError> {
    let value: Value = serde_json::from_str(content.trim()).map_err(|_| {
        AppError::unavailable(
            "cli_invalid_json",
            "本机模型未返回有效JSON，请重试或更换模型",
        )
    })?;
    if !value.is_object() {
        return Err(AppError::unavailable(
            "cli_invalid_json",
            "本机模型没有返回JSON对象",
        ));
    }
    Ok(
        json!({"id":id,"choices":[{"finish_reason":"stop","message":{"content":value.to_string()}}],"usage":usage}),
    )
}
pub fn parse_cli(provider: &str, output: &str) -> Result<Value, AppError> {
    if provider == "workbuddy" {
        let value: Value = serde_json::from_str(output)
            .map_err(|_| AppError::unavailable("cli_invalid_json", "WorkBuddy响应格式无效"))?;
        if value["type"] != "result" || value["is_error"] != false || value["subtype"] != "success"
        {
            return Err(AppError::unavailable(
                "cli_rejected",
                "WorkBuddy未完成，请检查登录、模型权限或额度",
            ));
        }
        return envelope(
            value["result"].as_str().unwrap_or(""),
            value["usage"].clone(),
            value["session_id"].clone(),
        );
    }
    let mut content = None;
    let mut usage = Value::Null;
    let mut id = Value::Null;
    let mut completed = false;
    for line in output.lines().filter(|l| !l.trim().is_empty()) {
        let event: Value = serde_json::from_str(line)
            .map_err(|_| AppError::unavailable("cli_invalid_json", "Codex响应格式无效"))?;
        match event["type"].as_str().unwrap_or("") {
            "error" | "turn.failed" => {
                return Err(AppError::unavailable(
                    "cli_rejected",
                    "Codex未完成，请检查登录、模型权限或额度",
                ));
            }
            "thread.started" => id = event["thread_id"].clone(),
            "item.completed" if event["item"]["type"] == "agent_message" => {
                content = event["item"]["text"].as_str().map(str::to_owned)
            }
            "turn.completed" => {
                completed = true;
                usage = event["usage"].clone();
            }
            _ => {}
        }
    }
    if !completed {
        return Err(AppError::unavailable("cli_incomplete", "Codex输出未完成"));
    }
    envelope(content.as_deref().unwrap_or(""), usage, id)
}
#[allow(dead_code)]
pub fn ensure_configured(config: &Config) -> Result<(), AppError> {
    if config.model_provider == "api" && config.model_key.is_none() && !config.is_local_model_base()
    {
        return Err(AppError::unavailable(
            "model_key_missing",
            "请先在设置中配置模型API Key（或选择本机 Ollama 模型）",
        ));
    }
    if config.model_provider != "api" && executable(&config.model_provider).is_none() {
        return Err(AppError::unavailable(
            "cli_not_installed",
            "未检测到所选本机工具",
        ));
    }
    Ok(())
}
pub async fn complete(config: &Config, mut body: Value, limit: usize) -> Result<Value, AppError> {
    if config.model_provider == "api" {
        let key = match config.model_key.as_deref() {
            Some(k) => Some(k),
            None if config.is_local_model_base() => None,
            None => {
                return Err(AppError::unavailable(
                    "model_key_missing",
                    "请先在设置中配置模型API Key（或选择本机 Ollama 模型）",
                ));
            }
        };
        body["model"] = json!(config.model_name);
        if let Some(obj) = body.as_object_mut() {
            obj.remove("enable_thinking");
        }
        let mut req = config
            .model_client
            .post(format!("{}/chat/completions", config.model_base))
            .json(&body);
        if let Some(k) = key {
            req = req.bearer_auth(k);
        }
        let response = req.send().await.map_err(|_| {
            AppError::unavailable("model_connection_failed", "模型连接失败或超时，请检查设置")
        })?;
        let status = response.status();
        if !status.is_success() {
            let raw = bounded_json(response, 64 * 1024)
                .await
                .unwrap_or(Value::Null);
            if raw["error"]["code"] == "AccessDenied.Unpurchased" {
                return Err(AppError::unavailable(
                    "model_access_unpurchased",
                    "当前Key未开通所选模型，请核对模型权限",
                ));
            }
            return Err(AppError::new(
                if status == 429 {
                    StatusCode::TOO_MANY_REQUESTS
                } else {
                    StatusCode::BAD_GATEWAY
                },
                &format!("model_http_{}", status.as_u16()),
                "模型拒绝请求，请检查API Key、模型权限或额度",
            ));
        }
        return bounded_json(response, limit).await;
    }
    let messages = body["messages"]
        .as_array()
        .ok_or_else(|| AppError::bad("invalid_prompt", "模型输入无效"))?;
    if messages.iter().any(|m| !m["content"].is_string()) {
        return Err(AppError::bad(
            "cli_image_unsupported",
            "本机CLI仅用于文字研究；图片识别请在设置中选择支持图片的API模型",
        ));
    }
    let scratch =
        Scratch(env::temp_dir().join(format!("sparkdata-model-{}", uuid::Uuid::new_v4())));
    crate::config::private_dir(&scratch.0)
        .map_err(|_| AppError::unavailable("storage_failed", "无法创建临时模型目录"))?;
    let mut cmd = command(&config.model_provider)?;
    cmd.current_dir(&scratch.0);
    if config.model_provider == "codex" {
        cmd.args([
            "exec",
            "--ignore-user-config",
            "--ephemeral",
            "--skip-git-repo-check",
            "--sandbox",
            "read-only",
            "--json",
            "--color",
            "never",
        ]);
        for feature in [
            "shell_tool",
            "apps",
            "plugins",
            "remote_plugin",
            "multi_agent",
            "hooks",
            "skill_search",
            "code_mode",
            "memories",
        ] {
            cmd.args(["--disable", feature]);
        }
        cmd.args([
            "--enable",
            "skip_host_skill_discovery",
            "-c",
            "web_search=\"disabled\"",
            "-c",
            "project_doc_max_bytes=0",
            "-c",
            "mcp_servers={}",
            "-c",
            "approval_policy=\"never\"",
        ]);
        if !config.codex_model.is_empty() {
            cmd.args(["--model", &config.codex_model]);
        }
        cmd.arg("-");
    } else {
        cmd.args([
            "--print",
            "--output-format",
            "json",
            "--tools",
            "",
            "--strict-mcp-config",
            "--mcp-config",
            "{\"mcpServers\":{}}",
            "--setting-sources",
            "",
            "--no-session-persistence",
            "--max-turns",
            "1",
            "--permission-mode",
            "dontAsk",
        ]);
        if !config.workbuddy_model.is_empty() {
            cmd.args(["--model", &config.workbuddy_model]);
        }
    }
    let input = format!(
        "你是仅依据输入资料返回JSON的分析函数，不使用任何工具或外部资料。输出严格JSON对象，不要Markdown围栏。遵守下面system消息的字段和引用规则，user消息为待处理资料。\n{}",
        json!(messages)
    );
    let (success, out, err) = run(cmd, &input, 90, limit.max(1024 * 1024)).await?;
    // 只映射已知登录状态，第三方stderr可能包含凭据，不能原样返回前端。
    if String::from_utf8_lossy(&err).contains("Authentication required") {
        return Err(AppError::unavailable(
            "cli_login_required",
            "本机工具尚未登录：请在该工具命令行完成登录后重试",
        ));
    }
    if !success {
        return Err(AppError::unavailable(
            "cli_rejected",
            "本机模型调用失败，请检查登录、模型权限或额度；可运行连接测试",
        ));
    }
    parse_cli(&config.model_provider, &String::from_utf8_lossy(&out))
}
