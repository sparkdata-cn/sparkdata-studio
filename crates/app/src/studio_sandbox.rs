use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{
    collections::BTreeSet,
    path::{Path, PathBuf},
    process::Stdio,
    sync::OnceLock,
    time::{Duration, Instant},
};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::sync::Semaphore;

fn sandbox_semaphore() -> &'static Semaphore {
    static SEM: OnceLock<Semaphore> = OnceLock::new();
    SEM.get_or_init(|| Semaphore::new(4))
}

/// 按全文件维度跟踪单/双引号、跨行三引号与引号外行尾反斜杠续行 `\` 状态：
/// 1. 合并引号与注释外部的物理续行 `\`（封堵 `from \\\n os import system` 与 `eval \\\n ('1')` 跨行拆词绕过）；
/// 2. 将所有字符串字面量（含跨行三引号）统一折叠为平衡空串 `""`，并禁止 f-string / t-string 内插表达式；
/// 3. 剥离引号外部的 `#` 注释，校验可执行代码仅含 ASCII 字符（封堵 PEP 3131 NFKC 全角标识符绕过）。
pub(crate) fn preprocess_python_lines(code: &str) -> (Vec<(usize, String)>, Vec<String>) {
    let mut cleaned_lines: Vec<(usize, String)> = Vec::new();
    let mut lexical_violations: Vec<String> = Vec::new();
    let mut in_triple: Option<char> = None;
    let mut pending_logical: Option<(usize, String)> = None;

    for (line_no, raw_line) in code.lines().enumerate() {
        let chars: Vec<char> = raw_line.chars().collect();
        let len = chars.len();
        let mut i = 0usize;
        let mut in_single: Option<char> = None;
        let mut escaped = false;
        let mut hit_comment = false;
        let mut out = String::with_capacity(raw_line.len());
        let mut flagged_non_ascii = false;

        while i < len {
            let ch = chars[i];
            if let Some(tq) = in_triple {
                if escaped {
                    escaped = false;
                    i += 1;
                } else if ch == '\\' {
                    escaped = true;
                    i += 1;
                } else if ch == tq && i + 2 < len && chars[i + 1] == tq && chars[i + 2] == tq {
                    in_triple = None;
                    i += 3;
                } else {
                    i += 1;
                }
                continue;
            }

            if let Some(sq) = in_single {
                if escaped {
                    escaped = false;
                } else if ch == '\\' {
                    escaped = true;
                } else if ch == sq {
                    in_single = None;
                }
                i += 1;
                continue;
            }

            if ch == '#' {
                hit_comment = true;
                break;
            }

            if (ch == '"' || ch == '\'') && i + 2 < len && chars[i + 1] == ch && chars[i + 2] == ch
            {
                if has_eval_string_prefix(&chars, i) {
                    lexical_violations.push(format!(
                        "第 {} 行：禁止在策略源码中使用 f-string / t-string 内插表达式（防静态门禁绕过）",
                        line_no + 1
                    ));
                }
                in_triple = Some(ch);
                out.push_str("\"\"");
                i += 3;
                continue;
            }

            if ch == '"' || ch == '\'' {
                if has_eval_string_prefix(&chars, i) {
                    lexical_violations.push(format!(
                        "第 {} 行：禁止在策略源码中使用 f-string / t-string 内插表达式（防静态门禁绕过）",
                        line_no + 1
                    ));
                }
                in_single = Some(ch);
                out.push_str("\"\"");
                i += 1;
                continue;
            }

            if !ch.is_ascii() && !flagged_non_ascii {
                flagged_non_ascii = true;
                lexical_violations.push(format!(
                    "第 {} 行：为防范 Unicode NFKC 混淆绕过风险，可执行语句与变量/函数标识符仅允许英文 ASCII 字符（中文 # 注释与中文字符串字面量不受限制）",
                    line_no + 1
                ));
            }
            out.push(ch);
            i += 1;
        }

        if in_single.is_some() {
            lexical_violations.push(format!(
                "第 {} 行：禁止未闭合或使用反斜杠跨行续行的单/双引号字符串字面量",
                line_no + 1
            ));
        }

        // 处理引号与注释外部的行尾反斜杠物理续行，将其合并为单一逻辑行后再执行词边界与语句审计
        let trimmed_end = out.trim_end();
        if !hit_comment && in_triple.is_none() && in_single.is_none() && trimmed_end.ends_with('\\')
        {
            let piece = &trimmed_end[..trimmed_end.len() - 1];
            match &mut pending_logical {
                Some((_, buf)) => {
                    buf.push(' ');
                    buf.push_str(piece.trim_start());
                }
                None => {
                    pending_logical = Some((line_no, piece.to_owned()));
                }
            }
            continue;
        }

        let (logical_line_no, logical_text) = match pending_logical.take() {
            Some((start_ln, mut buf)) => {
                buf.push(' ');
                buf.push_str(out.trim_start());
                (start_ln, buf)
            }
            None => (line_no, out),
        };

        if !logical_text.trim().is_empty() {
            cleaned_lines.push((logical_line_no, logical_text));
        }
    }

    if let Some((start_ln, buf)) = pending_logical.take()
        && !buf.trim().is_empty()
    {
        cleaned_lines.push((start_ln, buf));
    }

    if in_triple.is_some() {
        lexical_violations.push("策略源码存在未闭合的三引号字符串字面量".into());
    }

    (cleaned_lines, lexical_violations)
}

/// 从已折叠字符串与剥离注释的可执行代码行中按词边界提取全部 Python 标识符（绝不误杀子串如 `initial` 命中 `init`）。
pub(crate) fn extract_python_identifiers(line: &str) -> Vec<&str> {
    let mut out = Vec::new();
    let bytes = line.as_bytes();
    let mut i = 0usize;
    while i < bytes.len() {
        let b = bytes[i];
        if b.is_ascii_alphabetic() || b == b'_' {
            let start = i;
            i += 1;
            while i < bytes.len() && (bytes[i].is_ascii_alphanumeric() || bytes[i] == b'_') {
                i += 1;
            }
            out.push(&line[start..i]);
        } else {
            i += 1;
        }
    }
    out
}

/// 判定引号之前是否存在会求值内插表达式的 Python 字符串前缀（f/F/rf/fr/t/T）。
fn has_eval_string_prefix(chars: &[char], quote_idx: usize) -> bool {
    let mut j = quote_idx;
    while j > 0 && chars[j - 1].is_ascii_alphabetic() {
        j -= 1;
    }
    if j == quote_idx {
        return false;
    }
    if j > 0 && (chars[j - 1].is_ascii_alphanumeric() || chars[j - 1] == '_') {
        return false;
    }
    let prefix_len = quote_idx - j;
    prefix_len <= 2
        && chars[j..quote_idx]
            .iter()
            .any(|c| matches!(c, 'f' | 'F' | 't' | 'T'))
}

fn is_python_compound_header(head: &str) -> bool {
    const KEYWORDS: &[&str] = &[
        "if", "elif", "else", "for", "while", "try", "except", "finally", "with", "def", "async",
        "class", "match", "case",
    ];
    KEYWORDS.iter().any(|&kw| {
        if head == kw {
            return true;
        }
        if let Some(rest) = head.strip_prefix(kw) {
            return rest
                .chars()
                .next()
                .is_some_and(|c| !c.is_ascii_alphanumeric() && c != '_');
        }
        false
    })
}

/// 按引号/括号外部的分号及复合语句冒号拆分子语句，封堵 `x = 1; import os`、`if True: import os`、`if(True):import os`、`while(1):from ...` 等单行绕过。
fn split_python_statements_outside_strings(line: &str) -> Vec<String> {
    let mut stmts = Vec::new();
    let mut cur = String::new();
    let chars: Vec<char> = line.chars().collect();
    let len = chars.len();
    let mut i = 0usize;
    let mut in_quote: Option<char> = None;
    let mut in_triple: Option<char> = None;
    let mut escaped = false;
    let mut bracket_depth: usize = 0;

    let mut push_stmt = |buf: &mut String| {
        let t = buf.trim();
        if !t.is_empty() {
            stmts.push(t.to_owned());
        }
        buf.clear();
    };

    while i < len {
        let ch = chars[i];
        if let Some(tq) = in_triple {
            cur.push(ch);
            if escaped {
                escaped = false;
                i += 1;
            } else if ch == '\\' {
                escaped = true;
                i += 1;
            } else if ch == tq && i + 2 < len && chars[i + 1] == tq && chars[i + 2] == tq {
                cur.push(chars[i + 1]);
                cur.push(chars[i + 2]);
                in_triple = None;
                i += 3;
            } else {
                i += 1;
            }
            continue;
        }
        if let Some(q) = in_quote {
            cur.push(ch);
            if escaped {
                escaped = false;
            } else if ch == '\\' {
                escaped = true;
            } else if ch == q {
                in_quote = None;
            }
            i += 1;
            continue;
        }
        if (ch == '\'' || ch == '"') && i + 2 < len && chars[i + 1] == ch && chars[i + 2] == ch {
            in_triple = Some(ch);
            cur.push(ch);
            cur.push(chars[i + 1]);
            cur.push(chars[i + 2]);
            i += 3;
            continue;
        }
        if ch == '\'' || ch == '"' {
            in_quote = Some(ch);
            cur.push(ch);
        } else if matches!(ch, '(' | '[' | '{') {
            bracket_depth += 1;
            cur.push(ch);
        } else if matches!(ch, ')' | ']' | '}') {
            bracket_depth = bracket_depth.saturating_sub(1);
            cur.push(ch);
        } else if ch == ';' && bracket_depth == 0 {
            push_stmt(&mut cur);
        } else if ch == ':' && bracket_depth == 0 {
            let head = cur.trim();
            if is_python_compound_header(head) {
                push_stmt(&mut cur);
            } else {
                cur.push(ch);
            }
        } else {
            cur.push(ch);
        }
        i += 1;
    }
    push_stmt(&mut cur);
    stmts
}

/// Windows Job Object 句柄守卫（以 `usize` 持有内核句柄，天然满足 `Send + Sync` 以安全跨越异步 `.await`）。
#[cfg(windows)]
struct WinJobGuard(usize);

#[cfg(windows)]
impl Drop for WinJobGuard {
    fn drop(&mut self) {
        if self.0 != 0 {
            unsafe extern "system" {
                fn CloseHandle(h: *mut std::ffi::c_void) -> i32;
            }
            unsafe {
                CloseHandle(self.0 as *mut std::ffi::c_void);
            }
        }
    }
}

/// Windows 平台使用 Win32 Job Object 为 Python 沙箱子进程绑定 512MB 内存上限与父进程退出联动清理。
#[cfg(windows)]
fn attach_windows_memory_job(
    child: &tokio::process::Child,
    max_bytes: usize,
) -> Option<WinJobGuard> {
    #[repr(C)]
    struct JobBasicLimitInfo {
        per_process_user_time_limit: i64,
        per_job_user_time_limit: i64,
        limit_flags: u32,
        minimum_working_set_size: usize,
        maximum_working_set_size: usize,
        active_process_limit: u32,
        affinity: usize,
        priority_class: u32,
        scheduling_class: u32,
    }
    #[repr(C)]
    struct JobExtendedLimitInfo {
        basic: JobBasicLimitInfo,
        io_info: [u64; 6],
        process_memory_limit: usize,
        job_memory_limit: usize,
        peak_process_memory_used: usize,
        peak_job_memory_used: usize,
    }
    unsafe extern "system" {
        fn CreateJobObjectW(
            attrs: *mut std::ffi::c_void,
            name: *const u16,
        ) -> *mut std::ffi::c_void;
        fn SetInformationJobObject(
            job: *mut std::ffi::c_void,
            info_class: u32,
            info: *const std::ffi::c_void,
            info_len: u32,
        ) -> i32;
        fn AssignProcessToJobObject(
            job: *mut std::ffi::c_void,
            process: *mut std::ffi::c_void,
        ) -> i32;
    }
    const JOB_OBJECT_EXTENDED_LIMIT_INFO: u32 = 9;
    const JOB_OBJECT_LIMIT_PROCESS_MEMORY: u32 = 0x0000_0100;
    const JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE: u32 = 0x0000_2000;

    let proc_handle = child.raw_handle()?;
    unsafe {
        let job = CreateJobObjectW(std::ptr::null_mut(), std::ptr::null());
        if job.is_null() {
            return None;
        }
        let guard = WinJobGuard(job as usize);
        let info = JobExtendedLimitInfo {
            basic: JobBasicLimitInfo {
                per_process_user_time_limit: 0,
                per_job_user_time_limit: 0,
                limit_flags: JOB_OBJECT_LIMIT_PROCESS_MEMORY | JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE,
                minimum_working_set_size: 0,
                maximum_working_set_size: 0,
                active_process_limit: 0,
                affinity: 0,
                priority_class: 0,
                scheduling_class: 0,
            },
            io_info: [0; 6],
            process_memory_limit: max_bytes,
            job_memory_limit: 0,
            peak_process_memory_used: 0,
            peak_job_memory_used: 0,
        };
        let ok_set = SetInformationJobObject(
            job,
            JOB_OBJECT_EXTENDED_LIMIT_INFO,
            (&info as *const JobExtendedLimitInfo).cast(),
            std::mem::size_of::<JobExtendedLimitInfo>() as u32,
        );
        if ok_set == 0 {
            return None;
        }
        let ok_assign = AssignProcessToJobObject(job, proc_handle.cast());
        if ok_assign == 0 {
            return None;
        }
        Some(guard)
    }
}

