import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import 'station_persona_dialog.dart';
import 'studio_fx.dart';

/// 顶部工位条共用的 5 态 AI 员工连通性状态标签（与第 2 幕红黄绿灯 100% 拉齐）：
/// - 空位：待安排（灰）
/// - 探测中：测通中（蓝脉冲）
/// - 已通过：已通（绿，悬停可看延迟）
/// - 未通过：断开（红，悬停可看原因）
/// - 未测试：未测（黄）
class AiStationStatusBadge extends StatelessWidget {
  final StudioPalette p;
  final bool assigned;
  final bool isPinging;
  final String status; // 'passed' | 'failed' | 'untested' | 'unassigned'
  final int latencyMs;
  final String message;

  const AiStationStatusBadge({
    super.key,
    required this.p,
    required this.assigned,
    required this.isPinging,
    required this.status,
    this.latencyMs = 0,
    this.message = '',
  });

  @override
  Widget build(BuildContext context) {
    final String label;
    final Color fg;
    final Color bg;
    final Color border;
    final String tip;

    if (!assigned) {
      label = '待安排';
      fg = p.textMuted;
      bg = p.surface.withValues(alpha: p.isDark ? 0.5 : 0.7);
      border = p.borderSubtle;
      tip = '该工位尚未安排 AI 员工';
    } else if (isPinging) {
      label = '测通中';
      fg = p.brandAccent;
      bg = p.cyanSoft;
      border = p.cyanLine;
      tip = '正在快速检测 AI 模型连通性…';
    } else if (status == 'passed') {
      label = '已通';
      fg = p.emerald;
      bg = p.emeraldSoft;
      border = p.emeraldLine;
      tip = latencyMs > 0 ? '连通正常 · ${latencyMs}ms' : '连通正常';
    } else if (status == 'failed') {
      label = '断开';
      fg = p.coral;
      bg = p.coralSoft;
      border = p.coralLine;
      tip = message.trim().isNotEmpty ? '连通失败：${message.trim()}' : '连通未通过，请检查 API-KEY 或接口地址';
    } else {
      label = '未测';
      fg = p.amber;
      bg = p.amberSoft;
      border = p.amberLine;
      tip = '尚未测通，点击主按钮时将自动静默快测';
    }

    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: border, width: 0.9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isPinging)
            PulsingBeacon(color: fg, size: 6.2)
          else
            StudioDot(color: fg, size: 6.0),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.8,
              fontWeight: FontWeight.w800,
              color: fg,
              height: 1.1,
            ),
          ),
        ],
      ),
    );

    return Tooltip(message: tip, child: pill);
  }
}

/// 拟物办公桌椅工位图示（电脑桌 + 显示器 + 办公椅 + AI 机器人入座 / 空工位）：
/// - 有 AI 员工入座：小机器人稳坐办公椅上面向电脑屏幕（已通/测通中时屏幕亮起波形并轻微打字律动；未测/断开时呈对应静态状态灯）；
/// - 无 AI 员工（空工位）：电脑屏幕息屏、办公椅完全空着，一眼辨识虚位以待。
class AiWorkstationDeskIcon extends StatefulWidget {
  final bool occupied;
  final bool working;
  final Color statusColor;
  final bool isDark;
  final double width;
  final double height;

  const AiWorkstationDeskIcon({
    super.key,
    required this.occupied,
    required this.working,
    required this.statusColor,
    required this.isDark,
    this.width = 46,
    this.height = 44,
  });

  @override
  State<AiWorkstationDeskIcon> createState() => _AiWorkstationDeskIconState();
}

class _AiWorkstationDeskIconState extends State<AiWorkstationDeskIcon> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1900));
    if (widget.occupied && widget.working) {
      _ctrl.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant AiWorkstationDeskIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    final shouldAnim = widget.occupied && widget.working;
    if (shouldAnim && !_ctrl.isAnimating) {
      _ctrl.repeat();
    } else if (!shouldAnim && _ctrl.isAnimating) {
      _ctrl.stop();
      _ctrl.value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final shouldAnim = !reduce && widget.occupied && widget.working;
    if (!shouldAnim && _ctrl.isAnimating) {
      _ctrl.stop();
    } else if (shouldAnim && !_ctrl.isAnimating) {
      _ctrl.repeat();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (_, __) => CustomPaint(
          painter: _AiWorkstationDeskPainter(
            occupied: widget.occupied,
            working: widget.working,
            statusColor: widget.statusColor,
            isDark: widget.isDark,
            phase: _ctrl.value,
          ),
        ),
      ),
    );
  }
}

