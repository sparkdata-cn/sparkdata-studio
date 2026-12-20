import 'package:flutter/material.dart';
import '../api.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import '../widgets/station_persona_dialog.dart';

/// 系统设置（与配置旅程 100% 同名同源、双向实时同步）：
/// - 左列：全局 AI 员工与工位设置（AI员工模型卡 + 策略工坊工位 + 投资研究工位）
/// - 右列：SparkData 官方账号设置 + 市场交易规则设置 + 消息推送配置
class SettingsPage extends StatefulWidget {
  final StudioStore store;
  final StudioPalette p;

  const SettingsPage({super.key, required this.store, required this.p});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _sdKeyCtrl = TextEditingController();
  final _whUrlCtrl = TextEditingController();
  bool _showKey = false;
  bool _showManualKeyBox = false;
  String _whChannel = 'feishu';
  bool _whInited = false;

  static const _vendorPresets = <({String label, String modelId, String baseUrl})>[
    (label: 'DeepSeek', modelId: 'deepseek-reasoner', baseUrl: 'https://api.deepseek.com/v1'),
    (label: 'Qwen 通义', modelId: 'qwen-max', baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1'),
    (label: 'Kimi 月之暗面', modelId: 'moonshot-v1-128k', baseUrl: 'https://api.moonshot.cn/v1'),
    (label: 'Gemini', modelId: 'gemini-2.5-pro', baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai'),
    (label: '智谱 GLM', modelId: 'glm-4-plus', baseUrl: 'https://open.bigmodel.cn/api/paas/v4'),
    (label: 'Ollama 本机', modelId: 'qwen2.5-coder:14b', baseUrl: 'http://127.0.0.1:11434/v1'),
  ];

  static const _moduleLabelMap = <String, String>{
    'basic': '基础行情',
    'financial': '财报与基本面',
    'index_sector': '指数与板块',
    'capital': '主力资金与交易',
    'valuation': '估值与因子',
    'fund': '基金与 ETF',
    'research': '机构一致预期',
    'intraday': '日内分时',
  };

  @override
  void initState() {
    super.initState();
    _syncWebhookFromStore();
    _bindCallbacks();
  }

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncWebhookFromStore();
    _bindCallbacks();
  }

  void _syncWebhookFromStore() {
    if (_whInited) return;
    final ch = '${widget.store.webhookConfig['channel'] ?? ''}'.trim();
    if (ch.isNotEmpty) {
      _whChannel = ch;
      _whInited = true;
    }
  }

  void _bindCallbacks() {
    widget.store.onSaveSettings = _saveQuickSettings;
  }

  Future<void> _saveQuickSettings() async {
    final s = widget.store;
    final keyText = _sdKeyCtrl.text.trim();
    final whUrl = _whUrlCtrl.text.trim();
    bool savedAny = false;
    if (keyText.isNotEmpty) {
      await s.saveSparkDataKey(keyText);
      if (mounted) _sdKeyCtrl.clear();
      savedAny = true;
    }
    if (whUrl.isNotEmpty) {
      final ok = await s.saveWebhookConfig(channel: _whChannel, url: whUrl, enabled: true);
      if (ok && mounted) _whUrlCtrl.clear();
      savedAny = true;
    }
    if (!savedAny) {
      s.showToast('当前各项修改均已自动实时保存并同步至配置旅程');
    }
  }

  @override
  void dispose() {
    widget.store.onSaveSettings = null;
    _sdKeyCtrl.dispose();
    _whUrlCtrl.dispose();
    super.dispose();
  }

  String _providerLabel(JsonMap pr) {
    final mid = '${pr['model_id'] ?? ''}'.trim();
    if (mid.isNotEmpty) return mid;
    return '${pr['name'] ?? '未命名模型'}'.trim();
  }

  bool _matchesProvider(String assigned, JsonMap pr) {
    final a = assigned.trim().toLowerCase();
    if (a.isEmpty) return false;
    final mid = '${pr['model_id'] ?? ''}'.trim().toLowerCase();
    final nm = '${pr['name'] ?? ''}'.trim().toLowerCase();
    final id = '${pr['id'] ?? ''}'.trim().toLowerCase();
    return a == mid || a == nm || a == id;
  }

  List<String> _findAssignedWorkstations(StudioStore s, JsonMap pr) {
    final hit = <String>[];
    final routes = s.roleRoutes;
    if (_matchesProvider('${routes['writer'] ?? ''}', pr)) {
      hit.add('策略工坊 · 1号工位：策略编辑员');
    }
    if (_matchesProvider('${routes['reviewer'] ?? ''}', pr)) {
      hit.add('策略工坊 · 2号工位：策略审查员');
    }
    if (_matchesProvider('${routes['optimizer'] ?? ''}', pr)) {
      hit.add('策略工坊 · 3号工位：优化精简员');
    }
    for (final exp in s.researchExperts) {
      if (_matchesProvider('${exp['model'] ?? ''}', pr)) {
        hit.add('投资研究 · ${exp['name'] ?? '研究员'}');
      }
    }
    return hit;
  }

  String _orchMode(StudioStore s) {
    final m = '${s.roleRoutes['orch_mode'] ?? 'dual'}'.trim();
    if (m == 'single' || m == 'dual' || m == 'multi') return m;
    return 'dual';
  }

  List<String> _modelChoices(StudioStore s) {
    final out = <String>[];
    for (final pr in s.providers) {
      final label = _providerLabel(pr);
      if (label.isNotEmpty && !out.contains(label)) out.add(label);
    }
    return out;
  }

  ({Color bg, Color border, Color dot, String label}) _statusVisual(StudioPalette p, String status) {
    if (status == 'passed') {
      return (
        bg: p.emeraldSoft.withValues(alpha: p.isDark ? 0.55 : 0.72),
        border: p.emeraldLine,
        dot: p.emerald,
        label: '已通过',
      );
    }
    if (status == 'failed') {
      return (
        bg: p.coralSoft.withValues(alpha: p.isDark ? 0.55 : 0.72),
        border: p.coralLine,
        dot: p.coral,
        label: '未通过',
      );
    }
    return (
      bg: p.amberSoft.withValues(alpha: p.isDark ? 0.48 : 0.72),
      border: p.amberLine,
      dot: p.amber,
      label: '未测试',
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final p = widget.p;

    return SingleChildScrollView(
      key: const Key('settings_page_scroll'),
      padding: const EdgeInsets.fromLTRB(22, 16, 22, 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1460),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 980;
              final leftCol = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildAiStaffCard(context, p, s),
                  const SizedBox(height: 14),
                  _buildStrategyWorkstationsCard(p, s),
                  const SizedBox(height: 14),
                  _buildResearchWorkstationsCard(context, p, s),
                ],
              );
              final rightCol = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildSparkDataAccountCard(p, s),
                  const SizedBox(height: 14),
                  _buildMarketRulesCard(context, p, s),
                  const SizedBox(height: 14),
                  _buildWebhookCard(p, s),
                ],
              );
              if (wide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 56, child: leftCol),
                    const SizedBox(width: 16),
                    Expanded(flex: 44, child: rightCol),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  leftCol,
                  const SizedBox(height: 14),
                  rightCol,
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // 卡片 1：全局 AI 员工设置（与配置旅程第 2 幕 100% 同名同源）
  // ===========================================================================
  Widget _buildAiStaffCard(BuildContext context, StudioPalette p, StudioStore s) {
    final providers = s.providers;

    return StudioPanel(
      key: const Key('settings_card_ai_staff'),
      p: p,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('AI员工', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: p.textPrimary)),
                  const SizedBox(width: 8),
                  MiniTag.tone(p, '${providers.length}/8 张模型卡', 'cyan'),
                  if (s.collabMode == 'manual') ...[
                    const SizedBox(width: 6),
                    MiniTag.tone(p, '人工模式休眠中', 'amber'),
                  ],
                ],
              ),
              Wrap(
                spacing: 7,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _miniLegendDot(p, p.coral, '未通过'),
                  _miniLegendDot(p, p.amber, '未测试'),
                  _miniLegendDot(p, p.emerald, '已通过'),
                  const SizedBox(width: 4),
                  StudioBtn(
                    p: p,
                    label: s.testingAllConnectivity
                        ? '测试中 (${s.testAllCompletedCount}/${s.testAllTotalCount})…'
                        : '⚡ 一键测试',
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
                    onTap: s.testingAllConnectivity ? null : () => s.runConcurrentConnectivityCheck(),
                  ),
                  StudioBtn(
                    p: p,
                    label: '↺ 恢复默认',
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
                    onTap: () => s.resetDefaultProviders(),
                  ),
                  StudioBtn(
                    key: const Key('settings_add_model_btn'),
                    p: p,
                    label: '＋ 添加模型卡',
                    variant: 'cta',
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5.5),
                    onTap: () {
                      if (providers.length >= 8) {
                        s.showToast('最多支持配置 8 张模型卡，请先删除不需要的模型卡');
                        return;
                      }
                      _openAddModelDialog(context, s, p);
                    },
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (providers.isEmpty)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 20),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: p.elevated,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: p.borderSubtle),
              ),
              child: Text('暂无模型卡，点右上角「＋ 添加模型卡」添加', style: TextStyle(fontSize: 13, color: p.textMuted)),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final cols = constraints.maxWidth >= 560 ? 2 : 1;
                final rows = (providers.length / cols).ceil();
                return Column(
                  children: [
                    for (int r = 0; r < rows; r++) ...[
                      if (r > 0) const SizedBox(height: 10),
                      Row(
                        children: [
                          for (int c = 0; c < cols; c++) ...[
                            if (c > 0) const SizedBox(width: 10),
                            Expanded(
                              child: r * cols + c < providers.length
                                  ? _buildModelCardTile(context, p, s, providers[r * cols + c])
                                  : const SizedBox.shrink(),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ],
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildModelCardTile(BuildContext context, StudioPalette p, StudioStore s, JsonMap pr) {
    final pid = '${pr['id'] ?? ''}';
    final label = _providerLabel(pr);
    final st = s.resolveProviderStatus(pr);
    final vis = _statusVisual(p, st.status);
    final isPinging = s.pingingProviderIds.contains(pid);

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: vis.bg,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: vis.border, width: 1.15),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: p.textPrimary),
                ),
              ),
              const SizedBox(width: 6),
              _trafficLamp(p, st.status, isPinging: isPinging),
              const SizedBox(width: 4),
              InkWell(
                onTap: () => _handleDeleteModelCard(context, s, p, pr),
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: Icon(Icons.close_rounded, size: 15, color: p.textMuted),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              StudioBtn(
                p: p,
                label: '配置',
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                onTap: () => _openConfigureModelDialog(context, s, p, pr),
              ),
              const SizedBox(width: 6),
              StudioBtn(
                p: p,
                label: isPinging ? '测试中…' : '测试',
                variant: st.status == 'passed' ? 'green' : 'default',
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                onTap: isPinging ? null : () => s.pingProvider(pid),
              ),
              const Spacer(),
              Text(
                isPinging ? '测试中' : vis.label,
                style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700, color: vis.dot),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _trafficLamp(StudioPalette p, String status, {required bool isPinging}) {
    final redOn = !isPinging && status == 'failed';
    final yellowOn = isPinging || (status != 'passed' && status != 'failed');
    final greenOn = !isPinging && status == 'passed';
    Widget dot(Color col, bool on) => Container(
          width: 7.5,
          height: 7.5,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: on ? col : col.withValues(alpha: 0.2),
            boxShadow: on ? [BoxShadow(color: col.withValues(alpha: 0.7), blurRadius: 5)] : null,
          ),
        );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 3.5),
      decoration: BoxDecoration(
        color: p.isDark ? const Color(0x80030712) : p.surface,
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          dot(p.coral, redOn),
          const SizedBox(width: 3.5),
          dot(p.amber, yellowOn),
          const SizedBox(width: 3.5),
          dot(p.emerald, greenOn),
        ],
      ),
    );
  }

  // ===========================================================================
  // 卡片 2：策略工坊工位（与配置旅程第 2 幕左区 100% 拉齐）
  // ===========================================================================
  Widget _buildStrategyWorkstationsCard(StudioPalette p, StudioStore s) {
    final routes = s.roleRoutes;
    final orchMode = _orchMode(s);
    final forbidSame = routes['forbid_same_family'] != false;
    final choices = _modelChoices(s);

    Widget modeTab(String mode, String label) {
      final active = orchMode == mode;
      return InkWell(
        onTap: () => s.saveRoleRoutes({...routes, 'orch_mode': mode}, silentToast: true),
        borderRadius: BorderRadius.circular(7),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: active ? p.cyanSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: active ? p.cyanLine : Colors.transparent),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.2,
              fontWeight: active ? FontWeight.w800 : FontWeight.w600,
              color: active ? p.brandAccent : p.textSecondary,
            ),
          ),
        ),
      );
    }

    return StudioPanel(
      key: const Key('settings_card_workshop_slots'),
      p: p,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('策略工坊工位', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: p.elevated,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: p.borderSubtle),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    modeTab('single', '单工位'),
                    modeTab('dual', '红蓝对抗'),
                    modeTab('multi', '三工位'),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _buildWorkstationRow(
            p: p,
            s: s,
            slot: 'writer',
            badge: '蓝队',
            badgeColor: p.brandAccent,
            title: '1号工位：策略编辑员',
            desc: '把买卖想法写成自动交易规则，不断打磨改进',
            currentValue: '${routes['writer'] ?? ''}'.trim(),
            choices: choices,
            onChanged: (v) => s.saveRoleRoutes({...routes, 'writer': v}),
          ),
          if (orchMode == 'dual' || orchMode == 'multi') ...[
            const SizedBox(height: 9),
            _buildWorkstationRow(
              p: p,
              s: s,
              slot: 'reviewer',
              badge: '红队',
              badgeColor: p.coral,
              title: '2号工位：策略审查员',
              desc: '专门挑刺找毛病，查清有没有偷看后市、纸面假赚钱的坑',
              currentValue: '${routes['reviewer'] ?? ''}'.trim(),
              choices: choices,
              onChanged: (v) => s.saveRoleRoutes({...routes, 'reviewer': v}),
            ),
          ],
          if (orchMode == 'multi') ...[
            const SizedBox(height: 9),
            _buildWorkstationRow(
              p: p,
              s: s,
              slot: 'optimizer',
              badge: '精简',
              badgeColor: p.emerald,
              title: '3号工位：优化精简员',
              desc: '去掉多余条件，让策略在真实行情里更稳更扛跌',
              currentValue: '${routes['optimizer'] ?? ''}'.trim(),
              choices: choices,
              onChanged: (v) => s.saveRoleRoutes({...routes, 'optimizer': v}),
            ),
          ],
          if (orchMode != 'single') ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: p.elevated,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: p.borderSubtle),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('禁止同一家 AI 自写自查（防互相护短）', style: TextStyle(fontSize: 12.6, fontWeight: FontWeight.w700, color: p.textPrimary)),
                  Switch(
                    value: forbidSame,
                    onChanged: (v) => s.saveRoleRoutes({...routes, 'forbid_same_family': v}),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildWorkstationRow({
    required StudioPalette p,
    required StudioStore s,
    required String slot,
    required String badge,
    required Color badgeColor,
    required String title,
    required String desc,
    required String currentValue,
    required List<String> choices,
    required ValueChanged<String> onChanged,
  }) {
    final allOpts = <String>['', ...choices];
    if (currentValue.isNotEmpty && !allOpts.contains(currentValue)) {
      allOpts.add(currentValue);
    }
    final st = currentValue.isNotEmpty ? s.resolveModelNameStatus(currentValue) : null;
    final dotCol = st == null
        ? p.textMuted
        : (st.status == 'passed' ? p.emerald : (st.status == 'failed' ? p.coral : p.amber));

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: p.elevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: badgeColor.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: badgeColor.withValues(alpha: 0.48)),
            ),
            child: Text(badge, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: badgeColor)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
                const SizedBox(height: 2),
                Text(desc, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: p.textSecondary)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          StudioDot(color: dotCol, size: 7, glow: st?.status == 'passed'),
          const SizedBox(width: 8),
          SizedBox(
            width: 184,
            child: DropdownButtonFormField<String>(
              key: ValueKey('ws_${title}_$currentValue'),
              initialValue: currentValue,
              isExpanded: true,
              isDense: true,
              dropdownColor: p.surface,
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: p.input,
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7.5),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              ),
              items: allOpts.map((opt) {
                if (opt.isEmpty) {
                  return DropdownMenuItem<String>(
                    value: '',
                    child: Text('空工位（未安排）', style: TextStyle(fontSize: 12.2, color: p.textMuted)),
                  );
                }
                final mst = s.resolveModelNameStatus(opt);
                final c = mst.status == 'passed' ? p.emerald : (mst.status == 'failed' ? p.coral : p.amber);
                return DropdownMenuItem<String>(
                  value: opt,
                  child: Row(
                    children: [
                      StudioDot(color: c, size: 6.5),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          opt,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700, color: p.textPrimary),
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
              onChanged: (v) {
                if (v != null) onChanged(v);
              },
            ),
          ),
          if (s.collabMode != 'manual') ...[
            const SizedBox(width: 8),
            StationPersonaGearButton(
              key: Key('settings_persona_btn_$slot'),
              p: p,
              hasCustomPersona: s.workshopSlotHasCustomPersona(slot),
              size: 28,
              onTap: () => showWorkshopStationPersonaDialog(
                context,
                p,
                s,
                slot: slot,
                roleName: title,
                assignedModel: currentValue,
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ===========================================================================
  // 卡片 3：投资研究工位（与配置旅程第 2 幕右区 100% 拉齐）
  // ===========================================================================
  Widget _buildResearchWorkstationsCard(BuildContext context, StudioPalette p, StudioStore s) {
    final experts = s.researchExperts;
    final choices = _modelChoices(s);
    final assignedCnt = experts.where((e) => '${e['model'] ?? ''}'.trim().isNotEmpty).length;

    return StudioPanel(
      key: const Key('settings_card_research_slots'),
      p: p,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('投资研究工位', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
              const SizedBox(width: 8),
              MiniTag.tone(p, '$assignedCnt/${experts.length} 已上岗', assignedCnt > 0 ? 'green' : 'muted'),
              const Spacer(),
              StudioBtn(
                key: const Key('settings_add_expert_btn'),
                p: p,
                label: '＋ 新增工位',
                variant: 'violet',
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5.5),
                onTap: () => _openAddExpertDialog(context, s, p),
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (int i = 0; i < experts.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            _buildResearchExpertRow(p, s, experts[i], choices),
          ],
        ],
      ),
    );
  }

  Widget _buildResearchExpertRow(StudioPalette p, StudioStore s, JsonMap exp, List<String> choices) {
    final expId = '${exp['id'] ?? ''}';
    final name = '${exp['name'] ?? '研究员'}';
    final desc = '${exp['role_desc'] ?? ''}'.trim();
    final enabled = exp['enabled'] != false;
    final curModel = '${exp['model'] ?? ''}'.trim();
    final reqMod = '${exp['required_module'] ?? 'basic'}';
    final modName = _moduleLabelMap[reqMod] ?? reqMod;
    final isBuiltin = exp['builtin'] == true;

    final allOpts = <String>['', ...choices];
    if (curModel.isNotEmpty && !allOpts.contains(curModel)) {
      allOpts.add(curModel);
    }
    final st = curModel.isNotEmpty ? s.resolveModelNameStatus(curModel) : null;
    final dotCol = st == null
        ? p.textMuted
        : (st.status == 'passed' ? p.emerald : (st.status == 'failed' ? p.coral : p.amber));

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: p.elevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: enabled ? p.borderSubtle : p.borderSubtle.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Switch(
            value: enabled,
            onChanged: (v) => s.toggleResearchExpert(expId, v),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.4,
                          fontWeight: FontWeight.w800,
                          color: enabled ? p.textPrimary : p.textMuted,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    MiniTag.tone(p, modName, reqMod == 'basic' ? 'green' : 'cyan'),
                  ],
                ),
                if (desc.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(desc, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.8, color: p.textSecondary)),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          StudioDot(color: dotCol, size: 7, glow: st?.status == 'passed'),
          const SizedBox(width: 8),
          SizedBox(
            width: 176,
            child: DropdownButtonFormField<String>(
              key: ValueKey('exp_${expId}_$curModel'),
              initialValue: curModel,
              isExpanded: true,
              isDense: true,
              dropdownColor: p.surface,
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: p.input,
                contentPadding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              ),
              items: allOpts.map((opt) {
                if (opt.isEmpty) {
                  return DropdownMenuItem<String>(
                    value: '',
                    child: Text('空工位（未安排）', style: TextStyle(fontSize: 12, color: p.textMuted)),
                  );
                }
                final mst = s.resolveModelNameStatus(opt);
                final c = mst.status == 'passed' ? p.emerald : (mst.status == 'failed' ? p.coral : p.amber);
                return DropdownMenuItem<String>(
                  value: opt,
                  child: Row(
                    children: [
                      StudioDot(color: c, size: 6.5),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          opt,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary),
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
              onChanged: (v) {
                if (v != null) s.updateResearchExpertModel(expId, v);
              },
            ),
          ),
          if (s.collabMode != 'manual') ...[
            const SizedBox(width: 8),
            StationPersonaGearButton(
              key: Key('settings_persona_btn_exp_$expId'),
              p: p,
              hasCustomPersona: s.researchExpertHasCustomPersona(exp),
              size: 28,
              onTap: () => showResearchExpertPersonaDialog(
                context,
                p,
                s,
                expert: exp,
              ),
            ),
          ],
          if (!isBuiltin) ...[
            const SizedBox(width: 6),
            InkWell(
              onTap: () => s.deleteResearchExpert(expId),
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(Icons.delete_outline_rounded, size: 17, color: p.coral),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ===========================================================================
  // 卡片 4：SparkData 官方账号设置（与配置旅程第 3 幕「连接好数据」100% 拉齐）
  // ===========================================================================
  Widget _buildSparkDataAccountCard(StudioPalette p, StudioStore s) {
    final isOAuth = s.isOAuthAuthenticated;
    final isAuthed = s.isMarketAuthenticated;
    final modules = objects(s.dataHub['modules']);
    final totalMod = modules.isEmpty ? 8 : modules.length;
    final unlockedCnt = modules.isEmpty
        ? ((s.datasourceHealth['unlocked_count'] as num?)?.toInt() ?? 1)
        : modules.where((m) => m['unlocked'] == true).length;

    return StudioPanel(
      key: const Key('settings_card_sparkdata_account'),
      p: p,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('SparkData 官方账号', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: p.textPrimary)),
              const SizedBox(width: 8),
              MiniTag.tone(
                p,
                isOAuth ? '已授权' : (isAuthed ? 'Key 已连通' : '免费试用中'),
                isAuthed ? 'green' : 'amber',
              ),
              const Spacer(),
              StudioBtn(
                p: p,
                label: s.testingAllConnectivity ? '测试中…' : '⚡ 一键测试',
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
                onTap: s.testingAllConnectivity ? null : () => s.runConcurrentConnectivityCheck(),
              ),
            ],
          ),
          const SizedBox(height: 12),

          Container(
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: isAuthed ? p.emeraldSoft.withValues(alpha: p.isDark ? 0.35 : 0.65) : p.elevated,
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: isAuthed ? p.emeraldLine : p.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    StudioDot(color: isAuthed ? p.emerald : p.amber, size: 8, glow: isAuthed),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isOAuth
                            ? '已授权 SparkData 账号${s.authTenantShort.isNotEmpty ? '（${s.authTenantShort}）' : ''}'
                            : (isAuthed ? '已通过本机 API Key 连通 SparkData' : '未授权账号 · 当前使用基础免费行情'),
                        style: TextStyle(fontSize: 13.4, fontWeight: FontWeight.w800, color: p.textPrimary),
                      ),
                    ),
                    Text(
                      '$unlockedCnt/$totalMod 数据包',
                      style: TextStyle(
                        fontSize: 12.2,
                        fontWeight: FontWeight.w800,
                        color: isAuthed ? p.emerald : p.amber,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 7,
                  children: [
                    if (!isOAuth)
                      StudioBtn(
                        p: p,
                        label: '🔑 SparkData 数据源账号授权',
                        variant: 'cta',
                        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7.5),
                        onTap: () => s.startOAuthLogin(openBrowser: true, preservePendingResume: false),
                      ),
                    if (isOAuth) ...[
                      StudioBtn(
                        p: p,
                        label: s.refreshingEntitlements ? '刷新中…' : '🔄 刷新权限',
                        variant: 'cta',
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6.5),
                        onTap: s.refreshingEntitlements ? null : () => s.refreshEntitlementsAndResume(),
                      ),
                      StudioBtn(
                        p: p,
                        label: '管理订阅 ↗',
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6.5),
                        onTap: () => s.openExternalOfficialUrl('https://spark-data.cn/plans'),
                      ),
                      StudioBtn(
                        p: p,
                        label: '退出账号',
                        variant: 'coral',
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6.5),
                        onTap: () => s.logoutOAuth(),
                      ),
                    ] else
                      StudioBtn(
                        p: p,
                        label: '查看数据包方案 ↗',
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7.5),
                        onTap: () => s.openExternalOfficialUrl('https://spark-data.cn/plans'),
                      ),
                    StudioBtn(
                      p: p,
                      label: _showManualKeyBox ? '收起手动 Key' : '手动填 API Key',
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      onTap: () => setState(() => _showManualKeyBox = !_showManualKeyBox),
                    ),
                  ],
                ),
                if (_showManualKeyBox) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _sdKeyCtrl,
                          obscureText: !_showKey,
                          style: TextStyle(fontSize: 12.5, color: p.textPrimary),
                          decoration: InputDecoration(
                            hintText: s.hasManualMarketKey ? '已保存手动 Key（输入新 Key 覆盖）' : '输入 SPARKDATA_API_KEY…',
                            hintStyle: TextStyle(fontSize: 12, color: p.textMuted),
                            filled: true,
                            fillColor: p.input,
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                            suffixIcon: IconButton(
                              icon: Icon(_showKey ? Icons.visibility_off : Icons.visibility, size: 16, color: p.textSecondary),
                              onPressed: () => setState(() => _showKey = !_showKey),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      StudioBtn(
                        p: p,
                        label: '验证保存',
                        variant: 'cta',
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                        onTap: () async {
                          final v = _sdKeyCtrl.text.trim();
                          if (v.isEmpty) {
                            s.showToast('请输入有效的 SPARKDATA_API_KEY 后再保存');
                            return;
                          }
                          await s.saveSparkDataKey(v);
                          if (mounted) _sdKeyCtrl.clear();
                        },
                      ),
                      if (s.hasManualMarketKey) ...[
                        const SizedBox(width: 6),
                        StudioBtn(
                          p: p,
                          label: '清除',
                          variant: 'coral',
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 9),
                          onTap: () async {
                            await s.saveSparkDataKey('', clearKey: true);
                            if (mounted) _sdKeyCtrl.clear();
                          },
                        ),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          ),

          if (modules.isNotEmpty) ...[
            const SizedBox(height: 11),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: modules.map((m) {
                final unlocked = m['unlocked'] == true;
                final enabled = m['enabled'] == true;
                final code = '${m['code'] ?? ''}';
                final name = '${m['name'] ?? _moduleLabelMap[code] ?? code}';
                final active = unlocked && enabled;
                return InkWell(
                  onTap: () {
                    if (!unlocked) {
                      s.openExternalOfficialUrl('https://spark-data.cn/plans?product=module:$code');
                    } else {
                      s.toggleDataHubModule(code, !enabled, moduleNameFallback: name);
                    }
                  },
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                    decoration: BoxDecoration(
                      color: active ? p.emeraldSoft : p.elevated,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: active ? p.emeraldLine : p.borderSubtle),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        StudioDot(color: active ? p.emerald : (unlocked ? p.amber : p.textMuted), size: 6),
                        const SizedBox(width: 5),
                        Text(
                          unlocked ? name : '$name · 接通',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: active ? p.emerald : p.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }

  // ===========================================================================
  // 卡片 5：市场交易规则设置（唯一卡片，零重复）
  // ===========================================================================
  Widget _buildMarketRulesCard(BuildContext context, StudioPalette p, StudioStore s) {
    final profiles = s.marketProfiles;

    return StudioPanel(
      key: const Key('settings_card_market_rules'),
      p: p,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('市场交易规则', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
              const Spacer(),
              StudioBtn(
                p: p,
                label: '＋ 新增规则',
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
                onTap: () => _openAddProfileDialog(context, s, p),
              ),
            ],
          ),
          const SizedBox(height: 11),
          for (int i = 0; i < profiles.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            Builder(
              builder: (_) {
                final mp = profiles[i];
                final mpId = '${mp['id'] ?? ''}';
                final active = mp['active'] == true;
                final builtin = mp['builtin'] == true;
                final t1 = mp['t_plus_one'] != false;
                final lot = (mp['lot_size'] as num?)?.toInt() ?? 100;
                final limit = (mp['main_limit_pct'] as num?)?.toDouble() ?? 10.0;
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: active ? p.emeraldSoft.withValues(alpha: p.isDark ? 0.35 : 0.65) : p.elevated,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: active ? p.emeraldLine : p.borderSubtle),
                  ),
                  child: Row(
                    children: [
                      StudioDot(color: active ? p.emerald : p.textMuted, size: 7, glow: active),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('${mp['name'] ?? '中国 A 股标准规则'}', style: TextStyle(fontSize: 13.4, fontWeight: FontWeight.w800, color: p.textPrimary)),
                            const SizedBox(height: 2),
                            Text(
                              '${t1 ? 'T+1' : 'T+0'} · 最小 $lot 股 · 涨跌停 ±${limit.toStringAsFixed(0)}%',
                              style: TextStyle(fontSize: 12, color: p.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      if (active)
                        MiniTag.tone(p, '生效中', 'green')
                      else ...[
                        StudioBtn(
                          p: p,
                          label: '设为生效',
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                          onTap: () => s.activateMarketProfile(mpId),
                        ),
                        if (!builtin) ...[
                          const SizedBox(width: 6),
                          InkWell(
                            onTap: () => s.deleteMarketProfile(mpId),
                            borderRadius: BorderRadius.circular(6),
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: Icon(Icons.delete_outline_rounded, size: 17, color: p.coral),
                            ),
                          ),
                        ],
                      ],
                    ],
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  // ===========================================================================
  // 卡片 6：消息推送配置（飞书 / 钉钉 / 企业微信）
  // ===========================================================================
  Widget _buildWebhookCard(StudioPalette p, StudioStore s) {
    final wh = s.webhookConfig;
    final whEnabled = wh['enabled'] == true;
    final whConfigured = wh['configured'] == true;
    final whMasked = '${wh['masked_url'] ?? ''}'.trim();
    final curChannel = const ['feishu', 'dingtalk', 'wecom', 'custom'].contains(_whChannel) ? _whChannel : 'feishu';

    const channels = <(String, String)>[
      ('feishu', '飞书'),
      ('dingtalk', '钉钉'),
      ('wecom', '企业微信'),
      ('custom', '自定义'),
    ];

    return StudioPanel(
      key: const Key('settings_card_webhook'),
      p: p,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('消息推送配置', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
              const SizedBox(width: 8),
              MiniTag.tone(
                p,
                whEnabled && whConfigured ? '已开启' : (whConfigured ? '已暂停' : '未配置'),
                whEnabled && whConfigured ? 'green' : 'muted',
              ),
              const Spacer(),
              Switch(
                value: whEnabled,
                onChanged: (v) => s.saveWebhookConfig(enabled: v),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: channels.map((ch) {
              final on = curChannel == ch.$1;
              return InkWell(
                onTap: () => setState(() => _whChannel = ch.$1),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5.5),
                  decoration: BoxDecoration(
                    color: on ? p.cyanSoft : p.elevated,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: on ? p.cyanLine : p.borderSubtle),
                  ),
                  child: Text(
                    ch.$2,
                    style: TextStyle(
                      fontSize: 12.2,
                      fontWeight: on ? FontWeight.w800 : FontWeight.w600,
                      color: on ? p.brandAccent : p.textSecondary,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _whUrlCtrl,
            style: TextStyle(fontSize: 12.5, color: p.textPrimary),
            decoration: InputDecoration(
              hintText: whConfigured && whMasked.isNotEmpty
                  ? '已保存：$whMasked（输入新地址覆盖）'
                  : '粘贴飞书 / 钉钉 / 企业微信机器人 Webhook 地址…',
              hintStyle: TextStyle(fontSize: 12, color: p.textMuted),
              filled: true,
              fillColor: p.input,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 7,
            children: [
              StudioBtn(
                p: p,
                label: '保存推送配置',
                variant: 'cta',
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                onTap: () async {
                  final ok = await s.saveWebhookConfig(
                    channel: curChannel,
                    url: _whUrlCtrl.text.trim().isEmpty ? null : _whUrlCtrl.text.trim(),
                    enabled: true,
                  );
                  if (ok && mounted) _whUrlCtrl.clear();
                },
              ),
              StudioBtn(
                p: p,
                label: '📤 测试推送',
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                onTap: () => s.testWebhook(
                  channel: curChannel,
                  url: _whUrlCtrl.text.trim().isEmpty ? null : _whUrlCtrl.text.trim(),
                ),
              ),
              if (whConfigured)
                StudioBtn(
                  p: p,
                  label: '清除配置',
                  variant: 'coral',
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  onTap: () async {
                    await s.saveWebhookConfig(clearUrl: true, enabled: false);
                    if (mounted) _whUrlCtrl.clear();
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _miniLegendDot(StudioPalette p, Color col, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        StudioDot(color: col, size: 6.5),
        const SizedBox(width: 4),
        Text(label, style: TextStyle(fontSize: 11.8, color: p.textSecondary, fontWeight: FontWeight.w600)),
      ],
    );
  }

  // ===========================================================================
  // 弹窗：删除已上岗模型卡（与配置旅程第 2 幕一致的二次确认）
  // ===========================================================================
  Future<void> _handleDeleteModelCard(BuildContext context, StudioStore s, StudioPalette p, JsonMap pr) async {
    final pid = '${pr['id'] ?? ''}';
    final label = _providerLabel(pr);
    final assigned = _findAssignedWorkstations(s, pr);
    if (assigned.isEmpty) {
      await s.deleteProvider(pid, label);
      return;
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: p.coralLine),
        ),
        title: Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: p.coral, size: 22),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '删除已上岗的模型卡「$label」？',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: p.textPrimary),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '该模型卡已配置到以下工位，删除后这些工位将同步清空：',
                style: TextStyle(fontSize: 12.8, color: p.textSecondary, height: 1.5),
              ),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: p.coralSoft,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: p.coralLine),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: assigned
                      .map((slot) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Text('• $slot', style: TextStyle(fontSize: 12.4, fontWeight: FontWeight.w700, color: p.textPrimary)),
                          ))
                      .toList(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认删除并清空工位'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await s.deleteProvider(pid, label);
    }
  }

  // ===========================================================================
  // 弹窗：配置单张模型卡（模型 ID 名称 + 接口 + API-KEY）
  // ===========================================================================
  Future<void> _openConfigureModelDialog(BuildContext context, StudioStore s, StudioPalette p, JsonMap pr) async {
    final pid = '${pr['id'] ?? ''}';
    final isLocal = pr['is_local'] == true;
    final keyConfigured = pr['key_configured'] == true;
    final midCtrl = TextEditingController(text: _providerLabel(pr));
    final urlCtrl = TextEditingController(text: '${pr['base_url'] ?? ''}');
    final keyCtrl = TextEditingController();
    bool obscureKey = true;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: p.surface,
          title: Text('配置模型卡', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: p.textPrimary)),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: midCtrl,
                  decoration: const InputDecoration(labelText: '模型 ID 名称', hintText: '例如 deepseek-reasoner / qwen-max'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: urlCtrl,
                  decoration: const InputDecoration(labelText: '接口地址 (Base URL)', hintText: 'https://api.deepseek.com/v1'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: keyCtrl,
                  obscureText: obscureKey,
                  decoration: InputDecoration(
                    labelText: isLocal ? 'API-KEY（本机可留空）' : 'API-KEY（仅存本机）',
                    hintText: keyConfigured ? '已保存 ${pr['key_mask'] ?? ''} · 留空保持不变' : 'sk-...',
                    suffixIcon: IconButton(
                      icon: Icon(obscureKey ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 17),
                      onPressed: () => setDlg(() => obscureKey = !obscureKey),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            if (!isLocal && keyConfigured)
              TextButton(
                onPressed: () async {
                  Navigator.pop(ctx);
                  await s.updateProviderCredentials(pid, clearKey: true);
                },
                child: Text('清除 Key', style: TextStyle(color: p.coral)),
              ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            OutlinedButton(
              onPressed: () async {
                final mid = midCtrl.text.trim();
                final url = urlCtrl.text.trim();
                if (mid.isEmpty || url.isEmpty) return;
                Navigator.pop(ctx);
                await s.updateProviderCredentials(
                  pid,
                  modelId: mid,
                  baseUrl: url,
                  apiKey: keyCtrl.text.trim().isEmpty ? null : keyCtrl.text.trim(),
                );
              },
              child: const Text('仅保存'),
            ),
            FilledButton(
              onPressed: () async {
                final mid = midCtrl.text.trim();
                final url = urlCtrl.text.trim();
                if (mid.isEmpty || url.isEmpty) return;
                Navigator.pop(ctx);
                final ok = await s.updateProviderCredentials(
                  pid,
                  modelId: mid,
                  baseUrl: url,
                  apiKey: keyCtrl.text.trim().isEmpty ? null : keyCtrl.text.trim(),
                );
                if (ok) {
                  await s.pingProvider(pid);
                }
              },
              child: const Text('保存并测试'),
            ),
          ],
        ),
      ),
    );
    midCtrl.dispose();
    urlCtrl.dispose();
    keyCtrl.dispose();
  }

  // ===========================================================================
  // 弹窗：添加新模型卡（带主流厂商一键预设）
  // ===========================================================================
  Future<void> _openAddModelDialog(BuildContext context, StudioStore s, StudioPalette p) async {
    final midCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    final keyCtrl = TextEditingController();
    bool obscureKey = true;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: p.surface,
          title: Text('添加模型卡', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: p.textPrimary)),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 7,
                  runSpacing: 7,
                  children: _vendorPresets.map((vp) {
                    final picked = midCtrl.text.trim() == vp.modelId;
                    return InkWell(
                      onTap: () => setDlg(() {
                        midCtrl.text = vp.modelId;
                        urlCtrl.text = vp.baseUrl;
                      }),
                      borderRadius: BorderRadius.circular(7),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
                        decoration: BoxDecoration(
                          color: picked ? p.cyanSoft : p.elevated,
                          borderRadius: BorderRadius.circular(7),
                          border: Border.all(color: picked ? p.cyanLine : p.borderSubtle),
                        ),
                        child: Text(
                          vp.label,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: picked ? p.brandAccent : p.textSecondary,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: midCtrl,
                  decoration: const InputDecoration(labelText: '模型 ID 名称', hintText: '例如 moonshot-v1-128k / gemini-2.5-pro'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: urlCtrl,
                  decoration: const InputDecoration(labelText: '接口地址 (Base URL)', hintText: 'https://api.moonshot.cn/v1'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: keyCtrl,
                  obscureText: obscureKey,
                  decoration: InputDecoration(
                    labelText: 'API-KEY（可先留空）',
                    hintText: 'sk-...',
                    suffixIcon: IconButton(
                      icon: Icon(obscureKey ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 17),
                      onPressed: () => setDlg(() => obscureKey = !obscureKey),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () async {
                final mid = midCtrl.text.trim();
                final url = urlCtrl.text.trim();
                if (mid.isEmpty || url.isEmpty) {
                  s.showToast('请填写模型 ID 与接口地址');
                  return;
                }
                Navigator.pop(ctx);
                await s.addProvider(mid, url, mid, keyCtrl.text.trim());
              },
              child: const Text('确认添加'),
            ),
          ],
        ),
      ),
    );
    midCtrl.dispose();
    urlCtrl.dispose();
    keyCtrl.dispose();
  }

  // ===========================================================================
  // 弹窗：投资研究新增工位（同步至配置旅程第 2 幕与投资研究页）
  // ===========================================================================
  Future<void> _openAddExpertDialog(BuildContext context, StudioStore s, StudioPalette p) async {
    final nameCtrl = TextEditingController();
    final roleCtrl = TextEditingController();
    final choices = ['', ..._modelChoices(s)];
    String model = '';
    String reqModule = 'basic';
    const modChoices = <(String, String)>[
      ('basic', '基础行情'),
      ('financial', '财报与基本面'),
      ('valuation', '估值与因子'),
      ('capital', '主力资金与交易'),
      ('research', '机构一致预期'),
      ('index_sector', '指数与板块'),
      ('fund', '基金与 ETF'),
    ];
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text('＋ 新增投资研究工位', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
        content: SizedBox(
          width: 410,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: '工位名称（如 行业景气观察员）')),
              const SizedBox(height: 8),
              TextField(controller: roleCtrl, decoration: const InputDecoration(labelText: '负责查什么（大白话）')),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: model,
                dropdownColor: p.surface,
                decoration: const InputDecoration(labelText: '安排 AI 员工（可先空着）'),
                items: choices
                    .map((m) => DropdownMenuItem(value: m, child: Text(m.isEmpty ? '空工位（暂不安排）' : m)))
                    .toList(),
                onChanged: (v) => model = v ?? '',
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: reqModule,
                dropdownColor: p.surface,
                decoration: const InputDecoration(labelText: '需要哪类数据'),
                items: modChoices.map((m) => DropdownMenuItem(value: m.$1, child: Text(m.$2))).toList(),
                onChanged: (v) => reqModule = v ?? 'basic',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () {
              if (nameCtrl.text.trim().isNotEmpty) {
                s.addResearchExpert(nameCtrl.text.trim(), roleCtrl.text.trim(), model, requiredModule: reqModule);
              }
              Navigator.pop(ctx);
            },
            child: const Text('确认新增'),
          ),
        ],
      ),
    );
    nameCtrl.dispose();
    roleCtrl.dispose();
  }

  // ===========================================================================
  // 弹窗：新增市场交易规则
  // ===========================================================================
  Future<void> _openAddProfileDialog(BuildContext context, StudioStore s, StudioPalette p) async {
    final nameCtrl = TextEditingController();
    final lotCtrl = TextEditingController(text: '100');
    final limCtrl = TextEditingController(text: '10');
    bool t1 = true;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          backgroundColor: p.surface,
          title: Text('＋ 新增市场交易规则', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: '规则名称（如 科创板 / 创业板扩展）')),
                const SizedBox(height: 8),
                TextField(controller: lotCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '最小交易股数')),
                const SizedBox(height: 8),
                TextField(controller: limCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '涨跌停幅度 (%)')),
                const SizedBox(height: 6),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('启用 T+1 交割限制', style: TextStyle(fontSize: 13)),
                  value: t1,
                  onChanged: (v) => setS(() => t1 = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () {
                if (nameCtrl.text.trim().isNotEmpty) {
                  s.addMarketProfile(
                    nameCtrl.text.trim(),
                    t1,
                    int.tryParse(lotCtrl.text) ?? 100,
                    double.tryParse(limCtrl.text) ?? 10.0,
                  );
                }
                Navigator.pop(ctx);
              },
              child: const Text('保存规则'),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    lotCtrl.dispose();
    limCtrl.dispose();
  }
}
