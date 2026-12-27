/**
 * @file csi_doppler.c
 * @brief Single-antenna (1x1 SISO) phase sanitization and Doppler band extraction.
 *
 * Pure C module (no FreeRTOS/ESP-IDF dependencies) so it compiles identically on
 * ESP32-S3 and on host gcc/clang for unit tests. Mirrors analysis/doppler.py.
 */

#include "csi_doppler.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

#define FAST_MIN_SAMPLES 16U
#define SLOW_MIN_SAMPLES 48U

static const float s_breath_bins_hz[] = {
    0.15f, 0.20f, 0.25f, 0.30f, 0.35f, 0.40f, 0.45f, 0.50f, 0.55f
};
static const float s_micro_bins_hz[] = {
    1.0f, 2.0f, 3.0f, 4.0f, 5.0f
};
static const float s_macro_bins_hz[] = {
    6.0f, 9.0f, 12.0f, 15.0f, 18.0f
};

static bool is_stable_sc(uint8_t sc)
{
    return sc >= 6U && sc <= 58U && !(sc > 26U && sc < 38U);
}

void csi_doppler_init(csi_doppler_ctx_t *ctx)
{
    if (!ctx) {
        return;
    }
    memset(ctx, 0, sizeof(*ctx));
}

void csi_doppler_sanitize_phase(const float *raw_phase,
                                const int *sc_indices,
                                uint8_t count,
                                float *out_sanitized)
{
    float unwrapped[VAKA_DOPPLER_MAX_SC];
    float mean_k = 0.0f;
    float mean_p = 0.0f;
    float cov = 0.0f;
    float var_k = 0.0f;
    float slope = 0.0f;
    float intercept = 0.0f;

    if (!raw_phase || !sc_indices || !out_sanitized || count == 0U) {
        return;
    }
    if (count > VAKA_DOPPLER_MAX_SC) {
        count = VAKA_DOPPLER_MAX_SC;
    }

    unwrapped[0] = raw_phase[0];
    for (uint8_t i = 1U; i < count; i++) {
        float diff = raw_phase[i] - raw_phase[i - 1U];
        while (diff > (float)M_PI) {
            diff -= 2.0f * (float)M_PI;
        }
        while (diff < -(float)M_PI) {
            diff += 2.0f * (float)M_PI;
        }
        unwrapped[i] = unwrapped[i - 1U] + diff;
    }

    if (count < 2U) {
        out_sanitized[0] = 0.0f;
        return;
    }

    for (uint8_t i = 0U; i < count; i++) {
        mean_k += (float)sc_indices[i];
        mean_p += unwrapped[i];
    }
    mean_k /= (float)count;
    mean_p /= (float)count;

    for (uint8_t i = 0U; i < count; i++) {
        float dk = (float)sc_indices[i] - mean_k;
        cov += dk * (unwrapped[i] - mean_p);
        var_k += dk * dk;
    }
    if (var_k > 1e-6f) {
        slope = cov / var_k;
    }
    intercept = mean_p - (slope * mean_k);

    for (uint8_t i = 0U; i < count; i++) {
        out_sanitized[i] = unwrapped[i] - ((slope * (float)sc_indices[i]) + intercept);
    }
}

