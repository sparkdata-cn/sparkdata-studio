import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../api.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import '../widgets/share_card_exporter.dart';
import '../widgets/studio_charts.dart';
import '../widgets/studio_fx.dart';

/// 4. 策略资产库（5:7 典藏策略卡陈列、启停配额控制、孵化追踪与双卡融合）：
/// - 顶部筛选与组合配额轻条（全部 / ✦ SSS 过闸 / 运行中 / 待启用 / 已归档 + 渐变配额条）
/// - 左栏 1.62fr：5:7 黄金竖版典藏卡牌 3 列网格（SSS 彩虹流光边框 + 鼠标 3D 倾角 ±5.5° + 虹彩箔/微粒星尘/高光斑；深浅双主题统一深色典藏卡面！）
/// - 右栏 0.90fr：选中策略档案 + 46px 高燃机械触感「▶ 启动 / ⏸ 暂停」扫光主控按钮 + 配额调节 + 基因档案 + 2×2 KPI + 分年收益柱状图 + 4 枚安全芯片
class StrategyLibraryPage extends StatefulWidget {
  final StudioStore store;
  final StudioPalette p;

  const StrategyLibraryPage({super.key, required this.store, required this.p});

  @override
  State<StrategyLibraryPage> createState() => _StrategyLibraryPageState();
}

