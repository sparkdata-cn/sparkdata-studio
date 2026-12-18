import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../api.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import '../widgets/studio_charts.dart';
import '../widgets/studio_fx.dart';

/// 1. 总览（纯总览只读视图：3 张核心 KPI + 左大盘趋势与收益 / 右「我的股票池」直展最多 8 只超 8 只滚动）：
/// - 不提供搜索、增加及删减交互；股票池名单与「投资研究部」确认结果 1:1 拉齐
/// - 「我的股票池」右上角提供醒目「配置」按钮，点击跳转「投资研究部」
class OverviewPage extends StatefulWidget {
  final StudioStore store;
  final StudioPalette p;

  const OverviewPage({super.key, required this.store, required this.p});

  @override
  State<OverviewPage> createState() => _OverviewPageState();
}

class _OverviewPageState extends State<OverviewPage> {
  final ScrollController _poolScrollCtrl = ScrollController();

  @override
  void dispose() {
    _poolScrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final p = widget.p;
    final ov = s.overview;
    final eq = (ov['equity_curve'] as List?)?.map((e) => (e as num).toDouble()).toList() ?? const <double>[];
    final bench = (ov['benchmark_curve'] as List?)?.map((e) => (e as num).toDouble()).toList() ?? const <double>[];
    final curveDates = (ov['curve_dates'] as List?)?.map((e) => '$e').toList() ?? const <String>[];
    final regimeCode = '${ov['regime_code'] ?? 'pending'}';
    final curveMode = '${ov['curve_mode'] ?? 'empty'}';
    final benchSym = '${ov['benchmark_symbol'] ?? ''}';
    final modules = objects(s.dataHub['modules']);
    final litCount = modules.isEmpty ? 1 : modules.where((m) => m['enabled'] == true).length;
    final totalMod = modules.isEmpty ? 8 : modules.length;
    final netExpPct = (s.risk['net_exposure_pct'] as num? ?? ov['net_exposure_pct'] as num? ?? 0).toInt();
    final cashBufPct = (s.risk['cash_buffer_pct'] as num? ?? (100 - netExpPct)).toInt().clamp(0, 100);
    final activeGear = s.risk['active_gear'] is JsonMap ? s.risk['active_gear'] as JsonMap : <String, dynamic>{};
    final gearCapPct = (activeGear['max_exposure_pct'] as num? ?? ov['regime_cap_pct'] as num? ?? 85).toInt();
    final gearL1 = (activeGear['l1_dd_pct'] as num? ?? -5).abs().toDouble();
    final gearL2 = (activeGear['l2_dd_pct'] as num? ?? -8).abs().toDouble();
    final gearL3 = (activeGear['l3_dd_pct'] as num? ?? -12).abs().round();
    final ddPct = (ov['drawdown_pct'] as num? ?? s.risk['drawdown_pct'] as num? ?? 0.0).toDouble();
    final cbLv = ddPct.abs() >= gearL3 ? 'L3' : (ddPct.abs() >= gearL2 ? 'L2' : (ddPct.abs() >= gearL1 ? 'L1' : 'L0'));
    final shadowEqNum = (s.execution['total_equity_yuan'] as num? ?? ov['shadow_equity'] as num? ?? 1000000.0).toDouble();
    final shadowCashNum = (s.execution['cash_yuan'] as num? ?? shadowEqNum).toDouble();
    final actualCashPct = shadowEqNum > 0
        ? ((shadowCashNum / shadowEqNum) * 100.0).round().clamp(0, 100)
        : cashBufPct;
    final shadowEqStr = '¥${shadowEqNum.round().toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},')}';
    final totalRetNum = (ov['shadow_total_return_pct'] as num? ?? 0.0).toDouble();
    final posCount = objects(s.execution['positions']).length;
    final hasDualCurves = eq.length >= 2 && bench.length >= 2;
    final excessPct = hasDualCurves ? ((eq.last - bench.last) * 100.0) : 0.0;
    final benchRetPct = bench.length >= 2 ? ((bench.last - 1.0) * 100.0) : 0.0;
    final ds = s.datasourceHealth;
    final dsTone = s.datasourceTone;
    final unlockedCnt = (ds['unlocked_count'] as num?)?.toInt() ?? litCount;
    final hubFault = s.dataHubState == 'fault' || dsTone == 'red';
    final hubRunning = s.dataHubState == 'running' || s.hubTransferring;
    final cbBadgeText = cbLv == 'L0'
        ? '安全正常'
        : (cbLv == 'L3' ? '触清仓线' : (cbLv == 'L2' ? '暂停新买' : '轻度预警'));
    final hubBadgeText = hubRunning
        ? '采集中'
        : (hubFault
            ? '连接异常'
            : (dsTone == 'green' ? '✓ $unlockedCnt/$totalMod 全通' : '已开 $unlockedCnt/$totalMod'));
    final hubTone = hubRunning ? 'cyan' : dsTone;
    final upCol = p.pnlUp(s.pnlIntl);
    final dnCol = p.pnlDown(s.pnlIntl);
    final upSoft = upCol.withValues(alpha: p.isDark ? 0.16 : 0.11);
    final dnSoft = dnCol.withValues(alpha: p.isDark ? 0.16 : 0.11);

    // 严格只展示「投资研究部」确认的我的股票池（in_pool == true）
    final stockPool = s.stockPoolSymbols;
    final runningStrategies = s.strategies.where((e) => e['status'] == 'ACTIVE').toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(26, 16, 26, 20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1420),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ==================== 第 1 段：顶部 4 卡并排（模拟盘总资产 / 行情数据通道 / 防亏红线 / 当前运行交易策略） ====================
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _kpiCard(
                        p,
                        title: '模拟盘总资产',
                        badge: MiniTag(
                          text: '${totalRetNum >= 0 ? '+' : ''}${totalRetNum.toStringAsFixed(2)}%',
                          bg: totalRetNum >= 0 ? upSoft : dnSoft,
                          fg: totalRetNum >= 0 ? upCol : dnCol,
                        ),
                        mainText: shadowEqStr,
                        sub: '剩现金 $actualCashPct% · 持股 $posCount 只',
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: InkWell(
                        onTap: () => s.selectNav(1),
                        borderRadius: BorderRadius.circular(12),
                        child: _kpiCard(
                          p,
                          title: '行情数据通道',
                          badge: MiniTag.tone(p, hubBadgeText, hubTone),
                          mainText: '$unlockedCnt/$totalMod',
                          mainSuffix: ' 个模块已通',
                          sub: s.isMarketAuthenticated
                              ? '本机缓存复用 · 反复测策略不耗额'
                              : '免费日线可用 · 按需解锁深度模块',
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: _kpiCard(
                        p,
                        title: '防亏红线',
                        badge: MiniTag.tone(p, cbBadgeText, cbLv == 'L0' ? 'green' : 'red'),
                        mainText: '${ddPct.toStringAsFixed(1)}%',
                        mainSuffix: ' / -$gearL3%底线',
                        sub: '已买仓位 $netExpPct% · 最多买 $gearCapPct%',
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: _ComputeMatrixKpiCard(
                        key: const Key('overview_running_engine_card'),
                        p: p,
                        runningStrategies: runningStrategies,
                        onTapManage: () => s.selectNav(3),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              // ==================== 第 2 段：宽敞双栏主舞台（左 58% 大盘趋势与收益 ｜ 右 42% 我的股票池） ====================
              SizedBox(
                height: 492,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 左窗 58%：大盘趋势与收益（近 90 天）
                    Expanded(
                      flex: 58,
                      child: StudioPanel(
                        p: p,
                        padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    '大盘趋势与收益（近 90 天）',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: StudioType.card(p),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  hasDualCurves
                                      ? '比死拿多赚 ${excessPct >= 0 ? '+' : ''}${excessPct.toStringAsFixed(2)}%'
                                      : (bench.length >= 2
                                          ? '参考股 ${benchRetPct >= 0 ? '+' : ''}${benchRetPct.toStringAsFixed(2)}%'
                                          : '待更新'),
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: hasDualCurves
                                        ? (excessPct >= 0 ? upCol : p.textSecondary)
                                        : (bench.length >= 2
                                            ? (benchRetPct >= 0 ? upCol : dnCol)
                                            : p.textMuted),
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Expanded(
                              child: Regime90Chart(
                                p: p,
                                equity: eq,
                                benchmark: bench,
                                dates: curveDates,
                                regimeCode: regimeCode,
                                curveMode: curveMode,
                                benchmarkSymbol: benchSym,
                                onGoDataHub: () => s.selectNav(1),
                                lineColor: p.emerald,
                                height: 270,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Container(
                              padding: const EdgeInsets.only(top: 9),
                              decoration: BoxDecoration(border: Border(top: BorderSide(color: p.borderSubtle))),
                              child: Row(
                                children: [
                                  Expanded(child: _regimeChip(p, '☀ 偏强', '85%', regimeCode == 'bull')),
                                  const SizedBox(width: 6),
                                  Expanded(child: _regimeChip(p, '⛅ 横盘', '65%', regimeCode == 'sideways')),
                                  const SizedBox(width: 6),
                                  Expanded(child: _regimeChip(p, '🌩 震荡', '45%', regimeCode == 'volatile')),
                                  const SizedBox(width: 6),
                                  Expanded(child: _regimeChip(p, '🌧 走弱', '20%', regimeCode == 'bear')),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 18),

                    // 右窗 42%：我的股票池（只读展示，与投资研究部拉齐；直展最多 8 只，超 8 只下拉滚轮；右上醒目「配置」跳投资研究部）
                    Expanded(
                      flex: 42,
                      child: Container(
                        key: const Key('overview_stock_pool_card'),
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            center: const Alignment(0.75, -0.85),
                            radius: 1.1,
                            colors: [p.emeraldSoft, p.surface],
                          ),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: p.emeraldLine),
                          boxShadow: p.isDark
                              ? null
                              : const [BoxShadow(color: Color(0x0F16181D), blurRadius: 12, offset: Offset(0, 3))],
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text('🎯 我的股票池', style: StudioType.card(p)),
                                    const SizedBox(width: 8),
                                    Text(
                                      '${stockPool.length} 只',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w800,
                                        color: p.emerald,
                                        fontFeatures: const [FontFeature.tabularFigures()],
                                      ),
                                    ),
                                  ],
                                ),
                                StudioBtn(
                                  key: const Key('overview_pool_config_btn'),
                                  p: p,
                                  label: '⚙ 配置',
                                  variant: 'cta',
                                  padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 7),
                                  onTap: () => s.selectNav(6),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Expanded(
                              child: stockPool.isEmpty
                                  ? Center(
                                      child: Text(
                                        '当前股票池为空，请点击右上角「配置」前往投资研究添加',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(fontSize: 13, color: p.textMuted),
                                      ),
                                    )
                                  : Scrollbar(
                                      controller: _poolScrollCtrl,
                                      thumbVisibility: stockPool.length > 8,
                                      child: ListView.separated(
                                        controller: _poolScrollCtrl,
                                        padding: EdgeInsets.only(right: stockPool.length > 8 ? 8 : 0),
                                        itemCount: stockPool.length,
                                        separatorBuilder: (_, __) => const SizedBox(height: 6),
                                        itemBuilder: (context, idx) {
                                          final item = stockPool[idx];
                                          final sym = '${item['symbol'] ?? ''}';
                                          final shortCode = sym.contains(':') ? sym.split(':').last : sym;
                                          final isWarn = item['silent_window'] == true || item['warn'] == true;
                                          final rawPx = '${item['price'] ?? ''}'.trim();
                                          final hasQuote = rawPx.isNotEmpty && rawPx != '—' && rawPx != '0' && rawPx != '0.00';
                                          final chgStr = '${item['chg'] ?? ''}'.trim();
                                          final chgNeg = item['is_neg'] == true || chgStr.startsWith('-');

                                          return InkWell(
                                            onTap: () {
                                              s.loadResearch(sym);
                                              s.selectNav(6);
                                            },
                                            borderRadius: BorderRadius.circular(8),
                                            child: Container(
                                              height: 44,
                                              padding: const EdgeInsets.symmetric(horizontal: 12),
                                              decoration: BoxDecoration(
                                                color: p.elevated,
                                                borderRadius: BorderRadius.circular(8),
                                                border: Border.all(color: p.borderSubtle),
                                              ),
                                              child: Row(
                                                children: [
                                                  StudioDot(color: isWarn ? p.amber : p.emerald, size: 7),
                                                  const SizedBox(width: 9),
                                                  Expanded(
                                                    child: Text.rich(
                                                      TextSpan(
                                                        children: [
                                                          TextSpan(
                                                            text: '${item['name'] ?? sym}',
                                                            style: TextStyle(fontSize: 13.8, fontWeight: FontWeight.w700, color: p.textPrimary),
                                                          ),
                                                          TextSpan(
                                                            text: '  $shortCode',
                                                            style: TextStyle(
                                                              fontSize: 12.2,
                                                              color: p.textMuted,
                                                              fontFeatures: const [FontFeature.tabularFigures()],
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                  const SizedBox(width: 8),
                                                  if (hasQuote) ...[
                                                    Text(
                                                      '¥$rawPx',
                                                      style: TextStyle(
                                                        fontSize: 13,
                                                        fontWeight: FontWeight.w700,
                                                        color: p.textPrimary,
                                                        fontFeatures: const [FontFeature.tabularFigures()],
                                                      ),
                                                    ),
                                                    if (chgStr.isNotEmpty && chgStr != '—') ...[
                                                      const SizedBox(width: 7),
                                                      Text(
                                                        chgStr,
                                                        style: TextStyle(
                                                          fontSize: 12.2,
                                                          fontWeight: FontWeight.w700,
                                                          color: chgNeg ? dnCol : upCol,
                                                          fontFeatures: const [FontFeature.tabularFigures()],
                                                        ),
                                                      ),
                                                    ],
                                                  ] else
                                                    Text(
                                                      '—',
                                                      style: TextStyle(fontSize: 12.5, color: p.textMuted),
                                                    ),
                                                ],
                                              ),
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              ComplianceDisclaimerBar(p: p),
            ],
          ),
        ),
      ),
    );
  }

  Widget _kpiCard(
    StudioPalette p, {
    required String title,
    required Widget badge,
    required String mainText,
    String? mainSuffix,
    Color? mainColor,
    required String sub,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.borderSubtle),
        boxShadow: p.isDark
            ? null
            : const [BoxShadow(color: Color(0x0E16181D), blurRadius: 10, offset: Offset(0, 3))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(child: Text(title, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.textMuted))),
              const SizedBox(width: 6),
              badge,
            ],
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: RichText(
              maxLines: 1,
              text: TextSpan(
                style: TextStyle(
                  fontFamily: 'NotoSansSC',
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: mainColor ?? p.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
                children: [
                  TextSpan(text: mainText),
                  if (mainSuffix != null)
                    TextSpan(
                      text: mainSuffix,
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: p.textMuted),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: p.textSecondary)),
        ],
      ),
    );
  }

  Widget _regimeChip(StudioPalette p, String label, String pct, bool active) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5.5),
      decoration: BoxDecoration(
        color: active ? p.emeraldSoft : p.elevated,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: active ? p.emeraldLine : p.borderSubtle),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, fontWeight: active ? FontWeight.w700 : FontWeight.w500, color: active ? p.textPrimary : p.textMuted),
            ),
          ),
          Text(
            pct,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: active ? p.emerald : p.textMuted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// 总览顶部第 4 张核心 KPI 卡：「当前运行交易策略」
/// - 600 颗三层纯白微粒子 3D 慢速呼吸球（无自转，粒子疏密适中、星芒清晰）：
///   - 运行中（N > 0）：400 外球面 + 130 算力内核 + 70 外层星尘，纯白色微粒子以 6.8 秒慢节律由内向外层层缩涨呼吸；
///   - 静默态（N == 0）：动画完全停止（0 功耗），呈现冷灰静态 3D 微粒子球体轮廓，显示 `0 个`。
class _ComputeMatrixKpiCard extends StatefulWidget {
  final StudioPalette p;
  final List<JsonMap> runningStrategies;
  final VoidCallback onTapManage;

  const _ComputeMatrixKpiCard({
    super.key,
    required this.p,
    required this.runningStrategies,
    required this.onTapManage,
  });

  @override
  State<_ComputeMatrixKpiCard> createState() => _ComputeMatrixKpiCardState();
}

class _ComputeMatrixKpiCardState extends State<_ComputeMatrixKpiCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  bool get _isRunning => widget.runningStrategies.isNotEmpty;

  @override
  void initState() {
    super.initState();
    // 6.8 秒一次完整深沉吸气/呼气周期（慢节律纯呼吸）
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 6800));
    if (_isRunning) {
      _ctrl.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant _ComputeMatrixKpiCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_isRunning && !_ctrl.isAnimating) {
      _ctrl.repeat();
    } else if (!_isRunning && _ctrl.isAnimating) {
      _ctrl.stop();
      _ctrl.value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduce && _ctrl.isAnimating) {
      _ctrl.stop();
    } else if (!reduce && _isRunning && !_ctrl.isAnimating) {
      _ctrl.repeat();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    final count = widget.runningStrategies.length;
    final active = count > 0;
    final names = widget.runningStrategies
        .map((e) => '${e['name'] ?? ''}'.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final subText = !active
        ? '点击前往运行中心启动 ›'
        : (names.length == 1 ? names.first : '${names.first} 等 $count 个运行中');

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: widget.onTapManage,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            gradient: active
                ? (p.isDark
                    ? const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFF06131D), Color(0xFF0A1026), Color(0xFF051C1F)],
                      )
                    : const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFF091B26), Color(0xFF101730), Color(0xFF082426)],
                      ))
                : null,
            color: active ? null : p.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: active ? const Color(0x9E2DD4BF) : p.borderSubtle,
              width: active ? 1.25 : 1.0,
            ),
            boxShadow: active
                ? const [
                    BoxShadow(color: Color(0x3310B981), blurRadius: 18, offset: Offset(0, 3)),
                  ]
                : (p.isDark
                    ? null
                    : const [BoxShadow(color: Color(0x0E16181D), blurRadius: 10, offset: Offset(0, 3))]),
          ),
          child: Stack(
            children: [
              // 右侧 600 颗纯白微粒子 3D 慢速呼吸球（不自转，疏密通透、星芒清澈）
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedBuilder(
                    animation: _ctrl,
                    builder: (_, __) => CustomPaint(
                      painter: _MicroParticle3DBreathingSpherePainter(
                        phase: _ctrl.value,
                        active: active,
                        intensity: count.clamp(1, 6),
                        isDark: p.isDark,
                      ),
                    ),
                  ),
                ),
              ),

              // 左侧极轻暗幕渐隐衬底，让文字清晰沉稳、微粒子在右侧神秘跃动
              if (active)
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: 146,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.centerLeft,
                          end: Alignment.centerRight,
                          colors: [
                            const Color(0xD906131D),
                            const Color(0x8806131D),
                            const Color(0x0006131D),
                          ],
                          stops: const [0.0, 0.62, 1.0],
                        ),
                      ),
                    ),
                  ),
                ),

              // 前景核心读数（已彻底删除「算力运行」四字，右上仅留纯净状态光点）
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Text(
                            '当前运行交易策略',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: active ? const Color(0xFFCCFBF1) : p.textMuted,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        if (active)
                          const HighVisRunningBeacon(size: 7.5, color: Color(0xFF00FFA3))
                        else
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: p.textMuted.withValues(alpha: 0.38),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          '$count',
                          key: const Key('overview_running_count_text'),
                          style: TextStyle(
                            fontSize: 25,
                            fontWeight: FontWeight.w900,
                            color: active ? const Color(0xFF5EEAD4) : p.textMuted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            shadows: active
                                ? const [Shadow(color: Color(0xB314B8A6), blurRadius: 14)]
                                : null,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '个',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: active ? const Color(0xFF99F6E4) : p.textMuted,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      subText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                        color: active ? const Color(0xFFD1FAE5) : p.textSecondary,
                      ),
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
}

