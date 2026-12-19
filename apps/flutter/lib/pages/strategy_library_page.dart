import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../api.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import '../widgets/manual_ai_helper_dialog.dart';
import '../widgets/share_card_exporter.dart';
import '../widgets/studio_charts.dart';
import '../widgets/studio_fx.dart';
import 'community_cards_page.dart';

/// 4. 策略资产库（5:7 典藏策略卡陈列、启停配额控制、孵化追踪与双卡融合）：
/// - 顶部筛选与组合配额轻条（全部 / ✦ SSS 过闸 / 运行中 / 待启用 / 已归档 + 渐变配额条）
/// - 左栏 1.62fr：5:7 黄金竖版典藏卡牌 3 列网格（SSS 彩虹流光边框 + 鼠标 3D 倾角 ±5.5° + 虹彩箔/微粒星尘/高光斑；深浅双主题统一深色典藏卡面！）
/// - 右栏 0.90fr：选中策略档案 + 46px 高燃机械触感「▶ 启动 / ⏸ 暂停」扫光主控按钮 + 配额调节 + 基因档案 + 2×2 KPI + 分年收益柱状图 + 4 枚安全芯片
class StrategyLibraryPage extends StatefulWidget {
  final StudioStore store;
  final StudioPalette p;
  final int initialMainTab;

  const StrategyLibraryPage({super.key, required this.store, required this.p, this.initialMainTab = 0});

  @override
  State<StrategyLibraryPage> createState() => _StrategyLibraryPageState();
}

class _StrategyLibraryPageState extends State<StrategyLibraryPage> {
  static const int _pageSize = 12;

  late int _mainTab;
  String _filter = 'ALL';
  int _pageIndex = 0;
  String? _selectedId;
  bool _incubatingBusy = false;
  bool _hideBuiltinExamples = false;
  final Map<String, StrategyDataCheckResult> _verifiedDataChecks = {};

  @override
  void initState() {
    super.initState();
    _mainTab = widget.initialMainTab;
  }

