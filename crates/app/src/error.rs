use axum::{
    Json,
    http::StatusCode,
    response::{IntoResponse, Response},
};
use serde_json::{Value, json};

#[derive(Debug, Clone)]
pub struct AppError {
    pub status: StatusCode,
    pub code: String,
    pub message: String,
    pub upgrade_prompt: Option<Value>,
}

impl AppError {
    pub fn new(status: StatusCode, code: &str, message: &str) -> Self {
        Self {
            status,
            code: code.into(),
            message: message.into(),
            upgrade_prompt: None,
        }
    }
    pub fn with_upgrade_prompt(mut self, prompt: Value) -> Self {
        self.upgrade_prompt = Some(prompt);
        self
    }
    /// 是否为须立即阻断并引导前端弹窗处理的鉴权失效（401）或频控/配额上限（429 / batch_too_large）错误。
    pub fn is_blocking_auth_or_quota_error(&self) -> bool {
        self.code == "free_quota_exceeded"
            || self
                .upgrade_prompt
                .as_ref()
                .and_then(|u| u["kind"].as_str())
                .is_some_and(|k| matches!(k, "reauth_required" | "upgrade_quota"))
    }
    pub fn bad(code: &str, message: &str) -> Self {
        Self::new(StatusCode::BAD_REQUEST, code, message)
    }
    pub fn unavailable(code: &str, message: &str) -> Self {
        Self::new(StatusCode::SERVICE_UNAVAILABLE, code, message)
    }
}

impl IntoResponse for AppError {
    fn into_response(self) -> Response {
        let request_id = uuid::Uuid::new_v4().to_string();
        let mut err_obj = json!({
            "code": self.code,
            "message": self.message,
            "request_id": request_id,
        });
        if let Some(prompt) = self.upgrade_prompt
            && let Some(map) = err_obj.as_object_mut()
        {
            map.insert("upgrade_prompt".into(), prompt);
        }
        (self.status, Json(json!({ "error": err_obj }))).into_response()
    }
}

impl From<AppError> for sparkdata_harness::Error {
    fn from(e: AppError) -> Self {
        Self {
            status: e.status.as_u16(),
            code: e.code,
            message: e.message,
        }
    }
}
impl From<sparkdata_harness::Error> for AppError {
    fn from(e: sparkdata_harness::Error) -> Self {
        Self::new(
            StatusCode::from_u16(e.status).unwrap_or(StatusCode::SERVICE_UNAVAILABLE),
            &e.code,
            &e.message,
        )
    }
}
