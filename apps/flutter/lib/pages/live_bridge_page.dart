import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../api.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import '../widgets/studio_fx.dart';

/// 实盘连接状态展示页：
/// - 左卡：本机模拟盘（绿光运行态摘要）
/// - 中央：连接光缆被一把醒目的锁头锁住（左侧绿光流动、右侧断开红灰虚线），点击锁头弹出简洁实盘衔接方案
/// - 右卡：实盘账户（物理隔离 · 零密码托管 · 未直连）
class LiveBridgePage extends StatefulWidget {
  final StudioStore store;
  final StudioPalette p;

  const LiveBridgePage({super.key, required this.store, required this.p});

  @override
  State<LiveBridgePage> createState() => _LiveBridgePageState();
}

class _LiveBridgePageState extends State<LiveBridgePage> with SingleTickerProviderStateMixin {
  late final AnimationController _cableCtrl;
  bool _lockHover = false;

  @override
  void initState() {
    super.initState();
    _cableCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400))..repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduce && _cableCtrl.isAnimating) {
      _cableCtrl.stop();
    } else if (!reduce && !_cableCtrl.isAnimating) {
      _cableCtrl.repeat();
    }
  }

  @override
  void dispose() {
    _cableCtrl.dispose();
    super.dispose();
  }

  void _openConnectGuideDialog(BuildContext context, StudioPalette p, StudioStore s) {
    Widget stepCard({
      required String badge,
      required String title,
      required String desc,
      required Color accent,
    }) {
      return Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: p.elevated,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: accent.withValues(alpha: 0.45)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(99),
                border: Border.all(color: accent.withValues(alpha: 0.55)),
              ),
              child: Text(
                badge,
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: accent),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: p.textPrimary),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    desc,
                    style: TextStyle(fontSize: 12.2, color: p.textSecondary, height: 1.5),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('live_bridge_guide_dialog'),
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: p.amberLine, width: 1.3),
        ),
        title: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Icon(Icons.lock_outline_rounded, size: 20, color: p.amber),
                const SizedBox(width: 8),
                Text(
                  '如何连接实盘？',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: p.textPrimary),
                ),
              ],
            ),
            IconButton(
              onPressed: () => Navigator.pop(ctx),
              icon: Icon(Icons.close_rounded, size: 18, color: p.textMuted),
            ),
          ],
        ),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: p.amberSoft.withValues(alpha: p.isDark ? 0.35 : 0.72),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: p.amberLine),
                  ),
                  child: Text(
                    '为了保障资金安全，SparkData Studio 不直连券商账户、不保存券商密码、也绝不替你自动下真单。您可以按下面 3 种简单方案，由自己掌控实盘执行：',
                    style: TextStyle(fontSize: 12.4, fontWeight: FontWeight.w600, color: p.textPrimary, height: 1.5),
                  ),
                ),
                const SizedBox(height: 14),
                stepCard(
                  badge: '方案 1 · 最简单',
                  title: '手机收买卖提醒，自己去券商 App 下单',
                  desc: '在「系统设置」填入企业微信 / 飞书 / 钉钉机器人地址。策略触发买卖信号时，手机会第一时间收到提醒，您核对后再在券商 App 手动下单。',
                  accent: p.emerald,
                ),
                stepCard(
                  badge: '方案 2 · 进阶',
                  title: '导出带风控锁的 QMT / Ptrade 脚本模板',
                  desc: '在「账本复盘」一键导出已写死您止损红线、单笔上限与人工确认开关的模板脚本，复制到您自己开通的券商量化软件（QMT / Ptrade）中运行。',
                  accent: p.brandAccent,
                ),
                stepCard(
                  badge: '方案 3 · 零配置',
                  title: '每天盘后看清单，次日手工对照跟单',
                  desc: '收盘后打开「账本复盘」，直接查看模拟盘当天生成的调仓清单，由您自己判断是否在下一个交易日跟进操作。',
                  accent: p.violet,
                ),
              ],
            ),
          ),
        ),
        actions: [
          StudioBtn(
            p: p,
            label: '去账本复盘导出模板 →',
            variant: 'cta',
            onTap: () {
              Navigator.pop(ctx);
              s.selectNav(5);
            },
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('我知道了'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final p = widget.p;
    final runningCnt = s.activeStrategiesCount;
    final acceptDays = s.shadowAcceptanceDays;
    final dd = ((s.risk['drawdown_pct'] as num? ?? s.overview['drawdown_pct'] as num? ?? 0.0).toDouble()).abs();
    final gear = s.risk['active_gear'] is JsonMap ? s.risk['active_gear'] as JsonMap : const <String, dynamic>{};
    final l1 = (gear['l1_dd_pct'] as num? ?? -6).abs().toDouble();
    final riskOk = dd < l1;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(28, 28, 28, 28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1220),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LayoutBuilder(
                builder: (ctx, box) {
                  final wide = box.maxWidth >= 880;
                  final leftCard = _buildSimCard(p, s, runningCnt, acceptDays, riskOk);
                  final centerBridge = _buildLockedBridge(context, p, s, horizontal: wide);
                  final rightCard = _buildLiveCard(context, p, s);

                  if (wide) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(flex: 37, child: leftCard),
                        Expanded(flex: 26, child: centerBridge),
                        Expanded(flex: 37, child: rightCard),
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      leftCard,
                      SizedBox(height: 160, child: centerBridge),
                      rightCard,
                    ],
                  );
                },
              ),
              const SizedBox(height: 22),
              ComplianceDisclaimerBar(p: p),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSimCard(
    StudioPalette p,
    StudioStore s,
    int runningCnt,
    int acceptDays,
    bool riskOk,
  ) {
    return Container(
      key: const Key('live_bridge_sim_card'),
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: const Alignment(-0.7, -0.7),
          radius: 1.25,
          colors: [
            p.emeraldSoft.withValues(alpha: p.isDark ? 0.42 : 0.65),
            p.surface,
          ],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.emeraldLine, width: 1.5),
        boxShadow: [
          BoxShadow(
            color: p.emerald.withValues(alpha: p.isDark ? 0.16 : 0.10),
            blurRadius: 24,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: p.emeraldSoft,
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: p.emeraldLine),
                    ),
                    child: Icon(Icons.memory_rounded, size: 22, color: p.emerald),
                  ),
                  const SizedBox(width: 11),
                  Text(
                    '模拟盘',
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: p.textPrimary),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: p.emeraldSoft,
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: p.emeraldLine),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PulsingBeacon(color: p.emerald, size: 7.5),
                    const SizedBox(width: 6),
                    Text(
                      runningCnt > 0 ? '本机运行中' : '本机已就绪',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.emerald),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          _statusRow(p, '模拟本金', '¥1,000,000', p.textPrimary),
          const SizedBox(height: 10),
          _statusRow(p, '正在跑的策略', '$runningCnt 个', runningCnt > 0 ? p.emerald : p.textSecondary),
          const SizedBox(height: 10),
          _statusRow(p, '模拟连跑验收', '$acceptDays / 30 天', acceptDays >= 30 ? p.emerald : p.amber),
          const SizedBox(height: 10),
          _statusRow(p, '防亏刹车状态', riskOk ? '安全正常' : '已触发保护', riskOk ? p.emerald : p.coral),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: StudioBtn(
                  p: p,
                  label: '去运行中心',
                  variant: 'emerald',
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  onTap: () => s.selectNav(3),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: StudioBtn(
                  p: p,
                  label: '去账本复盘',
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  onTap: () => s.selectNav(5),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLiveCard(BuildContext context, StudioPalette p, StudioStore s) {
    return Container(
      key: const Key('live_bridge_live_card'),
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: const Alignment(0.7, -0.7),
          radius: 1.25,
          colors: [
            p.coralSoft.withValues(alpha: p.isDark ? 0.32 : 0.45),
            p.surface,
          ],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.coralLine.withValues(alpha: 0.72), width: 1.4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: p.coralSoft,
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: p.coralLine),
                    ),
                    child: Icon(Icons.account_balance_rounded, size: 22, color: p.coral),
                  ),
                  const SizedBox(width: 11),
                  Text(
                    '实盘',
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: p.textPrimary),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: p.coralSoft,
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: p.coralLine),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    StudioDot(color: p.coral, size: 7.5),
                    const SizedBox(width: 6),
                    Text(
                      '未连通',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.coral),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          _statusRow(p, '通道状态', '物理隔离 · 已锁止', p.coral),
          const SizedBox(height: 10),
          _statusRow(p, '券商密码', '本机不保存', p.textPrimary),
          const SizedBox(height: 10),
          _statusRow(p, '自动下真单', '已禁用', p.amber),
          const SizedBox(height: 10),
          _statusRow(p, '衔接方式', '信号提醒 / 脚本模板', p.brandAccent),
          const SizedBox(height: 20),
          StudioBtn(
            p: p,
            label: '🔒 查看如何连接实盘',
            variant: 'cta',
            padding: const EdgeInsets.symmetric(vertical: 9.5),
            onTap: () => _openConnectGuideDialog(context, p, s),
          ),
        ],
      ),
    );
  }

  Widget _buildLockedBridge(
    BuildContext context,
    StudioPalette p,
    StudioStore s, {
    required bool horizontal,
  }) {
    return SizedBox(
      height: horizontal ? 220 : 150,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: AnimatedBuilder(
              animation: _cableCtrl,
              builder: (_, __) => CustomPaint(
                size: Size.infinite,
                painter: _LockedBridgeCablePainter(
                  phase: _cableCtrl.value,
                  horizontal: horizontal,
                  leftColor: p.emerald,
                  rightColor: p.coral,
                ),
              ),
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              MouseRegion(
                cursor: SystemMouseCursors.click,
                onEnter: (_) => setState(() => _lockHover = true),
                onExit: (_) => setState(() => _lockHover = false),
                child: GestureDetector(
                  key: const Key('live_bridge_lock_btn'),
                  onTap: () => _openConnectGuideDialog(context, p, s),
                  child: AnimatedBuilder(
                    animation: _cableCtrl,
                    builder: (_, __) {
                      final pulse = 0.5 + 0.5 * math.sin(_cableCtrl.value * 2 * math.pi);
                      return AnimatedScale(
                        scale: _lockHover ? 1.09 : 1.0,
                        duration: const Duration(milliseconds: 140),
                        child: Container(
                          width: 88,
                          height: 88,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: RadialGradient(
                              center: const Alignment(-0.25, -0.3),
                              colors: _lockHover
                                  ? const [Color(0xFF4C1D24), Color(0xFF281018), Color(0xFF14090F)]
                                  : const [Color(0xFF3A1922), Color(0xFF1E1019), Color(0xFF110A12)],
                            ),
                            border: Border.all(
                              color: Color.lerp(const Color(0xFFEF4444), const Color(0xFFF59E0B), pulse)!,
                              width: 2.8,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFFEF4444).withValues(alpha: 0.35 + pulse * 0.30),
                                blurRadius: 18 + pulse * 14,
                                spreadRadius: 1.5 + pulse * 2.0,
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.lock_rounded,
                            size: 40,
                            color: Color(0xFFFDE68A),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 12),
              InkWell(
                onTap: () => _openConnectGuideDialog(context, p, s),
                borderRadius: BorderRadius.circular(99),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4.5),
                  decoration: BoxDecoration(
                    color: p.surface.withValues(alpha: 0.94),
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(color: p.amberLine),
                  ),
                  child: Text(
                    '已锁止 · 点击查看连接方案',
                    style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w800, color: p.amber),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statusRow(StudioPalette p, String k, String v, Color vc) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      decoration: BoxDecoration(
        color: p.elevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(k, style: TextStyle(fontSize: 12.6, color: p.textSecondary)),
          Text(
            v,
            style: TextStyle(
              fontSize: 13.2,
              fontWeight: FontWeight.w800,
              color: vc,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// 模拟盘 → 锁头（绿光流动）｜锁头 → 实盘（断开暗红虚线）双段光缆绘制器。
class _LockedBridgeCablePainter extends CustomPainter {
  final double phase;
  final bool horizontal;
  final Color leftColor;
  final Color rightColor;

  _LockedBridgeCablePainter({
    required this.phase,
    required this.horizontal,
    required this.leftColor,
    required this.rightColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width * 0.5;
    final cy = size.height * 0.5;

    if (horizontal) {
      final leftEnd = math.max(0.0, cx - 44);
      final rightStart = math.min(size.width, cx + 44);

      // 左段：模拟盘 -> 锁头（流动亮绿光缆，到达锁头受阻）
      canvas.drawLine(
        Offset(0, cy),
        Offset(leftEnd, cy),
        Paint()
          ..color = leftColor.withValues(alpha: 0.28)
          ..strokeWidth = 15
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawLine(
        Offset(0, cy),
        Offset(leftEnd, cy),
        Paint()
          ..color = leftColor.withValues(alpha: 0.88)
          ..strokeWidth = 7
          ..strokeCap = StrokeCap.round,
      );
      final px = phase * leftEnd;
      canvas.drawCircle(
        Offset(px, cy),
        8,
        Paint()
          ..shader = RadialGradient(
            colors: [const Color(0xFFD1FAE5), leftColor.withValues(alpha: 0.0)],
          ).createShader(Rect.fromCircle(center: Offset(px, cy), radius: 8)),
      );
      canvas.drawCircle(Offset(px, cy), 3.2, Paint()..color = Colors.white);

      // 右段：锁头 -> 实盘（断开暗红虚线表示不通）
      final dashPaint = Paint()
        ..color = rightColor.withValues(alpha: 0.52)
        ..strokeWidth = 5.5
        ..strokeCap = StrokeCap.round;
      for (double x = rightStart + 4; x < size.width - 4; x += 15) {
        canvas.drawLine(Offset(x, cy), Offset(math.min(x + 7.5, size.width - 4), cy), dashPaint);
      }
    } else {
      final topEnd = math.max(0.0, cy - 44);
      final botStart = math.min(size.height, cy + 44);
      canvas.drawLine(
        Offset(cx, 0),
        Offset(cx, topEnd),
        Paint()
          ..color = leftColor.withValues(alpha: 0.85)
          ..strokeWidth = 6.5
          ..strokeCap = StrokeCap.round,
      );
      final dashPaint = Paint()
        ..color = rightColor.withValues(alpha: 0.52)
        ..strokeWidth = 5.0
        ..strokeCap = StrokeCap.round;
      for (double y = botStart + 4; y < size.height - 4; y += 13) {
        canvas.drawLine(Offset(cx, y), Offset(cx, math.min(y + 6.5, size.height - 4)), dashPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _LockedBridgeCablePainter old) =>
      old.phase != phase || old.horizontal != horizontal;
}