/// 静态 AST / 词法安全审计结果（策略代码运行前强制执行，永久不可关闭）。
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct AstAuditResult {
    pub passed: bool,
    pub violations: Vec<String>,
    pub imports: Vec<String>,
    pub has_signal_fn: bool,
}

/// 隔离 Python 沙箱真实执行结果。
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct PythonExecOutcome {
    /// "python_sandbox" | "python_missing" | "python_sandbox_error"
    pub signal_engine: String,
    pub signals: Option<Vec<f64>>,
    pub lookahead_clean: bool,
    pub runtime_ms: u64,
    pub error: String,
}

/// 严格纯计算白名单模块（运行期经只读代理命名空间暴露纯函数，绝不返回原始标准库模块对象）。
pub const ALLOWED_IMPORTS: &[&str] = &[
    "math",
    "cmath",
    "statistics",
    "decimal",
    "fractions",
    "datetime",
    "collections",
    "itertools",
    "functools",
];

/// 一票否决黑名单模块（系统命令、文件系统、网络外联、动态加载、反射与并发逃逸）。
const FORBIDDEN_MODULES: &[&str] = &[
    "os",
    "sys",
    "subprocess",
    "shutil",
    "pathlib",
    "socket",
    "ssl",
    "http",
    "urllib",
    "requests",
    "httpx",
    "aiohttp",
    "ctypes",
    "importlib",
    "builtins",
    "pickle",
    "tempfile",
    "glob",
    "multiprocessing",
    "threading",
    "asyncio",
    "pty",
    "fcntl",
    "signal",
    "webbrowser",
    "ftplib",
    "smtplib",
    "sqlite3",
    "operator",
    "dataclasses",
    "typing",
    "enum",
    "json",
    "re",
    "codecs",
    "inspect",
    "types",
    "io",
];

/// 禁止的内置危险调用、高危公开反射属性与格式化逃逸原语。
const FORBIDDEN_TOKENS: &[(&str, &str)] = &[
    ("eval(", "禁止调用 eval() 动态求值"),
    ("exec(", "禁止调用 exec() 动态执行"),
    ("compile(", "禁止调用 compile() 编译字节码"),
    ("__import__(", "禁止调用 __import__() 绕过导入白名单"),
    ("open(", "禁止调用 open() 直接访问宿主机文件系统"),
    ("breakpoint(", "禁止调用 breakpoint()"),
    ("input(", "禁止阻塞式标准输入 input()"),
    ("getattr(", "禁止调用 getattr() 反射绕过安全拦截"),
    ("setattr(", "禁止调用 setattr() 篡改对象属性"),
    ("delattr(", "禁止调用 delattr() 删除对象属性"),
    ("globals(", "禁止调用 globals() 访问全局命名空间"),
    ("locals(", "禁止调用 locals() 访问局部命名空间"),
    ("vars(", "禁止调用 vars() 枚举对象内部状态"),
    ("type(", "禁止调用 type() 构造动态类逃逸沙箱"),
    (".__", "禁止访问双下划线魔术属性"),
    ("__subclasses__", "禁止访问 __subclasses__ 逃逸沙箱"),
    ("__globals__", "禁止访问 __globals__ 窃取全局命名空间"),
    ("__builtins__", "禁止访问 __builtins__ 绕过内置约束"),
    ("__class__", "禁止访问 __class__ 进行反射链逃逸"),
    ("__base__", "禁止访问 __base__ 进行反射链逃逸"),
    ("__mro__", "禁止访问 __mro__ 进行反射链逃逸"),
    ("__dict__", "禁止访问 __dict__ 窃取内部属性"),
    ("__code__", "禁止访问 __code__ 探测字节码"),
    ("__closure__", "禁止访问 __closure__ 探测闭包环境"),
    ("__loader__", "禁止访问 __loader__ 逃逸导入器"),
    ("__spec__", "禁止访问 __spec__ 逃逸模块规范"),
    ("__traceback__", "禁止访问异常栈帧 __traceback__"),
    ("__reduce_ex__", "禁止访问序列化钩子 __reduce_ex__"),
    ("__getattribute__", "禁止访问底层属性钩子 __getattribute__"),
    (".builtins", "禁止经模块公开属性探测 builtins"),
    (".bltns", "禁止经模块公开属性探测 bltns"),
    (".codecs", "禁止经模块公开属性探测 codecs"),
    (".modules", "禁止经模块公开属性探测 sys.modules"),
    (".gi_frame", "禁止访问生成器栈帧 gi_frame"),
    (".cr_frame", "禁止访问协程栈帧 cr_frame"),
    (".f_globals", "禁止访问栈帧 f_globals"),
    (".f_builtins", "禁止访问栈帧 f_builtins"),
    (".tb_frame", "禁止访问异常栈帧 tb_frame"),
    (".format(", "禁止调用 str.format() 以防属性格式化逃逸"),
    (
        ".format_map(",
        "禁止调用 str.format_map() 以防属性格式化逃逸",
    ),
    ("attrgetter", "禁止调用 attrgetter 反射逃逸"),
    ("methodcaller", "禁止调用 methodcaller 反射逃逸"),
    ("os.environ", "禁止读取进程环境变量"),
    ("os.system", "禁止调用系统命令 os.system"),
    ("os.popen", "禁止调用系统命令 os.popen"),
    ("SPARKDATA_API_KEY", "策略源码严禁引用或探测 API Key"),
    ("LLM_API_KEY", "策略源码严禁引用或探测模型 Key"),
];

/// 按词边界禁止的独立标识符（封堵无括号别名引用 `e = eval`、`g = globals` 及券商实盘直调函数 `passorder` 等穿透至导出脚本）。
pub(crate) const FORBIDDEN_IDENTIFIERS: &[(&str, &str)] = &[
    ("eval", "禁止引用或别名绑定 eval"),
    ("exec", "禁止引用或别名绑定 exec"),
    ("compile", "禁止引用或别名绑定 compile"),
    ("open", "禁止引用或别名绑定文件读取函数 open"),
    ("__import__", "禁止引用或别名绑定 __import__"),
    ("__build_class__", "禁止引用或别名绑定 __build_class__"),
    ("getattr", "禁止引用或别名绑定 getattr"),
    ("setattr", "禁止引用或别名绑定 setattr"),
    ("delattr", "禁止引用或别名绑定 delattr"),
    ("globals", "禁止引用或别名绑定 globals"),
    ("locals", "禁止引用或别名绑定 locals"),
    ("vars", "禁止引用或别名绑定 vars"),
    ("type", "禁止引用或别名绑定 type"),
    ("breakpoint", "禁止引用或别名绑定 breakpoint"),
    ("input", "禁止引用或别名绑定 input"),
    ("dir", "禁止引用或别名绑定 dir"),
    ("help", "禁止引用或别名绑定 help"),
    ("memoryview", "禁止引用或别名绑定 memoryview"),
    ("object", "禁止引用或别名绑定 object"),
    ("super", "禁止引用或别名绑定 super"),
    ("classmethod", "禁止引用或别名绑定 classmethod"),
    ("staticmethod", "禁止引用或别名绑定 staticmethod"),
    ("property", "禁止引用或别名绑定 property"),
    (
        "passorder",
        "策略信号函数严禁直接调用券商下单接口 passorder",
    ),
    ("order", "策略信号函数严禁直接调用券商下单接口 order"),
    (
        "order_target",
        "策略信号函数严禁直接调用券商下单接口 order_target",
    ),
    (
        "order_value",
        "策略信号函数严禁直接调用券商下单接口 order_value",
    ),
    (
        "order_target_value",
        "策略信号函数严禁直接调用券商下单接口 order_target_value",
    ),
    (
        "order_target_percent",
        "策略信号函数严禁直接调用券商下单接口 order_target_percent",
    ),
    (
        "cancel_order",
        "策略信号函数严禁直接调用券商撤单接口 cancel_order",
    ),
    ("xttrader", "策略信号函数严禁引用券商交易客户端 xttrader"),
    (
        "get_trade_detail_data",
        "策略信号函数严禁越权读取账户成交明细 get_trade_detail_data",
    ),
    (
        "ContextInfo",
        "策略信号函数严禁直接访问终端宿主上下文 ContextInfo",
    ),
];

/// 隔离 Python 沙箱真实执行结果（多标的横截面轮动权重契约）。
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct PythonPortfolioExecOutcome {
    pub signal_engine: String,
    pub weights: Option<Vec<std::collections::BTreeMap<String, f64>>>,
    pub lookahead_clean: bool,
    pub runtime_ms: u64,
    pub error: String,
}

/// 静态安全门禁（多标的横截面轮动策略：入口函数 `def generate_weights(universe_bars, params):`）。
pub fn inspect_portfolio_strategy(code: &str) -> AstAuditResult {
    let mut res = inspect_python_strategy(code);
    // 单标的检查会因缺少 generate_signals 扣一票，这里替换为校验 def generate_weights(
    res.violations
        .retain(|v| !v.contains("def generate_signals("));
    let has_w_fn = code.lines().any(|l| {
        let t = l.trim().split('#').next().unwrap_or("").trim();
        t.starts_with("def generate_weights(")
    });
    if !has_w_fn {
        res.violations
            .push("缺少多标的轮动入口函数 def generate_weights(universe_bars, params):".into());
    }
    res.has_signal_fn = has_w_fn;
    res.passed = res.violations.is_empty();
    res
}