class _AiWorkstationDeskPainter extends CustomPainter {
  final bool occupied;
  final bool working;
  final Color statusColor;
  final bool isDark;
  final double phase;

  const _AiWorkstationDeskPainter({
    required this.occupied,
    required this.working,
    required this.statusColor,
    required this.isDark,
    required this.phase,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final tau = phase * math.pi * 2.0;
    final bob = (occupied && working) ? math.sin(tau) * 0.9 : 0.0;
    final typing = (occupied && working) ? math.sin(tau * 2.0) * 1.0 : 0.0;

    final deskTopCol = occupied
        ? (isDark ? const Color(0xFF64748B) : const Color(0xFF475569))
        : (isDark ? const Color(0xFF334155) : const Color(0xFF94A3B8));
    final deskLegCol = occupied
        ? (isDark ? const Color(0xFF475569) : const Color(0xFF64748B))
        : (isDark ? const Color(0xFF263347) : const Color(0xFF94A3B8));
    final chairFrameCol = occupied
        ? (isDark ? const Color(0xFF64748B) : const Color(0xFF475569))
        : (isDark ? const Color(0xFF334155) : const Color(0xFF94A3B8));
    final chairCushionCol = occupied
        ? (isDark ? const Color(0xFF1E3A5F) : const Color(0xFFCBD5E1))
        : (isDark ? const Color(0xFF162033) : const Color(0xFFE2E8F0));

    // 1) 工位底面微影
    canvas.drawLine(
      Offset(w * 0.06, h * 0.93),
      Offset(w * 0.96, h * 0.93),
      Paint()
        ..color = (isDark ? const Color(0x3894A3B8) : const Color(0x33475569))
        ..strokeWidth = 1.2
        ..strokeCap = StrokeCap.round,
    );

    // 2) 左侧人体工学办公椅（靠背 + 坐垫 + 气杆 + 脚轮底座；空工位时位子清晰空着）
    final chairStroke = Paint()
      ..color = chairFrameCol
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // 椅背
    final backRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.07, h * 0.36, w * 0.09, h * 0.33),
      const Radius.circular(3),
    );
    canvas.drawRRect(backRect, Paint()..color = chairCushionCol);
    canvas.drawRRect(backRect, chairStroke..strokeWidth = 1.15);

