import 'package:flutter/material.dart';
import '../api.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import '../widgets/studio_charts.dart';
import '../widgets/studio_fx.dart';

/// 1. 总控台（全局净值态势、市场天气、统一交易标的池与运行事件流）：
/// - 第 1 段：4 枚极简核心 KPI（含金边渐变策略资产库卡）
/// - 第 2 段：全链路 6 节点流光拓扑（带动态 FlowingBeamSegment 光缆）
/// - 第 3 段：黄金三窗底栏（左 市场状态三色带净值曲线+4天气芯片 ｜ 中 交易标的池带筛选与折叠添加栏 ｜ 右 精炼运行事件流）
class OverviewPage extends StatefulWidget {
  final StudioStore store;
  final StudioPalette p;

  const OverviewPage({super.key, required this.store, required this.p});

  @override
  State<OverviewPage> createState() => _OverviewPageState();
}

class _OverviewPageState extends State<OverviewPage> {
  String _poolFilter = 'ALL';
  final _searchCtrl = TextEditingController();
  bool _searching = false;
  bool _hasSearched = false;
  List<JsonMap> _searchResults = [];

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  String _tierOf(JsonMap item) {
    final code = '${item['symbol'] ?? ''}';
    final cat = '${item['category'] ?? ''}';
    if (cat.contains('避险') || code.contains('518880') || code.contains('511990')) return 'HEDGE';
    if (cat.contains('ETF') || cat.contains('宽基') || code.contains(':51') || code.contains(':15')) return 'ETF';
    return 'STOCK';
  }

  Future<void> _runSymbolSearch([String? overrideQuery]) async {
    final q = (overrideQuery ?? _searchCtrl.text).trim();
    if (q.isEmpty) {
      setState(() {
        _searching = false;
        _hasSearched = false;
        _searchResults = [];
      });
      return;
    }
    setState(() {
      _searching = true;
      _hasSearched = true;
    });
    final items = await widget.store.searchSymbols(q);
    if (!mounted) return;
    setState(() {
      _searching = false;
      _searchResults = items;
    });
  }