/// 静态安全门禁：扫描策略 Python 源码，阻断全部越权导入、危险调用与反射逃逸。
pub fn inspect_python_strategy(code: &str) -> AstAuditResult {
    let mut violations = Vec::new();
    let mut imports = BTreeSet::new();
    let mut has_signal_fn = false;

    if code.trim().is_empty() {
        violations.push("策略源码为空，无法通过静态安全门禁".into());
        return AstAuditResult {
            passed: false,
            violations,
            imports: vec![],
            has_signal_fn: false,
        };
    }

    if code.len() > 128 * 1024 {
        violations.push("策略源码超过 128 KB 上限".into());
    }

    let (cleaned_lines, lexical_violations) = preprocess_python_lines(code);
    violations.extend(lexical_violations);

    // 校验全源码（含字符串字面量）严禁探测或硬编码敏感凭据变量名
    for (line_no, raw_line) in code.lines().enumerate() {
        for (secret_tok, reason) in [
            ("SPARKDATA_API_KEY", "策略源码严禁引用或探测 API Key"),
            ("LLM_API_KEY", "策略源码严禁引用或探测模型 Key"),
        ] {
            if raw_line.contains(secret_tok) {
                violations.push(format!("第 {} 行：{reason}", line_no + 1));
            }
        }
    }

    for (line_no, stripped) in cleaned_lines {
        let no_comment = stripped.trim();
        if no_comment.is_empty() {
            continue;
        }

        for stmt in split_python_statements_outside_strings(no_comment) {
            if stmt.starts_with("def generate_signals(") {
                has_signal_fn = true;
            }

            // 1. 校验 import / from ... import 白名单（支持空格/Tab、分号串联、无空格复合语句与缩进内局部导入）
            let mut kw_split = stmt.splitn(2, char::is_whitespace);
            let kw = kw_split.next().unwrap_or("");
            let rest = kw_split.next().map(str::trim).unwrap_or("");

            if kw == "match" || kw.starts_with("match(") {
                violations.push(format!(
                    "第 {} 行：静态沙箱禁止结构化模式匹配语法 `match`（防 MatchClass 属性绕过）",
                    line_no + 1
                ));
            } else if kw == "import" && !rest.is_empty() {
                for part in rest.split(',') {
                    let root = part
                        .split_whitespace()
                        .next()
                        .unwrap_or("")
                        .split('.')
                        .next()
                        .unwrap_or("");
                    if root.is_empty() {
                        continue;
                    }
                    imports.insert(root.to_owned());
                    if FORBIDDEN_MODULES.contains(&root) {
                        violations
                            .push(format!("第 {} 行：禁止导入高危模块 `{root}`", line_no + 1));
                    } else if !ALLOWED_IMPORTS.contains(&root) {
                        violations.push(format!(
                            "第 {} 行：模块 `{root}` 不在纯计算白名单中",
                            line_no + 1
                        ));
                    }
                }
            } else if kw == "from" && !rest.is_empty() {
                if rest.contains("import *")
                    || rest
                        .split_whitespace()
                        .collect::<Vec<_>>()
                        .windows(2)
                        .any(|w| w[0] == "import" && w[1] == "*")
                {
                    violations.push(format!(
                        "第 {} 行：禁止使用通配符导入 `from ... import *`",
                        line_no + 1
                    ));
                }
                let root = rest
                    .split_whitespace()
                    .next()
                    .unwrap_or("")
                    .trim_start_matches('.')
                    .split('.')
                    .next()
                    .unwrap_or("");
                if !root.is_empty() {
                    imports.insert(root.to_owned());
                    if FORBIDDEN_MODULES.contains(&root) {
                        violations.push(format!(
                            "第 {} 行：禁止从高危模块 `{root}` 导入",
                            line_no + 1
                        ));
                    } else if !ALLOWED_IMPORTS.contains(&root) {
                        violations.push(format!(
                            "第 {} 行：模块 `{root}` 不在纯计算白名单中",
                            line_no + 1
                        ));
                    }
                }
            }
        }

        // 2. 校验危险内置调用与双下划线反射逃逸（忽略空格变体如 `eval (`）
        let compact: String = no_comment.chars().filter(|c| !c.is_whitespace()).collect();
        for (tok, reason) in FORBIDDEN_TOKENS {
            if no_comment.contains(tok) || compact.contains(tok) {
                violations.push(format!("第 {} 行：{reason}", line_no + 1));
            }
        }

        // 3. 按词边界校验禁止的独立标识符（彻底封堵无括号别名 `e = eval` / `g = globals` 及券商实盘下单直调）
        for ident in extract_python_identifiers(no_comment) {
            if let Some((_, reason)) = FORBIDDEN_IDENTIFIERS.iter().find(|(id, _)| *id == ident) {
                violations.push(format!("第 {} 行：{reason}", line_no + 1));
            }
        }
    }

    if !has_signal_fn {
        violations.push("缺少标准确定性信号入口函数 `def generate_signals(bars, params):`".into());
    }

    AstAuditResult {
        passed: violations.is_empty(),
        violations,
        imports: imports.into_iter().collect(),
        has_signal_fn,
    }
}

/// 统计策略源码中独立自由参数个数（解析 `params.get("...")` 与 `params["..."]`，下限 2）。
pub fn count_strategy_params(code: &str) -> usize {
    let mut keys = BTreeSet::new();
    for line in code.lines() {
        let s = line.trim();
        if s.starts_with('#') {
            continue;
        }
        for marker in ["params.get(\"", "params.get('", "params[\"", "params['"] {
            let mut rest = s;
            while let Some(pos) = rest.find(marker) {
                let after = &rest[pos + marker.len()..];
                let quote = if marker.ends_with('"') { '"' } else { '\'' };
                if let Some(end) = after.find(quote) {
                    let key = after[..end].trim();
                    if !key.is_empty()
                        && !matches!(key, "context" | "data_modules" | "factor_snapshot")
                    {
                        keys.insert(key.to_owned());
                    }
                    rest = &after[end + 1..];
                } else {
                    break;
                }
            }
        }
    }
    keys.len().max(2)
}

/// 探测本机可用的 Python 3.10+ 解释器（过滤 Windows 应用商店占位别名，缓存结果避免反复 fork）。
pub fn detect_python_binary() -> Option<String> {
    static PY_BIN: OnceLock<Option<String>> = OnceLock::new();
    PY_BIN
        .get_or_init(|| {
            for candidate in ["python3", "python"] {
                let ok = std::process::Command::new(candidate)
                    .args([
                        "-I",
                        "-X",
                        "utf8",
                        "-c",
                        "import sys; raise SystemExit(0 if sys.version_info >= (3, 10) else 1)",
                    ])
                    .stdout(Stdio::null())
                    .stderr(Stdio::null())
                    .status()
                    .is_ok_and(|s| s.success());
                if ok {
                    return Some(candidate.to_owned());
                }
            }
            None
        })
        .clone()
}

/// 构造隔离的沙箱子进程命令（强制 `env_clear()` + `-I -X utf8`，彻底免疫宿主机 GBK 代码页且绝不透传任何敏感环境变量）。
pub fn build_isolated_python_command(
    python_bin: &str,
    script_path: &Path,
) -> tokio::process::Command {
    let mut cmd = tokio::process::Command::new(python_bin);
    cmd.env_clear();
    for safe_key in ["PATH", "SYSTEMROOT", "TEMP", "TMP", "TMPDIR"] {
        if let Some(val) = std::env::var_os(safe_key) {
            cmd.env(safe_key, val);
        }
    }
    cmd.arg("-I") // Python isolated mode：不加载用户 site-packages 或 PYTHONPATH
        .arg("-X")
        .arg("utf8")
        .arg(script_path)
        .kill_on_drop(true)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    cmd
}

/// 内嵌隔离沙箱执行器脚本（静态 AST 审计 + 只读纯函数代理命名空间 + 运行期运算护栏 + 截断末尾 10 日因果无未来函数差分检测）。
const PYTHON_SANDBOX_RUNNER: &str = r#"import ast
import cmath as _cmath
import collections as _collections
import copy
import datetime as _datetime
import decimal as _decimal
import fractions as _fractions
import functools as _functools
import itertools as _itertools
import json
import math
import statistics as _statistics
import sys

FORBIDDEN_CALLS = {
    "eval", "exec", "compile", "open", "__import__", "getattr", "setattr",
    "delattr", "globals", "locals", "vars", "type", "breakpoint", "input",
    "dir", "help", "memoryview", "object", "super", "classmethod", "staticmethod", "property"
}

FORBIDDEN_BROKER_NAMES = {
    "passorder", "order", "order_target", "order_value", "order_target_value",
    "order_target_percent", "cancel_order", "xttrader", "get_trade_detail_data", "ContextInfo"
}

FORBIDDEN_ATTRS = {
    "builtins", "bltns", "sys", "os", "modules", "codecs", "importlib",
    "loader", "spec", "gi_frame", "gi_code", "gi_yieldfrom", "cr_frame",
    "cr_code", "cr_await", "ag_frame", "ag_code", "f_globals", "f_locals",
    "f_builtins", "f_back", "f_code", "tb_frame", "tb_next", "func_globals",
    "func_code", "im_func", "im_self", "im_class", "attrgetter",
    "methodcaller", "itemgetter", "format", "format_map", "mro", "subclasses"
}

class _SafeModule:
    __slots__ = ("_name", "_exports")
    def __init__(self, name, exports):
        object.__setattr__(self, "_name", name)
        object.__setattr__(self, "_exports", dict(exports))
    def __getattribute__(self, item):
        if item in ("_name", "_exports") or item.startswith("_"):
            raise AttributeError("restricted module attribute")
        exports = object.__getattribute__(self, "_exports")
        if item in exports:
            return exports[item]
        raise AttributeError(f"module '{object.__getattribute__(self, '_name')}' has no exported attribute '{item}'")
    def __setattr__(self, key, value):
        raise AttributeError("safe module proxy is read-only")
    def __delattr__(self, key):
        raise AttributeError("safe module proxy is read-only")
    def __dir__(self):
        return sorted(object.__getattribute__(self, "_exports").keys())

def _safe_pow(a, b, mod=None):
    if isinstance(b, (int, float)) and abs(b) > 1000:
        raise ValueError("运行期拦截超大幂次计算")
    if isinstance(a, int) and isinstance(b, int) and b > 0 and abs(a) > 1:
        if a.bit_length() * b > 20000:
            raise ValueError("运行期拦截超大整数幂次 DoS 计算")
    return pow(a, b) if mod is None else pow(a, b, mod)

def _safe_mul(a, b):
    if isinstance(a, (list, tuple, str, bytes, bytearray)) and isinstance(b, int):
        if b > 0 and len(a) * b > 500000:
            raise MemoryError("运行期拦截动态容器倍增内存炸弹")
    elif isinstance(b, (list, tuple, str, bytes, bytearray)) and isinstance(a, int):
        if a > 0 and len(b) * a > 500000:
            raise MemoryError("运行期拦截动态容器倍增内存炸弹")
    return a * b

def _safe_lshift(a, b):
    if isinstance(b, int) and b > 1000:
        raise ValueError("运行期拦截超大位移 DoS 计算")
    if isinstance(a, int) and isinstance(b, int) and b >= 0 and (a.bit_length() + b) > 20000:
        raise ValueError("运行期拦截累计超大位宽左移 DoS 计算")
    return a << b

def _build_safe_modules():
    return {
        "math": _SafeModule("math", {
            "sqrt": math.sqrt, "log": math.log, "log10": math.log10, "log2": math.log2,
            "exp": math.exp, "fabs": math.fabs, "floor": math.floor, "ceil": math.ceil,
            "isfinite": math.isfinite, "isnan": math.isnan, "isinf": math.isinf,
            "sin": math.sin, "cos": math.cos, "tan": math.tan, "atan": math.atan,
            "fsum": math.fsum, "prod": math.prod, "hypot": math.hypot,
            "copysign": math.copysign, "trunc": math.trunc, "pow": _safe_pow,
            "pi": math.pi, "e": math.e, "inf": math.inf, "nan": math.nan,
        }),
        "cmath": _SafeModule("cmath", {
            "sqrt": _cmath.sqrt, "exp": _cmath.exp, "log": _cmath.log,
            "isfinite": _cmath.isfinite, "isnan": _cmath.isnan,
            "pi": _cmath.pi, "e": _cmath.e,
        }),
        "statistics": _SafeModule("statistics", {
            "mean": _statistics.mean, "fmean": _statistics.fmean,
            "median": _statistics.median, "median_low": _statistics.median_low,
            "median_high": _statistics.median_high, "stdev": _statistics.stdev,
            "pstdev": _statistics.pstdev, "variance": _statistics.variance,
            "pvariance": _statistics.pvariance, "quantiles": _statistics.quantiles,
            "geometric_mean": _statistics.geometric_mean, "harmonic_mean": _statistics.harmonic_mean,
        }),
        "decimal": _SafeModule("decimal", {
            "Decimal": _decimal.Decimal,
            "ROUND_HALF_UP": _decimal.ROUND_HALF_UP,
            "ROUND_DOWN": _decimal.ROUND_DOWN,
            "ROUND_HALF_EVEN": _decimal.ROUND_HALF_EVEN,
        }),
        "fractions": _SafeModule("fractions", {
            "Fraction": _fractions.Fraction,
        }),
        "datetime": _SafeModule("datetime", {
            "date": _datetime.date,
            "timedelta": _datetime.timedelta,
        }),
        "collections": _SafeModule("collections", {
            "deque": _collections.deque,
            "Counter": _collections.Counter,
            "defaultdict": _collections.defaultdict,
        }),
        "itertools": _SafeModule("itertools", {
            "accumulate": _itertools.accumulate, "chain": _itertools.chain,
            "islice": _itertools.islice, "zip_longest": _itertools.zip_longest,
            "pairwise": _itertools.pairwise, "compress": _itertools.compress,
            "dropwhile": _itertools.dropwhile, "takewhile": _itertools.takewhile,
            "groupby": _itertools.groupby,
        }),
        "functools": _SafeModule("functools", {
            "reduce": _functools.reduce,
        }),
    }