void csi_doppler_push_raw(csi_doppler_ctx_t *ctx,
                          const int8_t *raw_iq,
                          uint16_t raw_len,
                          bool first_word_invalid,
                          uint64_t timestamp_us)
{
    uint16_t offset;
    uint8_t num_sc;
    float mags[VAKA_DOPPLER_MAX_SC];
    float raw_phase[VAKA_DOPPLER_MAX_SC];
    float san_phase[VAKA_DOPPLER_MAX_SC];
    int sc_indices[VAKA_DOPPLER_MAX_SC];
    uint8_t valid = 0U;
    float mean_mag = 0.0f;
    float denom;
    uint16_t fidx;

    if (!ctx || !raw_iq) {
        return;
    }

    offset = (first_word_invalid && raw_len >= 4U) ? 4U : 0U;
    if (raw_len <= offset) {
        return;
    }
    num_sc = (uint8_t)((raw_len - offset) / 2U);
    if (num_sc > VAKA_DOPPLER_MAX_SC) {
        num_sc = VAKA_DOPPLER_MAX_SC;
    }

    for (uint8_t sc = 0U; sc < num_sc; sc++) {
        if (!is_stable_sc(sc)) {
            continue;
        }
        float im = (float)raw_iq[offset + (2U * sc)];
        float re = (float)raw_iq[offset + (2U * sc) + 1U];
        float mag = sqrtf((im * im) + (re * re));
        mags[valid] = mag;
        raw_phase[valid] = atan2f(im, re);
        sc_indices[valid] = (int)sc;
        mean_mag += mag;
        valid++;
    }

    if (valid < 12U) {
        return;
    }

    mean_mag /= (float)valid;
    denom = (mean_mag > 1.0f) ? mean_mag : 1.0f;
    csi_doppler_sanitize_phase(raw_phase, sc_indices, valid, san_phase);

    /* Store 4-band means in fast ring buffer. */
    fidx = ctx->fast_head;
    ctx->fast_ts_us[fidx] = timestamp_us;
    for (uint8_t b = 0U; b < VAKA_DOPPLER_N_BANDS; b++) {
        uint8_t lo = (uint8_t)(((uint16_t)b * valid) / VAKA_DOPPLER_N_BANDS);
        uint8_t hi = (uint8_t)(((uint16_t)(b + 1U) * valid) / VAKA_DOPPLER_N_BANDS);
        float amp_sum = 0.0f;
        float ph_sum = 0.0f;
        uint8_t n;

        if (hi <= lo) {
            hi = (uint8_t)(lo + 1U);
        }
        if (hi > valid) {
            hi = valid;
        }
        n = (uint8_t)(hi - lo);
        for (uint8_t i = lo; i < hi; i++) {
            float norm_amp = ((mags[i] - mean_mag) / denom) * 100.0f;
            amp_sum += norm_amp;
            ph_sum += san_phase[i];
        }
        ctx->fast_amp[b][fidx] = amp_sum / (float)n;
        ctx->fast_phase[b][fidx] = ph_sum / (float)n;
    }
    ctx->fast_head = (uint16_t)((fidx + 1U) % VAKA_DOPPLER_FAST_DEPTH);
    if (ctx->fast_count < VAKA_DOPPLER_FAST_DEPTH) {
        ctx->fast_count++;
    }

    /* Decimate into slow breathing buffer at ~10 Hz. */
    if ((ctx->last_slow_ts_us == 0ULL) ||
        (timestamp_us < ctx->last_slow_ts_us) ||
        ((timestamp_us - ctx->last_slow_ts_us) >= VAKA_DOPPLER_SLOW_MIN_US)) {
        uint16_t sidx = ctx->slow_head;
        ctx->slow_ts_us[sidx] = timestamp_us;
        for (uint8_t b = 0U; b < VAKA_DOPPLER_N_BANDS; b++) {
            ctx->slow_phase[b][sidx] = ctx->fast_phase[b][fidx];
        }
        ctx->last_slow_ts_us = timestamp_us;
        ctx->slow_head = (uint16_t)((sidx + 1U) % VAKA_DOPPLER_SLOW_DEPTH);
        if (ctx->slow_count < VAKA_DOPPLER_SLOW_DEPTH) {
            ctx->slow_count++;
        }
    }
}

static void linear_resample_f32(const float *times,
                                const float *vals,
                                uint16_t count,
                                float *out_grid,
                                uint16_t grid_n)
{
    float t_start;
    float t_end;
    float dt;
    uint16_t j = 0U;

    if (count == 0U || grid_n == 0U) {
        return;
    }
    if (count == 1U || grid_n == 1U) {
        for (uint16_t i = 0U; i < grid_n; i++) {
            out_grid[i] = vals[0];
        }
        return;
    }

    t_start = times[0];
    t_end = times[count - 1U];
    dt = (t_end - t_start) / (float)(grid_n - 1U);

    for (uint16_t i = 0U; i < grid_n; i++) {
        float t = t_start + ((float)i * dt);
        float t0;
        float t1;
        float alpha;

        while ((j + 1U < count - 1U) && (times[j + 1U] < t)) {
            j++;
        }
        t0 = times[j];
        t1 = times[j + 1U];
        if (t1 <= t0) {
            out_grid[i] = vals[j];
        } else {
            alpha = (t - t0) / (t1 - t0);
            if (alpha < 0.0f) {
                alpha = 0.0f;
            } else if (alpha > 1.0f) {
                alpha = 1.0f;
            }
            out_grid[i] = vals[j] + (alpha * (vals[j + 1U] - vals[j]));
        }
    }
}

