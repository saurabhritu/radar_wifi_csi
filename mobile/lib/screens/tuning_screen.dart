import 'package:flutter/material.dart';

import '../models/radar_schema.dart';
import '../state/radar_controller.dart';
import '../theme/vaka_theme.dart';
import '../widgets/vaka_ui.dart';

class TuningScreen extends StatelessWidget {
  const TuningScreen({super.key, required this.controller});

  final RadarController controller;

  @override
  Widget build(BuildContext context) {
    final config = controller.config;
    final telemetry = controller.telemetry;
    final info = controller.info;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text('Tuning', style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: 6),
              Text(
                'Shape how quickly and confidently the radar reacts. Changes '
                'apply over Bluetooth the moment you release a control.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 20),
              if (config == null)
                const VakaCard(
                  padding: EdgeInsets.symmetric(horizontal: 20, vertical: 30),
                  child: Center(child: Text('Reading radar settings…')),
                )
              else ...<Widget>[
                _DetectionCard(config: config, controller: controller),
                const SizedBox(height: 14),
                _ThresholdsCard(config: config, controller: controller),
                const SizedBox(height: 14),
                _ResponseCard(config: config, controller: controller),
                const SizedBox(height: 14),
                _BaselineCard(
                  telemetry: telemetry,
                  info: info,
                  controller: controller,
                ),
              ],
              const SizedBox(height: 22),
              const Center(
                child: MicroLabel(
                  'Written over BLE · applied live',
                  color: VakaPalette.inkFaint,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DetectionCard extends StatelessWidget {
  const _DetectionCard({required this.config, required this.controller});

  final ConfigPacket config;
  final RadarController controller;

  @override
  Widget build(BuildContext context) {
    return VakaCard(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Detection & logging',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              VakaTag(
                label: config.detectionEnabled ? 'ACTIVE' : 'PAUSED',
                foreground: config.detectionEnabled
                    ? VakaPalette.pine
                    : VakaPalette.inkSoft,
                background: config.detectionEnabled
                    ? VakaPalette.pineWash
                    : VakaPalette.paperMuted,
              ),
            ],
          ),
          const SizedBox(height: 4),
          VakaSwitchTile(
            title: 'Detection',
            description: 'Classify empty, still and moving states.',
            value: config.detectionEnabled,
            onChanged: controller.setDetection,
          ),
          const Hairline(),
          VakaSwitchTile(
            title: 'Force calibration',
            description:
                'Ignore the occupied-room guard when learning a baseline.',
            value: config.forceCalibrationEnabled,
            onChanged: controller.setForceCalibration,
          ),
          const Hairline(),
          VakaSwitchTile(
            title: 'Raw serial logging',
            description:
                'Emit CSI_DATA CSV lines on the ESP32 USB serial port.',
            value: config.rawLoggingEnabled,
            onChanged: controller.setRawLogging,
          ),
        ],
      ),
    );
  }
}

class _ThresholdsCard extends StatelessWidget {
  const _ThresholdsCard({required this.config, required this.controller});

  final ConfigPacket config;
  final RadarController controller;

