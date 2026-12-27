import 'dart:convert';
import 'dart:typed_data';

/// GATT UUIDs and binary wire formats shared with `main/ble_service.c`.
class RadarGatt {
  static const String service = '8f5a0001-3c7e-4b2d-9e61-4a7c8d2f1b00';
  static const String telemetry = '8f5a0002-3c7e-4b2d-9e61-4a7c8d2f1b00';
  static const String config = '8f5a0003-3c7e-4b2d-9e61-4a7c8d2f1b00';
  static const String command = '8f5a0004-3c7e-4b2d-9e61-4a7c8d2f1b00';
  static const String amplitudes = '8f5a0005-3c7e-4b2d-9e61-4a7c8d2f1b00';
  static const String info = '8f5a0006-3c7e-4b2d-9e61-4a7c8d2f1b00';
  static const String shadow = '8f5a0007-3c7e-4b2d-9e61-4a7c8d2f1b00';

  static const int protocolVersion = 2;
  static const int telemetryLength = 88;
  static const int configLength = 40;
  static const int infoLength = 246;
  static const int amplitudeHeaderLength = 5;
  static const int shadowProtocolVersion = 1;
  static const int shadowLength = 36;
}

class TelemetryFlags {
  static const int detectionEnabled = 1 << 0;
  static const int baselineReady = 1 << 1;
  static const int wifiConnected = 1 << 2;
  static const int guidedActive = 1 << 3;
  static const int guidedSampling = 1 << 4;
  static const int forceCalibration = 1 << 5;
  static const int guardBlocked = 1 << 6;
  static const int deploymentReady = 1 << 7;
}

class ConfigFlags {
  static const int detectionEnabled = 1 << 0;
  static const int rawLogging = 1 << 1;
  static const int forceCalibration = 1 << 2;
}

class ShadowFlags {
  static const int ready = 1 << 0;
  static const int breathReady = 1 << 1;
  static const int trained = 1 << 2;
  static const int agree = 1 << 3;
}

enum PresenceState {
  clear(0, 'Empty', 'No presence in the sensing area'),
  presence(1, 'Presence', 'Someone is here, mostly still'),
  microMotion(
    2,
    'Micro-motion',
    'Small local movement: typing, breathing, fidgeting',
  ),
  motion(3, 'Motion', 'Gross movement across the sensing area');

  const PresenceState(this.code, this.label, this.description);
  final int code;
  final String label;
  final String description;

  static PresenceState fromCode(int code) => switch (code) {
    1 => PresenceState.presence,
    2 => PresenceState.microMotion,
    3 => PresenceState.motion,
    _ => PresenceState.clear,
  };
}

enum WifiRole {
  sensorSta(0, 'Sensor · STA'),
  dedicatedAp(1, 'Dedicated AP');

  const WifiRole(this.code, this.label);
  final int code;
  final String label;

  static WifiRole fromCode(int code) =>
      code == 1 ? WifiRole.dedicatedAp : WifiRole.sensorSta;
}

enum GuidedStage {
  idle(0, 'Idle', ''),
  emptyRoom(1, 'Empty room', 'Keep the room empty while the baseline settles.'),
  walkTest(2, 'Walk test', 'Walk naturally across the sensing area.'),
  stillTest(3, 'Still test', 'Stand or sit still inside the area.'),
  microTest(
    4,
    'Micro-motion test',
    'Make small local movements: typing, hand gestures or fidgeting.',
  ),
  clearTest(5, 'Clear test', 'Leave the area completely and wait.'),
  complete(6, 'Complete', 'Review the suggested profile.');

  const GuidedStage(this.code, this.label, this.instruction);
  final int code;
  final String label;
  final String instruction;

  static GuidedStage fromCode(int code) => switch (code) {
    1 => GuidedStage.emptyRoom,
    2 => GuidedStage.walkTest,
    3 => GuidedStage.stillTest,
    4 => GuidedStage.microTest,
    5 => GuidedStage.clearTest,
    6 => GuidedStage.complete,
    _ => GuidedStage.idle,
  };
}