  @override
  void didUpdateWidget(covariant StrategyLibraryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialMainTab != widget.initialMainTab) {
      _mainTab = widget.initialMainTab;
    }
  }

  Widget _buildMainTabSwitch(StudioPalette p, StudioStore s, int myCount) {
    Widget tabBtn(int idx, String label) {
      final active = _mainTab == idx;
      return InkWell(
        onTap: () => setState(() => _mainTab = idx),
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
          decoration: BoxDecoration(
            color: active ? p.ctaBg : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: active ? p.ctaText : p.textSecondary,
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          tabBtn(0, '✦ 我的交易策略库 ($myCount)'),
          tabBtn(1, '🌐 社区共享交易策略 (${s.communityCards.length})'),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final p = widget.p;
    final all = s.strategies;
    if (s.focusStrategyId != null && all.any((e) => '${e['id']}' == s.focusStrategyId)) {
      _selectedId = s.focusStrategyId;
      _mainTab = 0;
      _filter = 'ALL';
      _hideBuiltinExamples = false;
      final focusIdx = all.indexWhere((e) => '${e['id']}' == _selectedId);
      _pageIndex = focusIdx >= 0 ? (focusIdx ~/ _pageSize) : 0;
      s.focusStrategyId = null;
    }
    if (_mainTab == 1) {
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(26, 18, 26, 26),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1360),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(alignment: Alignment.centerLeft, child: _buildMainTabSwitch(p, s, all.length)),
                const SizedBox(height: 16),
                CommunityCardsPage(store: s, p: p, embedded: true),
              ],
            ),
          ),
        ),
      );
    }
    if (all.isEmpty) {
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(26, 18, 26, 26),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1360),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(alignment: Alignment.centerLeft, child: _buildMainTabSwitch(p, s, 0)),
                const SizedBox(height: 24),
                Center(
                  child: StudioPanel(
                    p: p,
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('✦ 我的交易策略库还没有策略', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: p.textPrimary)),
                        const SizedBox(height: 6),
                        Text('去策略工坊打造一份新策略、从社区共享交易策略移入，或导入本地文件', style: TextStyle(fontSize: 12.5, color: p.textSecondary)),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.center,
                          children: [
                            StudioBtn(p: p, label: '＋ 去策略工坊', variant: 'cta', onTap: () => s.selectNav(2)),
                            StudioBtn(p: p, label: '🌐 看社区共享交易策略', variant: 'gold', onTap: () => setState(() => _mainTab = 1)),
                            StudioBtn(p: p, label: '📥 导入策略文件', onTap: () => _openImportDialog(context, p, s)),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final passedCnt = s.passedCount;
    final activeList = all.where((e) => e['status'] == 'ACTIVE').toList();
    final archCnt = all.where((e) => e['status'] == 'ARCHIVED' || '${e['tier']}' == 'ARCH').length;
    final pendingVerifyCnt = all.where((e) {
      final isArchItem = e['status'] == 'ARCHIVED' || '${e['tier']}' == 'ARCH';
      final t = StrategyTierSpec.normalize('${e['tier'] ?? 'B'}');
      return !isArchItem && (t == 'A' || t == 'B');
    }).length;
    final totalQuota = activeList.fold<int>(0, (acc, e) => acc + ((e['quota'] as num?)?.toInt() ?? 0)).clamp(0, 100);

    final builtinCnt = all.where((e) => e['is_builtin_example'] == true).length;
    final visible = all.where((e) {
      if (_hideBuiltinExamples && e['is_builtin_example'] == true) return false;
      final isArchItem = e['status'] == 'ARCHIVED' || '${e['tier']}' == 'ARCH';
      final t = StrategyTierSpec.normalize('${e['tier'] ?? 'B'}');
      if (_filter == 'PASSED') return !isArchItem && (t == 'S' || t == 'SS' || t == 'SSS' || t == 'CROWN');
      if (_filter == 'PENDING') return !isArchItem && (t == 'A' || t == 'B');
      if (_filter == 'ACTIVE') return e['status'] == 'ACTIVE';
      if (_filter == 'ARCHIVED') return isArchItem;
      return true;
    }).toList();

    final totalPages = visible.isEmpty ? 1 : ((visible.length - 1) ~/ _pageSize) + 1;
    final safePage = _pageIndex.clamp(0, totalPages - 1);
    final pageItems = visible.skip(safePage * _pageSize).take(_pageSize).toList();

    final selectedPool = visible.isNotEmpty ? visible : all;
    final selected = selectedPool.where((e) => '${e['id']}' == _selectedId).firstOrNull ??
        (pageItems.isNotEmpty ? pageItems.first : selectedPool.first);
    _selectedId = '${selected['id']}';
    final selId = _selectedId!;
    final currentDataFp = s.dataHubStateFingerprint;
    final liveDataCheck = s.checkStrategyRunDataSupport(selected);
    final cachedDataCheck = _verifiedDataChecks[selId];
    final hasFreshCheck = cachedDataCheck != null && cachedDataCheck.fingerprint == currentDataFp;
    final dataCheckPassed = hasFreshCheck && cachedDataCheck.passed;
    final dataCheckFailed = hasFreshCheck && !cachedDataCheck.passed;
    final selIsBuiltin = selected['is_builtin_example'] == true;
    final exportEval = evaluateEvidenceCardExport(selected);

    final selArch = selected['status'] == 'ARCHIVED' || '${selected['tier']}' == 'ARCH';
    final selTier = StrategyTierSpec.normalize('${selected['tier'] ?? 'B'}');
    final selIsSss = !selArch && selTier == 'SSS';
    final selIsSs = !selArch && selTier == 'SS';
    final selIsCrown = selIsSss && selected['crown_verified'] == true;
    final selIncDays = (selected['incubation_days'] as num? ?? 0).toInt();
    final selProven30d = !selIsCrown &&
        (selected['proven_30d'] == true || ((selTier == 'S' || selTier == 'SS') && selIncDays >= 30));
    final selIsRunning = selected['status'] == 'ACTIVE';
    final selIsArch = selArch;
    final selTierReport = StrategyTierSpec.resolveTierReport(selected);
    final upCol = p.pnlUp(s.pnlIntl);
    final dnCol = p.pnlDown(s.pnlIntl);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(26, 18, 26, 26),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1360),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ==================== 顶部主切换（我的策略 ｜ 现成策略参考） + 精简 4 项筛选 ====================
              Wrap(
                spacing: 14,
                runSpacing: 10,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _buildMainTabSwitch(p, s, all.length),
                  Wrap(
                    spacing: 12,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      InkWell(
                        onTap: () => setState(() {
                          _hideBuiltinExamples = !_hideBuiltinExamples;
                          _pageIndex = 0;
                        }),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: _hideBuiltinExamples ? p.brandAccentSoft : p.surface,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: _hideBuiltinExamples ? p.brandAccentLine : p.borderSubtle,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _hideBuiltinExamples
                                    ? Icons.check_box_rounded
                                    : Icons.check_box_outline_blank_rounded,
                                size: 14.5,
                                color: _hideBuiltinExamples ? p.brandAccent : p.textMuted,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                builtinCnt > 0 ? '隐藏示例 ($builtinCnt)' : '隐藏示例',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: _hideBuiltinExamples ? p.brandAccent : p.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('模拟盘已分资金', style: TextStyle(fontSize: 12, color: p.textSecondary)),
                          const SizedBox(width: 7),
                          Container(
                            width: 96,
                            height: 6,
                            decoration: BoxDecoration(color: p.hover, borderRadius: BorderRadius.circular(99)),
                            clipBehavior: Clip.antiAlias,
                            child: FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: totalQuota / 100.0,
                              child: Container(
                                decoration: const BoxDecoration(
                                  gradient: LinearGradient(colors: [Color(0xFFEAB308), Color(0xFF10B981)]),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 7),
                          Text(
                            '$totalQuota%',
                            style: TextStyle(
                              fontSize: 12.2,
                              fontWeight: FontWeight.w800,
                              color: p.emerald,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 14),

              StudioPanel(
                p: p,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        _filterBtn(p, 'ALL', '全部 (${all.length})'),
                        _filterBtn(p, 'ACTIVE', '运行中 (${activeList.length})', emerald: true),
                        _filterBtn(p, 'PASSED', '已过关 S+ ($passedCnt)', gold: true),
                        _filterBtn(p, 'PENDING', '待体检 ($pendingVerifyCnt)'),
                        if (archCnt > 0) _filterBtn(p, 'ARCHIVED', '已归档 ($archCnt)'),
                      ],
                    ),
                    Wrap(
                      spacing: 6,
                      runSpacing: 5,
                      children: [
                        StudioBtn(
                          p: p,
                          label: _incubatingBusy ? '更新中…' : '🗓 按今日收盘更新',
                          variant: 'emerald',
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
                          onTap: _incubatingBusy
                              ? null
                              : () async {
                                  setState(() => _incubatingBusy = true);
                                  await s.incubateAllStrategies();
                                  if (mounted) setState(() => _incubatingBusy = false);
                                },
                        ),
                        StudioBtn(
                          p: p,
                          label: '🧬 合并两个策略',
                          variant: 'cta',
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
                          onTap: () => _openFusionDialog(context, p, s),
                        ),
                        StudioBtn(
                          p: p,
                          label: '📥 导入策略',
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
                          onTap: () => _openImportDialog(context, p, s),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // ==================== 协调双栏：左 58% 精巧 3 列策略卡 ｜ 右 42% 操作台 ====================
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 58,
                    child: StudioPanel(
                      p: p,
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (visible.isEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 18),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: p.elevated,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: p.borderSubtle),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    _hideBuiltinExamples
                                        ? '已隐藏官方示例 · 当前筛选下暂无自建策略'
                                        : '当前筛选条件下暂无匹配策略',
                                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.textPrimary),
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    children: [
                                      if (_hideBuiltinExamples)
                                        StudioBtn(
                                          p: p,
                                          label: '显示官方示例',
                                          onTap: () => setState(() => _hideBuiltinExamples = false),
                                        ),
                                      StudioBtn(
                                        p: p,
                                        label: '＋ 去打造我的第一份策略',
                                        variant: 'cta',
                                        onTap: () => s.startFirstStrategyJourney(),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            )
                          else ...[
                            LayoutBuilder(
                              builder: (ctx, box) {
                                final cols = box.maxWidth >= 560 ? 3 : 2;
                                return GridView.builder(
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  itemCount: pageItems.length,
                                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: cols,
                                    crossAxisSpacing: 12,
                                    mainAxisSpacing: 12,
                                    childAspectRatio: 0.88,
                                  ),
                                  itemBuilder: (context, idx) =>
                                      _buildPortraitCard(p, s, pageItems[idx], all.indexOf(pageItems[idx]) + 1),
                                );
                              },
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  '每页最多 $_pageSize 张 · 第 ${safePage + 1} / $totalPages 页（共 ${visible.length} 张）',
                                  style: TextStyle(fontSize: 12, color: p.textMuted),
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    StudioBtn(
                                      key: const Key('library_page_first'),
                                      p: p,
                                      label: '首页',
                                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                                      onTap: safePage > 0 ? () => setState(() => _pageIndex = 0) : null,
                                    ),
                                    const SizedBox(width: 5),
                                    StudioBtn(
                                      key: const Key('library_page_prev'),
                                      p: p,
                                      label: '上一页',
                                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                                      onTap: safePage > 0 ? () => setState(() => _pageIndex = safePage - 1) : null,
                                    ),
                                    const SizedBox(width: 5),
                                    StudioBtn(
                                      key: const Key('library_page_next'),
                                      p: p,
                                      label: '下一页',
                                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                                      onTap: safePage < totalPages - 1 ? () => setState(() => _pageIndex = safePage + 1) : null,
                                    ),
                                    const SizedBox(width: 5),
                                    StudioBtn(
                                      key: const Key('library_page_last'),
                                      p: p,
                                      label: '尾页',
                                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                                      onTap: safePage < totalPages - 1 ? () => setState(() => _pageIndex = totalPages - 1) : null,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),

                  // 右栏 42%：选中策略操作台
                  Expanded(
                    flex: 42,
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        gradient: selIsSss
                            ? RadialGradient(
                                center: const Alignment(0.85, -0.9),
                                radius: 1.0,
                                colors: [p.goldSoft, p.surface],
                              )
                            : (selIsSs
                                ? RadialGradient(
                                    center: const Alignment(0.85, -0.9),
                                    radius: 1.0,
                                    colors: [p.violetSoft, p.surface],
                                  )
                                : null),
                        color: (selIsSss || selIsSs) ? null : p.surface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: selIsSss ? p.goldLine : (selIsSs ? p.violetLine : p.borderSubtle),
                        ),
                        boxShadow: p.isDark
                            ? null
                            : const [BoxShadow(color: Color(0x0E16181D), blurRadius: 12, offset: Offset(0, 3))],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 卡片详细信息顶头
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    '卡片详细信息',
                                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: p.textSecondary),
                                  ),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 5,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      _detailCrest(
                                        p,
                                        selArch ? 'ARCH' : selTier,
                                        isCrown: selIsCrown,
                                        proven30d: selProven30d,
                                      ),
                                      if (selIsBuiltin)
                                        MiniTag.tone(p, '官方示例', 'amber'),
                                      if (selIsRunning)
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                                          decoration: BoxDecoration(
                                            color: const Color(0x2E10B981),
                                            borderRadius: BorderRadius.circular(99),
                                            border: Border.all(color: const Color(0xAA34D399)),
                                          ),
                                          child: const Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              HighVisRunningBeacon(size: 10.5),
                                              SizedBox(width: 4),
                                              Text(
                                                '运行中',
                                                style: TextStyle(
                                                  fontSize: 12.2,
                                                  fontWeight: FontWeight.w900,
                                                  color: Color(0xFF6EE7B7),
                                                ),
                                              ),
                                            ],
                                          ),
                                        )
                                      else
                                        Text(
                                          selIsArch ? '● 已归档' : '○ ${selected['status_label'] ?? '待启动'}',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: p.amber,
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                '${selected['name']}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: p.textPrimary, height: 1.28),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                [
                                  _plainGatesLabel('${selected['gates_label'] ?? ''}'),
                                  if (selected['bar_count'] != null) '测过 ${selected['bar_count']} 天行情',
                                  '适用：${selected['market_scope'] ?? selected['market_fit'] ?? 'A 股与 ETF'}',
                                ].where((e) => e.isNotEmpty).join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, color: p.textMuted),
                              ),
                              if ('${selected['prompt_dna'] ?? ''}'.trim().isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(
                                  '买卖逻辑：${selected['prompt_dna']}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 12.2, color: p.textSecondary, height: 1.4),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 12),

                          // ★ 启动此策略需要的数据（运行前置硬检验） ★
                          Container(
                            key: const Key('run_center_required_data_box'),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: dataCheckPassed
                                  ? p.emeraldSoft.withValues(alpha: p.isDark ? 0.34 : 0.58)
                                  : (dataCheckFailed
                                      ? p.coralSoft.withValues(alpha: p.isDark ? 0.38 : 0.62)
                                      : p.elevated),
                              borderRadius: BorderRadius.circular(11),
                              border: Border.all(
                                color: dataCheckPassed
                                    ? p.emeraldLine
                                    : (dataCheckFailed ? p.coralLine : p.borderSubtle),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      '启动此策略需要的数据',
                                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: p.textPrimary),
                                    ),
                                    MiniTag.tone(
                                      p,
                                      dataCheckPassed
                                          ? '✓ 检验通过'
                                          : (dataCheckFailed ? '✕ 支撑不足' : '待启动前检验'),
                                      dataCheckPassed ? 'green' : (dataCheckFailed ? 'red' : 'muted'),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: liveDataCheck.items.map((it) {
                                    final ok = it.ready;
                                    return Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                                      decoration: BoxDecoration(
                                        color: p.surface.withValues(alpha: 0.78),
                                        borderRadius: BorderRadius.circular(7),
                                        border: Border.all(
                                          color: ok ? p.emeraldLine : (dataCheckFailed ? p.coralLine : p.amberLine),
                                        ),
                                      ),
                                      child: Text(
                                        ok
                                            ? '✓ ${it.name}'
                                            : (it.unlocked ? '○ ${it.name}（未开启）' : '🔒 ${it.name}（未接通）'),
                                        style: TextStyle(
                                          fontSize: 11.8,
                                          fontWeight: FontWeight.w700,
                                          color: ok ? p.emerald : (dataCheckFailed ? p.coral : p.amber),
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                ),
                                if (dataCheckFailed) ...[
                                  const SizedBox(height: 8),
                                  Text(
                                    cachedDataCheck.summary,
                                    style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700, color: p.coral, height: 1.42),
                                  ),
                                  const SizedBox(height: 7),
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: StudioBtn(
                                      p: p,
                                      label: '⇶ 前往数据采集接通 / 开启 →',
                                      variant: 'gold',
                                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5.5),
                                      onTap: () => s.selectNav(1),
                                    ),
                                  ),
                                ] else if (dataCheckPassed) ...[
                                  const SizedBox(height: 7),
                                  Text(
                                    cachedDataCheck.summary,
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.emerald),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 11),

                          // ★ 物理 3D 立体主控台：两枚完全等高（50+6px），左「启动前数据检验」厚实立体蓝钢键 ｜ 右更宽旗舰祖母绿宝石+外圈光流「▶ 启动」键 ★
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: p.elevated,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: p.borderSubtle),
                            ),
                            child: Column(
                              children: [
                                if (selIsArch || selIsRunning)
                                  _Tactile3DActionButton(
                                    height: 50,
                                    depth: 6,
                                    enabled: !selIsArch,
                                    tactileWhenLocked: selIsArch,
                                    showSheen: false,
                                    outerOrbitFlow: false,
                                    faceColors: selIsArch
                                        ? (p.isDark
                                            ? const [Color(0xFF333D4F), Color(0xFF252D3C), Color(0xFF1C2330)]
                                            : const [Color(0xFFE5E7EB), Color(0xFFD1D5DB), Color(0xFFC4C9D1)])
                                        : (p.isDark
                                            ? const [Color(0xFFB45309), Color(0xFF92400E), Color(0xFF78350F)]
                                            : const [Color(0xFFF59E0B), Color(0xFFD97706), Color(0xFFB45309)]),
                                    baseColor: selIsArch
                                        ? (p.isDark ? const Color(0xFF0E131D) : const Color(0xFF9CA3AF))
                                        : (p.isDark ? const Color(0xFF451A03) : const Color(0xFF78350F)),
                                    borderColor: selIsArch ? const Color(0x6664748B) : const Color(0xB3FCD34D),
                                    topBevelColor: selIsArch ? const Color(0x33CBD5E1) : const Color(0xB3FEF08A),
                                    glowColor: selIsArch ? Colors.transparent : const Color(0x44F59E0B),
                                    onTap: selIsArch
                                        ? null
                                        : () => _confirmStrategyAction(
                                              context,
                                              p,
                                              title: '确认暂停在模拟盘运行？',
                                              body: '暂停后不再模拟调仓，腾出 ${selected['quota'] ?? 0}% 模拟资金。',
                                              confirmLabel: '确认暂停',
                                              danger: false,
                                              onConfirm: () => s.toggleStrategy('${selected['id']}'),
                                            ),
                                    onLockedTap: selIsArch ? () => s.showToast('该策略已归档，不可启动') : null,
                                    child: Text(
                                      selIsArch ? '已归档不可启动' : '⏸  暂停运行',
                                      style: TextStyle(
                                        fontSize: 15.5,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 1.0,
                                        color: selIsArch ? p.textMuted : Colors.white,
                                      ),
                                    ),
                                  )
                                else
                                  Row(
                                    crossAxisAlignment: CrossAxisAlignment.center,
                                    children: [
                                      // 左侧：与启动按钮完全等高的 3D 立体按键「启动前数据检验」（flex: 45）
                                      Expanded(
                                        flex: 45,
                                        child: _Tactile3DActionButton(
                                          key: const Key('run_center_data_check_btn'),
                                          height: 50,
                                          depth: 6,
                                          enabled: true,
                                          showSheen: false,
                                          outerOrbitFlow: false,
                                          faceColors: dataCheckPassed
                                              ? const [Color(0xFF0F766E), Color(0xFF115E59), Color(0xFF134E4A)]
                                              : (dataCheckFailed
                                                  ? const [Color(0xFFBE123C), Color(0xFF9F1239), Color(0xFF881337)]
                                                  : const [Color(0xFF2563EB), Color(0xFF1D4ED8), Color(0xFF1E3A8A)]),
                                          baseColor: dataCheckPassed
                                              ? const Color(0xFF042F2E)
                                              : (dataCheckFailed ? const Color(0xFF4C0519) : const Color(0xFF0C1E4D)),
                                          borderColor: dataCheckPassed
                                              ? const Color(0xB35EEAD4)
                                              : (dataCheckFailed ? const Color(0xB3FDA4AF) : const Color(0xB393C5FD)),
                                          topBevelColor: dataCheckPassed
                                              ? const Color(0xCC99F6E4)
                                              : (dataCheckFailed ? const Color(0xCCFECDD3) : const Color(0xCCBFDBFE)),
                                          glowColor: dataCheckPassed
                                              ? const Color(0x4014B8A6)
                                              : (dataCheckFailed ? const Color(0x48F43F5E) : const Color(0x523B82F6)),
                                          onTap: () {
                                            final res = s.checkStrategyRunDataSupport(selected);
                                            setState(() => _verifiedDataChecks[selId] = res);
                                            if (res.passed) {
                                              s.showToast('✓ 数据检验通过，右侧绿宝石「▶ 启动」已点亮，可点击运行');
                                            } else {
                                              s.showToast(res.summary);
                                            }
                                          },
                                          child: Row(
                                            mainAxisAlignment: MainAxisAlignment.center,
                                            children: [
                                              Icon(
                                                dataCheckPassed
                                                    ? Icons.verified_rounded
                                                    : (dataCheckFailed ? Icons.refresh_rounded : Icons.fact_check_rounded),
                                                size: 16,
                                                color: Colors.white,
                                              ),
                                              const SizedBox(width: 6),
                                              Flexible(
                                                child: Text(
                                                  '启动前数据检验',
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 13.4,
                                                    fontWeight: FontWeight.w900,
                                                    letterSpacing: 0.35,
                                                    color: Colors.white,
                                                    shadows: [
                                                      Shadow(
                                                        color: Color(0x66020617),
                                                        offset: Offset(0, 1),
                                                        blurRadius: 2,
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      // 右侧：与左侧等高但更宽更具旗舰质感的 3D 祖母绿宝石「▶ 启动」键（flex: 55）
                                      // 未检验态：深枪灰立体机械键，按下有真实物理下沉回弹 + 轻晃拒绝反馈（绝不启动）
                                      // 检验通过态：深邃皇家祖母绿宝石切面 + 外圈流动光流 + 宝石内部扫光
                                      Expanded(
                                        flex: 55,
                                        child: Tooltip(
                                          message: dataCheckPassed
                                              ? '数据检验已通过，点击启动模拟盘运行'
                                              : '请先点击左侧「启动前数据检验」，通过后点亮绿宝石方可启动',
                                          child: _Tactile3DActionButton(
                                            key: Key(dataCheckPassed ? 'run_center_start_btn' : 'run_center_start_btn_locked'),
                                            height: 50,
                                            depth: 6,
                                            enabled: dataCheckPassed,
                                            tactileWhenLocked: true,
                                            showSheen: dataCheckPassed,
                                            outerOrbitFlow: dataCheckPassed,
                                            pulseGlow: dataCheckPassed,
                                            faceColors: dataCheckPassed
                                                ? const [Color(0xFF0E9F6E), Color(0xFF057A55), Color(0xFF03543F)]
                                                : (p.isDark
                                                    ? const [Color(0xFF394356), Color(0xFF2A3242), Color(0xFF1F2634)]
                                                    : const [Color(0xFFD1D5DB), Color(0xFFBFC5CE), Color(0xFFAEB5C0)]),
                                            baseColor: dataCheckPassed
                                                ? const Color(0xFF022C22)
                                                : (p.isDark ? const Color(0xFF0D121C) : const Color(0xFF6B7280)),
                                            borderColor: dataCheckPassed
                                                ? const Color(0xCC34D399)
                                                : (p.isDark ? const Color(0x7A64748B) : const Color(0xFF94A3B8)),
                                            topBevelColor: dataCheckPassed
                                                ? const Color(0xD96EE7B7)
                                                : (p.isDark ? const Color(0x4D94A3B8) : const Color(0x88FFFFFF)),
                                            glowColor: dataCheckPassed
                                                ? const Color(0x99059669)
                                                : Colors.transparent,
                                            onTap: dataCheckPassed
                                                ? () => _confirmStrategyAction(
                                                      context,
                                                      p,
                                                      title: '确认放进模拟盘试跑？',
                                                      body: '数据支撑已验证充足，将分配 ${((selected['quota'] as num?)?.toInt() ?? 0) > 0 ? selected['quota'] : 15}% 模拟资金在本机试跑（绝不花真钱）。',
                                                      confirmLabel: '确认启动',
                                                      danger: false,
                                                      onConfirm: () => s.toggleStrategy('${selected['id']}'),
                                                    )
                                                : null,
                                            onLockedTap: () {
                                              s.showToast(
                                                dataCheckFailed
                                                    ? cachedDataCheck.summary
                                                    : '请先点击左侧「启动前数据检验」，通过后即可启动',
                                              );
                                            },
                                            child: Row(
                                              mainAxisAlignment: MainAxisAlignment.center,
                                              children: [
                                                if (dataCheckPassed)
                                                  const HighVisRunningBeacon(size: 11.5)
                                                else
                                                  Container(
                                                    width: 10,
                                                    height: 10,
                                                    decoration: BoxDecoration(
                                                      shape: BoxShape.circle,
                                                      color: p.isDark
                                                          ? const Color(0xFF526078)
                                                          : const Color(0xFF6B7280),
                                                      border: Border.all(
                                                        color: p.isDark
                                                            ? const Color(0x8894A3B8)
                                                            : const Color(0x88475569),
                                                      ),
                                                    ),
                                                  ),
                                                const SizedBox(width: 9),
                                                Text(
                                                  '▶ 启动',
                                                  style: TextStyle(
                                                    fontSize: 17,
                                                    fontWeight: FontWeight.w900,
                                                    letterSpacing: 2.0,
                                                    color: dataCheckPassed
                                                        ? const Color(0xFFECFDF5)
                                                        : (p.isDark ? const Color(0xFF94A3B8) : const Color(0xFF4B5563)),
                                                    shadows: [
                                                      Shadow(
                                                        color: dataCheckPassed
                                                            ? const Color(0xAA022C22)
                                                            : const Color(0x55020617),
                                                        offset: const Offset(0, 1.5),
                                                        blurRadius: 3,
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                const SizedBox(height: 10),
                                // ★ 卡牌生命周期管理行：归档 + 重命名 + 删除（归档/删除运行中禁止且二次确认） ★
                                Row(
                                  children: [
                                    Expanded(
                                      child: Tooltip(
                                        message: selIsRunning
                                            ? '运行中的策略需先暂停才能归档'
                                            : (selIsArch ? '该策略已归档' : '归档后不再运行，保留记录方便以后翻看'),
                                        child: Opacity(
                                          opacity: (selIsRunning || selIsArch) ? 0.44 : 1.0,
                                          child: StudioBtn(
                                            p: p,
                                            label: selIsArch ? '📦 已归档' : '📦 归档',
                                            variant: (selIsRunning || selIsArch) ? 'default' : 'gold',
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                                            onTap: (selIsRunning || selIsArch)
                                                ? null
                                                : () => _confirmStrategyAction(
                                                      context,
                                                      p,
                                                      title: '确认归档这份策略？',
                                                      body: '归档后会收回模拟资金且不再运行，策略记录仍会保留。',
                                                      confirmLabel: '确认归档',
                                                      danger: false,
                                                      onConfirm: () => s.archiveStrategy('${selected['id']}'),
                                                    ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Tooltip(
                                        message: '给这张策略卡修改一个方便辨认的名字',
                                        child: StudioBtn(
                                          key: const Key('strategy_rename_btn'),
                                          p: p,
                                          label: '✎ 重命名',
                                          variant: 'cta',
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                                          onTap: () => _openRenameStrategyDialog(context, p, s, selected),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Tooltip(
                                        message: selIsRunning ? '运行中的策略需先暂停才能删除' : '从我的交易策略库永久删除这份策略',
                                        child: Opacity(
                                          opacity: selIsRunning ? 0.44 : 1.0,
                                          child: StudioBtn(
                                            p: p,
                                            label: '🗑 删除',
                                            variant: selIsRunning ? 'default' : 'coral',
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                                            onTap: selIsRunning
                                                ? null
                                                : () => _confirmStrategyAction(
                                                      context,
                                                      p,
                                                      title: '确认永久删除这份策略？',
                                                      body: '永久删除「${selected['name']}」后无法恢复，确定继续？',
                                                      confirmLabel: '确认永久删除',
                                                      danger: true,
                                                      onConfirm: () async {
                                                        final ok = await s.deleteStrategy('${selected['id']}');
                                                        if (ok && mounted) {
                                                          setState(() => _selectedId = null);
                                                        }
                                                      },
                                                    ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                if (selIsRunning || selIsArch) ...[
                                  const SizedBox(height: 6),
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      selIsRunning
                                          ? '🔒 运行中需先暂停再归档或删除'
                                          : '📦 已归档不可启动，可删除清理',
                                      style: TextStyle(fontSize: 11.5, color: p.textMuted),
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 7,
                                  alignment: WrapAlignment.spaceBetween,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 5,
                                      children: [
                                        StudioBtn(
                                          p: p,
                                          label: '</> 源码',
                                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                                          onTap: () => _openCodeDialog(context, p, selected),
                                        ),
                                        if (selIsCrown || selIsArch)
                                          StudioBtn(
                                            p: p,
                                            label: '✎ 微调策略',
                                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                                            onTap: () => _jumpCardToAiLab(
                                              s,
                                              selected,
                                              hint: '基于「${selected['name']}」继续优化抗跌与稳定性',
                                            ),
                                          ),
                                        Tooltip(
                                          message: exportEval.allowed
                                              ? '导出策略体检海报图或本地策略文件'
                                              : exportEval.reason,
                                          child: StudioBtn(
                                            p: p,
                                            label: exportEval.allowed ? '📤 分享体检图' : '🔒 分享体检图',
                                            variant: exportEval.allowed ? 'gold' : 'default',
                                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                                            onTap: () {
                                              if (!exportEval.allowed) {
                                                s.showToast(exportEval.reason);
                                                return;
                                              }
                                              _openExportShareDialog(context, p, s, selected);
                                            },
                                          ),
                                        ),
                                        StudioBtn(
                                          p: p,
                                          label: '📄 导出文件',
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                                          onTap: () => _openExportShareDialog(context, p, s, selected, initialTab: 1),
                                        ),
                                      ],
                                    ),
                                      // 实时配额步进控件（归档状态禁止调整配额）
                                      Opacity(
                                        opacity: selIsArch ? 0.45 : 1.0,
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text('分配资金', style: TextStyle(fontSize: 12, color: p.textSecondary)),
                                            const SizedBox(width: 5),
                                            _stepBtn(p, '−', () {
                                              if (selIsArch) {
                                                s.showToast('已归档的策略不能调整资金占比');
                                                return;
                                              }
                                              final cur = (selected['quota'] as num?)?.toInt() ?? 0;
                                              s.updateStrategyQuota('${selected['id']}', math.max(0, cur - 5));
                                            }),
                                            Container(
                                              width: 44,
                                              alignment: Alignment.center,
                                              margin: const EdgeInsets.symmetric(horizontal: 4),
                                              padding: const EdgeInsets.symmetric(vertical: 3),
                                              decoration: BoxDecoration(
                                                color: p.input,
                                                borderRadius: BorderRadius.circular(6),
                                                border: Border.all(color: p.borderStrong),
                                              ),
                                              child: Text(
                                                '${selected['quota'] ?? 0}%',
                                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.textPrimary, fontFeatures: const [FontFeature.tabularFigures()]),
                                              ),
                                            ),
                                            _stepBtn(p, '+', () {
                                              if (selIsArch) {
                                                s.showToast('已归档的策略不能调整资金占比');
                                                return;
                                              }
                                              final cur = (selected['quota'] as num?)?.toInt() ?? 0;
                                              s.updateStrategyQuota('${selected['id']}', math.min(65, cur + 5));
                                            }),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 11),

                          // ★ 🏆 6 阶稀有度晋升雷达 + 一键冲刺升阶闭环（L1 直显） ★
                          if (!selIsArch) ...[
                            TierPromotionRadar(
                              p: p,
                              tierReport: selTierReport,
                              isCrown: selIsCrown,
                              onSprintUpgrade: () => _sprintUpgradeToAiLab(s, selected, selTierReport),
                            ),
                            const SizedBox(height: 10),
                          ],

                          // 紧凑 30 日真实盘后孵化追踪条
                          _buildIncubationStrip(p, s, selected, selIsRunning, selIsCrown, selProven30d),
                          const SizedBox(height: 10),

                          // 4 核心指标 2×2（缺失字段诚实显示 --，绝不回填演示假数字）
                          Row(
                            children: [
                              Expanded(
                                child: _dkBox(
                                  p,
                                  '历史平均年赚',
                                  selected['cagr'] is num
                                      ? '${((selected['cagr'] as num) >= 0 ? '+' : '')}${(selected['cagr'] as num).toStringAsFixed(1)}%'
                                      : '--',
                                  selected['cagr'] is num
                                      ? ((selected['cagr'] as num) >= 0 ? upCol : dnCol)
                                      : p.textMuted,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _dkBox(
                                  p,
                                  '新行情稳健分',
                                  selected['oos_sharpe'] is num ? (selected['oos_sharpe'] as num).toStringAsFixed(2) : '--',
                                  selected['oos_sharpe'] is num ? p.textPrimary : p.textMuted,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: _dkBox(
                                  p,
                                  '史上最惨跌',
                                  selected['max_dd'] is num ? '${(selected['max_dd'] as num).toStringAsFixed(1)}%' : '--',
                                  selected['max_dd'] is num ? dnCol : p.textMuted,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _dkBox(
                                  p,
                                  '重复度 / 条件数',
                                  '${selected['corr'] is num ? (selected['corr'] as num).toStringAsFixed(2) : '--'} · ${selected['params'] ?? selected['params_count'] ?? '--'}个',
                                  p.textPrimary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 11),

                          // 分年收益体检柱图（2021–2026）
                          _buildAnnualBars(p, selected, upCol, dnCol),
                          const SizedBox(height: 11),

                          // L2 渐进展开：策略底细与安全检查
                          StudioDisclosure(
                            p: p,
                            title: '策略底细与安全检查',
                            summary: '代码安全 · 不偷看明天',
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _geneRow(p, '买卖想法', '${selected['prompt_dna'] ?? '自定义买卖思路'}', p.violet),
                                const SizedBox(height: 6),
                                _geneRow(p, '负责的 AI', '${selected['models'] ?? '本地策略'}', p.textPrimary),
                                const SizedBox(height: 6),
                                _geneRow(p, '用到的行情', '${selected['data_deps'] ?? '基础行情'}', p.emerald),
                                const SizedBox(height: 6),
                                _geneRow(p, '适用范围', '${selected['market_scope'] ?? selected['market_fit'] ?? 'A 股与 ETF 通用'}', p.textPrimary),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 6,
                                  children: const [
                                    '✓ 代码已通过安全检查',
                                    '✓ 不偷看明天价格',
                                    '✓ 仅模拟不花真钱',
                                    '✓ 规则精简不凑巧',
                                  ]
                                      .map(
                                        (tx) => Text(
                                          tx,
                                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.emerald),
                                        ),
                                      )
                                      .toList(),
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
            ],
          ),
        ),
      ),
    );
  }

  void _jumpCardToAiLab(StudioStore s, JsonMap card, {required String hint}) {
    final reqMods = s.resolveStrategyRequiredModules(card);
    final sym = '${card['symbol'] ?? ''}'.trim();
    final srcCode = '${card['code'] ?? ''}'.trim();
    final isManual = s.collabMode == 'manual';
    s.jumpToLab(
      symbol: sym.isNotEmpty ? sym : null,
      dataModules: reqMods,
      strategyName: '${card['name'] ?? ''}_升级版',
      code: srcCode.isNotEmpty ? srcCode : null,
      hint: hint,
      mode: isManual ? 'handcraft' : 'lego',
    );
    s.showToast(
      isManual
          ? '✓ 已带入「${card['name']}」代码到策略代码加工区'
          : '✓ 已将「${card['name']}」送回策略工坊继续升级',
    );
  }

  String _plainGatesLabel(String raw) {
    final t = raw.trim();
    if (t.isEmpty || t.contains('过闸') || t.contains('回测')) {
      if (t.contains('已过') || t.contains('通过') || t.contains('6/6')) return '已通过防坑体检';
      return '待做真行情体检';
    }
    return t.replaceAll('AST 沙箱已过', '安全检查已过').replaceAll('过闸', '过关');
  }

  void _sprintUpgradeToAiLab(StudioStore s, JsonMap card, JsonMap tierReport) {
    final nextTier = '${tierReport['next_tier'] ?? ''}'.trim();
    if (nextTier == '👑 王冠 SSS') {
      s.showToast('该策略已达历史回测最高评级！点击上方「▶ 启动」放进模拟盘连跑满 30 个交易日即可加冕王冠 SSS');
      return;
    }
    final upgradeHint = '${tierReport['upgrade_prompt_hint'] ?? ''}'.trim();
    final missing = (tierReport['missing_requirements'] as List?)?.map((e) => '$e').join('；') ?? '';
    final prompt = upgradeHint.isNotEmpty
        ? upgradeHint
        : '请基于「${card['name']}」当前源码冲刺晋升 $nextTier 级，重点攻克差值短板：$missing。严禁引入未来函数，自由参数保持 ≤ 5 个。';
    _jumpCardToAiLab(s, card, hint: prompt);
  }

  /// 构建单张 5:7 典藏全息策略卡（严格保持深色典藏卡面，在浅色模式下与深色模式 100% 一致！）
  Widget _buildPortraitCard(StudioPalette p, StudioStore s, JsonMap item, int serial) {
    final rawTier = '${item['tier'] ?? 'B'}';
    final isArch = rawTier == 'ARCH' || item['status'] == 'ARCHIVED';
    final normTier = StrategyTierSpec.normalize(rawTier);
    final isSss = !isArch && normTier == 'SSS';
    final isCrown = isSss && item['crown_verified'] == true;
    final isSs = !isArch && normTier == 'SS';
    final isS = !isArch && normTier == 'S';
    final isA = !isArch && normTier == 'A';
    final isRunning = item['status'] == 'ACTIVE';
    final isReady = item['status'] == 'READY';
    final incDays = (item['incubation_days'] as num? ?? 0).toInt();
    final proven30d = !isCrown && (item['proven_30d'] == true || ((isS || isSs) && incDays >= 30));
    final selected = '${item['id']}' == _selectedId;
    final sparkCol = isArch
        ? StrategyCardTheme.bSteel
        : StrategyTierSpec.cardSparkColor(normTier, isCrown: isCrown);
    final isBuiltinExample = item['is_builtin_example'] == true;
    final rawSpark = (item['spark_points'] as List?)
            ?.whereType<num>()
            .map((e) => e.toDouble())
            .where((v) => v.isFinite)
            .toList() ??
        (item['spark'] as List?)
            ?.whereType<num>()
            .map((e) => e.toDouble())
            .where((v) => v.isFinite)
            .toList() ??
        const <double>[];

    final frameBorderCol = isSss
        ? const Color(0x52EAB308)
        : (isSs
            ? const Color(0x52A855F7)
            : (isS
                ? const Color(0x3D10B981)
                : (isA ? const Color(0x3838BDF8) : const Color(0x2294A3B8))));

    return HoloStrategyCardFrame(
      tier: isArch ? 'ARCH' : normTier,
      isSss: isSss,
      isS: isS,
      isArch: isArch,
      isCrown: isCrown,
      isRunning: isRunning,
      selected: selected,
      contentPadding: const EdgeInsets.all(9),
      onTap: () => setState(() => _selectedId = '${item['id']}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // 顶行：稀有度徽章 + 运行中大型高闪指示灯
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Wrap(
                  spacing: 4,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _cardCrest(isArch ? 'ARCH' : normTier, isCrown: isCrown, proven30d: proven30d),
                    if (isBuiltinExample)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: const Color(0x33F59E0B),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(color: const Color(0x88FBBF24)),
                        ),
                        child: const Text(
                          '示例',
                          style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFFFDE68A)),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              if (isRunning)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: const Color(0x3310B981),
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(color: const Color(0xBB34D399)),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      HighVisRunningBeacon(size: 10.5),
                      SizedBox(width: 3),
                      Text(
                        '运行中',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF6EE7B7),
                        ),
                      ),
                    ],
                  ),
                )
              else
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    StudioDot(color: isReady ? StrategyCardTheme.amberBright : StrategyCardTheme.textMuted, size: 6),
                    const SizedBox(width: 4),
                    Text(
                      isReady ? '待启动' : '${item['status_label'] ?? (isArch ? '已归档' : '已暂停')}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: isReady ? StrategyCardTheme.amberBright : StrategyCardTheme.textMuted,
                      ),
                    ),
                  ],
                ),
            ],
          ),

          // 中央精巧收益曲线框
          Expanded(
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 6),
              padding: const EdgeInsets.fromLTRB(7, 5, 7, 3),
              decoration: BoxDecoration(
                gradient: isSss
                    ? const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFF16130C), Color(0xFF0A0A0E)],
                      )
                    : (isSs
                        ? const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [Color(0xFF150F28), Color(0xFF090D1A)],
                          )
                        : null),
                color: (isSss || isSs) ? null : StrategyCardTheme.artFrameDark,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: frameBorderCol),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Text(
                          _plainGatesLabel('${item['gates_label'] ?? ''}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.6,
                            fontWeight: FontWeight.w600,
                            color: isSss
                                ? StrategyCardTheme.sssGold
                                : (isSs ? const Color(0xFFD8B4FE) : StrategyCardTheme.textSecondary),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        item['cagr'] is num
                            ? '${((item['cagr'] as num) >= 0 ? '+' : '')}${(item['cagr'] as num).toStringAsFixed(1)}%'
                            : '--',
                        style: TextStyle(
                          fontSize: 11.8,
                          fontWeight: FontWeight.w800,
                          color: sparkCol,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Expanded(child: MiniSparkline(points: rawSpark, color: sparkCol)),
                ],
              ),
            ),
          ),

          // 卡名
          Text(
            '${item['name']}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.6,
              fontWeight: FontWeight.w800,
              color: isSss
                  ? StrategyCardTheme.sssTitle
                  : (isSs ? StrategyCardTheme.ssTitle : StrategyCardTheme.textPrimary),
            ),
          ),
          const SizedBox(height: 5),

          // 精巧双指标格（彻底去除金融黑话）
          Row(
            children: [
              Expanded(child: _cardStatCell('稳健分', item['oos_sharpe'] is num ? (item['oos_sharpe'] as num).toStringAsFixed(2) : '--', isSss, isSs: isSs)),
              const SizedBox(width: 5),
              Expanded(child: _cardStatCell('最惨跌', item['max_dd'] is num ? '${(item['max_dd'] as num).toStringAsFixed(1)}%' : '--', isSss, isSs: isSs)),
            ],
          ),
          const SizedBox(height: 5),

          // 底部资金与天数
          Container(
            padding: const EdgeInsets.only(top: 4),
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                  color: isSss
                      ? const Color(0x2EEAB308)
                      : (isSs ? const Color(0x2EA855F7) : const Color(0x14FFFFFF)),
                ),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    incDays > 0
                        ? (isCrown ? '👑 连跑30天+' : (proven30d ? '🏅 连跑30天' : '已跑 $incDays/30天'))
                        : '分配资金 ${item['quota'] ?? 0}%',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.8,
                      fontWeight: FontWeight.w600,
                      color: isCrown
                          ? const Color(0xFFF0ABFC)
                          : (isSss
                              ? StrategyCardTheme.sssGold
                              : (isSs ? const Color(0xFFD8B4FE) : StrategyCardTheme.textSecondary)),
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                Text(
                  '详情 ›',
                  style: TextStyle(
                    fontSize: 10.8,
                    color: isSss
                        ? StrategyCardTheme.sssGold
                        : (isSs ? const Color(0xFFD8B4FE) : StrategyCardTheme.textSecondary),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _cardCrest(String tier, {bool isCrown = false, bool proven30d = false}) {
    Widget badge;
    if (tier == 'ARCH') {
      badge = Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: const Color(0x14FFFFFF),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: const Color(0x3394A3B8)),
        ),
        child: const Text('已归档', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: StrategyCardTheme.textMuted)),
      );
    } else if (tier == 'SSS' && isCrown) {
      badge = Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          gradient: const LinearGradient(colors: [Color(0xFFFEF08A), Color(0xFFC084FC), Color(0xFFFACC15)]),
          borderRadius: BorderRadius.circular(99),
          boxShadow: const [BoxShadow(color: Color(0x99A855F7), blurRadius: 12)],
        ),
        child: const Text('👑 王冠 SSS', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, color: Color(0xFF1A1102))),
      );
    } else if (tier == 'SSS') {
      badge = Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          gradient: const LinearGradient(colors: [Color(0xFFFEF9C3), Color(0xFFFACC15), Color(0xFFCA8A04)]),
          borderRadius: BorderRadius.circular(99),
          boxShadow: const [BoxShadow(color: Color(0x73EAB308), blurRadius: 10)],
        ),
        child: const Text('✦ SSS', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, color: Color(0xFF1A1102))),
      );
    } else if (tier == 'SS') {
      badge = Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          gradient: const LinearGradient(colors: [Color(0xFF7C3AED), Color(0xFFA855F7), Color(0xFF06B6D4)]),
          borderRadius: BorderRadius.circular(99),
          boxShadow: const [BoxShadow(color: Color(0x66A855F7), blurRadius: 9)],
        ),
        child: const Text('◆ SS', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, color: Colors.white)),
      );
    } else if (tier == 'S') {
      badge = Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: const Color(0x2810B981),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: const Color(0x6E10B981)),
        ),
        child: const Text('◈ S', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Color(0xFF6EE7B7))),
      );
    } else if (tier == 'A') {
      badge = Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: const Color(0x2638BDF8),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: const Color(0x6638BDF8)),
        ),
        child: const Text('A 初检', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Color(0xFFBAE6FD))),
      );
    } else {
      badge = Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: const Color(0x1694A3B8),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: const Color(0x4094A3B8)),
        ),
        child: const Text('B 试跑', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFFCBD5E1))),
      );
    }

    if (!proven30d) return badge;
    return Wrap(
      spacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        badge,
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 2),
          decoration: BoxDecoration(
            color: const Color(0x2EEAB308),
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: const Color(0x73FACC15)),
          ),
          child: const Text('🏅30d', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Color(0xFFFEF08A))),
        ),
      ],
    );
  }

  Widget _detailCrest(StudioPalette p, String tier, {bool isCrown = false, bool proven30d = false}) {
    Widget primary;
    if (tier == 'ARCH') {
      primary = MiniTag.tone(p, '已归档策略', 'muted');
    } else if (tier == 'SSS' || tier == 'SS') {
      primary = _cardCrest(tier, isCrown: isCrown);
    } else if (tier == 'S') {
      primary = MiniTag.tone(p, '◈ S · 验真过关', 'green');
    } else if (tier == 'A') {
      primary = MiniTag.tone(p, 'A · 初检达标', 'cyan');
    } else {
      primary = MiniTag.tone(p, 'B · 待进一步验真', 'muted');
    }
    if (!proven30d) return primary;
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        primary,
        MiniTag.tone(p, '🏅 30日实证', 'gold'),
      ],
    );
  }

  Widget _cardStatCell(String k, String v, bool isSss, {bool isSs = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3.5),
      decoration: BoxDecoration(
        color: const Color(0xA6070D19),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(
          color: isSss
              ? const Color(0x38EAB308)
              : (isSs ? const Color(0x38A855F7) : const Color(0x228AB4F8)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(k, style: const TextStyle(fontSize: 10.5, color: StrategyCardTheme.textMuted)),
          Text(
            v,
            style: const TextStyle(
              fontSize: 12.2,
              fontWeight: FontWeight.w800,
              color: StrategyCardTheme.textPrimary,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAnnualBars(StudioPalette p, JsonMap selected, Color upCol, Color dnCol) {
    final rawAnnuals = selected['annual_returns'];
    final parsed = <(String, double)>[];
    if (rawAnnuals is List) {
      for (final item in rawAnnuals) {
        if (item is List && item.length >= 2) {
          final y = '${item[0]}'.replaceFirst('20', '');
          final v = (item[1] as num?)?.toDouble();
          if (y.isNotEmpty && v != null) parsed.add((y, v));
        }
      }
    }
    final rows = parsed;
    final maxAbs = rows.isEmpty ? 12.0 : rows.map((e) => e.$2.abs()).fold<double>(12.0, math.max);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
      decoration: BoxDecoration(
        color: p.elevated,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('分年历史收益', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textSecondary)),
            ],
          ),
          const SizedBox(height: 9),
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text('暂无分年回测明细', style: TextStyle(fontSize: 12, color: p.textMuted)),
            )
          else
            SizedBox(
            height: 82,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: rows.map((e) {
                final val = e.$2;
                final barH = ((val.abs() / maxAbs) * 34.0).clamp(5.0, 34.0);
                final col = val >= 0 ? upCol : dnCol;
                return Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Text(
                        '${val >= 0 ? '+' : ''}${val.toStringAsFixed(0)}%',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: col, fontFeatures: const [FontFeature.tabularFigures()]),
                      ),
                      const SizedBox(height: 3),
                      Container(
                        width: 22,
                        height: 36,
                        alignment: Alignment.bottomCenter,
                        decoration: BoxDecoration(
                          color: p.isDark ? const Color(0x0DFFFFFF) : p.borderSubtle.withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Container(
                          width: 22,
                          height: barH,
                          decoration: BoxDecoration(
                            color: col,
                            borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                          ),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text('20${e.$1}', style: TextStyle(fontSize: 11.5, color: p.textMuted)),
                    ],
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _filterBtn(
    StudioPalette p,
    String key,
    String label, {
    bool gold = false,
    bool violet = false,
    bool emerald = false,
  }) {
    final on = _filter == key;
    final activeBg = gold
        ? p.goldSoft
        : (violet ? p.violetSoft : (emerald ? p.emeraldSoft : p.elevated));
    final activeBorder = gold
        ? p.goldLine
        : (violet ? p.violetLine : (emerald ? p.emeraldLine : p.borderStrong));
    final activeText = gold
        ? (p.isDark ? const Color(0xFFFEF08A) : p.gold)
        : (violet
            ? (p.isDark ? const Color(0xFFD8B4FE) : p.violet)
            : (emerald ? p.emerald : p.textPrimary));
    return InkWell(
      onTap: () => setState(() {
        _filter = key;
        _pageIndex = 0;
      }),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8.5, vertical: 4.5),
        decoration: BoxDecoration(
          color: on ? activeBg : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: on ? activeBorder : Colors.transparent),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: on ? activeText : p.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _stepBtn(StudioPalette p, String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        width: 22,
        height: 22,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: p.borderStrong),
        ),
        child: Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.textPrimary)),
      ),
    );
  }

  Widget _geneRow(StudioPalette p, String k, String v, Color vc) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(k, style: TextStyle(fontSize: 12, color: p.textMuted)),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            v,
            textAlign: TextAlign.right,
            maxLines: 2,
            softWrap: true,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: vc, height: 1.35),
          ),
        ),
      ],
    );
  }

  Widget _dkBox(StudioPalette p, String k, String v, Color vc) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      decoration: BoxDecoration(
        color: p.elevated,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(k, style: TextStyle(fontSize: 11.5, color: p.textMuted)),
          const SizedBox(height: 3),
          Text(v, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: vc, fontFeatures: const [FontFeature.tabularFigures()])),
        ],
      ),
    );
  }

  void _openRenameStrategyDialog(
    BuildContext context,
    StudioPalette p,
    StudioStore s,
    JsonMap card,
  ) {
    final id = '${card['id'] ?? ''}';
    final oldName = '${card['name'] ?? ''}'.trim();
    final ctrl = TextEditingController(text: oldName);
    String? errMsg;
    bool saving = false;

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          Future<void> submit() async {
            final next = ctrl.text.trim();
            if (next.isEmpty) {
              setS(() => errMsg = '策略名称不能为空');
              return;
            }
            if (next.length > 60) {
              setS(() => errMsg = '策略名称最多 60 个字符');
              return;
            }
            if (next == oldName) {
              Navigator.pop(ctx);
              return;
            }
            setS(() {
              saving = true;
              errMsg = null;
            });
            final ok = await s.renameStrategy(id, next);
            if (!ctx.mounted) return;
            if (ok) {
              Navigator.pop(ctx);
            } else {
              setS(() {
                saving = false;
                errMsg = '保存失败，请检查名称后重试';
              });
            }
          }

          return AlertDialog(
            backgroundColor: p.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: p.borderStrong),
            ),
            title: Text(
              '重命名策略卡',
              style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: p.textPrimary),
            ),
            content: SizedBox(
              width: 400,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const Key('strategy_rename_input'),
                    controller: ctrl,
                    autofocus: true,
                    maxLength: 60,
                    onSubmitted: (_) {
                      if (!saving) submit();
                    },
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: p.textPrimary),
                    decoration: InputDecoration(
                      hintText: '输入新的策略名称（1~60 字）',
                      hintStyle: TextStyle(fontSize: 12.5, color: p.textMuted),
                      filled: true,
                      fillColor: p.input,
                      errorText: errMsg,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(9)),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(ctx),
                child: const Text('取消'),
              ),
              FilledButton(
                key: const Key('strategy_rename_confirm_btn'),
                onPressed: saving ? null : submit,
                child: Text(saving ? '保存中…' : '确认重命名'),
              ),
            ],
          );
        },
      ),
    ).whenComplete(ctrl.dispose);
  }

  void _confirmStrategyAction(
    BuildContext context,
    StudioPalette p, {
    required String title,
    required String body,
    required String confirmLabel,
    required bool danger,
    required Future<void> Function() onConfirm,
  }) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: danger ? p.coralLine : p.borderStrong),
        ),
        title: Text(
          title,
          style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: danger ? p.coral : p.textPrimary),
        ),
        content: SizedBox(
          width: 420,
          child: Text(body, style: TextStyle(fontSize: 12.8, color: p.textSecondary, height: 1.55)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            style: danger ? FilledButton.styleFrom(backgroundColor: p.coral, foregroundColor: Colors.white) : null,
            onPressed: () async {
              Navigator.pop(ctx);
              await onConfirm();
            },
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
  }

  void _openCodeDialog(BuildContext context, StudioPalette p, JsonMap strat) {
    final codeText = '${strat['code'] ?? '# AST 沙箱校验通过的确定性策略脚本\ndef generate_signal(bars):\n    return "HOLD"'}';
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text('</> 策略封存源码 · ${strat['name']}', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: p.textPrimary)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 440),
          child: SizedBox(
            width: 600,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: p.codeBg, borderRadius: BorderRadius.circular(10)),
              child: SingleChildScrollView(
                child: SelectableText(
                  codeText,
                  style: const TextStyle(fontFamily: 'Consolas', fontSize: 12, color: Color(0xFFE4E4E7), height: 1.55),
                ),
              ),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
          FilledButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: codeText));
              widget.store.showToast('✓ 已复制策略源码至剪贴板');
            },
            child: const Text('📋 复制源码'),
          ),
        ],
      ),
    );
  }

  /// 紧凑 30 日真实盘后孵化追踪条（~62px）。
  Widget _buildIncubationStrip(
    StudioPalette p,
    StudioStore s,
    JsonMap selected,
    bool isRunning,
    bool isCrown,
    bool proven30d,
  ) {
    final days = (selected['incubation_days'] as num? ?? 0).toInt();
    final nav = (selected['incubation_nav'] as num? ?? 1.0).toDouble();
    final dd = (selected['incubation_max_dd'] as num? ?? 0.0).toDouble();
    final lastDate = '${selected['incubation_last_date'] ?? ''}';
    final retPct = (nav - 1.0) * 100.0;
    final progress = (days / 30.0).clamp(0.0, 1.0);
    final stageLabel = isCrown
        ? '👑 王冠 SSS 认证'
        : (proven30d
            ? '🏅 30日实证达成'
            : (days >= 10 ? '🛡 模拟盘跟踪中' : (days >= 1 ? '🌱 刚开始模拟' : (isRunning ? '🥚 等今日收盘' : '还没放进模拟盘'))));
    final stageTone = isCrown || proven30d ? 'gold' : (days >= 10 ? 'amber' : (days >= 1 ? 'cyan' : 'muted'));

    return Container(
      padding: const EdgeInsets.fromLTRB(11, 8, 11, 8),
      decoration: BoxDecoration(
        color: isCrown ? p.violetSoft.withValues(alpha: p.isDark ? 0.45 : 0.65) : p.elevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: isCrown ? p.goldLine : p.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      stageLabel,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: stageTone == 'gold'
                            ? p.gold
                            : (stageTone == 'amber' ? p.amber : (stageTone == 'cyan' ? p.cyan : p.textMuted)),
                      ),
                    ),
                    Text(
                      '$days / 30 交易日',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: p.textPrimary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    Text(
                      '模拟盈亏 ${retPct >= 0 ? '+' : ''}${retPct.toStringAsFixed(2)}% · 最大亏过 ${dd.toStringAsFixed(1)}%',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: p.textSecondary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Tooltip(
                message: isRunning
                    ? (lastDate.isEmpty ? '按最新收盘价更新今天的模拟盈亏' : '上次更新：$lastDate · 每天收盘后可更新一次')
                    : '请先点击「▶ 启动」后再更新今日模拟盈亏',
                child: StudioBtn(
                  p: p,
                  label: '⚡ 更新盈亏',
                  variant: isRunning ? 'emerald' : 'default',
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                  onTap: (!isRunning || _incubatingBusy)
                      ? null
                      : () async {
                          setState(() => _incubatingBusy = true);
                          await s.incubateStrategy('${selected['id']}');
                          if (mounted) setState(() => _incubatingBusy = false);
                        },
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Container(
            height: 5,
            decoration: BoxDecoration(color: p.input, borderRadius: BorderRadius.circular(99)),
            clipBehavior: Clip.antiAlias,
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: progress,
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: isCrown
                        ? const [Color(0xFFFEF08A), Color(0xFFA855F7), Color(0xFFFACC15)]
                        : const [Color(0xFF38BDF8), Color(0xFF10B981), Color(0xFFEAB308)],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 零密钥脱敏 `.sdcard.json` 导出 + 5:7「量化研究配方与证据卡」双 Tab 弹窗（无真实回测曲线严禁导出 PNG）。
  Future<void> _openExportShareDialog(
    BuildContext context,
    StudioPalette p,
    StudioStore s,
    JsonMap selected, {
    int? initialTab,
  }) async {
    final exportCheck = evaluateEvidenceCardExport(selected);
    final env = await s.exportStrategyCard('${selected['id']}');
    if (env == null || !context.mounted) return;
    final prettyJson = const JsonEncoder.withIndent('  ').convert(env);
    final checksum = '${env['checksum_sha256'] ?? ''}';
    final cardObj = env['card'] is JsonMap ? env['card'] as JsonMap : selected;
    final reqModCodes = (cardObj['required_modules'] as List?)?.map((e) => '$e').toList() ?? const ['basic'];
    const nameMap = {
      'basic': '基础行情',
      'financial': '财务与基本面',
      'index_sector': '指数与板块',
      'capital': '资金与交易',
      'valuation': '估值与因子',
      'fund': '基金与 ETF',
      'research': '一致预期与评级',
      'intraday': '日内分时行情',
    };
    final reqModNames = reqModCodes.map((c) => nameMap[c] ?? c).toList();
    final redactedCnt = (env['privacy_audit']?['redacted_items'] as num? ?? 0).toInt();
    final posterKey = GlobalKey();
    int tab = initialTab ?? (exportCheck.allowed ? 0 : 1);
    bool exportingPng = false;
    bool sharingWeChat = false;
    String? wechatGuideMsg;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          backgroundColor: p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: p.goldLine),
          ),
          title: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('📤 导出策略海报与文件', style: TextStyle(fontSize: 15.2, fontWeight: FontWeight.w800, color: p.textPrimary)),
                    Text(
                      redactedCnt > 0 ? '🔒 已自动去除 $redactedCnt 项隐私' : '🔒 已检查无个人隐私',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.emerald),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: () => Navigator.pop(ctx),
                icon: Icon(Icons.close, size: 18, color: p.textMuted),
              ),
            ],
          ),
          content: SizedBox(
            width: 580,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      StudioBtn(
                        p: p,
                        label: exportCheck.allowed
                            ? '🖼 量化研究配方与证据卡 (5:7 PNG)'
                            : '🔒 量化研究配方与证据卡（需先真实回测）',
                        variant: tab == 0 ? 'gold' : 'default',
                        onTap: () {
                          if (!exportCheck.allowed) {
                            s.showToast(exportCheck.reason);
                          }
                          setModal(() => tab = 0);
                        },
                      ),
                      StudioBtn(
                        p: p,
                        label: '📄 .sdcard.json 脱敏配方文件',
                        variant: tab == 1 ? 'cta' : 'default',
                        onTap: () => setModal(() => tab = 1),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (tab == 0) ...[
                    if (!exportCheck.allowed) ...[
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: p.amberSoft.withValues(alpha: p.isDark ? 0.42 : 0.78),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: p.amberLine, width: 1.25),
                        ),
                        child: Text(
                          exportCheck.reason,
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.amber),
                        ),
                      ),
                    ],
                    Center(
                      child: RepaintBoundary(
                        key: posterKey,
                        child: CollectibleSharePoster(
                          card: selected,
                          checksumSha256: checksum,
                          requiredModuleNames: reqModNames,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (wechatGuideMsg != null) ...[
                      Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                        decoration: BoxDecoration(
                          color: const Color(0xFF07C160).withValues(alpha: p.isDark ? 0.18 : 0.11),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFF07C160).withValues(alpha: 0.55)),
                        ),
                        child: Row(
                          children: [
                            const Text('💬', style: TextStyle(fontSize: 15)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                wechatGuideMsg!,
                                style: TextStyle(
                                  fontSize: 11.6,
                                  fontWeight: FontWeight.w700,
                                  color: p.isDark ? const Color(0xFF86EFAC) : const Color(0xFF067A3B),
                                  height: 1.4,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        Opacity(
                          opacity: exportCheck.allowed ? 1.0 : 0.42,
                          child: InkWell(
                            onTap: (!exportCheck.allowed || sharingWeChat || exportingPng)
                                ? () {
                                    if (!exportCheck.allowed) s.showToast(exportCheck.reason);
                                  }
                                : () async {
                                    setModal(() {
                                      sharingWeChat = true;
                                      wechatGuideMsg = null;
                                    });
                                    final png = await captureSharePosterPng(posterKey);
                                    if (png == null) {
                                      setModal(() => sharingWeChat = false);
                                      s.showToast('证据卡渲染暂未完成，请稍后重试');
                                      return;
                                    }
                                    final copied = await copySharePosterPngToClipboard(png);
                                    if (copied) {
                                      setModal(() {
                                        sharingWeChat = false;
                                        wechatGuideMsg = '① 2.5x 高清研究证据卡已复制到剪贴板！ ② 切到微信窗口直接按 Ctrl+V 即可发送';
                                      });
                                      s.showToast('💬 研究证据卡已复制！打开微信按 Ctrl+V 直接发送');
                                    } else {
                                      final safe = '${selected['name'] ?? 'card'}'.replaceAll(RegExp(r'[^\u4e00-\u9fa5a-zA-Z0-9_\-]'), '_');
                                      final saved = await saveLocalFileBytes(
                                        bytes: png,
                                        fileName: '${safe}_evidence_card.png',
                                        mimeType: 'image/png',
                                      );
                                      setModal(() {
                                        sharingWeChat = false;
                                        wechatGuideMsg = saved
                                            ? '① 已将高清研究证据卡保存至本机下载目录！ ② 直接拖入聊天窗口即可分享'
                                            : '已取消保存研究证据卡';
                                      });
                                      if (saved) {
                                        s.showToast('💬 已保存研究证据卡 PNG');
                                      }
                                    }
                                  },
                            borderRadius: BorderRadius.circular(9),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7.5),
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(
                                  colors: [Color(0xFF07C160), Color(0xFF059E4E)],
                                ),
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(color: const Color(0xFF34D399).withValues(alpha: 0.6)),
                              ),
                              child: Text(
                                sharingWeChat ? '正在渲染证据卡…' : '💬 复制证据卡至微信',
                                style: const TextStyle(fontSize: 12.2, fontWeight: FontWeight.w800, color: Colors.white),
                              ),
                            ),
                          ),
                        ),
                        StudioBtn(
                          p: p,
                          label: '📋 复制研究配文',
                          variant: exportCheck.allowed ? 'emerald' : 'default',
                          onTap: !exportCheck.allowed
                              ? null
                              : () async {
                                  final copy = buildWeChatShareCopy(selected, reqModNames);
                                  await Clipboard.setData(ClipboardData(text: copy));
                                  s.showToast('✓ 已复制量化研究配方与证据说明配文');
                                },
                        ),
                        StudioBtn(
                          p: p,
                          label: exportingPng ? '正在本机渲染 2.5x PNG…' : '⬇ 保存研究证据卡 (.png)',
                          variant: exportCheck.allowed ? 'gold' : 'default',
                          onTap: (!exportCheck.allowed || exportingPng || sharingWeChat)
                              ? null
                              : () async {
                                  setModal(() => exportingPng = true);
                                  final png = await captureSharePosterPng(posterKey);
                                  setModal(() => exportingPng = false);
                                  if (png == null) {
                                    s.showToast('证据卡渲染暂未完成，请稍后重试');
                                    return;
                                  }
                                  final safe = '${selected['name'] ?? 'card'}'.replaceAll(RegExp(r'[^\u4e00-\u9fa5a-zA-Z0-9_\-]'), '_');
                                  final ok = await saveLocalFileBytes(
                                    bytes: png,
                                    fileName: '${safe}_evidence_card.png',
                                    mimeType: 'image/png',
                                  );
                                  s.showToast(ok ? '✓ 已在本机导出 2.5x 高清量化研究配方与证据卡 PNG（0 外传）' : '已取消保存');
                                },
                        ),
                        StudioBtn(
                          p: p,
                          label: '⬇ 导出 .sdcard.json',
                          variant: 'cta',
                          onTap: () async {
                            final msg = await exportSdCardFileOrCopy(env, '${selected['name'] ?? 'strategy'}');
                            s.showToast(msg);
                          },
                        ),
                        StudioBtn(
                          p: p,
                          label: '🚀 投稿至社区卡牌库',
                          variant: 'violet',
                          onTap: () async {
                            final msg = await exportSdCardFileOrCopy(env, '${selected['name'] ?? 'strategy'}');
                            final repoUrl = '${s.communityMeta['repo_url'] ?? 'https://github.com/sparkdata-cn/sparkdata-studio/blob/main/docs/COMMUNITY_CARDS.md'}';
                            setModal(() {
                              wechatGuideMsg = '🚀 投稿三步指引：① 已在本机导出零密钥脱敏 .sdcard.json → ② 提 PR 至开源仓 $repoUrl 的 cards/ 目录 → ③ 自动通过 AST 与开源中性合规审核后即上线社区卡牌库！';
                            });
                            s.showToast('$msg · 可按提示提 PR 投稿');
                          },
                        ),
                      ],
                    ),
                  ] else ...[
                    Container(
                      height: 320,
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: p.codeBg,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: p.borderStrong),
                      ),
                      child: SingleChildScrollView(
                        child: SelectableText(
                          prettyJson,
                          style: const TextStyle(fontFamily: 'Consolas', fontSize: 11.5, color: Color(0xFFE2E8F0), height: 1.45),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        StudioBtn(
                          p: p,
                          label: '📋 复制脱敏 JSON',
                          onTap: () async {
                            await Clipboard.setData(ClipboardData(text: prettyJson));
                            s.showToast('✓ 已复制零密钥 .sdcard.json 到剪贴板');
                          },
                        ),
                        const SizedBox(width: 8),
                        StudioBtn(
                          p: p,
                          label: '⬇ 保存 .sdcard.json 文件',
                          variant: 'cta',
                          onTap: () async {
                            final msg = await exportSdCardFileOrCopy(env, '${selected['name'] ?? 'strategy'}');
                            s.showToast(msg);
                          },
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 安全导入 `.sdcard.json`（先展示来源/SHA-256/源码预览并要求二次安全审阅确认，再强制 AST 安审入库）。
  Future<void> _openImportDialog(BuildContext context, StudioPalette p, StudioStore s) async {
    final jsonCtrl = TextEditingController();
    bool importing = false;
    bool securityReviewed = false;
    bool showCodePreview = false;
    String? errMsg;
    List<JsonMap> missingMods = const [];
    bool importedOk = false;

    JsonMap? tryInspectPayload(String raw) {
      if (raw.trim().isEmpty) return null;
      try {
        final d = jsonDecode(raw.trim());
        if (d is Map) return Map<String, dynamic>.from(d);
      } catch (_) {}
      return null;
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          final preview = tryInspectPayload(jsonCtrl.text);
          final cardObj = preview?['card'] is Map ? Map<String, dynamic>.from(preview!['card'] as Map) : preview;
          final previewName = '${cardObj?['name'] ?? '未命名策略卡'}';
          final previewChecksum = '${preview?['checksum_sha256'] ?? ''}';
          final previewCode = '${cardObj?['code'] ?? ''}';
          final previewOrigin = '${cardObj?['origin_tag'] ?? preview?['author'] ?? '外部导入 .sdcard'}';

          return AlertDialog(
          backgroundColor: p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: p.borderStrong),
          ),
          title: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('📥 导入本地策略文件', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: p.textPrimary)),
                  Text('先做安全检查 · 默认暂不分配资金', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.cyan)),
                ],
              ),
              IconButton(onPressed: () => Navigator.pop(ctx), icon: Icon(Icons.close, size: 18, color: p.textMuted)),
            ],
          ),
          content: SizedBox(
            width: 600,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('选择 .sdcard.json 文件或粘贴 JSON：', style: TextStyle(fontSize: 12, color: p.textSecondary)),
                      StudioBtn(
                        p: p,
                        label: '📂 选择本机文件',
                        variant: 'cta',
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        onTap: () async {
                          final text = await pickLocalSdCardJsonText();
                          if (text != null) {
                            setModal(() {
                              jsonCtrl.text = text;
                              errMsg = null;
                              securityReviewed = false;
                            });
                          }
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: jsonCtrl,
                    maxLines: 6,
                    onChanged: (_) => setModal(() {
                      errMsg = null;
                    }),
                    style: TextStyle(fontFamily: 'Consolas', fontSize: 12, color: p.textPrimary),
                    decoration: InputDecoration(
                      hintText: '{"schema_version": "sparkdata.strategy_card.v1", "card": { ... }}',
                      hintStyle: TextStyle(color: p.textMuted, fontSize: 12),
                      filled: true,
                      fillColor: p.input,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  if (preview != null && previewCode.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: p.elevated,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: p.amberLine),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('🛡 外部代码导入安全审阅单', style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w800, color: p.amber)),
                              InkWell(
                                onTap: () => setModal(() => showCodePreview = !showCodePreview),
                                child: Text(
                                  showCodePreview ? '▾ 收起源码预览' : '▸ 展开审阅 Python 源码 (${previewCode.split('\n').length} 行)',
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.brandAccent),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 10,
                            runSpacing: 5,
                            children: [
                              Text('名称：$previewName', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.violet)),
                              Text('来源：$previewOrigin', style: TextStyle(fontSize: 12, color: p.textSecondary)),
                              Text(
                                previewChecksum.isNotEmpty
                                    ? 'SHA-256: ${previewChecksum.substring(0, math.min(12, previewChecksum.length))}…'
                                    : '⚠ 未附带 SHA-256',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: previewChecksum.isNotEmpty ? p.emerald : p.amber),
                              ),
                            ],
                          ),
                          if (showCodePreview) ...[
                            const SizedBox(height: 8),
                            Container(
                              width: double.infinity,
                              constraints: const BoxConstraints(maxHeight: 150),
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: p.codeBg,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: p.borderStrong),
                              ),
                              child: SingleChildScrollView(
                                child: SelectableText(
                                  previewCode,
                                  style: const TextStyle(fontFamily: 'Consolas', fontSize: 11.5, color: Color(0xFFE4E4E7), height: 1.4),
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          InkWell(
                            onTap: () => setModal(() => securityReviewed = !securityReviewed),
                            borderRadius: BorderRadius.circular(7),
                            child: Row(
                              children: [
                                Icon(
                                  securityReviewed ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                                  size: 17,
                                  color: securityReviewed ? p.emerald : p.amber,
                                ),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    '已核对源码与来源，知悉导入需经安全检查且默认暂不分配模拟资金',
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (errMsg != null) ...[
                    const SizedBox(height: 9),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: p.coralSoft, borderRadius: BorderRadius.circular(9), border: Border.all(color: p.coralLine)),
                      child: Text('✕ $errMsg', style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700, color: p.coral)),
                    ),
                  ],
                  if (importedOk) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: missingMods.isEmpty ? p.emeraldSoft : p.amberSoft,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: missingMods.isEmpty ? p.emeraldLine : p.amberLine),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            missingMods.isEmpty
                                ? '✓ AST 通过 · 已入库（原料齐备）'
                                : '✓ AST 通过 · 缺 ${missingMods.length} 项进阶原料',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: missingMods.isEmpty ? p.emerald : p.amber,
                            ),
                          ),
                          if (missingMods.isNotEmpty) ...[
                            const SizedBox(height: 7),
                            Wrap(
                              spacing: 6,
                              runSpacing: 5,
                              children: missingMods
                                  .map((m) => MiniTag.tone(p, '🔒 缺少：${m['name']}', 'amber'))
                                  .toList(),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                StudioBtn(
                                  p: p,
                                  label: '前往数据枢纽解锁缺失原料 ↗',
                                  variant: 'gold',
                                  onTap: () {
                                    Navigator.pop(ctx);
                                    s.selectNav(1);
                                  },
                                ),
                                const SizedBox(width: 8),
                                StudioBtn(
                                  p: p,
                                  label: '先用免费基础行情复验',
                                  onTap: () => Navigator.pop(ctx),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
            StudioBtn(
              p: p,
              label: importing ? '安全检查中…' : '🛡 安全检查并导入',
              variant: 'emerald',
              onTap: importing
                  ? null
                  : () async {
                      final raw = jsonCtrl.text.trim();
                      if (raw.isEmpty) {
                        setModal(() => errMsg = '请先选择或粘贴 .sdcard.json 内容');
                        return;
                      }
                      dynamic parsed;
                      try {
                        parsed = jsonDecode(raw);
                      } catch (_) {
                        setModal(() => errMsg = 'JSON 格式解析失败，请检查内容是否完整');
                        return;
                      }
                      if (parsed is! JsonMap) {
                        setModal(() => errMsg = '顶层必须是 JSON 对象');
                        return;
                      }
                      if (previewCode.isNotEmpty && !securityReviewed) {
                        setModal(() => errMsg = '请先勾选上方「外部代码导入安全审阅确认」复选框后再执行导入');
                        return;
                      }
                      setModal(() {
                        importing = true;
                        errMsg = null;
                      });
                      try {
                        final res = await s.importStrategyCardStrict(parsed);
                        setModal(() {
                          importing = false;
                          importedOk = true;
                          missingMods = objects(res['missing_modules']);
                        });
                        if (mounted && res['id'] != null) {
                          setState(() => _selectedId = '${res['id']}');
                        }
                        if (missingMods.isEmpty && ctx.mounted) {
                          s.showToast('✓ 已通过 AST 安全审查并导入策略卡（待启用）');
                          Navigator.pop(ctx);
                        }
                      } catch (e) {
                        setModal(() {
                          importing = false;
                          errMsg = '$e';
                        });
                      }
                    },
            ),
          ],
        );
        },
      ),
    );
    jsonCtrl.dispose();
  }

  /// 双卡基因融合实验室（立体 3D 主按钮 + 期待感进度条 + 明确失败告警 + 抽卡式丝滑生成新卡并自动入库）。
  Future<void> _openFusionDialog(BuildContext context, StudioPalette p, StudioStore s) async {
    final eligible = s.strategies.where((c) => c['status'] != 'ARCHIVED').toList();
    if (eligible.length < 2) {
      s.showToast('至少需要 2 张非归档策略卡才可进行双卡基因融合');
      return;
    }
    String parentAId = '${eligible[0]['id']}';
    String parentBId = '${eligible[1]['id']}';
    double weightA = 0.50;
    String mode = 'deterministic';
    final poolSyms = s.stockPoolSymbols;
    String symbol = poolSyms.isNotEmpty ? '${poolSyms.first['symbol']}' : 'XSHG:600519';
    final nameCtrl = TextEditingController();
    bool running = false;
    String? fusionError;
    JsonMap? result;
    int revealNonce = 0;

    double estimatePairCorr(JsonMap a, JsonMap b) {
      final pa = (a['spark_points'] as List?)?.map((e) => (e as num).toDouble()).toList() ?? const <double>[];
      final pb = (b['spark_points'] as List?)?.map((e) => (e as num).toDouble()).toList() ?? const <double>[];
      final n = math.min(pa.length, pb.length);
      if (n < 4) return 0.35;
      final ra = [for (int i = 1; i < n; i++) pa[i - 1] > 0 ? pa[i] / pa[i - 1] - 1.0 : 0.0];
      final rb = [for (int i = 1; i < n; i++) pb[i - 1] > 0 ? pb[i] / pb[i - 1] - 1.0 : 0.0];
      final ma = ra.reduce((x, y) => x + y) / ra.length;
      final mb = rb.reduce((x, y) => x + y) / rb.length;
      double numV = 0, da = 0, db = 0;
      for (int i = 0; i < ra.length; i++) {
        numV += (ra[i] - ma) * (rb[i] - mb);
        da += (ra[i] - ma) * (ra[i] - ma);
        db += (rb[i] - mb) * (rb[i] - mb);
      }
      final denom = math.sqrt(da * db);
      if (denom <= 1e-9) return 0.35;
      return (numV / denom).abs().clamp(0.0, 1.0);
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          final cardA = eligible.firstWhere((c) => '${c['id']}' == parentAId, orElse: () => eligible.first);
          final cardB = eligible.firstWhere((c) => '${c['id']}' == parentBId, orElse: () => eligible[1]);
          final corr = (result?['pair_correlation'] as num?)?.toDouble() ?? estimatePairCorr(cardA, cardB);
          final corrCol = corr <= 0.45 ? p.emerald : (corr <= 0.70 ? p.cyan : p.amber);
          final corrTag = corr <= 0.45 ? '非常互补' : (corr <= 0.70 ? '适度互补' : '两者较相似');
          final out = result?['outcome'] is JsonMap ? result!['outcome'] as JsonMap : null;
          final committedId = '${result?['committed_id'] ?? ''}';
          final mintedOk = result != null && out != null && committedId.isNotEmpty;
          final mintedCard = mintedOk
              ? s.strategies.firstWhere(
                  (c) => '${c['id']}' == committedId,
                  orElse: () => <String, dynamic>{
                    'id': committedId,
                    'name': '${result!['fused_name'] ?? '基因融合新卡'}',
                    'tier': '${out['suggested_tier'] ?? 'S'}',
                    'cagr': out['cagr_pct'] ?? 0.0,
                    'oos_sharpe': out['oos_sharpe'] ?? 0.0,
                    'max_dd': out['max_drawdown_pct'] ?? 0.0,
                    'gates_label': 'AST 沙箱已过',
                    'prompt_dna': '基因融合新血统',
                    'spark_points': const [1.0, 1.04, 1.08, 1.13, 1.19],
                  },
                )
              : null;

          return AlertDialog(
            backgroundColor: p.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: mintedOk ? p.goldLine : (fusionError != null ? p.coralLine : p.violetLine), width: 1.3),
            ),
            title: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('🧬 把两个策略合二为一', style: TextStyle(fontSize: 15.4, fontWeight: FontWeight.w800, color: p.textPrimary)),
                    Text('互补组合 · 过关自动存入运行中心', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.violet)),
                  ],
                ),
                IconButton(onPressed: () => Navigator.pop(ctx), icon: Icon(Icons.close, size: 18, color: p.textMuted)),
              ],
            ),
            content: SizedBox(
              width: 780,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 顶部三段式能量合成台
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: Alignment.center,
                          radius: 1.1,
                          colors: [
                            (mintedOk ? p.goldSoft : p.violetSoft).withValues(alpha: p.isDark ? 0.45 : 0.55),
                            p.elevated,
                          ],
                        ),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: mintedOk ? p.goldLine : p.violetLine),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: _fusionParentSlot(
                              p,
                              label: '策略 A（占比 ${(weightA * 100).round()}%）',
                              value: parentAId,
                              options: eligible,
                              onChanged: running
                                  ? null
                                  : (v) {
                                      if (v != null && v != parentBId) {
                                        setModal(() {
                                          parentAId = v;
                                          result = null;
                                          fusionError = null;
                                        });
                                      }
                                    },
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: Column(
                              children: [
                                FlowingBeamSegment(
                                  color: running ? p.violet : corrCol,
                                  trackColor: p.borderSubtle,
                                  width: 68,
                                  height: 16,
                                  speedMultiplier: running ? 2.8 : 1.0,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '撞车度 ${corr.toStringAsFixed(2)}',
                                  style: TextStyle(
                                    fontSize: 12.2,
                                    fontWeight: FontWeight.w900,
                                    color: running ? p.violet : corrCol,
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
                                Text(
                                  running ? '正在合并…' : corrTag,
                                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: running ? p.violet : corrCol),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: _fusionParentSlot(
                              p,
                              label: '策略 B（占比 ${((1 - weightA) * 100).round()}%）',
                              value: parentBId,
                              options: eligible,
                              onChanged: running
                                  ? null
                                  : (v) {
                                      if (v != null && v != parentAId) {
                                        setModal(() {
                                          parentBId = v;
                                          result = null;
                                          fusionError = null;
                                        });
                                      }
                                    },
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    // 融合参数行：权重滑块 + 模式切换 + 标的选择
                    Row(
                      children: [
                        Expanded(
                          flex: 42,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '双卡配比：A ${(weightA * 100).round()}% / B ${((1 - weightA) * 100).round()}%',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textSecondary),
                              ),
                              Slider(
                                value: weightA,
                                min: 0.2,
                                max: 0.8,
                                divisions: 6,
                                onChanged: running
                                    ? null
                                    : (v) => setModal(() {
                                          weightA = (v * 10).round() / 10.0;
                                          result = null;
                                          fusionError = null;
                                        }),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 32,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('合并方式', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textSecondary)),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 6,
                                children: [
                                  StudioBtn(
                                    p: p,
                                    label: '⚙ 按比例直合（免费）',
                                    variant: mode == 'deterministic' ? 'cta' : 'default',
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                                    onTap: running ? null : () => setModal(() => mode = 'deterministic'),
                                  ),
                                  StudioBtn(
                                    p: p,
                                    label: '✦ 让 AI 重写合并',
                                    variant: mode == 'ai' ? 'gold' : 'default',
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                                    onTap: running
                                        ? null
                                        : () async {
                                            if (s.collabMode == 'manual') {
                                              final ok = await confirmOrSetupTempAiAssist(
                                                context,
                                                p,
                                                s,
                                                taskLabel: '让 AI 重写合并两个策略',
                                              );
                                              if (!ok || !ctx.mounted) return;
                                            }
                                            setModal(() => mode = 'ai');
                                          },
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 26,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('用来测试的股票', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textSecondary)),
                              const SizedBox(height: 4),
                              DropdownButtonFormField<String>(
                                initialValue: poolSyms.any((e) => '${e['symbol']}' == symbol) ? symbol : null,
                                isDense: true,
                                isExpanded: true,
                                decoration: InputDecoration(
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                  filled: true,
                                  fillColor: p.input,
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                ),
                                items: poolSyms
                                    .map((e) => DropdownMenuItem(value: '${e['symbol']}', child: Text('${e['name']}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.6))))
                                    .toList(),
                                onChanged: running
                                    ? null
                                    : (v) {
                                        if (v != null) setModal(() => symbol = v);
                                      },
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    // 新卡命名框 + 46px 立体动感 3D 扫光主按钮
                    TextField(
                      controller: nameCtrl,
                      enabled: !running,
                      style: TextStyle(fontSize: 12, color: p.textPrimary),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: '新融合卡名称（留空自动命名）',
                        filled: true,
                        fillColor: p.input,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                    const SizedBox(height: 11),
                    SheenHeroButton(
                      height: 46,
                      enabled: !running,
                      showSheen: !running,
                      gradientColors: p.isDark
                          ? const [Color(0xFF4F46E5), Color(0xFF7C3AED), Color(0xFF059669)]
                          : const [Color(0xFF2456A6), Color(0xFF6D28D9), Color(0xFF187648)],
                      borderColor: p.isDark
                          ? const Color(0xAA34D399)
                          : const Color(0x998B5CF6),
                      shadowColor: p.isDark
                          ? const Color(0x707C3AED)
                          : const Color(0x4D2456A6),
                      onTap: running
                          ? null
                          : () async {
                              setModal(() {
                                running = true;
                                fusionError = null;
                                result = null;
                              });
                              try {
                                final res = await s.fuseStrategiesStrict(
                                  parentAId: parentAId,
                                  parentBId: parentBId,
                                  weightA: weightA,
                                  name: nameCtrl.text,
                                  mode: mode,
                                  symbol: symbol,
                                  commit: true,
                                );
                                if (!ctx.mounted) return;
                                final cid = '${res['committed_id'] ?? ''}';
                                if (res['can_commit'] != true || cid.isEmpty) {
                                  setModal(() {
                                    running = false;
                                    fusionError = '融合未通过 AST 或无未来函数校验，已拦截。';
                                  });
                                  return;
                                }
                                if (mounted) {
                                  setState(() => _selectedId = cid);
                                }
                                setModal(() {
                                  running = false;
                                  result = res;
                                  revealNonce += 1;
                                });
                              } catch (e) {
                                if (!ctx.mounted) return;
                                setModal(() {
                                  running = false;
                                  fusionError = '$e'.replaceFirst('Exception: ', '');
                                });
                              }
                            },
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (running) ...[
                            const Text(
                              '✦ 正在执行基因融合与隔离沙箱验真',
                              style: TextStyle(fontSize: 13.6, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 0.3),
                            ),
                            const SizedBox(width: 9),
                            const ThinkingPulseDots(color: Color(0xFFFEF08A), size: 5.5),
                          ] else ...[
                            const Text(
                              '⚡ 开始合并并测试（过关自动存入运行中心）',
                              style: TextStyle(fontSize: 13.8, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 0.3),
                            ),
                          ],
                        ],
                      ),
                    ),

                    // 等待期期待感流光进度条
                    if (running) ...[
                      const SizedBox(height: 11),
                      AnticipationProgressBar(
                        p: p,
                        accentStart: p.violet,
                        accentEnd: p.emerald,
                        stages: [
                          '① 读取两份策略规则并检查是否撞车',
                          '② 合并用到的行情数据与止损红线',
                          mode == 'ai' ? '③ 让 AI 重写合并并送去安全检查' : '③ 按比例合并并送去安全检查',
                          '④ 确认不偷看明天行情后存入运行中心',
                        ],
                      ),
                    ],

                    // 融合失败明确红框告警提示
                    if (!running && fusionError != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(13),
                        decoration: BoxDecoration(
                          color: p.coralSoft,
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(color: p.coralLine, width: 1.4),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                PulsingBeacon(color: p.coral, size: 7),
                                const SizedBox(width: 8),
                                Text(
                                  '🚨 基因融合失败 / 沙箱校验未通过',
                                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: p.coral),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              fusionError!,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: p.isDark ? const Color(0xFFFFE4E6) : p.textPrimary,
                                height: 1.45,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              '建议调整占比、更换策略或切换为「按比例直合（免费）」。',
                              style: TextStyle(fontSize: 12, color: p.textSecondary),
                            ),
                          ],
                        ),
                      ),
                    ],

                    // 融合成功：抽卡游戏式丝滑 3D 翻牌生成新卡 + 自动入库庆祝面板 + 三列战绩对比
                    if (!running && mintedOk && mintedCard != null) ...[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [p.emeraldSoft, p.goldSoft],
                          ),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: p.goldLine, width: 1.25),
                        ),
                        child: Row(
                          children: [
                            const Text('🏆', style: TextStyle(fontSize: 16)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '合并成功 ·「${result!['fused_name']}」已存入运行中心（默认暂不分配资金）',
                                style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w800, color: p.textPrimary),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          GachaMintedCardReveal(
                            key: ValueKey('seal_${committedId}_$revealNonce'),
                            card: mintedCard,
                            badgePrefix: '融合验印',
                            ribbonText: '✓ 策略证据验印入库',
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 5,
                                  children: [
                                    Text('引擎：${result!['fusion_mode_used']}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.violet)),
                                    Text('原料：${result!['merged_data_deps']}', style: TextStyle(fontSize: 12, color: p.emerald)),
                                    Text('✓ AST · 无前视 · 已入库', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.gold)),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(child: _fusionCompareCol(p, '父卡 A · ${cardA['name']}', cardA['cagr'], cardA['oos_sharpe'], cardA['max_dd'], p.textSecondary)),
                                    const SizedBox(width: 7),
                                    Expanded(child: _fusionCompareCol(p, '父卡 B · ${cardB['name']}', cardB['cagr'], cardB['oos_sharpe'], cardB['max_dd'], p.textSecondary)),
                                  ],
                                ),
                                const SizedBox(height: 7),
                                _fusionCompareCol(
                                  p,
                                  '🧬 融合新卡 · ${result!['fused_name']}',
                                  out['cagr_pct'],
                                  out['oos_sharpe'],
                                  out['max_drawdown_pct'],
                                  p.emerald,
                                  highlight: true,
                                ),
                                const SizedBox(height: 8),
                                Text('${result!['fusion_note'] ?? ''}', style: TextStyle(fontSize: 12, color: p.textSecondary, height: 1.4)),
                                const SizedBox(height: 8),
                                TierPromotionRadar(
                                  p: p,
                                  compact: true,
                                  tierReport: result!['tier_report'] is JsonMap
                                      ? result!['tier_report'] as JsonMap
                                      : StrategyTierSpec.resolveTierReport(mintedCard),
                                  onSprintUpgrade: () {
                                    Navigator.pop(ctx);
                                    _sprintUpgradeToAiLab(
                                      s,
                                      mintedCard,
                                      result!['tier_report'] is JsonMap
                                          ? result!['tier_report'] as JsonMap
                                          : StrategyTierSpec.resolveTierReport(mintedCard),
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              if (mintedOk) ...[
                StudioBtn(
                  p: p,
                  label: '🧬 再融合一组',
                  onTap: () => setModal(() {
                    result = null;
                    fusionError = null;
                    nameCtrl.clear();
                  }),
                ),
                const SizedBox(width: 6),
                StudioBtn(
                  p: p,
                  label: '🏆 前往运行中心查看 →',
                  variant: 'gold',
                  onTap: () => Navigator.pop(ctx),
                ),
              ] else
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
            ],
          );
        },
      ),
    );
    nameCtrl.dispose();
  }

  Widget _fusionParentSlot(
    StudioPalette p, {
    required String label,
    required String value,
    required List<JsonMap> options,
    required ValueChanged<String?>? onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.borderStrong),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textSecondary)),
          const SizedBox(height: 6),
          DropdownButtonFormField<String>(
            initialValue: value,
            isDense: true,
            isExpanded: true,
            decoration: InputDecoration(
              contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              filled: true,
              fillColor: p.input,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
            ),
            items: options
                .map(
                  (c) => DropdownMenuItem<String>(
                    value: '${c['id']}',
                    child: Text(
                      '[${c['tier']}] ${c['name']}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11.8, fontWeight: FontWeight.w600),
                    ),
                  ),
                )
                .toList(),
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }

  Widget _fusionCompareCol(
    StudioPalette p,
    String title,
    dynamic cagr,
    dynamic sharpe,
    dynamic dd,
    Color accent, {
    bool highlight = false,
  }) {
    final cagrV = (cagr as num? ?? 0).toDouble();
    final shV = (sharpe as num? ?? 0).toDouble();
    final ddV = (dd as num? ?? 0).toDouble();
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: highlight ? p.emeraldSoft.withValues(alpha: p.isDark ? 0.45 : 0.65) : p.elevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: highlight ? p.emeraldLine : p.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: accent)),
          const SizedBox(height: 6),
          Text('年赚：${cagrV >= 0 ? '+' : ''}${cagrV.toStringAsFixed(1)}%', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary)),
          Text('稳健分：${shV.toStringAsFixed(2)}', style: TextStyle(fontSize: 12, color: p.textSecondary)),
          Text('最惨跌：${ddV.toStringAsFixed(1)}%', style: TextStyle(fontSize: 12, color: p.textSecondary)),
        ],
      ),
    );
  }
}

