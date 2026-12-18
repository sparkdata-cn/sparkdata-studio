import 'package:flutter/material.dart';
import '../api.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import '../widgets/studio_charts.dart';

/// 交易铁律与实时风控监控（方案 A）：
/// - 顶部横向只读「我的交易铁律」摘要条（与第 4 幕旅程配置 100% 实时拉齐：100万锁定、红线、8 项避雷开关、拉黑股数）+「修改铁律」跳回第 4 幕并原路返回
/// - 主舞台：当前模拟盘总仓位与三级防亏刹车实时监控仪表
/// - 底部折叠：更多自动防线开关与底层硬守卫（进阶）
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

  int _countEnabledAvoidSwitches(JsonMap c) {
    final flags = <bool>[
      (c['ban_st'] ?? c['forbid_st']) != false,
      c['ban_new_ipo_days'] is num
          ? (c['ban_new_ipo_days'] as num) > 0
          : (c['forbid_sub_new_60d'] != false),
      (c['ban_bse'] ?? c['forbid_bse'] ?? c['forbid_beijing']) == true,
      (c['ban_star'] ?? c['forbid_star']) == true,
      (c['ban_chinext'] ?? c['forbid_chinext']) == true,
      (c['ban_penny_stock'] ?? c['forbid_penny_stock']) == true,
      (c['ban_low_liquidity'] ?? c['forbid_low_liquidity']) == true,
      (c['ban_limit_chase'] ?? c['forbid_limit_chase']) != false,
    ];
    return flags.where((v) => v).length;
  }

  /// 顶部只读横向卡片：与投资研究部 / 策略工坊工位条风格完全统一，点击「修改铁律」直跳旅程第 4 幕并原路返回。
  Widget _buildConstitutionSummaryBar(StudioPalette p, StudioStore s) {
    final c = s.constitution;
    final ddAbs = ((c['max_drawdown_limit_pct'] as num?)?.toDouble() ?? -12.0).abs().toStringAsFixed(0);
    final slAbs = ((c['single_trade_stop_pct'] as num?)?.toDouble() ?? -6.0).abs().toStringAsFixed(0);
    final posCap = ((c['single_position_cap_pct'] as num?)?.toDouble() ?? 25.0).abs().toStringAsFixed(0);
    final avoidOn = _countEnabledAvoidSwitches(c);
    final blacklistCnt = objects(c['blacklist']).length;

    Widget chip(String label, String val, {Color? valColor, Color? dotColor}) {
      return Container(
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: p.elevated,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: p.borderSubtle),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (dotColor != null) ...[
              StudioDot(color: dotColor, size: 7, glow: dotColor == p.emerald),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.textSecondary),
            ),
            const SizedBox(width: 6),
            Text(
              val,
              style: TextStyle(
                fontSize: 12.2,
                fontWeight: FontWeight.w800,
                color: valColor ?? p.textPrimary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      key: const Key('risk_constitution_bar'),
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Row(
        children: [
          Text(
            '我的交易铁律',
            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: p.textPrimary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  chip('🔒 模拟资金', '¥1,000,000', valColor: p.emerald),
                  chip('最大亏钱线', '-$ddAbs%', valColor: p.coral, dotColor: p.coral),
                  chip('单笔止损', '-$slAbs%', valColor: p.amber, dotColor: p.amber),
                  chip('单股上限', '$posCap%', valColor: p.brandAccent, dotColor: p.brandAccent),
                  chip('自动避雷', '$avoidOn/8 项', valColor: p.emerald, dotColor: p.emerald),
                  chip(
                    '拉黑股票',
                    '$blacklistCnt 只',
                    valColor: blacklistCnt > 0 ? p.coral : p.textMuted,
                    dotColor: blacklistCnt > 0 ? p.coral : p.textMuted,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          StudioBtn(
            key: const Key('risk_edit_constitution_btn'),
            p: p,
            label: '修改铁律',
            variant: 'cta',
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            onTap: () => s.reopenJourney(stage: 4),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final p = widget.p;
    final risk = s.risk;
    final gear = risk['active_gear'] is JsonMap ? risk['active_gear'] as JsonMap : <String, dynamic>{};
    final gearName = '${gear['name'] ?? '均衡标准档'}';
    final constDdAbs = ((s.constitution['max_drawdown_limit_pct'] as num?)?.abs() ?? 12).round().clamp(1, 60);
    final constPosCap = ((s.constitution['single_position_cap_pct'] as num?)?.toDouble() ?? 25).round().clamp(5, 100);
    final gearL3 = (gear['l3_dd_pct'] as num? ?? gear['l3_dd'] as num? ?? -12).abs().round();
    final l3 = constDdAbs < gearL3 ? constDdAbs : gearL3;
    final rawL2 = (gear['l2_dd_pct'] as num? ?? gear['l2_dd'] as num? ?? -10).abs().round();
    final rawL1 = (gear['l1_dd_pct'] as num? ?? gear['l1_dd'] as num? ?? -6).abs().round();
    final l2 = rawL2 < l3 ? rawL2 : (l3 - 1).clamp(1, 60);
    final l1 = rawL1 < l2 ? rawL1 : (l2 - 1).clamp(1, 60);
    final dayStop = (gear['daily_stop'] as num? ?? (l1 * 0.5)).toDouble();
    final gearMaxStk = (gear['single_cap_pct'] as num? ?? gear['max_stock_pct'] as num? ?? 25).toInt();
    final maxStk = constPosCap < gearMaxStk ? constPosCap : gearMaxStk;
    final maxEtf = (maxStk + 20).clamp(30, 60);
    final maxCap = (gear['max_exposure_pct'] as num? ?? gear['max_cap_pct'] as num? ?? 85).toInt();

    final modules = objects(risk['modules']);
    final activeMods = modules.where((m) => m['enabled'] == true).length;
    final runningStrats = s.strategies.where((e) => e['status'] == 'ACTIVE').toList();
    final netExpPct = (risk['net_exposure_pct'] as num? ??
            runningStrats.fold<int>(0, (acc, e) => acc + ((e['quota'] as num?)?.toInt() ?? 0)))
        .toInt()
        .clamp(0, maxCap);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(26, 18, 26, 26),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1360),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ==================== 第 1 段：顶部只读「我的交易铁律」横向摘要条 + 「修改铁律」 ====================
              _buildConstitutionSummaryBar(p, s),
              const SizedBox(height: 16),

              // ==================== 第 2 段：实时仓位与三级防亏刹车 ====================
              StudioPanel(
                p: p,
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('实时仓位与三级防亏刹车', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('当前档位：$gearName · 运行策略 ${runningStrats.length} 个', style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700, color: p.emerald)),
                            const SizedBox(width: 10),
                            StudioBtn(
                              p: p,
                              label: '切换档位',
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                              onTap: () => _openGearModal(context, s, p),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          flex: 26,
                          child: SemiGauge(
                            p: p,
                            progress: (netExpPct / 100.0).clamp(0.0, 1.0),
                            valueText: '$netExpPct%',
                            label: '当前已买仓位',
                            sub: '最多允许买 $maxCap%',
                            accent: p.emerald,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          flex: 26,
                          child: Builder(
                            builder: (_) {
                              final ddVal = (s.risk['drawdown_pct'] as num? ?? s.overview['drawdown_pct'] as num? ?? 0.0).toDouble();
                              return SemiGauge(
                                p: p,
                                progress: (ddVal.abs() / l3.clamp(1, 30)).clamp(0.0, 1.0),
                                valueText: '${ddVal.toStringAsFixed(1)}%',
                                label: '从最高点跌了多少',
                                sub: '跌到 -$l3% 强制清仓',
                                accent: p.emerald,
                                valueColor: p.emerald,
                              );
                            },
                          ),
                        ),
                        const SizedBox(width: 18),
                        Expanded(
                          flex: 48,
                          child: Builder(
                            builder: (_) {
                              final ddAbs = ((s.risk['drawdown_pct'] as num? ?? s.overview['drawdown_pct'] as num? ?? 0.0).toDouble()).abs();
                              final activeLv = ddAbs >= l3 ? 3 : (ddAbs >= l2 ? 2 : (ddAbs >= l1 ? 1 : 0));
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(child: _cbStep(p, '安全正常', '正常按策略运行', activeLv == 0)),
                                      const SizedBox(width: 10),
                                      Expanded(child: _cbStep(p, '跌 -$l1%', '仓位砍一半', activeLv == 1)),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      Expanded(child: _cbStep(p, '跌 -$l2%', '暂停买新股', activeLv == 2)),
                                      const SizedBox(width: 10),
                                      Expanded(child: _cbStep(p, '跌 -$l3%', '清仓保命', activeLv == 3)),
                                    ],
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // ==================== 第 3 段：自动防线与底层守卫（默认展开，一屏清晰可控） ====================
              StudioDisclosure(
                p: p,
                initiallyExpanded: true,
                title: '自动防线与底层安全守卫',
                summary: '已开启 $activeMods/${modules.length} 条防线',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LayoutBuilder(
                      builder: (ctx, box) {
                        final cols = box.maxWidth < 740 ? 2 : (box.maxWidth < 1060 ? 3 : 4);
                        return GridView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: modules.length + 1,
                          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: cols,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 12,
                            mainAxisExtent: 190,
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
                    const SizedBox(height: 12),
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
                                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        on ? '${g['tag']}' : '已关',
                                        style: TextStyle(
                                          fontSize: 11.5,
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
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _cbStep(StudioPalette p, String top, String bot, bool active) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
      decoration: BoxDecoration(
        color: active ? p.emeraldSoft : p.elevated,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: active ? p.emeraldLine : p.borderSubtle),
      ),
      child: Column(
        children: [
          Text(
            top,
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: active ? p.emerald : p.textPrimary),
          ),
          const SizedBox(height: 2),
          Text(bot, style: TextStyle(fontSize: 11.5, color: active ? p.emerald : p.textMuted)),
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
                  Text('模拟盘连跑验收', style: TextStyle(fontSize: 11.5, color: p.textSecondary)),
                  Text('$acceptDays / 30 天', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: acceptDays >= 30 ? p.emerald : p.amber)),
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
        _kvItem(p, '人工确认放行', '未解锁', warn: true),
        _kvItem(p, '安全导出方式', '信号提醒 / 券商模板'),
      ];
    } else if (isPos) {
      rows = [
        _kvItem(p, '单股最多买', 'ETF≤$maxEtf% · 个股≤$maxStk%'),
        _kvItem(p, '最小买入单位', '100 股整手 · 单笔风险可控'),
        _kvItem(p, '财报窗口保护', '财报公布前自动避让', warn: true),
      ];
    } else if (isAcc) {
      rows = [
        _kvItem(p, '三级防亏刹车', '-$l1 / -$l2 / -$l3%'),
        _kvItem(p, '单日亏损停手', '-${dayStop.toStringAsFixed(1)}%'),
        _kvItem(p, '涨跌停与零杠杆', '10%/20% · 不借钱炒股', valColor: p.emerald),
      ];
    } else {
      rows = [
        _kvItem(p, '触发条件', '${m['condition_expr'] ?? m['summary'] ?? '自定义条件'}'),
        _kvItem(p, '保护动作', '${m['action_label'] ?? '暂停买新股'}', valColor: p.violet),
        _kvItem(p, '规则来源', '自定义添加', valColor: p.violet),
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
          Text(k, style: TextStyle(fontSize: 11.5, color: p.textSecondary)),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              v,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 11.5,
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
            Text('新增一条保护防线', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.isDark ? const Color(0xFFEDE9FE) : p.brandAccent)),
            const SizedBox(height: 4),
            Text('例如行业限仓、连亏冷静期', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: p.textSecondary, height: 1.4)),
          ],
        ),
      ),
    );
  }

  void _openGearModal(BuildContext context, StudioStore s, StudioPalette p) {
    final activeId = '${(s.risk['active_gear'] as JsonMap?)?['id'] ?? 'balanced'}';
    final presets = [
      ('conservative', '🛡 稳健保守档', '亏 -4 / -7 / -9% 刹车', '总仓位 ≤ 60% · 单股 ≤ 20%'),
      ('balanced', '⚖️ 均衡标准档', '亏 -6 / -10 / -12% 刹车', '总仓位 ≤ 85% · 单股 ≤ 25%'),
      ('aggressive', '🔥 进取宽容档', '亏 -8 / -13 / -16% 刹车', '总仓位 ≤ 95% · 单股 ≤ 35%'),
    ];
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text('🎛 切换保守 / 激进档位', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: p.textPrimary)),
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
                          Text(pr.$2, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: p.textPrimary)),
                          const SizedBox(height: 5),
                          Text(pr.$3, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.emerald)),
                          const SizedBox(height: 3),
                          Text(pr.$4, style: TextStyle(fontSize: 11.5, color: p.textSecondary)),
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
    String act = '暂停买新股';
    const presets = [
      ('🧩 同行业限仓锁', '单个行业总仓位 ≤ 30%', '超限暂停新买'),
      ('❄️ 连亏冷静期', '连续止损 ≥ 3 笔', '休息 2 个交易日'),
      ('🌊 大起大落控仓', '个股近期波动过大', '单股上限减半'),
      ('⏱ 尾盘禁买锁', '收盘前最后 5 分钟', '禁止新买入'),
    ];
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text('＋ 新增一条保护防线', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: p.textPrimary)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 480),
          child: SingleChildScrollView(
            child: SizedBox(
              width: 520,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('常用防线一键添加：', style: TextStyle(fontSize: 12, color: p.textMuted)),
                  const SizedBox(height: 8),
                  GridView.count(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    crossAxisCount: 2,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                    childAspectRatio: 3.0,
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
                                  Text('${pr.$2} · ${pr.$3}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: p.textSecondary)),
                                ],
                              ),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                  const SizedBox(height: 12),
                  Text('或自己写一条防线：', style: TextStyle(fontSize: 12, color: p.textMuted)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(child: TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: '防线名称', isDense: true))),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 140,
                        child: DropdownButtonFormField<String>(
                          initialValue: act,
                          isExpanded: true,
                          dropdownColor: p.surface,
                          decoration: const InputDecoration(labelText: '保护动作', isDense: true),
                          items: const ['暂停买新股', '仓位减半', '强制清仓', '仅发提醒'].map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
                          onChanged: (v) => act = v ?? '暂停买新股',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(controller: condCtrl, decoration: const InputDecoration(labelText: '触发条件（如：单周亏损达到 4.5%）', isDense: true)),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () {
              final name = nameCtrl.text.trim().isEmpty ? '自定义保护防线' : nameCtrl.text.trim();
              final cond = condCtrl.text.trim().isEmpty ? '单周亏损 ≥ 4.5%' : condCtrl.text.trim();
              s.addRiskModule(name, cond, act, '$cond → $act');
              Navigator.pop(ctx);
            },
            child: const Text('添加这条防线'),
          ),
        ],
      ),
    );
    nameCtrl.dispose();
    condCtrl.dispose();
  }
}
