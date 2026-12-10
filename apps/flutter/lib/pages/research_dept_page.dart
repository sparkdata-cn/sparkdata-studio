import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../api.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import '../widgets/share_card_exporter.dart';
import '../widgets/studio_charts.dart';
import '../widgets/studio_fx.dart';

/// 个股深度投研与顶栏共用的前置连通性确认入口（支持就地逐卡并发测通 + 今日连通全绿免重复弹窗）。
void requestStartResearchWithConfirm(
  BuildContext context,
  StudioStore s,
  StudioPalette p,
  String symbol,
) {
  if (s.canSilentSkipResearchConfirm()) {
    s.syncAndRunResearch(symbol);
    return;
  }

  final matchedPool = s.symbolPool.where((e) => '${e['symbol']}' == symbol).firstOrNull;
  final repMatches = '${s.currentReport['symbol'] ?? ''}' == symbol;
  final targetName = '${(repMatches ? s.currentReport['name'] : null) ?? matchedPool?['name'] ?? symbol}';
  final sessionInfo = StudioStore.chinaMarketSessionInfo();

  showDialog<void>(
    context: context,
    builder: (ctx) => AnimatedBuilder(
      animation: s,
      builder: (ctx, _) {
        final livePalette = StudioPalette.of(s.isDark);
        final ds = s.datasourceHealth;
        final dsSt = s.datasourceStatus;
        final dsCol = dsSt == 'green' ? livePalette.emerald : (dsSt == 'red' ? livePalette.coral : livePalette.amber);
        final dsTone = dsSt == 'green' ? 'green' : (dsSt == 'red' ? 'red' : 'amber');
        final activeExperts = s.researchExperts.where((e) => e['enabled'] == true).toList();
        final activeProviderIds = <String>{};
        for (final exp in activeExperts) {
          final st = s.resolveExpertStatus(exp);
          if (st.providerId.isNotEmpty) {
            activeProviderIds.add(st.providerId);
          } else if (st.modelName.contains('异构双模型')) {
            for (final pr in s.providers) {
              final pid = '${pr['id'] ?? ''}';
              if (pid.isNotEmpty) activeProviderIds.add(pid);
            }
          }
        }
        final intradayWarn = sessionInfo.session == 'intraday' && !s.intradayModuleReady;
        final anyNonGreenExpert = activeExperts.any((e) => !s.resolveExpertStatus(e).readyForLiveDebate);

        return AlertDialog(
          backgroundColor: livePalette.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: livePalette.borderStrong, width: 1.2),
          ),
          title: Row(
            children: [
              Icon(Icons.fact_check_outlined, size: 20, color: livePalette.brandAccent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '启动投研前 · 模型与数据源连通确认',
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: livePalette.textPrimary),
                ),
              ),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 520),
            child: SingleChildScrollView(
              child: SizedBox(
                width: 560,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 标的与当前时段采数口径预告条
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(
                        color: livePalette.cyanSoft.withValues(alpha: livePalette.isDark ? 0.36 : 0.65),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: livePalette.cyanLine),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                '目标标的：$targetName（$symbol）',
                                style: TextStyle(fontSize: 12.6, fontWeight: FontWeight.w800, color: livePalette.textPrimary),
                              ),
                              MiniTag.tone(livePalette, sessionInfo.title, 'cyan'),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '行情口径规则：${sessionInfo.ruleHint}',
                            style: TextStyle(fontSize: 11.2, color: livePalette.textSecondary, height: 1.4),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '请确认已在「⚙ 模型与数据源设置」完成连通测试；您也可以直接点击下方「⚡ 就地一键测试」在弹窗内并发测通（保持当前主题不变）。',
                      style: TextStyle(fontSize: 11.8, color: livePalette.textSecondary, height: 1.48),
                    ),
                    const SizedBox(height: 10),

                    // 数据源实时三态速览
                    Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: livePalette.elevated,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: dsSt == 'red' ? livePalette.coralLine : livePalette.borderSubtle),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Row(
                                  children: [
                                    if (s.hubTransferring)
                                      SizedBox(
                                        width: 12,
                                        height: 12,
                                        child: CircularProgressIndicator(strokeWidth: 2, color: livePalette.brandAccent),
                                      )
                                    else
                                      StudioDot(color: dsCol, size: 7.5, glow: dsSt == 'green'),
                                    const SizedBox(width: 7),
                                    Expanded(
                                      child: Text(
                                        'SparkData 官方数据源',
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontSize: 12.4, fontWeight: FontWeight.w700, color: livePalette.textPrimary),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              MiniTag.tone(
                                livePalette,
                                s.hubTransferring ? '检测中…' : '${ds['label'] ?? ''}',
                                s.hubTransferring ? 'cyan' : dsTone,
                              ),
                            ],
                          ),
                          if (intradayWarn) ...[
                            const SizedBox(height: 5),
                            Text(
                              '⚠ 当前处于 A 股盘中时段，账号未开通/未点亮「日内分时行情」模块，将诚实采用上一交易日收盘数据并标注提示。',
                              style: TextStyle(fontSize: 10.8, color: livePalette.amber, height: 1.4),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 9),

                    // 参会专家模型三态清单
                    Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: livePalette.elevated,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: livePalette.borderSubtle),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                '本次参会专家与绑定模型状态',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: livePalette.textPrimary),
                              ),
                              MiniTag.tone(
                                livePalette,
                                '${s.readyLiveExpertsCount}/${activeExperts.length} 真模型就绪',
                                s.readyLiveExpertsCount > 0 ? 'green' : 'amber',
                              ),
                            ],
                          ),
                          const SizedBox(height: 7),
                          if (activeExperts.isEmpty)
                            Text('当前未启用任何投研专家，将按基础行情生成量化数据研报。', style: TextStyle(fontSize: 11.2, color: livePalette.textMuted))
                          else
                            ...activeExperts.map((exp) {
                              final st = s.resolveExpertStatus(exp);
                              final pinging = st.providerId.isNotEmpty && s.pingingProviderIds.contains(st.providerId);
                              final dotCol = !st.moduleActive
                                  ? livePalette.amber
                                  : (st.modelStatus == 'passed'
                                      ? livePalette.emerald
                                      : (st.modelStatus == 'failed' ? livePalette.coral : livePalette.amber));
                              final tagText = pinging
                                  ? '检测中…'
                                  : (!st.moduleActive
                                      ? '🔒 需「${st.moduleName}」'
                                      : (st.modelStatus == 'passed'
                                          ? '✓ 已就绪${st.latencyMs > 0 ? ' · ${st.latencyMs}ms' : ''}'
                                          : (st.modelStatus == 'failed'
                                              ? '✕ ${st.modelErrorHint}'
                                              : '● 待连通测试')));
                              final tagTone = pinging
                                  ? 'cyan'
                                  : (!st.moduleActive
                                      ? 'amber'
                                      : (st.modelStatus == 'passed'
                                          ? 'green'
                                          : (st.modelStatus == 'failed' ? 'red' : 'amber')));
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 5.5),
                                child: Row(
                                  children: [
                                    if (pinging)
                                      SizedBox(
                                        width: 11,
                                        height: 11,
                                        child: CircularProgressIndicator(strokeWidth: 1.8, color: livePalette.brandAccent),
                                      )
                                    else
                                      StudioDot(color: dotCol, size: 6.5, glow: st.readyForLiveDebate),
                                    const SizedBox(width: 7),
                                    Expanded(
                                      child: Text(
                                        '${exp['name']} · ${st.modelName}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: livePalette.textPrimary),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    MiniTag.tone(livePalette, tagText, tagTone),
                                  ],
                                ),
                              );
                            }),
                          if (anyNonGreenExpert) ...[
                            const SizedBox(height: 4),
                            Text(
                              '提示：未测通真模型的席位将自动基于实采客观数据生成结构化 6 章节量化数据研报，绝不编造虚构数字。',
                              style: TextStyle(fontSize: 10.6, color: livePalette.textMuted, height: 1.4),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),

                    // 今日连通全绿免重复弹窗勾选框
                    InkWell(
                      onTap: () => s.setSkipResearchConfirmToday(!s.skipResearchConfirmToday),
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              s.skipResearchConfirmToday ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                              size: 18,
                              color: s.skipResearchConfirmToday ? livePalette.emerald : livePalette.textMuted,
                            ),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '今日连通全绿时不再重复弹窗',
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: livePalette.textPrimary),
                                  ),
                                  Text(
                                    '仅当今日数据源正常且参会专家绑定模型全部测通（🟢）、未改动配置时静默直跑；出现黄/红灯或修改配置仍会自动拦截提醒。',
                                    style: TextStyle(fontSize: 10.6, color: livePalette.textMuted, height: 1.38),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            StudioBtn(
              p: livePalette,
              label: s.testingAllConnectivity
                  ? '⚡ 就地体检中 (${s.testAllCompletedCount}/${s.testAllTotalCount})…'
                  : '⚡ 就地一键测试',
              variant: 'emerald',
              onTap: s.testingAllConnectivity
                  ? null
                  : () => s.runConcurrentConnectivityCheck(
                        onlyProviderIds: activeProviderIds.isEmpty ? null : activeProviderIds.toList(),
                      ),
            ),
            StudioBtn(
              p: livePalette,
              label: '⚙ 去设置页',
              onTap: () {
                Navigator.pop(ctx);
                s.selectNav(7);
              },
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.pop(ctx);
                s.syncAndRunResearch(symbol);
              },
              child: const Text('确认已完成，开始投研'),
            ),
          ],
        );
      },
    ),
  );
}

