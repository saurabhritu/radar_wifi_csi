/**
 * @file ble_service.c
 * @brief Bluedroid BLE GATT server for the Vaka mobile companion.
 *
 * GATT layout (base UUID 8f5a0000-3c7e-4b2d-9e61-4a7c8d2f1b00):
 *   0001  Radar service
 *   0002  Telemetry   (read, notify)   88 bytes, little-endian
 *   0003  Config      (read, write)    40 bytes, little-endian
 *   0004  Command     (write)          opcode + optional payload
 *   0005  Amplitudes  (read, notify)   header + uint16 per subcarrier
 *   0006  Info        (read)           246 bytes of fixed ASCII / metadata
 *
 * Telemetry is pushed at 10 Hz while subscribed; the amplitude spectrum is
 * pushed at 5 Hz. The payload sizes are always clamped to the negotiated ATT
 * MTU so a client that stays at the 23-byte default still works for reads.
 */

#include "ble_service.h"

#include <math.h>
#include <stdio.h>
#include <string.h>

#include "esp_bt.h"
#include "esp_bt_main.h"
#include "esp_coexist.h"
#include "esp_gap_ble_api.h"
#include "esp_gatt_common_api.h"
#include "esp_gatts_api.h"
#include "esp_log.h"
#include "esp_mac.h"
#include "esp_system.h"
#include "esp_timer.h"
#include "esp_wifi.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"

#include "sdkconfig.h"
#include "wifi_csi.h"
#include "mqtt_service.h"
#ifdef CONFIG_VAKA_SHADOW_ENABLE
#include "csi_shadow.h"
#endif

static const char *TAG = "ble_service";

#define RADAR_GATTS_APP_ID 0x51U

/* ───────── GATT characteristic UUIDs ───────── */
#define RADAR_UUID(id)                                                       \
    {                                                                        \
        0x00, 0x1b, 0x2f, 0x8d, 0x7c, 0x4a, 0x61, 0x9e, 0x2d, 0x4b, 0x7e,   \
        0x3c, (uint8_t)(id), 0x00, 0x5a, 0x8f                                 \
    }

static const uint8_t SVC_UUID128[16]      = RADAR_UUID(0x01);
static const uint8_t TELEM_UUID128[16]    = RADAR_UUID(0x02);
static const uint8_t CONFIG_UUID128[16]   = RADAR_UUID(0x03);
static const uint8_t CMD_UUID128[16]      = RADAR_UUID(0x04);
static const uint8_t AMPL_UUID128[16]     = RADAR_UUID(0x05);
static const uint8_t INFO_UUID128[16]     = RADAR_UUID(0x06);
#ifdef CONFIG_VAKA_SHADOW_ENABLE
static const uint8_t SHADOW_UUID128[16]   = RADAR_UUID(0x07);
#endif

/* ───────── wire sizes ───────── */
#define TELEM_PACKET_LEN 88U
#define CONFIG_PACKET_LEN 40U
#define AMPL_HEADER_LEN 5U
#define INFO_PACKET_LEN 246U
#ifdef CONFIG_VAKA_SHADOW_ENABLE
#define SHADOW_PACKET_LEN 36U
#define SHADOW_PROTOCOL_VERSION 1U
#endif
#define AMPL_MAX_SUBCARRIERS 128U
#define AMPL_MAX_PACKET_LEN (AMPL_HEADER_LEN + (AMPL_MAX_SUBCARRIERS * 2U))

#define AMPL_SCALE 100.0f

/* Command opcodes (mirrored in mobile/lib/models/radar_schema.dart). */
enum {
    CMD_RECALIBRATE = 0x01,
    CMD_SET_DETECTION = 0x02,
    CMD_GUIDED_START = 0x03,
    CMD_GUIDED_ADVANCE = 0x04,
    CMD_GUIDED_CANCEL = 0x05,
    CMD_GUIDED_APPLY = 0x06,
    CMD_GUIDED_START_SAMPLING = 0x07,
    CMD_SET_FORCE_CALIBRATION = 0x08,
    CMD_SET_RAW_LOGGING = 0x09,
    CMD_SET_MANUAL_ANNOTATION = 0x0A,
    CMD_SET_NOTCH_HZ = 0x0B,
    CMD_SET_MOTION_THRESHOLD = 0x0C,
    CMD_SET_WIFI_CREDS = 0x0D,
    CMD_SET_WIFI_ROLE = 0x0E,
    CMD_SET_MQTT_CONFIG = 0x0F,
    CMD_SET_TRANSPORT = 0x10,
};

/* Config flags. */
#define CFG_FLAG_DETECTION       (1U << 0)
#define CFG_FLAG_RAW_LOGGING     (1U << 1)
#define CFG_FLAG_FORCE_CAL       (1U << 2)

/* Telemetry flags. */
#define TELEM_FLAG_DETECTION     (1U << 0)
#define TELEM_FLAG_BASELINE      (1U << 1)
#define TELEM_FLAG_WIFI          (1U << 2)
#define TELEM_FLAG_GUIDED_ACTIVE (1U << 3)
#define TELEM_FLAG_GUIDED_SAMPLE (1U << 4)
#define TELEM_FLAG_FORCE_CAL     (1U << 5)
#define TELEM_FLAG_GUARD_BLOCKED (1U << 6)
#define TELEM_FLAG_DEPLOY_READY  (1U << 7)

/* ───────── attribute table ───────── */
static const uint16_t PRI_SVC_UUID   = ESP_GATT_UUID_PRI_SERVICE;
static const uint16_t CHAR_DECL_UUID = ESP_GATT_UUID_CHAR_DECLARE;
static const uint16_t CCCD_UUID      = ESP_GATT_UUID_CHAR_CLIENT_CONFIG;

static const uint8_t PROP_READ_NOTIFY =
    ESP_GATT_CHAR_PROP_BIT_READ | ESP_GATT_CHAR_PROP_BIT_NOTIFY;
static const uint8_t PROP_READ_WRITE =
    ESP_GATT_CHAR_PROP_BIT_READ | ESP_GATT_CHAR_PROP_BIT_WRITE;
static const uint8_t PROP_WRITE = ESP_GATT_CHAR_PROP_BIT_WRITE;
static const uint8_t PROP_READ  = ESP_GATT_CHAR_PROP_BIT_READ;

