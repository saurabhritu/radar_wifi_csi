/**
 * @file mqtt_service.c
 * @brief Lightweight zero-dependency MQTT 3.1.1 client over LwIP sockets.
 *
 * Used strictly in mutually-exclusive MQTT mode (BLE is NOT started) so the
 * ESP32-S3 radio stays locked on the Wi-Fi channel with zero BLE TDM switching
 * jitter. Also provides low-overhead human ground-truth annotation over
 * `<prefix>/cmd` (`truth:<label>`).
 */

#include "mqtt_service.h"

#include <errno.h>
#include <netdb.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

#include "esp_log.h"
#include "esp_mac.h"
#include "esp_system.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "nvs.h"
#include "sdkconfig.h"

#include "wifi_csi.h"
#ifdef CONFIG_VAKA_SHADOW_ENABLE
#include "csi_shadow.h"
#endif

static const char *TAG = "vaka_mqtt";

#define MQTT_NVS_NS            "vaka_mqtt"
#define MQTT_PUBLISH_MS        500U   /* 2 Hz QoS 0 JSON telemetry */
#define MQTT_KEEPALIVE_S       30U
#define MQTT_PING_INTERVAL_MS  15000U
#define MQTT_WIFI_FALLBACK_MS  60000U /* auto-revert to BLE if no Wi-Fi */

static TaskHandle_t s_mqtt_task = NULL;
static bool s_mqtt_include_amps = false; /* off by default for clean CSI; toggle via amps:1/0 */

/* ───────── NVS helpers ───────── */

vaka_transport_mode_t vaka_transport_load_mode(void)
{
    nvs_handle_t nvs;
    uint8_t mode = (uint8_t)VAKA_TRANSPORT_BLE;

    if (nvs_open(MQTT_NVS_NS, NVS_READONLY, &nvs) == ESP_OK) {
        (void)nvs_get_u8(nvs, "transport", &mode);
        nvs_close(nvs);
    }
    if (mode > (uint8_t)VAKA_TRANSPORT_BLE_MQTT) {
        mode = (uint8_t)VAKA_TRANSPORT_BLE;
    }
    return (vaka_transport_mode_t)mode;
}

static const char *transport_mode_name(vaka_transport_mode_t mode)
{
    switch (mode) {
    case VAKA_TRANSPORT_MQTT:
        return "mqtt_only";
    case VAKA_TRANSPORT_BLE_MQTT:
        return "ble_and_mqtt";
    case VAKA_TRANSPORT_BLE:
    default:
        return "ble_only";
    }
}

esp_err_t vaka_transport_save_mode(vaka_transport_mode_t mode)
{
    nvs_handle_t nvs;
    esp_err_t err;

    err = nvs_open(MQTT_NVS_NS, NVS_READWRITE, &nvs);
    if (err != ESP_OK) {
        return err;
    }
    err = nvs_set_u8(nvs, "transport", (uint8_t)mode);
    if (err == ESP_OK) {
        err = nvs_commit(nvs);
    }
    nvs_close(nvs);
    ESP_LOGI(TAG, "Saved transport mode: %s", transport_mode_name(mode));
    return err;
}

void vaka_mqtt_load_config(vaka_mqtt_config_t *out)
{
    nvs_handle_t nvs;

    if (!out) {
        return;
    }
    memset(out, 0, sizeof(*out));
    strlcpy(out->host, "test.mosquitto.org", sizeof(out->host));
    out->port = 1883U;
    strlcpy(out->topic_prefix, "vaka", sizeof(out->topic_prefix));

    if (nvs_open(MQTT_NVS_NS, NVS_READONLY, &nvs) == ESP_OK) {
        size_t sz = sizeof(out->host);
        if (nvs_get_str(nvs, "host", out->host, &sz) != ESP_OK ||
            out->host[0] == '\0') {
            strlcpy(out->host, "test.mosquitto.org", sizeof(out->host));
        }
        (void)nvs_get_u16(nvs, "port", &out->port);
        sz = sizeof(out->topic_prefix);
        if (nvs_get_str(nvs, "prefix", out->topic_prefix, &sz) != ESP_OK ||
            out->topic_prefix[0] == '\0') {
            strlcpy(out->topic_prefix, "vaka", sizeof(out->topic_prefix));
        }
        nvs_close(nvs);
    }
    if (out->port == 0U) {
        out->port = 1883U;
    }
}