  Future<void> _addCandidateToPool(JsonMap cand) async {
    final sym = '${cand['symbol'] ?? ''}';
    final name = '${cand['name'] ?? sym}';
    final cat = '${cand['category'] ?? '自选标的'}';
    if (sym.isEmpty) return;
    await widget.store.addSymbol(sym, name, category: cat, source: 'manual');
    if (!mounted) return;
    setState(() {
      _searchResults = _searchResults
          .map((it) => it['symbol'] == sym ? {...it, 'in_pool': true} : it)
          .toList();
    });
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
    final orderCount = objects(s.execution['orders']).length;
    final modules = objects(s.dataHub['modules']);
    final litCount = modules.isEmpty ? 1 : modules.where((m) => m['enabled'] == true).length;
    final totalMod = modules.isEmpty ? 8 : modules.length;
    final sssCnt = s.sssCount;
    final ssCnt = s.ssCount;
    final sCnt = s.sCount;
    final crownCnt = s.crownCount;
    final passedCnt = s.passedCount;
    final activeStrats = s.strategies.where((e) => e['status'] == 'ACTIVE').length;
    final builtinExCnt = s.strategies.where((e) => e['status'] != 'ARCHIVED' && e['is_builtin_example'] == true).length;
    final userCreatedCnt = s.strategies.where((e) => e['status'] != 'ARCHIVED' && e['is_builtin_example'] != true).length;
    final activeRiskCnt = (s.risk['modules'] as List?)?.where((e) => e is Map && e['enabled'] == true).length ?? 0;
    final netExpPct = (s.risk['net_exposure_pct'] as num? ?? ov['net_exposure_pct'] as num? ?? 0).toInt();
    final cashBufPct = (s.risk['cash_buffer_pct'] as num? ?? (100 - netExpPct)).toInt().clamp(0, 100);
    final activeGear = s.risk['active_gear'] is JsonMap ? s.risk['active_gear'] as JsonMap : <String, dynamic>{};
    final gearName = '${activeGear['name'] ?? '均衡标准档'}';
    final gearCapPct = (activeGear['max_exposure_pct'] as num? ?? ov['regime_cap_pct'] as num? ?? 85).toInt();
    final gearL1 = (activeGear['l1_dd_pct'] as num? ?? -5).abs().toDouble();
    final gearL2 = (activeGear['l2_dd_pct'] as num? ?? -8).abs().toDouble();
    final gearL3 = (activeGear['l3_dd_pct'] as num? ?? -12).abs().round();
    final ddPct = (ov['drawdown_pct'] as num? ?? s.risk['drawdown_pct'] as num? ?? 0.0).toDouble();
    final cbLv = ddPct.abs() >= gearL3 ? 'L3' : (ddPct.abs() >= gearL2 ? 'L2' : (ddPct.abs() >= gearL1 ? 'L1' : 'L0'));
    final shadowEqNum = (s.execution['total_equity_yuan'] as num? ?? ov['shadow_equity'] as num? ?? 0.0).toDouble();
    final shadowCashNum = (s.execution['cash_yuan'] as num? ?? shadowEqNum).toDouble();
    final actualCashPct = shadowEqNum > 0
        ? ((shadowCashNum / shadowEqNum) * 100.0).round().clamp(0, 100)
        : cashBufPct;
    final shadowEqStr = '¥${shadowEqNum.round().toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},')}';
    final totalRetNum = (ov['shadow_total_return_pct'] as num? ?? 0.0).toDouble();
    final dayPnlNum = (ov['shadow_day_pnl_pct'] as num? ?? 0.0).toDouble();
    final posCount = objects(s.execution['positions']).length;
    final hasDualCurves = eq.length >= 2 && bench.length >= 2;
    final excessPct = hasDualCurves
        ? ((eq.last - bench.last) * 100.0)
        : 0.0;
    final benchRetPct = bench.length >= 2 ? ((bench.last - 1.0) * 100.0) : 0.0;
    final ds = s.datasourceHealth;
    final dsTone = s.datasourceTone;
    final dsCol = dsTone == 'green' ? p.emerald : (dsTone == 'red' ? p.coral : p.amber);
    final dsLine = dsTone == 'green' ? p.emeraldLine : (dsTone == 'red' ? p.coralLine : p.amberLine);
    final unlockedCnt = (ds['unlocked_count'] as num?)?.toInt() ?? litCount;
    final hubFault = s.dataHubState == 'fault' || dsTone == 'red';
    final hubRunning = s.dataHubState == 'running' || s.hubTransferring;
    final hubBadgeText = hubRunning
        ? '同步中'
        : (hubFault
            ? '数据源异常'
            : (dsTone == 'green' ? '✓ $unlockedCnt/$totalMod 全通' : '局部 $unlockedCnt/$totalMod'));
    final hubTone = hubRunning ? 'cyan' : dsTone;
    final upCol = p.pnlUp(s.pnlIntl);
    final dnCol = p.pnlDown(s.pnlIntl);
    final upSoft = upCol.withValues(alpha: p.isDark ? 0.16 : 0.11);
    final dnSoft = dnCol.withValues(alpha: p.isDark ? 0.16 : 0.11);

    final filteredPool = s.symbolPool.where((item) => _poolFilter == 'ALL' || _tierOf(item) == _poolFilter).toList();
    final events = objects(ov['events']).isNotEmpty
        ? objects(ov['events'])
        : const [
            {'ts': '就绪', 'actor': '系统状态', 'tone': 'cyan', 'text': '本机工作台已就绪 · 完成数据同步或首次沙箱回测后将自动记录实时事件流'},
          ];

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1400),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ==================== 首启 3 步极简导览（可一键关闭并记住本机偏好） ====================
              if (!s.onboardingDismissed) ...[
                _buildOnboardingBanner(p, s),
                const SizedBox(height: 12),
              ],

              // ==================== 第 1 段：4 枚极简核心 KPI ====================
              Row(
                children: [
                  Expanded(
                    child: _kpiCard(
                      p,
                      title: '影子盘净值',
                      badge: MiniTag(
                        text: '${totalRetNum >= 0 ? '+' : ''}${totalRetNum.toStringAsFixed(2)}%',
                        bg: totalRetNum >= 0 ? upSoft : dnSoft,
                        fg: totalRetNum >= 0 ? upCol : dnCol,
                      ),
                      mainText: shadowEqStr,
                      sub: '可用现金 $actualCashPct% · 持仓 $posCount 只标的',
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: _kpiCard(
                      p,
                      title: '交易标的池 · 数据枢纽',
                      badge: MiniTag.tone(p, hubBadgeText, hubTone),
                      mainText: '${s.symbolPool.length}',
                      mainSuffix: ' 只生效 · $litCount/$totalMod 亮',
                      sub: '自动排雷 ST/次新 · 支持个股深度投研送入',
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: _kpiCard(
                      p,
                      title: '策略资产库 · 证据图鉴',
                      badge: MiniTag.tone(
                        p,
                        crownCnt > 0
                            ? '👑 $crownCnt 王冠'
                            : (sssCnt > 0 ? '✦ $sssCnt SSS' : (ssCnt > 0 ? '◆ $ssCnt SS' : '证据等级')),
                        sssCnt > 0 || crownCnt > 0 ? 'gold' : (ssCnt > 0 ? 'violet' : 'green'),
                      ),
                      mainText: '$passedCnt',
                      mainSuffix: ' 张过闸卡 (S+)',
                      mainColor: p.isDark ? const Color(0xFFFDE047) : p.gold,
                      sub: builtinExCnt > 0
                          ? '自研 $userCreatedCnt 张 · 官方示例配方 $builtinExCnt 张 · 启用 $activeStrats 套'
                          : '自研 $userCreatedCnt 张 · 启用 $activeStrats 套 · 按证据强度晋升',
                      goldTint: true,
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: _kpiCard(
                      p,
                      title: '组合风控水位',
                      badge: MiniTag.tone(p, '熔断 $cbLv', cbLv == 'L0' ? 'green' : 'red'),
                      mainText: '${ddPct.toStringAsFixed(1)}%',
                      mainSuffix: ' / -$gearL3%',
                      sub: '风险敞口 $netExpPct% · $gearName上限 $gearCapPct%',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // ==================== 第 2 段：全链路 6 节点流光拓扑 ====================
              StudioPanel(
                p: p,
                padding: const EdgeInsets.fromLTRB(15, 13, 15, 14),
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
                          spacing: 7,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text('全链路实时态势', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: p.textPrimary)),
                            ConceptTooltip(p: p, term: '证据等级', tone: 'gold'),
                            ConceptTooltip(p: p, term: 'PIT', tone: 'cyan'),
                            ConceptTooltip(p: p, term: 'DSR', tone: 'violet'),
                            ConceptTooltip(p: p, term: 'Holdout 盲测', tone: 'green'),
                          ],
                        ),
                        Text('多市场插件架构 · 交易标的池为全站统一白名单数据源', style: TextStyle(fontSize: 11.2, color: p.textMuted)),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: _topoNode(
                            p,
                            title: '1. 标的与数据',
                            main: hubFault
                                ? 'SparkData 异常'
                                : (hubRunning
                                    ? 'SparkData 同步中'
                                    : (dsTone == 'green' ? 'SparkData 全通' : '公开预览 / 局部')),
                            mainColor: hubFault ? p.coral : p.textPrimary,
                            meta: '$litCount/$totalMod 原料卡已点亮\n${ds['label']}',
                            dotColor: dsCol,
                            borderColor: dsLine,
                            onTap: () => s.selectNav(1),
                          ),
                        ),
                        FlowingBeamSegment(color: dsCol, trackColor: p.borderSubtle, width: 18),
                        Expanded(
                          child: _topoNode(
                            p,
                            title: '2. 市场天气',
                            main: '${ov['regime'] ?? '多头偏强'}',
                            meta: '验收 ${s.shadowAcceptanceDays}/30 日\n档位上限 $gearCapPct%',
                            dotColor: p.emerald,
                            borderColor: p.emeraldLine,
                            onTap: () => s.selectNav(1),
                          ),
                        ),
                        FlowingBeamSegment(color: p.violet, trackColor: p.borderSubtle, width: 18),
                        Expanded(
                          child: _topoNode(
                            p,
                            title: '3. AI 策略工坊',
                            main: '证据强度闯关',
                            meta: 'Prompt DNA 基因\n自创 ${s.customGates.isEmpty ? 6 : s.customGates.length} 重闸门',
                            dotColor: p.violet,
                            borderColor: p.violetLine,
                            onTap: () => s.selectNav(2),
                          ),
                        ),
                        FlowingBeamSegment(color: p.gold, trackColor: p.borderSubtle, width: 18),
                        Expanded(
                          child: _topoNode(
                            p,
                            title: '4. 策略资产库',
                            main: sssCnt > 0
                                ? '✦ $sssCnt SSS · ◆ $ssCnt SS'
                                : (ssCnt > 0 ? '◆ $ssCnt SS · ◈ $sCnt S' : '◈ $passedCnt 过闸 · 证据定级'),
                            mainColor: p.isDark ? const Color(0xFFFDE047) : p.gold,
                            meta: builtinExCnt > 0
                                ? '自研 $userCreatedCnt · 示例 $builtinExCnt 张\n启用 $activeStrats 套'
                                : '$activeStrats 套组合启用中\n累计馆藏 ${s.strategies.length} 张',
                            dotColor: p.gold,
                            borderColor: p.goldLine,
                            goldTint: true,
                            onTap: () => s.selectNav(3),
                          ),
                        ),
                        FlowingBeamSegment(color: p.emerald, trackColor: p.borderSubtle, width: 18),
                        Expanded(
                          child: _topoNode(
                            p,
                            title: '5. 交易宪法与风控',
                            main: '$activeRiskCnt 道防线正常',
                            meta: '$gearName\n回撤清仓 -$gearL3%',
                            dotColor: p.emerald,
                            borderColor: p.emeraldLine,
                            onTap: () => s.selectNav(4),
                          ),
                        ),
                        FlowingBeamSegment(color: p.emerald, trackColor: p.borderSubtle, width: 18),
                        Expanded(
                          child: _topoNode(
                            p,
                            title: '6. 影子账本与复盘',
                            main: '影子盘 ${dayPnlNum >= 0 ? '+' : ''}${dayPnlNum.toStringAsFixed(2)}%',
                            meta: '累计 $orderCount 笔 · 0 废单\n实盘通道物理锁死',
                            dotColor: p.emerald,
                            borderColor: p.emeraldLine,
                            onTap: () => s.selectNav(5),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // ==================== 第 3 段：黄金三窗底栏（左 净值天气 ｜ 中 交易标的池 ｜ 右 运行事件流） ====================
              SizedBox(
                height: 365,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 左窗：市场状态与净值（近 90 日）
                    Expanded(
                      flex: 118,
                      child: StudioPanel(
                        p: p,
                        padding: const EdgeInsets.fromLTRB(15, 13, 15, 13),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    '市场状态与净值（近 90 日）',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 13.4, fontWeight: FontWeight.w700, color: p.textPrimary),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  hasDualCurves
                                      ? '相对基准 ${excessPct >= 0 ? '+' : ''}${excessPct.toStringAsFixed(2)}%'
                                      : (bench.length >= 2
                                          ? '基准区间 ${benchRetPct >= 0 ? '+' : ''}${benchRetPct.toStringAsFixed(2)}%'
                                          : '待同步基准'),
                                  style: TextStyle(
                                    fontSize: 11.4,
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
                            const SizedBox(height: 10),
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
                                height: 224,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.only(top: 8),
                              decoration: BoxDecoration(border: Border(top: BorderSide(color: p.borderSubtle))),
                              child: Row(
                                children: [
                                  Expanded(child: _regimeChip(p, '☀ 多头', '85%', regimeCode == 'bull')),
                                  const SizedBox(width: 6),
                                  Expanded(child: _regimeChip(p, '⛅ 盘整', '65%', regimeCode == 'sideways')),
                                  const SizedBox(width: 6),
                                  Expanded(child: _regimeChip(p, '🌩 震荡', '45%', regimeCode == 'volatile')),
                                  const SizedBox(width: 6),
                                  Expanded(child: _regimeChip(p, '🌧 空头', '20%', regimeCode == 'bear')),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),

                    // ★ 中窗主角：全局交易标的池（绿框高光 + 筛选标签 + 快捷手动添加 + 来源徽标） ★
                    Expanded(
                      flex: 112,
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(15, 13, 15, 12),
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
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Flexible(
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          '🎯 交易标的池',
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 13.4, fontWeight: FontWeight.w700, color: p.textPrimary),
                                        ),
                                      ),
                                      const SizedBox(width: 7),
                                      MiniTag.tone(p, '${s.symbolPool.length} 只', 'green'),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (_hasSearched) ...[
                                      InkWell(
                                        onTap: () {
                                          _searchCtrl.clear();
                                          setState(() {
                                            _hasSearched = false;
                                            _searchResults = [];
                                          });
                                        },
                                        child: Text('返回池列表', style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w700, color: p.brandAccent)),
                                      ),
                                      const SizedBox(width: 8),
                                    ],
                                    Tooltip(
                                      message: '按当前交易时段口径批量刷新全池最新价格与涨跌幅',
                                      child: InkWell(
                                        onTap: s.refreshingQuotes ? null : () => s.refreshSymbolPoolQuotes(),
                                        borderRadius: BorderRadius.circular(6),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: p.surface,
                                            borderRadius: BorderRadius.circular(6),
                                            border: Border.all(color: p.borderStrong),
                                          ),
                                          child: Text(
                                            s.refreshingQuotes ? '刷价中…' : '↻ 刷新全池行情',
                                            style: TextStyle(fontSize: 10.6, fontWeight: FontWeight.w700, color: p.brandAccent),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            // 放大镜搜股框：支持代码 / 中文名称 / 拼音首字母直搜，命中后一键「加入标的池」
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _searchCtrl,
                                    style: TextStyle(fontSize: 11.8, color: p.textPrimary),
                                    onSubmitted: (_) => _runSymbolSearch(),
                                    onChanged: (val) {
                                      setState(() {
                                        if (val.trim().isEmpty && _hasSearched) {
                                          _hasSearched = false;
                                          _searchResults = [];
                                        }
                                      });
                                    },
                                    decoration: InputDecoration(
                                      hintText: '输入代码/简称搜索（如 510500、招商银行）',
                                      hintStyle: TextStyle(fontSize: 11.3, color: p.textMuted),
                                      isDense: true,
                                      filled: true,
                                      fillColor: p.input,
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7.5),
                                      suffixIcon: _searchCtrl.text.isNotEmpty
                                          ? InkWell(
                                              onTap: () {
                                                _searchCtrl.clear();
                                                setState(() {
                                                  _hasSearched = false;
                                                  _searchResults = [];
                                                });
                                              },
                                              child: Icon(Icons.close_rounded, size: 15, color: p.textMuted),
                                            )
                                          : null,
                                      suffixIconConstraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8),
                                        borderSide: BorderSide(color: p.borderStrong),
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8),
                                        borderSide: BorderSide(color: p.borderSubtle),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Tooltip(
                                  message: '搜索股票或 ETF',
                                  child: InkWell(
                                    onTap: _searching ? null : () => _runSymbolSearch(),
                                    borderRadius: BorderRadius.circular(8),
                                    child: Container(
                                      height: 31,
                                      padding: const EdgeInsets.symmetric(horizontal: 10),
                                      decoration: BoxDecoration(
                                        color: p.ctaBg,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (_searching)
                                            SizedBox(
                                              width: 13,
                                              height: 13,
                                              child: CircularProgressIndicator(strokeWidth: 2, color: p.ctaText),
                                            )
                                          else
                                            Icon(Icons.search_rounded, size: 16, color: p.ctaText),
                                          const SizedBox(width: 4),
                                          Text('搜股', style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w700, color: p.ctaText)),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (_hasSearched) ...[
                              const SizedBox(height: 8),
                              Expanded(
                                child: _searching
                                    ? Center(
                                        child: Text('正在检索匹配标的…', style: TextStyle(fontSize: 11.6, color: p.textMuted)),
                                      )
                                    : _searchResults.isEmpty
                                        ? Center(
                                            child: Text(
                                              '未找到匹配标的，可尝试输入 6 位代码（如 600036）或热门简称',
                                              textAlign: TextAlign.center,
                                              style: TextStyle(fontSize: 11.4, color: p.textMuted),
                                            ),
                                          )
                                        : ListView.separated(
                                            itemCount: _searchResults.length,
                                            separatorBuilder: (_, __) => const SizedBox(height: 6),
                                            itemBuilder: (context, idx) {
                                              final cand = _searchResults[idx];
                                              final sym = '${cand['symbol'] ?? ''}';
                                              final code = '${cand['code'] ?? (sym.contains(':') ? sym.split(':').last : sym)}';
                                              final name = '${cand['name'] ?? sym}';
                                              final cat = '${cand['category'] ?? ''}';
                                              final alreadyIn = cand['in_pool'] == true || s.symbolPool.any((x) => x['symbol'] == sym);
                                              return Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6.5),
                                                decoration: BoxDecoration(
                                                  color: p.surface,
                                                  borderRadius: BorderRadius.circular(8),
                                                  border: Border.all(color: alreadyIn ? p.emeraldLine : p.borderStrong),
                                                ),
                                                child: Row(
                                                  children: [
                                                    Expanded(
                                                      child: Row(
                                                        children: [
                                                          Flexible(
                                                            child: Text(
                                                              name,
                                                              overflow: TextOverflow.ellipsis,
                                                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary),
                                                            ),
                                                          ),
                                                          const SizedBox(width: 6),
                                                          Text(
                                                            code,
                                                            style: TextStyle(
                                                              fontSize: 11,
                                                              fontWeight: FontWeight.w600,
                                                              color: p.brandAccent,
                                                              fontFeatures: const [FontFeature.tabularFigures()],
                                                            ),
                                                          ),
                                                          if (cat.isNotEmpty) ...[
                                                            const SizedBox(width: 5),
                                                            MiniTag.tone(p, cat, 'muted'),
                                                          ],
                                                        ],
                                                      ),
                                                    ),
                                                    const SizedBox(width: 6),
                                                    alreadyIn
                                                        ? MiniTag.tone(p, '✓ 已在池中', 'green')
                                                        : StudioBtn(
                                                            p: p,
                                                            label: '加入标的池',
                                                            variant: 'cta',
                                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                                            onTap: () => _addCandidateToPool(cand),
                                                          ),
                                                  ],
                                                ),
                                              );
                                            },
                                          ),
                              ),
                            ] else ...[
                              const SizedBox(height: 8),
                              // 分层筛选 Tabs
                              Wrap(
                                spacing: 4,
                                children: [
                                  _poolTab(p, 'ALL', '全部'),
                                  _poolTab(p, 'ETF', 'ETF主仓'),
                                  _poolTab(p, 'HEDGE', '避险港'),
                                  _poolTab(p, 'STOCK', '个股卫星'),
                                ],
                              ),
                              const SizedBox(height: 8),
                              // 标的池清单
                              Expanded(
                                child: ListView.separated(
                                  itemCount: filteredPool.length,
                                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                                  itemBuilder: (context, idx) {
                                    final item = filteredPool[idx];
                                    final sym = '${item['symbol'] ?? ''}';
                                    final shortCode = sym.contains(':') ? sym.split(':').last : sym;
                                    final isRes = item['source'] == 'research';
                                    final isManual = item['source'] == 'manual';
                                    final isWarn = item['silent_window'] == true || item['warn'] == true;
                                    final tier = _tierOf(item);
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
                                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6.5),
                                        decoration: BoxDecoration(
                                          color: p.elevated,
                                          borderRadius: BorderRadius.circular(8),
                                          border: Border.all(color: isRes ? p.cyanLine : p.borderSubtle),
                                        ),
                                        child: Row(
                                          children: [
                                            StudioDot(color: isWarn ? p.amber : p.emerald, size: 6.5),
                                            const SizedBox(width: 7),
                                            Expanded(
                                              child: Text.rich(
                                                TextSpan(
                                                  children: [
                                                    TextSpan(
                                                      text: '${item['name'] ?? sym}',
                                                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.textPrimary),
                                                    ),
                                                    TextSpan(
                                                      text: ' $shortCode',
                                                      style: TextStyle(fontSize: 10.5, color: p.textMuted),
                                                    ),
                                                  ],
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            const SizedBox(width: 4),
                                            if (hasQuote) ...[
                                              Text(
                                                '¥$rawPx',
                                                style: TextStyle(
                                                  fontSize: 10.8,
                                                  fontWeight: FontWeight.w700,
                                                  color: p.textPrimary,
                                                  fontFeatures: const [FontFeature.tabularFigures()],
                                                ),
                                              ),
                                              if (chgStr.isNotEmpty && chgStr != '—') ...[
                                                const SizedBox(width: 4),
                                                Text(
                                                  chgStr,
                                                  style: TextStyle(
                                                    fontSize: 10.4,
                                                    fontWeight: FontWeight.w700,
                                                    color: chgNeg ? dnCol : upCol,
                                                    fontFeatures: const [FontFeature.tabularFigures()],
                                                  ),
                                                ),
                                              ],
                                              const SizedBox(width: 6),
                                            ],
                                            if (isWarn && !hasQuote) ...[
                                              MiniTag.tone(p, '财报静默', 'amber'),
                                              const SizedBox(width: 4),
                                            ],
                                            MiniTag.tone(
                                              p,
                                              isRes
                                                  ? '🔬 投研送入'
                                                  : isManual
                                                      ? '手动'
                                                      : tier == 'ETF'
                                                          ? 'ETF主仓'
                                                          : tier == 'HEDGE'
                                                              ? '避险港'
                                                              : '预设',
                                              isRes ? 'cyan' : (isManual ? 'violet' : 'muted'),
                                            ),
                                            const SizedBox(width: 5),
                                            InkWell(
                                              onTap: () => s.removeSymbol(sym),
                                              child: Icon(Icons.close, size: 13.5, color: p.textMuted),
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ],
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.only(top: 7),
                              decoration: BoxDecoration(border: Border(top: BorderSide(color: p.borderSubtle))),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Text(
                                      '🛡️ 自动排雷 ST / 次新 / 低流动',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 10.6, color: p.textMuted),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  InkWell(
                                    onTap: () => s.selectNav(1),
                                    child: Text('同步数据枢纽 ›', style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w600, color: p.emerald)),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),

                    // 右窗：精炼运行事件流
                    Expanded(
                      flex: 90,
                      child: StudioPanel(
                        p: p,
                        padding: const EdgeInsets.fromLTRB(15, 13, 15, 13),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text('运行事件流', style: TextStyle(fontSize: 13.4, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                MiniTag.tone(p, '实时脱敏', 'muted'),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Expanded(
                              child: ListView.separated(
                                itemCount: events.length,
                                separatorBuilder: (_, __) => const SizedBox(height: 7),
                                itemBuilder: (context, idx) {
                                  final ev = events[idx];
                                  final kind = '${ev['kind'] ?? ''}';
                                  final evText = '${ev['text'] ?? ev['detail'] ?? ''}';
                                  final isSss = ev['sss'] == true || kind == 'sss' || evText.contains('SSS') || evText.contains('王冠');
                                  final isSs = !isSss && (kind == 'ss' || evText.contains('SS 级') || evText.contains('◆ SS'));
                                  final tone = '${ev['tone'] ?? switch (kind) {
                                    'data' => 'cyan',
                                    'sss' => 'gold',
                                    'ss' => 'violet',
                                    'res' => 'violet',
                                    _ => isSs ? 'violet' : 'green',
                                  }}';
                                  final evTime = '${ev['time'] ?? ev['ts'] ?? '--:--'}';
                                  final dotCol = tone == 'cyan'
                                      ? p.cyan
                                      : tone == 'violet' || isSs
                                          ? p.violet
                                          : tone == 'gold' || isSss
                                              ? p.gold
                                              : tone == 'amber'
                                                  ? p.amber
                                                  : (tone == 'red' ? p.coral : p.emerald);
                                  return Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
                                    decoration: BoxDecoration(
                                      gradient: isSss
                                          ? LinearGradient(
                                              colors: [p.goldSoft, p.elevated],
                                              stops: const [0.0, 0.72],
                                            )
                                          : (isSs
                                              ? LinearGradient(
                                                  colors: [p.violetSoft, p.elevated],
                                                  stops: const [0.0, 0.72],
                                                )
                                              : null),
                                      color: (isSss || isSs) ? null : p.elevated,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: isSss ? p.goldLine : (isSs ? p.violetLine : p.borderSubtle)),
                                    ),
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Padding(
                                          padding: const EdgeInsets.only(top: 4),
                                          child: StudioDot(color: dotCol, size: 6.5, glow: isSss),
                                        ),
                                        const SizedBox(width: 7),
                                        Text(
                                          evTime,
                                          style: TextStyle(fontSize: 10.4, color: p.textMuted, fontFeatures: const [FontFeature.tabularFigures()]),
                                        ),
                                        const SizedBox(width: 7),
                                        Expanded(
                                          child: RichText(
                                            text: TextSpan(
                                              style: TextStyle(
                                                fontFamily: 'NotoSansSC',
                                                fontSize: 11.4,
                                                color: isSss ? p.textPrimary : p.textSecondary,
                                                height: 1.42,
                                              ),
                                              children: [
                                                if (ev['actor'] != null)
                                                  TextSpan(
                                                    text: '${ev['actor']} ',
                                                    style: TextStyle(
                                                      fontWeight: FontWeight.w700,
                                                      color: isSss ? (p.isDark ? const Color(0xFFFDE047) : p.gold) : p.textPrimary,
                                                    ),
                                                  ),
                                                TextSpan(text: '${ev['text'] ?? ev['detail'] ?? ''}'),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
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

  Widget _buildOnboardingBanner(StudioPalette p, StudioStore s) {
    Widget stepCard({
      required String stepNo,
      required String title,
      required String desc,
      required String actionLabel,
      required Color accent,
      required VoidCallback onTap,
    }) {
      return InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: accent.withValues(alpha: 0.42)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  MiniTag(
                    text: stepNo,
                    bg: accent.withValues(alpha: 0.14),
                    fg: accent,
                  ),
                  Text(
                    actionLabel,
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: accent),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.4, fontWeight: FontWeight.w800, color: p.textPrimary),
              ),
              const SizedBox(height: 3),
              Text(
                desc,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10.8, color: p.textSecondary, height: 1.4),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(15, 11, 13, 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            p.cyanSoft.withValues(alpha: p.isDark ? 0.42 : 0.65),
            p.elevated,
          ],
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.brandAccentLine, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '🚀 3 步开启个人量化闭环',
                      style: TextStyle(fontSize: 13.4, fontWeight: FontWeight.w800, color: p.textPrimary),
                    ),
                    MiniTag.tone(p, '零账号立即可跑 · 本地优先', 'cyan'),
                  ],
                ),
              ),
              InkWell(
                onTap: () => s.dismissOnboarding(),
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('关闭引导', style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w600, color: p.textMuted)),
                      const SizedBox(width: 4),
                      Icon(Icons.close_rounded, size: 15, color: p.textMuted),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              Expanded(
                child: stepCard(
                  stepNo: 'STEP 01',
                  title: '① 免 Key 用白名单真实日线试跑首张体验卡',
                  desc: '零配置直连公开预览白名单 A 股日线，在 Python 隔离沙箱跑通首张 B 级体验卡。',
                  actionLabel: '前往 AI 策略工坊 →',
                  accent: p.violet,
                  onTap: () => s.selectNav(2),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: stepCard(
                  stepNo: 'STEP 02',
                  title: '② 在「交易宪法与风控」立下本金与禁买红线',
                  desc: '设定参考本金、最大回撤、禁买黑名单与个人踩坑铁律，强制注入 AI 与回测约束。',
                  actionLabel: '立下交易宪法 →',
                  accent: p.emerald,
                  onTap: () => s.selectNav(4),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: stepCard(
                  stepNo: 'STEP 03',
                  title: '③ 按需接入模型与数据源深研进化',
                  desc: '接入自有 LLM Key、免费/订阅 SparkData Key 或挂载本地 BYOD CSV 解锁长周期盲测。',
                  actionLabel: '配置模型与数据源 →',
                  accent: p.brandAccent,
                  onTap: () => s.selectNav(7),
                ),
              ),
            ],
          ),
        ],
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
    bool goldTint = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
      decoration: BoxDecoration(
        gradient: goldTint
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [p.goldSoft, p.surface],
                stops: const [0.0, 0.65],
              )
            : null,
        color: goldTint ? null : p.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: goldTint ? p.goldLine : p.borderSubtle),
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
              Flexible(child: Text(title, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.4, color: p.textMuted))),
              const SizedBox(width: 6),
              badge,
            ],
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: RichText(
              maxLines: 1,
              text: TextSpan(
                style: TextStyle(
                  fontFamily: 'NotoSansSC',
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: mainColor ?? p.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
                children: [
                  TextSpan(text: mainText),
                  if (mainSuffix != null)
                    TextSpan(
                      text: mainSuffix,
                      style: TextStyle(fontSize: 12.6, fontWeight: FontWeight.w500, color: p.textMuted),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.2, color: p.textSecondary)),
        ],
      ),
    );
  }

  Widget _topoNode(
    StudioPalette p, {
    required String title,
    required String main,
    Color? mainColor,
    required String meta,
    required Color dotColor,
    required Color borderColor,
    bool goldTint = false,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
          decoration: BoxDecoration(
            gradient: goldTint
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [p.goldSoft, p.elevated],
                    stops: const [0.0, 0.7],
                  )
                : null,
            color: goldTint ? null : p.elevated,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: borderColor.withValues(alpha: p.isDark ? 0.55 : 0.85)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(title, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700, color: p.textPrimary)),
                  ),
                  StudioDot(color: dotColor, size: 6.5, glow: goldTint),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                main,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.6, fontWeight: FontWeight.w700, color: mainColor ?? p.textPrimary),
              ),
              const SizedBox(height: 4),
              Text(meta, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: p.textMuted, height: 1.38)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _regimeChip(StudioPalette p, String label, String pct, bool active) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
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
              style: TextStyle(fontSize: 10.6, fontWeight: active ? FontWeight.w700 : FontWeight.w500, color: active ? p.textPrimary : p.textMuted),
            ),
          ),
          Text(
            pct,
            style: TextStyle(
              fontSize: 10.6,
              fontWeight: FontWeight.w700,
              color: active ? p.emerald : p.textMuted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  Widget _poolTab(StudioPalette p, String key, String label) {
    final on = _poolFilter == key;
    return InkWell(
      onTap: () => setState(() => _poolFilter = key),
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
        decoration: BoxDecoration(
          color: on ? p.elevated : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: on ? p.borderStrong : Colors.transparent),
        ),
        child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: on ? p.textPrimary : p.textMuted)),
      ),
    );
  }
}
