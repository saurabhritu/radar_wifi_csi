#pragma once

#include <stdbool.h>
#include <stdint.h>

#include "esp_err.h"

typedef enum {
    VAKA_TRANSPORT_BLE      = 0, /* BLE only (default)                           */
    VAKA_TRANSPORT_MQTT     = 1, /* MQTT only, BLE OFF (recommended for data)    */
    VAKA_TRANSPORT_BLE_MQTT = 2, /* Both BLE + MQTT (tuning; turn BLE off later) */
} vaka_transport_mode_t;

typedef struct {
    char     host[64];
    uint16_t port;
    char     topic_prefix[32];
} vaka_mqtt_config_t;

/**
 * @brief Load mutually-exclusive transport mode (BLE vs MQTT) from NVS.
 *        Defaults to VAKA_TRANSPORT_BLE when unset.
 */
vaka_transport_mode_t vaka_transport_load_mode(void);

/**
 * @brief Persist transport mode (BLE vs MQTT) to NVS. Caller reboots.
 */
esp_err_t vaka_transport_save_mode(vaka_transport_mode_t mode);

/**
 * @brief Load MQTT broker config from NVS (falls back to empty host / 1883 / "vaka").
 */
void vaka_mqtt_load_config(vaka_mqtt_config_t *out);

/**
 * @brief Persist MQTT broker config to NVS.
 */
esp_err_t vaka_mqtt_save_config(const vaka_mqtt_config_t *cfg);

/**
 * @brief Start the MQTT-only monitoring/control task (used when BLE is OFF).
 *
 * Publishes low-rate QoS 0 JSON telemetry to `<prefix>/telemetry` and
 * subscribes to `<prefix>/cmd` for human ground-truth labels (`truth:<label>`),
 * detector control, role switching, and `transport:ble` fallback.
 */
esp_err_t vaka_mqtt_service_start(void);
