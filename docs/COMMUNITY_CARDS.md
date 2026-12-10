# SparkData Studio 社区配方库投稿与开源共享指南

> **合规定位**：社区配方库是基于 GitHub PR 共建并随版本内置分发的**纯开源量化研究策略配方集**（Apache-2.0 开源共享），**不含任何付费买卖、抽佣撮合、代客理财、收益排行榜或实盘喊单机制**。所有内置及外部导入至本机的 `.sdcard.json` 配方均强制重新通过本地 AST 静态安全审查，并锁定 `READY / 0% 配额 / 0 日孵化 / B 级待本机重验` 的安全初始态。

## 1. 一键导出脱敏 `.sdcard.json`

1. 在 SparkData Studio 左侧进入 **「策略资产库」**；
2. 选中已通过本机隔离沙箱验真的策略卡，点击 **「📤 分享 / 导出」→「⬇ 导出 .sdcard.json」**；
3. 系统自动执行零泄露脱敏处理：
   - 剥离一切潜在 API Key、Token、非回环 IP、本机系统绝对路径与个人邮箱；
   - 标准化数据模块依赖声明（`required_modules`）与研究证据元数据；
   - 生成 `SHA-256` 内容校验和与中性研究免责声明。

## 2. 策略代码安全契约（PR 门禁必检）

投稿策略必须满足以下硬性契约：

- **单标的策略入口**：`def generate_signals(bars, params) -> list[float]`（每日目标仓位 `0.0 ~ 1.0`）；
- **多标的轮动入口**：`def generate_weights(universe_bars, params) -> list[dict[str, float]]`（每日各标的权重和 `<= 1.0`）；
- **标准库白名单（只读代理命名空间）**：仅允许导入 `math`、`cmath`、`statistics`、`decimal`、`fractions`、`datetime`、`collections`、`itertools`、`functools`；
- **严格零未来函数**：在 `bars[:-10]` 截断复算中，历史任意时刻信号与全量数据完全一致（零前视漂移）；
- **兼容缺省因子态**：读取 `pe_ttm`、`pb`、`roe_pit`、`rev_yoy_pit` 等扩展因子时须通过 `bars[i].get(...)` 优雅处理 `None` 缺省值，确保在 ETF、免 Key 公开预览与本地 BYOD 行情下均可安全运行。

## 3. 提交开源贡献校验

发起 PR 前，可在本地对导出的 `.sdcard.json` 目录执行脱敏与 AST 批量校验脚本：

```bash
python3 scripts/check-sanitization.py
python3 scripts/export-community-index.py <your-cards-dir> <output-index.json>
```

经审阅合并的优质开源研究配方将收录进下一版本的内置精选社区配方库。

## 4. 合规与免责边界

- 投稿内容仅代表贡献者开源分享的量化研究方法与确定性代码实现；
- 严禁在名称、注释或摘要中出现承诺收益或个股推荐表述；
- 历史回测结果不代表未来表现，使用者须在本人本机环境中独立验证并自行承担研究与交易决策风险。
