import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import '../api.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import '../widgets/station_persona_dialog.dart';
import '../widgets/studio_fx.dart';

/// 第 2 幕：「先安排AI分工」沉浸式拖拽配岗工作台
/// - 顶部区：自左向右展列模型卡（默认 DeepSeek + Qwen 两张，支持自由增删），每卡含标准模型 ID、配置、测试、红黄绿三色灯及泛红/泛黄/泛绿卡片染色
/// - 中央左区：策略工坊（单工位 / 红蓝对抗[默认] / 三工位），1号策略编辑员 / 2号策略审查员 / 3号优化精简员，工位下方附岗位介绍
/// - 中央右区：投资研究部（左右两排空工位 + 右上角「+ 新增岗位」），支持左键拖拽模型卡对准卡位上岗
/// - 全站拉齐：所有状态灯、名称修改、工位指派与清空均实时落盘并同步至策略工坊、深度查股及设置页；进入主控台后可随时返回修改保存
class JourneyAct2AiDesk extends StatefulWidget {
  final StudioStore store;
  final StudioPalette p;
  final bool assistMode;
  final VoidCallback onBack;
  final VoidCallback onSkipNext;
  final VoidCallback onConfirmNext;
  final VoidCallback onSaveReturnCockpit;

  const JourneyAct2AiDesk({
    super.key,
    required this.store,
    required this.p,
    this.assistMode = false,
    required this.onBack,
    required this.onSkipNext,
    required this.onConfirmNext,
    required this.onSaveReturnCockpit,
  });

  @override
  State<JourneyAct2AiDesk> createState() => _JourneyAct2AiDeskState();
}

class _JourneyAct2AiDeskState extends State<JourneyAct2AiDesk> {
  final ScrollController _dockScrollCtrl = ScrollController();
  JsonMap? _draggingProvider;
  String? _justSnappedSlotKey;
  Timer? _snapFlashTimer;

