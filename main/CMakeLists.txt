idf_component_register(
    SRCS
        "main.c"
        "wifi_csi.c"
        "ble_service.c"
        "csi_doppler.c"
        "csi_ml.c"
        "csi_shadow.c"
        "mqtt_service.c"
        "ws_service.c"
    INCLUDE_DIRS
        "."
    REQUIRES
        nvs_flash
        esp_wifi
        esp_netif
        esp_event
        esp_timer
        esp_http_server
        bt
        esp_coex
        log
        esp_driver_gpio
)

# Link the math library for sqrtf() in wifi_csi.c
target_link_libraries(${COMPONENT_LIB} INTERFACE m)