static uint8_t s_telem_cccd[2] = {0x00, 0x00};
static uint8_t s_ampl_cccd[2]  = {0x00, 0x00};
#ifdef CONFIG_VAKA_SHADOW_ENABLE
static uint8_t s_shadow_cccd[2] = {0x00, 0x00};
#endif

enum {
    IDX_SVC,
    IDX_TELEM_CHAR,
    IDX_TELEM_VAL,
    IDX_TELEM_CCCD,
    IDX_CONFIG_CHAR,
    IDX_CONFIG_VAL,
    IDX_CMD_CHAR,
    IDX_CMD_VAL,
    IDX_AMPL_CHAR,
    IDX_AMPL_VAL,
    IDX_AMPL_CCCD,
    IDX_INFO_CHAR,
    IDX_INFO_VAL,
#ifdef CONFIG_VAKA_SHADOW_ENABLE
    IDX_SHADOW_CHAR,
    IDX_SHADOW_VAL,
    IDX_SHADOW_CCCD,
#endif
    IDX_NB,
};

static const esp_gatts_attr_db_t s_gatt_db[IDX_NB] = {
    [IDX_SVC] = {
        {ESP_GATT_AUTO_RSP},
        {ESP_UUID_LEN_16, (uint8_t *)&PRI_SVC_UUID, ESP_GATT_PERM_READ,
         sizeof(SVC_UUID128), sizeof(SVC_UUID128), (uint8_t *)SVC_UUID128},
    },
    [IDX_TELEM_CHAR] = {
        {ESP_GATT_AUTO_RSP},
        {ESP_UUID_LEN_16, (uint8_t *)&CHAR_DECL_UUID, ESP_GATT_PERM_READ,
         sizeof(uint8_t), sizeof(uint8_t), (uint8_t *)&PROP_READ_NOTIFY},
    },
    [IDX_TELEM_VAL] = {
        {ESP_GATT_RSP_BY_APP},
        {ESP_UUID_LEN_128, (uint8_t *)TELEM_UUID128, ESP_GATT_PERM_READ,
         TELEM_PACKET_LEN, 0, NULL},
    },
    [IDX_TELEM_CCCD] = {
        {ESP_GATT_AUTO_RSP},
        {ESP_UUID_LEN_16, (uint8_t *)&CCCD_UUID,
         ESP_GATT_PERM_READ | ESP_GATT_PERM_WRITE, sizeof(s_telem_cccd),
         sizeof(s_telem_cccd), s_telem_cccd},
    },
    [IDX_CONFIG_CHAR] = {
        {ESP_GATT_AUTO_RSP},
        {ESP_UUID_LEN_16, (uint8_t *)&CHAR_DECL_UUID, ESP_GATT_PERM_READ,
         sizeof(uint8_t), sizeof(uint8_t), (uint8_t *)&PROP_READ_WRITE},
    },
    [IDX_CONFIG_VAL] = {
        {ESP_GATT_RSP_BY_APP},
        {ESP_UUID_LEN_128, (uint8_t *)CONFIG_UUID128,
         ESP_GATT_PERM_READ | ESP_GATT_PERM_WRITE, CONFIG_PACKET_LEN, 0,
         NULL},
    },
    [IDX_CMD_CHAR] = {
        {ESP_GATT_AUTO_RSP},
        {ESP_UUID_LEN_16, (uint8_t *)&CHAR_DECL_UUID, ESP_GATT_PERM_READ,
         sizeof(uint8_t), sizeof(uint8_t), (uint8_t *)&PROP_WRITE},
    },
    [IDX_CMD_VAL] = {
        {ESP_GATT_RSP_BY_APP},
        {ESP_UUID_LEN_128, (uint8_t *)CMD_UUID128, ESP_GATT_PERM_WRITE,
         128U, 0, NULL},
    },
    [IDX_AMPL_CHAR] = {
        {ESP_GATT_AUTO_RSP},
        {ESP_UUID_LEN_16, (uint8_t *)&CHAR_DECL_UUID, ESP_GATT_PERM_READ,
         sizeof(uint8_t), sizeof(uint8_t), (uint8_t *)&PROP_READ_NOTIFY},
    },
    [IDX_AMPL_VAL] = {
        {ESP_GATT_RSP_BY_APP},
        {ESP_UUID_LEN_128, (uint8_t *)AMPL_UUID128, ESP_GATT_PERM_READ,
         AMPL_MAX_PACKET_LEN, 0, NULL},
    },
    [IDX_AMPL_CCCD] = {
        {ESP_GATT_AUTO_RSP},
        {ESP_UUID_LEN_16, (uint8_t *)&CCCD_UUID,
         ESP_GATT_PERM_READ | ESP_GATT_PERM_WRITE, sizeof(s_ampl_cccd),
         sizeof(s_ampl_cccd), s_ampl_cccd},
    },
    [IDX_INFO_CHAR] = {
        {ESP_GATT_AUTO_RSP},
        {ESP_UUID_LEN_16, (uint8_t *)&CHAR_DECL_UUID, ESP_GATT_PERM_READ,
         sizeof(uint8_t), sizeof(uint8_t), (uint8_t *)&PROP_READ},
    },
    [IDX_INFO_VAL] = {
        {ESP_GATT_RSP_BY_APP},
        {ESP_UUID_LEN_128, (uint8_t *)INFO_UUID128, ESP_GATT_PERM_READ,
         INFO_PACKET_LEN, 0, NULL},
    },
#ifdef CONFIG_VAKA_SHADOW_ENABLE
    [IDX_SHADOW_CHAR] = {
        {ESP_GATT_AUTO_RSP},
        {ESP_UUID_LEN_16, (uint8_t *)&CHAR_DECL_UUID, ESP_GATT_PERM_READ,
         sizeof(uint8_t), sizeof(uint8_t), (uint8_t *)&PROP_READ_NOTIFY},
    },
    [IDX_SHADOW_VAL] = {
        {ESP_GATT_RSP_BY_APP},
        {ESP_UUID_LEN_128, (uint8_t *)SHADOW_UUID128, ESP_GATT_PERM_READ,
         SHADOW_PACKET_LEN, 0, NULL},
    },
    [IDX_SHADOW_CCCD] = {
        {ESP_GATT_AUTO_RSP},
        {ESP_UUID_LEN_16, (uint8_t *)&CCCD_UUID,
         ESP_GATT_PERM_READ | ESP_GATT_PERM_WRITE, sizeof(s_shadow_cccd),
         sizeof(s_shadow_cccd), s_shadow_cccd},
    },
#endif
};