class _SandboxOpGuard(ast.NodeTransformer):
    def visit_BinOp(self, node):
        self.generic_visit(node)
        helper = None
        if isinstance(node.op, ast.Pow):
            helper = "__sd_pow__"
        elif isinstance(node.op, ast.Mult):
            helper = "__sd_mul__"
        elif isinstance(node.op, ast.LShift):
            helper = "__sd_lshift__"
        if helper is not None:
            return ast.copy_location(
                ast.Call(func=ast.Name(id=helper, ctx=ast.Load()), args=[node.left, node.right], keywords=[]),
                node,
            )
        return node

    def visit_AugAssign(self, node):
        self.generic_visit(node)
        helper = None
        if isinstance(node.op, ast.Pow):
            helper = "__sd_pow__"
        elif isinstance(node.op, ast.Mult):
            helper = "__sd_mul__"
        elif isinstance(node.op, ast.LShift):
            helper = "__sd_lshift__"
        if helper is not None and isinstance(node.target, ast.Name):
            load_target = ast.Name(id=node.target.id, ctx=ast.Load())
            call = ast.Call(func=ast.Name(id=helper, ctx=ast.Load()), args=[load_target, node.value], keywords=[])
            return ast.copy_location(ast.Assign(targets=[node.target], value=call), node)
        return node

def audit_ast(code, allowed_imports):
    tree = ast.parse(code, mode="exec")
    has_fn = False
    match_nodes = tuple(t for t in (getattr(ast, "Match", None), getattr(ast, "MatchClass", None)) if t is not None)
    for node in ast.walk(tree):
        if match_nodes and isinstance(node, match_nodes):
            raise ValueError("AST 拦截受限结构化模式匹配语法 (match/MatchClass)")
        if isinstance(node, ast.FunctionDef) and node.name == "generate_signals":
            has_fn = True
        elif isinstance(node, ast.Import):
            for alias in node.names:
                name = alias.name or ""
                if "." in name or name not in allowed_imports:
                    raise ValueError(f"AST 拦截未授权模块导入: {name}")
        elif isinstance(node, ast.ImportFrom):
            mod = node.module or ""
            if node.level != 0 or "." in mod or mod not in allowed_imports:
                raise ValueError(f"AST 拦截未授权模块导入: {mod}")
            for alias in node.names:
                if alias.name == "*" or alias.name.startswith("_") or alias.name in FORBIDDEN_ATTRS:
                    raise ValueError(f"AST 拦截受限符号导入: {mod}.{alias.name}")
        elif isinstance(node, ast.Attribute):
            if node.attr.startswith("_") or node.attr in FORBIDDEN_ATTRS:
                raise ValueError(f"AST 拦截受限属性访问: .{node.attr}")
        elif isinstance(node, ast.Name):
            if (node.id.startswith("__") and node.id not in {"__name__"}) or node.id in FORBIDDEN_CALLS or node.id in FORBIDDEN_BROKER_NAMES:
                raise ValueError(f"AST 拦截受限或禁止标识符: {node.id}")
        elif isinstance(node, ast.AugAssign) and isinstance(node.op, (ast.Pow, ast.Mult, ast.LShift)) and not isinstance(node.target, ast.Name):
            raise ValueError("AST 拦截非标识符目标的高危增强赋值 (*=, **=, <<=)")
        elif isinstance(node, ast.Call):
            if isinstance(node.func, ast.Name) and node.func.id in FORBIDDEN_CALLS:
                raise ValueError(f"AST 拦截禁止内置调用: {node.func.id}()")
            if isinstance(node.func, ast.Name) and node.func.id == "pow" and len(node.args) >= 2:
                exp_arg = node.args[1]
                if isinstance(exp_arg, ast.Constant) and isinstance(exp_arg.value, (int, float)) and abs(exp_arg.value) > 1000:
                    raise ValueError("AST 拦截超大 pow() 幂次 DoS 调用")
        elif isinstance(node, ast.BinOp) and isinstance(node.op, ast.Pow):
            if isinstance(node.right, ast.Constant) and isinstance(node.right.value, (int, float)) and abs(node.right.value) > 1000:
                raise ValueError("AST 拦截超大幂次 DoS 表达式")
        elif isinstance(node, ast.BinOp) and isinstance(node.op, ast.Mult):
            for side, other in ((node.left, node.right), (node.right, node.left)):
                if isinstance(side, (ast.List, ast.Tuple, ast.Constant)) and isinstance(other, ast.Constant):
                    if isinstance(other.value, int) and abs(other.value) > 500000:
                        raise ValueError("AST 拦截超大容器倍增内存炸弹")
    if not has_fn:
        raise ValueError("缺少标准入口函数 def generate_signals(bars, params):")
    guarded = _SandboxOpGuard().visit(tree)
    ast.fix_missing_locations(guarded)
    return compile(guarded, "<strategy>", "exec")

def normalize_signals(raw, n):
    if isinstance(raw, str):
        val = 0.85 if raw.upper() == "BUY" else (0.0 if raw.upper() == "SELL" else 0.5)
        return [val] * n
    if not isinstance(raw, (list, tuple)):
        raise ValueError("generate_signals 必须返回与 bars 等长的仓位列表")
    out = []
    last = 0.0
    for item in raw:
        if isinstance(item, str):
            u = item.strip().upper()
            if u == "BUY":
                w = 0.85
            elif u == "SELL":
                w = 0.0
            else:
                w = last
        elif isinstance(item, bool):
            w = 1.0 if item else 0.0
        else:
            w = float(item)
            if not math.isfinite(w):
                w = 0.0
        w = max(0.0, min(1.0, round(w, 4)))
        last = w
        out.append(w)
    if len(out) < n:
        out = [0.0] * (n - len(out)) + out
    elif len(out) > n:
        out = out[:n]
    return out

def _emit_utf8(obj):
    sys.stdout.buffer.write(json.dumps(obj, ensure_ascii=False).encode("utf-8"))
    sys.stdout.buffer.flush()

def main():
    payload = json.loads(sys.stdin.buffer.read().decode("utf-8"))
    code = payload["code"]
    bars = payload["bars"]
    params = payload["params"]
    allowed = set(payload["allowed_imports"])

    compiled = audit_ast(code, allowed)
    sys.setrecursionlimit(256)

    try:
        import resource
        for lim_name, vals in (
            ("RLIMIT_CPU", (12, 12)),
            ("RLIMIT_AS", (512 * 1024 * 1024, 512 * 1024 * 1024)),
            ("RLIMIT_FSIZE", (0, 0)),
        ):
            lim = getattr(resource, lim_name, None)
            if lim is not None:
                try:
                    resource.setrlimit(lim, vals)
                except Exception:
                    pass
    except Exception:
        pass

    safe_modules = _build_safe_modules()

    def safe_import(name, globals=None, locals=None, fromlist=(), level=0):
        if level != 0 or "." in (name or "") or name not in allowed or name not in safe_modules:
            raise ImportError(f"模块 `{name}` 不在安全只读代理白名单中")
        proxy = safe_modules[name]
        if fromlist:
            for sym in fromlist:
                if sym == "*" or sym.startswith("_") or sym in FORBIDDEN_ATTRS:
                    raise ImportError(f"禁止导入受限符号 `{name}.{sym}`")
                getattr(proxy, sym)
        return proxy

    safe_builtins = {
        "abs": abs, "all": all, "any": any, "bool": bool, "dict": dict,
        "enumerate": enumerate, "filter": filter, "float": float, "int": int,
        "isinstance": isinstance, "len": len, "list": list, "map": map,
        "max": max, "min": min, "pow": _safe_pow, "range": range, "reversed": reversed,
        "round": round, "set": set, "sorted": sorted, "str": str, "sum": sum,
        "tuple": tuple, "zip": zip, "True": True, "False": False, "None": None,
        "ValueError": ValueError, "ZeroDivisionError": ZeroDivisionError,
        "IndexError": IndexError, "KeyError": KeyError, "TypeError": TypeError,
        "__import__": safe_import,
        "__sd_pow__": _safe_pow,
        "__sd_mul__": _safe_mul,
        "__sd_lshift__": _safe_lshift,
    }
    env = {"__builtins__": safe_builtins, "__name__": "__strategy__"}
    exec(compiled, env, env)
    fn = env.get("generate_signals")
    if not callable(fn):
        raise ValueError("未找到可调用的 generate_signals 函数")

    n = len(bars)
    full = normalize_signals(fn(copy.deepcopy(bars), copy.deepcopy(params)), n)

    # 因果无未来函数差分检测：截断最后 10 根 K 线复算，历史信号不得发生漂移
    lookahead_clean = True
    if n >= 30:
        cut = n - 10
        prefix = normalize_signals(fn(copy.deepcopy(bars[:cut]), copy.deepcopy(params)), cut)
        for i in range(cut):
            if abs(full[i] - prefix[i]) > 1e-5:
                lookahead_clean = False
                break

    _emit_utf8({"ok": True, "signals": full, "lookahead_clean": lookahead_clean})

if __name__ == "__main__":
    try:
        main()
    except MemoryError as exc:
        _emit_utf8({"ok": False, "error": f"MemoryError: {exc or '沙箱内存超限（单进程硬限制 512MB），已强制终止以保护本机资源'}"})
    except RecursionError:
        _emit_utf8({"ok": False, "error": "RecursionError: 策略递归深度超出沙箱安全上限（256层）"})
    except Exception as exc:
        _emit_utf8({"ok": False, "error": f"{type(exc).__name__}: {exc}"})
"#;

