#!/usr/bin/env python3
"""Train a side-by-side ML classifier vs Vaka's FSM and export a C header for ESP32-S3.

Supports:
  - scikit-learn RandomForestClassifier automatically when installed.
  - Built-in zero-dependency pure-Python Gini Decision Forest fallback when sklearn
    is not installed, exporting the exact same compact C struct format for `main/csi_ml.c`.

Evaluates with leave-one-session-out (group-by-session) CV when >= 2 sessions exist
to avoid sliding-window train/test leakage.
"""

from __future__ import annotations

import argparse
import json
import math
import random
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Dict, List, Optional, Sequence, Tuple

from doppler import (
    CODE_TO_STATE,
    FEATURE_NAMES,
    WindowFeatures,
    extract_windows,
    parse_csi_csv,
)

NUM_CLASSES = 4
NUM_FEATURES = len(FEATURE_NAMES)


@dataclass
class TreeNode:
    feature: int      # -1 for leaf
    threshold: float  # split threshold for internal nodes
    left: int         # child index or -1
    right: int        # child index or -1
    probs: List[float]  # class probabilities (length NUM_CLASSES)


def _gini(counts: Sequence[int], total: int) -> float:
    if total <= 0:
        return 0.0
    return 1.0 - sum((c / total) ** 2 for c in counts)


def _fit_pure_tree(
    X: Sequence[Sequence[float]],
    y: Sequence[int],
    indices: Sequence[int],
    depth: int,
    max_depth: int,
    min_samples_leaf: int,
    mtry: int,
    rng: random.Random,
    nodes: List[TreeNode],
) -> int:
    counts = [0] * NUM_CLASSES
    for idx in indices:
        counts[y[idx]] += 1
    total = len(indices)
    probs = [c / total if total else 0.0 for c in counts]

    node_id = len(nodes)
    nodes.append(TreeNode(-1, 0.0, -1, -1, probs))

    if depth >= max_depth or total < 2 * min_samples_leaf or max(counts) == total:
        return node_id

    base_gini = _gini(counts, total)
    best_gain = 1e-7
    best_feat = -1
    best_thr = 0.0
    best_left: List[int] = []
    best_right: List[int] = []

    feat_candidates = rng.sample(range(NUM_FEATURES), k=min(mtry, NUM_FEATURES))
    for feat in feat_candidates:
        pairs = sorted((X[i][feat], y[i], i) for i in indices)
        left_counts = [0] * NUM_CLASSES
        right_counts = counts[:]
        for pos in range(total - 1):
            val, label, _ = pairs[pos]
            left_counts[label] += 1
            right_counts[label] -= 1
            left_n = pos + 1
            right_n = total - left_n
            if left_n < min_samples_leaf or right_n < min_samples_leaf:
                continue
            next_val = pairs[pos + 1][0]
            if next_val <= val + 1e-12:
                continue
            g = (
                (left_n / total) * _gini(left_counts, left_n)
                + (right_n / total) * _gini(right_counts, right_n)
            )
            gain = base_gini - g
            if gain > best_gain:
                best_gain = gain
                best_feat = feat
                best_thr = 0.5 * (val + next_val)
                best_left = [p[2] for p in pairs[:left_n]]
                best_right = [p[2] for p in pairs[left_n:]]

    if best_feat == -1:
        return node_id

    left_id = _fit_pure_tree(
        X, y, best_left, depth + 1, max_depth, min_samples_leaf, mtry, rng, nodes
    )
    right_id = _fit_pure_tree(
        X, y, best_right, depth + 1, max_depth, min_samples_leaf, mtry, rng, nodes
    )
    nodes[node_id] = TreeNode(best_feat, best_thr, left_id, right_id, probs)
    return node_id


def train_pure_forest(
    X: Sequence[Sequence[float]],
    y: Sequence[int],
    n_trees: int = 9,
    max_depth: int = 5,
    min_samples_leaf: int = 3,
    seed: int = 42,
) -> List[List[TreeNode]]:
    rng = random.Random(seed)
    n = len(X)
    mtry = max(2, int(round(math.sqrt(NUM_FEATURES))))
    forest: List[List[TreeNode]] = []
    for _ in range(n_trees):
        sample = [rng.randrange(n) for _ in range(n)]
        nodes: List[TreeNode] = []
        _fit_pure_tree(X, y, sample, 0, max_depth, min_samples_leaf, mtry, rng, nodes)
        forest.append(nodes)
    return forest


