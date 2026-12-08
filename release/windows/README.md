[当前构建与启动说明](../README.md)

# Windows（v0.18.0 单二进制与本地启动说明）

推荐使用 PowerShell 一键构建零外置目录单二进制 `sparkdata-studio.exe`（编译期自动内嵌 Flutter Web 产物）：

```powershell
powershell -ExecutionPolicy Bypass -File scripts/package-single-binary.ps1
.\dist\sparkdata-studio-windows-x64\sparkdata-studio.exe
```

也可在发布页下载由 GitHub Actions 自动构建的 `sparkdata-studio-windows-x86_64.zip` 独立压缩包，解压后直接运行 `sparkdata-studio.exe` 即可自动打开 `http://127.0.0.1:8787/`。

如需本地批处理构建与启动：

1. 安装 Rust 1.88+、Flutter 3.24+（开启 Web）与 Python 3.10+；
2. 双击 `build.cmd` 构建，或运行 `start-web.cmd` 启动本地 Web 工作台；
3. 默认采用内嵌 SQLite FTS5 轻量记忆，无需额外配置 ONNX Runtime 或下载外部模型。
