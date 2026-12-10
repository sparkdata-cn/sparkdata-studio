# 本地研发、构建与门禁指南（Development）

本文档说明如何在 Windows、macOS 与 Linux 上从源码构建、运行与验证 SparkData Studio。

## 1. 环境准备

- **Rust 工具链**：Rust 1.88+（含 `rustfmt`、`clippy`）；
- **Flutter SDK**：Flutter 3.24+（启用 Web 构建支持）；
- **Python 3.10+**：用于本机 Python `-I -X utf8` 隔离策略沙箱执行、自动化零泄露脱敏门禁 `scripts/check-sanitization.py` 与产物预算检查。

> **Windows 开发者磁盘提示**：建议将 `PUB_CACHE` 与 `XDG_CONFIG_HOME` 指向非系统盘目录（如 `D:\dev-cache\pub-cache`），仓库内 `.cargo/config.toml` 已将 Rust 编译产物固定在仓库同级 `target/` 目录，避免占用系统盘空间。

## 2. 本地一键启动

```bash
# 1. 复制安全环境变量模板（可留空直接进入免 Key 公开预览或本地 BYOD 模式）
cp .env.example .env

# 2. Linux / macOS
sh scripts/dev.sh

# 3. Windows (PowerShell)
powershell -ExecutionPolicy Bypass -File scripts/dev.ps1
```

服务启动后访问 **http://127.0.0.1:8787/**（或使用带 `--features desktop-window` 构建的单二进制直接开启原生桌面窗体）。

## 3. 全量质量门禁（提交前必跑）

### 3.1 自动化零泄露与词表边界门禁（一票否决）

```bash
python3 scripts/check-sanitization.py
```

脚本会全仓扫描并阻断：
- 疑似真实 API Key、访问令牌或私钥文件；
- 非回环公网 IPv4 地址（排除版本与文档保留段）；
- Cargo 仓外上级相对路径依赖（`../../`）；
- 本机开发者绝对路径、个人公开邮箱或私人对话分享链接；
- 除底层传输适配层 `crates/app/src/sparkdata_v1_wire.rs` 外出现的任何原始查询对象参数词表。

### 3.2 Rust 后端与跨平台门禁

```bash
cargo fmt --all -- --check
cargo clippy --all-targets -- -D warnings
cargo test --workspace
cargo build --bin sparkdata-studio

# 构建带原生桌面独立窗体与内嵌 Flutter Web 资源的单二进制（Windows / macOS）
SPARKDATA_EMBED_WEB=1 cargo build --release --features desktop-window --bin sparkdata-studio

# 可选：启用本地 ONNX 向量语义检索（默认关闭以保持轻量体积，默认使用内置 SQLite FTS5）
cargo build --release --features vector-memory --bin sparkdata-studio
```

### 3.3 Flutter Web 前端门禁

```bash
cd apps/flutter
flutter pub get
flutter analyze
flutter test
flutter build web --release --no-web-resources-cdn
```

### 3.4 端到端集成验收脚本

```bash
sh tests/smoke.sh
sh tests/api.sh
sh tests/agent-memory.sh
sh tests/artifact-budget.sh
```

## 4. 目录结构速览

- `crates/app/`：Rust 主服务引擎、A 股规则与撮合回测、隔离沙箱、DPAPI/`0o600` 凭据库与原生桌面窗体（`sparkdata-studio`）；
- `crates/harness/`：输出合规改写与密钥脱敏基础库（`sparkdata-harness`）；
- `apps/flutter/`：Flutter Web / 桌面内嵌工作台前端（`sparkdata_studio`）；
- `resources/`：本地数据契约摘要与嵌入模型元数据清单；
- `scripts/`：开发启动脚本、单二进制打包脚本（含版本号强一致校验）与 `check-sanitization.py` 脱敏门禁；
- `tests/`：离线端到端 API 会话鉴权、指标黄金样本、记忆隔离与产物预算测试脚本；
- `docs/`：公开架构、开发、A 股与 BYOD 数据口径、QMT/Ptrade 联调核对清单与社区配方指南。