    // 坐垫
    final seatRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.12, h * 0.65, w * 0.28, h * 0.075),
      const Radius.circular(3),
    );
    canvas.drawRRect(seatRect, Paint()..color = chairCushionCol);
    canvas.drawRRect(seatRect, chairStroke..strokeWidth = 1.15);

    // 椅柱与五爪底座
    final legPaint = Paint()
      ..color = chairFrameCol
      ..strokeWidth = 1.65
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(w * 0.25, h * 0.725), Offset(w * 0.25, h * 0.875), legPaint);
    canvas.drawLine(Offset(w * 0.14, h * 0.915), Offset(w * 0.25, h * 0.865), legPaint);
    canvas.drawLine(Offset(w * 0.36, h * 0.915), Offset(w * 0.25, h * 0.865), legPaint);

    // 3) 仅当配置了 AI 员工时，绘制坐在办公椅上操作电脑的小机器人
    if (occupied) {
      final robotBodyCol = isDark ? const Color(0xFF334155) : const Color(0xFF475569);
      final robotOutline = isDark ? const Color(0xFFCBD5E1) : const Color(0xFF1E293B);

      // 机器人身体（坐姿靠在椅子上）
      final torso = RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.18, h * 0.45 + bob * 0.4, w * 0.17, h * 0.195),
        const Radius.circular(4),
      );
      canvas.drawRRect(torso, Paint()..color = robotBodyCol);
      canvas.drawRRect(
        torso,
        Paint()
          ..color = robotOutline.withValues(alpha: 0.78)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0,
      );

      // 伸向桌前键盘的小手臂（工作中轻微打字起伏）
      canvas.drawLine(
        Offset(w * 0.33, h * 0.52 + bob * 0.4),
        Offset(w * 0.48, h * 0.57 + typing * 0.6),
        Paint()
          ..color = robotOutline.withValues(alpha: 0.85)
          ..strokeWidth = 2.0
          ..strokeCap = StrokeCap.round,
      );

      // 机器人头部（朝向右侧电脑屏幕）
      final headRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.165, h * 0.21 + bob, w * 0.22, h * 0.22),
        const Radius.circular(5),
      );
      canvas.drawRRect(headRect, Paint()..color = isDark ? const Color(0xFF1E293B) : const Color(0xFF334155));
      canvas.drawRRect(
        headRect,
        Paint()
          ..color = statusColor.withValues(alpha: 0.92)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );

      // 天线与顶部信号光珠
      final antTop = Offset(w * 0.275, h * 0.115 + bob);
      canvas.drawLine(
        Offset(w * 0.275, h * 0.21 + bob),
        antTop,
        Paint()
          ..color = statusColor.withValues(alpha: 0.9)
          ..strokeWidth = 1.25
          ..strokeCap = StrokeCap.round,
      );
      if (working) {
        canvas.drawCircle(
          antTop,
          3.2,
          Paint()..color = statusColor.withValues(alpha: 0.32 + 0.25 * math.sin(tau).abs()),
        );
      }
      canvas.drawCircle(antTop, 1.8, Paint()..color = statusColor);

      // 面罩 + 朝向屏幕的亮眼
      final visor = RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.23, h * 0.265 + bob, w * 0.135, h * 0.10),
        const Radius.circular(2.5),
      );
      canvas.drawRRect(visor, Paint()..color = const Color(0xFF06101F));
      canvas.drawCircle(Offset(w * 0.315, h * 0.315 + bob), 1.65, Paint()..color = statusColor);
    }

    // 4) 右侧电脑桌（桌面 + 桌腿 + 键盘 + 电脑显示器）
    // 桌腿
    final deskLegPaint = Paint()
      ..color = deskLegCol
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(w * 0.49, h * 0.65), Offset(w * 0.49, h * 0.92), deskLegPaint);
    canvas.drawLine(Offset(w * 0.91, h * 0.65), Offset(w * 0.91, h * 0.92), deskLegPaint);

    // 桌面横板
    final tabletop = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.44, h * 0.60, w * 0.52, h * 0.065),
      const Radius.circular(2.2),
    );
    canvas.drawRRect(tabletop, Paint()..color = deskTopCol);

    // 桌面小键盘
    canvas.drawLine(
      Offset(w * 0.48, h * 0.585),
      Offset(w * 0.62, h * 0.585),
      Paint()
        ..color = occupied ? (isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569)) : deskLegCol
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round,
    );

    // 显示器支架与底座
    final standPaint = Paint()
      ..color = deskTopCol
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(w * 0.77, h * 0.51), Offset(w * 0.77, h * 0.595), standPaint);
    canvas.drawLine(Offset(w * 0.69, h * 0.595), Offset(w * 0.85, h * 0.595), standPaint);

    // 显示器外框
    final monOuter = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.60, h * 0.21, w * 0.34, h * 0.30),
      const Radius.circular(3.5),
    );
    final monScreen = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.635, h * 0.245, w * 0.27, h * 0.23),
      const Radius.circular(2.0),
    );
    canvas.drawRRect(
      monOuter,
      Paint()..color = occupied ? (isDark ? const Color(0xFF334155) : const Color(0xFF475569)) : const Color(0xFF1E293B),
    );
    canvas.drawRRect(
      monOuter,
      Paint()
        ..color = occupied ? statusColor.withValues(alpha: 0.65) : (isDark ? const Color(0xFF334155) : const Color(0xFF94A3B8))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );

    // 显示器屏幕内容（有人入座亮屏；空工位息屏暗灰）
    if (occupied) {
      canvas.drawRRect(monScreen, Paint()..color = statusColor.withValues(alpha: isDark ? 0.24 : 0.18));
      final barPaint = Paint()
        ..color = statusColor.withValues(alpha: working ? 0.95 : 0.72)
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round;
      final animBar1 = working ? (0.09 + 0.08 * math.sin(tau).abs()) : 0.14;
      final animBar2 = working ? (0.14 + 0.07 * math.cos(tau).abs()) : 0.18;
      canvas.drawLine(
        Offset(w * 0.665, h * 0.305),
        Offset(w * (0.665 + animBar1), h * 0.305),
        barPaint,
      );
      canvas.drawLine(
        Offset(w * 0.665, h * 0.365),
        Offset(w * (0.665 + animBar2), h * 0.365),
        barPaint,
      );
      canvas.drawLine(
        Offset(w * 0.665, h * 0.425),
        Offset(w * 0.79, h * 0.425),
        barPaint..color = statusColor.withValues(alpha: 0.58),
      );
    } else {
      canvas.drawRRect(monScreen, Paint()..color = isDark ? const Color(0xFF0A1120) : const Color(0xFFCBD5E1));
    }
  }

  @override
  bool shouldRepaint(covariant _AiWorkstationDeskPainter oldDelegate) =>
      oldDelegate.occupied != occupied ||
      oldDelegate.working != working ||
      oldDelegate.statusColor != statusColor ||
      oldDelegate.isDark != isDark ||
      oldDelegate.phase != phase;
}