/* ───────── runtime state ───────── */
static uint16_t s_handles[IDX_NB];
static esp_gatt_if_t s_gatts_if = ESP_GATT_IF_NONE;
static uint16_t s_conn_id = 0xFFFF;
static uint16_t s_mtu = 23;
static uint16_t s_ampl_seq = 0;
static bool s_telem_notify = false;
static bool s_ampl_notify = false;
#ifdef CONFIG_VAKA_SHADOW_ENABLE
static bool s_shadow_notify = false;
#endif
static bool s_adv_data_ready = false;
static bool s_scan_rsp_ready = false;
static bool s_pending_adv = false;
static TaskHandle_t s_notify_task = NULL;

static uint8_t s_adv_svc_uuid[16] = RADAR_UUID(0x01);

static esp_ble_adv_data_t s_adv_data = {
    .set_scan_rsp = false,
    .include_name = false,
    .include_txpower = false,
    .service_uuid_len = sizeof(s_adv_svc_uuid),
    .p_service_uuid = s_adv_svc_uuid,
    .flag = (ESP_BLE_ADV_FLAG_GEN_DISC | ESP_BLE_ADV_FLAG_BREDR_NOT_SPT),
};

static esp_ble_adv_data_t s_scan_rsp_data = {
    .set_scan_rsp = true,
    .include_name = true,
};

static esp_ble_adv_params_t s_adv_params = {
    .adv_int_min = 0x0020,
    .adv_int_max = 0x0040,
    .adv_type = ADV_TYPE_IND,
    .own_addr_type = BLE_ADDR_TYPE_PUBLIC,
    .channel_map = ADV_CHNL_ALL,
    .adv_filter_policy = ADV_FILTER_ALLOW_SCAN_ANY_CON_ANY,
};

/* ───────── little-endian helpers ───────── */
static void put_u16(uint8_t *dst, uint16_t value)
{
    dst[0] = (uint8_t)(value & 0xFFU);
    dst[1] = (uint8_t)((value >> 8) & 0xFFU);
}

static void put_u32(uint8_t *dst, uint32_t value)
{
    dst[0] = (uint8_t)(value & 0xFFU);
    dst[1] = (uint8_t)((value >> 8) & 0xFFU);
    dst[2] = (uint8_t)((value >> 16) & 0xFFU);
    dst[3] = (uint8_t)((value >> 24) & 0xFFU);
}

static void put_f32(uint8_t *dst, float value)
{
    uint32_t bits;

    if (!isfinite(value)) {
        value = 0.0f;
    }
    memcpy(&bits, &value, sizeof(bits));
    put_u32(dst, bits);
}

static uint16_t get_u16(const uint8_t *src)
{
    return (uint16_t)(src[0] | ((uint16_t)src[1] << 8));
}

static uint32_t get_u32(const uint8_t *src)
{
    return (uint32_t)src[0] | ((uint32_t)src[1] << 8) |
           ((uint32_t)src[2] << 16) | ((uint32_t)src[3] << 24);
}

static float get_f32(const uint8_t *src)
{
    uint32_t bits = get_u32(src);
    float value;

    memcpy(&value, &bits, sizeof(value));
    return value;
}

static void put_fixed_ascii(uint8_t *dst, size_t len, const char *value)
{
    size_t copy_len;

    memset(dst, 0, len);
    if (!value || len == 0) {
        return;
    }
    copy_len = strlen(value);
    if (copy_len > (len - 1U)) {
        copy_len = len - 1U;
    }
    memcpy(dst, value, copy_len);
}

/* ───────── packet builders ───────── */

static uint16_t build_telemetry_packet(uint8_t *out, const csi_status_t *st)
{
    uint8_t flags = 0;

    if (st->detection_enabled) {
        flags |= TELEM_FLAG_DETECTION;
    }
    if (st->baseline_ready) {
        flags |= TELEM_FLAG_BASELINE;
    }
    if (st->wifi_connected) {
        flags |= TELEM_FLAG_WIFI;
    }
    if (st->guided_active) {
        flags |= TELEM_FLAG_GUIDED_ACTIVE;
    }
    if (st->guided_sampling) {
        flags |= TELEM_FLAG_GUIDED_SAMPLE;
    }
    if (st->force_calibration_enabled) {
        flags |= TELEM_FLAG_FORCE_CAL;
    }
    if (st->calibration_guard_blocked) {
        flags |= TELEM_FLAG_GUARD_BLOCKED;
    }
    if (st->deployment_ready) {
        flags |= TELEM_FLAG_DEPLOY_READY;
    }

    out[0] = RADAR_BLE_PROTOCOL_VERSION;
    out[1] = (uint8_t)st->presence_state;
    out[2] = st->calibration_percent;
    out[3] = st->num_subcarriers;
    out[4] = st->valid_subcarriers;
    out[5] = flags;
    out[6] = (uint8_t)st->guided_stage;
    out[7] = (uint8_t)(st->setup_quality_score < 0.0f ? 0.0f :
                           (st->setup_quality_score > 255.0f ? 255.0f : st->setup_quality_score));
    put_f32(out + 8, st->motion_score);
    put_f32(out + 12, st->occupancy_score);
    put_f32(out + 16, st->stability_score);
    put_f32(out + 20, st->packet_rate_hz);
    put_f32(out + 24, st->rssi_avg);
    put_f32(out + 28, st->motion_energy);
    put_f32(out + 32, st->occupancy_energy);
    put_f32(out + 36, st->motion_threshold);
    put_u32(out + 40, st->processed_frame_count);
    put_u32(out + 44, st->state_event_count);
    put_u16(out + 48, st->guided_stage_samples);
    put_u16(out + 50, st->queue_drop_count > 65535U ? 65535U :
                                                   (uint16_t)st->queue_drop_count);
    put_f32(out + 52, st->guided_suggested_motion_threshold);
    put_f32(out + 56, st->guided_suggested_presence_enter);
    put_f32(out + 60, st->guided_motion_contrast);
    put_f32(out + 64, st->guided_static_contrast);
    put_f32(out + 68, st->micro_motion_score);
    put_f32(out + 72, st->micro_motion_energy);
    put_f32(out + 76, st->micro_enter_threshold);
    put_f32(out + 80, st->guided_suggested_micro_enter);
    put_f32(out + 84, st->guided_micro_contrast);
    return TELEM_PACKET_LEN;
}

