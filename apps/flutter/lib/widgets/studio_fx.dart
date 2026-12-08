import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../api.dart';
import '../theme/studio_theme.dart';
import 'studio_charts.dart';

/// 1. 增强型翡翠绿/状态呼吸闪烁指示灯。
class PulsingBeacon extends StatefulWidget {
  final Color color;
  final double size;
  final bool active;

  const PulsingBeacon({super.key, required this.color, this.size = 8, this.active = true});

  @override
  State<PulsingBeacon> createState() => _PulsingBeaconState();
}

class _PulsingBeaconState extends State<PulsingBeacon> with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1350));
    if (widget.active) _c.repeat();
  }

  @override
  void didUpdateWidget(covariant PulsingBeacon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !_c.isAnimating) {
      _c.repeat();
    } else if (!widget.active && _c.isAnimating) {
      _c.stop();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) {
      return StudioDot(color: widget.color, size: widget.size);
    }
    return SizedBox(
      width: widget.size * 2.1,
      height: widget.size * 2.1,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final v = _c.value;
          final haloSize = widget.size * (1.0 + v * 1.15);
          final haloAlpha = (1.0 - v).clamp(0.0, 1.0) * 0.72;
          return Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: haloSize,
                height: haloSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: widget.color.withValues(alpha: haloAlpha), width: 1.5),
                ),
              ),
              Container(
                width: widget.size,
                height: widget.size,
                decoration: BoxDecoration(
                  color: widget.color,
                  shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: widget.color.withValues(alpha: 0.75), blurRadius: 8)],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 2. 动态流光水平连线（用于总控台 6 节点拓扑、交易执行 5 节点总线、AI 研究室闸门流）。
class FlowingBeamSegment extends StatefulWidget {
  final Color color;
  final Color trackColor;
  final double width;
  final double height;
  final double speedMultiplier;

  const FlowingBeamSegment({
    super.key,
    required this.color,
    required this.trackColor,
    this.width = 24,
    this.height = 18,
    this.speedMultiplier = 1.0,
  });

  @override
  State<FlowingBeamSegment> createState() => _FlowingBeamSegmentState();
}

class _FlowingBeamSegmentState extends State<FlowingBeamSegment> with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: (1100 / widget.speedMultiplier.clamp(0.3, 4.0)).round()),
    )..repeat();
  }

  @override
  void didUpdateWidget(covariant FlowingBeamSegment oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.speedMultiplier != widget.speedMultiplier) {
      _c.duration = Duration(milliseconds: (1100 / widget.speedMultiplier.clamp(0.3, 4.0)).round());
      if (_c.isAnimating) _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) => CustomPaint(
          painter: _BeamPainter(phase: _c.value, color: widget.color, trackColor: widget.trackColor),
        ),
      ),
    );
  }
}

class _BeamPainter extends CustomPainter {
  final double phase;
  final Color color;
  final Color trackColor;
  _BeamPainter({required this.phase, required this.color, required this.trackColor});

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    canvas.drawLine(
      Offset(0, cy),
      Offset(size.width, cy),
      Paint()
        ..color = trackColor
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );
    final x = phase * size.width;
    final p1 = Offset((x - 10).clamp(0.0, size.width), cy);
    final p2 = Offset(x.clamp(0.0, size.width), cy);
    canvas.drawLine(
      p1,
      p2,
      Paint()
        ..color = color
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(p2, 2.6, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _BeamPainter old) => old.phase != phase || old.color != color;
}

/// 3. 风控中心弯曲贝塞尔流光线（3 进 1 或 1 出 1，支持金色/翡翠绿流动光珠）。
class CurvedArbitrationWires extends StatefulWidget {
  final bool converging; // true = 3->1, false = 1->1
  final Color trackColor;
  final Color topColor;
  final Color bottomColor;
  final double height;

  const CurvedArbitrationWires({
    super.key,
    required this.converging,
    required this.trackColor,
    required this.topColor,
    required this.bottomColor,
    this.height = 152,
  });

  @override
  State<CurvedArbitrationWires> createState() => _CurvedArbitrationWiresState();
}

class _CurvedArbitrationWiresState extends State<CurvedArbitrationWires> with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.height,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) => CustomPaint(
          painter: _CurvedWirePainter(
            phase: _c.value,
            converging: widget.converging,
            trackColor: widget.trackColor,
            topColor: widget.topColor,
            bottomColor: widget.bottomColor,
          ),
        ),
      ),
    );
  }
}

class _CurvedWirePainter extends CustomPainter {
  final double phase;
  final bool converging;
  final Color trackColor;
  final Color topColor;
  final Color bottomColor;

  _CurvedWirePainter({
    required this.phase,
    required this.converging,
    required this.trackColor,
    required this.topColor,
    required this.bottomColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paths = <(Path, Color, double)>[];
    if (converging) {
      final cy = size.height * 0.5;
      final ys = [size.height * 0.17, cy, size.height * 0.83];
      final ends = [cy - 8, cy, cy + 8];
      final cols = [topColor, topColor, bottomColor];
      for (int i = 0; i < 3; i++) {
        final p = Path()
          ..moveTo(0, ys[i])
          ..cubicTo(size.width * 0.52, ys[i], size.width * 0.48, ends[i], size.width, ends[i]);
        paths.add((p, cols[i], (phase + i * 0.27) % 1.0));
      }
    } else {
      final cy = size.height * 0.5;
      final p = Path()
        ..moveTo(0, cy)
        ..lineTo(size.width, cy);
      paths.add((p, bottomColor, phase));
    }

    for (final item in paths) {
      final path = item.$1;
      final col = item.$2;
      final ph = item.$3;
      canvas.drawPath(
        path,
        Paint()
          ..color = trackColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2,
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = col.withValues(alpha: 0.32)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6,
      );
      final metrics = path.computeMetrics().toList();
      if (metrics.isNotEmpty) {
        final m = metrics.first;
        for (int k = 0; k < 2; k++) {
          final t = (ph + k * 0.5) % 1.0;
          final pos = m.getTangentForOffset(m.length * t)?.position;
          if (pos != null) {
            canvas.drawCircle(pos, 5.2, Paint()..color = col.withValues(alpha: 0.28));
            canvas.drawCircle(pos, 2.5, Paint()..color = col);
          }
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CurvedWirePainter old) => old.phase != phase || old.trackColor != trackColor;
}

/// 4. 带斜向扫光（Sheen）与按压反馈的高燃主控按钮（用于策略资产库 46px 启动按钮与风控中心调整档位主按钮）。
class SheenHeroButton extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final List<Color> gradientColors;
  final Color borderColor;
  final Color shadowColor;
  final double height;
  final EdgeInsetsGeometry padding;
  final bool enabled;
  final bool showSheen;

  const SheenHeroButton({
    super.key,
    required this.child,
    required this.onTap,
    required this.gradientColors,
    required this.borderColor,
    required this.shadowColor,
    this.height = 46,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
    this.enabled = true,
    this.showSheen = true,
  });

  @override
  State<SheenHeroButton> createState() => _SheenHeroButtonState();
}

class _SheenHeroButtonState extends State<SheenHeroButton> with SingleTickerProviderStateMixin {
  late final AnimationController _sheenCtrl;
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    _sheenCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 2800));
    if (widget.showSheen && widget.enabled) _sheenCtrl.repeat();
  }

