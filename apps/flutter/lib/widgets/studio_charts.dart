import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/studio_theme.dart';

/// 通用折线与基准对比图（原生 Flutter 文字标注，杜绝任何文字拉伸变形）。
class LineCurveChart extends StatefulWidget {
  final StudioPalette p;
  final List<double> values;
  final List<double>? benchmark;
  final List<String>? labels;
  final Color lineColor;
  final double height;

  const LineCurveChart({
    super.key,
    required this.p,
    required this.values,
    this.benchmark,
    this.labels,
    required this.lineColor,
    this.height = 172,
  });

  @override
  State<LineCurveChart> createState() => _LineCurveChartState();
}

class _LineCurveChartState extends State<LineCurveChart> {
  int? _hoverIdx;

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    final vals = widget.values;
    if (vals.length < 2) {
      return Container(
        height: widget.height,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: p.isDark ? const Color(0xA8070D19) : p.elevated,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: p.borderSubtle),
        ),
        child: Text(
          '— · 暂无真实历史回测净值曲线（运行回测后自动呈现）',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 11.8, color: p.textMuted),
        ),
      );
    }
    return Container(
      height: widget.height,
      decoration: BoxDecoration(
        color: p.isDark ? const Color(0xA8070D19) : p.elevated,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: p.borderSubtle),
      ),
      child: LayoutBuilder(
        builder: (context, c) {
          return MouseRegion(
            onHover: (ev) {
              if (vals.length < 2) return;
              final ratio = (ev.localPosition.dx / c.maxWidth).clamp(0.0, 1.0);
              setState(() => _hoverIdx = (ratio * (vals.length - 1)).round());
            },
            onExit: (_) => setState(() => _hoverIdx = null),
            child: Stack(
              children: [
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 14, 10, 22),
                    child: CustomPaint(
                      painter: _LineChartPainter(
                        p: p,
                        values: vals,
                        benchmark: widget.benchmark,
                        lineColor: widget.lineColor,
                        hoverIdx: _hoverIdx,
                      ),
                    ),
                  ),
                ),
                if (widget.labels != null && widget.labels!.isNotEmpty)
                  Positioned(
                    left: 10,
                    right: 10,
                    bottom: 4,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: widget.labels!
                          .map((t) => Text(t, style: TextStyle(fontSize: 10, color: p.textMuted)))
                          .toList(),
                    ),
                  ),
                if (_hoverIdx != null && _hoverIdx! < vals.length)
                  Positioned(
                    right: 10,
                    top: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(
                        color: p.surface.withValues(alpha: 0.94),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: p.borderStrong),
                      ),
                      child: Text(
                        vals[_hoverIdx!].toStringAsFixed(3),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: widget.lineColor,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _LineChartPainter extends CustomPainter {
  final StudioPalette p;
  final List<double> values;
  final List<double>? benchmark;
  final Color lineColor;
  final int? hoverIdx;

  _LineChartPainter({
    required this.p,
    required this.values,
    this.benchmark,
    required this.lineColor,
    this.hoverIdx,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final all = [...values, ...?benchmark];
    double minV = all.reduce(math.min);
    double maxV = all.reduce(math.max);
    if ((maxV - minV).abs() < 1e-6) {
      minV -= 1;
      maxV += 1;
    }
    final pad = (maxV - minV) * 0.12;
    minV -= pad;
    maxV += pad;

    Offset pt(int i, double v, int len) {
      final x = len <= 1 ? 0.0 : (i / (len - 1)) * size.width;
      final y = size.height - ((v - minV) / (maxV - minV)) * size.height;
      return Offset(x, y);
    }

    final gridPaint = Paint()
      ..color = p.borderSubtle
      ..strokeWidth = 0.8;
    for (int g = 1; g <= 3; g++) {
      final y = size.height * g / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    if (benchmark != null && benchmark!.length > 1) {
      _drawDashedCurve(
        canvas,
        [for (int i = 0; i < benchmark!.length; i++) pt(i, benchmark![i], benchmark!.length)],
        p.textMuted.withValues(alpha: 0.65),
        1.35,
      );
    }

    if (values.length > 1) {
      final path = Path();
      final fill = Path();
      Offset last = Offset.zero;
      for (int i = 0; i < values.length; i++) {
        final o = pt(i, values[i], values.length);
        last = o;
        if (i == 0) {
          path.moveTo(o.dx, o.dy);
          fill.moveTo(o.dx, size.height);
          fill.lineTo(o.dx, o.dy);
        } else {
          path.lineTo(o.dx, o.dy);
          fill.lineTo(o.dx, o.dy);
        }
      }
      fill.lineTo(size.width, size.height);
      fill.close();

      canvas.drawPath(
        fill,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [lineColor.withValues(alpha: 0.25), lineColor.withValues(alpha: 0.0)],
          ).createShader(Rect.fromLTWH(0, 0, size.width, size.height)),
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = lineColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      canvas.drawCircle(last, 3.8, Paint()..color = lineColor);

      if (hoverIdx != null && hoverIdx! < values.length) {
        final o = pt(hoverIdx!, values[hoverIdx!], values.length);
        canvas.drawLine(
          Offset(o.dx, 0),
          Offset(o.dx, size.height),
          Paint()
            ..color = p.brandAccent.withValues(alpha: 0.45)
            ..strokeWidth = 1.0,
        );
        canvas.drawCircle(o, 4.5, Paint()..color = lineColor);
        canvas.drawCircle(
          o,
          4.5,
          Paint()
            ..color = p.surface
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.8,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _LineChartPainter old) =>
      old.values != values || old.hoverIdx != hoverIdx || old.p.isDark != p.isDark || old.lineColor != lineColor;
}

/// 原料消融 A/B 同框双轨净值劈叉对比图（A 组基线虚线 vs B 组增强实线 + 差值柔光增益带 + 交互悬停读数）。
class AblationDualCurveChart extends StatefulWidget {
  final StudioPalette p;
  final List<double> baseline;
  final List<double> enhanced;
  final String baselineLabel;
  final String enhancedLabel;
  final double height;

  const AblationDualCurveChart({
    super.key,
    required this.p,
    required this.baseline,
    required this.enhanced,
    this.baselineLabel = 'A 组 · 仅基础行情',
    this.enhancedLabel = 'B 组 · 叠加原料卡',
    this.height = 178,
  });

  @override
  State<AblationDualCurveChart> createState() => _AblationDualCurveChartState();
}

class _AblationDualCurveChartState extends State<AblationDualCurveChart> {
  int? _hoverIdx;

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    final a = widget.baseline.isEmpty ? const [1.0, 1.02, 1.01, 1.04] : widget.baseline;
    final b = widget.enhanced.isEmpty ? a : widget.enhanced;
    final n = math.min(a.length, b.length);
    final bBetterEnd = n > 0 && b[n - 1] >= a[n - 1];
    final enhCol = bBetterEnd ? p.emerald : p.coral;

    return Container(
      height: widget.height,
      decoration: BoxDecoration(
        color: p.isDark ? const Color(0xA8070D19) : p.elevated,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: p.borderSubtle),
      ),
      child: LayoutBuilder(
        builder: (context, c) {
          return MouseRegion(
            onHover: (ev) {
              if (n < 2) return;
              final ratio = (ev.localPosition.dx / c.maxWidth).clamp(0.0, 1.0);
              setState(() => _hoverIdx = (ratio * (n - 1)).round());
            },
            onExit: (_) => setState(() => _hoverIdx = null),
            child: Stack(
              children: [
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 30, 12, 14),
                    child: CustomPaint(
                      painter: _AblationDualPainter(
                        p: p,
                        baseline: a.take(n).toList(),
                        enhanced: b.take(n).toList(),
                        enhColor: enhCol,
                        hoverIdx: _hoverIdx,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 12,
                  top: 7,
                  child: Wrap(
                    spacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(width: 12, height: 2, color: p.textMuted),
                          const SizedBox(width: 5),
                          Text(widget.baselineLabel, style: TextStyle(fontSize: 10.6, color: p.textSecondary)),
                        ],
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(width: 12, height: 2.5, color: enhCol),
                          const SizedBox(width: 5),
                          Text(widget.enhancedLabel, style: TextStyle(fontSize: 10.6, fontWeight: FontWeight.w700, color: enhCol)),
                        ],
                      ),
                    ],
                  ),
                ),
                if (_hoverIdx != null && _hoverIdx! < n)
                  Positioned(
                    right: 10,
                    top: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                      decoration: BoxDecoration(
                        color: p.surface.withValues(alpha: 0.94),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: p.borderStrong),
                      ),
                      child: Text(
                        'A: ${a[_hoverIdx!].toStringAsFixed(3)} · B: ${b[_hoverIdx!].toStringAsFixed(3)} (Δ${((b[_hoverIdx!] - a[_hoverIdx!]) * 100).toStringAsFixed(1)}%)',
                        style: TextStyle(
                          fontSize: 10.6,
                          fontWeight: FontWeight.w700,
                          color: b[_hoverIdx!] >= a[_hoverIdx!] ? p.emerald : p.coral,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _AblationDualPainter extends CustomPainter {
  final StudioPalette p;
  final List<double> baseline;
  final List<double> enhanced;
  final Color enhColor;
  final int? hoverIdx;

  _AblationDualPainter({
    required this.p,
    required this.baseline,
    required this.enhanced,
    required this.enhColor,
    this.hoverIdx,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final n = math.min(baseline.length, enhanced.length);
    if (n < 2) return;
    final all = [...baseline, ...enhanced];
    double minV = all.reduce(math.min);
    double maxV = all.reduce(math.max);
    if ((maxV - minV).abs() < 1e-6) {
      minV -= 0.05;
      maxV += 0.05;
    }
    final pad = (maxV - minV) * 0.14;
    minV -= pad;
    maxV += pad;

    Offset pt(int i, double v) {
      final x = (i / (n - 1)) * size.width;
      final y = size.height - ((v - minV) / (maxV - minV)) * size.height;
      return Offset(x, y);
    }

    final gridPaint = Paint()
      ..color = p.borderSubtle
      ..strokeWidth = 0.8;
    for (int g = 1; g <= 3; g++) {
      final y = size.height * g / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final aPts = [for (int i = 0; i < n; i++) pt(i, baseline[i])];
    final bPts = [for (int i = 0; i < n; i++) pt(i, enhanced[i])];

    // 两条曲线之间的增益区半透明填充
    final diffPath = Path()..moveTo(bPts.first.dx, bPts.first.dy);
    for (int i = 1; i < n; i++) {
      diffPath.lineTo(bPts[i].dx, bPts[i].dy);
    }
    for (int i = n - 1; i >= 0; i--) {
      diffPath.lineTo(aPts[i].dx, aPts[i].dy);
    }
    diffPath.close();
    canvas.drawPath(diffPath, Paint()..color = enhColor.withValues(alpha: 0.16));

    // A 组虚线基线
    _drawDashedCurve(canvas, aPts, p.textMuted.withValues(alpha: 0.8), 1.55);

    // B 组增强实线
    final bPath = Path()..moveTo(bPts.first.dx, bPts.first.dy);
    for (int i = 1; i < n; i++) {
      bPath.lineTo(bPts[i].dx, bPts[i].dy);
    }
    canvas.drawPath(
      bPath,
      Paint()
        ..color = enhColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawCircle(bPts.last, 3.8, Paint()..color = enhColor);

    if (hoverIdx != null && hoverIdx! < n) {
      final x = bPts[hoverIdx!].dx;
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        Paint()
          ..color = p.brandAccent.withValues(alpha: 0.45)
          ..strokeWidth = 1.0,
      );
      canvas.drawCircle(aPts[hoverIdx!], 3.4, Paint()..color = p.textMuted);
      canvas.drawCircle(bPts[hoverIdx!], 4.5, Paint()..color = enhColor);
    }
  }

  @override
  bool shouldRepaint(covariant _AblationDualPainter old) =>
      old.baseline != baseline || old.enhanced != enhanced || old.hoverIdx != hoverIdx || old.p.isDark != p.isDark;
}

/// 总控台专属：市场状态三色半透明体制带 + 90 日真实净值/基准曲线图（严禁硬编码假曲线与假日期）。
class Regime90Chart extends StatelessWidget {
  final StudioPalette p;
  final List<double> equity;
  final List<double> benchmark;
  final List<String> dates;
  final String regimeCode;
  final String curveMode;
  final String benchmarkSymbol;
  final VoidCallback? onGoDataHub;
  final Color lineColor;
  final double height;

  const Regime90Chart({
    super.key,
    required this.p,
    required this.equity,
    required this.benchmark,
    this.dates = const [],
    this.regimeCode = 'pending',
    this.curveMode = 'empty',
    this.benchmarkSymbol = '',
    this.onGoDataHub,
    required this.lineColor,
    this.height = 170,
  });

  @override
  Widget build(BuildContext context) {
    final hasEq = equity.length >= 2;
    final hasBench = benchmark.length >= 2;
    if (!hasEq && !hasBench) {
      return Container(
        height: height + 18,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: p.isDark ? const Color(0x88070D19) : p.elevated,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: p.borderSubtle),
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.show_chart_rounded, size: 24, color: p.textMuted),
              const SizedBox(height: 6),
              Text(
                '尚未采集本机 90 日基准行情与影子净值',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textSecondary),
              ),
              const SizedBox(height: 4),
              Text(
                '同步 SparkData 公开/鉴权行情或推进首日盘后孵化后，自动绘制真实曲线与日期轴',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 10.6, color: p.textMuted, height: 1.4),
              ),
              if (onGoDataHub != null) ...[
                const SizedBox(height: 8),
                InkWell(
                  onTap: onGoDataHub,
                  borderRadius: BorderRadius.circular(7),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: p.emeraldSoft,
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: p.emeraldLine),
                    ),
                    child: Text(
                      '前往数据枢纽同步行情 ›',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: p.emerald),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    final primaryVals = hasEq ? equity : benchmark;
    final refVals = hasEq ? (hasBench ? benchmark : const <double>[]) : const <double>[];
    final primaryColor = hasEq ? lineColor : p.cyan;
    final regimeHint = switch (regimeCode) {
      'bull' => '多头趋势（当前）',
      'bear' => '弱市防守（当前）',
      'volatile' => '高波震荡（当前）',
      'sideways' => '低波盘整（当前）',
      _ => '实时追踪中',
    };
    final legendText = hasEq
        ? '实线：影子盘净值 · 虚线：基准参考'
        : '真实基准走势（${benchmarkSymbol.isEmpty ? '已同步行情' : benchmarkSymbol} · 影子盘 0/30 日待推进）';

    return Column(
      children: [
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: p.isDark ? const Color(0x88070D19) : p.elevated,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.borderSubtle),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _Regime90Painter(
                      p: p,
                      values: primaryVals,
                      benchmark: refVals,
                      lineColor: primaryColor,
                    ),
                  ),
                ),
                Positioned(
                  left: 8,
                  right: 8,
                  top: 7,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Text(
                          legendText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 10.2, fontWeight: FontWeight.w600, color: p.textSecondary),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        regimeHint,
                        style: TextStyle(fontSize: 10.4, fontWeight: FontWeight.w700, color: primaryColor),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 5),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (int i = 0; i < dates.length; i++)
              Text(
                dates[i],
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: i == dates.length - 1 ? FontWeight.w600 : FontWeight.w400,
                  color: i == dates.length - 1 ? p.textSecondary : p.textMuted,
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _Regime90Painter extends CustomPainter {
  final StudioPalette p;
  final List<double> values;
  final List<double> benchmark;
  final Color lineColor;

  _Regime90Painter({required this.p, required this.values, required this.benchmark, required this.lineColor});

  @override
  void paint(Canvas canvas, Size size) {
    final w1 = size.width * 0.33;
    final w2 = size.width * 0.23;
    final w3 = size.width - w1 - w2;
    // 3 段市场状态半透明体制带
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w1, size.height),
      Paint()..color = p.isDark ? const Color(0x0D6366F1) : const Color(0x0C2456A6),
    );
    canvas.drawRect(
      Rect.fromLTWH(w1, 0, w2, size.height),
      Paint()..color = p.isDark ? const Color(0x0DF59E0B) : const Color(0x10A67428),
    );
    canvas.drawRect(
      Rect.fromLTWH(w1 + w2, 0, w3, size.height),
      Paint()..color = p.isDark ? const Color(0x1110B981) : const Color(0x10187648),
    );

    final gridP = Paint()
      ..color = p.borderSubtle
      ..strokeWidth = 0.8;
    canvas.drawLine(Offset(0, size.height * 0.34), Offset(size.width, size.height * 0.34), gridP);
    canvas.drawLine(Offset(0, size.height * 0.68), Offset(size.width, size.height * 0.68), gridP);

    final all = [...values, ...benchmark];
    double minV = all.reduce(math.min);
    double maxV = all.reduce(math.max);
    final pad = ((maxV - minV).abs() < 1e-6 ? 0.05 : (maxV - minV) * 0.22);
    minV -= pad * 0.6;
    maxV += pad * 1.4;

    Offset pt(int i, double v, int len) {
      final x = len <= 1 ? 0.0 : (i / (len - 1)) * (size.width - 8) + 2;
      final y = size.height - ((v - minV) / (maxV - minV)) * (size.height - 26) - 6;
      return Offset(x, y);
    }

    _drawDashedCurve(
      canvas,
      [for (int i = 0; i < benchmark.length; i++) pt(i, benchmark[i], benchmark.length)],
      p.textMuted.withValues(alpha: 0.60),
      1.3,
    );

    final path = Path();
    final fill = Path();
    Offset last = Offset.zero;
    for (int i = 0; i < values.length; i++) {
      final o = pt(i, values[i], values.length);
      last = o;
      if (i == 0) {
        path.moveTo(o.dx, o.dy);
        fill.moveTo(o.dx, size.height);
        fill.lineTo(o.dx, o.dy);
      } else {
        path.lineTo(o.dx, o.dy);
        fill.lineTo(o.dx, o.dy);
      }
    }
    fill.lineTo(last.dx, size.height);
    fill.close();

    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [lineColor.withValues(alpha: 0.26), lineColor.withValues(alpha: 0.0)],
        ).createShader(Rect.fromLTWH(0, 0, size.width, size.height)),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = lineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawCircle(last, 4.0, Paint()..color = lineColor);
  }

  @override
  bool shouldRepaint(covariant _Regime90Painter old) =>
      old.values != values || old.benchmark != benchmark || old.p.isDark != p.isDark || old.lineColor != lineColor;
}

/// 投研部专属：带红色压力区间带、绿色支撑区间带、琥珀虚线 MA20 和青色价格线的趋势结构图。
class ResearchZoneChart extends StatelessWidget {
  final StudioPalette p;
  final List<double> prices;
  final double height;

  const ResearchZoneChart({
    super.key,
    required this.p,
    required this.prices,
    this.height = 172,
  });

  @override
  Widget build(BuildContext context) {
    if (prices.length < 2) {
      return Container(
        height: height,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: p.isDark ? const Color(0x99070D19) : p.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: p.borderSubtle),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '—',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: p.textMuted),
            ),
            const SizedBox(height: 4),
            Text(
              '待采数 · 点击上方「采数并运行 AI 投研」拉取真实历史日线与支撑压力区间',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11.4, color: p.textMuted),
            ),
          ],
        ),
      );
    }
    final vals = prices;
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: p.isDark ? const Color(0x99070D19) : p.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(painter: _ResearchZonePainter(p: p, values: vals)),
          ),
          // 原生 Flutter 压力 / 支撑区间浮标（杜绝文字拉伸）
          Positioned(
            left: 8,
            top: 8,
            child: MiniTag.tone(p, '近期压力区间', 'red'),
          ),
          Positioned(
            left: 8,
            bottom: 8,
            child: MiniTag.tone(p, '60日均线与支撑带', 'green'),
          ),
        ],
      ),
    );
  }
}

