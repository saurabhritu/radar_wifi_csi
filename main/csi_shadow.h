#pragma once

#include <stdbool.h>
#include <stdint.h>

#include "esp_err.h"

#define VAKA_SHADOW_FLAG_READY        (1U << 0)
#define VAKA_SHADOW_FLAG_BREATH_READY (1U << 1)
#define VAKA_SHADOW_FLAG_TRAINED      (1U << 2)
#define VAKA_SHADOW_FLAG_AGREE        (1U << 3)

typedef struct {
    uint8_t  ml_state;
    uint8_t  fsm_state;
    uint8_t  flags;
    float    ml_confidence;
    float    doppler_breath_power;
    float    doppler_micro_power;
    float    doppler_macro_power;
    float    breathing_bpm;
    float    breath_peak_ratio;
    float    phase_var;
    uint32_t inference_count;
} csi_shadow_status_t;

esp_err_t csi_shadow_init(void);

/**
 * @brief Non-blocking read-only tap invoked by wifi_csi.c after FSM update.
 *
 * Drops the copy if the shadow queue is full so the primary CSI worker task
 * is never delayed or disrupted.
 */
void csi_shadow_push_frame(const int8_t *raw_iq,
                           uint16_t raw_len,
                           bool first_word_invalid,
                           uint64_t timestamp_us,
                           uint8_t fsm_state,
                           float occupancy_score,
                           float motion_score,
                           float micro_score,
                           float stability_score);

void csi_shadow_get_status(csi_shadow_status_t *out);
