import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../api.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import '../widgets/studio_charts.dart';
import '../widgets/studio_fx.dart';

/// 交易宪法与风控（支柱 ① 个人交易宪法、多策略确定性仲裁、回撤熔断水位与自定义硬防线）：
/// - 第 0 段：📜 我的个人交易宪法（强制注入 AI 与回测硬约束：本金/回撤/止损/仓位/持仓数、能力圈开关、禁买黑名单、个人踩坑铁律库与编译预览）
/// - 第 1 段：左 58% 多策略冲突仲裁链路 ｜ 右 42% 双半圆仪表盘 + L0~L3 熔断标尺
/// - 第 2 段：4 列风控防线模块编排
/// - 第 3 段：6 枚底层硬守卫灯条
class RiskCenterPage extends StatefulWidget {
  final StudioStore store;
  final StudioPalette p;

  const RiskCenterPage({super.key, required this.store, required this.p});

  @override
  State<RiskCenterPage> createState() => _RiskCenterPageState();
}

class _RiskCenterPageState extends State<RiskCenterPage> {
  late final TextEditingController _capCtrl;
  late final TextEditingController _maxDdCtrl;
  late final TextEditingController _stopCtrl;
  late final TextEditingController _posCapCtrl;
  late final TextEditingController _maxHoldCtrl;
  final _blSymCtrl = TextEditingController();
  final _blNameCtrl = TextEditingController();
  final _blReasonCtrl = TextEditingController();
  final _ruleCtrl = TextEditingController();
  List<JsonMap> _blSearchHits = [];
  bool _savingConstitution = false;
  String _lastSyncedUpdatedAt = '';

  static const _horizonOptions = <String>[
    '短线快反（1–5 交易日）',
    '波段持仓（5–20 交易日）',
    '中波段（10~40 交易日）',
    '中长线稳持（20+ 交易日）',
  ];

  static const _stylePresets = <String>[
    'ETF 趋势轮动',
    '低波红利防守',
    '财报 PIT 排雷',
    '动量顺势突破',
    '低估均值回归',
  ];

  @override
  void initState() {
    super.initState();
    final c = widget.store.constitution;
    _lastSyncedUpdatedAt = '${c['updated_at'] ?? ''}';
    _capCtrl = TextEditingController(text: '${((c['capital_yuan'] as num?)?.toDouble() ?? 100000).round()}');
    _maxDdCtrl = TextEditingController(text: '${(c['max_drawdown_limit_pct'] as num?)?.toDouble() ?? -12.0}');
    _stopCtrl = TextEditingController(text: '${(c['single_trade_stop_pct'] as num?)?.toDouble() ?? -6.0}');
    _posCapCtrl = TextEditingController(text: '${(c['single_position_cap_pct'] as num?)?.toDouble() ?? 25.0}');
    _maxHoldCtrl = TextEditingController(text: '${(c['max_holdings'] as num?)?.toInt() ?? 5}');
    _bindCallbacks();
  }

  void _syncControllersFromStoreIfNeeded(JsonMap c) {
    final upd = '${c['updated_at'] ?? ''}';
    if (upd.isEmpty || upd == _lastSyncedUpdatedAt || _savingConstitution) return;
    _lastSyncedUpdatedAt = upd;
    _capCtrl.text = '${((c['capital_yuan'] as num?)?.toDouble() ?? 100000).round()}';
    _maxDdCtrl.text = '${(c['max_drawdown_limit_pct'] as num?)?.toDouble() ?? -12.0}';
    _stopCtrl.text = '${(c['single_trade_stop_pct'] as num?)?.toDouble() ?? -6.0}';
    _posCapCtrl.text = '${(c['single_position_cap_pct'] as num?)?.toDouble() ?? 25.0}';
    _maxHoldCtrl.text = '${(c['max_holdings'] as num?)?.toInt() ?? 5}';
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
    _capCtrl.dispose();
    _maxDdCtrl.dispose();
    _stopCtrl.dispose();
    _posCapCtrl.dispose();
    _maxHoldCtrl.dispose();
    _blSymCtrl.dispose();
    _blNameCtrl.dispose();
    _blReasonCtrl.dispose();
    _ruleCtrl.dispose();
    super.dispose();
  }