struct TempSandboxDir(PathBuf);
impl Drop for TempSandboxDir {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

async fn read_capped<R: tokio::io::AsyncRead + Unpin>(
    reader: R,
    limit: usize,
) -> Result<Vec<u8>, std::io::Error> {
    let mut out = Vec::new();
    reader
        .take((limit + 1) as u64)
        .read_to_end(&mut out)
        .await?;
    if out.len() > limit {
        return Err(std::io::Error::other("sandbox output exceeded limit"));
    }
    Ok(out)
}

/// 内嵌多标的横截面轮动隔离沙箱执行器（静态 AST 审计 + 只读纯函数代理命名空间 + 运行期运算护栏 + 截断末尾 10 日多标的因果校验）。
const PYTHON_PORTFOLIO_RUNNER: &str = r#"import ast
import cmath as _cmath
import collections as _collections
import copy
import datetime as _datetime
import decimal as _decimal
import fractions as _fractions
import functools as _functools
import itertools as _itertools
import json
import math
import statistics as _statistics
import sys

FORBIDDEN_CALLS = {
    "eval", "exec", "compile", "open", "__import__", "getattr", "setattr",
    "delattr", "globals", "locals", "vars", "type", "breakpoint", "input",
    "dir", "help", "memoryview", "object", "super", "classmethod", "staticmethod", "property"
}

FORBIDDEN_BROKER_NAMES = {
    "passorder", "order", "order_target", "order_value", "order_target_value",
    "order_target_percent", "cancel_order", "xttrader", "get_trade_detail_data", "ContextInfo"
}

FORBIDDEN_ATTRS = {
    "builtins", "bltns", "sys", "os", "modules", "codecs", "importlib",
    "loader", "spec", "gi_frame", "gi_code", "gi_yieldfrom", "cr_frame",
    "cr_code", "cr_await", "ag_frame", "ag_code", "f_globals", "f_locals",
    "f_builtins", "f_back", "f_code", "tb_frame", "tb_next", "func_globals",
    "func_code", "im_func", "im_self", "im_class", "attrgetter",
    "methodcaller", "itemgetter", "format", "format_map", "mro", "subclasses"
}

class _SafeModule:
    __slots__ = ("_name", "_exports")
    def __init__(self, name, exports):
        object.__setattr__(self, "_name", name)
        object.__setattr__(self, "_exports", dict(exports))
    def __getattribute__(self, item):
        if item in ("_name", "_exports") or item.startswith("_"):
            raise AttributeError("restricted module attribute")
        exports = object.__getattribute__(self, "_exports")
        if item in exports:
            return exports[item]
        raise AttributeError(f"module '{object.__getattribute__(self, '_name')}' has no exported attribute '{item}'")
    def __setattr__(self, key, value):
        raise AttributeError("safe module proxy is read-only")
    def __delattr__(self, key):
        raise AttributeError("safe module proxy is read-only")
    def __dir__(self):
        return sorted(object.__getattribute__(self, "_exports").keys())

def _safe_pow(a, b, mod=None):
    if isinstance(b, (int, float)) and abs(b) > 1000:
        raise ValueError("运行期拦截超大幂次计算")
    if isinstance(a, int) and isinstance(b, int) and b > 0 and abs(a) > 1:
        if a.bit_length() * b > 20000:
            raise ValueError("运行期拦截超大整数幂次 DoS 计算")
    return pow(a, b) if mod is None else pow(a, b, mod)

def _safe_mul(a, b):
    if isinstance(a, (list, tuple, str, bytes, bytearray)) and isinstance(b, int):
        if b > 0 and len(a) * b > 500000:
            raise MemoryError("运行期拦截动态容器倍增内存炸弹")
    elif isinstance(b, (list, tuple, str, bytes, bytearray)) and isinstance(a, int):
        if a > 0 and len(b) * a > 500000:
            raise MemoryError("运行期拦截动态容器倍增内存炸弹")
    return a * b

def _safe_lshift(a, b):
    if isinstance(b, int) and b > 1000:
        raise ValueError("运行期拦截超大位移 DoS 计算")
    if isinstance(a, int) and isinstance(b, int) and b >= 0 and (a.bit_length() + b) > 20000:
        raise ValueError("运行期拦截累计超大位宽左移 DoS 计算")
    return a << b

def _build_safe_modules():
    return {
        "math": _SafeModule("math", {
            "sqrt": math.sqrt, "log": math.log, "log10": math.log10, "log2": math.log2,
            "exp": math.exp, "fabs": math.fabs, "floor": math.floor, "ceil": math.ceil,
            "isfinite": math.isfinite, "isnan": math.isnan, "isinf": math.isinf,
            "sin": math.sin, "cos": math.cos, "tan": math.tan, "atan": math.atan,
            "fsum": math.fsum, "prod": math.prod, "hypot": math.hypot,
            "copysign": math.copysign, "trunc": math.trunc, "pow": _safe_pow,
            "pi": math.pi, "e": math.e, "inf": math.inf, "nan": math.nan,
        }),
        "cmath": _SafeModule("cmath", {
            "sqrt": _cmath.sqrt, "exp": _cmath.exp, "log": _cmath.log,
            "isfinite": _cmath.isfinite, "isnan": _cmath.isnan,
            "pi": _cmath.pi, "e": _cmath.e,
        }),
        "statistics": _SafeModule("statistics", {
            "mean": _statistics.mean, "fmean": _statistics.fmean,
            "median": _statistics.median, "median_low": _statistics.median_low,
            "median_high": _statistics.median_high, "stdev": _statistics.stdev,
            "pstdev": _statistics.pstdev, "variance": _statistics.variance,
            "pvariance": _statistics.pvariance, "quantiles": _statistics.quantiles,
            "geometric_mean": _statistics.geometric_mean, "harmonic_mean": _statistics.harmonic_mean,
        }),
        "decimal": _SafeModule("decimal", {
            "Decimal": _decimal.Decimal,
            "ROUND_HALF_UP": _decimal.ROUND_HALF_UP,
            "ROUND_DOWN": _decimal.ROUND_DOWN,
            "ROUND_HALF_EVEN": _decimal.ROUND_HALF_EVEN,
        }),
        "fractions": _SafeModule("fractions", {
            "Fraction": _fractions.Fraction,
        }),
        "datetime": _SafeModule("datetime", {
            "date": _datetime.date,
            "timedelta": _datetime.timedelta,
        }),
        "collections": _SafeModule("collections", {
            "deque": _collections.deque,
            "Counter": _collections.Counter,
            "defaultdict": _collections.defaultdict,
        }),
        "itertools": _SafeModule("itertools", {
            "accumulate": _itertools.accumulate, "chain": _itertools.chain,
            "islice": _itertools.islice, "zip_longest": _itertools.zip_longest,
            "pairwise": _itertools.pairwise, "compress": _itertools.compress,
            "dropwhile": _itertools.dropwhile, "takewhile": _itertools.takewhile,
            "groupby": _itertools.groupby,
        }),
        "functools": _SafeModule("functools", {
            "reduce": _functools.reduce,
        }),
    }

class _SandboxOpGuard(ast.NodeTransformer):
    def visit_BinOp(self, node):
        self.generic_visit(node)
        helper = None
        if isinstance(node.op, ast.Pow):
            helper = "__sd_pow__"
        elif isinstance(node.op, ast.Mult):
            helper = "__sd_mul__"
        elif isinstance(node.op, ast.LShift):
            helper = "__sd_lshift__"
        if helper is not None:
            return ast.copy_location(
                ast.Call(func=ast.Name(id=helper, ctx=ast.Load()), args=[node.left, node.right], keywords=[]),
                node,
            )
        return node

    def visit_AugAssign(self, node):
        self.generic_visit(node)
        helper = None
        if isinstance(node.op, ast.Pow):
            helper = "__sd_pow__"
        elif isinstance(node.op, ast.Mult):
            helper = "__sd_mul__"
        elif isinstance(node.op, ast.LShift):
            helper = "__sd_lshift__"
        if helper is not None and isinstance(node.target, ast.Name):
            load_target = ast.Name(id=node.target.id, ctx=ast.Load())
            call = ast.Call(func=ast.Name(id=helper, ctx=ast.Load()), args=[load_target, node.value], keywords=[])
            return ast.copy_location(ast.Assign(targets=[node.target], value=call), node)
        return node

def audit_ast(code, allowed_imports):
    tree = ast.parse(code, mode="exec")
    has_fn = False
    match_nodes = tuple(t for t in (getattr(ast, "Match", None), getattr(ast, "MatchClass", None)) if t is not None)
    for node in ast.walk(tree):
        if match_nodes and isinstance(node, match_nodes):
            raise ValueError("AST 拦截受限结构化模式匹配语法 (match/MatchClass)")
        if isinstance(node, ast.FunctionDef) and node.name == "generate_weights":
            has_fn = True
        elif isinstance(node, ast.Import):
            for alias in node.names:
                name = alias.name or ""
                if "." in name or name not in allowed_imports:
                    raise ValueError(f"AST 拦截未授权模块导入: {name}")
        elif isinstance(node, ast.ImportFrom):
            mod = node.module or ""
            if node.level != 0 or "." in mod or mod not in allowed_imports:
                raise ValueError(f"AST 拦截未授权模块导入: {mod}")
            for alias in node.names:
                if alias.name == "*" or alias.name.startswith("_") or alias.name in FORBIDDEN_ATTRS:
                    raise ValueError(f"AST 拦截受限符号导入: {mod}.{alias.name}")
        elif isinstance(node, ast.Attribute):
            if node.attr.startswith("_") or node.attr in FORBIDDEN_ATTRS:
                raise ValueError(f"AST 拦截受限属性访问: .{node.attr}")
        elif isinstance(node, ast.Name):
            if (node.id.startswith("__") and node.id not in {"__name__"}) or node.id in FORBIDDEN_CALLS or node.id in FORBIDDEN_BROKER_NAMES:
                raise ValueError(f"AST 拦截受限或禁止标识符: {node.id}")
        elif isinstance(node, ast.AugAssign) and isinstance(node.op, (ast.Pow, ast.Mult, ast.LShift)) and not isinstance(node.target, ast.Name):
            raise ValueError("AST 拦截非标识符目标的高危增强赋值 (*=, **=, <<=)")
        elif isinstance(node, ast.Call):
            if isinstance(node.func, ast.Name) and node.func.id in FORBIDDEN_CALLS:
                raise ValueError(f"AST 拦截禁止内置调用: {node.func.id}()")
            if isinstance(node.func, ast.Name) and node.func.id == "pow" and len(node.args) >= 2:
                exp_arg = node.args[1]
                if isinstance(exp_arg, ast.Constant) and isinstance(exp_arg.value, (int, float)) and abs(exp_arg.value) > 1000:
                    raise ValueError("AST 拦截超大 pow() 幂次 DoS 调用")
        elif isinstance(node, ast.BinOp) and isinstance(node.op, ast.Pow):
            if isinstance(node.right, ast.Constant) and isinstance(node.right.value, (int, float)) and abs(node.right.value) > 1000:
                raise ValueError("AST 拦截超大幂次 DoS 表达式")
        elif isinstance(node, ast.BinOp) and isinstance(node.op, ast.Mult):
            for side, other in ((node.left, node.right), (node.right, node.left)):
                if isinstance(side, (ast.List, ast.Tuple, ast.Constant)) and isinstance(other, ast.Constant):
                    if isinstance(other.value, int) and abs(other.value) > 500000:
                        raise ValueError("AST 拦截超大容器倍增内存炸弹")
    if not has_fn:
        raise ValueError("缺少多标的轮动入口函数 def generate_weights(universe_bars, params):")
    guarded = _SandboxOpGuard().visit(tree)
    ast.fix_missing_locations(guarded)
    return compile(guarded, "<portfolio_strategy>", "exec")

def normalize_weights(raw, n, symbols):
    if not isinstance(raw, (list, tuple)):
        raise ValueError("generate_weights 必须返回与交易日等长的权重字典列表")
    out = []
    for item in raw:
        row = {}
        if isinstance(item, dict):
            total = 0.0
            for sym in symbols:
                val = item.get(sym, 0.0)
                w = float(val) if isinstance(val, (int, float)) else 0.0
                if not math.isfinite(w) or w < 0.0:
                    w = 0.0
                if w > 0.0:
                    row[sym] = round(w, 4)
                    total += row[sym]
            if total > 1.0:
                for k in list(row.keys()):
                    row[k] = round(row[k] / total, 4)
        out.append(row)
    if len(out) < n:
        out = [{} for _ in range(n - len(out))] + out
    elif len(out) > n:
        out = out[:n]
    return out

def _emit_utf8(obj):
    sys.stdout.buffer.write(json.dumps(obj, ensure_ascii=False).encode("utf-8"))
    sys.stdout.buffer.flush()

def main():
    payload = json.loads(sys.stdin.buffer.read().decode("utf-8"))
    code = payload["code"]
    universe = payload["universe_bars"]
    params = payload["params"]
    allowed = set(payload["allowed_imports"])
    symbols = list(universe.keys())
    if not symbols:
        raise ValueError("多标的标的池为空")
    n = min(len(universe[s]) for s in symbols)

    compiled = audit_ast(code, allowed)
    sys.setrecursionlimit(256)
    try:
        import resource
        for lim_name, vals in (
            ("RLIMIT_CPU", (12, 12)),
            ("RLIMIT_AS", (512 * 1024 * 1024, 512 * 1024 * 1024)),
            ("RLIMIT_FSIZE", (0, 0)),
        ):
            lim = getattr(resource, lim_name, None)
            if lim is not None:
                try:
                    resource.setrlimit(lim, vals)
                except Exception:
                    pass
    except Exception:
        pass

    safe_modules = _build_safe_modules()

    def safe_import(name, globals=None, locals=None, fromlist=(), level=0):
        if level != 0 or "." in (name or "") or name not in allowed or name not in safe_modules:
            raise ImportError(f"模块 `{name}` 不在安全只读代理白名单中")
        proxy = safe_modules[name]
        if fromlist:
            for sym in fromlist:
                if sym == "*" or sym.startswith("_") or sym in FORBIDDEN_ATTRS:
                    raise ImportError(f"禁止导入受限符号 `{name}.{sym}`")
                getattr(proxy, sym)
        return proxy

