import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import '../widgets/studio_fx.dart';
import 'journey_act2_ai_desk.dart';
import 'journey_act2_manual_lab.dart';
import 'journey_act3_data_hub.dart';
import 'journey_act4_constitution.dart';

/// 全屏沉浸式用户消费旅程舞台（第 0 幕至第 4 幕，签下交易铁律后直接进入主控台）：
/// - 第 0 幕：庄重全屏启幕（深空蓝星幕 + `SparkData Studio` 自左向右光影浮现 + 启程/继续按钮）
/// - 第 1 幕：双模式选择（左侧 AI 为主 ｜ 右侧 人工为主）
/// - 第 2 幕（按分支分流）：
///   - `ai_full`：先安排AI分工（策略工坊红蓝对抗 + 投资研究 5 工位）
///   - `manual`：配好你的本机验真考场（A 股真实撮合成本 + 本地 CSV + 6 关防坑考场）
/// - 第 3 幕：连接好数据（8 实卡 + 2 施工虚卡 + 3D 三齿轮加工引擎 + 一键测试与按需接通）
/// - 第 4 幕：定好我的交易铁律（底层安全锁 + 4 项核心红线 + 8 项硬避雷开关 + 个人拉黑股票 → 直进主控台）
class JourneyStage extends StatefulWidget {
  final StudioStore store;
  final StudioPalette p;
  final VoidCallback onRequestShutdown;

  const JourneyStage({
    super.key,
    required this.store,
    required this.p,
    required this.onRequestShutdown,
  });

  @override
  State<JourneyStage> createState() => _JourneyStageState();
}

class _JourneyStageState extends State<JourneyStage> with TickerProviderStateMixin {
  late final AnimationController _revealCtrl;
  late final AnimationController _ambientCtrl;
  bool _revealCompleted = false;

