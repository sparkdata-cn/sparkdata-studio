import 'package:flutter/material.dart';
import '../api.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import '../widgets/studio_charts.dart';
import '../widgets/studio_fx.dart';

/// 5. 风控中心（多策略确定性仲裁、回撤熔断水位与自定义硬防线）：
/// - 顶栏「🎛 调整风控档位 [均衡档]」与「＋ 新增风控防线」已挂载至 StudioShell 顶栏并联动本页弹窗
/// - 第 1 段：左 58% 多策略冲突仲裁链路（带 CurvedArbitrationWires 金/绿流光贝塞尔连线）｜ 右 42% 双半圆仪表盘 + L0~L3 熔断标尺
/// - 第 2 段：4 列风控防线模块编排（含 3 道核心防线 kv-stack + 真实 0..30 日验收进度条 + DIY 自建防线 + 虚线紫色新增插槽卡）
/// - 第 3 段：6 枚可勾选增减的底层硬守卫灯条（guards-bar）
class RiskCenterPage extends StatefulWidget {
  final StudioStore store;
  final StudioPalette p;

  const RiskCenterPage({super.key, required this.store, required this.p});

  @override
  State<RiskCenterPage> createState() => _RiskCenterPageState();
}

class _RiskCenterPageState extends State<RiskCenterPage> {
  @override
  void initState() {
    super.initState();
    _bindCallbacks();
  }

  @override
  void didUpdateWidget(covariant RiskCenterPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _bindCallbacks();
  }

  void _bindCallbacks() {
    widget.store.onOpenRiskGearModal = () {
      if (mounted) _openGearModal(context, widget.store, widget.p);
    };
    widget.store.onOpenRiskDiyModal = () {
      if (mounted) _openDiyModal(context, widget.store, widget.p);
    };
  }

