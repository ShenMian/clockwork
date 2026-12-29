"""Convert Pushing Machine 3D v1.2 reference levels.json into 12 CWL (cwl/1) pack files.

Usage:
  python tools/convert_pm3d_to_cwl.py --source <path/to/levels.json>
  python tools/convert_pm3d_to_cwl.py --source <path/to/levels.json> --out <dir>
"""
from __future__ import annotations

import argparse
import json
import pathlib
import sys
import tomllib

DEFAULT_SOURCE: pathlib.Path | None = None
DEFAULT_OUT = pathlib.Path(__file__).resolve().parent.parent / "levels" / "pm3d_packs"

DIFFICULTIES: list[tuple[int, str, str]] = [
    (1, "practice", "Practice"),
    (2, "beginner", "Beginner"),
    (3, "amateur", "Amateur"),
    (4, "average", "Average"),
    (5, "experienced", "Experienced"),
    (6, "skilled", "Skilled"),
    (7, "professional", "Professional"),
    (8, "expert", "Expert"),
    (9, "extreme", "Extreme"),
    (10, "ultimate", "Ultimate"),
    (11, "genius", "Genius"),
    (12, "impossible", "Impossible"),
]

# Original cell char -> (normal char, on-dest char)
CELL_TO_CWL: dict[str, tuple[str, str]] = {
    ".": ("_", "."),
    "@": ("#", "#"),
    "T": ("$", "*"),
    "<": ("l", "L"),
    "^": ("u", "U"),
    ">": ("r", "R"),
    "v": ("d", "D"),
}


def parse_original_level(txt: str) -> tuple[int, dict[str, list[list[str]]], dict[str, int]]:
    """Parse one original PM3D TextAsset into (par, faces, stats)."""
    lines = txt.splitlines()
    if len(lines) < 19:
        raise ValueError(f"Unexpected line count: {len(lines)}")
    par = int(lines[0].strip())

    # dest[face][row][col] -> bool
    dest: dict[str, list[list[bool]]] = {
        f: [[False] * 4 for _ in range(4)] for f in ("U", "F", "R")
    }
    dest_count = 0
    for n, line in enumerate(lines[2:10]):
        toks = line.split()
        if n < 4:
            if len(toks) != 4:
                raise ValueError(f"Bad dest row {n}: {line!r}")
            for col, tok in enumerate(toks):
                if tok == "T":
                    dest["U"][n][col] = True
                    dest_count += 1
                elif tok != ".":
                    raise ValueError(f"Unexpected dest token {tok!r} in line {line!r}")
        else:
            r = n - 4
            if len(toks) != 8:
                raise ValueError(f"Bad dest row {n}: {line!r}")
            for col, tok in enumerate(toks):
                if tok == "T":
                    face = "F" if col < 4 else "R"
                    c = col if col < 4 else col - 4
                    dest[face][r][c] = True
                    dest_count += 1
                elif tok != ".":
                    raise ValueError(f"Unexpected dest token {tok!r} in line {line!r}")

    faces: dict[str, list[list[str]]] = {
        f: [[""] * 4 for _ in range(4)] for f in ("U", "F", "R")
    }
    crate_count = 0
    pusher_count = 0
    for n, line in enumerate(lines[11:19]):
        toks = line.split()
        if n < 4:
            if len(toks) != 4:
                raise ValueError(f"Bad cell row {n}: {line!r}")
            for col, tok in enumerate(toks):
                if tok not in CELL_TO_CWL:
                    raise ValueError(f"Unexpected cell token {tok!r}")
                is_dest = dest["U"][n][col]
                if tok == "@" and is_dest:
                    raise ValueError(f"Wall on destination at U({n+1},{col+1})")
                if tok == "T":
                    crate_count += 1
                elif tok in "<^>v":
                    pusher_count += 1
                faces["U"][n][col] = CELL_TO_CWL[tok][1 if is_dest else 0]
        else:
            r = n - 4
            if len(toks) != 8:
                raise ValueError(f"Bad cell row {n}: {line!r}")
            for col, tok in enumerate(toks):
                if tok not in CELL_TO_CWL:
                    raise ValueError(f"Unexpected cell token {tok!r}")
                face = "F" if col < 4 else "R"
                c = col if col < 4 else col - 4
                is_dest = dest[face][r][c]
                if tok == "@" and is_dest:
                    raise ValueError(f"Wall on destination at {face}({r+1},{c+1})")
                if tok == "T":
                    crate_count += 1
                elif tok in "<^>v":
                    pusher_count += 1
                faces[face][r][c] = CELL_TO_CWL[tok][1 if is_dest else 0]

    if dest_count != crate_count:
        raise ValueError(f"dest_count ({dest_count}) != crate_count ({crate_count})")

    return par, faces, {"dest": dest_count, "crate": crate_count, "pusher": pusher_count}


