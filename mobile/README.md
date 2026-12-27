# Vaka — companion app

Flutter app (Android + iOS) for the ESP32-S3 Wi-Fi CSI radar in the repository
root. It connects over Bluetooth Low Energy using protocol v2, streams
telemetry and CSI amplitudes for the four-state taxonomy (empty, presence,
micro-motion, motion), and lets you tune thresholds and run the five-stage
guided room setup.

See the [root README](../README.md) for the firmware, the BLE GATT wire format
and build instructions.

## Development

```bash
flutter pub get
flutter run          # with a radar advertising as CSI-Radar
flutter analyze
flutter test
```

`lib/models/radar_schema.dart` is the source of truth for packet encode/decode
and must stay in sync with `main/ble_service.c`.