static float goertzel_power_f32(const float *sig,
                                uint16_t n,
                                float fs_hz,
                                float target_hz)
{
    float mean = 0.0f;
    float omega;
    float coeff;
    float s1 = 0.0f;
    float s2 = 0.0f;
    float win_norm = 0.0f;
    float denom;
    float power;

    if (n < 4U || fs_hz <= 0.0f || target_hz <= 0.0f ||
        target_hz >= (0.48f * fs_hz)) {
        return 0.0f;
    }
    for (uint16_t i = 0U; i < n; i++) {
        mean += sig[i];
    }
    mean /= (float)n;

    omega = (2.0f * (float)M_PI * target_hz) / fs_hz;
    coeff = 2.0f * cosf(omega);
    denom = (float)(n - 1U);

    for (uint16_t i = 0U; i < n; i++) {
        float w = 0.5f * (1.0f - cosf((2.0f * (float)M_PI * (float)i) / denom));
        float x = (sig[i] - mean) * w;
        float s0 = x + (coeff * s1) - s2;
        win_norm += w;
        s2 = s1;
        s1 = s0;
    }
    power = (s1 * s1) + (s2 * s2) - (coeff * s1 * s2);
    if (power < 0.0f) {
        return 0.0f;
    }
    return power / fmaxf(win_norm * win_norm, 1e-9f);
}

static int cmp_float(const void *a, const void *b)
{
    float fa = *(const float *)a;
    float fb = *(const float *)b;
    return (fa > fb) - (fa < fb);
}

static float compute_variance_f32(const float *vals, uint16_t n)
{
    float mean = 0.0f;
    float acc = 0.0f;

    if (n < 2U) {
        return 0.0f;
    }
    for (uint16_t i = 0U; i < n; i++) {
        mean += vals[i];
    }
    mean /= (float)n;
    for (uint16_t i = 0U; i < n; i++) {
        float d = vals[i] - mean;
        acc += d * d;
    }
    return acc / (float)n;
}

static float compute_iqr_f32(const float *vals, uint16_t n, float *scratch)
{
    if (n < 4U) {
        return 0.0f;
    }
    memcpy(scratch, vals, (size_t)n * sizeof(float));
    qsort(scratch, n, sizeof(float), cmp_float);
    return scratch[(3U * n) / 4U] - scratch[n / 4U];
}

