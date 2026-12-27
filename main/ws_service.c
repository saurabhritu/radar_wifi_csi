/**
 * @file ws_service.c
 * @brief Headless WebSocket JSON API (`ws://vaka.local/ws`) + minimal mDNS responder.
 *
 * No webpage/HTML is served. Clients connect to `/ws` using the Vaka mobile
 * app (or any WebSocket client) to receive 2 Hz JSON telemetry and send live
 * commands (`truth:<label>`, `detect:1|0`, `recal`, `raw:1|0`, `role:sta|ap`,
 * `transport:ble|mqtt|both`).
 */

#include "ws_service.h"

#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

#include "esp_http_server.h"
#include "esp_log.h"
#include "esp_system.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "sdkconfig.h"

#include "mqtt_service.h"
#include "wifi_csi.h"
#ifdef CONFIG_VAKA_SHADOW_ENABLE
#include "csi_shadow.h"
#endif

static const char *TAG = "vaka_ws";

#define WS_HOSTNAME      "vaka"
#define WS_PUSH_MS       250U   /* 4 Hz JSON telemetry + amplitude spectrum */
#define WS_MAX_CLIENTS   4U
#define MDNS_ADDR        "224.0.0.251"
#define MDNS_PORT        5353U

static httpd_handle_t s_server = NULL;
static int s_clients[WS_MAX_CLIENTS];
static TaskHandle_t s_ws_task = NULL;
static TaskHandle_t s_mdns_task = NULL;
static bool s_ws_include_amps = true; /* toggleable via amps:0 / amps:1 */

static void init_clients(void)
{
    for (size_t i = 0; i < WS_MAX_CLIENTS; i++) {
        s_clients[i] = -1;
    }
}

static void add_client(int fd)
{
    for (size_t i = 0; i < WS_MAX_CLIENTS; i++) {
        if (s_clients[i] == fd) {
            return;
        }
    }
    for (size_t i = 0; i < WS_MAX_CLIENTS; i++) {
        if (s_clients[i] < 0) {
            s_clients[i] = fd;
            ESP_LOGI(TAG, "WS client connected fd=%d", fd);
            return;
        }
    }
}

static void remove_client(int fd)
{
    for (size_t i = 0; i < WS_MAX_CLIENTS; i++) {
        if (s_clients[i] == fd) {
            s_clients[i] = -1;
        }
    }
}

static void handle_ws_cmd(const char *cmd)
{
    ESP_LOGI(TAG, "WS cmd: %s", cmd);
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
        s_ws_include_amps = true;
    } else if (strcmp(cmd, "amps:0") == 0) {
        s_ws_include_amps = false;
    } else if (strcmp(cmd, "role:ap") == 0) {
        (void)csi_engine_set_wifi_role(CSI_WIFI_ROLE_DEDICATED_AP);
        vTaskDelay(pdMS_TO_TICKS(200));
        esp_restart();
    } else if (strcmp(cmd, "role:sta") == 0) {
        (void)csi_engine_set_wifi_role(CSI_WIFI_ROLE_SENSOR_STA);
        vTaskDelay(pdMS_TO_TICKS(200));
        esp_restart();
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
    }
}

static esp_err_t ws_handler(httpd_req_t *req)
{
    int fd = httpd_req_to_sockfd(req);

    if (req->method == HTTP_GET) {
        add_client(fd);
        return ESP_OK;
    }

    httpd_ws_frame_t frame;
    memset(&frame, 0, sizeof(frame));
    frame.type = HTTPD_WS_TYPE_TEXT;
    esp_err_t ret = httpd_ws_recv_frame(req, &frame, 0);
    if (ret != ESP_OK) {
        remove_client(fd);
        return ret;
    }
    if (frame.type == HTTPD_WS_TYPE_CLOSE) {
        remove_client(fd);
        return ESP_OK;
    }
    if (frame.len > 0U && frame.len < 128U) {
        char buf[128];
        frame.payload = (uint8_t *)buf;
        ret = httpd_ws_recv_frame(req, &frame, frame.len);
        if (ret != ESP_OK) {
            remove_client(fd);
            return ret;
        }
        buf[frame.len] = '\0';
        handle_ws_cmd(buf);
    }
    return ESP_OK;
}

static size_t format_telemetry_json(char *out, size_t out_sz)
{
    csi_status_t st;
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

    csi_engine_get_status(&st);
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
        out, out_sz,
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
    if (n <= 0 || (size_t)n >= out_sz) {
        return 0U;
    }
    size_t pos = (size_t)n;
    uint8_t amp_count = s_ws_include_amps ? st.num_subcarriers : 0U;
    if (amp_count > 64U) {
        amp_count = 64U;
    }
    for (uint8_t i = 0; i < amp_count; i++) {
        int written = snprintf(out + pos, out_sz - pos,
                               i == 0 ? "%.1f" : ",%.1f",
                               (double)st.amplitudes[i]);
        if (written <= 0 || pos + (size_t)written + 3U >= out_sz) {
            break;
        }
        pos += (size_t)written;
    }
    if (pos + 2U < out_sz) {
        out[pos++] = ']';
        out[pos++] = '}';
        out[pos] = '\0';
    }
    return pos;
}