class TelemetryPacket {
  const TelemetryPacket({
    required this.version,
    required this.presenceState,
    required this.calibrationPercent,
    required this.numSubcarriers,
    required this.validSubcarriers,
    required this.flags,
    required this.guidedStage,
    required this.setupQualityScore,
    required this.motionScore,
    required this.occupancyScore,
    required this.microScore,
    required this.stabilityScore,
    required this.packetRateHz,
    required this.rssiAvg,
    required this.motionEnergy,
    required this.occupancyEnergy,
    required this.microEnergy,
    required this.motionThreshold,
    required this.microThreshold,
    required this.processedFrameCount,
    required this.stateEventCount,
    required this.guidedStageSamples,
    required this.queueDrops,
    required this.guidedSuggestedMotionThreshold,
    required this.guidedSuggestedPresenceEnter,
    required this.guidedSuggestedMicroEnter,
    required this.guidedMotionContrast,
    required this.guidedStaticContrast,
    required this.guidedMicroContrast,
  });

  final int version;
  final PresenceState presenceState;
  final int calibrationPercent;
  final int numSubcarriers;
  final int validSubcarriers;
  final int flags;
  final GuidedStage guidedStage;
  final int setupQualityScore;
  final double motionScore;
  final double occupancyScore;
  final double microScore;
  final double stabilityScore;
  final double packetRateHz;
  final double rssiAvg;
  final double motionEnergy;
  final double occupancyEnergy;
  final double microEnergy;
  final double motionThreshold;
  final double microThreshold;
  final int processedFrameCount;
  final int stateEventCount;
  final int guidedStageSamples;
  final int queueDrops;
  final double guidedSuggestedMotionThreshold;
  final double guidedSuggestedPresenceEnter;
  final double guidedSuggestedMicroEnter;
  final double guidedMotionContrast;
  final double guidedStaticContrast;
  final double guidedMicroContrast;

  bool hasFlag(int flag) => (flags & flag) != 0;
  bool get detectionEnabled => hasFlag(TelemetryFlags.detectionEnabled);
  bool get baselineReady => hasFlag(TelemetryFlags.baselineReady);
  bool get wifiConnected => hasFlag(TelemetryFlags.wifiConnected);
  bool get guidedActive => hasFlag(TelemetryFlags.guidedActive);
  bool get guidedSampling => hasFlag(TelemetryFlags.guidedSampling);
  bool get forceCalibration => hasFlag(TelemetryFlags.forceCalibration);
  bool get guardBlocked => hasFlag(TelemetryFlags.guardBlocked);
  bool get deploymentReady => hasFlag(TelemetryFlags.deploymentReady);

  factory TelemetryPacket.decode(Uint8List raw) {
    if (raw.length < RadarGatt.telemetryLength) {
      throw FormatException(
        'Telemetry needs ${RadarGatt.telemetryLength} B, got ${raw.length}',
      );
    }
    final bd = ByteData.sublistView(raw);
    return TelemetryPacket(
      version: bd.getUint8(0),
      presenceState: PresenceState.fromCode(bd.getUint8(1)),
      calibrationPercent: bd.getUint8(2),
      numSubcarriers: bd.getUint8(3),
      validSubcarriers: bd.getUint8(4),
      flags: bd.getUint8(5),
      guidedStage: GuidedStage.fromCode(bd.getUint8(6)),
      setupQualityScore: bd.getUint8(7),
      motionScore: bd.getFloat32(8, Endian.little),
      occupancyScore: bd.getFloat32(12, Endian.little),
      microScore: bd.getFloat32(68, Endian.little),
      stabilityScore: bd.getFloat32(16, Endian.little),
      packetRateHz: bd.getFloat32(20, Endian.little),
      rssiAvg: bd.getFloat32(24, Endian.little),
      motionEnergy: bd.getFloat32(28, Endian.little),
      occupancyEnergy: bd.getFloat32(32, Endian.little),
      microEnergy: bd.getFloat32(72, Endian.little),
      motionThreshold: bd.getFloat32(36, Endian.little),
      microThreshold: bd.getFloat32(76, Endian.little),
      processedFrameCount: bd.getUint32(40, Endian.little),
      stateEventCount: bd.getUint32(44, Endian.little),
      guidedStageSamples: bd.getUint16(48, Endian.little),
      queueDrops: bd.getUint16(50, Endian.little),
      guidedSuggestedMotionThreshold: bd.getFloat32(52, Endian.little),
      guidedSuggestedPresenceEnter: bd.getFloat32(56, Endian.little),
      guidedSuggestedMicroEnter: bd.getFloat32(80, Endian.little),
      guidedMotionContrast: bd.getFloat32(60, Endian.little),
      guidedStaticContrast: bd.getFloat32(64, Endian.little),
      guidedMicroContrast: bd.getFloat32(84, Endian.little),
    );
  }
}