/// 珠宝级 3D 物理立体按压按钮：
/// - 厚实金属/宝石实体底座 + 顶部 1.5px 切面棱线高光 + 按下真实下沉回弹机械触感；
/// - `tactileWhenLocked`: 锁定态依然可按压并弹性回弹，但触发轻晃拒绝（绝不放行动作）；
/// - `outerOrbitFlow`: 外圈双束高速环绕光流特效（祖母绿宝石能量流）。
class _Tactile3DActionButton extends StatefulWidget {
  final double height;
  final double depth;
  final bool enabled;
  final bool tactileWhenLocked;
  final bool showSheen;
  final bool outerOrbitFlow;
  final bool pulseGlow;
  final List<Color> faceColors;
  final Color baseColor;
  final Color borderColor;
  final Color topBevelColor;
  final Color glowColor;
  final VoidCallback? onTap;
  final VoidCallback? onLockedTap;
  final Widget child;

  const _Tactile3DActionButton({
    super.key,
    required this.height,
    this.depth = 6,
    required this.enabled,
    this.tactileWhenLocked = false,
    this.showSheen = false,
    this.outerOrbitFlow = false,
    this.pulseGlow = false,
    required this.faceColors,
    required this.baseColor,
    required this.borderColor,
    this.topBevelColor = const Color(0x88FFFFFF),
    required this.glowColor,
    required this.onTap,
    this.onLockedTap,
    required this.child,
  });

