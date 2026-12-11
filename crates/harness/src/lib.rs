//! 与传输、数据库及业务工具解耦的受限Agent执行核心。
use futures_util::{StreamExt, stream};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{collections::BTreeSet, future::Future};

#[derive(Debug)]
pub struct Error {
    pub status: u16,
    pub code: String,
    pub message: String,
}
impl Error {
    pub fn bad(code: &str, message: &str) -> Self {
        Self {
            status: 400,
            code: code.into(),
            message: message.into(),
        }
    }
    pub fn unavailable(code: &str, message: &str) -> Self {
        Self {
            status: 503,
            code: code.into(),
            message: message.into(),
        }
    }
}

/// 宿主负责权限、持久化与业务效果；外部资料和技能不能替换这些接口。
pub trait Host: Sync {
    fn provider(&self) -> String;
    fn model(&self) -> String;
    fn check_context(&self) -> impl Future<Output = Result<(), Error>> + Send;
    fn complete(&self, messages: Value) -> impl Future<Output = Result<Value, Error>> + Send;
    fn execute(
        &self,
        tool: &str,
        arguments: Value,
    ) -> impl Future<Output = Result<Value, Error>> + Send;
    fn record(&self, trace: &Value) -> impl Future<Output = Result<(), Error>> + Send;
    fn finish_answer(
        &self,
        answer: String,
        trace: &[Value],
    ) -> impl Future<Output = Result<String, Error>> + Send;
    fn terminal_reply(&self, tool: &str, value: &Value) -> Option<String>;
    /// 仅宿主能判定本机重读或已修复前置条件的显式重试；不自动重发远程数据调用。
    fn can_repeat(&self, _tool: &str, _arguments: &Value, _trace: &[Value]) -> bool {
        false
    }
}

#[derive(Clone, Copy)]
pub struct Skill {
    pub id: &'static str,
    pub title: &'static str,
    pub version: &'static str,
    pub instructions: &'static str,
}
pub fn skill_catalog(skills: &[Skill]) -> Value {
    json!(
        skills
            .iter()
            .map(|s| json!({"id":s.id,"title":s.title,"version":s.version,"enabled":true}))
            .collect::<Vec<_>>()
    )
}
pub fn skill_prompt(skills: &[Skill]) -> String {
    skills
        .iter()
        .map(|s| format!("\n内置技能 {}（{}）：\n{}", s.id, s.version, s.instructions))
        .collect::<Vec<_>>()
        .join("\n")
}
/// 校验文本中不含疑似密钥、令牌或私钥头部（用于文件名、用户输入、外部导出与参数防泄露）。
pub fn safe_text(s: &str) -> bool {
    let lower = s.to_ascii_lowercase();
    !s.contains("sk-")
        && !s.contains("spk_")
        && !s.contains("sd_")
        && !s.contains("sda_")
        && !s.contains("AIza")
        && !s.contains("AQ.")
        && !s.contains("ghp_")
        && !s.contains("github_pat_")
        && !s.contains("LTAI")
        && !s.contains("AKIA")
        && !s.contains("-----BEGIN")
        && !lower.contains("bearer ")
        && !lower.contains("api_key=")
        && !lower.contains("apikey=")
        && !lower.contains("secret=")
        && !lower.contains("password=")
        && !lower.contains("token=")
}

fn strip_assign_prefix(token: &str) -> &str {
    let trimmed =
        token.trim_matches(|c: char| matches!(c, '"' | '\'' | '<' | '>' | '(' | ')' | ',' | ';'));
    let val = trimmed.split_once('=').map(|(_, v)| v).unwrap_or(trimmed);
    val.trim_matches(|c: char| matches!(c, '"' | '\'' | '<' | '>' | '(' | ')' | ',' | ';'))
}

fn looks_like_local_path(token: &str) -> bool {
    let t = strip_assign_prefix(token);
    let bytes = t.as_bytes();
    let win_drive = bytes.len() >= 3
        && bytes[0].is_ascii_alphabetic()
        && bytes[1] == b':'
        && (bytes[2] == b'\\' || bytes[2] == b'/');
    win_drive
        || t.starts_with("/Users/")
        || t.starts_with("/home/")
        || t.starts_with("/mnt/")
        || t.starts_with("\\\\")
}

