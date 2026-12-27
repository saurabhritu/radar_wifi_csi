import 'dart:math' as math;

import '../models/radar_schema.dart';
import '../state/radar_controller.dart';
import '../theme/vaka_theme.dart';
import '../widgets/charts.dart';
import '../widgets/vaka_glyphs.dart';
import '../widgets/vaka_ui.dart';
import 'package:flutter/material.dart';

class LiveScreen extends StatelessWidget {
  const LiveScreen({super.key, required this.controller});

  final RadarController controller;

  @override
  Widget build(BuildContext context) {
    final telemetry = controller.telemetry;
    final config = controller.config;
    final amplitude = controller.amplitude;
    final fresh = controller.telemetryFresh;

    final detectionOn = telemetry?.detectionEnabled ?? false;
    final presence = detectionOn
        ? (telemetry?.presenceState ?? PresenceState.clear)
        : PresenceState.clear;
    final stateColor = detectionOn
        ? presenceColor(presence)
        : VakaPalette.inkSoft;
    final stateWash = detectionOn
        ? presenceWash(presence)
        : VakaPalette.paperMuted;

    final stateTitle = telemetry == null
        ? 'Waiting for radar'
        : !detectionOn
        ? 'Detection paused'
        : presence.label;
    final stateDescription = telemetry == null
        ? 'Telemetry arrives as soon as the GATT link is ready.'
        : !detectionOn
        ? 'Turn detection on to classify motion and stillness.'
        : presence.description;

    final calibration = telemetry?.calibrationPercent ?? 0;
    final baselineReady = telemetry?.baselineReady ?? false;
    final guardBlocked = telemetry?.guardBlocked ?? false;
    final wifiConnected = telemetry?.wifiConnected ?? false;

    final motionThreshold =
        config?.motionThreshold ?? telemetry?.motionThreshold ?? 1.05;
    final motionMax = math.max(2.5, motionThreshold * 1.25);
    final microThreshold =
        config?.microEnter ?? telemetry?.microThreshold ?? 1.11;
    final microMax = math.max(2.2, microThreshold * 1.35);
    final presenceMax = math.max(4.0, (config?.presenceEnter ?? 1.0) * 1.25);

    final values = amplitude?.amplitudes ?? const <double>[];
    final history = controller.scoreHistory
        .map((sample) => sample.motion)
        .toList();
    final microHistory = controller.scoreHistory
        .map((sample) => sample.micro)
        .toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (telemetry != null && !wifiConnected) ...<Widget>[
                const VakaNotice(
                  message:
                      'Wi-Fi link is down. The radar needs CSI frames to sense.',
                  icon: Icons.wifi_off_rounded,
                  foreground: VakaPalette.wheat,
                  background: VakaPalette.wheatWash,
                ),
                const SizedBox(height: 12),
              ],
              _PresenceCard(
                stateColor: stateColor,
                stateWash: stateWash,
                stateTitle: stateTitle,
                stateDescription: stateDescription,
                presence: presence,
                fresh: fresh,
                connected: controller.isConnected,
                calibration: calibration,
                baselineReady: baselineReady,
                guardBlocked: guardBlocked,
                detectionOn: detectionOn,
                canToggleDetection: config != null,
                onDetectionChanged: (value) => controller.setDetection(value),
              ),
              const SizedBox(height: 14),
              VakaCard(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 18,
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: MetricTile(
                        label: 'Packet rate',
                        value: telemetry == null
                            ? '—'
                            : telemetry.packetRateHz.toStringAsFixed(1),
                        unit: 'Hz',
                      ),
                    ),
                    const _VerticalRule(),
                    Expanded(
                      child: MetricTile(
                        label: 'Signal',
                        value: telemetry == null || telemetry.rssiAvg == 0
                            ? '—'
                            : telemetry.rssiAvg.toStringAsFixed(0),
                        unit: 'dBm',
                      ),
                    ),
                    const _VerticalRule(),
                    Expanded(
                      child: MetricTile(
                        label: 'Frames',
                        value: telemetry == null
                            ? '—'
                            : _compactCount(telemetry.processedFrameCount),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              VakaCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        const Expanded(child: MicroLabel('Relative scores')),
                        Text(
                          telemetry == null
                              ? '—'
                              : '${telemetry.validSubcarriers}/${telemetry.numSubcarriers} SC',
                          style: VakaType.mono(
                            size: 11,
                            color: VakaPalette.inkFaint,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    ScoreMeter(
                      label: 'Macro-motion',
                      value: telemetry?.motionScore ?? 0,
                      max: motionMax,
                      color: VakaPalette.falu,
                      threshold: motionThreshold,
                    ),
                    const SizedBox(height: 18),
                    ScoreMeter(
                      label: 'Micro-motion',
                      value: telemetry?.microScore ?? 0,
                      max: microMax,
                      color: VakaPalette.wheat,
                      threshold: microThreshold,
                    ),
                    const SizedBox(height: 18),
                    ScoreMeter(
                      label: 'Presence occupancy',
                      value: telemetry?.occupancyScore ?? 0,
                      max: presenceMax,
                      color: VakaPalette.fjord,
                      threshold: config?.presenceEnter,
                    ),
                    const SizedBox(height: 18),
                    ScoreMeter(
                      label: 'Stability',
                      value: telemetry?.stabilityScore ?? 0,
                      max: 1.0,
                      color: VakaPalette.pine,
                    ),
                    const SizedBox(height: 20),
                    const Hairline(),
                    const SizedBox(height: 14),
                    Row(
                      children: <Widget>[
                        const Expanded(
                          child: MicroLabel('Activity trace · motion / micro'),
                        ),
                        Text(
                          'M ${motionThreshold.toStringAsFixed(2)} · '
                          'µ ${microThreshold.toStringAsFixed(2)}',
                          style: VakaType.mono(
                            size: 10.5,
                            color: VakaPalette.inkFaint,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    MotionHistoryChart(
                      values: history,
                      threshold: motionThreshold,
                      microValues: microHistory,
                      microThreshold: microThreshold,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              VakaCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              const MicroLabel('Channel response'),
                              const SizedBox(height: 5),
                              Text(
                                'CSI amplitude',
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: <Widget>[
                            Text(
                              amplitude == null
                                  ? 'no sweep yet'
                                  : 'seq ${amplitude.seq}',
                              style: VakaType.mono(
                                size: 11,
                                color: VakaPalette.inkSoft,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              amplitude == null
                                  ? '5 Hz'
                                  : '${amplitude.count} subcarriers',
                              style: VakaType.mono(
                                size: 10.5,
                                color: VakaPalette.inkFaint,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    AmplitudeSpectrumChart(values: values),
                    const SizedBox(height: 18),
                    Row(
                      children: <Widget>[
                        const Expanded(child: MicroLabel('Field history')),
                        Text(
                          controller.amplitudeFresh ? 'LIVE · 5 Hz' : 'HELD',
                          style: VakaType.mono(
                            size: 10.5,
                            color: controller.amplitudeFresh
                                ? VakaPalette.pine
                                : VakaPalette.inkFaint,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    AmplitudeWaterfallChart(
                      frames: controller.amplitudeHistory,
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
}

class _PresenceCard extends StatelessWidget {
  const _PresenceCard({
    required this.stateColor,
    required this.stateWash,
    required this.stateTitle,
    required this.stateDescription,
    required this.presence,
    required this.fresh,
    required this.connected,
    required this.calibration,
    required this.baselineReady,
    required this.guardBlocked,
    required this.detectionOn,
    required this.canToggleDetection,
    required this.onDetectionChanged,
  });

  final Color stateColor;
  final Color stateWash;
  final String stateTitle;
  final String stateDescription;
  final PresenceState presence;
  final bool fresh;
  final bool connected;
  final int calibration;
  final bool baselineReady;
  final bool guardBlocked;
  final bool detectionOn;
  final bool canToggleDetection;
  final ValueChanged<bool> onDetectionChanged;

  @override
  Widget build(BuildContext context) {
    return VakaCard(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Expanded(child: MicroLabel('Sensing state')),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: fresh ? VakaPalette.pineWash : VakaPalette.paperMuted,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: fresh ? VakaPalette.pine : VakaPalette.inkFaint,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      fresh ? 'LIVE 10 Hz' : 'WAITING',
                      style: VakaType.mono(
                        size: 10,
                        weight: FontWeight.w600,
                        color: fresh ? VakaPalette.pine : VakaPalette.inkFaint,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 260),
                      child: Text(
                        stateTitle,
                        key: ValueKey<String>(stateTitle),
                        style: Theme.of(context).textTheme.displaySmall
                            ?.copyWith(color: stateColor, fontSize: 32),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      stateDescription,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 12),
                    VakaTag(
                      label: baselineReady ? 'BASELINE LOCKED' : 'CALIBRATING',
                      foreground: baselineReady
                          ? VakaPalette.pine
                          : VakaPalette.fjord,
                      background: baselineReady
                          ? VakaPalette.pineWash
                          : VakaPalette.fjordWash,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              PresenceGlyph(state: presence, size: 92),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: <Widget>[
              const Expanded(child: MicroLabel('Empty-room baseline')),
              Text(
                '$calibration%',
                style: VakaType.mono(
                  size: 12,
                  weight: FontWeight.w600,
                  color: baselineReady ? VakaPalette.pine : VakaPalette.fjord,
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: calibration.clamp(0, 100) / 100.0,
              minHeight: 4,
              color: baselineReady ? VakaPalette.pine : VakaPalette.fjord,
              backgroundColor: VakaPalette.hairline,
            ),
          ),
          if (guardBlocked) ...<Widget>[
            const SizedBox(height: 12),
            const VakaNotice(
              message:
                  'Calibration is paused because the room looks occupied. '
                  'Clear the area, or enable Force calibration in Tune.',
              icon: Icons.pause_circle_outline_rounded,
              foreground: VakaPalette.wheat,
              background: VakaPalette.wheatWash,
            ),
          ],
          const SizedBox(height: 12),
          const Hairline(),
          VakaSwitchTile(
            title: 'Detection',
            description: detectionOn
                ? 'Classifier is watching for motion and stillness.'
                : 'Classifier is paused; frames still stream.',
            value: detectionOn,
            onChanged: canToggleDetection ? onDetectionChanged : null,
          ),
          if (!connected)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Reconnecting…',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        ],
      ),
    );
  }
}

class _VerticalRule extends StatelessWidget {
  const _VerticalRule();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 36,
      margin: const EdgeInsets.symmetric(horizontal: 14),
      color: VakaPalette.hairline,
    );
  }
}

String _compactCount(int value) {
  if (value >= 1000000) {
    return '${(value / 1000000).toStringAsFixed(1)}M';
  }
  if (value >= 10000) {
    return '${(value / 1000).toStringAsFixed(1)}k';
  }
  return '$value';
}