def train_sklearn_forest(
    X: Sequence[Sequence[float]],
    y: Sequence[int],
    n_trees: int = 12,
    max_depth: int = 6,
    min_samples_leaf: int = 2,
    seed: int = 42,
) -> Tuple[List[List[TreeNode]], str]:
    try:
        from sklearn.ensemble import RandomForestClassifier  # type: ignore
    except ImportError:
        return (
            train_pure_forest(X, y, n_trees=n_trees, max_depth=max_depth, min_samples_leaf=min_samples_leaf, seed=seed),
            "pure_python_rf",
        )

    clf = RandomForestClassifier(
        n_estimators=n_trees,
        max_depth=max_depth,
        min_samples_leaf=min_samples_leaf,
        random_state=seed,
    )
    clf.fit(X, y)
    classes = list(clf.classes_)

    forest: List[List[TreeNode]] = []
    for est in clf.estimators_:
        t = est.tree_
        nodes: List[TreeNode] = []
        for idx in range(t.node_count):
            raw_counts = t.value[idx][0]
            total = float(sum(raw_counts))
            probs = [0.0] * NUM_CLASSES
            if total > 0.0:
                for cls_pos, cls_code in enumerate(classes):
                    if 0 <= int(cls_code) < NUM_CLASSES:
                        probs[int(cls_code)] = float(raw_counts[cls_pos]) / total
            left = int(t.children_left[idx])
            right = int(t.children_right[idx])
            feat = int(t.feature[idx]) if left != -1 else -1
            thr = float(t.threshold[idx]) if left != -1 else 0.0
            nodes.append(TreeNode(feat, thr, left, right, probs))
        forest.append(nodes)
    return forest, "sklearn_rf"


def predict_forest(forest: Sequence[Sequence[TreeNode]], feat: Sequence[float]) -> Tuple[int, float, List[float]]:
    avg = [0.0] * NUM_CLASSES
    for tree in forest:
        idx = 0
        while tree[idx].feature >= 0:
            node = tree[idx]
            idx = node.left if feat[node.feature] <= node.threshold else node.right
        for c in range(NUM_CLASSES):
            avg[c] += tree[idx].probs[c]
    inv = 1.0 / max(1, len(forest))
    avg = [v * inv for v in avg]
    best = max(range(NUM_CLASSES), key=lambda c: avg[c])
    return best, avg[best], avg


def metrics_report(y_true: Sequence[int], y_pred: Sequence[int]) -> Dict[str, object]:
    cm = [[0] * NUM_CLASSES for _ in range(NUM_CLASSES)]
    correct = 0
    for yt, yp in zip(y_true, y_pred):
        cm[yt][yp] += 1
        if yt == yp:
            correct += 1
    acc = correct / len(y_true) if y_true else 0.0
    per_class = {}
    for c in range(NUM_CLASSES):
        tp = cm[c][c]
        support = sum(cm[c])
        pred_total = sum(cm[r][c] for r in range(NUM_CLASSES))
        prec = tp / pred_total if pred_total else 0.0
        rec = tp / support if support else 0.0
        f1 = (2 * prec * rec / (prec + rec)) if (prec + rec) else 0.0
        per_class[CODE_TO_STATE[c]] = {
            "support": support,
            "precision": round(prec, 3),
            "recall": round(rec, 3),
            "f1": round(f1, 3),
        }
    return {
        "accuracy": round(acc, 4),
        "samples": len(y_true),
        "confusion_matrix": cm,
        "per_class": per_class,
    }


def export_c_header(
    forest: Sequence[Sequence[TreeNode]],
    out_path: Path,
    backend_name: str,
    cv_accuracy: float,
) -> None:
    """Emit a self-contained C header consumed directly by `main/csi_ml.c`."""
    flat_nodes: List[TreeNode] = []
    tree_offsets: List[int] = []
    tree_counts: List[int] = []

    for tree in forest:
        tree_offsets.append(len(flat_nodes))
        tree_counts.append(len(tree))
        flat_nodes.extend(tree)

    lines: List[str] = [
        "/* Auto-generated by analysis/train.py — DO NOT EDIT MANUALLY. */",
        "/* Swap into main/csi_ml_model_active.h to run trained RF on ESP32-S3. */",
        "#pragma once",
        "",
        f'#define VAKA_ML_MODEL_NAME       "{backend_name}"',
        "#define VAKA_ML_MODEL_IS_TRAINED 1",
        f"#define VAKA_ML_MODEL_CV_ACC     {cv_accuracy:.4f}f",
        f"#define VAKA_ML_NUM_TREES        {len(forest)}U",
        f"#define VAKA_ML_TOTAL_NODES      {len(flat_nodes)}U",
        "",
        "typedef struct {",
        "    int8_t  feature;",
        "    int16_t left;",
        "    int16_t right;",
        "    float   threshold;",
        "    float   probs[4];",
        "} vaka_ml_node_t;",
        "",
        "static const uint16_t s_vaka_ml_tree_offsets[VAKA_ML_NUM_TREES] = {",
        "    " + ", ".join(f"{o}U" for o in tree_offsets),
        "};",
        "",
        "static const vaka_ml_node_t s_vaka_ml_nodes[VAKA_ML_TOTAL_NODES] = {",
    ]
    for node in flat_nodes:
        p = ", ".join(f"{v:.5f}f" for v in node.probs)
        lines.append(
            f"    {{ {node.feature}, {node.left}, {node.right}, {node.threshold:.6f}f, {{ {p} }} }},"
        )
    lines.append("};")
    lines.append("")

    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text("\n".join(lines), encoding="utf-8")


