import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vaka_radar/models/radar_schema.dart';

void main() {
  group('TelemetryPacket', () {
    test('decodes the little-endian 88-byte layout', () {
      final raw = Uint8List(RadarGatt.telemetryLength);
      final bd = ByteData.sublistView(raw);
      bd.setUint8(0, 1);
      bd.setUint8(1, PresenceState.motion.code);
      bd.setUint8(2, 100);
      bd.setUint8(3, 52);
      bd.setUint8(4, 44);
      bd.setUint8(
        5,
        TelemetryFlags.detectionEnabled |
            TelemetryFlags.wifiConnected |
            TelemetryFlags.deploymentReady,
      );
      bd.setUint8(6, GuidedStage.stillTest.code);
      bd.setUint8(7, 87);
      bd.setFloat32(8, 1.42, Endian.little);
      bd.setFloat32(12, 2.05, Endian.little);
      bd.setFloat32(16, 0.61, Endian.little);
      bd.setFloat32(20, 48.5, Endian.little);
      bd.setFloat32(24, -47.25, Endian.little);
      bd.setFloat32(28, 0.33, Endian.little);
      bd.setFloat32(32, 0.44, Endian.little);
      bd.setFloat32(36, 1.05, Endian.little);
      bd.setUint32(40, 123456, Endian.little);
      bd.setUint32(44, 17, Endian.little);
      bd.setUint16(48, 64, Endian.little);
      bd.setUint16(50, 2, Endian.little);
      bd.setFloat32(52, 1.35, Endian.little);
      bd.setFloat32(56, 1.8, Endian.little);
      bd.setFloat32(60, 1.1, Endian.little);
      bd.setFloat32(64, 0.42, Endian.little);
      bd.setFloat32(68, 0.73, Endian.little);
      bd.setFloat32(72, 0.19, Endian.little);
      bd.setFloat32(76, 1.11, Endian.little);
      bd.setFloat32(80, 1.25, Endian.little);
      bd.setFloat32(84, 0.36, Endian.little);

      final packet = TelemetryPacket.decode(raw);
      expect(packet.version, 1);
      expect(packet.presenceState, PresenceState.motion);
      expect(packet.calibrationPercent, 100);
      expect(packet.numSubcarriers, 52);
      expect(packet.validSubcarriers, 44);
      expect(packet.guidedStage, GuidedStage.stillTest);
      expect(packet.setupQualityScore, 87);
      expect(packet.detectionEnabled, isTrue);
      expect(packet.baselineReady, isFalse);
      expect(packet.wifiConnected, isTrue);
      expect(packet.deploymentReady, isTrue);
      expect(packet.motionScore, closeTo(1.42, 1e-5));
      expect(packet.occupancyScore, closeTo(2.05, 1e-5));
      expect(packet.stabilityScore, closeTo(0.61, 1e-5));
      expect(packet.packetRateHz, closeTo(48.5, 1e-5));
      expect(packet.rssiAvg, closeTo(-47.25, 1e-5));
      expect(packet.motionEnergy, closeTo(0.33, 1e-5));
      expect(packet.occupancyEnergy, closeTo(0.44, 1e-5));
      expect(packet.motionThreshold, closeTo(1.05, 1e-5));
      expect(packet.processedFrameCount, 123456);
      expect(packet.stateEventCount, 17);
      expect(packet.guidedStageSamples, 64);
      expect(packet.queueDrops, 2);
      expect(packet.guidedSuggestedMotionThreshold, closeTo(1.35, 1e-5));
      expect(packet.guidedSuggestedPresenceEnter, closeTo(1.8, 1e-5));
      expect(packet.guidedMotionContrast, closeTo(1.1, 1e-5));
      expect(packet.guidedStaticContrast, closeTo(0.42, 1e-5));
      expect(packet.microScore, closeTo(0.73, 1e-5));
      expect(packet.microEnergy, closeTo(0.19, 1e-5));
      expect(packet.microThreshold, closeTo(1.11, 1e-5));
      expect(packet.guidedSuggestedMicroEnter, closeTo(1.25, 1e-5));
      expect(packet.guidedMicroContrast, closeTo(0.36, 1e-5));
    });

    test('rejects truncated payloads', () {
      expect(
        () => TelemetryPacket.decode(Uint8List(87)),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('ConfigPacket', () {
    test('encodes and decodes thresholds, flags and confirm frames', () {
      final config = ConfigPacket.defaults().copyWith(
        detectionEnabled: true,
        rawLoggingEnabled: true,
        forceCalibrationEnabled: true,
        motionConfirmFrames: 12,
        microConfirmFrames: 16,
        clearConfirmFrames: 96,
        motionThreshold: 1.45,
        motionEnter: 1.5,
        motionClear: 1.2,
        microEnter: 1.3,
        microClear: 0.8,
        presenceEnter: 1.75,
        presenceClear: 0.9,
        notchHz: 12.5,
      );

      final bytes = config.encode();
      expect(bytes.length, RadarGatt.configLength);
      expect(bytes[0], RadarGatt.protocolVersion);
      expect(bytes[1], 0x07);
      expect(bytes[2], WifiRole.sensorSta.code);
      expect(bytes[3], 12);
      expect(bytes[28], 96);
      expect(bytes[29], 16);
      final bd = ByteData.sublistView(bytes);
      expect(bd.getFloat32(24, Endian.little), 12.5);
      expect(bd.getFloat32(32, Endian.little), closeTo(1.3, 1e-5));
      expect(bd.getFloat32(36, Endian.little), closeTo(0.8, 1e-5));

      final decoded = ConfigPacket.decode(bytes);
      expect(decoded.detectionEnabled, isTrue);
      expect(decoded.rawLoggingEnabled, isTrue);
      expect(decoded.forceCalibrationEnabled, isTrue);
      expect(decoded.motionConfirmFrames, 12);
      expect(decoded.clearConfirmFrames, 96);
      expect(decoded.motionThreshold, closeTo(1.45, 1e-5));
      expect(decoded.motionEnter, closeTo(1.5, 1e-5));
      expect(decoded.motionClear, closeTo(1.2, 1e-5));
      expect(decoded.microConfirmFrames, 16);
      expect(decoded.microEnter, closeTo(1.3, 1e-5));
      expect(decoded.microClear, closeTo(0.8, 1e-5));
      expect(decoded.presenceEnter, closeTo(1.75, 1e-5));
      expect(decoded.presenceClear, closeTo(0.9, 1e-5));
      expect(decoded.notchHz, closeTo(12.5, 1e-5));
    });

    test('clamps confirm frame counts to a single byte', () {
      final config = ConfigPacket.defaults().copyWith(
        motionConfirmFrames: 999,
        microConfirmFrames: 999,
        clearConfirmFrames: 999,
      );
      final bytes = config.encode();
      expect(bytes[3], 100);
      expect(bytes[29], 100);
      expect(bytes[28], 100);
    });
  });

  group('AmplitudeFrame', () {
    test('decodes scaled uint16 amplitudes', () {
      final raw = Uint8List(5 + 4 * 2);
      final bd = ByteData.sublistView(raw);
      bd.setUint8(0, 1);
      bd.setUint16(1, 0x1234, Endian.little);
      bd.setUint8(3, 4);
      bd.setUint8(4, 3);
      bd.setUint16(5, 100, Endian.little);
      bd.setUint16(7, 250, Endian.little);
      bd.setUint16(9, 65535, Endian.little);
      bd.setUint16(11, 0, Endian.little);

      final frame = AmplitudeFrame.decode(raw);
      expect(frame.version, 1);
      expect(frame.seq, 0x1234);
      expect(frame.count, 4);
      expect(frame.validSubcarriers, 3);
      expect(frame.amplitudes, <double>[1.0, 2.5, 655.35, 0.0]);
    });

    test('rejects frames with missing amplitude samples', () {
      final raw = Uint8List(5 + 2);
      raw[3] = 2; // claims two subcarriers but carries one
      expect(() => AmplitudeFrame.decode(raw), throwsA(isA<FormatException>()));
    });
  });

  group('InfoPacket', () {
    test('decodes fixed ASCII metadata', () {
      final raw = Uint8List(RadarGatt.infoLength);
      raw[0] = 1;
      raw[1] = WifiRole.dedicatedAp.code;
      raw[2] = 1;
      void put(int offset, String value) {
        final bytes = ascii.encode(value);
        raw.setRange(offset, offset + bytes.length, bytes);
      }

      put(4, '1.2.0');
      put(14, 'CSI-Radar');
      put(30, '192.168.4.2');
      put(50, 'excellent');
      put(62, 'Walk through, stand still, then leave.');
      put(126, 'ready_for_validation');
      put(190, 'motion_only');
      put(206, 'motion_only');
      put(222, 'hallway_south');

      final info = InfoPacket.decode(raw);
      expect(info.version, 1);
      expect(info.wifiRole, WifiRole.dedicatedAp);
      expect(info.wifiConnected, isTrue);
      expect(info.firmwareVersion, '1.2.0');
      expect(info.deviceName, 'CSI-Radar');
      expect(info.remoteAddr, '192.168.4.2');
      expect(info.setupQuality, 'excellent');
      expect(info.setupStep, 'Walk through, stand still, then leave.');
      expect(info.setupReason, 'ready_for_validation');
      expect(info.guidedProfileMode, 'motion_only');
      expect(info.guidedResult, 'motion_only');
      expect(info.manualAnnotation, 'hallway_south');
    });

    test('rejects truncated info payloads', () {
      expect(
        () => InfoPacket.decode(Uint8List(100)),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('RadarCommands', () {
    test('builds simple, bool, float and annotation payloads', () {
      expect(RadarCommands.simple(RadarCommands.opGuidedStart), <int>[0x03]);
      expect(
        RadarCommands.boolCommand(RadarCommands.opSetDetection, true),
        <int>[0x02, 1],
      );
      expect(
        RadarCommands.boolCommand(RadarCommands.opSetRawLogging, false),
        <int>[0x09, 0],
      );
      final floatCmd = RadarCommands.floatCommand(
        RadarCommands.opSetMotionThreshold,
        1.25,
      );
      expect(floatCmd.length, 5);
      expect(floatCmd[0], 0x0C);
      expect(
        ByteData.sublistView(floatCmd).getFloat32(1, Endian.little),
        closeTo(1.25, 1e-5),
      );
      final annotation = RadarCommands.annotation('  hallway_south  ');
      expect(annotation[0], 0x0A);
      expect(ascii.decode(annotation.sublist(1)), 'hallway_south');
      final longAnnotation = RadarCommands.annotation('a' * 40);
      expect(longAnnotation.length, 24);
      final wifi = RadarCommands.wifiCreds('MyRouter24', 's3cr3t!');
      expect(wifi[0], RadarCommands.opSetWifiCreds);
      expect(wifi[1], 10);
      expect(utf8.decode(wifi.sublist(2, 12)), 'MyRouter24');
      expect(wifi[12], 7);
      expect(utf8.decode(wifi.sublist(13)), 's3cr3t!');
      expect(RadarCommands.wifiRole(WifiRole.dedicatedAp), <int>[0x0E, 1]);
      expect(RadarCommands.wifiRole(WifiRole.sensorSta), <int>[0x0E, 0]);
      final mqtt = RadarCommands.mqttConfig(
        host: '192.168.1.50',
        port: 1883,
        topicPrefix: 'vaka',
        switchToMqtt: true,
      );
      expect(mqtt[0], RadarCommands.opSetMqttConfig);
      expect(mqtt[1], 12);
      expect(utf8.decode(mqtt.sublist(2, 14)), '192.168.1.50');
      expect(ByteData.sublistView(mqtt).getUint16(14, Endian.little), 1883);
      expect(mqtt[16], 4);
      expect(utf8.decode(mqtt.sublist(17, 21)), 'vaka');
      expect(mqtt[21], 1);
      expect(RadarCommands.transport(true), <int>[0x10, 1]);
      expect(RadarCommands.transportMode(2), <int>[0x10, 2]);
    });
  });

  group('ShadowTelemetry', () {
    test('decodes the optional 36-byte BLE 0007 payload', () {
      final raw = Uint8List(RadarGatt.shadowLength);
      final bd = ByteData.sublistView(raw);
      bd.setUint8(0, RadarGatt.shadowProtocolVersion);
      bd.setUint8(1, PresenceState.microMotion.code);
      bd.setUint8(2, PresenceState.presence.code);
      bd.setUint8(
        3,
        ShadowFlags.ready | ShadowFlags.breathReady | ShadowFlags.trained,
      );
      bd.setFloat32(4, 0.84, Endian.little);
      bd.setFloat32(8, 0.012, Endian.little);
      bd.setFloat32(12, 0.045, Endian.little);
      bd.setFloat32(16, 0.008, Endian.little);
      bd.setFloat32(20, 15.0, Endian.little);
      bd.setFloat32(24, 2.4, Endian.little);
      bd.setFloat32(28, 0.19, Endian.little);
      bd.setUint32(32, 42, Endian.little);

      final sh = ShadowTelemetry.decode(raw);
      expect(sh.version, 1);
      expect(sh.mlState, PresenceState.microMotion);
      expect(sh.fsmState, PresenceState.presence);
      expect(sh.ready, isTrue);
      expect(sh.breathReady, isTrue);
      expect(sh.modelTrained, isTrue);
      expect(sh.statesAgree, isFalse);
      expect(sh.mlConfidence, closeTo(0.84, 1e-5));
      expect(sh.dopplerBreathPower, closeTo(0.012, 1e-5));
      expect(sh.dopplerMicroPower, closeTo(0.045, 1e-5));
      expect(sh.dopplerMacroPower, closeTo(0.008, 1e-5));
      expect(sh.breathingBpm, closeTo(15.0, 1e-5));
      expect(sh.breathPeakRatio, closeTo(2.4, 1e-5));
      expect(sh.phaseVar, closeTo(0.19, 1e-5));
      expect(sh.inferenceCount, 42);
    });

    test('rejects truncated shadow payloads', () {
      expect(
        () => ShadowTelemetry.decode(Uint8List(12)),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
