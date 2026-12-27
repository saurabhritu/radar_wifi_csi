#pragma once

#include "esp_err.h"

/**
 * @brief Start the headless WebSocket API backend (`ws://vaka.local/ws`, no HTML)
 *        plus a minimal zero-dependency mDNS responder for `vaka.local`.
 *
 * Waits quietly until Wi-Fi STA acquires an IPv4 address. Streams the same
 * JSON telemetry as MQTT at 2 Hz and accepts identical text commands
 * (`truth:<label>`, `detect:1|0`, `recal`, `raw:1|0`, `role:sta|ap`,
 * `transport:ble|mqtt|both`).
 */
esp_err_t vaka_ws_service_start(void);