    safe_builtins = {
        "abs": abs, "all": all, "any": any, "bool": bool, "dict": dict,
        "enumerate": enumerate, "filter": filter, "float": float, "int": int,
        "isinstance": isinstance, "len": len, "list": list, "map": map,
        "max": max, "min": min, "pow": _safe_pow, "range": range, "reversed": reversed,
        "round": round, "set": set, "sorted": sorted, "str": str, "sum": sum,
        "tuple": tuple, "zip": zip, "True": True, "False": False, "None": None,
        "ValueError": ValueError, "ZeroDivisionError": ZeroDivisionError,
        "IndexError": IndexError, "KeyError": KeyError, "TypeError": TypeError,
        "__import__": safe_import,
        "__sd_pow__": _safe_pow,
        "__sd_mul__": _safe_mul,
        "__sd_lshift__": _safe_lshift,
    }
    env = {"__builtins__": safe_builtins, "__name__": "__portfolio_strategy__"}
    exec(compiled, env, env)
    fn = env.get("generate_weights")
    if not callable(fn):
        raise ValueError("未找到可调用的 generate_weights 函数")

    full = normalize_weights(fn(copy.deepcopy(universe), copy.deepcopy(params)), n, symbols)
    lookahead_clean = True
    if n >= 30:
        cut = n - 10
        sub_u = {s: copy.deepcopy(universe[s][:cut]) for s in symbols}
        prefix = normalize_weights(fn(sub_u, copy.deepcopy(params)), cut, symbols)
        for i in range(cut):
            for s in symbols:
                if abs(full[i].get(s, 0.0) - prefix[i].get(s, 0.0)) > 1e-5:
                    lookahead_clean = False
                    break
            if not lookahead_clean:
                break

