# SparkData Studio

> 面向中国 A 股与 ETF 的开源、本地优先（Local-First）个人 AI 量化投研与策略沙箱工作台，由 [SparkData](https://spark-data.cn) 开放数据底座驱动。

[English README](./README.md) · [社区卡牌库投稿指南](./docs/COMMUNITY_CARDS.md) · [贡献指南](./CONTRIBUTING.md) · [安全策略](./SECURITY.md) · [SparkData 官网](https://spark-data.cn) · [在线 API 文档](https://spark-data.cn/api-reference) · [Python SDK 与示例仓](https://github.com/sparkdata-cn/sparkdata-examples)

## 界面预览（暖纸浅 × 深空蓝双主题）

| 数据枢纽 · 3D 咬合齿轮与 8 大 SparkData 原料卡 | AI 策略研究室 · 多模型协作与乐高共创工坊 |
| :---: | :---: |
| ![数据枢纽（暖纸浅）](./docs/images/data-hub-light.png) | ![AI 策略研究室（深空蓝）](./docs/images/ai-lab-dark.png) |
| **策略资产库 · 5:7 SSS 全息典藏卡与档案台** | **AI 策略研究室 · 蛇形双向闯关闸门与沙箱实测** |
| ![策略资产库 SSS 典藏卡（暖纸浅）](./docs/images/strategy-sss-light.png) | ![AI 策略蛇形闯关闸门（深空蓝）](./docs/images/ai-lab-arena-dark.png) |
| **总控台 · 市场状态与全局交易标的池** | **投研部 · 多专家客观体检与趋势结构** |
| ![总控台（暖纸浅）](./docs/images/overview-light.png) | ![投研部（深空蓝）](./docs/images/research-dark.png) |

## 核心特性

SparkData Studio 将 **单二进制 Rust 本地撮合与服务引擎**、**编译期内嵌的 Flutter Web 桌面工作台** 与 **隔离 Python 策略代码沙箱** 融为一体，全链路运行于用户本机：

- **零外置目录单二进制启动**：通过 `crates/app/build.rs` 在编译期将 Flutter Web 静态产物直接内嵌进 `sparkdata-studio` 单可执行文件中；无需配置 `APP_WEB_ROOT`，双击或命令行直接运行即监听 `127.0.0.1:8787` 并自动拉起本机默认浏览器。
- **零 Key 免登体验 + 8 大数据原料卡与真实 PIT 因子注入**：首次启动即可浏览免 Key 公开行情与实时同步的 **8 大模块 / 197 接口**目录；填入自有 `SPARKDATA_API_KEY` 后，自动经本地 SQLite WAL 缓存拉取并按公告披露日严格因果对齐注入个股估值（`pe_ttm`、`pb`）与财务 PIT（`roe_pit`、`rev_yoy_pit`）因子，零重复扣费。
- **AI 策略研究室（四大研发工坊 + 后台持久化有界研发）**：
  - **积木共创 & 自由 Prompt DNA**：内置 5 大流派原型与多模型有界研发闯关（设置页支持 1～8 个 AI 模型网关热插拔增删与一键恢复默认，内置 DeepSeek、通义千问、Gemini 及本机零 Key **Ollama**），后台任务持久化至 SQLite `studio_bounded_jobs` 表（切页/刷新自动恢复，支持中止）；支持蛇形双向 3～10 闸门考场（含「大门敞开」跳过、SSS 级公平性封顶、自定义区间/熊市/高波压测与日内 60m/30m 日线衍生仿真）。
  - **🛠 手搓卡牌工坊**：支持手工编写或上传本地 `.py` 策略（可选自有模型契约转译），本机离线执行 AST 白名单安审 + `bars[:-10]` 无未来函数差分检测，客观定级并铸造专属策略卡。
  - **🌐 多标的 ETF / 股票横截面轮动**：自由勾选或全市场检索 2～30 只标的自动按公共交易日交集对齐，运行 `def generate_weights(universe_bars, params)`，基于 `rust_decimal` 统一资金池执行先卖后买整手撮合、ETF 免印花税与双边滑点精算，直观对照等权持有基准与各标的收益贡献。
  - **⚗ 原料消融 A/B 对比**：在同一回测沙箱中真实对比“纯基础行情”与“叠加财务/估值/资金模块”的样本外差异，正负增益如实披露、绝不伪造。
- **🌐 社区卡牌库（开源研究配方共享）**：内置 10 张通过实机 AST 与无未来函数检验的 Apache-2.0 精选策略配方，实时标注本地 SparkData 模块就绪度；一键导入本机策略资产库时强制重跑 AST 安审与外部源码安全复核并锁定 `READY / 0% 配额 / 0 日孵化` 初始态。
- **15:15 盘后自动孵化调度器 & 🧾 券商交割单 CSV 离线偏差复盘**：内置中国北京时间工作日（`15:15–15:45 UTC+8`）幂等调度任务，按真实新收盘交易日推进运行中策略的 30 日盘后影子孵化，并可在设置页配置本机 `0o600` Webhook 自动向**飞书 / 钉钉 / 企业微信 / 自定义 Webhook** 推送纯统计日报摘要；交易执行与账本内置纯离线券商交割单 `.csv` 文件上传/粘贴对账，精确核算逐笔滑点 bps、费用偏差与漏单归因。
- **实盘物理隔离与三级合规出口**：工作台右下侧直观呈现物理隔离拓扑与安全锁弹窗；全栈绝不托管券商密码、绝不直连实盘下单，仅提供 **L1 盘后信号摘要**、**L2 本机 30 日影子盘仿真账本** 与 **L3 焊死 RiskGuard 熔断阀的 QMT / Ptrade / 标准 JSON 导出模板**。

## 快速开始

### 方式一：直接下载预编译单二进制包（推荐 · 免编译零门槛）

无需安装 Rust 或 Flutter 开发环境，直接前往 [**GitHub Releases**](https://github.com/sparkdata-cn/sparkdata-studio/releases/latest) 下载对应平台独立压缩包（约 25 MB，已内置完整 Flutter Web 工作台）：

- **Windows (`x86_64`)**：`sparkdata-studio-windows-x86_64.zip` — 解压后直接双击 `sparkdata-studio.exe`
- **macOS (`arm64`)**：`sparkdata-studio-macos-arm64.tar.gz` — 解压后执行 `./sparkdata-studio`
- **Linux (`x86_64`)**：`sparkdata-studio-linux-x86_64.tar.gz` — 解压后执行 `./sparkdata-studio`

> 无参数直接运行 `sparkdata-studio` 即仅监听本机回环 `http://127.0.0.1:8787` 并自动打开默认浏览器；如需静默后台启动，请使用 `sparkdata-studio serve --bind 127.0.0.1:8787 --no-browser` 或设置 `SPARKDATA_NO_BROWSER=1`。如需运行自定义 Python 策略代码，本机建议具备 `Python 3.10+`。

### 方式二：Docker Compose 一键运行

```bash
cp .env.example .env
# 可选：在 .env 中填入 SPARKDATA_API_KEY 与模型 Key；留空亦可直接进入公开预览模式
docker compose up -d
```

打开浏览器访问 **http://127.0.0.1:8787/** 即可使用。

### 方式三：从源码构建单二进制 / 开发者模式

环境准备：Rust（`1.88+`）、Flutter SDK（`3.24+`，开启 Web）、Python `3.10+`。

**Windows（PowerShell）：**

```powershell
powershell -ExecutionPolicy Bypass -File scripts/package-single-binary.ps1
.\dist\sparkdata-studio-windows-x64\sparkdata-studio.exe
```

**Linux / macOS：**

```bash
bash scripts/package-single-binary.sh
./dist/sparkdata-studio-*/sparkdata-studio
```

日常开发热调试可执行 `sh scripts/dev.sh`（Linux / macOS）或 `powershell -ExecutionPolicy Bypass -File scripts/dev.ps1`（Windows）。

## 本地安全与隔离边界

- **仅限回环监听与防跨站护栏**：默认仅绑定 `127.0.0.1`，严格校验 `Host`、`Origin` 与 `Sec-Fetch-Site`。
- **零密钥策略沙箱**：Python 策略子进程执行前先经双层静态 AST 白名单校验，运行期通过只读代理命名空间隔离标准库模块、剥离全部敏感环境变量、施加 OS 内存/并发限制与 15 秒强杀超时（应用层纵深防御边界详见 [SECURITY.md](./SECURITY.md)）。
- **本机加密隔离存储**：API Key 与 Webhook 地址均以受限权限（`0o600`）独立保存，不写入 `.sdcard.json` 导出包、不向大模型透传。

## 生态协同与文档索引

| 资源 | 说明 |
|---|---|
| [SparkData 官网](https://spark-data.cn) | 开放市场数据平台、套餐定价、API 控制台与 `/llms.txt` 机器契约 |
| [sparkdata-examples](https://github.com/sparkdata-cn/sparkdata-examples) | Python SDK（`pip install sparkdata`）、DuckDB 落盘示例与 Agent Skill |
| [系统架构与本地安全边界](docs/architecture.md) | 本地存储、网络边界与隔离架构说明 |
| [本地研发与门禁指南](docs/development.md) | 前后端构建、单测与脱敏门禁说明 |
| [SparkData 数据能力与市场数据口径](docs/sparkdata-capabilities.md) | 复权口径、交易日历与 8 大数据模块规范 |
| [模型预设与 Webhook 配置](docs/settings.md) | 主流大模型网关热插拔（1～8 个）、环境变量与本机 Webhook 说明 |
| [社区卡牌库投稿指南](docs/COMMUNITY_CARDS.md) | `.sdcard.json` 脱敏导出与 PR 开源贡献规范 |
| [贡献指南](CONTRIBUTING.md) / [安全策略](SECURITY.md) | 本地门禁要求、社区安全边界与漏洞私密上报通道 |

## 免责声明

SparkData Studio 仅作为个人量化投研、策略回测与公开市场数据分析工具提供。软件展示的所有行情、财务指标、回测表现、AI 生成内容及推送摘要均仅作技术研究与参考，不构成任何投资建议、证券推荐或自动化实盘下单指令。历史回测结果不代表未来收益；若用户自行将导出模板部署至持牌券商合规终端（如 QMT / Ptrade），须自行遵守交易所程序化交易报告与投资者适当性管理规定并独立承担全部交易风险。

## 开源协议

本项目采用 [Apache License 2.0](./LICENSE) 开源许可协议。
