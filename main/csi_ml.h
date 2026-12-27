#pragma once

#include <stdbool.h>
#include <stdint.h>

#include "csi_doppler.h"

typedef struct {
    uint8_t state_code;        /* 0=empty, 1=presence, 2=micro_motion, 3=motion */
    float   confidence;        /* top class probability [0..1] */
    float   probs[4];          /* per-class averaged probabilities */
    bool    model_trained;     /* true when csi_ml_model_generated.h is active */
} csi_ml_result_t;

void csi_ml_predict(const float features[VAKA_ML_NUM_FEATURES],
                    csi_ml_result_t *out);

const char *csi_ml_model_name(void);
bool csi_ml_is_trained(void);