class _StrategyLibraryPageState extends State<StrategyLibraryPage> {
  String _filter = 'ALL';
  String? _selectedId;
  bool _incubatingBusy = false;
  bool _hideBuiltinExamples = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final p = widget.p;
    final all = s.strategies;
    if (all.isEmpty) {
      return Center(
        child: StudioPanel(
          p: p,
          padding: const EdgeInsets.all(26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('✦ 策略资产库为空', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: p.textPrimary)),
              const SizedBox(height: 6),
              Text('可通过 AI 策略工坊铸造新卡、从社区配方库一键导入，或导入本地脱敏 .sdcard.json 文件', style: TextStyle(fontSize: 12.2, color: p.textSecondary)),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  StudioBtn(p: p, label: '＋ 前往 AI 策略工坊铸卡', variant: 'cta', onTap: () => s.selectNav(2)),
                  StudioBtn(p: p, label: '🌐 浏览社区配方库', variant: 'gold', onTap: () => s.selectNav(8)),
                  StudioBtn(p: p, label: '📥 导入 .sdcard 文件', onTap: () => _openImportDialog(context, p, s)),
                ],
              ),
            ],
          ),
        ),
      );
    }
    if (s.focusStrategyId != null && all.any((e) => '${e['id']}' == s.focusStrategyId)) {
      _selectedId = s.focusStrategyId;
      _filter = 'ALL';
      _hideBuiltinExamples = false;
      s.focusStrategyId = null;
    }

    final crownCnt = s.crownCount;
    final sssCnt = s.sssCount;
    final ssCnt = s.ssCount;
    final sCnt = s.sCount;
    final aCnt = s.aCount;
    final bCnt = s.bCount;
    final activeList = all.where((e) => e['status'] == 'ACTIVE').toList();
    final readyCnt = all.where((e) => e['status'] == 'READY').length;
    final pausedCnt = all.where((e) => e['status'] == 'PAUSED').length;
    final archCnt = all.where((e) => e['status'] == 'ARCHIVED' || '${e['tier']}' == 'ARCH').length;
    final totalQuota = activeList.fold<int>(0, (acc, e) => acc + ((e['quota'] as num?)?.toInt() ?? 0)).clamp(0, 100);

    final builtinCnt = all.where((e) => e['is_builtin_example'] == true).length;
    final visible = all.where((e) {
      if (_hideBuiltinExamples && e['is_builtin_example'] == true) return false;
      final isArchItem = e['status'] == 'ARCHIVED' || '${e['tier']}' == 'ARCH';
      final t = StrategyTierSpec.normalize('${e['tier'] ?? 'B'}');
      if (_filter == 'CROWN') return !isArchItem && t == 'SSS' && e['crown_verified'] == true;
      if (_filter == 'SSS') return !isArchItem && t == 'SSS';
      if (_filter == 'SS') return !isArchItem && t == 'SS';
      if (_filter == 'S') return !isArchItem && t == 'S';
      if (_filter == 'A') return !isArchItem && t == 'A';
      if (_filter == 'B') return !isArchItem && t == 'B';
      if (_filter == 'ACTIVE') return e['status'] == 'ACTIVE';
      if (_filter == 'READY') return e['status'] == 'READY';
      if (_filter == 'PAUSED') return e['status'] == 'PAUSED';
      if (_filter == 'ARCHIVED') return isArchItem;
      return true;
    }).toList();

    final selectedPool = visible.isNotEmpty ? visible : all;
    final selected = selectedPool.where((e) => '${e['id']}' == _selectedId).firstOrNull ?? selectedPool.first;
    _selectedId = '${selected['id']}';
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
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1400),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ==================== 顶部：🏆 6 阶典藏图鉴进度条 ====================
              _buildSixTierCodexBar(
                p,
                s,
                bCnt: bCnt,
                aCnt: aCnt,
                sCnt: sCnt,
                ssCnt: ssCnt,
                sssCnt: sssCnt,
                crownCnt: crownCnt,
              ),
              const SizedBox(height: 10),

              // ==================== 顶部筛选与组合配额轻条 ====================
              StudioPanel(
                p: p,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        _filterBtn(p, 'ALL', '全部 (${all.length})'),
                        _filterBtn(p, 'CROWN', '👑 王冠 ($crownCnt)', gold: true),
                        _filterBtn(p, 'SSS', '✦ SSS ($sssCnt)', gold: true),
                        _filterBtn(p, 'SS', '◆ SS ($ssCnt)', violet: true),
                        _filterBtn(p, 'S', '◈ S ($sCnt)', emerald: true),
                        _filterBtn(p, 'A', 'A 精良 ($aCnt)'),
                        _filterBtn(p, 'B', 'B 原坯 ($bCnt)'),
                        _filterBtn(p, 'ACTIVE', '运行中 (${activeList.length})'),
                        _filterBtn(p, 'READY', '待启用 ($readyCnt)'),
                        if (pausedCnt > 0) _filterBtn(p, 'PAUSED', '已暂停 ($pausedCnt)'),
                        _filterBtn(p, 'ARCHIVED', '已归档 ($archCnt)'),
                      ],
                    ),
                    Wrap(
                      spacing: 12,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        InkWell(
                          onTap: () => setState(() => _hideBuiltinExamples = !_hideBuiltinExamples),
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
                            decoration: BoxDecoration(
                              color: _hideBuiltinExamples ? p.brandAccentSoft : p.input,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: _hideBuiltinExamples ? p.brandAccentLine : p.borderStrong,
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
                                  builtinCnt > 0 ? '隐藏示例卡 ($builtinCnt)' : '隐藏示例卡',
                                  style: TextStyle(
                                    fontSize: 11.4,
                                    fontWeight: FontWeight.w700,
                                    color: _hideBuiltinExamples ? p.brandAccent : p.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        RichText(
                          text: TextSpan(
                            style: TextStyle(fontFamily: 'NotoSansSC', fontSize: 12, color: p.textSecondary),
                            children: [
                              const TextSpan(text: '启用中 '),
                              TextSpan(
                                text: '${activeList.length} 套',
                                style: TextStyle(fontWeight: FontWeight.w700, color: p.textPrimary),
                              ),
                            ],
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('已分配配额', style: TextStyle(fontSize: 12, color: p.textSecondary)),
                            const SizedBox(width: 7),
                            Container(
                              width: 92,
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
              ),
              const SizedBox(height: 12),

              // ==================== 主体双栏：左 5:7 竖版卡牌陈列馆 ｜ 右 档案与高燃启动控制台 ====================
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 左栏 1.62fr
                  Expanded(
                    flex: 162,
                    child: StudioPanel(
                      p: p,
                      padding: const EdgeInsets.fromLTRB(15, 13, 15, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Wrap(
                                spacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text('策略卡牌藏馆', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                  MiniTag.tone(p, '${visible.length} 张 · 5:7 典藏全息卡', 'gold'),
                                ],
                              ),
                              Wrap(
                                spacing: 6,
                                runSpacing: 5,
                                children: [
                                  StudioBtn(
                                    p: p,
                                    label: _incubatingBusy ? '结算中…' : '🗓 盘后结算',
                                    variant: 'emerald',
                                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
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
                                    label: '🧬 双卡融合',
                                    variant: 'cta',
                                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                                    onTap: () => _openFusionDialog(context, p, s),
                                  ),
                                  StudioBtn(
                                    p: p,
                                    label: '📥 导入 .sdcard',
                                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                                    onTap: () => _openImportDialog(context, p, s),
                                  ),
                                  StudioBtn(
                                    p: p,
                                    label: '🌐 社区配方库 ↗',
                                    variant: 'gold',
                                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                                    onTap: () => s.selectNav(8),
                                  ),
                                ],
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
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
                                        ? '已隐藏官方示例配方 · 当前筛选下暂无自研策略卡'
                                        : '当前筛选条件下暂无匹配策略卡',
                                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.textPrimary),
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    children: [
                                      if (_hideBuiltinExamples)
                                        StudioBtn(
                                          p: p,
                                          label: '显示官方示例卡',
                                          onTap: () => setState(() => _hideBuiltinExamples = false),
                                        ),
                                      StudioBtn(
                                        p: p,
                                        label: '＋ 前往 AI 策略工坊铸造自研卡',
                                        variant: 'cta',
                                        onTap: () => s.selectNav(2),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            )
                          else
                            LayoutBuilder(
                              builder: (ctx, box) {
                                final cols = box.maxWidth < 540 ? 2 : 3;
                                return GridView.builder(
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  itemCount: visible.length,
                                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: cols,
                                    crossAxisSpacing: 15,
                                    mainAxisSpacing: 15,
                                    childAspectRatio: 5 / 7,
                                  ),
                                  itemBuilder: (context, idx) =>
                                      _buildPortraitCard(p, s, visible[idx], all.indexOf(visible[idx]) + 1),
                                );
                              },
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 13),

                  // 右栏 0.90fr：选中策略档案与大号「▶ 启动 / ⏸ 暂停」控制台
                  Expanded(
                    flex: 90,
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
                          // 档案顶头（纵向流式 Wrap，彻底杜绝长过闸标签将策略标题挤成「一行一字竖排」）
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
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
                                    MiniTag.tone(p, '官方示例配方', 'amber'),
                                  MiniTag.tone(
                                    p,
                                    selIsRunning ? '运行中' : (selIsArch ? '已归档' : '${selected['status_label'] ?? '待启动'}'),
                                    selIsRunning ? 'green' : 'amber',
                                  ),
                                  if ('${selected['origin_tag'] ?? ''}'.isNotEmpty)
                                    MiniTag.tone(p, '${selected['origin_tag']}', 'violet'),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                '${selected['name']}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: p.textPrimary, height: 1.28),
                              ),
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  MiniTag.tone(
                                    p,
                                    '${selected['gates_label'] ?? '待完成真实回测过闸'}',
                                    'cyan',
                                  ),
                                  if (selected['bar_count'] != null)
                                    MiniTag.tone(p, '样本 ${selected['bar_count']} 根', 'muted'),
                                  if (selected['server_trial_count'] != null)
                                    MiniTag.tone(p, '试验 #${selected['server_trial_count']}', 'muted'),
                                ],
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),

                          // ★ 46px 高燃机械触感「▶ 启动 / ⏸ 暂停」扫光主控制台 ★
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: p.elevated,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: p.borderSubtle),
                            ),
                            child: Column(
                              children: [
                                SheenHeroButton(
                                  height: 46,
                                  enabled: !selIsArch,
                                  showSheen: !selIsRunning && !selIsArch,
                                  gradientColors: selIsArch
                                      ? [p.hover, p.hover]
                                      : selIsRunning
                                          ? (p.isDark
                                              ? const [Color(0xFF272730), Color(0xFF1C1C24)]
                                              : const [Color(0xFFF7F5EE), Color(0xFFEFECE3)])
                                          : const [Color(0xFF10B981), Color(0xFF059669), Color(0xFF0D9488)],
                                  borderColor: selIsArch
                                      ? p.borderSubtle
                                      : selIsRunning
                                          ? p.amberLine
                                          : const Color(0xA834D399),
                                  shadowColor: selIsArch
                                      ? Colors.transparent
                                      : selIsRunning
                                          ? p.amber.withValues(alpha: 0.25)
                                          : const Color(0x8810B981),
                                  onTap: selIsArch
                                      ? null
                                      : () => _confirmStrategyAction(
                                            context,
                                            p,
                                            title: selIsRunning ? '确认暂停运行该策略？' : '确认启动该策略？',
                                            body: selIsRunning
                                                ? '暂停「${selected['name']}」后，系统将停止生成后续调仓信号并释放当前 ${selected['quota'] ?? 0}% 目标配额；暂停后方可执行归档或删除。'
                                                : '启动「${selected['name']}」将按目标配额 ${((selected['quota'] as num?)?.toInt() ?? 0) > 0 ? selected['quota'] : 15}% 参与风控仲裁并运行于本机影子盘仿真环境（严守实盘物理隔离，绝不触发实盘下单）。',
                                            confirmLabel: selIsRunning ? '确认暂停' : '确认启动',
                                            danger: false,
                                            onConfirm: () => s.toggleStrategy('${selected['id']}'),
                                          ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        selIsArch ? '已归档不可启动' : (selIsRunning ? '⏸  暂停' : '▶  启动'),
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 1.0,
                                          color: selIsArch
                                              ? p.textMuted
                                              : selIsRunning
                                                  ? (p.isDark ? const Color(0xFFFDE68A) : p.gold)
                                                  : (p.isDark ? const Color(0xFF022016) : Colors.white),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 10),
                                // ★ 卡牌生命周期管理行：归档 + 删除（运行中强制禁止；全部二次确认） ★
                                Row(
                                  children: [
                                    Expanded(
                                      child: Tooltip(
                                        message: selIsRunning
                                            ? '运行中的策略不允许归档，请先暂停'
                                            : (selIsArch ? '该策略已处于归档状态' : '归档后不可再启动，保留历史基因供查阅'),
                                        child: Opacity(
                                          opacity: (selIsRunning || selIsArch) ? 0.44 : 1.0,
                                          child: StudioBtn(
                                            p: p,
                                            label: selIsArch ? '📦 已归档' : '📦 归档',
                                            variant: (selIsRunning || selIsArch) ? 'default' : 'gold',
                                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                            onTap: (selIsRunning || selIsArch)
                                                ? null
                                                : () => _confirmStrategyAction(
                                                      context,
                                                      p,
                                                      title: '确认归档策略卡？',
                                                      body: '将「${selected['name']}」移入「已归档」后，配额将自动清零且此后永久不可执行「启动」（历史源码与 Prompt 基因仍保留供查阅和复用）。',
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
                                        message: selIsRunning ? '运行中的策略不允许删除，请先暂停' : '永久从本机策略资产库移除该策略卡',
                                        child: Opacity(
                                          opacity: selIsRunning ? 0.44 : 1.0,
                                          child: StudioBtn(
                                            p: p,
                                            label: '🗑 删除',
                                            variant: selIsRunning ? 'default' : 'coral',
                                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                            onTap: selIsRunning
                                                ? null
                                                : () => _confirmStrategyAction(
                                                      context,
                                                      p,
                                                      title: '确认永久删除策略卡？',
                                                      body: '确定要永久删除「${selected['name']}」吗？删除后将从本机 SQLite 策略资产库彻底移除且无法恢复。',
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
                                          ? '🔒 运行中的策略禁止归档和删除，请先点击上方「暂停」'
                                          : '📦 已归档策略不可再次启动，如需清理可执行「删除」',
                                      style: TextStyle(fontSize: 10.6, color: p.textMuted),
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
                                        StudioBtn(
                                          p: p,
                                          label: '🧬 复用基因',
                                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                                          onTap: () => _jumpCardToAiLab(
                                            s,
                                            selected,
                                            hint: '基于「${selected['name']}」(${selected['prompt_dna'] ?? 'SparkData 策略基因'}) 继续优化波动率与回撤控制',
                                          ),
                                        ),
                                        Tooltip(
                                          message: exportEval.allowed
                                              ? '导出量化研究配方与证据卡 (PNG) 或 .sdcard.json'
                                              : exportEval.reason,
                                          child: StudioBtn(
                                            p: p,
                                            label: exportEval.allowed ? '📤 研究证据卡' : '🔒 研究证据卡',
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
                                          label: '📄 .sdcard',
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
                                            Text('配额', style: TextStyle(fontSize: 11.4, color: p.textSecondary)),
                                            const SizedBox(width: 5),
                                            _stepBtn(p, '−', () {
                                              if (selIsArch) {
                                                s.showToast('归档状态不可调整配额，请先恢复待启动');
                                                return;
                                              }
                                              final cur = (selected['quota'] as num?)?.toInt() ?? 0;
                                              s.updateStrategyQuota('${selected['id']}', math.max(0, cur - 5));
                                            }),
                                            Container(
                                              width: 42,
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
                                                style: TextStyle(fontSize: 11.6, fontWeight: FontWeight.w800, color: p.textPrimary, fontFeatures: const [FontFeature.tabularFigures()]),
                                              ),
                                            ),
                                            _stepBtn(p, '+', () {
                                              if (selIsArch) {
                                                s.showToast('归档状态不可调整配额，请先恢复待启动');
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

                          // 封存基因档案
                          Container(
                            padding: const EdgeInsets.all(11),
                            decoration: BoxDecoration(
                              color: p.elevated,
                              borderRadius: BorderRadius.circular(11),
                              border: Border.all(color: p.borderSubtle),
                            ),
                            child: Column(
                              children: [
                                _geneRow(p, '封存 Prompt 基因', '${selected['prompt_dna'] ?? 'SparkData 策略基因'}', p.violet),
                                const SizedBox(height: 6),
                                _geneRow(p, 'AI 模型编排指纹', '${selected['models'] ?? 'DeepSeek-R1 × Gemini × Qwen'}', p.textPrimary),
                                const SizedBox(height: 6),
                                _geneRow(p, '绑定数据原料', '${selected['data_deps'] ?? 'SparkData (基础行情)'}', p.emerald),
                                const SizedBox(height: 6),
                                _geneRow(p, '适用场景', '${selected['market_scope'] ?? selected['market_fit'] ?? '多市场通用 · ETF主仓'}', p.textPrimary),
                              ],
                            ),
                          ),
                          const SizedBox(height: 9),

                          // ★ 🏆 6 阶稀有度晋升雷达 + 一键冲刺升阶闭环 ★
                          if (!selIsArch) ...[
                            TierPromotionRadar(
                              p: p,
                              tierReport: selTierReport,
                              isCrown: selIsCrown,
                              onSprintUpgrade: () => _sprintUpgradeToAiLab(s, selected, selTierReport),
                            ),
                            const SizedBox(height: 9),
                          ],

                          // 紧凑 30 日真实盘后孵化追踪条（~62px，保持右栏视觉平衡）
                          _buildIncubationStrip(p, s, selected, selIsRunning, selIsCrown, selProven30d),
                          const SizedBox(height: 9),

                          // 4 核心指标 2×2（缺失字段诚实显示 --，绝不回填演示假数字）
                          Row(
                            children: [
                              Expanded(
                                child: _dkBox(
                                  p,
                                  '年化收益',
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
                                  '样本外 OOS 夏普',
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
                                  '历史最大回撤',
                                  selected['max_dd'] is num ? '${(selected['max_dd'] as num).toStringAsFixed(1)}%' : '--',
                                  selected['max_dd'] is num ? dnCol : p.textMuted,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _dkBox(
                                  p,
                                  '组合相关性 / 参数',
                                  '${selected['corr'] is num ? (selected['corr'] as num).toStringAsFixed(2) : '--'} · ${selected['params'] ?? selected['params_count'] ?? '--'}参',
                                  p.textPrimary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 11),

                          // 分年收益体检柱图（2021–2026）
                          _buildAnnualBars(p, selected, upCol, dnCol),
                          const SizedBox(height: 11),

                          // 4 枚绿色安全芯片 2×2
                          GridView.count(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            crossAxisCount: 2,
                            crossAxisSpacing: 6,
                            mainAxisSpacing: 6,
                            childAspectRatio: 4.5,
                            children: const [
                              '✓ AST 代码沙箱通过',
                              '✓ 零未来函数校验',
                              '✓ 仅影子盘 · 零实盘越权',
                              '✓ 自由参数 ≤ 5 防过拟合',
                            ]
                                .map(
                                  (tx) => Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 9),
                                    alignment: Alignment.centerLeft,
                                    decoration: BoxDecoration(
                                      color: p.emeraldSoft,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: p.emeraldLine),
                                    ),
                                    child: Text(
                                      tx,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w600, color: p.isDark ? const Color(0xFFA7F3D0) : p.emerald),
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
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

  /// 顶部紧凑精致的「🏆 6 阶典藏图鉴进度条」（已解锁高亮计张数，未解锁暗金镂空待点亮）。
  Widget _buildSixTierCodexBar(
    StudioPalette p,
    StudioStore s, {
    required int bCnt,
    required int aCnt,
    required int sCnt,
    required int ssCnt,
    required int sssCnt,
    required int crownCnt,
  }) {
    final slots = <({String key, String tier, bool crown, String label, int count, Color accent})>[
      (key: 'B', tier: 'B', crown: false, label: 'B 原坯', count: bCnt, accent: StrategyTierSpec.accentColor(p, 'B')),
      (key: 'A', tier: 'A', crown: false, label: 'A 精良', count: aCnt, accent: StrategyTierSpec.accentColor(p, 'A')),
      (key: 'S', tier: 'S', crown: false, label: '◈ S 稀有', count: sCnt, accent: StrategyTierSpec.accentColor(p, 'S')),
      (key: 'SS', tier: 'SS', crown: false, label: '◆ SS 史诗', count: ssCnt, accent: StrategyTierSpec.accentColor(p, 'SS')),
      (key: 'SSS', tier: 'SSS', crown: false, label: '✦ SSS 传说', count: sssCnt, accent: StrategyTierSpec.accentColor(p, 'SSS')),
      (key: 'CROWN', tier: 'SSS', crown: true, label: '👑 王冠 SSS', count: crownCnt, accent: StrategyTierSpec.accentColor(p, 'SSS', isCrown: true)),
    ];
    final litStages = slots.where((sl) => sl.count > 0).length;

    return StudioPanel(
      p: p,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 4,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('🏆 6 阶典藏图鉴进度', style: TextStyle(fontSize: 12.6, fontWeight: FontWeight.w800, color: p.textPrimary)),
                  MiniTag.tone(p, '已点亮 $litStages / 6 阶', litStages >= 5 ? 'gold' : (litStages >= 3 ? 'violet' : 'cyan')),
                ],
              ),
              Text(
                '点击已点亮阶位筛选馆藏 · 悬停未解锁槽位查看晋升门槛',
                style: TextStyle(fontSize: 10.8, color: p.textMuted),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: List.generate(slots.length, (i) {
              final sl = slots[i];
              final unlocked = sl.count > 0;
              final activeFilter = _filter == sl.key;
              return Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: i == slots.length - 1 ? 0 : 7),
                  child: Tooltip(
                    message: unlocked
                        ? '${sl.label}：已收藏 ${sl.count} 张（点击筛选）\n${StrategyTierSpec.unlockTooltip(sl.tier, isCrown: sl.crown)}'
                        : '🔒 待点亮 · ${StrategyTierSpec.unlockTooltip(sl.tier, isCrown: sl.crown)}',
                    child: InkWell(
                      onTap: () {
                        if (unlocked) {
                          setState(() => _filter = _filter == sl.key ? 'ALL' : sl.key);
                        } else if (sl.crown) {
                          s.showToast('👑 王冠 SSS 需将 SSS 传说卡启动运行满 30 个真实收盘交易日且孵化回撤受控后自动加冕');
                        } else {
                          s.selectNav(2);
                          s.showToast('前往 AI 策略工坊铸造并按证据强度点亮「${sl.label}」典藏图鉴');
                        }
                      },
                      borderRadius: BorderRadius.circular(9),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6.5),
                        decoration: BoxDecoration(
                          gradient: unlocked
                              ? LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    sl.accent.withValues(alpha: p.isDark ? 0.22 : 0.14),
                                    p.elevated,
                                  ],
                                )
                              : null,
                          color: unlocked ? null : p.input.withValues(alpha: p.isDark ? 0.50 : 0.72),
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(
                            color: activeFilter
                                ? sl.accent
                                : (unlocked
                                    ? sl.accent.withValues(alpha: 0.55)
                                    : p.goldLine.withValues(alpha: p.isDark ? 0.24 : 0.34)),
                            width: activeFilter ? 1.6 : 1.0,
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(
                              child: Text(
                                sl.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.2,
                                  fontWeight: unlocked ? FontWeight.w800 : FontWeight.w600,
                                  color: unlocked ? (p.isDark ? Colors.white : p.textPrimary) : p.textMuted,
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: unlocked
                                    ? sl.accent.withValues(alpha: p.isDark ? 0.28 : 0.18)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(99),
                                border: unlocked
                                    ? null
                                    : Border.all(color: p.goldLine.withValues(alpha: 0.28)),
                              ),
                              child: Text(
                                unlocked ? '×${sl.count}' : '待点亮',
                                style: TextStyle(
                                  fontSize: 9.8,
                                  fontWeight: FontWeight.w800,
                                  color: unlocked ? sl.accent : p.textMuted,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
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
    );
  }

  void _jumpCardToAiLab(StudioStore s, JsonMap card, {required String hint}) {
    final reqMods = (card['required_modules'] as List?)?.map((e) => '$e').where((e) => e.isNotEmpty).toList();
    final sym = '${card['symbol'] ?? ''}'.trim();
    final srcCode = '${card['code'] ?? ''}'.trim();
    s.jumpToLab(
      symbol: sym.isNotEmpty ? sym : null,
      dataModules: reqMods,
      strategyName: '${card['name'] ?? ''}_升阶版',
      code: srcCode.isNotEmpty ? srcCode : null,
      hint: hint,
      mode: 'ai',
    );
    s.showToast('✓ 已携「${card['name']}」源码与数据原料进入 AI 策略工坊定向优化');
  }

  void _sprintUpgradeToAiLab(StudioStore s, JsonMap card, JsonMap tierReport) {
    final nextTier = '${tierReport['next_tier'] ?? ''}'.trim();
    if (nextTier == '👑 王冠 SSS') {
      s.showToast('该 SSS 传说卡已达回测定级上限！请点击上方「▶ 启动」运行满 30 个真实收盘交易日加冕王冠 SSS');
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
      selected: selected,
      onTap: () => setState(() => _selectedId = '${item['id']}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // 顶行：6 阶稀有度徽章（+ 官方示例配方角标 / 30日实证勋章） + 右侧运行呼吸闪烁灯
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Wrap(
                  spacing: 4,
                  runSpacing: 3,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _cardCrest(isArch ? 'ARCH' : normTier, isCrown: isCrown, proven30d: proven30d),
                    if (isBuiltinExample)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.8),
                        decoration: BoxDecoration(
                          color: const Color(0x33F59E0B),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(color: const Color(0x88FBBF24)),
                        ),
                        child: const Text(
                          '官方示例配方',
                          style: TextStyle(fontSize: 8.8, fontWeight: FontWeight.w800, color: Color(0xFFFDE68A)),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isRunning)
                    const PulsingBeacon(color: StrategyCardTheme.emeraldBright, size: 7)
                  else
                    StudioDot(color: isReady ? StrategyCardTheme.amberBright : StrategyCardTheme.textMuted, size: 6),
                  const SizedBox(width: 5),
                  Text(
                    isRunning ? '运行中' : (isReady ? '待启动' : '${item['status_label'] ?? (isArch ? '已归档' : '已暂停')}'),
                    style: TextStyle(
                      fontSize: 10.6,
                      fontWeight: FontWeight.w700,
                      color: isRunning
                          ? StrategyCardTheme.emeraldBright
                          : (isReady ? StrategyCardTheme.amberBright : StrategyCardTheme.textMuted),
                    ),
                  ),
                ],
              ),
            ],
          ),

          // 中央 5:7 黄金比例曲线画框窗（恒定深色典藏质感）
          Expanded(
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 8),
              padding: const EdgeInsets.fromLTRB(8, 7, 8, 4),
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
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: frameBorderCol),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: isSss
                                ? const Color(0x29EAB308)
                                : (isSs ? const Color(0x26A855F7) : const Color(0x14FFFFFF)),
                            borderRadius: BorderRadius.circular(99),
                            border: isSss
                                ? Border.all(color: const Color(0x55EAB308))
                                : (isSs ? Border.all(color: const Color(0x52A855F7)) : null),
                          ),
                          child: Text(
                            '${item['gates_label'] ?? '待回测过闸'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w600,
                              color: isSss
                                  ? StrategyCardTheme.sssGold
                                  : (isSs ? const Color(0xFFD8B4FE) : StrategyCardTheme.textSecondary),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        item['cagr'] is num
                            ? '${((item['cagr'] as num) >= 0 ? '+' : '')}${(item['cagr'] as num).toStringAsFixed(1)}%'
                            : '--',
                        style: TextStyle(
                          fontSize: 11.2,
                          fontWeight: FontWeight.w800,
                          color: sparkCol,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Expanded(child: MiniSparkline(points: rawSpark, color: sparkCol)),
                ],
              ),
            ),
          ),

          // 卡名与基因
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${item['name']}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.4,
                  fontWeight: FontWeight.w700,
                  color: isSss
                      ? StrategyCardTheme.sssTitle
                      : (isSs ? StrategyCardTheme.ssTitle : StrategyCardTheme.textPrimary),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${item['prompt_dna'] ?? 'SparkData 策略基因'} · ${item['params'] ?? item['params_count'] ?? 3}参',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.4,
                  color: isSss
                      ? const Color(0xC7FEF08A)
                      : (isSs ? const Color(0xCCA5F3FC) : StrategyCardTheme.textSecondary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // 竖卡 2×2 清晰属性格
          Row(
            children: [
              Expanded(child: _cardStatCell('OOS 夏普', item['oos_sharpe'] is num ? (item['oos_sharpe'] as num).toStringAsFixed(2) : '--', isSss, isSs: isSs)),
              const SizedBox(width: 6),
              Expanded(child: _cardStatCell('最大回撤', item['max_dd'] is num ? '${(item['max_dd'] as num).toStringAsFixed(1)}%' : '--', isSss, isSs: isSs)),
            ],
          ),
          const SizedBox(height: 8),

          // 底部编号与配额
          Container(
            padding: const EdgeInsets.only(top: 6),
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
                        ? 'NO.${serial.toString().padLeft(3, '0')} · ${isCrown ? '👑 30d+' : (proven30d ? '🏅 30d实证' : (incDays >= 10 ? '🛡 $incDays/30d' : '🌱 $incDays/30d'))}'
                        : 'NO.${serial.toString().padLeft(3, '0')} · 配额 ${item['quota'] ?? 0}%',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.2,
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
                  '档案 ›',
                  style: TextStyle(
                    fontSize: 10.4,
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
        child: const Text('已归档', style: TextStyle(fontSize: 10.0, fontWeight: FontWeight.w700, color: StrategyCardTheme.textMuted)),
      );
    } else if (tier == 'SSS' && isCrown) {
      badge = Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          gradient: const LinearGradient(colors: [Color(0xFFFEF08A), Color(0xFFC084FC), Color(0xFFFACC15)]),
          borderRadius: BorderRadius.circular(99),
          boxShadow: const [BoxShadow(color: Color(0x99A855F7), blurRadius: 12)],
        ),
        child: const Text('👑 王冠 SSS', style: TextStyle(fontSize: 10.1, fontWeight: FontWeight.w900, color: Color(0xFF1A1102))),
      );
    } else if (tier == 'SSS') {
      badge = Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          gradient: const LinearGradient(colors: [Color(0xFFFEF9C3), Color(0xFFFACC15), Color(0xFFCA8A04)]),
          borderRadius: BorderRadius.circular(99),
          boxShadow: const [BoxShadow(color: Color(0x73EAB308), blurRadius: 10)],
        ),
        child: const Text('✦ SSS', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, color: Color(0xFF1A1102))),
      );
    } else if (tier == 'SS') {
      badge = Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          gradient: const LinearGradient(colors: [Color(0xFF7C3AED), Color(0xFFA855F7), Color(0xFF06B6D4)]),
          borderRadius: BorderRadius.circular(99),
          boxShadow: const [BoxShadow(color: Color(0x66A855F7), blurRadius: 9)],
        ),
        child: const Text('◆ SS', style: TextStyle(fontSize: 10.4, fontWeight: FontWeight.w900, color: Colors.white)),
      );
    } else if (tier == 'S') {
      badge = Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: const Color(0x2810B981),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: const Color(0x6E10B981)),
        ),
        child: const Text('◈ S', style: TextStyle(fontSize: 10.4, fontWeight: FontWeight.w800, color: Color(0xFF6EE7B7))),
      );
    } else if (tier == 'A') {
      badge = Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: const Color(0x2638BDF8),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: const Color(0x6638BDF8)),
        ),
        child: const Text('A 精良', style: TextStyle(fontSize: 10.2, fontWeight: FontWeight.w800, color: Color(0xFFBAE6FD))),
      );
    } else {
      badge = Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: const Color(0x1694A3B8),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: const Color(0x4094A3B8)),
        ),
        child: const Text('B 原坯', style: TextStyle(fontSize: 10.2, fontWeight: FontWeight.w700, color: Color(0xFFCBD5E1))),
      );
    }

    if (!proven30d) return badge;
    return Wrap(
      spacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        badge,
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.8),
          decoration: BoxDecoration(
            color: const Color(0x2EEAB308),
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: const Color(0x73FACC15)),
          ),
          child: const Text('🏅30d', style: TextStyle(fontSize: 9.2, fontWeight: FontWeight.w900, color: Color(0xFFFEF08A))),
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
      primary = MiniTag.tone(p, '◈ S 稀有 · 严苛过闸', 'green');
    } else if (tier == 'A') {
      primary = MiniTag.tone(p, 'A 精良 · 进阶达标', 'cyan');
    } else {
      primary = MiniTag.tone(p, 'B 原坯 · 基础初稿', 'muted');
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
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xA6070D19),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isSss
              ? const Color(0x38EAB308)
              : (isSs ? const Color(0x38A855F7) : const Color(0x228AB4F8)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(k, style: const TextStyle(fontSize: 9.6, color: StrategyCardTheme.textMuted)),
          Text(
            v,
            style: const TextStyle(
              fontSize: 13,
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
              Text('分年回测收益体检', style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w600, color: p.textSecondary)),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  '${selected['gates_label'] ?? '待回测过闸'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10.6, color: p.textMuted),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text('该策略卡暂未记录历史分年回测明细（拒绝借用其他策略分年收益占位）', style: TextStyle(fontSize: 11, color: p.textMuted)),
            )
          else
            SizedBox(
            height: 78,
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
                        style: TextStyle(fontSize: 9.8, fontWeight: FontWeight.w700, color: col, fontFeatures: const [FontFeature.tabularFigures()]),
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
                      Text('20${e.$1}', style: TextStyle(fontSize: 9.8, color: p.textMuted)),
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
      onTap: () => setState(() => _filter = key),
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
            fontSize: 11.4,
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
        Text(k, style: TextStyle(fontSize: 11.4, color: p.textMuted)),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            v,
            textAlign: TextAlign.right,
            maxLines: 2,
            softWrap: true,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: vc, height: 1.32),
          ),
        ),
      ],
    );
  }

  Widget _dkBox(StudioPalette p, String k, String v, Color vc) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: p.elevated,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(k, style: TextStyle(fontSize: 10.4, color: p.textMuted)),
          const SizedBox(height: 2),
          Text(v, style: TextStyle(fontSize: 14.8, fontWeight: FontWeight.w800, color: vc, fontFeatures: const [FontFeature.tabularFigures()])),
        ],
      ),
    );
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
            : (days >= 10 ? '🛡 影子盘模拟实证' : (days >= 1 ? '🌱 萌芽试炼' : (isRunning ? '🥚 盘后待结算' : '未运行待孵化'))));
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
                    MiniTag.tone(p, stageLabel, stageTone),
                    Text(
                      '$days / 30 交易日',
                      style: TextStyle(
                        fontSize: 11.2,
                        fontWeight: FontWeight.w800,
                        color: p.textPrimary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    Text(
                      '净值 ${retPct >= 0 ? '+' : ''}${retPct.toStringAsFixed(2)}% · 回撤 ${dd.toStringAsFixed(1)}%',
                      style: TextStyle(
                        fontSize: 10.2,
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
                    ? (lastDate.isEmpty ? '按 SparkData 最新真实收盘日推进孵化（同日幂等防刷天）' : '上次结算：$lastDate · 新收盘日后自动推进')
                    : '请先启动策略进入运行态再结算盘后孵化',
                child: StudioBtn(
                  p: p,
                  label: '⚡ 结算',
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
                    Text('📤 量化研究配方与证据卡导出', style: TextStyle(fontSize: 15.2, fontWeight: FontWeight.w800, color: p.textPrimary)),
                    MiniTag.tone(
                      p,
                      redactedCnt > 0 ? '🔒 已自动脱敏 $redactedCnt 处隐私项' : '🔒 本地隐私零泄露自检通过',
                      'green',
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
                          style: const TextStyle(fontFamily: 'Consolas', fontSize: 11.2, color: Color(0xFFE2E8F0), height: 1.45),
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
                  Text('📥 安全导入社区 .sdcard.json 策略卡', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: p.textPrimary)),
                  MiniTag.tone(p, '二次审阅 + AST 安审 · 默认待启用', 'cyan'),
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
                      Text('选择本机 .sdcard.json 文件，或直接粘贴脱敏 JSON：', style: TextStyle(fontSize: 12, color: p.textSecondary)),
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
                    style: TextStyle(fontFamily: 'Consolas', fontSize: 11.4, color: p.textPrimary),
                    decoration: InputDecoration(
                      hintText: '{"schema_version": "sparkdata.strategy_card.v1", "card": { ... }}',
                      hintStyle: TextStyle(color: p.textMuted, fontSize: 11.4),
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
                                  style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w700, color: p.brandAccent),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 5,
                            children: [
                              MiniTag.tone(p, '名称：$previewName', 'violet'),
                              MiniTag.tone(p, '来源：$previewOrigin', 'muted'),
                              MiniTag.tone(
                                p,
                                previewChecksum.isNotEmpty
                                    ? 'SHA-256: ${previewChecksum.substring(0, math.min(12, previewChecksum.length))}…'
                                    : '⚠ 未附带 SHA-256 校验摘要',
                                previewChecksum.isNotEmpty ? 'green' : 'amber',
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
                                  style: const TextStyle(fontFamily: 'Consolas', fontSize: 10.8, color: Color(0xFFE4E4E7), height: 1.4),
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
                                    '我已核对外部策略卡来源与源码内容，知悉导入后初始定级为「B 级原坯 · 待启动 0% 配额」，经 AST 沙箱与本机实测验真后按真实表现客观晋升',
                                    style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w700, color: p.textPrimary),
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
                                ? '✓ AST 安全沙箱通过 · 策略卡已安全入库（本机已备齐全部所需 SparkData 原料卡）'
                                : '✓ AST 安全沙箱通过并已入库 · 原料配方对齐提醒：本机暂缺 ${missingMods.length} 个付费原料卡',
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
              label: importing ? 'AST 沙箱审查中…' : '🛡 AST 安审并安全导入',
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
    String symbol = s.symbolPool.isNotEmpty ? '${s.symbolPool.first['symbol']}' : 'XSHG:510300';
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
          final corrTag = corr <= 0.45 ? '黄金低相关互补' : (corr <= 0.70 ? '适度分散互补' : '高相关同质提醒');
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
                    Text('🧬 双卡基因融合实验室', style: TextStyle(fontSize: 15.4, fontWeight: FontWeight.w800, color: p.textPrimary)),
                    MiniTag.tone(p, '低相关互补合成 · 验真通过自动铸卡入库', 'violet'),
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
                              label: '父卡 A（权重 ${(weightA * 100).round()}%）',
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
                                  'r = ${corr.toStringAsFixed(2)}',
                                  style: TextStyle(
                                    fontSize: 12.2,
                                    fontWeight: FontWeight.w900,
                                    color: running ? p.violet : corrCol,
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
                                Text(
                                  running ? '基因高能聚合中…' : corrTag,
                                  style: TextStyle(fontSize: 9.8, fontWeight: FontWeight.w700, color: running ? p.violet : corrCol),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: _fusionParentSlot(
                              p,
                              label: '父卡 B（权重 ${((1 - weightA) * 100).round()}%）',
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
                                style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w700, color: p.textSecondary),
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
                              Text('融合引擎模式', style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w700, color: p.textSecondary)),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 6,
                                children: [
                                  StudioBtn(
                                    p: p,
                                    label: '⚙ 确定性 (0费)',
                                    variant: mode == 'deterministic' ? 'cta' : 'default',
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                                    onTap: running ? null : () => setModal(() => mode = 'deterministic'),
                                  ),
                                  StudioBtn(
                                    p: p,
                                    label: '✦ AI 杂交',
                                    variant: mode == 'ai' ? 'gold' : 'default',
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                                    onTap: running ? null : () => setModal(() => mode = 'ai'),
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
                              Text('沙箱验真标的', style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w700, color: p.textSecondary)),
                              const SizedBox(height: 4),
                              DropdownButtonFormField<String>(
                                initialValue: s.symbolPool.any((e) => '${e['symbol']}' == symbol) ? symbol : null,
                                isDense: true,
                                isExpanded: true,
                                decoration: InputDecoration(
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                  filled: true,
                                  fillColor: p.input,
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                ),
                                items: s.symbolPool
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
                        hintText: '新融合卡名称（留空自动命名，例如：基因融合 · 轮动×低波）',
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
                                    fusionError = '融合策略未通过 AST 安全沙箱或无未来函数硬闸校验，已拦截入库。';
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
                              '⚡ 执行融合并沙箱验真（通过即自动铸卡入库）',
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
                          '① 提取父卡 A/B 核心基因并校验低相关性矩阵',
                          '② 合并 SparkData 数据原料配方与风控参数',
                          mode == 'ai'
                              ? '③ 唤醒模型杂交双卡源码并送入隔离 Python 沙箱'
                              : '③ 合成确定性双卡策略并送入隔离 Python 沙箱',
                          '④ 复核无未来函数与 AST 白名单并铸造典藏新卡',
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
                              '建议：可调整双卡权重、更换不同风格的父卡组合，或切换「⚙ 确定性 (0费)」模式重新验真。',
                              style: TextStyle(fontSize: 11, color: p.textSecondary),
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
                                '融合成功 · 新卡「${result!['fused_name']}」已通过隔离沙箱验真并自动铸卡入库！（默认待启动 · 0% 配额）',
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
                                  spacing: 6,
                                  runSpacing: 5,
                                  children: [
                                    MiniTag.tone(p, '引擎：${result!['fusion_mode_used']}', 'violet'),
                                    MiniTag.tone(p, '合并原料：${result!['merged_data_deps']}', 'green'),
                                    MiniTag.tone(p, '✓ AST 与无未来函数通过', 'green'),
                                    MiniTag.tone(p, '✓ 已自动入库资产库', 'gold'),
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
                                Text('${result!['fusion_note'] ?? ''}', style: TextStyle(fontSize: 11.2, color: p.textSecondary, height: 1.4)),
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
                  label: '🏆 前往资产库查看新卡 →',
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
          Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: p.textSecondary)),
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
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w800, color: accent)),
          const SizedBox(height: 6),
          Text('年化：${cagrV >= 0 ? '+' : ''}${cagrV.toStringAsFixed(1)}%', style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w700, color: p.textPrimary)),
          Text('OOS 夏普：${shV.toStringAsFixed(2)}', style: TextStyle(fontSize: 11.2, color: p.textSecondary)),
          Text('最大回撤：${ddV.toStringAsFixed(1)}%', style: TextStyle(fontSize: 11.2, color: p.textSecondary)),
        ],
      ),
    );
  }
}

