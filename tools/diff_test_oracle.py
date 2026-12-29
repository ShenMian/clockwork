"""Generate random move traces from a reference pm3d_model.py
for differential verification against GDScript BoardState.

Usage:
  python tools/diff_test_oracle.py --oracle-dir <path/to/reference>
"""
from __future__ import annotations

import argparse
import json
import pathlib
import random
import sys

def _load_oracle_module(oracle_dir: pathlib.Path):
    sys.path.insert(0, str(oracle_dir))
    import pm3d_model  # type: ignore[import-not-found]
    return pm3d_model

# Unity face -> Clockwork CubeTopology face
UNITY_TO_CW_FACE = {4: 0, 0: 1, 1: 2}
# Unity dir (10=<, 11=^, 12=>, 13=v) -> Clockwork dir (0=U, 1=R, 2=D, 3=L)
UNITY_TO_CW_DIR = {10: 3, 11: 0, 12: 1, 13: 2}


def convert_cell_value(v: int) -> int:
    if v in (0, 1, 3):
        return v
    if 10 <= v <= 13:
        return 10 + UNITY_TO_CW_DIR[v]
    if 20 <= v <= 23:
        return 20 + UNITY_TO_CW_DIR[v - 10]
    raise ValueError(f"Unexpected value {v}")


def export_cells(cells: bytearray) -> list[int]:
    out = [0] * 96
    for u_face, cw_face in UNITY_TO_CW_FACE.items():
        for row in range(4):
            for col in range(4):
                u_val = cells[u_face * 16 + col * 4 + row]
                out[(cw_face * 4 + row) * 4 + col] = convert_cell_value(u_val)
    return out


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--oracle-dir",
        type=pathlib.Path,
        required=True,
        help="Directory containing pm3d_model.py",
    )
    args = parser.parse_args()
    pm3d_model = _load_oracle_module(args.oracle_dir)

    rng = random.Random(20261229)
    packs = [
        ("01_practice", "practice"),
        ("02_beginner", "beginner"),
        ("03_amateur", "amateur"),
        ("06_skilled", "skilled"),
        ("08_expert", "expert"),
        ("12_impossible", "impossible"),
    ]
    traces = []
    for pack_name, slug in packs:
        # 10 random levels per pack (including level #1)
        indices = [1] + rng.sample(range(2, 901), 9)
        for idx in indices:
            key = f"levels/{slug}/{idx}"
            _, dest, cells = pm3d_model.parse_level(pm3d_model.LEVELS[key])
            steps = []
            for _ in range(80):
                # Collect all pushers on U, F, R
                pushers = []
                for uf in (4, 0, 1):
                    for x in range(4):
                        for y in range(4):
                            v = cells[uf * 16 + x * 4 + y]
                            if 10 <= v <= 13:
                                pushers.append((uf, x, y))
                if not pushers:
                    break
                uf, ux, uy = rng.choice(pushers)
                nc = pm3d_model.apply_move(cells, (uf, ux, uy))
                cw_head = [UNITY_TO_CW_FACE[uf], uy, ux]
                if nc is False:
                    steps.append({"head": cw_head, "ok": False})
                else:
                    cells = nc
                    steps.append({
                        "head": cw_head,
                        "ok": True,
                        "solved": pm3d_model.is_solved(cells, dest),
                        "cells": export_cells(cells),
                    })
            traces.append({"pack": pack_name, "index": idx, "steps": steps})

    out_path = pathlib.Path(__file__).resolve().parent.parent / "tests" / "pm3d_oracle_traces.json"
    out_path.write_text(json.dumps(traces), encoding="utf-8")
    total_steps = sum(len(t["steps"]) for t in traces)
    print(f"Generated {len(traces)} traces ({total_steps} steps) -> {out_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