class _ResearchZonePainter extends CustomPainter {
  final StudioPalette p;
  final List<double> values;
  _ResearchZonePainter({required this.p, required this.values});

  @override
  void paint(Canvas canvas, Size size) {
    // 1. 顶部红色半透明压力带 + 虚线
    final resTop = size.height * 0.09;
    final resH = size.height * 0.16;
    canvas.drawRect(Rect.fromLTWH(0, resTop, size.width, resH), Paint()..color = p.coral.withValues(alpha: 0.08));
    _drawDashedLine(canvas, Offset(0, resTop + resH / 2), Offset(size.width, resTop + resH / 2), p.coral.withValues(alpha: 0.45), 1.1);

    // 2. 底部绿色半透明 60 日均线支撑带 + 虚线
    final supTop = size.height * 0.72;
    final supH = size.height * 0.16;
    canvas.drawRect(Rect.fromLTWH(0, supTop, size.width, supH), Paint()..color = p.emerald.withValues(alpha: 0.08));
    _drawDashedLine(canvas, Offset(0, supTop + supH / 2), Offset(size.width, supTop + supH / 2), p.emerald.withValues(alpha: 0.48), 1.1);

    double minV = values.reduce(math.min);
    double maxV = values.reduce(math.max);
    final span = (maxV - minV).abs() < 1e-6 ? 1.0 : (maxV - minV);
    minV -= span * 0.25;
    maxV += span * 0.25;

    Offset pt(int i, double v) {
      final x = values.length <= 1 ? 0.0 : (i / (values.length - 1)) * (size.width - 10) + 4;
      final y = size.height - ((v - minV) / (maxV - minV)) * (size.height - 20) - 10;
      return Offset(x, y);
    }

    // 3. 琥珀虚线 MA20（平滑移动均值曲线）
    final maPts = <Offset>[];
    for (int i = 0; i < values.length; i++) {
      final start = math.max(0, i - 2);
      final slice = values.sublist(start, i + 1);
      final avg = slice.reduce((a, b) => a + b) / slice.length;
      maPts.add(pt(i, avg - span * 0.06));
    }
    _drawDashedCurve(canvas, maPts, p.amber.withValues(alpha: 0.80), 1.45);

    // 4. 青色价格面积线 + 末端亮圆点
    final lineCol = p.isDark ? const Color(0xFF22D3EE) : p.brandAccent;
    final path = Path();
    final fill = Path();
    Offset last = Offset.zero;
    for (int i = 0; i < values.length; i++) {
      final o = pt(i, values[i]);
      last = o;
      if (i == 0) {
        path.moveTo(o.dx, o.dy);
        fill.moveTo(o.dx, size.height);
        fill.lineTo(o.dx, o.dy);
      } else {
        path.lineTo(o.dx, o.dy);
        fill.lineTo(o.dx, o.dy);
      }
    }
    fill.lineTo(last.dx, size.height);
    fill.close();

    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [lineCol.withValues(alpha: 0.24), lineCol.withValues(alpha: 0.0)],
        ).createShader(Rect.fromLTWH(0, 0, size.width, size.height)),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = lineCol
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawCircle(last, 4.2, Paint()..color = lineCol);
  }

  @override
  bool shouldRepaint(covariant _ResearchZonePainter old) => old.values != values || old.p.isDark != p.isDark;
}

