# 系统架构与安全边界（Architecture）

SparkData Studio 采用**本地优先（Local-First）单机双层架构**，全部私有资产与本地状态仅保存在你的电脑上，不经第三方中转服务器。

## 1. 整体架构

```text
+-----------------------------------------------------------------------+
|  Flutter Web UI (9 页工作台，浏览器访问 http://127.0.0.1:8787/)          |
|  总控台｜数据枢纽｜AI 策略研究室｜策略资产库｜风控中心｜执行账本｜社区｜投研｜设置 |
+-----------------------------------+-----------------------------------+
                                    | 同源 HTTP JSON (CSRF / Origin 保护)
+-----------------------------------v-----------------------------------+
|  Rust 本地服务引擎 (`sparkdata-studio`, Axum + Tokio + SQLite)         |
|  - Studio v2 核心接口 (`studio_api/{mod,symbols_data,lab,library_community,ledger_risk}`) |
|  - 确定性 A 股/ETF 撮合回测与多标的轮动引擎 (`studio_backtest`, Decimal)   |
|  - 隔离 Python AST 策略沙箱与无未来函数差分校验 (`studio_sandbox`)         |
|  - SQLite FTS5 零下载本地失败记忆与 15:15 盘后孵化调度器 (`studio_scheduler`) |
|  - 本机 0o600 加密凭据网关与通用 Webhook 推送 (`studio_llm` / `webhook`)   |
+-----------------+----------------------------------+------------------+
                  | HTTPS (仅传必要查询与脱敏上下文)  | HTTPS / Localhost
                  v                                  v
       SparkData Open API                 用户自选 1~8 个 OpenAI/Gemini/Ollama 网关
      (https://spark-data.cn)          (支持热插拔增删、异构互审与一键恢复默认)
```

## 2. 免 Key 公开预览与鉴权双态

- **公开预览模式（`public_preview`）**：当本机未配置 `SPARKDATA_API_KEY` 时，首页与数据网关自动切换到免 Key 公共通道：
  - `GET /v1/public/instruments` 与 `GET /v1/public/klines/daily`（带内存 `ETag` / `If-None-Match` 弱校验与 `304 Not Modified` 缓存复算）；
  - `GET /v1/catalog/modules` 与 `GET /v1/catalog/operations?sale_status=on_sale`，实时展示 SparkData 全站开放的 **8 大模块 / 197 个在售操作**。
- **全市场鉴权模式（`authenticated`）**：在「设置」页或 `.env` 中填入免费领取的 `SPARKDATA_API_KEY` 后，无缝解锁全市场 A 股实时报价、复权历史 K 线、财务报表、申万行业、概念资金流与全部 197 项只读数据查询。

## 3. 安全边界（Security-by-Default）

1. **仅限本机回环监听**：默认绑定 `127.0.0.1:8787`，仅允许本机回环地址访问；服务端强制校验 `Origin` / `Host` / `Sec-Fetch-Site`，阻断跨站请求伪造（CSRF）。
2. **凭据最小权限与隔离**：
   - API Key 与 Webhook URL 均独立落盘于本机配置目录，Unix 下强制 `0o600` 文件权限，前端接口只回传脱敏预览（如前 4 后 4 掩码或域名截断）；
   - Webhook 凭据（`webhook-private.json`）明确排除于 SQLite 备份与导出的压缩包之外；
   - 设置页向前端返回的本机目录路径已自动脱敏（隐藏系统用户名，仅显示 `~/...` 相对前缀）。
3. **Agent 读盘密钥脱敏护栏**：
   - `sparkdata-harness` 对用户输入、错误日志与 `read_tool` 文件读取结果自动执行正则与模式检测，拦截疑似 `sk-`、`spk_`、`ghp_`、`github_pat_`、`LTAI`、`AKIA`、私钥 PEM 头及 `Bearer` Token，防止误送外部大模型。