  @override
  void initState() {
    super.initState();
    _revealCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1750),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() => _revealCompleted = true);
        }
      });
    _ambientCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 18),
    )..repeat();
    _revealCtrl.forward();
  }

  @override
  void dispose() {
    _revealCtrl.dispose();
    _ambientCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final p = widget.p;
    final stage = s.journeyStage;

    return Container(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0.0, -0.25),
          radius: 1.25,
          colors: [
            Color(0xFF0C1D3D),
            Color(0xFF060E1F),
            Color(0xFF030712),
          ],
          stops: [0.0, 0.55, 1.0],
        ),
      ),
      child: Stack(
        children: [
          // 柔和星尘宇宙背景（零视觉干扰，提升大型软件沉浸感）
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _ambientCtrl,
                builder: (_, __) => CustomPaint(
                  painter: _CosmicBackdropPainter(phase: _ambientCtrl.value),
                ),
              ),
            ),
          ),

          // 主舞台：第 0 幕全屏独占居中，第 1~5 幕顶栏独立占位彻底杜绝滚动叠层
          Positioned.fill(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (stage > 0) _buildFloatingChrome(p, s, stage),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 380),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, anim) {
                      return FadeTransition(
                        opacity: anim,
                        child: ScaleTransition(
                          scale: Tween<double>(begin: 0.985, end: 1.0).animate(anim),
                          child: child,
                        ),
                      );
                    },
                    child: KeyedSubtree(
                      key: ValueKey('journey_stage_${stage}_${s.collabMode}'),
                      child: switch (stage) {
                        0 => _buildAct0Splash(p, s),
                        1 => _buildAct1CollabFork(p, s),
                        2 => _buildAct2ByBranch(p, s),
                        3 => _buildAct3DataHub(p, s),
                        _ => _buildAct4Constitution(p, s),
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),

          // 第 0 幕右上角悬浮全屏/窗口化与退出控制
          if (stage == 0)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: _buildFloatingChrome(p, s, stage),
            ),
        ],
      ),
    );
  }

  // ===========================================================================
  // 顶部极简悬浮控制栏
  // ===========================================================================
  Widget _buildFloatingChrome(StudioPalette p, StudioStore s, int stage) {
    final step2Label = s.collabMode == 'manual' ? '验真考场' : 'AI 分工';
    final steps = <(int, String)>[
      (1, '协作方式'),
      (2, step2Label),
      (3, '连接数据'),
      (4, '交易铁律'),
    ];

    return SafeArea(
      bottom: false,
      child: Container(
        decoration: stage > 0
            ? const BoxDecoration(
                color: Color(0xD9050B18),
                border: Border(bottom: BorderSide(color: Color(0x1E38BDF8))),
              )
            : null,
        padding: EdgeInsets.fromLTRB(26, stage > 0 ? 12 : 16, 22, stage > 0 ? 11 : 8),
        child: Row(
          children: [
            if (stage > 0) ...[
              InkWell(
                onTap: () => s.setJourneyStage(0),
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(colors: [Color(0xFF2563EB), Color(0xFF0EA5E9)]),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        alignment: Alignment.center,
                        child: const Text('SD', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: Colors.white)),
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        'SparkData Studio',
                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Color(0xFFE2E8F0)),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 22),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (int i = 0; i < steps.length; i++) ...[
                        if (i > 0)
                          Container(
                            width: 18,
                            height: 1,
                            margin: const EdgeInsets.symmetric(horizontal: 7),
                            color: stage > steps[i - 1].$1
                                ? const Color(0x8838BDF8)
                                : const Color(0x2894A3B8),
                          ),
                        _stepPill(
                          label: steps[i].$2,
                          active: stage == steps[i].$1,
                          done: stage > steps[i].$1,
                          onTap: stage > steps[i].$1 ? () => s.setJourneyStage(steps[i].$1) : null,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ] else
              const Spacer(),
            const SizedBox(width: 10),
            if (stage > 0) ...[
              InkWell(
                key: const Key('journey_top_exit_btn'),
                onTap: () => s.completeJourney(
                  targetNav: s.isQuickReturnToCockpit ? s.journeyReturnNav : 0,
                ),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0x18FFFFFF),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0x28FFFFFF)),
                  ),
                  child: Text(
                    s.isQuickReturnToCockpit ? '返回原页面 ›' : '直接进入主控台 ›',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFFCBD5E1)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
            ],
            // 右上角全屏 / 窗口化一键切换按钮
            Tooltip(
              message: s.isFullscreen ? '切换为窗口化模式' : '切换为全屏沉浸模式',
              child: InkWell(
                key: const Key('journey_window_mode_btn'),
                onTap: () => s.toggleWindowMode(),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0x1AFFFFFF),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0x3094A3B8)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        s.isFullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
                        size: 15,
                        color: const Color(0xFFE2E8F0),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        s.isFullscreen ? '窗口化' : '全屏',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFFE2E8F0)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Tooltip(
              message: '完全关闭系统',
              child: InkWell(
                onTap: widget.onRequestShutdown,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.all(6.5),
                  decoration: BoxDecoration(
                    color: const Color(0x14FFFFFF),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0x2694A3B8)),
                  ),
                  child: const Icon(Icons.power_settings_new_rounded, size: 15, color: Color(0xFF94A3B8)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stepPill({
    required String label,
    required bool active,
    required bool done,
    VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(99),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: active
              ? const Color(0x3338BDF8)
              : (done ? const Color(0x2210B981) : Colors.transparent),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: active
                ? const Color(0xAA38BDF8)
                : (done ? const Color(0x6610B981) : const Color(0x2494A3B8)),
          ),
        ),
        child: Text(
          done ? '✓ $label' : label,
          style: TextStyle(
            fontSize: 11.8,
            fontWeight: active ? FontWeight.w800 : FontWeight.w600,
            color: active
                ? const Color(0xFFBAE6FD)
                : (done ? const Color(0xFF6EE7B7) : const Color(0xFF64748B)),
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // 第 0 幕：全屏庄重启幕（SparkData Studio 自左向右光影浮现）
  // ===========================================================================
  Widget _buildAct0Splash(StudioPalette p, StudioStore s) {
    final ready = _revealCompleted && !s.loading;
    final returning = s.journeyCompleted;

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 中央品牌字标：自左向右柔和浮现 + 微光扫描线
            AnimatedBuilder(
              animation: _revealCtrl,
              builder: (context, child) {
                final t = Curves.easeInOutCubic.transform(_revealCtrl.value);
                final edge = (t * 1.18).clamp(0.0, 1.18);
                final softLead = (edge - 0.18).clamp(0.0, 1.0);
                final softTail = edge.clamp(0.0, 1.0);
                return ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (bounds) => LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: const [Colors.white, Colors.white, Colors.transparent],
                    stops: [0.0, softLead, softTail],
                  ).createShader(bounds),
                  child: child,
                );
              },
              child: ShaderMask(
                shaderCallback: (bounds) => const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color(0xFFFFFFFF),
                    Color(0xFFDCEEFF),
                    Color(0xFF7DD3FC),
                  ],
                ).createShader(bounds),
                child: const Text(
                  'SparkData Studio',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 56,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 3.4,
                    color: Colors.white,
                    height: 1.12,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 40),

            // 加载细光条 → 加载完毕平滑淡出并浮现启程主按钮
            SizedBox(
              height: 124,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 420),
                child: !ready
                    ? Column(
                        key: const ValueKey('splash_loading'),
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 240,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(99),
                              child: AnimatedBuilder(
                                animation: _revealCtrl,
                                builder: (_, __) => LinearProgressIndicator(
                                  value: s.loading ? null : _revealCtrl.value,
                                  minHeight: 2.5,
                                  backgroundColor: const Color(0x2238BDF8),
                                  valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF38BDF8)),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          const Text(
                            '开始准备',
                            style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B), letterSpacing: 1.0),
                          ),
                        ],
                      )
                    : Column(
                        key: const ValueKey('splash_ready'),
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 288,
                            child: SheenHeroButton(
                              key: const Key('journey_start_btn'),
                              height: 52,
                              gradientColors: const [
                                Color(0xFF2563EB),
                                Color(0xFF0284C7),
                                Color(0xFF10B981),
                              ],
                              borderColor: const Color(0xC07DD3FC),
                              shadowColor: const Color(0x882563EB),
                              onTap: () {
                                s.enterFullscreenIfPreferred();
                                if (returning) {
                                  s.completeJourney(targetNav: 0);
                                } else {
                                  s.setJourneyStage(1);
                                }
                              },
                              child: Text(
                                returning ? '继续我的量化之旅 →' : '开始我的个人量化之旅 →',
                                style: const TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w900,
                                  color: Colors.white,
                                  letterSpacing: 0.8,
                                ),
                              ),
                            ),
                          ),
                          if (returning) ...[
                            const SizedBox(height: 16),
                            Material(
                              color: Colors.transparent,
                              child: InkWell(
                                key: const Key('journey_reenter_guide_btn'),
                                onTap: () {
                                  s.enterFullscreenIfPreferred();
                                  s.reopenJourney(stage: 1);
                                },
                                borderRadius: BorderRadius.circular(10),
                                splashColor: const Color(0x3338BDF8),
                                hoverColor: const Color(0x2638BDF8),
                                child: Ink(
                                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
                                  decoration: BoxDecoration(
                                    gradient: const LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: [Color(0x521E293B), Color(0x520F172A)],
                                    ),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: const Color(0x7A38BDF8), width: 1.15),
                                    boxShadow: const [
                                      BoxShadow(color: Color(0x260EA5E9), blurRadius: 12, offset: Offset(0, 3)),
                                    ],
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.tune_rounded,
                                        size: 15,
                                        color: Color(0xFF7DD3FC),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        '重新开启引导 · 切换协作模式（当前：${s.collabModeLabel}）',
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFFE2E8F0),
                                          letterSpacing: 0.3,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // 第 1 幕：双模式抉择（左侧 AI 为主 ｜ 右侧 人工为主）
  // ===========================================================================
  Widget _buildAct1CollabFork(StudioPalette p, StudioStore s) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(36, 26, 36, 32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1180),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ShaderMask(
                shaderCallback: (bounds) => const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFFFFFFFF), Color(0xFFE0F2FE), Color(0xFF93C5FD)],
                ).createShader(bounds),
                child: const Text(
                  '选择你的量化协作方式',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 33,
                    fontWeight: FontWeight.w900,
                    color: Colors.white,
                    letterSpacing: 4.5,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                '选择 AI 为主或人工为主，进入主控台后可随时在右上角一键切换',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14.5, color: Color(0xFF94A3B8)),
              ),
              const SizedBox(height: 36),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _CollabChoiceCard(
                        key: const Key('collab_card_ai_full'),
                        icon: '🤖',
                        badge: '推荐 · 效率优先',
                        title: 'AI 为主',
                        summary: '我定规矩和方向，AI 写策略、红蓝互挑错、组团深度查股',
                        bullets: const [
                          '蓝队写策略 ⇄ 红队专门找漏洞，多位 AI 联合做投资研究',
                          '策略代码块默认锁定保护，防止误改破坏交易规则',
                          '不用会写代码，全程大白话走完完整量化闭环',
                        ],
                        accent: const Color(0xFF38BDF8),
                        secondaryAccent: const Color(0xFF6366F1),
                        ctaLabel: '选择「AI 为主」→',
                        highlighted: true,
                        onTap: () => s.selectCollabMode('ai_full'),
                      ),
                    ),
                    const SizedBox(width: 32),
                    Expanded(
                      child: _CollabChoiceCard(
                        key: const Key('collab_card_manual'),
                        icon: '⌨',
                        badge: '自主掌控 · 直接动手',
                        title: '人工为主',
                        summary: '自己写策略或改代码，专注本机真实行情验真与风控',
                        bullets: const [
                          '代码编辑全程自由开放，支持粘贴外部策略与上传 .py 文件',
                          '跳过冗余配置，专注 A 股真实行情回测与 6 关防坑检验',
                          '支持本地 CSV 行情表、源码零上传与防疯单实盘模板',
                        ],
                        accent: const Color(0xFFF59E0B),
                        secondaryAccent: const Color(0xFFFB7185),
                        ctaLabel: '选择「人工为主」→',
                        onTap: () => s.selectCollabMode('manual'),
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
  }

  // ===========================================================================
  // 第 2 幕：按所选协作分支进入专属准备舞台（AI分工 / 本机验真考场）
  // ===========================================================================
  Widget _buildAct2ByBranch(StudioPalette p, StudioStore s) {
    if (s.collabMode == 'manual') {
      return JourneyAct2ManualLab(
        store: s,
        p: p,
        onBack: () => s.setJourneyStage(1),
        onSkipNext: () => s.setJourneyStage(3),
        onConfirmNext: () => s.setJourneyStage(3),
        onSaveReturnCockpit: () => s.completeJourney(targetNav: s.journeyReturnNav),
      );
    }
    return JourneyAct2AiDesk(
      store: s,
      p: p,
      assistMode: false,
      onBack: () => s.setJourneyStage(1),
      onSkipNext: () => s.setJourneyStage(3),
      onConfirmNext: () => s.setJourneyStage(3),
      onSaveReturnCockpit: () => s.completeJourney(targetNav: s.journeyReturnNav),
    );
  }

  // ===========================================================================
  // 第 3 幕：连接好数据（左上角一键测试 + 错落 8 实卡 2 虚卡 + 3D 齿轮引擎 + 3 路输出）
  // ===========================================================================
  Widget _buildAct3DataHub(StudioPalette p, StudioStore s) {
    return JourneyAct3DataHub(
      store: s,
      p: p,
      onBack: () => s.setJourneyStage(2),
      onUseFreeNext: () => s.setJourneyStage(4),
      onNextConstitution: () => s.setJourneyStage(4),
      onReturnCockpit: () => s.completeJourney(targetNav: s.journeyReturnNav),
    );
  }

  // ===========================================================================
  // 第 4 幕：定好我的交易铁律（底层安全锁 + 4核心底线 + 8项避雷开关 + 个人拉黑 → 直进主控台）
  // ===========================================================================
  Widget _buildAct4Constitution(StudioPalette p, StudioStore s) {
    return JourneyAct4Constitution(
      store: s,
      p: p,
      onBack: () => s.setJourneyStage(3),
      onSkipNext: () {
        s.showToast('✓ 已沿用默认交易铁律进入主控台（当前模式：${s.collabModeLabel}）');
        s.completeJourney(targetNav: 0);
      },
      onSignedNext: () {
        s.showToast('✓ 交易铁律已生效，欢迎进入主控台（当前模式：${s.collabModeLabel}）');
        s.completeJourney(targetNav: 0);
      },
      onReturnCockpit: () => s.completeJourney(targetNav: s.journeyReturnNav),
    );
  }
}