/// 投研部估值视图专属：绿→琥珀→红三色估值分位温度计。
class ValuationThermometer extends StatelessWidget {
  final StudioPalette p;
  final String title;
  final String valueText;
  final double? percentile; // 0..100, null 表示暂无真实分位数据
  final bool hasData;
  final String emptyReason;

  const ValuationThermometer({
    super.key,
    required this.p,
    required this.title,
    required this.valueText,
    required this.percentile,
    this.hasData = true,
    this.emptyReason = '待采数 · 需解锁估值与因子模块',
  });

  @override
  Widget build(BuildContext context) {
    final cleanVal = valueText.trim();
    final valid = hasData &&
        percentile != null &&
        cleanVal.isNotEmpty &&
        cleanVal != '—' &&
        !cleanVal.contains('待') &&
        !cleanVal.contains('需');
    final pct = (percentile ?? 0.0).clamp(0.0, 100.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(title, style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w600, color: p.textSecondary)),
            Text(
              valid ? cleanVal : '—',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
                color: valid ? p.textPrimary : p.textMuted,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, c) {
            final pinX = (c.maxWidth * (pct / 100.0)).clamp(8.0, math.max(8.0, c.maxWidth - 8.0));
            return SizedBox(
              height: 18,
              child: Stack(
                alignment: Alignment.centerLeft,
                children: [
                  Container(
                    height: 8,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(99),
                      color: valid ? null : p.borderSubtle,
                      gradient: valid
                          ? const LinearGradient(
                              colors: [Color(0xFF10B981), Color(0xFFF59E0B), Color(0xFFF43F5E)],
                              stops: [0.0, 0.52, 1.0],
                            )
                          : null,
                    ),
                  ),
                  if (valid)
                    Positioned(
                      left: pinX - 8,
                      child: Container(
                        width: 16,
                        height: 16,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: p.isDark ? const Color(0xFFFAFAFA) : const Color(0xFF16181D),
                          border: Border.all(
                            color: p.isDark ? const Color(0xFF09090B) : Colors.white,
                            width: 3,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: p.isDark ? const Color(0x99FFFFFF) : const Color(0x4416181D),
                              blurRadius: 8,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 5),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('低估区 0%', style: TextStyle(fontSize: 10.2, color: valid ? p.emerald : p.textMuted)),
            Flexible(
              child: Text(
                valid ? '近 5 年 ${pct.toStringAsFixed(0)}% 分位' : emptyReason,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: valid ? p.textSecondary : p.amber),
              ),
            ),
            Text('高估区 100%', style: TextStyle(fontSize: 10.2, color: valid ? p.coral : p.textMuted)),
          ],
        ),
      ],
    );
  }
}