class ConfigPacket {
  const ConfigPacket({
    required this.version,
    required this.detectionEnabled,
    required this.rawLoggingEnabled,
    required this.forceCalibrationEnabled,
    required this.wifiRole,
    required this.motionConfirmFrames,
    required this.microConfirmFrames,
    required this.clearConfirmFrames,
    required this.motionThreshold,
    required this.motionEnter,
    required this.motionClear,
    required this.microEnter,
    required this.microClear,
    required this.presenceEnter,
    required this.presenceClear,
    required this.notchHz,
  });

  final int version;
  final bool detectionEnabled;
  final bool rawLoggingEnabled;
  final bool forceCalibrationEnabled;
  final WifiRole wifiRole;
  final int motionConfirmFrames;
  final int microConfirmFrames;
  final int clearConfirmFrames;
  final double motionThreshold;
  final double motionEnter;
  final double motionClear;
  final double microEnter;
  final double microClear;
  final double presenceEnter;
  final double presenceClear;
  final double notchHz;

  factory ConfigPacket.defaults() => const ConfigPacket(
    version: RadarGatt.protocolVersion,
    detectionEnabled: false,
    rawLoggingEnabled: false,
    forceCalibrationEnabled: false,
    wifiRole: WifiRole.sensorSta,
    motionConfirmFrames: 8,
    microConfirmFrames: 12,
    clearConfirmFrames: 96,
    motionThreshold: 1.05,
    motionEnter: 1.05,
    motionClear: 0.82,
    microEnter: 1.11,
    microClear: 0.91,
    presenceEnter: 0.99,
    presenceClear: 0.85,
    notchHz: 0,
  );

  ConfigPacket copyWith({
    bool? detectionEnabled,
    bool? rawLoggingEnabled,
    bool? forceCalibrationEnabled,
    int? motionConfirmFrames,
    int? microConfirmFrames,
    int? clearConfirmFrames,
    double? motionThreshold,
    double? motionEnter,
    double? motionClear,
    double? microEnter,
    double? microClear,
    double? presenceEnter,
    double? presenceClear,
    double? notchHz,
  }) {
    return ConfigPacket(
      version: version,
      detectionEnabled: detectionEnabled ?? this.detectionEnabled,
      rawLoggingEnabled: rawLoggingEnabled ?? this.rawLoggingEnabled,
      forceCalibrationEnabled:
          forceCalibrationEnabled ?? this.forceCalibrationEnabled,
      wifiRole: wifiRole,
      motionConfirmFrames: motionConfirmFrames ?? this.motionConfirmFrames,
      microConfirmFrames: microConfirmFrames ?? this.microConfirmFrames,
      clearConfirmFrames: clearConfirmFrames ?? this.clearConfirmFrames,
      motionThreshold: motionThreshold ?? this.motionThreshold,
      motionEnter: motionEnter ?? this.motionEnter,
      motionClear: motionClear ?? this.motionClear,
      microEnter: microEnter ?? this.microEnter,
      microClear: microClear ?? this.microClear,
      presenceEnter: presenceEnter ?? this.presenceEnter,
      presenceClear: presenceClear ?? this.presenceClear,
      notchHz: notchHz ?? this.notchHz,
    );
  }