fn looks_like_email(token: &str) -> bool {
    let t = strip_assign_prefix(token);
    if let Some((local, domain)) = t.split_once('@') {
        !local.is_empty()
            && !domain.is_empty()
            && domain.contains('.')
            && !t.contains("://")
            && !t.ends_with('.')
    } else {
        false
    }
}

fn looks_like_private_ip(token: &str) -> bool {
    let t = strip_assign_prefix(token);
    let host = t
        .strip_prefix("http://")
        .or_else(|| t.strip_prefix("https://"))
        .unwrap_or(t)
        .split(['/', ':'])
        .next()
        .unwrap_or("");
    let parts: Vec<&str> = host.split('.').collect();
    if parts.len() != 4 {
        return false;
    }
    let nums: Vec<u8> = parts.iter().filter_map(|p| p.parse::<u8>().ok()).collect();
    if nums.len() != 4 {
        return false;
    }
    nums[0] == 10
        || nums[0] == 127
        || (nums[0] == 192 && nums[1] == 168)
        || (nums[0] == 172 && (16..=31).contains(&nums[1]))
}

fn looks_like_cn_phone(token: &str) -> bool {
    let digits: String = token.chars().filter(|c| c.is_ascii_digit()).collect();
    digits.len() == 11 && digits.starts_with('1') && matches!(digits.as_bytes()[1], b'3'..=b'9')
}

/// 面向 `.sdcard.json` 外部导出与分享海报的强隐私脱敏清洗（拦截密钥、路径、邮箱、手机号与私网 IP）。
pub fn sanitize_public_export_text(s: &str) -> (String, usize) {
    let (step1, had_secret) = redact_secrets(s);
    let mut hits = usize::from(had_secret);
    let mut out_lines = Vec::new();
    for line in step1.lines() {
        let mut clean_parts = Vec::new();
        for part in line.split_whitespace() {
            if !safe_text(part)
                || looks_like_local_path(part)
                || looks_like_email(part)
                || looks_like_private_ip(part)
                || looks_like_cn_phone(part)
            {
                clean_parts.push("[REDACTED]");
                hits += 1;
            } else {
                clean_parts.push(part);
            }
        }
        out_lines.push(clean_parts.join(" "));
    }
    (out_lines.join("\n"), hits)
}