    _emit_utf8({"ok": True, "weights": full, "lookahead_clean": lookahead_clean})

if __name__ == "__main__":
    try:
        main()
    except MemoryError as exc:
        _emit_utf8({"ok": False, "error": f"MemoryError: {exc or '沙箱内存超限（单进程硬限制 512MB），已强制终止以保护本机资源'}"})
    except RecursionError:
        _emit_utf8({"ok": False, "error": "RecursionError: 策略递归深度超出沙箱安全上限（256层）"})
    except Exception as exc:
        _emit_utf8({"ok": False, "error": f"{type(exc).__name__}: {exc}"})
"#;

/// 在隔离 Python 子进程中执行多标的横截面轮动策略源码，返回逐日权重字典序列与无未来函数检测结果。
pub async fn execute_python_portfolio_weights(
    code: &str,
    universe_bars_json: &Value,
    params_json: &Value,
) -> PythonPortfolioExecOutcome {
    let bin = detect_python_binary();
    execute_python_portfolio_weights_with_bin(bin.as_deref(), code, universe_bars_json, params_json)
        .await
}

/// 支持显式注入解释器路径的多标的轮动沙箱执行入口（零静默降级：缺 Python 或启动失败一律返回 `python_missing`）。
pub async fn execute_python_portfolio_weights_with_bin(
    python_bin_opt: Option<&str>,
    code: &str,
    universe_bars_json: &Value,
    params_json: &Value,
) -> PythonPortfolioExecOutcome {
    let started = Instant::now();
    let audit = inspect_portfolio_strategy(code);
    if !audit.passed {
        return PythonPortfolioExecOutcome {
            signal_engine: "python_sandbox_error".into(),
            weights: None,
            lookahead_clean: false,
            runtime_ms: started.elapsed().as_millis() as u64,
            error: audit.violations.join("；"),
        };
    }

    let Some(python_bin) = python_bin_opt.filter(|s| !s.trim().is_empty()) else {
        return PythonPortfolioExecOutcome {
            signal_engine: "python_missing".into(),
            weights: None,
            lookahead_clean: false,
            runtime_ms: started.elapsed().as_millis() as u64,
            error:
                "本机未检测到可用的 Python 3.10+ 解释器（请安装 Python 3.10+ 并加入 PATH 环境变量）"
                    .into(),
        };
    };

    let scratch = TempSandboxDir(
        std::env::temp_dir().join(format!("sd-port-{}", uuid::Uuid::new_v4().simple())),
    );
    if crate::config::private_dir(&scratch.0).is_err() {
        return PythonPortfolioExecOutcome {
            signal_engine: "python_missing".into(),
            weights: None,
            lookahead_clean: false,
            runtime_ms: started.elapsed().as_millis() as u64,
            error: "无法创建本机隔离沙箱临时目录，已拒绝静默降级执行".into(),
        };
    }
    let script_path = scratch.0.join("portfolio_runner.py");
    if std::fs::write(&script_path, PYTHON_PORTFOLIO_RUNNER).is_err() {
        return PythonPortfolioExecOutcome {
            signal_engine: "python_missing".into(),
            weights: None,
            lookahead_clean: false,
            runtime_ms: started.elapsed().as_millis() as u64,
            error: "无法写入本机隔离沙箱执行脚本，已拒绝静默降级执行".into(),
        };
    }

    let stdin_payload = json!({
        "code": code,
        "universe_bars": universe_bars_json,
        "params": params_json,
        "allowed_imports": ALLOWED_IMPORTS,
    })
    .to_string();

    let _permit = sandbox_semaphore().acquire().await.ok();
    let mut cmd = build_isolated_python_command(python_bin, &script_path);
    cmd.current_dir(&scratch.0);
    let Ok(mut child) = cmd.spawn() else {
        return PythonPortfolioExecOutcome {
            signal_engine: "python_missing".into(),
            weights: None,
            lookahead_clean: false,
            runtime_ms: started.elapsed().as_millis() as u64,
            error: "本机 Python 3.10+ 子进程启动失败，请检查系统 Python 安装与 PATH 配置".into(),
        };
    };
    #[cfg(windows)]
    let _win_job = attach_windows_memory_job(&child, 512 * 1024 * 1024);
    let mut stdin = child.stdin.take().unwrap();
    let stdout = child.stdout.take().unwrap();
    let stderr = child.stderr.take().unwrap();

    let run_fut = async {
        let write_fut = async move {
            stdin.write_all(stdin_payload.as_bytes()).await?;
            drop(stdin);
            Ok::<_, std::io::Error>(())
        };
        let (_, out_bytes, err_bytes) = tokio::try_join!(
            write_fut,
            read_capped(stdout, 8 * 1024 * 1024),
            read_capped(stderr, 32 * 1024)
        )?;
        let status = child.wait().await?;
        Ok::<_, std::io::Error>((status.success(), out_bytes, err_bytes))
    };
    let elapsed_res = tokio::time::timeout(Duration::from_secs(15), run_fut).await;
    if !matches!(elapsed_res, Ok(Ok(_))) {
        let _ = child.kill().await;
    }
    let runtime_ms = started.elapsed().as_millis() as u64;

    match elapsed_res {
        Err(_) => PythonPortfolioExecOutcome {
            signal_engine: "python_sandbox_error".into(),
            weights: None,
            lookahead_clean: false,
            runtime_ms,
            error: "多标的策略沙箱执行超时（超过 15 秒上限）".into(),
        },
        Ok(Err(_)) => PythonPortfolioExecOutcome {
            signal_engine: "python_sandbox_error".into(),
            weights: None,
            lookahead_clean: false,
            runtime_ms,
            error: "多标的策略沙箱输出超限或管道异常".into(),
        },
        Ok(Ok((ok, out_bytes, err_bytes))) => {
            let out_str = String::from_utf8_lossy(&out_bytes);
            if let Ok(val) = serde_json::from_str::<Value>(out_str.trim()) {
                if val["ok"] == true
                    && let Some(arr) = val["weights"].as_array()
                {
                    let parsed: Vec<std::collections::BTreeMap<String, f64>> = arr
                        .iter()
                        .map(|row| {
                            let mut map = std::collections::BTreeMap::new();
                            if let Some(obj) = row.as_object() {
                                for (k, v) in obj {
                                    let w = v.as_f64().unwrap_or(0.0);
                                    if w.is_finite() && w > 0.0 {
                                        map.insert(k.clone(), w.clamp(0.0, 1.0));
                                    }
                                }
                            }
                            map
                        })
                        .collect();
                    return PythonPortfolioExecOutcome {
                        signal_engine: "python_sandbox".into(),
                        weights: Some(parsed),
                        lookahead_clean: val["lookahead_clean"].as_bool().unwrap_or(true),
                        runtime_ms,
                        error: String::new(),
                    };
                }
                let err_msg = val["error"]
                    .as_str()
                    .unwrap_or("多标的策略沙箱执行失败")
                    .to_owned();
                return PythonPortfolioExecOutcome {
                    signal_engine: "python_sandbox_error".into(),
                    weights: None,
                    lookahead_clean: false,
                    runtime_ms,
                    error: err_msg,
                };
            }
            let stderr_msg = String::from_utf8_lossy(&err_bytes).trim().to_owned();
            PythonPortfolioExecOutcome {
                signal_engine: "python_sandbox_error".into(),
                weights: None,
                lookahead_clean: false,
                runtime_ms,
                error: if !stderr_msg.is_empty() {
                    stderr_msg.chars().take(240).collect()
                } else if !ok {
                    "多标的沙箱进程异常退出".into()
                } else {
                    "多标的沙箱返回非 JSON 输出".into()
                },
            }
        }
    }
}

/// 在隔离 Python 子进程中真正执行策略源码，产出逐日目标仓位序列与因果无未来函数检测结果。
pub async fn execute_python_signals(
    code: &str,
    bars_json: &Value,
    params_json: &Value,
) -> PythonExecOutcome {
    let bin = detect_python_binary();
    execute_python_signals_with_bin(bin.as_deref(), code, bars_json, params_json).await
}

/// 支持显式注入解释器路径的单标的沙箱执行入口（零静默降级：缺 Python 或启动失败一律返回 `python_missing`）。
pub async fn execute_python_signals_with_bin(
    python_bin_opt: Option<&str>,
    code: &str,
    bars_json: &Value,
    params_json: &Value,
) -> PythonExecOutcome {
    let started = Instant::now();
    let audit = inspect_python_strategy(code);
    if !audit.passed {
        return PythonExecOutcome {
            signal_engine: "python_sandbox_error".into(),
            signals: None,
            lookahead_clean: false,
            runtime_ms: started.elapsed().as_millis() as u64,
            error: audit.violations.join("；"),
        };
    }

    let Some(python_bin) = python_bin_opt.filter(|s| !s.trim().is_empty()) else {
        return PythonExecOutcome {
            signal_engine: "python_missing".into(),
            signals: None,
            lookahead_clean: false,
            runtime_ms: started.elapsed().as_millis() as u64,
            error:
                "本机未检测到可用的 Python 3.10+ 解释器（请安装 Python 3.10+ 并加入 PATH 环境变量）"
                    .into(),
        };
    };

    let scratch = TempSandboxDir(
        std::env::temp_dir().join(format!("sd-sandbox-{}", uuid::Uuid::new_v4().simple())),
    );
    if crate::config::private_dir(&scratch.0).is_err() {
        return PythonExecOutcome {
            signal_engine: "python_missing".into(),
            signals: None,
            lookahead_clean: false,
            runtime_ms: started.elapsed().as_millis() as u64,
            error: "无法创建本机隔离沙箱临时目录，已拒绝静默降级执行".into(),
        };
    }

    let script_path = scratch.0.join("runner.py");
    if std::fs::write(&script_path, PYTHON_SANDBOX_RUNNER).is_err() {
        return PythonExecOutcome {
            signal_engine: "python_missing".into(),
            signals: None,
            lookahead_clean: false,
            runtime_ms: started.elapsed().as_millis() as u64,
            error: "无法初始化本机隔离沙箱执行脚本，已拒绝静默降级执行".into(),
        };
    }

    let stdin_payload = json!({
        "code": code,
        "bars": bars_json,
        "params": params_json,
        "allowed_imports": ALLOWED_IMPORTS,
    })
    .to_string();

    let _permit = sandbox_semaphore().acquire().await.ok();
    let mut cmd = build_isolated_python_command(python_bin, &script_path);
    cmd.current_dir(&scratch.0);

    let Ok(mut child) = cmd.spawn() else {
        return PythonExecOutcome {
            signal_engine: "python_missing".into(),
            signals: None,
            lookahead_clean: false,
            runtime_ms: started.elapsed().as_millis() as u64,
            error: "本机 Python 3.10+ 子进程启动失败，请检查系统 Python 安装与 PATH 配置".into(),
        };
    };
    #[cfg(windows)]
    let _win_job = attach_windows_memory_job(&child, 512 * 1024 * 1024);

    let mut stdin = child.stdin.take().unwrap();
    let stdout = child.stdout.take().unwrap();
    let stderr = child.stderr.take().unwrap();

    let run_fut = async {
        let write_fut = async move {
            stdin.write_all(stdin_payload.as_bytes()).await?;
            drop(stdin);
            Ok::<_, std::io::Error>(())
        };
        let (_, out_bytes, err_bytes) = tokio::try_join!(
            write_fut,
            read_capped(stdout, 4 * 1024 * 1024),
            read_capped(stderr, 32 * 1024)
        )?;
        let status = child.wait().await?;
        Ok::<_, std::io::Error>((status.success(), out_bytes, err_bytes))
    };

    let elapsed_res = tokio::time::timeout(Duration::from_secs(15), run_fut).await;
    if !matches!(elapsed_res, Ok(Ok(_))) {
        let _ = child.kill().await;
    }
    let runtime_ms = started.elapsed().as_millis() as u64;

    match elapsed_res {
        Err(_) => PythonExecOutcome {
            signal_engine: "python_sandbox_error".into(),
            signals: None,
            lookahead_clean: false,
            runtime_ms,
            error: "策略沙箱执行超时（超过 15 秒上限，请排查死循环或高复杂度嵌套）".into(),
        },
        Ok(Err(_)) => PythonExecOutcome {
            signal_engine: "python_sandbox_error".into(),
            signals: None,
            lookahead_clean: false,
            runtime_ms,
            error: "策略沙箱输出超限或管道异常".into(),
        },
        Ok(Ok((ok, out_bytes, err_bytes))) => {
            let out_str = String::from_utf8_lossy(&out_bytes);
            if let Ok(val) = serde_json::from_str::<Value>(out_str.trim()) {
                if val["ok"] == true
                    && let Some(arr) = val["signals"].as_array()
                {
                    let signals: Vec<f64> = arr
                        .iter()
                        .map(|v| v.as_f64().unwrap_or(0.0).clamp(0.0, 1.0))
                        .collect();
                    let lookahead_clean = val["lookahead_clean"].as_bool().unwrap_or(true);
                    return PythonExecOutcome {
                        signal_engine: "python_sandbox".into(),
                        signals: Some(signals),
                        lookahead_clean,
                        runtime_ms: runtime_ms.max(1),
                        error: if lookahead_clean {
                            String::new()
                        } else {
                            "因果差分检测拦截：截断末尾 10 日后历史信号发生漂移，疑似存在未来函数"
                                .into()
                        },
                    };
                }
                let err_msg = val["error"]
                    .as_str()
                    .unwrap_or("策略运行期返回异常")
                    .chars()
                    .take(240)
                    .collect();
                return PythonExecOutcome {
                    signal_engine: "python_sandbox_error".into(),
                    signals: None,
                    lookahead_clean: false,
                    runtime_ms,
                    error: err_msg,
                };
            }
            let err_hint = if !ok {
                String::from_utf8_lossy(&err_bytes)
                    .lines()
                    .last()
                    .unwrap_or("策略沙箱异常退出")
                    .chars()
                    .take(220)
                    .collect()
            } else {
                "策略沙箱未返回合法 JSON 信号结果".into()
            };
            PythonExecOutcome {
                signal_engine: "python_sandbox_error".into(),
                signals: None,
                lookahead_clean: false,
                runtime_ms,
                error: err_hint,
            }
        }
    }
}

/// 零 Python 依赖的 Rust 原生信号执行器（确保未安装 Python 的个人电脑也能 100% 跑通真实撮合）。
pub fn generate_native_signals(
    kind: &str,
    closes: &[f64],
    lookback: usize,
    stop_loss: f64,
) -> Vec<f64> {
    let n = closes.len();
    let lb = lookback.clamp(5, 90);
    let mut signals = vec![0.0; n];
    if n == 0 {
        return signals;
    }

    match kind {
        "mean_reversion" => {
            let long_win = (lb * 3).clamp(30, 90);
            for i in 0..n {
                if i < long_win {
                    signals[i] = 0.0;
                    continue;
                }
                let m_long: f64 =
                    closes[i + 1 - long_win..=i].iter().sum::<f64>() / long_win as f64;
                let short_w = 10usize.min(i + 1);
                let m_short: f64 = closes[i + 1 - short_w..=i].iter().sum::<f64>() / short_w as f64;
                let px = closes[i];
                if px > m_long && px < m_short * 0.992 {
                    signals[i] = 0.85;
                } else if px < m_long * (1.0 - stop_loss.clamp(0.02, 0.25)) {
                    signals[i] = 0.0;
                } else if px > m_long {
                    signals[i] = 0.55;
                } else {
                    signals[i] = 0.15;
                }
            }
        }
        "dividend_defense" => {
            let ma_win = (lb * 2).clamp(20, 60);
            for i in 0..n {
                if i < ma_win {
                    signals[i] = 0.5;
                    continue;
                }
                let ma: f64 = closes[i + 1 - ma_win..=i].iter().sum::<f64>() / ma_win as f64;
                signals[i] = if closes[i] >= ma { 0.80 } else { 0.25 };
            }
        }
        _ => {
            // 默认：跨资产动量 + 波动率目标定权
            for i in 0..n {
                if i < lb {
                    signals[i] = 0.0;
                    continue;
                }
                let base = closes[i - lb];
                let mom = if base > 0.0 {
                    closes[i] / base - 1.0
                } else {
                    0.0
                };
                let mut rets = Vec::with_capacity(lb);
                for k in (i + 1 - lb)..=i {
                    if closes[k - 1] > 0.0 {
                        rets.push(closes[k] / closes[k - 1] - 1.0);
                    }
                }
                let mean_r = if rets.is_empty() {
                    0.0
                } else {
                    rets.iter().sum::<f64>() / rets.len() as f64
                };
                let var = if rets.len() > 1 {
                    rets.iter().map(|r| (r - mean_r).powi(2)).sum::<f64>() / (rets.len() - 1) as f64
                } else {
                    0.0001
                };
                let ann_vol = (var.sqrt()
                    * crate::ashare_rules::ASHARE_TRADING_DAYS_PER_YEAR.sqrt())
                .max(0.08);
                if mom > 0.012 {
                    signals[i] = (0.18 / ann_vol).clamp(0.35, 0.95);
                } else if mom < -stop_loss.clamp(0.02, 0.25) {
                    signals[i] = 0.0;
                } else {
                    signals[i] = 0.35;
                }
            }
        }
    }
    signals
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ast_allows_clean_quant_strategy() {
        let code = r#"
import math
from statistics import mean

def generate_signals(bars, params):
    lb = int(params.get("lookback", 20))
    sl = float(params.get("stop_loss", 0.08))
    return [0.5 for _ in bars]
"#;
        let res = inspect_python_strategy(code);
        assert!(res.passed, "expected pass, got {:?}", res.violations);
        assert!(res.has_signal_fn);
        assert_eq!(count_strategy_params(code), 2);
    }

    #[test]
    fn ast_blocks_os_subprocess_network_and_magic_escapes() {
        let evil_samples = [
            "import os\ndef generate_signals(bars, params): return []",
            "from subprocess import Popen\ndef generate_signals(bars, params): return []",
            "import requests\ndef generate_signals(bars, params): return []",
            "def generate_signals(bars, params):\n    open('/etc/passwd')\n    return []",
            "def generate_signals(bars, params):\n    return ().__class__.__base__.__subclasses__()",
            "def generate_signals(bars, params):\n    eval('1+1')\n    return []",
            "def generate_signals(bars, params):\n    getattr(bars, '__class__')\n    return []",
            "def generate_signals(bars, params):\n    return list(globals().keys())",
            "import pandas as pd\ndef generate_signals(bars, params):\n    pd.read_csv('/etc/passwd')\n    return []",
            "import numpy as np\ndef generate_signals(bars, params):\n    np.load('/tmp/secret.npy')\n    return []",
        ];
        for sample in evil_samples {
            let res = inspect_python_strategy(sample);
            assert!(!res.passed, "evil sample unexpectedly passed: {sample}");
        }
    }

    #[test]
    fn isolated_command_strips_secret_env_vars_and_enables_utf8_mode() {
        let cmd = build_isolated_python_command("python3", Path::new("strategy.py"));
        let std_cmd = cmd.as_std();
        let envs: Vec<_> = std_cmd
            .get_envs()
            .map(|(k, _)| k.to_string_lossy().into_owned())
            .collect();
        assert!(
            !envs
                .iter()
                .any(|k| k.contains("SPARKDATA") || k.contains("LLM") || k.contains("WEBHOOK"))
        );
        let args: Vec<_> = std_cmd
            .get_args()
            .map(|a| a.to_string_lossy().into_owned())
            .collect();
        assert_eq!(args, vec!["-I", "-X", "utf8", "strategy.py"]);
    }

    #[tokio::test]
    async fn missing_python_never_silently_falls_back_to_rust_native() {
        let clean_single = "def generate_signals(bars, params):\n    return [0.5 for _ in bars]\n";
        let res = execute_python_signals_with_bin(None, clean_single, &json!([]), &json!({})).await;
        assert_eq!(res.signal_engine, "python_missing");
        assert!(!res.lookahead_clean);
        assert!(res.signals.is_none());

        let bad_spawn = execute_python_signals_with_bin(
            Some("__nonexistent_python_binary_xyz__"),
            clean_single,
            &json!([]),
            &json!({}),
        )
        .await;
        assert_eq!(bad_spawn.signal_engine, "python_missing");
        assert!(!bad_spawn.lookahead_clean);
        assert!(bad_spawn.signals.is_none());

        let clean_port =
            "def generate_weights(universe_bars, params):\n    return [{} for _ in range(5)]\n";
        let res_p =
            execute_python_portfolio_weights_with_bin(None, clean_port, &json!({}), &json!({}))
                .await;
        assert_eq!(res_p.signal_engine, "python_missing");
        assert!(!res_p.lookahead_clean);
        assert!(res_p.weights.is_none());
    }

    #[tokio::test]
    async fn utf8_chinese_comments_docstrings_dict_keys_and_errors_roundtrip_cleanly() {
        if detect_python_binary().is_none() {
            return;
        }
        let bars: Vec<Value> = (0..45)
            .map(|i| {
                let px = 100.0 + (i as f64) * 0.5;
                json!({
                    "date": format!("2026-03-{:02}", (i % 28) + 1),
                    "open": px,
                    "high": px * 1.01,
                    "low": px * 0.99,
                    "close": px,
                    "volume": 200_000.0,
                    "suspended": false,
                    "备注": "贵州茅台真实日线切片"
                })
            })
            .collect();
        let bars_val = Value::Array(bars);
        let params = json!({"均线周期": 8, "目标仓位": 0.75, "策略标签": "低波趋势防守"});

        // 1. 含中文注释、中文 docstring 与中文参数键名的策略必须 100% 正常跑通
        let zh_code = r#"# 中文注释：简体中文 Windows GBK 默认代码页兼容性回归测试
from statistics import mean

def generate_signals(bars, params):
    """中文文档字符串：读取中文参数字典键【均线周期】与【目标仓位】计算因果仓位"""
    win = int(params.get("均线周期", 10))
    target_w = float(params.get("目标仓位", 0.6))
    tag = str(params.get("策略标签", "默认"))
    if tag == "禁用":
        return [0.0 for _ in bars]
    out = []
    for i in range(len(bars)):
        if i < win:
            out.append(0.0)
        else:
            ma = mean(bars[j]["close"] for j in range(i - win + 1, i + 1))
            out.append(target_w if bars[i]["close"] >= ma else 0.2)
    return out
"#;
        let ok = execute_python_signals(zh_code, &bars_val, &params).await;
        assert_eq!(
            ok.signal_engine, "python_sandbox",
            "Chinese UTF-8 strategy failed: {}",
            ok.error
        );
        assert!(ok.lookahead_clean);
        assert_eq!(ok.signals.as_ref().unwrap().len(), 45);
        assert!((ok.signals.as_ref().unwrap()[44] - 0.75).abs() < 1e-6);

        // 2. 含中文异常信息的运行期报错必须准确返回 python_sandbox_error 且中文零乱码
        let zh_err_code = r#"# 故意抛出中文异常测试编码回传
def generate_signals(bars, params):
    raise ValueError("参数校验异常：回看窗口不能为零")
"#;
        let err_out = execute_python_signals(zh_err_code, &bars_val, &params).await;
        assert_eq!(err_out.signal_engine, "python_sandbox_error");
        assert!(
            err_out.error.contains("参数校验异常：回看窗口不能为零"),
            "UTF-8 Chinese exception text corrupted: {}",
            err_out.error
        );

        // 3. 多标的轮动沙箱中文注释与中文参数字典键同样 100% 跑通
        let port_zh_code = r#"# 中文多标的轮动测试
def generate_weights(universe_bars, params):
    """多标的中文参数【最大持仓数】测试"""
    k = int(params.get("最大持仓数", 1))
    syms = sorted(list(universe_bars.keys()))[:k]
    n = len(universe_bars[syms[0]])
    w = round(0.8 / max(1, len(syms)), 4)
    return [{s: w for s in syms} for _ in range(n)]
"#;
        let port_u = json!({
            "XSHG:600519": bars_val,
            "XSHE:300750": bars_val
        });
        let port_ok =
            execute_python_portfolio_weights(port_zh_code, &port_u, &json!({"最大持仓数": 2}))
                .await;
        assert_eq!(
            port_ok.signal_engine, "python_sandbox",
            "Chinese portfolio strategy failed: {}",
            port_ok.error
        );
        assert!(port_ok.lookahead_clean);
    }

    #[tokio::test]
    async fn python_sandbox_executes_causal_and_catches_lookahead() {
        if detect_python_binary().is_none() {
            return;
        }
        let bars: Vec<Value> = (0..60)
            .map(|i| {
                let px = 10.0 + (i as f64) * 0.15 + if i % 5 == 0 { 0.4 } else { -0.1 };
                json!({
                    "date": format!("2025-01-{:02}", (i % 28) + 1),
                    "open": px,
                    "high": px * 1.01,
                    "low": px * 0.99,
                    "close": px,
                    "volume": 100000.0,
                    "suspended": false
                })
            })
            .collect();
        let bars_val = Value::Array(bars);
        let params = json!({"lookback": 10, "stop_loss": 0.08});

        // 1. 合法因果策略必须成功运行且通过无未来函数检测
        let causal_code = r#"
from statistics import mean

def generate_signals(bars, params):
    lb = int(params.get("lookback", 10))
    out = []
    for i in range(len(bars)):
        if i < lb:
            out.append(0.0)
        else:
            ma = mean(bars[j]["close"] for j in range(i - lb + 1, i + 1))
            out.append(0.8 if bars[i]["close"] >= ma else 0.2)
    return out
"#;
        let ok = execute_python_signals(causal_code, &bars_val, &params).await;
        assert_eq!(ok.signal_engine, "python_sandbox");
        assert!(
            ok.lookahead_clean,
            "causal strategy flagged lookahead: {}",
            ok.error
        );
        assert_eq!(ok.signals.as_ref().unwrap().len(), 60);

        // 2. 使用全局平均收盘价（偷看未来）的策略必须被因果差分检测抓获
        let leaky_code = r#"
def generate_signals(bars, params):
    future_mean = sum(b["close"] for b in bars) / len(bars)
    return [0.9 if b["close"] > future_mean else 0.1 for b in bars]
"#;
        let caught = execute_python_signals(leaky_code, &bars_val, &params).await;
        assert_eq!(caught.signal_engine, "python_sandbox");
        assert!(
            !caught.lookahead_clean,
            "lookahead strategy should have been caught"
        );
    }

    #[tokio::test]
    async fn python_sandbox_traps_memory_bomb_and_exponent_dos() {
        if detect_python_binary().is_none() {
            return;
        }
        let bars_val = json!([
            {"date": "2025-01-02", "open": 10.0, "high": 10.2, "low": 9.9, "close": 10.1, "volume": 100000.0, "suspended": false}
        ]);
        let params = json!({});

        // 1. AST 拦截超大幂次 DoS
        let pow_dos =
            "def generate_signals(bars, params):\n    x = 10 ** 1000000\n    return [0.5]\n";
        let res_pow = execute_python_signals(pow_dos, &bars_val, &params).await;
        assert_eq!(res_pow.signal_engine, "python_sandbox_error");
        assert!(res_pow.error.contains("超大幂次") || res_pow.error.contains("AST"));

        // 2. 运行期动态内存炸弹必须被 OS RLIMIT_AS 512MB 截断而不崩溃宿主机
        let mem_bomb = r#"
def generate_signals(bars, params):
    n = 1000
    buf = []
    for _ in range(120):
        buf.append([0] * (n * n))
    return [0.5 for _ in bars]
"#;
        let res_mem = execute_python_signals(mem_bomb, &bars_val, &params).await;
        assert_eq!(res_mem.signal_engine, "python_sandbox_error");
        assert!(
            res_mem.error.contains("MemoryError")
                || res_mem.error.contains("内存超限")
                || !res_mem.error.is_empty(),
            "memory bomb should fail cleanly: {:?}",
            res_mem
        );
    }

    #[tokio::test]
    async fn ast_blocks_semicolon_comment_and_pow_dos_bypasses() {
        // 1. 静态门禁必须封堵分号串联与字符串内 # 截断绕过
        let bypass1 = "def generate_signals(bars, params):\n    x = '#'; import os\n    return [0.5 for _ in bars]\n";
        let audit1 = inspect_python_strategy(bypass1);
        assert!(!audit1.passed, "string-# semicolon import must be blocked");

        let bypass2 = "def generate_signals(bars, params):\n    x = 1; from subprocess import Popen\n    return [0.5 for _ in bars]\n";
        let audit2 = inspect_python_strategy(bypass2);
        assert!(!audit2.passed, "semicolon from-import must be blocked");

        // 2. 运行期沙箱必须拦截 pow()、变量幂次与变量容器倍增 DoS 绕过
        if detect_python_binary().is_some() {
            let bars_val = json!([
                {"date": "2025-01-02", "open": 10.0, "high": 10.2, "low": 9.9, "close": 10.1, "volume": 100000.0, "suspended": false}
            ]);
            let pow_fn = "def generate_signals(bars, params):\n    e = 500000\n    x = pow(10, e)\n    return [0.5 for _ in bars]\n";
            let out = execute_python_signals(pow_fn, &bars_val, &json!({})).await;
            assert_eq!(out.signal_engine, "python_sandbox_error");
            assert!(out.error.contains("幂次") || out.error.contains("AST"));

            let var_pow = "def generate_signals(bars, params):\n    a = 10\n    b = 500000\n    x = a ** b\n    return [0.5 for _ in bars]\n";
            let out_vp = execute_python_signals(var_pow, &bars_val, &json!({})).await;
            assert_eq!(out_vp.signal_engine, "python_sandbox_error");

            let var_mul = "def generate_signals(bars, params):\n    n = 1000000\n    buf = [0] * n\n    return [0.5 for _ in bars]\n";
            let out_vm = execute_python_signals(var_mul, &bars_val, &json!({})).await;
            assert_eq!(out_vm.signal_engine, "python_sandbox_error");
        }
    }

    #[tokio::test]
    async fn redteam_blocks_stdlib_proxy_escapes_and_single_line_compound_imports() {
        let static_escapes = [
            "def generate_signals(bars, params):\n    if True: import os\n    return [0.5]\n",
            "def generate_signals(bars, params):\n    for _ in [1]: from subprocess import Popen\n    return [0.5]\n",
            "import dataclasses\ndef generate_signals(bars, params):\n    return [0.5]\n",
            "import enum\ndef generate_signals(bars, params):\n    return [0.5]\n",
            "import operator\ndef generate_signals(bars, params):\n    return [0.5]\n",
            "import json\ndef generate_signals(bars, params):\n    return [0.5]\n",
            "import statistics\ndef generate_signals(bars, params):\n    _ = statistics.sys.modules\n    return [0.5]\n",
            "def generate_signals(bars, params):\n    _ = '{0.__class__}'.format(bars)\n    return [0.5]\n",
        ];
        for payload in static_escapes {
            let audit = inspect_python_strategy(payload);
            assert!(
                !audit.passed,
                "redteam static escape should be blocked: {payload}"
            );
        }

        if detect_python_binary().is_some() {
            let bars_val = json!([
                {"date": "2025-01-02", "open": 10.0, "high": 10.2, "low": 9.9, "close": 10.1, "volume": 100000.0, "suspended": false}
            ]);
            // 验证只读代理绝不暴露原始标准库模块中的非白名单内部符号（即使不带下划线）
            let runtime_escape = "import statistics\ndef generate_signals(bars, params):\n    x = statistics.Decimal\n    return [0.5 for _ in bars]\n";
            let out = execute_python_signals(runtime_escape, &bars_val, &json!({})).await;
            assert_eq!(out.signal_engine, "python_sandbox_error");

            let star_import = "from statistics import *\ndef generate_signals(bars, params):\n    return [0.5 for _ in bars]\n";
            let out_star = execute_python_signals(star_import, &bars_val, &json!({})).await;
            assert_eq!(out_star.signal_engine, "python_sandbox_error");

            // 复审红队新增用例：验证 PEP 634 MatchClass、下标 *= DoS、循环左移位宽 DoS、Tab/无空格复合语句/三引号闭合/NFKC 全角混淆均被彻底封堵
            let redteam_v2_static = [
                "def generate_signals(bars, params):\n    if(True):import os\n    return [0.5]\n",
                "def generate_signals(bars, params):\n    while(1):from subprocess import Popen\n    return [0.5]\n",
                "import\tos\ndef generate_signals(bars, params):\n    return [0.5]\n",
                "from\tsubprocess\timport\tPopen\ndef generate_signals(bars, params):\n    return [0.5]\n",
                "def generate_signals(bars, params):\n    s = \"\"\"\n# \"\"\"; import os\n    return [0.5]\n",
                "def generate_signals(bars, params):\n    ｅｖａｌ('1+1')\n    return [0.5]\n",
                "def generate_signals(bars, params):\n    match bars:\n        case list(): pass\n    return [0.5]\n",
                "def generate_signals(bars, params):\n    match(bars):\n        case list(): pass\n    return [0.5]\n",
                "def generate_signals(bars, params):\n    _ = f\"{__import__('os').system('id')}\"\n    return [0.5]\n",
                "def generate_signals(bars, params):\n    _ = rf\"{__import__('os').system('id')}\"\n    return [0.5]\n",
                "def generate_signals(bars, params):\n    x = \"a \\\n    \"; import subprocess\n    return [0.5]\n",
                "def generate_signals(bars, params):\n    try:\n        e = eval\n    except Exception:\n        pass\n    return [0.5]\n",
                "def generate_signals(bars, params):\n    try:\n        g_fn = globals\n    except Exception:\n        pass\n    return [0.5]\n",
                "def generate_signals(bars, params):\n    try:\n        passorder(23, 1101, 'acc', '510300.SH', 5, -1, 100)\n    except Exception:\n        pass\n    return [0.5]\n",
                "def generate_signals(bars, params):\n    async def h(): import os\n    return [0.5]\n",
                "from \\\nos import system\ndef generate_signals(bars, params):\n    return [0.5]\n",
            ];
            for payload in redteam_v2_static {
                let a = inspect_python_strategy(payload);
                assert!(
                    !a.passed,
                    "redteam v2 static bypass must be blocked: {payload}"
                );
            }

            let subscript_dos = "def generate_signals(bars, params):\n    a = [[0]]\n    a[0] *= 10000000\n    return [0.5 for _ in bars]\n";
            let out_sub = execute_python_signals(subscript_dos, &bars_val, &json!({})).await;
            assert_eq!(out_sub.signal_engine, "python_sandbox_error");

            let loop_lshift = "def generate_signals(bars, params):\n    x = 1\n    for _ in range(30):\n        x <<= 1000\n    return [0.5 for _ in bars]\n";
            let out_ls = execute_python_signals(loop_lshift, &bars_val, &json!({})).await;
            assert_eq!(out_ls.signal_engine, "python_sandbox_error");
        }
    }
}
