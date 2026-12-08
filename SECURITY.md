# Security Policy / 安全策略

## Local-First Security Architecture

SparkData Studio is designed to run **exclusively on your own machine**:

- **Loopback-Only Server**: Binds strictly to `127.0.0.1` with `Host`, `Origin`, and `Sec-Fetch-Site` CSRF validation and `Cache-Control: no-store` headers on API responses.
- **Application-Layer Python Strategy Sandbox (Defense-in-Depth)**: Strategy scripts undergo Rust static scanning and Python AST auditing before execution, run in short-lived subprocesses with scrubbed environment variables (zero `SPARKDATA_API_KEY`, `LLM_API_KEY`, or Webhook URLs passed), read-only pure-function module proxies (never exposing raw stdlib modules), runtime AST-rewritten exponent/container-multiplication guards, concurrency throttling (max 4 concurrent runs), OS memory limits (`RLIMIT_AS` 512 MB on Unix; Win32 Job Object `JOB_OBJECT_LIMIT_PROCESS_MEMORY` 512 MB on Windows), and a 15-second hard timeout with forced child termination.
  - **Honest Security Boundary**: The built-in Python AST sandbox is an **application-layer defense-in-depth** guardrail running under the same OS user account — it is **not** a full OS container, VM, or kernel seccomp/AppArmor isolation boundary. Always review third-party `.py` or `.sdcard.json` source code before executing untrusted scripts, or run SparkData Studio inside Docker for stronger OS-level isolation.
- **Restricted Secret Storage**: API keys and Webhook URLs are saved locally with `0o600` file permissions, masked in all UI/API responses, and stripped from `.sdcard.json` exports.
- **Physical Live-Trading Isolation**: SparkData Studio never asks for, stores, or transmits broker passwords and never submits live orders directly to any brokerage account.

## Reporting a Vulnerability / 漏洞报告

If you discover a security vulnerability (such as an AST sandbox escape, CSRF bypass, path traversal, or credential exposure), **please do not open a public issue**.

Instead, please report it privately via one of the following channels:

1. **GitHub Security Advisories** (preferred once enabled on the repository): use the **Security → Advisories → Report a vulnerability** button.
2. **Email**: `security@spark-data.cn` (include reproduction steps, affected version/commit, and impact assessment).

We aim to acknowledge reports within 48 hours and coordinate a fix before public disclosure.