/// 个股深度投研（多专家客观体检、多空辩论、财务估值与 6 章节深度研报 + 10 版本历史时间轴）：
/// - 顶部标的头（优先最新采回价 + 分时段口径徽标 + 降级诚实提醒）+ 内置 4 大投研子功能 Tabs
/// - 左栏 29%：投研标的池（与总控台 1:1 搜股加池拉齐 + 全池一键刷价 + 选中强高亮 + 池外锚点卡）+ DIY 投研专家团真实三态灯
/// - 右栏 71%：⇶ 数据枢纽联动条（4 阶段真进度）+ 4 大子视图（6 章节深度研报、10 版本历史时间轴、完整 Markdown 导出与满血送入研究室）
class ResearchDeptPage extends StatefulWidget {
  final StudioStore store;
  final StudioPalette p;

  const ResearchDeptPage({super.key, required this.store, required this.p});

  @override
  State<ResearchDeptPage> createState() => _ResearchDeptPageState();
}

class _ResearchDeptPageState extends State<ResearchDeptPage> {
  int _subTab = 0; // 0 决策体检 | 1 多空辩论 | 2 财务与估值 | 3 研报档案
  final _searchCtrl = TextEditingController();
  bool _searching = false;
  bool _hasSearched = false;
  List<JsonMap> _searchResults = [];

  @override
  void initState() {
    super.initState();
    _bindCallbacks();
  }

  @override
  void didUpdateWidget(covariant ResearchDeptPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _bindCallbacks();
  }

  void _bindCallbacks() {
    widget.store.onRequestStartResearch = (sym) {
      if (mounted) {
        requestStartResearchWithConfirm(context, widget.store, widget.p, sym);
      }
    };
  }

  @override
  void dispose() {
    widget.store.onRequestStartResearch = null;
    _searchCtrl.dispose();
    super.dispose();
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
    final cat = '${cand['category'] ?? '投研自选'}';
    if (sym.isEmpty) return;
    await widget.store.addSymbol(sym, name, category: cat, source: 'research');
    if (!mounted) return;
    setState(() {
      _searchResults = _searchResults
          .map((it) => it['symbol'] == sym ? {...it, 'in_pool': true} : it)
          .toList();
    });
  }

  static const _defaultTargets = [
    {'symbol': 'XSHG:600519', 'name': '贵州茅台', 'sector': '白酒消费 · 公开预览白名单', 'price': '—', 'chg': '—', 'is_neg': false},
    {'symbol': 'XSHG:600036', 'name': '招商银行', 'sector': '金融蓝筹 · 公开预览白名单', 'price': '—', 'chg': '—', 'is_neg': false},
    {'symbol': 'XSHE:300750', 'name': '宁德时代', 'sector': '新能源电池 · 创业板核心', 'price': '—', 'chg': '—', 'is_neg': false},
  ];