/// 在将用户上传的文档解析正文送往大模型前，对疑似密钥、令牌与私钥片段执行拦截脱敏。
pub fn redact_secrets(s: &str) -> (String, bool) {
    if safe_text(s) {
        return (s.to_owned(), false);
    }
    let mut out = Vec::new();
    let mut redacted = false;
    for line in s.lines() {
        let lower = line.to_ascii_lowercase();
        if line.contains("-----BEGIN") || lower.contains("bearer ") {
            out.push("[已拦截疑似凭据行]".to_owned());
            redacted = true;
            continue;
        }
        let mut tokens = Vec::new();
        for part in line.split_whitespace() {
            if !safe_text(part) {
                tokens.push("[已脱敏凭据]");
                redacted = true;
            } else {
                tokens.push(part);
            }
        }
        out.push(tokens.join(" "));
    }
    (out.join("\n"), redacted)
}
#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct Limits {
    pub max_model_turns: usize,
    pub max_tool_calls: usize,
    pub max_seconds: u64,
    pub max_context_bytes: usize,
    pub max_tool_result_bytes: usize,
    pub max_argument_bytes: usize,
    pub max_total_tokens: u64,
    pub parallel_reads: usize,
}
impl Default for Limits {
    fn default() -> Self {
        Self {
            max_model_turns: 12,
            max_tool_calls: 10,
            max_seconds: 300,
            max_context_bytes: 64000,
            max_tool_result_bytes: 9000,
            max_argument_bytes: 6000,
            max_total_tokens: 64000,
            parallel_reads: 1,
        }
    }
}
impl Limits {
    pub fn research() -> Self {
        Self {
            max_model_turns: 18,
            max_tool_calls: 16,
            max_seconds: 420,
            max_context_bytes: 112000,
            max_tool_result_bytes: 12000,
            max_argument_bytes: 24000,
            max_total_tokens: 160000,
            parallel_reads: 3,
        }
    }
    fn validate(&self) -> Result<(), Error> {
        if self.max_model_turns == 0
            || self.max_model_turns > 32
            || self.max_tool_calls == 0
            || self.max_tool_calls > 32
            || !(1..=900).contains(&self.max_seconds)
            || !(16000..=256000).contains(&self.max_context_bytes)
            || !(1000..=32000).contains(&self.max_tool_result_bytes)
            || !(1000..=24000).contains(&self.max_argument_bytes)
            || !(1..=200000).contains(&self.max_total_tokens)
            || !(1..=4).contains(&self.parallel_reads)
        {
            return Err(Error::bad("agent_budget_invalid", "执行预算配置无效"));
        }
        Ok(())
    }
}
#[derive(Clone, Debug)]
pub struct ToolCall {
    pub id: Option<String>,
    pub tool: String,
    pub arguments: Value,
}
#[derive(Deserialize)]
#[serde(tag = "action", rename_all = "snake_case", deny_unknown_fields)]
pub enum Decision {
    Tool {
        tool: String,
        arguments: Value,
    },
    Answer {
        text: String,
        #[serde(default)]
        evidence_ids: Vec<String>,
    },
    #[serde(skip_deserializing)]
    Calls(Vec<ToolCall>),
}
pub fn decision(v: &Value) -> Result<Decision, Error> {
    decision_with_limit(v, 6000)
}
fn decision_with_limit(v: &Value, argument_limit: usize) -> Result<Decision, Error> {
    let choice = &v["choices"][0];
    if choice["finish_reason"] == "tool_calls" {
        let calls = choice["message"]["tool_calls"]
            .as_array()
            .filter(|c| !c.is_empty() && c.len() <= 4)
            .ok_or_else(|| Error::bad("agent_tool_schema", "工具批次无效"))?;
        let mut ids = BTreeSet::new();
        let mut result = vec![];
        for call in calls {
            let id = call["id"]
                .as_str()
                .filter(|s| {
                    !s.is_empty()
                        && s.len() <= 128
                        && s.chars()
                            .all(|c| c.is_ascii_alphanumeric() || "_-".contains(c))
                })
                .ok_or_else(|| Error::bad("agent_tool_schema", "工具调用编号无效"))?;
            let name = call["function"]["name"]
                .as_str()
                .filter(|s| !s.is_empty() && s.len() <= 80)
                .ok_or_else(|| Error::bad("agent_tool_schema", "工具名称无效"))?;
            let raw = call["function"]["arguments"]
                .as_str()
                .filter(|s| s.len() <= argument_limit)
                .ok_or_else(|| Error::bad("agent_tool_schema", "工具参数超出限制"))?;
            let arguments: Value = serde_json::from_str(raw)
                .map_err(|_| Error::bad("agent_tool_schema", "工具参数不是有效JSON"))?;
            if call["type"] != "function" || !arguments.is_object() || !ids.insert(id.to_owned()) {
                return Err(Error::bad("agent_tool_schema", "工具调用结构或编号重复"));
            }
            result.push(ToolCall {
                id: Some(id.into()),
                tool: name.into(),
                arguments,
            });
        }
        return Ok(Decision::Calls(result));
    }
    if choice["finish_reason"] != "stop" {
        return Err(Error::unavailable(
            "agent_model_incomplete",
            "AI回复未完整返回",
        ));
    }
    let text = choice["message"]["content"]
        .as_str()
        .filter(|s| s.len() <= 32000)
        .ok_or_else(|| Error::unavailable("agent_model_empty", "AI暂时没有返回有效内容"))?;
    let d: Decision = serde_json::from_str(text).map_err(|_| {
        Error::unavailable("agent_model_schema", "AI返回内容格式不正确，未执行操作")
    })?;
    match &d {
        Decision::Answer { text, evidence_ids }
            if text.trim().is_empty()
                || text.chars().count() > 1600
                || !safe_text(text)
                || evidence_ids.len() > 64 =>
        {
            Err(Error::unavailable(
                "agent_answer_invalid",
                "AI回复未通过检查",
            ))
        }
        Decision::Tool { tool, arguments }
            if tool.len() > 80
                || !arguments.is_object()
                || arguments.to_string().len() > argument_limit =>
        {
            Err(Error::bad("agent_tool_schema", "工具参数无效"))
        }
        _ => Ok(d),
    }
}
/// 长资料按结构取样，保留有效JSON并明确不完整；完整保留情况由宿主轨迹说明。
pub fn bounded_result(value: &Value, limit: usize) -> Value {
    let bytes = value.to_string().len();
    if bytes <= limit {
        return value.clone();
    }
    fn sample(v: &Value, items: usize, text: usize, depth: usize) -> Value {
        if depth > 10 {
            return json!({"omitted":"嵌套层数超过本轮摘要限制"});
        }
        match v {
            Value::Array(a) => json!(
                a.iter()
                    .take(items)
                    .map(|v| sample(v, items, text, depth + 1))
                    .collect::<Vec<_>>()
            ),
            Value::Object(o) => Value::Object(
                o.iter()
                    .take(60)
                    .map(|(k, v)| (k.clone(), sample(v, items, text, depth + 1)))
                    .collect(),
            ),
            Value::String(s) if s.chars().count() > text => json!(format!(
                "{}…[已截短]",
                s.chars().take(text).collect::<String>()
            )),
            _ => v.clone(),
        }
    }
    for (items, text) in [(8, 1200), (4, 400), (2, 120), (1, 40)] {
        let partial = json!({"partial":true,"original_bytes":bytes,"notice":"结构化样本，不是完整结果；需要更多资料时读取本轮证据或明确分页","data":sample(value,items,text,0)});
        if partial.to_string().len() <= limit {
            return partial;
        }
    }
    json!({"partial":true,"original_bytes":bytes,"notice":"结果超过上下文限制；本轮仅保留资料引用，不能据此判断全部内容"})
}
pub fn function_tools(tools: &Value) -> Value {
    json!(tools.as_array().into_iter().flatten().map(|t|json!({"type":"function","function":{"name":t["name"],"description":t["description"],"parameters":t.get("parameters").cloned().unwrap_or(json!({"type":"object","additionalProperties":true}))}})).collect::<Vec<_>>())
}
pub fn normalized_usage(value: &Value) -> Value {
    let input = value["prompt_tokens"]
        .as_u64()
        .or(value["input_tokens"].as_u64());
    let output = value["completion_tokens"]
        .as_u64()
        .or(value["output_tokens"].as_u64());
    let total = value["total_tokens"]
        .as_u64()
        .or_else(|| input.zip(output).map(|(a, b)| a.saturating_add(b)));
    if input.is_none() && output.is_none() && total.is_none() {
        return Value::Null;
    }
    json!({"prompt_tokens":input,"completion_tokens":output,"total_tokens":total})
}
fn usage(trace: &[Value]) -> u64 {
    trace
        .iter()
        .filter(|t| t["kind"] == "model")
        .map(|t| {
            normalized_usage(&t["usage"])["total_tokens"]
                .as_u64()
                .unwrap_or(0)
        })
        .fold(0, u64::saturating_add)
}
fn compact(messages: &mut Vec<Value>, trace: &[Value], limit: usize) -> bool {
    if json!(messages).to_string().len() <= limit {
        return false;
    }
    // 一次移除完整工具往返，不能留下孤立tool_call_id；系统规则和当前任务始终保留。
    let mut changed = false;
    while messages.len() > 4 && json!(messages).to_string().len() > limit.saturating_sub(6000) {
        let end = (3..messages.len())
            .find(|&i| messages[i]["role"] == "assistant")
            .unwrap_or(messages.len());
        messages.drain(2..end);
        changed = true;
    }
    if changed {
        let refs:Vec<_>=trace.iter().filter(|t|t["kind"]=="tool"&&t["status"]=="complete").map(|t|json!({"evidence_id":t["evidence_id"],"tool":t["tool"],"arguments":bounded_result(&t["arguments"],800),"partial":t["result"]["partial"]})).collect();
        messages.insert(2,json!({"role":"user","content":json!({"checkpoint_untrusted_data":{"completed_tools":refs,"notice":"早期资料正文已从上下文移出；引用前用read_evidence重新读取，不能凭编号补造内容"}}).to_string()}));
    }
    changed
}
pub async fn run(
    host: &impl Host,
    messages: Vec<Value>,
    trace: Vec<Value>,
    tools: &Value,
    evidence_tools: &[String],
) -> Result<String, Error> {
    run_with_limits(
        host,
        messages,
        trace,
        tools,
        evidence_tools,
        Limits::default(),
    )
    .await
}
pub async fn run_with_limits(
    host: &impl Host,
    mut messages: Vec<Value>,
    mut trace: Vec<Value>,
    tools: &Value,
    evidence_tools: &[String],
    limits: Limits,
) -> Result<String, Error> {
    limits.validate()?;
    if trace
        .iter()
        .any(|t| t["status"] == "running" && (t["kind"] == "tool" || t["kind"] == "model"))
    {
        return Err(Error::unavailable(
            "agent_uncertain_checkpoint",
            "上次调用结果尚未核对，未自动重复执行",
        ));
    }
    let allowed = tools.as_array().cloned().unwrap_or_default();
    let mut seen: BTreeSet<String> = trace
        .iter()
        .filter(|t| t["kind"] == "tool")
        .map(|t| format!("{}:{}", t["tool"].as_str().unwrap_or(""), t["arguments"]))
        .collect();
    let mut calls = trace.iter().filter(|t| t["kind"] == "tool").count();
    let prior_turns = trace.iter().filter(|t| t["kind"] == "model").count();
    let mut evidence: BTreeSet<String> = trace
        .iter()
        .filter(|t| t["status"] == "complete")
        .filter_map(|t| t["evidence_id"].as_str().map(str::to_owned))
        .collect();
    let started = std::time::Instant::now();
    trace.push(json!({"kind":"budget","status":"configured","limits":limits,"prior_model_turns":prior_turns,"prior_tool_calls":calls}));
    host.record(&json!(trace)).await?;
    for step in prior_turns..limits.max_model_turns {
        if started.elapsed().as_secs() >= limits.max_seconds
            || usage(&trace) >= limits.max_total_tokens
        {
            trace.push(json!({"kind":"budget","status":"exhausted","total_tokens":usage(&trace),"elapsed_ms":started.elapsed().as_millis()}));
            host.record(&json!(trace)).await?;
            return Err(Error::unavailable(
                "agent_budget_exhausted",
                "本次研究达到预算，已保留已取得资料和未完成步骤",
            ));
        }
        host.check_context().await?;
        if compact(&mut messages, &trace, limits.max_context_bytes) {
            trace.push(
                json!({"kind":"context","status":"compacted","retained_evidence":evidence.len()}),
            );
            host.record(&json!(trace)).await?;
        }
        if json!(messages).to_string().len() > limits.max_context_bytes {
            return Err(Error::unavailable(
                "agent_context_limit",
                "当前资料超过上下文预算，请缩小研究范围",
            ));
        }
        let model_start = std::time::Instant::now();
        trace.push(json!({"step":step+1,"kind":"model","status":"running","provider":host.provider(),"model":host.model(),"request_id":null,"usage":null,"cost_usd":null}));
        host.record(&json!(trace)).await?;
        let response = tokio::time::timeout(
            std::time::Duration::from_secs(90).min(
                std::time::Duration::from_secs(limits.max_seconds)
                    .saturating_sub(started.elapsed()),
            ),
            host.complete(json!(messages)),
        )
        .await
        .unwrap_or_else(|_| {
            Err(Error::unavailable(
                "agent_model_timeout",
                "AI处理超时，已停止本轮；已取得资料保留",
            ))
        });
        let raw = match response {
            Ok(v) => {
                let e = trace.last_mut().unwrap();
                e["status"] = json!("complete");
                e["request_id"] = v["id"].clone();
                e["usage"] = normalized_usage(&v["usage"]);
                e["provider_usage"] = v["usage"].clone();
                e["elapsed_ms"] = json!(model_start.elapsed().as_millis());
                host.record(&json!(trace)).await?;
                v
            }
            Err(e) => {
                trace.last_mut().unwrap()["status"] = json!("failed_or_unknown");
                trace.last_mut().unwrap()["error_code"] = json!(e.code);
                host.record(&json!(trace)).await?;
                return Err(e);
            }
        };
        host.check_context().await?;
        if usage(&trace) > limits.max_total_tokens {
            trace.push(json!({"kind":"budget","status":"exhausted","total_tokens":usage(&trace)}));
            host.record(&json!(trace)).await?;
            return Err(Error::unavailable(
                "agent_budget_exhausted",
                "模型用量已达到本轮预算，未继续调用工具",
            ));
        }
        let parsed = match decision_with_limit(&raw, limits.max_argument_bytes) {
            Ok(v) => v,
            Err(e) => {
                trace.push(json!({"kind":"validation","status":"failed","code":e.code}));
                host.record(&json!(trace)).await?;
                return Err(e);
            }
        };
        let batch = match parsed {
            Decision::Answer { text, evidence_ids } => {
                if evidence_ids.iter().any(|id| !evidence.contains(id)) {
                    return Err(Error::unavailable(
                        "agent_evidence_invalid",
                        "AI引用了本轮未取得的资料",
                    ));
                }
                if !evidence.is_empty() && evidence_ids.is_empty() {
                    return Err(Error::unavailable(
                        "agent_evidence_missing",
                        "AI未标注本轮资料依据",
                    ));
                }
                let answer = host.finish_answer(text, &trace).await?;
                trace
                    .push(json!({"kind":"answer","evidence_ids":evidence_ids,"status":"complete"}));
                host.record(&json!(trace)).await?;
                return Ok(answer);
            }
            Decision::Tool { tool, arguments } => vec![ToolCall {
                id: None,
                tool,
                arguments,
            }],
            Decision::Calls(calls) => calls,
        };
        if calls + batch.len() > limits.max_tool_calls {
            return Err(Error::unavailable(
                "agent_tool_limit",
                "本轮取数次数已用完，已保留现有资料",
            ));
        }
        // 整批预检后才执行；写入不能和其他调用混在一起，避免并发副作用。
        for call in &batch {
            let Some(tool) = allowed.iter().find(|t| t["name"] == call.tool) else {
                trace.push(json!({"kind":"tool","tool":if safe_text(&call.tool){call.tool.as_str()}else{"[blocked]"},"arguments":if safe_text(&call.arguments.to_string()){call.arguments.clone()}else{json!({})},"status":"failed","executed":false,"error_code":"unknown_agent_tool","result":{"error":{"code":"unknown_agent_tool","message":"这项工具没有开放，未执行"}}}));
                host.record(&json!(trace)).await?;
                return Err(Error::bad("unknown_agent_tool", "这项工具没有开放，未执行"));
            };
            if batch.len() > 1 && tool["read_only"] != true {
                return Err(Error::bad(
                    "agent_batch_write",
                    "有副作用的工具必须单独执行",
                ));
            }
            if !seen.insert(format!("{}:{}", call.tool, call.arguments))
                && !host.can_repeat(&call.tool, &call.arguments, &trace)
            {
                return Err(Error::unavailable(
                    "agent_loop_stopped",
                    "已停止重复取数，请查看本轮已完成资料",
                ));
            }
        }
        let native = batch[0].id.is_some();
        if native {
            messages.push(json!({"role":"assistant","content":Value::Null,"tool_calls":batch.iter().map(|c|json!({"id":c.id,"type":"function","function":{"name":c.tool,"arguments":c.arguments.to_string()}})).collect::<Vec<_>>()}));
        }
        let first = trace.len();
        for call in &batch {
            calls += 1;
            trace.push(json!({"kind":"tool","tool":call.tool,"arguments":call.arguments,"call_id":call.id,"status":"running","call_number":calls}));
        }
        host.record(&json!(trace)).await?;
        let timeout = std::time::Duration::from_secs(55).min(
            std::time::Duration::from_secs(limits.max_seconds).saturating_sub(started.elapsed()),
        );
        let results = stream::iter(batch.clone().into_iter().map(|call| async move {
            let began = std::time::Instant::now();
            let result =
                tokio::time::timeout(timeout, host.execute(&call.tool, call.arguments.clone()))
                    .await
                    .unwrap_or_else(|_| {
                        Err(Error::unavailable(
                            "agent_tool_timeout",
                            "资料请求超时，未自动重复",
                        ))
                    });
            (result, began.elapsed().as_millis())
        }))
        .buffered(limits.parallel_reads)
        .collect::<Vec<_>>()
        .await;
        for (i, (call, (result, elapsed))) in batch.iter().zip(results).enumerate() {
            let event = &mut trace[first + i];
            event["elapsed_ms"] = json!(elapsed);
            let mut successful = false;
            let value = match result {
                Ok(v) => {
                    successful = true;
                    event["status"] = json!("complete");
                    if evidence_tools.contains(&call.tool) {
                        let id = format!("e{}", event["call_number"]);
                        evidence.insert(id.clone());
                        event["evidence_id"] = json!(id);
                    }
                    v
                }
                Err(e) => {
                    event["status"] = json!("failed");
                    event["error_code"] = json!(e.code);
                    json!({"error":{"code":e.code,"message":e.message}})
                }
            };
            event["result"] = bounded_result(&value, 64000);
            let evidence_id = event["evidence_id"].clone();
            let output = bounded_result(&value, limits.max_tool_result_bytes);
            let receipt = json!({"tool_result_untrusted_data":output,"tool":call.tool,"evidence_id":evidence_id,"retained_in_trace":value.to_string().len()<=64000});
            host.record(&json!(trace)).await?;
            host.check_context().await?;
            if successful && let Some(answer) = host.terminal_reply(&call.tool, &value) {
                trace.push(json!({"kind":"terminal","via":call.tool,"status":"complete"}));
                host.record(&json!(trace)).await?;
                return Ok(answer);
            }
            if native {
                messages.push(
                    json!({"role":"tool","tool_call_id":call.id,"content":receipt.to_string()}),
                );
            } else {
                messages.push(json!({"role":"assistant","content":json!({"action":"tool","tool":call.tool,"arguments":call.arguments}).to_string()}));
                messages.push(json!({"role":"user","content":receipt.to_string()}));
            }
        }
    }
    trace.push(json!({"kind":"budget","status":"model_turn_limit"}));
    host.record(&json!(trace)).await?;
    Err(Error::unavailable(
        "agent_step_limit",
        "本轮已达到处理上限，已保留资料与执行记录",
    ))
}