esp_err_t vaka_mqtt_save_config(const vaka_mqtt_config_t *cfg)
{
    nvs_handle_t nvs;
    esp_err_t err;

    if (!cfg || cfg->host[0] == '\0') {
        return ESP_ERR_INVALID_ARG;
    }
    err = nvs_open(MQTT_NVS_NS, NVS_READWRITE, &nvs);
    if (err != ESP_OK) {
        return err;
    }
    err = nvs_set_str(nvs, "host", cfg->host);
    if (err == ESP_OK) {
        err = nvs_set_u16(nvs, "port", cfg->port == 0U ? 1883U : cfg->port);
    }
    if (err == ESP_OK) {
        err = nvs_set_str(nvs, "prefix",
                          cfg->topic_prefix[0] ? cfg->topic_prefix : "vaka");
    }
    if (err == ESP_OK) {
        err = nvs_commit(nvs);
    }
    nvs_close(nvs);
    return err;
}

/* ───────── Minimal MQTT 3.1.1 wire codec ───────── */

static size_t encode_varlen(uint8_t *dst, size_t value)
{
    size_t i = 0;
    do {
        uint8_t byte = (uint8_t)(value % 128U);
        value /= 128U;
        if (value > 0U) {
            byte |= 0x80U;
        }
        dst[i++] = byte;
    } while (value > 0U && i < 4U);
    return i;
}

static size_t put_mqtt_str(uint8_t *dst, const char *s)
{
    size_t len = strlen(s);
    dst[0] = (uint8_t)((len >> 8) & 0xFFU);
    dst[1] = (uint8_t)(len & 0xFFU);
    memcpy(dst + 2, s, len);
    return len + 2U;
}

static bool send_all(int sock, const uint8_t *buf, size_t len)
{
    size_t sent = 0;
    while (sent < len) {
        ssize_t n = send(sock, buf + sent, len - sent, 0);
        if (n <= 0) {
            return false;
        }
        sent += (size_t)n;
    }
    return true;
}

