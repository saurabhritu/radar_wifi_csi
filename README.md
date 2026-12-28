# Vaka — Wi-Fi CSI Human Activity Radar

![Vaka project preview: ESP32-S3 Wi-Fi CSI human activity radar with presence, micro-motion and motion states](docs/social-preview.png)

📖 **[Vaka Wiki](https://github.com/saurabhritu/radar_wifi_csi/wiki)** — architecture, signal processing, BLE/MQTT/WebSocket protocols, guided setup, mobile app, data analysis, build & flash, and troubleshooting.

**Vaka** is an ESP32-S3 Wi-Fi Channel State Information (CSI) sensing platform that studies how a Wi-Fi ecosystem responds to an empty room, a still human body, small local movement, and gross movement. It combines on-device signal processing, a self-calibrating baseline, a four-state hysteresis classifier, a five-stage guided room setup, and a binary Bluetooth Low Energy (BLE) GATT interface exposed to a Flutter companion app.

The project is positioned as **research-grade sensing infrastructure**, not a security product: it keeps sensing local, preserves raw serial observations for offline analysis, and documents its signal model, decision logic, wire formats, and known limits.

---

## 1. Research question

A Wi-Fi link is a distributed RF interferometer. Every subcarrier samples the superposition of direct, reflected and scattered propagation paths in a room. When a person enters, stands still, types, breathes, or walks, the multipath geometry changes at different rates and amplitudes. Vaka makes those differences observable and testable with low-cost ESP32 hardware:

| Condition | Physical interpretation | Typical CSI signature | Output code |
| --- | --- | --- | --- |
| **Empty** (`empty`) | No human perturbation of the multipath field | Small, stable deviation from the calibrated empty-room baseline | `0` |
| **Presence** (`presence`) | A human body is in the sensing area but largely stationary | Sustained slow shift in the multipath baseline with low fast fluctuation | `1` |
| **Micro-motion** (`micro_motion`) | Small local movement (typing, hand gestures, fidgeting, breathing-scale changes) | Energy in an intermediate temporal band above the empty floor, below macro motion | `2` |
| **Macro-motion** (`motion`) | Gross body translocation (walking, crossing the room) | Large, rapid fluctuation across many subcarriers | `3` |

The research question is deliberately scoped:

> Can a single ESP32 Wi-Fi link separate an empty room, static human presence, micro-motion, and macro-motion using interpretable, location-agnostic relative features and a small set of deployable thresholds?

The repo exposes every stage of that pipeline: raw/Normalized CSI amplitudes, band energies, adaptive references, normalized scores, state counters, thresholds, guided calibration metrics, and CSV logs.

---

## 2. System overview

```text
 ┌──────────────────────────┐          Wi-Fi CSI           ┌──────────────────────────┐
 │  ESP32-S3 · sensor STA   │◀───── 2.4 GHz multipath ────▶│  Dedicated AP or AP     │
 │  main/wifi_csi.c         │      (periodic traffic)     │  (ESP32-S3 or router)   │
 │  · CSI capture           │                             └──────────────────────────┘
 │  · relative features     │
 │  · 4-state FSM           │
 │  · guided setup          │        BLE GATT v2           ┌──────────────────────────┐
 │  · serial CSV logging    │◀────────────────────────────▶│  Vaka Flutter app        │
 │  main/ble_service.c      │  telemetry / config / cmd    │  live · tune · guided    │
 └──────────────────────────┘  amplitudes / device info     │  device                  │
                                                           └──────────────────────────┘
```

- **Sensing node**: ESP32-S3 running ESP-IDF v6.0, capturing CSI from Wi-Fi traffic and classifying locally.
- **Illuminator**: a second ESP32 configured as `CSI_WIFI_ROLE_DEDICATED_AP` (recommended, steady 20 ms UDP broadcast traffic) or a normal access point with steady background traffic.
- **Companion**: Flutter app (`mobile/`) over BLE GATT, plus optional USB serial `CSI_DATA` CSV capture for experiments.
- **No cloud, no camera, no embedded web server.** The previous HTTP/WebSocket dashboard path was intentionally removed; telemetry lives on BLE and serial.

### Repository layout

```text
main/
  main.c                  role, Wi-Fi credentials, tuning defaults, entry point
  wifi_csi.c/.h           CSI capture, feature extraction, 4-state FSM, guided setup, CSV
  ble_service.c/.h        Bluedroid BLE GATT v2 server (+ optional 0007 shadow char)
  Kconfig.projbuild       CONFIG_VAKA_SHADOW_ENABLE, CONFIG_VAKA_RAW_LOG_INTERVAL_US
  csi_doppler.c/.h        1x1 SISO phase sanitization, resampling, Goertzel Doppler bands
  csi_ml.c/.h             lightweight Random Forest C inference engine
  csi_ml_model_default.h  untrained baseline heuristic tree bundle (fallback)
  csi_shadow.c/.h         low-priority read-only FreeRTOS shadow task
  mqtt_service.c/.h       zero-dependency MQTT 3.1.1 client (NVS broker + mode)
  ws_service.c/.h         headless WebSocket API (ws://vaka.local/ws) + mDNS
analysis/
  doppler.py              offline phase sanitization, Doppler bands & 12-feature CSV export
  train.py                leave-one-session-out CV vs FSM + C header exporter
  mqtt_logger.py          interactive MQTT telemetry CSV logger + human truth labeller
  requirements.txt        optional numpy / scikit-learn / matplotlib enhancements
  README.md               Phase 1 workflow guide
mobile/                   Vaka Flutter companion app (Android + iOS)
docs/banner.png           wide README banner
docs/social-preview.png   1280×640 GitHub social preview banner
partitions.csv            4 MB flash layout: 3 MB factory app
sdkconfig.defaults        Wi-Fi CSI, BLE-only Bluedroid, coexistence, shadow defaults
CMakeLists.txt            ESP-IDF project definition
```

---

## 3. Signal model and on-device processing

### 3.1 Channel model

For subcarrier $k$ at time $t$, the measured channel is the sum of propagation paths $p$:

$$
H_k(t) = \sum_p a_p(t)\, e^{-j 2\pi f_k \tau_p(t)}
$$

Vaka works on the amplitude magnitude $|H_k(t)|$. To remove per-frame automatic gain control (AGC) and absolute path-loss effects, each frame is normalized by its own mean across usable subcarriers:

$$
A_k(t) = \frac{|H_k(t)|}{\frac{1}{K}\sum_{j=1}^{K}|H_j(t)|}
$$

Frames with too few usable subcarriers are ignored (`CSI_MIN_EFFECTIVE_SUBCARRIERS = 12`), weak frames below `-88 dBm` are dropped from the CSI queue, and an optional single-bin notch can be configured through the app or BLE command.

### 3.2 Temporal filter banks and features

Each valid subcarrier keeps three exponential moving averages (EMAs), all operating on normalized amplitude:

| State | EMA coefficient $\alpha$ | Nominal time constant at 50 Hz | Role |
| --- | ---: | ---: | --- |
| `fast` | `0.42` | ~40 ms | Short-term response |
| `slow` | `0.08` | ~250 ms | Intermediate response / occupancy carrier |
| `micro` | `0.025` | ~800 ms | Very-slow background reference |

Three raw energy families are derived per frame:

- **Occupancy / presence energy**: deviation of the slow state from the adaptive empty-room baseline, averaged over subcarriers.
- **Macro-motion energy**: $|fast - slow|$, averaged plus peak-weighted (`0.65 × mean + 0.35 × peak`) to capture large, rapid multipath changes.
- **Micro-motion energy**: $|slow - micro|$, averaged plus peak-weighted (`0.70 × mean + 0.30 × peak`) to capture slower local perturbation above the very-slow background.
- **Stability score**: how much of the current deviation is explained by occupancy rather than fast or micro movement:

$$
\text{stability} = \frac{E_{occ}}{E_{occ} + E_{motion,avg} + 1.5\,E_{micro} + \epsilon}
$$

Self-calibrating references keep the scores comparable across rooms and hardware:

$$
R_{occ} = \max\left(0.30,\; \text{floor}_{occ} + 2.0\,\text{jitter}_{occ}\right)
$$
$$
R_{motion} = \max\left(0.20,\; \text{floor}_{motion} + 1.8\,\text{jitter}_{motion}\right)
$$
$$
R_{micro} = \max\left(0.06,\; \text{floor}_{micro} + 2.2\,\text{jitter}_{micro}\right)
$$

The raw energies are divided by these references to produce relative scores (`occupancy_score`, `motion_score`, `micro_score`), which are smoothed with a short EMA (`α = 0.24`) before classification. Because thresholds act on dimensionless relative scores, no per-room absolute calibration constant is required; guided setup measures site-specific contrast instead.

### 3.3 Empty-room baseline and calibration guard

- Calibration collects `80` accepted frames (`CSI_BASELINE_CALIBRATION_FRAMES`) while adapting the per-subcarrier empty baseline and the occupancy / motion / micro floors and jitters.
- After the first few frames, the guard checks whether the room still looks occupied; if so, calibration restarts and logs a warning. `Force calibration` bypasses the guard when explicitly requested.
- Once ready, the empty baseline drifts slowly only while the scene is quiet and classified `empty`. During detected presence or motion the baseline is held almost frozen to prevent absorbing the person into the background.
- Each frame reports calibration progress (`0..100`) over telemetry; the app blocks guided sampling until the baseline is ready.

### 3.4 Four-state finite-state machine

Classification is a debounced FSM with asymmetric hysteresis and an explicit hold window. Default policy:

| Parameter | Default | Meaning |
| --- | ---: | --- |
| Motion enter threshold | `1.05` | Relative macro-motion score for entry |
| Motion clear threshold | `0.82` | Macro-motion must fall below before settling |
| Micro-motion enter threshold | `1.11` | Relative micro-motion score for entry |
| Micro-motion clear threshold | `0.91` | Hysteresis exit from micro-motion |
| Presence enter threshold | `0.99` | Occupancy score for static presence |
| Presence clear threshold | `0.85` | Occupancy score below which presence can clear |
| Motion confirm frames | `8` | Consecutive macro candidates |
| Micro-motion confirm frames | `12` | Consecutive micro candidates |
| Static confirm frames | `16` fixed | Consecutive static candidates |
| Clear confirm frames | `96` | Consecutive quiet frames before `empty` |
| Presence hold frames | `220` fixed | Grace period before clearing |

Entry order is priority-ordered: **motion → micro-motion → presence → empty**.

- A macro candidate requires `motion_score ≥ motion_enter`, with a stronger `1.10 ×` margin when entering cold (from another state); motion is maintained until `motion_score < motion_clear`.
- A micro candidate requires `motion_score < motion_enter`, `micro_score ≥ micro_enter`, and either occupancy near the presence band or an already non-empty state. Micro-motion is maintained until `micro_score < micro_clear` (while macro motion remains below entry).
- A static candidate requires `occupancy_score ≥ presence_enter`, `stability_score ≥ 0.52`, and both motion/micro scores below their entry thresholds. Static presence is maintained with a slightly relaxed occupancy floor and `stability ≥ 0.42`.
- `empty` requires occupancy below `0.88 × presence_clear`, motion at or below `motion_clear`, micro at or below `micro_clear`, and an expired hold window.
- Every active candidate refreshes the hold counter; a non-empty transition also increments `state_event_count`.

This yields a simple, inspectable decomposition: **slow baseline shift = presence**, **intermediate-band ripple = micro-motion**, **wideband rapid change = motion**, with confirmation counters and hold frames suppressing flicker. The firmware also counts low-confidence `disturbance` events when motion energy rises without occupancy evidence (possible fans, doors, or router traffic).

---

## 4. Guided setup and placement validation

Vaka exposes guided setup as five manual, sampling-controlled stages. Nothing is aggregated until the app explicitly starts sampling for the current stage; the user advances only after the empty-room baseline is ready.

| Stage | Code | Collected statistic | Purpose |
| --- | ---: | --- | --- |
| Empty room | `1` | Motion and micro means on the calibrated baseline | Noise floor |
| Walk test | `2` | Peak and mean macro-motion score | Macro-motion contrast |
| Still test | `3` | Mean occupancy score while stationary | Presence contrast |
| Micro-motion test | `4` | Mean micro-motion score during typing / hand gestures | Micro-motion contrast |
| Clear test | `5` | Mean occupancy and motion after leaving | Reconfirm empty floor |
| Complete | `6` | Suggested thresholds | Review and apply |

Derived contrasts:

- `motion_contrast = walk_peak_motion − empty_mean_motion`
- `static_contrast = still_mean_occupancy − clear_mean_occupancy`
- `micro_contrast = micro_mean_micro − empty_mean_micro`

Suggested profile modes:

| Mode | Meaning |
| --- | --- |
| `balanced` | Motion, presence and micro-motion all show usable contrast; all thresholds suggested |
| `presence_only` | Presence and motion are usable, but micro-motion contrast is weak; micro thresholds stay at defaults |
| `motion_only` | Static presence is unreliable; only macro-motion thresholds are tuned |
| `rejected` | Motion contrast is too low to tune safely; profile cannot be applied |
| `incomplete` | One or more stages lack samples |

The result label (`weak`, `fair`, `good`, `strong`, `motion_only`, `presence_only`) summarises contrast quality. Applying a profile updates the live detection profile and gates on the rejection check; suggested values are clamped to safe ranges before use.

### Setup readiness score

Independently of guided setup, the firmware computes a placement/readiness score (`0..100`) from:

| Component | Weight |
| --- | ---: |
| Packet rate (`10..45 Hz` useful band) | 26 |
| Packet-rate jitter | 16 |
| RSSI placement (`-88..-22 dBm` useful band) | 18 |
| Usable subcarrier count | 16 |
| Empty-baseline stability | 16 |
| CSI queue drop rate | 8 |

`deployment_ready` requires detection enabled, a completed baseline, and a score ≥ 65 (or dedicated-AP mode, which is treated as a provider and reported as `100`). The Info characteristic exposes a human-readable next step and a machine-readable reason code such as `wifi_disconnected`, `empty_room_calibration`, `low_packet_rate`, `weak_rssi`, `too_few_subcarriers`, `noisy_baseline`, or `ready_for_validation`.

---

## 5. BLE GATT protocol (v2)

- **Service UUID**: `8f5a0001-3c7e-4b2d-9e61-4a7c8d2f1b00`
- **Device name**: `CSI-Radar`
- **Protocol version**: `2` (firmware `1.2.0`)
- **Encoding**: little-endian; IEEE-754 `f32`, `u16`, `u32`, `u8` unless noted.
- **MTU**: local MTU 247; client requests 247 after connecting. Reads are chunked with GATT long-read offsets; notifications clamp payloads to the negotiated MTU. Amplitude payloads clamp to `(MTU − 3 − 5) / 2` subcarriers.
- **Advertising**: 128-bit service UUID in advertising data, device name in scan response; advertising restarts after disconnect or link loss.
- **Transport security**: no bonding/encryption; intended for local bench / trusted environments.

| UUID suffix | Characteristic | Properties | Size / cadence |
| --- | --- | --- | --- |
| `…0002…` | Telemetry | read, notify | `88` bytes, 10 Hz notifications |
| `…0003…` | Config | read, write | `40` bytes |
| `…0004…` | Command | write | opcode + optional payload |
| `…0005…` | Amplitudes | read, notify | `5 + 2 × count` bytes, 5 Hz notifications |
| `…0006…` | Info | read | `246` bytes fixed ASCII / metadata |
| `…0007…` | Shadow Doppler/ML *(optional)* | read, notify | `36` bytes, 2 Hz notifications (version `1`) |

### 5.1 Telemetry — `0002` (88 B)

| Offset | Type | Field |
| ---: | --- | --- |
| 0 | u8 | protocol version (`2`) |
| 1 | u8 | presence state: `0` empty, `1` presence, `2` micro-motion, `3` motion |
| 2 | u8 | calibration percent `0..100` |
| 3 | u8 | reported subcarrier count |
| 4 | u8 | valid subcarrier count |
| 5 | u8 | flags (below) |
| 6 | u8 | guided stage: `0` idle, `1` empty, `2` walk, `3` still, `4` micro-motion, `5` clear, `6` complete |
| 7 | u8 | setup quality score `0..100` |
| 8 | f32 | macro-motion score |
| 12 | f32 | occupancy score |
| 16 | f32 | stability score |
| 20 | f32 | packet rate (Hz) |
| 24 | f32 | average RSSI (dBm) |
| 28 | f32 | raw macro-motion energy |
| 32 | f32 | raw occupancy energy |
| 36 | f32 | active motion threshold |
| 40 | u32 | processed frames |
| 44 | u32 | state event count |
| 48 | u16 | samples collected in current guided stage |
| 50 | u16 | CSI queue drops (clamped to `u16`) |
| 52 | f32 | guided suggested motion threshold |
| 56 | f32 | guided suggested presence-enter threshold |
| 60 | f32 | guided motion contrast |
| 64 | f32 | guided static contrast |
| 68 | f32 | **micro-motion score** |
| 72 | f32 | **raw micro-motion energy** |
| 76 | f32 | **active micro-motion enter threshold** |
| 80 | f32 | **guided suggested micro-motion enter threshold** |
| 84 | f32 | **guided micro-motion contrast** |

Telemetry flags (byte 5): bit 0 detection enabled, bit 1 baseline ready, bit 2 Wi-Fi connected, bit 3 guided setup active, bit 4 guided sampling, bit 5 force calibration, bit 6 calibration guard blocked, bit 7 deployment ready.

### 5.2 Config — `0003` (40 B)

| Offset | Type | Field |
| ---: | --- | --- |
| 0 | u8 | protocol version (`2`) |
| 1 | u8 | flags: bit 0 detection, bit 1 raw serial logging, bit 2 force calibration |
| 2 | u8 | Wi-Fi role: `0` sensor STA, `1` dedicated AP |
| 3 | u8 | motion confirm frames (`1..100`; `0` falls back to default; firmware clamps above `100`) |
| 4 | f32 | motion threshold (also updates motion enter) |
| 8 | f32 | motion enter threshold |
| 12 | f32 | motion clear threshold |
| 16 | f32 | presence enter threshold |
| 20 | f32 | presence clear threshold |
| 24 | f32 | notch filter frequency (Hz, `0` = off) |
| 28 | u8 | clear confirm frames (`1..100`) |
| 29 | u8 | **micro-motion confirm frames** (`1..100`) |
| 30–31 | — | reserved, write zero |
| 32 | f32 | **micro-motion enter threshold** |
| 36 | f32 | **micro-motion clear threshold** |

Writes must be `40` bytes with version byte `2`. Valid finite values are applied live; reading returns the current engine snapshot. The engine sanitizes the profile so `motion_enter ≥ micro_enter ≥ micro_clear` and `presence_clear ≤ presence_enter`, and clamps thresholds to safe ranges. The mobile app clamps confirm frames to `2..100` before writing.

### 5.3 Command — `0004` (write)

| Opcode | Payload | Action |
| --- | --- | --- |
| `0x01` | — | Recalibrate empty-room baseline |
| `0x02` | u8 bool | Set detection enabled |
| `0x03` | — | Start guided setup |
| `0x04` | — | Advance guided stage |
| `0x05` | — | Cancel guided setup |
| `0x06` | — | Apply guided profile |
| `0x07` | — | Start sampling current guided stage |
| `0x08` | u8 bool | Set force calibration |
| `0x09` | u8 bool | Set raw serial logging |
| `0x0A` | ASCII | Set manual annotation (empty means `none`, max 23 chars) |
| `0x0B` | f32 | Set notch frequency (Hz) |
| `0x0C` | f32 | Set motion threshold |
| `0x0D` | `[sLen][ssid][pLen][pass]` | Save router Wi-Fi credentials to NVS and reconnect |
| `0x0E` | u8 role | Save Wi-Fi role (`0` STA, `1` AP) to NVS and reboot |
| `0x0F` | `[hLen][host][port:u16LE][pLen][prefix][mode]` | Save MQTT config to NVS (`mode`: `0` save, `1` MQTT-only, `2` BLE+MQTT) |
| `0x10` | u8 mode | Save transport mode (`0` BLE, `1` MQTT-only, `2` BLE+MQTT) and reboot |

Command writes receive a GATT response: `ESP_GATT_OK`, `ESP_GATT_INVALID_ATTR_LEN` for malformed payloads, or `ESP_GATT_REQ_NOT_SUPPORTED` for unknown opcodes.

### 5.4 Amplitudes — `0005`

| Offset | Type | Field |
| ---: | --- | --- |
| 0 | u8 | protocol version (`2`) |
| 1 | u16 | sequence number (wraps) |
| 3 | u8 | `count` amplitudes included |
| 4 | u8 | valid subcarrier count |
| 5 | u16 × count | amplitude × 100, clamped to `0..65535` |

A full read returns up to 128 subcarriers (`261` bytes). Notifications clamp `count` to the negotiated MTU and are pushed at 5 Hz.

### 5.5 Info — `0006` (246 B, read)

| Offset | Length | Field |
| ---: | ---: | --- |
| 0 | 1 | protocol version (`2`) |
| 1 | 1 | Wi-Fi role |
| 2 | 1 | Wi-Fi connected (`0/1`) |
| 3 | 1 | reserved |
| 4 | 10 | firmware version ASCII (`1.2.0`) |
| 14 | 16 | device name (`CSI-Radar`) |
| 30 | 20 | sensor STA IPv4 address |
| 50 | 12 | setup quality (`poor` / `fair` / `good` / `excellent`) |
| 62 | 64 | setup next step |
| 126 | 64 | setup limiter reason code |
| 190 | 16 | guided profile mode (`incomplete`, `balanced`, `presence_only`, `motion_only`, `rejected`) |
| 206 | 16 | guided result (`incomplete`, `weak`, `fair`, `good`, `strong`, `motion_only`, `presence_only`) |
| 222 | 24 | manual annotation |

All strings are NUL-padded fixed-width ASCII. The Flutter decoder in `mobile/lib/models/radar_schema.dart` mirrors `main/ble_service.c` and is covered by protocol tests.

### 5.6 Shadow Telemetry — `0007` (36 B, read/notify, optional)

Exposed when `CONFIG_VAKA_SHADOW_ENABLE=y` (default). Existing `0002`–`0006` layouts are untouched, so older apps ignore `0007` and newer apps skip it gracefully on older firmware.

| Offset | Type | Field |
| ---: | --- | --- |
| 0 | u8 | shadow format version (`1`) |
| 1 | u8 | shadow ML state (`0` empty, `1` presence, `2` micro-motion, `3` motion) |
| 2 | u8 | primary FSM state snapshot at inference time |
| 3 | u8 | flags: bit 0 `ready`, bit 1 `breath_ready`, bit 2 `model_trained`, bit 3 `states_agree` |
| 4 | f32 | ML top-class confidence (`0.0..1.0`) |
| 8 | f32 | Doppler breathing-band power (`0.15–0.55 Hz`) |
| 12 | f32 | Doppler micro-motion power (`1.0–5.0 Hz`) |
| 16 | f32 | Doppler macro-motion power (`6.0–18.0 Hz`) |
| 20 | f32 | estimated breathing rate (BPM, `0` while warming up) |
| 24 | f32 | breathing-band peak-to-mean ratio |
| 28 | f32 | sanitized phase variance (`rad²`) |
| 32 | u32 | shadow inference count |

---

## 6. Raw CSI serial logging and experiment data

Enable **Raw serial logging** (Config flag bit 1 or command `0x09`) to stream observations over USB serial. Logging is opt-in at boot (`RAW_LOGGING_ENABLED false`) and can be toggled at runtime. Serial emission is throttled to at most one row per `50 ms` (≤ 20 Hz), while on-device feature processing runs on every accepted frame.

Header and rows:

```text
CSI_DATA_HEADER,<column names...>
CSI_DATA,<timestamp_us>,<rssi>,...,<iq_vector>
```

The CSV groups recorded for each row are:

1. **Frame and link**: `timestamp_us`, `rssi`, `num_subcarriers`, `valid_subcarriers`, `processed_frames`, `packet_rate_hz`.
2. **Run state**: `detection_enabled`, `baseline_ready`, `calibration_percent`, `presence_state`, `manual_annotation`, `force_calibration_enabled`, `calibration_guard_blocked`, `calibration_guard_hits`, `guided_stage`.
3. **Features and scores**: `occupancy_score`, `motion_score`, `micro_score`, `stability_score`; raw `occupancy_energy`, `motion_avg_energy`, `motion_energy`, `micro_energy`; references `occupancy_ref`, `motion_ref`, `micro_ref`.
4. **Thresholds and hysteresis**: `motion_threshold`, `motion_enter`, `motion_clear`, `micro_enter`, `micro_clear`, `presence_enter`, `presence_clear`; counters `macro_frames`, `micro_frames`, `static_frames`, `clear_frames`, `presence_hold_frames`.
5. **Events and RF**: `state_event_count`, `disturbance_count`, `notch_hz`, `last_timestamp_us`, `src_mac`, and `iq_vector`.

`iq_vector` is a `|`-separated list of raw signed CSI pairs (`imag:real`) per subcarrier, preserving the unprocessed observations for offline feature design, ground-truth annotation, and replay.

### Suggested experimental protocol

1. Flash one board as the dedicated AP and one as the sensor STA; place them across the area to illuminate the region of interest.
2. Connect with the app, confirm the readiness score and packet cadence, and keep the room empty through baseline calibration.
3. Run the five guided stages in order (empty, walk, still, micro-motion, clear), using the same annotated activities intended for evaluation.
4. Apply the suggested profile and optionally enable raw serial logging.
5. Record sessions with manual annotations describing ground truth (empty, seated/typing, walking, etc.) and retain the CSV for analysis.
6. Compare observed `presence_state` against annotations using both the FSM output and the continuous `motion_score`, `micro_score`, `occupancy_score`, and `stability_score`. Changing furniture, router/channel, or board placement changes the multipath field: recalibrate and re-run guided setup.

---

## 7. Companion app (Vaka)

The Flutter app in [`mobile/`](mobile/) uses a restrained Nordic interface (birch-paper surfaces, spruce ink, fjord actions, pine for presence, wheat for micro-motion, falu red for motion) and communicates only over the BLE GATT v2 service.

- **Connect** — scans for `CSI-Radar`, shows RSSI, remembers the last radar, and requests a 247-byte MTU.
- **Live** — state card and hand-painted state glyph, calibration progress, detection toggle, packet rate/RSSI/frame counters, relative score meters for macro-motion, micro-motion, presence occupancy and stability, a recent motion + micro-motion trace with both thresholds, an optional **FSM vs Doppler / ML (shadow)** comparison card (live match/diff badge, agreement %, breathing BPM, phase variance, Doppler band meters, `HEURISTIC` vs `TRAINED RF` tag), CSI amplitude spectrum, and waterfall history.
- **Tune** — detection, force-calibration and raw-logging switches; sliders for motion threshold/clear, micro-motion enter/clear, presence enter/clear, and notch; steppers for motion, micro-motion and clear confirm frames; baseline recalibration.
- **Guided** — readiness summary and the five-stage manual walkthrough with per-stage sampling control, live samples/motion/micro metrics, result summary, and one-tap profile application.
- **Device** — firmware/role/Wi-Fi/MTU details, placement readiness, guided profile, manual session annotation, and disconnect.

```bash
cd mobile
flutter pub get
flutter run       # with a radar advertising as CSI-Radar
flutter analyze
flutter test
```

Android BLE/location permissions are declared in `mobile/android/app/src/main/AndroidManifest.xml`; iOS usage descriptions are in `mobile/ios/Runner/Info.plist`.

---

## 8. Firmware build and flash

Requirements: ESP-IDF **v6.0**, an ESP32-S3 board, and a second ESP32/ESP32-S3 (or an existing access point) for the Wi-Fi link.

Configure role, credentials and defaults in [`main/main.c`](main/main.c):

```c
#define DEVICE_ROLE CSI_WIFI_ROLE_SENSOR_STA
#define WIFI_SSID "CSI-LAB"
#define WIFI_PASSWORD "csi-lab-123"
#define MOTION_THRESHOLD 1.05f
#define MOTION_CONFIRM_FRAMES 8
#define MICRO_CONFIRM_FRAMES 12
#define CLEAR_CONFIRM_FRAMES 96
```

Build and flash:

```bash
source ~/.espressif/tools/activate_idf_v6.0.sh
idf.py set-target esp32s3
idf.py build
idf.py flash monitor
```

The custom `partitions.csv` assigns a 3 MB factory app partition on 4 MB flash (`sdkconfig.defaults` sets 4 MB flash, custom partition table, Wi-Fi CSI, Bluedroid BLE-only GATT server, and software coexistence). Delete local `sdkconfig`/`build/` if you change `sdkconfig.defaults` and want a clean regeneration.

### Wi-Fi + BLE coexistence

Both radios share the 2.4 GHz front end. The build enables:

- ESP-IDF software coexistence (`CONFIG_ESP_COEX_SW_COEXIST_ENABLE=y`) and balanced preference.
- BLE 4.2 legacy advertising only; Classic Bluetooth, GATTC and SMP disabled to reduce RAM.
- FreeRTOS tick rate 1000 Hz and enlarged timer/event task stacks.
- The BLE service starts after `csi_engine_init()` so coexistence is active before advertising.

### Hardware and roles

- **Sensor STA**: joins the configured Wi-Fi network, captures CSI from traffic, and advertises `CSI-Radar` over BLE.
- **Dedicated AP**: `CSI_WIFI_ROLE_DEDICATED_AP` creates a softAP and emits periodic UDP broadcast traffic (`20 ms` default, port `3333`) for a steady CSI source. The sensor and dedicated AP are separate boards because each runs one configured role.

---

## 9. Connectivity Modes, MQTT & Headless WebSocket API

Vaka supports three selectable transport modes saved in NVS (plus a local WebSocket backend when connected to Wi-Fi):

| Mode | Code | Behavior | Best for |
| --- | ---: | --- | --- |
| **BLE only** *(default)* | `0` | Classic GATT v2 (`0002`–`0007`) | First-time setup, Wi-Fi/role config |
| **MQTT only (BLE off)** | `1` | Zero BLE radio switching; auto-reverts to BLE after 60 s without Wi-Fi | **Recommended for clean CSI data collection** |
| **BLE + MQTT** | `2` | Both active simultaneously | Live threshold tuning + remote MQTT logging |

### MQTT 3.1.1 (`main/mqtt_service.c` & `analysis/mqtt_logger.py`)
- Default broker: **`test.mosquitto.org:1883`**, topic prefix **`vaka`** (editable over BLE `0x0F` and saved in NVS). Uses a 5 s handshake timeout and unique MAC-based client ID (`vaka-<mac3>`). *Note: `test.mosquitto.org` is a public, unencrypted test broker—use a unique prefix or a local broker for private sessions.*
- Publishes **2 Hz QoS 0 JSON** to `<prefix>/telemetry` (unified schema matching WebSocket; `amps` array is **off by default** for clean CSI logging and toggleable live via `amps:1` / `amps:0`).
- Subscribes to `<prefix>/cmd`: `truth:<label>`, `detect:1|0`, `recal`, `raw:1|0`, `amps:1|0`, `role:sta|ap`, `transport:ble|mqtt|both`.
- The Flutter **Connect** screen includes **Connect via MQTT** to open the exact same Live, Tune, Device, and CSV logger UI over MQTT.
- Interactive laptop logger + ground-truth labeller:
  ```bash
  python3 analysis/mqtt_logger.py --host test.mosquitto.org --out session1.csv
  ```

### Headless WebSocket API + mDNS (`main/ws_service.c`)
- Serves **`ws://vaka.local/ws`** (no webpage/HTML) whenever `CONFIG_VAKA_WS_ENABLE=y` and `CONFIG_HTTPD_WS_SUPPORT=y`.
- Includes a zero-dependency UDP mDNS A-record responder for **`vaka.local`** (`224.0.0.251:5353`). *Note: on Android builds that do not resolve `.local` mDNS names, enter the board's IPv4 address directly.*
- Streams the unified JSON telemetry at **4 Hz** (with optional 64-subcarrier `amps` array, **on by default** and toggleable via `amps:1` / `amps:0`) and accepts the same text commands as MQTT `<prefix>/cmd`.
- The Flutter **Connect** screen includes **Connect via Wi-Fi** (default `vaka.local`, editable to an IP) to open the exact same Live, Tune, Device, and CSV logger interface over WebSocket (with clamped cubic Bezier spline smoothing on live charts).

### On-Phone CSV Logger & Ground-Truth Labels
- The **Device** tab includes **CSV logger** (`Record` / `Stop` / `Save` / `Copy` / `Clear`) logging 10 Hz FSM scores, shadow Doppler/ML outputs, and human truth tags directly on-phone (saves `vaka_session_<timestamp>.csv` to Android Downloads).
- Quick ground-truth chips (`empty`, `presence`, `typing`, `walking`, `breathing`, `fan`) update `manual_annotation` on the ESP32 so BLE, MQTT, WebSocket, and USB serial logs stay synchronized.

---

## 10. Shadow Doppler + ML pipeline (Phases 1–3)

Vaka includes a strictly additive **Phase/Doppler + ML shadow pipeline** to benchmark against the primary four-state FSM without altering FSM decisions:

1. **Offline sidecar (`analysis/`)** — zero external dependencies (Python 3.9+ stdlib; optional `scikit-learn` and `matplotlib` in `analysis/requirements.txt`). Parses `CSI_DATA` CSV logs, performs single-antenna (1×1 SISO) phase sanitization (unwrap + OLS linear slope/offset removal across stable subcarriers), uniform timestamp resampling, and Hann-windowed Goertzel Doppler band extraction (`0.15–0.55 Hz` breathing, `1–5 Hz` micro, `6–18 Hz` macro):
   ```bash
   python3 analysis/doppler.py session1.csv session2.csv --out-csv analysis/features.csv
   python3 analysis/train.py session1.csv session2.csv \
     --out-report analysis/report.json \
     --export-header main/csi_ml_model_generated.h
   ```
   By default `CONFIG_VAKA_RAW_LOG_INTERVAL_US=50000` (20 Hz, Nyquist 10 Hz), which resolves breathing and micro-motion; set it to `20000` (50 Hz) in `menuconfig` for unaliased walking Doppler logs.
2. **On-device shadow engine (`main/csi_doppler.c`, `main/csi_ml.c`, `main/csi_shadow.c`)** — runs in a priority-2 FreeRTOS task fed by a non-blocking queue (`CONFIG_VAKA_SHADOW_ENABLE=y`). Inference executes at ~2 Hz using dual-timescale buffers (96-frame fast Doppler + 256-sample 10 Hz slow buffer for ~25.6 s breathing resolution). `main/csi_ml.c` automatically switches to `main/csi_ml_model_generated.h` via `__has_include` once exported; otherwise it runs the untrained `default_heuristic` tree bundle (`model_trained=0`).
3. **Non-breaking BLE `0007` + Live comparison card** — streams side-by-side FSM vs. ML state, confidence, agreement rate, breathing BPM, phase variance, and Doppler band power without changing BLE `0002`–`0006`.

---

## 11. Limitations and responsible use

- **Presence taxonomy, not identification.** Vaka detects activity conditions; it does not count people reliably, identify individuals, or reconstruct gestures. Micro-motion is a relative band-energy score, not Doppler-resolved motion tracking.
- **Environment sensitivity.** Multipath geometry, furniture, board placement, channel changes and nearby moving objects (fans, doors, curtains) affect the field. Recalibrate and re-run guided setup after material changes.
- **Single-link scope.** One sensor link trades spatial resolution for low cost and interpretability. Multi-link or antenna-diversity deployments are future work.
- **Heuristic thresholds.** Defaults and guided suggestions are starting points derived from relative contrast; formal accuracy requires annotated sessions across rooms, distances and activity intensities.
- **Trusted local link.** BLE GATT is unauthenticated and unencrypted in this build. Do not expose the service as an untrusted remote control plane. No images, audio, or cloud uploads are used.
- **Serial overhead.** Raw CSI logging increases serial bandwidth and CPU cost; keep it opt-in for experiments and throttle appropriately.

---

## 12. Status

| Component | State |
| --- | --- |
| Firmware (`esp32s3`, ESP-IDF v6.0) | protocol v2 / `1.2.0`; 4-state FSM, Doppler/ML shadow engine, NVS Wi-Fi/role config, MQTT 3.1.1, headless WebSocket + mDNS (`vaka.local`) |
| Offline pipeline (`analysis/`) | `doppler.py`, `train.py` (LOO-session CV + C header export), `mqtt_logger.py` interactive truth labeller |
| BLE GATT service | `0002`–`0006` unchanged + optional `0007` shadow telemetry (`36 B`, 16/32 attrs) + opcodes `0x0D`–`0x10` |
| Flutter app (`mobile/`) | `flutter analyze` clean, 14/14 tests pass; BLE + WebSocket + MQTT clients, shadow comparison card, spline charts, optional waveform toggle, Wi-Fi/role/MQTT config, on-phone CSV logger |
| Serial logging | `CSI_DATA_HEADER` + `CSI_DATA` rows with micro-motion fields and raw IQ vector (`CONFIG_VAKA_RAW_LOG_INTERVAL_US`) |
