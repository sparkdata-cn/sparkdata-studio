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
/// - 自由形态纯白微粒子有机呼吸云 + AI 神经网络脉冲连线：
///   - 运行中（N > 0）：约 460 颗纯白微粒子以自由有机流形随呼吸相位缓舒聚散（不锁死球形），叠加以 28 枚神经枢纽与 66 条突触连线构成的 AI 神经网络，沿突触实时传导光脉冲并点亮神经元星芒；
///   - 静默态（N == 0）：动画完全停止（0 功耗），呈现冷灰静态自由形态神经点阵轮廓，显示 `0 个`。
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
    // 8.4 秒一次完整自由呼吸与神经网络脉冲大周期（沉稳神秘不焦躁）
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 8400));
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
              // 右侧自由形态纯白微粒子呼吸云 + AI 神经网络突触脉冲动效
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedBuilder(
                    animation: _ctrl,
                    builder: (_, __) => CustomPaint(
                      painter: _FreeformNeuralBreathingCloudPainter(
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

/// 自由形态纯白微粒子呼吸云 + AI 神经网络突触脉冲绘制器：
/// - 取消固定圆球轮廓，改为由多谐波有机流体变形场驱动的 3D 自由形态微粒子星云（呼吸时沿多方向自然拉伸、聚散、舒卷）；
/// - 叠加 28 枚 AI 神经枢纽节点与 66 条动态突触通路，实时沿连线传导多路白色/冰青神经脉冲光粒，信号抵达节点时瞬时激活星芒；
/// - 静默态（0 个策略）：完全静止零消耗，定格为冷灰静态自由形态神经网络点阵。
class _FreeformNeuralBreathingCloudPainter extends CustomPainter {
  final double phase;
  final bool active;
  final int intensity;
  final bool isDark;

  const _FreeformNeuralBreathingCloudPainter({
    required this.phase,
    required this.active,
    required this.intensity,
    required this.isDark,
  });

  static final _PrecomputedNeuralCloud _mesh = _buildOrganicNeuralCloud();

  static _PrecomputedNeuralCloud _buildOrganicNeuralCloud() {
    final pts = <_CloudParticle>[];
    final goldenAngle = math.pi * (3.0 - math.sqrt(5.0));

    // 有机空间观赏倾角（略扁横向铺展，适配右侧宽画幅且摆脱呆板圆球轮廓）
    const rotY = 0.42;
    const tiltX = 0.28;
    const tiltZ = -0.18;
    final cosY = math.cos(rotY);
    final sinY = math.sin(rotY);
    final cosX = math.cos(tiltX);
    final sinX = math.sin(tiltX);
    final cosZ = math.cos(tiltZ);
    final sinZ = math.sin(tiltZ);

    ({double rx, double ry, double rz}) rotate3d(double x0, double y0, double z0) {
      final x1 = x0 * cosY + z0 * sinY;
      final z1 = -x0 * sinY + z0 * cosY;
      final y1 = y0;

      final y2 = y1 * cosX - z1 * sinX;
      final z2 = y1 * sinX + z1 * cosX;
      final x2 = x1;

      final x3 = x2 * cosZ - y2 * sinZ;
      final y3 = x2 * sinZ + y2 * cosZ;
      final z3 = z2;
      return (rx: x3, ry: y3, rz: z3);
    }

    // 1) 自由形态有机微粒子星云（370 颗）：通过三组多谐波流形扭转，生成如思维星云般的自由有机轮廓
    const cloudCount = 370;
    for (int i = 0; i < cloudCount; i++) {
      final t = (i + 0.5) / cloudCount;
      final u = 1.0 - t * 2.0; // -1..1
      final baseR = math.sqrt(math.max(0.0, 1.0 - u * u));
      final theta = goldenAngle * i;
      final phi = math.acos(u.clamp(-1.0, 1.0));

      // 打破球形：多谐波有机囊瓣 + 横向展翼 + 丝状触须层次
      final lobe = 0.86 +
          0.26 * math.sin(theta * 2.0 + phi * 1.7) +
          0.18 * math.cos(theta * 3.0 - phi * 2.3) +
          0.11 * math.sin(phi * 4.0 + i * 0.19);
      final shell = (i % 5 == 0) ? (0.45 + (i % 7) * 0.08) : lobe;
      final x0 = math.cos(theta) * baseR * shell * 1.38; // 横向自由舒展
      final y0 = u * shell * 0.94 + 0.12 * math.sin(theta * 2.0);
      final z0 = math.sin(theta) * baseR * shell * 0.98;
      final rot = rotate3d(x0, y0, z0);
      pts.add(_CloudParticle(
        rx: rot.rx,
        ry: rot.ry,
        rz: rot.rz,
        theta: theta,
        phi: phi,
        seed: i,
        role: (i % 5 == 0) ? 1 : 0, // 0=自由星云微粒 | 1=内层漂浮微粒 | 2=AI 神经枢纽节点
      ));
    }

    // 2) 游离触须星尘（62 颗）：在自由星云边缘若即若离飘散，增强无边界呼吸感
    const wispCount = 62;
    for (int i = 0; i < wispCount; i++) {
      final u = 1.0 - ((i + 0.5) / wispCount) * 2.0;
      final baseR = math.sqrt(math.max(0.0, 1.0 - u * u));
      final theta = goldenAngle * (i * 3 + 17);
      final phi = math.acos(u.clamp(-1.0, 1.0));
      final shell = 1.18 + (i % 5) * 0.09 + 0.14 * math.sin(theta * 3.0);
      final rot = rotate3d(
        math.cos(theta) * baseR * shell * 1.46,
        u * shell * 0.98,
        math.sin(theta) * baseR * shell * 0.88,
      );
      pts.add(_CloudParticle(
        rx: rot.rx,
        ry: rot.ry,
        rz: rot.rz,
        theta: theta,
        phi: phi,
        seed: i + 1000,
        role: 3, // 3=边缘游离星尘
      ));
    }

    // 3) 28 枚 AI 神经网络核心枢纽节点（内核 6 + 中继隐层 12 + 外感知层 10）
    final neuronIndices = <int>[];
    final layerCounts = [(6, 0.34), (12, 0.78), (10, 1.16)];
    int nSeed = 2000;
    for (final (cnt, rad) in layerCounts) {
      for (int i = 0; i < cnt; i++) {
        final u = 1.0 - ((i + 0.5) / cnt) * 2.0;
        final baseR = math.sqrt(math.max(0.0, 1.0 - u * u));
        final theta = goldenAngle * (i * 2 + cnt * 5);
        final phi = math.acos(u.clamp(-1.0, 1.0));
        final organic = rad * (0.92 + 0.18 * math.sin(theta * 2.0 + phi));
        final rot = rotate3d(
          math.cos(theta) * baseR * organic * 1.36,
          u * organic * 0.92,
          math.sin(theta) * baseR * organic * 0.96,
        );
        pts.add(_CloudParticle(
          rx: rot.rx,
          ry: rot.ry,
          rz: rot.rz,
          theta: theta,
          phi: phi,
          seed: nSeed++,
          role: 2,
        ));
      }
    }

    // 按静态 Z 深度预排，零帧排序开销
    pts.sort((a, b) => a.rz.compareTo(b.rz));
    for (int i = 0; i < pts.length; i++) {
      if (pts[i].role == 2) {
        neuronIndices.add(i);
      }
    }

    // 构筑 AI 神经网络突触拓扑（每个神经节点连向最近的 2~3 个相邻神经元，形成密集又通透的神经网络）
    final synapses = <_NeuralSynapse>[];
    final edgeSet = <int>{};
    for (int i = 0; i < neuronIndices.length; i++) {
      final ia = neuronIndices[i];
      final a = pts[ia];
      final dists = <(double, int)>[];
      for (int j = 0; j < neuronIndices.length; j++) {
        if (i == j) continue;
        final ib = neuronIndices[j];
        final b = pts[ib];
        final dx = a.rx - b.rx;
        final dy = a.ry - b.ry;
        final dz = a.rz - b.rz;
        dists.add((dx * dx + dy * dy + dz * dz, ib));
      }
      dists.sort((x, y) => x.$1.compareTo(y.$1));
      int linked = 0;
      for (final (d2, ib) in dists) {
        if (linked >= 3) break;
        if (d2 > 1.55) break;
        final lo = math.min(ia, ib);
        final hi = math.max(ia, ib);
        final key = lo * 10000 + hi;
        if (edgeSet.add(key)) {
          synapses.add(_NeuralSynapse(
            from: ia,
            to: ib,
            speedMul: 1 + (synapses.length % 3),
            phaseOffset: (synapses.length * 0.173) % 1.0,
            isCyanPulse: synapses.length % 3 == 0,
          ));
          linked++;
        }
      }
    }

    // 稀疏微粒子丝网连接（仅部分高景深微粒子，衬托神经网络层次）
    final microLinks = <(int, int, double)>[];
    final cloudFront = <int>[];
    for (int i = 0; i < pts.length; i++) {
      if (pts[i].role == 0 && pts[i].rz > 0.12 && (pts[i].seed % 4 == 0)) {
        cloudFront.add(i);
      }
    }
    for (int i = 0; i < cloudFront.length; i++) {
      final ia = cloudFront[i];
      final a = pts[ia];
      int deg = 0;
      for (int j = i + 1; j < cloudFront.length && deg < 2; j++) {
        final ib = cloudFront[j];
        final b = pts[ib];
        final dx = a.rx - b.rx;
        final dy = a.ry - b.ry;
        final dz = a.rz - b.rz;
        final d2 = dx * dx + dy * dy + dz * dz;
        if (d2 < 0.24 && d2 > 0.015) {
          deg++;
          microLinks.add((ia, ib, (1.0 - math.sqrt(d2) / 0.49).clamp(0.0, 1.0)));
        }
      }
    }

    return _PrecomputedNeuralCloud(
      points: pts,
      neuronIndices: neuronIndices,
      synapses: synapses,
      microLinks: microLinks,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cx = w * 0.725;
    final cy = h * 0.52;
    final baseR = math.min(h * 0.34, 38.0);

    final tau = phase * math.pi * 2.0;
    final breathMain = active ? math.sin(tau) : 0.0;
    final breathCross = active ? math.cos(tau * 2.0) : 0.0;
    final energyGlow = active ? (0.64 + 0.36 * (0.5 + 0.5 * breathMain)) : 0.0;

    // 1) 运行态：自由非对称极光核辉（随自由呼吸轻微漂移变形，不锁圆心死光晕）
    if (active) {
      final auraShiftX = 5.5 * math.sin(tau + 0.6);
      final auraShiftY = 3.2 * math.cos(tau * 2.0);
      final auraCenter = Offset(cx + auraShiftX, cy + auraShiftY);
      final auraR = baseR * (1.42 + 0.16 * breathMain);
      canvas.drawCircle(
        auraCenter,
        auraR,
        Paint()
          ..shader = RadialGradient(
            colors: [
              Color.fromARGB((56 * energyGlow).round(), 255, 255, 255),
              Color.fromARGB((34 * energyGlow).round(), 125, 211, 252),
              Color.fromARGB((18 * energyGlow).round(), 45, 212, 191),
              const Color(0x0006131D),
            ],
            stops: const [0.0, 0.34, 0.68, 1.0],
          ).createShader(Rect.fromCircle(center: auraCenter, radius: auraR)),
      );
    }

    const camDist = 3.25;
    final pts = _mesh.points;
    final count = pts.length;
    final sxList = List<double>.filled(count, 0.0);
    final syList = List<double>.filled(count, 0.0);
    final depthList = List<double>.filled(count, 0.0);
    final rList = List<double>.filled(count, 0.0);
    final alphaList = List<double>.filled(count, 0.0);

    final breathBoost = active ? (0.80 + 0.20 * (0.5 + 0.5 * breathMain)) : 1.0;

    for (int i = 0; i < count; i++) {
      final pt = pts[i];
      double x = pt.rx;
      double y = pt.ry;
      double z = pt.rz;

      if (!active) {
        x *= 0.88;
        y *= 0.88;
        z *= 0.88;
      } else {
        // 自由形态呼吸变形场：不同角度波瓣异步舒张/收敛 + 柔和流体漂移，彻底摆脱刚性圆球
        final localBreath = 1.0 +
            0.13 * math.sin(tau + pt.theta * 1.5 - pt.phi * 0.9) +
            0.09 * math.cos(tau * 2.0 - pt.theta * 2.0 + pt.phi * 1.4);
        final morphX = 0.11 * math.sin(tau + pt.ry * 2.4 + pt.seed * 0.03);
        final morphY = 0.09 * math.cos(tau + pt.rx * 2.1 - pt.rz * 1.6);
        final morphZ = 0.08 * math.sin(tau * 2.0 + pt.rx * 1.9);

        final scaleByRole = switch (pt.role) {
          1 => localBreath * (0.96 + 0.08 * breathCross),
          2 => 1.0 + 0.11 * math.sin(tau + pt.theta) + 0.05 * breathCross,
          3 => localBreath * 1.05,
          _ => localBreath,
        };
        x = x * scaleByRole + morphX;
        y = y * scaleByRole + morphY;
        z = z * scaleByRole + morphZ;
      }

      final persp = camDist / (camDist - z * 0.78);
      sxList[i] = cx + x * baseR * persp;
      syList[i] = cy + y * baseR * persp;

      final depth = ((z + 1.55) / 3.10).clamp(0.0, 1.0);
      depthList[i] = depth;

      if (!active) {
        if (pt.role == 2) {
          alphaList[i] = (0.20 + depth * 0.30).clamp(0.0, 1.0);
          rList[i] = 0.85 + depth * 0.65;
        } else if (pt.role == 3) {
          alphaList[i] = (0.07 + depth * 0.11).clamp(0.0, 1.0);
          rList[i] = 0.34 + depth * 0.32;
        } else {
          alphaList[i] = (0.10 + depth * 0.28).clamp(0.0, 1.0);
          rList[i] = 0.36 + depth * 0.46;
        }
      } else {
        final twinkle = 0.72 + 0.28 * math.sin(tau * 2.0 + pt.seed * 1.618);
        if (pt.role == 2) {
          alphaList[i] = ((0.55 + depth * 0.45) * breathBoost).clamp(0.0, 1.0);
          rList[i] = 1.05 + depth * 0.95;
        } else if (pt.role == 3) {
          alphaList[i] = ((0.14 + depth * 0.40) * twinkle * breathBoost).clamp(0.0, 1.0);
          rList[i] = 0.34 + depth * 0.44;
        } else if (pt.role == 1) {
          alphaList[i] = ((0.20 + depth * 0.56) * twinkle * breathBoost).clamp(0.0, 1.0);
          rList[i] = 0.38 + depth * 0.54;
        } else {
          alphaList[i] = ((0.16 + depth * 0.78) * twinkle * breathBoost).clamp(0.0, 1.0);
          rList[i] = 0.40 + depth * 0.66;
        }
      }
    }

    // 复用 Paint 实例保障 60fps 丝滑绘制
    final microLinePaint = Paint()..strokeWidth = 0.36;
    final synapsePaint = Paint()
      ..strokeWidth = 0.68
      ..strokeCap = StrokeCap.round;
    final pulseTrailPaint = Paint()
      ..strokeWidth = 1.45
      ..strokeCap = StrokeCap.round;
    final glowPaint = Paint()..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.2);
    final dotPaint = Paint();
    final Color baseParticleColor = active
        ? Colors.white
        : (isDark ? const Color(0xFFCBD5E1) : const Color(0xFF64748B));

    // 2) 微粒子极淡自由丝网
    if (active) {
      for (final link in _mesh.microLinks) {
        final ia = link.$1;
        final ib = link.$2;
        final wAlpha = link.$3 * 0.14 * energyGlow;
        microLinePaint.color = Colors.white.withValues(alpha: wAlpha.clamp(0.0, 0.16));
        canvas.drawLine(Offset(sxList[ia], syList[ia]), Offset(sxList[ib], syList[ib]), microLinePaint);
      }
    }

    // 3) AI 神经网络突触连线 + 流动电脉冲信号
    final nodeExcite = <int, double>{};
    for (final syn in _mesh.synapses) {
      final p0 = Offset(sxList[syn.from], syList[syn.from]);
      final p1 = Offset(sxList[syn.to], syList[syn.to]);
      final avgDepth = (depthList[syn.from] + depthList[syn.to]) * 0.5;
      if (!active) {
        synapsePaint.color = baseParticleColor.withValues(alpha: (0.07 + avgDepth * 0.10).clamp(0.0, 0.18));
        canvas.drawLine(p0, p1, synapsePaint);
        continue;
      }
      final baseSynAlpha = (0.12 + avgDepth * 0.24) * energyGlow;
      synapsePaint.color = (syn.isCyanPulse ? const Color(0xFFBAE6FD) : Colors.white)
          .withValues(alpha: baseSynAlpha.clamp(0.0, 0.34));
      canvas.drawLine(p0, p1, synapsePaint);

      // 沿突触传导的 AI 神经电脉冲（速度随活跃策略数轻微提振，但维持神秘优雅节律）
      final prog = (phase * syn.speedMul + syn.phaseOffset) % 1.0;
      if (prog < 0.72) {
        final t = prog / 0.72; // 0..1 沿突触从 from 传至 to
        final tailT = math.max(0.0, t - 0.22);
        final head = Offset.lerp(p0, p1, t)!;
        final tail = Offset.lerp(p0, p1, tailT)!;
        final pulseCol = syn.isCyanPulse ? const Color(0xFF67E8F9) : Colors.white;
        final fade = math.sin(t * math.pi).clamp(0.0, 1.0);

        pulseTrailPaint.color = pulseCol.withValues(alpha: (0.68 * fade * (0.55 + 0.45 * avgDepth)).clamp(0.0, 0.85));
        canvas.drawLine(tail, head, pulseTrailPaint);

        glowPaint.color = pulseCol.withValues(alpha: (0.48 * fade).clamp(0.0, 0.55));
        canvas.drawCircle(head, 2.3, glowPaint);
        dotPaint.color = Colors.white.withValues(alpha: (0.95 * fade).clamp(0.0, 1.0));
        canvas.drawCircle(head, 1.05, dotPaint);

        // 脉冲接近目标神经元时，实时激亮终点神经元节点
        if (t > 0.78) {
          final excite = ((t - 0.78) / 0.22).clamp(0.0, 1.0);
          final prev = nodeExcite[syn.to] ?? 0.0;
          if (excite > prev) nodeExcite[syn.to] = excite;
        }
        if (t < 0.18) {
          final excite = (1.0 - t / 0.18).clamp(0.0, 1.0);
          final prev = nodeExcite[syn.from] ?? 0.0;
          if (excite > prev) nodeExcite[syn.from] = excite;
        }
      }
    }

    // 4) 绘制全部纯白自由微粒子 + 被脉冲激发的 AI 神经元节点
    for (int i = 0; i < count; i++) {
      final pt = pts[i];
      final pos = Offset(sxList[i], syList[i]);
      final r = rList[i];
      final a = alphaList[i];

      if (pt.role == 2) {
        final ex = active ? (nodeExcite[i] ?? 0.0) : 0.0;
        if (active) {
          final haloR = r * (2.2 + ex * 2.0);
          glowPaint.color = (ex > 0.3 ? const Color(0xFF7DD3FC) : Colors.white)
              .withValues(alpha: (0.24 + ex * 0.46).clamp(0.0, 0.75));
          canvas.drawCircle(pos, haloR, glowPaint);
        }
        dotPaint.color = (active ? Colors.white : baseParticleColor)
            .withValues(alpha: (a + ex * 0.25).clamp(0.0, 1.0));
        canvas.drawCircle(pos, r * (1.0 + ex * 0.32), dotPaint);
      } else {
        if (active && pt.role == 0 && depthList[i] > 0.74 && a > 0.56 && (i % 4 == 0)) {
          glowPaint.color = Colors.white.withValues(alpha: a * 0.24);
          canvas.drawCircle(pos, r * 2.3, glowPaint);
        }
        dotPaint.color = baseParticleColor.withValues(alpha: a);
        canvas.drawCircle(pos, r, dotPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _FreeformNeuralBreathingCloudPainter oldDelegate) =>
      oldDelegate.phase != phase ||
      oldDelegate.active != active ||
      oldDelegate.intensity != intensity ||
      oldDelegate.isDark != isDark;
}

class _CloudParticle {
  final double rx;
  final double ry;
  final double rz;
  final double theta;
  final double phi;
  final int seed;
  final int role; // 0=主星云微粒 | 1=内层漂浮微粒 | 2=AI神经枢纽 | 3=边缘游离星尘

  const _CloudParticle({
    required this.rx,
    required this.ry,
    required this.rz,
    required this.theta,
    required this.phi,
    required this.seed,
    required this.role,
  });
}

class _NeuralSynapse {
  final int from;
  final int to;
  final int speedMul;
  final double phaseOffset;
  final bool isCyanPulse;

  const _NeuralSynapse({
    required this.from,
    required this.to,
    required this.speedMul,
    required this.phaseOffset,
    required this.isCyanPulse,
  });
}

class _PrecomputedNeuralCloud {
  final List<_CloudParticle> points;
  final List<int> neuronIndices;
  final List<_NeuralSynapse> synapses;
  final List<(int, int, double)> microLinks;

  const _PrecomputedNeuralCloud({
    required this.points,
    required this.neuronIndices,
    required this.synapses,
    required this.microLinks,
  });
}