/// 投资研究与策略工坊共用的双行等高办公工位卡：
/// - 左侧：电脑桌 + 办公椅工位图示（有 AI 员工时小机器人坐在椅子上操作电脑，空工位时椅子空着且息屏）
/// - 右侧第 1 行：工位角色名称（完整展示不挤占）
/// - 右侧第 2 行：模型名称 + 5 态连通状态标签
/// - 颜色区分：有 AI 员工入座的工位呈更饱满的带状态光晕底色与亮边；空工位呈内敛沉静的暗色/灰底
class AiStationCard extends StatelessWidget {
  final StudioPalette p;
  final String roleName;
  final String assignedModel;
  final bool isPinging;
  final String status; // 'passed' | 'failed' | 'untested' | 'unassigned'
  final int latencyMs;
  final String message;
  final VoidCallback? onConfigurePersona;
  final bool hasCustomPersona;
  final Key? configButtonKey;

  const AiStationCard({
    super.key,
    required this.p,
    required this.roleName,
    required this.assignedModel,
    required this.isPinging,
    required this.status,
    this.latencyMs = 0,
    this.message = '',
    this.onConfigurePersona,
    this.hasCustomPersona = false,
    this.configButtonKey,
  });

  @override
  Widget build(BuildContext context) {
    final assigned = assignedModel.trim().isNotEmpty;
    final dotCol = !assigned
        ? p.textMuted
        : (isPinging
            ? p.brandAccent
            : (status == 'passed'
                ? p.emerald
                : (status == 'failed' ? p.coral : p.amber)));
    final borderCol = !assigned
        ? (p.isDark ? const Color(0xFF1F2B40) : const Color(0xFFCBD5E1))
        : (isPinging
            ? p.cyanLine
            : (status == 'passed'
                ? p.emeraldLine
                : (status == 'failed' ? p.coralLine : p.amberLine)));

    // 明显但克制的视觉色差：空工位偏深沉静默，有 AI 员工入座的工位带温和科技光晕底色
    final Color occupiedTopTint = isPinging
        ? const Color(0x2838BDF8)
        : (status == 'passed'
            ? const Color(0x2810B981)
            : (status == 'failed' ? const Color(0x28F43F5E) : const Color(0x24F59E0B)));
    final Color vacantBg = p.isDark ? const Color(0xFF0A111F) : const Color(0xFFF1F5F9);
    final Color occupiedBase = p.isDark ? const Color(0xFF12203A) : p.surface;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      constraints: const BoxConstraints(minHeight: 70),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      decoration: BoxDecoration(
        gradient: assigned
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.alphaBlend(occupiedTopTint, occupiedBase),
                  occupiedBase,
                ],
              )
            : null,
        color: assigned ? null : vacantBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: borderCol,
          width: assigned ? 1.25 : 1.0,
        ),
        boxShadow: assigned && p.isDark
            ? [
                BoxShadow(
                  color: dotCol.withValues(alpha: 0.14),
                  blurRadius: 12,
                  offset: const Offset(0, 3),
                ),
              ]
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          AiWorkstationDeskIcon(
            occupied: assigned,
            working: assigned && (status == 'passed' || isPinging),
            statusColor: dotCol,
            isDark: p.isDark,
            width: 46,
            height: 44,
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Flexible(
                      child: Text(
                        roleName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.8,
                          fontWeight: FontWeight.w800,
                          color: assigned ? p.textPrimary : p.textSecondary,
                          height: 1.22,
                        ),
                      ),
                    ),
                    if (onConfigurePersona != null) ...[
                      const SizedBox(width: 6),
                      StationPersonaGearButton(
                        key: configButtonKey,
                        p: p,
                        hasCustomPersona: hasCustomPersona,
                        onTap: onConfigurePersona!,
                        size: 22,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (assigned) ...[
                      Flexible(
                        child: Text(
                          assignedModel.trim(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.4,
                            fontWeight: FontWeight.w700,
                            color: p.brandAccent,
                            height: 1.15,
                          ),
                        ),
                      ),
                      const SizedBox(width: 5),
                    ],
                    AiStationStatusBadge(
                      p: p,
                      assigned: assigned,
                      isPinging: isPinging,
                      status: status,
                      latencyMs: latencyMs,
                      message: message,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 当主按钮前置静默快测发现工位为空或 AI 员工连通失败时的极简提示小窗：
/// - 主按钮：「去配置 AI 员工」（直跳第 2 幕，改完一键返回原页面）
/// - 次按钮：「仅用本机数据先跑」（免死胡同） + 「取消」
Future<String?> showAiPreflightBlockedDialog(
  BuildContext context,
  StudioPalette p,
  StudioStore s, {
  required AiPreflightResult result,
  required String fallbackLabel,
}) {
  final title = result.allEmpty ? '还没有安排 AI 员工' : 'AI 员工连通测试未通过';
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const Key('ai_preflight_blocked_dialog'),
      backgroundColor: p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: result.allEmpty ? p.amberLine : p.coralLine, width: 1.25),
      ),
      title: Row(
        children: [
          Icon(
            result.allEmpty ? Icons.smart_toy_outlined : Icons.wifi_off_rounded,
            size: 20,
            color: result.allEmpty ? p.amber : p.coral,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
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
            for (final issue in result.issues)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                decoration: BoxDecoration(
                  color: p.elevated,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: result.allEmpty ? p.amberLine : p.coralLine),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        StudioDot(color: result.allEmpty ? p.amber : p.coral, size: 6.5),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            issue.modelName == '未安排'
                                ? '${issue.role} · 未安排'
                                : '${issue.role}（${issue.modelName}）',
                            style: TextStyle(
                              fontSize: 12.6,
                              fontWeight: FontWeight.w800,
                              color: p.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      issue.reason,
                      style: TextStyle(fontSize: 11.8, color: p.textSecondary, height: 1.4),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('ai_preflight_cancel_btn'),
          onPressed: () => Navigator.pop(ctx, 'cancel'),
          child: const Text('取消'),
        ),
        OutlinedButton(
          key: const Key('ai_preflight_fallback_local_btn'),
          onPressed: () => Navigator.pop(ctx, 'fallback_local'),
          child: Text(fallbackLabel),
        ),
        FilledButton(
          key: const Key('ai_preflight_config_ai_btn'),
          onPressed: () => Navigator.pop(ctx, 'config_ai'),
          child: const Text('去配置 AI 员工'),
        ),
      ],
    ),
  );
}
