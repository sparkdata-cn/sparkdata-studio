# Security Policy / 安全策略

## Local-First Security Architecture

SparkData Studio is designed to run **exclusively on your own machine**:

- **Loopback-Only Server + Per-Process Session Token (`X-Studio-Session`)**: Binds strictly to `127.0.0.1` with `Host`, `Origin`, and `Sec-Fetch-Site` CSRF validation, `Cache-Control: no-store` headers, and an ephemeral per-process 256-bit `X-Studio-Session` token injected into the local UI so unrelated local processes cannot invoke mutating, LLM-billing, or shutdown endpoints.
- **Application-Layer UTF-8 Python Strategy Sandbox (Defense-in-Depth)**: Strategy scripts undergo Rust lexical scanning and Python AST auditing before execution, run in short-lived `python -I -X utf8` subprocesses over binary UTF-8 pipes with scrubbed environment variables (`env_clear()`, zero `SPARKDATA_API_KEY`, `LLM_API_KEY`, or Webhook URLs passed), read-only pure-function module proxies, runtime AST-rewritten exponent/container-multiplication guards, concurrency throttling (max 4 concurrent runs), OS memory limits (`RLIMIT_AS` 512 MB on Unix; Win32 Job Object `JOB_OBJECT_LIMIT_PROCESS_MEMORY` 512 MB on Windows), and a 15-second hard timeout with forced child termination.
  - **Honest Security Boundary**: The built-in Python AST sandbox is an **application-layer defense-in-depth** guardrail running under the same OS user account — it is **not** a full OS container, VM, or kernel seccomp/AppArmor isolation boundary. Always review third-party `.py` or `.sdcard.json` source code before executing untrusted scripts, or run SparkData Studio inside Docker for stronger OS-level isolation.
- **Platform-Honest Secret Storage (`secret_vault`)**:
  - **Windows**: API keys and Webhook URLs are encrypted at rest via native Win32 **DPAPI (`CryptProtectData`)** bound to the current Windows user account (`dpapi:v1:...`);
  - **macOS / Linux / Containers**: API keys and Webhook URLs are saved locally in restricted `0o600` files (inside `0o700` directories) without claiming encryption at rest, masked in all UI/API responses, and excluded from SQLite backups and `.sdcard.json` exports.
- **Physical Live-Trading Isolation**: SparkData Studio never asks for, stores, or transmits broker passwords and never submits live orders directly to any brokerage account.

## Reporting a Vulnerability / 漏洞报告

If you discover a security vulnerability (such as an AST sandbox escape, CSRF/session bypass, path traversal, or credential exposure), **please do not open a public issue**.

Instead, please report it privately via one of the following channels:

1. **GitHub Security Advisories**: use the **Security → Advisories → Report a vulnerability** button on the repository.
2. **Email**: `security@spark-data.cn` (include reproduction steps, affected version/commit, and impact assessment).

We aim to acknowledge reports within 48 hours and coordinate a fix before public disclosure.
