/**
 * @file csi_shadow.c
 * @brief Low-priority FreeRTOS task running Phase 2 Doppler + ML in shadow mode.
 *
 * Completely decoupled from the primary 4-state FSM: reads a non-blocking
 * queue snapshot, updates 1x1 SISO phase/Doppler buffers on every accepted
 * frame, and executes ML inference at ~2 Hz (every 500 ms) for side-by-side
 * comparison over optional BLE characteristic 0007.
 */

#include "csi_shadow.h"

#include <string.h>

#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "freertos/semphr.h"
#include "freertos/task.h"

#include "csi_doppler.h"
#include "csi_ml.h"

static const char *TAG = "csi_shadow";

#define SHADOW_QUEUE_LEN            16U
#define SHADOW_INFER_INTERVAL_US  500000ULL /* 2 Hz inference cadence */
#define SHADOW_TASK_STACK_BYTES   8192U
#define SHADOW_TASK_PRIORITY      2U        /* below csi_worker_task & Wi-Fi */

typedef struct {
    uint64_t timestamp_us;
    uint16_t len;
    bool     first_word_invalid;
    uint8_t  fsm_state;
    float    occupancy_score;
    float    motion_score;
    float    micro_score;
    float    stability_score;
    int8_t   raw[VAKA_DOPPLER_MAX_SC * 2U];
} shadow_frame_t;

static QueueHandle_t s_shadow_queue = NULL;
static SemaphoreHandle_t s_shadow_mutex = NULL;
static TaskHandle_t s_shadow_task = NULL;
static csi_doppler_ctx_t s_doppler_ctx;
static csi_shadow_status_t s_status;

static void shadow_task(void *arg)
{
    static shadow_frame_t frame;
    uint64_t last_infer_us = 0ULL;

    (void)arg;
    while (1) {
        if (xQueueReceive(s_shadow_queue, &frame, portMAX_DELAY) != pdTRUE) {
            continue;
        }

        csi_doppler_push_raw(&s_doppler_ctx,
                             frame.raw,
                             frame.len,
                             frame.first_word_invalid,
                             frame.timestamp_us);

        if ((last_infer_us == 0ULL) ||
            (frame.timestamp_us < last_infer_us) ||
            ((frame.timestamp_us - last_infer_us) >= SHADOW_INFER_INTERVAL_US)) {
            csi_doppler_features_t dop;
            float feats[VAKA_ML_NUM_FEATURES];
            csi_ml_result_t ml;
            uint8_t flags = 0U;

            last_infer_us = frame.timestamp_us;
            csi_doppler_compute(&s_doppler_ctx, &dop);
            if (!dop.fast_ready) {
                continue;
            }
            csi_doppler_pack_features(frame.occupancy_score,
                                      frame.motion_score,
                                      frame.micro_score,
                                      frame.stability_score,
                                      &dop,
                                      feats);
            csi_ml_predict(feats, &ml);

            flags |= VAKA_SHADOW_FLAG_READY;
            if (dop.breath_ready) {
                flags |= VAKA_SHADOW_FLAG_BREATH_READY;
            }
            if (ml.model_trained) {
                flags |= VAKA_SHADOW_FLAG_TRAINED;
            }
            if (ml.state_code == frame.fsm_state) {
                flags |= VAKA_SHADOW_FLAG_AGREE;
            }

            if (s_shadow_mutex && xSemaphoreTake(s_shadow_mutex, pdMS_TO_TICKS(10)) == pdTRUE) {
                s_status.ml_state = ml.state_code;
                s_status.fsm_state = frame.fsm_state;
                s_status.flags = flags;
                s_status.ml_confidence = ml.confidence;
                s_status.doppler_breath_power = dop.doppler_breath_power;
                s_status.doppler_micro_power = dop.doppler_micro_power;
                s_status.doppler_macro_power = dop.doppler_macro_power;
                s_status.breathing_bpm = dop.breathing_bpm;
                s_status.breath_peak_ratio = dop.breath_peak_ratio;
                s_status.phase_var = dop.phase_var;
                s_status.inference_count++;
                xSemaphoreGive(s_shadow_mutex);
            }
        }
    }
}

esp_err_t csi_shadow_init(void)
{
    if (s_shadow_task != NULL) {
        return ESP_OK;
    }

    csi_doppler_init(&s_doppler_ctx);
    memset(&s_status, 0, sizeof(s_status));
    if (csi_ml_is_trained()) {
        s_status.flags |= VAKA_SHADOW_FLAG_TRAINED;
    }

    s_shadow_mutex = xSemaphoreCreateMutex();
    if (!s_shadow_mutex) {
        return ESP_ERR_NO_MEM;
    }
    s_shadow_queue = xQueueCreate(SHADOW_QUEUE_LEN, sizeof(shadow_frame_t));
    if (!s_shadow_queue) {
        return ESP_ERR_NO_MEM;
    }
    if (xTaskCreate(shadow_task, "csi_shadow", SHADOW_TASK_STACK_BYTES,
                    NULL, SHADOW_TASK_PRIORITY, &s_shadow_task) != pdPASS) {
        return ESP_ERR_NO_MEM;
    }
    ESP_LOGI(TAG, "Shadow DSP+ML ready (model=%s, trained=%s)",
             csi_ml_model_name(), csi_ml_is_trained() ? "yes" : "no");
    return ESP_OK;
}

void csi_shadow_push_frame(const int8_t *raw_iq,
                           uint16_t raw_len,
                           bool first_word_invalid,
                           uint64_t timestamp_us,
                           uint8_t fsm_state,
                           float occupancy_score,
                           float motion_score,
                           float micro_score,
                           float stability_score)
{
    static shadow_frame_t item;
    uint16_t copy_len;

    if (!s_shadow_queue || !raw_iq) {
        return;
    }
    copy_len = raw_len;
    if (copy_len > sizeof(item.raw)) {
        copy_len = sizeof(item.raw);
    }

    item.timestamp_us = timestamp_us;
    item.len = copy_len;
    item.first_word_invalid = first_word_invalid;
    item.fsm_state = fsm_state;
    item.occupancy_score = occupancy_score;
    item.motion_score = motion_score;
    item.micro_score = micro_score;
    item.stability_score = stability_score;
    memcpy(item.raw, raw_iq, copy_len);

    /* Zero timeout: never block primary CSI worker. */
    (void)xQueueSend(s_shadow_queue, &item, 0);
}

void csi_shadow_get_status(csi_shadow_status_t *out)
{
    if (!out) {
        return;
    }
    if (s_shadow_mutex && xSemaphoreTake(s_shadow_mutex, pdMS_TO_TICKS(10)) == pdTRUE) {
        *out = s_status;
        xSemaphoreGive(s_shadow_mutex);
    } else {
        memset(out, 0, sizeof(*out));
    }
}
