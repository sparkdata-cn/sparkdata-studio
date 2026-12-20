# SparkData Studio

> 面向中国 A 股与场内 ETF 的开源、本地优先（Local-First）个人 AI 量化投研、交易宪法与策略沙箱工作台，支持 [SparkData](https://spark-data.cn) 结构化数据底座与本地 BYOD 自有行情。

[English README](./README.md) · [QMT/Ptrade 联调核对清单](./docs/qmt-ptrade-checklist.md) · [社区配方投稿指南](./docs/COMMUNITY_CARDS.md) · [贡献指南](./CONTRIBUTING.md) · [安全策略](./SECURITY.md) · [SparkData 官网](https://spark-data.cn) · [在线 API 文档](https://spark-data.cn/api-reference) · [Python SDK 与示例仓](https://github.com/sparkdata-cn/sparkdata-examples)

## 界面预览（深空蓝默认主题 · 支持切换暖纸浅）

| 总览 · 模拟资产、运行策略神经网络态与股票池 | 数据采集 · 8 大数据模块与本地 BYOD 挂载 |
| :---: | :---: |
| ![总览（深空蓝）](./docs/images/overview-dark.png) | ![数据采集（深空蓝）](./docs/images/data-hub-dark.png) |
| **投资研究 · AI 工位协同与个股客观体检** | **策略工坊 · 红蓝对抗工位与多方式打造策略** |
| ![投资研究（深空蓝）](./docs/images/research-dark.png) | ![策略工坊（深空蓝）](./docs/images/ai-lab-dark.png) |
| **策略工坊 · 6 道防坑过关检查与回测成绩单** | **运行中心 · 我的交易策略库与启动前数据检验** |
| ![策略工坊过关检查（深空蓝）](./docs/images/ai-lab-arena-dark.png) | ![运行中心与策略库（深空蓝）](./docs/images/strategy-library-dark.png) |

## 核心特性

SparkData Studio 将 **单二进制 Rust 本地撮合引擎**、**零黑框原生桌面独立窗体**（Windows / macOS 随窗即开即停）与 **隔离 UTF-8 Python 策略沙箱**（`python -I -X utf8`）融为一体，全链路运行于个人本机：

- **原生桌面独立窗体 & 单二进制零外置目录**：编译期将 Flutter Web 资源内嵌进单一可执行文件；Windows 与 macOS 双击直接开启原生独立桌面窗口，关闭窗口即同步安全退出后台进程（防止后台误跑消耗 API 额度）；Linux 或传入 `--browser` 时自动在本地浏览器打开 `http://127.0.0.1:8787`。
- **📜 我的个人交易宪法与风控中心（一等公民硬约束）**：结构化沉淀防亏红线（总账户最大回撤与单笔止损）、单票仓位上限、8 项避雷开关（ST / 北交所 / 次新股等排除）与自定义禁买黑名单；全自动编译注入所有 AI 提示词（真替换 `{{交易宪法}}` / `{{风控红线}}` / `{{市场规则}}`），并在回测、模拟盘调仓与终端导出脚手架中作为硬护栏生效。
- **🧩 岗位人格解耦、红蓝 2 轮打回内审与投研真并发协同**：模型卡（算力）与工位卡（性格风格与大白话专属交代）独立持久化，换模型或重置模型卡不丢岗位调教，专属交代仅存本机 SQLite 且绝不随 `.sdcard.json` 策略卡外泄；内置三明治分层提示词编译引擎锁定安全白名单、无未来函数与交易宪法底线。策略工坊支持「0ms 本地 AST 预检 + 最多 2 轮红蓝打回返工 + 分级熔断」，投资研究支持单工位直出短路与多工位双级并发信号量分诊（真实「工位 + 模型」署名）。
- **诚实三层数据梯度 + 本地 BYOD（`CSV / Parquet`）开放兼容**：
  - **免 Key 公开预览**：开箱直连 11 只 A 股公开白名单近期日线（约 60 根交易日 K 线，因样本跨度较短最高封顶 `B` 级体验卡）并浏览现网 **8 大模块 / 197 个在售接口**目录；
  - **官网账号一键 OAuth 登录（推荐）或手动 API Key + 按需订阅无缝续跑**：在顶栏或设置页点击「登录 SparkData」，通过系统默认浏览器完成 RFC 8628 设备授权（`client_id=sparkdata-studio`，仅申请只读 `market-data:read`），无需手动复制密钥即可登录免费账号解锁 **`basic` 基础行情模块**（全市场 A 股显式复权长周期历史日线，`20 req/min`、单批 `20` 标的，满足 `≥ 180` 根日线三段盲测门槛）；触发未开通的其余 7 大模块或额度上限时，弹窗一键在系统浏览器直达预选模块订阅页（[spark-data.cn/plans](https://spark-data.cn/plans)），完成订阅切回 Studio 即可自动刷新权限并原地继续原操作，无需重启或重新登录（设置页与 `.env` 同样完整保留手动 `SPARKDATA_API_KEY` 配置方式）；
  - **本地自有行情挂载（BYOD）**：支持在「数据采集」直接挂载或导入本机离线 `CSV / Parquet` 日线文件，零云端账号绑定亦可跑通完整策略沙箱与交易宪法闭环。
- **按「证据强度」授勋的 6 阶认证 & 全链路内环执行加固（`v0.23.0`）**：
  - **A 股与场内 ETF 规则单一事实源（`ashare_rules` + `rust_decimal`）**：`i-1` 收盘出信号、`i` 开盘成交，完整覆盖主板 `10%`、主板 ST/*ST `5%`、创业板 `300/301` / 科创板 `688/689` 与双创/科创/创业板 ETF（`588/589` 及指定双创 ETF）`20%`、北交所 `30%` 涨跌停，全代码段场内 ETF（`51/56/58/15/16`）免征卖出印花税；多标回测采用“公共窗口日期并集 + 停牌前值延续（LOCF）”且统一含买费成本价、扣费净盈亏胜率与 `244` 交易日年化基数；
  - **统一风控编译引擎 & 模拟盘/盘后孵化全链路闭环**：将风控档位、`g1..g6` 六道硬护栏（含 PIT 财报公告窗口静默、单日损停机、换手摩擦预算）、高波降仓与零 `eval` 白名单 DIY 封顶防线统一编译进回测与本机模拟盘；模拟盘持久化历史峰值净值驱动真实 L1/L2/L3 熔断，自动按需注入 PIT 财务/估值因子，实装卖出停牌与跌停封死锁仓、双边滑点、同日幂等、北京时间 `UTC+8` 账本时钟、策略级独立子账本归因、逐成分股 30 日孵化撮合以及 15:15 自动盘后结算（含开机错峰补算与脱敏 Webhook 调仓摘要）；
  - **60/20/20 冻结盲测 + 服务端 `strategy_trial_ledger` 试验账本**：长周期回测严格隔离训练段（60%）、验证段（20%）与冻结盲测段（20%），服务端自动累计每个标的/周期的真实尝试次数并施加 DSR 多重检验惩罚，杜绝靠反复刷分虚高评级；
  - **零静默替身铁律**：未安装 Python、沙箱运行异常或缺少真实行情时一律**如实分类阻断报错**；离线合成数据禁止铸卡，模拟盘调仓与 30 日盘后孵化 100% 强制执行策略自身 Python 沙箱信号。
- **🧾 交割单双模体检反哺交易宪法 & 三级合规出口**：
  - 离线导入券商交割单 CSV（与示例演示严格物理隔离），自动按场景切换 **冷启动独立 FIFO 行为体检**（无模拟盘历史也能核算已闭环胜率、盈亏比、扣费净盈亏、短炒高频与重度扛单）或 **严 `[0, +3]` 自然日影子盘对账**（诊断计划外买入 / 追高滑点 / 提前下车 / 信号漏单），一键生成并采纳 **宪法修订建议**；
  - **Studio 应用本体绝不托管券商密码、绝不内置实盘交易通道或直连券商下单**；提供 **L1 本机 Webhook 盘后摘要**、**L2 本机真实信号模拟账本** 与 **L3 供用户在本人持牌终端（QMT/miniQMT 与 Ptrade）本地审阅运行的风控脚手架**——全面支持单标、可执行多标 `generate_weights` 以及 `1..=12` 套策略**联合单脚本防冲突导出**，默认锁定 `REQUIRE_MANUAL_CONFIRM = True`，并内置本地临时目录 JSON 持久化峰值与日内笔数（受限终端自动降级内存态）、低流动性/涨跌停不追高过滤、`MAX_SINGLE_ORDER_YUAN` / `MAX_DAILY_ORDERS` 限额、`BAN_ST` / `BLACKLIST_SYMBOLS` 阻断与 L1–L3 差异化回撤熔断阀。

## 快速开始

### 方式一：下载预编译单二进制包（推荐 · 免编译）

前往 [**GitHub Releases**](https://github.com/sparkdata-cn/sparkdata-studio/releases/latest) 下载对应平台独立压缩包（约 25～28 MB，已内嵌完整工作台前端）：

- **Windows (`x86_64`)**：`sparkdata-studio-windows-x86_64.zip` — 解压后直接双击 `sparkdata-studio.exe`（启动零黑框原生桌面窗口）
- **macOS (`arm64`)**：`sparkdata-studio-macos-arm64.tar.gz` — 解压后运行 `./sparkdata-studio`（启动原生桌面窗口）
- **Linux (`x86_64`)**：`sparkdata-studio-linux-x86_64.tar.gz` — 解压后运行 `./sparkdata-studio`（打开本地浏览器访问 `http://127.0.0.1:8787`）

> 如需无界面后台运行，请使用 `sparkdata-studio serve --bind 127.0.0.1:8787 --no-browser` 或设置 `SPARKDATA_NO_BROWSER=1`。执行自定义 Python 策略需本机安装 `Python 3.10+` 并加入 `PATH`（内置 `-I -X utf8` 二进制管道，完整兼容简体中文 Windows `GBK` 环境）。

### 方式二：Docker Compose 一键运行

```bash
cp .env.example .env
docker compose up -d
```

浏览器访问 **http://127.0.0.1:8787/** 即可。

### 方式三：从源码构建单二进制

环境要求：Rust（`1.88+`）、Flutter SDK（`3.24+`，启用 Web）、Python `3.10+`。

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

## 本地安全与隔离边界

- **仅限回环监听 + 进程级会话令牌（`X-Studio-Session`）**：严格绑定 `127.0.0.1`，叠加 `Host`、`Origin`、`Sec-Fetch-Site` 与每次启动随机生成的 256-bit 内存会话令牌，阻断本机其他非授权后台进程调用写接口、模型计费接口或停机接口。
- **诚实的平台分级凭据保护**：**Windows** 下 API Key 与 Webhook 地址经系统原生 **DPAPI（`CryptProtectData`）** 绑定当前 Windows 账户加密落盘；**macOS / Linux / 容器**下以用户限权文件（`0o600`）隔离存储，均排除于 SQLite 备份与 `.sdcard.json` 导出包之外。
- **零密钥 UTF-8 策略沙箱**：`python -I -X utf8` 隔离进程执行前经双层静态 AST 白名单审查，清空全部敏感环境变量，仅暴露只读标准库代理并施加 512MB 内存上限与 15 秒硬超时强杀（详见 [SECURITY.md](./SECURITY.md)）。

## 文档索引

| 资源 | 说明 |
|---|---|
| [系统架构与安全边界](docs/architecture.md) | 双层本地架构、三层数据权益梯度、DPAPI/`0o600` 与会话鉴权边界 |
| [数据能力、A 股规则与 BYOD 规范](docs/sparkdata-capabilities.md) | 8 大模块说明、全板块涨跌停/ETF 税费规则、复权与 PIT 口径、本地 CSV/Parquet 规范 |
| [QMT / Ptrade 本地联调核对清单](docs/qmt-ptrade-checklist.md) | L3 合规导出脚本的 4 道安全护栏与持牌终端模拟/实盘 5 步核对流程 |
| [模型预设、环境变量与凭据保护](docs/settings.md) | 1～8 个大模型热插拔、三态连通测试、Webhook 通知与防网盘同步建议 |
| [社区配方投稿指南](docs/COMMUNITY_CARDS.md) | `.sdcard.json` 零泄露脱敏导出与开源研究配方共享契约 |
| [本地研发与门禁指南](docs/development.md) | 前后端本地构建、双平台单测与 `check-sanitization.py` 门禁 |
| [SparkData 官网](https://spark-data.cn) / [sparkdata-examples](https://github.com/sparkdata-cn/sparkdata-examples) | 在线数据目录、`/llms.txt` 机器契约与官方零依赖 Python SDK（`sparkdata 0.3.0`）示例 |

## 免责声明

SparkData Studio 仅作为个人量化投研、策略回测与公开市场数据分析的开源工具提供。软件展示的所有行情、财务指标、回测表现、量化研究配方卡、AI 生成内容及推送摘要均仅作技术研究参考，不构成任何投资建议、证券推荐或自动化实盘下单指令。历史回测结果不代表未来收益；若用户自行将导出脚手架部署至持牌券商合规终端（如 QMT / Ptrade），须自行遵守交易所程序化交易报告与投资者适当性规定并独立承担全部风险。

## 开源协议

本项目采用 [Apache License 2.0](./LICENSE) 开源许可协议。