static uint16_t build_config_packet(uint8_t *out, const csi_status_t *st)
{
    uint8_t flags = 0;

    if (st->detection_enabled) {
        flags |= CFG_FLAG_DETECTION;
    }
    if (st->raw_logging_enabled) {
        flags |= CFG_FLAG_RAW_LOGGING;
    }
    if (st->force_calibration_enabled) {
        flags |= CFG_FLAG_FORCE_CAL;
    }

    out[0] = RADAR_BLE_PROTOCOL_VERSION;
    out[1] = flags;
    out[2] = (uint8_t)st->wifi_role;
    out[3] = st->motion_confirm_frames;
    put_f32(out + 4, st->motion_threshold);
    put_f32(out + 8, st->motion_enter_threshold);
    put_f32(out + 12, st->motion_clear_threshold);
    put_f32(out + 16, st->presence_enter_threshold);
    put_f32(out + 20, st->presence_clear_threshold);
    put_f32(out + 24, st->notch_frequency_hz);
    out[28] = st->clear_confirm_frames;
    out[29] = st->micro_confirm_frames;
    out[30] = 0;
    out[31] = 0;
    put_f32(out + 32, st->micro_enter_threshold);
    put_f32(out + 36, st->micro_clear_threshold);
    return CONFIG_PACKET_LEN;
}

static uint16_t clamp_ampl_count(uint16_t budget)
{
    if (budget < AMPL_HEADER_LEN) {
        return 0;
    }
    return (uint16_t)((budget - AMPL_HEADER_LEN) / 2U);
}

static uint16_t build_amplitude_packet(uint8_t *out, const csi_status_t *st,
                                       uint16_t max_payload, uint16_t *seq_out)
{
    uint16_t max_sc = clamp_ampl_count(max_payload);
    uint8_t count = st->num_subcarriers;

    if (count > AMPL_MAX_SUBCARRIERS) {
        count = (uint8_t)AMPL_MAX_SUBCARRIERS;
    }
    if (count > max_sc) {
        count = (uint8_t)max_sc;
    }
    if (max_payload < AMPL_HEADER_LEN) {
        return 0;
    }

    s_ampl_seq++;
    if (seq_out) {
        *seq_out = s_ampl_seq;
    }
    out[0] = RADAR_BLE_PROTOCOL_VERSION;
    put_u16(out + 1, s_ampl_seq);
    out[3] = count;
    out[4] = st->valid_subcarriers;
    for (uint8_t i = 0; i < count; i++) {
        float amp = st->amplitudes[i];
        float scaled;

        if (!isfinite(amp) || amp < 0.0f) {
            amp = 0.0f;
        }
        scaled = amp * AMPL_SCALE;
        if (scaled > 65535.0f) {
            scaled = 65535.0f;
        }
        put_u16(out + AMPL_HEADER_LEN + (i * 2U), (uint16_t)(scaled + 0.5f));
    }
    return (uint16_t)(AMPL_HEADER_LEN + (count * 2U));
}

static uint16_t build_info_packet(uint8_t *out, const csi_status_t *st)
{
    out[0] = RADAR_BLE_PROTOCOL_VERSION;
    out[1] = (uint8_t)st->wifi_role;
    out[2] = st->wifi_connected ? 1U : 0U;
    out[3] = 0;
    put_fixed_ascii(out + 4, 10, "1.2.0");
    put_fixed_ascii(out + 14, 16, RADAR_BLE_DEVICE_NAME);
    put_fixed_ascii(out + 30, 20, st->remote_addr);
    put_fixed_ascii(out + 50, 12, st->setup_quality);
    put_fixed_ascii(out + 62, 64, st->setup_step);
    put_fixed_ascii(out + 126, 64, st->setup_reason);
    put_fixed_ascii(out + 190, 16, st->guided_profile_mode);
    put_fixed_ascii(out + 206, 16, st->guided_result);
    put_fixed_ascii(out + 222, 24, st->manual_annotation);
    return INFO_PACKET_LEN;
}

#ifdef CONFIG_VAKA_SHADOW_ENABLE
static uint16_t build_shadow_packet(uint8_t *out, const csi_shadow_status_t *sh)
{
    out[0] = SHADOW_PROTOCOL_VERSION;
    out[1] = sh->ml_state;
    out[2] = sh->fsm_state;
    out[3] = sh->flags;
    put_f32(out + 4, sh->ml_confidence);
    put_f32(out + 8, sh->doppler_breath_power);
    put_f32(out + 12, sh->doppler_micro_power);
    put_f32(out + 16, sh->doppler_macro_power);
    put_f32(out + 20, sh->breathing_bpm);
    put_f32(out + 24, sh->breath_peak_ratio);
    put_f32(out + 28, sh->phase_var);
    put_u32(out + 32, sh->inference_count);
    return SHADOW_PACKET_LEN;
}
#endif

/* ───────── notifications ───────── */

static void maybe_start_adv(void)
{
    if (s_adv_data_ready && s_scan_rsp_ready && s_conn_id == 0xFFFF) {
        s_pending_adv = false;
        esp_err_t err = esp_ble_gap_start_advertising(&s_adv_params);
        if (err != ESP_OK) {
            ESP_LOGW(TAG, "Advertising start failed: %s", esp_err_to_name(err));
        } else {
            ESP_LOGI(TAG, "Advertising as '%s'", RADAR_BLE_DEVICE_NAME);
        }
    }
}

static void request_adv(void)
{
    if (s_conn_id != 0xFFFF) {
        return;
    }
    s_adv_data_ready = false;
    s_scan_rsp_ready = false;
    s_pending_adv = true;
    esp_ble_gap_set_device_name(RADAR_BLE_DEVICE_NAME);
    esp_ble_gap_config_adv_data(&s_adv_data);
    esp_ble_gap_config_adv_data(&s_scan_rsp_data);
}

static void notify_telemetry(const csi_status_t *st)
{
    uint8_t payload[TELEM_PACKET_LEN];
    uint16_t len;

    if (!s_telem_notify || s_gatts_if == ESP_GATT_IF_NONE ||
        s_conn_id == 0xFFFF) {
        return;
    }
    len = build_telemetry_packet(payload, st);
    if ((uint16_t)(len + 3U) > s_mtu) {
        return;
    }
    esp_ble_gatts_send_indicate(s_gatts_if, s_conn_id,
                                s_handles[IDX_TELEM_VAL], len, payload, false);
}

