import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/radar_schema.dart';
import '../theme/vaka_theme.dart';

/// Wordmark symbol: a calm radar beam radiating from a single fixed point.
class VakaMark extends StatelessWidget {
  const VakaMark({super.key, this.size = 40, this.color = VakaPalette.fjord});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _VakaMarkPainter(color)),
    );
  }
}

class _VakaMarkPainter extends CustomPainter {
  const _VakaMarkPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final origin = Offset(size.width * 0.2, size.height * 0.5);
    final unit = size.shortestSide;

    for (var i = 0; i < 3; i++) {
      final radius = unit * (0.23 + i * 0.16);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = unit * (0.065 - i * 0.012)
        ..strokeCap = StrokeCap.round
        ..color = color.withValues(alpha: 1.0 - i * 0.32);
      canvas.drawArc(
        Rect.fromCircle(center: origin, radius: radius),
        -math.pi * 0.33,
        math.pi * 0.66,
        false,
        paint,
      );
    }

    canvas.drawCircle(origin, unit * 0.075, Paint()..color = VakaPalette.pine);
  }

  @override
  bool shouldRepaint(covariant _VakaMarkPainter oldDelegate) {
    return oldDelegate.color != color;
  }
}

Color presenceColor(PresenceState state) {
  return switch (state) {
    PresenceState.motion => VakaPalette.falu,
    PresenceState.microMotion => VakaPalette.wheat,
    PresenceState.presence => VakaPalette.pine,
    PresenceState.clear => VakaPalette.inkFaint,
  };
}

Color presenceWash(PresenceState state) {
  return switch (state) {
    PresenceState.motion => VakaPalette.faluWash,
    PresenceState.microMotion => VakaPalette.wheatWash,
    PresenceState.presence => VakaPalette.pineWash,
    PresenceState.clear => VakaPalette.fjordWash,
  };
}

/// Painted presence indicator. The concentric arcs echo [VakaMark]: motion
/// emits ripples, static presence settles into calm rings, clear goes quiet.
class PresenceGlyph extends StatefulWidget {
  const PresenceGlyph({super.key, required this.state, this.size = 92});

  final PresenceState state;
  final double size;

  @override
  State<PresenceGlyph> createState() => _PresenceGlyphState();
}

class _PresenceGlyphState extends State<PresenceGlyph>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _animationsEnabled = true;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    );
    _syncAnimation();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animationsEnabled = !MediaQuery.disableAnimationsOf(context);
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant PresenceGlyph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state != widget.state) {
      _syncAnimation();
    }
  }

  void _syncAnimation() {
    if (_animationsEnabled && widget.state == PresenceState.motion) {
      if (!_controller.isAnimating) _controller.repeat();
    } else {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = presenceColor(widget.state);
    return Semantics(
      label: 'Presence indicator: ${widget.state.label}',
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            return CustomPaint(
              painter: _PresenceGlyphPainter(
                state: widget.state,
                color: color,
                phase: _controller.value,
              ),
            );
          },
        ),
      ),
    );
  }
}

class _PresenceGlyphPainter extends CustomPainter {
  const _PresenceGlyphPainter({
    required this.state,
    required this.color,
    required this.phase,
  });

  final PresenceState state;
  final Color color;
  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide * 0.46;

    // Outer calibration ring: always present, quiet.
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = VakaPalette.hairlineStrong;
    canvas.drawCircle(center, radius, ringPaint);

    // Dial ticks at the cardinal points.
    final tickPaint = Paint()
      ..strokeWidth = 1
      ..strokeCap = StrokeCap.round
      ..color = VakaPalette.hairlineStrong;
    for (var i = 0; i < 4; i++) {
      final angle = i * math.pi / 2;
      final inner =
          center + Offset(math.cos(angle), math.sin(angle)) * (radius - 4);
      final outer =
          center + Offset(math.cos(angle), math.sin(angle)) * (radius + 2);
      canvas.drawLine(inner, outer, tickPaint);
    }

    switch (state) {
      case PresenceState.clear:
        canvas.drawCircle(
          center,
          radius * 0.16,
          Paint()..color = VakaPalette.inkFaint.withValues(alpha: 0.55),
        );
        break;
      case PresenceState.presence:
        final sweepPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.2
          ..strokeCap = StrokeCap.round
          ..color = color.withValues(alpha: 0.9);
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius * 0.66),
          -math.pi * 0.78,
          math.pi * 1.05,
          false,
          sweepPaint,
        );
        final innerPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round
          ..color = color.withValues(alpha: 0.42);
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius * 0.46),
          math.pi * 0.15,
          math.pi * 0.82,
          false,
          innerPaint,
        );
        canvas.drawCircle(center, radius * 0.17, Paint()..color = color);
        break;
      case PresenceState.microMotion:
        final innerPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6
          ..strokeCap = StrokeCap.round
          ..color = color.withValues(alpha: 0.88);
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius * 0.60),
          -math.pi * 0.88,
          math.pi * 0.52,
          false,
          innerPaint,
        );
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius * 0.60),
          math.pi * 0.12,
          math.pi * 0.52,
          false,
          innerPaint,
        );
        final whisperPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..strokeCap = StrokeCap.round
          ..color = color.withValues(alpha: 0.42);
        for (var i = 0; i < 4; i++) {
          final angle = i * math.pi / 2 + math.pi * 0.25;
          final inner =
              center +
              Offset(math.cos(angle), math.sin(angle)) * (radius * 0.30);
          final outer =
              center +
              Offset(math.cos(angle), math.sin(angle)) * (radius * 0.42);
          canvas.drawLine(inner, outer, whisperPaint);
        }
        canvas.drawCircle(center, radius * 0.16, Paint()..color = color);
        break;
      case PresenceState.motion:
        for (var i = 0; i < 3; i++) {
          final t = (phase + i / 3) % 1.0;
          final r = radius * (0.28 + 0.66 * t);
          final paint = Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.6
            ..strokeCap = StrokeCap.round
            ..color = color.withValues(alpha: (1 - t) * 0.72);
          canvas.drawCircle(center, r, paint);
        }
        canvas.drawCircle(center, radius * 0.18, Paint()..color = color);
        break;
    }
  }

  @override
  bool shouldRepaint(covariant _PresenceGlyphPainter oldDelegate) {
    return oldDelegate.state != state ||
        oldDelegate.color != color ||
        oldDelegate.phase != phase;
  }
}