void csi_doppler_compute(const csi_doppler_ctx_t *ctx,
                         csi_doppler_features_t *out)
{
    float times[VAKA_DOPPLER_SLOW_DEPTH];
    float vals[VAKA_DOPPLER_SLOW_DEPTH];
    float grid[VAKA_DOPPLER_SLOW_DEPTH];
    float scratch[VAKA_DOPPLER_FAST_DEPTH];

    if (!ctx || !out) {
        return;
    }
    memset(out, 0, sizeof(*out));

    /* ── Fast buffer: variance, IQR, micro & macro Doppler ── */
    if (ctx->fast_count >= FAST_MIN_SAMPLES) {
        uint16_t n = ctx->fast_count;
        uint16_t start = (uint16_t)((ctx->fast_head + VAKA_DOPPLER_FAST_DEPTH - n) %
                                    VAKA_DOPPLER_FAST_DEPTH);
        uint64_t t0 = ctx->fast_ts_us[start];
        float span_s;
        float fs_eff;
        float amp_var_sum = 0.0f;
        float amp_iqr_sum = 0.0f;
        float ph_var_sum = 0.0f;
        float micro_sum = 0.0f;
        uint16_t micro_cnt = 0U;
        float macro_sum = 0.0f;
        uint16_t macro_cnt = 0U;

        for (uint16_t i = 0U; i < n; i++) {
            uint16_t idx = (uint16_t)((start + i) % VAKA_DOPPLER_FAST_DEPTH);
            times[i] = (float)(ctx->fast_ts_us[idx] - t0) * 1e-6f;
        }
        span_s = times[n - 1U];
        if (span_s > 0.05f) {
            fs_eff = (float)(n - 1U) / span_s;
            out->fast_ready = true;
            out->effective_fs_hz = fs_eff;

            for (uint8_t b = 0U; b < VAKA_DOPPLER_N_BANDS; b++) {
                for (uint16_t i = 0U; i < n; i++) {
                    uint16_t idx = (uint16_t)((start + i) % VAKA_DOPPLER_FAST_DEPTH);
                    vals[i] = ctx->fast_amp[b][idx];
                }
                amp_var_sum += compute_variance_f32(vals, n);
                amp_iqr_sum += compute_iqr_f32(vals, n, scratch);

                for (uint16_t i = 0U; i < n; i++) {
                    uint16_t idx = (uint16_t)((start + i) % VAKA_DOPPLER_FAST_DEPTH);
                    vals[i] = ctx->fast_phase[b][idx];
                }
                ph_var_sum += compute_variance_f32(vals, n);
                linear_resample_f32(times, vals, n, grid, n);

                for (size_t k = 0U; k < sizeof(s_micro_bins_hz) / sizeof(s_micro_bins_hz[0]); k++) {
                    if (s_micro_bins_hz[k] < (0.48f * fs_eff)) {
                        micro_sum += goertzel_power_f32(grid, n, fs_eff, s_micro_bins_hz[k]);
                        micro_cnt++;
                    }
                }
                for (size_t k = 0U; k < sizeof(s_macro_bins_hz) / sizeof(s_macro_bins_hz[0]); k++) {
                    if (s_macro_bins_hz[k] < (0.48f * fs_eff)) {
                        macro_sum += goertzel_power_f32(grid, n, fs_eff, s_macro_bins_hz[k]);
                        macro_cnt++;
                    }
                }
            }

            out->amp_var = amp_var_sum / (float)VAKA_DOPPLER_N_BANDS;
            out->amp_iqr = amp_iqr_sum / (float)VAKA_DOPPLER_N_BANDS;
            out->phase_var = ph_var_sum / (float)VAKA_DOPPLER_N_BANDS;
            out->doppler_micro_power = (micro_cnt > 0U) ? (micro_sum / (float)micro_cnt) : 0.0f;
            out->doppler_macro_power = (macro_cnt > 0U) ? (macro_sum / (float)macro_cnt) : 0.0f;
            out->motion_to_micro_ratio =
                out->doppler_macro_power / (out->doppler_micro_power + 1e-4f);
        }
    }

    /* ── Slow decimated buffer: resolved breathing rate (0.15..0.55 Hz) ── */
    if (ctx->slow_count >= SLOW_MIN_SAMPLES) {
        uint16_t n = ctx->slow_count;
        uint16_t start = (uint16_t)((ctx->slow_head + VAKA_DOPPLER_SLOW_DEPTH - n) %
                                    VAKA_DOPPLER_SLOW_DEPTH);
        uint64_t t0 = ctx->slow_ts_us[start];
        float span_s;

        for (uint16_t i = 0U; i < n; i++) {
            uint16_t idx = (uint16_t)((start + i) % VAKA_DOPPLER_SLOW_DEPTH);
            times[i] = (float)(ctx->slow_ts_us[idx] - t0) * 1e-6f;
        }
        span_s = times[n - 1U];
        if (span_s >= 4.0f) {
            float fs_slow = (float)(n - 1U) / span_s;
            enum { N_BREATH = sizeof(s_breath_bins_hz) / sizeof(s_breath_bins_hz[0]) };
            float spectrum[N_BREATH];
            float sum_pow = 0.0f;
            float peak_pow = 0.0f;
            size_t peak_idx = 0U;

            memset(spectrum, 0, sizeof(spectrum));
            for (uint8_t b = 0U; b < VAKA_DOPPLER_N_BANDS; b++) {
                for (uint16_t i = 0U; i < n; i++) {
                    uint16_t idx = (uint16_t)((start + i) % VAKA_DOPPLER_SLOW_DEPTH);
                    vals[i] = ctx->slow_phase[b][idx];
                }
                linear_resample_f32(times, vals, n, grid, n);
                for (size_t k = 0U; k < N_BREATH; k++) {
                    spectrum[k] += goertzel_power_f32(grid, n, fs_slow, s_breath_bins_hz[k]);
                }
            }
            for (size_t k = 0U; k < N_BREATH; k++) {
                spectrum[k] /= (float)VAKA_DOPPLER_N_BANDS;
                sum_pow += spectrum[k];
                if (spectrum[k] > peak_pow) {
                    peak_pow = spectrum[k];
                    peak_idx = k;
                }
            }
            out->breath_ready = true;
            out->doppler_breath_power = sum_pow / (float)N_BREATH;
            if (out->doppler_breath_power > 1e-12f) {
                out->breathing_bpm = s_breath_bins_hz[peak_idx] * 60.0f;
                out->breath_peak_ratio = peak_pow / out->doppler_breath_power;
            }
        }
    }
}

void csi_doppler_pack_features(float occupancy_score,
                               float motion_score,
                               float micro_score,
                               float stability_score,
                               const csi_doppler_features_t *doppler,
                               float out_features[VAKA_ML_NUM_FEATURES])
{
    if (!doppler || !out_features) {
        return;
    }
    out_features[0]  = occupancy_score;
    out_features[1]  = motion_score;
    out_features[2]  = micro_score;
    out_features[3]  = stability_score;
    out_features[4]  = doppler->amp_var;
    out_features[5]  = doppler->amp_iqr;
    out_features[6]  = doppler->phase_var;
    out_features[7]  = doppler->doppler_breath_power;
    out_features[8]  = doppler->doppler_micro_power;
    out_features[9]  = doppler->doppler_macro_power;
    out_features[10] = doppler->breath_peak_ratio;
    out_features[11] = doppler->motion_to_micro_ratio;
}