4. **只读数据工具与确定性校验**：
   - AI Agent 仅能调用显式声明的只读工具（`preview_public_daily_bars`、`get_latest_quotes`、`get_market_bars`、`search_data_catalog`、`describe_operation`、`get_index_constituents`、`get_stock_industry`、`query_operation` 等）；
   - 任何写入盯盘规则或后台研究的操作均需经过用户显式确认；严禁执行外部 Shell 或实盘下单。
5. **本地零下载记忆（SQLite FTS5）**：
   - 默认 `SPARKDATA_MEMORY_MODE=fts5` 直接使用内嵌 SQLite FTS5 分词检索，无需下载外部 ONNX/向量模型文件，所有记忆数据仅留在本地数据库。
6. **Python 隔离沙箱硬边界**：
   - 策略代码运行于独立 `python -I` 子进程，强制清空敏感环境变量（`env_clear()`），执行 AST 白名单审计（阻断文件 I/O、网络外联、反射魔术属性及超大幂次/容器倍增 DoS），在 POSIX 下额外施加 `RLIMIT_CPU=12s`、`RLIMIT_AS=512MB`、`RLIMIT_FSIZE=0` 及 256 层递归深度硬限制，并在末尾 10 根 K 线执行因果截断复算严查未来函数。

## 4. 代码模块边界（Studio v2 核心 vs CLI 辅助模块）

为便于开源社区快速阅读与协作贡献，本仓前后端核心模块划分如下：

### 后端 Rust 核心（`crates/app/src/`）
- **Studio v2 核心业务路由（`studio_api/` 领域子模块）**：
  - `studio_api/mod.rs`：工作台种子初始化、Bootstrap 快照、全站 `/api/v2/*` 路由装配与集成单测
  - `studio_api/symbols_data.rs`：全局交易标的池搜股/管理、数据枢纽 8 模块同步与严格 `< bar.date` 因果 PIT 因子对齐
  - `studio_api/lab.rs`：AI 策略演化、单标/多标的沙箱回测、原料消融 A/B、手搓鉴卡与后端持久化有界研发任务引擎
  - `studio_api/library_community.rs`：策略资产库状态机、30 日盘后自动孵化、`.sdcard` 脱敏导入导出、双卡基因融合与开源社区卡牌库
  - `studio_api/ledger_risk.rs`：风控中心档位与 DIY 防线、影子盘仿真账本、券商交割单 CSV 偏差复盘、QMT/Ptrade 模板导出、投研专家团与 1~8 个 AI 模型网关热插拔管理
- **量化与安全底座**：`studio_backtest.rs`（`rust_decimal` 确定性撮合 / DSR / SSS 公平性 / 真实相关性矩阵）、`studio_sandbox.rs`（AST + 512MB 隔离沙箱）、`studio_llm.rs`（多模型网关与行级 Diff）、`studio_models.rs`、`studio_community.rs`、`studio_export.rs`、`studio_scheduler.rs`、`embedded_web.rs`。
- **CLI 与离线分析辅助模块**：`workflows.rs`、`review_studio.rs`、`research_engine.rs`、`screening.rs`、`board_watch.rs`、`board_review.rs`、`limit_up.rs`、`watch.rs`、`agent_*.rs` 等，服务于 `sparkdata-studio` 命令行离线复盘与单步探针子命令，与 Studio v2 Web 工作台保持接口边界清晰隔离。

### 前端 Flutter 核心（`apps/flutter/lib/`）
- **AI 策略研究室模块化结构**：`pages/ai_lab_page.dart`（4 步导流壳层与共创主控）、`pages/ai_lab/ai_lab_workshops.dart`（手搓卡牌 / 多标的轮动 / 消融 A/B）、`pages/ai_lab/ai_lab_arena.dart`（蛇形双向折行策略闯关赛道与流光画笔）、`pages/ai_lab/ai_lab_dialogs.dart`（4 槽乐高工坊与弹窗）。
- **其余功能区**：`overview_page.dart`、`data_hub_page.dart`、`strategy_library_page.dart`、`community_cards_page.dart`、`risk_center_page.dart`、`execution_ledger_page.dart`、`research_dept_page.dart`、`settings_page.dart` 与统一状态中心 `state/studio_store.dart`。