  Uint8List encode() {
    final out = Uint8List(RadarGatt.configLength);
    final bd = ByteData.sublistView(out);
    final flags =
        (detectionEnabled ? ConfigFlags.detectionEnabled : 0) |
        (rawLoggingEnabled ? ConfigFlags.rawLogging : 0) |
        (forceCalibrationEnabled ? ConfigFlags.forceCalibration : 0);
    bd.setUint8(0, version);
    bd.setUint8(1, flags);
    bd.setUint8(2, wifiRole.code);
    bd.setUint8(3, motionConfirmFrames.clamp(2, 100));
    bd.setFloat32(4, motionThreshold, Endian.little);
    bd.setFloat32(8, motionEnter, Endian.little);
    bd.setFloat32(12, motionClear, Endian.little);
    bd.setFloat32(16, presenceEnter, Endian.little);
    bd.setFloat32(20, presenceClear, Endian.little);
    bd.setFloat32(24, notchHz, Endian.little);
    bd.setUint8(28, clearConfirmFrames.clamp(2, 100));
    bd.setUint8(29, microConfirmFrames.clamp(2, 100));
    bd.setFloat32(32, microEnter, Endian.little);
    bd.setFloat32(36, microClear, Endian.little);
    return out;
  }

  factory ConfigPacket.decode(Uint8List raw) {
    if (raw.length < RadarGatt.configLength) {
      throw FormatException(
        'Config needs ${RadarGatt.configLength} B, got ${raw.length}',
      );
    }
    final bd = ByteData.sublistView(raw);
    final flags = bd.getUint8(1);
    return ConfigPacket(
      version: bd.getUint8(0),
      detectionEnabled: (flags & ConfigFlags.detectionEnabled) != 0,
      rawLoggingEnabled: (flags & ConfigFlags.rawLogging) != 0,
      forceCalibrationEnabled: (flags & ConfigFlags.forceCalibration) != 0,
      wifiRole: WifiRole.fromCode(bd.getUint8(2)),
      motionConfirmFrames: bd.getUint8(3),
      microConfirmFrames: bd.getUint8(29),
      clearConfirmFrames: bd.getUint8(28),
      motionThreshold: bd.getFloat32(4, Endian.little),
      motionEnter: bd.getFloat32(8, Endian.little),
      motionClear: bd.getFloat32(12, Endian.little),
      microEnter: bd.getFloat32(32, Endian.little),
      microClear: bd.getFloat32(36, Endian.little),
      presenceEnter: bd.getFloat32(16, Endian.little),
      presenceClear: bd.getFloat32(20, Endian.little),
      notchHz: bd.getFloat32(24, Endian.little),
    );
  }
}

class AmplitudeFrame {
  const AmplitudeFrame({
    required this.version,
    required this.seq,
    required this.count,
    required this.validSubcarriers,
    required this.amplitudes,
  });

  final int version;
  final int seq;
  final int count;
  final int validSubcarriers;
  final List<double> amplitudes;

  factory AmplitudeFrame.decode(Uint8List raw) {
    if (raw.length < RadarGatt.amplitudeHeaderLength) {
      throw FormatException('Amplitude header too short: ${raw.length}');
    }
    final bd = ByteData.sublistView(raw);
    final count = bd.getUint8(3);
    final expected = RadarGatt.amplitudeHeaderLength + (count * 2);
    if (raw.length < expected) {
      throw FormatException(
        'Amplitude frame needs $expected B, got ${raw.length}',
      );
    }
    final values = List<double>.generate(
      count,
      (i) => bd.getUint16(5 + (i * 2), Endian.little) / 100.0,
      growable: false,
    );
    return AmplitudeFrame(
      version: bd.getUint8(0),
      seq: bd.getUint16(1, Endian.little),
      count: count,
      validSubcarriers: bd.getUint8(4),
      amplitudes: values,
    );
  }
}

class InfoPacket {
  const InfoPacket({
    required this.version,
    required this.wifiRole,
    required this.wifiConnected,
    required this.firmwareVersion,
    required this.deviceName,
    required this.remoteAddr,
    required this.setupQuality,
    required this.setupStep,
    required this.setupReason,
    required this.guidedProfileMode,
    required this.guidedResult,
    required this.manualAnnotation,
  });

  final int version;
  final WifiRole wifiRole;
  final bool wifiConnected;
  final String firmwareVersion;
  final String deviceName;
  final String remoteAddr;
  final String setupQuality;
  final String setupStep;
  final String setupReason;
  final String guidedProfileMode;
  final String guidedResult;
  final String manualAnnotation;

