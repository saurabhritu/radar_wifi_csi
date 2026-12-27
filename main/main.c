/**
 * @file main.c
 * @brief Vaka Wi-Fi CSI human-activity radar — application entry point.
 *
 * Studies how the Wi-Fi channel state information (CSI) ecosystem responds
 * to an empty room, static human presence, micro-motion (typing, hand
 * gestures, breathing-level changes) and macro-motion (walking).
 *
 * Configure Wi-Fi credentials below before flashing, then start the BLE
 * GATT service. Connect with the Vaka mobile app for live telemetry,
 * threshold tuning and the five-stage guided setup.
 */

#include "esp_idf_version.h"
#include "esp_log.h"
#include "ble_service.h"
#include "mqtt_service.h"
#include "ws_service.h"
#include "nvs_flash.h"
#include "sdkconfig.h"
#include "wifi_csi.h"
#include <stdbool.h>
#include <stdio.h>

static const char *TAG = "main";

/* ╔══════════════════════════════════════════════════════╗
   ║  ▶  PICK A ROLE AND SET ITS WIFI CREDENTIALS HERE   ║
   ╚══════════════════════════════════════════════════════╝

   Flash one ESP32 as `CSI_WIFI_ROLE_SENSOR_STA`.
   Flash the other ESP32 as `CSI_WIFI_ROLE_DEDICATED_AP`.
*/
#define DEVICE_ROLE CSI_WIFI_ROLE_SENSOR_STA
#define WIFI_SSID "CSI-LAB"
#define WIFI_PASSWORD "csi-lab-123"
#define WIFI_AP_CHANNEL 6
#define AP_BROADCAST_INTERVAL_MS 20

/* ── Human-activity radar tuning ─────────────────────── */
#define MOTION_THRESHOLD 1.05f    /* macro-motion score threshold         */
#define MOTION_CONFIRM_FRAMES 8   /* consecutive hits before motion state */
#define MICRO_CONFIRM_FRAMES 12   /* consecutive hits before micro state  */
#define CLEAR_CONFIRM_FRAMES 96   /* consecutive quiet frames before clear */
#define RAW_LOGGING_ENABLED false /* CSI_DATA serial stream (research)    */

void app_main(void) {
  ESP_LOGI(TAG, "=== Wi-Fi CSI Presence Radar ===");
  ESP_LOGI(TAG, "ESP-IDF version: %s", esp_get_idf_version());
  ESP_LOGI(TAG, "Configured role: %s", csi_wifi_role_to_string(DEVICE_ROLE));

  /* ── 1. Init NVS (required by Wi-Fi and Bluetooth) ── */
  esp_err_t ret = nvs_flash_init();
  if (ret == ESP_ERR_NVS_NO_FREE_PAGES ||
      ret == ESP_ERR_NVS_NEW_VERSION_FOUND) {
    ESP_LOGW(TAG, "NVS needs erase — erasing…");
    ESP_ERROR_CHECK(nvs_flash_erase());
    ESP_ERROR_CHECK(nvs_flash_init());
  }

  /* ── 2. Start CSI engine (Wi-Fi STA/AP + CSI capture) ── */
  const csi_config_t csi_cfg = {
      .ssid = WIFI_SSID,
      .password = WIFI_PASSWORD,
      .motion_threshold = MOTION_THRESHOLD,
      .motion_confirm_frames = MOTION_CONFIRM_FRAMES,
      .micro_confirm_frames = MICRO_CONFIRM_FRAMES,
      .clear_confirm_frames = CLEAR_CONFIRM_FRAMES,
      .raw_logging_enabled = RAW_LOGGING_ENABLED,
      .wifi_role = DEVICE_ROLE,
      .ap_channel = WIFI_AP_CHANNEL,
      .ap_broadcast_interval_ms = AP_BROADCAST_INTERVAL_MS,
  };
  ESP_ERROR_CHECK(csi_engine_init(&csi_cfg));

  /* ── 3. Start BLE, MQTT-only (recommended for data), or both ── */
  {
    const vaka_transport_mode_t mode = vaka_transport_load_mode();
    if (mode == VAKA_TRANSPORT_MQTT) {
      ESP_LOGI(TAG, "Transport mode: MQTT-only (BLE disabled for clean CSI).");
      ESP_ERROR_CHECK(vaka_mqtt_service_start());
    } else if (mode == VAKA_TRANSPORT_BLE_MQTT) {
      ESP_LOGW(TAG, "Transport mode: BLE + MQTT simultaneous (tuning/config). "
                    "Turn BLE off (MQTT-only) when collecting CSI datasets.");
      ESP_ERROR_CHECK(ble_service_start());
      ESP_ERROR_CHECK(vaka_mqtt_service_start());
    } else {
      ESP_LOGI(TAG, "Transport mode: BLE (%s).", RADAR_BLE_DEVICE_NAME);
      ESP_ERROR_CHECK(ble_service_start());
    }
  }

#ifdef CONFIG_VAKA_WS_ENABLE
  /* Headless WebSocket API (ws://vaka.local/ws, no webpage) */
  if (vaka_ws_service_start() != ESP_OK) {
    ESP_LOGW(TAG, "WebSocket API failed to start; BLE/MQTT unaffected.");
  }
#endif
}