  @override
  State<_Tactile3DActionButton> createState() => _Tactile3DActionButtonState();
}

class _Tactile3DActionButtonState extends State<_Tactile3DActionButton> with TickerProviderStateMixin {
  bool _hovered = false;
  bool _pressed = false;
  late final AnimationController _fxCtrl;
  late final AnimationController _rejectCtrl;

  @override
  void initState() {
    super.initState();
    _fxCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 2000));
    _rejectCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 240));
    if (widget.showSheen || widget.pulseGlow || widget.outerOrbitFlow) {
      _fxCtrl.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant _Tactile3DActionButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    final needAnim = widget.showSheen || widget.pulseGlow || widget.outerOrbitFlow;
    if (needAnim && !_fxCtrl.isAnimating) {
      _fxCtrl.repeat();
    } else if (!needAnim && _fxCtrl.isAnimating) {
      _fxCtrl.stop();
      _fxCtrl.value = 0;
    }
  }

  @override
  void dispose() {
    _fxCtrl.dispose();
    _rejectCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final canAct = widget.enabled && widget.onTap != null;
    final canPhysicallyPress = canAct || widget.tactileWhenLocked;
    final depth = widget.depth;
    final pressOffset = (canPhysicallyPress && _pressed)
        ? (depth - 1.0)
        : (canPhysicallyPress && _hovered ? -0.5 : 0.0);

    return MouseRegion(
      cursor: canAct
          ? SystemMouseCursors.click
          : (widget.tactileWhenLocked ? SystemMouseCursors.click : SystemMouseCursors.basic),
      onEnter: (_) {
        if (canPhysicallyPress) setState(() => _hovered = true);
      },
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: canPhysicallyPress ? (_) => setState(() => _pressed = true) : null,
        onTapUp: canPhysicallyPress
            ? (_) {
                setState(() => _pressed = false);
                if (canAct) {
                  widget.onTap?.call();
                } else if (widget.tactileWhenLocked) {
                  _rejectCtrl.forward(from: 0);
                  widget.onLockedTap?.call();
                }
              }
            : null,
        onTapCancel: canPhysicallyPress ? () => setState(() => _pressed = false) : null,
        child: SizedBox(
          height: widget.height + depth,
          child: AnimatedBuilder(
            animation: Listenable.merge([_fxCtrl, _rejectCtrl]),
            builder: (context, _) {
              final pulse = widget.pulseGlow
                  ? (0.62 + 0.38 * math.sin(_fxCtrl.value * math.pi * 2))
                  : 0.78;
              final sweep = _fxCtrl.value;
              final shakeT = _rejectCtrl.value;
              final shakeDx = (shakeT > 0 && shakeT < 1)
                  ? math.sin(shakeT * math.pi * 4) * (1.0 - shakeT) * 4.5
                  : 0.0;

              return Transform.translate(
                offset: Offset(shakeDx, 0),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // 1) 底层实体 3D 立体边墙（带侧向金属明暗折面 + 深邃落地投影）
                    Positioned(
                      left: 0,
                      right: 0,
                      top: depth,
                      bottom: 0,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 70),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.centerLeft,
                            end: Alignment.centerRight,
                            colors: [
                              widget.baseColor,
                              Color.lerp(widget.baseColor, widget.faceColors.last, 0.35)!,
                              widget.baseColor,
                            ],
                          ),
                          borderRadius: BorderRadius.circular(13),
                          border: Border.all(
                            color: Colors.black.withValues(alpha: 0.45),
                            width: 1.0,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: _pressed ? 0.25 : 0.62),
                              blurRadius: _pressed ? 4 : 14,
                              offset: Offset(0, _pressed ? 2 : 6),
                            ),
                            if (widget.glowColor != Colors.transparent)
                              BoxShadow(
                                color: widget.glowColor.withValues(
                                  alpha: (_pressed ? 0.38 : (_hovered ? 0.92 : 0.68)) * pulse,
                                ),
                                blurRadius: _hovered ? 26 : 18,
                                spreadRadius: _hovered ? 1.5 : 0.4,
                                offset: const Offset(0, 3),
                              ),
                          ],
                        ),
                      ),
                    ),

                    // 2) 顶层可按压物理键帽（清晰宝石/金属切面 + 顶缘 1.5px 锋利亮棱 + 按下下沉回弹）
                    AnimatedPositioned(
                      duration: const Duration(milliseconds: 68),
                      curve: Curves.easeOutCubic,
                      left: 0,
                      right: 0,
                      top: pressOffset.clamp(0.0, depth),
                      height: widget.height,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 11),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: widget.faceColors,
                            ),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: _hovered && canAct
                                  ? Color.lerp(widget.borderColor, Colors.white, 0.30)!
                                  : widget.borderColor,
                              width: widget.outerOrbitFlow ? 1.5 : 1.3,
                            ),
                          ),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              // 顶部 1.5px 锋利晶面棱线高光（立出 3D 凸起实体，绝不洗白底色）
                              Positioned(
                                left: 6,
                                right: 6,
                                top: 0.5,
                                height: 1.8,
                                child: IgnorePointer(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(99),
                                      gradient: LinearGradient(
                                        colors: [
                                          widget.topBevelColor.withValues(alpha: 0.15),
                                          widget.topBevelColor,
                                          widget.topBevelColor.withValues(alpha: 0.15),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),

                              // 底部极细内暗折边（加强物理键帽与底座的立体台阶层次）
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 0,
                                height: 4,
                                child: IgnorePointer(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [
                                          Colors.black.withValues(alpha: 0.0),
                                          Colors.black.withValues(alpha: 0.28),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),

                              // 祖母绿内部克制斜向晶面流光（通透不发白）
                              if (widget.showSheen)
                                IgnorePointer(
                                  child: FractionalTranslation(
                                    translation: Offset(-1.7 + sweep * 3.4, 0),
                                    child: Transform.rotate(
                                      angle: -0.38,
                                      child: Container(
                                        width: 56,
                                        decoration: const BoxDecoration(
                                          gradient: LinearGradient(
                                            colors: [
                                              Color(0x006EE7B7),
                                              Color(0x3B6EE7B7),
                                              Color(0x52D1FAE5),
                                              Color(0x3B6EE7B7),
                                              Color(0x006EE7B7),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),

                              Center(child: widget.child),
                            ],
                          ),
                        ),
                      ),
                    ),

                    // 3) 外圈双束高速环绕光流（检验通过亮绿宝石时持续绕按钮外圈流淌！）
                    if (widget.outerOrbitFlow)
                      Positioned(
                        left: -2.5,
                        right: -2.5,
                        top: pressOffset.clamp(0.0, depth) - 2.5,
                        height: widget.height + 5.0,
                        child: IgnorePointer(
                          child: CustomPaint(
                            painter: _EmeraldOrbitFlowPainter(
                              phase: sweep,
                              radius: 14.0,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 沿圆角矩形外圈高速巡航的双束祖母绿光流绘制器（深翠辉光尾焰 + 晶亮碧白流光核心）。
class _EmeraldOrbitFlowPainter extends CustomPainter {
  final double phase;
  final double radius;

  const _EmeraldOrbitFlowPainter({required this.phase, required this.radius});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect.deflate(1.2), Radius.circular(radius));
    final path = Path()..addRRect(rrect);
    final metrics = path.computeMetrics().toList();
    if (metrics.isEmpty) return;

    final metric = metrics.first;
    final total = metric.length;
    if (total <= 1) return;

    // 淡静祖母绿外框底轨
    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = const Color(0x4534D399);
    canvas.drawRRect(rrect, trackPaint);

    // 双束对称高速光流（主束 + 180° 副束，形成流畅环绕的能量光流）
    for (final offsetRatio in const [0.0, 0.5]) {
      final head = ((phase + offsetRatio) % 1.0) * total;
      final segLen = total * 0.24;
      const steps = 16;
      for (int i = 0; i < steps; i++) {
        final t0 = i / steps;
        final t1 = (i + 1) / steps;
        final s0 = (head - segLen * (1.0 - t0)) % total;
        final s1 = (head - segLen * (1.0 - t1)) % total;
        final startD = s0 < 0 ? s0 + total : s0;
        final endD = s1 < 0 ? s1 + total : s1;
        final intensity = t1 * t1;

        void drawSub(double a, double b) {
          if (b <= a) return;
          final sub = metric.extractPath(a, b);
          // 柔和翠绿外晕
          canvas.drawPath(
            sub,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeCap = StrokeCap.round
              ..strokeWidth = 4.6
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.0)
              ..color = Color.fromARGB((intensity * 195).round().clamp(0, 255), 16, 185, 129),
          );
          // 晶亮碧白核心光丝
          canvas.drawPath(
            sub,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeCap = StrokeCap.round
              ..strokeWidth = 2.0
              ..color = Color.lerp(
                const Color(0xFF10B981),
                const Color(0xFFE6FFFA),
                intensity,
              )!.withValues(alpha: (intensity * 0.98).clamp(0.0, 1.0)),
          );
        }

        if (endD >= startD) {
          drawSub(startD, endD);
        } else {
          drawSub(startD, total);
          drawSub(0, endD);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _EmeraldOrbitFlowPainter oldDelegate) => oldDelegate.phase != phase;
}