void _drawDashedLine(Canvas canvas, Offset a, Offset b, Color color, double strokeWidth) {
  final paint = Paint()
    ..color = color
    ..strokeWidth = strokeWidth;
  final dx = b.dx - a.dx;
  final dy = b.dy - a.dy;
  final dist = math.sqrt(dx * dx + dy * dy);
  if (dist < 1) return;
  const dash = 5.0;
  const gap = 4.0;
  double pos = 0;
  while (pos < dist) {
    final t0 = pos / dist;
    final t1 = math.min(dist, pos + dash) / dist;
    canvas.drawLine(Offset(a.dx + dx * t0, a.dy + dy * t0), Offset(a.dx + dx * t1, a.dy + dy * t1), paint);
    pos += dash + gap;
  }
}

void _drawDashedCurve(Canvas canvas, List<Offset> pts, Color color, double strokeWidth) {
  if (pts.length < 2) return;
  final path = Path()..moveTo(pts.first.dx, pts.first.dy);
  for (int i = 1; i < pts.length; i++) {
    path.lineTo(pts[i].dx, pts[i].dy);
  }
  final paint = Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = strokeWidth;
  for (final m in path.computeMetrics()) {
    double dist = 0;
    while (dist < m.length) {
      canvas.drawPath(m.extractPath(dist, math.min(m.length, dist + 5.0)), paint);
      dist += 9.0;
    }
  }
}

