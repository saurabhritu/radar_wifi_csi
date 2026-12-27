# Vaka Phase 1 — Offline Doppler & ML Sidecar

Standalone Python pipeline that consumes Vaka's existing `CSI_DATA` serial CSV
captures with **zero firmware changes required**. Both scripts work with the
Python 3.9+ standard library out of the box (optional `requirements.txt` adds
`scikit-learn` RandomForest and `matplotlib` spectrogram PNG plotting).

## 1. Record labeled sessions
1. Connect to `CSI-Radar` in the Vaka app.
2. Turn on **Raw serial logging** (Tune tab or BLE command `0x09`).
3. Set the manual annotation (`empty`, `still`, `typing`, `breathing`, `walking`, `fan`).
4. Capture USB serial output to `.csv` files (one file per session is recommended for
   leak-free leave-one-session-out cross-validation).

> **Sampling-rate note:** By default `CONFIG_VAKA_RAW_LOG_INTERVAL_US=50000` (20 Hz,
> Nyquist 10 Hz), which resolves breathing (0.15–0.55 Hz) and slow gestures (1–5 Hz).
> For unaliased walking Doppler on PC, set `CONFIG_VAKA_RAW_LOG_INTERVAL_US=20000` (50 Hz)
> in `menuconfig` or run Phase 2 on-device shadow DSP (which always runs at the full packet rate).

## 2. Extract sanitized phase, Doppler bands, and features
```bash
python3 analysis/doppler.py session1.csv session2.csv \
  --out-csv analysis/features.csv \
  --out-json analysis/summary.json \
  --plot analysis/spectrogram.png
```

## 3. Train ML & compare side-by-side against FSM
```bash
python3 analysis/train.py session1.csv session2.csv \
  --out-report analysis/report.json \
  --export-header main/csi_ml_model_generated.h
```

To activate your trained C model on the ESP32-S3, copy or rename
`main/csi_ml_model_generated.h` over `main/csi_ml_model_generated.h` and rebuild
with `idf.py build`—`main/csi_ml.c` automatically picks it up via `__has_include`
and flips the BLE `0007` `model_trained` flag to `1`!
