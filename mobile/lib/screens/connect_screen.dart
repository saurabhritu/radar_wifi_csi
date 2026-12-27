import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../services/radar_ble_service.dart';
import '../state/radar_controller.dart';
import '../theme/vaka_theme.dart';
import '../widgets/vaka_glyphs.dart';
import '../widgets/vaka_ui.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key, required this.controller});

  final RadarController controller;

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  bool _hasScanned = false;
  late final TextEditingController _wsHostController;
  late final TextEditingController _mqttHostController;
  late final TextEditingController _mqttPortController;
  late final TextEditingController _mqttPrefixController;

  @override
  void initState() {
    super.initState();
    _wsHostController = TextEditingController(text: 'vaka.local');
    _mqttHostController = TextEditingController(text: 'test.mosquitto.org');
    _mqttPortController = TextEditingController(text: '1883');
    _mqttPrefixController = TextEditingController(text: 'vaka');
  }

  @override
  void dispose() {
    _wsHostController.dispose();
    _mqttHostController.dispose();
    _mqttPortController.dispose();
    _mqttPrefixController.dispose();
    super.dispose();
  }

  Future<void> _toggleScan() async {
    final controller = widget.controller;
    if (controller.isScanning) {
      controller.stopScan();
      return;
    }
    setState(() => _hasScanned = true);
    await controller.startScan();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final devices = controller.devices;
    return Scaffold(
      backgroundColor: VakaPalette.mist,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 540),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      _BrandBar(),
                      const SizedBox(height: 44),
                      Text(
                        'Presence sensing,\nwithout a camera.',
                        style: Theme.of(context).textTheme.displaySmall,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Vaka studies how Wi-Fi CSI shifts between two small '
                        'boards when a room is empty, someone is present, '
                        'micro-motion appears, or motion crosses the space.',
                        style: Theme.of(context).textTheme.bodyLarge,
                      ),
                      const SizedBox(height: 28),
                      const _PrincipleStrip(),
                      const SizedBox(height: 32),
                      if (controller.errorMessage != null) ...<Widget>[
                        VakaNotice(
                          message: controller.errorMessage!,
                          icon: Icons.error_outline_rounded,
                          foreground: VakaPalette.falu,
                          background: VakaPalette.faluWash,
                          action: controller.errorMessage == null
                              ? null
                              : TextButton(
                                  onPressed: controller.clearError,
                                  style: TextButton.styleFrom(
                                    foregroundColor: VakaPalette.falu,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                    minimumSize: const Size(0, 32),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  child: const Text('Dismiss'),
                                ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (controller.permissionDenied) ...<Widget>[
                        VakaNotice(
                          message:
                              'Bluetooth access is off. Enable it in system '
                              'settings to discover your radar.',
                          icon: Icons.bluetooth_disabled_rounded,
                          foreground: VakaPalette.wheat,
                          background: VakaPalette.wheatWash,
                          action: TextButton(
                            onPressed: openAppSettings,
                            style: TextButton.styleFrom(
                              foregroundColor: VakaPalette.ink,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              minimumSize: const Size(0, 32),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Text('Settings'),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (!controller.isScanning &&
                          controller.lastDeviceId != null)
                        _RememberedRadar(
                          name: controller.lastDeviceName ?? 'CSI-Radar',
                          busy: controller.isConnecting,
                          onConnect: controller.reconnectLast,
                        ),
                      if (!controller.isScanning &&
                          controller.lastDeviceId != null)
                        const SizedBox(height: 14),
                      VakaPrimaryButton(
                        label: controller.isScanning
                            ? 'Scanning for radar'
                            : controller.isConnecting
                            ? 'Connecting…'
                            : 'Scan for radar',
                        icon: controller.isScanning
                            ? null
                            : Icons.bluetooth_searching_rounded,
                        loading:
                            controller.isScanning || controller.isConnecting,
                        onPressed: controller.isConnecting ? null : _toggleScan,
                      ),
                      if (controller.isScanning) ...<Widget>[
                        const SizedBox(height: 10),
                        Center(
                          child: TextButton(
                            onPressed: controller.stopScan,
                            style: TextButton.styleFrom(
                              foregroundColor: VakaPalette.inkSoft,
                            ),
                            child: const Text('Stop scanning'),
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      VakaCard(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            const MicroLabel('Or connect over Wi-Fi (WebSocket)'),
                            const SizedBox(height: 10),
                            TextField(
                              controller: _wsHostController,
                              textInputAction: TextInputAction.done,
                              onSubmitted: (value) =>
                                  controller.connectWebSocket(value),
                              decoration: const InputDecoration(
                                labelText: 'Hostname or IP',
                                hintText: 'vaka.local',
                              ),
                            ),
                            const SizedBox(height: 10),
                            OutlinedButton.icon(
                              onPressed: controller.isConnecting
                                  ? null
                                  : () => controller.connectWebSocket(
                                        _wsHostController.text,
                                      ),
                              icon: const Icon(Icons.wifi_rounded, size: 18),
                              label: const Text('Connect via Wi-Fi'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      VakaCard(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            const MicroLabel('Or connect over MQTT'),
                            const SizedBox(height: 10),
                            TextField(
                              controller: _mqttHostController,
                              textInputAction: TextInputAction.next,
                              decoration: const InputDecoration(
                                labelText: 'Broker host / IP',
                                hintText: 'test.mosquitto.org',
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: <Widget>[
                                Expanded(
                                  child: TextField(
                                    controller: _mqttPortController,
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(
                                      labelText: 'Port',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  flex: 2,
                                  child: TextField(
                                    controller: _mqttPrefixController,
                                    decoration: const InputDecoration(
                                      labelText: 'Topic prefix',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            OutlinedButton.icon(
                              onPressed: controller.isConnecting
                                  ? null
                                  : () => controller.connectMqtt(
                                        host: _mqttHostController.text,
                                        port:
                                            int.tryParse(
                                              _mqttPortController.text.trim(),
                                            ) ??
                                            1883,
                                        topicPrefix: _mqttPrefixController.text,
                                      ),
                              icon: const Icon(Icons.hub_rounded, size: 18),
                              label: const Text('Connect via MQTT'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 22),
                      if (devices.isNotEmpty) ...<Widget>[
                        SectionHeader(
                          title: 'Nearby',
                          trailing: Text(
                            '${devices.length} found',
                            style: VakaType.mono(
                              size: 11,
                              color: VakaPalette.inkFaint,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        VakaCard(
                          padding: EdgeInsets.zero,
                          child: Column(
                            children: <Widget>[
                              for (
                                var i = 0;
                                i < devices.length;
                                i++
                              ) ...<Widget>[
                                if (i > 0) const Hairline(),
                                _RadarTile(
                                  device: devices[i],
                                  enabled: !controller.isConnecting,
                                  onTap: () => controller.connectTo(devices[i]),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ] else if (controller.isScanning) ...<Widget>[
                        const VakaCard(
                          padding: EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 28,
                          ),
                          child: _ScanningPlaceholder(),
                        ),
                      ] else if (_hasScanned) ...<Widget>[
                        const VakaCard(
                          padding: EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 24,
                          ),
                          child: _NoRadarPlaceholder(),
                        ),
                      ],
                      const SizedBox(height: 32),
                      const Center(
                        child: MicroLabel(
                          'Bluetooth Low Energy  ·  No cloud  ·  No camera',
                          color: VakaPalette.inkFaint,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _BrandBar extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        const VakaMark(size: 38),
        const SizedBox(width: 10),
        Text(
          'Vaka',
          style: Theme.of(
            context,
          ).textTheme.titleLarge?.copyWith(fontSize: 22, letterSpacing: -0.3),
        ),
        const Spacer(),
        const VakaTag(
          label: 'BETA 1.0',
          foreground: VakaPalette.fjord,
          background: VakaPalette.fjordWash,
        ),
      ],
    );
  }
}

class _PrincipleStrip extends StatelessWidget {
  const _PrincipleStrip();

  @override
  Widget build(BuildContext context) {
    const items = <(String, String)>[
      ('01', 'Sense'),
      ('02', 'Tune'),
      ('03', 'Deploy'),
    ];
    return Column(
      children: <Widget>[
        const Hairline(color: VakaPalette.hairlineStrong),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            for (var i = 0; i < items.length; i++) ...<Widget>[
              if (i > 0)
                Container(
                  width: 1,
                  height: 26,
                  margin: const EdgeInsets.symmetric(horizontal: 16),
                  color: VakaPalette.hairline,
                ),
              Expanded(
                child: Row(
                  children: <Widget>[
                    Text(
                      items[i].$1,
                      style: VakaType.mono(size: 11, color: VakaPalette.fjord),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        items[i].$2,
                        style: Theme.of(context).textTheme.titleSmall,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        const Hairline(color: VakaPalette.hairlineStrong),
      ],
    );
  }
}

class _RememberedRadar extends StatelessWidget {
  const _RememberedRadar({
    required this.name,
    required this.busy,
    required this.onConnect,
  });

  final String name;
  final bool busy;
  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) {
    return VakaCard(
      onTap: busy ? null : onConnect,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
      color: VakaPalette.paper,
      child: Row(
        children: <Widget>[
          Container(
            width: 40,
            height: 40,
            decoration: const BoxDecoration(
              color: VakaPalette.pineWash,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: const Icon(
              Icons.history_rounded,
              size: 19,
              color: VakaPalette.pine,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const MicroLabel('Last radar'),
                const SizedBox(height: 4),
                Text(name, style: Theme.of(context).textTheme.titleMedium),
              ],
            ),
          ),
          const Icon(
            Icons.arrow_forward_rounded,
            size: 18,
            color: VakaPalette.inkSoft,
          ),
        ],
      ),
    );
  }
}

class _RadarTile extends StatelessWidget {
  const _RadarTile({
    required this.device,
    required this.enabled,
    required this.onTap,
  });

  final DiscoveredRadar device;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final shortId = device.id.length > 8
        ? device.id.substring(device.id.length - 8)
        : device.id;
    return InkWell(
      onTap: enabled ? onTap : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
        child: Row(
          children: <Widget>[
            Container(
              width: 42,
              height: 42,
              decoration: const BoxDecoration(
                color: VakaPalette.fjordWash,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: const VakaMark(size: 26),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    device.name,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'ID · $shortId',
                    style: VakaType.mono(size: 11, color: VakaPalette.inkFaint),
                  ),
                ],
              ),
            ),
            _RssiBars(rssi: device.rssi),
            const SizedBox(width: 8),
            Text(
              '${device.rssi}',
              style: VakaType.mono(size: 11, color: VakaPalette.inkSoft),
            ),
            const SizedBox(width: 6),
            const Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: VakaPalette.inkFaint,
            ),
          ],
        ),
      ),
    );
  }
}

class _RssiBars extends StatelessWidget {
  const _RssiBars({required this.rssi});

  final int rssi;

  @override
  Widget build(BuildContext context) {
    final active = rssi >= -60
        ? 4
        : rssi >= -70
        ? 3
        : rssi >= -82
        ? 2
        : 1;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (var i = 0; i < 4; i++)
          Container(
            width: 3,
            height: 6.0 + i * 3.0,
            margin: const EdgeInsets.only(left: 2),
            decoration: BoxDecoration(
              color: i < active
                  ? VakaPalette.fjord
                  : VakaPalette.hairlineStrong,
              borderRadius: BorderRadius.circular(1.5),
            ),
          ),
      ],
    );
  }
}

class _ScanningPlaceholder extends StatelessWidget {
  const _ScanningPlaceholder();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        const SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        const SizedBox(height: 16),
        Text(
          'Listening for CSI-Radar',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        Text(
          'Keep the board powered and within a few metres.',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _NoRadarPlaceholder extends StatelessWidget {
  const _NoRadarPlaceholder();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        const Icon(
          Icons.sensors_off_rounded,
          size: 26,
          color: VakaPalette.inkFaint,
        ),
        const SizedBox(height: 12),
        Text(
          'No radar answered',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        Text(
          'Check that the board is running the Vaka firmware, then scan '
          'again a little closer.',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}
