#!/usr/bin/env python3
"""Offline Phase Sanitization, Doppler STFT & Feature Extraction for Vaka CSI logs.

Zero external dependencies required (Python 3.9+ stdlib).
Parses `CSI_DATA_HEADER` / `CSI_DATA` CSV streams produced by `main/wifi_csi.c`
without modifying firmware or BLE protocol v2.

Matches firmware definitions:
  - Stable subcarriers: sc in [6..26] U [38..58] (42 subcarriers)
  - iq_vector format:   imag:real pairs separated by '|'
  - Shared 12-feature vector (VAKA_ML_NUM_FEATURES = 12) for C model export.
"""

from __future__ import annotations

import argparse
import csv
import json
import math
import statistics
import sys
from dataclasses import dataclass, asdict
from pathlib import Path
from typing import Dict, List, Optional, Sequence, Tuple

STABLE_SUBCARRIERS: Tuple[int, ...] = tuple(
    sc for sc in range(6, 59) if not (26 < sc < 38)
)

STATE_TO_CODE: Dict[str, int] = {
    "empty": 0,
    "no_presence": 0,
    "clear": 0,
    "presence": 1,
    "still": 1,
    "stationary": 1,
    "micro_motion": 2,
    "micro": 2,
    "typing": 2,
    "gesture": 2,
    "breathing": 1,
    "motion": 3,
    "walk": 3,
    "walking": 3,
}

CODE_TO_STATE: Tuple[str, ...] = ("empty", "presence", "micro_motion", "motion")

FEATURE_NAMES: Tuple[str, ...] = (
    "occupancy_score",
    "motion_score",
    "micro_score",
    "stability_score",
    "amp_var",
    "amp_iqr",
    "phase_var",
    "doppler_breath_power",
    "doppler_micro_power",
    "doppler_macro_power",
    "breath_peak_ratio",
    "motion_to_micro_ratio",
)

# Frequency bands (Hz) matching main/csi_doppler.c
BREATH_BINS_HZ: Tuple[float, ...] = (0.15, 0.20, 0.25, 0.30, 0.35, 0.40, 0.45, 0.50, 0.55)
MICRO_BINS_HZ: Tuple[float, ...] = (1.0, 2.0, 3.0, 4.0, 5.0)
MACRO_BINS_HZ: Tuple[float, ...] = (6.0, 9.0, 12.0, 15.0, 18.0)


@dataclass
class CsiRow:
    timestamp_us: int
    rssi: int
    num_subcarriers: int
    valid_subcarriers: int
    processed_frames: int
    packet_rate_hz: float
    presence_state: str
    fsm_code: int
    manual_annotation: str
    occupancy_score: float
    motion_score: float
    micro_score: float
    stability_score: float
    norm_amps: List[float]
    sanitized_phase: List[float]
    sc_indices: List[int]


@dataclass
class WindowFeatures:
    session_id: str
    start_s: float
    end_s: float
    effective_fs_hz: float
    n_frames: int
    label_str: str
    label_code: int
    fsm_majority_code: int
    breathing_bpm: float
    nyquist_hz: float
    features: List[float]


def is_stable_subcarrier(sc: int) -> bool:
    return 6 <= sc <= 58 and not (26 < sc < 38)


def unwrap_phase(phases: Sequence[float]) -> List[float]:
    if not phases:
        return []
    out = [phases[0]]
    for idx in range(1, len(phases)):
        diff = phases[idx] - phases[idx - 1]
        while diff > math.pi:
            diff -= 2.0 * math.pi
        while diff < -math.pi:
            diff += 2.0 * math.pi
        out.append(out[-1] + diff)
    return out


def sanitize_phase_1x1(
    iq_pairs: Sequence[Tuple[float, float]], sc_indices: Sequence[int]
) -> List[float]:
    """Single-antenna (1x1 SISO) phase sanitization via unwrap + OLS detrending.

    Removes carrier/sampling frequency offset (CFO/SFO) linear slope and common
    phase offset across the valid OFDM subcarrier indices.
    """
    n = len(iq_pairs)
    if n == 0:
        return []
    raw_phase = [math.atan2(im, re) for im, re in iq_pairs]
    unwrapped = unwrap_phase(raw_phase)
    if n < 2:
        return [0.0] * n

    mean_k = sum(sc_indices) / n
    mean_p = sum(unwrapped) / n
    cov = sum((k - mean_k) * (p - mean_p) for k, p in zip(sc_indices, unwrapped))
    var_k = sum((k - mean_k) ** 2 for k in sc_indices)
    slope = (cov / var_k) if var_k > 1e-9 else 0.0
    intercept = mean_p - slope * mean_k
    return [p - (slope * k + intercept) for k, p in zip(sc_indices, unwrapped)]