static void notify_amplitudes(const csi_status_t *st)
{
    uint8_t payload[AMPL_MAX_PACKET_LEN];
    uint16_t max_payload;
    uint16_t len;

    if (!s_ampl_notify || s_gatts_if == ESP_GATT_IF_NONE ||
        s_conn_id == 0xFFFF) {
        return;
    }
    max_payload = (s_mtu > 3U) ? (uint16_t)(s_mtu - 3U) : 0U;
    if (max_payload > sizeof(payload)) {
        max_payload = sizeof(payload);
    }
    len = build_amplitude_packet(payload, st, max_payload, NULL);
    if (len == 0) {
        return;
    }
    esp_ble_gatts_send_indicate(s_gatts_if, s_conn_id,
                                s_handles[IDX_AMPL_VAL], len, payload, false);
}

#ifdef CONFIG_VAKA_SHADOW_ENABLE
static void notify_shadow(void)
{
    uint8_t payload[SHADOW_PACKET_LEN];
    csi_shadow_status_t sh;
    uint16_t len;

    if (!s_shadow_notify || s_gatts_if == ESP_GATT_IF_NONE ||
        s_conn_id == 0xFFFF) {
        return;
    }
    csi_shadow_get_status(&sh);
    len = build_shadow_packet(payload, &sh);
    if ((uint16_t)(len + 3U) > s_mtu) {
        return;
    }
    esp_ble_gatts_send_indicate(s_gatts_if, s_conn_id,
                                s_handles[IDX_SHADOW_VAL], len, payload, false);
}
#endif

static void notify_task(void *arg)
{
    uint32_t tick = 0;

    (void)arg;
    while (1) {
        csi_status_t st;

        vTaskDelay(pdMS_TO_TICKS(100));
        if (s_gatts_if == ESP_GATT_IF_NONE || s_conn_id == 0xFFFF ||
            (!s_telem_notify && !s_ampl_notify
#ifdef CONFIG_VAKA_SHADOW_ENABLE
             && !s_shadow_notify
#endif
             )) {
            continue;
        }
        tick++;
        csi_engine_get_status(&st);
        if (s_telem_notify) {
            notify_telemetry(&st);
        }
        if (s_ampl_notify && ((tick % 2U) == 0U)) {
            notify_amplitudes(&st);
        }
#ifdef CONFIG_VAKA_SHADOW_ENABLE
        if (s_shadow_notify && ((tick % 5U) == 0U)) {
            notify_shadow();
        }
#endif
    }
}

/* ───────── GATT write helpers ───────── */

static void apply_config_write(const uint8_t *data, uint16_t len)
{
    uint8_t flags;
    float motion_threshold;
    float motion_enter;
    float motion_clear;
    float micro_enter;
    float micro_clear;
    float presence_enter;
    float presence_clear;
    float notch_hz;

    if (len < CONFIG_PACKET_LEN || data[0] != RADAR_BLE_PROTOCOL_VERSION) {
        ESP_LOGW(TAG, "Rejected malformed config write (%u B)", (unsigned)len);
        return;
    }

    flags = data[1];
    motion_threshold = get_f32(data + 4);
    motion_enter = get_f32(data + 8);
    motion_clear = get_f32(data + 12);
    micro_enter = get_f32(data + 32);
    micro_clear = get_f32(data + 36);
    presence_enter = get_f32(data + 16);
    presence_clear = get_f32(data + 20);
    notch_hz = get_f32(data + 24);

    csi_engine_set_detection_enabled((flags & CFG_FLAG_DETECTION) != 0U);
    csi_engine_set_raw_logging((flags & CFG_FLAG_RAW_LOGGING) != 0U);
    csi_engine_set_force_calibration((flags & CFG_FLAG_FORCE_CAL) != 0U);

    if (isfinite(motion_threshold)) {
        csi_engine_set_motion_threshold(motion_threshold);
    }
    if (isfinite(motion_enter) && motion_enter > 0.0f) {
        csi_engine_set_profile_threshold("motion_enter", motion_enter);
    }
    if (isfinite(motion_clear) && motion_clear > 0.0f) {
        csi_engine_set_profile_threshold("motion_clear", motion_clear);
    }
    if (isfinite(micro_enter) && micro_enter > 0.0f) {
        csi_engine_set_profile_threshold("micro_enter", micro_enter);
    }
    if (isfinite(micro_clear) && micro_clear > 0.0f) {
        csi_engine_set_profile_threshold("micro_clear", micro_clear);
    }
    if (isfinite(presence_enter) && presence_enter > 0.0f) {
        csi_engine_set_profile_threshold("presence_enter", presence_enter);
    }
    if (isfinite(presence_clear) && presence_clear > 0.0f) {
        csi_engine_set_profile_threshold("presence_clear", presence_clear);
    }
    if (isfinite(notch_hz)) {
        csi_engine_set_notch(notch_hz);
    }

    if (data[3] != 0U && data[29] != 0U && data[28] != 0U) {
        csi_engine_set_confirm_frames(data[3], data[29], data[28]);
    }
    ESP_LOGI(TAG, "Config updated via BLE");
}

static void restart_timer_cb(void *arg)
{
    (void)arg;
    esp_restart();
}

static void schedule_reboot_ms(uint32_t delay_ms)
{
    static esp_timer_handle_t s_reboot_timer = NULL;
    if (s_reboot_timer == NULL) {
        const esp_timer_create_args_t args = {
            .callback = restart_timer_cb,
            .name = "ble_reboot",
        };
        if (esp_timer_create(&args, &s_reboot_timer) != ESP_OK) {
            return;
        }
    }
    (void)esp_timer_stop(s_reboot_timer);
    (void)esp_timer_start_once(s_reboot_timer, (uint64_t)delay_ms * 1000ULL);
}