  @override
  void dispose() {
    widget.store.onOpenRiskGearModal = null;
    widget.store.onOpenRiskDiyModal = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final p = widget.p;
    final risk = s.risk;
    final gear = risk['active_gear'] is JsonMap ? risk['active_gear'] as JsonMap : <String, dynamic>{};
    final gearName = '${gear['name'] ?? '均衡标准档'}';
    final l1 = (gear['l1_dd_pct'] as num? ?? gear['l1_dd'] as num? ?? -6).abs().round();
    final l2 = (gear['l2_dd_pct'] as num? ?? gear['l2_dd'] as num? ?? -10).abs().round();
    final l3 = (gear['l3_dd_pct'] as num? ?? gear['l3_dd'] as num? ?? -12).abs().round();
    final dayStop = (gear['daily_stop'] as num? ?? (l1 * 0.5)).toDouble();
    final maxStk = (gear['single_cap_pct'] as num? ?? gear['max_stock_pct'] as num? ?? 25).toInt();
    final maxEtf = (maxStk + 20).clamp(30, 60);
    final maxCap = (gear['max_exposure_pct'] as num? ?? gear['max_cap_pct'] as num? ?? 85).toInt();

    final modules = objects(risk['modules']);
    final activeMods = modules.where((m) => m['enabled'] == true).length;
    final runningStrats = s.strategies.where((e) => e['status'] == 'ACTIVE').take(3).toList();
    final netExpPct = (risk['net_exposure_pct'] as num? ??
            runningStrats.fold<int>(0, (acc, e) => acc + ((e['quota'] as num?)?.toInt() ?? 0)))
        .toInt()
        .clamp(0, maxCap);
    final cashBufPct = (risk['cash_buffer_pct'] as num? ?? (100 - netExpPct)).toInt().clamp(0, 100);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1400),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ==================== 第 1 段：多策略冲突仲裁链路 (58%) + 双表盘熔断水位 (42%) ====================
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                  // 左 58%：多策略冲突仲裁链路
                  Expanded(
                    flex: 142,
                    child: StudioPanel(
                      p: p,
                      padding: const EdgeInsets.fromLTRB(16, 13, 16, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Wrap(
                                spacing: 7,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text('多策略冲突仲裁链路', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                  MiniTag.tone(p, '纯代码确定性裁决', 'green'),
                                ],
                              ),
                              Text('已启用 $activeMods / ${modules.length} 道防线模块', style: TextStyle(fontSize: 11, color: p.textMuted)),
                            ],
                          ),
                          const SizedBox(height: 12),
                          SizedBox(
                            height: 162,
                            child: Row(
                              children: [
                                // 左侧真实运行中策略源（如实展示实际启动策略，绝不重复堆砌）
                                SizedBox(
                                  width: 186,
                                  child: runningStrats.isEmpty
                                      ? Center(
                                          child: Container(
                                            padding: const EdgeInsets.all(11),
                                            decoration: BoxDecoration(
                                              color: p.elevated,
                                              borderRadius: BorderRadius.circular(10),
                                              border: Border.all(color: p.borderSubtle),
                                            ),
                                            child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text('暂无运行中策略', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                                const SizedBox(height: 4),
                                                Text('前往策略资产库启动策略后自动接入风控仲裁', style: TextStyle(fontSize: 10.4, color: p.textMuted, height: 1.4)),
                                              ],
                                            ),
                                          ),
                                        )
                                      : Column(
                                          mainAxisAlignment: runningStrats.length == 1
                                              ? MainAxisAlignment.center
                                              : MainAxisAlignment.spaceBetween,
                                          children: runningStrats.map((item) {
                                            final t = StrategyTierSpec.normalize('${item['tier'] ?? 'B'}');
                                            final isSss = t == 'SSS';
                                            final isCrown = isSss && item['crown_verified'] == true;
                                            final isSs = t == 'SS';
                                            final incDays = (item['incubation_days'] as num? ?? 0).toInt();
                                            final proven = !isCrown && (item['proven_30d'] == true || ((t == 'S' || t == 'SS') && incDays >= 30));
                                            final prefix = isCrown
                                                ? '👑 '
                                                : (isSss
                                                    ? '✦ '
                                                    : (isSs ? '◆ ' : (t == 'S' ? '◈ ' : '')));
                                            final borderCol = isSss
                                                ? p.goldLine
                                                : (isSs
                                                    ? p.violetLine
                                                    : (t == 'S' ? p.emeraldLine : (t == 'A' ? p.cyanLine : p.borderSubtle)));
                                            return Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8.5),
                                              decoration: BoxDecoration(
                                                gradient: isSss
                                                    ? LinearGradient(colors: [p.goldSoft, p.elevated], stops: const [0.0, 0.72])
                                                    : (isSs
                                                        ? LinearGradient(colors: [p.violetSoft, p.elevated], stops: const [0.0, 0.72])
                                                        : null),
                                                color: (isSss || isSs) ? null : p.elevated,
                                                borderRadius: BorderRadius.circular(9),
                                                border: Border.all(color: borderCol),
                                              ),
                                              child: Row(
                                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                children: [
                                                  Expanded(
                                                    child: Text(
                                                      '$prefix${item['name']}${proven ? ' 🏅' : ''}',
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w700, color: p.textPrimary),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 6),
                                                  MiniTag.tone(
                                                    p,
                                                    '${item['quota'] ?? 0}%',
                                                    StrategyTierSpec.miniTagTone(t, isCrown: isCrown),
                                                  ),
                                                ],
                                              ),
                                            );
                                          }).toList(),
                                        ),
                                ),

                                // 3 -> 1 弯曲多阶色流光贝塞尔连线
                                Expanded(
                                  child: CurvedArbitrationWires(
                                    converging: true,
                                    trackColor: p.borderSubtle,
                                    topColor: runningStrats.isNotEmpty
                                        ? StrategyTierSpec.accentColor(
                                            p,
                                            '${runningStrats.first['tier'] ?? 'S'}',
                                            isCrown: runningStrats.first['crown_verified'] == true,
                                          )
                                        : p.gold,
                                    bottomColor: runningStrats.length > 1
                                        ? StrategyTierSpec.accentColor(
                                            p,
                                            '${runningStrats.last['tier'] ?? 'S'}',
                                            isCrown: runningStrats.last['crown_verified'] == true,
                                          )
                                        : p.emerald,
                                    height: 158,
                                  ),
                                ),

                                // 中央发光冲突仲裁核
                                Container(
                                  width: 156,
                                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 14),
                                  decoration: BoxDecoration(
                                    gradient: RadialGradient(
                                      center: const Alignment(0, -0.1),
                                      radius: 0.9,
                                      colors: [p.emeraldSoft, p.elevated],
                                    ),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(color: p.emeraldLine, width: 1.5),
                                    boxShadow: [
                                      BoxShadow(color: p.emerald.withValues(alpha: p.isDark ? 0.28 : 0.14), blurRadius: 20),
                                    ],
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Text('⚖️', style: TextStyle(fontSize: 18)),
                                      const SizedBox(height: 3),
                                      Text('冲突仲裁核', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: p.textPrimary)),
                                      const SizedBox(height: 4),
                                      Text(
                                        '同标净额合并\n反向信号对冲拦截\n按天气上限等比裁顶',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(fontSize: 10.5, color: p.textSecondary, height: 1.45),
                                      ),
                                    ],
                                  ),
                                ),

                                // 1 -> 1 翡翠绿流光连线
                                Expanded(
                                  child: CurvedArbitrationWires(
                                    converging: false,
                                    trackColor: p.borderSubtle,
                                    topColor: p.emerald,
                                    bottomColor: p.emerald,
                                    height: 158,
                                  ),
                                ),

                                // 右侧安全目标权重输出卡
                                Container(
                                  width: 154,
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: [p.emeraldSoft, p.elevated],
                                      stops: const [0.0, 0.7],
                                    ),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: p.emeraldLine),
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      MiniTag.tone(p, '✓ 校验通过', 'green'),
                                      const SizedBox(height: 6),
                                      Text('安全目标权重', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: p.textPrimary)),
                                      const SizedBox(height: 4),
                                      Text('净敞口 $netExpPct%\n现金缓冲 $cashBufPct%', style: TextStyle(fontSize: 11.2, color: p.textSecondary, height: 1.45)),
                                      const SizedBox(height: 6),
                                      InkWell(
                                        onTap: () => s.selectNav(5),
                                        child: Text('→ 送入交易执行与账本', style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w700, color: p.emerald)),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),

                  // 右 42%：敞口与三级回撤熔断双仪表 + L0~L3 标尺
                  Expanded(
                    flex: 98,
                    child: StudioPanel(
                      p: p,
                      padding: const EdgeInsets.fromLTRB(16, 13, 16, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('敞口与三级回撤熔断水位', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: p.textPrimary)),
                              MiniTag.tone(p, '当前：$gearName', 'green'),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: SemiGauge(
                                  p: p,
                                  progress: (netExpPct / 100.0).clamp(0.0, 1.0),
                                  valueText: '$netExpPct%',
                                  label: '组合风险敞口',
                                  sub: '多头顶额 $maxCap%',
                                  accent: p.emerald,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Builder(
                                  builder: (_) {
                                    final ddVal = (s.risk['drawdown_pct'] as num? ?? s.overview['drawdown_pct'] as num? ?? 0.0).toDouble();
                                    return SemiGauge(
                                      p: p,
                                      progress: (ddVal.abs() / l3.clamp(1, 30)).clamp(0.0, 1.0),
                                      valueText: '${ddVal.toStringAsFixed(1)}%',
                                      label: '当前高水位回撤',
                                      sub: '绝对清仓线 -$l3%',
                                      accent: p.emerald,
                                      valueColor: p.emerald,
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Builder(
                            builder: (_) {
                              final ddAbs = ((s.risk['drawdown_pct'] as num? ?? s.overview['drawdown_pct'] as num? ?? 0.0).toDouble()).abs();
                              final activeLv = ddAbs >= l3 ? 3 : (ddAbs >= l2 ? 2 : (ddAbs >= l1 ? 1 : 0));
                              return Row(
                                children: [
                                  Expanded(child: _cbStep(p, 'L0 正常', '全策略运行', activeLv == 0)),
                                  const SizedBox(width: 6),
                                  Expanded(child: _cbStep(p, 'L1 -$l1%', '仓位减半', activeLv == 1)),
                                  const SizedBox(width: 6),
                                  Expanded(child: _cbStep(p, 'L2 -$l2%', '禁开新仓', activeLv == 2)),
                                  const SizedBox(width: 6),
                                  Expanded(child: _cbStep(p, 'L3 -$l3%', '清仓熔断', activeLv == 3)),
                                ],
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                ),
              ),
              const SizedBox(height: 12),

              // ==================== 第 2 段：可自由增减开关 + DIY 自建防线模块区 ====================
              StudioPanel(
                p: p,
                padding: const EdgeInsets.fromLTRB(16, 13, 16, 15),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 6,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Wrap(
                          spacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text('风控防线模块编排', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: p.textPrimary)),
                            MiniTag.tone(p, '支持自由增减与 DIY 自建新防线', 'violet'),
                          ],
                        ),
                        Text('点击模块右上角开关可随时启停，DIY 防线支持删除', style: TextStyle(fontSize: 11.4, color: p.textMuted)),
                      ],
                    ),
                    const SizedBox(height: 12),
                    LayoutBuilder(
                      builder: (ctx, box) {
                        final cols = box.maxWidth < 740 ? 2 : (box.maxWidth < 1060 ? 3 : 4);
                        return GridView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: modules.length + 1,
                          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: cols,
                            crossAxisSpacing: 11,
                            mainAxisSpacing: 11,
                            mainAxisExtent: 178,
                          ),
                          itemBuilder: (context, idx) {
                            if (idx == modules.length) {
                              return _addDefenseSlot(p, () => _openDiyModal(context, s, p));
                            }
                            return _defenseCard(p, s, modules[idx], idx, l1, l2, l3, dayStop, maxEtf, maxStk);
                          },
                        );
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // ==================== 第 3 段：可按需开关的底层硬守卫灯条（guards-bar，6 枚） ====================
              Row(
                children: List.generate(s.hardGuards.length, (i) {
                  final g = s.hardGuards[i];
                  final on = g['on'] == true;
                  final warn = g['warn'] == true;
                  final dotCol = !on ? p.textMuted : (warn ? p.amber : p.emerald);
                  return Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(right: i == s.hardGuards.length - 1 ? 0 : 8),
                      child: InkWell(
                        onTap: () => s.toggleHardGuard('${g['id']}'),
                        borderRadius: BorderRadius.circular(10),
                        child: Opacity(
                          opacity: on ? 1.0 : 0.48,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                            decoration: BoxDecoration(
                              color: (warn && on) ? p.amberSoft.withValues(alpha: p.isDark ? 0.55 : 0.85) : p.surface,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: (warn && on) ? p.amberLine : (on ? p.borderSubtle : p.borderStrong),
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Flexible(
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      StudioDot(color: dotCol, size: 7, glow: on && !warn),
                                      const SizedBox(width: 7),
                                      Flexible(
                                        child: Text(
                                          '${g['name']}',
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 11.6, fontWeight: FontWeight.w700, color: p.textPrimary),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  on ? '${g['tag']}' : '已关',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: !on ? p.textMuted : (warn ? p.amber : p.emerald),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ),
              ComplianceDisclaimerBar(p: p),
            ],
          ),
        ),
      ),
    );
  }

  Widget _cbStep(StudioPalette p, String top, String bot, bool active) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      decoration: BoxDecoration(
        color: active ? p.emeraldSoft : p.elevated,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: active ? p.emeraldLine : p.borderSubtle),
      ),
      child: Column(
        children: [
          Text(
            top,
            style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w800, color: active ? p.emerald : p.textPrimary),
          ),
          const SizedBox(height: 1),
          Text(bot, style: TextStyle(fontSize: 10.2, color: active ? p.emerald : p.textMuted)),
        ],
      ),
    );
  }

  Widget _defenseCard(
    StudioPalette p,
    StudioStore s,
    JsonMap m,
    int idx,
    int l1,
    int l2,
    int l3,
    double dayStop,
    int maxEtf,
    int maxStk,
  ) {
    final id = '${m['id'] ?? ''}';
    final name = '${m['name'] ?? ''}';
    final enabled = m['enabled'] == true;
    final locked = m['locked'] == true || id == 'rm_live_lock' || name.contains('实盘');
    final isDiy = m['is_diy'] == true || id.startsWith('diy_') || (!locked && !id.startsWith('rm_'));
    final isLive = locked;
    final isPos = !isLive && (id == 'rm_pos' || name.contains('仓位'));
    final isAcc = !isLive && !isPos && (id == 'rm_acc' || id == 'rm_limit' || name.contains('回撤') || name.contains('涨跌停'));
    final dotCol = isLive ? p.amber : (!enabled ? p.textMuted : (isDiy ? p.violet : p.emerald));
    final borderCol = isLive ? p.amberLine : (!enabled ? p.borderStrong : (isDiy ? p.violetLine : p.emeraldLine));

    List<Widget> rows;
    if (isLive) {
      final acceptDays = widget.store.shadowAcceptanceDays;
      rows = [
        // 带真实 0..30 日盘后验收进度条
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          decoration: BoxDecoration(
            color: p.isDark ? const Color(0x99070D19) : p.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: p.borderSubtle),
          ),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('影子盘验收', style: TextStyle(fontSize: 11.2, color: p.textSecondary)),
                  Text('$acceptDays / 30 日', style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w800, color: acceptDays >= 30 ? p.emerald : p.amber)),
                ],
              ),
              const SizedBox(height: 5),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: SizedBox(
                  height: 6,
                  child: LinearProgressIndicator(
                    value: (acceptDays / 30.0).clamp(0.0, 1.0),
                    backgroundColor: p.hover,
                    color: acceptDays >= 30 ? p.emerald : p.amber,
                  ),
                ),
              ),
            ],
          ),
        ),
        _kvItem(p, '人工离线签署', '未解锁', warn: true),
        _kvItem(p, '合规出口', 'Webhook / QMT 模板'),
      ];
    } else if (isPos) {
      rows = [
        _kvItem(p, '单标仓位上限', 'ETF≤$maxEtf% · 股≤$maxStk%'),
        _kvItem(p, '最小单位反算', '100股/手 · 风险≤1.5%'),
        _kvItem(p, '财报披露锁', 'PIT 公告日前静默', warn: true),
      ];
    } else if (isAcc) {
      rows = [
        _kvItem(p, '三级回撤熔断', '-$l1/-$l2/-$l3%'),
        _kvItem(p, '单日亏损停机', '-${dayStop.toStringAsFixed(1)}%'),
        _kvItem(p, '涨跌停与零融资', '10%/20% · 0融资', valColor: p.emerald),
      ];
    } else {
      rows = [
        _kvItem(p, '触发条件', '${m['condition_expr'] ?? m['summary'] ?? '自定义条件'}'),
        _kvItem(p, '拦截动作', '${m['action_label'] ?? '禁开新仓'}', valColor: p.violet),
        _kvItem(p, '模块来源', 'DIY 自建防线', valColor: p.violet),
      ];
    }

    return Opacity(
      opacity: enabled ? 1.0 : 0.50,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          gradient: isLive
              ? LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [p.amberSoft, p.elevated], stops: const [0.0, 0.7])
              : isDiy
                  ? LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [p.violetSoft, p.elevated], stops: const [0.0, 0.7])
                  : null,
          color: (isLive || isDiy) ? null : p.elevated,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: borderCol),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      StudioDot(color: dotCol, size: 7),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '${m['name']}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700, color: p.textPrimary),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                if (locked)
                  MiniTag.tone(p, '🔒 核心底线', 'amber')
                else
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Transform.scale(
                        scale: 0.74,
                        child: Switch(
                          value: enabled,
                          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          onChanged: (_) => s.toggleRiskModule(id),
                        ),
                      ),
                      if (isDiy)
                        InkWell(
                          onTap: () => s.deleteRiskModule(id),
                          child: Icon(Icons.close, size: 15, color: p.coral),
                        ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Column(
              children: [
                rows[0],
                const SizedBox(height: 5),
                rows[1],
                const SizedBox(height: 5),
                rows[2],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _kvItem(StudioPalette p, String k, String v, {bool warn = false, Color? valColor}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      decoration: BoxDecoration(
        color: warn ? p.amberSoft : (p.isDark ? const Color(0x99070D19) : p.surface),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: warn ? p.amberLine : p.borderSubtle),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(k, style: TextStyle(fontSize: 11, color: p.textSecondary)),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              v,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: warn ? p.amber : (valColor ?? p.textPrimary),
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _addDefenseSlot(StudioPalette p, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          gradient: p.isDark
              ? const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0x188B5CF6), Color(0x880F1A2F)])
              : null,
          color: p.isDark ? null : p.canvas,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: p.isDark ? p.violetLine : p.brandAccentLine, width: 1.4),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: p.isDark ? p.violetSoft : p.brandAccentSoft,
                border: Border.all(color: p.isDark ? p.violetLine : p.brandAccentLine),
              ),
              child: Text('＋', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: p.isDark ? const Color(0xFFDDD6FE) : p.brandAccent)),
            ),
            const SizedBox(height: 8),
            Text('新增风控防线模块', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700, color: p.isDark ? const Color(0xFFEDE9FE) : p.brandAccent)),
            const SizedBox(height: 4),
            Text('自由添加行业集中度、连亏冷静期或自定义规则防线', textAlign: TextAlign.center, style: TextStyle(fontSize: 10.8, color: p.textSecondary, height: 1.4)),
          ],
        ),
      ),
    );
  }

  void _openGearModal(BuildContext context, StudioStore s, StudioPalette p) {
    final activeId = '${(s.risk['active_gear'] as JsonMap?)?['id'] ?? 'balanced'}';
    final presets = [
      ('conservative', '🛡 稳健保守档', '回撤 -4 / -7 / -9%', '敞口 ≤ 60% · 单标 ≤ 20%'),
      ('balanced', '⚖️ 均衡标准档', '回撤 -6 / -10 / -12%', '敞口 ≤ 85% · 单标 ≤ 25%'),
      ('aggressive', '🔥 进取宽容档', '回撤 -8 / -13 / -16%', '敞口 ≤ 95% · 单标 ≤ 35%'),
    ];
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text('🎛 调整全局风控档位', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: p.textPrimary)),
        content: SizedBox(
          width: 520,
          child: Row(
            children: presets.map((pr) {
              final on = activeId == pr.$1;
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: InkWell(
                    onTap: () {
                      s.selectRiskGear(pr.$1);
                      Navigator.pop(ctx);
                    },
                    borderRadius: BorderRadius.circular(11),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: on ? p.emeraldSoft : p.elevated,
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(color: on ? p.emerald : p.borderSubtle, width: on ? 1.5 : 1),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(pr.$2, style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w800, color: p.textPrimary)),
                          const SizedBox(height: 5),
                          Text(pr.$3, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: p.emerald)),
                          const SizedBox(height: 3),
                          Text(pr.$4, style: TextStyle(fontSize: 10.6, color: p.textSecondary)),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭'))],
      ),
    );
  }

  Future<void> _openDiyModal(BuildContext context, StudioStore s, StudioPalette p) async {
    final nameCtrl = TextEditingController();
    final condCtrl = TextEditingController();
    String act = '禁开新仓';
    const presets = [
      ('🧩 行业集中度硬锁', '单行业总仓位 ≤ 30%', '超限禁新开'),
      ('❄️ 连续亏损冷静期', '连续止损 ≥ 3 笔', '休眠 2 个交易日'),
      ('🌊 个股高波熔断阀', '标的 HV20 > 45%', '单标上限减半'),
      ('⏱ 尾盘禁买时段锁', '收盘前最后 5 分钟', '禁止新开多头'),
    ];
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text('＋ 新增自定义风控防线（DIY 模块）', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: p.textPrimary)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 480),
          child: SingleChildScrollView(
            child: SizedBox(
              width: 520,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('方式 1 · 从官方风控积木库一键添加：', style: TextStyle(fontSize: 11.4, color: p.textMuted)),
                  const SizedBox(height: 8),
                  GridView.count(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    crossAxisCount: 2,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                    childAspectRatio: 3.1,
                    children: presets
                        .map(
                          (pr) => InkWell(
                            onTap: () {
                              s.addRiskModule(pr.$1, pr.$2, pr.$3, '${pr.$2} → ${pr.$3}');
                              Navigator.pop(ctx);
                            },
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                              decoration: BoxDecoration(
                                color: p.elevated,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: p.borderSubtle),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(pr.$1, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                  Text('${pr.$2} · ${pr.$3}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.6, color: p.textSecondary)),
                                ],
                              ),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                  const SizedBox(height: 12),
                  Text('方式 2 · 完全自写 DIY 新防线规则：', style: TextStyle(fontSize: 11.4, color: p.textMuted)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(child: TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: '防线模块名称', isDense: true))),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 140,
                        child: DropdownButtonFormField<String>(
                          initialValue: act,
                          isExpanded: true,
                          dropdownColor: p.surface,
                          decoration: const InputDecoration(labelText: '拦截动作', isDense: true),
                          items: const ['禁开新仓', '仓位减半', '强制清仓', '仅发告警'].map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
                          onChanged: (v) => act = v ?? '禁开新仓',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(controller: condCtrl, decoration: const InputDecoration(labelText: '触发条件规则（如：单周回撤 <= -4.5%）', isDense: true)),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () {
              final name = nameCtrl.text.trim().isEmpty ? '自定义风控防线' : nameCtrl.text.trim();
              final cond = condCtrl.text.trim().isEmpty ? '单周回撤 ≤ -4.5%' : condCtrl.text.trim();
              s.addRiskModule(name, cond, act, '$cond → $act');
              Navigator.pop(ctx);
            },
            child: const Text('✦ 挂载至风控中心'),
          ),
        ],
      ),
    );
    nameCtrl.dispose();
    condCtrl.dispose();
  }
}