static void ws_push_task(void *arg)
{
    static char payload[1024];
    (void)arg;

    while (1) {
        vTaskDelay(pdMS_TO_TICKS(WS_PUSH_MS));
        if (!s_server) {
            continue;
        }
        bool any_client = false;
        for (size_t i = 0; i < WS_MAX_CLIENTS; i++) {
            if (s_clients[i] >= 0) {
                any_client = true;
                break;
            }
        }
        if (!any_client) {
            continue;
        }

        size_t len = format_telemetry_json(payload, sizeof(payload));
        if (len == 0U) {
            continue;
        }

        httpd_ws_frame_t frame;
        memset(&frame, 0, sizeof(frame));
        frame.type = HTTPD_WS_TYPE_TEXT;
        frame.payload = (uint8_t *)payload;
        frame.len = len;

        for (size_t i = 0; i < WS_MAX_CLIENTS; i++) {
            int fd = s_clients[i];
            if (fd < 0) {
                continue;
            }
            if (httpd_ws_send_frame_async(s_server, fd, &frame) != ESP_OK) {
                remove_client(fd);
            }
        }
    }
}

/* ───────── Minimal zero-dependency mDNS A-record responder for vaka.local ───────── */

static void mdns_task(void *arg)
{
    int sock = -1;
    struct sockaddr_in addr;
    struct ip_mreq mreq;
    uint8_t buf[256];
    static const uint8_t target_qname[] = {
        4, 'v', 'a', 'k', 'a', 5, 'l', 'o', 'c', 'a', 'l', 0
    };

    (void)arg;
    sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (sock < 0) {
        vTaskDelete(NULL);
        return;
    }
    int reuse = 1;
    setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(MDNS_PORT);
    addr.sin_addr.s_addr = htonl(INADDR_ANY);
    if (bind(sock, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        close(sock);
        vTaskDelete(NULL);
        return;
    }
    memset(&mreq, 0, sizeof(mreq));
    mreq.imr_multiaddr.s_addr = inet_addr(MDNS_ADDR);
    mreq.imr_interface.s_addr = htonl(INADDR_ANY);
    (void)setsockopt(sock, IPPROTO_IP, IP_ADD_MEMBERSHIP, &mreq, sizeof(mreq));

    struct sockaddr_in mcast;
    memset(&mcast, 0, sizeof(mcast));
    mcast.sin_family = AF_INET;
    mcast.sin_port = htons(MDNS_PORT);
    mcast.sin_addr.s_addr = inet_addr(MDNS_ADDR);

    while (1) {
        ssize_t n = recvfrom(sock, buf, sizeof(buf), 0, NULL, NULL);
        if (n < 12 + (ssize_t)sizeof(target_qname) + 4) {
            continue;
        }
        /* Match query (QR == 0) containing `vaka.local` A/ANY question */
        if ((buf[2] & 0x80U) != 0U) {
            continue;
        }
        if (memcmp(buf + 12, target_qname, sizeof(target_qname)) != 0) {
            continue;
        }

        csi_status_t st;
        csi_engine_get_status(&st);
        if (!st.wifi_connected) {
            continue;
        }
        struct in_addr ip_addr;
        if (inet_aton(st.remote_addr, &ip_addr) == 0) {
            continue;
        }

        uint8_t rsp[64];
        size_t p = 0;
        memset(rsp, 0, sizeof(rsp));
        rsp[2] = 0x84U; /* QR=1, AA=1 */
        rsp[7] = 0x01U; /* ANCOUNT = 1 */
        p = 12;
        memcpy(rsp + p, target_qname, sizeof(target_qname));
        p += sizeof(target_qname);
        rsp[p++] = 0x00U; rsp[p++] = 0x01U; /* TYPE A */
        rsp[p++] = 0x80U; rsp[p++] = 0x01U; /* CLASS IN + cache-flush */
        rsp[p++] = 0x00U; rsp[p++] = 0x00U;
        rsp[p++] = 0x00U; rsp[p++] = 0x78U; /* TTL = 120 s */
        rsp[p++] = 0x00U; rsp[p++] = 0x04U; /* RDLENGTH = 4 */
        memcpy(rsp + p, &ip_addr.s_addr, 4);
        p += 4;
        (void)sendto(sock, rsp, p, 0, (struct sockaddr *)&mcast, sizeof(mcast));
    }
}

esp_err_t vaka_ws_service_start(void)
{
    if (s_server != NULL) {
        return ESP_OK;
    }
    init_clients();

    httpd_config_t config = HTTPD_DEFAULT_CONFIG();
    config.max_open_sockets = WS_MAX_CLIENTS + 1U;
    config.lru_purge_enable = true;

    esp_err_t err = httpd_start(&s_server, &config);
    if (err != ESP_OK) {
        ESP_LOGW(TAG, "WebSocket server start failed: %s", esp_err_to_name(err));
        return err;
    }

    static const httpd_uri_t ws_uri = {
        .uri = "/ws",
        .method = HTTP_GET,
        .handler = ws_handler,
        .is_websocket = true,
        .handle_ws_control_frames = true,
    };
    err = httpd_register_uri_handler(s_server, &ws_uri);
    if (err != ESP_OK) {
        httpd_stop(s_server);
        s_server = NULL;
        return err;
    }

    (void)xTaskCreate(ws_push_task, "vaka_ws_push", 4096, NULL, 3, &s_ws_task);
    (void)xTaskCreate(mdns_task, "vaka_mdns", 3072, NULL, 2, &s_mdns_task);
    ESP_LOGI(TAG, "Headless WebSocket API ready at ws://%s.local/ws (no webpage)",
             WS_HOSTNAME);
    return ESP_OK;
}
