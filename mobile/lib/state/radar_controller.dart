import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File, Platform, Socket, WebSocket;

import 'package:flutter/foundation.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/radar_schema.dart';
import '../services/radar_ble_service.dart';

class ScoreSample {
  const ScoreSample({
    required this.motion,
    required this.micro,
    required this.occupancy,
    required this.stability,
  });

  final double motion;
  final double micro;
  final double occupancy;
  final double stability;
}

enum ConnectionPhase { idle, scanning, connecting, connected }

class RadarController extends ChangeNotifier {
  RadarController({RadarBleService? service})
    : _service = service ?? RadarBleService() {
    _loadRememberedDevice();
  }

  final RadarBleService _service;

  ConnectionPhase _phase = ConnectionPhase.idle;
  ConnectionPhase get phase => _phase;

  final Map<String, DiscoveredRadar> _devicesById = {};
  List<DiscoveredRadar> get devices {
    final list = _devicesById.values.toList();
    list.sort((a, b) => b.rssi.compareTo(a.rssi));
    return list;
  }

  bool get isScanning => _phase == ConnectionPhase.scanning;
  bool get isConnecting => _phase == ConnectionPhase.connecting;
  bool get isConnected => _phase == ConnectionPhase.connected;

  String? _connectedId;
  String? get connectedId => _connectedId;
  String? _connectedName;
  String get connectedName => _connectedName ?? 'CSI-Radar';

  String? _lastDeviceId;
  String? _lastDeviceName;
  String? get lastDeviceId => _lastDeviceId;
  String? get lastDeviceName => _lastDeviceName;

  String? _errorMessage;
  String? get errorMessage => _errorMessage;
  bool _permissionDenied = false;
  bool get permissionDenied => _permissionDenied;

  TelemetryPacket? _telemetry;
  TelemetryPacket? get telemetry => _telemetry;
  ConfigPacket? _config;
  ConfigPacket? get config => _config;
  InfoPacket? _info;
  InfoPacket? get info => _info;
  AmplitudeFrame? _amplitude;
  AmplitudeFrame? get amplitude => _amplitude;
  ShadowTelemetry? _shadow;
  ShadowTelemetry? get shadow => _shadow;
  bool _shadowAvailable = false;
  bool get shadowAvailable => _shadowAvailable;
  int _shadowTotalCount = 0;
  int _shadowAgreeCount = 0;
  int _lastShadowInfSeen = -1;
  int get shadowSamples => _shadowTotalCount;
  double get shadowAgreementRate =>
      _shadowTotalCount == 0 ? 0.0 : _shadowAgreeCount / _shadowTotalCount;

  // On-phone CSV session recorder (dependency-free).
  static const String _csvHeader =
      'timestamp_iso,manual_annotation,fsm_state,motion_score,micro_score,'
      'occupancy_score,stability_score,packet_rate_hz,rssi_avg,'
      'baseline_ready,calibration_pct,ml_state,ml_confidence,states_agree,'
      'breathing_bpm,doppler_breath_power,doppler_micro_power,'
      'doppler_macro_power,phase_var';
  final List<String> _csvRows = <String>[];
  bool _csvRecording = false;
  bool get csvRecording => _csvRecording;
  int get csvRowCount => _csvRows.length;

  // Optional WebSocket backend client (`ws://vaka.local/ws`, same UI).
  WebSocket? _ws;
  StreamSubscription<dynamic>? _wsSub;
  bool _wsConnected = false;
  bool get isWebSocket => _wsConnected;
  String _wsHost = 'vaka.local';
  String get wsHost => _wsHost;

  // Optional zero-dependency MQTT 3.1.1 client (same UI).
  Socket? _mqttSocket;
  StreamSubscription<Uint8List>? _mqttSub;
  Timer? _mqttPingTimer;
  final List<int> _mqttBuf = <int>[];
  bool _mqttConnected = false;
  bool get isMqtt => _mqttConnected;
  bool get isRemoteStream => _wsConnected || _mqttConnected;
  String _mqttHost = 'test.mosquitto.org';
  String get mqttHost => _mqttHost;
  int _mqttPort = 1883;
  String _mqttPrefix = 'vaka';
  bool _waveformEnabled = true;
  bool get waveformEnabled => _waveformEnabled;

  final List<AmplitudeFrame> _amplitudeHistory = [];
  List<AmplitudeFrame> get amplitudeHistory =>
      List.unmodifiable(_amplitudeHistory);

  final List<ScoreSample> _scoreHistory = [];
  List<ScoreSample> get scoreHistory => List.unmodifiable(_scoreHistory);

