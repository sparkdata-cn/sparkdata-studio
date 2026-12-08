# SparkData 数据能力与市场数据口径规范

SparkData Studio 与 [SparkData 开放平台](https://spark-data.cn) 深度协同，所有数据目录与接口定义均在运行时动态同步自现网接口（`https://spark-data.cn/v1/catalog/*`），确保与官网文档和 `/llms.txt` 契约完全一致。

## 1. 8 大开放模块（197 个在售操作）

未配置 API Key 时可免登预览公开标的日线及全部模块目录；配置免费领取的 `SPARKDATA_API_KEY` 后可按账号权益调用全部在售接口：

| 模块 ID | 模块名称 | 在售接口数 | 典型场景 |
|---|---|---:|---|
| `basic` | 基础行情 | 27 | A 股实时报价、显式复权日线、证券基础资料、停复牌与交易日历 |
| `financial` | 财务与基本面 | 41 | 三大财务报表、公告披露日 PIT 财务指标、分红送转、回购与公司行动 |
| `index_sector` | 指数与板块 | 35 | 宽基指数成分权重、申万 SW2021 行业分类与概念板块成分 |
| `capital` | 资金与交易 | 14 | 个股/行业/概念资金流向、融资融券、龙虎榜与股东筹码 |
| `valuation` | 估值与因子 | 12 | PE-TTM / PB / PS / 股息率历史分位、估值对比与风格因子 |
| `fund` | 基金与 ETF | 50 | 公募基金与场内 ETF 行情、净值、份额、折溢价与重仓披露 |
| `research` | 一致预期与评级 | 10 | 卖方一致预期、盈利预测与机构调研纪要 |
| `intraday` | 日内分时行情 | 8 | A 股与概念指数分钟级分时行情与日内成交量额 |

> 具体在售模块与参数定义始终以 `GET https://spark-data.cn/v1/catalog/modules` 及 `GET https://spark-data.cn/v1/catalog/operations?sale_status=on_sale` 实时返回为准。

## 2. 内置只读 Agent 工具集

SparkData Studio 为 AI Agent 提供 8 个核心只读市场数据工具（严格遵守先查目录/读契约再查询原则）：

1. `preview_public_daily_bars`：免 Key 公开标的日线预览（支持 `ETag` 缓存）；
2. `get_latest_quotes`：查询 A 股、ETF 或指数最新报价快照；
3. `get_market_bars`：查询历史行情 K 线并交由 Rust 引擎计算确定性技术指标；
4. `search_data_catalog`：按关键词或模块分页搜索在售数据操作目录；
5. `describe_operation`：读取单个操作确切的输入参数、输出字段与单位说明；
6. `get_index_constituents`：查询宽基指数成分股列表；
7. `get_stock_industry`：查询证券所属申万行业分类与产业链定位；
8. `query_operation`：在本轮已核验契约的前提下，执行受分页与条数护栏保护的只读数据查询。

## 3. 必须严格遵守的金融数据口径

1. **显式复权口径**：
   - A 股历史行情必须明确区分不复权（`raw`）、前复权（`forward`）与后复权（`backward`）；
   - 指数与 ETF 默认采用不复权 `raw`，不将复权价与实时快照混算。
2. **空值留空（不填零）**：
   - 缺失的财务科目、估值倍数或行情字段严格保留 `null` / 空值，严禁静默替换为 `0` 导致估值或增长率失真。
3. **申万 SW2021 6 位行业代码**：
   - 调用 `IndustryConstituentStocks`、`IndustryDailyQuote`、`IndustryCapitalFlow` 等行业接口时，统一传入申万 SW2021 标准 6 位数字代码（如 `480000`、`770000`），不混用板块别名。
4. **日内分时非交易日边界**：
   - 在非交易日或节假日查询 `AShareTickQuote`、`ConceptIndexTickQuote` 等日内分时接口时，服务端按边界规范返回 `HTTP 200` 与空数组 `[]`；这是正常的无交易数据边界，不代表服务故障，请回退至最近交易日重试。
5. **标准错误与限流响应（RFC 9457）**：
   - 鉴权失效（`401`）、模块未开通（`403`）、请求频率超限或匿名预览限流（`429`）均解析为清晰中文提示并保留请求编号（`request_id`）及重试等待时间。

## 4. 合规与免责边界

本工具仅提供公开市场数据整理、指标计算与证据归档能力，不提供证券投资咨询、个股推荐或实盘自动交易下单功能。
