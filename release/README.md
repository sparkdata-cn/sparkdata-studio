# 本地发布与启动（SparkData Studio）

分发文件统一放在 `release/sparkdata-studio/<版本>/`，每个产品保留最近两个成功版本。构建暂存在仓库 `target/`；制品校验成功后可清理 `target/`。

- `sh scripts/build.sh release`：生成 Rust 服务引擎与 Flutter Web 静态包，保存于 `release/sparkdata-studio/<版本>/`。
- **macOS**：双击本目录 `macos/启动Web.command` 或 `macos/启动桌面.command`，自动选择最近的完整版本。
- **Windows**：运行 `scripts/build-windows.ps1` 或 `windows/build.cmd` 构建，使用 `windows/start-web.cmd` 或 `windows/start.cmd` 启动。
- **Docker**：见仓库根目录 `Dockerfile` 与 `docker-compose.yml`。

运行数据与凭据默认存于 `~/.sparkdata-studio/`（可通过 `SPARKDATA_STUDIO_HOME` 覆写），绝不进入发布包。
