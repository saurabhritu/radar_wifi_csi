#pragma once

#include <stdbool.h>
#include <stdint.h>
#include "esp_err.h"

/**
 * @file ble_service.h
 * @brief BLE GATT monitoring and control service for the CSI radar.
 *
 * The service is intentionally binary and little-endian so the mobile
 * companion can decode telemetry without JSON overhead. See README.md and
 * mobile/lib/models/radar_schema.dart for the exact wire format.
 */

#define RADAR_BLE_DEVICE_NAME      "CSI-Radar"
#define RADAR_BLE_PROTOCOL_VERSION 2U

/**
 * @brief Initialise the BLE controller/Bluedroid stack and start the GATT
 *        server with advertising.
 *
 * Call after Wi-Fi has been started (csi_engine_init) so that software
 * coexistence can arbitrate the shared 2.4 GHz radio. Safe to call once.
 */
esp_err_t ble_service_start(void);

/**
 * @brief True while a mobile client is connected to the radar GATT service.
 */
bool ble_service_is_connected(void);