  @override
  void didUpdateWidget(covariant SheenHeroButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.showSheen && widget.enabled && !_sheenCtrl.isAnimating) {
      _sheenCtrl.repeat();
    } else if ((!widget.showSheen || !widget.enabled) && _sheenCtrl.isAnimating) {
      _sheenCtrl.stop();
    }
  }

  @override
  void dispose() {
    _sheenCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: widget.enabled ? (_) => setState(() => _pressed = true) : null,
      onTapUp: widget.enabled
          ? (_) {
              setState(() => _pressed = false);
              widget.onTap?.call();
            }
          : null,
      onTapCancel: () => setState(() => _pressed = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 90),
        height: widget.height,
        transform: Matrix4.translationValues(0, _pressed ? 2.0 : 0.0, 0),
        decoration: BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: widget.gradientColors),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: widget.borderColor, width: 1.25),
          boxShadow: [
            BoxShadow(
              color: widget.shadowColor,
              blurRadius: _pressed ? 6 : 18,
              offset: Offset(0, _pressed ? 1 : 5),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (widget.showSheen && widget.enabled)
                AnimatedBuilder(
                  animation: _sheenCtrl,
                  builder: (context, _) {
                    final x = -1.4 + _sheenCtrl.value * 2.8;
                    return Align(
                      alignment: Alignment(x, 0),
                      child: Transform.rotate(
                        angle: 0.35,
                        child: Container(
                          width: 48,
                          height: widget.height * 2,
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              colors: [Colors.transparent, Color(0x55FFFFFF), Colors.transparent],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              Padding(padding: widget.padding, child: widget.child),
            ],
          ),
        ),
      ),
    );
  }
}

/// 5. 数据枢纽右侧“带有数据灌入动感”的双雕塑落盘舱（扫光灌注 + 入口喷嘴波纹 + 漂浮微粒 + 波动频谱）。
class AnimatedInfusionPod extends StatefulWidget {
  final StudioPalette p;
  final String title;
  final String kind;
  final String badgeText;
  final String badgeTone;
  final String bigNum;
  final String bigUnit;
  final String rightMeta;
  final String footLeft;
  final String footRight;
  final Color accent;
  final Color softBg;
  final Color border;
  final bool showSpectrum; // true = AI 摘要切片频谱波；false = 黄金库写入进度条

  const AnimatedInfusionPod({
    super.key,
    required this.p,
    required this.title,
    required this.kind,
    required this.badgeText,
    required this.badgeTone,
    required this.bigNum,
    required this.bigUnit,
    required this.rightMeta,
    required this.footLeft,
    required this.footRight,
    required this.accent,
    required this.softBg,
    required this.border,
    required this.showSpectrum,
    this.hubState = 'idle',
  });

  final String hubState; // 'idle' 静默 | 'running' 运行 | 'fault' 故障

  @override
  State<AnimatedInfusionPod> createState() => _AnimatedInfusionPodState();
}