  static String _fixedAscii(Uint8List raw, int start, int length) {
    final slice = raw.sublist(start, start + length);
    final nul = slice.indexOf(0);
    final end = nul == -1 ? slice.length : nul;
    return ascii
        .decode(slice.sublist(0, end), allowInvalid: true)
        .replaceAll(RegExp(r'[^\x20-\x7E]'), '')
        .trim();
  }

  factory InfoPacket.decode(Uint8List raw) {
    if (raw.length < RadarGatt.infoLength) {
      throw FormatException(
        'Info needs ${RadarGatt.infoLength} B, got ${raw.length}',
      );
    }
    return InfoPacket(
      version: raw[0],
      wifiRole: WifiRole.fromCode(raw[1]),
      wifiConnected: raw[2] != 0,
      firmwareVersion: _fixedAscii(raw, 4, 10),
      deviceName: _fixedAscii(raw, 14, 16),
      remoteAddr: _fixedAscii(raw, 30, 20),
      setupQuality: _fixedAscii(raw, 50, 12),
      setupStep: _fixedAscii(raw, 62, 64),
      setupReason: _fixedAscii(raw, 126, 64),
      guidedProfileMode: _fixedAscii(raw, 190, 16),
      guidedResult: _fixedAscii(raw, 206, 16),
      manualAnnotation: _fixedAscii(raw, 222, 24),
    );
  }
}

/// Optional read-only Doppler + ML shadow telemetry from GATT `0007` (36 B).
class ShadowTelemetry {
  const ShadowTelemetry({
    required this.version,
    required this.mlState,
    required this.fsmState,
    required this.flags,
    required this.mlConfidence,
    required this.dopplerBreathPower,
    required this.dopplerMicroPower,
    required this.dopplerMacroPower,
    required this.breathingBpm,
    required this.breathPeakRatio,
    required this.phaseVar,
    required this.inferenceCount,
  });

  final int version;
  final PresenceState mlState;
  final PresenceState fsmState;
  final int flags;
  final double mlConfidence;
  final double dopplerBreathPower;
  final double dopplerMicroPower;
  final double dopplerMacroPower;
  final double breathingBpm;
  final double breathPeakRatio;
  final double phaseVar;
  final int inferenceCount;

  bool hasFlag(int flag) => (flags & flag) != 0;
  bool get ready => hasFlag(ShadowFlags.ready);
  bool get breathReady => hasFlag(ShadowFlags.breathReady);
  bool get modelTrained => hasFlag(ShadowFlags.trained);
  bool get statesAgree => hasFlag(ShadowFlags.agree);

  factory ShadowTelemetry.decode(Uint8List raw) {
    if (raw.length < RadarGatt.shadowLength) {
      throw FormatException(
        'Shadow needs ${RadarGatt.shadowLength} B, got ${raw.length}',
      );
    }
    final bd = ByteData.sublistView(raw);
    return ShadowTelemetry(
      version: bd.getUint8(0),
      mlState: PresenceState.fromCode(bd.getUint8(1)),
      fsmState: PresenceState.fromCode(bd.getUint8(2)),
      flags: bd.getUint8(3),
      mlConfidence: bd.getFloat32(4, Endian.little),
      dopplerBreathPower: bd.getFloat32(8, Endian.little),
      dopplerMicroPower: bd.getFloat32(12, Endian.little),
      dopplerMacroPower: bd.getFloat32(16, Endian.little),
      breathingBpm: bd.getFloat32(20, Endian.little),
      breathPeakRatio: bd.getFloat32(24, Endian.little),
      phaseVar: bd.getFloat32(28, Endian.little),
      inferenceCount: bd.getUint32(32, Endian.little),
    );
  }
}