  String _fmtYuan(num v) =>
      '¥${v.round().toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},')}';

  Future<void> _saveNumericConstitution(StudioStore s) async {
    final cap = double.tryParse(_capCtrl.text.replaceAll(',', '').trim());
    final ddRaw = double.tryParse(_maxDdCtrl.text.replaceAll('%', '').trim());
    final slRaw = double.tryParse(_stopCtrl.text.replaceAll('%', '').trim());
    final posCap = double.tryParse(_posCapCtrl.text.replaceAll('%', '').trim());
    final maxH = int.tryParse(_maxHoldCtrl.text.trim());
    if (cap == null || cap < 10000 || cap > 100000000) {
      s.showToast('请输入有效的实盘参考本金（¥10,000 ~ ¥100,000,000）', tone: 'error');
      return;
    }
    if (ddRaw == null || ddRaw.abs() < 1.0 || ddRaw.abs() > 60.0) {
      s.showToast('账户最大回撤红线幅度须在 1% ~ 60% 之间（支持填写 -12 或 12）', tone: 'error');
      return;
    }
    if (slRaw == null || slRaw.abs() < 1.0 || slRaw.abs() > 40.0) {
      s.showToast('单笔止损红线幅度须在 1% ~ 40% 之间（支持填写 -6 或 6）', tone: 'error');
      return;
    }
    if (posCap == null || posCap < 5 || posCap > 100) {
      s.showToast('单票仓位上限须在 5% ~ 100% 之间', tone: 'error');
      return;
    }
    if (maxH == null || maxH < 1 || maxH > 30) {
      s.showToast('最大持仓只数须在 1 ~ 30 只之间', tone: 'error');
      return;
    }
    final normDd = -ddRaw.abs();
    final normSl = -slRaw.abs();
    setState(() => _savingConstitution = true);
    final ok = await s.saveConstitution({
      'capital_yuan': cap,
      'max_drawdown_limit_pct': normDd,
      'single_trade_stop_pct': normSl,
      'single_position_cap_pct': posCap,
      'max_holdings': maxH,
    });
    if (mounted) {
      if (ok) {
        _lastSyncedUpdatedAt = '${s.constitution['updated_at'] ?? ''}';
        _maxDdCtrl.text = '$normDd';
        _stopCtrl.text = '$normSl';
      }
      setState(() => _savingConstitution = false);
    }
  }

  Future<void> _openCompilePreviewDialog(BuildContext context, StudioStore s, StudioPalette p) async {
    final compiled = await s.previewCompiledConstitutionPrompt();
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(15),
          side: BorderSide(color: p.brandAccentLine, width: 1.2),
        ),
        title: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                '👁 预览注入 AI 的完整宪法上下文（System Prompt）',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: p.textPrimary),
              ),
            ),
            IconButton(
              onPressed: () => Navigator.pop(ctx),
              icon: Icon(Icons.close_rounded, size: 18, color: p.textMuted),
            ),
          ],
        ),
        content: SizedBox(
          width: 640,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '以下为 AI 写策略、回测与投研时自动注入的真实宪法约束：',
                style: TextStyle(fontSize: 12, color: p.textSecondary, height: 1.45),
              ),
              const SizedBox(height: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: p.codeBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: p.borderStrong),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      compiled,
                      style: const TextStyle(
                        fontFamily: 'Consolas',
                        fontFamilyFallback: kStudioFontFallback,
                        fontSize: 11.8,
                        color: Color(0xFFE4E4E7),
                        height: 1.55,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
          FilledButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: compiled));
              s.showToast('✓ 已复制完整宪法上下文预览文本');
              Navigator.pop(ctx);
            },
            icon: const Icon(Icons.copy_rounded, size: 15),
            label: const Text('复制上下文'),
          ),
        ],
      ),
    );
  }

  Widget _buildConstitutionSection(BuildContext context, StudioPalette p, StudioStore s) {
    final c = s.constitution;
    _syncControllersFromStoreIfNeeded(c);
    final capNum = (c['capital_yuan'] as num?)?.toDouble() ?? 100000.0;
    final maxDd = (c['max_drawdown_limit_pct'] as num?)?.toDouble() ?? -12.0;
    final singleStop = (c['single_trade_stop_pct'] as num?)?.toDouble() ?? -6.0;
    final posCap = (c['single_position_cap_pct'] as num?)?.toDouble() ?? 25.0;
    final maxHold = (c['max_holdings'] as num?)?.toInt() ?? 5;
    final rawHorizon = '${c['holding_horizon'] ?? _horizonOptions[2]}';
    final horizon = _horizonOptions.contains(rawHorizon) ? rawHorizon : _horizonOptions[2];
    final rawStyles = c['preferred_styles'] ?? c['style_tags'];
    final styleTags = (rawStyles is List)
        ? rawStyles.map((e) => '$e').toList()
        : <String>['ETF 趋势轮动', '低波红利防守', '财报 PIT 排雷'];
    final forbidSt = (c['ban_st'] ?? c['forbid_st']) != false;
    final forbidBse = (c['ban_bse'] ?? c['forbid_bse'] ?? c['forbid_beijing']) == true;
    final forbidSubNew = c['ban_new_ipo_days'] is num
        ? (c['ban_new_ipo_days'] as num) > 0
        : (c['forbid_sub_new_60d'] != false);
    final blacklist = objects(c['blacklist']);
    final rules = objects(c['rules']);
    final activeRulesCnt = rules.where((r) => r['enabled'] != false).length;

    return StudioPanel(
      p: p,
      borderColor: p.brandAccentLine,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 标题栏 + 编译预览与保存按钮
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 5,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '📜 我的个人交易宪法',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: p.textPrimary),
                  ),
                  StudioInfoTip(p: p, message: 'SQLite 单一事实源，每次 AI 写策略、回测与投研均强制注入真实硬约束。'),
                  Text('$activeRulesCnt 条铁律 · ${blacklist.length} 只禁买', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.emerald)),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  StudioBtn(
                    p: p,
                    label: '👁 预览注入 AI 的完整宪法上下文',
                    onTap: () => _openCompilePreviewDialog(context, s, p),
                  ),
                  StudioBtn(
                    p: p,
                    label: _savingConstitution ? '保存中…' : '✓ 保存交易宪法参数',
                    variant: 'cta',
                    onTap: _savingConstitution ? null : () => _saveNumericConstitution(s),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 11),

          // 顶部 5 项当前生效宪法 KPI 速览（所有金额与百分比包裹 FittedBox + maxLines: 1 杜绝折行）
          Row(
            children: [
              Expanded(child: _constKpiTile(p, '实盘参考本金', _fmtYuan(capNum), '回测整手购买力基准', p.brandAccent)),
              const SizedBox(width: 8),
              Expanded(child: _constKpiTile(p, '账户最大回撤红线', '≤ -${maxDd.abs().toStringAsFixed(1)}%', '触线强制降仓/熔断', p.coral)),
              const SizedBox(width: 8),
              Expanded(child: _constKpiTile(p, '单笔止损红线', '≤ -${singleStop.abs().toStringAsFixed(1)}%', '截断单笔失控亏损', p.amber)),
              const SizedBox(width: 8),
              Expanded(child: _constKpiTile(p, '单票仓位上限', '≤ ${posCap.toStringAsFixed(0)}%', '防止单吊重仓暴露', p.emerald)),
              const SizedBox(width: 8),
              Expanded(child: _constKpiTile(p, '最大同时持仓', '$maxHold 只', horizon, p.violet)),
            ],
          ),
          const SizedBox(height: 12),

          // 参数编辑行：5 个数值框 + 持仓周期下拉
          LayoutBuilder(
            builder: (ctx, box) {
              final fieldItems = <Widget>[
                _numField(p, _capCtrl, '参考本金 (¥)', '100000'),
                _numField(p, _maxDdCtrl, '最大回撤红线 (%)', '12.0'),
                _numField(p, _stopCtrl, '单笔止损红线 (%)', '8.0'),
                _numField(p, _posCapCtrl, '单票仓位上限 (%)', '30.0'),
                _numField(p, _maxHoldCtrl, '最大持仓只数', '5'),
                DropdownButtonFormField<String>(
                  initialValue: horizon,
                  isExpanded: true,
                  isDense: true,
                  dropdownColor: p.surface,
                  style: TextStyle(fontSize: 12, color: p.textPrimary, fontWeight: FontWeight.w600),
                  decoration: InputDecoration(
                    labelText: '持仓周期偏好',
                    isDense: true,
                    filled: true,
                    fillColor: p.input,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  items: _horizonOptions
                      .map((h) => DropdownMenuItem(value: h, child: Text(h, overflow: TextOverflow.ellipsis)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) s.saveConstitution({'holding_horizon': v});
                  },
                ),
              ];
              if (box.maxWidth >= 1020) {
                return Row(
                  children: [
                    for (var i = 0; i < fieldItems.length; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      Expanded(flex: i == 5 ? 14 : 10, child: fieldItems[i]),
                    ],
                  ],
                );
              }
              return Column(
                children: [
                  Row(
                    children: [
                      Expanded(child: fieldItems[0]),
                      const SizedBox(width: 8),
                      Expanded(child: fieldItems[1]),
                      const SizedBox(width: 8),
                      Expanded(child: fieldItems[2]),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(child: fieldItems[3]),
                      const SizedBox(width: 8),
                      Expanded(child: fieldItems[4]),
                      const SizedBox(width: 8),
                      Expanded(flex: 2, child: fieldItems[5]),
                    ],
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 11),

          // 能力圈硬开关 + 主场风格标签
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: p.elevated,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.borderSubtle),
            ),
            child: Wrap(
              spacing: 14,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('能力圈硬开关：', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textSecondary)),
                    _hardToggleChip(
                      p,
                      label: '禁买 ST/*ST',
                      value: forbidSt,
                      onTap: () => s.saveConstitution({'ban_st': !forbidSt, 'forbid_st': !forbidSt}),
                    ),
                    _hardToggleChip(
                      p,
                      label: '禁买北交所',
                      value: forbidBse,
                      onTap: () => s.saveConstitution({'ban_bse': !forbidBse, 'forbid_bse': !forbidBse}),
                    ),
                    _hardToggleChip(
                      p,
                      label: '禁买上市不满 60 日次新',
                      value: forbidSubNew,
                      onTap: () => s.saveConstitution({
                        'ban_new_ipo_days': !forbidSubNew ? 60 : 0,
                        'forbid_sub_new_60d': !forbidSubNew,
                      }),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('主场风格：', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textMuted)),
                    ..._stylePresets.map((tag) {
                      final on = styleTags.contains(tag);
                      return InkWell(
                        onTap: () {
                          final next = List<String>.from(styleTags);
                          if (on) {
                            if (next.length > 1) next.remove(tag);
                          } else {
                            next.add(tag);
                          }
                          s.saveConstitution({'preferred_styles': next, 'style_tags': next});
                        },
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
                          decoration: BoxDecoration(
                            color: on ? p.violetSoft : p.surface,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: on ? p.violetLine : p.borderSubtle),
                          ),
                          child: Text(
                            on ? '✓ $tag' : '＋ $tag',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                              color: on ? p.violet : p.textSecondary,
                            ),
                          ),
                        ),
                      );
                    }),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 双列：左「禁买标的黑名单管理」 ｜ 右「个人实战踩坑铁律库」
          LayoutBuilder(
            builder: (ctx, box) {
              final blPane = _buildBlacklistPane(p, s, blacklist);
              final rulesPane = _buildRulesLibraryPane(p, s, rules);
              if (box.maxWidth >= 900) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 46, child: blPane),
                    const SizedBox(width: 12),
                    Expanded(flex: 54, child: rulesPane),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  blPane,
                  const SizedBox(height: 10),
                  rulesPane,
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _constKpiTile(StudioPalette p, String label, String val, String sub, Color accent) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8.5),
      decoration: BoxDecoration(
        color: p.elevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: p.textMuted)),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              val,
              maxLines: 1,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: accent,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: p.textSecondary)),
        ],
      ),
    );
  }

  Widget _numField(StudioPalette p, TextEditingController ctrl, String label, String hint) {
    return TextField(
      controller: ctrl,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700, color: p.textPrimary),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        isDense: true,
        filled: true,
        fillColor: p.input,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }

  Widget _hardToggleChip(
    StudioPalette p, {
    required String label,
    required bool value,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: value ? p.coralSoft.withValues(alpha: p.isDark ? 0.45 : 0.72) : p.input,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: value ? p.coralLine : p.borderStrong),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              value ? Icons.block_rounded : Icons.circle_outlined,
              size: 13.5,
              color: value ? p.coral : p.textMuted,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: value ? (p.isDark ? const Color(0xFFFECDD3) : p.coral) : p.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBlacklistPane(StudioPalette p, StudioStore s, List<JsonMap> blacklist) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.elevated,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Text('🚫 禁买标的黑名单', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: p.textPrimary)),
                  const SizedBox(width: 5),
                  StudioInfoTip(p: p, message: '命中黑名单的标的将在 AI 写策略、回测与影子盘调仓中自动拦截。'),
                ],
              ),
              Text('${blacklist.length} 只封禁', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: blacklist.isNotEmpty ? p.coral : p.textMuted)),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                flex: 4,
                child: TextField(
                  controller: _blSymCtrl,
                  style: TextStyle(fontSize: 12, color: p.textPrimary),
                  onChanged: (q) async {
                    final clean = q.trim();
                    if (clean.length < 2) {
                      if (_blSearchHits.isNotEmpty) setState(() => _blSearchHits = []);
                      return;
                    }
                    final hits = await s.searchSymbols(clean);
                    if (mounted) setState(() => _blSearchHits = hits.take(3).toList());
                  },
                  decoration: InputDecoration(
                    hintText: '代码/搜股',
                    isDense: true,
                    filled: true,
                    fillColor: p.input,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7.5),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _blNameCtrl,
                  style: TextStyle(fontSize: 12, color: p.textPrimary),
                  decoration: InputDecoration(
                    hintText: '名称 (可选)',
                    isDense: true,
                    filled: true,
                    fillColor: p.input,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7.5),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                flex: 4,
                child: TextField(
                  controller: _blReasonCtrl,
                  style: TextStyle(fontSize: 12, color: p.textPrimary),
                  decoration: InputDecoration(
                    hintText: '禁买原因',
                    isDense: true,
                    filled: true,
                    fillColor: p.input,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7.5),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              StudioBtn(
                p: p,
                label: '＋ 禁买',
                variant: 'coral',
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                onTap: () async {
                  final ok = await s.addConstitutionBlacklist(
                    symbol: _blSymCtrl.text,
                    name: _blNameCtrl.text,
                    reason: _blReasonCtrl.text,
                  );
                  if (ok && mounted) {
                    setState(() {
                      _blSymCtrl.clear();
                      _blNameCtrl.clear();
                      _blReasonCtrl.clear();
                      _blSearchHits = [];
                    });
                  }
                },
              ),
            ],
          ),
          if (_blSearchHits.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 5,
              children: _blSearchHits.map((hit) {
                final hSym = '${hit['symbol'] ?? ''}';
                final hName = '${hit['name'] ?? hSym}';
                return InkWell(
                  onTap: () {
                    setState(() {
                      _blSymCtrl.text = hSym;
                      _blNameCtrl.text = hName;
                      _blSearchHits = [];
                    });
                  },
                  borderRadius: BorderRadius.circular(99),
                  child: MiniTag.tone(p, '填入 $hName ($hSym)', 'cyan'),
                );
              }).toList(),
            ),
          ],
          const SizedBox(height: 8),
          if (blacklist.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text('暂无自定义禁买黑名单。', style: TextStyle(fontSize: 12, color: p.textMuted)),
            )
          else
            Wrap(
              spacing: 7,
              runSpacing: 6,
              children: blacklist.map((b) {
                final sym = '${b['symbol'] ?? ''}';
                final nm = '${b['name'] ?? sym}';
                final rsn = '${b['reason'] ?? ''}'.trim();
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
                  decoration: BoxDecoration(
                    color: p.coralSoft.withValues(alpha: p.isDark ? 0.35 : 0.65),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: p.coralLine),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          '$nm ($sym)${rsn.isNotEmpty ? ' · $rsn' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: p.textPrimary),
                        ),
                      ),
                      const SizedBox(width: 6),
                      InkWell(
                        onTap: () => s.removeConstitutionBlacklist(sym),
                        child: Icon(Icons.close_rounded, size: 14, color: p.coral),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }

  Widget _buildRulesLibraryPane(StudioPalette p, StudioStore s, List<JsonMap> rules) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.elevated,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Text('⚖ 个人实战铁律库', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: p.textPrimary)),
                  const SizedBox(width: 5),
                  StudioInfoTip(p: p, message: '支持手动立规与交割单复盘反哺，启用的铁律自动注入 AI System Prompt。'),
                ],
              ),
              Text('${rules.length} 条', style: TextStyle(fontSize: 12, color: p.textMuted)),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _ruleCtrl,
                  style: TextStyle(fontSize: 12, color: p.textPrimary),
                  onSubmitted: (_) async {
                    final ok = await s.addConstitutionRule(_ruleCtrl.text, source: '手动立规');
                    if (ok && mounted) _ruleCtrl.clear();
                  },
                  decoration: InputDecoration(
                    hintText: '输入个人交易铁律（如：连亏 2 笔次周减半仓）…',
                    isDense: true,
                    filled: true,
                    fillColor: p.input,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7.5),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ),
              const SizedBox(width: 7),
              StudioBtn(
                p: p,
                label: '＋ 新增铁律',
                variant: 'violet',
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                onTap: () async {
                  final ok = await s.addConstitutionRule(_ruleCtrl.text, source: '手动立规');
                  if (ok && mounted) _ruleCtrl.clear();
                },
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (rules.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text('暂无实战铁律，可手动添加或由交割单复盘采纳。', style: TextStyle(fontSize: 12, color: p.textMuted)),
            )
          else
            ...rules.take(6).map((r) {
              final rid = '${r['id'] ?? ''}';
              final txt = '${r['text'] ?? r['rule_text'] ?? r['content'] ?? ''}';
              final src = '${r['source'] ?? '手动立规'}';
              final enabled = r['enabled'] != false;
              final isFromLedger = src.contains('交割单');
              return Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6.5),
                decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: enabled ? (isFromLedger ? p.amberLine : p.violetLine) : p.borderSubtle),
                ),
                child: Row(
                  children: [
                    Text(
                      isFromLedger ? '复盘' : src,
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: isFromLedger ? p.amber : p.violet),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        txt,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: enabled ? p.textPrimary : p.textMuted,
                          decoration: enabled ? null : TextDecoration.lineThrough,
                        ),
                      ),
                    ),
                    Transform.scale(
                      scale: 0.72,
                      child: Switch(
                        value: enabled,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        onChanged: (v) => s.toggleConstitutionRule(rid, v),
                      ),
                    ),
                    InkWell(
                      onTap: () => s.deleteConstitutionRule(rid),
                      child: Icon(Icons.delete_outline_rounded, size: 15.5, color: p.coral),
                    ),
                  ],
                ),
              );
            }),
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
              // ==================== 第 0 段：支柱 ① 我的个人交易宪法（强制注入 AI 与回测硬约束） ====================
              _buildConstitutionSection(context, p, s),
              const SizedBox(height: 12),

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
                              Row(
                                children: [
                                  Text('多策略冲突仲裁链路', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: p.textPrimary)),
                                  const SizedBox(width: 6),
                                  StudioInfoTip(p: p, message: '纯代码确定性裁决：同标净额合并、反向信号对冲拦截，按上限等比裁顶。'),
                                ],
                              ),
                              Text('启用 $activeMods/${modules.length} 道防线', style: TextStyle(fontSize: 12, color: p.textMuted)),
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
                                                Text('暂无运行中策略', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                                const SizedBox(height: 4),
                                                Text('在策略库启动后自动接入', style: TextStyle(fontSize: 11.5, color: p.textMuted, height: 1.4)),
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
                                                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary),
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
                                        '同标净额合并\n反向信号拦截\n上限等比裁顶',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(fontSize: 11.5, color: p.textSecondary, height: 1.45),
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
                                      Text('✓ 校验通过', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.emerald)),
                                      const SizedBox(height: 6),
                                      Text('安全目标权重', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
                                      const SizedBox(height: 4),
                                      Text('净敞口 $netExpPct%\n现金缓冲 $cashBufPct%', style: TextStyle(fontSize: 12, color: p.textSecondary, height: 1.45)),
                                      const SizedBox(height: 6),
                                      InkWell(
                                        onTap: () => s.selectNav(5),
                                        child: Text('→ 影子账本 ↗', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: p.emerald)),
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
                              Text('敞口与回撤熔断水位', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: p.textPrimary)),
                              Text(gearName, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.emerald)),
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
                    StudioSectionHeader(
                      p: p,
                      title: '风控防线模块编排',
                      infoTip: '点击右上角开关可随时启停；支持 DIY 自建防线与一键删除。',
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
                            mainAxisExtent: 194,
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
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: active ? p.emerald : p.textPrimary),
          ),
          const SizedBox(height: 1),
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
                  Text('影子盘验收', style: TextStyle(fontSize: 11.5, color: p.textSecondary)),
                  Text('$acceptDays / 30 日', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: acceptDays >= 30 ? p.emerald : p.amber)),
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
            Text('新增风控防线模块', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.isDark ? const Color(0xFFEDE9FE) : p.brandAccent)),
            const SizedBox(height: 4),
            Text('添加集中度、冷静期等防线', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: p.textSecondary, height: 1.4)),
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
                  Text('方式 1 · 官方风控积木一键添加：', style: TextStyle(fontSize: 12, color: p.textMuted)),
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
                  Text('方式 2 · 自定义防线规则：', style: TextStyle(fontSize: 12, color: p.textMuted)),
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
