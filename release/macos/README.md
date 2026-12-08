[当前构建与启动说明](../README.md)

# macOS（v0.18.0 单二进制与桌面启动说明）

推荐使用单二进制脚本直接打包自包含可执行程序（内嵌 Flutter Web 工作台，无需外部静态目录）：

```bash
bash scripts/package-single-binary.sh
./dist/sparkdata-studio-*/sparkdata-studio
```

本目录同时提供传统本地启动入口：

- `启动Web.command`：双击启动本机 `127.0.0.1:8787` 服务并打开浏览器（若 8787 已有服务运行则自动复用）。
- `启动桌面.command`：如已构建原生 `SparkData.app`，则启动桌面客户端并复用本机 8787 服务。
- 默认采用内嵌 SQLite FTS5 轻量本地记忆，无需额外下载 ONNX 模型；如需启用可选向量记忆特性，请以 `cargo build --release --features vector-memory` 编译并按需执行 `scripts/setup-agent-memory.sh`。
