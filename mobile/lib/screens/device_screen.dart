import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/radar_schema.dart';
import '../state/radar_controller.dart';
import '../theme/vaka_theme.dart';
import '../widgets/vaka_glyphs.dart';
import '../widgets/vaka_ui.dart';

class DeviceScreen extends StatefulWidget {
  const DeviceScreen({super.key, required this.controller});

  final RadarController controller;

  @override
  State<DeviceScreen> createState() => _DeviceScreenState();
}

class _DeviceScreenState extends State<DeviceScreen> {
  late final TextEditingController _annotationController;
  late final FocusNode _annotationFocus;
  late final TextEditingController _ssidController;
  late final TextEditingController _passController;
  bool _obscurePass = true;
  bool _savingWifi = false;
  String _lastAnnotation = '';

  @override
  void initState() {
    super.initState();
    _annotationController = TextEditingController();
    _annotationFocus = FocusNode();
    _ssidController = TextEditingController();
    _passController = TextEditingController();
    _lastAnnotation = widget.controller.info?.manualAnnotation ?? '';
    _annotationController.text = _lastAnnotation;
    widget.controller.addListener(_syncAnnotation);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncAnnotation);
    _annotationController.dispose();
    _annotationFocus.dispose();
    _ssidController.dispose();
    _passController.dispose();
    super.dispose();
  }

  Future<void> _saveWifi() async {
    final ssid = _ssidController.text.trim();
    final pass = _passController.text;
    if (ssid.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Enter your 2.4 GHz router Wi-Fi name (SSID).'),
            duration: Duration(seconds: 2),
          ),
        );
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _savingWifi = true);
    await widget.controller.setWifiCredentials(ssid, pass);
    if (mounted) {
      setState(() => _savingWifi = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('Wi-Fi saved ($ssid). Connecting…'),
            duration: const Duration(seconds: 3),
          ),
        );
    }
  }

  Future<void> _switchRole(WifiRole role) async {
    await widget.controller.setWifiRole(role);
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Role set to ${role.label}. Radar is rebooting (~1 s)…',
            ),
            duration: const Duration(seconds: 3),
          ),
        );
    }
  }

  Future<void> _saveCsv() async {
    final path = await widget.controller.saveCsvToDevice();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            path == null
                ? 'Could not write CSV file; use Copy CSV instead.'
                : 'Saved CSV -> $path',
          ),
          duration: const Duration(seconds: 4),
        ),
      );
  }

  Future<void> _copyCsv() async {
    final csv = widget.controller.exportCsvText();
    await Clipboard.setData(ClipboardData(text: csv));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            'Copied ${widget.controller.csvRowCount} CSV rows to clipboard.',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  void _syncAnnotation() {
    final latest = widget.controller.info?.manualAnnotation ?? '';
    if (latest == _lastAnnotation) return;
    _lastAnnotation = latest;
    if (!_annotationFocus.hasFocus && _annotationController.text != latest) {
      _annotationController.text = latest;
    }
  }

  Future<void> _saveAnnotation() async {
    final value = _annotationController.text.trim();
    _annotationFocus.unfocus();
    await widget.controller.setAnnotation(value);
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              value.isEmpty ? 'Annotation cleared' : 'Annotation saved: $value',
            ),
            duration: const Duration(seconds: 2),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final info = controller.info;
    final telemetry = controller.telemetry;
    final id = controller.connectedId ?? '';
    final shortId = id.length > 8 ? id.substring(id.length - 8) : id;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text('Device', style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: 6),
              Text(
                'Connection, placement readiness and the identity broadcast '
                'by the radar.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 20),
              VakaCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Container(
                          width: 46,
                          height: 46,
                          decoration: const BoxDecoration(
                            color: VakaPalette.fjordWash,
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: const VakaMark(size: 28),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                info?.deviceName.isNotEmpty == true
                                    ? info!.deviceName
                                    : controller.connectedName,
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                              const SizedBox(height: 3),
                              Text(
                                'BLE · MTU ${controller.negotiatedMtu} · ID $shortId',
                                style: VakaType.mono(
                                  size: 11,
                                  color: VakaPalette.inkFaint,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const VakaTag(
                          label: 'CONNECTED',
                          foreground: VakaPalette.pine,
                          background: VakaPalette.pineWash,
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    const Hairline(),
                    const SizedBox(height: 16),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: MetricTile(
                            label: 'Firmware',
                            value: info?.firmwareVersion.isNotEmpty == true
                                ? info!.firmwareVersion
                                : '—',
                          ),
                        ),
                        Expanded(
                          child: MetricTile(
                            label: 'Role',
                            value: info == null
                                ? '—'
                                : info.wifiRole == WifiRole.dedicatedAp
                                ? 'Dedicated AP'
                                : 'Sensor STA',
                          ),
                        ),
                        Expanded(
                          child: MetricTile(
                            label: 'Wi-Fi',
                            value:
                                (info?.wifiConnected ??
                                    telemetry?.wifiConnected ??
                                    false)
                                ? 'Online'
                                : 'Waiting',
                            color:
                                (info?.wifiConnected ??
                                    telemetry?.wifiConnected ??
                                    false)
                                ? VakaPalette.pine
                                : VakaPalette.wheat,
                          ),
                        ),
                      ],
                    ),
                    if (info != null && info.remoteAddr.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 14),
                      Row(
                        children: <Widget>[
                          const MicroLabel('Station address'),
                          const Spacer(),
                          Text(
                            info.remoteAddr,
                            style: VakaType.mono(
                              size: 12,
                              color: VakaPalette.inkSoft,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 14),
              _ReadinessCard(controller: controller),
              const SizedBox(height: 14),
              VakaCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            'Device role',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                        VakaTag(
                          label: info?.wifiRole == WifiRole.dedicatedAp
                              ? 'DEDICATED AP'
                              : 'SENSOR STA',
                          foreground: VakaPalette.fjord,
                          background: VakaPalette.fjordWash,
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Switch this ESP32 between sensing node and dedicated '
                      '50 Hz AP illuminator (saved in NVS; reboots automatically).',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: OutlinedButton(
                            onPressed: controller.isConnected &&
                                    info?.wifiRole != WifiRole.sensorSta
                                ? () => _switchRole(WifiRole.sensorSta)
                                : null,
                            child: const Text('Sensor STA'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: controller.isConnected &&
                                    info?.wifiRole != WifiRole.dedicatedAp
                                ? () => _switchRole(WifiRole.dedicatedAp)
                                : null,
                            child: const Text('Dedicated AP'),
                          ),
                        ),
                      ],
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
                        Expanded(
                          child: Text(
                            'CSV session logger',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                        VakaTag(
                          label: controller.csvRecording
                              ? 'RECORDING · ${controller.csvRowCount}'
                              : '${controller.csvRowCount} ROWS',
                          foreground: controller.csvRecording
                              ? VakaPalette.falu
                              : VakaPalette.inkSoft,
                          background: controller.csvRecording
                              ? VakaPalette.faluWash
                              : VakaPalette.paperMuted,
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Logs 10 Hz FSM scores, manual annotation, and shadow '
                      'Doppler/ML output on-phone (zero extra BLE traffic). '
                      'Use USB serial for raw IQ vectors.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: VakaPrimaryButton(
                            label: controller.csvRecording ? 'Stop' : 'Record',
                            icon: controller.csvRecording
                                ? Icons.stop_rounded
                                : Icons.fiber_manual_record_rounded,
                            onPressed: controller.csvRecording
                                ? controller.stopCsvRecording
                                : controller.startCsvRecording,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: OutlinedButton(
                            onPressed:
                                controller.csvRowCount > 0 ? _saveCsv : null,
                            child: const Text('Save CSV'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            onPressed:
                                controller.csvRowCount > 0 ? _copyCsv : null,
                            child: const Text('Copy CSV'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: controller.csvRowCount > 0
                              ? controller.clearCsvRecording
                              : null,
                          child: const Text('Clear'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              if (info?.wifiRole != WifiRole.dedicatedAp) ...<Widget>[
                VakaCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Text(
                        'Router Wi-Fi',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Connect the radar directly to a 2.4 GHz Wi-Fi router. '
                        'Credentials are saved in flash (NVS) across reboots.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: _ssidController,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(
                          labelText: 'Wi-Fi SSID (2.4 GHz)',
                          hintText: 'Your router name',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _passController,
                        obscureText: _obscurePass,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _saveWifi(),
                        decoration: InputDecoration(
                          labelText: 'Password',
                          hintText: 'Leave empty for open network',
                          suffixIcon: IconButton(
                            onPressed: () =>
                                setState(() => _obscurePass = !_obscurePass),
                            icon: Icon(
                              _obscurePass
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              size: 18,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      VakaPrimaryButton(
                        label: 'Save & connect',
                        icon: Icons.wifi_rounded,
                        loading: _savingWifi,
                        onPressed: controller.isConnected ? _saveWifi : null,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
              ],
              VakaCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            'Guided profile',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                        VakaTag(
                          label: _prettyToken(
                            info?.guidedProfileMode ?? 'incomplete',
                          ),
                          foreground: VakaPalette.fjord,
                          background: VakaPalette.fjordWash,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: MetricTile(
                            label: 'Profile mode',
                            value: _prettyToken(
                              info?.guidedProfileMode ?? 'incomplete',
                            ),
                          ),
                        ),
                        Expanded(
                          child: MetricTile(
                            label: 'Result',
                            value: _prettyToken(
                              info?.guidedResult ?? 'incomplete',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'The profile records how the radar was tuned in this '
                      'room. Run Guided setup to refresh it.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              VakaCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Text(
                      'Annotation',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Tag this placement or session. The label is stored on '
                      'the radar and included with serial debug output.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _annotationController,
                      focusNode: _annotationFocus,
                      maxLength: 23,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _saveAnnotation(),
                      decoration: const InputDecoration(
                        hintText: 'e.g. hallway_south',
                        counterStyle: TextStyle(
                          color: VakaPalette.inkFaint,
                          fontSize: 11,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    VakaOutlineButton(
                      label: 'Save annotation',
                      icon: Icons.label_outline_rounded,
                      onPressed: _saveAnnotation,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              VakaCard(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Text(
                      'Session',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Disconnecting releases the Bluetooth link. The radar '
                      'keeps sensing and advertises again for the next '
                      'connection.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 16),
                    VakaOutlineButton(
                      label: 'Disconnect',
                      icon: Icons.bluetooth_disabled_rounded,
                      foreground: VakaPalette.falu,
                      onPressed: controller.disconnect,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              const Center(
                child: MicroLabel(
                  'Vaka 1.0.0 · BLE GATT protocol v2',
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

class _ReadinessCard extends StatelessWidget {
  const _ReadinessCard({required this.controller});

  final RadarController controller;

  @override
  Widget build(BuildContext context) {
    final telemetry = controller.telemetry;
    final info = controller.info;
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
              Expanded(
                child: Text(
                  'Placement readiness',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              VakaTag(
                label: ready ? 'READY TO DEPLOY' : 'NOT READY',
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
                  size: 32,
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
                    _prettyToken(quality),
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
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const SizedBox(width: 84, child: MicroLabel('Limiter')),
                Expanded(
                  child: Text(
                    _prettyToken(reason),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: VakaPalette.ink,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (step.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const SizedBox(width: 84, child: MicroLabel('Next step')),
                Expanded(
                  child: Text(
                    step,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

String _prettyToken(String raw) {
  final cleaned = raw.replaceAll('_', ' ').trim();
  if (cleaned.isEmpty) return '—';
  return cleaned[0].toUpperCase() + cleaned.substring(1);
}
