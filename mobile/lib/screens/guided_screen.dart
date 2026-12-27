import 'package:flutter/material.dart';

import '../models/radar_schema.dart';
import '../state/radar_controller.dart';
import '../theme/vaka_theme.dart';
import '../widgets/vaka_ui.dart';

class GuidedScreen extends StatefulWidget {
  const GuidedScreen({super.key, required this.controller});

  final RadarController controller;

  @override
  State<GuidedScreen> createState() => _GuidedScreenState();
}

class _GuidedScreenState extends State<GuidedScreen> {
  bool _busy = false;
  bool _appliedLocally = false;

  Future<void> _run(Future<void> Function() action, {bool? applied}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      if (applied != null) _appliedLocally = applied;
    });
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final telemetry = controller.telemetry;
    final info = controller.info;
    final stage = telemetry?.guidedStage ?? GuidedStage.idle;
    final active = telemetry?.guidedActive ?? false;
    final complete = stage == GuidedStage.complete;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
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
                        Text(
                          'Guided setup',
                          style: Theme.of(context).textTheme.headlineMedium,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Teach the radar what empty, macro motion, static '
                          'presence, micro-motion and a cleared room look like '
                          'in this space. You control every sample.',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                  if (active) ...<Widget>[
                    const SizedBox(width: 12),
                    const VakaTag(
                      label: 'ACTIVE',
                      foreground: VakaPalette.fjord,
                      background: VakaPalette.fjordWash,
                    ),
                  ] else if (complete) ...<Widget>[
                    const SizedBox(width: 12),
                    const VakaTag(
                      label: 'COMPLETE',
                      foreground: VakaPalette.pine,
                      background: VakaPalette.pineWash,
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 20),
              if (active)
                _ActiveStageCard(
                  controller: controller,
                  telemetry: telemetry,
                  busy: _busy,
                  onStartSampling: () => _run(controller.guidedStartSampling),
                  onAdvance: () => _run(controller.guidedAdvance),
                  onCancel: () => _run(controller.guidedCancel, applied: false),
                )
              else if (complete)
                _CompleteCard(
                  telemetry: telemetry,
                  info: info,
                  busy: _busy,
                  applied: _appliedLocally,
                  onApply: () => _run(controller.guidedApply, applied: true),
                  onRestart: () => _run(controller.guidedStart, applied: false),
                )
              else ...<Widget>[
                _IntroReadiness(telemetry: telemetry, info: info),
                const SizedBox(height: 14),
                const _StepsCard(),
                const SizedBox(height: 14),
                const VakaNotice(
                  message:
                      'Each stage records only while sampling is on. Nothing '
                      'changes on the radar until you apply the profile.',
                  icon: Icons.touch_app_outlined,
                ),
                const SizedBox(height: 18),
                VakaPrimaryButton(
                  label: 'Begin guided setup',
                  icon: Icons.explore_rounded,
                  loading: _busy,
                  onPressed: () => _run(controller.guidedStart, applied: false),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _IntroReadiness extends StatelessWidget {
  const _IntroReadiness({required this.telemetry, required this.info});

  final TelemetryPacket? telemetry;
  final InfoPacket? info;

  @override
  Widget build(BuildContext context) {
    if (telemetry == null && info == null) return const SizedBox.shrink();
    final score = telemetry?.setupQualityScore ?? 0;
    final ready = telemetry?.deploymentReady ?? false;
    final quality = info?.setupQuality ?? '';
    final reason = info?.setupReason ?? '';
    final step = info?.setupStep ?? '';
    return VakaCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Expanded(child: MicroLabel('Setup readiness')),
              VakaTag(
                label: ready ? 'READY' : 'NEEDS WORK',
                foreground: ready ? VakaPalette.pine : VakaPalette.wheat,
                background: ready
                    ? VakaPalette.pineWash
                    : VakaPalette.wheatWash,
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Text(
                '$score',
                style: VakaType.mono(
                  size: 34,
                  weight: FontWeight.w500,
                  color: ready ? VakaPalette.pine : VakaPalette.ink,
                ),
              ),
              const SizedBox(width: 6),
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Text(
                  '/ 100',
                  style: VakaType.mono(size: 12, color: VakaPalette.inkFaint),
                ),
              ),
              const Spacer(),
              if (quality.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 5),
                  child: Text(
                    quality,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: score.clamp(0, 100) / 100.0,
              minHeight: 4,
              color: ready ? VakaPalette.pine : VakaPalette.fjord,
              backgroundColor: VakaPalette.hairline,
            ),
          ),
          if (reason.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            Text(reason, style: Theme.of(context).textTheme.bodySmall),
          ],
          if (step.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              'Next · $step',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: VakaPalette.ink,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StepsCard extends StatelessWidget {
  const _StepsCard();

  static const List<(String, String, String)>
  _steps = <(String, String, String)>[
    (
      '01',
      'Empty room',
      'Keep the room clear so the baseline and background CSI settle.',
    ),
    (
      '02',
      'Walk test',
      'Walk naturally across the sensing area, back and forth.',
    ),
    (
      '03',
      'Still test',
      'Stand or sit still inside the area for a few seconds.',
    ),
    (
      '04',
      'Micro-motion test',
      'Stay in place and make small movements — type, fidget or wave a hand.',
    ),
    (
      '05',
      'Clear test',
      'Leave the area completely and stay quiet outside the zone.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return VakaCard(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            'Five short stages',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 6),
          for (var i = 0; i < _steps.length; i++) ...<Widget>[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  SizedBox(
                    width: 30,
                    child: Text(
                      _steps[i].$1,
                      style: VakaType.mono(
                        size: 12,
                        color: VakaPalette.fjord,
                        weight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          _steps[i].$2,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          _steps[i].$3,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (i < _steps.length - 1) const Hairline(),
          ],
        ],
      ),
    );
  }
}

class _ActiveStageCard extends StatelessWidget {
  const _ActiveStageCard({
    required this.controller,
    required this.telemetry,
    required this.busy,
    required this.onStartSampling,
    required this.onAdvance,
    required this.onCancel,
  });

  final RadarController controller;
  final TelemetryPacket? telemetry;
  final bool busy;
  final VoidCallback onStartSampling;
  final VoidCallback onAdvance;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final stage = telemetry?.guidedStage ?? GuidedStage.idle;
    final sampling = telemetry?.guidedSampling ?? false;
    final baselineReady = telemetry?.baselineReady ?? false;
    final calibration = telemetry?.calibrationPercent ?? 0;
    final samples = telemetry?.guidedStageSamples ?? 0;
    final stageIndex = (stage.code - 1).clamp(0, 4);

    final instruction = switch (stage) {
      GuidedStage.emptyRoom =>
        'Keep the room empty while the baseline settles. Start sampling once '
            'calibration finishes.',
      GuidedStage.walkTest =>
        'Walk naturally across the sensing area — from one side to the other.',
      GuidedStage.stillTest =>
        'Stand or sit still inside the area. Keep your posture relaxed.',
      GuidedStage.microTest =>
        'Stay in place and make small local movements: type on a keyboard, '
            'fidget with your hands or wave a hand slowly.',
      GuidedStage.clearTest =>
        'Leave the area completely and stay quiet outside the sensing zone.',
      _ => 'Follow the instruction on screen.',
    };

    final canStartSampling = baselineReady && stage != GuidedStage.complete;
    final canAdvance = sampling && samples > 0 && baselineReady;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        VakaCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: MicroLabel(
                      'Stage ${stageIndex + 1} of 5',
                      color: VakaPalette.fjord,
                    ),
                  ),
                  if (sampling)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Container(
                          width: 6,
                          height: 6,
                          decoration: const BoxDecoration(
                            color: VakaPalette.falu,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'RECORDING',
                          style: VakaType.mono(
                            size: 10,
                            weight: FontWeight.w600,
                            color: VakaPalette.falu,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: 18),
              _StageProgress(currentIndex: stageIndex),
              const SizedBox(height: 24),
              Text(
                stage.label,
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 8),
              Text(instruction, style: Theme.of(context).textTheme.bodyLarge),
              const SizedBox(height: 20),
              if (!baselineReady) ...<Widget>[
                VakaNotice(
                  message:
                      'Waiting for the empty-room baseline — $calibration%. '
                      'Keep the room clear.',
                  icon: Icons.hourglass_top_rounded,
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: calibration.clamp(0, 100) / 100.0,
                    minHeight: 4,
                    backgroundColor: VakaPalette.hairline,
                  ),
                ),
                const SizedBox(height: 16),
              ],
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                decoration: BoxDecoration(
                  color: VakaPalette.paperMuted,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: VakaPalette.hairline),
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: MetricTile(
                        label: 'Samples',
                        value: '$samples',
                        color: sampling ? VakaPalette.falu : VakaPalette.ink,
                      ),
                    ),
                    Container(
                      width: 1,
                      height: 34,
                      margin: const EdgeInsets.symmetric(horizontal: 14),
                      color: VakaPalette.hairline,
                    ),
                    Expanded(
                      child: MetricTile(
                        label: 'Motion',
                        value: (telemetry?.motionScore ?? 0).toStringAsFixed(2),
                      ),
                    ),
                    Container(
                      width: 1,
                      height: 34,
                      margin: const EdgeInsets.symmetric(horizontal: 14),
                      color: VakaPalette.hairline,
                    ),
                    Expanded(
                      child: MetricTile(
                        label: 'Micro',
                        value: (telemetry?.microScore ?? 0).toStringAsFixed(2),
                        color: VakaPalette.wheat,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Text(
                sampling
                    ? 'Collect for a few steady seconds, then advance when ready.'
                    : 'Sampling is paused. Tap Start sampling when ready for this stage.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 18),
              if (!sampling)
                VakaPrimaryButton(
                  label: 'Start sampling',
                  icon: Icons.fiber_manual_record_rounded,
                  loading: busy,
                  onPressed: canStartSampling ? onStartSampling : null,
                )
              else ...<Widget>[
                VakaPrimaryButton(
                  label: 'Advance stage',
                  icon: Icons.arrow_forward_rounded,
                  loading: busy,
                  onPressed: canAdvance ? onAdvance : null,
                ),
                const SizedBox(height: 10),
                VakaOutlineButton(
                  label: 'Restart sampling',
                  icon: Icons.replay_rounded,
                  onPressed: busy ? null : onStartSampling,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        Center(
          child: TextButton(
            onPressed: busy ? null : onCancel,
            style: TextButton.styleFrom(foregroundColor: VakaPalette.inkSoft),
            child: const Text('Cancel guided setup'),
          ),
        ),
      ],
    );
  }
}

class _StageProgress extends StatelessWidget {
  const _StageProgress({required this.currentIndex});

  /// 0 = Empty, 1 = Walk, 2 = Still, 3 = Micro, 4 = Clear, 5 = Done.
  final int currentIndex;

  static const List<String> _labels = <String>[
    'Empty',
    'Walk',
    'Still',
    'Micro',
    'Clear',
    'Done',
  ];

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        for (var i = 0; i < _labels.length; i++) ...<Widget>[
          if (i > 0)
            Expanded(
              child: Container(
                height: 1.5,
                margin: const EdgeInsets.only(bottom: 20),
                color: i <= currentIndex
                    ? VakaPalette.fjord
                    : VakaPalette.hairlineStrong,
              ),
            ),
          _StageDot(
            index: i,
            label: _labels[i],
            current: i == currentIndex,
            done: i < currentIndex,
          ),
        ],
      ],
    );
  }
}

class _StageDot extends StatelessWidget {
  const _StageDot({
    required this.index,
    required this.label,
    required this.current,
    required this.done,
  });

  final int index;
  final String label;
  final bool current;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final color = current
        ? VakaPalette.fjord
        : done
        ? VakaPalette.pine
        : VakaPalette.paper;
    final border = current || done ? color : VakaPalette.hairlineStrong;
    return SizedBox(
      width: 40,
      child: Column(
        children: <Widget>[
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(color: border, width: 1.5),
            ),
            alignment: Alignment.center,
            child: done
                ? const Icon(
                    Icons.check_rounded,
                    size: 13,
                    color: VakaPalette.paper,
                  )
                : Text(
                    '${index + 1}',
                    style: VakaType.mono(
                      size: 10,
                      weight: FontWeight.w600,
                      color: current ? VakaPalette.paper : VakaPalette.inkFaint,
                    ),
                  ),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.visible,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: current || done ? VakaPalette.ink : VakaPalette.inkFaint,
              letterSpacing: 0.3,
              fontSize: 9,
            ),
          ),
        ],
      ),
    );
  }
}

class _CompleteCard extends StatelessWidget {
  const _CompleteCard({
    required this.telemetry,
    required this.info,
    required this.busy,
    required this.applied,
    required this.onApply,
    required this.onRestart,
  });

  final TelemetryPacket? telemetry;
  final InfoPacket? info;
  final bool busy;
  final bool applied;
  final VoidCallback onApply;
  final VoidCallback onRestart;

  @override
  Widget build(BuildContext context) {
    final t = telemetry;
    final mode = info?.guidedProfileMode ?? 'incomplete';
    final result = info?.guidedResult ?? 'incomplete';
    final suggestedMotion = t?.guidedSuggestedMotionThreshold ?? 0;
    final suggestedPresence = t?.guidedSuggestedPresenceEnter ?? 0;
    final suggestedMicro = t?.guidedSuggestedMicroEnter ?? 0;
    final motionContrast = t?.guidedMotionContrast ?? 0;
    final staticContrast = t?.guidedStaticContrast ?? 0;
    final microContrast = t?.guidedMicroContrast ?? 0;
    final rejected = mode == 'rejected' || mode == 'incomplete';
    final weak = result == 'weak';

    final resultTitle = switch (result) {
      'strong' => 'Strong profile',
      'good' => 'Good profile',
      'fair' => 'Fair profile',
      'motion_only' => 'Motion-only profile',
      'presence_only' => 'Presence + motion profile',
      'weak' => 'Weak contrast',
      _ => 'Incomplete profile',
    };
    final resultColor = switch (result) {
      'strong' || 'good' => VakaPalette.pine,
      'fair' || 'motion_only' || 'presence_only' => VakaPalette.fjord,
      'weak' => VakaPalette.falu,
      _ => VakaPalette.inkSoft,
    };
    final resultWash = switch (result) {
      'strong' || 'good' => VakaPalette.pineWash,
      'fair' || 'motion_only' || 'presence_only' => VakaPalette.fjordWash,
      'weak' => VakaPalette.faluWash,
      _ => VakaPalette.paperMuted,
    };
    final explanation = switch (mode) {
      'motion_only' =>
        'Static presence and micro-motion were hard to separate from the '
            'empty room, so only macro-motion thresholds will be tuned.',
      'presence_only' =>
        'Presence and macro-motion are usable, but micro-motion contrast was '
            'weak. Those thresholds stay at the profile default.',
      'rejected' =>
        'Motion contrast was too low. Make sure the room is clear, then run '
            'the walk test again with full steps across the area.',
      _ => switch (result) {
        'strong' || 'good' =>
          'This room separates walking, micro-motion and still presence well. '
              'The suggested profile is ready to apply.',
        'fair' =>
          'The profile is usable, but one activity band has a modest margin. '
              'Consider repeating the affected stage for a cleaner result.',
        _ =>
          'One or more stages are still missing samples. Run the setup again.',
      },
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        VakaCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Expanded(child: MicroLabel('Guided result')),
                  VakaTag(
                    label: result.toUpperCase().replaceAll('_', ' '),
                    foreground: resultColor,
                    background: resultWash,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                resultTitle,
                style: Theme.of(
                  context,
                ).textTheme.headlineMedium?.copyWith(color: resultColor),
              ),
              const SizedBox(height: 8),
              Text(explanation, style: Theme.of(context).textTheme.bodyMedium),
              const SizedBox(height: 18),
              const Hairline(),
              const SizedBox(height: 16),
              Row(
                children: <Widget>[
                  Expanded(
                    child: MetricTile(
                      label: 'Motion threshold',
                      value: suggestedMotion > 0
                          ? suggestedMotion.toStringAsFixed(2)
                          : '—',
                      color: VakaPalette.falu,
                    ),
                  ),
                  Expanded(
                    child: MetricTile(
                      label: 'Presence enter',
                      value: suggestedPresence > 0 && mode != 'motion_only'
                          ? suggestedPresence.toStringAsFixed(2)
                          : '—',
                      color: VakaPalette.fjord,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: <Widget>[
                  Expanded(
                    child: MetricTile(
                      label: 'Micro-motion enter',
                      value: suggestedMicro > 0
                          ? suggestedMicro.toStringAsFixed(2)
                          : 'default',
                      color: VakaPalette.wheat,
                    ),
                  ),
                  Expanded(
                    child: MetricTile(
                      label: 'Motion contrast',
                      value: motionContrast.toStringAsFixed(2),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: <Widget>[
                  Expanded(
                    child: MetricTile(
                      label: 'Static contrast',
                      value: staticContrast.toStringAsFixed(2),
                    ),
                  ),
                  Expanded(
                    child: MetricTile(
                      label: 'Micro contrast',
                      value: microContrast.toStringAsFixed(2),
                    ),
                  ),
                ],
              ),
              if (weak || rejected) ...<Widget>[
                const SizedBox(height: 16),
                VakaNotice(
                  message: weak
                      ? 'Contrast is too low for a reliable profile. Try again '
                            'in a quieter RF environment.'
                      : 'Profile suggestions are incomplete and cannot be '
                            'applied yet.',
                  icon: Icons.warning_amber_rounded,
                  foreground: VakaPalette.falu,
                  background: VakaPalette.faluWash,
                ),
              ],
              if (!applied && !rejected) ...<Widget>[
                const SizedBox(height: 16),
                const VakaNotice(
                  message:
                      'Applying replaces the current motion, micro-motion and '
                      'presence thresholds with the suggested values.',
                  icon: Icons.tune_rounded,
                ),
              ],
              const SizedBox(height: 18),
              VakaPrimaryButton(
                label: applied ? 'Profile applied' : 'Apply profile',
                icon: applied
                    ? Icons.check_rounded
                    : Icons.download_done_rounded,
                loading: busy,
                onPressed: applied || rejected ? null : onApply,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        VakaOutlineButton(
          label: 'Run setup again',
          icon: Icons.replay_rounded,
          onPressed: busy ? null : onRestart,
        ),
        const SizedBox(height: 12),
        Center(
          child: Text(
            'Thresholds stay editable at any time in Tune.',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: VakaPalette.inkFaint),
          ),
        ),
      ],
    );
  }
}
