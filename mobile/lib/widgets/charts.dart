import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../models/radar_schema.dart';
import '../theme/vaka_theme.dart';

class AmplitudeSpectrumChart extends StatelessWidget {
  const AmplitudeSpectrumChart({
    super.key,
    required this.values,
    this.height = 148,
  });

  final List<double> values;
  final double height;

  @override
  Widget build(BuildContext context) {
    final finite = values.where((v) => v.isFinite).toList(growable: false);
    if (finite.length < 2) {
      return SizedBox(
        height: height,
        child: Center(
          child: Text(
            'Waiting for channel response…',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      );
    }
    return Semantics(
      label: 'CSI amplitude spectrum across ${finite.length} subcarriers',
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(painter: _AmplitudeSpectrumPainter(finite)),
      ),
    );
  }
}

class _AmplitudeSpectrumPainter extends CustomPainter {
  const _AmplitudeSpectrumPainter(this.values);

  final List<double> values;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    var minV = double.infinity;
    var maxV = -double.infinity;
    for (final v in values) {
      if (v < minV) minV = v;
      if (v > maxV) maxV = v;
    }
    if ((maxV - minV).abs() < 1e-4) {
      minV -= 0.5;
      maxV += 0.5;
    } else {
      final pad = (maxV - minV) * 0.14;
      minV -= pad;
      maxV += pad;
    }
    final range = maxV - minV;

    final gridPaint = Paint()
      ..color = VakaPalette.hairline.withValues(alpha: 0.85)
      ..strokeWidth = 1;
    for (final f in <double>[0.25, 0.5, 0.75]) {
      final y = size.height * f;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final points = List<Offset>.generate(values.length, (i) {
      final x = values.length == 1
          ? size.width / 2
          : size.width * i / (values.length - 1);
      final norm = ((values[i] - minV) / range).clamp(0.0, 1.0);
      final y = size.height - norm * size.height;
      return Offset(x, y);
    });

    final line = _smoothSplinePath(points, 0.0, size.height);
    final fill = Path.from(line)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();

    final fillPaint = Paint()
      ..shader = ui.Gradient.linear(
        const Offset(0, 0),
        Offset(0, size.height),
        <Color>[
          VakaPalette.fjord.withValues(alpha: 0.18),
          VakaPalette.fjord.withValues(alpha: 0.0),
        ],
      );
    canvas.drawPath(fill, fillPaint);

    final strokePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = VakaPalette.fjord;
    canvas.drawPath(line, strokePaint);

    final last = points.last;
    canvas.drawCircle(last, 3.2, Paint()..color = VakaPalette.paper);
    canvas.drawCircle(last, 2.2, Paint()..color = VakaPalette.fjord);
  }

