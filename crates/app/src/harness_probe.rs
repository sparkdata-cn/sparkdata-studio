//! Shell验收使用的离线宿主；执行生产harness，不访问网络、记忆或业务状态。
use serde_json::{Value, json};
use sparkdata_harness::{Error, Host, Limits};
use std::sync::{
    Mutex,
    atomic::{AtomicUsize, Ordering},
};
struct Probe {
    input: Value,
    trace: Mutex<Value>,
    messages: Mutex<Vec<Value>>,
    turn: AtomicUsize,
    calls: AtomicUsize,
    concurrent: AtomicUsize,
    max_concurrent: AtomicUsize,
}
impl Host for Probe {
    fn provider(&self) -> String {
        "offline-probe".into()
    }
    fn model(&self) -> String {
        "fixture".into()
    }
    async fn check_context(&self) -> Result<(), Error> {
        Ok(())
    }
    async fn complete(&self, messages: Value) -> Result<Value, Error> {
        self.messages.lock().unwrap().push(messages);
        let n = self.turn.fetch_add(1, Ordering::SeqCst);
        self.input["responses"]
            .get(n)
            .cloned()
            .ok_or_else(|| Error::unavailable("fixture_exhausted", "合成响应用尽"))
    }
    async fn execute(&self, tool: &str, arguments: Value) -> Result<Value, Error> {
        self.calls.fetch_add(1, Ordering::SeqCst);
        let concurrent = self.concurrent.fetch_add(1, Ordering::SeqCst) + 1;
        self.max_concurrent.fetch_max(concurrent, Ordering::SeqCst);
        tokio::time::sleep(std::time::Duration::from_millis(
            self.input["delay_ms"].as_u64().unwrap_or(1).min(50),
        ))
        .await;
        self.concurrent.fetch_sub(1, Ordering::SeqCst);
        if tool == "read_evidence" {
            let trace = self.trace.lock().unwrap();
            return trace
                .as_array()
                .into_iter()
                .flatten()
                .find(|t| t["evidence_id"] == arguments["evidence_id"])
                .map(|t| t["result"].clone())
                .ok_or_else(|| Error::bad("evidence_missing", "本轮证据不存在"));
        }
        Ok(self.input["outputs"][tool].clone())
    }
    async fn record(&self, trace: &Value) -> Result<(), Error> {
        *self.trace.lock().unwrap() = trace.clone();
        Ok(())
    }
    async fn finish_answer(&self, answer: String, _: &[Value]) -> Result<String, Error> {
        Ok(answer)
    }
    fn terminal_reply(&self, _: &str, _: &Value) -> Option<String> {
        None
    }
}
pub async fn run(input: Value) -> Value {
    let limits = if input["limits"].is_object() {
        serde_json::from_value::<Limits>(input["limits"].clone())
    } else {
        Ok(Limits::default())
    };
    let limits = match limits {
        Ok(v) => v,
        Err(_) => return json!({"ok":false,"error":"probe_limits"}),
    };
    let host = Probe {
        input: input.clone(),
        trace: Mutex::new(json!([])),
        messages: Mutex::new(vec![]),
        turn: AtomicUsize::new(0),
        calls: AtomicUsize::new(0),
        concurrent: AtomicUsize::new(0),
        max_concurrent: AtomicUsize::new(0),
    };
    let messages = input["messages"].as_array().cloned().unwrap_or_else(|| {
        vec![
            json!({"role":"system","content":"合成执行验收"}),
            json!({"role":"user","content":"仅测试"}),
        ]
    });
    let trace = input["trace"].as_array().cloned().unwrap_or_default();
    let evidence: Vec<String> = input["evidence_tools"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .map(str::to_owned)
        .collect();
    let result = sparkdata_harness::run_with_limits(
        &host,
        messages,
        trace,
        &input["tools"],
        &evidence,
        limits,
    )
    .await;
    json!({"ok":result.is_ok(),"answer":result.as_ref().ok(),"error":result.as_ref().err().map(|e|&e.code),"trace":*host.trace.lock().unwrap(),"model_inputs":*host.messages.lock().unwrap(),"tool_calls":host.calls.load(Ordering::SeqCst),"max_parallel":host.max_concurrent.load(Ordering::SeqCst)})
}
