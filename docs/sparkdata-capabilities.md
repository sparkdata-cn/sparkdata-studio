# SparkData 数据能力、市场规则与 BYOD 数据口径规范

SparkData Studio 与 [SparkData 开放平台](https://spark-data.cn) 协同工作，模块目录在运行时同步自 `https://spark-data.cn/v1/catalog/modules` 与 `https://spark-data.cn/v1/billing/pricing?view=current`，同源官方零依赖 Python SDK 为 [`sparkdata` (`0.3.0`)](https://pypi.org/project/sparkdata/)（`pip install sparkdata>=0.3.0`），同时原生支持挂载用户本机离线 `CSV / Parquet` 行情文件（BYOD）。

## 1. 数据接入三层梯度（诚实权益说明）

1. **免 Key 公开预览（零注册即用）**：
   - 自动访问 `GET /v1/public/instruments` 与 `GET /v1/public/klines/daily`，开放 **11 只 A 股白名单标的近期约 60 根交易日 K 线**及全站 **8 大模块 / 197 个在售结构化接口**目录浏览；
   - 因 60 根日线样本外窗口较短，免 Key 回测最高授予 `B` 级入门体验卡，明确提示统计显著性边界。
2. **免费版 API Key（¥0 · 解锁 `basic` 基础行情）**：
   - 前往 [https://spark-data.cn/auth?mode=signup](https://spark-data.cn/auth?mode=signup) 免费注册领取 `SPARKDATA_API_KEY` 填入设置页后，解锁 **`basic` 基础行情模块**（全市场 A 股与指数显式复权长周期历史日线、证券基础信息、停复牌与交易日历，账号级 `20 req/min`、单批 `20` 标的），满足 `≥ 180` 根日线的三段冻结盲测门槛。
3. **其余 7 大模块按需订阅与本地 BYOD 互补**：
   - 5 个标准模块（`financial`、`index_sector`、`capital`、`valuation`、`fund`）与 2 个进阶模块（`research`、`intraday`）均可在 [https://spark-data.cn/plans](https://spark-data.cn/plans) 按需订阅并按账号实际权限开放调用（实时套餐与自选资费以官网 `GET /v1/billing/pricing?view=current` 为准）；
   - 用户亦可在「数据枢纽 → 本地自有行情挂载（BYOD）」直接导入或挂载本机离线 `CSV / Parquet` 日线文件（标准字段：`date, open, high, low, close, volume[, amount, suspended]`），零云端依赖跑通完整策略沙箱与交易宪法闭环。

| 模块 ID | 模块名称 | 在售接口数 | 核心量化与投研用途 |
|---|---|---:|---|
| `basic` | 基础行情 | 27 | 全市场 A 股显式复权历史日线、证券基础资料、停复牌与交易日历 |
| `financial` | 财务与基本面 | 41 | 三大财务报表、严格按公告披露日 `< bar.date` 对齐的 PIT 财务指标、分红送转与回购 |
| `index_sector` | 指数与板块 | 35 | 宽基指数成分权重、申万 SW2021 标准 6 位行业分类与板块成分 |
| `capital` | 资金与交易 | 14 | 个股/行业/概念日频主力资金分档净额、融资融券、龙虎榜与股东户数 |
| `valuation` | 估值与因子 | 12 | PE-TTM / PB / PS / 股息率历史序列与分位数因子 |
| `fund` | 基金与 ETF | 50 | 公募基金与场内 ETF 行情、净值、份额与持仓披露 |
| `research` | 一致预期与评级 | 10 | 卖方盈利预测、一致预期与机构调研记录 |
| `intraday` | 日内分时行情 | 8 | 交易时段日内分钟级价格点与累计成交量额 |

## 2. 内置 A 股真实撮合与金融数据口径（`ashare_rules`）

1. **严格消除同 Bar 前视偏差**：`Bar i-1` 收盘后计算目标仓位信号，严格在 `Bar i` 开盘价叠加双边滑点撮合成交。
2. **全板块涨跌停、T+1 与税费差异**：
   - **涨跌停分档**：沪深主板普通股 `±10%`；主板风险警示股（`ST / *ST`）`±5%`；创业板（`300xxx / 301xxx`）与科创板（`688xxx / 689xxx`）`±20%`；北交所（`8xxxxx / 43xxxx / 83xxxx / 87xxxx / 92xxxx`）`±30%`；
   - **场内 ETF 免印花税**：上交所（`51 / 56 / 58` 开头）与深交所（`15 / 16` 开头）场内基金统一免征卖出印花税（股票卖出单边按 `0.05%` 计征，佣金按最低 `5` 元保底，资金全程采用 `rust_decimal` 精确核算）；
   - **统一日频年化基数**：CAGR、年化波动率、夏普比率与 DSR 统一采用 **`244` 个 A 股交易日/年**。
3. **显式复权与缺失值留空**：
   - 区分不复权（`raw`）、前复权（`forward`）与后复权（`backward`）；缺失财务或估值字段严格保留空值（`null` / `—`），绝不静默填 `0` 或回填演示假数字。
4. **公告披露日 PIT 对齐**：
   - 财务指标严格按实际公告日 `< bar.date` 注入历史 K 线；缺失公告日时按法定定期报告最晚披露截止日保守推算，杜绝财报穿越。

## 3. 合规与免责边界

SparkData Studio 仅提供本地量化研究、策略代码沙箱验证与历史数据分析工具，不提供证券投资咨询、个股推荐或实盘自动下单服务。
