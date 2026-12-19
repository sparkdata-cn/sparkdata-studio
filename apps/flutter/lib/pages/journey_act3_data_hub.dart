import 'dart:math' as math;
import 'dart:ui' show PathMetric;
import 'package:flutter/material.dart';
import '../api.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import '../widgets/share_card_exporter.dart';
import '../widgets/studio_fx.dart';

/// 第 3 幕：「连接好数据」全画幅沉浸式数据加工枢纽舞台
/// - 标题：连接好数据；副标题：按需连接数据，免费基础行情已自动接通
/// - 全画幅展开（不缩在屏幕中央），左错落 8 实卡 + 2 施工虚卡，每卡展示接口数量，未接通卡带独立「接通」按钮
/// - 玻璃导管光缆延续原数据枢纽多层质感（略微收细避免拥挤）：未测黄暗静默 / 测通绿光流 / 测不通红 / 虚卡断开焊花检修
/// - 中央 1:1 延续原数据枢纽 3D 三齿轮啮合运转球 + 左右金属接口卡扣；正上方为「枢纽状态卡」，正下方为原版「SparkData 本地数据加工引擎」标签卡
/// - 底部 4 枚固定操作按钮：返回上一步 ｜ SparkData 数据源账号授权 ｜ 先用免费的 ｜ 下一步：定铁律
class JourneyAct3DataHub extends StatefulWidget {
  final StudioStore store;
  final StudioPalette p;
  final VoidCallback? onBack;
  final VoidCallback? onUseFreeNext;
  final VoidCallback? onNextConstitution;
  final VoidCallback? onReturnCockpit;
  final bool embedded;
  final double embeddedCanvasHeight;

  const JourneyAct3DataHub({
    super.key,
    required this.store,
    required this.p,
    this.onBack,
    this.onUseFreeNext,
    this.onNextConstitution,
    this.onReturnCockpit,
    this.embedded = false,
    this.embeddedCanvasHeight = 346,
  });

  @override
  State<JourneyAct3DataHub> createState() => _JourneyAct3DataHubState();
}

class _JourneyAct3DataHubState extends State<JourneyAct3DataHub> with SingleTickerProviderStateMixin {
  late final AnimationController _animCtrl;
  bool _byodBusy = false;

  static const _fallbackModules = <JsonMap>[
    {'code': 'basic', 'name': '基础行情', 'ops': 27, 'unlocked': true, 'enabled': true, 'desc': '免费可用，覆盖股票历史日线与交易日历'},
    {'code': 'financial', 'name': '财报基本面', 'ops': 41, 'unlocked': false, 'enabled': false, 'desc': '按真实公告日期对齐公司利润与财务排雷'},
    {'code': 'index_sector', 'name': '大盘与板块', 'ops': 35, 'unlocked': false, 'enabled': false, 'desc': '大盘指数成分权重、行业与热点板块'},
    {'code': 'capital', 'name': '主力与两融', 'ops': 14, 'unlocked': false, 'enabled': false, 'desc': '主力资金进出、融资融券与龙虎榜筹码'},
    {'code': 'valuation', 'name': '贵不贵与波动', 'ops': 12, 'unlocked': false, 'enabled': false, 'desc': '历史估值温度位置与波动稳健度参考'},
    {'code': 'fund', 'name': '基金与 ETF', 'ops': 50, 'unlocked': false, 'enabled': false, 'desc': '场内 ETF 与公募基金净值、份额与重仓'},
    {'code': 'research', 'name': '机构与评级', 'ops': 10, 'unlocked': false, 'enabled': false, 'desc': '卖方券商最新盈利预测与看多看空观点'},
    {'code': 'intraday', 'name': '盘中分钟线', 'ops': 8, 'unlocked': false, 'enabled': false, 'desc': '盘中分钟级走势快照与成交量节奏'},
  ];

  static const _plainNames = <String, String>{
    'basic': '基础行情',
    'financial': '财报基本面',
    'index_sector': '大盘与板块',
    'capital': '主力与两融',
    'valuation': '贵不贵与波动',
    'fund': '基金与 ETF',
    'research': '机构与评级',
    'intraday': '盘中分钟线',
  };

  static const _plainHints = <String, String>{
    'basic': '免费可用 · 股票日线涨跌、复权价与交易日历',
    'financial': '按真实公告日对齐的公司财报，防偷看未来数据',
    'index_sector': '沪深宽基指数成分、行业与热点板块走势',
    'capital': '大资金进出方向、融资融券与龙虎榜动态',
    'valuation': '对比历史价位看贵不贵，附带波动参考',
    'fund': '场内 ETF 与公募基金净值、折溢价及重仓',
    'research': '各家券商最新一致看法与盈利预期调整',
    'intraday': '盘中分钟级价格走势与实时成交节奏',
  };

  static const _defaultOps = <String, int>{
    'basic': 27,
    'financial': 41,
    'index_sector': 35,
    'capital': 14,
    'valuation': 12,
    'fund': 50,
    'research': 10,
    'intraday': 8,
  };

  /// 2 张未来规划中的施工虚卡（纯 A 股合规范围，光缆断开并处于检修态）
  static const _upcomingCards = <({String code, String name, String opsLabel, String statusHint})>[
    (code: 'upcoming_derivatives', name: '期货期权', opsLabel: '线路铺设中', statusHint: '股指期货与期权线路铺设检修中 · 后续版本开放'),
    (code: 'upcoming_events', name: '公告舆情', opsLabel: '线路检修中', statusHint: '全市场公告与舆情事件线路接驳调试中 · 后续版本开放'),
  ];