static esp_gatt_status_t apply_command(const uint8_t *data, uint16_t len)
{
    uint8_t opcode;

    if (!data || len < 1U) {
        return ESP_GATT_INVALID_ATTR_LEN;
    }
    opcode = data[0];

    switch (opcode) {
    case CMD_RECALIBRATE:
        csi_engine_recalibrate();
        break;
    case CMD_SET_DETECTION:
        if (len < 2U) {
            return ESP_GATT_INVALID_ATTR_LEN;
        }
        csi_engine_set_detection_enabled(data[1] != 0U);
        break;
    case CMD_GUIDED_START:
        csi_engine_guided_setup_start();
        break;
    case CMD_GUIDED_ADVANCE:
        csi_engine_guided_setup_advance();
        break;
    case CMD_GUIDED_CANCEL:
        csi_engine_guided_setup_cancel();
        break;
    case CMD_GUIDED_APPLY:
        csi_engine_guided_setup_apply_profile();
        break;
    case CMD_GUIDED_START_SAMPLING:
        csi_engine_guided_setup_start_sampling();
        break;
    case CMD_SET_FORCE_CALIBRATION:
        if (len < 2U) {
            return ESP_GATT_INVALID_ATTR_LEN;
        }
        csi_engine_set_force_calibration(data[1] != 0U);
        break;
    case CMD_SET_RAW_LOGGING:
        if (len < 2U) {
            return ESP_GATT_INVALID_ATTR_LEN;
        }
        csi_engine_set_raw_logging(data[1] != 0U);
        break;
    case CMD_SET_MANUAL_ANNOTATION: {
        char annotation[CSI_MANUAL_ANNOTATION_MAX];

        memset(annotation, 0, sizeof(annotation));
        if (len > 1U) {
            size_t copy_len = (size_t)(len - 1U);

            if (copy_len >= sizeof(annotation)) {
                copy_len = sizeof(annotation) - 1U;
            }
            memcpy(annotation, data + 1, copy_len);
            annotation[copy_len] = '\0';
        } else {
            strlcpy(annotation, "none", sizeof(annotation));
        }
        csi_engine_set_manual_annotation(annotation);
        break;
    }
    case CMD_SET_NOTCH_HZ:
        if (len < 5U) {
            return ESP_GATT_INVALID_ATTR_LEN;
        }
        csi_engine_set_notch(get_f32(data + 1));
        break;
    case CMD_SET_MOTION_THRESHOLD:
        if (len < 5U) {
            return ESP_GATT_INVALID_ATTR_LEN;
        }
        csi_engine_set_motion_threshold(get_f32(data + 1));
        break;
    case CMD_SET_WIFI_CREDS: {
        char ssid[33];
        char pass[65];
        uint8_t ssid_len;
        uint8_t pass_len;

        if (len < 3U) {
            return ESP_GATT_INVALID_ATTR_LEN;
        }
        ssid_len = data[1];
        if (ssid_len == 0U || ssid_len > 32U || (uint16_t)(2U + ssid_len + 1U) > len) {
            return ESP_GATT_INVALID_ATTR_LEN;
        }
        pass_len = data[2U + ssid_len];
        if (pass_len > 64U || (uint16_t)(3U + ssid_len + pass_len) > len) {
            return ESP_GATT_INVALID_ATTR_LEN;
        }
        memcpy(ssid, data + 2U, ssid_len);
        ssid[ssid_len] = '\0';
        if (pass_len > 0U) {
            memcpy(pass, data + 3U + ssid_len, pass_len);
        }
        pass[pass_len] = '\0';
        esp_err_t werr = csi_engine_set_wifi_credentials(ssid, pass);
        if (werr == ESP_ERR_WIFI_CONN) {
            /* Creds are already saved to NVS; reboot cleanly to apply. */
            ESP_LOGI(TAG, "Rebooting to apply saved Wi-Fi credentials");
            schedule_reboot_ms(600U);
        } else if (werr != ESP_OK) {
            ESP_LOGE(TAG, "CMD_SET_WIFI_CREDS failed: %s", esp_err_to_name(werr));
            return ESP_GATT_INTERNAL_ERROR;
        }
        break;
    }
    case CMD_SET_WIFI_ROLE: {
        csi_wifi_role_t role;

        if (len < 2U || data[1] > (uint8_t)CSI_WIFI_ROLE_DEDICATED_AP) {
            return ESP_GATT_INVALID_ATTR_LEN;
        }
        role = (csi_wifi_role_t)data[1];
        if (csi_engine_set_wifi_role(role) != ESP_OK) {
            return ESP_GATT_INTERNAL_ERROR;
        }
        schedule_reboot_ms(600U);
        break;
    }
    case CMD_SET_MQTT_CONFIG: {
        vaka_mqtt_config_t cfg;
        uint8_t host_len;
        uint8_t prefix_len;
        uint8_t switch_now;
        size_t pos;

        memset(&cfg, 0, sizeof(cfg));
        if (len < 6U) {
            return ESP_GATT_INVALID_ATTR_LEN;
        }
        host_len = data[1];
        if (host_len == 0U || host_len >= sizeof(cfg.host) ||
            (uint16_t)(2U + host_len + 4U) > len) {
            return ESP_GATT_INVALID_ATTR_LEN;
        }
        memcpy(cfg.host, data + 2U, host_len);
        cfg.host[host_len] = '\0';
        pos = 2U + host_len;
        cfg.port = get_u16(data + pos);
        pos += 2U;
        prefix_len = data[pos++];
        if (prefix_len >= sizeof(cfg.topic_prefix) ||
            (uint16_t)(pos + prefix_len + 1U) > len) {
            return ESP_GATT_INVALID_ATTR_LEN;
        }
        if (prefix_len > 0U) {
            memcpy(cfg.topic_prefix, data + pos, prefix_len);
            cfg.topic_prefix[prefix_len] = '\0';
        } else {
            strlcpy(cfg.topic_prefix, "vaka", sizeof(cfg.topic_prefix));
        }
        pos += prefix_len;
        switch_now = data[pos];
        if (vaka_mqtt_save_config(&cfg) != ESP_OK) {
            return ESP_GATT_INTERNAL_ERROR;
        }
        if (switch_now == 1U) {
            (void)vaka_transport_save_mode(VAKA_TRANSPORT_MQTT);
            schedule_reboot_ms(600U);
        } else if (switch_now == 2U) {
            (void)vaka_transport_save_mode(VAKA_TRANSPORT_BLE_MQTT);
            schedule_reboot_ms(600U);
        }
        break;
    }
    case CMD_SET_TRANSPORT: {
        if (len < 2U || data[1] > (uint8_t)VAKA_TRANSPORT_BLE_MQTT) {
            return ESP_GATT_INVALID_ATTR_LEN;
        }
        if (vaka_transport_save_mode((vaka_transport_mode_t)data[1]) != ESP_OK) {
            return ESP_GATT_INTERNAL_ERROR;
        }
        schedule_reboot_ms(600U);
        break;
    }
    default:
        ESP_LOGW(TAG, "Unknown BLE command 0x%02x", opcode);
        return ESP_GATT_REQ_NOT_SUPPORTED;
    }
    ESP_LOGI(TAG, "BLE command 0x%02x applied", opcode);
    return ESP_GATT_OK;
}