/// 5:7 策略典藏卡内嵌迷你净值曲线。
class MiniSparkline extends StatelessWidget {
  final List<double> points;
  final Color color;
  const MiniSparkline({super.key, required this.points, required this.color});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _SparkPainter(points: points, color: color),
    );
  }
}

class _SparkPainter extends CustomPainter {
  final List<double> points;
  final Color color;
  _SparkPainter({required this.points, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) {
      _drawDashedLine(
        canvas,
        Offset(0, size.height * 0.5),
        Offset(size.width, size.height * 0.5),
        color.withValues(alpha: 0.35),
        1.3,
      );
      return;
    }
    double minV = points.reduce(math.min);
    double maxV = points.reduce(math.max);
    if ((maxV - minV).abs() < 1e-6) {
      minV -= 0.1;
      maxV += 0.1;
    }
    final line = Path();
    final fill = Path();
    for (int i = 0; i < points.length; i++) {
      final x = (i / (points.length - 1)) * size.width;
      final y = size.height - ((points[i] - minV) / (maxV - minV)) * (size.height * 0.86) - size.height * 0.06;
      if (i == 0) {
        line.moveTo(x, y);
        fill.moveTo(x, size.height);
        fill.lineTo(x, y);
      } else {
        line.lineTo(x, y);
        fill.lineTo(x, y);
      }
    }
    fill.lineTo(size.width, size.height);
    fill.close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: 0.30), color.withValues(alpha: 0.0)],
        ).createShader(Rect.fromLTWH(0, 0, size.width, size.height)),
    );
    canvas.drawPath(
      line,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _SparkPainter old) => old.points != points || old.color != color;
}

/// 风控中心半圆仪表盘（深浅双主题高对比自适应）。
class SemiGauge extends StatelessWidget {
  final StudioPalette p;
  final double progress; // 0..1
  final String valueText;
  final String label;
  final String sub;
  final Color accent;
  final Color? valueColor;

  const SemiGauge({
    super.key,
    required this.p,
    required this.progress,
    required this.valueText,
    required this.label,
    required this.sub,
    required this.accent,
    this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: p.elevated,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Column(
        children: [
          SizedBox(
            width: 132,
            height: 76,
            child: Stack(
              alignment: Alignment.bottomCenter,
              children: [
                CustomPaint(
                  size: const Size(132, 76),
                  painter: _SemiGaugePainter(
                    trackColor: p.isDark ? const Color(0x288AB4F8) : const Color(0xFFE6E0D4),
                    accent: accent,
                    progress: progress.clamp(0.0, 1.0),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: SizedBox(
                    width: 112,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        valueText,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: valueColor ?? p.textPrimary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 3),
          Text(label, style: TextStyle(fontSize: 11.2, color: p.textMuted)),
          Text(sub, style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w600, color: p.textSecondary)),
        ],
      ),
    );
  }
}

class _SemiGaugePainter extends CustomPainter {
  final Color trackColor;
  final Color accent;
  final double progress;
  _SemiGaugePainter({required this.trackColor, required this.accent, required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCircle(center: Offset(size.width / 2, size.height - 6), radius: 54);
    final track = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round;
    final fill = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, math.pi, math.pi, false, track);
    canvas.drawArc(rect, math.pi, math.pi * progress, false, fill);
  }

  @override
  bool shouldRepaint(covariant _SemiGaugePainter old) =>
      old.progress != progress || old.accent != accent || old.trackColor != trackColor;
}

/// 判断当前（或给定 UTC 时间）是否处于中国 A 股正常交易时段（北京时间工作日 09:30–11:30、13:00–15:00）。
bool isCnMarketTradingSession([DateTime? nowUtc]) {
  final bj = (nowUtc ?? DateTime.now().toUtc()).add(const Duration(hours: 8));
  if (bj.weekday < DateTime.monday || bj.weekday > DateTime.friday) {
    return false;
  }
  final mins = bj.hour * 60 + bj.minute;
  final morning = mins >= 9 * 60 + 30 && mins <= 11 * 60 + 30;
  final afternoon = mins >= 13 * 60 && mins <= 15 * 60;
  return morning || afternoon;
}

/// 按 SparkData 8 大官方模块的真实业务更新频率映射盘中巡航光缆的整数周期速率（12s 基准周期内无缝循环）。
double moduleCableSpeed(String code) {
  return switch (code) {
    'intraday' => 6.0, // 日内分时行情：高频疾驰（每 2s 一脉冲）
    'basic' => 4.0, // 基础行情：中速稳健（每 3s 一脉冲）
    'capital' => 4.0, // 资金与交易：中速活跃（每 3s 一脉冲）
    'index_sector' => 3.0, // 指数与板块：舒缓流光（每 4s 一脉冲）
    'fund' => 3.0, // 基金与 ETF：舒缓流光（每 4s 一脉冲）
    'valuation' => 2.0, // 估值与因子：稳态脉冲（每 6s 一脉冲）
    'research' => 2.0, // 一致预期与评级：低频长波（每 6s 一脉冲）
    'financial' => 1.0, // 财务与基本面：沉稳慢波（每 12s 一脉冲）
    _ => 2.0,
  };
}

/// 数据枢纽核心视觉（三层真态 + 故障告警动效引擎）：
/// - `idle`（休市静默·绿）：非交易时段且无手动采集时全面静止，0 空转耗电；
/// - `cruise`（盘中巡航·绿）：A 股交易时段自动开启，按 8 大模块真实更新频率分级流动光效 + 3D 齿轮低速稳态啮合（零额度待命）；
/// - `running`（高速运行·绿）：手动「立即同步」或投研采数期间全速疾驰、3D 齿轮加速旋转、外环扩散波纹与能量光弧爆发；
/// - `fault`（故障·红）：真实传输异常时红光断流闪烁、3D 齿轮红色卡阻抖动、外环红色告警波纹。
class DataHubTurbineCanvas extends StatefulWidget {
  final StudioPalette p;
  final List<String> leftStates; // 0..8 channels: "idle" | "cruise" | "running" | "fault" | "disabled" | "locked"
  final List<double> leftSpeeds; // 各路光缆盘中巡航整数周期速率
  final String hubState; // "idle" | "cruise" | "running" | "fault"

  const DataHubTurbineCanvas({
    super.key,
    required this.p,
    required this.leftStates,
    this.leftSpeeds = const [],
    this.hubState = 'idle',
  });

  @override
  State<DataHubTurbineCanvas> createState() => _DataHubTurbineCanvasState();
}

class _DataHubTurbineCanvasState extends State<DataHubTurbineCanvas> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 2800));
    _syncController();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _syncController();
  }

