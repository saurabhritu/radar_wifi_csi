import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/radar_schema.dart';

class DiscoveredRadar {
  const DiscoveredRadar({
    required this.id,
    required this.name,
    required this.rssi,
  });

  final String id;
  final String name;
  final int rssi;
}

/// Thin GATT client over `flutter_reactive_ble`, mirroring `ble_service.c`.
class RadarBleService {
  RadarBleService();

  FlutterReactiveBle? _bleInstance;
  FlutterReactiveBle get _ble => _bleInstance ??= FlutterReactiveBle();

  final Uuid _serviceUuid = Uuid.parse(RadarGatt.service);
  final Uuid _telemetryUuid = Uuid.parse(RadarGatt.telemetry);
  final Uuid _configUuid = Uuid.parse(RadarGatt.config);
  final Uuid _commandUuid = Uuid.parse(RadarGatt.command);
  final Uuid _amplitudeUuid = Uuid.parse(RadarGatt.amplitudes);
  final Uuid _infoUuid = Uuid.parse(RadarGatt.info);
  final Uuid _shadowUuid = Uuid.parse(RadarGatt.shadow);

  StreamSubscription<DiscoveredDevice>? _scanSub;
  StreamSubscription<ConnectionStateUpdate>? _connSub;
  StreamSubscription<List<int>>? _telemetrySub;
  StreamSubscription<List<int>>? _amplitudeSub;
  StreamSubscription<List<int>>? _shadowSub;
  bool _hasShadowChar = false;
  bool get hasShadowCharacteristic => _hasShadowChar;

  String? _connectedId;
  String? get connectedId => _connectedId;
  int _session = 0;

  Future<bool> ensurePermissions() async {
    if (kIsWeb) return false;
    if (Platform.isAndroid) {
      final statuses = await [
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
        Permission.locationWhenInUse,
      ].request();
      final scanGranted =
          statuses[Permission.bluetoothScan]?.isGranted ?? false;
      final connectGranted =
          statuses[Permission.bluetoothConnect]?.isGranted ?? false;
      return scanGranted && connectGranted;
    }
    // iOS presents the Bluetooth prompt from Info.plist usage strings.
    return true;
  }

  void startScan({
    required void Function(DiscoveredRadar device) onDevice,
    required void Function(Object error) onError,
  }) {
    stopScan();
    _scanSub = _ble
        .scanForDevices(
          withServices: [_serviceUuid],
          scanMode: ScanMode.lowLatency,
          requireLocationServicesEnabled: false,
        )
        .listen((device) {
          onDevice(
            DiscoveredRadar(
              id: device.id,
              name: device.name.isNotEmpty ? device.name : 'CSI-Radar',
              rssi: device.rssi,
            ),
          );
        }, onError: onError);
  }

  void stopScan() {
    _scanSub?.cancel();
    _scanSub = null;
  }

  QualifiedCharacteristic _char(String deviceId, Uuid uuid) {
    return QualifiedCharacteristic(
      serviceId: _serviceUuid,
      characteristicId: uuid,
      deviceId: deviceId,
    );
  }

  void connect({
    required String deviceId,
    required void Function(DeviceConnectionState state) onState,
    required void Function(int mtu) onReady,
    required void Function(TelemetryPacket packet) onTelemetry,
    required void Function(AmplitudeFrame frame) onAmplitude,
    void Function(ShadowTelemetry packet)? onShadow,
    void Function(bool available)? onShadowAvailability,
    required void Function(Object error) onError,
  }) {
    disconnect();
    final session = ++_session;
    _connSub = _ble
        .connectToDevice(
          id: deviceId,
          connectionTimeout: const Duration(seconds: 10),
        )
        .listen(
          (update) async {
            if (session != _session) return;
            onState(update.connectionState);
            if (update.connectionState == DeviceConnectionState.connected) {
              _connectedId = deviceId;
              var mtu = 23;
              try {
                await Future<void>.delayed(const Duration(milliseconds: 180));
                if (session != _session) return;
                if (!kIsWeb && Platform.isAndroid) {
                  try {
                    mtu = await _ble.requestMtu(deviceId: deviceId, mtu: 247);
                  } catch (error) {
                    debugPrint('Initial requestMtu failed: $error');
                  }
                }
                if (session != _session) return;
                await _ble.discoverAllServices(deviceId);
                if (!kIsWeb &&
                    Platform.isAndroid &&
                    mtu <= 23 &&
                    session == _session) {
                  await Future<void>.delayed(const Duration(milliseconds: 220));
                  if (session != _session) return;
                  try {
                    mtu = await _ble.requestMtu(deviceId: deviceId, mtu: 247);
                  } catch (error) {
                    debugPrint('Retry requestMtu failed: $error');
                  }
                }
                if (session != _session) return;
                final services = await _ble.getDiscoveredServices(deviceId);
                _hasShadowChar = services.any(
                  (svc) =>
                      svc.id == _serviceUuid &&
                      svc.characteristics.any((c) => c.id == _shadowUuid),
                );
              } catch (error) {
                debugPrint('Service discovery warning: $error');
              }
              if (session != _session) return;
              onShadowAvailability?.call(_hasShadowChar);
              _subscribeTelemetry(deviceId, onTelemetry, onError);
              _subscribeAmplitudes(deviceId, onAmplitude, onError);
              if (_hasShadowChar && onShadow != null) {
                _subscribeShadow(deviceId, onShadow);
              }
              onReady(mtu);
            } else if (update.connectionState ==
                DeviceConnectionState.disconnected) {
              _session++;
              _cleanupSubscriptions();
              _connectedId = null;
            }
          },
          onError: (Object error) {
            if (session != _session) return;
            _cleanupSubscriptions();
            _connectedId = null;
            onError(error);
          },
        );
  }