def main(argv: Optional[Sequence[str]] = None) -> int:
    parser = argparse.ArgumentParser(
        description="Train ML classifier on Vaka CSI_DATA logs, compare vs FSM, and export C header."
    )
    parser.add_argument("inputs", nargs="+", type=Path, help="One or more CSI_DATA CSV files")
    parser.add_argument("--window", type=float, default=4.0, help="Sliding window duration (s)")
    parser.add_argument("--stride", type=float, default=1.0, help="Sliding window stride (s)")
    parser.add_argument("--trees", type=int, default=11, help="Number of trees in forest")
    parser.add_argument("--max-depth", type=int, default=5, help="Maximum depth per tree")
    parser.add_argument(
        "--export-header",
        type=Path,
        default=None,
        help="Optional output C header (e.g. main/csi_ml_model_generated.h)",
    )
    parser.add_argument("--out-report", type=Path, default=None, help="Optional JSON report path")
    parser.add_argument("--force-pure", action="store_true", help="Force pure-Python RF backend")
    args = parser.parse_args(argv)

    windows: List[WindowFeatures] = []
    for path in args.inputs:
        rows = parse_csi_csv(path)
        if not rows:
            print(f"WARN: skipping {path} (no CSI_DATA rows)", file=sys.stderr)
            continue
        windows.extend(
            extract_windows(rows, session_id=path.stem, window_s=args.window, stride_s=args.stride)
        )

    if len(windows) < 8:
        print(f"ERROR: need at least 8 windows to train, got {len(windows)}", file=sys.stderr)
        return 1

    sessions = sorted({w.session_id for w in windows})
    y_true_all: List[int] = []
    fsm_preds_all: List[int] = []
    ml_preds_all: List[int] = []

    if len(sessions) >= 2:
        cv_mode = "leave_one_session_out"
        for val_session in sessions:
            train_w = [w for w in windows if w.session_id != val_session]
            val_w = [w for w in windows if w.session_id == val_session]
            X_tr = [w.features for w in train_w]
            y_tr = [w.label_code for w in train_w]
            if args.force_pure:
                forest = train_pure_forest(X_tr, y_tr, n_trees=args.trees, max_depth=args.max_depth)
                backend = "pure_python_rf"
            else:
                forest, backend = train_sklearn_forest(
                    X_tr, y_tr, n_trees=args.trees, max_depth=args.max_depth
                )
            for w in val_w:
                pred, _, _ = predict_forest(forest, w.features)
                y_true_all.append(w.label_code)
                fsm_preds_all.append(w.fsm_majority_code)
                ml_preds_all.append(pred)
    else:
        cv_mode = "temporal_70_30_split"
        split = max(4, int(0.7 * len(windows)))
        train_w = windows[:split]
        val_w = windows[split:]
        X_tr = [w.features for w in train_w]
        y_tr = [w.label_code for w in train_w]
        if args.force_pure:
            forest = train_pure_forest(X_tr, y_tr, n_trees=args.trees, max_depth=args.max_depth)
            backend = "pure_python_rf"
        else:
            forest, backend = train_sklearn_forest(
                X_tr, y_tr, n_trees=args.trees, max_depth=args.max_depth
            )
        for w in val_w:
            pred, _, _ = predict_forest(forest, w.features)
            y_true_all.append(w.label_code)
            fsm_preds_all.append(w.fsm_majority_code)
            ml_preds_all.append(pred)

    fsm_rep = metrics_report(y_true_all, fsm_preds_all)
    ml_rep = metrics_report(y_true_all, ml_preds_all)
    report = {
        "cv_mode": cv_mode,
        "backend": backend,
        "sessions": sessions,
        "total_windows": len(windows),
        "fsm_baseline": fsm_rep,
        "ml_shadow": ml_rep,
        "accuracy_delta": round(float(ml_rep["accuracy"]) - float(fsm_rep["accuracy"]), 4),
    }

    if args.export_header:
        X_full = [w.features for w in windows]
        y_full = [w.label_code for w in windows]
        if args.force_pure:
            full_forest = train_pure_forest(X_full, y_full, n_trees=args.trees, max_depth=args.max_depth)
            backend = "pure_python_rf"
        else:
            full_forest, backend = train_sklearn_forest(
                X_full, y_full, n_trees=args.trees, max_depth=args.max_depth
            )
        export_c_header(
            full_forest,
            args.export_header,
            backend_name=backend,
            cv_accuracy=float(ml_rep["accuracy"]),
        )
        print(f"Exported C model ({len(full_forest)} trees, {backend}) -> {args.export_header}")

    if args.out_report:
        args.out_report.parent.mkdir(parents=True, exist_ok=True)
        args.out_report.write_text(json.dumps(report, indent=2), encoding="utf-8")

    print(json.dumps(report, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
