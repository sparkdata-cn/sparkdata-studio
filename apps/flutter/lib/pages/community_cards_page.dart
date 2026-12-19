import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../api.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import '../widgets/share_card_exporter.dart';
import '../widgets/studio_fx.dart';

/// 「社区共享策略」（紧凑彩色栏位列表 + 多维排序 + 每页 10 栏分页 + 右侧「卡片详细信息」与「启动此策略需要的数据」）：
/// - 严禁在本页直接运行策略，必须由用户点击「移入运行中心」后在运行中心通过数据检验再启动。
class CommunityCardsPage extends StatefulWidget {
  final StudioStore store;
  final StudioPalette p;
  final bool embedded;

  const CommunityCardsPage({super.key, required this.store, required this.p, this.embedded = false});

  @override
  State<CommunityCardsPage> createState() => _CommunityCardsPageState();
}

class _CommunityCardsPageState extends State<CommunityCardsPage> {
  static const int _pageSize = 10;

  String _category = '全部';
  String _sortBy = 'default'; // 'default' | 'data_asc' | 'tier_desc' | 'category' | 'imported'
  String _query = '';
  int _pageIndex = 0;
  String _selectedId = '';
  bool _importing = false;
  String? _justImportedId;

  static const _categories = ['全部', '动量趋势', '均值回归', '红利防守', '财报排雷', '估值因子', '板块轮动'];

  static const _sortOptions = <(String, String)>[
    ('default', '默认排序'),
    ('data_asc', '所需数据最少'),
    ('tier_desc', '按参考评级'),
    ('category', '按玩法分类'),
    ('imported', '已移入优先'),
  ];

  @override
  void initState() {
    super.initState();
    widget.store.onOpenCommunitySubmitModal = () {
      if (mounted) _openSubmitGuideDialog(context, widget.p, widget.store);
    };
    if (widget.store.communityCards.isEmpty) {
      widget.store.loadCommunityCards();
    }
  }

  @override
  void didUpdateWidget(covariant CommunityCardsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    widget.store.onOpenCommunitySubmitModal = () {
      if (mounted) _openSubmitGuideDialog(context, widget.p, widget.store);
    };
  }

  @override
  void dispose() {
    if (widget.store.onOpenCommunitySubmitModal != null) {
      widget.store.onOpenCommunitySubmitModal = null;
    }
    super.dispose();
  }

  int _tierWeight(String raw) => switch (StrategyTierSpec.normalize(raw)) {
        'CROWN' => 6,
        'SSS' => 5,
        'SS' => 4,
        'S' => 3,
        'A' => 2,
        _ => 1,
      };

  /// 按策略参考评级 / 玩法分配清晰区分的栏位色彩（左侧色条 + 柔和行底色）。
  ({Color accent, Color bg, Color border}) _rowPalette(StudioPalette p, JsonMap item) {
    final tier = StrategyTierSpec.normalize('${item['reference_tier'] ?? 'S'}');
    final cat = '${item['category'] ?? ''}';
    if (tier == 'SSS') {
      return (
        accent: const Color(0xFFEAB308),
        bg: p.isDark ? const Color(0x20EAB308) : const Color(0x18EAB308),
        border: const Color(0x55EAB308),
      );
    }
    if (tier == 'SS') {
      return (
        accent: const Color(0xFFA855F7),
        bg: p.isDark ? const Color(0x1FA855F7) : const Color(0x14A855F7),
        border: const Color(0x52A855F7),
      );
    }
    if (cat.contains('红利') || cat.contains('防守')) {
      return (
        accent: const Color(0xFF10B981),
        bg: p.isDark ? const Color(0x1C10B981) : const Color(0x1410B981),
        border: const Color(0x4D10B981),
      );
    }
    if (cat.contains('财报') || cat.contains('排雷')) {
      return (
        accent: const Color(0xFFFB7185),
        bg: p.isDark ? const Color(0x1CF43F5E) : const Color(0x14F43F5E),
        border: const Color(0x4DFB7185),
      );
    }
    if (cat.contains('估值') || cat.contains('因子')) {
      return (
        accent: const Color(0xFFF59E0B),
        bg: p.isDark ? const Color(0x1CF59E0B) : const Color(0x14F59E0B),
        border: const Color(0x4DF59E0B),
      );
    }
    if (cat.contains('板块') || cat.contains('轮动')) {
      return (
        accent: const Color(0xFF06B6D4),
        bg: p.isDark ? const Color(0x1C06B6D4) : const Color(0x1406B6D4),
        border: const Color(0x4D06B6D4),
      );
    }
    return (
      accent: const Color(0xFF38BDF8),
      bg: p.isDark ? const Color(0x1C38BDF8) : const Color(0x1438BDF8),
      border: const Color(0x4D38BDF8),
    );
  }