/* ───────── GAP / GATTS callbacks ───────── */

static void gap_cb(esp_gap_ble_cb_event_t event, esp_ble_gap_cb_param_t *param)
{
    switch (event) {
    case ESP_GAP_BLE_ADV_DATA_SET_COMPLETE_EVT:
        s_adv_data_ready = true;
        if (s_pending_adv) {
            maybe_start_adv();
        }
        break;
    case ESP_GAP_BLE_SCAN_RSP_DATA_SET_COMPLETE_EVT:
        s_scan_rsp_ready = true;
        if (s_pending_adv) {
            maybe_start_adv();
        }
        break;
    case ESP_GAP_BLE_ADV_START_COMPLETE_EVT:
        if (param->adv_start_cmpl.status != ESP_BT_STATUS_SUCCESS) {
            ESP_LOGW(TAG, "Advertising failed status=%d",
                     param->adv_start_cmpl.status);
            s_pending_adv = true;
        }
        break;
    case ESP_GAP_BLE_ADV_STOP_COMPLETE_EVT:
        if (s_conn_id == 0xFFFF) {
            request_adv();
        }
        break;
    default:
        break;
    }
}

static void send_read_payload(esp_gatt_if_t gatts_if,
                              esp_ble_gatts_cb_param_t *param,
                              const uint8_t *payload, uint16_t len)
{
    static esp_gatt_rsp_t rsp;
    uint16_t max_chunk;

    memset(&rsp, 0, sizeof(rsp));
    rsp.attr_value.handle = param->read.handle;
    rsp.attr_value.offset = param->read.offset;

    if (param->read.offset > len) {
        esp_ble_gatts_send_response(gatts_if, param->read.conn_id,
                                    param->read.trans_id,
                                    ESP_GATT_INVALID_OFFSET, &rsp);
        return;
    }
    max_chunk = (s_mtu > 1U) ? (uint16_t)(s_mtu - 1U) : 22U;
    if ((uint16_t)(len - param->read.offset) > max_chunk) {
        rsp.attr_value.len = max_chunk;
    } else {
        rsp.attr_value.len = (uint16_t)(len - param->read.offset);
    }
    if (rsp.attr_value.len > 0U) {
        memcpy(rsp.attr_value.value, payload + param->read.offset,
               rsp.attr_value.len);
    }
    esp_ble_gatts_send_response(gatts_if, param->read.conn_id,
                                param->read.trans_id, ESP_GATT_OK, &rsp);
}

static void handle_read(esp_gatt_if_t gatts_if,
                        esp_ble_gatts_cb_param_t *param)
{
    static uint8_t payload[AMPL_MAX_PACKET_LEN];
    uint16_t len = 0;
    csi_status_t st;

    if (!param->read.need_rsp) {
        return;
    }
    csi_engine_get_status(&st);

    if (param->read.handle == s_handles[IDX_TELEM_VAL]) {
        len = build_telemetry_packet(payload, &st);
    } else if (param->read.handle == s_handles[IDX_CONFIG_VAL]) {
        len = build_config_packet(payload, &st);
    } else if (param->read.handle == s_handles[IDX_AMPL_VAL]) {
        uint16_t budget = (uint16_t)(sizeof(payload));
        len = build_amplitude_packet(payload, &st, budget, NULL);
    } else if (param->read.handle == s_handles[IDX_INFO_VAL]) {
        len = build_info_packet(payload, &st);
#ifdef CONFIG_VAKA_SHADOW_ENABLE
    } else if (param->read.handle == s_handles[IDX_SHADOW_VAL]) {
        csi_shadow_status_t sh;

        csi_shadow_get_status(&sh);
        len = build_shadow_packet(payload, &sh);
#endif
    } else {
        esp_gatt_rsp_t rsp;

        memset(&rsp, 0, sizeof(rsp));
        rsp.attr_value.handle = param->read.handle;
        esp_ble_gatts_send_response(gatts_if, param->read.conn_id,
                                    param->read.trans_id,
                                    ESP_GATT_REQ_NOT_SUPPORTED, &rsp);
        return;
    }
    send_read_payload(gatts_if, param, payload, len);
}

static void handle_write(esp_gatt_if_t gatts_if,
                         esp_ble_gatts_cb_param_t *param)
{
    uint16_t handle = param->write.handle;
    const uint8_t *value = param->write.value;
    uint16_t len = param->write.len;
    esp_gatt_status_t status = ESP_GATT_OK;
    bool response_by_app = false;

    if (param->write.is_prep) {
        /* Config (32 B) and commands (<= 24 B) are designed for a single ATT
         * write once the 247-byte MTU is negotiated. Reject long-write prepare
         * requests explicitly so the client does not wait for a response. */
        if (param->write.need_rsp) {
            esp_ble_gatts_send_response(gatts_if, param->write.conn_id,
                                        param->write.trans_id,
                                        ESP_GATT_REQ_NOT_SUPPORTED, NULL);
        }
        return;
    }

    if (handle == s_handles[IDX_TELEM_CCCD] && len == 2U) {
        s_telem_notify = (get_u16(value) & 0x0001U) != 0U;
        ESP_LOGI(TAG, "Telemetry notify %s", s_telem_notify ? "on" : "off");
        if (s_telem_notify) {
            csi_status_t st;

            csi_engine_get_status(&st);
            notify_telemetry(&st);
        }
    } else if (handle == s_handles[IDX_AMPL_CCCD] && len == 2U) {
        s_ampl_notify = (get_u16(value) & 0x0001U) != 0U;
        ESP_LOGI(TAG, "Amplitude notify %s", s_ampl_notify ? "on" : "off");
        if (s_ampl_notify) {
            csi_status_t st;

            csi_engine_get_status(&st);
            notify_amplitudes(&st);
        }
#ifdef CONFIG_VAKA_SHADOW_ENABLE
    } else if (handle == s_handles[IDX_SHADOW_CCCD] && len == 2U) {
        s_shadow_notify = (get_u16(value) & 0x0001U) != 0U;
        ESP_LOGI(TAG, "Shadow notify %s", s_shadow_notify ? "on" : "off");
        if (s_shadow_notify) {
            notify_shadow();
        }
#endif
    } else if (handle == s_handles[IDX_CONFIG_VAL]) {
        response_by_app = true;
        apply_config_write(value, len);
    } else if (handle == s_handles[IDX_CMD_VAL]) {
        response_by_app = true;
        status = apply_command(value, len);
    }

    if (response_by_app && param->write.need_rsp) {
        esp_ble_gatts_send_response(gatts_if, param->write.conn_id,
                                    param->write.trans_id, status, NULL);
    }
}

