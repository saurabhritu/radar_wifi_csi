#pragma once

#include <stdbool.h>
#include <stdint.h>

#define VAKA_DOPPLER_N_BANDS       4U
#define VAKA_DOPPLER_FAST_DEPTH   96U   /* ~1.9 s @ 50 Hz (micro/macro Doppler) */
#define VAKA_DOPPLER_SLOW_DEPTH  256U   /* ~25.6 s @ 10 Hz (breathing FFT/Goertzel) */
#define VAKA_DOPPLER_MAX_SC      128U
#define VAKA_DOPPLER_SLOW_MIN_US 100000ULL /* 10 Hz decimation for slow buffer */

#define VAKA_ML_NUM_FEATURES      12U

typedef struct {
    bool     fast_ready;
    bool     breath_ready;
    float    effective_fs_hz;
    float    amp_var;
    float    amp_iqr;
    float    phase_var;
    float    doppler_breath_power;
    float    doppler_micro_power;
    float    doppler_macro_power;
    float    breathing_bpm;
    float    breath_peak_ratio;
    float    motion_to_micro_ratio;
} csi_doppler_features_t;

typedef struct {
    /* Fast ring buffer (~50 Hz raw rate, uniform-resampled on compute) */
    uint64_t fast_ts_us[VAKA_DOPPLER_FAST_DEPTH];
    float    fast_amp[VAKA_DOPPLER_N_BANDS][VAKA_DOPPLER_FAST_DEPTH];
    float    fast_phase[VAKA_DOPPLER_N_BANDS][VAKA_DOPPLER_FAST_DEPTH];
    uint16_t fast_head;
    uint16_t fast_count;

    /* Slow decimated buffer (~10 Hz, 25.6 s window for breathing resolution) */
    uint64_t slow_ts_us[VAKA_DOPPLER_SLOW_DEPTH];
    float    slow_phase[VAKA_DOPPLER_N_BANDS][VAKA_DOPPLER_SLOW_DEPTH];
    uint64_t last_slow_ts_us;
    uint16_t slow_head;
    uint16_t slow_count;
} csi_doppler_ctx_t;

void csi_doppler_init(csi_doppler_ctx_t *ctx);

/**
 * @brief Sanitize single-antenna (1x1 SISO) CSI phase across stable subcarriers
 *        via unwrap + ordinary-least-squares linear trend removal.
 */
void csi_doppler_sanitize_phase(const float *raw_phase,
                                const int *sc_indices,
                                uint8_t count,
                                float *out_sanitized);

/**
 * @brief Push one raw CSI frame (imag, real interleaved) into fast & slow buffers.
 *
 * Matches wifi_csi.c stable subcarrier selection: sc in [6..26] U [38..58].
 */
void csi_doppler_push_raw(csi_doppler_ctx_t *ctx,
                          const int8_t *raw_iq,
                          uint16_t raw_len,
                          bool first_word_invalid,
                          uint64_t timestamp_us);

/**
 * @brief Compute resampled variance, IQR, and Hann-windowed Goertzel Doppler bands.
 */
void csi_doppler_compute(const csi_doppler_ctx_t *ctx,
                         csi_doppler_features_t *out);

/**
 * @brief Assemble the shared 12-feature vector used identically by Python & C ML.
 */
void csi_doppler_pack_features(float occupancy_score,
                               float motion_score,
                               float micro_score,
                               float stability_score,
                               const csi_doppler_features_t *doppler,
                               float out_features[VAKA_ML_NUM_FEATURES]);