  @override
  bool shouldRepaint(covariant _AmplitudeSpectrumPainter oldDelegate) {
    return !_sameDoubles(oldDelegate.values, values);
  }
}

/// Shared cubic Bezier spline with clamped vertical tangents (no overshoot).
Path _smoothSplinePath(List<Offset> points, double minY, double maxY) {
  final path = Path()..moveTo(points.first.dx, points.first.dy);
  if (points.length == 2) {
    path.lineTo(points.last.dx, points.last.dy);
    return path;
  }
  const tension = 0.25;
  for (var i = 0; i < points.length - 1; i++) {
    final p0 = i == 0 ? points[i] : points[i - 1];
    final p1 = points[i];
    final p2 = points[i + 1];
    final p3 = (i + 2 < points.length) ? points[i + 2] : p2;

    final c1x = p1.dx + (p2.dx - p0.dx) * tension;
    final c1y = (p1.dy + (p2.dy - p0.dy) * tension).clamp(minY, maxY);
    final c2x = p2.dx - (p3.dx - p1.dx) * tension;
    final c2y = (p2.dy - (p3.dy - p1.dy) * tension).clamp(minY, maxY);
    path.cubicTo(c1x, c1y, c2x, c2y, p2.dx, p2.dy);
  }
  return path;
}

bool _sameDoubles(List<double> a, List<double> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Time-frequency strip: rows are amplitude frames (oldest at the top, newest
/// at the bottom), columns are subcarriers.
class AmplitudeWaterfallChart extends StatelessWidget {
  const AmplitudeWaterfallChart({
    super.key,
    required this.frames,
    this.height = 76,
  });

  final List<AmplitudeFrame> frames;
  final double height;

  @override
  Widget build(BuildContext context) {
    final usable = frames
        .where((f) => f.amplitudes.length >= 2)
        .toList(growable: false);
    if (usable.isEmpty) {
      return Container(
        height: height,
        decoration: BoxDecoration(
          color: VakaPalette.paperMuted,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: VakaPalette.hairline),
        ),
        alignment: Alignment.center,
        child: Text(
          'History builds while connected',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(painter: _AmplitudeWaterfallPainter(usable)),
      ),
    );
  }
}

class _AmplitudeWaterfallPainter extends CustomPainter {
  const _AmplitudeWaterfallPainter(this.frames);

  final List<AmplitudeFrame> frames;

  @override
  void paint(Canvas canvas, Size size) {
    var minV = double.infinity;
    var maxV = -double.infinity;
    for (final frame in frames) {
      for (final v in frame.amplitudes) {
        if (!v.isFinite) continue;
        if (v < minV) minV = v;
        if (v > maxV) maxV = v;
      }
    }
    if (!minV.isFinite || !maxV.isFinite) return;
    if ((maxV - minV).abs() < 1e-4) {
      minV -= 0.5;
      maxV += 0.5;
    } else {
      final pad = (maxV - minV) * 0.08;
      minV -= pad;
      maxV += pad;
    }
    final range = maxV - minV;
    final rowHeight = size.height / frames.length;

    for (var row = 0; row < frames.length; row++) {
      final frame = frames[row];
      final amps = frame.amplitudes;
      final top = row * rowHeight;
      final cellWidth = size.width / amps.length;
      for (var col = 0; col < amps.length; col++) {
        final v = amps[col];
        if (!v.isFinite) continue;
        final t = ((v - minV) / range).clamp(0.0, 1.0);
        final paint = Paint()..color = _waterfallColor(t);
        final left = col * cellWidth;
        canvas.drawRect(
          Rect.fromLTWH(
            left,
            top,
            math.max(cellWidth + 0.4, 0.6),
            rowHeight + 0.4,
          ),
          paint,
        );
      }
    }
  }

  Color _waterfallColor(double t) {
    const low = VakaPalette.paperMuted;
    const midLow = Color(0xFFD7E3E2);
    const midHigh = VakaPalette.fjord;
    const high = VakaPalette.fjordDeep;
    if (t < 0.45) {
      return Color.lerp(low, midLow, t / 0.45)!;
    }
    if (t < 0.8) {
      return Color.lerp(midLow, midHigh, (t - 0.45) / 0.35)!;
    }
    return Color.lerp(midHigh, high, (t - 0.8) / 0.2)!;
  }

  @override
  bool shouldRepaint(covariant _AmplitudeWaterfallPainter oldDelegate) {
    if (oldDelegate.frames.length != frames.length) return true;
    for (var i = 0; i < frames.length; i++) {
      if (oldDelegate.frames[i] != frames[i]) return true;
    }
    return false;
  }
}

class MotionHistoryChart extends StatelessWidget {
  const MotionHistoryChart({
    super.key,
    required this.values,
    required this.threshold,
    this.microValues = const <double>[],
    this.microThreshold,
    this.height = 64,
  });

  final List<double> values;
  final double threshold;
  final List<double> microValues;
  final double? microThreshold;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label:
          'Recent motion and micro-motion score traces with detection thresholds',
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(
          painter: _MotionHistoryPainter(
            values: values,
            threshold: threshold,
            microValues: microValues,
            microThreshold: microThreshold,
          ),
        ),
      ),
    );
  }
}