def parse_iq_vector(iq_str: str) -> Tuple[List[float], List[float], List[int]]:
    """Parse Vaka `imag:real|...` iq_vector into stable norm amps & sanitized phase."""
    tokens = iq_str.strip().split("|")
    iq_pairs: List[Tuple[float, float]] = []
    mags: List[float] = []
    sc_indices: List[int] = []

    for sc, tok in enumerate(tokens):
        if not is_stable_subcarrier(sc):
            continue
        if ":" not in tok:
            continue
        try:
            im_s, re_s = tok.split(":", 1)
            im = float(im_s)
            re = float(re_s)
        except ValueError:
            continue
        iq_pairs.append((im, re))
        mags.append(math.hypot(im, re))
        sc_indices.append(sc)

    if not mags:
        return [], [], []
    mean_mag = sum(mags) / len(mags)
    denom = max(mean_mag, 1.0)
    norm_amps = [((m - mean_mag) / denom) * 100.0 for m in mags]
    sanitized = sanitize_phase_1x1(iq_pairs, sc_indices)
    return norm_amps, sanitized, sc_indices


def parse_csi_csv(csv_path: Path) -> List[CsiRow]:
    """Read a Vaka serial capture containing `CSI_DATA_HEADER` and `CSI_DATA` lines."""
    header: Optional[List[str]] = None
    rows: List[CsiRow] = []

    with csv_path.open("r", encoding="utf-8", errors="replace") as f:
        for raw_line in f:
            line = raw_line.strip()
            if line.startswith("CSI_DATA_HEADER,"):
                header = next(csv.reader([line[len("CSI_DATA_HEADER,") :]]))
                continue
            if not line.startswith("CSI_DATA,"):
                continue
            if header is None:
                # Fallback to firmware 1.2.0 default header order from main/wifi_csi.c
                header = [
                    "timestamp_us", "rssi", "num_subcarriers", "valid_subcarriers",
                    "processed_frames", "packet_rate_hz", "detection_enabled",
                    "baseline_ready", "calibration_percent", "presence_state",
                    "manual_annotation", "force_calibration_enabled",
                    "calibration_guard_blocked", "calibration_guard_hits",
                    "occupancy_score", "motion_score", "micro_score", "stability_score",
                    "occupancy_energy", "motion_avg_energy", "motion_energy", "micro_energy",
                    "occupancy_ref", "motion_ref", "micro_ref",
                    "motion_threshold", "motion_enter", "motion_clear",
                    "micro_enter", "micro_clear", "presence_enter", "presence_clear",
                    "macro_frames", "micro_frames", "static_frames", "clear_frames",
                    "presence_hold_frames", "guided_stage", "state_event_count",
                    "disturbance_count", "notch_hz", "last_timestamp_us",
                    "src_mac", "iq_vector",
                ]
            vals = next(csv.reader([line[len("CSI_DATA,") :]]))
            if len(vals) < len(header):
                continue
            rec = dict(zip(header, vals))
            try:
                norm_amps, san_phase, sc_idx = parse_iq_vector(rec["iq_vector"])
                if len(sc_idx) < 4:
                    continue
                state_str = rec.get("presence_state", "empty").strip().lower()
                rows.append(
                    CsiRow(
                        timestamp_us=int(rec["timestamp_us"]),
                        rssi=int(float(rec["rssi"])),
                        num_subcarriers=int(float(rec["num_subcarriers"])),
                        valid_subcarriers=int(float(rec["valid_subcarriers"])),
                        processed_frames=int(float(rec["processed_frames"])),
                        packet_rate_hz=float(rec.get("packet_rate_hz", 0.0)),
                        presence_state=state_str,
                        fsm_code=STATE_TO_CODE.get(state_str, 0),
                        manual_annotation=rec.get("manual_annotation", "none").strip().lower(),
                        occupancy_score=float(rec.get("occupancy_score", 0.0)),
                        motion_score=float(rec.get("motion_score", 0.0)),
                        micro_score=float(rec.get("micro_score", 0.0)),
                        stability_score=float(rec.get("stability_score", 0.0)),
                        norm_amps=norm_amps,
                        sanitized_phase=san_phase,
                        sc_indices=sc_idx,
                    )
                )
            except (KeyError, ValueError):
                continue
    rows.sort(key=lambda r: r.timestamp_us)
    return rows


