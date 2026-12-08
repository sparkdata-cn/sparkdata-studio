---
name: sparkdata-market-data
description: 查 SparkData 开放市场目录、读取接口契约、执行只读数据查询
version: "2.1"
---

# SparkData 市场数据 · 应用内置适配 2.1

本技能对齐 `https://spark-data.cn/llms.txt` 与 SparkData 官方 `sparkdata-market-data` 只读规范，将所有取数能力封装为应用受限 Rust 工具，优先复用应用已配置或免 Key 公开预览通道；严禁执行外部 Shell、严禁自动申请付费或读取其他应用凭据。

## 核心规则（必须遵守）

1. **免 Key 公开预览与鉴权双态**：
   - 未配置 `SPARKDATA_API_KEY` 时，可直接使用 `preview_public_daily_bars` 拉取免 Key 公开标的日线，或使用 `search_data_catalog` / `describe_operation` 浏览全站开放的 **8 大数据模块 / 197 个在售操作**（动态同步自 `https://spark-data.cn/v1/catalog/*`）。
   - 配置 `SPARKDATA_API_KEY` 后，开放全市场行情、历史 K 线、财务、行业/指数成分与全部在售 `query_operation` 检索。
2. **先核实证券与契约，再取数**：
   - `instrument` / `stock_lookup` 核实标准代码、名称、交易所与资产类别（A 股、ETF、指数严格区分），不得凭记忆猜代码。
   - 调用复杂数据接口前，先通过 `search_data_catalog`（兼容旧名 `sparkdata_catalog`）动态搜索在售目录，再通过 `describe_operation`（兼容旧名 `sparkdata_describe`）读取确切参数与输出，本轮读过契约后方可调用 `query_operation`（兼容旧名 `sparkdata_query`）。
   - 目录可见不代表当前账号已开通该模块权益；返回 `401 / 403 / 429` 或字段错误时按 RFC 9457 `problem+json` 如实提示，不自动升级或申请付费。
3. **关键金融数据口径硬规则**：
   - **显式复权**：历史行情请求须显式保留复权口径（`raw` 不复权 / `forward` 前复权 / `backward` 后复权）；指数与 ETF 默认使用不复权 `raw`。
   - **空值留空**：财务与行情缺失值保持为空，严禁把缺失指标补成 `0`。
   - **申万行业 6 位代码**：申万 SW2021 行业接口传标准 6 位行业代码（如 `480000` 银行、`770000` 美容护理），不混用板块中文名。
   - **日内分时非交易日边界**：非交易日或节假日查询日内分时接口（`AShareTickQuote` / `ConceptIndexTickQuote`）时返回 `HTTP 200` 与空数组 `[]`，属正常无数据边界，不得视为服务故障；请回退至最近交易日重查。
   - **区间与时间格式**：K 线时间区间为 `[start, end)`，金额价格保留十进制字符串，时间保留 RFC 3339 原始口径与请求编号。
4. **安全与权限边界**：
   - 单次只读查询严守分页上限（每页最多 20 行、单批最多 5 只标的、最多 10 页），不自动全市场遍历。
   - 新闻、公告与研报通过标准内容入口读取，尊重权限与摘要边界。
   - 所有输出仅作量化投研与数据分析参考，不构成任何投资建议或交易指令。

## 8 大开放模块导航（动态同步自 `/v1/catalog/modules`）

| 常见投研场景 | 推荐工具 / 优先模块 | 代表操作（先 `describe_operation` 再查） |
|---|---|---|
| 免 Key 体验日线与目录 | `preview_public_daily_bars`、`search_data_catalog` | `/v1/public/instruments`、`/v1/public/klines/daily` |
| 实时报价与 K 线趋势 | `get_latest_quotes`、`get_market_bars` | `AShareLiveQuote`、`StockRangeQuotation`、`IndexDailyQuote` |
| 公司概况与多期财务 | `company_data`、`query_operation`（基本面/财务） | `CompanyBasicInfo`、`FinancialStatement`、`FinancialAnalysis` |
| 估值与同业对比 | `query_operation`（估值/同业） | `ValueAnalysisComparison`、`FinancialRatioComparison` |
| 指数与申万行业成分 | `get_index_constituents`、`get_stock_industry` | `IndexConstituentStocks`、`IndustryConstituentStocks`、`StockBelongIndustry` |
| 行业/概念资金流与景气 | `query_operation`（板块与资金） | `IndustryCapitalFlow`、`ConceptCapitalFlow`、`IndustryDailyQuote` |
| 股东、回购与公司事件 | `query_operation`（治理与事件） | `StockRepurchase`、`BonusStock`、`RestrictedStockLifting` |
| 公告、研报与资讯 | `company_news`、`query_operation`（资讯与预期） | `AShareAnnouncement`、`ConsensusExpectation`、`ResearchReport` |

查询失败时保留错误码与请求编号；数值严格引用原始值或 Rust 程序计算值，不臆测目标价或收益预测。