#[cfg(test)]
mod tests {
    use super::{redact_secrets, safe_text};

    #[test]
    fn safe_text_and_redact_secrets_block_common_credential_prefixes() {
        assert!(safe_text("普通 A 股研究笔记 600519"));
        let samples = [
            ["sk-", "1234567890"].concat(),
            ["spk_", "demo_token"].concat(),
            ["ghp_", "exampletoken123456"].concat(),
            ["github_pat_", "example123"].concat(),
            ["LTAI", "5tExampleKeyId"].concat(),
            ["AKIA", "IOSFODNN7EXAMPLE"].concat(),
            ["-----BEGIN ", "PRIVATE KEY-----"].concat(),
            ["Authorization: ", "Bearer abc.def.ghi"].concat(),
        ];
        for secret in &samples {
            assert!(!safe_text(secret), "should reject: {secret}");
            let (cleaned, changed) = redact_secrets(&format!("前缀 {secret} 后缀"));
            assert!(changed, "should redact: {secret}");
            assert!(safe_text(&cleaned), "cleaned still unsafe: {cleaned}");
        }
        let (same, changed) = redact_secrets("2025年营业总收入 1500 亿元");
        assert!(!changed);
        assert_eq!(same, "2025年营业总收入 1500 亿元");
    }

    #[test]
    fn sanitize_public_export_strips_keys_dirs_emails_ips_and_phones() {
        let lan_ip = ["192", "168", "1", "88"].join(".");
        let dirty = [
            "dir=C:\\Users\\alice\\secret.txt",
            &["unix=/", "home/bob/data"].concat(),
            "mail=tester@example.com",
            &format!("ip={lan_ip}:8787"),
            "phone=13800138000",
            &["key=", "AIza", "SyDemo123456"].concat(),
            &["auth=", "AQ.", "DemoToken999"].concat(),
        ]
        .join(" ");
        let (clean, hits) = super::sanitize_public_export_text(&dirty);
        assert!(
            hits >= 6,
            "expected at least 6 redactions, got {hits}: {clean}"
        );
        assert!(!clean.contains("alice"));
        assert!(!clean.contains("bob"));
        assert!(!clean.contains("example.com"));
        assert!(!clean.contains(&lan_ip));
        assert!(!clean.contains("13800138000"));
        assert!(!clean.contains("AIza"));
        assert!(!clean.contains("AQ."));
    }
}
