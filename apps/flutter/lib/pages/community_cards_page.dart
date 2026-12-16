import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../api.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import '../widgets/share_card_exporter.dart';
import '../widgets/studio_charts.dart';
import '../widgets/studio_fx.dart';

/// 独立侧栏「🌐 社区配方库」（开源免费研究配方共享 · 零金钱交易 · 零收益排行 · 与私藏策略资产库/数据枢纽双向联动）。
class CommunityCardsPage extends StatefulWidget {
  final StudioStore store;
  final StudioPalette p;

  const CommunityCardsPage({super.key, required this.store, required this.p});

  @override
  State<CommunityCardsPage> createState() => _CommunityCardsPageState();
}

class _CommunityCardsPageState extends State<CommunityCardsPage> {
  String _category = '全部';
  String _tierFilter = 'all'; // 'all' | 'free' | 'pro'
  String _query = '';
  String _selectedId = '';
  bool _importing = false;
  String? _justImportedId;

  static const _categories = ['全部', '动量趋势', '均值回归', '红利防守', '财报排雷', '估值因子', '板块轮动'];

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

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final p = widget.p;
    final all = s.communityCards;
    final importedCnt = all.where((c) => c['already_imported'] == true).length;
    final sourceLabel = s.communityMeta['source'] == 'github_synced'
        ? 'GitHub 开源索引同步'
        : (all.isEmpty ? '开源配方索引（0 张）' : '内置 ${all.length} 张开源配方');