  void _subscribeTelemetry(
    String deviceId,
    void Function(TelemetryPacket packet) onPacket,
    void Function(Object error) onError,
  ) {
    _telemetrySub?.cancel();
    _telemetrySub = _ble
        .subscribeToCharacteristic(_char(deviceId, _telemetryUuid))
        .listen((bytes) {
          try {
            onPacket(TelemetryPacket.decode(Uint8List.fromList(bytes)));
          } catch (error) {
            onError(error);
          }
        }, onError: onError);
  }

  void _subscribeAmplitudes(
    String deviceId,
    void Function(AmplitudeFrame frame) onPacket,
    void Function(Object error) onError,
  ) {
    _amplitudeSub?.cancel();
    _amplitudeSub = _ble
        .subscribeToCharacteristic(_char(deviceId, _amplitudeUuid))
        .listen((bytes) {
          try {
            onPacket(AmplitudeFrame.decode(Uint8List.fromList(bytes)));
          } catch (error) {
            onError(error);
          }
        }, onError: onError);
  }

  void _subscribeShadow(
    String deviceId,
    void Function(ShadowTelemetry packet) onPacket,
  ) {
    _shadowSub?.cancel();
    _shadowSub = _ble
        .subscribeToCharacteristic(_char(deviceId, _shadowUuid))
        .listen(
          (bytes) {
            try {
              onPacket(ShadowTelemetry.decode(Uint8List.fromList(bytes)));
            } catch (error) {
              debugPrint('Shadow decode ignored: $error');
            }
          },
          onError: (Object error) {
            debugPrint('Shadow notify warning: $error');
          },
        );
  }

  void _cleanupSubscriptions() {
    _telemetrySub?.cancel();
    _telemetrySub = null;
    _amplitudeSub?.cancel();
    _amplitudeSub = null;
    _shadowSub?.cancel();
    _shadowSub = null;
    _hasShadowChar = false;
  }

  void disconnect() {
    _session++;
    _cleanupSubscriptions();
    _connSub?.cancel();
    _connSub = null;
    _connectedId = null;
  }

  Future<ConfigPacket> readConfig() async {
    final id = _connectedId!;
    final bytes = await _ble.readCharacteristic(_char(id, _configUuid));
    return ConfigPacket.decode(Uint8List.fromList(bytes));
  }

  Future<void> writeConfig(ConfigPacket config) async {
    final id = _connectedId!;
    await _ble.writeCharacteristicWithResponse(
      _char(id, _configUuid),
      value: config.encode(),
    );
  }

  Future<void> sendCommand(Uint8List command) async {
    final id = _connectedId!;
    await _ble.writeCharacteristicWithResponse(
      _char(id, _commandUuid),
      value: command,
    );
  }

  Future<InfoPacket> readInfo() async {
    final id = _connectedId!;
    final bytes = await _ble.readCharacteristic(_char(id, _infoUuid));
    return InfoPacket.decode(Uint8List.fromList(bytes));
  }

  Future<TelemetryPacket> readTelemetry() async {
    final id = _connectedId!;
    final bytes = await _ble.readCharacteristic(_char(id, _telemetryUuid));
    return TelemetryPacket.decode(Uint8List.fromList(bytes));
  }

  Future<AmplitudeFrame> readAmplitudes() async {
    final id = _connectedId!;
    final bytes = await _ble.readCharacteristic(_char(id, _amplitudeUuid));
    return AmplitudeFrame.decode(Uint8List.fromList(bytes));
  }

  Future<ShadowTelemetry?> readShadow() async {
    final id = _connectedId;
    if (id == null || !_hasShadowChar) return null;
    final bytes = await _ble.readCharacteristic(_char(id, _shadowUuid));
    return ShadowTelemetry.decode(Uint8List.fromList(bytes));
  }

  void dispose() {
    stopScan();
    disconnect();
  }
}