/// Builders for the `0004` command characteristic.
class RadarCommands {
  static const int opRecalibrate = 0x01;
  static const int opSetDetection = 0x02;
  static const int opGuidedStart = 0x03;
  static const int opGuidedAdvance = 0x04;
  static const int opGuidedCancel = 0x05;
  static const int opGuidedApply = 0x06;
  static const int opGuidedStartSampling = 0x07;
  static const int opSetForceCalibration = 0x08;
  static const int opSetRawLogging = 0x09;
  static const int opSetAnnotation = 0x0A;
  static const int opSetNotchHz = 0x0B;
  static const int opSetMotionThreshold = 0x0C;
  static const int opSetWifiCreds = 0x0D;
  static const int opSetWifiRole = 0x0E;
  static const int opSetMqttConfig = 0x0F;
  static const int opSetTransport = 0x10;

  static Uint8List simple(int opcode) => Uint8List.fromList([opcode]);

  static Uint8List boolCommand(int opcode, bool value) =>
      Uint8List.fromList([opcode, value ? 1 : 0]);

  static Uint8List floatCommand(int opcode, double value) {
    final out = Uint8List(5);
    final bd = ByteData.sublistView(out);
    out[0] = opcode;
    bd.setFloat32(1, value, Endian.little);
    return out;
  }

  static Uint8List annotation(String value) {
    final clean = value.replaceAll(RegExp(r'[^\x20-\x7E]'), '').trim();
    final bytes = ascii.encode(clean);
    final len = bytes.length > 23 ? 23 : bytes.length;
    final out = Uint8List(1 + len);
    out[0] = opSetAnnotation;
    out.setRange(1, 1 + len, bytes);
    return out;
  }

  /// Build `[0x0D][ssidLen][ssidUtf8][passLen][passUtf8]` payload.
  static Uint8List wifiCreds(String ssid, String password) {
    final ssidBytes = utf8.encode(ssid.trim());
    final passBytes = utf8.encode(password);
    final sLen = ssidBytes.length > 32 ? 32 : ssidBytes.length;
    final pLen = passBytes.length > 64 ? 64 : passBytes.length;
    final out = Uint8List(3 + sLen + pLen);
    out[0] = opSetWifiCreds;
    out[1] = sLen;
    out.setRange(2, 2 + sLen, ssidBytes);
    out[2 + sLen] = pLen;
    if (pLen > 0) {
      out.setRange(3 + sLen, 3 + sLen + pLen, passBytes);
    }
    return out;
  }

  /// Build `[0x0E][role]` payload (0 = sensor STA, 1 = dedicated AP).
  static Uint8List wifiRole(WifiRole role) =>
      Uint8List.fromList([opSetWifiRole, role.code]);

  /// Build `[0x0F][hostLen][host][portLe16][prefixLen][prefix][mode]`.
  /// `mode`: `0` = save only, `1` = MQTT only (BLE off), `2` = BLE + MQTT.
  static Uint8List mqttConfig({
    required String host,
    int port = 1883,
    String topicPrefix = 'vaka',
    bool switchToMqtt = true,
    int? targetMode,
  }) {
    final hostBytes = utf8.encode(host.trim());
    final prefixBytes = utf8.encode(
      topicPrefix.trim().isEmpty ? 'vaka' : topicPrefix.trim(),
    );
    final hLen = hostBytes.length > 63 ? 63 : hostBytes.length;
    final pLen = prefixBytes.length > 31 ? 31 : prefixBytes.length;
    final out = Uint8List(6 + hLen + pLen);
    final bd = ByteData.sublistView(out);
    out[0] = opSetMqttConfig;
    out[1] = hLen;
    out.setRange(2, 2 + hLen, hostBytes);
    var pos = 2 + hLen;
    bd.setUint16(pos, port.clamp(1, 65535), Endian.little);
    pos += 2;
    out[pos++] = pLen;
    out.setRange(pos, pos + pLen, prefixBytes);
    pos += pLen;
    out[pos] = targetMode ?? (switchToMqtt ? 1 : 0);
    return out;
  }

  /// Build `[0x10][mode]` payload (`0` = BLE, `1` = MQTT only, `2` = BLE + MQTT).
  static Uint8List transport(bool mqttMode) =>
      Uint8List.fromList([opSetTransport, mqttMode ? 1 : 0]);

  static Uint8List transportMode(int mode) =>
      Uint8List.fromList([opSetTransport, mode.clamp(0, 2)]);
}