  DateTime? _lastTelemetryAt;
  DateTime? get lastTelemetryAt => _lastTelemetryAt;
  DateTime? _lastAmplitudeAt;
  DateTime? get lastAmplitudeAt => _lastAmplitudeAt;
  DateTime? _lastShadowAt;
  DateTime? get lastShadowAt => _lastShadowAt;
  int _negotiatedMtu = 23;
  int get negotiatedMtu => _negotiatedMtu;

  Timer? _pollTimer;
  Timer? _stalenessTimer;
  Timer? _scanTimer;
  Timer? _connectTimer;
  bool _pollBusy = false;
  int _pollTick = 0;
  bool _disposed = false;

  bool get telemetryFresh {
    final last = _lastTelemetryAt;
    if (last == null) return false;
    return DateTime.now().difference(last).inSeconds < 3;
  }

  bool get amplitudeFresh {
    final last = _lastAmplitudeAt;
    if (last == null) return false;
    return DateTime.now().difference(last).inSeconds < 4;
  }

  bool get shadowFresh {
    final last = _lastShadowAt;
    if (last == null) return false;
    return DateTime.now().difference(last).inSeconds < 4;
  }

  Future<void> _loadRememberedDevice() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _lastDeviceId = prefs.getString('last_device_id');
      _lastDeviceName = prefs.getString('last_device_name');
      if (!_disposed) notifyListeners();
    } catch (_) {
      // Preferences are a convenience only.
    }
  }

  Future<void> _rememberDevice(String id, String name) async {
    _lastDeviceId = id;
    _lastDeviceName = name;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('last_device_id', id);
      await prefs.setString('last_device_name', name);
    } catch (_) {
      // Ignore storage failures.
    }
  }

  void clearError() {
    if (_errorMessage == null) return;
    _errorMessage = null;
    notifyListeners();
  }

  Future<void> startScan() async {
    if (isConnected || isConnecting) return;
    _errorMessage = null;
    _permissionDenied = false;
    final granted = await _service.ensurePermissions();
    if (_disposed) return;
    if (!granted) {
      _permissionDenied = true;
      _errorMessage =
          'Bluetooth permission is required to find your radar. Enable it in system settings.';
      _phase = ConnectionPhase.idle;
      notifyListeners();
      return;
    }
    _devicesById.clear();
    _phase = ConnectionPhase.scanning;
    notifyListeners();
    _scanTimer?.cancel();
    _scanTimer = Timer(const Duration(seconds: 14), () {
      if (!_disposed && _phase == ConnectionPhase.scanning) {
        stopScan();
      }
    });
    _service.startScan(
      onDevice: (device) {
        final existing = _devicesById[device.id];
        if (existing == null ||
            existing.rssi != device.rssi ||
            existing.name != device.name) {
          _devicesById[device.id] = device;
          notifyListeners();
        }
      },
      onError: (error) {
        _errorMessage = 'Scan failed: $error';
        notifyListeners();
      },
    );
  }

  void stopScan() {
    _scanTimer?.cancel();
    _scanTimer = null;
    _service.stopScan();
    if (_phase == ConnectionPhase.scanning) {
      _phase = ConnectionPhase.idle;
      notifyListeners();
    }
  }

  Future<void> connectTo(DiscoveredRadar device) async {
    if (isConnected || isConnecting) return;
    stopScan();
    _errorMessage = null;
    _phase = ConnectionPhase.connecting;
    _connectedName = device.name;
    notifyListeners();
    _connectTimer?.cancel();
    _connectTimer = Timer(const Duration(seconds: 14), () {
      if (_disposed || _phase != ConnectionPhase.connecting) return;
      _service.disconnect();
      _phase = ConnectionPhase.idle;
      _connectedId = null;
      _errorMessage =
          'Could not reach ${device.name}. Move closer and try again.';
      notifyListeners();
    });

    _service.connect(
      deviceId: device.id,
      onState: (state) {
        if (_disposed) return;
        if (state == DeviceConnectionState.disconnected &&
            (_phase == ConnectionPhase.connected ||
                _phase == ConnectionPhase.connecting)) {
          _handleDisconnected(
            wasConnected: _phase == ConnectionPhase.connected,
          );
        }
      },
      onReady: (mtu) async {
        if (_disposed) return;
        _connectTimer?.cancel();
        _connectTimer = null;
        _connectedId = device.id;
        _connectedName = device.name;
        _negotiatedMtu = mtu;
        _phase = ConnectionPhase.connected;
        _telemetry = null;
        _config = null;
        _info = null;
        _amplitude = null;
        _shadow = null;
        _shadowTotalCount = 0;
        _shadowAgreeCount = 0;
        _lastShadowInfSeen = -1;
        _amplitudeHistory.clear();
        _scoreHistory.clear();
        _lastTelemetryAt = null;
        _lastAmplitudeAt = null;
        _lastShadowAt = null;
        _startTimers();
        notifyListeners();
        await _rememberDevice(device.id, device.name);
        await Future.wait([
          _refreshConfig(silent: true),
          _refreshInfo(silent: true),
        ]);
      },
      onTelemetry: _handleTelemetry,
      onAmplitude: _handleAmplitude,
      onShadow: _handleShadow,
      onShadowAvailability: (available) {
        if (_disposed) return;
        _shadowAvailable = available;
        notifyListeners();
      },
      onError: (error) {
        if (_disposed) return;
        _connectTimer?.cancel();
        _connectTimer = null;
        if (_phase == ConnectionPhase.connecting) {
          _service.disconnect();
          _phase = ConnectionPhase.idle;
          _connectedId = null;
          _errorMessage = 'Could not connect: $error';
        } else {
          _errorMessage = 'Bluetooth error: $error';
        }
        notifyListeners();
      },
    );
  }

  Future<void> reconnectLast() async {
    final id = _lastDeviceId;
    if (id == null) return;
    await connectTo(
      DiscoveredRadar(id: id, name: _lastDeviceName ?? 'CSI-Radar', rssi: -127),
    );
  }

  Future<void> connectWebSocket(String host) async {
    if (isConnected || isConnecting) return;
    stopScan();
    final clean = host.trim().isEmpty ? 'vaka.local' : host.trim();
    final url = clean.startsWith('ws://') || clean.startsWith('wss://')
        ? clean
        : 'ws://$clean/ws';
    _wsHost = clean;
    _errorMessage = null;
    _phase = ConnectionPhase.connecting;
    _connectedName = 'Vaka Wi-Fi';
    notifyListeners();
    try {
      final socket = await WebSocket.connect(
        url,
      ).timeout(const Duration(seconds: 12));
      if (_disposed) {
        await socket.close();
        return;
      }
      _ws = socket;
      _wsConnected = true;
      _connectedId = url;
      _phase = ConnectionPhase.connected;
      _shadowAvailable = true;
      _waveformEnabled = true;
      _telemetry = null;
      _shadow = null;
      _info = null;
      _config = ConfigPacket.defaults();
      _scoreHistory.clear();
      _lastTelemetryAt = null;
      _lastShadowAt = null;
      _wsSub?.cancel();
      _wsSub = socket.listen(
        _handleWsMessage,
        onDone: () {
          if (_wsConnected && !_disposed) {
            _handleWsClosed('WebSocket connection closed.');
          }
        },
        onError: (Object error) {
          if (_wsConnected && !_disposed) {
            _handleWsClosed('WebSocket error: $error');
          }
        },
      );
      notifyListeners();
    } catch (error) {
      if (_disposed) return;
      _ws = null;
      _wsConnected = false;
      _phase = ConnectionPhase.idle;
      _errorMessage = 'Could not reach $url: $error';
      notifyListeners();
    }
  }

  void _handleWsClosed(String message) {
    _wsSub?.cancel();
    _wsSub = null;
    _ws = null;
    _wsConnected = false;
    _phase = ConnectionPhase.idle;
    _connectedId = null;
    _errorMessage = message;
    notifyListeners();
  }

  void _handleWsMessage(dynamic raw) {
    if (_disposed || raw is! String) return;
    try {
      final map = json.decode(raw) as Map<String, dynamic>;
      final fsm = PresenceState.fromCode(_wsStateCode(map['fsm'] as String?));
      final ml = PresenceState.fromCode(_wsStateCode(map['ml'] as String?));
      final baseline = map['baseline'] == true;
      final detect = map['detect'] == true;
      final calPct = (map['cal_pct'] as num?)?.toInt() ?? 0;
      final flags =
          (detect ? TelemetryFlags.detectionEnabled : 0) |
          (baseline ? TelemetryFlags.baselineReady : 0) |
          TelemetryFlags.wifiConnected;
      final telem = TelemetryPacket(
        version: RadarGatt.protocolVersion,
        presenceState: fsm,
        calibrationPercent: calPct,
        numSubcarriers: (map['num_sc'] as num?)?.toInt() ?? 0,
        validSubcarriers: (map['valid_sc'] as num?)?.toInt() ?? 0,
        flags: flags,
        guidedStage: GuidedStage.idle,
        setupQualityScore: 0,
        motionScore: (map['motion'] as num?)?.toDouble() ?? 0.0,
        occupancyScore: (map['occ'] as num?)?.toDouble() ?? 0.0,
        microScore: (map['micro'] as num?)?.toDouble() ?? 0.0,
        stabilityScore: (map['stab'] as num?)?.toDouble() ?? 0.0,
        packetRateHz: (map['rate_hz'] as num?)?.toDouble() ?? 0.0,
        rssiAvg: (map['rssi'] as num?)?.toDouble() ?? -127.0,
        motionEnergy: 0.0,
        occupancyEnergy: 0.0,
        microEnergy: 0.0,
        motionThreshold: _config?.motionThreshold ?? 1.05,
        microThreshold: _config?.microEnter ?? 1.11,
        processedFrameCount: (map['ts_us'] as num?)?.toInt() ?? 0,
        stateEventCount: 0,
        guidedStageSamples: 0,
        queueDrops: 0,
        guidedSuggestedMotionThreshold: 0.0,
        guidedSuggestedPresenceEnter: 0.0,
        guidedSuggestedMicroEnter: 0.0,
        guidedMotionContrast: 0.0,
        guidedStaticContrast: 0.0,
        guidedMicroContrast: 0.0,
      );
      final shFlags =
          ((map['sh_ready'] == true) ? ShadowFlags.ready : 0) |
          ((map['breath_ready'] == true) ? ShadowFlags.breathReady : 0) |
          ((map['trained'] == true) ? ShadowFlags.trained : 0) |
          ((map['agree'] == true) ? ShadowFlags.agree : 0);
      final sh = ShadowTelemetry(
        version: RadarGatt.shadowProtocolVersion,
        mlState: ml,
        fsmState: fsm,
        flags: shFlags,
        mlConfidence: (map['ml_conf'] as num?)?.toDouble() ?? 0.0,
        dopplerBreathPower: (map['d_breath'] as num?)?.toDouble() ?? 0.0,
        dopplerMicroPower: (map['d_micro'] as num?)?.toDouble() ?? 0.0,
        dopplerMacroPower: (map['d_macro'] as num?)?.toDouble() ?? 0.0,
        breathingBpm: (map['bpm'] as num?)?.toDouble() ?? 0.0,
        breathPeakRatio: 0.0,
        phaseVar: (map['ph_var'] as num?)?.toDouble() ?? 0.0,
        inferenceCount: (map['inf_cnt'] as num?)?.toInt() ?? 0,
      );
      _info = InfoPacket(
        version: RadarGatt.protocolVersion,
        wifiRole: (map['role'] == 'dedicated_ap')
            ? WifiRole.dedicatedAp
            : WifiRole.sensorSta,
        wifiConnected: true,
        firmwareVersion: 'ws',
        deviceName: 'Vaka Wi-Fi',
        remoteAddr: (map['ip'] as String?) ?? _wsHost,
        setupQuality: 'live',
        setupStep: '',
        setupReason: '',
        guidedProfileMode: 'ws',
        guidedResult: 'ws',
        manualAnnotation: (map['truth'] as String?) ?? 'none',
      );
      _config = (_config ?? ConfigPacket.defaults()).copyWith(
        detectionEnabled: detect,
      );
      final rawAmps = map['amps'];
      if (rawAmps is List && rawAmps.isNotEmpty) {
        final amps = rawAmps
            .map((e) => (e as num).toDouble())
            .toList(growable: false);
        _handleAmplitude(
          AmplitudeFrame(
            version: RadarGatt.protocolVersion,
            seq: (map['inf_cnt'] as num?)?.toInt() ?? 0,
            count: amps.length,
            validSubcarriers: (map['valid_sc'] as num?)?.toInt() ?? 0,
            amplitudes: amps,
          ),
        );
      }
      _handleShadow(sh);
      _handleTelemetry(telem);
    } catch (_) {
      // Ignore malformed JSON frames.
    }
  }

  static int _wsStateCode(String? label) => switch (label) {
    'presence' => 1,
    'micro_motion' => 2,
    'motion' => 3,
    _ => 0,
  };

  void _sendWsCmd(String cmd) {
    final socket = _ws;
    if (!_wsConnected || socket == null) return;
    socket.add(cmd);
  }

  void _sendRemoteCmd(String cmd) {
    if (_wsConnected) {
      _sendWsCmd(cmd);
    } else if (_mqttConnected) {
      _mqttPublish('$_mqttPrefix/cmd', cmd);
    }
  }

  Future<void> setWaveformStream(bool enabled) async {
    _waveformEnabled = enabled;
    _sendRemoteCmd(enabled ? 'amps:1' : 'amps:0');
    notifyListeners();
  }

  List<int> _mqttVarLen(int value) {
    final out = <int>[];
    var v = value;
    do {
      var b = v % 128;
      v ~/= 128;
      if (v > 0) b |= 0x80;
      out.add(b);
    } while (v > 0);
    return out;
  }

  List<int> _mqttStr(String s) {
    final bytes = utf8.encode(s);
    return <int>[(bytes.length >> 8) & 0xFF, bytes.length & 0xFF, ...bytes];
  }

  void _mqttPublish(String topic, String payload) {
    final sock = _mqttSocket;
    if (sock == null || !_mqttConnected) return;
    final body = <int>[..._mqttStr(topic), ...utf8.encode(payload)];
    sock.add(<int>[0x30, ..._mqttVarLen(body.length), ...body]);
  }

  Future<void> connectMqtt({
    required String host,
    int port = 1883,
    String topicPrefix = 'vaka',
  }) async {
    if (isConnected || isConnecting) return;
    stopScan();
    final cleanHost = host.trim().isEmpty ? 'test.mosquitto.org' : host.trim();
    final cleanPrefix =
        topicPrefix.trim().isEmpty ? 'vaka' : topicPrefix.trim();
    _mqttHost = cleanHost;
    _mqttPort = port.clamp(1, 65535);
    _mqttPrefix = cleanPrefix;
    _errorMessage = null;
    _phase = ConnectionPhase.connecting;
    _connectedName = 'Vaka MQTT';
    notifyListeners();
    try {
      final sock = await Socket.connect(
        cleanHost,
        _mqttPort,
        timeout: const Duration(seconds: 10),
      );
      if (_disposed) {
        sock.destroy();
        return;
      }
      _mqttSocket = sock;
      _mqttBuf.clear();
      final cid = 'vaka-app-${DateTime.now().millisecondsSinceEpoch}';
      final connBody = <int>[
        ..._mqttStr('MQTT'),
        0x04,
        0x02,
        0x00,
        30,
        ..._mqttStr(cid),
      ];
      sock.add(<int>[0x10, ..._mqttVarLen(connBody.length), ...connBody]);
      final subTopic = '$cleanPrefix/telemetry';
      final subBody = <int>[0x00, 0x01, ..._mqttStr(subTopic), 0x00];
      sock.add(<int>[0x82, ..._mqttVarLen(subBody.length), ...subBody]);

      _mqttConnected = true;
      _connectedId = 'mqtt://$cleanHost:$_mqttPort/$cleanPrefix';
      _phase = ConnectionPhase.connected;
      _shadowAvailable = true;
      _waveformEnabled = false;
      _telemetry = null;
      _shadow = null;
      _info = null;
      _amplitude = null;
      _amplitudeHistory.clear();
      _config = ConfigPacket.defaults();
      _scoreHistory.clear();
      _lastTelemetryAt = null;
      _lastShadowAt = null;

      _mqttSub?.cancel();
      _mqttSub = sock.listen(
        _onMqttBytes,
        onDone: () {
          if (_mqttConnected && !_disposed) {
            _handleMqttClosed('MQTT connection closed.');
          }
        },
        onError: (Object error) {
          if (_mqttConnected && !_disposed) {
            _handleMqttClosed('MQTT error: $error');
          }
        },
      );
      _mqttPingTimer?.cancel();
      _mqttPingTimer = Timer.periodic(const Duration(seconds: 15), (_) {
        if (_mqttConnected && _mqttSocket != null) {
          _mqttSocket!.add(const <int>[0xC0, 0x00]);
        }
      });
      notifyListeners();
    } catch (error) {
      if (_disposed) return;
      _mqttSocket?.destroy();
      _mqttSocket = null;
      _mqttConnected = false;
      _phase = ConnectionPhase.idle;
      _errorMessage = 'Could not reach MQTT $cleanHost:$_mqttPort: $error';
      notifyListeners();
    }
  }

  void _onMqttBytes(Uint8List chunk) {
    _mqttBuf.addAll(chunk);
    while (_mqttBuf.length >= 2) {
      final ptype = _mqttBuf[0] & 0xF0;
      var idx = 1;
      var mult = 1;
      var rem = 0;
      var complete = false;
      while (idx < _mqttBuf.length) {
        final digit = _mqttBuf[idx++];
        rem += (digit & 0x7F) * mult;
        mult *= 128;
        if ((digit & 0x80) == 0) {
          complete = true;
          break;
        }
      }
      if (!complete || idx + rem > _mqttBuf.length) {
        break;
      }
      final body = Uint8List.fromList(_mqttBuf.sublist(idx, idx + rem));
      _mqttBuf.removeRange(0, idx + rem);
      if (ptype == 0x30 && body.length >= 2) {
        final tlen = (body[0] << 8) | body[1];
        if (2 + tlen <= body.length) {
          final payload = utf8.decode(
            body.sublist(2 + tlen),
            allowMalformed: true,
          );
          _handleWsMessage(payload);
        }
      }
    }
  }

  void _handleMqttClosed(String message) {
    _mqttPingTimer?.cancel();
    _mqttPingTimer = null;
    _mqttSub?.cancel();
    _mqttSub = null;
    _mqttSocket?.destroy();
    _mqttSocket = null;
    _mqttConnected = false;
    _phase = ConnectionPhase.idle;
    _connectedId = null;
    _errorMessage = message;
    notifyListeners();
  }

  void _handleDisconnected({required bool wasConnected}) {
    _connectTimer?.cancel();
    _connectTimer = null;
    _pollTimer?.cancel();
    _stalenessTimer?.cancel();
    _pollTimer = null;
    _stalenessTimer = null;
    _phase = ConnectionPhase.idle;
    _connectedId = null;
    _lastTelemetryAt = null;
    _lastAmplitudeAt = null;
    _lastShadowAt = null;
    _shadowAvailable = false;
    _service.disconnect();
    _errorMessage = wasConnected
        ? 'Connection to $connectedName was lost.'
        : 'Could not connect to $connectedName.';
    notifyListeners();
  }

  void disconnect() {
    _connectTimer?.cancel();
    _connectTimer = null;
    _pollTimer?.cancel();
    _stalenessTimer?.cancel();
    _pollTimer = null;
    _stalenessTimer = null;
    _wsSub?.cancel();
    _wsSub = null;
    _ws?.close();
    _ws = null;
    _wsConnected = false;
    _mqttPingTimer?.cancel();
    _mqttPingTimer = null;
    _mqttSub?.cancel();
    _mqttSub = null;
    _mqttSocket?.destroy();
    _mqttSocket = null;
    _mqttConnected = false;
    _service.disconnect();
    _phase = ConnectionPhase.idle;
    _connectedId = null;
    _telemetry = null;
    _config = null;
    _info = null;
    _amplitude = null;
    _shadow = null;
    _shadowAvailable = false;
    _shadowTotalCount = 0;
    _shadowAgreeCount = 0;
    _lastShadowInfSeen = -1;
    _lastShadowAt = null;
    _amplitudeHistory.clear();
    _scoreHistory.clear();
    _errorMessage = null;
    notifyListeners();
  }

  void _startTimers() {
    _pollTimer?.cancel();
    _stalenessTimer?.cancel();
    _pollTick = 0;
    _pollTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _poll();
    });
    _stalenessTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_disposed && isConnected) notifyListeners();
    });
  }

  Future<void> _poll() async {
    if (_pollBusy || !isConnected) return;
    _pollBusy = true;
    _pollTick++;
    try {
      await _refreshInfo(silent: true);
      if (_pollTick % 5 == 0) {
        await _refreshConfig(silent: true);
      }
      // Notification fallback for links stuck on the default 23-byte MTU:
      // telemetry and amplitude characteristics remain readable in chunks.
      if (!telemetryFresh) {
        try {
          _handleTelemetry(await _service.readTelemetry());
        } catch (_) {
          // Keep waiting for notifications or the next poll.
        }
      }
      if (!amplitudeFresh) {
        try {
          _handleAmplitude(await _service.readAmplitudes());
        } catch (_) {
          // Keep waiting for notifications or the next poll.
        }
      }
      if (_shadowAvailable && !shadowFresh) {
        try {
          final packet = await _service.readShadow();
          if (packet != null) {
            _handleShadow(packet);
          }
        } catch (_) {
          // Shadow characteristic is optional; ignore transient read errors.
        }
      }
    } catch (_) {
      // Polling errors are non-fatal; telemetry liveness shows link health.
    } finally {
      _pollBusy = false;
    }
  }

  void _handleTelemetry(TelemetryPacket packet) {
    if (_disposed) return;
    _telemetry = packet;
    _lastTelemetryAt = DateTime.now();
    _scoreHistory.add(
      ScoreSample(
        motion: packet.motionScore,
        micro: packet.microScore,
        occupancy: packet.occupancyScore,
        stability: packet.stabilityScore,
      ),
    );
    if (_scoreHistory.length > 90) {
      _scoreHistory.removeAt(0);
    }
    if (_csvRecording) {
      final sh = _shadow;
      final ann = (_info?.manualAnnotation ?? 'none').replaceAll(',', '_');
      final row = [
        DateTime.now().toIso8601String(),
        ann,
        packet.presenceState.name,
        packet.motionScore.toStringAsFixed(4),
        packet.microScore.toStringAsFixed(4),
        packet.occupancyScore.toStringAsFixed(4),
        packet.stabilityScore.toStringAsFixed(4),
        packet.packetRateHz.toStringAsFixed(2),
        packet.rssiAvg.toStringAsFixed(2),
        packet.baselineReady ? '1' : '0',
        '${packet.calibrationPercent}',
        sh == null ? '' : sh.mlState.name,
        sh == null ? '' : sh.mlConfidence.toStringAsFixed(4),
        sh == null ? '' : (sh.statesAgree ? '1' : '0'),
        sh == null ? '' : sh.breathingBpm.toStringAsFixed(2),
        sh == null ? '' : sh.dopplerBreathPower.toStringAsFixed(6),
        sh == null ? '' : sh.dopplerMicroPower.toStringAsFixed(6),
        sh == null ? '' : sh.dopplerMacroPower.toStringAsFixed(6),
        sh == null ? '' : sh.phaseVar.toStringAsFixed(5),
      ].join(',');
      _csvRows.add(row);
    }
    notifyListeners();
  }

  void _handleAmplitude(AmplitudeFrame frame) {
    if (_disposed) return;
    _amplitude = frame;
    _lastAmplitudeAt = DateTime.now();
    _amplitudeHistory.add(frame);
    if (_amplitudeHistory.length > 24) {
      _amplitudeHistory.removeAt(0);
    }
    notifyListeners();
  }

  void _handleShadow(ShadowTelemetry packet) {
    if (_disposed) return;
    _shadow = packet;
    _lastShadowAt = DateTime.now();
    if (packet.ready && packet.inferenceCount != _lastShadowInfSeen) {
      _lastShadowInfSeen = packet.inferenceCount;
      _shadowTotalCount++;
      if (packet.statesAgree) {
        _shadowAgreeCount++;
      }
    }
    notifyListeners();
  }

  void resetShadowStats() {
    _shadowTotalCount = 0;
    _shadowAgreeCount = 0;
    _lastShadowInfSeen = -1;
    notifyListeners();
  }

  Future<void> _refreshConfig({bool silent = false}) async {
    if (!isConnected) return;
    try {
      final config = await _service.readConfig();
      if (_disposed) return;
      _config = config;
      notifyListeners();
    } catch (error) {
      if (!silent) {
        _errorMessage = 'Could not read configuration: $error';
        notifyListeners();
      }
    }
  }

  Future<void> _refreshInfo({bool silent = false}) async {
    if (!isConnected) return;
    try {
      final info = await _service.readInfo();
      if (_disposed) return;
      _info = info;
      notifyListeners();
    } catch (error) {
      if (!silent) {
        _errorMessage = 'Could not read device info: $error';
        notifyListeners();
      }
    }
  }

  Future<void> refreshAll() async {
    await Future.wait([_refreshConfig(), _refreshInfo()]);
  }

  Future<void> writeConfig(ConfigPacket next) async {
    if (!isConnected) return;
    _config = next;
    notifyListeners();
    try {
      await _service.writeConfig(next);
      await _refreshConfig(silent: true);
    } catch (error) {
      _errorMessage = 'Could not update settings: $error';
      notifyListeners();
      await _refreshConfig(silent: true);
    }
  }

  Future<void> _sendCommand(Uint8List command) async {
    if (!isConnected || isRemoteStream) return;
    try {
      await _service.sendCommand(command);
    } catch (error) {
      _errorMessage = 'Command failed: $error';
      notifyListeners();
    }
  }

  Future<void> setDetection(bool enabled) async {
    if (isRemoteStream) {
      _sendRemoteCmd(enabled ? 'detect:1' : 'detect:0');
      return;
    }
    final current = _config ?? ConfigPacket.defaults();
    await writeConfig(current.copyWith(detectionEnabled: enabled));
  }

  Future<void> setForceCalibration(bool enabled) async {
    final current = _config ?? ConfigPacket.defaults();
    await writeConfig(current.copyWith(forceCalibrationEnabled: enabled));
  }

  Future<void> setRawLogging(bool enabled) async {
    if (isRemoteStream) {
      _sendRemoteCmd(enabled ? 'raw:1' : 'raw:0');
      return;
    }
    final current = _config ?? ConfigPacket.defaults();
    await writeConfig(current.copyWith(rawLoggingEnabled: enabled));
  }

  Future<void> setMotionThreshold(double threshold) async {
    final current = _config ?? ConfigPacket.defaults();
    await writeConfig(
      current.copyWith(motionThreshold: threshold, motionEnter: threshold),
    );
  }

  Future<void> setConfirmFrames({
    int? motionFrames,
    int? microFrames,
    int? clearFrames,
  }) async {
    final current = _config ?? ConfigPacket.defaults();
    await writeConfig(
      current.copyWith(
        motionConfirmFrames: motionFrames,
        microConfirmFrames: microFrames,
        clearConfirmFrames: clearFrames,
      ),
    );
  }

  Future<void> setNotch(double frequencyHz) async {
    final current = _config ?? ConfigPacket.defaults();
    await writeConfig(current.copyWith(notchHz: frequencyHz));
  }

  Future<void> setProfileThresholds({
    double? motionEnter,
    double? motionClear,
    double? microEnter,
    double? microClear,
    double? presenceEnter,
    double? presenceClear,
  }) async {
    final current = _config ?? ConfigPacket.defaults();
    await writeConfig(
      current.copyWith(
        motionEnter: motionEnter,
        motionClear: motionClear,
        microEnter: microEnter,
        microClear: microClear,
        presenceEnter: presenceEnter,
        presenceClear: presenceClear,
      ),
    );
  }

  Future<void> setAnnotation(String annotation) async {
    if (isRemoteStream) {
      _sendRemoteCmd('truth:${annotation.trim().isEmpty ? 'none' : annotation.trim()}');
      return;
    }
    await _sendCommand(RadarCommands.annotation(annotation));
    await _refreshInfo(silent: true);
  }

  Future<void> setWifiCredentials(String ssid, String password) async {
    final cleanSsid = ssid.trim();
    if (cleanSsid.isEmpty) return;
    await _sendCommand(RadarCommands.wifiCreds(cleanSsid, password));
    await _refreshInfo(silent: true);
  }

  Future<void> setWifiRole(WifiRole role) async {
    if (isRemoteStream) {
      _sendRemoteCmd(role == WifiRole.dedicatedAp ? 'role:ap' : 'role:sta');
      return;
    }
    await _sendCommand(RadarCommands.wifiRole(role));
  }

  Future<void> configureMqtt({
    required String host,
    int port = 1883,
    String topicPrefix = 'vaka',
    bool switchToMqtt = true,
    int? targetMode,
  }) async {
    final mode = targetMode ?? (switchToMqtt ? 1 : 0);
    if (isRemoteStream) {
      final cmd = switch (mode) {
        1 => 'transport:mqtt',
        2 => 'transport:both',
        _ => 'transport:ble',
      };
      _sendRemoteCmd(cmd);
      return;
    }
    final cleanHost = host.trim();
    if (cleanHost.isEmpty) return;
    await _sendCommand(
      RadarCommands.mqttConfig(
        host: cleanHost,
        port: port,
        topicPrefix: topicPrefix,
        switchToMqtt: switchToMqtt,
        targetMode: targetMode,
      ),
    );
  }

  Future<void> setTransportMode(int mode) async {
    if (isRemoteStream) {
      final cmd = switch (mode) {
        1 => 'transport:mqtt',
        2 => 'transport:both',
        _ => 'transport:ble',
      };
      _sendRemoteCmd(cmd);
      return;
    }
    await _sendCommand(RadarCommands.transportMode(mode));
  }

  void startCsvRecording() {
    _csvRecording = true;
    notifyListeners();
  }

  void stopCsvRecording() {
    _csvRecording = false;
    notifyListeners();
  }

  void clearCsvRecording() {
    _csvRecording = false;
    _csvRows.clear();
    notifyListeners();
  }

  String exportCsvText() {
    final buf = StringBuffer()..writeln(_csvHeader);
    for (final row in _csvRows) {
      buf.writeln(row);
    }
    return buf.toString();
  }

  Future<String?> saveCsvToDevice() async {
    if (_csvRows.isEmpty) return null;
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .split('.')
        .first;
    final fileName = 'vaka_session_$stamp.csv';
    final content = exportCsvText();
    final candidates = <Directory>[
      if (!kIsWeb && Platform.isAndroid) Directory('/storage/emulated/0/Download'),
      Directory.systemTemp,
    ];
    for (final dir in candidates) {
      try {
        if (!await dir.exists()) continue;
        final file = File('${dir.path}/$fileName');
        await file.writeAsString(content);
        return file.path;
      } catch (_) {
        // Try next writable directory.
      }
    }
    return null;
  }

  Future<void> recalibrate() async {
    if (isRemoteStream) {
      _sendRemoteCmd('recal');
      return;
    }
    await _sendCommand(RadarCommands.simple(RadarCommands.opRecalibrate));
    await _refreshInfo(silent: true);
  }

  Future<void> guidedStart() async {
    await _sendCommand(RadarCommands.simple(RadarCommands.opGuidedStart));
    await _refreshInfo(silent: true);
  }

  Future<void> guidedAdvance() async {
    await _sendCommand(RadarCommands.simple(RadarCommands.opGuidedAdvance));
    await _refreshInfo(silent: true);
  }

  Future<void> guidedCancel() async {
    await _sendCommand(RadarCommands.simple(RadarCommands.opGuidedCancel));
    await _refreshInfo(silent: true);
  }

  Future<void> guidedApply() async {
    await _sendCommand(RadarCommands.simple(RadarCommands.opGuidedApply));
    await _refreshInfo(silent: true);
    await _refreshConfig(silent: true);
  }

  Future<void> guidedStartSampling() async {
    await _sendCommand(
      RadarCommands.simple(RadarCommands.opGuidedStartSampling),
    );
    await _refreshInfo(silent: true);
  }

  @override
  void dispose() {
    _disposed = true;
    _scanTimer?.cancel();
    _connectTimer?.cancel();
    _pollTimer?.cancel();
    _stalenessTimer?.cancel();
    _wsSub?.cancel();
    _ws?.close();
    _mqttPingTimer?.cancel();
    _mqttSub?.cancel();
    _mqttSocket?.destroy();
    _service.dispose();
    super.dispose();
  }
}