def linear_resample(
    times_s: Sequence[float], values: Sequence[float], grid_s: Sequence[float]
) -> List[float]:
    """Resample an irregularly sampled 1D signal onto a uniform time grid."""
    n = len(times_s)
    if n == 0 or not grid_s:
        return [0.0] * len(grid_s)
    if n == 1:
        return [values[0]] * len(grid_s)
    out: List[float] = []
    j = 0
    for t in grid_s:
        while j + 1 < n - 1 and times_s[j + 1] < t:
            j += 1
        t0, t1 = times_s[j], times_s[j + 1]
        v0, v1 = values[j], values[j + 1]
        if t1 <= t0:
            out.append(v0)
        else:
            alpha = max(0.0, min(1.0, (t - t0) / (t1 - t0)))
            out.append(v0 + alpha * (v1 - v0))
    return out


def goertzel_power(signal: Sequence[float], fs_hz: float, target_hz: float) -> float:
    """Normalized Hann-windowed single-frequency DFT power (matching C Goertzel)."""
    n = len(signal)
    if n < 4 or fs_hz <= 0.0 or target_hz <= 0.0 or target_hz >= 0.48 * fs_hz:
        return 0.0
    mean = sum(signal) / n
    omega = 2.0 * math.pi * target_hz / fs_hz
    coeff = 2.0 * math.cos(omega)
    s1 = 0.0
    s2 = 0.0
    win_norm = 0.0
    denom = float(n - 1)
    for i, val in enumerate(signal):
        w = 0.5 * (1.0 - math.cos(2.0 * math.pi * i / denom))
        win_norm += w
        x = (val - mean) * w
        s0 = x + coeff * s1 - s2
        s2 = s1
        s1 = s0
    power = s1 * s1 + s2 * s2 - coeff * s1 * s2
    norm = max(win_norm * win_norm, 1e-9)
    return max(0.0, power / norm)


