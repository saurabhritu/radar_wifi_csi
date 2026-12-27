/* Default untrained heuristic tree bundle for Phase 2 shadow comparison.
 *
 * Replace by exporting a trained model from your own CSI_DATA captures:
 *   python3 analysis/train.py session1.csv session2.csv \
 *       --export-header main/csi_ml_model_generated.h
 *
 * `main/csi_ml.c` automatically prefers `csi_ml_model_generated.h` when
 * present and sets BLE 0007 flag `model_trained = 1`.
 */
#pragma once

#include <stdint.h>

#define VAKA_ML_MODEL_NAME       "default_heuristic"
#define VAKA_ML_MODEL_IS_TRAINED 0
#define VAKA_ML_MODEL_CV_ACC     0.0000f
#define VAKA_ML_NUM_TREES        2U
#define VAKA_ML_TOTAL_NODES      12U

typedef struct {
    int8_t  feature;
    int16_t left;
    int16_t right;
    float   threshold;
    float   probs[4];
} vaka_ml_node_t;

/* Tree 0: Doppler + score split (motion_score=1, micro_score=2, occupancy_score=0) */
/* Tree 1: Phase/Doppler band split (doppler_macro=9, doppler_micro=8, breath_ratio=10) */
static const uint16_t s_vaka_ml_tree_offsets[VAKA_ML_NUM_TREES] = {
    0U, 7U
};

static const vaka_ml_node_t s_vaka_ml_nodes[VAKA_ML_TOTAL_NODES] = {
    /* Tree 0 (offsets 0..6) */
    {  1,  1,  2, 1.05f, { 0.30f, 0.25f, 0.25f, 0.20f } }, /* 0: motion_score <= 1.05 */
    {  2,  3,  4, 1.11f, { 0.45f, 0.35f, 0.15f, 0.05f } }, /* 1: micro_score <= 1.11 */
    { -1, -1, -1, 0.00f, { 0.05f, 0.08f, 0.17f, 0.70f } }, /* 2: leaf motion */
    {  0,  5,  6, 0.99f, { 0.55f, 0.35f, 0.07f, 0.03f } }, /* 3: occupancy_score <= 0.99 */
    { -1, -1, -1, 0.00f, { 0.08f, 0.17f, 0.65f, 0.10f } }, /* 4: leaf micro_motion */
    { -1, -1, -1, 0.00f, { 0.75f, 0.15f, 0.07f, 0.03f } }, /* 5: leaf empty */
    { -1, -1, -1, 0.00f, { 0.12f, 0.68f, 0.15f, 0.05f } }, /* 6: leaf presence */

    /* Tree 1 (offsets 7..11) */
    {  9,  1,  2, 0.0012f, { 0.30f, 0.25f, 0.25f, 0.20f } }, /* 0: doppler_macro_power <= 0.0012 */
    {  8,  3,  4, 0.0006f, { 0.45f, 0.30f, 0.20f, 0.05f } }, /* 1: doppler_micro_power <= 0.0006 */
    { -1, -1, -1, 0.000f, { 0.06f, 0.09f, 0.20f, 0.65f } }, /* 2: leaf motion */
    { -1, -1, -1, 0.000f, { 0.58f, 0.28f, 0.10f, 0.04f } }, /* 3: leaf empty/still lean */
    { -1, -1, -1, 0.000f, { 0.10f, 0.18f, 0.60f, 0.12f } }, /* 4: leaf micro_motion */
};