/// 第 1 幕三选一沉浸式大卡（支持鼠标悬停柔和抬升与边框微光）。
class _CollabChoiceCard extends StatefulWidget {
  final String icon;
  final String badge;
  final String title;
  final String summary;
  final List<String> bullets;
  final Color accent;
  final Color secondaryAccent;
  final String ctaLabel;
  final bool highlighted;
  final VoidCallback onTap;

  const _CollabChoiceCard({
    super.key,
    required this.icon,
    required this.badge,
    required this.title,
    required this.summary,
    required this.bullets,
    required this.accent,
    required this.secondaryAccent,
    required this.ctaLabel,
    this.highlighted = false,
    required this.onTap,
  });

  @override
  State<_CollabChoiceCard> createState() => _CollabChoiceCardState();
}

class _CollabChoiceCardState extends State<_CollabChoiceCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final activeBorder = _hover || widget.highlighted;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          transform: Matrix4.translationValues(0, _hover ? -6 : 0, 0),
          padding: const EdgeInsets.fromLTRB(28, 28, 28, 26),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                widget.accent.withValues(alpha: _hover ? 0.20 : (widget.highlighted ? 0.14 : 0.08)),
                const Color(0xCC0A152C),
                const Color(0xE6060D1E),
              ],
            ),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: activeBorder
                  ? widget.accent.withValues(alpha: _hover ? 0.92 : 0.65)
                  : const Color(0x3094A3B8),
              width: _hover ? 1.8 : 1.2,
            ),
            boxShadow: _hover || widget.highlighted
                ? [
                    BoxShadow(
                      color: widget.accent.withValues(alpha: _hover ? 0.28 : 0.14),
                      blurRadius: _hover ? 28 : 18,
                      offset: const Offset(0, 10),
                    ),
                  ]
                : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: widget.accent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(color: widget.accent.withValues(alpha: 0.48)),
                    ),
                    alignment: Alignment.center,
                    child: Text(widget.icon, style: const TextStyle(fontSize: 23)),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: widget.accent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(color: widget.accent.withValues(alpha: 0.45)),
                    ),
                    child: Text(
                      widget.badge,
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: widget.accent),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Text(
                widget.title,
                style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 0.4),
              ),
              const SizedBox(height: 10),
              Text(
                widget.summary,
                style: const TextStyle(fontSize: 15, color: Color(0xFFCBD5E1), height: 1.55),
              ),
              const SizedBox(height: 18),
              const Divider(color: Color(0x2294A3B8)),
              const SizedBox(height: 16),
              ...widget.bullets.map(
                (b) => Padding(
                  padding: const EdgeInsets.only(bottom: 11),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('✦ ', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: widget.accent)),
                      Expanded(
                        child: Text(b, style: const TextStyle(fontSize: 14.2, color: Color(0xFFE2E8F0), height: 1.45)),
                      ),
                    ],
                  ),
                ),
              ),
              const Spacer(),
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                height: 46,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [widget.accent, widget.secondaryAccent],
                  ),
                  borderRadius: BorderRadius.circular(11),
                  boxShadow: _hover
                      ? [BoxShadow(color: widget.accent.withValues(alpha: 0.45), blurRadius: 16, offset: const Offset(0, 4))]
                      : null,
                ),
                child: Text(
                  widget.ctaLabel,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 极克制的深空星尘与地平线微光背景绘制器。
class _CosmicBackdropPainter extends CustomPainter {
  final double phase;
  const _CosmicBackdropPainter({required this.phase});

  @override
  void paint(Canvas canvas, Size size) {
    final glowPaint = Paint()
      ..shader = RadialGradient(
        center: Alignment(math.sin(phase * 2 * math.pi) * 0.14, -0.35),
        radius: 0.72,
        colors: const [Color(0x222563EB), Color(0x0A0EA5E9), Colors.transparent],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, glowPaint);

    final starPaint = Paint()..style = PaintingStyle.fill;
    for (int i = 0; i < 36; i++) {
      final seed = i * 73.13;
      final x = ((math.sin(seed) * 0.5 + 0.5) * size.width);
      final y = ((math.cos(seed * 1.37) * 0.5 + 0.5) * size.height);
      final twinkle = 0.20 + 0.35 * (0.5 + 0.5 * math.sin(phase * 2 * math.pi + i * 0.9));
      starPaint.color = const Color(0xFFBAE6FD).withValues(alpha: twinkle);
      canvas.drawCircle(Offset(x, y), (i % 3 == 0) ? 1.5 : 1.0, starPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _CosmicBackdropPainter old) => old.phase != phase;
}