  @override
  Widget build(BuildContext context) {
    return VakaCard(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text('Thresholds', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
            'Relative score levels for each transition. Marks on the Live '
            'meters show where these sit.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          _ThresholdSlider(
            label: 'Motion threshold',
            description: 'Primary movement sensitivity.',
            value: config.motionThreshold,
            min: 0.4,
            max: 2.5,
            color: VakaPalette.falu,
            onChangedEnd: controller.setMotionThreshold,
          ),
          _ThresholdSlider(
            label: 'Motion clear',
            description: 'Movement must fall below this before motion settles.',
            value: config.motionClear,
            min: 0.4,
            max: 2.5,
            color: VakaPalette.falu,
            onChangedEnd: (v) =>
                controller.setProfileThresholds(motionClear: v),
          ),
          const Hairline(),
          _ThresholdSlider(
            label: 'Micro-motion enter',
            description:
                'Slow CSI fluctuation that separates small movement from '
                'static presence.',
            value: config.microEnter,
            min: 0.6,
            max: 2.5,
            color: VakaPalette.wheat,
            onChangedEnd: (v) => controller.setProfileThresholds(microEnter: v),
          ),
          _ThresholdSlider(
            label: 'Micro-motion clear',
            description:
                'Micro-motion must fall below this before settling back to '
                'static presence.',
            value: config.microClear,
            min: 0.4,
            max: 2.5,
            color: VakaPalette.wheat,
            onChangedEnd: (v) => controller.setProfileThresholds(microClear: v),
          ),
          const Hairline(),
          _ThresholdSlider(
            label: 'Presence enter',
            description: 'Occupancy deviation that confirms someone is there.',
            value: config.presenceEnter,
            min: 0.2,
            max: 4.0,
            color: VakaPalette.fjord,
            onChangedEnd: (v) =>
                controller.setProfileThresholds(presenceEnter: v),
          ),
          _ThresholdSlider(
            label: 'Presence clear',
            description: 'Occupancy must fall below this to clear the room.',
            value: config.presenceClear,
            min: 0.2,
            max: 4.0,
            color: VakaPalette.fjord,
            onChangedEnd: (v) =>
                controller.setProfileThresholds(presenceClear: v),
          ),
          const Hairline(),
          _ThresholdSlider(
            label: 'Notch filter',
            description:
                'Suppress a steady interference tone such as a fan or motor. '
                'Set to zero to switch the filter off.',
            value: config.notchHz,
            min: 0.0,
            max: 22.5,
            decimals: 1,
            color: VakaPalette.pine,
            valueFormatter: (v) =>
                v < 0.05 ? 'Off' : '${v.toStringAsFixed(1)} Hz',
            onChangedEnd: (v) => controller.setNotch(v < 0.05 ? 0 : v),
          ),
        ],
      ),
    );
  }
}

class _ThresholdSlider extends StatefulWidget {
  const _ThresholdSlider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChangedEnd,
    this.description,
    this.color = VakaPalette.fjord,
    this.decimals = 2,
    this.valueFormatter,
  });

  final String label;
  final String? description;
  final double value;
  final double min;
  final double max;
  final Color color;
  final int decimals;
  final String Function(double)? valueFormatter;
  final ValueChanged<double> onChangedEnd;

  @override
  State<_ThresholdSlider> createState() => _ThresholdSliderState();
}

