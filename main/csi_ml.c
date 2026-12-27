/**
 * @file csi_ml.c
 * @brief Lightweight Random Forest C inference engine for shadow classification.
 *
 * Automatically picks up `main/csi_ml_model_generated.h` exported by
 * `analysis/train.py --export-header main/csi_ml_model_generated.h`.
 * Otherwise uses `csi_ml_model_default.h` (flagged model_trained=false).
 */

#include "csi_ml.h"

#include <math.h>
#include <string.h>

#if defined(__has_include)
#if __has_include("csi_ml_model_generated.h")
#include "csi_ml_model_generated.h"
#else
#include "csi_ml_model_default.h"
#endif
#else
#include "csi_ml_model_default.h"
#endif

void csi_ml_predict(const float features[VAKA_ML_NUM_FEATURES],
                    csi_ml_result_t *out)
{
    float sum_probs[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    uint8_t best_cls = 0U;
    float best_prob = -1.0f;

    if (!features || !out) {
        return;
    }
    memset(out, 0, sizeof(*out));
    out->model_trained = (VAKA_ML_MODEL_IS_TRAINED != 0);

    for (uint16_t t = 0U; t < VAKA_ML_NUM_TREES; t++) {
        uint16_t base = s_vaka_ml_tree_offsets[t];
        int32_t rel_idx = 0;
        uint16_t guard = 0U;

        while (guard < 64U) {
            uint32_t abs_idx = (uint32_t)base + (uint32_t)rel_idx;
            const vaka_ml_node_t *node;

            if (abs_idx >= VAKA_ML_TOTAL_NODES) {
                break;
            }
            node = &s_vaka_ml_nodes[abs_idx];
            if (node->feature < 0 || node->feature >= (int8_t)VAKA_ML_NUM_FEATURES) {
                for (uint8_t c = 0U; c < 4U; c++) {
                    sum_probs[c] += node->probs[c];
                }
                break;
            }
            {
                float val = features[node->feature];
                if (!isfinite(val)) {
                    val = 0.0f;
                }
                rel_idx = (val <= node->threshold) ? node->left : node->right;
                if (rel_idx < 0) {
                    for (uint8_t c = 0U; c < 4U; c++) {
                        sum_probs[c] += node->probs[c];
                    }
                    break;
                }
            }
            guard++;
        }
    }

    for (uint8_t c = 0U; c < 4U; c++) {
        float p = sum_probs[c] / (float)VAKA_ML_NUM_TREES;
        out->probs[c] = p;
        if (p > best_prob) {
            best_prob = p;
            best_cls = c;
        }
    }
    out->state_code = best_cls;
    out->confidence = (best_prob >= 0.0f) ? best_prob : 0.0f;
}

const char *csi_ml_model_name(void)
{
    return VAKA_ML_MODEL_NAME;
}

bool csi_ml_is_trained(void)
{
    return (VAKA_ML_MODEL_IS_TRAINED != 0);
}