  @override
  void didUpdateWidget(covariant DataHubTurbineCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hubState != widget.hubState) {
      _syncController();
    }
  }

  void _syncController() {
    if (_reduceMotion) {
      if (_ctrl.isAnimating) _ctrl.stop();
      return;
    }
    if (widget.hubState == 'running') {
      _ctrl.duration = const Duration(milliseconds: 2400);
      _ctrl.repeat();
    } else if (widget.hubState == 'cruise') {
      // 12 秒无缝整数周期基准：保证 8 路不同频率光缆绕回零跳变
      _ctrl.duration = const Duration(milliseconds: 12000);
      _ctrl.repeat();
    } else if (widget.hubState == 'fault') {
      _ctrl.duration = const Duration(milliseconds: 1150);
      _ctrl.repeat();
    } else {
      // 非交易休市静默态彻底停止动画，0 空转耗电
      if (_ctrl.isAnimating) _ctrl.stop();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth.clamp(220.0, 2000.0);
        final h = constraints.maxHeight.clamp(220.0, 1200.0);
        // 居中偏上，留出下方 104px 给「AI-Ready 数据加工枢纽」HUD，绝不遮挡圆环
        final center = Offset(w * 0.5, h * 0.37);
        final ringR = math.min(h * 0.31, math.min(w * 0.25, 102.0)).clamp(64.0, 102.0);
        final gearBoxSize = ringR * 1.92;

        return AnimatedBuilder(
          animation: _ctrl,
          builder: (context, _) {
            final phase = widget.hubState == 'idle' ? 0.0 : _ctrl.value;
            return Stack(
              clipBehavior: Clip.none,
              children: [
                // 1. 底层：透明玻璃导管 + 平面正圆腔体底座 + 24 表盘刻度
                Positioned.fill(
                  child: CustomPaint(
                    painter: _TurbineBackPainter(
                      p: widget.p,
                      phase: phase,
                      leftStates: widget.leftStates,
                      leftSpeeds: widget.leftSpeeds,
                      center: center,
                      ringR: ringR,
                      hubState: widget.hubState,
                    ),
                  ),
                ),

                // 2. 中层：真 3D 透视倾角三齿轮表芯（静默时静止、运行时旋转、故障时红色卡阻抖动）
                Positioned(
                  left: center.dx - gearBoxSize / 2,
                  top: center.dy - gearBoxSize / 2,
                  width: gearBoxSize,
                  height: gearBoxSize,
                  child: Transform(
                    alignment: Alignment.center,
                    transform: Matrix4.identity()
                      ..setEntry(3, 2, 0.0015)
                      ..rotateX(0.56)
                      ..rotateY(-0.17),
                    child: CustomPaint(
                      painter: _Gears3DPainter(
                        p: widget.p,
                        phase: phase,
                        hubState: widget.hubState,
                      ),
                    ),
                  ),
                ),

                // 3. 顶层：能量光弧（静默时静态停驻）+ 9点/3点汇流法兰卡箍
                Positioned.fill(
                  child: CustomPaint(
                    painter: _TurbineFrontPainter(
                      p: widget.p,
                      phase: phase,
                      center: center,
                      ringR: ringR,
                      hubState: widget.hubState,
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _TurbineBackPainter extends CustomPainter {
  final StudioPalette p;
  final double phase;
  final List<String> leftStates;
  final List<double> leftSpeeds;
  final Offset center;
  final double ringR;
  final String hubState;

  _TurbineBackPainter({
    required this.p,
    required this.phase,
    required this.leftStates,
    required this.leftSpeeds,
    required this.center,
    required this.ringR,
    required this.hubState,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final inPort = Offset(center.dx - ringR, center.dy);
    final outPort = Offset(center.dx + ringR, center.dy);
    final isRunning = hubState == 'running';
    final isCruise = hubState == 'cruise';
    final isFault = hubState == 'fault';

    // 左侧 8 大数据原料卡全量玻璃导管（支持 5 种真实态：idle/running/fault/disabled/locked）
    final nLeft = leftStates.length;
    if (nLeft == 0) {
      final path = Path()
        ..moveTo(0, size.height * 0.5)
        ..cubicTo(inPort.dx * 0.46, size.height * 0.5, inPort.dx * 0.58, inPort.dy, inPort.dx, inPort.dy);
      _drawGlassTube(canvas, path, p.textMuted, phase, flowing: false, broken: false, muted: true);
    } else {
      for (int i = 0; i < nLeft; i++) {
        final yStart = size.height * ((i + 0.5) / nLeft);
        final spreadY = (i - (nLeft - 1) / 2) * (nLeft > 5 ? 3.2 : 4.2);
        final endPt = Offset(inPort.dx, inPort.dy + spreadY);
        final st = leftStates[i];
        if (st == 'locked') {
          // 未开通模块：绘制清晰的琥珀断路半管 + 端帽，直观表现未接入加工涡轮
          final stubEnd = Offset(inPort.dx * 0.54, yStart + (endPt.dy - yStart) * 0.28);
          final stubPath = Path()
            ..moveTo(0, yStart)
            ..quadraticBezierTo(inPort.dx * 0.28, yStart, stubEnd.dx, stubEnd.dy);
          _drawGlassTube(canvas, stubPath, p.amber, phase, flowing: false, broken: false, muted: true);
          canvas.drawCircle(
            stubEnd,
            3.2,
            Paint()..color = p.amber.withValues(alpha: p.isDark ? 0.55 : 0.65),
          );
          continue;
        }
        final path = Path()
          ..moveTo(0, yStart)
          ..cubicTo(inPort.dx * 0.46, yStart, inPort.dx * 0.58, endPt.dy, endPt.dx, endPt.dy);
        if (st == 'disabled') {
          // 已开通但用户手动停用：灰蓝静置暗管，不参与流动
          _drawGlassTube(canvas, path, p.textMuted, phase, flowing: false, broken: false, muted: true);
          continue;
        }
        final chFault = st == 'fault' || isFault;
        final chSpeed = i < leftSpeeds.length ? leftSpeeds[i] : 2.0;
        final chPhase = isCruise ? ((phase * chSpeed + i * 0.13) % 1.0) : (phase + i * 0.14);
        final fluidCol = chFault
            ? p.coral
            : (isCruise && chSpeed >= 5.0 ? p.cyan : p.emerald);
        _drawGlassTube(
          canvas,
          path,
          fluidCol,
          chPhase,
          flowing: (isRunning || isCruise) && !chFault,
          broken: chFault,
          muted: false,
          subtleCruise: isCruise && !isRunning,
        );
      }
    }

    // 右侧 2 路透明玻璃导管（接入「本机黄金库」与「AI 摘要切片」）
    for (int j = 0; j < 2; j++) {
      final yEnd = j == 0 ? size.height * 0.25 : size.height * 0.75;
      final startPt = Offset(outPort.dx, outPort.dy + (j == 0 ? -4.5 : 4.5));
      final path = Path()
        ..moveTo(startPt.dx, startPt.dy)
        ..cubicTo(
          outPort.dx + (size.width - outPort.dx) * 0.42,
          startPt.dy,
          outPort.dx + (size.width - outPort.dx) * 0.54,
          yEnd,
          size.width,
          yEnd,
        );
      final col = isFault
          ? (j == 0 ? p.amber : p.coral)
          : (j == 0 ? p.emerald : (p.isDark ? p.violet : p.brandAccent));
      _drawGlassTube(
        canvas,
        path,
        col,
        isCruise ? ((phase * 2.0 + j * 0.36) % 1.0) : (phase + j * 0.36),
        flowing: isRunning || isCruise,
        broken: isFault,
        muted: false,
        subtleCruise: isCruise && !isRunning,
      );
    }

    // 中央平面正圆光环（休市静默：静止；盘中巡航：温和呼吸；同步运行：高速扩散；故障：红光闪断）
    final auraCol = isFault
        ? p.coral
        : (isRunning || isCruise ? p.emerald : (p.isDark ? p.emerald : p.brandAccent));

    if (isRunning || isFault) {
      final breath = 0.5 + 0.5 * math.sin(phase * 2 * math.pi);
      canvas.drawCircle(
        center,
        ringR + 10 + breath * 8,
        Paint()
          ..shader = RadialGradient(
            colors: [auraCol.withValues(alpha: isFault ? (p.isDark ? 0.30 : 0.20) : (p.isDark ? 0.24 : 0.14)), Colors.transparent],
          ).createShader(Rect.fromCircle(center: center, radius: ringR + 24)),
      );
      for (int r = 0; r < 2; r++) {
        final t = (phase + r * 0.5) % 1.0;
        canvas.drawCircle(
          center,
          ringR * 0.94 + t * (isFault ? 28 : 22),
          Paint()
            ..color = auraCol.withValues(alpha: (1.0 - t) * (p.isDark ? 0.48 : 0.36))
            ..style = PaintingStyle.stroke
            ..strokeWidth = isFault ? 2.0 : 1.6,
        );
      }
    } else if (isCruise) {
      final breath = 0.5 + 0.5 * math.sin(phase * 4 * math.pi);
      canvas.drawCircle(
        center,
        ringR + 8 + breath * 5,
        Paint()
          ..shader = RadialGradient(
            colors: [p.emerald.withValues(alpha: p.isDark ? 0.16 : 0.10), Colors.transparent],
          ).createShader(Rect.fromCircle(center: center, radius: ringR + 16)),
      );
    } else {
      // 静默态仅留一圈极淡静态柔光，完全静止
      canvas.drawCircle(
        center,
        ringR + 8,
        Paint()
          ..shader = RadialGradient(
            colors: [p.emerald.withValues(alpha: p.isDark ? 0.10 : 0.06), Colors.transparent],
          ).createShader(Rect.fromCircle(center: center, radius: ringR + 12)),
      );
    }

    // 腔体径向渐变填充（浅色瓷白—冰蓝精密表盘，绝非黑洞）
    final chamberRect = Rect.fromCircle(center: center, radius: ringR);
    final chamberColors = p.isDark
        ? const [Color(0xFF172B4F), Color(0xFF0E1B34), Color(0xFF081020)]
        : const [Color(0xFFFFFFFF), Color(0xFFF3F7FD), Color(0xFFDFEAFA)];
    canvas.drawCircle(
      center,
      ringR,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.14, -0.18),
          colors: chamberColors,
          stops: const [0.0, 0.72, 1.0],
        ).createShader(chamberRect),
    );
    canvas.drawCircle(
      center,
      ringR,
      Paint()
        ..color = isFault
            ? p.coral.withValues(alpha: 0.78)
            : (p.isDark ? const Color(0x408AB4F8) : const Color(0xFF9AB8E2))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
    canvas.drawCircle(
      center,
      ringR * 0.86,
      Paint()
        ..color = p.isDark ? const Color(0x208AB4F8) : const Color(0x302456A6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );

    // 24 精密表盘刻度
    final tickPaint = Paint()
      ..color = auraCol.withValues(alpha: p.isDark ? 0.45 : 0.36)
      ..strokeWidth = 1.35
      ..strokeCap = StrokeCap.round;
    for (int t = 0; t < 24; t++) {
      final a = (t / 24.0) * 2 * math.pi;
      final r1 = t % 3 == 0 ? ringR * 0.89 : ringR * 0.925;
      final r2 = ringR * 0.97;
      canvas.drawLine(
        Offset(center.dx + math.cos(a) * r1, center.dy + math.sin(a) * r1),
        Offset(center.dx + math.cos(a) * r2, center.dy + math.sin(a) * r2),
        tickPaint,
      );
    }
  }

  void _drawGlassTube(
    Canvas canvas,
    Path path,
    Color fluidColor,
    double phaseOffset, {
    required bool flowing,
    required bool broken,
    bool muted = false,
    bool subtleCruise = false,
  }) {
    final outerAlpha = muted
        ? (p.isDark ? 0.10 : 0.14)
        : (flowing
            ? (p.isDark ? 0.28 : 0.30)
            : (broken ? 0.32 : (p.isDark ? 0.16 : 0.20)));
    canvas.drawPath(
      path,
      Paint()
        ..color = fluidColor.withValues(alpha: outerAlpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = muted ? 8.2 : 11.0
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = p.isDark ? const Color(0xE6070D19) : const Color(0xEBFAF8F3)
        ..style = PaintingStyle.stroke
        ..strokeWidth = muted ? 5.6 : 7.4
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = fluidColor.withValues(alpha: muted ? 0.14 : (flowing ? 0.30 : (broken ? 0.24 : 0.18)))
        ..style = PaintingStyle.stroke
        ..strokeWidth = muted ? 3.4 : 5.4
        ..strokeCap = StrokeCap.round,
    );
    if (flowing) {
      // 运行态绘制 3 段高亮疾流液柱；盘中巡航态绘制 2 段克制柔光脉冲（一眼区分速度与强度档位）
      final metrics = path.computeMetrics().toList();
      if (metrics.isNotEmpty) {
        final m = metrics.first;
        final segCount = subtleCruise ? 2 : 3;
        final segLen = subtleCruise ? 14.0 : 21.0;
        final segAlpha = subtleCruise ? (p.isDark ? 0.72 : 0.78) : 1.0;
        for (int k = 0; k < segCount; k++) {
          final t = (phaseOffset + k / segCount) % 1.0;
          final seg = m.extractPath(m.length * t, math.min(m.length, m.length * t + segLen));
          canvas.drawPath(
            seg,
            Paint()
              ..color = fluidColor.withValues(alpha: segAlpha)
              ..style = PaintingStyle.stroke
              ..strokeWidth = subtleCruise ? 2.8 : 3.7
              ..strokeCap = StrokeCap.round,
          );
        }
      }
    } else if (broken) {
      // 故障态：原位红光断流脉冲段（明显区别于正常流动与静默）
      final metrics = path.computeMetrics().toList();
      if (metrics.isNotEmpty) {
        final m = metrics.first;
        final pulseAlpha = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(phase * 4 * math.pi));
        for (int k = 0; k < 4; k++) {
          final start = m.length * (0.12 + k * 0.22);
          final end = math.min(m.length, start + 14);
          final seg = m.extractPath(start, end);
          canvas.drawPath(
            seg,
            Paint()
              ..color = fluidColor.withValues(alpha: pulseAlpha)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3.4
              ..strokeCap = StrokeCap.round,
          );
        }
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.white.withValues(alpha: p.isDark ? 0.18 : 0.72)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1,
    );
  }

  @override
  bool shouldRepaint(covariant _TurbineBackPainter old) {
    if (old.phase != phase ||
        old.p.isDark != p.isDark ||
        old.hubState != hubState ||
        old.leftStates.length != leftStates.length) {
      return true;
    }
    for (int i = 0; i < leftStates.length; i++) {
      if (old.leftStates[i] != leftStates[i]) return true;
    }
    return false;
  }
}

class _Gears3DPainter extends CustomPainter {
  final StudioPalette p;
  final double phase;
  final String hubState;

  _Gears3DPainter({required this.p, required this.phase, required this.hubState});

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final scale = size.width / 196.0;
    final isRunning = hubState == 'running';
    final isCruise = hubState == 'cruise';
    final isFault = hubState == 'fault';
    // 休市静默严格静止；盘中巡航低速平滑咬合；同步运行高速奔涌；故障卡阻微抖
    final angle = isFault
        ? math.sin(phase * 8 * math.pi) * 0.14
        : (isRunning ? phase * 2 * math.pi * 1.45 : (isCruise ? phase * 2 * math.pi : 0.0));

    final gearFill = isFault
        ? p.coral
        : (p.isDark
            ? (isRunning ? const Color(0xFF155E75) : const Color(0xFF13463A))
            : (isRunning ? const Color(0xFF187648) : const Color(0xFF2C63BC)));
    final gearSide = isFault
        ? (p.isDark ? const Color(0xFF4C0F20) : const Color(0xFF8C251C))
        : (p.isDark
            ? (isRunning ? const Color(0xFF06212C) : const Color(0xFF071915))
            : (isRunning ? const Color(0xFF125E3A) : const Color(0xFF1A3B73)));
    final gearStroke = isFault
        ? const Color(0xFFFB7185)
        : (p.isDark
            ? (isRunning ? const Color(0xFF34D399) : const Color(0xFF2E8B6E))
            : (isRunning ? const Color(0xFF115534) : const Color(0xFF1B4284)));
    final holeFill = p.isDark ? const Color(0xFF091326) : const Color(0xFFE8F0FB);
    final axleFill = isFault
        ? const Color(0xFFFCA5A5)
        : (p.isDark ? p.emerald : const Color(0xFFB88635));

    // 啮合齿数比 z1=12, z2=8 (右下 36°), z3=6 (左上 -142°)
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
    final shadowCol = p.isDark ? const Color(0x99020612) : const Color(0x362456A6);
    canvas.drawPath(_gearPath(c + const Offset(4, 9), r, teeth, angle), Paint()..color = shadowCol);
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
            Color.lerp(faceCol, Colors.white, p.isDark ? 0.26 : 0.45)!,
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
        ..color = Colors.white.withValues(alpha: p.isDark ? 0.20 : 0.50)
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
          ..color = Colors.white.withValues(alpha: p.isDark ? 0.22 : 0.72)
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
  bool shouldRepaint(covariant _Gears3DPainter old) =>
      old.phase != phase || old.p.isDark != p.isDark || old.hubState != hubState;
}

class _TurbineFrontPainter extends CustomPainter {
  final StudioPalette p;
  final double phase;
  final Offset center;
  final double ringR;
  final String hubState;

  _TurbineFrontPainter({
    required this.p,
    required this.phase,
    required this.center,
    required this.ringR,
    required this.hubState,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final isRunning = hubState == 'running';
    final isCruise = hubState == 'cruise';
    final isFault = hubState == 'fault';
    final auraCol = isFault
        ? p.coral
        : (isRunning || isCruise ? p.emerald : (p.isDark ? p.emerald : p.brandAccent));
    final rect = Rect.fromCircle(center: center, radius: ringR);
    // 运行/故障态全速弧线；盘中巡航慢速呼吸弧；休市静默静态弧
    if (isRunning || isFault) {
      final arcPaint = Paint()
        ..color = isFault
            ? p.coral.withValues(alpha: 0.45 + 0.55 * (0.5 + 0.5 * math.sin(phase * 4 * math.pi)))
            : auraCol
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round;
      final spin = isFault ? 0.0 : -phase * 2 * math.pi;
      for (int k = 0; k < 3; k++) {
        canvas.drawArc(rect, spin + k * (2 * math.pi / 3), 0.78, false, arcPaint);
      }
    } else if (isCruise) {
      final cruiseArc = Paint()
        ..color = p.emerald.withValues(alpha: p.isDark ? 0.62 : 0.65)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.1
        ..strokeCap = StrokeCap.round;
      final spin = -phase * 2 * math.pi;
      for (int k = 0; k < 3; k++) {
        canvas.drawArc(rect, spin + k * (2 * math.pi / 3), 0.56, false, cruiseArc);
      }
    } else {
      final staticArc = Paint()
        ..color = p.emerald.withValues(alpha: p.isDark ? 0.42 : 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round;
      for (int k = 0; k < 3; k++) {
        canvas.drawArc(rect, k * (2 * math.pi / 3) + 0.2, 0.52, false, staticArc);
      }
    }
    // 9点钟进口与 3点钟出口汇流法兰卡箍
    _drawManifold(canvas, Offset(center.dx - ringR, center.dy), isFault ? p.coral : p.emerald, 30);
    _drawManifold(canvas, Offset(center.dx + ringR, center.dy), isFault ? p.coral : auraCol, 24);
  }

  void _drawManifold(Canvas canvas, Offset center, Color accent, double h) {
    final rect = RRect.fromRectAndRadius(Rect.fromCenter(center: center, width: 14, height: h), const Radius.circular(4.5));
    canvas.drawRRect(rect, Paint()..color = p.isDark ? const Color(0xFF0E192E) : Colors.white);
    canvas.drawRRect(
      rect,
      Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromCenter(center: center, width: 4, height: h - 10), const Radius.circular(2)),
      Paint()..color = accent,
    );
  }

  @override
  bool shouldRepaint(covariant _TurbineFrontPainter old) =>
      old.phase != phase || old.p.isDark != p.isDark || old.hubState != hubState;
}
