import 'package:flutter/material.dart';

import '../theme/vaka_theme.dart';

class VakaCard extends StatelessWidget {
  const VakaCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.color = VakaPalette.paper,
    this.borderColor = VakaPalette.hairline,
    this.radius = 20,
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color color;
  final Color borderColor;
  final double radius;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = Padding(padding: padding, child: child);
    if (onTap == null) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: borderColor),
        ),
        child: content,
      );
    }
    return Material(
      color: color,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: BorderSide(color: borderColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(onTap: onTap, child: content),
    );
  }
}

class MicroLabel extends StatelessWidget {
  const MicroLabel(this.text, {super.key, this.color = VakaPalette.inkFaint});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Text(
      text.toUpperCase(),
      style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.headlineSmall),
        ),
        if (trailing != null) ...<Widget>[const SizedBox(width: 12), trailing!],
      ],
    );
  }
}

class VakaTag extends StatelessWidget {
  const VakaTag({
    super.key,
    required this.label,
    required this.foreground,
    required this.background,
  });

  final String label;
  final Color foreground;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(
          context,
        ).textTheme.labelSmall?.copyWith(color: foreground, letterSpacing: 0.8),
      ),
    );
  }
}

class VakaPrimaryButton extends StatelessWidget {
  const VakaPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.loading = false,
    this.fullWidth = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool loading;
  final bool fullWidth;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !loading;
    final button = FilledButton(
      onPressed: enabled ? onPressed : null,
      style: FilledButton.styleFrom(
        backgroundColor: VakaPalette.fjord,
        foregroundColor: VakaPalette.paper,
        disabledBackgroundColor: VakaPalette.hairline,
        disabledForegroundColor: VakaPalette.inkFaint,
        minimumSize: const Size(0, 52),
        padding: const EdgeInsets.symmetric(horizontal: 22),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: Theme.of(context).textTheme.labelLarge,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          if (loading)
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: VakaPalette.paper,
              ),
            )
          else if (icon != null)
            Icon(icon, size: 18),
          if (loading || icon != null) const SizedBox(width: 10),
          Text(label),
        ],
      ),
    );
    if (!fullWidth) return button;
    return SizedBox(width: double.infinity, child: button);
  }
}

class VakaOutlineButton extends StatelessWidget {
  const VakaOutlineButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.foreground = VakaPalette.ink,
    this.fullWidth = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final Color foreground;
  final bool fullWidth;

  @override
  Widget build(BuildContext context) {
    final button = OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: foreground,
        disabledForegroundColor: VakaPalette.inkFaint,
        side: BorderSide(
          color: onPressed == null
              ? VakaPalette.hairline
              : VakaPalette.hairlineStrong,
        ),
        minimumSize: const Size(0, 48),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: Theme.of(context).textTheme.labelLarge,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          if (icon != null) ...<Widget>[
            Icon(icon, size: 18),
            const SizedBox(width: 8),
          ],
          Text(label),
        ],
      ),
    );
    if (!fullWidth) return button;
    return SizedBox(width: double.infinity, child: button);
  }
}

class VakaSwitchTile extends StatelessWidget {
  const VakaSwitchTile({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.description,
  });

  final String title;
  final String? description;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title, style: Theme.of(context).textTheme.titleMedium),
                if (description != null) ...<Widget>[
                  const SizedBox(height: 3),
                  Text(
                    description!,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 16),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class VakaNotice extends StatelessWidget {
  const VakaNotice({
    super.key,
    required this.message,
    this.icon = Icons.info_outline_rounded,
    this.foreground = VakaPalette.fjord,
    this.background = VakaPalette.fjordWash,
    this.action,
  });

  final String message;
  final IconData icon;
  final Color foreground;
  final Color background;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 18, color: foreground),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: VakaPalette.ink,
                height: 1.35,
              ),
            ),
          ),
          if (action != null) ...<Widget>[const SizedBox(width: 8), action!],
        ],
      ),
    );
  }
}

class MetricTile extends StatelessWidget {
  const MetricTile({
    super.key,
    required this.label,
    required this.value,
    this.unit,
    this.color = VakaPalette.ink,
  });

  final String label;
  final String value;
  final String? unit;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        MicroLabel(label),
        const SizedBox(height: 7),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: <Widget>[
              Text(
                value,
                style: VakaType.mono(
                  size: 19,
                  weight: FontWeight.w500,
                  color: color,
                ),
              ),
              if (unit != null) ...<Widget>[
                const SizedBox(width: 4),
                Text(
                  unit!,
                  style: VakaType.mono(
                    size: 11,
                    weight: FontWeight.w500,
                    color: VakaPalette.inkFaint,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class ScoreMeter extends StatelessWidget {
  const ScoreMeter({
    super.key,
    required this.label,
    required this.value,
    required this.max,
    required this.color,
    this.threshold,
    this.decimals = 2,
  });

  final String label;
  final double value;
  final double max;
  final Color color;
  final double? threshold;
  final int decimals;

  @override
  Widget build(BuildContext context) {
    final safeValue = value.isFinite ? value : 0.0;
    final safeMax = max <= 0 ? 1.0 : max;
    return Semantics(
      label: '$label ${safeValue.toStringAsFixed(decimals)}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: <Widget>[
              MicroLabel(label, color: VakaPalette.inkSoft),
              const Spacer(),
              Text(
                safeValue.toStringAsFixed(decimals),
                style: VakaType.mono(
                  size: 14,
                  weight: FontWeight.w500,
                  color: VakaPalette.ink,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 8,
            width: double.infinity,
            child: CustomPaint(
              painter: MeterBarPainter(
                fraction: (safeValue / safeMax).clamp(0.0, 1.0),
                color: color,
                threshold: threshold == null
                    ? null
                    : (threshold! / safeMax).clamp(0.0, 1.0),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class MeterBarPainter extends CustomPainter {
  const MeterBarPainter({
    required this.fraction,
    required this.color,
    this.threshold,
  });

  final double fraction;
  final Color color;
  final double? threshold;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = Radius.circular(size.height / 2);
    final track = RRect.fromRectAndRadius(Offset.zero & size, radius);
    canvas.drawRRect(track, Paint()..color = VakaPalette.hairline);

    if (fraction > 0) {
      final width = (size.width * fraction).clamp(size.height, size.width);
      final fill = RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, width, size.height),
        radius,
      );
      canvas.drawRRect(fill, Paint()..color = color);
    }

    if (threshold != null) {
      final x = (size.width * threshold!).clamp(2.0, size.width - 2.0);
      final marker = Paint()
        ..color = VakaPalette.ink
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(x, -2.5), Offset(x, size.height + 2.5), marker);
    }
  }

  @override
  bool shouldRepaint(covariant MeterBarPainter oldDelegate) {
    return oldDelegate.fraction != fraction ||
        oldDelegate.color != color ||
        oldDelegate.threshold != threshold;
  }
}

class Hairline extends StatelessWidget {
  const Hairline({super.key, this.color = VakaPalette.hairline});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(height: 1, color: color);
  }
}