  @override
  void initState() {
    super.initState();
    _animCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 5200),
    )..repeat();
  }

  @override
  void dispose() {
    _animCtrl.dispose();
    super.dispose();
  }

  List<JsonMap> _realModules(StudioStore s) {
    final raw = objects(s.dataHub['modules']);
    final base = raw.isNotEmpty ? raw : _fallbackModules;
    if (base.length >= 8) return base.take(8).toList();
    final out = List<JsonMap>.from(base);
    for (final fb in _fallbackModules) {
      if (out.length >= 8) break;
      if (!out.any((m) => '${m['code']}' == '${fb['code']}')) {
        out.add(fb);
      }
    }
    return out;
  }

  bool _isHubTested(StudioStore s) {
    if (s.dataHubState == 'fault') return true;
    if (s.datasourceHealth['tested'] == true) return true;
    final syncObj = s.dataHub['sync'];
    if (syncObj is JsonMap && syncObj['tested'] == true) return true;
    return false;
  }

  String _cableStateForModule(StudioStore s, JsonMap m, {required bool isTesting, required bool isTested}) {
    if (isTesting) return 'testing';
    if (!isTested) return 'untested';
    final isFault = s.dataHubState == 'fault' || s.datasourceStatus == 'red';
    if (isFault) return 'failed';
    final unlocked = m['unlocked'] == true;
    final enabled = m['enabled'] == true;
    if (unlocked && enabled) return 'passed';
    if (unlocked && !enabled) return 'paused';
    return 'failed';
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final modules = _realModules(s);
    final isTesting = s.dataHubState == 'running' || s.hubTransferring;
    final isTested = _isHubTested(s);
    final cableStates = modules
        .map((m) => _cableStateForModule(s, m, isTesting: isTesting, isTested: isTested))
        .toList();
    final passedCount = cableStates.where((st) => st == 'passed').length;
    final syncObj = s.dataHub['sync'] is JsonMap ? s.dataHub['sync'] as JsonMap : const <String, dynamic>{};
    final latencyMs = (syncObj['latency_ms'] as num?)?.toInt() ?? 0;
    final isFault = s.dataHubState == 'fault' || s.datasourceStatus == 'red';
    final isReturning = s.isQuickReturnToCockpit;

    // 齿轮与引擎视觉态：untested（静默待测）| testing（高速探测）| passed（顺畅啮合运转）| failed（红色故障卡阻）
    final String hubVisualState = isTesting
        ? 'testing'
        : (!isTested
            ? 'untested'
            : (isFault || passedCount == 0 ? 'failed' : 'passed'));

    final isEmbedded = widget.embedded;

    final stageCard = Container(
      key: Key(isEmbedded ? 'data_hub_unified_stage' : 'act3_hub_stage'),
      decoration: BoxDecoration(
        gradient: const RadialGradient(
          center: Alignment(0.04, 0.0),
          radius: 1.15,
          colors: [
            Color(0xD80D243C),
            Color(0xD208162B),
            Color(0xE0050B18),
          ],
        ),
        borderRadius: BorderRadius.circular(isEmbedded ? 14 : 20),
        border: Border.all(color: const Color(0x4A38BDF8), width: 1.2),
        boxShadow: const [
          BoxShadow(color: Color(0x46020617), blurRadius: 24, offset: Offset(0, 8)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 舞台顶栏：左上角「⚡ 一键测试」+ 右上角极简光缆图例
          Padding(
            padding: EdgeInsets.fromLTRB(16, isEmbedded ? 8 : 11, 16, 4),
            child: Row(
              children: [
                _testConnectivityBtn(
                  testing: isTesting,
                  tested: isTested,
                  passedCount: passedCount,
                  onTap: isTesting ? null : () => s.syncDataHub(),
                ),
                const SizedBox(width: 12),
                if (isTested)
                  Text(
                    isFault
                        ? '实测未通 · 已启用本机缓存保护'
                        : '已实测：$passedCount/8 路畅通${latencyMs > 0 ? ' · ${latencyMs}ms' : ''}',
                    style: TextStyle(
                      fontSize: isEmbedded ? 12.2 : 13.2,
                      fontWeight: FontWeight.w700,
                      color: isFault ? const Color(0xFFFDA4AF) : const Color(0xFF6EE7B7),
                    ),
                  )
                else if (!isEmbedded)
                  const Text(
                    '配好数据源后点此测试各路光缆连通状态',
                    style: TextStyle(fontSize: 13.2, color: Color(0xFF94A3B8)),
                  ),
                const Spacer(),
                _cableLegend(const Color(0xFFD97706), '未测试'),
                const SizedBox(width: 12),
                _cableLegend(const Color(0xFF34D399), '已连通'),
                const SizedBox(width: 12),
                _cableLegend(const Color(0xFFFB7185), '未连通'),
                const SizedBox(width: 12),
                _cableLegend(const Color(0xFFF59E0B), '检修中', dashed: true),
                if (!isEmbedded) ...[
                  const SizedBox(width: 14),
                  Tooltip(
                    message: '如果你手里已有本地 CSV 行情表，可直接导入本机使用',
                    child: InkWell(
                      onTap: _byodBusy
                          ? null
                          : () async {
                              final picked = await pickLocalCsvFileText();
                              if (picked == null || picked.text.isEmpty) return;
                              setState(() => _byodBusy = true);
                              await s.importByodCsv(
                                symbol: 'XSHG:600519',
                                name: picked.name.replaceAll('.csv', ''),
                                csvText: picked.text,
                                filename: picked.name,
                              );
                              if (mounted) setState(() => _byodBusy = false);
                            },
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: const Color(0x18FFFFFF),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0x3294A3B8)),
                        ),
                        child: Text(
                          _byodBusy ? '导入中…' : '📂 导入本地表格',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFFCBD5E1),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

          // 核心拓扑大画布（嵌入式按固定紧凑高度铺开；全屏旅程按视口自适应撑满）
          if (isEmbedded)
            SizedBox(
              height: widget.embeddedCanvasHeight,
              child: _buildHubCanvas(
                s: s,
                modules: modules,
                cableStates: cableStates,
                hubVisualState: hubVisualState,
                isTested: isTested,
                isTesting: isTesting,
                passedCount: passedCount,
                latencyMs: latencyMs,
                compact: true,
              ),
            )
          else
            Expanded(
              child: _buildHubCanvas(
                s: s,
                modules: modules,
                cableStates: cableStates,
                hubVisualState: hubVisualState,
                isTested: isTested,
                isTesting: isTesting,
                passedCount: passedCount,
                latencyMs: latencyMs,
                compact: false,
              ),
            ),
        ],
      ),
    );

    if (isEmbedded) return stageCard;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 8, 28, 10),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1720),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 主标题与大白话附属标题（与第 2 幕统一庄重视觉）
                    ShaderMask(
                      shaderCallback: (bounds) => const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFFFFFFFF), Color(0xFFE0F2FE), Color(0xFF93C5FD)],
                      ).createShader(bounds),
                      child: const Text(
                        '连接好数据',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 32,
                          fontWeight: FontWeight.w900,
                          color: Colors.white,
                          letterSpacing: 5.0,
                          height: 1.15,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      '按需连接数据，免费基础行情已自动接通',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 14.5, color: Color(0xFF94A3B8), letterSpacing: 0.4),
                    ),
                    const SizedBox(height: 10),

                    // =========================================================
                    // 大画幅自适应铺满的数据加工枢纽舞台（撑满视口剩余全部高度与宽度）
                    // =========================================================
                    Expanded(child: stageCard),
                  ],
                ),
              ),
            ),
          ),
        ),

        // =====================================================================
        // 底部固定操作栏（4 枚按钮：返回上一步 ｜ SparkData 数据源账号授权 ｜ 先用免费的 ｜ 下一步：定铁律）
        // =====================================================================
        Container(
          padding: const EdgeInsets.fromLTRB(28, 11, 28, 13),
          decoration: const BoxDecoration(
            color: Color(0xD9050B18),
            border: Border(top: BorderSide(color: Color(0x2238BDF8))),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1720),
              child: Row(
                children: [
                  _footerBtn(
                    key: const Key('act3_back_btn'),
                    label: isReturning ? '← 返回主控台' : '← 返回上一步',
                    onTap: isReturning ? widget.onReturnCockpit : widget.onBack,
                  ),
                  const Spacer(),
                  _footerBtn(
                    key: const Key('act3_sparkdata_auth_btn'),
                    label: s.isMarketAuthenticated
                        ? (s.refreshingEntitlements ? '正在刷新权限…' : '✓ SparkData 已授权（刷新权限）')
                        : 'SparkData 数据源账号授权',
                    accentBorder: s.isMarketAuthenticated
                        ? const Color(0x8834D399)
                        : const Color(0x7038BDF8),
                    bgColor: s.isMarketAuthenticated
                        ? const Color(0x2210B981)
                        : const Color(0x222563EB),
                    textColor: s.isMarketAuthenticated
                        ? const Color(0xFFA7F3D0)
                        : const Color(0xFFBAE6FD),
                    onTap: s.refreshingEntitlements
                        ? null
                        : () {
                            if (s.isMarketAuthenticated) {
                              s.refreshEntitlementsAndResume();
                            } else {
                              s.startOAuthLogin(openBrowser: true, preservePendingResume: false);
                            }
                          },
                  ),
                  const SizedBox(width: 12),
                  _footerBtn(
                    key: const Key('act3_use_free_btn'),
                    label: '先用免费的',
                    accentBorder: const Color(0x5594A3B8),
                    bgColor: const Color(0x1CFFFFFF),
                    textColor: const Color(0xFFE2E8F0),
                    onTap: () {
                      s.showToast('✓ 已采用免费基础行情继续，后续随时可在数据采集中按需接通更多数据');
                      widget.onUseFreeNext?.call();
                    },
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: isReturning ? 204 : 186,
                    child: SheenHeroButton(
                      key: const Key('journey_data_next_btn'),
                      height: 44,
                      enabled: true,
                      showSheen: true,
                      gradientColors: const [Color(0xFF2563EB), Color(0xFF0284C7), Color(0xFF10B981)],
                      borderColor: const Color(0xB87DD3FC),
                      shadowColor: const Color(0x662563EB),
                      onTap: isReturning ? widget.onReturnCockpit : widget.onNextConstitution,
                      child: Text(
                        isReturning ? '✓ 保存并返回主控台' : '下一步：定铁律 →',
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13.8, fontWeight: FontWeight.w900, color: Colors.white),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHubCanvas({
    required StudioStore s,
    required List<JsonMap> modules,
    required List<String> cableStates,
    required String hubVisualState,
    required bool isTested,
    required bool isTesting,
    required int passedCount,
    required int latencyMs,
    required bool compact,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final availH = constraints.maxHeight;
        final h = compact ? availH : math.max(availH, 460.0);
        final needsScroll = !compact && availH < 458.0;

        final cardW = compact ? (w * 0.185).clamp(184.0, 232.0) : (w * 0.185).clamp(210.0, 264.0);
        final cardH = compact ? (h * 0.084).clamp(29.0, 34.0) : (h * 0.088).clamp(40.0, 56.0);
        final leftColX = (w * 0.014).clamp(12.0, 28.0);
        final rightColX = (leftColX + cardW * 0.48).clamp(96.0, 158.0);

        final hubCenter = Offset(w * 0.535, h * 0.488);
        // 枢纽中心略微放大一点点，上下留足呼吸间距
        final hubRadius = compact
            ? math.min(w * 0.068, h * 0.178).clamp(56.0, 74.0)
            : math.min(w * 0.080, h * 0.195).clamp(74.0, 114.0);

        final topPad = compact ? 4.0 : 6.0;
        final bottomPad = compact ? 6.0 : 8.0;
        final usableSpan = h - topPad - bottomPad - cardH;
        final stepY = usableSpan / 9.0;
        final List<Rect> cardRects = List.generate(10, (i) {
          final x = i.isEven ? rightColX : leftColX;
          final extraGap = i >= 8 ? (compact ? 2.0 : 3.0) : 0.0;
          final y = (topPad + i * stepY + extraGap).clamp(topPad, h - bottomPad - cardH);
          return Rect.fromLTWH(x, y, cardW, cardH);
        });

        final rightCardW = compact ? (w * 0.195).clamp(200.0, 260.0) : (w * 0.205).clamp(246.0, 298.0);
        final rightCardH = compact ? 54.0 : 62.0;
        final rightCardX = w - rightCardW - (w * 0.015).clamp(12.0, 28.0);
        final rightTargetsY = <double>[
          h * 0.22,
          h * 0.50,
          h * 0.78,
        ];

        // 上下标签卡收窄更精致（不缩字号），并拉大与中央枢纽轮的垂直间距
        final topLabelW = compact
            ? (w * 0.215).clamp(238.0, 264.0)
            : (w * 0.220).clamp(270.0, 298.0);
        final bottomLabelW = compact
            ? (w * 0.195).clamp(220.0, 240.0)
            : (w * 0.205).clamp(256.0, 278.0);
        final cardGap = compact
            ? (h * 0.068).clamp(20.0, 28.0)
            : (h * 0.058).clamp(24.0, 38.0);
        final topCardBottom = (hubCenter.dy - hubRadius - cardGap).clamp(48.0, h * 0.42);
        final bottomCardTop = (hubCenter.dy + hubRadius + cardGap).clamp(h * 0.56, h - 68.0);

        final canvasStack = SizedBox(
          width: w,
          height: h,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedBuilder(
                    animation: _animCtrl,
                    builder: (_, __) => CustomPaint(
                      painter: _Act3GlassTubeAndChamberPainter(
                        phase: _animCtrl.value,
                        cardRects: cardRects,
                        realCableStates: cableStates,
                        hubCenter: hubCenter,
                        hubRadius: hubRadius,
                        topCardBottom: topCardBottom,
                        bottomCardTop: bottomCardTop,
                        hubVisualState: hubVisualState,
                        rightTargetX: rightCardX,
                        rightTargetsY: rightTargetsY,
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: hubCenter.dx - hubRadius * 0.86,
                top: hubCenter.dy - hubRadius * 0.86,
                width: hubRadius * 1.72,
                height: hubRadius * 1.72,
                child: IgnorePointer(
                  child: AnimatedBuilder(
                    animation: _animCtrl,
                    builder: (_, __) => CustomPaint(
                      painter: _Act3TripleGearsPainter(
                        phase: _animCtrl.value,
                        hubVisualState: hubVisualState,
                      ),
                    ),
                  ),
                ),
              ),
              for (int i = 0; i < 8; i++)
                Positioned.fromRect(
                  rect: cardRects[i],
                  child: _buildRealDataCard(
                    s: s,
                    module: modules[i],
                    cableState: cableStates[i],
                    compact: compact,
                  ),
                ),
              for (int j = 0; j < _upcomingCards.length; j++)
                Positioned.fromRect(
                  rect: cardRects[8 + j],
                  child: _buildGhostRepairCard(_upcomingCards[j], compact: compact),
                ),
              Positioned(
                left: hubCenter.dx - topLabelW / 2,
                bottom: h - topCardBottom,
                width: topLabelW,
                child: _buildTopStatusCard(
                  s: s,
                  hubVisualState: hubVisualState,
                  isTested: isTested,
                  isTesting: isTesting,
                  passedCount: passedCount,
                  latencyMs: latencyMs,
                  compact: compact,
                ),
              ),
              Positioned(
                left: hubCenter.dx - bottomLabelW / 2,
                top: bottomCardTop,
                width: bottomLabelW,
                child: _buildBottomEngineCard(
                  hubVisualState: hubVisualState,
                  isTested: isTested,
                  isTesting: isTesting,
                  passedCount: passedCount,
                  compact: compact,
                ),
              ),
              if (w >= 840)
                for (int r = 0; r < 3; r++)
                  Positioned(
                    left: rightCardX,
                    top: rightTargetsY[r] - rightCardH / 2,
                    width: rightCardW,
                    height: rightCardH,
                    child: _buildRightOutputCard(
                      index: r,
                      hubVisualState: hubVisualState,
                      collabMode: s.collabMode,
                      compact: compact,
                    ),
                  ),
            ],
          ),
        );

        if (needsScroll) {
          return SingleChildScrollView(child: canvasStack);
        }
        return canvasStack;
      },
    );
  }

  // ===========================================================================
  // 左上角「⚡ 一键测试」按钮
  // ===========================================================================
  Widget _testConnectivityBtn({
    required bool testing,
    required bool tested,
    required int passedCount,
    required VoidCallback? onTap,
  }) {
    return InkWell(
      key: const Key('act3_test_connectivity_btn'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7.5),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: testing
                ? const [Color(0x440EA5E9), Color(0x332563EB)]
                : (tested && passedCount > 0
                    ? const [Color(0x3310B981), Color(0x220284C7)]
                    : const [Color(0x36F59E0B), Color(0x282563EB)]),
          ),
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: testing
                ? const Color(0xAA38BDF8)
                : (tested && passedCount > 0 ? const Color(0x9934D399) : const Color(0x99FBBF24)),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (testing)
              const SizedBox(
                width: 13,
                height: 13,
                child: CircularProgressIndicator(strokeWidth: 1.9, color: Color(0xFF7DD3FC)),
              )
            else
              Icon(
                Icons.bolt_rounded,
                size: 15.5,
                color: tested && passedCount > 0 ? const Color(0xFF6EE7B7) : const Color(0xFFFDE68A),
              ),
            const SizedBox(width: 5),
            Text(
              testing ? '正在测试连通…' : '一键测试',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Colors.white),
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // 左侧 8 张真实数据卡（显示接口数 + 所有未接通卡片带独立「接通」按钮）
  // ===========================================================================
  Widget _buildRealDataCard({
    required StudioStore s,
    required JsonMap module,
    required String cableState,
    bool compact = false,
  }) {
    final code = '${module['code'] ?? ''}';
    final name = _plainNames[code] ?? '${module['name'] ?? code}';
    final desc = _plainHints[code] ?? '${module['desc'] ?? ''}';
    final opsCount = (module['ops'] as num?)?.toInt() ?? (_defaultOps[code] ?? 0);
    final unlocked = module['unlocked'] == true;
    final enabled = module['enabled'] == true;
    final isConnected = unlocked && enabled;

    final Color dotColor;
    final Color borderColor;
    final Color bgColor;
    final Color textColor;

    switch (cableState) {
      case 'passed':
        dotColor = const Color(0xFF34D399);
        borderColor = const Color(0x9934D399);
        bgColor = const Color(0x2E10B981);
        textColor = Colors.white;
      case 'failed':
        dotColor = const Color(0xFFFB7185);
        borderColor = const Color(0x88FB7185);
        bgColor = const Color(0x24F43F5E);
        textColor = const Color(0xFFFECDD3);
      case 'testing':
        dotColor = const Color(0xFF38BDF8);
        borderColor = const Color(0x8838BDF8);
        bgColor = const Color(0x240EA5E9);
        textColor = const Color(0xFFE0F2FE);
      case 'paused':
        dotColor = const Color(0xFFF59E0B);
        borderColor = const Color(0x6638BDF8);
        bgColor = const Color(0x66111B2E);
        textColor = const Color(0xFFCBD5E1);
      default:
        dotColor = const Color(0xFFD97706);
        borderColor = const Color(0x5AD97706);
        bgColor = const Color(0x8015120A);
        textColor = const Color(0xFFE2E8F0);
    }

    return Tooltip(
      message: '$name（$opsCount 个接口）\n$desc',
      child: AnimatedContainer(
        key: Key('act3_card_$code'),
        duration: const Duration(milliseconds: 220),
        padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 11, vertical: compact ? 1.5 : 3),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(compact ? 8 : 10),
          border: Border.all(color: borderColor, width: 1.1),
          boxShadow: cableState == 'passed'
              ? const [BoxShadow(color: Color(0x3210B981), blurRadius: 12)]
              : null,
        ),
        child: Row(
          children: [
            Container(
              width: compact ? 6 : 7.5,
              height: compact ? 6 : 7.5,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
                boxShadow: cableState == 'passed'
                    ? [BoxShadow(color: dotColor.withValues(alpha: 0.9), blurRadius: 6)]
                    : null,
              ),
            ),
            SizedBox(width: compact ? 6 : 8),
            Expanded(
              child: compact
                  ? Row(
                      children: [
                        Flexible(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: textColor),
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          '$opsCount',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: code == 'basic' ? const Color(0xFF6EE7B7) : const Color(0xFF94A3B8),
                          ),
                        ),
                      ],
                    )
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 14.2, fontWeight: FontWeight.w800, color: textColor, height: 1.12),
                        ),
                        const SizedBox(height: 1.5),
                        Text(
                          code == 'basic' ? '$opsCount 个接口 · 免费' : '$opsCount 个接口',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.8,
                            fontWeight: FontWeight.w600,
                            color: code == 'basic' ? const Color(0xFF6EE7B7) : const Color(0xFF94A3B8),
                            height: 1.1,
                          ),
                        ),
                      ],
                    ),
            ),
            const SizedBox(width: 5),
            if (isConnected)
              InkWell(
                onTap: s.busy ? null : () => s.toggleDataHubModule(code, false),
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 8, vertical: compact ? 2 : 3.5),
                  decoration: BoxDecoration(
                    color: const Color(0x2810B981),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: const Color(0x7034D399)),
                  ),
                  child: Text(
                    '已接通',
                    style: TextStyle(fontSize: compact ? 10.5 : 12, fontWeight: FontWeight.w800, color: const Color(0xFF6EE7B7)),
                  ),
                ),
              )
            else
              InkWell(
                key: Key('act3_connect_btn_$code'),
                onTap: s.busy
                    ? null
                    : () {
                        if (unlocked) {
                          s.toggleDataHubModule(code, true);
                        } else {
                          s.openModuleUpgradePrompt(
                            code,
                            name,
                            onResume: () async {
                              await s.toggleDataHubModule(code, true);
                              await s.syncDataHub();
                            },
                          );
                        }
                      },
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  padding: EdgeInsets.symmetric(horizontal: compact ? 7 : 9, vertical: compact ? 2 : 4),
                  decoration: BoxDecoration(
                    color: const Color(0x2C38BDF8),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: const Color(0x8838BDF8)),
                  ),
                  child: Text(
                    unlocked ? '开启' : '接通',
                    style: TextStyle(fontSize: compact ? 10.8 : 12.2, fontWeight: FontWeight.w800, color: const Color(0xFFBAE6FD)),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // 左侧底部 2 张施工虚卡（光缆断开且正在施工检修）
  // ===========================================================================
  Widget _buildGhostRepairCard(({String code, String name, String opsLabel, String statusHint}) item, {bool compact = false}) {
    return Tooltip(
      message: '${item.name}\n${item.statusHint}',
      child: CustomPaint(
        painter: _DashedCardBorderPainter(color: const Color(0x6AF59E0B)),
        child: Container(
          key: Key('act3_card_${item.code}'),
          padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 11, vertical: compact ? 1.5 : 3),
          decoration: BoxDecoration(
            color: const Color(0x400F172A),
            borderRadius: BorderRadius.circular(compact ? 8 : 10),
          ),
          child: Row(
            children: [
              Icon(Icons.build_rounded, size: compact ? 11.5 : 13.5, color: const Color(0xCCF59E0B)),
              const SizedBox(width: 6),
              Expanded(
                child: compact
                    ? Text(
                        item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFFCBD5E1)),
                      )
                    : Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Color(0xFFCBD5E1), height: 1.12),
                          ),
                          const SizedBox(height: 1.5),
                          Text(
                            item.opsLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11.6, color: Color(0xFF94A3B8), height: 1.1),
                          ),
                        ],
                      ),
              ),
              const SizedBox(width: 5),
              Container(
                padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 7.5, vertical: compact ? 2 : 3),
                decoration: BoxDecoration(
                  color: const Color(0x1EF59E0B),
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(color: const Color(0x55F59E0B)),
                ),
                child: Text(
                  '施工中',
                  style: TextStyle(fontSize: compact ? 10.2 : 11.5, fontWeight: FontWeight.w700, color: const Color(0xFFFCD34D)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // 齿轮球【上方】标签卡：连接状态总览（移至上方与下方加工引擎卡上下呼应）
  // ===========================================================================
  Widget _buildTopStatusCard({
    required StudioStore s,
    required String hubVisualState,
    required bool isTested,
    required bool isTesting,
    required int passedCount,
    required int latencyMs,
    bool compact = false,
  }) {
    final borderColor = switch (hubVisualState) {
      'passed' => const Color(0x7034D399),
      'failed' => const Color(0x78FB7185),
      'testing' => const Color(0x8838BDF8),
      _ => const Color(0x5AD97706),
    };
    final isFullAccess = s.isMarketAuthenticated && isTested && passedCount >= 8;
    final modeLabel = isFullAccess
        ? '✦ 全维权限已激活'
        : (s.isMarketAuthenticated
            ? (isTested && passedCount > 1 ? 'SparkData 订阅账号' : 'SparkData 已授权账号')
            : '免账号免费试用');
    final line2 = isTesting
        ? '正在逐路验证 8 条行情光缆…'
        : (!isTested
            ? '静默待测 · 点左上角「一键测试」验证'
            : (hubVisualState == 'failed'
                ? '连接或权限异常 · 本机快照缓存保护中'
                : (isFullAccess
                    ? '全部 8/8 路实时畅通${latencyMs > 0 ? ' · 响应 ${latencyMs}ms' : ''}'
                    : '已通 $passedCount/8 路真实数据${latencyMs > 0 ? ' · 响应 ${latencyMs}ms' : ''}')));
    final byodCount = (s.byodStatus['symbol_count'] as num?)?.toInt() ?? objects(s.byodStatus['items']).length;

    return AnimatedContainer(
      key: const Key('act3_hub_top_status_card'),
      duration: const Duration(milliseconds: 220),
      padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12, vertical: compact ? 4.5 : 6),
      decoration: BoxDecoration(
        color: const Color(0xD20A162C),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor, width: 1.1),
        boxShadow: const [BoxShadow(color: Color(0x38020617), blurRadius: 14, offset: Offset(0, 5))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                '数据源连接状态',
                style: TextStyle(fontSize: compact ? 12.2 : 14, fontWeight: FontWeight.w800, color: Colors.white),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  byodCount > 0 ? '$modeLabel · +$byodCount 本地表' : modeLabel,
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compact ? 11.2 : 12.5,
                    fontWeight: FontWeight.w700,
                    color: s.isMarketAuthenticated ? const Color(0xFF6EE7B7) : const Color(0xFF93C5FD),
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: compact ? 2 : 3.5),
          Text(
            line2,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: compact ? 11.5 : 13,
              fontWeight: FontWeight.w600,
              color: hubVisualState == 'failed'
                  ? const Color(0xFFFDA4AF)
                  : (hubVisualState == 'passed' ? const Color(0xFFA7F3D0) : const Color(0xFFFDE68A)),
            ),
          ),
          if (hubVisualState == 'passed') ...[
            SizedBox(height: compact ? 1.5 : 2.5),
            Text(
              '通道就绪 · 按需采集',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: compact ? 10.6 : 11.6,
                fontWeight: FontWeight.w600,
                color: const Color(0xFF94A3B8),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ===========================================================================
  // 齿轮球【下方】标签卡（1:1 保持原数据枢纽「SparkData 本地数据加工引擎」卡片）
  // ===========================================================================
  Widget _buildBottomEngineCard({
    required String hubVisualState,
    required bool isTested,
    required bool isTesting,
    required int passedCount,
    bool compact = false,
  }) {
    final Color statusColor = switch (hubVisualState) {
      'passed' => const Color(0xFF34D399),
      'failed' => const Color(0xFFFB7185),
      'testing' => const Color(0xFF38BDF8),
      _ => const Color(0xFFFBBF24),
    };
    final String statusLabel = isTesting
        ? '正在检测与同步加工…'
        : (!isTested
            ? '静默待测 · 就绪'
            : (hubVisualState == 'failed'
                ? '采集异常 · 本地快照保护'
                : '实时加工 · 正常（$passedCount/8 路）'));

    return AnimatedContainer(
      key: const Key('act3_hub_bottom_engine_card'),
      duration: const Duration(milliseconds: 220),
      padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12, vertical: compact ? 4.5 : 5.5),
      decoration: BoxDecoration(
        color: const Color(0xDC0F1B33),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: hubVisualState == 'failed'
              ? const Color(0x78FB7185)
              : (hubVisualState == 'passed' ? const Color(0x6634D399) : const Color(0x4564748B)),
          width: 1.15,
        ),
        boxShadow: const [BoxShadow(color: Color(0x42020617), blurRadius: 14, offset: Offset(0, 5))],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: statusColor,
                  shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: statusColor.withValues(alpha: 0.8), blurRadius: 6)],
                ),
              ),
              const SizedBox(width: 6),
              Text(
                statusLabel,
                style: TextStyle(fontSize: compact ? 11.8 : 13.5, fontWeight: FontWeight.w800, color: statusColor),
              ),
            ],
          ),
          SizedBox(height: compact ? 1.5 : 2.5),
          Text(
            'SparkData 本地数据加工引擎',
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: compact ? 13.5 : 15.8, fontWeight: FontWeight.w800, color: Colors.white),
          ),
          SizedBox(height: compact ? 1.5 : 2),
          Text(
            '自动复权 · 财报防穿越 · 本机缓存',
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: compact ? 11.4 : 13, color: const Color(0xFF94A3B8)),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // 右侧 3 路加工后数据输出去向卡（与右侧玻璃导管精准对接）
  // ===========================================================================
  Widget _buildRightOutputCard({
    required int index,
    required String hubVisualState,
    required String collabMode,
    bool compact = false,
  }) {
    final specs = switch (collabMode) {
      'manual' => const <(String, String, String, Color)>[
          ('⌨', '代码验真沙箱', '加工真行情直接验你写的策略', Color(0xFFF59E0B)),
          ('🧾', '交割单与本地表', '对照实盘账单和本地 CSV 复盘', Color(0xFF38BDF8)),
          ('🗄', '本机黄金缓存库', '存本机复用，不重复扣额度', Color(0xFFA78BFA)),
        ],
      'ai_assist' => const <(String, String, String, Color)>[
          ('🧩', '规则策略台', '你定的条件用真行情实测', Color(0xFF34D399)),
          ('🔍', 'AI 资料助手', '清洗对齐的个股数据按需查', Color(0xFF38BDF8)),
          ('🗄', '本机黄金缓存库', '存本机复用，不重复扣额度', Color(0xFFA78BFA)),
        ],
      _ => const <(String, String, String, Color)>[
          ('⚗', '策略工坊', '加工后的真行情直接验策略', Color(0xFF34D399)),
          ('🔬', '投资研究部', '清洗对齐的个股数据给 AI 查', Color(0xFF38BDF8)),
          ('🗄', '本机黄金缓存库', '存本机复用，不重复扣额度', Color(0xFFA78BFA)),
        ],
    };
    final sp = specs[index];
    final live = hubVisualState == 'passed';

    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12, vertical: compact ? 4 : 7),
      decoration: BoxDecoration(
        color: live ? sp.$4.withValues(alpha: 0.13) : const Color(0x66091327),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(
          color: live ? sp.$4.withValues(alpha: 0.58) : const Color(0x3094A3B8),
        ),
        boxShadow: live ? [BoxShadow(color: sp.$4.withValues(alpha: 0.16), blurRadius: 12)] : null,
      ),
      child: Row(
        children: [
          Container(
            width: compact ? 30 : 36,
            height: compact ? 30 : 36,
            decoration: BoxDecoration(
              color: sp.$4.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: sp.$4.withValues(alpha: 0.42)),
            ),
            alignment: Alignment.center,
            child: Text(sp.$1, style: TextStyle(fontSize: compact ? 14.5 : 17)),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  sp.$2,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: compact ? 13 : 15, fontWeight: FontWeight.w800, color: Colors.white, height: 1.15),
                ),
                SizedBox(height: compact ? 1.5 : 2.5),
                Text(
                  sp.$3,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: compact ? 11.2 : 12.6, color: const Color(0xFF94A3B8), height: 1.15),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _cableLegend(Color color, String label, {bool dashed = false}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (dashed)
          Container(
            width: 14,
            height: 2.5,
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: color, width: 2.0)),
            ),
          )
        else
          Container(
            width: 7.5,
            height: 7.5,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
        const SizedBox(width: 5),
        Text(label, style: const TextStyle(fontSize: 12.6, color: Color(0xFF94A3B8))),
      ],
    );
  }

  Widget _footerBtn({
    Key? key,
    required String label,
    required VoidCallback? onTap,
    Color accentBorder = const Color(0x3694A3B8),
    Color bgColor = const Color(0x18FFFFFF),
    Color textColor = const Color(0xFFE2E8F0),
  }) {
    return InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: accentBorder),
        ),
        child: Text(
          label,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13.2,
            fontWeight: FontWeight.w700,
            color: onTap == null ? const Color(0xFF64748B) : textColor,
          ),
        ),
      ),
    );
  }
}