def compute_iqr(values: Sequence[float]) -> float:
    if len(values) < 4:
        return 0.0
    s = sorted(values)
    q1 = s[len(s) // 4]
    q3 = s[(3 * len(s)) // 4]
    return q3 - q1


def compute_variance(values: Sequence[float]) -> float:
    if len(values) < 2:
        return 0.0
    m = sum(values) / len(values)
    return sum((v - m) ** 2 for v in values) / len(values)


def _majority_label(codes: Sequence[int]) -> int:
    counts = [0, 0, 0, 0]
    for c in codes:
        if 0 <= c <= 3:
            counts[c] += 1
    best_code = 0
    best_count = -1
    for c in range(4):
        if counts[c] > best_count:
            best_count = counts[c]
            best_code = c
    return best_code


def _extract_subcarrier_bands(
    rows: Sequence[CsiRow], sc_value_getter, n_bands: int = 4
) -> List[List[float]]:
    """Average stable subcarriers into `n_bands` groups to stay compact & noise-resistant."""
    bands: List[List[float]] = [[] for _ in range(n_bands)]
    for r in rows:
        vals = sc_value_getter(r)
        m = len(vals)
        if m == 0:
            for b in range(n_bands):
                bands[b].append(0.0)
            continue
        for b in range(n_bands):
            lo = (b * m) // n_bands
            hi = max(lo + 1, ((b + 1) * m) // n_bands)
            bands[b].append(sum(vals[lo:hi]) / (hi - lo))
    return bands


def _estimate_doppler_bands(
    times_s: Sequence[float],
    phase_bands: Sequence[Sequence[float]],
    grid_s: Sequence[float],
    fs_eff: float,
) -> Tuple[float, float, float, float, float]:
    """Return (breath_power, micro_power, macro_power, breath_bpm, breath_peak_ratio)."""
    nyquist = 0.48 * fs_eff
    resampled = [linear_resample(times_s, b, grid_s) for b in phase_bands]

    breath_bins = [f for f in BREATH_BINS_HZ if f < nyquist]
    micro_bins = [f for f in MICRO_BINS_HZ if f < nyquist]
    macro_bins = [f for f in MACRO_BINS_HZ if f < nyquist]

    breath_spectrum: List[float] = []
    for f in breath_bins:
        breath_spectrum.append(
            sum(goertzel_power(sig, fs_eff, f) for sig in resampled) / len(resampled)
        )

    breath_power = (sum(breath_spectrum) / len(breath_spectrum)) if breath_spectrum else 0.0
    if breath_spectrum and breath_power > 1e-12:
        peak_idx = max(range(len(breath_spectrum)), key=lambda i: breath_spectrum[i])
        peak_val = breath_spectrum[peak_idx]
        breath_bpm = breath_bins[peak_idx] * 60.0
        breath_peak_ratio = peak_val / breath_power
    else:
        breath_bpm = 0.0
        breath_peak_ratio = 0.0

    micro_power = 0.0
    if micro_bins:
        micro_power = sum(
            goertzel_power(sig, fs_eff, f) for sig in resampled for f in micro_bins
        ) / (len(resampled) * len(micro_bins))

    macro_power = 0.0
    if macro_bins:
        macro_power = sum(
            goertzel_power(sig, fs_eff, f) for sig in resampled for f in macro_bins
        ) / (len(resampled) * len(macro_bins))

    return breath_power, micro_power, macro_power, breath_bpm, breath_peak_ratio


def extract_windows(
    rows: Sequence[CsiRow],
    session_id: str,
    window_s: float = 4.0,
    stride_s: float = 1.0,
    min_frames: int = 12,
    use_annotation_as_label: bool = True,
) -> List[WindowFeatures]:
    """Slice a parsed CSI session into sliding windows and extract the shared 12 features."""
    if len(rows) < min_frames:
        return []

    t0_us = rows[0].timestamp_us
    times_s = [(r.timestamp_us - t0_us) * 1e-6 for r in rows]
    total_s = times_s[-1]
    if total_s < window_s:
        window_s = max(total_s, 1.0)

    windows: List[WindowFeatures] = []
    start = 0.0
    lo_idx = 0
    while start + window_s <= total_s + 1e-6:
        end = start + window_s
        while lo_idx < len(times_s) and times_s[lo_idx] < start:
            lo_idx += 1
        hi_idx = lo_idx
        while hi_idx < len(times_s) and times_s[hi_idx] <= end:
            hi_idx += 1

        chunk = rows[lo_idx:hi_idx]
        chunk_t = times_s[lo_idx:hi_idx]
        if len(chunk) >= min_frames:
            span = max(chunk_t[-1] - chunk_t[0], 1e-3)
            fs_eff = (len(chunk) - 1) / span
            grid_n = min(128, max(32, len(chunk)))
            dt = span / (grid_n - 1)
            grid_s = [chunk_t[0] + i * dt for i in range(grid_n)]

            occ_mean = sum(r.occupancy_score for r in chunk) / len(chunk)
            mot_mean = sum(r.motion_score for r in chunk) / len(chunk)
            mic_mean = sum(r.micro_score for r in chunk) / len(chunk)
            stab_mean = sum(r.stability_score for r in chunk) / len(chunk)

            amp_bands = _extract_subcarrier_bands(chunk, lambda r: r.norm_amps, n_bands=4)
            phase_bands = _extract_subcarrier_bands(
                chunk, lambda r: r.sanitized_phase, n_bands=4
            )
            amp_var = sum(compute_variance(b) for b in amp_bands) / len(amp_bands)
            amp_iqr = sum(compute_iqr(b) for b in amp_bands) / len(amp_bands)
            phase_var = sum(compute_variance(b) for b in phase_bands) / len(phase_bands)

            b_pow, m_pow, M_pow, bpm, b_ratio = _estimate_doppler_bands(
                chunk_t, phase_bands, grid_s, fs_eff
            )
            mot_mic_ratio = M_pow / (m_pow + 1e-4)

            fsm_code = _majority_label([r.fsm_code for r in chunk])
            if use_annotation_as_label:
                ann_counts: Dict[str, int] = {}
                for r in chunk:
                    ann_counts[r.manual_annotation] = ann_counts.get(r.manual_annotation, 0) + 1
                ann = max(ann_counts.items(), key=lambda kv: kv[1])[0]
                label_code = STATE_TO_CODE.get(ann, fsm_code)
                label_str = ann if ann in STATE_TO_CODE else CODE_TO_STATE[label_code]
            else:
                label_code = fsm_code
                label_str = CODE_TO_STATE[label_code]

            windows.append(
                WindowFeatures(
                    session_id=session_id,
                    start_s=round(start, 3),
                    end_s=round(end, 3),
                    effective_fs_hz=round(fs_eff, 3),
                    n_frames=len(chunk),
                    label_str=label_str,
                    label_code=label_code,
                    fsm_majority_code=fsm_code,
                    breathing_bpm=round(bpm, 2),
                    nyquist_hz=round(0.5 * fs_eff, 2),
                    features=[
                        occ_mean,
                        mot_mean,
                        mic_mean,
                        stab_mean,
                        amp_var,
                        amp_iqr,
                        phase_var,
                        b_pow,
                        m_pow,
                        M_pow,
                        b_ratio,
                        mot_mic_ratio,
                    ],
                )
            )
        start += stride_s

    return windows


def compute_stft_spectrogram(
    rows: Sequence[CsiRow], window_s: float = 4.0, stride_s: float = 0.5
) -> Dict[str, object]:
    """Compute a Doppler spectrogram matrix over mean sanitized phase (optional plotting)."""
    if len(rows) < 8:
        return {"times_s": [], "freqs_hz": [], "power": []}
    t0_us = rows[0].timestamp_us
    times_s = [(r.timestamp_us - t0_us) * 1e-6 for r in rows]
    span = max(times_s[-1], 1e-3)
    fs_eff = (len(rows) - 1) / span
    phase_mean = [sum(r.sanitized_phase) / len(r.sanitized_phase) for r in rows]
    max_freq = min(18.0, 0.45 * fs_eff)
    n_bins = 24
    freqs_hz = [round((i + 1) * max_freq / n_bins, 3) for i in range(n_bins)]

    spec_times: List[float] = []
    spec_power: List[List[float]] = []
    start = 0.0
    while start + window_s <= span + 1e-6:
        sub_t = [t for t in times_s if start <= t <= start + window_s]
        sub_p = [p for t, p in zip(times_s, phase_mean) if start <= t <= start + window_s]
        if len(sub_t) >= 8:
            sub_span = max(sub_t[-1] - sub_t[0], 1e-3)
            local_fs = (len(sub_t) - 1) / sub_span
            grid_n = min(128, max(32, len(sub_t)))
            grid_s = [sub_t[0] + i * (sub_span / (grid_n - 1)) for i in range(grid_n)]
            sig = linear_resample(sub_t, sub_p, grid_s)
            spec_times.append(round(start + 0.5 * window_s, 2))
            spec_power.append([goertzel_power(sig, local_fs, f) for f in freqs_hz])
        start += stride_s

    return {"times_s": spec_times, "freqs_hz": freqs_hz, "power": spec_power}


def save_windows_csv(windows: Sequence[WindowFeatures], out_path: Path) -> None:
    cols = [
        "session_id",
        "start_s",
        "end_s",
        "effective_fs_hz",
        "n_frames",
        "label_str",
        "label_code",
        "fsm_majority_code",
        "breathing_bpm",
        "nyquist_hz",
        *FEATURE_NAMES,
    ]
    out_path.parent.mkdir(parents=True, exist_ok=True)
    with out_path.open("w", newline="", encoding="utf-8") as f:
        writer = csv.writer(f)
        writer.writerow(cols)
        for w in windows:
            writer.writerow(
                [
                    w.session_id,
                    w.start_s,
                    w.end_s,
                    w.effective_fs_hz,
                    w.n_frames,
                    w.label_str,
                    w.label_code,
                    w.fsm_majority_code,
                    w.breathing_bpm,
                    w.nyquist_hz,
                    *[f"{v:.6f}" for v in w.features],
                ]
            )


def maybe_plot_spectrogram(spec: Dict[str, object], out_png: Path) -> bool:
    try:
        import matplotlib.pyplot as plt  # type: ignore
        import numpy as np  # type: ignore
    except ImportError:
        return False

    times = spec["times_s"]
    freqs = spec["freqs_hz"]
    power = spec["power"]
    if not times or not freqs:
        return False
    mat = np.array(power).T
    fig, ax = plt.subplots(figsize=(9, 4))
    im = ax.imshow(
        np.log10(mat + 1e-9),
        aspect="auto",
        origin="lower",
        extent=[times[0], times[-1], freqs[0], freqs[-1]],
        cmap="viridis",
    )
    ax.set_xlabel("Time (s)")
    ax.set_ylabel("Doppler frequency (Hz)")
    ax.set_title("Vaka Sanitized-Phase Doppler Spectrogram (1x1 SISO)")
    fig.colorbar(im, ax=ax, label="log10 power")
    out_png.parent.mkdir(parents=True, exist_ok=True)
    fig.tight_layout()
    fig.savefig(out_png, dpi=140)
    plt.close(fig)
    return True


def main(argv: Optional[Sequence[str]] = None) -> int:
    parser = argparse.ArgumentParser(
        description="Extract sanitized phase, Doppler bands, and ML features from Vaka CSI_DATA CSV logs."
    )
    parser.add_argument("inputs", nargs="+", type=Path, help="One or more serial CSV log files")
    parser.add_argument("--window", type=float, default=4.0, help="Sliding window duration (s)")
    parser.add_argument("--stride", type=float, default=1.0, help="Sliding window stride (s)")
    parser.add_argument("--out-csv", type=Path, default=None, help="Output feature CSV path")
    parser.add_argument("--out-json", type=Path, default=None, help="Output summary JSON path")
    parser.add_argument("--plot", type=Path, default=None, help="Optional spectrogram PNG (needs matplotlib)")
    parser.add_argument(
        "--use-fsm-labels",
        action="store_true",
        help="Use FSM presence_state as window label when manual_annotation is absent",
    )
    args = parser.parse_args(argv)

    all_windows: List[WindowFeatures] = []
    first_rows: List[CsiRow] = []
    summaries: List[Dict[str, object]] = []

    for path in args.inputs:
        rows = parse_csi_csv(path)
        if not rows:
            print(f"WARN: no valid CSI_DATA rows found in {path}", file=sys.stderr)
            continue
        if not first_rows:
            first_rows = rows
        windows = extract_windows(
            rows,
            session_id=path.stem,
            window_s=args.window,
            stride_s=args.stride,
            use_annotation_as_label=not args.use_fsm_labels,
        )
        all_windows.extend(windows)
        avg_fs = (
            sum(w.effective_fs_hz for w in windows) / len(windows) if windows else 0.0
        )
        nyquist = 0.5 * avg_fs
        if nyquist < 15.0:
            print(
                f"NOTE: {path.name} effective rate is ~{avg_fs:.1f} Hz "
                f"(Nyquist {nyquist:.1f} Hz). Breathing/micro bands are valid; "
                f"set CONFIG_VAKA_RAW_LOG_INTERVAL_US=20000 for unaliased walking Doppler.",
                file=sys.stderr,
            )
        summaries.append(
            {
                "file": str(path),
                "rows": len(rows),
                "windows": len(windows),
                "effective_fs_hz": round(avg_fs, 2),
                "nyquist_hz": round(nyquist, 2),
            }
        )

    if args.out_csv:
        save_windows_csv(all_windows, args.out_csv)
        print(f"Saved {len(all_windows)} windows -> {args.out_csv}")

    summary_payload = {
        "feature_names": list(FEATURE_NAMES),
        "sessions": summaries,
        "total_windows": len(all_windows),
        "sample_windows": [asdict(w) for w in all_windows[:5]],
    }
    if args.out_json:
        args.out_json.parent.mkdir(parents=True, exist_ok=True)
        args.out_json.write_text(json.dumps(summary_payload, indent=2), encoding="utf-8")
        print(f"Saved summary -> {args.out_json}")
    else:
        print(json.dumps(summary_payload, indent=2))

    if args.plot and first_rows:
        spec = compute_stft_spectrogram(first_rows, window_s=args.window)
        if maybe_plot_spectrogram(spec, args.plot):
            print(f"Saved spectrogram -> {args.plot}")
        else:
            print("NOTE: matplotlib/numpy not installed; skipping spectrogram PNG.", file=sys.stderr)

    return 0 if all_windows else 1


if __name__ == "__main__":
    raise SystemExit(main())
