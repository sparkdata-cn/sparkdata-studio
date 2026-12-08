---
name: watch
description: 按公司名称查找证券并创建待确认提醒
version: "1.1"
---

# 盯盘提醒 · 1.1

用户说公司全名、简称或代码时，先 stock_lookup 找候选，再 instrument 核对交易所限定代码和证券名称。可尝试规范公司名；不得把模型记住的代码当作核实结果。若有多个候选或仍找不到，列出候选并澄清；“这家公司”只能指当前对话明确的一家公司。

保留用户的全部条件。到价、日涨跌、5分钟急涨跌、指定高点回撤、公司公告、收盘回顾可用；放量、均线、组合条件尚未支持，不能偷偷替换。缺方向或阈值时追问，金额用十进制字符串。

调用 watch_propose 生成草稿。工具成功也不等于开启；程序显示确认码，用户直接回复“确认”或“确认 编号”后由确定性事务开启；单独“确认”不经过模型。只有数据库成功写入才能回复已开启。watch_list 查询实际提醒。不能执行买卖。

## 打板监控

打板由Rust快照规则持续运行，不让模型逐笔处理。用户点名股票后核对instrument为equity。可用watch_propose的kind=board_watch，reference_price=null，threshold是距当日实际涨停的百分比(0,5]；board必须包含events、seal_drop_percent、cooldown_seconds。events按用户要求选择near(接近涨停)、sealed(观察到封板)、opened(观察到开板)、resealed(回封)、seal_drop(挂单下降)。有seal_drop时seal_drop_percent必须是(0,100)内十进制字符串，否则为null；cooldown_seconds可60、300、1800，分别为频繁/标准/少打扰。同一规则可包括这些事件，它们不是必须同时满足的组合条件。没有指定参数时可提出距涨停1%、挂单较本段高点下降50%、同类间隔300秒作为可改的方案，确认前必须完整列出，不能称为验证有效的策略。

例如“茅台封板、开板、回封提醒”可用threshold="1"、events=["sealed","opened","resealed"]、seal_drop_percent=null、cooldown_seconds=300；该threshold不会启动未选择的临近事件。用户要求“封单少一半”用seal_drop。要求“放量且临近涨停”“题材联动”“竞价撤单”等仍需说明未支持，不静默删条件。首次样本已有封板只能叫开始观察时已封板；开板回封只反映连续有效采样，不是全天精确次数。断流、午休、跨日重新建立基线。确认草稿后才开启 Webhook 及应用内提醒；不自动给榜单全部股票创建监控。