def format_face(grid: list[list[str]]) -> str:
    return "\n".join(" ".join(row) for row in grid)


def build_pack_toml(num: int, slug: str, label: str, data: dict[str, str]) -> tuple[str, int, int]:
    pack_name = f"{num:02d}_{slug}"
    chunks: list[str] = [
        f'# Clockwork Level Pack: {label} (converted from Pushing Machine 3D v1.2)\n',
        f'# Source: reference/levels.json ({pack_name}, 900 levels)\n',
        f'# Format: cwl/1 (TOML [[levels]] stream with [levels.faces] sparse mode)\n',
    ]
    total_levels = 0
    for idx in range(1, 901):
        key = f"levels/{slug}/{idx}"
        if key not in data:
            raise KeyError(f"Missing key {key!r} in levels.json")
        try:
            par, faces, _ = parse_original_level(data[key])
        except Exception as exc:
            raise ValueError(f"{key}: {exc}") from exc

        total_levels += 1
        level_id = f"pm3d-{num:02d}-{idx:03d}"
        chunks.append(
            f'\n[[levels]]\n'
            f'format = "cwl/1"\n'
            f'id = "{level_id}"\n'
            f'title = "{label} #{idx}"\n'
            f'pack = "{pack_name}"\n'
            f'difficulty = "{label}"\n'
            f'size = 4\n'
            f'par = {par}\n'
            f'default_face = "wall"\n'
            f'\n[levels.faces]\n'
            f'U = """\n{format_face(faces["U"])}\n"""\n'
            f'F = """\n{format_face(faces["F"])}\n"""\n'
            f'R = """\n{format_face(faces["R"])}\n"""\n'
        )

    content = "".join(chunks)
    return content, total_levels, len(content.encode("utf-8"))


def verify_roundtrip(content: str, num: int, slug: str, data: dict[str, str]) -> None:
    """Parse generated TOML with stdlib tomllib and verify every cell matches levels.json."""
    parsed = tomllib.loads(content)
    levels = parsed.get("levels", [])
    if len(levels) != 900:
        raise AssertionError(f"{slug}: expected 900 levels, got {len(levels)}")

    for idx, lv in enumerate(levels, start=1):
        key = f"levels/{slug}/{idx}"
        expected_par, expected_faces, _ = parse_original_level(data[key])
        assert lv["format"] == "cwl/1", f"{key}: bad format"
        assert lv["id"] == f"pm3d-{num:02d}-{idx:03d}", f"{key}: bad id"
        assert lv["size"] == 4, f"{key}: bad size"
        assert lv["par"] == expected_par, f"{key}: par mismatch"
        assert lv["default_face"] == "wall", f"{key}: bad default_face"
        for face in ("U", "F", "R"):
            actual_rows = [row.split() for row in lv["faces"][face].strip().splitlines()]
            assert actual_rows == expected_faces[face], f"{key}: face {face} mismatch"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=pathlib.Path, required=True, help="Path to source levels.json")
    parser.add_argument("--out", type=pathlib.Path, default=DEFAULT_OUT)
    parser.add_argument("--no-verify", action="store_true")
    args = parser.parse_args()

    if not args.source.exists():
        print(f"ERROR: source file not found: {args.source}", file=sys.stderr)
        return 1

    data: dict[str, str] = json.loads(args.source.read_text(encoding="utf-8"))
    args.out.mkdir(parents=True, exist_ok=True)

    grand_total = 0
    grand_bytes = 0
    for num, slug, label in DIFFICULTIES:
        content, count, size_bytes = build_pack_toml(num, slug, label, data)
        if not args.no_verify:
            verify_roundtrip(content, num, slug, data)
        out_path = args.out / f"{num:02d}_{slug}.cwl"
        out_path.write_text(content, encoding="utf-8", newline="\n")
        grand_total += count
        grand_bytes += size_bytes
        print(f"OK  {out_path.name:20s}  levels={count}  bytes={size_bytes:,}")

    print(f"DONE  packs={len(DIFFICULTIES)}  total_levels={grand_total}  total_bytes={grand_bytes:,}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