/// 纯白微粒子组成的 3D 慢速纯呼吸球绘制器（600 颗三层空间微粒子，不自转，疏密黄金比例）：
/// - 外层主球面 400 颗斐波那契微粒子 + 内层算力核心球 130 颗 + 外层悬浮星尘 70 颗，颗颗清晰通透不糊成团；
/// - 纯白微粒子靠 Z-depth 明暗景深、尺寸层次与柔和银白芯光呈现出高级立体呼吸质感；
/// - 静态预旋转并按 Z-depth 预排序，每帧零旋转/零排序开销，6.8 秒慢节律丝滑呼吸；
/// - 静默态（0 个策略）：完全静止零消耗，呈现淡灰冷白休眠 3D 球体轮廓。
class _MicroParticle3DBreathingSpherePainter extends CustomPainter {
  final double phase;
  final bool active;
  final int intensity;
  final bool isDark;

  const _MicroParticle3DBreathingSpherePainter({
    required this.phase,
    required this.active,
    required this.intensity,
    required this.isDark,
  });

  /// 预计算并已按 Z 深度由远及近排序的 600 颗 3D 纯白微粒子（固定优雅视角，无自转）
  static final _PrecomputedBreathSphere _mesh = _buildStaticSortedDenseSphere();

  static _PrecomputedBreathSphere _buildStaticSortedDenseSphere() {
    final pts = <({double rx, double ry, double rz, double origY, int layer, int colorSeed})>[];
    final goldenAngle = math.pi * (3.0 - math.sqrt(5.0));

    // 固定静谧 3D 观赏倾角（不自转）
    const rotY = 0.48;
    const tiltX = 0.34;
    const tiltZ = -0.15;
    final cosY = math.cos(rotY);
    final sinY = math.sin(rotY);
    final cosX = math.cos(tiltX);
    final sinX = math.sin(tiltX);
    final cosZ = math.cos(tiltZ);
    final sinZ = math.sin(tiltZ);

    void addRotated(double x0, double y0, double z0, double origY, int layer, int seed) {
      final x1 = x0 * cosY + z0 * sinY;
      final z1 = -x0 * sinY + z0 * cosY;
      final y1 = y0;

      final y2 = y1 * cosX - z1 * sinX;
      final z2 = y1 * sinX + z1 * cosX;
      final x2 = x1;

      final x3 = x2 * cosZ - y2 * sinZ;
      final y3 = x2 * sinZ + y2 * cosZ;
      final z3 = z2;

      pts.add((rx: x3, ry: y3, rz: z3, origY: origY, layer: layer, colorSeed: seed));
    }

    // 1) 外层主球面微粒子：400 颗（在 80px 球径下疏密通透、颗颗分明）
    const mainCount = 400;
    for (int i = 0; i < mainCount; i++) {
      final y = 1.0 - ((i + 0.5) / mainCount) * 2.0;
      final r = math.sqrt(math.max(0.0, 1.0 - y * y));
      final theta = goldenAngle * i;
      addRotated(math.cos(theta) * r, y, math.sin(theta) * r, y, 0, i);
    }

    // 2) 内层算力核心球：130 颗（半径 0.55，增强 3D 纵深与呼吸律动核心）
    const coreCount = 130;
    const coreShell = 0.55;
    for (int i = 0; i < coreCount; i++) {
      final y = 1.0 - ((i + 0.5) / coreCount) * 2.0;
      final r = math.sqrt(math.max(0.0, 1.0 - y * y));
      final theta = goldenAngle * (i * 2 + 13);
      addRotated(math.cos(theta) * r * coreShell, y * coreShell, math.sin(theta) * r * coreShell, y, 1, i + 1000);
    }

    // 3) 球外游离星尘微粒：70 颗（半径 1.14..1.30）
    const outerCount = 70;
    for (int i = 0; i < outerCount; i++) {
      final y = 1.0 - ((i + 0.5) / outerCount) * 2.0;
      final r = math.sqrt(math.max(0.0, 1.0 - y * y));
      final theta = goldenAngle * (i * 3 + 29);
      final shell = 1.14 + (i % 6) * 0.032;
      addRotated(math.cos(theta) * r * shell, y * shell, math.sin(theta) * r * shell, y, 2, i + 2000);
    }

    // 严格按 Z 深度由远及近预排序一次
    pts.sort((a, b) => a.rz.compareTo(b.rz));

    // 预索引正面主球稀疏邻近发丝连线（纯白极淡连丝，随呼吸同步伸缩）
    final frontIdx = <int>[];
    int step = 0;
    for (int i = 0; i < pts.length; i++) {
      final pt = pts[i];
      if (pt.layer == 0 && pt.rz > 0.36) {
        if (step % 2 == 0) {
          frontIdx.add(i);
        }
        step++;
      }
    }
    final links = <(int, int, double)>[];
    const maxUnitD2 = 0.34 * 0.34;
    for (int i = 0; i < frontIdx.length; i++) {
      final ia = frontIdx[i];
      final a = pts[ia];
      int deg = 0;
      for (int j = i + 1; j < frontIdx.length && deg < 2; j++) {
        final ib = frontIdx[j];
        final b = pts[ib];
        final dx = a.rx - b.rx;
        final dy = a.ry - b.ry;
        final dz = a.rz - b.rz;
        final d2 = dx * dx + dy * dy + dz * dz;
        if (d2 < maxUnitD2 && d2 > 0.012) {
          deg++;
          final strength = (1.0 - math.sqrt(d2) / 0.34).clamp(0.0, 1.0);
          links.add((ia, ib, strength));
        }
      }
    }

    return _PrecomputedBreathSphere(points: pts, links: links);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cx = w * 0.765;
    final cy = h * 0.515;
    final baseR = math.min(h * 0.345, 40.5);

    // 慢节律纯呼吸波形（每 6.8 秒一次深沉完整吸呼：内核先起 → 主球舒展 → 外尘轻漾）
    final tau = phase * math.pi * 2.0;
    final breathWave = active ? math.sin(tau) : 0.0; // -1 .. 1
    final coreBreathWave = active ? math.sin(tau + 0.55) : 0.0;
    final outerBreathWave = active ? math.sin(tau - 0.55) : 0.0;

    final globalBreath = active ? (1.0 + 0.165 * breathWave) : 0.90;
    final coreBreath = active ? (1.0 + 0.195 * coreBreathWave) : 0.90;
    final outerBreath = active ? (1.0 + 0.120 * outerBreathWave) : 0.90;
    final energyGlow = active ? (0.62 + 0.38 * (0.5 + 0.5 * breathWave)) : 0.0;

    // 1) 运行态：球芯柔和纯净银白呼吸微光（衬托纯白微粒子层次）
    if (active) {
      final auraR = baseR * globalBreath * 1.44;
      final auraRect = Rect.fromCircle(center: Offset(cx, cy), radius: auraR);
      canvas.drawCircle(
        Offset(cx, cy),
        auraR,
        Paint()
          ..shader = RadialGradient(
            colors: [
              Color.fromARGB((74 * energyGlow).round(), 255, 255, 255),
              Color.fromARGB((34 * energyGlow).round(), 226, 232, 240),
              Color.fromARGB((14 * energyGlow).round(), 148, 163, 184),
              const Color(0x0006131D),
            ],
            stops: const [0.0, 0.36, 0.70, 1.0],
          ).createShader(auraRect),
      );
    }

    const camDist = 3.15;
    final pts = _mesh.points;
    final count = pts.length;
    final sxList = List<double>.filled(count, 0.0);
    final syList = List<double>.filled(count, 0.0);
    final depthList = List<double>.filled(count, 0.0);
    final rList = List<double>.filled(count, 0.0);
    final alphaList = List<double>.filled(count, 0.0);

    final breathBoost = active ? (0.80 + 0.20 * (0.5 + 0.5 * breathWave)) : 1.0;

    for (int i = 0; i < count; i++) {
      final pt = pts[i];
      final layer = pt.layer;

      // 纯呼吸缩放（附带极舒缓的球面弹性微涟漪，完全不自转）
      final double radScale;
      if (!active) {
        radScale = globalBreath;
      } else if (layer == 1) {
        final ripple = 1.0 + 0.032 * math.sin(tau + 0.55 - pt.origY * 2.2);
        radScale = coreBreath * ripple;
      } else if (layer == 2) {
        radScale = outerBreath * (1.0 + 0.025 * math.cos(tau - 0.55 + pt.colorSeed * 0.13));
      } else {
        final ripple = 1.0 + 0.030 * math.sin(tau - pt.origY * 2.4);
        radScale = globalBreath * ripple;
      }

      final x = pt.rx * radScale;
      final y = pt.ry * radScale;
      final z = pt.rz * radScale;

      final persp = camDist / (camDist - z * 0.85);
      sxList[i] = cx + x * baseR * persp;
      syList[i] = cy + y * baseR * persp;

      final depth = ((z + 1.48) / 2.96).clamp(0.0, 1.0);
      depthList[i] = depth;

      if (!active) {
        if (layer == 2) {
          alphaList[i] = (0.08 + depth * 0.12).clamp(0.0, 1.0);
          rList[i] = 0.34 + depth * 0.34;
        } else if (layer == 1) {
          alphaList[i] = (0.12 + depth * 0.22).clamp(0.0, 1.0);
          rList[i] = 0.36 + depth * 0.42;
        } else {
          alphaList[i] = (0.12 + depth * 0.34).clamp(0.0, 1.0);
          rList[i] = 0.38 + depth * 0.50;
        }
      } else {
        // 舒缓纯白星芒微烁（慢频不噪）
        final twinkle = 0.72 + 0.28 * math.sin(tau * 2.0 + pt.colorSeed * 1.618);
        if (layer == 2) {
          alphaList[i] = ((0.14 + depth * 0.44) * twinkle * breathBoost).clamp(0.0, 1.0);
          rList[i] = 0.34 + depth * 0.46;
        } else if (layer == 1) {
          alphaList[i] = ((0.22 + depth * 0.58) * twinkle * breathBoost).clamp(0.0, 1.0);
          rList[i] = (0.38 + depth * 0.56) * (0.94 + 0.10 * coreBreathWave);
        } else {
          alphaList[i] = ((0.15 + depth * 0.82) * twinkle * breathBoost).clamp(0.0, 1.0);
          rList[i] = (0.40 + depth * 0.72) * (0.93 + 0.10 * breathWave);
        }
      }
    }

    // 复用 Paint 实例，纯白微粒子 60fps 丝滑渲染
    final linePaint = Paint()..strokeWidth = 0.40;
    final glowPaint = Paint()..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.8);
    final dotPaint = Paint();
    final Color baseParticleColor = active
        ? Colors.white
        : (isDark ? const Color(0xFFCBD5E1) : const Color(0xFF64748B));