/// 延续原数据枢纽多层玻璃导管光缆（略微收细至 ~75% 粗细）+ 精密 24 刻度齿轮腔体 + 断开施工焊花绘制器。
class _Act3GlassTubeAndChamberPainter extends CustomPainter {
  final double phase;
  final List<Rect> cardRects;
  final List<String> realCableStates;
  final Offset hubCenter;
  final double hubRadius;
  final double topCardBottom;
  final double bottomCardTop;
  final String hubVisualState;
  final double rightTargetX;
  final List<double> rightTargetsY;

  const _Act3GlassTubeAndChamberPainter({
    required this.phase,
    required this.cardRects,
    required this.realCableStates,
    required this.hubCenter,
    required this.hubRadius,
    required this.topCardBottom,
    required this.bottomCardTop,
    required this.hubVisualState,
    required this.rightTargetX,
    required this.rightTargetsY,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final inPort = Offset(hubCenter.dx - hubRadius, hubCenter.dy);
    final outPort = Offset(hubCenter.dx + hubRadius, hubCenter.dy);

    // 1. 左侧 8 路真实数据卡多层玻璃导管（保持原版质感，略微收细避免拥挤）
    for (int i = 0; i < 8 && i < cardRects.length; i++) {
      final start = Offset(cardRects[i].right + 1, cardRects[i].center.dy);
      final spreadY = (i - 3.5) * 4.0;
      final end = Offset(inPort.dx, inPort.dy + spreadY);
      final dx = (end.dx - start.dx).clamp(40.0, 700.0);
      final path = Path()
        ..moveTo(start.dx, start.dy)
        ..cubicTo(start.dx + dx * 0.46, start.dy, end.dx - dx * 0.36, end.dy, end.dx, end.dy);

      final st = i < realCableStates.length ? realCableStates[i] : 'untested';
      if (st == 'passed') {
        _drawGlassTube(
          canvas,
          path,
          const Color(0xFF34D399),
          (phase * 1.5 + i * 0.13) % 1.0,
          flowing: true,
          broken: false,
          muted: false,
        );
      } else if (st == 'testing') {
        _drawGlassTube(
          canvas,
          path,
          const Color(0xFF38BDF8),
          (phase * 2.4 + i * 0.11) % 1.0,
          flowing: true,
          broken: false,
          muted: false,
        );
      } else if (st == 'paused') {
        // 已开通但用户手动暂停：柔和青灰静默玻璃管（非红灯故障）
        _drawGlassTube(
          canvas,
          path,
          const Color(0xFF64748B),
          0.0,
          flowing: false,
          broken: false,
          muted: true,
        );
      } else if (st == 'failed') {
        _drawGlassTube(
          canvas,
          path,
          const Color(0xFFFB7185),
          phase,
          flowing: false,
          broken: true,
          muted: false,
        );
      } else {
        // 未测试：黄暗静默多层暗玻璃管（完全静止）
        _drawGlassTube(
          canvas,
          path,
          const Color(0xFFD97706),
          0.0,
          flowing: false,
          broken: false,
          muted: true,
        );
      }

      // 卡口圆点端头（延续原版琥珀/绿/红圆帽质感）
      final capColor = switch (st) {
        'passed' => const Color(0xFF34D399),
        'failed' => const Color(0xFFFB7185),
        'paused' => const Color(0xFF64748B),
        'testing' => const Color(0xFF38BDF8),
        _ => const Color(0xFFD97706),
      };
      canvas.drawCircle(start, 3.0, Paint()..color = capColor.withValues(alpha: 0.85));
    }

    // 2. 左侧底部 2 张施工虚卡：断开的暗玻璃半管 + 虚线 + 闪烁检修焊花
    for (int j = 0; j < 2; j++) {
      final idx = 8 + j;
      if (idx >= cardRects.length) break;
      final start = Offset(cardRects[idx].right + 1, cardRects[idx].center.dy);
      final targetPin = Offset(inPort.dx, inPort.dy + 22.0 + j * 12.0);
      final dx = targetPin.dx - start.dx;
      final c1 = Offset(start.dx + dx * 0.36, start.dy + (j == 0 ? -4.0 : 8.0));
      final c2 = Offset(targetPin.dx - dx * 0.34, targetPin.dy + (j == 0 ? 12.0 : 28.0));
      final fullPath = Path()
        ..moveTo(start.dx, start.dy)
        ..cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, targetPin.dx, targetPin.dy);

      final metrics = fullPath.computeMetrics().toList();
      if (metrics.isNotEmpty) {
        final metric = metrics.first;
        final breakDist = metric.length * (j == 0 ? 0.56 : 0.42);
        final brokenStub = metric.extractPath(0, breakDist);

        // 半截暗玻璃管
        _drawGlassTube(
          canvas,
          brokenStub,
          const Color(0xFFF59E0B),
          0.0,
          flowing: false,
          broken: false,
          muted: true,
        );

        // 枢纽端待接驳的虚线残段
        _drawDashedSubpath(
          canvas,
          metric,
          metric.length * 0.80,
          metric.length,
          Paint()
            ..color = const Color(0x4594A3B8)
            ..strokeWidth = 1.6
            ..style = PaintingStyle.stroke,
        );

        // 断点处检修焊花动效
        final tip = metric.getTangentForOffset(breakDist)?.position;
        if (tip != null) {
          final sparkCycle = (phase * 4.0 + j * 0.47) % 1.0;
          final sparkAlpha = (0.35 + 0.65 * math.sin(sparkCycle * math.pi).abs()).clamp(0.0, 1.0);
          canvas.drawCircle(tip, 5.5, Paint()..color = const Color(0xFFF59E0B).withValues(alpha: sparkAlpha * 0.35));
          canvas.drawCircle(tip, 2.3, Paint()..color = const Color(0xFFFEF08A).withValues(alpha: sparkAlpha));
          for (int sp = 0; sp < 3; sp++) {
            final angle = -0.9 + sp * 0.95 + j * 0.3;
            final dist = 3.5 + sparkCycle * 11.0;
            final spPos = tip + Offset(math.cos(angle) * dist, math.sin(angle) * dist);
            final fade = (1.0 - sparkCycle).clamp(0.0, 1.0);
            canvas.drawCircle(spPos, 1.35, Paint()..color = const Color(0xFFFBBF24).withValues(alpha: fade * 0.9));
          }
        }
      }
    }

    // 3. 右侧 3 路加工后数据输出玻璃导管（延续原数据枢纽翠绿 + 青蓝 + 紫蓝多管舒展美学）
    const outColors = [Color(0xFF34D399), Color(0xFF38BDF8), Color(0xFF8B5CF6)];
    for (int r = 0; r < rightTargetsY.length && r < 3; r++) {
      final yEnd = rightTargetsY[r];
      final startPt = Offset(outPort.dx, outPort.dy + (r - 1) * 7.5);
      final endX = size.width >= 900 ? rightTargetX - 2 : size.width - 12;
      final spanX = (endX - startPt.dx).clamp(60.0, 800.0);
      final path = Path()
        ..moveTo(startPt.dx, startPt.dy)
        ..cubicTo(
          startPt.dx + spanX * 0.42,
          startPt.dy,
          startPt.dx + spanX * 0.56,
          yEnd,
          endX,
          yEnd,
        );

      final isLive = hubVisualState == 'passed' || hubVisualState == 'testing';
      final isFault = hubVisualState == 'failed';
      final col = isFault
          ? (r == 0 ? const Color(0xFFF59E0B) : const Color(0xFFFB7185))
          : (hubVisualState == 'untested' ? const Color(0xFFD97706) : outColors[r]);

      _drawGlassTube(
        canvas,
        path,
        col,
        (phase * (hubVisualState == 'testing' ? 2.2 : 1.3) + r * 0.32) % 1.0,
        flowing: isLive,
        broken: isFault,
        muted: hubVisualState == 'untested',
      );
    }

    // 4. 中央 1:1 原版精密表盘与 3D 齿轮外腔（含柔和扩散光晕 + 24 刻度 + 左右金属接口方扣）
    final isRunning = hubVisualState == 'testing';
    final isLive = hubVisualState == 'passed';
    final isFault = hubVisualState == 'failed';
    final Color auraCol = isFault
        ? const Color(0xFFFB7185)
        : (isRunning
            ? const Color(0xFF38BDF8)
            : (isLive ? const Color(0xFF34D399) : const Color(0xFF2DD4BF)));

    if (isRunning || isFault) {
      final breath = 0.5 + 0.5 * math.sin(phase * 2 * math.pi);
      canvas.drawCircle(
        hubCenter,
        hubRadius + 10 + breath * 8,
        Paint()
          ..shader = RadialGradient(
            colors: [auraCol.withValues(alpha: isFault ? 0.28 : 0.24), Colors.transparent],
          ).createShader(Rect.fromCircle(center: hubCenter, radius: hubRadius + 24)),
      );
      for (int r = 0; r < 2; r++) {
        final t = (phase + r * 0.5) % 1.0;
        canvas.drawCircle(
          hubCenter,
          hubRadius * 0.94 + t * 24,
          Paint()
            ..color = auraCol.withValues(alpha: (1.0 - t) * 0.45)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6,
        );
      }
    } else if (isLive) {
      final breath = 0.5 + 0.5 * math.sin(phase * 4 * math.pi);
      canvas.drawCircle(
        hubCenter,
        hubRadius + 8 + breath * 5,
        Paint()
          ..shader = RadialGradient(
            colors: [const Color(0xFF34D399).withValues(alpha: 0.20), Colors.transparent],
          ).createShader(Rect.fromCircle(center: hubCenter, radius: hubRadius + 18)),
      );
    } else {
      canvas.drawCircle(
        hubCenter,
        hubRadius + 10,
        Paint()
          ..shader = RadialGradient(
            colors: [auraCol.withValues(alpha: 0.12), Colors.transparent],
          ).createShader(Rect.fromCircle(center: hubCenter, radius: hubRadius + 16)),
      );
    }

    // 精密深空蓝腔体底盘
    final chamberRect = Rect.fromCircle(center: hubCenter, radius: hubRadius);
    canvas.drawCircle(
      hubCenter,
      hubRadius,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.14, -0.18),
          colors: [Color(0xFF172B4F), Color(0xFF0E1B34), Color(0xFF081020)],
          stops: [0.0, 0.72, 1.0],
        ).createShader(chamberRect),
    );
    canvas.drawCircle(
      hubCenter,
      hubRadius,
      Paint()
        ..color = isFault ? const Color(0xCCFB7185) : auraCol.withValues(alpha: 0.62)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.7,
    );
    canvas.drawCircle(
      hubCenter,
      hubRadius * 0.86,
      Paint()
        ..color = const Color(0x288AB4F8)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );

    // 24 精密表盘刻度（1:1 复刻原版）
    final tickPaint = Paint()
      ..color = auraCol.withValues(alpha: 0.50)
      ..strokeWidth = 1.35
      ..strokeCap = StrokeCap.round;
    for (int t = 0; t < 24; t++) {
      final a = (t / 24.0) * 2 * math.pi;
      final r1 = t % 3 == 0 ? hubRadius * 0.885 : hubRadius * 0.925;
      final r2 = hubRadius * 0.97;
      canvas.drawLine(
        Offset(hubCenter.dx + math.cos(a) * r1, hubCenter.dy + math.sin(a) * r1),
        Offset(hubCenter.dx + math.cos(a) * r2, hubCenter.dy + math.sin(a) * r2),
        tickPaint,
      );
    }

    // 左右发光金属圆角方接口（1:1 复刻参考图左右双环卡扣）
    for (final pt in [inPort, outPort]) {
      final outer = RRect.fromRectAndRadius(
        Rect.fromCenter(center: pt, width: 13, height: 30),
        const Radius.circular(4),
      );
      final inner = RRect.fromRectAndRadius(
        Rect.fromCenter(center: pt, width: 5.5, height: 16),
        const Radius.circular(2.5),
      );
      canvas.drawRRect(outer, Paint()..color = const Color(0xFF081224));
      canvas.drawRRect(
        outer,
        Paint()
          ..color = auraCol.withValues(alpha: 0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
      canvas.drawRRect(
        inner,
        Paint()
          ..color = auraCol.withValues(alpha: 0.65)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
    }

    // 上下标签卡导引连线（精准接驳上下标签卡边缘）
    final guidePaint = Paint()
      ..color = auraCol.withValues(alpha: 0.42)
      ..strokeWidth = 1.25;
    final topStart = hubCenter.dy - hubRadius - 2;
    if (topStart > topCardBottom + 2) {
      canvas.drawLine(
        Offset(hubCenter.dx, topStart),
        Offset(hubCenter.dx, topCardBottom + 1),
        guidePaint,
      );
      canvas.drawCircle(
        Offset(hubCenter.dx, topCardBottom + 1),
        2.2,
        Paint()..color = auraCol.withValues(alpha: 0.72),
      );
    }
    final bottomStart = hubCenter.dy + hubRadius + 2;
    if (bottomCardTop > bottomStart + 2) {
      canvas.drawLine(
        Offset(hubCenter.dx, bottomStart),
        Offset(hubCenter.dx, bottomCardTop - 1),
        guidePaint,
      );
      canvas.drawCircle(
        Offset(hubCenter.dx, bottomCardTop - 1),
        2.2,
        Paint()..color = auraCol.withValues(alpha: 0.72),
      );
    }
  }

  /// 延续原版多层玻璃导管效果（略收细至 ~75%，保持立体玻璃高光与流光液柱）
  void _drawGlassTube(
    Canvas canvas,
    Path path,
    Color fluidColor,
    double phaseOffset, {
    required bool flowing,
    required bool broken,
    required bool muted,
  }) {
    final outerAlpha = muted ? 0.12 : (flowing ? 0.28 : (broken ? 0.24 : 0.16));
    canvas.drawPath(
      path,
      Paint()
        ..color = fluidColor.withValues(alpha: outerAlpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = muted ? 6.2 : 8.2
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xE6070D19)
        ..style = PaintingStyle.stroke
        ..strokeWidth = muted ? 4.2 : 5.4
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = fluidColor.withValues(alpha: muted ? 0.20 : (flowing ? 0.34 : (broken ? 0.30 : 0.20)))
        ..style = PaintingStyle.stroke
        ..strokeWidth = muted ? 2.5 : 3.8
        ..strokeCap = StrokeCap.round,
    );

    if (flowing) {
      final metrics = path.computeMetrics().toList();
      if (metrics.isNotEmpty) {
        final m = metrics.first;
        const segCount = 3;
        const segLen = 19.0;
        for (int k = 0; k < segCount; k++) {
          final t = (phaseOffset + k / segCount) % 1.0;
          final seg = m.extractPath(m.length * t, math.min(m.length, m.length * t + segLen));
          canvas.drawPath(
            seg,
            Paint()
              ..color = fluidColor.withValues(alpha: 0.92)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.7
              ..strokeCap = StrokeCap.round,
          );
        }
      }
    } else if (broken) {
      // 测了不通：暗红玻璃管 + 柔和红芯提示（清晰且不刺眼）
      canvas.drawPath(
        path,
        Paint()
          ..color = fluidColor.withValues(alpha: 0.72)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.9
          ..strokeCap = StrokeCap.round,
      );
    }

    // 玻璃导管顶部 1px 镜面高光脊线
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.white.withValues(alpha: muted ? 0.14 : 0.22)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9,
    );
  }

  static void _drawDashedSubpath(
    Canvas canvas,
    PathMetric metric,
    double startDist,
    double endDist,
    Paint paint,
  ) {
    const dashLen = 6.0;
    const gapLen = 4.5;
    double d = startDist;
    while (d < endDist) {
      final next = math.min(d + dashLen, endDist);
      canvas.drawPath(metric.extractPath(d, next), paint);
      d += dashLen + gapLen;
    }
  }

  @override
  bool shouldRepaint(covariant _Act3GlassTubeAndChamberPainter old) =>
      old.phase != phase ||
      old.hubVisualState != hubVisualState ||
      old.hubCenter != hubCenter ||
      old.hubRadius != hubRadius ||
      old.realCableStates.join(',') != realCableStates.join(',');
}

