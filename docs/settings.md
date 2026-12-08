# 模型预设、环境变量与 Webhook 配置指南（Settings）

SparkData Studio 支持通过 Web 界面「设置」页或本机 `.env` / 环境变量完成全部配置。

## 1. 环境变量一览（`.env.example`）

| 环境变量 | 说明 | 默认值 |
|---|---|---|
| `SPARKDATA_BASE_URL` | SparkData 数据服务地址 | `https://spark-data.cn` |
| `SPARKDATA_API_KEY` | SparkData API Key（留空即免 Key 公开预览） | 空 |
| `LLM_BASE_URL` | OpenAI 兼容大模型接口地址 | `https://api.deepseek.com/v1` |
| `LLM_API_KEY` | 大模型 API Key（使用本地 Ollama 时可留空） | 空 |
| `LLM_MODEL` | 对话与研究使用的模型名 | `deepseek-chat` |
| `SPARKDATA_MEMORY_MODE` | 本机记忆引擎：`fts5`（零下载默认）或 `vector` | `fts5` |
| `SPARKDATA_BIND` | 本地监听地址（建议始终保持 `127.0.0.1`） | `127.0.0.1:8787` |
| `SPARKDATA_STUDIO_HOME` | 本地数据与配置目录 | `~/.sparkdata-studio` |

> 若偏好通过独立文件注入密钥，系统也向下兼容 `*_API_KEY_FILE` 方式读取本地只读密钥文件。

## 2. AI 模型热插拔网关配置（默认 4 个，支持自由增减 1～8 个与一键恢复默认）

在「⚙ 模型与数据源设置 → AI 模型热插拔网关」中，默认内置 **DeepSeek-R1**、**Gemini 2.5 Pro**、**Qwen-Max** 与 **Ollama 本地免 Key 模型** 4 张卡片；可随时点击「＋ 添加自定义模型」扩展至最多 8 个（如豆包、硅基流动、OpenAI 或自建 OpenAI 兼容端点），单卡支持「删除」（至少保留 1 个），也可随时「↺ 恢复默认」且保留已有匹配密钥。

## 3. 通用 Webhook 信号推送配置（L1 本机 0o600 隔离存储）

在「⚙ 模型与数据源设置 → 多市场规则适配器 & 信号通知 → L1 本机 Webhook 信号推送」中，可配置以下任意通道接收工作日 15:15 盘后孵化战报与信号摘要：

- **飞书（Feishu / Lark）**：创建群自定义机器人，复制 `https://open.feishu.cn/open-apis/bot/v2/hook/...` Webhook 地址；
- **钉钉（DingTalk）**：创建群自定义机器人，复制 `https://oapi.dingtalk.com/robot/send?access_token=...`（如开启自定义关键词安全设置，请添加 `SparkData`）；
- **企业微信（WeCom）**：创建群机器人，复制 `https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=...`；
- **自定义 Webhook（Custom）**：填写任意支持 `POST application/json` 的自建接收地址，负载格式为 `{"source":"sparkdata-studio","title":...,"text":...,"timestamp":...}`。

配置完成后可点击**「发送测试消息」**验证链路，或手动点击**「立即推送盘后摘要」**试发。

## 4. 本地数据安全与 Windows 防网盘提醒

- 本机配置文件、SQLite 数据库与凭据默认存于 `~/.sparkdata-studio/`；
- Webhook 地址单独保存在 `config/webhook-private.json`（Unix 权限 `0o600`），且不会打包进「数据备份」导出文件；
- **Windows 用户特别提醒**：如果系统已开启 OneDrive / 坚果云 / iCloud 自动同步用户目录，请通过环境变量 `SPARKDATA_STUDIO_HOME` 将数据目录指定到非同步本地路径（如 `D:\SparkDataStudioData`），避免本机密钥与私有交易手记被网盘自动同步上云。