  static const _vendorPresets = <({String label, String modelId, String baseUrl})>[
    (label: 'DeepSeek', modelId: 'deepseek-reasoner', baseUrl: 'https://api.deepseek.com/v1'),
    (label: 'Qwen 通义', modelId: 'qwen-max', baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1'),
    (label: 'Kimi 月之暗面', modelId: 'moonshot-v1-128k', baseUrl: 'https://api.moonshot.cn/v1'),
    (label: 'Gemini', modelId: 'gemini-2.5-pro', baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai'),
    (label: '智谱 GLM', modelId: 'glm-4-plus', baseUrl: 'https://open.bigmodel.cn/api/paas/v4'),
    (label: 'Ollama 本机', modelId: 'qwen2.5-coder:14b', baseUrl: 'http://127.0.0.1:11434/v1'),
  ];

  @override
  void dispose() {
    _snapFlashTimer?.cancel();
    _dockScrollCtrl.dispose();
    super.dispose();
  }

  String _orchMode(StudioStore s) {
    final m = '${s.roleRoutes['orch_mode'] ?? (widget.assistMode ? 'single' : 'dual')}'.trim();
    if (m == 'single' || m == 'dual' || m == 'multi') return m;
    return widget.assistMode ? 'single' : 'dual';
  }

  bool _forbidSameFamily(StudioStore s) => s.roleRoutes['forbid_same_family'] != false;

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
        hit.add('投资研究部 · ${exp['name'] ?? '研究员'}');
      }
    }
    return hit;
  }

  void _triggerSnapPulse(String slotKey) {
    _snapFlashTimer?.cancel();
    setState(() => _justSnappedSlotKey = slotKey);
    _snapFlashTimer = Timer(const Duration(milliseconds: 560), () {
      if (mounted) setState(() => _justSnappedSlotKey = null);
    });
  }

  Future<void> _setOrchMode(StudioStore s, String mode) async {
    await s.saveRoleRoutes(
      {...s.roleRoutes, 'orch_mode': mode},
      silentToast: true,
    );
  }

  Future<void> _assignWorkshopSlot(StudioStore s, String field, String slotKey, String modelLabel) async {
    _triggerSnapPulse(slotKey);
    await s.saveRoleRoutes(
      {...s.roleRoutes, field: modelLabel},
      silentToast: true,
    );
    if (modelLabel.isNotEmpty) {
      final slotName = switch (field) {
        'writer' => '1号工位：策略编辑员',
        'reviewer' => '2号工位：策略审查员',
        _ => '3号工位：优化精简员',
      };
      s.showToast('✓ 已将「$modelLabel」安排至 $slotName');
    }
  }

  Future<void> _assignResearchSlot(StudioStore s, String expertId, String expertName, String modelLabel) async {
    _triggerSnapPulse('exp_$expertId');
    await s.updateResearchExpertModel(expertId, modelLabel, silentToast: true);
    if (modelLabel.isNotEmpty) {
      s.showToast('✓ 已将「$modelLabel」安排至「$expertName」');
    }
  }

  ({Color bgTop, Color bgBottom, Color border, Color glow, Color textTint}) _toneColors(String status) {
    if (status == 'passed') {
      return (
        bgTop: const Color(0x3610B981),
        bgBottom: const Color(0xD8071B19),
        border: const Color(0xAA34D399),
        glow: const Color(0x3810B981),
        textTint: const Color(0xFF6EE7B7),
      );
    }
    if (status == 'failed') {
      return (
        bgTop: const Color(0x38F43F5E),
        bgBottom: const Color(0xD81E0B14),
        border: const Color(0xAAFB7185),
        glow: const Color(0x38F43F5E),
        textTint: const Color(0xFFFDA4AF),
      );
    }
    return (
      bgTop: const Color(0x30F59E0B),
      bgBottom: const Color(0xD81B1408),
      border: const Color(0x99FBBF24),
      glow: const Color(0x30F59E0B),
      textTint: const Color(0xFFFDE68A),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final providers = s.providers;
    final orchMode = _orchMode(s);
    final isReturning = s.isQuickReturnToCockpit;
    final assignedExperts = s.researchExperts.where((e) => '${e['model'] ?? ''}'.trim().isNotEmpty).length;
    final addSlotsCount = providers.length >= 8 ? 0 : math.max(1, 5 - providers.length);

    final isAssist = widget.assistMode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(32, 8, 32, 10),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1720),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 页面主标题与副标题（放大并拉宽字距，增强仪式感）
                    ShaderMask(
                      shaderCallback: (bounds) => LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: isAssist
                            ? const [Color(0xFFFFFFFF), Color(0xFFD1FAE5), Color(0xFF6EE7B7)]
                            : const [Color(0xFFFFFFFF), Color(0xFFE0F2FE), Color(0xFF93C5FD)],
                      ).createShader(bounds),
                      child: Text(
                        isAssist ? '配好你的 AI 助手' : '先安排AI分工',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w900,
                          color: Colors.white,
                          letterSpacing: 5.0,
                          height: 1.12,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      isAssist
                          ? '你来定买卖规矩，AI 只在你开口时帮忙挑错和查资料；暂不配 Key 可先跳过'
                          : '暂未准备 API Key，可先定岗，后续随时配置',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 14.5, color: Color(0xFF94A3B8), letterSpacing: 0.4),
                    ),
                    const SizedBox(height: 10),

                    // ===============================================================
                    // 顶部区：AI员工（模型卡池，自左向右舒展展列，默认 DeepSeek + Qwen + 自由增删）
                    // ===============================================================
                    Container(
                      key: const Key('act2_model_dock'),
                      padding: const EdgeInsets.fromLTRB(18, 10, 18, 10),
                      decoration: BoxDecoration(
                        color: const Color(0xB809142A),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0x4238BDF8), width: 1.15),
                        boxShadow: const [
                          BoxShadow(color: Color(0x38020617), blurRadius: 22, offset: Offset(0, 8)),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              const Text(
                                'AI员工',
                                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: Colors.white),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                '${providers.length}/8 张模型卡 · 先配置与测试模型卡，亮绿即连通',
                                style: const TextStyle(fontSize: 13.5, color: Color(0xFF94A3B8)),
                              ),
                              const Spacer(),
                              // 三色图例（极简）
                              _miniLegendDot(const Color(0xFFFB7185), '未通过'),
                              const SizedBox(width: 12),
                              _miniLegendDot(const Color(0xFFFBBF24), '未测试'),
                              const SizedBox(width: 12),
                              _miniLegendDot(const Color(0xFF34D399), '已通过'),
                            ],
                          ),
                          const SizedBox(height: 8),
                          SizedBox(
                            height: 106,
                            child: Listener(
                              onPointerSignal: (event) {
                                if (event is PointerScrollEvent && _dockScrollCtrl.hasClients) {
                                  final delta = event.scrollDelta.dy != 0 ? event.scrollDelta.dy : event.scrollDelta.dx;
                                  final target = (_dockScrollCtrl.offset + delta).clamp(
                                    _dockScrollCtrl.position.minScrollExtent,
                                    _dockScrollCtrl.position.maxScrollExtent,
                                  );
                                  _dockScrollCtrl.jumpTo(target);
                                }
                              },
                              child: ScrollConfiguration(
                                behavior: ScrollConfiguration.of(context).copyWith(
                                  dragDevices: const {
                                    PointerDeviceKind.touch,
                                    PointerDeviceKind.mouse,
                                    PointerDeviceKind.trackpad,
                                  },
                                ),
                                child: Scrollbar(
                                  key: const Key('act2_model_dock_scrollbar'),
                                  controller: _dockScrollCtrl,
                                  thumbVisibility: true,
                                  interactive: true,
                                  thickness: 5.5,
                                  radius: const Radius.circular(99),
                                  child: SingleChildScrollView(
                                    key: const Key('act2_model_dock_scrollview'),
                                    controller: _dockScrollCtrl,
                                    scrollDirection: Axis.horizontal,
                                    padding: const EdgeInsets.only(bottom: 11),
                                    child: Row(
                                      children: [
                                        for (int i = 0; i < providers.length; i++) ...[
                                          if (i > 0) const SizedBox(width: 14),
                                          _buildDraggableModelCard(s, providers[i]),
                                        ],
                                        for (int k = 0; k < addSlotsCount; k++) ...[
                                          if (providers.isNotEmpty || k > 0) const SizedBox(width: 14),
                                          _buildAddModelSlot(s, primary: k == 0),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // ===============================================================
                    // 拖拽提示条（图纸中央：鼠标左键拖进工位）
                    // ===============================================================
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      child: Center(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 4),
                          decoration: BoxDecoration(
                            color: _draggingProvider != null
                                ? const Color(0x2E38BDF8)
                                : const Color(0x1494A3B8),
                            borderRadius: BorderRadius.circular(99),
                            border: Border.all(
                              color: _draggingProvider != null
                                  ? const Color(0xAA38BDF8)
                                  : const Color(0x2A94A3B8),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _draggingProvider != null
                                    ? Icons.my_location_rounded
                                    : Icons.pan_tool_alt_outlined,
                                size: 15,
                                color: _draggingProvider != null
                                    ? const Color(0xFF7DD3FC)
                                    : const Color(0xFF94A3B8),
                              ),
                              const SizedBox(width: 7),
                              Text(
                                _draggingProvider != null
                                    ? '正拖动 AI 员工「${_providerLabel(_draggingProvider!)}」— 移至下方工位松开左键卡位上岗'
                                    : '鼠标左键拖进工位',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.4,
                                  color: _draggingProvider != null
                                      ? const Color(0xFFBAE6FD)
                                      : const Color(0xFFCBD5E1),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                    // ===============================================================
                    // 中央大面积左右两区（AI参与更多：左策略工坊｜右投资研究部；AI仅协助：左人主控守则｜右2个轻量助手工位）
                    // ===============================================================
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final wide = constraints.maxWidth >= 900;
                        final leftPanel = isAssist
                            ? _buildAssistRulesPanel(s, orchMode)
                            : _buildStrategyWorkshopPanel(s, orchMode);
                        final rightPanel = isAssist
                            ? _buildAssistSlotsPanel(s)
                            : _buildResearchDeptPanel(s, assignedExperts);
                        if (wide) {
                          return IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(flex: isAssist ? 46 : 48, child: leftPanel),
                                const SizedBox(width: 22),
                                Expanded(flex: isAssist ? 54 : 52, child: rightPanel),
                              ],
                            ),
                          );
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            leftPanel,
                            const SizedBox(height: 14),
                            rightPanel,
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),

        // ===============================================================
        // 底部固定操作栏（全画幅铺展；支持首启继续，也支持主控台返回修改再保存）
        // ===============================================================
        Container(
          padding: const EdgeInsets.fromLTRB(32, 11, 32, 13),
          decoration: const BoxDecoration(
            color: Color(0xD9050B18),
            border: Border(top: BorderSide(color: Color(0x2238BDF8))),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1720),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _ghostBtn(
                    isReturning ? '← 返回主控台' : '← 返回重选协作方式',
                    isReturning ? widget.onSaveReturnCockpit : widget.onBack,
                  ),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _ghostBtn(
                        s.testingAllConnectivity
                            ? '⚡ 检测中 (${s.testAllCompletedCount}/${s.testAllTotalCount})…'
                            : '⚡ 一键测试全部模型',
                        s.testingAllConnectivity || providers.isEmpty
                            ? null
                            : () => s.runConcurrentConnectivityCheck(),
                      ),
                      if (!isReturning) ...[
                        _ghostBtn(
                          '跳过，进入连接数据 →',
                          widget.onSkipNext,
                          key: const Key('journey_ai_skip_btn'),
                        ),
                        _primaryBtn(
                          key: const Key('journey_ai_next_btn'),
                          label: isAssist ? '确认助手，下一步：连接数据 →' : '确认分工，下一步：连接数据 →',
                          width: 252,
                          onTap: () async {
                            await s.saveRoleRoutes(
                              {...s.roleRoutes, 'orch_mode': orchMode},
                              silentToast: true,
                            );
                            widget.onConfirmNext();
                          },
                        ),
                      ] else ...[
                        _ghostBtn(
                          '继续检查连接数据 →',
                          widget.onConfirmNext,
                        ),
                        _primaryBtn(
                          key: const Key('journey_ai_save_return_btn'),
                          label: '✓ 保存修改并返回主控台',
                          width: 214,
                          onTap: () async {
                            await s.saveRoleRoutes(
                              {...s.roleRoutes, 'orch_mode': orchMode},
                              silentToast: false,
                            );
                            widget.onSaveReturnCockpit();
                          },
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ===========================================================================
  // 顶部可拖拽模型卡（模型 ID 名称 + 配置 + 测试 + 红黄绿三色灯 + 泛红/黄/绿）
  // ===========================================================================
  Widget _buildDraggableModelCard(StudioStore s, JsonMap pr) {
    final pid = '${pr['id'] ?? ''}';
    final label = _providerLabel(pr);
    final st = s.resolveProviderStatus(pr);
    final isPinging = s.pingingProviderIds.contains(pid);

    final cardVisual = _buildModelCardVisual(
      s: s,
      pr: pr,
      label: label,
      status: st.status,
      latencyMs: st.latencyMs,
      message: st.message,
      isPinging: isPinging,
      interactive: true,
    );

    return Draggable<JsonMap>(
      data: pr,
      affinity: Axis.vertical,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      onDragStarted: () => setState(() => _draggingProvider = pr),
      onDragEnd: (_) {
        if (mounted) setState(() => _draggingProvider = null);
      },
      onDraggableCanceled: (_, __) {
        if (mounted) setState(() => _draggingProvider = null);
      },
      feedback: Material(
        color: Colors.transparent,
        child: Transform.rotate(
          angle: -0.025,
          child: Transform.scale(
            scale: 1.05,
            child: Opacity(
              opacity: 0.96,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(13),
                  boxShadow: const [
                    BoxShadow(color: Color(0x8838BDF8), blurRadius: 24, spreadRadius: 1, offset: Offset(0, 10)),
                  ],
                ),
                child: _buildModelCardVisual(
                  s: s,
                  pr: pr,
                  label: label,
                  status: st.status,
                  latencyMs: st.latencyMs,
                  message: st.message,
                  isPinging: isPinging,
                  interactive: false,
                  draggingFeedback: true,
                ),
              ),
            ),
          ),
        ),
      ),
      childWhenDragging: Opacity(
        opacity: 0.30,
        child: cardVisual,
      ),
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: cardVisual,
      ),
    );
  }

  Widget _buildModelCardVisual({
    required StudioStore s,
    required JsonMap pr,
    required String label,
    required String status,
    required int latencyMs,
    required String message,
    required bool isPinging,
    required bool interactive,
    bool draggingFeedback = false,
  }) {
    final pid = '${pr['id'] ?? ''}';
    final baseUrl = '${pr['base_url'] ?? ''}';
    final tone = _toneColors(status);
    final statusTip = status == 'passed'
        ? '测试通过${latencyMs > 0 ? ' (${latencyMs}ms)' : ''}'
        : (status == 'failed'
            ? (message.isNotEmpty ? '未通过：$message' : '测试未通过')
            : '未经测试（点击「测试」验证连通）');

    return AnimatedContainer(
      key: interactive ? Key('model_card_$pid') : null,
      duration: const Duration(milliseconds: 220),
      width: 248,
      height: 94,
      padding: const EdgeInsets.fromLTRB(14, 9, 11, 9),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [tone.bgTop, tone.bgBottom],
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: draggingFeedback ? const Color(0xFF7DD3FC) : tone.border,
          width: draggingFeedback ? 1.8 : 1.25,
        ),
        boxShadow: [
          BoxShadow(color: tone.glow, blurRadius: 14, offset: const Offset(0, 4)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // 顶部行：拖拽把手 + 标准模型 ID 名称 + 删除按钮
          Row(
            children: [
              Icon(
                Icons.drag_indicator_rounded,
                size: 14,
                color: tone.textTint.withValues(alpha: 0.78),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Tooltip(
                  message: '$label\n接口：$baseUrl\n状态：$statusTip',
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      letterSpacing: 0.1,
                    ),
                  ),
                ),
              ),
              if (interactive) ...[
                const SizedBox(width: 4),
                Tooltip(
                  message: '删除模型卡「$label」',
                  child: InkWell(
                    key: Key('delete_model_card_$pid'),
                    onTap: () => _handleDeleteModelCard(s, pr),
                    borderRadius: BorderRadius.circular(6),
                    child: const Padding(
                      padding: EdgeInsets.all(2),
                      child: Icon(Icons.close_rounded, size: 14, color: Color(0x99CBD5E1)),
                    ),
                  ),
                ),
              ],
            ],
          ),

          // 底部行：配置按钮 + 测试按钮 + 红黄绿三色指示灯（严格还原手绘图）
          Row(
            children: [
              _cardMiniBtn(
                key: interactive ? Key('config_model_card_$pid') : null,
                label: '配置',
                onTap: interactive ? () => _openConfigureModelDialog(s, pr) : null,
              ),
              const SizedBox(width: 7),
              _cardMiniBtn(
                key: interactive ? Key('test_model_card_$pid') : null,
                label: isPinging ? '测中' : '测试',
                loading: isPinging,
                onTap: (interactive && !isPinging) ? () => s.pingProvider(pid) : null,
              ),
              const Spacer(),
              Tooltip(
                message: statusTip,
                child: _TrafficLight3(status: status, pinging: isPinging),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildAddModelSlot(StudioStore s, {required bool primary}) {
    return Tooltip(
      message: '添加新的模型卡（最多 8 张）',
      child: InkWell(
        key: primary ? const Key('act2_add_model_btn') : null,
        onTap: () => _openAddModelDialog(s),
        borderRadius: BorderRadius.circular(12),
        child: CustomPaint(
          painter: _DashedRectPainter(
            color: primary ? const Color(0x7038BDF8) : const Color(0x3894A3B8),
            radius: 12,
          ),
          child: Container(
            width: 146,
            height: 94,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: primary ? const Color(0x1638BDF8) : const Color(0x0AFFFFFF),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.add_rounded,
                  size: 26,
                  color: primary ? const Color(0xFF7DD3FC) : const Color(0xFF64748B),
                ),
                const SizedBox(height: 4),
                Text(
                  '添加模型卡',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: primary ? const Color(0xFFBAE6FD) : const Color(0xFF64748B),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // AI 仅协助专属左区：「你当主帅 · AI 协助守则」
  // ===========================================================================
  Widget _buildAssistRulesPanel(StudioStore s, String orchMode) {
    final isSingle = orchMode == 'single';
    const boundaries = <(String, String, String)>[
      ('🛡', '只提建议，绝不擅自改你的策略', '买卖条件由你用积木或代码亲自拍板，AI 修改建议必须你点确认才生效'),
      ('🔍', '专职挑刺找漏洞、查“马后炮”', '帮你的策略做压力体检，盯紧偷看后市、高估收益与漏算手续费的暗坑'),
      ('⚡', '随时升级为「AI 参与更多」', '进入主控台后右上角一键切换协作方式，模型卡与数据配置全部自动保留'),
    ];

    return Container(
      key: const Key('act2_assist_rules_panel'),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      decoration: BoxDecoration(
        color: const Color(0xB809142A),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0x5510B981), width: 1.2),
        boxShadow: const [
          BoxShadow(color: Color(0x38020617), blurRadius: 22, offset: Offset(0, 10)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Text(
                    '人主控 · 协助守则',
                    style: TextStyle(fontSize: 19.5, fontWeight: FontWeight.w900, color: Colors.white),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0x2810B981),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: const Color(0x7034D399)),
                    ),
                    child: const Text(
                      '不越权不抢戏',
                      style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w800, color: Color(0xFF6EE7B7)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              for (int i = 0; i < boundaries.length; i++) ...[
                if (i > 0) const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
                  decoration: BoxDecoration(
                    color: const Color(0x52050C1B),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0x3094A3B8)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(boundaries[i].$1, style: const TextStyle(fontSize: 18)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              boundaries[i].$2,
                              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Colors.white),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              boundaries[i].$3,
                              style: const TextStyle(fontSize: 13, color: Color(0xFF94A3B8), height: 1.38),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          Center(
            child: InkWell(
              onTap: () => _setOrchMode(s, isSingle ? 'dual' : 'single'),
              borderRadius: BorderRadius.circular(99),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0x2010B981),
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: const Color(0x6610B981)),
                ),
                child: Text(
                  isSingle
                      ? '✓ 当前：单助手轻量协助（省额度、更快 · 点此切双助手）'
                      : '⇄ 当前：双助手互相复核（点此切回单助手轻量模式）',
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF6EE7B7)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // AI 仅协助专属右区：「给 2 位 AI 助手安排工位」（支持左键拖拽卡位，实时同步后端）
  // ===========================================================================
  Widget _buildAssistSlotsPanel(StudioStore s) {
    final routes = s.roleRoutes;
    final reviewer = '${routes['reviewer'] ?? ''}'.trim();
    final writer = '${routes['writer'] ?? ''}'.trim();
    final strategyHelperModel = reviewer.isNotEmpty ? reviewer : writer;

    final primaryExpert = s.researchExperts.isNotEmpty ? s.researchExperts.first : null;
    final expertId = '${primaryExpert?['id'] ?? 'e_tech'}';
    final expertName = '${primaryExpert?['name'] ?? '走势看盘员'}';
    final researchHelperModel = '${primaryExpert?['model'] ?? ''}'.trim();

    return Container(
      key: const Key('act2_assist_slots_panel'),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      decoration: BoxDecoration(
        color: const Color(0xB809142A),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0x5538BDF8), width: 1.2),
        boxShadow: const [
          BoxShadow(color: Color(0x38020617), blurRadius: 22, offset: Offset(0, 10)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              const Text(
                '轻助手工位',
                style: TextStyle(fontSize: 19.5, fontWeight: FontWeight.w900, color: Colors.white),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  '只需配 1~2 位得力助手，不用铺一整套多角色团队',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13.5, color: Color(0xFF94A3B8)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _buildAssistDragSlot(
                  s: s,
                  slotKey: 'assist_strategy_helper',
                  widgetKey: const Key('drop_slot_assist_strategy'),
                  roleBadge: '把关',
                  badgeColor: const Color(0xFF34D399),
                  slotLabel: '1号助手：策略找茬助手',
                  roleIntro: '你搭好买卖规则后，专门帮你查漏洞、看有没有偷看未来和假收益',
                  assignedModel: strategyHelperModel,
                  onAssign: (label) async {
                    _triggerSnapPulse('assist_strategy_helper');
                    await s.saveRoleRoutes(
                      {...s.roleRoutes, 'orch_mode': _orchMode(s), 'writer': label, 'reviewer': label},
                      silentToast: true,
                    );
                    if (label.isNotEmpty) {
                      s.showToast('✓ 已将「$label」安排至「策略找茬助手」');
                    }
                  },
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: _buildAssistDragSlot(
                  s: s,
                  slotKey: 'assist_research_helper',
                  widgetKey: const Key('drop_slot_assist_research'),
                  roleBadge: '可选',
                  badgeColor: const Color(0xFFA78BFA),
                  slotLabel: '2号助手：个股查资料助手',
                  roleIntro: '想看某只股票基本面或近期走势时，一键帮你整理成大白话要点',
                  assignedModel: researchHelperModel,
                  onAssign: (label) async {
                    _triggerSnapPulse('assist_research_helper');
                    await s.updateResearchExpertModel(expertId, label, silentToast: true);
                    if (label.isNotEmpty) {
                      s.showToast('✓ 已将「$label」安排至「个股查资料助手（$expertName）」');
                    }
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Text(
            '提示：这两个工位都可先空着，进入主控台后一样能直接用大白话积木搭策略并跑本机真实行情验真',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.8, color: Color(0xFF94A3B8)),
          ),
        ],
      ),
    );
  }

  Widget _buildAssistDragSlot({
    required StudioStore s,
    required String slotKey,
    required Key widgetKey,
    required String roleBadge,
    required Color badgeColor,
    required String slotLabel,
    required String roleIntro,
    required String assignedModel,
    required Future<void> Function(String label) onAssign,
  }) {
    final isDraggingAny = _draggingProvider != null;
    final justSnapped = _justSnappedSlotKey == slotKey;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DragTarget<JsonMap>(
          onWillAcceptWithDetails: (_) => true,
          onAcceptWithDetails: (details) {
            final label = _providerLabel(details.data);
            unawaited(onAssign(label));
          },
          builder: (context, candidateData, rejectedData) {
            final hovering = candidateData.isNotEmpty;
            final hasModel = assignedModel.isNotEmpty;
            final st = hasModel ? s.resolveModelNameStatus(assignedModel) : null;
            final tone = hasModel ? _toneColors(st!.status) : null;
            final isPinging = st != null && st.providerId.isNotEmpty && s.pingingProviderIds.contains(st.providerId);

            return AnimatedScale(
              scale: hovering ? 1.03 : (justSnapped ? 1.02 : 1.0),
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutBack,
              child: CustomPaint(
                foregroundPainter: (hovering || justSnapped)
                    ? _ReticleBracketPainter(
                        color: justSnapped ? const Color(0xFF34D399) : const Color(0xFF38BDF8),
                        inset: hovering ? 3 : 1,
                      )
                    : null,
                child: AnimatedContainer(
                  key: widgetKey,
                  duration: const Duration(milliseconds: 190),
                  height: 138,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    gradient: hasModel && !hovering
                        ? LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [tone!.bgTop, tone.bgBottom],
                          )
                        : null,
                    color: hovering
                        ? const Color(0x3338BDF8)
                        : (!hasModel
                            ? (isDraggingAny ? const Color(0x1C38BDF8) : const Color(0x52050C1B))
                            : null),
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(
                      color: hovering
                          ? const Color(0xFF7DD3FC)
                          : (justSnapped
                              ? const Color(0xFF34D399)
                              : (hasModel
                                  ? tone!.border
                                  : (isDraggingAny ? const Color(0x8838BDF8) : const Color(0x3694A3B8)))),
                      width: (hovering || justSnapped) ? 1.8 : 1.2,
                    ),
                    boxShadow: hovering
                        ? const [BoxShadow(color: Color(0x5538BDF8), blurRadius: 20, spreadRadius: 1)]
                        : (justSnapped
                            ? const [BoxShadow(color: Color(0x5534D399), blurRadius: 18)]
                            : (hasModel ? [BoxShadow(color: tone!.glow, blurRadius: 12)] : null)),
                  ),
                  child: hovering
                      ? _buildSnapTargetOverlay(_providerLabel(candidateData.first!))
                      : (hasModel
                          ? _buildOccupiedWorkshopBody(
                              modelLabel: assignedModel,
                              status: st!.status,
                              shortTag: st.shortTag,
                              isPinging: isPinging,
                              onClear: () => onAssign(''),
                            )
                          : _buildEmptyWorkshopBody(isDraggingAny: isDraggingAny)),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7.5, vertical: 2.5),
              decoration: BoxDecoration(
                color: badgeColor.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(5),
                border: Border.all(color: badgeColor.withValues(alpha: 0.55)),
              ),
              child: Text(
                roleBadge,
                style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w800, color: badgeColor),
              ),
            ),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                slotLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15.2, fontWeight: FontWeight.w800, color: Colors.white),
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        Text(
          roleIntro,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13.2, color: Color(0xFF94A3B8), height: 1.4),
        ),
      ],
    );
  }

  // ===========================================================================
  // 中央左区：策略工坊（单工位 / 红蓝对抗[默认] / 三工位）
  // ===========================================================================
  Widget _buildStrategyWorkshopPanel(StudioStore s, String orchMode) {
    final routes = s.roleRoutes;
    final writer = '${routes['writer'] ?? ''}'.trim();
    final reviewer = '${routes['reviewer'] ?? ''}'.trim();
    final optimizer = '${routes['optimizer'] ?? ''}'.trim();
    final forbidSame = _forbidSameFamily(s);

    final slot1 = _buildWorkshopSlotUnit(
      s: s,
      slotKey: 'workshop_writer',
      field: 'writer',
      slotLabel: '1号工位：策略编辑员',
      roleBadge: '蓝队',
      badgeColor: const Color(0xFF38BDF8),
      roleIntro: '把你的买卖想法写成自动交易规则，不断打磨改进',
      assignedModel: writer,
      slotHeight: orchMode == 'multi' ? 88 : 118,
    );

    final slot2 = _buildWorkshopSlotUnit(
      s: s,
      slotKey: 'workshop_reviewer',
      field: 'reviewer',
      slotLabel: '2号工位：策略审查员',
      roleBadge: '红队',
      badgeColor: const Color(0xFFFB7185),
      roleIntro: '专门挑刺找毛病，查清有没有偷看后市、纸面假赚钱的坑',
      assignedModel: reviewer,
      slotHeight: orchMode == 'multi' ? 88 : 118,
    );

    final slot3 = _buildWorkshopSlotUnit(
      s: s,
      slotKey: 'workshop_optimizer',
      field: 'optimizer',
      slotLabel: '3号工位：优化精简员',
      roleBadge: '精简',
      badgeColor: const Color(0xFFA78BFA),
      roleIntro: '删掉多余啰嗦的买卖条件，让策略在真实行情里更抗跌、更稳当',
      assignedModel: optimizer,
      slotHeight: 84,
    );

    return Container(
      key: const Key('act2_strategy_workshop_panel'),
      padding: const EdgeInsets.fromLTRB(18, 13, 18, 13),
      decoration: BoxDecoration(
        color: const Color(0xB809142A),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0x4D38BDF8), width: 1.2),
        boxShadow: const [
          BoxShadow(color: Color(0x38020617), blurRadius: 22, offset: Offset(0, 10)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // 标题行 + 大白话附属说明 + 右上角三工位模式切换
          Row(
            children: [
              const Text(
                '策略工坊',
                style: TextStyle(fontSize: 19.5, fontWeight: FontWeight.w900, color: Colors.white),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'AI编辑自动交易规则并反复找漏洞',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13.5, color: Color(0xFF94A3B8)),
                ),
              ),
              const SizedBox(width: 8),
              _buildOrchModeSwitcher(s, orchMode),
            ],
          ),
          const SizedBox(height: 12),

          // 工位布局区（单工位 1 格 / 红蓝对抗 2 格 / 三工位 上2下1宽格）
          Center(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 240),
              child: KeyedSubtree(
                key: ValueKey('orch_layout_$orchMode'),
                child: switch (orchMode) {
                  'single' => Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 320),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: slot1,
                        ),
                      ),
                    ),
                  'multi' => Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: slot1),
                            const SizedBox(width: 14),
                            Expanded(child: slot2),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Center(
                          child: FractionallySizedBox(
                            widthFactor: 0.78,
                            child: slot3,
                          ),
                        ),
                      ],
                    ),
                  _ => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: slot1),
                          const SizedBox(width: 14),
                          Expanded(child: slot2),
                        ],
                      ),
                    ),
                },
              ),
            ),
          ),

          if (orchMode != 'single') ...[
            const SizedBox(height: 10),
            Center(
              child: InkWell(
                onTap: () => s.saveRoleRoutes(
                  {...s.roleRoutes, 'forbid_same_family': !forbidSame},
                  silentToast: true,
                ),
                borderRadius: BorderRadius.circular(99),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(
                    color: forbidSame ? const Color(0x2010B981) : const Color(0x14FFFFFF),
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(
                      color: forbidSame ? const Color(0x6610B981) : const Color(0x2E94A3B8),
                    ),
                  ),
                  child: Text(
                    forbidSame ? '⇄ 禁止同一家 AI 自写自查（防互相护短）' : '⇄ 允许同一家 AI 自己写自己查',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: forbidSame ? const Color(0xFF6EE7B7) : const Color(0xFF94A3B8),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildOrchModeSwitcher(StudioStore s, String current) {
    const items = <(String, String)>[
      ('single', '单工位'),
      ('dual', '红蓝对抗'),
      ('multi', '三工位'),
    ];
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: const Color(0x88040A17),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: const Color(0x3494A3B8)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: items.map((item) {
          final on = current == item.$1;
          return InkWell(
            key: Key('act2_orch_${item.$1}'),
            onTap: () => _setOrchMode(s, item.$1),
            borderRadius: BorderRadius.circular(7),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5.5),
              decoration: BoxDecoration(
                color: on ? const Color(0x3D38BDF8) : Colors.transparent,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: on ? const Color(0x9938BDF8) : Colors.transparent),
              ),
              child: Text(
                item.$2,
                style: TextStyle(
                  fontSize: 13.2,
                  fontWeight: on ? FontWeight.w800 : FontWeight.w600,
                  color: on ? const Color(0xFFBAE6FD) : const Color(0xFF94A3B8),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildWorkshopSlotUnit({
    required StudioStore s,
    required String slotKey,
    required String field,
    required String slotLabel,
    required String roleBadge,
    required Color badgeColor,
    required String roleIntro,
    required String assignedModel,
    required double slotHeight,
  }) {
    final isDraggingAny = _draggingProvider != null;
    final justSnapped = _justSnappedSlotKey == slotKey;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DragTarget<JsonMap>(
          onWillAcceptWithDetails: (_) => true,
          onAcceptWithDetails: (details) {
            final label = _providerLabel(details.data);
            unawaited(_assignWorkshopSlot(s, field, slotKey, label));
          },
          builder: (context, candidateData, rejectedData) {
            final hovering = candidateData.isNotEmpty;
            final hasModel = assignedModel.isNotEmpty;
            final st = hasModel ? s.resolveModelNameStatus(assignedModel) : null;
            final tone = hasModel ? _toneColors(st!.status) : null;
            final isPinging = st != null && st.providerId.isNotEmpty && s.pingingProviderIds.contains(st.providerId);

            return AnimatedScale(
              scale: hovering ? 1.03 : (justSnapped ? 1.02 : 1.0),
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutBack,
              child: CustomPaint(
                foregroundPainter: (hovering || justSnapped)
                    ? _ReticleBracketPainter(
                        color: justSnapped ? const Color(0xFF34D399) : const Color(0xFF38BDF8),
                        inset: hovering ? 3 : 1,
                      )
                    : null,
                child: AnimatedContainer(
                  key: Key('drop_slot_$field'),
                  duration: const Duration(milliseconds: 190),
                  height: slotHeight,
                  padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
                  decoration: BoxDecoration(
                    gradient: hasModel && !hovering
                        ? LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [tone!.bgTop, tone.bgBottom],
                          )
                        : null,
                    color: hovering
                        ? const Color(0x3338BDF8)
                        : (!hasModel
                            ? (isDraggingAny ? const Color(0x1C38BDF8) : const Color(0x52050C1B))
                            : null),
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(
                      color: hovering
                          ? const Color(0xFF7DD3FC)
                          : (justSnapped
                              ? const Color(0xFF34D399)
                              : (hasModel
                                  ? tone!.border
                                  : (isDraggingAny ? const Color(0x8838BDF8) : const Color(0x3694A3B8)))),
                      width: (hovering || justSnapped) ? 1.8 : 1.2,
                    ),
                    boxShadow: hovering
                        ? const [BoxShadow(color: Color(0x5538BDF8), blurRadius: 20, spreadRadius: 1)]
                        : (justSnapped
                            ? const [BoxShadow(color: Color(0x5534D399), blurRadius: 18)]
                            : (hasModel ? [BoxShadow(color: tone!.glow, blurRadius: 12)] : null)),
                  ),
                  child: hovering
                      ? _buildSnapTargetOverlay(_providerLabel(candidateData.first!))
                      : (hasModel
                          ? _buildOccupiedWorkshopBody(
                              modelLabel: assignedModel,
                              status: st!.status,
                              shortTag: st.shortTag,
                              isPinging: isPinging,
                              onClear: () => _assignWorkshopSlot(s, field, slotKey, ''),
                            )
                          : _buildEmptyWorkshopBody(isDraggingAny: isDraggingAny)),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 8),
        // 工位下方岗位名称与岗位介绍（严格按照要求展示）
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7.5, vertical: 2.5),
              decoration: BoxDecoration(
                color: badgeColor.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(5),
                border: Border.all(color: badgeColor.withValues(alpha: 0.55)),
              ),
              child: Text(
                roleBadge,
                style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w800, color: badgeColor),
              ),
            ),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                slotLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15.2, fontWeight: FontWeight.w800, color: Colors.white),
              ),
            ),
            const SizedBox(width: 6),
            StationPersonaGearButton(
              key: Key('act2_persona_btn_$field'),
              p: widget.p,
              hasCustomPersona: s.workshopSlotHasCustomPersona(field),
              darkSurface: true,
              size: 24,
              onTap: () => showWorkshopStationPersonaDialog(
                context,
                widget.p,
                s,
                slot: field,
                roleName: slotLabel,
                assignedModel: assignedModel,
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        Text(
          roleIntro,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13.2, color: Color(0xFF94A3B8), height: 1.4),
        ),
      ],
    );
  }

  Widget _buildEmptyWorkshopBody({required bool isDraggingAny}) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: isDraggingAny ? const Color(0x2A38BDF8) : const Color(0x1694A3B8),
              shape: BoxShape.circle,
              border: Border.all(
                color: isDraggingAny ? const Color(0xAA38BDF8) : const Color(0x3694A3B8),
              ),
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.add_rounded,
              size: 21,
              color: isDraggingAny ? const Color(0xFF7DD3FC) : const Color(0xFF64748B),
            ),
          ),
          const SizedBox(height: 7),
          Text(
            isDraggingAny ? '拖放至此上岗' : '空，拖入AI员工进工位',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: isDraggingAny ? const Color(0xFFBAE6FD) : const Color(0xFF94A3B8),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSnapTargetOverlay(String incomingLabel) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.center_focus_strong_rounded, size: 22, color: Color(0xFF7DD3FC)),
          const SizedBox(height: 4),
          Text(
            '对准卡位 · 松开放入「$incomingLabel」',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Color(0xFFE0F2FE)),
          ),
        ],
      ),
    );
  }

  Widget _buildOccupiedWorkshopBody({
    required String modelLabel,
    required String status,
    required String shortTag,
    required bool isPinging,
    required VoidCallback onClear,
  }) {
    final tone = _toneColors(status);
    final statusWord = status == 'passed'
        ? '已连通 · $shortTag'
        : (status == 'failed' ? '未通过 · 请在顶部排查' : '未测试 · 顶部可一键测');

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                modelLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w900, color: Colors.white),
              ),
              const SizedBox(height: 5),
              Text(
                isPinging ? '正在探测连通…' : statusWord,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: tone.textTint),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Tooltip(
              message: '移出该工位',
              child: InkWell(
                onTap: onClear,
                borderRadius: BorderRadius.circular(6),
                child: const Padding(
                  padding: EdgeInsets.all(2),
                  child: Icon(Icons.close_rounded, size: 15, color: Color(0xB8CBD5E1)),
                ),
              ),
            ),
            _TrafficLight3(status: status, pinging: isPinging),
          ],
        ),
      ],
    );
  }

  // ===========================================================================
  // 中央右区：投资研究部（左右两排空工位 + 右上角新增岗位）
  // ===========================================================================
  Widget _buildResearchDeptPanel(StudioStore s, int assignedCount) {
    final experts = s.researchExperts;

    return Container(
      key: const Key('act2_research_dept_panel'),
      padding: const EdgeInsets.fromLTRB(18, 13, 18, 13),
      decoration: BoxDecoration(
        color: const Color(0xB809142A),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0x4D8B5CF6), width: 1.2),
        boxShadow: const [
          BoxShadow(color: Color(0x38020617), blurRadius: 22, offset: Offset(0, 10)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Text(
                '投资研究部',
                style: TextStyle(fontSize: 19.5, fontWeight: FontWeight.w900, color: Colors.white),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  '个股研究，决定是否加入交易',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13.5, color: Color(0xFF94A3B8)),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '$assignedCount/${experts.length}',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF94A3B8)),
              ),
              const SizedBox(width: 8),
              InkWell(
                key: const Key('act2_add_expert_btn'),
                onTap: () => _openAddExpertDialog(s),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0x2C8B5CF6),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0x80A78BFA)),
                  ),
                  child: const Text(
                    '＋ 新增工位',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Color(0xFFEDE9FE)),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (experts.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 36),
              child: Text(
                '暂无投研工位，请点击右上角「＋ 新增工位」',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
              ),
            )
          else
            // 严格左右两排网格分布
            Column(
              children: [
                for (int i = 0; i < experts.length; i += 2) ...[
                  if (i > 0) const SizedBox(height: 7),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: _buildResearchDropCard(s, experts[i])),
                      const SizedBox(width: 10),
                      Expanded(
                        child: (i + 1 < experts.length)
                            ? _buildResearchDropCard(s, experts[i + 1])
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildResearchDropCard(StudioStore s, JsonMap exp) {
    final id = '${exp['id'] ?? ''}';
    final name = '${exp['name'] ?? '研究员'}';
    final desc = '${exp['role_desc'] ?? ''}'.trim();
    final assignedModel = '${exp['model'] ?? ''}'.trim();
    final isCustom = exp['is_custom'] == true;
    final slotKey = 'exp_$id';
    final isDraggingAny = _draggingProvider != null;
    final justSnapped = _justSnappedSlotKey == slotKey;

    return DragTarget<JsonMap>(
      onWillAcceptWithDetails: (_) => true,
      onAcceptWithDetails: (details) {
        final label = _providerLabel(details.data);
        unawaited(_assignResearchSlot(s, id, name, label));
      },
      builder: (context, candidateData, rejectedData) {
        final hovering = candidateData.isNotEmpty;
        final hasModel = assignedModel.isNotEmpty;
        final st = hasModel ? s.resolveModelNameStatus(assignedModel) : null;
        final tone = hasModel ? _toneColors(st!.status) : null;
        final isPinging = st != null && st.providerId.isNotEmpty && s.pingingProviderIds.contains(st.providerId);

        return AnimatedScale(
          scale: hovering ? 1.03 : (justSnapped ? 1.02 : 1.0),
          duration: const Duration(milliseconds: 170),
          curve: Curves.easeOutBack,
          child: CustomPaint(
            foregroundPainter: (hovering || justSnapped)
                ? _ReticleBracketPainter(
                    color: justSnapped ? const Color(0xFF34D399) : const Color(0xFFA78BFA),
                    inset: hovering ? 2.5 : 1,
                    armLength: 11,
                  )
                : null,
            child: AnimatedContainer(
              key: Key('drop_expert_$id'),
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.fromLTRB(13, 8, 12, 8),
              decoration: BoxDecoration(
                gradient: hasModel && !hovering
                    ? LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [tone!.bgTop, tone.bgBottom],
                      )
                    : null,
                color: hovering
                    ? const Color(0x368B5CF6)
                    : (!hasModel
                        ? (isDraggingAny ? const Color(0x1E8B5CF6) : const Color(0x52050C1B))
                        : null),
                borderRadius: BorderRadius.circular(11),
                border: Border.all(
                  color: hovering
                      ? const Color(0xFFC4B5FD)
                      : (justSnapped
                          ? const Color(0xFF34D399)
                          : (hasModel
                              ? tone!.border
                              : (isDraggingAny ? const Color(0x88A78BFA) : const Color(0x3094A3B8)))),
                  width: (hovering || justSnapped) ? 1.7 : 1.1,
                ),
                boxShadow: hovering
                    ? const [BoxShadow(color: Color(0x4D8B5CF6), blurRadius: 16)]
                    : (hasModel ? [BoxShadow(color: tone!.glow, blurRadius: 10)] : null),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Colors.white),
                        ),
                      ),
                      const SizedBox(width: 6),
                      StationPersonaGearButton(
                        key: Key('act2_persona_btn_exp_$id'),
                        p: widget.p,
                        hasCustomPersona: s.researchExpertHasCustomPersona(exp),
                        darkSurface: true,
                        size: 23,
                        onTap: () => showResearchExpertPersonaDialog(
                          context,
                          widget.p,
                          s,
                          expert: exp,
                        ),
                      ),
                      if (isCustom) ...[
                        const SizedBox(width: 4),
                        Tooltip(
                          message: '移除自定义工位',
                          child: InkWell(
                            onTap: () => s.deleteResearchExpert(id),
                            borderRadius: BorderRadius.circular(5),
                            child: const Padding(
                              padding: EdgeInsets.all(2),
                              child: Icon(Icons.delete_outline_rounded, size: 13.5, color: Color(0x99FDA4AF)),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (desc.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      desc,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.6, color: Color(0xFF94A3B8)),
                    ),
                  ],
                  const SizedBox(height: 6),
                  if (hovering)
                    Container(
                      height: 36,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: const Color(0x30C4B5FD),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xAAEDE9FE)),
                      ),
                      child: Text(
                        '⌖ 松开放入「${_providerLabel(candidateData.first!)}」',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Colors.white),
                      ),
                    )
                  else if (hasModel)
                    Container(
                      height: 36,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: const Color(0x66040A17),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: tone!.border.withValues(alpha: 0.72)),
                      ),
                      child: Row(
                        children: [
                          _TrafficLight3(status: st!.status, pinging: isPinging, horizontal: true),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              assignedModel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Colors.white),
                            ),
                          ),
                          Tooltip(
                            message: '清空该工位 AI 员工',
                            child: InkWell(
                              onTap: () => _assignResearchSlot(s, id, name, ''),
                              borderRadius: BorderRadius.circular(5),
                              child: const Padding(
                                padding: EdgeInsets.all(2),
                                child: Icon(Icons.close_rounded, size: 15, color: Color(0xB8CBD5E1)),
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    Container(
                      height: 36,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: isDraggingAny ? const Color(0x22A78BFA) : const Color(0x3A040A17),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isDraggingAny ? const Color(0x88C4B5FD) : const Color(0x2894A3B8),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.add_rounded,
                            size: 16.5,
                            color: isDraggingAny ? const Color(0xFFDDD6FE) : const Color(0xFF94A3B8),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            isDraggingAny ? '拖放至此上岗' : '空，拖入AI员工进工位',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.8,
                              fontWeight: FontWeight.w700,
                              color: isDraggingAny ? const Color(0xFFEDE9FE) : const Color(0xFF94A3B8),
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
      },
    );
  }

  // ===========================================================================
  // 弹窗：删除已指派工位的模型卡（二次确认守卫）
  // ===========================================================================
  Future<void> _handleDeleteModelCard(StudioStore s, JsonMap pr) async {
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
        backgroundColor: const Color(0xFF0C182E),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: Color(0x88FB7185)),
        ),
        title: Row(
          children: [
            const Icon(Icons.warning_amber_rounded, color: Color(0xFFFB7185), size: 22),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '删除已上岗的模型卡「$label」？',
                style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: Colors.white),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 430,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '该模型卡已在下方以下工位完成配置，删除后这些工位将被自动清空：',
                style: TextStyle(fontSize: 12.8, color: Color(0xFFCBD5E1), height: 1.5),
              ),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0x28F43F5E),
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: const Color(0x55FB7185)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: assigned
                      .map(
                        (slot) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2.5),
                          child: Text(
                            '• $slot',
                            style: const TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700, color: Color(0xFFFFE4E6)),
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消', style: TextStyle(color: Color(0xFF94A3B8))),
          ),
          FilledButton(
            key: const Key('confirm_delete_assigned_model_btn'),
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
  // 弹窗：配置单张模型卡（模型 ID 名称 + 接口地址 + API-KEY）
  // ===========================================================================
  Future<void> _openConfigureModelDialog(StudioStore s, JsonMap pr) async {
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
          backgroundColor: const Color(0xFF0C182E),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Color(0x5538BDF8)),
          ),
          title: const Text(
            '配置模型卡',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white),
          ),
          content: SizedBox(
            width: 450,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: midCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700),
                  decoration: _dlgInputDeco(
                    label: '模型 ID 名称',
                    hint: '例如 deepseek-reasoner / qwen-max / moonshot-v1-128k',
                    helper: '模型卡标题与已分配工位名称将实时同步为此模型 ID',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: urlCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: _dlgInputDeco(
                    label: '接口地址 (Base URL)',
                    hint: 'https://api.deepseek.com/v1',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: keyCtrl,
                  obscureText: obscureKey,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: _dlgInputDeco(
                    label: isLocal ? 'API-KEY（本机 Ollama 可留空）' : 'API-KEY（仅保存在本机安全凭据库）',
                    hint: keyConfigured ? '当前已保存 ${pr['key_mask'] ?? ''} · 留空则保持不变' : 'sk-...',
                    suffix: IconButton(
                      icon: Icon(
                        obscureKey ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                        size: 17,
                        color: const Color(0xFF94A3B8),
                      ),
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
                child: const Text('清除 Key', style: TextStyle(color: Color(0xFFFB7185))),
              ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消', style: TextStyle(color: Color(0xFF94A3B8))),
            ),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF7DD3FC),
                side: const BorderSide(color: Color(0x6638BDF8)),
              ),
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
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF2563EB)),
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
  // 弹窗：添加新模型卡（快捷厂商预设 + 模型 ID / 接口 / API-KEY）
  // ===========================================================================
  Future<void> _openAddModelDialog(StudioStore s) async {
    final midCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    final keyCtrl = TextEditingController();
    bool obscureKey = true;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: const Color(0xFF0C182E),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Color(0x5538BDF8)),
          ),
          title: const Text(
            '添加模型卡',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white),
          ),
          content: SizedBox(
            width: 470,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '快捷填入主流厂商（点击即自动填好模型 ID 与接口地址）：',
                  style: TextStyle(fontSize: 11.8, color: Color(0xFF94A3B8)),
                ),
                const SizedBox(height: 8),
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
                          color: picked ? const Color(0x3638BDF8) : const Color(0x16FFFFFF),
                          borderRadius: BorderRadius.circular(7),
                          border: Border.all(
                            color: picked ? const Color(0xAA38BDF8) : const Color(0x2E94A3B8),
                          ),
                        ),
                        child: Text(
                          vp.label,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: picked ? const Color(0xFFBAE6FD) : const Color(0xFFCBD5E1),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: midCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700),
                  decoration: _dlgInputDeco(
                    label: '模型 ID 名称（即模型卡名称）',
                    hint: '例如 moonshot-v1-128k / gemini-2.5-pro / gpt-4.1',
                  ),
                ),
                const SizedBox(height: 11),
                TextField(
                  controller: urlCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: _dlgInputDeco(
                    label: '接口地址 (Base URL)',
                    hint: 'https://api.moonshot.cn/v1',
                  ),
                ),
                const SizedBox(height: 11),
                TextField(
                  controller: keyCtrl,
                  obscureText: obscureKey,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: _dlgInputDeco(
                    label: 'API-KEY（可先留空，后续点「配置」再补）',
                    hint: 'sk-...',
                    suffix: IconButton(
                      icon: Icon(
                        obscureKey ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                        size: 17,
                        color: const Color(0xFF94A3B8),
                      ),
                      onPressed: () => setDlg(() => obscureKey = !obscureKey),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消', style: TextStyle(color: Color(0xFF94A3B8))),
            ),
            FilledButton(
              key: const Key('confirm_add_model_btn'),
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF2563EB)),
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
              child: const Text('添加到顶部模型区'),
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
  // 弹窗：投资研究部新增工位（创建后以空工位入列，直接可拖 AI 员工上岗）
  // ===========================================================================
  Future<void> _openAddExpertDialog(StudioStore s) async {
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    String reqModule = 'basic';
    const modChoices = <(String, String)>[
      ('basic', '基础行情'),
      ('financial', '财报与赚钱能力'),
      ('valuation', '股价贵不贵'),
      ('capital', '主力资金与借钱买'),
      ('research', '券商机构看法'),
      ('index_sector', '大盘与行业板块'),
    ];

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: const Color(0xFF0C182E),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Color(0x668B5CF6)),
          ),
          title: const Text(
            '新增投资研究部工位',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white),
          ),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: nameCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 13.5),
                  decoration: _dlgInputDeco(
                    label: '工位名称',
                    hint: '例如：龙头热点盯盘员 / 行业轮动观察员',
                  ),
                ),
                const SizedBox(height: 11),
                TextField(
                  controller: descCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: _dlgInputDeco(
                    label: '工位职责简介',
                    hint: '例如：盯着成交额突然放大、领涨板块里的强股',
                  ),
                ),
                const SizedBox(height: 11),
                DropdownButtonFormField<String>(
                  initialValue: reqModule,
                  dropdownColor: const Color(0xFF0E1B34),
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: _dlgInputDeco(label: '配套行情数据包', hint: ''),
                  items: modChoices
                      .map((m) => DropdownMenuItem(value: m.$1, child: Text(m.$2)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setDlg(() => reqModule = v);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消', style: TextStyle(color: Color(0xFF94A3B8))),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF7C3AED)),
              onPressed: () async {
                final nm = nameCtrl.text.trim();
                if (nm.isEmpty) return;
                Navigator.pop(ctx);
                await s.addResearchExpert(
                  nm,
                  descCtrl.text.trim().isEmpty ? '帮你从不同角度把单只股票查清楚' : descCtrl.text.trim(),
                  '',
                  requiredModule: reqModule,
                );
              },
              child: const Text('新增到投资研究部'),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    descCtrl.dispose();
  }

  // ===========================================================================
  // 局部视觉小组件
  // ===========================================================================
  Widget _miniLegendDot(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            boxShadow: [BoxShadow(color: color.withValues(alpha: 0.7), blurRadius: 5)],
          ),
        ),
        const SizedBox(width: 5),
        Text(label, style: const TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8))),
      ],
    );
  }

  Widget _cardMiniBtn({
    Key? key,
    required String label,
    bool loading = false,
    VoidCallback? onTap,
  }) {
    return InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(7),
      child: Container(
        height: 31,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0x28FFFFFF),
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: const Color(0x42CBD5E1)),
        ),
        child: loading
            ? const SizedBox(
                width: 13,
                height: 13,
                child: CircularProgressIndicator(strokeWidth: 1.8, color: Color(0xFF7DD3FC)),
              )
            : Text(
                label,
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Colors.white),
              ),
      ),
    );
  }

  InputDecoration _dlgInputDeco({required String label, required String hint, String? helper, Widget? suffix}) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      helperText: helper,
      suffixIcon: suffix,
      labelStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12.5),
      hintStyle: const TextStyle(color: Color(0xFF475569), fontSize: 12.2),
      helperStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
      filled: true,
      fillColor: const Color(0x78040A17),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(9)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(9),
        borderSide: const BorderSide(color: Color(0x3694A3B8)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(9),
        borderSide: const BorderSide(color: Color(0xAA38BDF8)),
      ),
    );
  }

  Widget _ghostBtn(String label, VoidCallback? onTap, {Key? key}) {
    return InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0x18FFFFFF),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0x3394A3B8)),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.8,
            fontWeight: FontWeight.w700,
            color: onTap == null ? const Color(0xFF64748B) : const Color(0xFFE2E8F0),
          ),
        ),
      ),
    );
  }

  Widget _primaryBtn({
    Key? key,
    required String label,
    required double width,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      width: width,
      child: SheenHeroButton(
        key: key,
        height: 42,
        enabled: true,
        showSheen: true,
        gradientColors: const [Color(0xFF2563EB), Color(0xFF0284C7), Color(0xFF10B981)],
        borderColor: const Color(0xB87DD3FC),
        shadowColor: const Color(0x662563EB),
        onTap: onTap,
        child: Text(
          label,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900, color: Colors.white),
        ),
      ),
    );
  }
}