    final filtered = all.where((item) {
      if (_category != '全部' && '${item['category']}' != _category) return false;
      if (_tierFilter == 'free' && item['free_ready'] != true) return false;
      if (_tierFilter == 'pro' && item['free_ready'] == true) return false;
      final q = _query.trim().toLowerCase();
      if (q.isNotEmpty) {
        final hay = '${item['name']} ${item['author']} ${item['category']} ${item['summary']} ${(item['required_module_names'] as List? ?? []).join(' ')}'.toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();

    final list = filtered;
    final selected = list.isEmpty
        ? (all.isNotEmpty ? all.first : null)
        : list.firstWhere((e) => '${e['community_id']}' == _selectedId, orElse: () => list.first);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1400),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 顶部开源合规锚定条 + 与私藏策略资产库联动摘要
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: p.borderSubtle),
                ),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 7,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 5,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('🌐 开源免费研究配方共享', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
                        StudioInfoTip(
                          p: p,
                          message: '零金钱交易、严禁收益排行；所有配方导入前强制本机 AST 安审，初始定级 B 原坯（待启动 · 0% 配额）。',
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 12,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('$sourceLabel · 已收 $importedCnt/${all.length}', style: TextStyle(fontSize: 12, color: p.textSecondary)),
                        StudioBtn(
                          p: p,
                          label: '✦ 我的策略资产库 ↗',
                          variant: 'gold',
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
                          onTap: () => s.selectNav(3),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 11),

              // 筛选控制轻条（仅按技术流派 & SparkData 原料门槛，严禁收益排序）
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
                        _tierPill(p, 'all', '全部配方'),
                        _tierPill(p, 'free', '免费基础行情可跑'),
                        _tierPill(p, 'pro', '含进阶原料'),
                        SizedBox(
                          width: 210,
                          child: TextField(
                            onChanged: (v) => setState(() => _query = v),
                            style: TextStyle(fontSize: 12, color: p.textPrimary),
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: '搜索流派、卡名或原料模块…',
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
              const SizedBox(height: 12),

              // 双栏主体：左 1.62fr 5:7 典藏社区卡 3 列网格 ｜ 右 0.90fr 详档与私藏库/数据枢纽联动操作台
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 162,
                    child: StudioPanel(
                      p: p,
                      padding: const EdgeInsets.all(15),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Wrap(
                                spacing: 7,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text('开源策略配方图鉴', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
                                  Text('${list.length} 张', style: TextStyle(fontSize: 12, color: p.textMuted)),
                                ],
                              ),
                              Wrap(
                                spacing: 7,
                                runSpacing: 6,
                                children: [
                                  StudioBtn(
                                    p: p,
                                    label: s.busy ? '刷新中…' : '↻ 刷新开源索引',
                                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                                    onTap: s.busy ? null : () => s.syncCommunityCards(),
                                  ),
                                  StudioBtn(
                                    p: p,
                                    label: '🚀 投稿我的配方',
                                    variant: 'cta',
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                    onTap: () => _openSubmitGuideDialog(context, p, s),
                                  ),
                                ],
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          if (list.isEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(vertical: 42),
                              alignment: Alignment.center,
                              child: Text('当前筛选下暂无配方，可放宽条件。', style: TextStyle(fontSize: 12.6, color: p.textMuted)),
                            )
                          else
                            GridView.builder(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              itemCount: list.length,
                              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 3,
                                crossAxisSpacing: 12,
                                mainAxisSpacing: 12,
                                childAspectRatio: 0.72,
                              ),
                              itemBuilder: (context, idx) => _buildCommunityCard(p, list[idx], idx + 1, selected),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),

                  // 右栏 0.90fr：选中社区卡详档 + 数据原料对账 + 一键安全导入联动
                  Expanded(
                    flex: 90,
                    child: selected == null
                        ? StudioPanel(
                            p: p,
                            padding: const EdgeInsets.all(20),
                            child: Text('正在加载开源社区策略卡…', style: TextStyle(color: p.textSecondary)),
                          )
                        : _buildDetailPanel(context, p, s, selected),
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

  Widget _buildCommunityCard(StudioPalette p, JsonMap item, int serial, JsonMap? selected) {
    final cid = '${item['community_id']}';
    final isSelected = selected != null && '${selected['community_id']}' == cid;
    final refTier = StrategyTierSpec.normalize('${item['reference_tier'] ?? 'S'}');
    final isSss = refTier == 'SSS';
    final isSs = refTier == 'SS';
    final isS = refTier == 'S';
    final isA = refTier == 'A';
    final imported = item['already_imported'] == true;
    final missing = objects(item['missing_modules']);
    final reqNames = (item['required_module_names'] as List?)?.map((e) => '$e').toList() ?? const ['基础行情'];
    final sparkRaw = (item['spark_points'] as List?)?.map((e) => (e as num).toDouble()).toList() ??
        const <double>[];
    final sparkCol = StrategyTierSpec.cardSparkColor(refTier);

    return HoloStrategyCardFrame(
      tier: refTier,
      isSss: isSss,
      isS: isS,
      isArch: false,
      isCrown: false,
      selected: isSelected,
      onTap: () => setState(() {
        _selectedId = cid;
        _justImportedId = null;
      }),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // 顶行：6 阶流派参考徽标 + 私藏库联动状态
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  gradient: isSss
                      ? const LinearGradient(colors: [Color(0xFFFEF9C3), Color(0xFFFACC15), Color(0xFFCA8A04)])
                      : (isSs
                          ? const LinearGradient(colors: [Color(0xFF7C3AED), Color(0xFFA855F7), Color(0xFF06B6D4)])
                          : null),
                  color: (isSss || isSs)
                      ? null
                      : (isS
                          ? const Color(0x2810B981)
                          : (isA ? const Color(0x2638BDF8) : const Color(0x1694A3B8))),
                  borderRadius: BorderRadius.circular(99),
                  border: (isSss || isSs)
                      ? null
                      : Border.all(
                          color: isS
                              ? const Color(0x6610B981)
                              : (isA ? const Color(0x6638BDF8) : const Color(0x4094A3B8)),
                        ),
                ),
                child: Text(
                  '参考 ${StrategyTierSpec.shortLabel(refTier)}',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: isSss
                        ? const Color(0xFF1A1102)
                        : (isSs
                            ? Colors.white
                            : (isS
                                ? const Color(0xFF6EE7B7)
                                : (isA ? const Color(0xFFBAE6FD) : const Color(0xFFCBD5E1)))),
                  ),
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (imported) ...[
                    const PulsingBeacon(color: StrategyCardTheme.emeraldBright, size: 6.5),
                    const SizedBox(width: 4),
                    const Text('已入私藏', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: StrategyCardTheme.emeraldBright)),
                  ] else
                    Text('${item['category'] ?? '开源'}', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: StrategyCardTheme.textSecondary)),
                ],
              ),
            ],
          ),

          // 中央 5:7 曲线画框
          Expanded(
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 8),
              padding: const EdgeInsets.fromLTRB(8, 7, 8, 5),
              decoration: BoxDecoration(
                color: StrategyCardTheme.artFrameDark,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: isSss
                      ? const Color(0x52EAB308)
                      : (isSs
                          ? const Color(0x52A855F7)
                          : (isS
                              ? const Color(0x3D10B981)
                              : (isA ? const Color(0x3838BDF8) : const Color(0x2694A3B8)))),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Expanded(
                        child: Text(
                          'AST 纯净 · 无前视',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: StrategyCardTheme.textSecondary),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        item['free_ready'] == true ? '免费可跑' : '${reqNames.length} 原料',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: item['free_ready'] == true ? StrategyCardTheme.emeraldBright : const Color(0xFFFDE047),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Expanded(child: MiniSparkline(points: sparkRaw, color: sparkCol)),
                ],
              ),
            ),
          ),

          // 卡名与作者
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${item['name'] ?? ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.2,
                  fontWeight: FontWeight.w700,
                  color: isSss
                      ? StrategyCardTheme.sssTitle
                      : (isSs ? StrategyCardTheme.ssTitle : StrategyCardTheme.textPrimary),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${item['author'] ?? '@开源社区'} · ${item['license'] ?? 'Apache-2.0'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5, color: StrategyCardTheme.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: 7),

          // 底栏：SparkData 数据原料齐备度对账
          Container(
            padding: const EdgeInsets.only(top: 6),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: isSss ? const Color(0x2EEAB308) : const Color(0x14FFFFFF))),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    missing.isEmpty
                        ? '✓ 原料齐备 (${reqNames.length}/${reqNames.length})'
                        : '🔒 缺 ${missing.length} 项：${missing.first['name']}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: missing.isEmpty ? StrategyCardTheme.emeraldBright : StrategyCardTheme.amberBright,
                    ),
                  ),
                ),
                Text('C-${serial.toString().padLeft(2, '0')} ›', style: const TextStyle(fontSize: 11.5, color: StrategyCardTheme.textMuted)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailPanel(BuildContext context, StudioPalette p, StudioStore s, JsonMap item) {
    final cid = '${item['community_id']}';
    final imported = item['already_imported'] == true;
    final importedCardId = '${item['imported_card_id'] ?? _justImportedId ?? ''}';
    final reqCodes = (item['required_modules'] as List?)?.map((e) => '$e').toList() ?? const ['basic'];
    final reqNames = (item['required_module_names'] as List?)?.map((e) => '$e').toList() ?? const ['基础行情'];
    final missing = objects(item['missing_modules']);
    final missingCodes = missing.map((m) => '${m['code']}').toSet();

    return StudioPanel(
      p: p,
      padding: const EdgeInsets.fromLTRB(16, 15, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              MiniTag.tone(p, '${item['category'] ?? '开源研究'}', 'cyan'),
              MiniTag.tone(p, imported ? '✓ 已入私藏库' : '参考 ${StrategyTierSpec.shortLabel('${item['reference_tier'] ?? 'S'}')}', imported ? 'green' : 'muted'),
            ],
          ),
          const SizedBox(height: 10),
          Text('${item['name'] ?? ''}', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
          const SizedBox(height: 4),
          Text(
            '${item['author'] ?? '@开源社区'} · ${item['license'] ?? 'Apache-2.0'} · A 股 / ETF',
            style: TextStyle(fontSize: 12, color: p.textMuted),
          ),
          const SizedBox(height: 11),

          // 策略研究思路摘要
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: p.elevated,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('策略逻辑与思路', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textSecondary)),
                const SizedBox(height: 5),
                Text('${item['summary'] ?? ''}', maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: p.textPrimary, height: 1.5)),
                if ('${item['prompt_dna'] ?? ''}'.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text('${item['prompt_dna']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: p.textMuted)),
                ],
              ],
            ),
          ),
          const SizedBox(height: 11),

          // SparkData 数据原料配方实时对账区
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: missing.isEmpty
                  ? p.emeraldSoft.withValues(alpha: p.isDark ? 0.35 : 0.55)
                  : p.amberSoft.withValues(alpha: p.isDark ? 0.35 : 0.58),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: missing.isEmpty ? p.emeraldLine : p.amberLine),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('数据原料配方对账', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
                    Text(
                      missing.isEmpty ? '✓ 本机齐备' : '缺 ${missing.length} 项',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: missing.isEmpty ? p.emerald : p.amber),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: List.generate(reqCodes.length, (i) {
                    final code = reqCodes[i];
                    final name = i < reqNames.length ? reqNames[i] : code;
                    final isMissing = missingCodes.contains(code);
                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                      decoration: BoxDecoration(
                        color: p.surface.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(color: isMissing ? p.amberLine : p.emeraldLine),
                      ),
                      child: Text(
                        isMissing ? '🔒 $name' : '✓ $name',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: isMissing ? p.amber : p.emerald),
                      ),
                    );
                  }),
                ),
                if (missing.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    '可先用免费基础行情复验，或前往解锁进阶原料。',
                    style: TextStyle(fontSize: 12, color: p.textSecondary, height: 1.4),
                  ),
                  const SizedBox(height: 7),
                  StudioBtn(
                    p: p,
                    label: '⇶ 前往数据枢纽解锁 ↗',
                    variant: 'gold',
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    onTap: () => s.selectNav(1),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 13),

          // 46px 立体主动作按钮：未收藏 → 一键安全导入；已收藏 → 直达私藏策略资产库并高亮定位！
          SheenHeroButton(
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
                    ? '🛡 本机 AST 沙箱安审与安全导入中…'
                    : (imported
                        ? '🏆 已在我的策略库 · 立即前往查看 →'
                        : '⬇ 安全导入（初始 B 原坯 · 待启动 0%）'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.6,
                  fontWeight: FontWeight.w900,
                  color: (imported && p.isDark) ? const Color(0xFF1A1200) : Colors.white,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),

          // 次级联动动作：预览源码 + 复用基因去 AI 改造 + 跳私藏库双卡融合
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              StudioBtn(
                p: p,
                label: '</> 预览开源源码',
                onTap: () => _openSourceDialog(context, p, item),
              ),
              StudioBtn(
                p: p,
                label: '🛠 送入「手搓卡牌」改写验真 →',
                variant: 'violet',
                onTap: () => s.jumpToLabWithCode(
                  code: '${item['code'] ?? ''}',
                  hint: '基于社区开源配方「${item['name']}」做二次优化与本机实测',
                  mode: 'handcraft',
                ),
              ),
              if (imported && importedCardId.isNotEmpty)
                StudioBtn(
                  p: p,
                  label: '🧬 去策略库做双卡融合 ↗',
                  variant: 'emerald',
                  onTap: () => s.jumpToStrategyCard(importedCardId),
                ),
            ],
          ),
          const SizedBox(height: 11),

          // 安全入库硬锚点（AST 审查 + 初始 B 级 0% 配额不可弱化）
          Container(
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: p.input.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: p.borderSubtle),
            ),
            child: Text(
              '🔒 安全入库：强制本机 AST 审查，初始定级 B 原坯（待启动 · 0% 配额），复验后晋升。',
              style: TextStyle(fontSize: 12, color: p.textSecondary, height: 1.45),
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
        title: Text('</> 社区开源策略源码 · ${item['name']}', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: p.textPrimary)),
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
              widget.store.showToast('✓ 已复制社区开源策略源码');
            },
            child: const Text('📋 复制源码'),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
        ],
      ),
    );
  }

  /// 零密钥脱敏投稿指引弹窗（绝不隐式上传私藏代码，先导出脱敏 .sdcard.json 再按 3 步 GitHub PR 投稿）。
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
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('🚀 投稿我的配方到社区配方库', style: TextStyle(fontSize: 15.2, fontWeight: FontWeight.w800, color: p.textPrimary)),
                    Text('零密钥脱敏 · GitHub PR 审核', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.emerald)),
                  ],
                ),
              ),
              IconButton(onPressed: () => Navigator.pop(ctx), icon: Icon(Icons.close, size: 18, color: p.textMuted)),
            ],
          ),
          content: SizedBox(
            width: 560,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Studio 不静默上传，按 3 步脱敏投稿：',
                  style: TextStyle(fontSize: 12.5, color: p.textSecondary, height: 1.5),
                ),
                const SizedBox(height: 12),
                if (eligible.isNotEmpty) ...[
                  Text('步骤 ① 选择要导出的策略卡：', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary)),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: selectedCardId,
                          isDense: true,
                          isExpanded: true,
                          decoration: InputDecoration(
                            filled: true,
                            fillColor: p.input,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          items: eligible
                              .map(
                                (c) => DropdownMenuItem(
                                  value: '${c['id']}',
                                  child: Text(
                                    '[${StrategyTierSpec.shortLabel('${c['tier']}', isCrown: c['crown_verified'] == true)}] ${c['name']}',
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setModal(() => selectedCardId = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      StudioBtn(
                        p: p,
                        label: '⬇ 导出脱敏 .sdcard.json',
                        variant: 'emerald',
                        onTap: () async {
                          final env = await s.exportStrategyCard(selectedCardId);
                          if (env == null) return;
                          final card = eligible.firstWhere((c) => '${c['id']}' == selectedCardId, orElse: () => eligible.first);
                          final msg = await exportSdCardFileOrCopy(env, '${card['name'] ?? 'card'}');
                          s.showToast(msg);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
                Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: p.elevated,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: p.borderSubtle),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('步骤 ② 提 PR 至开源仓 cards/ 目录：', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary)),
                      const SizedBox(height: 5),
                      SelectableText(repoUrl, style: TextStyle(fontFamily: 'Consolas', fontSize: 12, color: p.brandAccent)),
                      const SizedBox(height: 8),
                      Text('步骤 ③ CI 过 AST 与无前视审核上线。', style: TextStyle(fontSize: 12, color: p.textSecondary, height: 1.45)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: repoUrl));
                s.showToast('✓ 已复制开源社区仓地址：$repoUrl');
              },
              child: const Text('📋 复制仓库地址'),
            ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
          ],
        ),
      ),
    );
  }

  Widget _catBtn(StudioPalette p, String cat) {
    final on = _category == cat;
    return InkWell(
      onTap: () => setState(() => _category = cat),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: on ? p.cyanSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: on ? p.cyanLine : Colors.transparent),
        ),
        child: Text(
          cat,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: on ? (p.isDark ? const Color(0xFF67E8F9) : p.brandAccent) : p.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _tierPill(StudioPalette p, String key, String label) {
    final on = _tierFilter == key;
    return InkWell(
      onTap: () => setState(() => _tierFilter = key),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: on ? p.violetSoft : p.elevated,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: on ? p.violetLine : p.borderSubtle),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: on ? FontWeight.w700 : FontWeight.w500,
            color: on ? p.violet : p.textSecondary,
          ),
        ),
      ),
    );
  }
}