  ({String badgeText, String tone}) _resolvePriceBasisBadge(JsonMap rep, JsonMap? matchedPool) {
    final rawLabel = '${rep['price_basis_label'] ?? matchedPool?['price_basis_label'] ?? ''}'.trim();
    final basis = '${rep['price_basis'] ?? matchedPool?['price_basis'] ?? ''}'.trim();
    final session = '${rep['market_session'] ?? matchedPool?['market_session'] ?? ''}'.trim();
    final asOf = '${rep['price_as_of'] ?? matchedPool?['price_as_of'] ?? ''}'.trim();

    if (rawLabel.isNotEmpty) {
      if (basis == 'intraday' || session == 'intraday') {
        return (badgeText: rawLabel.startsWith('●') ? rawLabel : '● $rawLabel', tone: 'cyan');
      }
      if (basis == 'today_close' || session == 'post_close') {
        return (badgeText: rawLabel.startsWith('✓') ? rawLabel : '✓ $rawLabel', tone: 'green');
      }
      return (badgeText: rawLabel.startsWith('○') ? rawLabel : '○ $rawLabel', tone: 'amber');
    }
    if (asOf.isNotEmpty) {
      if (basis == 'intraday' || session == 'intraday') {
        return (badgeText: '● 盘中日内 · $asOf', tone: 'cyan');
      }
      if (basis == 'prev_close' || session == 'pre_market') {
        return (badgeText: '○ 盘前·上交易日收盘 $asOf', tone: 'amber');
      }
      return (badgeText: '✓ 当日收盘 · $asOf', tone: 'green');
    }
    return (badgeText: '○ 本地快照 · 待重采刷新', tone: 'muted');
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final p = widget.p;
    final rep = s.currentReport;
    final repSym = '${rep['symbol'] ?? ''}'.trim();
    final sym = repSym.isNotEmpty && repSym == s.currentResearchSymbol ? repSym : s.currentResearchSymbol;
    final matchedPool = s.symbolPool.where((e) => '${e['symbol']}' == sym).firstOrNull;
    final repMatchesCurrent = repSym.isEmpty || repSym == sym;

    final name = '${(repMatchesCurrent ? rep['name'] : null) ?? matchedPool?['name'] ?? sym}';
    final sector = '${(repMatchesCurrent ? rep['sector'] : null) ?? matchedPool?['category'] ?? 'A 股 / ETF 研究标的'}';

    // ★ 修复价格反向覆盖 Bug：优先采用最新采回的 report['price'] / report['chg']，不被池内旧种子价覆盖！
    final repPrice = repMatchesCurrent ? '${rep['price'] ?? ''}'.trim() : '';
    final repChg = repMatchesCurrent ? '${rep['chg'] ?? ''}'.trim() : '';
    final poolPrice = '${matchedPool?['price'] ?? ''}'.trim();
    final poolChg = '${matchedPool?['chg'] ?? ''}'.trim();

    final hasFreshRepPrice = repPrice.isNotEmpty && repPrice != '—' && repPrice != '--';
    final price = hasFreshRepPrice
        ? repPrice
        : ((poolPrice.isNotEmpty && poolPrice != '—') ? poolPrice : '—');
    final chg = (hasFreshRepPrice && repChg.isNotEmpty)
        ? repChg
        : ((poolChg.isNotEmpty && poolChg != '—') ? poolChg : (repChg.isNotEmpty ? repChg : '—'));
    final isNeg = (hasFreshRepPrice
            ? (rep['is_neg'] == true)
            : (matchedPool != null ? matchedPool['is_neg'] == true : rep['is_neg'] == true)) ||
        chg.startsWith('-');

    final basisBadge = _resolvePriceBasisBadge(repMatchesCurrent ? rep : const {}, matchedPool);
    final priceDegraded = repMatchesCurrent && rep['price_degraded'] == true;
    final priceNotice = repMatchesCurrent ? '${rep['price_notice'] ?? ''}'.trim() : '';

    final upCol = p.pnlUp(s.pnlIntl);
    final dnCol = p.pnlDown(s.pnlIntl);
    final upSoft = upCol.withValues(alpha: p.isDark ? 0.16 : 0.11);
    final dnSoft = dnCol.withValues(alpha: p.isDark ? 0.16 : 0.11);

    final poolSource = s.symbolPool.isNotEmpty
        ? s.symbolPool
            .map((e) {
              final eSym = '${e['symbol'] ?? ''}';
              final useRep = eSym == sym && hasFreshRepPrice;
              final eChg = useRep ? chg : '${e['chg'] ?? '—'}';
              return <String, dynamic>{
                'symbol': eSym,
                'name': '${e['name'] ?? eSym}',
                'sector': '${e['category'] ?? '自选观察标的'}',
                'price': useRep ? price : '${e['price'] ?? '—'}',
                'chg': eChg,
                'is_neg': (useRep ? isNeg : (e['is_neg'] == true)) || eChg.startsWith('-'),
              };
            })
            .toList()
        : _defaultTargets;

    final inPoolList = poolSource.any((w) => '${w['symbol']}' == sym);

    // 投研核心 5 大官方模块实时状态（100% 同步数据枢纽）
    final hubMods = objects(s.dataHub['modules']);
    const researchCoreCodes = ['basic', 'financial', 'valuation', 'capital', 'research'];
    const fallbackNames = {
      'basic': '基础行情',
      'financial': '财务与基本面',
      'valuation': '估值与因子',
      'capital': '资金与交易',
      'research': '一致预期与评级',
    };
    final readyExpertCount = s.readyLiveExpertsCount;
    final researchModChips = researchCoreCodes.map((code) {
      final found = hubMods.where((m) => '${m['code']}' == code).firstOrNull;
      final modName = '${found?['name'] ?? fallbackNames[code] ?? code}';
      final unlocked = found != null ? found['unlocked'] == true : (code == 'basic');
      final enabled = found != null ? found['enabled'] == true : (code == 'basic');
      final isFaultMod = s.dataHubState == 'fault' &&
          enabled &&
          (s.failedHubModules.isEmpty || s.failedHubModules.contains(code));
      final String prefix;
      final String tone;
      if (!unlocked) {
        prefix = '🔒';
        tone = 'amber';
      } else if (!enabled) {
        prefix = '○';
        tone = 'muted';
      } else if (isFaultMod) {
        prefix = '✕';
        tone = 'red';
      } else {
        prefix = '✓';
        tone = 'green';
      }
      return (name: modName, prefix: prefix, tone: tone, enabled: enabled && unlocked);
    }).toList();

    final hubFault = s.datasourceStatus == 'red' || s.dataHubState == 'fault';
    final hubRunning = s.dataHubState == 'running' || s.busy;
    final hubStateText = hubFault ? '故障（快照保护）' : (hubRunning ? '运行（采数中）' : '就绪（${s.researchSyncedAt}）');
    final hubDotCol = hubFault ? p.coral : (s.datasourceStatus == 'green' ? p.emerald : p.amber);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1400),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ==================== 顶部：当前研究标的头 + 分时段行情口径徽标 + 4 大子功能 Tabs ====================
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(-0.72, 0),
                    radius: 0.9,
                    colors: [p.cyanSoft.withValues(alpha: p.isDark ? 0.55 : 0.50), p.surface],
                  ),
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: p.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 14,
                      runSpacing: 8,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Wrap(
                          spacing: 9,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: p.isDark ? p.elevated : p.brandAccentSoft,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: p.isDark ? p.borderStrong : p.brandAccentLine),
                              ),
                              child: Text(
                                sym,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: p.isDark ? const Color(0xFF67E8F9) : p.brandAccent,
                                ),
                              ),
                            ),
                            Text(name, style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
                            Text(
                              price,
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                                color: p.textPrimary,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7.5, vertical: 2.5),
                              decoration: BoxDecoration(
                                color: isNeg ? dnSoft : upSoft,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                chg,
                                style: TextStyle(
                                  fontSize: 11.8,
                                  fontWeight: FontWeight.w800,
                                  color: isNeg ? dnCol : upCol,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                            MiniTag.tone(p, basisBadge.badgeText, priceDegraded ? 'amber' : basisBadge.tone),
                            MiniTag.tone(p, sector, 'muted'),
                          ],
                        ),

                        // 4 大投研子功能 Tabs
                        Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: p.input,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: p.borderSubtle),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _subTabBtn(p, 0, '1. 决策体检'),
                              _subTabBtn(p, 1, '2. 多空辩论'),
                              _subTabBtn(p, 2, '3. 财务与估值'),
                              _subTabBtn(p, 3, '4. 研报档案'),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (priceDegraded || priceNotice.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6.5),
                        decoration: BoxDecoration(
                          color: p.amberSoft.withValues(alpha: p.isDark ? 0.42 : 0.72),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: p.amberLine),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.info_outline_rounded, size: 15, color: p.amber),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Text(
                                priceNotice.isNotEmpty
                                    ? priceNotice
                                    : '未开通日内分时模块 · 当前暂用上一交易日收盘数据（严禁伪造日内行情）',
                                style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w600, color: p.amber),
                              ),
                            ),
                            InkWell(
                              onTap: () => s.selectNav(1),
                              child: Text('去开通 ↗', style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w800, color: p.brandAccent)),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // ==================== 主体双栏：左 29% 标的池与 DIY 专家团 ｜ 右 71% 投研工作台 ====================
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 左栏 29%
                  Expanded(
                    flex: 78,
                    child: Column(
                      children: [
                        // 投研标的池（与总控台 1:1 拉齐：搜股按钮 + 加入标的池 + 全池一键刷价 + 选中强高亮 + 池外锚点卡）
                        StudioPanel(
                          p: p,
                          padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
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
                                            '投研标的池',
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w700, color: p.textPrimary),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        MiniTag.tone(p, '${s.symbolPool.length} 只', 'green'),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  if (_hasSearched)
                                    InkWell(
                                      onTap: () {
                                        _searchCtrl.clear();
                                        setState(() {
                                          _hasSearched = false;
                                          _searchResults = [];
                                        });
                                      },
                                      child: Text('返回池列表', style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w700, color: p.brandAccent)),
                                    )
                                  else
                                    InkWell(
                                      onTap: s.refreshingQuotes ? null : () => s.refreshSymbolPoolQuotes(),
                                      borderRadius: BorderRadius.circular(6),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 7.5, vertical: 3.5),
                                        decoration: BoxDecoration(
                                          color: p.elevated,
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(color: p.borderStrong),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            if (s.refreshingQuotes) ...[
                                              SizedBox(
                                                width: 10,
                                                height: 10,
                                                child: CircularProgressIndicator(strokeWidth: 1.8, color: p.brandAccent),
                                              ),
                                              const SizedBox(width: 4),
                                            ],
                                            Text(
                                              s.refreshingQuotes ? '刷价中…' : '↻ 刷新全池行情',
                                              style: TextStyle(fontSize: 10.6, fontWeight: FontWeight.w700, color: p.brandAccent),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 9),
                              // 与总控台 1:1 拉齐的搜索框 + 清空按钮 + 醒目放大镜「搜股」按钮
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
                                        hintStyle: TextStyle(fontSize: 11.2, color: p.textMuted),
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
                              const SizedBox(height: 9),

                              if (_hasSearched) ...[
                                if (_searching)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 14),
                                    child: Center(
                                      child: Text('正在检索匹配标的…', style: TextStyle(fontSize: 11.4, color: p.textMuted)),
                                    ),
                                  )
                                else if (_searchResults.isEmpty)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 14),
                                    child: Center(
                                      child: Text(
                                        '未找到匹配标的，可输入 6 位代码（如 600036）回车直接载入投研',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(fontSize: 11.2, color: p.textMuted),
                                      ),
                                    ),
                                  )
                                else
                                  ..._searchResults.map((cand) {
                                    final cSym = '${cand['symbol'] ?? ''}';
                                    final cCode = '${cand['code'] ?? (cSym.contains(':') ? cSym.split(':').last : cSym)}';
                                    final cName = '${cand['name'] ?? cSym}';
                                    final cCat = '${cand['category'] ?? ''}';
                                    final alreadyIn = cand['in_pool'] == true || s.symbolPool.any((x) => x['symbol'] == cSym);
                                    final isCur = cSym == sym;
                                    return Padding(
                                      padding: const EdgeInsets.only(bottom: 6),
                                      child: InkWell(
                                        onTap: () => s.loadResearch(cSym),
                                        borderRadius: BorderRadius.circular(8),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                                          decoration: BoxDecoration(
                                            color: isCur
                                                ? (p.isDark ? const Color(0x383B82F6) : const Color(0xFFE5EFFD))
                                                : p.elevated,
                                            borderRadius: BorderRadius.circular(8),
                                            border: Border.all(
                                              color: isCur ? p.brandAccent : (alreadyIn ? p.emeraldLine : p.borderStrong),
                                              width: isCur ? 1.6 : 1.0,
                                            ),
                                          ),
                                          child: Row(
                                            children: [
                                              Expanded(
                                                child: Wrap(
                                                  spacing: 5,
                                                  runSpacing: 3,
                                                  crossAxisAlignment: WrapCrossAlignment.center,
                                                  children: [
                                                    Text(
                                                      cName,
                                                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary),
                                                    ),
                                                    Text(
                                                      cCode,
                                                      style: TextStyle(
                                                        fontSize: 11,
                                                        fontWeight: FontWeight.w600,
                                                        color: p.brandAccent,
                                                        fontFeatures: const [FontFeature.tabularFigures()],
                                                      ),
                                                    ),
                                                    if (cCat.isNotEmpty) MiniTag.tone(p, cCat, 'muted'),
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
                                        ),
                                      ),
                                    );
                                  }),
                              ] else ...[
                                // 若当前研究标的暂未加入标的池，在池顶置顶展示同等强高亮锚点卡
                                if (!inPoolList)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: _buildWatchTargetCard(
                                      p: p,
                                      s: s,
                                      wSym: sym,
                                      wName: name,
                                      wPrice: price,
                                      wChg: chg,
                                      neg: isNeg,
                                      active: true,
                                      unpooledAnchor: true,
                                      upCol: upCol,
                                      dnCol: dnCol,
                                    ),
                                  ),
                                ...poolSource.map((w) {
                                  final wSym = '${w['symbol']}';
                                  final active = wSym == sym;
                                  final neg = w['is_neg'] == true;
                                  return Padding(
                                    padding: const EdgeInsets.only(bottom: 7),
                                    child: _buildWatchTargetCard(
                                      p: p,
                                      s: s,
                                      wSym: wSym,
                                      wName: '${w['name']}',
                                      wPrice: '${w['price']}',
                                      wChg: '${w['chg']}',
                                      neg: neg,
                                      active: active,
                                      unpooledAnchor: false,
                                      upCol: upCol,
                                      dnCol: dnCol,
                                    ),
                                  );
                                }),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),

                        // DIY 投研专家团（100% 同步设置页模型真实三态灯 + 数据原料唤醒锁）
                        StudioPanel(
                          p: p,
                          padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      Text('DIY 投研专家团', style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                      MiniTag.tone(
                                        p,
                                        '$readyExpertCount/${s.researchExperts.length} 真模型就绪',
                                        readyExpertCount > 0 ? 'green' : 'amber',
                                      ),
                                    ],
                                  ),
                                  InkWell(
                                    onTap: () => s.selectNav(7),
                                    child: MiniTag.tone(p, '配置专家 ↗', 'violet'),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 9),
                              ...s.researchExperts.map((exp) {
                                final st = s.resolveExpertStatus(exp);
                                final modelDotCol = st.modelStatus == 'passed'
                                    ? p.emerald
                                    : (st.modelStatus == 'failed' ? p.coral : p.amber);
                                final cardBorder = !st.enabled
                                    ? p.borderSubtle
                                    : (!st.moduleActive
                                        ? p.amberLine
                                        : (st.modelStatus == 'passed'
                                            ? p.emeraldLine
                                            : (st.modelStatus == 'failed' ? p.coralLine : p.amberLine)));
                                final cardBg = !st.enabled
                                    ? p.elevated
                                    : (!st.moduleActive
                                        ? p.amberSoft.withValues(alpha: p.isDark ? 0.22 : 0.45)
                                        : (st.modelStatus == 'failed'
                                            ? p.coralSoft.withValues(alpha: p.isDark ? 0.22 : 0.42)
                                            : p.elevated));

                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: InkWell(
                                    onTap: () {
                                      if (!st.moduleActive) {
                                        s.showToast('🔒「${exp['name']}」需先在数据枢纽开通并点亮「${st.moduleName}」原料卡后唤醒');
                                        return;
                                      }
                                      s.toggleResearchExpert('${exp['id']}', !st.enabled);
                                    },
                                    borderRadius: BorderRadius.circular(9),
                                    child: Opacity(
                                      opacity: st.enabled ? 1.0 : 0.56,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                        decoration: BoxDecoration(
                                          color: cardBg,
                                          borderRadius: BorderRadius.circular(9),
                                          border: Border.all(color: cardBorder),
                                        ),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                              children: [
                                                Expanded(
                                                  child: Row(
                                                    children: [
                                                      if (!st.enabled)
                                                        StudioDot(color: p.textMuted, size: 7)
                                                      else if (!st.moduleActive)
                                                        Icon(Icons.lock_outline_rounded, size: 12.5, color: p.amber)
                                                      else
                                                        StudioDot(
                                                          color: modelDotCol,
                                                          size: 7.2,
                                                          glow: st.readyForLiveDebate,
                                                        ),
                                                      const SizedBox(width: 6),
                                                      Expanded(
                                                        child: Text(
                                                          '${exp['name']}',
                                                          overflow: TextOverflow.ellipsis,
                                                          style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700, color: p.textPrimary),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                // 右侧模型徽标始终如实带该模型的红/黄/绿圆点
                                                Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2),
                                                  decoration: BoxDecoration(
                                                    color: p.input,
                                                    borderRadius: BorderRadius.circular(99),
                                                    border: Border.all(color: st.enabled ? modelDotCol.withValues(alpha: 0.55) : p.borderSubtle),
                                                  ),
                                                  child: Row(
                                                    mainAxisSize: MainAxisSize.min,
                                                    children: [
                                                      StudioDot(color: st.enabled ? modelDotCol : p.textMuted, size: 5.5),
                                                      const SizedBox(width: 4),
                                                      Text(
                                                        st.modelName,
                                                        style: TextStyle(fontSize: 9.9, fontWeight: FontWeight.w600, color: p.textSecondary),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 4),
                                            Row(
                                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    st.statusLine,
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 10.2,
                                                      fontWeight: FontWeight.w600,
                                                      color: !st.enabled
                                                          ? p.textMuted
                                                          : (!st.moduleActive
                                                              ? p.amber
                                                              : (st.modelStatus == 'passed'
                                                                  ? p.emerald
                                                                  : (st.modelStatus == 'failed' ? p.coral : p.amber))),
                                                    ),
                                                  ),
                                                ),
                                                if (st.actionLabel.isNotEmpty) ...[
                                                  const SizedBox(width: 6),
                                                  InkWell(
                                                    onTap: () => s.selectNav(st.actionNav),
                                                    child: Text(
                                                      st.actionLabel,
                                                      style: TextStyle(fontSize: 10.2, fontWeight: FontWeight.w800, color: p.brandAccent),
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              }),
                              const SizedBox(height: 8),
                              Container(
                                padding: const EdgeInsets.only(top: 9),
                                decoration: BoxDecoration(border: Border(top: BorderSide(color: p.borderSubtle))),
                                child: Wrap(
                                  spacing: 5,
                                  runSpacing: 5,
                                  children: researchModChips
                                      .map((chip) => MiniTag.tone(p, '${chip.prefix} ${chip.name}', chip.tone))
                                      .toList(),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),

                  // 右栏 71%：数据枢纽前置联动条 + 4 大投研子视图
                  Expanded(
                    flex: 188,
                    child: StudioPanel(
                      p: p,
                      padding: const EdgeInsets.fromLTRB(16, 13, 16, 15),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // ★ ⇶ 数据枢纽联动条（接入后端 4 阶段实时真进度 + 前置确认弹窗拦截） ★
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  hubFault
                                      ? p.coralSoft
                                      : (s.researchRunning
                                          ? p.cyanSoft
                                          : (s.datasourceStatus == 'green' ? p.emeraldSoft : p.amberSoft)),
                                  p.elevated,
                                ],
                                stops: const [0.0, 0.58],
                              ),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: hubFault
                                    ? p.coralLine
                                    : (s.researchRunning
                                        ? p.brandAccentLine
                                        : (s.datasourceStatus == 'green' ? p.emeraldLine : p.amberLine)),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    hubRunning || hubFault
                                        ? PulsingBeacon(color: hubDotCol, size: 6.5)
                                        : StudioDot(color: hubDotCol, size: 6.5),
                                    Text('⇶ 数据枢纽联动', style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w800, color: p.textPrimary)),
                                    Text(
                                      hubStateText,
                                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: hubDotCol),
                                    ),
                                    ...researchModChips.map((chip) => MiniTag.tone(p, '${chip.prefix} ${chip.name}', chip.tone)),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    if (s.researchRunning)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                                        decoration: BoxDecoration(
                                          gradient: LinearGradient(
                                            colors: p.isDark
                                                ? const [Color(0xFF1E3A8A), Color(0xFF0E7490)]
                                                : [p.brandAccent, p.cyan],
                                          ),
                                          borderRadius: BorderRadius.circular(9),
                                          border: Border.all(color: p.cyanLine),
                                          boxShadow: [
                                            BoxShadow(
                                              color: p.brandAccent.withValues(alpha: 0.28),
                                              blurRadius: 10,
                                              offset: const Offset(0, 2),
                                            ),
                                          ],
                                        ),
                                        child: const Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              '✦ 采数辩论中',
                                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Colors.white),
                                            ),
                                            SizedBox(width: 7),
                                            ThinkingPulseDots(color: Color(0xFF67E8F9), size: 5.2),
                                          ],
                                        ),
                                      )
                                    else
                                      StudioBtn(
                                        p: p,
                                        label: s.busy ? '引擎执行中...' : '⚡ 重采并启动辩论',
                                        variant: 'cta',
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6.5),
                                        onTap: s.busy
                                            ? null
                                            : () => requestStartResearchWithConfirm(context, s, p, sym),
                                      ),
                                    const SizedBox(width: 10),
                                    if (s.researchRunning)
                                      Expanded(
                                        child: AnticipationProgressBar(
                                          p: p,
                                          compact: true,
                                          accentStart: p.brandAccent,
                                          accentEnd: p.emerald,
                                          liveProgress: s.researchProgress,
                                          stages: const [
                                            '① 采集 SparkData 多模块真实数据（量价/财务/估值/主力资金流）',
                                            '② 主笔模型撰写 6 章节深度研究底稿与多头立论',
                                            '③ 异构红队模型独立质疑与中性合规净化审核',
                                            '④ 落盘最新研报与 10 版本历史时间轴档案并回写标的池',
                                          ],
                                        ),
                                      )
                                    else
                                      Expanded(
                                        child: Text(
                                          '启动后按当前交易时段采集多模块真实数据，生成 6 章节深度研报并自动归档至历史时间轴',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 11, color: p.textMuted),
                                        ),
                                      ),
                                    const SizedBox(width: 10),
                                    StudioBtn(
                                      p: p,
                                      label: '数据枢纽 ↗',
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                      onTap: () => s.selectNav(1),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),

                          // 4 大子功能区
                          if (_subTab == 0)
                            _buildDiagPane(p, s, repMatchesCurrent ? rep : const {})
                          else if (_subTab == 1)
                            _buildDebatePane(p, s, repMatchesCurrent ? rep : const {}, upCol, upSoft, dnCol, dnSoft)
                          else if (_subTab == 2)
                            _buildFinancePane(p, s, repMatchesCurrent ? rep : const {})
                          else
                            _buildMemoPane(p, s, repMatchesCurrent ? rep : const {}, sym, name, researchModChips),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              ComplianceDisclaimerBar(p: p),
            ],
          ),
        ),
      ),
    );
  }

  /// 左栏标的池卡片（支持浅色/深色双主题一眼可辨的强高亮：左侧 3.5px 品牌竖条 + 1.8px 品牌粗框 + 高区分底色 + `✦ 当前选中` / `当前研究（未入池）` 徽章）。
  Widget _buildWatchTargetCard({
    required StudioPalette p,
    required StudioStore s,
    required String wSym,
    required String wName,
    required String wPrice,
    required String wChg,
    required bool neg,
    required bool active,
    required bool unpooledAnchor,
    required Color upCol,
    required Color dnCol,
  }) {
    final activeBg = p.isDark ? const Color(0x3D3B82F6) : const Color(0xFFE5EFFD);
    return InkWell(
      onTap: active ? null : () => s.loadResearch(wSym),
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8.5),
        decoration: BoxDecoration(
          color: active ? activeBg : p.elevated,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: active ? p.brandAccent : p.borderSubtle,
            width: active ? 1.8 : 1.0,
          ),
          boxShadow: active
              ? [
                  BoxShadow(
                    color: p.brandAccent.withValues(alpha: p.isDark ? 0.28 : 0.16),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ]
              : null,
        ),
        child: Row(
          children: [
            if (active) ...[
              Container(
                width: 3.5,
                height: 32,
                decoration: BoxDecoration(
                  color: p.brandAccent,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 5,
                    runSpacing: 3,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        wName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.6,
                          fontWeight: active ? FontWeight.w800 : FontWeight.w700,
                          color: p.textPrimary,
                        ),
                      ),
                      if (active)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: p.brandAccent,
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            unpooledAnchor ? '当前研究（未入池）' : '✦ 当前选中',
                            style: const TextStyle(fontSize: 9.2, fontWeight: FontWeight.w800, color: Colors.white),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 1.5),
                  Text(wSym, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.4, color: p.textMuted)),
                ],
              ),
            ),
            const SizedBox(width: 6),
            if (unpooledAnchor)
              StudioBtn(
                p: p,
                label: '＋ 加入标的池',
                variant: 'cta',
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                onTap: () => s.addSymbol(wSym, wName, category: '投研送入', source: 'research'),
              )
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    wPrice,
                    style: TextStyle(
                      fontSize: 12.2,
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Text(
                    wChg,
                    style: TextStyle(
                      fontSize: 10.8,
                      fontWeight: FontWeight.w700,
                      color: neg ? dnCol : upCol,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  bool _isModuleReady(StudioStore s, String code) {
    final hubMods = objects(s.dataHub['modules']);
    final found = hubMods.where((m) => '${m['code']}' == code).firstOrNull;
    if (found == null) return code == 'basic';
    return found['unlocked'] == true && found['enabled'] == true;
  }

  static String _cleanMetricText(dynamic raw) {
    if (raw == null) return '';
    final t = '$raw'.trim();
    if (t.isEmpty || t == '—' || t == '--' || t == 'null' || t == '待同步') return '';
    return t;
  }

  /// 子功能 1：决策体检（4 KPI + 压力支撑带结构图 + 青→绿梯度五维评分 + 双列客观摘要，空态零假数）
  Widget _buildDiagPane(StudioPalette p, StudioStore s, JsonMap rep) {
    final valReady = _isModuleReady(s, 'valuation');
    final finReady = _isModuleReady(s, 'financial');

    final rawPrices = (rep['prices'] as List?) ?? (rep['curve'] as List?);
    final prices = rawPrices != null
        ? rawPrices.whereType<num>().map((e) => e.toDouble()).where((v) => v.isFinite).toList()
        : const <double>[];

    final rawPe = _cleanMetricText(rep['pe']);
    final rawPePct = rep['pe_pct'] is num ? (rep['pe_pct'] as num).toInt() : int.tryParse('${rep['pe_pct'] ?? ''}');
    final peValue = rawPe.isNotEmpty ? rawPe : '—';
    final hasValidPePct = rawPe.isNotEmpty && rawPePct != null && rawPePct > 0;
    final peSub = hasValidPePct
        ? '历史 $rawPePct% 分位'
        : (valReady ? '待采数' : '🔒 需解锁估值模块');

    final rawPb = _cleanMetricText(rep['pb']);
    final rawRoe = _cleanMetricText(rep['roe']);
    final pbRoeValue = (rawPb.isEmpty && rawRoe.isEmpty)
        ? '—'
        : '${rawPb.isEmpty ? '—' : rawPb} · ${rawRoe.isEmpty ? '—' : rawRoe}';
    final pbRoeSub = (rawPb.isNotEmpty || rawRoe.isNotEmpty)
        ? '估值与盈利参考'
        : ((!valReady || !finReady) ? '🔒 需解锁估值/财务模块' : '待采数');

    final rawHv20 = _cleanMetricText(rep['hv20']);
    final hvValue = rawHv20.isNotEmpty ? rawHv20 : '—';
    final hvSub = rawHv20.isNotEmpty ? '仓位波动率倒数参考' : '待采数';

    final rawRv = _cleanMetricText(rep['rv_days']);
    final rvValue = rawRv.isNotEmpty ? rawRv : '—';
    final rvSub = rawRv.isNotEmpty
        ? '财报披露窗口监测'
        : (finReady ? '待采数' : '🔒 需解锁财务模块');

    final rawZone = _cleanMetricText(rep['zone_tag']);
    final zoneText = rawZone.isNotEmpty ? rawZone : '— · 待采数';

    final rawTotalScore = rep['total_score'] is num
        ? (rep['total_score'] as num).toInt()
        : int.tryParse('${rep['total_score'] ?? ''}');

    final serverScores = objects(rep['scores']);
    final scoreItems = serverScores.isNotEmpty
        ? serverScores
        : <JsonMap>[
            {'name': '盈利质量', 'score': null, 'reason': finReady ? '待采数' : '🔒 需财务'},
            {'name': '估值水位', 'score': null, 'reason': valReady ? '待采数' : '🔒 需估值'},
            {'name': '现金流质量', 'score': null, 'reason': finReady ? '待采数' : '🔒 需财务'},
            {'name': '趋势动量', 'score': null, 'reason': '待采数'},
            {'name': '财报安全', 'score': null, 'reason': finReady ? '待采数' : '🔒 需财务'},
          ];

    final rawPros = _cleanMetricText(rep['pros']);
    final rawRisks = _cleanMetricText(rep['risks']);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: _kpiBox(p, 'PE-TTM / 分位', peValue, peSub)),
            const SizedBox(width: 9),
            Expanded(child: _kpiBox(p, 'PB / ROE', pbRoeValue, pbRoeSub)),
            const SizedBox(width: 9),
            Expanded(child: _kpiBox(p, '20日年化波动率', hvValue, hvSub)),
            const SizedBox(width: 9),
            Expanded(child: _kpiBox(p, '财报安全窗', rvValue, rvSub)),
          ],
        ),
        const SizedBox(height: 11),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 132,
              child: Container(
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: p.elevated,
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: p.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Text(
                            '趋势与关键支撑 / 压力区间（近 90 日）',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700, color: p.textPrimary),
                          ),
                        ),
                        const SizedBox(width: 6),
                        MiniTag.tone(p, zoneText, rawZone.isNotEmpty ? 'cyan' : 'muted'),
                      ],
                    ),
                    const SizedBox(height: 9),
                    ResearchZoneChart(p: p, prices: prices, height: 178),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 88,
              child: Container(
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: p.elevated,
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: p.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('五维客观体检', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700, color: p.textPrimary)),
                        MiniTag.tone(
                          p,
                          (serverScores.isNotEmpty && rawTotalScore != null && rawTotalScore > 0)
                              ? '综合 $rawTotalScore / 100'
                              : '综合 — · 待采数',
                          (serverScores.isNotEmpty && rawTotalScore != null && rawTotalScore > 0) ? 'green' : 'muted',
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    ...scoreItems.map((sc) {
                      final rawSc = sc['score'];
                      final numSc = rawSc is num ? rawSc.toDouble() : double.tryParse('${rawSc ?? ''}');
                      final hasVal = numSc != null && numSc.isFinite;
                      final v = hasVal ? numSc.clamp(0.0, 100.0) : 0.0;
                      final emptyReason = '${sc['reason'] ?? '待采数'}';
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 82,
                              child: Text('${sc['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.6, color: p.textSecondary)),
                            ),
                            Expanded(
                              child: Container(
                                height: 7,
                                decoration: BoxDecoration(
                                  color: p.isDark ? const Color(0xFF1A2A48) : const Color(0xFFE6E0D4),
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: hasVal
                                    ? FractionallySizedBox(
                                        alignment: Alignment.centerLeft,
                                        widthFactor: v / 100.0,
                                        child: Container(
                                          decoration: const BoxDecoration(
                                            gradient: LinearGradient(colors: [Color(0xFF06B6D4), Color(0xFF10B981)]),
                                          ),
                                        ),
                                      )
                                    : const SizedBox.shrink(),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: hasVal ? 32 : 66,
                              child: Text(
                                hasVal ? '${v.toInt()}' : '— $emptyReason',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontSize: hasVal ? 11.8 : 10.0,
                                  fontWeight: FontWeight.w700,
                                  color: hasVal ? p.textPrimary : p.textMuted,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 11),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: p.cyanSoft.withValues(alpha: p.isDark ? 0.45 : 0.75),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: p.cyanLine),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('✦ 核心客观线索', style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700, color: p.emerald)),
                    const SizedBox(height: 3),
                    Text(
                      rawPros.isNotEmpty ? rawPros : '— · 待采数（点击上方「采数并运行 AI 投研」拉取真实数据后生成客观分析，绝不展示未验证数字）',
                      style: TextStyle(fontSize: 11.8, color: p.textSecondary, height: 1.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('⚠ 关键风险约束', style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700, color: p.amber)),
                    const SizedBox(height: 3),
                    Text(
                      rawRisks.isNotEmpty ? rawRisks : '— · 待采数（执行真实采数后结合波动率、流动性与财务 PIT 窗口输出客观风险提示）',
                      style: TextStyle(fontSize: 11.8, color: p.textSecondary, height: 1.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 子功能 2：多空辩论（原料+真模型就绪席位条 + 双色渐变对抗栏 + 裁判客观综述）
  Widget _buildDebatePane(StudioPalette p, StudioStore s, JsonMap rep, Color upCol, Color upSoft, Color dnCol, Color dnSoft) {
    final bulls = objects(rep['bulls']).isNotEmpty
        ? objects(rep['bulls'])
        : const [
            {'title': '趋势与波动结构参考 [基础行情]', 'body': '点击上方「⚡ 重采并启动辩论」获取该标的真实量价与多专家辩论观点。', 'expert': '量价与技术分析师'},
          ];
    final bears = objects(rep['bears']).isNotEmpty
        ? objects(rep['bears'])
        : const [
            {'title': '回撤与趋势失守约束 [基础行情]', 'body': '须结合 60 日均线与波动率目标控制仓位，严防单一维度盲区。', 'expert': '量价与技术分析师'},
          ];
    final isLiveLlm = rep['debate_mode'] == 'live_llm';
    final awakeNames = (rep['awake_experts'] as List?)?.map((e) => '$e').toList() ??
        s.researchExperts.where((e) => s.resolveExpertStatus(e).readyForLiveDebate).map((e) => '${e['name']}').toList();
    final sleepingNames = (rep['sleeping_experts'] as List?)?.map((e) => '$e').toList() ??
        s.researchExperts.where((e) => !s.resolveExpertStatus(e).moduleActive).map((e) => '${e['name']}').toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: p.elevated,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: isLiveLlm ? p.violetLine : p.borderSubtle),
          ),
          child: Wrap(
            spacing: 7,
            runSpacing: 5,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  MiniTag.tone(
                    p,
                    isLiveLlm ? '✦ 真模型异构多空辩论' : '⚙ 真实数据量化研判',
                    isLiveLlm ? 'violet' : 'cyan',
                  ),
                  Text('本轮参会专家：', style: TextStyle(fontSize: 11.4, color: p.textMuted)),
                  if (awakeNames.isEmpty)
                    MiniTag.tone(p, '客观量化基线', 'muted')
                  else
                    ...awakeNames.map((n) => MiniTag.tone(p, '✓ $n', 'green')),
                ],
              ),
              if (!isLiveLlm)
                InkWell(
                  onTap: () => s.selectNav(7),
                  child: Text('配并测通 LLM Key 激活真模型对抗 ↗', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: p.violet)),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: _debateColumn(p, '▲ 多头立论席（客观正面证据）', bulls, upCol, upSoft)),
            const SizedBox(width: 12),
            Expanded(child: _debateColumn(p, '▼ 空头质询席（客观风险质疑）', bears, dnCol, dnSoft)),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: p.elevated,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: p.borderStrong),
          ),
          child: Row(
            children: [
              MiniTag.tone(p, '⚖️ 裁判席客观综述', 'cyan'),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '${rep['judge'] ?? '多空核心分歧集中在趋势结构与波动约束的权重取舍；请结合客观量化指标审慎验证。'}',
                  style: TextStyle(fontSize: 12, color: p.textSecondary, height: 1.5),
                ),
              ),
            ],
          ),
        ),
        if (sleepingNames.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: p.amberSoft.withValues(alpha: p.isDark ? 0.35 : 0.65),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.amberLine),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    '🔒 尚有 ${sleepingNames.length} 位专家原料未点亮（${sleepingNames.join('、')}）· 在数据枢纽点亮对应 SparkData 原料卡即可纳入深度采数',
                    style: TextStyle(fontSize: 11.4, color: p.textSecondary),
                  ),
                ),
                const SizedBox(width: 10),
                StudioBtn(
                  p: p,
                  label: '去数据枢纽点亮 →',
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  onTap: () => s.selectNav(1),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _debateColumn(StudioPalette p, String header, List<JsonMap> args, Color accent, Color softBg) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [softBg, p.elevated],
          stops: const [0.0, 0.58],
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.40)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(header, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: accent)),
          const SizedBox(height: 10),
          ...args.map(
            (a) => Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 9),
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
              decoration: BoxDecoration(
                color: p.isDark ? const Color(0x8F070D19) : p.surface,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: p.borderSubtle),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text('${a['title'] ?? ''}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary)),
                      ),
                      if ('${a['expert'] ?? ''}'.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        MiniTag.tone(p, '${a['expert']}', 'muted'),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text('${a['body'] ?? ''}', style: TextStyle(fontSize: 11.8, color: p.textSecondary, height: 1.5)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 子功能 3：财务与估值（双三色渐变估值温度计 + PIT 多期财务趋势表，未采数/未解锁零假数）
  Widget _buildFinancePane(StudioPalette p, StudioStore s, JsonMap rep) {
    final valReady = _isModuleReady(s, 'valuation');
    final rawPe = _cleanMetricText(rep['pe']);
    final rawPb = _cleanMetricText(rep['pb']);
    final pePct = (rep['pe_pct'] is num)
        ? (rep['pe_pct'] as num).toDouble()
        : double.tryParse('${rep['pe_pct'] ?? ''}');
    final pbPct = (rep['pb_pct'] is num)
        ? (rep['pb_pct'] as num).toDouble()
        : double.tryParse('${rep['pb_pct'] ?? ''}');
    final finRows = objects(rep['fin_rows']);
    final valReason = valReady ? '待采数' : '🔒 需解锁估值与因子模块';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: p.elevated,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: p.borderSubtle),
          ),
          child: Row(
            children: [
              Expanded(
                child: ValuationThermometer(
                  p: p,
                  title: 'PE-TTM 历史估值温度计',
                  valueText: rawPe.isNotEmpty ? rawPe : '—',
                  percentile: pePct,
                  hasData: rawPe.isNotEmpty && pePct != null,
                  emptyReason: valReason,
                ),
              ),
              const SizedBox(width: 22),
              Expanded(
                child: ValuationThermometer(
                  p: p,
                  title: 'PB-LF 市净率历史温度计',
                  valueText: rawPb.isNotEmpty ? rawPb : '—',
                  percentile: pbPct,
                  hasData: rawPb.isNotEmpty && pbPct != null,
                  emptyReason: valReason,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: p.elevated,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: p.borderSubtle),
          ),
          child: Column(
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Wrap(
                    spacing: 7,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text('核心财务趋势（SparkData PIT 按公告日对齐）', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700, color: p.textPrimary)),
                      ConceptTooltip(p: p, term: 'PIT', tone: 'cyan'),
                    ],
                  ),
                  MiniTag.tone(
                    p,
                    finRows.isNotEmpty ? '✓ 已同步 ${finRows.length} 期真实财报' : '🔒 需解锁「财务与基本面」模块',
                    finRows.isNotEmpty ? 'green' : 'amber',
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (finRows.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: Text(
                    '尚未同步该标的 PIT 财务明细（拒绝展示预设假财报）。请在数据枢纽点亮「财务与基本面」模块并点击「▶ 采数并运行 AI 投研」。',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11.8, color: p.textMuted, height: 1.5),
                  ),
                )
              else ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.borderSubtle))),
                  child: Row(
                    children: [
                      Expanded(flex: 24, child: Text('报告期', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.textMuted))),
                      Expanded(flex: 19, child: Text('营收同比', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.textMuted))),
                      Expanded(flex: 19, child: Text('归母净利同比', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.textMuted))),
                      Expanded(flex: 19, child: Text('ROE', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.textMuted))),
                      Expanded(flex: 19, child: Text('净现比 OCF/NP', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.textMuted))),
                    ],
                  ),
                ),
                ...finRows.map(
                  (r) => Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.borderSubtle))),
                    child: Row(
                      children: [
                        Expanded(flex: 24, child: Text('${r['period']}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary))),
                        Expanded(flex: 19, child: Text('${r['rev']}', textAlign: TextAlign.right, style: TextStyle(fontSize: 12, color: p.textPrimary, fontFeatures: const [FontFeature.tabularFigures()]))),
                        Expanded(flex: 19, child: Text('${r['net']}', textAlign: TextAlign.right, style: TextStyle(fontSize: 12, color: p.textPrimary, fontFeatures: const [FontFeature.tabularFigures()]))),
                        Expanded(flex: 19, child: Text('${r['roe']}', textAlign: TextAlign.right, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.emerald, fontFeatures: const [FontFeature.tabularFigures()]))),
                        Expanded(flex: 19, child: Text('${r['ocf']}', textAlign: TextAlign.right, style: TextStyle(fontSize: 12, color: p.textSecondary, fontFeatures: const [FontFeature.tabularFigures()]))),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// 子功能 4：6 章节深度研报档案 + 10 版本历史时间轴 + 完整长版 Markdown 导出 + 满血带上下文送入 AI 策略研究室
  Widget _buildMemoPane(
    StudioPalette p,
    StudioStore s,
    JsonMap rep,
    String sym,
    String name,
    List<({String name, String prefix, String tone, bool enabled})> fallbackModChips,
  ) {
    final sections = objects(rep['report_sections']);
    final modCoverage = objects(rep['module_coverage']);
    final memoObj = rep['memo'] is JsonMap ? rep['memo'] as JsonMap : const <String, dynamic>{};
    final thesis = '${rep['memo_thesis'] ?? memoObj['thesis'] ?? '尚未生成该标的研报结论；点击上方「采数并运行 AI 投研」获取真实客观研究结论。'}';
    final quantHint = '${rep['memo_quant_hint'] ?? memoObj['quant_hint'] ?? '可提取「60日均线趋势过滤 + 波动率倒数定仓」送入 AI 策略工坊做回测验证。'}';

    final engineRaw = '${rep['engine_mode'] ?? rep['debate_mode'] ?? ''}'.toLowerCase();
    final (engineLabel, engineTone) = switch (engineRaw) {
      'dual_live_llm' || 'heterogeneous_dual' => ('✦ 双模型异构深度研报', 'violet'),
      'single_live_llm' || 'live_llm' => ('✦ 真模型深度研报', 'violet'),
      _ => ('⚙ 量化数据研报', 'cyan'),
    };

    final basisLabel = '${rep['price_basis_label'] ?? rep['price_as_of'] ?? '本地行情快照'}';
    final fullMd = _assembleFullMarkdown(rep, name, sym, basisLabel, engineLabel, sections, thesis, quantHint);
    final wordCount = (rep['word_count'] as num?)?.toInt() ?? fullMd.replaceAll(RegExp(r'\s+'), '').length;
    final historyItems = s.researchHistory;
    final histCount = historyItems.isNotEmpty
        ? historyItems.length
        : ((rep['history_count'] as num?)?.toInt() ?? 0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 历史研报回看淡琥珀提示条 + 一键回到最新研报
        if (s.viewingHistoricalReport) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8.5),
            decoration: BoxDecoration(
              color: p.amberSoft.withValues(alpha: p.isDark ? 0.45 : 0.78),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.amberLine, width: 1.2),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Icon(Icons.history_rounded, size: 16, color: p.amber),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          '正在回看历史研报档案 · ${rep['synced_at'] ?? ''}（$basisLabel · 价格 ${rep['price'] ?? '—'}）',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700, color: p.textPrimary),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                StudioBtn(
                  p: p,
                  label: '回到最新研报',
                  variant: 'cta',
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
                  onTap: () => s.returnToLatestReport(),
                ),
              ],
            ),
          ),
        ],

        // 标题与动作栏
        Wrap(
          spacing: 8,
          runSpacing: 6,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  sections.isNotEmpty ? '深度结构化投研档案（6 章节完整版）' : '结构化投研备忘录（Markdown 可导出）',
                  style: TextStyle(fontSize: 13.4, fontWeight: FontWeight.w800, color: p.textPrimary),
                ),
                MiniTag.tone(p, '约 $wordCount 字', 'muted'),
              ],
            ),
            Wrap(
              spacing: 7,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                // 🕒 历史档案（X 份）▾ 下拉时间轴切换器
                _buildHistoryDropdown(p, s, sym, histCount, historyItems),
                StudioBtn(
                  p: p,
                  label: '⬇ 导出 Markdown',
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: fullMd));
                    final safeSym = sym.replaceAll(':', '_');
                    final saved = await saveLocalFileBytes(
                      bytes: Uint8List.fromList(utf8.encode(fullMd)),
                      fileName: '${safeSym}_${name}_深度投研档案.md',
                      mimeType: 'text/markdown',
                    );
                    s.showToast(
                      saved
                          ? '✓ 已导出完整 Markdown 研报文件并同步复制至剪贴板（$wordCount 字）'
                          : '✓ 已复制 $name 完整结构化 Markdown 研报至剪贴板（$wordCount 字）',
                    );
                  },
                ),
                StudioBtn(
                  p: p,
                  label: '◎ 提取逻辑送入 AI 策略工坊 →',
                  variant: 'violet',
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  onTap: () => _sendReportToAiLab(s, rep, sym, name, sections, quantHint, fallbackModChips),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 10),

        // 顶部研报元信息与数据原料实采覆盖栏
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: p.elevated,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: p.borderSubtle),
          ),
          child: Wrap(
            spacing: 6,
            runSpacing: 5,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              MiniTag.tone(p, engineLabel, engineTone),
              MiniTag.tone(p, basisLabel, 'cyan'),
              if (modCoverage.isNotEmpty)
                ...modCoverage.map((mc) {
                  final covered = mc['covered'] == true;
                  final detail = '${mc['detail'] ?? ''}'.trim();
                  final text = covered
                      ? '✓ ${mc['name']}${detail.isNotEmpty ? ' ($detail)' : ''}'
                      : '○ ${mc['name']} 未点亮';
                  return MiniTag.tone(p, text, covered ? 'green' : 'muted');
                })
              else
                ...fallbackModChips.map((c) => MiniTag.tone(p, '${c.prefix} ${c.name}', c.tone)),
            ],
          ),
        ),
        const SizedBox(height: 11),

        // 正文区域：6 大完整章节分层渲染（旧数据平滑降级为 3 节备忘录）
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: p.isDark ? const Color(0xFF0A1120) : p.elevated,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: p.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '# $name（$sym）· 多维客观深度投研报告',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: p.textPrimary),
              ),
              const SizedBox(height: 13),
              if (sections.isNotEmpty)
                ...List.generate(sections.length, (idx) {
                  return Padding(
                    padding: EdgeInsets.only(bottom: idx == sections.length - 1 ? 0 : 14),
                    child: _buildRichReportSection(p, sections[idx]),
                  );
                })
              else ...[
                _memoSection(p, '一、客观研究结论（Facts Only）', thesis),
                const SizedBox(height: 11),
                _memoSection(p, '二、可量化因子与回测假设', quantHint),
                const SizedBox(height: 11),
                _memoSection(
                  p,
                  '三、数据溯源与合规边界',
                  '引用数据经由本机「数据枢纽」SparkData PIT 快照对齐；点击上方「⚡ 重采并启动辩论」即可生成完整 6 大章节深度报告与历史时间轴存档。结论仅作个人技术验证参考，不构成投资建议。',
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildHistoryDropdown(
    StudioPalette p,
    StudioStore s,
    String sym,
    int histCount,
    List<JsonMap> historyItems,
  ) {
    return PopupMenuButton<String>(
      tooltip: '查看并切换该标的最近 10 份历史研报时间轴',
      color: p.surface,
      onOpened: () => s.loadResearchHistory(sym, silent: true),
      onSelected: (val) {
        if (val == '__latest__') {
          s.returnToLatestReport();
        } else {
          s.selectHistoricalReport(sym, val);
        }
      },
      itemBuilder: (_) {
        if (historyItems.isEmpty) {
          return [
            PopupMenuItem<String>(
              enabled: false,
              child: Text(
                '暂无历史归档（执行重采后将自动按时间轴保留最近 10 份）',
                style: TextStyle(fontSize: 11.5, color: p.textMuted),
              ),
            ),
          ];
        }
        return [
          if (s.viewingHistoricalReport)
            PopupMenuItem<String>(
              value: '__latest__',
              child: Row(
                children: [
                  Icon(Icons.restore_rounded, size: 15, color: p.emerald),
                  const SizedBox(width: 6),
                  Text('↺ 回到当前最新研报', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.emerald)),
                ],
              ),
            ),
          ...List.generate(historyItems.length, (i) {
            final item = historyItems[i];
            final rid = '${item['id'] ?? ''}';
            final isCur = s.viewingHistoricalReport ? (s.viewingHistoryId == rid) : (i == 0);
            final ts = '${item['synced_at'] ?? ''}';
            final basis = '${item['price_basis_label'] ?? item['market_session'] ?? ''}';
            final px = '${item['price'] ?? '—'}';
            final chg = '${item['chg'] ?? ''}';
            final wc = item['word_count'] != null ? ' · ${item['word_count']}字' : '';
            return PopupMenuItem<String>(
              value: (!s.viewingHistoricalReport && i == 0) ? '__latest__' : rid,
              child: Row(
                children: [
                  Icon(
                    isCur ? Icons.radio_button_checked_rounded : Icons.history_rounded,
                    size: 14.5,
                    color: isCur ? p.brandAccent : p.textMuted,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${i == 0 ? '[最新] ' : ''}$ts · ¥$px ($chg)',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.6,
                            fontWeight: isCur ? FontWeight.w800 : FontWeight.w600,
                            color: p.textPrimary,
                          ),
                        ),
                        Text(
                          '$basis$wc',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 10.4, color: p.textMuted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }),
        ];
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: s.viewingHistoricalReport ? p.amberSoft : p.elevated,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: s.viewingHistoricalReport ? p.amberLine : p.borderStrong),
        ),
        child: Text(
          '🕒 历史档案（$histCount 份）▾',
          style: TextStyle(
            fontSize: 11.6,
            fontWeight: FontWeight.w700,
            color: s.viewingHistoricalReport ? p.amber : p.textPrimary,
          ),
        ),
      ),
    );
  }

  /// 分层渲染单章深度研报（竖条标题 + 模块/专家标签 + 关键指标胶囊 + 自然段正文 + 要点列表）。
  Widget _buildRichReportSection(StudioPalette p, JsonMap sec) {
    final title = '${sec['title'] ?? ''}';
    final modTag = '${sec['module_tag'] ?? ''}'.trim();
    final expert = '${sec['expert'] ?? ''}'.trim();
    final summary = '${sec['summary'] ?? ''}'.trim();
    final keyMetrics = objects(sec['key_metrics']);
    final paragraphs = (sec['paragraphs'] as List?)?.map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList() ?? const <String>[];
    final bullets = (sec['bullets'] as List?)?.map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList() ?? const <String>[];

    return Container(
      padding: const EdgeInsets.fromLTRB(13, 11, 13, 12),
      decoration: BoxDecoration(
        color: p.surface.withValues(alpha: p.isDark ? 0.65 : 0.92),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.only(left: 10),
            decoration: BoxDecoration(border: Border(left: BorderSide(color: p.brandAccent, width: 3.0))),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(title, style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w800, color: p.textPrimary)),
                Wrap(
                  spacing: 6,
                  children: [
                    if (modTag.isNotEmpty) MiniTag.tone(p, modTag, 'cyan'),
                    if (expert.isNotEmpty) MiniTag.tone(p, expert, 'muted'),
                  ],
                ),
              ],
            ),
          ),
          if (summary.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6.5),
              decoration: BoxDecoration(
                color: p.cyanSoft.withValues(alpha: p.isDark ? 0.25 : 0.55),
                borderRadius: BorderRadius.circular(7),
              ),
              child: Text(
                summary,
                style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700, color: p.textPrimary, height: 1.48),
              ),
            ),
          ],
          if (keyMetrics.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 7,
              runSpacing: 6,
              children: keyMetrics.map((km) {
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8.5, vertical: 4),
                  decoration: BoxDecoration(
                    color: p.elevated,
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: p.borderStrong),
                  ),
                  child: RichText(
                    text: TextSpan(
                      style: TextStyle(fontFamily: 'NotoSansSC', fontSize: 11, color: p.textMuted),
                      children: [
                        TextSpan(text: '${km['label'] ?? ''}：'),
                        TextSpan(
                          text: '${km['value'] ?? '—'}',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: p.textPrimary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
          if (paragraphs.isNotEmpty) ...[
            const SizedBox(height: 8),
            ...paragraphs.map(
              (para) => Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(para, style: TextStyle(fontSize: 12.2, color: p.textSecondary, height: 1.65)),
              ),
            ),
          ],
          if (bullets.isNotEmpty) ...[
            const SizedBox(height: 4),
            ...bullets.map(
              (b) => Padding(
                padding: const EdgeInsets.only(bottom: 4.5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('• ', style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w800, color: p.brandAccent)),
                    Expanded(
                      child: Text(b, style: TextStyle(fontSize: 11.9, color: p.textSecondary, height: 1.55)),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _assembleFullMarkdown(
    JsonMap rep,
    String name,
    String sym,
    String basisLabel,
    String engineLabel,
    List<JsonMap> sections,
    String thesis,
    String quantHint,
  ) {
    final serverMd = '${rep['full_markdown'] ?? ''}'.trim();
    if (serverMd.isNotEmpty) return serverMd;

    final buf = StringBuffer();
    buf.writeln('# $name（$sym）深度结构化投研报告');
    buf.writeln();
    buf.writeln('- **行情口径**：$basisLabel（现价 `${rep['price'] ?? '—'}` / 涨跌幅 `${rep['chg'] ?? '0.00%'}`）');
    buf.writeln('- **生成模式**：$engineLabel');
    buf.writeln('- **同步时间**：${rep['synced_at'] ?? StudioStore.chinaTodayDate()}');
    buf.writeln();

    if (sections.isNotEmpty) {
      for (final sec in sections) {
        buf.writeln('## ${sec['title'] ?? ''}');
        final sum = '${sec['summary'] ?? ''}'.trim();
        if (sum.isNotEmpty) {
          buf.writeln('> $sum');
          buf.writeln();
        }
        final kms = objects(sec['key_metrics']);
        if (kms.isNotEmpty) {
          buf.writeln(kms.map((k) => '- **${k['label']}**：${k['value']}').join('\n'));
          buf.writeln();
        }
        final paras = (sec['paragraphs'] as List?)?.map((e) => '$e'.trim()).where((s) => s.isNotEmpty) ?? const <String>[];
        for (final pa in paras) {
          buf.writeln(pa);
          buf.writeln();
        }
        final bls = (sec['bullets'] as List?)?.map((e) => '$e'.trim()).where((s) => s.isNotEmpty) ?? const <String>[];
        for (final b in bls) {
          buf.writeln('- $b');
        }
        if (bls.isNotEmpty) buf.writeln();
      }
    } else {
      buf.writeln('## 一、核心客观研究结论');
      buf.writeln(thesis);
      buf.writeln();
      buf.writeln('## 二、可量化策略转化假设');
      buf.writeln(quantHint);
      buf.writeln();
    }

    final finRows = objects(rep['fin_rows']);
    if (finRows.isNotEmpty) {
      buf.writeln('## 附：PIT 财务趋势摘要表');
      buf.writeln('| 报告期 | 营收同比 | 归母净利同比 | ROE | 净现比 OCF/NP |');
      buf.writeln('| --- | --- | --- | --- | --- |');
      for (final r in finRows) {
        buf.writeln('| ${r['period']} | ${r['rev']} | ${r['net']} | ${r['roe']} | ${r['ocf']} |');
      }
      buf.writeln();
    }

    buf.writeln('---');
    buf.writeln('> 声明：本报告基于 SparkData Studio 本地结构化数据快照自动生成，仅作个人量化研究技术参考，不构成任何投资建议。');
    return buf.toString().trim();
  }

  void _sendReportToAiLab(
    StudioStore s,
    JsonMap rep,
    String sym,
    String name,
    List<JsonMap> sections,
    String fallbackQuantHint,
    List<({String name, String prefix, String tone, bool enabled})> fallbackModChips,
  ) {
    final usedMods = (rep['data_modules_used'] as List?)
            ?.map((e) => '$e'.trim())
            .where((c) => c.isNotEmpty)
            .toList() ??
        <String>[];
    if (usedMods.isEmpty) {
      final cov = objects(rep['module_coverage']);
      for (final mc in cov) {
        if (mc['covered'] == true && '${mc['code'] ?? ''}'.isNotEmpty) {
          usedMods.add('${mc['code']}');
        }
      }
    }
    if (usedMods.isEmpty) {
      final hubMods = objects(s.dataHub['modules']);
      for (final m in hubMods) {
        if (m['unlocked'] == true && m['enabled'] == true) {
          usedMods.add('${m['code']}');
        }
      }
    }
    if (usedMods.isEmpty) usedMods.add('basic');

    String hypothesis = '${rep['lab_hypothesis_prompt'] ?? ''}'.trim();
    if (hypothesis.isEmpty && sections.isNotEmpty) {
      final lastSec = sections.last;
      final sum = '${lastSec['summary'] ?? ''}'.trim();
      final bls = (lastSec['bullets'] as List?)?.map((e) => '$e'.trim()).where((x) => x.isNotEmpty).take(3).join('；') ?? '';
      hypothesis = [if (sum.isNotEmpty) sum, if (bls.isNotEmpty) bls].join('。');
    }
    if (hypothesis.isEmpty) {
      hypothesis = fallbackQuantHint;
    }

    s.jumpToLab(
      symbol: sym,
      dataModules: usedMods,
      strategyName: '$name 投研转化策略 v1',
      hint: '基于个股深度投研「$name($sym)」深度研报第 6 章量化假设构建因果策略：$hypothesis',
      mode: 'prompt',
      toastMessage: '✓ 已载入 $name（$sym）投研逻辑与 ${usedMods.length} 个数据模块，可直接生成或送入闯关实测',
    );
  }

  Widget _memoSection(StudioPalette p, String title, String body) {
    return Container(
      padding: const EdgeInsets.only(left: 11),
      decoration: BoxDecoration(border: Border(left: BorderSide(color: p.cyanLine, width: 2.5))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(fontSize: 12.6, fontWeight: FontWeight.w700, color: p.textPrimary)),
          const SizedBox(height: 3),
          Text(body, style: TextStyle(fontSize: 12.2, color: p.textSecondary, height: 1.65)),
        ],
      ),
    );
  }

  Widget _subTabBtn(StudioPalette p, int idx, String label) {
    final active = _subTab == idx;
    return InkWell(
      onTap: () => setState(() => _subTab = idx),
      borderRadius: BorderRadius.circular(7),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: active ? (p.isDark ? p.elevated : p.surface) : Colors.transparent,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: active ? p.cyanLine : Colors.transparent),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: active ? (p.isDark ? const Color(0xFFCFFAFE) : p.brandAccent) : p.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _kpiBox(StudioPalette p, String k, String v, String s) {
    final compact = v.length > 8;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: p.elevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(k, style: TextStyle(fontSize: 10.8, color: p.textMuted)),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              v,
              maxLines: 1,
              style: TextStyle(
                fontSize: compact ? 13.8 : 16.5,
                fontWeight: FontWeight.w800,
                color: p.textPrimary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(s, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.6, color: p.textSecondary)),
        ],
      ),
    );
  }
}
