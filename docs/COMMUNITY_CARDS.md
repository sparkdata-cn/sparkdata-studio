# SparkData Studio 社区卡牌库投稿与开源共享指南

> **合规定位**：社区卡牌库是基于 GitHub PR 维护的**纯开源量化研究策略配方索引**（Apache-2.0 / MIT 开源共享），**不含任何付费买卖、抽佣撮合、代客理财、收益排行榜或实盘喊单机制**。所有导入至本机的卡牌均强制重新通过本地 AST 静态安全审查与 `READY / 0% 配额 / 0 日孵化` 安全初始态校验。

## 1. 一键导出脱敏 `.sdcard.json`

1. 在 SparkData Studio 左侧进入 **「策略资产库」**；
2. 选中您自研或手搓且已通过隔离沙箱验真的策略卡，点击 **「📤 分享卡」→「⬇ 导出 .sdcard.json」**；
3. 系统会自动执行以下零泄露脱敏处理：
   - 清除所有可能的 API Key、Token、内网 IP、本机绝对路径与个人邮箱；
   - 标准化 SparkData 数据模块依赖声明（`required_modules`）；
   - 生成 `SHA-256` 内容校验和与标准研究免责声明。

## 2. 策略代码安全契约（PR CI 必检）

投稿策略必须满足以下全部硬要求：

- **单标的策略入口**：`def generate_signals(bars, params) -> list[float]`（每日目标仓位 `0.0 ~ 1.0`）；
- **多标的轮动入口**：`def generate_weights(universe_bars, params) -> list[dict[str, float]]`（每日各标的权重和 `<= 1.0`）；
- **标准库白名单（只读代理命名空间）**：仅允许导入 `math`、`cmath`、`statistics`、`decimal`、`fractions`、`datetime`、`collections`、`itertools`、`functools`；
- **严格零未来函数**：在 `bars[:-10]` 截断复算中，历史任意时刻信号与全量数据完全一致；
- **可选实采 PIT 因子字段与扩展字段钩子**：当前引擎已为 `valuation` 与 `financial` 模块自动按公告披露日 `< bar.date` 严格因果对齐注入 `pe_ttm`、`pb`、`roe_pit`、`rev_yoy_pit`；其余扩展字段（如 `net_inflow`、`premium_pct`、`consensus_eps_rev` 等）为预留标准字段钩子，代码须通过 `bars[i].get(...)` 优雅处理 `None` 缺省态以兼容 ETF 与免 Key 场景。

## 3. 提交 PR 与索引校验

将脱敏后的 `.sdcard.json` 放入 `cards/` 目录后，可在本地运行校验与索引装配脚本：

```bash
python3 scripts/export-community-index.py ./cards ./index.json
```

只有全部通过 AST 安全白名单与无敏感词核验的策略配方才会合入官方社区索引。

## 4. 合规与免责边界

- 投稿内容仅代表作者开源分享的量化研究思路与代码实现；
- 严禁在名称、注释或摘要中出现“稳赚”“必涨”“推荐买入”“保证收益”等承诺性或荐股表述；
- 历史回测表现不代表未来收益，所有使用者须在自己本机环境中独立验证并自行承担研究与交易决策责任。
