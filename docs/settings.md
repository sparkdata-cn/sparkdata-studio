# 模型预设、环境变量与本机凭据保护指南（Settings）

SparkData Studio 支持在工作台「⚙ 模型与数据源设置」页或本机 `.env` / 环境变量中完成全部配置。

## 1. 环境变量一览（`.env.example`）

| 环境变量 | 说明 | 默认值 |
|---|---|---|
| `SPARKDATA_BASE_URL` | SparkData 数据服务地址（固定官方 HTTPS 域名） | `https://spark-data.cn` |
| `SPARKDATA_API_KEY` | SparkData API Key（留空即进入免 Key 公开预览） | 空 |
| `LLM_BASE_URL` | 默认 OpenAI 兼容大模型接口地址 | `https://api.deepseek.com/v1` |
| `LLM_API_KEY` | 默认大模型 API Key（使用本地 Ollama 时可留空） | 空 |
| `LLM_MODEL` | 默认模型标识 | `deepseek-chat` |
| `SPARKDATA_MEMORY_MODE` | 本机记忆引擎：`fts5`（零下载默认）或 `vector` | `fts5` |
| `SPARKDATA_NO_BROWSER` | 设为 `1` 时以无界面后台服务模式运行（供测试或容器使用） | 空 |
| `SPARKDATA_STUDIO_HOME` | 本地数据与配置根目录 | `~/.sparkdata-studio` |

> 系统同时兼容 `SPARKDATA_API_KEY_FILE` 与 `LLM_API_KEY_FILE` 读取本机只读密钥文件。

## 2. AI 模型热插拔网关与三态真实连通测试

- 在「⚙ 模型与数据源设置 → AI 模型热插拔网关」中支持自由增删 **1～8 个** OpenAI 兼容或本机 **Ollama** 模型卡片，并支持一键恢复默认；
- 每张模型卡严格持久化三态连通测试结果：**🟡 未经测试**、**🟢 测试通过（记录真实实测延迟与时间）**、**🔴 测试未通过（含未配 Key / 鉴权失败 / 超时）**，并与「个股深度投研」专家团及「AI 策略工坊」实时拉齐。

## 3. L1 本机盘后 Webhook 通知配置

可在设置页配置工作日 `15:15`（北京时间）盘后孵化统计摘要推送通道（支持 **飞书 / 钉钉 / 企业微信 / 自定义 HTTPS Webhook**）：
- 仅允许 `HTTPS`（或本机 `127.0.0.1 / localhost` 调试地址），不跟随重定向，绝不向外部发送任何持仓密码或 API Key；
- 支持一键「发送测试消息」实时核验连通性。

## 4. 平台分级凭据保护与防网盘同步提醒

- **Windows 平台**：通过系统原生 **DPAPI（`CryptProtectData`）** 将保存的 `SPARKDATA_API_KEY`、各模型网关 Key 与 Webhook 地址绑定当前 Windows 登录用户加密落盘（`dpapi:v1:...`）；
- **macOS / Linux / Docker 环境**：以本机用户专属权限（文件 `0o600`、目录 `0o700`）隔离保存在 `config/` 目录下（独立于 SQLite 数据库备份与 `.sdcard.json` 策略卡导出包之外）；
- **防网盘同步建议**：请勿将 `~/.sparkdata-studio` 目录纳入 OneDrive、iCloud 或第三方公有云盘自动同步范围；如需自定义本地非同步磁盘路径，可设置环境变量 `SPARKDATA_STUDIO_HOME=D:\SparkDataStudioData`。