static int tcp_connect(const char *host, uint16_t port)
{
    struct addrinfo hints;
    struct addrinfo *res = NULL;
    char port_str[8];
    int sock = -1;

    memset(&hints, 0, sizeof(hints));
    hints.ai_family = AF_INET;
    hints.ai_socktype = SOCK_STREAM;
    snprintf(port_str, sizeof(port_str), "%u", (unsigned)port);

    if (getaddrinfo(host, port_str, &hints, &res) != 0 || !res) {
        return -1;
    }
    sock = socket(res->ai_family, res->ai_socktype, res->ai_protocol);
    if (sock >= 0) {
        /* Generous timeout for internet broker TCP handshake & CONNACK */
        struct timeval tv = { .tv_sec = 5, .tv_usec = 0 };
        setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
        setsockopt(sock, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
        if (connect(sock, res->ai_addr, res->ai_addrlen) != 0) {
            close(sock);
            sock = -1;
        }
    }
    freeaddrinfo(res);
    return sock;
}

static bool mqtt_connect(int sock, const char *client_id)
{
    uint8_t pkt[128];
    uint8_t body[112];
    size_t b = 0;
    size_t p = 0;
    uint8_t ack[4];

    b += put_mqtt_str(body + b, "MQTT");
    body[b++] = 0x04U; /* protocol level 3.1.1 */
    body[b++] = 0x02U; /* clean session */
    body[b++] = (uint8_t)((MQTT_KEEPALIVE_S >> 8) & 0xFFU);
    body[b++] = (uint8_t)(MQTT_KEEPALIVE_S & 0xFFU);
    b += put_mqtt_str(body + b, client_id);

    pkt[p++] = 0x10U; /* CONNECT */
    p += encode_varlen(pkt + p, b);
    memcpy(pkt + p, body, b);
    p += b;

    if (!send_all(sock, pkt, p)) {
        return false;
    }
    if (recv(sock, ack, sizeof(ack), 0) != 4) {
        return false;
    }
    return ack[0] == 0x20U && ack[3] == 0x00U;
}

static bool mqtt_subscribe(int sock, const char *topic, uint16_t packet_id)
{
    uint8_t pkt[128];
    uint8_t body[96];
    size_t b = 0;
    size_t p = 0;

    body[b++] = (uint8_t)((packet_id >> 8) & 0xFFU);
    body[b++] = (uint8_t)(packet_id & 0xFFU);
    b += put_mqtt_str(body + b, topic);
    body[b++] = 0x00U; /* QoS 0 */

    pkt[p++] = 0x82U; /* SUBSCRIBE */
    p += encode_varlen(pkt + p, b);
    memcpy(pkt + p, body, b);
    p += b;
    return send_all(sock, pkt, p);
}

static bool mqtt_publish_qos0(int sock, const char *topic, const char *payload)
{
    static uint8_t pkt[1152];
    size_t tlen = strlen(topic);
    size_t plen = strlen(payload);
    size_t rem = 2U + tlen + plen;
    size_t p = 0;

    if (rem + 5U > sizeof(pkt)) {
        return false;
    }
    pkt[p++] = 0x30U; /* PUBLISH QoS 0 */
    p += encode_varlen(pkt + p, rem);
    p += put_mqtt_str(pkt + p, topic);
    memcpy(pkt + p, payload, plen);
    p += plen;
    return send_all(sock, pkt, p);
}

static void handle_cmd_payload(const char *cmd)
{
    ESP_LOGI(TAG, "MQTT cmd: %s", cmd);
    if (strncmp(cmd, "truth:", 6) == 0) {
        csi_engine_set_manual_annotation(cmd + 6);
    } else if (strcmp(cmd, "detect:1") == 0) {
        csi_engine_set_detection_enabled(true);
    } else if (strcmp(cmd, "detect:0") == 0) {
        csi_engine_set_detection_enabled(false);
    } else if (strcmp(cmd, "recal") == 0) {
        csi_engine_recalibrate();
    } else if (strcmp(cmd, "raw:1") == 0) {
        csi_engine_set_raw_logging(true);
    } else if (strcmp(cmd, "raw:0") == 0) {
        csi_engine_set_raw_logging(false);
    } else if (strcmp(cmd, "amps:1") == 0) {
        s_mqtt_include_amps = true;
    } else if (strcmp(cmd, "amps:0") == 0) {
        s_mqtt_include_amps = false;
    } else if (strcmp(cmd, "transport:ble") == 0) {
        (void)vaka_transport_save_mode(VAKA_TRANSPORT_BLE);
        vTaskDelay(pdMS_TO_TICKS(200));
        esp_restart();
    } else if (strcmp(cmd, "transport:mqtt") == 0) {
        (void)vaka_transport_save_mode(VAKA_TRANSPORT_MQTT);
        vTaskDelay(pdMS_TO_TICKS(200));
        esp_restart();
    } else if (strcmp(cmd, "transport:both") == 0) {
        (void)vaka_transport_save_mode(VAKA_TRANSPORT_BLE_MQTT);
        vTaskDelay(pdMS_TO_TICKS(200));
        esp_restart();
    } else if (strcmp(cmd, "role:ap") == 0) {
        (void)csi_engine_set_wifi_role(CSI_WIFI_ROLE_DEDICATED_AP);
        vTaskDelay(pdMS_TO_TICKS(200));
        esp_restart();
    } else if (strcmp(cmd, "role:sta") == 0) {
        (void)csi_engine_set_wifi_role(CSI_WIFI_ROLE_SENSOR_STA);
        vTaskDelay(pdMS_TO_TICKS(200));
        esp_restart();
    }
}

static void drain_incoming(int sock)
{
    uint8_t buf[256];
    ssize_t n = recv(sock, buf, sizeof(buf), 0);
    if (n <= 0) {
        return;
    }

    size_t i = 0;
    while (i < (size_t)n) {
        uint8_t type = (uint8_t)(buf[i] & 0xF0U);
        size_t mult = 1;
        size_t rem = 0;
        uint8_t digit;

        i++;
        do {
            if (i >= (size_t)n) {
                return;
            }
            digit = buf[i++];
            rem += (size_t)(digit & 0x7FU) * mult;
            mult *= 128U;
        } while ((digit & 0x80U) != 0U && mult <= (128U * 128U * 128U));

        if (i + rem > (size_t)n) {
            return;
        }
        if (type == 0x30U && rem >= 2U) { /* PUBLISH */
            uint16_t tlen = (uint16_t)(((uint16_t)buf[i] << 8) | buf[i + 1U]);
            size_t header = 2U + tlen;
            if ((buf[i - 2U] & 0x06U) != 0U) {
                header += 2U; /* skip QoS packet id if present */
            }
            if (header <= rem) {
                char msg[96];
                size_t mlen = rem - header;
                if (mlen >= sizeof(msg)) {
                    mlen = sizeof(msg) - 1U;
                }
                memcpy(msg, buf + i + header, mlen);
                msg[mlen] = '\0';
                while (mlen > 0U &&
                       (msg[mlen - 1U] == '\n' || msg[mlen - 1U] == '\r' ||
                        msg[mlen - 1U] == ' ')) {
                    msg[--mlen] = '\0';
                }
                handle_cmd_payload(msg);
            }
        }
        i += rem;
    }
}

static void mqtt_task(void *arg)
{
    vaka_mqtt_config_t cfg;
    char telem_topic[48];
    char cmd_topic[48];
    static char payload[1024];
    uint32_t wifi_wait_ms = 0;
    uint32_t ping_acc_ms = 0;
    int sock = -1;

    (void)arg;
    vaka_mqtt_load_config(&cfg);
    snprintf(telem_topic, sizeof(telem_topic), "%s/telemetry", cfg.topic_prefix);
    snprintf(cmd_topic, sizeof(cmd_topic), "%s/cmd", cfg.topic_prefix);

    vaka_transport_mode_t mode = vaka_transport_load_mode();
    if (cfg.host[0] == '\0') {
        ESP_LOGW(TAG, "No MQTT broker configured; reverting to BLE mode.");
        (void)vaka_transport_save_mode(VAKA_TRANSPORT_BLE);
        vTaskDelay(pdMS_TO_TICKS(300));
        esp_restart();
    }

    if (mode == VAKA_TRANSPORT_BLE_MQTT) {
        ESP_LOGW(TAG, "BLE + MQTT simultaneous mode active (for tuning/config). "
                      "Recommended: switch to MQTT-only (BLE OFF) during data collection.");
    } else {
        ESP_LOGI(TAG, "MQTT-only mode active (BLE disabled for clean CSI). Broker=%s:%u prefix=%s",
                 cfg.host, (unsigned)cfg.port, cfg.topic_prefix);
    }

    while (1) {
        csi_status_t st;
        csi_engine_get_status(&st);

        if (!st.wifi_connected) {
            if (sock >= 0) {
                close(sock);
                sock = -1;
            }
            if (mode == VAKA_TRANSPORT_MQTT) {
                wifi_wait_ms += 1000U;
                if (wifi_wait_ms >= MQTT_WIFI_FALLBACK_MS) {
                    ESP_LOGW(TAG, "Wi-Fi unavailable for 60s in MQTT-only mode; reverting to BLE.");
                    (void)vaka_transport_save_mode(VAKA_TRANSPORT_BLE);
                    vTaskDelay(pdMS_TO_TICKS(300));
                    esp_restart();
                }
            }
            vTaskDelay(pdMS_TO_TICKS(1000));
            continue;
        }
        wifi_wait_ms = 0;

        if (sock < 0) {
            sock = tcp_connect(cfg.host, cfg.port);
            if (sock < 0) {
                vTaskDelay(pdMS_TO_TICKS(2000));
                continue;
            }
            char client_id[32];
            uint8_t mac[6] = { 0 };
            (void)esp_efuse_mac_get_default(mac);
            snprintf(client_id, sizeof(client_id), "vaka-%02x%02x%02x",
                     mac[3], mac[4], mac[5]);

            if (!mqtt_connect(sock, client_id) ||
                !mqtt_subscribe(sock, cmd_topic, 1U)) {
                ESP_LOGW(TAG, "MQTT handshake failed with %s:%u (cid=%s)",
                         cfg.host, (unsigned)cfg.port, client_id);
                close(sock);
                sock = -1;
                vTaskDelay(pdMS_TO_TICKS(2000));
                continue;
            }
            /* Drop recv timeout for non-blocking command polling in the loop */
            {
                struct timeval poll_tv = { .tv_sec = 0, .tv_usec = 80000 };
                setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &poll_tv, sizeof(poll_tv));
            }
            ping_acc_ms = 0;
            ESP_LOGI(TAG, "Connected to MQTT broker %s:%u (cid=%s); subscribed %s",
                     cfg.host, (unsigned)cfg.port, client_id, cmd_topic);
        }

        drain_incoming(sock);

        const char *ml_str = "empty";
        float ml_conf = 0.0f;
        float bpm = 0.0f;
        float d_breath = 0.0f;
        float d_micro = 0.0f;
        float d_macro = 0.0f;
        float ph_var = 0.0f;
        bool sh_ready = false;
        bool breath_ready = false;
        bool trained = false;
        bool agree = false;
        uint32_t inf_cnt = 0;
#ifdef CONFIG_VAKA_SHADOW_ENABLE
        csi_shadow_status_t sh;
        csi_shadow_get_status(&sh);
        sh_ready = (sh.flags & VAKA_SHADOW_FLAG_READY) != 0U;
        breath_ready = (sh.flags & VAKA_SHADOW_FLAG_BREATH_READY) != 0U;
        trained = (sh.flags & VAKA_SHADOW_FLAG_TRAINED) != 0U;
        agree = (sh.flags & VAKA_SHADOW_FLAG_AGREE) != 0U;
        if (sh_ready) {
            ml_str = csi_presence_state_to_string((csi_presence_state_t)sh.ml_state);
            ml_conf = sh.ml_confidence;
            bpm = sh.breathing_bpm;
            d_breath = sh.doppler_breath_power;
            d_micro = sh.doppler_micro_power;
            d_macro = sh.doppler_macro_power;
            ph_var = sh.phase_var;
            inf_cnt = sh.inference_count;
        }
#endif

        int n = snprintf(
            payload, sizeof(payload),
            "{\"ts_us\":%llu,\"truth\":\"%s\",\"fsm\":\"%s\",\"ml\":\"%s\","
            "\"sh_ready\":%s,\"breath_ready\":%s,\"trained\":%s,\"agree\":%s,"
            "\"ml_conf\":%.3f,\"inf_cnt\":%lu,"
            "\"motion\":%.3f,\"micro\":%.3f,\"occ\":%.3f,\"stab\":%.3f,"
            "\"bpm\":%.1f,\"d_breath\":%.6f,\"d_micro\":%.6f,\"d_macro\":%.6f,"
            "\"ph_var\":%.4f,\"rate_hz\":%.2f,\"rssi\":%.1f,"
            "\"baseline\":%s,\"cal_pct\":%u,\"detect\":%s,"
            "\"valid_sc\":%u,\"num_sc\":%u,\"role\":\"%s\",\"ip\":\"%s\",\"amps\":[",
            (unsigned long long)st.last_timestamp_us,
            st.manual_annotation,
            csi_presence_state_to_string(st.presence_state),
            ml_str,
            sh_ready ? "true" : "false",
            breath_ready ? "true" : "false",
            trained ? "true" : "false",
            agree ? "true" : "false",
            (double)ml_conf,
            (unsigned long)inf_cnt,
            (double)st.motion_score,
            (double)st.micro_motion_score,
            (double)st.occupancy_score,
            (double)st.stability_score,
            (double)bpm,
            (double)d_breath,
            (double)d_micro,
            (double)d_macro,
            (double)ph_var,
            (double)st.packet_rate_hz,
            (double)st.rssi_avg,
            st.baseline_ready ? "true" : "false",
            (unsigned)st.calibration_percent,
            st.detection_enabled ? "true" : "false",
            (unsigned)st.valid_subcarriers,
            (unsigned)st.num_subcarriers,
            csi_wifi_role_to_string(st.wifi_role),
            st.remote_addr);
        if (n > 0 && (size_t)n < sizeof(payload)) {
            size_t pos = (size_t)n;
            uint8_t amp_count = s_mqtt_include_amps ? st.num_subcarriers : 0U;
            if (amp_count > 64U) {
                amp_count = 64U;
            }
            for (uint8_t i = 0; i < amp_count; i++) {
                int w = snprintf(payload + pos, sizeof(payload) - pos,
                                 i == 0 ? "%.1f" : ",%.1f",
                                 (double)st.amplitudes[i]);
                if (w <= 0 || pos + (size_t)w + 3U >= sizeof(payload)) {
                    break;
                }
                pos += (size_t)w;
            }
            if (pos + 2U < sizeof(payload)) {
                payload[pos++] = ']';
                payload[pos++] = '}';
                payload[pos] = '\0';
            }
        }

        if (!mqtt_publish_qos0(sock, telem_topic, payload)) {
            close(sock);
            sock = -1;
            continue;
        }

        ping_acc_ms += MQTT_PUBLISH_MS;
        if (ping_acc_ms >= MQTT_PING_INTERVAL_MS) {
            static const uint8_t pingreq[2] = { 0xC0U, 0x00U };
            if (!send_all(sock, pingreq, sizeof(pingreq))) {
                close(sock);
                sock = -1;
                continue;
            }
            ping_acc_ms = 0;
        }

        vTaskDelay(pdMS_TO_TICKS(MQTT_PUBLISH_MS));
    }
}

esp_err_t vaka_mqtt_service_start(void)
{
    if (s_mqtt_task != NULL) {
        return ESP_OK;
    }
    if (xTaskCreate(mqtt_task, "vaka_mqtt", 6144, NULL, 3, &s_mqtt_task) != pdPASS) {
        return ESP_ERR_NO_MEM;
    }
    return ESP_OK;
}