    // 2) 运行态：正面极轻纯白发丝连线（随球体慢呼吸同步舒展收缩）
    if (active) {
      for (final link in _mesh.links) {
        final ia = link.$1;
        final ib = link.$2;
        final wAlpha = link.$3 * 0.17 * energyGlow;
        linePaint.color = Colors.white.withValues(alpha: wAlpha.clamp(0.0, 0.20));
        canvas.drawLine(Offset(sxList[ia], syList[ia]), Offset(sxList[ib], syList[ib]), linePaint);
      }
    }

    // 3) 按预排好的 Z-depth 顺序逐颗绘制 600 颗纯白微粒子
    for (int i = 0; i < count; i++) {
      final pos = Offset(sxList[i], syList[i]);
      final r = rList[i];
      final a = alphaList[i];
      if (active && pts[i].layer != 2 && depthList[i] > 0.76 && a > 0.58 && (i % 3 == 0)) {
        glowPaint.color = Colors.white.withValues(alpha: a * 0.26);
        canvas.drawCircle(pos, r * 2.4, glowPaint);
      }
      dotPaint.color = baseParticleColor.withValues(alpha: a);
      canvas.drawCircle(pos, r, dotPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _MicroParticle3DBreathingSpherePainter oldDelegate) =>
      oldDelegate.phase != phase ||
      oldDelegate.active != active ||
      oldDelegate.intensity != intensity ||
      oldDelegate.isDark != isDark;
}

class _PrecomputedBreathSphere {
  final List<({double rx, double ry, double rz, double origY, int layer, int colorSeed})> points;
  final List<(int, int, double)> links;

  const _PrecomputedBreathSphere({required this.points, required this.links});
}