static void gatts_cb(esp_gatts_cb_event_t event, esp_gatt_if_t gatts_if,
                     esp_ble_gatts_cb_param_t *param)
{
    switch (event) {
    case ESP_GATTS_REG_EVT:
        if (param->reg.app_id != RADAR_GATTS_APP_ID ||
            param->reg.status != ESP_GATT_OK) {
            break;
        }
        s_gatts_if = gatts_if;
        esp_ble_gatts_create_attr_tab(s_gatt_db, gatts_if, IDX_NB, 0);
        esp_ble_gap_set_device_name(RADAR_BLE_DEVICE_NAME);
        request_adv();
        ESP_LOGI(TAG, "GATT app registered");
        break;
    case ESP_GATTS_CREAT_ATTR_TAB_EVT:
        if (param->add_attr_tab.status == ESP_GATT_OK &&
            param->add_attr_tab.num_handle == IDX_NB) {
            memcpy(s_handles, param->add_attr_tab.handles, sizeof(s_handles));
            esp_ble_gatts_start_service(s_handles[IDX_SVC]);
            ESP_LOGI(TAG, "GATT table ready (%u handles)", (unsigned)IDX_NB);
        } else {
            ESP_LOGE(TAG, "create_attr_tab failed status=%d num=%u",
                     param->add_attr_tab.status,
                     (unsigned)param->add_attr_tab.num_handle);
        }
        break;
    case ESP_GATTS_CONNECT_EVT:
        if (s_conn_id == 0xFFFF) {
            esp_ble_conn_update_params_t conn_params;

            s_conn_id = param->connect.conn_id;
            s_mtu = 23;
            s_telem_notify = false;
            s_ampl_notify = false;
#ifdef CONFIG_VAKA_SHADOW_ENABLE
            s_shadow_notify = false;
#endif

            memset(&conn_params, 0, sizeof(conn_params));
            memcpy(conn_params.bda, param->connect.remote_bda, sizeof(conn_params.bda));
            conn_params.min_int = 0x000C;   /* 15 ms */
            conn_params.max_int = 0x0018;   /* 30 ms */
            conn_params.latency = 0;
            conn_params.timeout = 400;      /* 4 s */
            esp_ble_gap_update_conn_params(&conn_params);
            ESP_LOGI(TAG, "Client connected id=%u", s_conn_id);
        }
        break;
    case ESP_GATTS_DISCONNECT_EVT:
        if (param->disconnect.conn_id == s_conn_id) {
            s_conn_id = 0xFFFF;
            s_mtu = 23;
            s_telem_notify = false;
            s_ampl_notify = false;
#ifdef CONFIG_VAKA_SHADOW_ENABLE
            s_shadow_notify = false;
#endif
            ESP_LOGI(TAG, "Client disconnected reason=0x%x",
                     param->disconnect.reason);
            request_adv();
        }
        break;
    case ESP_GATTS_MTU_EVT:
        if (param->mtu.conn_id == s_conn_id) {
            s_mtu = param->mtu.mtu;
            ESP_LOGI(TAG, "MTU=%u", (unsigned)s_mtu);
        }
        break;
    case ESP_GATTS_READ_EVT:
        handle_read(gatts_if, param);
        break;
    case ESP_GATTS_WRITE_EVT:
        handle_write(gatts_if, param);
        break;
    default:
        break;
    }
}

esp_err_t ble_service_start(void)
{
    esp_err_t err;
    esp_bt_controller_config_t bt_cfg = BT_CONTROLLER_INIT_CONFIG_DEFAULT();

    if (s_notify_task != NULL) {
        return ESP_OK;
    }

    err = esp_bt_controller_mem_release(ESP_BT_MODE_CLASSIC_BT);
    if (err != ESP_OK && err != ESP_ERR_INVALID_STATE) {
        ESP_LOGW(TAG, "Classic BT memory release: %s", esp_err_to_name(err));
    }

    err = esp_bt_controller_init(&bt_cfg);
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "BT controller init failed: %s", esp_err_to_name(err));
        return err;
    }
    err = esp_bt_controller_enable(ESP_BT_MODE_BLE);
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "BT controller enable failed: %s", esp_err_to_name(err));
        return err;
    }

    esp_bluedroid_config_t bd_cfg = BT_BLUEDROID_INIT_CONFIG_DEFAULT();
    err = esp_bluedroid_init_with_cfg(&bd_cfg);
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "Bluedroid init failed: %s", esp_err_to_name(err));
        return err;
    }
    err = esp_bluedroid_enable();
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "Bluedroid enable failed: %s", esp_err_to_name(err));
        return err;
    }

    ESP_ERROR_CHECK_WITHOUT_ABORT(esp_ble_gatt_set_local_mtu(247));

    err = esp_ble_gap_register_callback(gap_cb);
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "GAP callback register failed: %s", esp_err_to_name(err));
        return err;
    }
    err = esp_ble_gatts_register_callback(gatts_cb);
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "GATTS callback register failed: %s", esp_err_to_name(err));
        return err;
    }
    err = esp_ble_gatts_app_register(RADAR_GATTS_APP_ID);
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "GATTS app register failed: %s", esp_err_to_name(err));
        return err;
    }

    /* Wi-Fi + BLE share the 2.4 GHz radio; balance airtime fairly. */
    ESP_ERROR_CHECK_WITHOUT_ABORT(esp_coex_preference_set(ESP_COEX_PREFER_BALANCE));

    if (xTaskCreate(notify_task, "ble_notify", 4096, NULL, 4,
                    &s_notify_task) != pdPASS) {
        return ESP_ERR_NO_MEM;
    }
    ESP_LOGI(TAG, "BLE service started (%s)", RADAR_BLE_DEVICE_NAME);
    return ESP_OK;
}

bool ble_service_is_connected(void)
{
    return s_conn_id != 0xFFFF;
}