class _MotionHistoryPainter extends CustomPainter {
  const _MotionHistoryPainter({
    required this.values,
    required this.threshold,
    required this.microValues,
    required this.microThreshold,
  });

  final List<double> values;
  final double threshold;
  final List<double> microValues;
  final double? microThreshold;

  @override
  void paint(Canvas canvas, Size size) {
    var maxV = math.max(1.6, threshold * 1.35);
    if (microThreshold != null) {
      maxV = math.max(maxV, microThreshold! * 1.35);
    }
    for (final v in values) {
      if (v.isFinite && v > maxV) maxV = v;
    }
    for (final v in microValues) {
      if (v.isFinite && v > maxV) maxV = v;
    }
    maxV *= 1.08;

    double yFor(double v) {
      final norm = (v / maxV).clamp(0.0, 1.0);
      return size.height - norm * size.height;
    }

    final baselinePaint = Paint()
      ..color = VakaPalette.hairline
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(0, size.height - 0.5),
      Offset(size.width, size.height - 0.5),
      baselinePaint,
    );

    if (microValues.length >= 2) {
      final points = List<Offset>.generate(microValues.length, (i) {
        final x = size.width * i / (microValues.length - 1);
        final v = microValues[i].isFinite ? microValues[i] : 0.0;
        return Offset(x, yFor(v));
      });
      final line = _smoothSplinePath(points, 0.0, size.height);
      canvas.drawPath(
        line,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = VakaPalette.wheat.withValues(alpha: 0.9),
      );
      canvas.drawCircle(points.last, 2.6, Paint()..color = VakaPalette.paper);
      canvas.drawCircle(points.last, 1.7, Paint()..color = VakaPalette.wheat);
    }

    if (values.length >= 2) {
      final points = List<Offset>.generate(values.length, (i) {
        final x = size.width * i / (values.length - 1);
        final v = values[i].isFinite ? values[i] : 0.0;
        return Offset(x, yFor(v));
      });

      final line = _smoothSplinePath(points, 0.0, size.height);
      final fill = Path.from(line)
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height)
        ..close();
      canvas.drawPath(
        fill,
        Paint()
          ..shader =
              ui.Gradient.linear(Offset.zero, Offset(0, size.height), <Color>[
                VakaPalette.falu.withValues(alpha: 0.16),
                VakaPalette.falu.withValues(alpha: 0.0),
              ]),
      );
      canvas.drawPath(
        line,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = VakaPalette.falu,
      );
      canvas.drawCircle(points.last, 3.0, Paint()..color = VakaPalette.paper);
      canvas.drawCircle(points.last, 2.0, Paint()..color = VakaPalette.falu);
    }

    void dashedRule(double value, Color color, double dash, double gap) {
      final ty = yFor(value);
      final dashPaint = Paint()
        ..color = color
        ..strokeWidth = 1.1;
      for (var x = 0.0; x < size.width; x += dash + gap) {
        canvas.drawLine(
          Offset(x, ty),
          Offset(math.min(x + dash, size.width), ty),
          dashPaint,
        );
      }
    }

    dashedRule(threshold, VakaPalette.inkFaint, 4.0, 4.0);
    if (microThreshold != null && microThreshold! > 0) {
      dashedRule(
        microThreshold!,
        VakaPalette.wheat.withValues(alpha: 0.75),
        2.0,
        5.0,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MotionHistoryPainter oldDelegate) {
    return oldDelegate.threshold != threshold ||
        oldDelegate.microThreshold != microThreshold ||
        oldDelegate.values.length != values.length ||
        oldDelegate.microValues.length != microValues.length ||
        (oldDelegate.values.isNotEmpty &&
            values.isNotEmpty &&
            oldDelegate.values.last != values.last) ||
        (oldDelegate.microValues.isNotEmpty &&
            microValues.isNotEmpty &&
            oldDelegate.microValues.last != microValues.last);
  }
}