/// 红 / 黄 / 绿三色指示灯柱（严格对应手绘图三灯：不通过亮红、未测试亮黄、通过亮绿）。
class _TrafficLight3 extends StatelessWidget {
  final String status; // 'failed' | 'untested' | 'passed'
  final bool pinging;
  final bool horizontal;

  const _TrafficLight3({
    required this.status,
    this.pinging = false,
    this.horizontal = false,
  });

  Widget _bulb(Color activeColor, bool on) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      width: horizontal ? 7 : 7.5,
      height: horizontal ? 7 : 7.5,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: on ? activeColor : const Color(0xFF263042),
        boxShadow: on
            ? [
                BoxShadow(
                  color: activeColor.withValues(alpha: 0.9),
                  blurRadius: 7,
                  spreadRadius: 0.8,
                ),
              ]
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final redOn = !pinging && status == 'failed';
    final yellowOn = pinging || (status != 'passed' && status != 'failed');
    final greenOn = !pinging && status == 'passed';

    final bulbs = [
      _bulb(const Color(0xFFFF4D6D), redOn),
      SizedBox(width: horizontal ? 3.5 : 0, height: horizontal ? 0 : 3.5),
      _bulb(const Color(0xFFFBBF24), yellowOn),
      SizedBox(width: horizontal ? 3.5 : 0, height: horizontal ? 0 : 3.5),
      _bulb(const Color(0xFF34D399), greenOn),
    ];

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: horizontal ? 5 : 4,
        vertical: horizontal ? 4 : 4.5,
      ),
      decoration: BoxDecoration(
        color: const Color(0xAA050A16),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: const Color(0x3694A3B8)),
      ),
      child: horizontal
          ? Row(mainAxisSize: MainAxisSize.min, children: bulbs)
          : Column(mainAxisSize: MainAxisSize.min, children: bulbs),
    );
  }
}