class _AnimatedInfusionPodState extends State<AnimatedInfusionPod> with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2200));
    if (widget.hubState == 'running') {
      _c.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant AnimatedInfusionPod oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.hubState == 'running' && !_c.isAnimating) {
      _c.repeat();
    } else if (widget.hubState != 'running' && _c.isAnimating) {
      _c.stop();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    return ClipRRect(
      borderRadius: BorderRadius.circular(13),
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [widget.softBg, p.surface],
          ),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: widget.border, width: 1.2),
        ),
        child: Stack(
          children: [
            // 仅真实数据传输（running）时呈现灌入扫光、入口脉冲波纹与漂浮微粒；静默与故障态完全静止
            if (widget.hubState == 'running')
              Positioned.fill(
                child: AnimatedBuilder(
                  animation: _c,
                  builder: (context, _) => CustomPaint(
                    painter: _InfusionPainter(phase: _c.value, accent: widget.accent, isDark: p.isDark),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(13, 11, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Container(
                              width: 24,
                              height: 24,
                              decoration: BoxDecoration(
                                color: widget.accent.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(7),
                                border: Border.all(color: widget.border),
                              ),
                              child: Icon(
                                widget.showSpectrum ? Icons.memory_rounded : Icons.storage_rounded,
                                size: 13.5,
                                color: widget.accent,
                              ),
                            ),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                  Text(widget.kind, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10, color: p.textMuted)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 4),
                      MiniTag.tone(p, widget.badgeText, widget.badgeTone),
                    ],
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: RichText(
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              text: TextSpan(
                                children: [
                                  TextSpan(
                                    text: widget.bigNum,
                                    style: TextStyle(
                                      fontFamily: 'NotoSansSC',
                                      fontSize: 19,
                                      fontWeight: FontWeight.w800,
                                      color: widget.accent,
                                      fontFeatures: const [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                  const TextSpan(text: ' '),
                                  TextSpan(
                                    text: widget.bigUnit,
                                    style: TextStyle(fontFamily: 'NotoSansSC', fontSize: 10.4, color: p.textSecondary),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          if (widget.showSpectrum)
                            widget.hubState == 'running'
                                ? AnimatedBuilder(
                                    animation: _c,
                                    builder: (context, _) => Row(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      children: List.generate(5, (i) {
                                        final h = 6.0 + 11.0 * (0.5 + 0.5 * math.sin((_c.value * 2 * math.pi) + i * 1.1));
                                        return Container(
                                          width: 3.2,
                                          height: h,
                                          margin: const EdgeInsets.only(left: 2.2),
                                          decoration: BoxDecoration(color: widget.accent, borderRadius: BorderRadius.circular(2)),
                                        );
                                      }),
                                    ),
                                  )
                                : Row(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: List.generate(5, (i) {
                                      final h = widget.hubState == 'fault' ? 4.0 : 6.5;
                                      return Container(
                                        width: 3.2,
                                        height: h,
                                        margin: const EdgeInsets.only(left: 2.2),
                                        decoration: BoxDecoration(
                                          color: widget.accent.withValues(alpha: widget.hubState == 'fault' ? 0.55 : 0.45),
                                          borderRadius: BorderRadius.circular(2),
                                        ),
                                      );
                                    }),
                                  )
                          else
                            Text(widget.rightMeta, style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w700, color: widget.accent)),
                        ],
                      ),
                      if (!widget.showSpectrum) ...[
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(99),
                          child: SizedBox(
                            height: 5,
                            child: widget.hubState == 'running'
                                ? AnimatedBuilder(
                                    animation: _c,
                                    builder: (context, _) => LinearProgressIndicator(
                                      value: 0.72 + 0.08 * math.sin(_c.value * 2 * math.pi),
                                      backgroundColor: p.borderSubtle,
                                      color: widget.accent,
                                    ),
                                  )
                                : LinearProgressIndicator(
                                    value: 0.78,
                                    backgroundColor: p.borderSubtle,
                                    color: widget.accent,
                                  ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.only(top: 6),
                    decoration: BoxDecoration(border: Border(top: BorderSide(color: p.borderSubtle))),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(child: Text(widget.footLeft, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.4, color: p.textMuted))),
                        const SizedBox(width: 4),
                        Flexible(child: Text(widget.footRight, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right, style: TextStyle(fontSize: 10.6, fontWeight: FontWeight.w700, color: p.textPrimary))),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InfusionPainter extends CustomPainter {
  final double phase;
  final Color accent;
  final bool isDark;
  _InfusionPainter({required this.phase, required this.accent, required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    // 1. 左侧喷嘴入口扩散波纹
    final nozzle = Offset(0, size.height * 0.5);
    for (int k = 0; k < 2; k++) {
      final t = (phase + k * 0.5) % 1.0;
      canvas.drawCircle(
        nozzle,
        8 + t * 52,
        Paint()
          ..color = accent.withValues(alpha: (1 - t) * (isDark ? 0.22 : 0.16))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
    }
    // 2. 横向液态灌入光扫
    final sweepX = -40 + phase * (size.width + 80);
    canvas.drawRect(
      Rect.fromLTWH(sweepX - 36, 0, 72, size.height),
      Paint()
        ..shader = LinearGradient(
          colors: [Colors.transparent, accent.withValues(alpha: isDark ? 0.10 : 0.08), Colors.transparent],
        ).createShader(Rect.fromLTWH(sweepX - 36, 0, 72, size.height)),
    );
    // 3. 3 颗漂浮微粒从左喷嘴向右飘入
    for (int i = 0; i < 3; i++) {
      final t = (phase + i * 0.33) % 1.0;
      final px = t * size.width * 0.78;
      final py = size.height * (0.34 + i * 0.16) + math.sin(t * 2 * math.pi + i) * 5;
      canvas.drawCircle(Offset(px, py), 2.1, Paint()..color = accent.withValues(alpha: (1 - t) * 0.65));
    }
  }

  @override
  bool shouldRepaint(covariant _InfusionPainter old) => old.phase != phase || old.accent != accent;
}

/// 6. 5:7 全息实体典藏策略卡容器（SSS 彩虹流光边框 + 鼠标 3D 立体倾角 ±5.5° + 闲置扫光 + 鼠标跟随虹彩箔/微粒星尘/高光光斑，浅色主题保持深色典藏卡面！）。
class HoloStrategyCardFrame extends StatefulWidget {
  final bool isSss;
  final bool isS;
  final bool isArch;
  final bool isCrown;
  final bool selected;
  final VoidCallback onTap;
  final Widget child;

  const HoloStrategyCardFrame({
    super.key,
    required this.isSss,
    required this.isS,
    required this.isArch,
    this.isCrown = false,
    required this.selected,
    required this.onTap,
    required this.child,
  });

  @override
  State<HoloStrategyCardFrame> createState() => _HoloStrategyCardFrameState();
}

class _HoloStrategyCardFrameState extends State<HoloStrategyCardFrame> with SingleTickerProviderStateMixin {
  late final AnimationController _holoCtrl;
  bool _hovering = false;
  Offset _mouseNorm = const Offset(0.5, 0.5); // 0..1

  @override
  void initState() {
    super.initState();
    _holoCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 5200));
    if (widget.isSss) _holoCtrl.repeat();
  }

  @override
  void didUpdateWidget(covariant HoloStrategyCardFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isSss && !_holoCtrl.isAnimating) {
      _holoCtrl.repeat();
    } else if (!widget.isSss && _holoCtrl.isAnimating) {
      _holoCtrl.stop();
    }
  }

  @override
  void dispose() {
    _holoCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth.clamp(1.0, 2000.0);
        final h = constraints.maxHeight.clamp(1.0, 2000.0);
        // 仅在悬停 SSS 卡时做轻量 ±5.5° 立体倾角（不缩放防发虚），离开瞬间复原 Matrix4.identity() 保绝对锐利
        final tiltX = (widget.isSss && _hovering) ? (0.5 - _mouseNorm.dy) * 0.19 : 0.0;
        final tiltY = (widget.isSss && _hovering) ? (_mouseNorm.dx - 0.5) * 0.19 : 0.0;
        final matrix = Matrix4.identity();
        if (widget.isSss && _hovering) {
          matrix
            ..setEntry(3, 2, 0.0012)
            ..rotateX(tiltX)
            ..rotateY(tiltY);
        }

        return MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovering = true),
          onExit: (_) => setState(() {
            _hovering = false;
            _mouseNorm = const Offset(0.5, 0.5);
          }),
          onHover: (ev) {
            if (!widget.isSss) return;
            setState(() {
              _mouseNorm = Offset(
                (ev.localPosition.dx / w).clamp(0.0, 1.0),
                (ev.localPosition.dy / h).clamp(0.0, 1.0),
              );
            });
          },
          child: GestureDetector(
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: Duration(milliseconds: _hovering ? 55 : 220),
              curve: Curves.easeOutCubic,
              transformAlignment: Alignment.center,
              transform: matrix,
              child: AnimatedBuilder(
                animation: _holoCtrl,
                builder: (context, _) {
                  final phase = _holoCtrl.value;
                  final crownActive = widget.isCrown && widget.isSss;
                  // 彩虹流光边框外壳（SSS 专属；王冠 SSS 升级为紫金双辉星环边框）
                  final borderPadding = crownActive
                      ? (widget.selected ? 2.8 : 2.3)
                      : (widget.isSss ? (widget.selected ? 2.2 : 1.7) : (widget.selected ? 1.8 : 1.2));
                  final borderDecoration = widget.isSss
                      ? BoxDecoration(
                          borderRadius: BorderRadius.circular(15),
                          gradient: SweepGradient(
                            transform: GradientRotation(phase * 2 * math.pi),
                            colors: crownActive
                                ? const [
                                    Color(0xFFFEF08A),
                                    Color(0xFFA855F7),
                                    Color(0xFFFACC15),
                                    Color(0xFF38BDF8),
                                    Color(0xFFD946EF),
                                    Color(0xFFFEF08A),
                                  ]
                                : const [
                                    Color(0xFFFEF08A),
                                    Color(0xFFEAB308),
                                    Color(0xFF38BDF8),
                                    Color(0xFFF59E0B),
                                    Color(0xFFC084FC),
                                    Color(0xFFFEF08A),
                                  ],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: crownActive
                                  ? Color(_hovering ? 0x99A855F7 : 0x70A855F7)
                                  : Color(_hovering ? 0x7AEAB308 : 0x52EAB308),
                              blurRadius: crownActive ? (_hovering ? 30 : 22) : (_hovering ? 26 : 16),
                              offset: const Offset(0, 8),
                            ),
                            if (crownActive)
                              const BoxShadow(color: Color(0x66FACC15), blurRadius: 16, offset: Offset(0, -2)),
                            const BoxShadow(color: Color(0x66070D19), blurRadius: 18, offset: Offset(0, 10)),
                          ],
                        )
                      : BoxDecoration(
                          borderRadius: BorderRadius.circular(15),
                          color: widget.selected
                              ? const Color(0xFF60A5FA)
                              : (widget.isS ? const Color(0x6610B981) : const Color(0x338AB4F8)),
                          boxShadow: const [BoxShadow(color: Color(0x45070D19), blurRadius: 14, offset: Offset(0, 8))],
                        );

                  return Container(
                    padding: EdgeInsets.all(borderPadding),
                    decoration: borderDecoration,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(13.5),
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: widget.isSss
                              ? const LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [StrategyCardTheme.sssBgTop, StrategyCardTheme.sssBgMid, StrategyCardTheme.sssBgBot],
                                )
                              : widget.isS
                                  ? const LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: [StrategyCardTheme.sBgTop, StrategyCardTheme.sBgBot],
                                    )
                                  : null,
                          color: widget.isSss || widget.isS ? null : (widget.isArch ? StrategyCardTheme.archBg : StrategyCardTheme.aBg),
                        ),
                        child: Stack(
                          children: [
                            // SSS 光学折射层（底层：绝不遮糊文字！）
                            if (widget.isSss)
                              Positioned.fill(
                                child: IgnorePointer(
                                  child: CustomPaint(
                                    painter: _SssHoloOverlayPainter(
                                      phase: phase,
                                      hovering: _hovering,
                                      mouseNorm: _mouseNorm,
                                    ),
                                  ),
                                ),
                              ),
                            Padding(padding: const EdgeInsets.all(12), child: widget.child),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SssHoloOverlayPainter extends CustomPainter {
  final double phase;
  final bool hovering;
  final Offset mouseNorm;

  _SssHoloOverlayPainter({required this.phase, required this.hovering, required this.mouseNorm});

  @override
  void paint(Canvas canvas, Size size) {
    // 1. 角落金色 & 冰蓝环境微光
    canvas.drawCircle(
      Offset(size.width * 0.84, size.height * 0.10),
      size.width * 0.55,
      Paint()
        ..shader = RadialGradient(
          colors: [const Color(0x38EAB308), Colors.transparent],
        ).createShader(Rect.fromCircle(center: Offset(size.width * 0.84, size.height * 0.10), radius: size.width * 0.55)),
    );
    canvas.drawCircle(
      Offset(size.width * 0.14, size.height * 0.90),
      size.width * 0.45,
      Paint()
        ..shader = RadialGradient(
          colors: [const Color(0x2438BDF8), Colors.transparent],
        ).createShader(Rect.fromCircle(center: Offset(size.width * 0.14, size.height * 0.90), radius: size.width * 0.45)),
    );

    if (!hovering) {
      // 2. 闲置自动斜向金属流光（sssIdleSweep）
      final sx = -size.width * 0.6 + phase * size.width * 2.2;
      canvas.save();
      canvas.translate(sx, 0);
      canvas.skew(-0.32, 0);
      canvas.drawRect(
        Rect.fromLTWH(0, 0, size.width * 0.42, size.height),
        Paint()
          ..shader = const LinearGradient(
            colors: [Colors.transparent, Color(0x22FEF08A), Color(0x2CFFFFFF), Color(0x16FEF08A), Colors.transparent],
          ).createShader(Rect.fromLTWH(0, 0, size.width * 0.42, size.height)),
      );
      canvas.restore();
    } else {
      final mx = mouseNorm.dx * size.width;
      final my = mouseNorm.dy * size.height;

      // 3. 鼠标跟随虹彩斜纹箔片（sss-holo-foil）
      final foilShift = (mouseNorm.dx + mouseNorm.dy) * 90.0;
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment(-1.0 + mouseNorm.dx * 0.8, -1.0),
            end: Alignment(1.0, 1.0 - mouseNorm.dy * 0.6),
            colors: const [
              Color(0x26FEF08A),
              Color(0x2238BDF8),
              Color(0x22C084FC),
              Color(0x2234D399),
              Color(0x26FEF08A),
            ],
            tileMode: TileMode.mirror,
          ).createShader(Rect.fromLTWH(-foilShift, 0, size.width + 180, size.height)),
      );

      // 4. 鼠标聚光星尘微粒（sss-micro-grain）
      final dotPaint = Paint();
      for (double gx = 12; gx < size.width; gx += 18) {
        for (double gy = 12; gy < size.height; gy += 18) {
          final dist = (Offset(gx, gy) - Offset(mx, my)).distance;
          if (dist < 110) {
            final alpha = (1.0 - dist / 110.0) * 0.72;
            dotPaint.color = const Color(0xFFFFFBE0).withValues(alpha: alpha);
            canvas.drawCircle(Offset(gx, gy), 1.0, dotPaint);
          }
        }
      }

      // 5. 鼠标径向柔白/淡金反光斑（sss-glare）
      canvas.drawCircle(
        Offset(mx, my),
        145,
        Paint()
          ..shader = RadialGradient(
            colors: const [Color(0x46FFFDF2), Color(0x20FEF08A), Color(0x0D38BDF8), Colors.transparent],
            stops: const [0.0, 0.34, 0.60, 1.0],
          ).createShader(Rect.fromCircle(center: Offset(mx, my), radius: 145)),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SssHoloOverlayPainter old) =>
      old.phase != phase || old.hovering != hovering || old.mouseNorm != mouseNorm;
}

/// 7. 吸睛三点霓虹呼吸思考闪烁动效（投研部思考状态 / AI 引擎推演共用）。
class ThinkingPulseDots extends StatefulWidget {
  final Color color;
  final double size;

  const ThinkingPulseDots({super.key, required this.color, this.size = 5.5});

  @override
  State<ThinkingPulseDots> createState() => _ThinkingPulseDotsState();
}

class _ThinkingPulseDotsState extends State<ThinkingPulseDots> with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1050))..repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(3, (i) {
            final t = (_c.value - i * 0.22) % 1.0;
            final wave = 0.5 + 0.5 * math.sin(t * 2 * math.pi);
            final scale = 0.72 + 0.48 * wave;
            final alpha = 0.35 + 0.65 * wave;
            return Container(
              width: widget.size,
              height: widget.size,
              margin: EdgeInsets.only(right: i == 2 ? 0 : 3.5),
              transformAlignment: Alignment.center,
              transform: Matrix4.diagonal3Values(scale, scale, 1.0),
              decoration: BoxDecoration(
                color: widget.color.withValues(alpha: alpha),
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: widget.color.withValues(alpha: alpha * 0.75),
                    blurRadius: 6,
                  ),
                ],
              ),
            );
          }),
        );
      },
    );
  }
}

/// 8. 具有期待感的多阶段流光进度条（用于投研部「采数辩论中…」与双卡融合「沙箱验真中…」，双主题拉齐）。
class AnticipationProgressBar extends StatefulWidget {
  final StudioPalette p;
  final List<String> stages;
  final Color accentStart;
  final Color accentEnd;
  final bool compact;

  const AnticipationProgressBar({
    super.key,
    required this.p,
    required this.stages,
    required this.accentStart,
    required this.accentEnd,
    this.compact = false,
  });

  @override
  State<AnticipationProgressBar> createState() => _AnticipationProgressBarState();
}

class _AnticipationProgressBarState extends State<AnticipationProgressBar> with SingleTickerProviderStateMixin {
  late final AnimationController _shimmerCtrl;
  late final DateTime _startedAt;

  @override
  void initState() {
    super.initState();
    _startedAt = DateTime.now();
    _shimmerCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();
  }

  @override
  void dispose() {
    _shimmerCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    return AnimatedBuilder(
      animation: _shimmerCtrl,
      builder: (context, _) {
        final elapsedMs = DateTime.now().difference(_startedAt).inMilliseconds;
        final elapsedSec = elapsedMs / 1000.0;
        // 渐近平滑推进至 93%，前期推进迅速营造期待感，后期缓步等待真引擎落笔
        final progress = (0.14 + 0.79 * (1.0 - math.exp(-elapsedSec / 6.5))).clamp(0.14, 0.93);
        final stageIdx = widget.stages.isEmpty
            ? 0
            : ((elapsedSec / 2.6).floor()).clamp(0, widget.stages.length - 1);
        final stageText = widget.stages.isEmpty ? '引擎高速推理中…' : widget.stages[stageIdx];
        final pctText = '${(progress * 100).round()}%';

        return Container(
          padding: EdgeInsets.symmetric(horizontal: widget.compact ? 10 : 12, vertical: widget.compact ? 5.5 : 8),
          decoration: BoxDecoration(
            color: p.input,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: widget.accentStart.withValues(alpha: p.isDark ? 0.48 : 0.42)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        ThinkingPulseDots(color: widget.accentStart, size: widget.compact ? 4.8 : 5.4),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            stageText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: widget.compact ? 10.6 : 11.4,
                              fontWeight: FontWeight.w700,
                              color: p.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '$pctText · ${elapsedSec.toStringAsFixed(1)}s',
                    style: TextStyle(
                      fontSize: widget.compact ? 10.2 : 10.8,
                      fontWeight: FontWeight.w800,
                      color: widget.accentStart,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              SizedBox(height: widget.compact ? 4.5 : 6),
              LayoutBuilder(
                builder: (context, c) {
                  final fillW = (c.maxWidth * progress).clamp(16.0, c.maxWidth);
                  final sheenX = -48.0 + _shimmerCtrl.value * (fillW + 96.0);
                  return Container(
                    height: widget.compact ? 5.5 : 7,
                    decoration: BoxDecoration(
                      color: p.isDark ? const Color(0xFF0C172B) : p.borderSubtle.withValues(alpha: 0.65),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: SizedBox(
                        width: fillW,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(99),
                                gradient: LinearGradient(colors: [widget.accentStart, widget.accentEnd]),
                                boxShadow: [
                                  BoxShadow(color: widget.accentEnd.withValues(alpha: 0.55), blurRadius: 8),
                                ],
                              ),
                            ),
                            Positioned(
                              left: sheenX,
                              top: 0,
                              bottom: 0,
                              width: 44,
                              child: Container(
                                decoration: const BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [Colors.transparent, Color(0x99FFFFFF), Colors.transparent],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 9. 抽卡游戏式丝滑 3D 翻牌生成新卡 + 自动入库光效组件（双卡融合 & 手搓卡牌共用）。
class GachaMintedCardReveal extends StatefulWidget {
  final JsonMap card;
  final String badgePrefix;
  final String ribbonText;

  const GachaMintedCardReveal({
    super.key,
    required this.card,
    this.badgePrefix = '融合',
    this.ribbonText = '✓ 已自动铸卡入库',
  });

  @override
  State<GachaMintedCardReveal> createState() => _GachaMintedCardRevealState();
}

class _GachaMintedCardRevealState extends State<GachaMintedCardReveal> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1150))..forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.card;
    final tier = '${c['tier'] ?? 'S'}';
    final isSss = tier == 'SSS';
    final isS = tier == 'S';
    final cagr = (c['cagr'] as num? ?? 0.0).toDouble();
    final sharpe = (c['oos_sharpe'] as num? ?? 0.0).toDouble();
    final dd = (c['max_dd'] as num? ?? 0.0).toDouble();
    final sparkRaw = (c['spark_points'] as List?)?.map((e) => (e as num).toDouble()).toList() ??
        const [1.0, 1.04, 1.09, 1.14, 1.20];
    final sparkCol = isSss
        ? const Color(0xFFFACC15)
        : (isS ? const Color(0xFF34D399) : const Color(0xFF60A5FA));

    return SizedBox(
      width: 196,
      height: 266,
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, _) {
          final v = _ctrl.value;
          final flipT = Curves.easeOutCubic.transform(((v - 0.06) / 0.56).clamp(0.0, 1.0));
          final scaleT = Curves.easeOutBack.transform(((v - 0.04) / 0.62).clamp(0.0, 1.0));
          final rotY = (1.0 - flipT) * (math.pi * 0.48);
          final scale = 0.72 + 0.28 * scaleT;
          final sheenT = ((v - 0.46) / 0.44).clamp(0.0, 1.0);
          final badgeFade = Curves.easeOut.transform(((v - 0.62) / 0.32).clamp(0.0, 1.0));

          final m = Matrix4.identity()
            ..setEntry(3, 2, 0.0016)
            ..rotateY(rotY);

          return Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _SharedGachaBurstPainter(progress: v, isSss: isSss),
                  ),
                ),
              ),
              Transform.scale(
                scale: scale,
                child: Transform(
                  alignment: Alignment.center,
                  transform: m,
                  child: Container(
                    width: 178,
                    height: 248,
                    padding: const EdgeInsets.all(2.2),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      gradient: SweepGradient(
                        transform: GradientRotation(v * math.pi * 1.5),
                        colors: isSss
                            ? const [
                                Color(0xFFFEF08A),
                                Color(0xFFA855F7),
                                Color(0xFFFACC15),
                                Color(0xFF38BDF8),
                                Color(0xFFFEF08A),
                              ]
                            : const [
                                Color(0xFF34D399),
                                Color(0xFF38BDF8),
                                Color(0xFFA855F7),
                                Color(0xFF34D399),
                              ],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: (isSss ? const Color(0xFFFACC15) : const Color(0xFF8B5CF6)).withValues(alpha: 0.45),
                          blurRadius: 22,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Stack(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: isSss
                                    ? const [StrategyCardTheme.sssBgTop, StrategyCardTheme.sssBgMid, StrategyCardTheme.sssBgBot]
                                    : const [StrategyCardTheme.sBgTop, Color(0xFF0E1729), StrategyCardTheme.sBgBot],
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                      decoration: BoxDecoration(
                                        gradient: isSss
                                            ? const LinearGradient(colors: [Color(0xFFFEF08A), Color(0xFFFACC15), Color(0xFFCA8A04)])
                                            : null,
                                        color: isSss ? null : const Color(0x2E10B981),
                                        borderRadius: BorderRadius.circular(99),
                                        border: isSss ? null : Border.all(color: const Color(0x6610B981)),
                                      ),
                                      child: Text(
                                        isSss ? '✦ SSS ${widget.badgePrefix}' : '$tier 级${widget.badgePrefix}',
                                        style: TextStyle(
                                          fontSize: 9.6,
                                          fontWeight: FontWeight.w900,
                                          color: isSss ? const Color(0xFF1A1102) : const Color(0xFF6EE7B7),
                                        ),
                                      ),
                                    ),
                                    const Text(
                                      'NEW ✦',
                                      style: TextStyle(fontSize: 9.4, fontWeight: FontWeight.w900, color: Color(0xFFFEF08A)),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 7),
                                Expanded(
                                  child: Container(
                                    padding: const EdgeInsets.fromLTRB(7, 6, 7, 5),
                                    decoration: BoxDecoration(
                                      color: StrategyCardTheme.artFrameDark,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: sparkCol.withValues(alpha: 0.4)),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.stretch,
                                      children: [
                                        Align(
                                          alignment: Alignment.centerRight,
                                          child: Text(
                                            '${cagr >= 0 ? '+' : ''}${cagr.toStringAsFixed(1)}%',
                                            style: TextStyle(
                                              fontSize: 11.4,
                                              fontWeight: FontWeight.w900,
                                              color: sparkCol,
                                              fontFeatures: const [FontFeature.tabularFigures()],
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Expanded(child: MiniSparkline(points: sparkRaw, color: sparkCol)),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 7),
                                Text(
                                  '${c['name'] ?? '新铸策略卡'}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: isSss ? StrategyCardTheme.sssTitle : StrategyCardTheme.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      '夏普 ${sharpe.toStringAsFixed(2)}',
                                      style: const TextStyle(fontSize: 9.8, color: StrategyCardTheme.textSecondary),
                                    ),
                                    Text(
                                      '回撤 ${dd.toStringAsFixed(1)}%',
                                      style: const TextStyle(fontSize: 9.8, fontWeight: FontWeight.w700, color: StrategyCardTheme.emeraldBright),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Opacity(
                                  opacity: badgeFade,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(vertical: 3.5),
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: const Color(0x2B10B981),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: const Color(0x6610B981)),
                                    ),
                                    child: Text(
                                      widget.ribbonText,
                                      style: const TextStyle(fontSize: 9.8, fontWeight: FontWeight.w800, color: Color(0xFF6EE7B7)),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (sheenT > 0.0 && sheenT < 1.0)
                            Positioned.fill(
                              child: IgnorePointer(
                                child: FractionalTranslation(
                                  translation: Offset(-1.2 + sheenT * 2.4, 0),
                                  child: Transform.rotate(
                                    angle: 0.34,
                                    child: Container(
                                      width: 56,
                                      decoration: const BoxDecoration(
                                        gradient: LinearGradient(
                                          colors: [Colors.transparent, Color(0x88FEF08A), Color(0xAAFFFFFF), Colors.transparent],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SharedGachaBurstPainter extends CustomPainter {
  final double progress;
  final bool isSss;

  _SharedGachaBurstPainter({required this.progress, required this.isSss});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final burstCol = isSss ? const Color(0xFFFACC15) : const Color(0xFFA855F7);
    final secCol = isSss ? const Color(0xFFC084FC) : const Color(0xFF34D399);

    if (progress < 0.72) {
      final t = (progress / 0.72).clamp(0.0, 1.0);
      final r = 24.0 + t * (size.width * 0.64);
      final alpha = (1.0 - t) * 0.65;
      canvas.drawCircle(
        center,
        r,
        Paint()
          ..color = burstCol.withValues(alpha: alpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.2 * (1.0 - t * 0.6),
      );
    }

    final auraAlpha = (0.36 * math.sin(progress.clamp(0.0, 1.0) * math.pi) + 0.14).clamp(0.0, 0.45);
    canvas.drawCircle(
      center,
      size.width * 0.62,
      Paint()
        ..shader = RadialGradient(
          colors: [burstCol.withValues(alpha: auraAlpha), secCol.withValues(alpha: auraAlpha * 0.45), Colors.transparent],
        ).createShader(Rect.fromCircle(center: center, radius: size.width * 0.62)),
    );

    for (int i = 0; i < 10; i++) {
      final angle = (i / 10.0) * math.pi * 2 + 0.25;
      final pT = ((progress - 0.12) / 0.88).clamp(0.0, 1.0);
      if (pT <= 0) continue;
      final dist = 54.0 + pT * (56.0 + (i % 3) * 14.0);
      final pos = Offset(center.dx + math.cos(angle) * dist, center.dy + math.sin(angle) * dist);
      final alpha = ((1.0 - pT) * 0.92).clamp(0.0, 1.0);
      canvas.drawCircle(
        pos,
        (i % 2 == 0 ? 2.6 : 1.8) * (1.0 - pT * 0.35),
        Paint()..color = (i % 2 == 0 ? const Color(0xFFFEF08A) : secCol).withValues(alpha: alpha),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SharedGachaBurstPainter old) => old.progress != progress || old.isSss != isSss;
}

/// 10. 交易执行与账本右下侧「实盘通道隔离拓扑与安全锁」动态卡片（点击弹出风险提示与持牌终端衔接说明）。
class LiveIsolationTopologyCard extends StatefulWidget {
  final StudioPalette p;
  final String riskGearName;
  final VoidCallback onTap;

  const LiveIsolationTopologyCard({
    super.key,
    required this.p,
    required this.riskGearName,
    required this.onTap,
  });

  @override
  State<LiveIsolationTopologyCard> createState() => _LiveIsolationTopologyCardState();
}

class _LiveIsolationTopologyCardState extends State<LiveIsolationTopologyCard> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  bool _hover = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600))..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(0.0, -0.05),
              radius: 0.95,
              colors: [
                p.amberSoft.withValues(alpha: p.isDark ? (_hover ? 0.55 : 0.38) : (_hover ? 0.72 : 0.52)),
                p.surface,
              ],
            ),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: _hover ? p.amber : p.amberLine,
              width: _hover ? 1.45 : 1.1,
            ),
            boxShadow: p.isDark
                ? (_hover ? [BoxShadow(color: p.amber.withValues(alpha: 0.16), blurRadius: 16, offset: const Offset(0, 4))] : null)
                : const [BoxShadow(color: Color(0x0E16181D), blurRadius: 12, offset: Offset(0, 3))],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 顶栏：实盘状态与安全锁标题 + 弹窗提示入口
              Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Wrap(
                    spacing: 7,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      PulsingBeacon(color: p.amber, size: 6.8),
                      Text(
                        '🛡 实盘状态与安全锁',
                        style: TextStyle(fontSize: 13.4, fontWeight: FontWeight.w800, color: p.textPrimary),
                      ),
                      MiniTag.tone(p, '🔒 实盘物理锁死 · 空气隔离', 'amber'),
                      MiniTag.tone(p, '风控：${widget.riskGearName}', 'green'),
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: _hover ? p.amberSoft : p.elevated,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: p.amberLine),
                    ),
                    child: Text(
                      '风险提示与持牌终端衔接 ›',
                      style: TextStyle(
                        fontSize: 11.2,
                        fontWeight: FontWeight.w700,
                        color: p.isDark ? const Color(0xFFFDE68A) : p.gold,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 11),

              // 中央三段式动态隔离拓扑（左本地信号流光 ──▶ 中央物理安全锁 ✕ 虚线断路 ──▶ 右正规持牌券商终端）
              SizedBox(
                height: 82,
                child: Row(
                  children: [
                    // 左节点：本地信号引擎（通电活跃）
                    Expanded(
                      flex: 31,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                        decoration: BoxDecoration(
                          color: p.elevated,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: p.emeraldLine),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                PulsingBeacon(color: p.emerald, size: 6),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    'Studio 本地信号引擎',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w800, color: p.textPrimary),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '风控仲裁 · 影子盘 OMS 畅通',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 10.2, color: p.emerald, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ),

                    // 中央隔离光缆 + 物理安全锁动画画布
                    Expanded(
                      flex: 38,
                      child: AnimatedBuilder(
                        animation: _ctrl,
                        builder: (context, _) => CustomPaint(
                          size: const Size(double.infinity, 82),
                          painter: _LiveIsolationTopologyPainter(
                            p: p,
                            phase: _ctrl.value,
                            hover: _hover,
                          ),
                        ),
                      ),
                    ),

                    // 右节点：持牌券商终端（物理断路待衔接）
                    Expanded(
                      flex: 31,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                        decoration: BoxDecoration(
                          color: p.input.withValues(alpha: 0.78),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: p.borderStrong),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                StudioDot(color: p.textMuted, size: 6),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    '正规持牌券商终端',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700, color: p.textSecondary),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '未直连 · QMT / Ptrade / App',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 10.2, color: p.textMuted),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 9),

              // 底栏三枚状态芯片
              Wrap(
                spacing: 7,
                runSpacing: 5,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      MiniTag.tone(p, '🔒 零券商密码托管', 'muted'),
                      MiniTag.tone(p, '🛡 RiskGuard 熔断阀焊死', 'muted'),
                    ],
                  ),
                  Text(
                    '点击查看：实盘风险提示与 3 种合规衔接方式 ↗',
                    style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w600, color: p.textSecondary),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LiveIsolationTopologyPainter extends CustomPainter {
  final StudioPalette p;
  final double phase;
  final bool hover;

  _LiveIsolationTopologyPainter({required this.p, required this.phase, required this.hover});

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height * 0.44;
    final cx = size.width * 0.50;
    final shieldR = 20.0;

    // 1. 左半段活跃玻璃光缆（Studio -> 物理安全锁左边缘）
    final leftEnd = cx - shieldR - 4;
    canvas.drawLine(
      Offset(0, cy),
      Offset(leftEnd, cy),
      Paint()
        ..color = p.emerald.withValues(alpha: p.isDark ? 0.25 : 0.22)
        ..strokeWidth = 5.5
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawLine(
      Offset(0, cy),
      Offset(leftEnd, cy),
      Paint()
        ..color = p.emerald.withValues(alpha: 0.72)
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );
    // 2 颗青绿光珠沿左缆向安全锁流动并在门前驻停衰减
    for (int k = 0; k < 2; k++) {
      final t = (phase + k * 0.5) % 1.0;
      final px = t * leftEnd;
      final fade = t > 0.80 ? (1.0 - (t - 0.80) / 0.20) : 1.0;
      canvas.drawCircle(
        Offset(px, cy),
        5.5,
        Paint()..color = p.cyan.withValues(alpha: 0.30 * fade),
      );
      canvas.drawCircle(
        Offset(px, cy),
        2.6,
        Paint()..color = p.emerald.withValues(alpha: 0.95 * fade),
      );
    }

    // 2. 右半段虚线物理断路（物理安全锁右边缘 -> 外部持牌券商终端）
    final rightStart = cx + shieldR + 4;
    final rightEnd = size.width;
    const dashLen = 5.5;
    const gapLen = 4.5;
    double x = rightStart;
    final dashPaint = Paint()
      ..color = p.amber.withValues(alpha: p.isDark ? 0.48 : 0.62)
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;
    while (x < rightEnd) {
      final nextX = math.min(x + dashLen, rightEnd);
      canvas.drawLine(Offset(x, cy), Offset(nextX, cy), dashPaint);
      x += dashLen + gapLen;
    }

    // 右半段中点断路「✕」隔离标记
    final cutX = (rightStart + rightEnd) * 0.52;
    canvas.drawCircle(
      Offset(cutX, cy),
      7.5,
      Paint()..color = p.coralSoft,
    );
    canvas.drawCircle(
      Offset(cutX, cy),
      7.5,
      Paint()
        ..color = p.coral.withValues(alpha: 0.72)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    final xPaint = Paint()
      ..color = p.coral
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(cutX - 3, cy - 3), Offset(cutX + 3, cy + 3), xPaint);
    canvas.drawLine(Offset(cutX + 3, cy - 3), Offset(cutX - 3, cy + 3), xPaint);

    // 3. 中央物理安全锁呼吸光环 + 琥珀金盾牌 + 锁芯图形
    final breath = 0.5 + 0.5 * math.sin(phase * 2 * math.pi);
    canvas.drawCircle(
      Offset(cx, cy),
      shieldR + 4 + breath * 5,
      Paint()
        ..color = p.amber.withValues(alpha: (hover ? 0.28 : 0.16) * (1.0 - breath * 0.45))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8,
    );
    canvas.drawCircle(
      Offset(cx, cy),
      shieldR,
      Paint()
        ..shader = RadialGradient(
          colors: p.isDark
              ? const [Color(0xFF3A2910), Color(0xFF1A140B)]
              : const [Color(0xFFFFF8E6), Color(0xFFF6E7C1)],
        ).createShader(Rect.fromCircle(center: Offset(cx, cy), radius: shieldR)),
    );
    canvas.drawCircle(
      Offset(cx, cy),
      shieldR,
      Paint()
        ..color = p.amber.withValues(alpha: hover ? 0.95 : 0.75)
        ..style = PaintingStyle.stroke
        ..strokeWidth = hover ? 1.8 : 1.4,
    );

    // 锁头弧形环 + 锁体
    final lockCol = p.isDark ? const Color(0xFFFDE047) : p.gold;
    final shackleRect = Rect.fromCenter(center: Offset(cx, cy - 4), width: 10, height: 10);
    canvas.drawArc(
      shackleRect,
      math.pi,
      math.pi,
      false,
      Paint()
        ..color = lockCol
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );
    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(cx, cy + 4), width: 14, height: 11),
      const Radius.circular(2.6),
    );
    canvas.drawRRect(bodyRect, Paint()..color = lockCol);
    canvas.drawCircle(Offset(cx, cy + 4), 1.8, Paint()..color = p.isDark ? const Color(0xFF1A140B) : Colors.white);

    // 底部极简中文注记
    final tp = TextPainter(
      text: TextSpan(
        text: '物理安全锁 · 空气隔离',
        style: TextStyle(
          fontFamily: 'NotoSansSC',
          fontSize: 9.6,
          fontWeight: FontWeight.w700,
          color: p.isDark ? const Color(0xFFFDE68A) : p.gold,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(cx - tp.width / 2, size.height - tp.height - 1));
  }

  @override
  bool shouldRepaint(covariant _LiveIsolationTopologyPainter old) =>
      old.phase != phase || old.hover != hover || old.p.isDark != p.isDark;
}