class _ThresholdSliderState extends State<_ThresholdSlider> {
  late double _value;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _value = widget.value.isFinite
        ? widget.value.clamp(widget.min, widget.max).toDouble()
        : widget.min;
  }

  @override
  void didUpdateWidget(covariant _ThresholdSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_dragging &&
        widget.value.isFinite &&
        (widget.value - _value).abs() > 0.006) {
      _value = widget.value.clamp(widget.min, widget.max).toDouble();
    }
  }

  String _display(double value) {
    if (widget.valueFormatter != null) return widget.valueFormatter!(value);
    return value.toStringAsFixed(widget.decimals);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  widget.label,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: widget.color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _display(_value),
                  style: VakaType.mono(
                    size: 12.5,
                    weight: FontWeight.w600,
                    color: widget.color,
                  ),
                ),
              ),
            ],
          ),
          if (widget.description != null) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              widget.description!,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 4),
          SliderTheme(
            data: Theme.of(context).sliderTheme.copyWith(
              activeTrackColor: widget.color,
              thumbColor: widget.color,
              overlayColor: widget.color.withValues(alpha: 0.12),
            ),
            child: Slider(
              value: _value.clamp(widget.min, widget.max).toDouble(),
              min: widget.min,
              max: widget.max,
              onChanged: (value) {
                setState(() {
                  _dragging = true;
                  _value = value;
                });
              },
              onChangeEnd: (value) {
                final rounded = double.parse(
                  value.toStringAsFixed(widget.decimals),
                );
                setState(() {
                  _dragging = false;
                  _value = rounded;
                });
                widget.onChangedEnd(rounded);
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _ResponseCard extends StatelessWidget {
  const _ResponseCard({required this.config, required this.controller});

  final ConfigPacket config;
  final RadarController controller;

  @override
  Widget build(BuildContext context) {
    return VakaCard(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text('Response', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
            'Consecutive matching frames needed to confirm a state change. '
            'More frames mean steadier, slower transitions.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          _FrameStepper(
            label: 'Motion confirm',
            description: 'Hits before motion is declared.',
            value: config.motionConfirmFrames,
            min: 2,
            max: 40,
            step: 1,
            onChanged: (v) => controller.setConfirmFrames(motionFrames: v),
          ),
          const SizedBox(height: 12),
          const Hairline(),
          const SizedBox(height: 12),
          _FrameStepper(
            label: 'Micro-motion confirm',
            description: 'Hits before small local motion is declared.',
            value: config.microConfirmFrames,
            min: 4,
            max: 80,
            step: 2,
            onChanged: (v) => controller.setConfirmFrames(microFrames: v),
          ),
          const SizedBox(height: 12),
          const Hairline(),
          const SizedBox(height: 12),
          _FrameStepper(
            label: 'Clear confirm',
            description: 'Quiet frames before the room is cleared.',
            value: config.clearConfirmFrames,
            min: 8,
            max: 100,
            step: 4,
            onChanged: (v) => controller.setConfirmFrames(clearFrames: v),
          ),
        ],
      ),
    );
  }
}

class _FrameStepper extends StatelessWidget {
  const _FrameStepper({
    required this.label,
    required this.description,
    required this.value,
    required this.min,
    required this.max,
    required this.step,
    required this.onChanged,
  });

  final String label;
  final String description;
  final int value;
  final int min;
  final int max;
  final int step;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final clamped = value.clamp(min, max).toInt();
    return Row(
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(label, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 3),
              Text(description, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
        const SizedBox(width: 12),
        _StepButton(
          icon: Icons.remove_rounded,
          enabled: clamped > min,
          onTap: () => onChanged((clamped - step).clamp(min, max)),
        ),
        SizedBox(
          width: 52,
          child: Text(
            '$clamped',
            textAlign: TextAlign.center,
            style: VakaType.mono(size: 15, weight: FontWeight.w600),
          ),
        ),
        _StepButton(
          icon: Icons.add_rounded,
          enabled: clamped < max,
          onTap: () => onChanged((clamped + step).clamp(min, max)),
        ),
      ],
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: enabled,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: VakaPalette.paperMuted,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: VakaPalette.hairline),
          ),
          alignment: Alignment.center,
          child: Icon(
            icon,
            size: 18,
            color: enabled ? VakaPalette.ink : VakaPalette.inkFaint,
          ),
        ),
      ),
    );
  }
}

class _BaselineCard extends StatelessWidget {
  const _BaselineCard({
    required this.telemetry,
    required this.info,
    required this.controller,
  });

  final TelemetryPacket? telemetry;
  final InfoPacket? info;
  final RadarController controller;

  @override
  Widget build(BuildContext context) {
    final calibration = telemetry?.calibrationPercent ?? 0;
    final ready = telemetry?.baselineReady ?? false;
    final mode = info?.guidedProfileMode;
    final result = info?.guidedResult;
    return VakaCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Baseline',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (mode != null && mode.isNotEmpty && mode != 'incomplete')
                VakaTag(
                  label: '$mode · $result',
                  foreground: VakaPalette.fjord,
                  background: VakaPalette.fjordWash,
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            ready
                ? 'The empty-room baseline is locked. Recalibrate if furniture, '
                      'a router, or the layout of the room changes.'
                : 'Learning the empty-room floor — $calibration% complete. '
                      'Keep the area clear until calibration finishes.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          VakaOutlineButton(
            label: 'Recalibrate baseline',
            icon: Icons.restart_alt_rounded,
            onPressed: controller.recalibrate,
          ),
          const SizedBox(height: 10),
          Text(
            'Recalibration briefly pauses detection while the radar learns '
            'the new empty baseline.',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: VakaPalette.inkFaint),
          ),
        ],
      ),
    );
  }
}