  List<JsonMap> _applySort(StudioStore s, List<JsonMap> list) {
    final sorted = List<JsonMap>.from(list);
    switch (_sortBy) {
      case 'data_asc':
        sorted.sort((a, b) {
          final da = s.resolveStrategyRequiredModules(a).length;
          final db = s.resolveStrategyRequiredModules(b).length;
          if (da != db) return da.compareTo(db);
          final ma = s.checkStrategyRunDataSupport(a).passed ? 0 : 1;
          final mb = s.checkStrategyRunDataSupport(b).passed ? 0 : 1;
          return ma.compareTo(mb);
        });
        break;
      case 'tier_desc':
        sorted.sort((a, b) => _tierWeight('${b['reference_tier'] ?? 'S'}').compareTo(_tierWeight('${a['reference_tier'] ?? 'S'}')));
        break;
      case 'category':
        sorted.sort((a, b) => '${a['category'] ?? ''}'.compareTo('${b['category'] ?? ''}'));
        break;
      case 'imported':
        sorted.sort((a, b) {
          final ia = a['already_imported'] == true ? 0 : 1;
          final ib = b['already_imported'] == true ? 0 : 1;
          return ia.compareTo(ib);
        });
        break;
      default:
        break;
    }
    return sorted;
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final p = widget.p;
    final all = s.communityCards;
    final importedCnt = all.where((c) => c['already_imported'] == true).length;

    final filtered = all.where((item) {
      if (_category != '全部' && '${item['category']}' != _category) return false;
      final q = _query.trim().toLowerCase();
      if (q.isNotEmpty) {
        final hay =
            '${item['name']} ${item['author']} ${item['category']} ${item['summary']} ${(item['required_module_names'] as List? ?? []).join(' ')}'
                .toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();

    final sorted = _applySort(s, filtered);
    final totalPages = sorted.isEmpty ? 1 : ((sorted.length - 1) ~/ _pageSize) + 1;
    final safePage = _pageIndex.clamp(0, totalPages - 1);
    final startIdx = safePage * _pageSize;
    final pageItems = sorted.skip(startIdx).take(_pageSize).toList();

    final selected = sorted.isEmpty
        ? (all.isNotEmpty ? all.first : null)
        : sorted.firstWhere(
            (e) => '${e['community_id']}' == _selectedId,
            orElse: () => pageItems.isNotEmpty ? pageItems.first : sorted.first,
          );

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 顶部精简筛选与排序栏
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: p.borderSubtle),
          ),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: 5,
                runSpacing: 5,
                children: _categories.map((cat) => _catBtn(p, cat)).toList(),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 142,
                    child: DropdownButtonFormField<String>(
                      key: const Key('community_sort_dropdown'),
                      initialValue: _sortBy,
                      isDense: true,
                      isExpanded: true,
                      dropdownColor: p.surface,
                      decoration: InputDecoration(
                        isDense: true,
                        filled: true,
                        fillColor: p.input,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary),
                      items: _sortOptions
                          .map((opt) => DropdownMenuItem<String>(value: opt.$1, child: Text(opt.$2)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) {
                          setState(() {
                            _sortBy = v;
                            _pageIndex = 0;
                          });
                        }
                      },
                    ),
                  ),
                  SizedBox(
                    width: 196,
                    child: TextField(
                      onChanged: (v) => setState(() {
                        _query = v;
                        _pageIndex = 0;
                      }),
                      style: TextStyle(fontSize: 12, color: p.textPrimary),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: '搜策略名、玩法或数据包…',
                        hintStyle: TextStyle(fontSize: 12, color: p.textMuted),
                        filled: true,
                        fillColor: p.input,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 双栏主舞台：左 56% 彩色栏位列表（每页 10 栏） ｜ 右 44% 卡片详细信息 + 启动此策略需要的数据
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 56,
              child: StudioPanel(
                key: const Key('community_rows_panel'),
                p: p,
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('社区共享交易策略', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: p.textPrimary)),
                            const SizedBox(width: 8),
                            MiniTag.tone(p, '${sorted.length} 个 · 已移入 $importedCnt', 'cyan'),
                          ],
                        ),
                        Wrap(
                          spacing: 7,
                          children: [
                            StudioBtn(
                              p: p,
                              label: s.busy ? '刷新中…' : '↻ 刷新',
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                              onTap: s.busy ? null : () => s.syncCommunityCards(),
                            ),
                            StudioBtn(
                              p: p,
                              label: '🚀 分享策略',
                              variant: 'cta',
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                              onTap: () => _openSubmitGuideDialog(context, p, s),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 11),

                    if (pageItems.isEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(vertical: 40),
                        alignment: Alignment.center,
                        child: Text('当前筛选下暂无共享策略', style: TextStyle(fontSize: 13, color: p.textMuted)),
                      )
                    else
                      Column(
                        children: [
                          for (int i = 0; i < pageItems.length; i++) ...[
                            if (i > 0) const SizedBox(height: 7),
                            _buildStrategyStripRow(p, s, pageItems[i], startIdx + i + 1, selected),
                          ],
                        ],
                      ),

                    const SizedBox(height: 12),
                    // 每页 10 栏完整翻页条（首页 / 上一页 / 下一页 / 尾页）
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '每页最多 10 栏 · 第 ${safePage + 1} / $totalPages 页',
                          style: TextStyle(fontSize: 12, color: p.textMuted),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            StudioBtn(
                              key: const Key('community_page_first'),
                              p: p,
                              label: '首页',
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                              onTap: safePage > 0 ? () => setState(() => _pageIndex = 0) : null,
                            ),
                            const SizedBox(width: 5),
                            StudioBtn(
                              key: const Key('community_page_prev'),
                              p: p,
                              label: '上一页',
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                              onTap: safePage > 0 ? () => setState(() => _pageIndex = safePage - 1) : null,
                            ),
                            const SizedBox(width: 5),
                            StudioBtn(
                              key: const Key('community_page_next'),
                              p: p,
                              label: '下一页',
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                              onTap: safePage < totalPages - 1 ? () => setState(() => _pageIndex = safePage + 1) : null,
                            ),
                            const SizedBox(width: 5),
                            StudioBtn(
                              key: const Key('community_page_last'),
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
                ),
              ),
            ),
            const SizedBox(width: 16),

            Expanded(
              flex: 44,
              child: selected == null
                  ? StudioPanel(
                      p: p,
                      padding: const EdgeInsets.all(20),
                      child: Text('点击左侧任意策略栏查看详情', style: TextStyle(color: p.textSecondary)),
                    )
                  : _buildDetailPanel(context, p, s, selected),
            ),
          ],
        ),
      ],
    );

    if (widget.embedded) return content;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(26, 18, 26, 26),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1360),
          child: content,
        ),
      ),
    );
  }

  /// 单条彩色策略栏位（点击联动右侧展示「卡片详细信息」与「启动此策略需要的数据」）。
  Widget _buildStrategyStripRow(
    StudioPalette p,
    StudioStore s,
    JsonMap item,
    int serial,
    JsonMap? selected,
  ) {
    final cid = '${item['community_id']}';
    final isSelected = selected != null && '${selected['community_id']}' == cid;
    final refTier = StrategyTierSpec.normalize('${item['reference_tier'] ?? 'S'}');
    final imported = item['already_imported'] == true;
    final dataCheck = s.checkStrategyRunDataSupport(item);
    final pal = _rowPalette(p, item);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: Key('community_row_$cid'),
        onTap: () => setState(() {
          _selectedId = cid;
          _justImportedId = null;
        }),
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 54,
          decoration: BoxDecoration(
            color: isSelected ? pal.bg.withValues(alpha: p.isDark ? 0.34 : 0.24) : pal.bg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected ? pal.accent : pal.border,
              width: isSelected ? 1.6 : 1.0,
            ),
          ),
          child: Row(
            children: [
              // 左侧 5px 识别色条
              Container(
                width: 5,
                decoration: BoxDecoration(
                  color: pal.accent,
                  borderRadius: const BorderRadius.horizontal(left: Radius.circular(9)),
                ),
              ),
              const SizedBox(width: 10),
              // 序号
              SizedBox(
                width: 24,
                child: Text(
                  serial.toString().padLeft(2, '0'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: p.textMuted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              // 参考评级徽章
              Container(
                width: 44,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(vertical: 2.5),
                decoration: BoxDecoration(
                  color: pal.accent.withValues(alpha: 0.20),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: pal.accent.withValues(alpha: 0.55)),
                ),
                child: Text(
                  StrategyTierSpec.shortLabel(refTier),
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, color: p.isDark ? Colors.white : pal.accent),
                ),
              ),
              const SizedBox(width: 10),
              // 策略名 + 玩法分类
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${item['name'] ?? ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13.4, fontWeight: FontWeight.w800, color: p.textPrimary),
                    ),
                    const SizedBox(height: 1.5),
                    Text(
                      '${item['category'] ?? '开源'} · ${item['author'] ?? '@开源社区'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: p.textSecondary),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // 所需数据状态摘要
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: dataCheck.passed ? p.emeraldSoft : p.amberSoft,
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: dataCheck.passed ? p.emeraldLine : p.amberLine),
                ),
                child: Text(
                  dataCheck.passed
                      ? '✓ ${dataCheck.items.length}项数据齐备'
                      : '缺 ${dataCheck.missingUnunlocked.length + dataCheck.disabledUnlocked.length} 项数据',
                  style: TextStyle(
                    fontSize: 11.2,
                    fontWeight: FontWeight.w700,
                    color: dataCheck.passed ? p.emerald : p.amber,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // 移入状态（社区页绝不放运行按钮）
              SizedBox(
                width: 60,
                child: Text(
                  imported ? '✓ 已移入' : '详情 ›',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 11.8,
                    fontWeight: FontWeight.w800,
                    color: imported ? p.emerald : (isSelected ? pal.accent : p.textMuted),
                  ),
                ),
              ),
              const SizedBox(width: 12),
            ],
          ),
        ),
      ),
    );
  }

  /// 右侧详情区：卡片详细信息 + 启动此策略需要的数据 + 移入运行中心（禁止直接运行）。
  Widget _buildDetailPanel(BuildContext context, StudioPalette p, StudioStore s, JsonMap item) {
    final cid = '${item['community_id']}';
    final imported = item['already_imported'] == true;
    final importedCardId = '${item['imported_card_id'] ?? _justImportedId ?? ''}';
    final dataCheck = s.checkStrategyRunDataSupport(item);
    final refTier = StrategyTierSpec.normalize('${item['reference_tier'] ?? 'S'}');

    return StudioPanel(
      key: const Key('community_detail_panel'),
      p: p,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 区块 1：卡片详细信息
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('卡片详细信息', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
              Wrap(
                spacing: 6,
                children: [
                  MiniTag.tone(p, '${item['category'] ?? '开源'}', 'cyan'),
                  MiniTag.tone(
                    p,
                    imported ? '✓ 已在运行中心' : '参考 ${StrategyTierSpec.shortLabel(refTier)}',
                    imported ? 'green' : 'gold',
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 11),
          Container(
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: p.elevated,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${item['name'] ?? ''}',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: p.textPrimary),
                ),
                const SizedBox(height: 4),
                Text(
                  '作者：${item['author'] ?? '@开源社区'} · 开源协议：${item['license'] ?? 'Apache-2.0'} · 适用：A 股 / ETF',
                  style: TextStyle(fontSize: 12, color: p.textMuted),
                ),
                const SizedBox(height: 10),
                Text(
                  '${item['summary'] ?? ''}',
                  style: TextStyle(fontSize: 13, color: p.textPrimary, height: 1.5),
                ),
                if ('${item['prompt_dna'] ?? ''}'.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    '核心逻辑：${item['prompt_dna']}',
                    style: TextStyle(fontSize: 12, color: p.textSecondary, height: 1.45),
                  ),
                ],
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    StudioBtn(
                      p: p,
                      label: '</> 查看源码',
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
                      onTap: () => _openSourceDialog(context, p, item),
                    ),
                    StudioBtn(
                      p: p,
                      label: '🛠 送入策略工坊改写',
                      variant: 'violet',
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
                      onTap: () => s.jumpToLabWithCode(
                        code: '${item['code'] ?? ''}',
                        hint: '基于社区共享策略「${item['name']}」做二次修改与测试',
                        mode: 'handcraft',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 区块 2：启动此策略需要的数据（原「数据原料配方对账」更名）
          Container(
            key: const Key('community_required_data_box'),
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: dataCheck.passed
                  ? p.emeraldSoft.withValues(alpha: p.isDark ? 0.34 : 0.55)
                  : p.amberSoft.withValues(alpha: p.isDark ? 0.34 : 0.58),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: dataCheck.passed ? p.emeraldLine : p.amberLine),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('启动此策略需要的数据', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
                    Text(
                      dataCheck.passed
                          ? '✓ 已齐备 (${dataCheck.items.length}/${dataCheck.items.length})'
                          : '缺 ${dataCheck.missingUnunlocked.length + dataCheck.disabledUnlocked.length} 项',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: dataCheck.passed ? p.emerald : p.amber,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 9),
                Wrap(
                  spacing: 7,
                  runSpacing: 7,
                  children: dataCheck.items.map((it) {
                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(
                        color: p.surface.withValues(alpha: 0.78),
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(color: it.ready ? p.emeraldLine : p.amberLine),
                      ),
                      child: Text(
                        it.ready ? '✓ ${it.name}' : (it.unlocked ? '○ ${it.name}（未开启）' : '🔒 ${it.name}（未接通）'),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: it.ready ? p.emerald : p.amber,
                        ),
                      ),
                    );
                  }).toList(),
                ),
                if (!dataCheck.passed) ...[
                  const SizedBox(height: 9),
                  StudioBtn(
                    p: p,
                    label: '⇶ 前往数据采集接通 / 开启 →',
                    variant: 'gold',
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                    onTap: () => s.selectNav(1),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),

          // 底部唯一主动作：严禁在社区页运行，只能移入运行中心后运行
          SheenHeroButton(
            key: const Key('community_move_to_run_center_btn'),
            height: 46,
            enabled: !_importing,
            showSheen: !_importing,
            gradientColors: imported
                ? (p.isDark ? const [Color(0xFFCA8A04), Color(0xFFEAB308)] : const [Color(0xFF8E6227), Color(0xFFB47B2B)])
                : (p.isDark ? const [Color(0xFF059669), Color(0xFF0D9488)] : const [Color(0xFF2456A6), Color(0xFF187648)]),
            borderColor: imported ? p.goldLine : p.emeraldLine,
            shadowColor: imported
                ? const Color(0x52EAB308)
                : (p.isDark ? const Color(0x5510B981) : const Color(0x452456A6)),
            onTap: _importing
                ? null
                : () async {
                    if (imported) {
                      if (importedCardId.isNotEmpty) {
                        s.jumpToStrategyCard(importedCardId);
                      } else {
                        s.selectNav(3);
                      }
                      return;
                    }
                    setState(() => _importing = true);
                    final res = await s.importCommunityCard(cid);
                    if (!mounted) return;
                    setState(() {
                      _importing = false;
                      if (res != null && res['id'] != null) {
                        _justImportedId = '${res['id']}';
                      }
                    });
                  },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(
                _importing
                    ? '安全检查并移入中…'
                    : (imported
                        ? '✓ 已移入运行中心 · 前往检验并启动 →'
                        : '＋ 移入运行中心（移入后方可检验启动）'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w900,
                  color: (imported && p.isDark) ? const Color(0xFF1A1200) : Colors.white,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _openSourceDialog(BuildContext context, StudioPalette p, JsonMap item) {
    final code = '${item['code'] ?? ''}';
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: p.borderStrong),
        ),
        title: Text('</> 策略源码 · ${item['name']}', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: p.textPrimary)),
        content: SizedBox(
          width: 600,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: p.codeBg, borderRadius: BorderRadius.circular(10)),
            child: SingleChildScrollView(
              child: SelectableText(
                code,
                style: const TextStyle(fontFamily: 'Consolas', fontSize: 11.8, color: Color(0xFFE4E4E7), height: 1.55),
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: code));
              widget.store.showToast('✓ 已复制策略源码');
            },
            child: const Text('📋 复制源码'),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
        ],
      ),
    );
  }

  void _openSubmitGuideDialog(BuildContext context, StudioPalette p, StudioStore s) {
    final eligible = s.strategies.where((c) => c['status'] != 'ARCHIVED').toList();
    String selectedCardId = eligible.isNotEmpty ? '${eligible.first['id']}' : '';
    final repoUrl = '${s.communityMeta['repo_url'] ?? 'https://github.com/sparkdata-cn/sparkdata-studio/blob/main/docs/COMMUNITY_CARDS.md'}';

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          backgroundColor: p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: p.cyanLine),
          ),
          title: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text('🚀 分享我的策略到社区', style: TextStyle(fontSize: 15.2, fontWeight: FontWeight.w800, color: p.textPrimary)),
              ),
              IconButton(onPressed: () => Navigator.pop(ctx), icon: Icon(Icons.close, size: 18, color: p.textMuted)),
            ],
          ),
          content: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (eligible.isNotEmpty) ...[
                  Text('选择要导出的策略文件（自动去掉本机密钥）：', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.textPrimary)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: selectedCardId,
                          isDense: true,
                          isExpanded: true,
                          dropdownColor: p.surface,
                          decoration: InputDecoration(
                            filled: true,
                            fillColor: p.input,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          items: eligible
                              .map((c) => DropdownMenuItem<String>(
                                    value: '${c['id']}',
                                    child: Text('${c['name']} (${c['tier'] ?? 'B'})', overflow: TextOverflow.ellipsis),
                                  ))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setModal(() => selectedCardId = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      StudioBtn(
                        p: p,
                        label: '导出文件',
                        variant: 'cta',
                        onTap: () async {
                          final picked = eligible.where((c) => '${c['id']}' == selectedCardId).firstOrNull;
                          if (picked == null) return;
                          final exported = await s.exportStrategyCard(selectedCardId);
                          final envelope = exported ??
                              <String, dynamic>{
                                'name': picked['name'],
                                'tier': picked['tier'],
                                'code': picked['code'],
                                'prompt_dna': picked['prompt_dna'],
                                'required_modules': s.resolveStrategyRequiredModules(picked),
                              };
                          final msg = await exportSdCardFileOrCopy(envelope, '${picked['name'] ?? 'strategy'}');
                          s.showToast(msg);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
                Text(
                  '导出脱敏策略文件后，可通过开源仓库 PR 提交分享给其他用户：',
                  style: TextStyle(fontSize: 12.5, color: p.textSecondary, height: 1.5),
                ),
                const SizedBox(height: 8),
                SelectableText(repoUrl, style: TextStyle(fontSize: 12, color: p.brandAccent)),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
          ],
        ),
      ),
    );
  }

  Widget _catBtn(StudioPalette p, String cat) {
    final on = _category == cat;
    return InkWell(
      onTap: () => setState(() {
        _category = cat;
        _pageIndex = 0;
      }),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: on ? p.ctaBg : p.elevated,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: on ? Colors.transparent : p.borderSubtle),
        ),
        child: Text(
          cat,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: on ? p.ctaText : p.textSecondary,
          ),
        ),
      ),
    );
  }
}