/// 1:1 复刻原数据枢纽 3D 三齿轮啮合运转引擎（z1=12, z2=8, z3=6）。
class _Act3TripleGearsPainter extends CustomPainter {
  final double phase;
  final String hubVisualState; // untested | testing | passed | failed

  const _Act3TripleGearsPainter({
    required this.phase,
    required this.hubVisualState,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final scale = size.width / 172.0;
    final isTesting = hubVisualState == 'testing';
    final isLive = hubVisualState == 'passed';
    final isFault = hubVisualState == 'failed';

    // 未测试：静默静止；测试中：高速旋转；已测通：平滑啮合运转；故障：红色卡阻微抖
    final angle = isFault
        ? math.sin(phase * 8 * math.pi) * 0.14
        : (isTesting ? phase * 2 * math.pi * 1.6 : (isLive ? phase * 2 * math.pi : 0.0));

    final gearFill = isFault
        ? const Color(0xFFFB7185)
        : (isTesting ? const Color(0xFF155E75) : const Color(0xFF13463A));
    final gearSide = isFault
        ? const Color(0xFF4C0F20)
        : (isTesting ? const Color(0xFF06212C) : const Color(0xFF071915));
    final gearStroke = isFault
        ? const Color(0xFFFDA4AF)
        : (isTesting || isLive ? const Color(0xFF34D399) : const Color(0xFF2E8B6E));
    const holeFill = Color(0xFF091326);
    final axleFill = isFault ? const Color(0xFFFCA5A5) : const Color(0xFF34D399);

    final r1 = 31.5 * scale;
    final r2 = 22.0 * scale;
    final r3 = 17.5 * scale;
    final c1 = c + Offset(-3 * scale, 1 * scale);
    final c2 = c1 + Offset(math.cos(36 * math.pi / 180) * (r1 + r2) * 0.88, math.sin(36 * math.pi / 180) * (r1 + r2) * 0.88);
    final c3 = c1 + Offset(math.cos(-142 * math.pi / 180) * (r1 + r3) * 0.88, math.sin(-142 * math.pi / 180) * (r1 + r3) * 0.88);

    _drawGear(canvas, c3, r3, 6, -angle * 2.0 + 0.25, gearSide, gearFill, gearStroke, holeFill, axleFill, spokes: 0, depth: 6);
    _drawGear(canvas, c2, r2, 8, -angle * 1.5 + 0.12, gearSide, gearFill, gearStroke, holeFill, axleFill, spokes: 3, depth: 7);
    _drawGear(canvas, c1, r1, 12, angle, gearSide, gearFill, gearStroke, holeFill, axleFill, spokes: 4, depth: 9);
  }

  void _drawGear(
    Canvas canvas,
    Offset c,
    double r,
    int teeth,
    double angle,
    Color sideCol,
    Color faceCol,
    Color strokeCol,
    Color holeCol,
    Color axleCol, {
    required int spokes,
    required int depth,
  }) {
    canvas.drawPath(_gearPath(c + const Offset(4, 9), r, teeth, angle), Paint()..color = const Color(0x99020612));
    for (int d = depth; d >= 1; d--) {
      canvas.drawPath(
        _gearPath(c + Offset(0, d * 1.15), r, teeth, angle),
        Paint()..color = Color.lerp(sideCol, faceCol, (depth - d) / (depth + 2.0))!,
      );
    }
    final top = _gearPath(c, r, teeth, angle);
    canvas.drawPath(
      top,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(faceCol, Colors.white, 0.26)!,
            faceCol,
            sideCol,
          ],
        ).createShader(Rect.fromCircle(center: c, radius: r)),
    );
    canvas.drawPath(
      top,
      Paint()
        ..color = strokeCol
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.35,
    );
    canvas.drawCircle(
      c,
      r * 0.64,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.20)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9,
    );
    for (int s = 0; s < spokes; s++) {
      final sa = angle + s * (2 * math.pi / spokes);
      final sc = Offset(c.dx + math.cos(sa) * r * 0.48, c.dy + math.sin(sa) * r * 0.48);
      canvas.drawCircle(sc, r * 0.11, Paint()..color = holeCol);
      canvas.drawCircle(
        sc,
        r * 0.11,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.22)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8,
      );
    }
    canvas.drawCircle(c, r * 0.30, Paint()..color = holeCol);
    canvas.drawCircle(
      c,
      r * 0.30,
      Paint()
        ..color = strokeCol
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.05,
    );
    canvas.drawCircle(c, r * 0.16, Paint()..color = axleCol);
  }

  Path _gearPath(Offset c, double outerR, int teeth, double angle) {
    final innerR = outerR * 0.77;
    final path = Path();
    final step = (2 * math.pi) / teeth;
    for (int i = 0; i < teeth; i++) {
      final a0 = angle + i * step;
      final a1 = a0 + step * 0.14;
      final a2 = a0 + step * 0.26;
      final a3 = a0 + step * 0.56;
      final a4 = a0 + step * 0.68;
      final p1 = Offset(c.dx + math.cos(a1) * innerR, c.dy + math.sin(a1) * innerR);
      final p2 = Offset(c.dx + math.cos(a2) * outerR, c.dy + math.sin(a2) * outerR);
      final p3 = Offset(c.dx + math.cos(a3) * outerR, c.dy + math.sin(a3) * outerR);
      final p4 = Offset(c.dx + math.cos(a4) * innerR, c.dy + math.sin(a4) * innerR);
      if (i == 0) {
        path.moveTo(p1.dx, p1.dy);
      } else {
        path.lineTo(p1.dx, p1.dy);
      }
      path.lineTo(p2.dx, p2.dy);
      path.lineTo(p3.dx, p3.dy);
      path.lineTo(p4.dx, p4.dy);
    }
    path.close();
    return path;
  }

  @override
  bool shouldRepaint(covariant _Act3TripleGearsPainter old) =>
      old.phase != phase || old.hubVisualState != hubVisualState;
}

/// 虚线圆角边框绘制器（供 2 张施工中虚卡使用）。
class _DashedCardBorderPainter extends CustomPainter {
  final Color color;
  const _DashedCardBorderPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.1
      ..style = PaintingStyle.stroke;
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(10)));
    const dashLen = 5.5;
    const gapLen = 4.0;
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
  bool shouldRepaint(covariant _DashedCardBorderPainter old) => old.color != color;
}
