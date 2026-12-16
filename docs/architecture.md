# 系统架构与安全边界（Architecture）

SparkData Studio 采用**本地优先（Local-First）单机双层架构**，全部私有资产、个人交易宪法与本地回测/复盘状态仅保存在用户本机，不经第三方中转服务器。

## 1. 整体架构

```text
+-------------------------------------------------------------------------+
|  原生桌面 WebView 独立窗体 (Windows / macOS) 或本机浏览器 (127.0.0.1:8787) |
|  ① 投研与数据：总控台｜个股深度投研｜数据枢纽 (含 BYOD 本地 CSV/Parquet)    |
|  ② 策略与验证：AI 策略工坊｜策略资产库｜社区配方库                          |
|  ③ 宪法与复盘：交易宪法与风控｜影子账本与复盘                              |
|  ④ 系统配置：  模型与数据源设置                                           |
+------------------------------------+------------------------------------+
                                     | 同源 HTTP JSON (Host/Origin/Sec-Fetch-Site + X-Studio-Session)
+------------------------------------v------------------------------------+
|  Rust 本地服务引擎 (`sparkdata-studio`, Axum + Tokio + SQLite WAL)        |
|  - Studio v2 领域接口 (`studio_api/*`: 宪法、工坊、资产库、影子账本、对账)  |
|  - 确定性 A 股/ETF 市场规则与撮合引擎 (`ashare_rules` + `studio_backtest`)  |
|  - 60/20/20 冻结盲测 + 服务端累计 `strategy_trial_ledger` 证据强度评级      |
|  - 隔离 Python `-I -X utf8` AST 策略沙箱与无未来函数差分校验 (`studio_sandbox`)|
|  - 本机凭据保险库 (`secret_vault`: Windows DPAPI 加密 / Unix 0o600 隔离)    |
+------------------+-----------------------------------+------------------+
                   | HTTPS (只读市场数据查询)            | HTTPS / Localhost
                   v                                   v
        SparkData Open API / 本地 BYOD         用户自选 1~8 个 OpenAI 兼容 / Ollama 网关
       (https://spark-data.cn 或离线 CSV)     (热插拔增删、真实连通测试与宪法上下文强制注入)
```

## 2. 免 Key 公开预览、免费版 API Key、按需模块与本地 BYOD

- **免 Key 公开预览模式（`public_preview`）**：本机未配置 `SPARKDATA_API_KEY` 时，自动走公开免登通道：
  - `GET /v1/public/instruments` 与 `GET /v1/public/klines/daily`：开放 **11 只 A 股白名单标的近期日线（每只约 60 根交易日 K 线）**，支持内存 `ETag` / `If-None-Match` 缓存；因样本跨度较短，免 Key 体验回测最高封顶 `B` 级体验卡；
  - `GET /v1/catalog/modules` 与 `GET /v1/billing/pricing?view=current`，实时展示 SparkData 全站开放的 **8 大模块 / 197 个在售结构化接口**目录与官方模块名称。
- **官网 OAuth 一键登录 / 手动 API Key 与按需订阅续跑（`authenticated`）**：
  - 推荐在顶栏或设置页使用 **SparkData 官网 OAuth 设备授权（RFC 8628）** 在系统默认浏览器完成一键授权（`client_id=sparkdata-studio`、仅只读 `market-data:read`），本机令牌经 `secret_vault` 加密/限权独立保存于 `config/market_auth.json` 并通过单飞刷新锁自动续期；亦完整支持在设置页或 `.env` 手动填入 `SPARKDATA_API_KEY`；
  - 免费账号即解锁 **`basic` 基础行情模块**（全市场 A 股与指数显式复权长周期历史日线、证券基础资料、停复牌与交易日历，账号级 `20 req/min`、单批 `20` 标的），满足 `≥ 180` 根日线的三段盲测与 `A / S` 级评审门槛；
  - 当操作需要其余 7 大付费模块（`financial`、`index_sector`、`capital`、`valuation`、`fund`、`research`、`intraday`）或触发配额/频控上限时，后端返回结构化 `upgrade_prompt`，前端在系统浏览器直达预选订阅页（`https://spark-data.cn/plans?product=module:<code>`），支付完成后切回 Studio 调用 `POST /api/v2/auth/refresh-entitlements` 自动刷新权限、点亮目标模块并原地续跑（实时资费与配额以官网 `GET /v1/billing/pricing?view=current` 为准；同源官方 Python SDK 为 `sparkdata 0.3.0`）。
- **本地自有行情挂载（`local_byod`）**：支持直接挂载或上传本机离线标准 `CSV / Parquet` 日线文件，不绑定云端账号即可在本地完整运行交易宪法、Python 沙箱回测、证据验印与交割单复盘。

## 3. 安全边界（Security-by-Default）

1. **仅限本机回环监听 + 进程会话令牌（`X-Studio-Session`）**：
   - 默认仅绑定 `127.0.0.1:8787`，强制校验 `Host`、`Origin` 与 `Sec-Fetch-Site` 防御跨站请求伪造与 DNS Rebinding；
   - 进程每次启动生成随机 256-bit 内存会话令牌注入工作台首页，所有读写与模型/关机 API 均强制核验 `X-Studio-Session`，阻断本机其他非授权后台进程盲调接口。
2. **诚实的平台分级凭据保护（`secret_vault`）**：
   - **Windows**：通过系统原生 **DPAPI（`CryptProtectData`）** 绑定当前系统登录用户加密 API Key 与 Webhook URL 后落盘（`dpapi:v1:...`），密文拷至其他机器或账户无法解密；
   - **macOS / Linux / 容器**：以当前用户专属限权文件（`0o600`，目录 `0o700`）隔离保存于 SQLite 业务库之外，界面如实标注为「本机限权隔离存储（`0o600`）」，绝不写入 `.sdcard.json` 导出包或数据库备份。
3. **Python 隔离沙箱硬边界（跨平台 UTF-8 一致）**：
   - 策略源码在 `python -I -X utf8` 隔离模式子进程中通过二进制 UTF-8 管道通信（彻底兼容简体中文 Windows 默认 `GBK` 环境），强制清空环境变量（`env_clear()`，零密钥透传）；
   - 执行前经 Rust 词法扫描与 Python AST 白名单双层校验，运行期仅暴露只读纯函数模块代理，施加内存上限（Unix `RLIMIT_AS` 512MB / Windows Job Object 512MB）、递归上限（256 层）与 15 秒硬超时强杀；
   - 任何沙箱未安装、语法报错或运行异常均**显式阻断并如实分类报错**，绝不静默降级回退内置模板。

## 4. 代码模块划分

### 后端 Rust 核心（`crates/app/src/`）
- **Studio v2 业务路由（`studio_api/`）**：工作台种子与 Bootstrap、交易标的池与数据枢纽同步、个人交易宪法（`constitution`）、AI 策略工坊与服务端试验账本（`lab`）、策略资产库与零替身 30 日盘后孵化（`library_community`）、真沙箱信号影子账本（`shadow_ledger`）、交割单四维偏差诊断（`broker_reconcile`）、个股深度投研与多模型网关设置。
- **量化规则与安全底座**：`market_auth.rs`（RFC 8628 设备授权、单飞令牌刷新锁、租户级稳定缓存作用域与结构化升级引导载荷）、`ashare_rules.rs`（全板块涨跌停 / ST / 北交所 / ETF 免印花税 / 244 日统一年化）、`studio_backtest.rs`（`rust_decimal` 开盘撮合 / 60-20-20 冻结盲测 / 滚动 Walk-Forward / 证据强度评级）、`studio_sandbox.rs`（`-I -X utf8` 隔离沙箱）、`studio_export.rs`（QMT / Ptrade 风控委托脚手架编译器）、`byod_data.rs`（本地 CSV/Parquet 适配器）、`secret_vault.rs`（DPAPI / `0o600` 凭据库）、`sparkdata_v1_wire.rs`（底层查询参数单一适配层）、`desktop_window.rs`（原生桌面窗体壳）。

### 前端 Flutter 核心（`apps/flutter/lib/`）
- **工作台壳层与状态**：`widgets/studio_shell.dart`（4 阶段分组导航与 `#/route` Hash 路由）、`state/studio_store.dart`、`api.dart`（自动携带 `X-Studio-Session`）。
- **核心功能页**：`overview_page.dart`、`research_dept_page.dart`（个股深度投研，空态零假数）、`data_hub_page.dart`（含 BYOD 挂载）、`ai_lab_page.dart` + `ai_lab/*`（AI 策略工坊）、`strategy_library_page.dart`（策略证据验印）、`community_cards_page.dart`、`risk_center_page.dart`（交易宪法与风控）、`execution_ledger_page.dart`（影子账本与交割单反哺宪法）、`settings_page.dart`、`widgets/share_card_exporter.dart`（量化研究配方与证据卡）。