/// 拖拽悬停/卡位时的四角磁吸对准框线（⌜ ⌝ ⌞ ⌟）。
class _ReticleBracketPainter extends CustomPainter {
  final Color color;
  final double inset;
  final double armLength;

  const _ReticleBracketPainter({
    required this.color,
    this.inset = 3,
    this.armLength = 15,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final l = inset;
    final t = inset;
    final r = size.width - inset;
    final b = size.height - inset;
    final a = armLength;

    // 左上
    canvas.drawLine(Offset(l, t + a), Offset(l, t), paint);
    canvas.drawLine(Offset(l, t), Offset(l + a, t), paint);
    // 右上
    canvas.drawLine(Offset(r - a, t), Offset(r, t), paint);
    canvas.drawLine(Offset(r, t), Offset(r, t + a), paint);
    // 左下
    canvas.drawLine(Offset(l, b - a), Offset(l, b), paint);
    canvas.drawLine(Offset(l, b), Offset(l + a, b), paint);
    // 右下
    canvas.drawLine(Offset(r - a, b), Offset(r, b), paint);
    canvas.drawLine(Offset(r, b), Offset(r, b - a), paint);
  }

  @override
  bool shouldRepaint(covariant _ReticleBracketPainter old) =>
      old.color != color || old.inset != inset || old.armLength != armLength;
}

/// 虚线圆角边框绘制器（用于空模型添加槽）。
class _DashedRectPainter extends CustomPainter {
  final Color color;
  final double radius;

  const _DashedRectPainter({required this.color, this.radius = 12});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.25
      ..style = PaintingStyle.stroke;
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)));
    const dashLen = 6.0;
    const gapLen = 4.5;
    for (final metric in path.computeMetrics()) {
      double dist = 0;
      while (dist < metric.length) {
        final end = math.min(dist + dashLen, metric.length);
        canvas.drawPath(metric.extractPath(dist, end), paint);
        dist += dashLen + gapLen;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRectPainter old) =>
      old.color != color || old.radius != radius;
}
