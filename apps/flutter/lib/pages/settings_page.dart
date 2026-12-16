import 'package:flutter/material.dart';
import '../api.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';

/// 8. ⚙ 模型与数据源设置：
/// - 左栏：LLMGateway 2×2 模型卡 + 添加自定义接口 + 策略路由 + 配置式「个股深度投研成员」2×2 矩阵（双向同步）+ 5 题黄金冒烟回归
/// - 右栏：SparkData 官方数据源（按订阅权限解锁结构化模块）+ 多市场 Profile 插件化 + Webhook 与合规边界锁（无重复主题大卡）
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
  String _whChannel = 'feishu';
  bool _showKey = false;
  List<JsonMap> _smokeResults = [];
  bool _smoking = false;
  bool _whTesting = false;

  @override
  void initState() {
    super.initState();
    _whChannel = '${widget.store.webhookConfig['channel'] ?? 'feishu'}';
    widget.store.onSaveSettings = _handleTopbarSave;
  }

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    widget.store.onSaveSettings = _handleTopbarSave;
  }

  Future<void> _handleTopbarSave() async {
    final s = widget.store;
    bool didAct = false;
    final keyText = _sdKeyCtrl.text.trim();
    if (keyText.isNotEmpty) {
      await s.saveSparkDataKey(keyText);
      if (mounted) _sdKeyCtrl.clear();
      didAct = true;
    }
    final whUrl = _whUrlCtrl.text.trim();
    if (whUrl.isNotEmpty) {
      final ok = await s.saveWebhookConfig(channel: _whChannel, url: whUrl, enabled: true);
      if (ok && mounted) _whUrlCtrl.clear();
      didAct = true;
    }
    if (!didAct) {
      s.showToast('请输入有效的 SparkData API Key 或 Webhook 地址后再保存（模型网关请在对应卡片内配置）');
    }
  }

  List<String> _dynamicModelChoices(StudioStore s, {bool includeDebate = false}) {
    final list = List<String>.from(s.availableModelNames);
    if (includeDebate && !list.contains('异构双模型')) {
      list.add('异构双模型');
    }
    return list;
  }

  @override
  void dispose() {
    if (widget.store.onSaveSettings == _handleTopbarSave) {
      widget.store.onSaveSettings = null;
    }
    _sdKeyCtrl.dispose();
    _whUrlCtrl.dispose();
    super.dispose();
  }

  Future<void> _runSmoke() async {
    setState(() => _smoking = true);
    final res = await widget.store.runSmokeTest();
    if (mounted) {
      setState(() {
        _smokeResults = res;
        _smoking = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final p = widget.p;
    final routes = s.roleRoutes;
    final forbidSame = routes['forbid_same_family'] != false;
    final readyExperts = s.readyLiveExpertsCount;
    final modules = objects(s.dataHub['modules']);
    final ds = s.datasourceHealth;
    final dsTone = s.datasourceTone;

    int passedModels = 0;
    int untestedModels = 0;
    int failedModels = 0;
    for (final pr in s.providers) {
      final st = s.resolveProviderStatus(pr).status;
      if (st == 'passed') {
        passedModels++;
      } else if (st == 'failed') {
        failedModels++;
      } else {
        untestedModels++;
      }
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(22, 16, 22, 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1460),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ==================== 顶部通栏：连通性体检与状态总览（一键并发自检仪表） ====================
              Container(
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      passedModels > 0 && dsTone == 'green' && failedModels == 0
                          ? p.emeraldSoft.withValues(alpha: p.isDark ? 0.45 : 0.72)
                          : (failedModels > 0 || dsTone == 'red'
                              ? p.coralSoft.withValues(alpha: p.isDark ? 0.35 : 0.62)
                              : p.amberSoft.withValues(alpha: p.isDark ? 0.35 : 0.65)),
                      p.surface,
                    ],
                    stops: const [0.0, 0.72],
                  ),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: passedModels > 0 && dsTone == 'green' && failedModels == 0
                        ? p.emeraldLine
                        : (failedModels > 0 || dsTone == 'red' ? p.coralLine : p.amberLine),
                  ),
                ),
                child: Wrap(
                  spacing: 14,
                  runSpacing: 10,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 5,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              '连通性体检与状态总览',
                              style: TextStyle(fontSize: 14.2, fontWeight: FontWeight.w800, color: p.textPrimary),
                            ),
                            MiniTag.tone(p, '● 通过 $passedModels', passedModels > 0 ? 'green' : 'muted'),
                            MiniTag.tone(p, '● 待测 $untestedModels', untestedModels > 0 ? 'amber' : 'muted'),
                            MiniTag.tone(p, '● 未通 $failedModels', failedModels > 0 ? 'red' : 'muted'),
                            MiniTag.tone(
                              p,
                              s.hubTransferring ? '⚡ 数据源核验中…' : '数据源 · ${ds['label']}',
                              s.hubTransferring ? 'cyan' : dsTone,
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '严格实测三态（绿=连通通过 / 黄=待测试或局部权限 / 红=测试未通过）；点击右侧按钮并发自检全部模型网关与 SparkData 数据源，谁先返回谁立即翻灯。',
                          style: TextStyle(fontSize: 11.3, color: p.textSecondary),
                        ),
                      ],
                    ),
                    StudioBtn(
                      p: p,
                      label: s.testingAllConnectivity
                          ? '⚡ 并发体检中 (${s.testAllCompletedCount}/${s.testAllTotalCount})…'
                          : '⚡ 一键测试模型与数据源',
                      variant: 'cta',
                      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
                      onTap: s.testingAllConnectivity ? null : () => s.runConcurrentConnectivityCheck(),
                    ),
                  ],
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ==================== 左栏：AI 模型热插拔网关 + 角色路由与投研部成员 ====================
                  Expanded(
                    flex: 108,
                    child: Column(
                      children: [
                        StudioPanel(
                          p: p,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Wrap(
                                        spacing: 8,
                                        crossAxisAlignment: WrapCrossAlignment.center,
                                        children: [
                                          Text('AI 模型热插拔网关（LLMGateway）', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                          MiniTag.tone(p, '${s.providers.length}/8 网关 · 自由增删', 'violet'),
                                        ],
                                      ),
                                      Text('自带任意模型 Key 或本地 Ollama 即可开工；最多配置 8 个，凭据仅存于${s.secretStorageLabel}', style: TextStyle(fontSize: 11.2, color: p.textMuted)),
                                    ],
                                  ),
                                  Wrap(
                                    spacing: 7,
                                    runSpacing: 6,
                                    children: [
                                      Tooltip(
                                        message: '一键还原 4 个内置默认 AI 模型网关（保留匹配网关的本机密钥）',
                                        child: StudioBtn(
                                          p: p,
                                          label: '↺ 恢复默认',
                                          onTap: () => s.resetDefaultProviders(),
                                        ),
                                      ),
                                      Tooltip(
                                        message: s.providers.length >= 8 ? '已达 8 个模型网关上限，请先删除任意卡片' : '新增自定义 OpenAI 兼容模型网关（最多 8 个）',
                                        child: StudioBtn(
                                          p: p,
                                          label: '＋ 添加模型 (${s.providers.length}/8)',
                                          variant: 'violet',
                                          onTap: () {
                                            if (s.providers.length >= 8) {
                                              s.showToast('AI 模型网关最多支持配置 8 个，请先删除任意模型卡片或点击「恢复默认」');
                                              return;
                                            }
                                            _openAddProviderDialog(context, s, p);
                                          },
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              GridView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                itemCount: s.providers.length,
                                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 2,
                                  mainAxisSpacing: 10,
                                  crossAxisSpacing: 10,
                                  mainAxisExtent: 184,
                                ),
                                itemBuilder: (context, idx) {
                                  final pr = s.providers[idx];
                                  final pid = '${pr['id'] ?? ''}';
                                  final isLocal = pr['is_local'] == true;
                                  final keyReady = isLocal || pr['key_configured'] == true;
                                  final keyMask = '${pr['key_mask'] ?? (isLocal ? '本机免 Key' : '未配置（点击配置 Key）')}';
                                  final st = s.resolveProviderStatus(pr);
                                  final isPinging = s.pingingProviderIds.contains(pid);

                                  final cardBorder = isPinging
                                      ? p.brandAccent
                                      : (st.status == 'passed'
                                          ? p.emeraldLine
                                          : (st.status == 'failed' ? p.coralLine : p.amberLine));
                                  final dotColor = st.status == 'passed'
                                      ? p.emerald
                                      : (st.status == 'failed' ? p.coral : p.amber);
                                  final statusLine = isPinging
                                      ? '正在实测网关连通与响应耗时…'
                                      : (st.status == 'passed'
                                          ? '凭据：$keyMask · 实测 ${st.latencyMs}ms 连通通过'
                                          : (st.status == 'failed'
                                              ? '未通过：${st.message}（凭据：$keyMask）'
                                              : '凭据：$keyMask · 未经测试（${pr['role_hint'] ?? '点击测连通核验'}）'));

                                  return AnimatedContainer(
                                    duration: const Duration(milliseconds: 200),
                                    padding: const EdgeInsets.all(11),
                                    decoration: BoxDecoration(
                                      color: p.elevated,
                                      borderRadius: BorderRadius.circular(11),
                                      border: Border.all(color: cardBorder, width: isPinging || st.status != 'untested' ? 1.25 : 1.0),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              crossAxisAlignment: CrossAxisAlignment.center,
                                              children: [
                                                if (isPinging)
                                                  SizedBox(
                                                    width: 11,
                                                    height: 11,
                                                    child: CircularProgressIndicator(strokeWidth: 1.8, color: p.brandAccent),
                                                  )
                                                else
                                                  StudioDot(color: dotColor, size: 7.5),
                                                const SizedBox(width: 6),
                                                Expanded(
                                                  child: Text(
                                                    '${pr['name']}',
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.textPrimary),
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                MiniTag.tone(
                                                  p,
                                                  isPinging ? '⚡ 检测中…' : st.badgeText,
                                                  isPinging ? 'cyan' : st.tone,
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 3),
                                            Text(
                                              '${pr['base_url']} · ${pr['model_id']}',
                                              maxLines: 1,
                                              style: TextStyle(fontSize: 10.6, color: p.textMuted),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ],
                                        ),
                                        Text(
                                          statusLine,
                                          maxLines: 2,
                                          softWrap: true,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            color: st.status == 'failed'
                                                ? p.coral
                                                : (st.status == 'passed' ? p.textSecondary : p.amber),
                                            height: 1.32,
                                          ),
                                        ),
                                        Wrap(
                                          spacing: 5,
                                          runSpacing: 5,
                                          alignment: WrapAlignment.spaceBetween,
                                          crossAxisAlignment: WrapCrossAlignment.center,
                                          children: [
                                            Tooltip(
                                              message: s.providers.length <= 1 ? '至少须保留 1 个 AI 模型网关' : '删除该模型网关卡片',
                                              child: InkWell(
                                                onTap: () {
                                                  if (s.providers.length <= 1) {
                                                    s.showToast('至少须保留 1 个 AI 模型网关，无法全部删除');
                                                    return;
                                                  }
                                                  _confirmDeleteProvider(context, s, p, pr);
                                                },
                                                borderRadius: BorderRadius.circular(7),
                                                child: Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                                                  decoration: BoxDecoration(
                                                    color: s.providers.length <= 1 ? p.input : p.coralSoft.withValues(alpha: p.isDark ? 0.45 : 0.65),
                                                    borderRadius: BorderRadius.circular(7),
                                                    border: Border.all(
                                                      color: s.providers.length <= 1 ? p.borderSubtle : p.coralLine,
                                                    ),
                                                  ),
                                                  child: Row(
                                                    mainAxisSize: MainAxisSize.min,
                                                    children: [
                                                      Icon(
                                                        Icons.delete_outline_rounded,
                                                        size: 13,
                                                        color: s.providers.length <= 1 ? p.textMuted : p.coral,
                                                      ),
                                                      const SizedBox(width: 2),
                                                      Text(
                                                        '删除',
                                                        style: TextStyle(
                                                          fontSize: 10.4,
                                                          fontWeight: FontWeight.w700,
                                                          color: s.providers.length <= 1 ? p.textMuted : p.coral,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ),
                                            StudioBtn(
                                              p: p,
                                              label: isLocal ? '⚙ 编辑模型' : '⚙ 配置 Key',
                                              variant: keyReady ? 'default' : 'violet',
                                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                                              onTap: () => _openEditProviderDialog(context, s, p, pr),
                                            ),
                                            StudioBtn(
                                              p: p,
                                              label: isPinging ? '检测中…' : '⚡ 测连通',
                                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                                              onTap: isPinging ? null : () => s.pingProvider(pid),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),

                        // 多模型角色路由 + 配置式「投研部成员」2×2 矩阵 + 防自审与 5 题冒烟回归
                        StudioPanel(
                          p: p,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text('多模型角色路由与质量门禁', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                  MiniTag.tone(p, '可热切换 · 零重启生效', 'green'),
                                ],
                              ),
                              const SizedBox(height: 10),
                              _routeRow(
                                p,
                                s,
                                '策略撰稿主脑',
                                '生成与改写策略代码',
                                '${routes['writer'] ?? 'DeepSeek-R1'}',
                                (v) => s.saveRoleRoutes({...routes, 'writer': v}),
                              ),
                              const SizedBox(height: 8),
                              _routeRow(
                                p,
                                s,
                                '独立红队审计',
                                '排查未来函数与边界漏洞',
                                '${routes['reviewer'] ?? 'Gemini 2.5 Pro'}',
                                (v) => s.saveRoleRoutes({...routes, 'reviewer': v}),
                              ),
                              const SizedBox(height: 8),
                              _routeRow(
                                p,
                                s,
                                '精简压参模型',
                                '多模型协同压缩自由参数防过拟合',
                                '${routes['optimizer'] ?? 'Qwen-Max'}',
                                (v) => s.saveRoleRoutes({...routes, 'optimizer': v}),
                              ),
                              const SizedBox(height: 12),

                              // ★ 配置式「个股深度投研成员」2×2 专家团矩阵（与个股深度投研 1:1 双向实时同步） ★
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: p.elevated,
                                  borderRadius: BorderRadius.circular(11),
                                  border: Border.all(color: p.borderSubtle),
                                ),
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
                                          runSpacing: 4,
                                          crossAxisAlignment: WrapCrossAlignment.center,
                                          children: [
                                            Text('个股深度投研成员', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                            MiniTag.tone(
                                              p,
                                              '$readyExperts/${s.researchExperts.length} 真模型就绪 · 与个股深度投研同步',
                                              readyExperts > 0 ? 'green' : 'amber',
                                            ),
                                          ],
                                        ),
                                        StudioBtn(
                                          p: p,
                                          label: '＋ 新增投研成员',
                                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                                          onTap: () => _openAddExpertDialog(context, s, p),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text('按成员独立开关并指派专属模型，修改后即时同步至「个股深度投研 · DIY 投研专家团」', style: TextStyle(fontSize: 11, color: p.textMuted)),
                                    const SizedBox(height: 9),
                                    GridView.builder(
                                      shrinkWrap: true,
                                      physics: const NeverScrollableScrollPhysics(),
                                      itemCount: s.researchExperts.length,
                                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: 2,
                                        mainAxisSpacing: 8,
                                        crossAxisSpacing: 8,
                                        mainAxisExtent: 112,
                                      ),
                                      itemBuilder: (context, idx) {
                                        final exp = s.researchExperts[idx];
                                        final est = s.resolveExpertStatus(exp);
                                        final on = est.enabled;
                                        final modName = '${exp['module_name'] ?? '基础行情'}';
                                        final isCustom = exp['is_custom'] == true;
                                        final choices = _dynamicModelChoices(s, includeDebate: true);
                                        final curMod = choices.contains(exp['model']) ? '${exp['model']}' : choices.first;
                                        final borderCol = !on
                                            ? p.borderSubtle
                                            : (!est.moduleActive
                                                ? p.amberLine
                                                : (est.modelStatus == 'passed'
                                                    ? p.emeraldLine
                                                    : (est.modelStatus == 'failed' ? p.coralLine : p.amberLine)));
                                        final tagLabel = !on
                                            ? '已停用'
                                            : (!est.moduleActive
                                                ? '🔒 需原料'
                                                : (est.modelStatus == 'passed'
                                                    ? '✓ 已就绪'
                                                    : (est.modelStatus == 'failed' ? '✕ 未通' : '● 待测')));
                                        final tagTone = !on
                                            ? 'muted'
                                            : (!est.moduleActive
                                                ? 'amber'
                                                : (est.modelStatus == 'passed'
                                                    ? 'green'
                                                    : (est.modelStatus == 'failed' ? 'red' : 'amber')));
                                        return Container(
                                          padding: const EdgeInsets.all(9),
                                          decoration: BoxDecoration(
                                            color: p.surface,
                                            borderRadius: BorderRadius.circular(9),
                                            border: Border.all(color: borderCol),
                                          ),
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                            children: [
                                              Row(
                                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                children: [
                                                  Expanded(
                                                    child: Column(
                                                      crossAxisAlignment: CrossAxisAlignment.start,
                                                      children: [
                                                        Text('${exp['name']}', style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700, color: on ? p.textPrimary : p.textMuted), overflow: TextOverflow.ellipsis),
                                                        Text('原料：$modName · ${est.statusLine}', style: TextStyle(fontSize: 10.0, color: p.textMuted), overflow: TextOverflow.ellipsis),
                                                      ],
                                                    ),
                                                  ),
                                                  Switch(
                                                    value: on,
                                                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                                    onChanged: (v) => s.toggleResearchExpert('${exp['id']}', v),
                                                  ),
                                                ],
                                              ),
                                              Row(
                                                children: [
                                                  Expanded(
                                                    child: SizedBox(
                                                      height: 28,
                                                      child: DropdownButtonFormField<String>(
                                                        key: ValueKey('exp_${exp['id']}_${curMod}_${s.configRevision}'),
                                                        initialValue: curMod,
                                                        isDense: true,
                                                        isExpanded: true,
                                                        decoration: InputDecoration(
                                                          contentPadding: const EdgeInsets.symmetric(horizontal: 7, vertical: 0),
                                                          filled: true,
                                                          fillColor: p.input,
                                                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
                                                        ),
                                                        items: choices.map((m) {
                                                          final mst = s.resolveModelNameStatus(m);
                                                          final dotC = mst.status == 'passed'
                                                              ? p.emerald
                                                              : (mst.status == 'failed' ? p.coral : p.amber);
                                                          return DropdownMenuItem(
                                                            value: m,
                                                            child: Row(
                                                              children: [
                                                                StudioDot(color: dotC, size: 6),
                                                                const SizedBox(width: 5),
                                                                Expanded(
                                                                  child: Text(m, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
                                                                ),
                                                              ],
                                                            ),
                                                          );
                                                        }).toList(),
                                                        onChanged: (v) {
                                                          if (v != null) s.updateResearchExpertModel('${exp['id']}', v);
                                                        },
                                                      ),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 6),
                                                  if (isCustom)
                                                    InkWell(
                                                      onTap: () => s.deleteResearchExpert('${exp['id']}'),
                                                      child: Icon(Icons.delete_outline, size: 16, color: p.coral),
                                                    )
                                                  else
                                                    MiniTag.tone(p, tagLabel, tagTone),
                                                ],
                                              ),
                                            ],
                                          ),
                                        );
                                      },
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 10),

                              // 禁止同家族模型互审开关 + 5 题黄金冒烟回归
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                decoration: BoxDecoration(color: p.elevated, borderRadius: BorderRadius.circular(10), border: Border.all(color: p.borderSubtle)),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text('禁止同家族模型互审（防幻觉自证）', style: TextStyle(fontSize: 12.4, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                          Text('撰稿与红队审计使用异构模型，提升风控与合规交叉把关质量', style: TextStyle(fontSize: 11, color: p.textMuted)),
                                        ],
                                      ),
                                    ),
                                    Switch(
                                      value: forbidSame,
                                      onChanged: (v) => s.saveRoleRoutes({...routes, 'forbid_same_family': v}),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 10),

                              Container(
                                padding: const EdgeInsets.all(11),
                                decoration: BoxDecoration(color: p.elevated, borderRadius: BorderRadius.circular(10), border: Border.all(color: p.borderStrong)),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Expanded(
                                          child: Text('模型替换「5 题黄金冒烟回归」', style: TextStyle(fontSize: 12.6, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                        ),
                                        const SizedBox(width: 8),
                                        StudioBtn(
                                          p: p,
                                          label: _smoking ? '回归验证中...' : '▶ 一键跑 5 题验收',
                                          variant: 'emerald',
                                          onTap: _smoking ? null : _runSmoke,
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 6,
                                      children: _smokeResults.isEmpty
                                          ? const [
                                              '结构化 JSON 契约',
                                              'AST 安全沙箱与零凭据',
                                              '无未来函数与 T+1',
                                              'A股中性合规口径',
                                              '三维归因与记忆回灌',
                                            ].map((label) => MiniTag.tone(p, '○ 待验收 · $label', 'muted')).toList()
                                          : _smokeResults
                                              .map((c) => MiniTag.tone(p, '${c['passed'] == true ? '✓ ' : '✕ '}${c['label']}', c['passed'] == true ? 'green' : 'red'))
                                              .toList(),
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
                  const SizedBox(width: 14),

                  // ==================== 右栏：SparkData 官方数据源 + 多市场规则与 Webhook（无重复主题卡） ====================
                  Expanded(
                    flex: 92,
                    child: Column(
                      children: [
                        StudioPanel(
                          p: p,
                          borderColor: dsTone == 'green'
                              ? p.emeraldLine
                              : (dsTone == 'red' ? p.coralLine : p.amberLine),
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
                                    runSpacing: 4,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      if (s.hubTransferring)
                                        SizedBox(
                                          width: 11,
                                          height: 11,
                                          child: CircularProgressIndicator(strokeWidth: 1.8, color: p.brandAccent),
                                        )
                                      else
                                        StudioDot(
                                          color: dsTone == 'green' ? p.emerald : (dsTone == 'red' ? p.coral : p.amber),
                                          size: 7.5,
                                        ),
                                      Text('SparkData 官方数据源连接', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                      MiniTag.tone(
                                        p,
                                        s.hubTransferring ? '⚡ 正在核验数据源…' : '${ds['label']}',
                                        s.hubTransferring ? 'cyan' : dsTone,
                                      ),
                                    ],
                                  ),
                                  MiniTag.tone(p, 'https://spark-data.cn/data', 'gold'),
                                ],
                              ),
                              const SizedBox(height: 5),
                              Text(
                                '${ds['detail']} · 推荐直接用 SparkData 官网账号一键登录（免复制 API Key，买完订阅实时生效）；也支持下方手动填入 SPARKDATA_API_KEY · 凭据存于${s.secretStorageLabel}',
                                style: TextStyle(fontSize: 11.4, color: dsTone == 'red' ? p.coral : p.textMuted),
                              ),
                              const SizedBox(height: 10),
                              // 推荐方式：SparkData 官网 OAuth 一键登录区
                              Container(
                                padding: const EdgeInsets.all(11),
                                decoration: BoxDecoration(
                                  color: s.isOAuthAuthenticated
                                      ? p.emeraldSoft.withValues(alpha: p.isDark ? 0.35 : 0.65)
                                      : p.cyanSoft.withValues(alpha: p.isDark ? 0.35 : 0.60),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: s.isOAuthAuthenticated ? p.emeraldLine : p.cyanLine,
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 5,
                                      alignment: WrapAlignment.spaceBetween,
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      children: [
                                        Text(
                                          s.isOAuthAuthenticated
                                              ? '✓ 已通过 SparkData 官网账号授权登录${s.authTenantShort.isNotEmpty ? '（${s.authTenantShort}）' : ''}'
                                              : '⚡ SparkData 官网账号一键登录（推荐 · 免复制 Key）',
                                          style: TextStyle(
                                            fontSize: 12.4,
                                            fontWeight: FontWeight.w800,
                                            color: p.textPrimary,
                                          ),
                                        ),
                                        MiniTag.tone(
                                          p,
                                          s.isOAuthAuthenticated
                                              ? 'OAuth 只读授权'
                                              : (s.isMarketAuthenticated
                                                  ? (s.hasManualMarketKey ? '当前：手动 API Key' : '当前：环境变量 Key')
                                                  : '免登公开预览'),
                                          s.isOAuthAuthenticated ? 'green' : (s.isMarketAuthenticated ? 'cyan' : 'amber'),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 5),
                                    Text(
                                      s.isOAuthAuthenticated
                                          ? '在系统浏览器新购或升级模块后，点击「刷新订阅权限」即可即刻点亮并续跑，无需重新登录。'
                                          : '点击下方按钮在系统浏览器完成授权（免费账号即解锁全市场日线），付费模块按需订阅后即刻自动同步。',
                                      style: TextStyle(fontSize: 11.2, color: p.textSecondary, height: 1.45),
                                    ),
                                    const SizedBox(height: 9),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 6,
                                      children: [
                                        if (!s.isOAuthAuthenticated) ...[
                                          StudioBtn(
                                            p: p,
                                            label: '⚡ 用 SparkData 账号一键登录',
                                            variant: 'cta',
                                            onTap: () => s.startOAuthLogin(openBrowser: true, preservePendingResume: false),
                                          ),
                                          StudioBtn(
                                            p: p,
                                            label: '🌐 官网免费注册 ↗',
                                            onTap: () => s.openExternalOfficialUrl('https://spark-data.cn/auth?mode=signup'),
                                          ),
                                        ] else ...[
                                          StudioBtn(
                                            p: p,
                                            label: s.refreshingEntitlements ? '刷新中…' : '🔄 刷新订阅权限',
                                            variant: 'emerald',
                                            onTap: s.refreshingEntitlements ? null : () => s.refreshEntitlementsAndResume(),
                                          ),
                                          StudioBtn(
                                            p: p,
                                            label: '🚀 前往官网订阅 ↗',
                                            variant: 'cta',
                                            onTap: () => s.openExternalOfficialUrl('https://spark-data.cn/plans'),
                                          ),
                                          StudioBtn(
                                            p: p,
                                            label: '退出登录',
                                            variant: 'coral',
                                            onTap: () => s.logoutOAuth(),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 11),
                              Text(
                                '高级方式：手动填写 SPARKDATA_API_KEY（保存后将切换为手动 Key 模式）',
                                style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w600, color: p.textSecondary),
                              ),
                              const SizedBox(height: 6),
                              TextField(
                                controller: _sdKeyCtrl,
                                obscureText: !_showKey,
                                style: TextStyle(fontSize: 12.4, color: p.textPrimary),
                                decoration: InputDecoration(
                                  hintText: s.hasManualMarketKey
                                      ? '已保存手动 Key（凭据存于${s.secretStorageLabel}，输入新 Key 可覆盖更新）'
                                      : '输入 SPARKDATA_API_KEY（全宽可编辑）…',
                                  hintStyle: TextStyle(fontSize: 11.4, color: p.textMuted),
                                  filled: true,
                                  fillColor: p.input,
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                  suffixIcon: IconButton(
                                    tooltip: _showKey ? '隐藏密钥' : '显示密钥',
                                    icon: Icon(_showKey ? Icons.visibility_off : Icons.visibility, size: 17, color: p.textSecondary),
                                    onPressed: () => setState(() => _showKey = !_showKey),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                children: [
                                  StudioBtn(
                                    p: p,
                                    label: '⚡ 验证并保存 Key',
                                    variant: 'default',
                                    onTap: () async {
                                      final input = _sdKeyCtrl.text.trim();
                                      if (input.isEmpty) {
                                        s.showToast('请输入有效的 SPARKDATA_API_KEY 后再保存');
                                        return;
                                      }
                                      await s.saveSparkDataKey(input);
                                      if (mounted) _sdKeyCtrl.clear();
                                    },
                                  ),
                                  if (s.hasManualMarketKey || (!s.isOAuthAuthenticated && s.marketConfigured))
                                    StudioBtn(
                                      p: p,
                                      label: '清除手动 Key',
                                      variant: 'coral',
                                      onTap: () async {
                                        await s.saveSparkDataKey('', clearKey: true);
                                        if (mounted) _sdKeyCtrl.clear();
                                      },
                                    ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 7,
                                runSpacing: 7,
                                children: modules.map((m) {
                                  final unlocked = m['unlocked'] == true;
                                  final enabled = m['enabled'] == true;
                                  final label = !unlocked
                                      ? '🔒 ${m['name']}'
                                      : (enabled ? '✓ ${m['name']}' : '○ ${m['name']} (待点亮)');
                                  final tone = !unlocked ? 'amber' : (enabled ? 'green' : 'cyan');
                                  return MiniTag.tone(p, label, tone);
                                }).toList(),
                              ),
                              const SizedBox(height: 12),
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(color: p.elevated, borderRadius: BorderRadius.circular(9), border: Border.all(color: p.borderSubtle)),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text('本地 SQLite 资产金库与 BYOD 数据底座', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                          Text('目录：${s.dataDir} · 本地 SQLite 复权缓存与交割单 CSV 对账', style: TextStyle(fontSize: 10.8, color: p.textMuted)),
                                        ],
                                      ),
                                    ),
                                    StudioBtn(p: p, label: '刷新快照', onTap: () => s.syncDataHub()),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),

                        // 多市场规则适配器（Market Profile）& Webhook 合规锁
                        StudioPanel(
                          p: p,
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
                                    runSpacing: 4,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      Text('多市场规则适配器 & 信号通知', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                      MiniTag.tone(p, 'Market Profile 插件化', 'cyan'),
                                    ],
                                  ),
                                  StudioBtn(p: p, label: '＋ 新建市场 Profile', onTap: () => _openAddProfileDialog(context, s, p)),
                                ],
                              ),
                              const SizedBox(height: 10),
                              ...s.marketProfiles.map((mp) {
                                final act = mp['active'] == true;
                                final mpId = '${mp['id'] ?? ''}';
                                return Container(
                                  width: double.infinity,
                                  margin: const EdgeInsets.only(bottom: 8),
                                  padding: const EdgeInsets.all(11),
                                  decoration: BoxDecoration(
                                    color: p.elevated,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: act ? p.emeraldLine : p.borderSubtle),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              '${mp['name']}',
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700, color: p.textPrimary),
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          if (act)
                                            MiniTag.tone(p, '✓ 当前生效', 'green')
                                          else ...[
                                            StudioBtn(
                                              p: p,
                                              label: '设为生效',
                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                              onTap: () => s.activateMarketProfile(mpId),
                                            ),
                                            if (s.marketProfiles.length > 1) ...[
                                              const SizedBox(width: 5),
                                              StudioBtn(
                                                p: p,
                                                label: '删除',
                                                variant: 'coral',
                                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                                onTap: () => s.deleteMarketProfile(mpId),
                                              ),
                                            ],
                                          ],
                                        ],
                                      ),
                                      const SizedBox(height: 3),
                                      Text('${mp['summary']}', style: TextStyle(fontSize: 11.2, color: p.textSecondary)),
                                    ],
                                  ),
                                );
                              }),
                              const SizedBox(height: 8),
                              // L1 本机限权隔离 Webhook 通知真实配置区
                              Builder(
                                builder: (_) {
                                  final wh = s.webhookConfig;
                                  final whEnabled = wh['enabled'] == true;
                                  final whConfigured = wh['configured'] == true;
                                  final whMasked = '${wh['masked_url'] ?? ''}';
                                  final curChannel = const ['feishu', 'dingtalk', 'wecom', 'custom'].contains(_whChannel)
                                      ? _whChannel
                                      : 'feishu';
                                  return Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(11),
                                    decoration: BoxDecoration(
                                      color: p.elevated,
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: whEnabled ? p.emeraldLine : p.borderSubtle),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                'L1 本机 Webhook 信号推送（${s.secretStorageLabel}）',
                                                style: TextStyle(fontSize: 12.4, fontWeight: FontWeight.w700, color: p.textPrimary),
                                              ),
                                            ),
                                            MiniTag.tone(
                                              p,
                                              whEnabled && whConfigured ? '已启用' : (whConfigured ? '已配置待开启' : '未配置'),
                                              whEnabled && whConfigured ? 'green' : 'muted',
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          whConfigured
                                              ? '已保存：$whMasked（凭据存于${s.secretStorageLabel}，仅本机直发，绝不写入 SQLite 备份）'
                                              : '配置飞书 / 钉钉 / 企业微信机器人 Webhook，接收 15:15 盘后孵化战报与信号摘要',
                                          style: TextStyle(fontSize: 10.8, color: p.textMuted),
                                        ),
                                        const SizedBox(height: 8),
                                        Row(
                                          children: [
                                            SizedBox(
                                              width: 120,
                                              child: DropdownButtonFormField<String>(
                                                initialValue: curChannel,
                                                isExpanded: true,
                                                dropdownColor: p.surface,
                                                style: TextStyle(fontSize: 11.6, color: p.textPrimary),
                                                decoration: InputDecoration(
                                                  isDense: true,
                                                  filled: true,
                                                  fillColor: p.input,
                                                  contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                                ),
                                                items: const [
                                                  DropdownMenuItem(value: 'feishu', child: Text('飞书')),
                                                  DropdownMenuItem(value: 'dingtalk', child: Text('钉钉')),
                                                  DropdownMenuItem(value: 'wecom', child: Text('企业微信')),
                                                  DropdownMenuItem(value: 'custom', child: Text('自定义')),
                                                ],
                                                onChanged: (v) {
                                                  if (v != null) setState(() => _whChannel = v);
                                                },
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Expanded(
                                              child: TextField(
                                                controller: _whUrlCtrl,
                                                style: TextStyle(fontSize: 11.6, color: p.textPrimary),
                                                decoration: InputDecoration(
                                                  hintText: whConfigured ? '输入新 Webhook URL 覆盖，或留空切换开关…' : 'https://open.feishu.cn/open-apis/bot/v2/hook/...',
                                                  hintStyle: TextStyle(fontSize: 11, color: p.textMuted),
                                                  isDense: true,
                                                  filled: true,
                                                  fillColor: p.input,
                                                  contentPadding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
                                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 8),
                                        Wrap(
                                          spacing: 6,
                                          runSpacing: 6,
                                          children: [
                                            StudioBtn(
                                              p: p,
                                              label: '保存 Webhook',
                                              variant: 'emerald',
                                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                                              onTap: () async {
                                                final u = _whUrlCtrl.text.trim();
                                                if (u.isEmpty) {
                                                  s.showToast('请输入有效的 Webhook 接收地址后再保存');
                                                  return;
                                                }
                                                final ok = await s.saveWebhookConfig(
                                                  channel: curChannel,
                                                  url: u,
                                                  enabled: true,
                                                );
                                                if (ok && mounted) _whUrlCtrl.clear();
                                              },
                                            ),
                                            if (whConfigured)
                                              StudioBtn(
                                                p: p,
                                                label: whEnabled ? '暂停推送' : '开启推送',
                                                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                                                onTap: () => s.saveWebhookConfig(enabled: !whEnabled),
                                              ),
                                            StudioBtn(
                                              p: p,
                                              label: _whTesting ? '发送中…' : '⚡ 发送测试推送',
                                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                                              onTap: _whTesting
                                                  ? null
                                                  : () async {
                                                      setState(() => _whTesting = true);
                                                      await s.testWebhook(
                                                        channel: curChannel,
                                                        url: _whUrlCtrl.text.trim(),
                                                      );
                                                      if (mounted) setState(() => _whTesting = false);
                                                    },
                                            ),
                                            if (whConfigured)
                                              StudioBtn(
                                                p: p,
                                                label: '清除',
                                                variant: 'coral',
                                                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                                                onTap: () => s.saveWebhookConfig(clearUrl: true),
                                              ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                              const SizedBox(height: 8),
                              Container(
                                padding: const EdgeInsets.all(11),
                                decoration: BoxDecoration(color: p.amberSoft, borderRadius: BorderRadius.circular(10), border: Border.all(color: p.amberLine)),
                                child: Text(
                                  '🔒 合规与资金安全边界：SparkData Studio 仅作为个人本地量化投研与策略验证工具，绝不托管任何券商账号密码，不提供无风控直连代客下单；实盘执行仅支持 Webhook 信号推送或导出含硬编码风控熔断阀的 QMT / Ptrade 模板。',
                                  style: TextStyle(fontSize: 11.4, color: p.textSecondary, height: 1.55),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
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

  Widget _routeRow(StudioPalette p, StudioStore s, String label, String desc, String value, ValueChanged<String> onChanged) {
    final choices = _dynamicModelChoices(s);
    final cur = choices.contains(value) ? value : choices.first;
    final curSt = s.resolveModelNameStatus(cur);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      decoration: BoxDecoration(color: p.elevated, borderRadius: BorderRadius.circular(10), border: Border.all(color: p.borderSubtle)),
      child: Row(
        children: [
          SizedBox(
            width: 144,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: TextStyle(fontSize: 12.4, fontWeight: FontWeight.w700, color: p.textPrimary)),
                Text(desc, style: TextStyle(fontSize: 10.6, color: p.textMuted)),
              ],
            ),
          ),
          Expanded(
            child: DropdownButtonFormField<String>(
              key: ValueKey('route_$label-$cur-${choices.length}-${s.configRevision}'),
              initialValue: cur,
              isDense: true,
              isExpanded: true,
              decoration: InputDecoration(
                filled: true,
                fillColor: p.input,
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              ),
              items: choices.map((m) {
                final mst = s.resolveModelNameStatus(m);
                final dotC = mst.status == 'passed' ? p.emerald : (mst.status == 'failed' ? p.coral : p.amber);
                return DropdownMenuItem(
                  value: m,
                  child: Row(
                    children: [
                      StudioDot(color: dotC, size: 6.5),
                      const SizedBox(width: 6),
                      Expanded(child: Text(m, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12))),
                    ],
                  ),
                );
              }).toList(),
              onChanged: (v) {
                if (v != null) onChanged(v);
              },
            ),
          ),
          const SizedBox(width: 8),
          MiniTag.tone(p, curSt.shortTag, curSt.tone),
        ],
      ),
    );
  }

  Future<void> _openEditProviderDialog(BuildContext context, StudioStore s, StudioPalette p, JsonMap pr) async {
    final isLocal = pr['is_local'] == true;
    final urlCtrl = TextEditingController(text: '${pr['base_url'] ?? ''}');
    final modCtrl = TextEditingController(text: '${pr['model_id'] ?? ''}');
    final keyCtrl = TextEditingController();
    bool showSecret = false;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          backgroundColor: p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: p.borderStrong),
          ),
          title: Text(
            '⚙ 配置模型网关：${pr['name']}',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: p.textPrimary),
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 440),
            child: SingleChildScrollView(
              child: SizedBox(
                width: 440,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '密钥将单独保存在${s.secretStorageLabel}中，不写入业务库也不包含在常规导出备份里。Windows 用户请勿将本机配置目录同步至公有网盘。',
                      style: TextStyle(fontSize: 11.4, color: p.textSecondary, height: 1.45),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: urlCtrl,
                      decoration: const InputDecoration(labelText: 'Base URL（远程须为 HTTPS，本机允许 HTTP）', isDense: true),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: modCtrl,
                      decoration: const InputDecoration(labelText: '模型 ID（如 deepseek-reasoner / gemini-2.5-pro / qwen-max）', isDense: true),
                    ),
                    if (!isLocal) ...[
                      const SizedBox(height: 10),
                      TextField(
                        controller: keyCtrl,
                        obscureText: !showSecret,
                        decoration: InputDecoration(
                          labelText: 'API Key（留空表示保留现有密钥）',
                          hintText: '${pr['key_mask'] ?? '输入该模型服务的 API Key'}',
                          isDense: true,
                          suffixIcon: IconButton(
                            icon: Icon(showSecret ? Icons.visibility_off : Icons.visibility, size: 17),
                            onPressed: () => setS(() => showSecret = !showSecret),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          actions: [
            if (!isLocal && pr['key_configured'] == true)
              TextButton(
                onPressed: () async {
                  await s.updateProviderCredentials('${pr['id']}', clearKey: true);
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: Text('清除已有 Key', style: TextStyle(color: p.coral)),
              ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () async {
                final newUrl = urlCtrl.text.trim();
                final newMod = modCtrl.text.trim();
                final newKey = keyCtrl.text.trim();
                if (!isLocal &&
                    pr['key_configured'] != true &&
                    newKey.isEmpty &&
                    newUrl == '${pr['base_url'] ?? ''}' &&
                    newMod == '${pr['model_id'] ?? ''}') {
                  s.showToast('请输入有效的 API Key 或修改网关参数后再保存');
                  return;
                }
                final ok = await s.updateProviderCredentials(
                  '${pr['id']}',
                  baseUrl: newUrl,
                  modelId: newMod,
                  apiKey: newKey.isEmpty ? null : newKey,
                );
                if (ok && ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('保存配置'),
            ),
          ],
        ),
      ),
    );
    urlCtrl.dispose();
    modCtrl.dispose();
    keyCtrl.dispose();
  }

  void _confirmDeleteProvider(BuildContext context, StudioStore s, StudioPalette p, JsonMap pr) {
    final name = '${pr['name'] ?? pr['id']}';
    final id = '${pr['id'] ?? ''}';
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: p.coralLine),
        ),
        title: Text('确认删除 AI 模型网关？', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: p.textPrimary)),
        content: Text(
          '即将删除「$name」模型卡片（若已绑定角色路由将自动切换至其他可用模型，并同步清理该网关在本机的独立密钥）。您随时可点击「↺ 恢复默认」一键还原内置网关。',
          style: TextStyle(fontSize: 12.2, color: p.textSecondary, height: 1.5),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: p.coral),
            onPressed: () async {
              Navigator.pop(ctx);
              await s.deleteProvider(id, name);
            },
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
  }

  Future<void> _openAddProviderDialog(BuildContext context, StudioStore s, StudioPalette p) async {
    final nameCtrl = TextEditingController();
    final urlCtrl = TextEditingController(text: 'https://api.moonshot.cn/v1');
    final modCtrl = TextEditingController(text: 'kimi-k2');
    final keyCtrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text('＋ 添加自定义 OpenAI 兼容接口', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: p.textPrimary)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 420),
          child: SingleChildScrollView(
            child: SizedBox(
              width: 400,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: '展示名称（如 Moonshot / 智谱 / vLLM）')),
                  TextField(controller: urlCtrl, decoration: const InputDecoration(labelText: 'Base URL（HTTPS 或本机 HTTP）')),
                  TextField(controller: modCtrl, decoration: const InputDecoration(labelText: '默认模型 ID')),
                  TextField(controller: keyCtrl, obscureText: true, decoration: InputDecoration(labelText: 'API Key（仅存于${s.secretStorageLabel}）')),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () {
              s.addProvider(nameCtrl.text.trim(), urlCtrl.text.trim(), modCtrl.text.trim(), keyCtrl.text.trim());
              Navigator.pop(ctx);
            },
            child: const Text('确认添加'),
          ),
        ],
      ),
    );
    nameCtrl.dispose();
    urlCtrl.dispose();
    modCtrl.dispose();
    keyCtrl.dispose();
  }

  Future<void> _openAddExpertDialog(BuildContext context, StudioStore s, StudioPalette p) async {
    final nameCtrl = TextEditingController();
    final roleCtrl = TextEditingController();
    final choices = _dynamicModelChoices(s, includeDebate: true);
    String model = choices.first;
    String reqModule = 'basic';
    const modChoices = [
      ('basic', '基础行情（免费即唤醒）'),
      ('financial', '财务与基本面'),
      ('valuation', '估值与因子'),
      ('capital', '资金与交易'),
      ('research', '一致预期与评级'),
      ('index_sector', '指数与板块'),
      ('fund', '基金与 ETF'),
    ];
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text('＋ 新增个股深度投研成员（双向同步）', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: p.textPrimary)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 420),
          child: SingleChildScrollView(
            child: SizedBox(
              width: 410,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: '成员岗位名（如 行业周期研究员）')),
                  TextField(controller: roleCtrl, decoration: const InputDecoration(labelText: '核心分工说明')),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: model,
                    dropdownColor: p.surface,
                    decoration: const InputDecoration(labelText: '绑定模型'),
                    items: choices.map((m) => DropdownMenuItem(value: m, child: Text(m))).toList(),
                    onChanged: (v) => model = v ?? choices.first,
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: reqModule,
                    dropdownColor: p.surface,
                    decoration: const InputDecoration(labelText: '绑定唤醒数据原料卡'),
                    items: modChoices.map((m) => DropdownMenuItem(value: m.$1, child: Text(m.$2))).toList(),
                    onChanged: (v) => reqModule = v ?? 'basic',
                  ),
                ],
              ),
            ),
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
            child: const Text('加入专家团'),
          ),
        ],
      ),
    );
    nameCtrl.dispose();
    roleCtrl.dispose();
  }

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
          title: Text('＋ 新建自定义市场规则 Profile', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: p.textPrimary)),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 400),
            child: SingleChildScrollView(
              child: SizedBox(
                width: 380,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: '市场规则名称（如 期货/场内宽基扩展）')),
                    TextField(controller: lotCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '最小交易手数')),
                    TextField(controller: limCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '涨跌停幅度 (%)')),
                    SwitchListTile(
                      title: const Text('启用 T+1 交割锁仓', style: TextStyle(fontSize: 13)),
                      value: t1,
                      onChanged: (v) => setS(() => t1 = v),
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () {
                if (nameCtrl.text.trim().isNotEmpty) {
                  s.addMarketProfile(nameCtrl.text.trim(), t1, int.tryParse(lotCtrl.text) ?? 100, double.tryParse(limCtrl.text) ?? 10.0);
                }
                Navigator.pop(ctx);
              },
              child: const Text('保存 Profile'),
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
