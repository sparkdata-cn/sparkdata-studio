# 本地研发、构建与门禁指南（Development）

本文档说明如何在 Windows、macOS 与 Linux 上从源码构建、运行与验证 SparkData Studio。

## 1. 环境准备

- **Rust 工具链**：Rust 1.88+（含 `rustfmt`、`clippy`）；
- **Flutter SDK**：Flutter 3.24+（启用 Web 构建支持）；
- **Python 3.10+**：用于本机 Python 策略代码隔离沙箱执行，以及自动化零泄露脱敏门禁 `scripts/check-sanitization.py` 与产物预算检查。

> **Windows 开发者磁盘提示**：建议将 `PUB_CACHE` 与 `XDG_CONFIG_HOME` 指向非系统盘目录（如 `D:\dev-cache\pub-cache`），仓库内 `.cargo/config.toml` 已将 Rust 编译产物固定在仓库同级 `target/` 目录，避免占用系统盘空间。

## 2. 本地一键启动

```bash
# 1. 复制安全环境变量模板（可留空直接进入免 Key 公开预览）
cp .env.example .env

# 2. Linux / macOS
sh scripts/dev.sh

# 3. Windows (PowerShell)
powershell -ExecutionPolicy Bypass -File scripts/dev.ps1
```

服务启动后访问 **http://127.0.0.1:8787/**。

## 3. 全量质量门禁（提交前必跑）

### 3.1 自动化零泄露门禁（一票否决）

```bash
python3 scripts/check-sanitization.py
```

脚本会全仓扫描是否存在：
- 疑似真实 API Key、访问令牌或私钥文件；
- 非回环公网 IPv4 地址（排除版本与文档保留段）；
- Cargo 仓外上级相对路径依赖（`../../`）；
- 本机开发者绝对路径、个人公开邮箱或私人分享链接。

### 3.2 Rust 后端门禁

```bash
cargo fmt --all -- --check
cargo clippy --all-targets -- -D warnings
cargo test --workspace
cargo build --bin sparkdata-studio

# 可选：启用内嵌 Flutter Web 静态资源（需先完成下方 flutter build web）
SPARKDATA_EMBED_WEB=1 cargo build --release --bin sparkdata-studio

# 可选：如需启用本地 ONNX 向量语义检索（默认关闭以保持 ~38 MB 轻量单二进制，使用内置 SQLite FTS5）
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

### 3.4 容器化构建验证

```bash
docker compose build
docker compose up -d
```

## 4. 目录结构速览

- `crates/app/`：Rust 主服务引擎（`sparkdata-studio` 二进制）；
- `crates/harness/`：Agent 工具调用护栏与密钥脱敏基础库（`sparkdata-harness`）；
- `apps/flutter/`：Flutter Web 前端应用（`sparkdata_studio`）；
- `resources/`：内置 Agent Skill 规范、行业主题框架与公开 RSS 订阅源清单；
- `scripts/`：开发启动脚本、构建脚本与 `check-sanitization.py` 脱敏门禁；
- `docs/`：公开架构、开发、数据口径与配置指南。
