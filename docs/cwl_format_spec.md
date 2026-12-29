# Clockwork Level Format (CWL)

Clockwork's Tom's Obvious, Minimal Language (TOML)-based level format for 1–6 face $N \times N$ cube boards.

## 6-Face Cross Net & Topology

Each face uses 1-indexed `row ∈ [1..N]` downward and `col ∈ [1..N]` rightward:

```text
         +-----+
         |  U  |            F (+Z): row -> -Y, col -> +X
   +-----+-----+-----+-----+  U (+Y): row -> +Z, col -> +X
   |  L  |  F  |  R  |  B  |  R (+X): row -> -Y, col -> -Z
   +-----+-----+-----+-----+  L (-X): row -> -Y, col -> +Z
         |  D  |            B (-Z): row -> -Y, col -> -X
         +-----+            D (-Y): row -> -Z, col -> +X
```

### 0° Edges (directions unchanged)

| Transition        | Source Cell           | Target Cell           | Direction           |
| :---------------- | :-------------------- | :-------------------- | :------------------ |
| `U → F` / `F → U` | `U(N, c)` / `F(1, c)` | `F(1, c)` / `U(N, c)` | `d → d` / `u → u`   |
| `F → D` / `D → F` | `F(N, c)` / `D(1, c)` | `D(1, c)` / `F(N, c)` | `d → d` / `u → u`   |
| `L → F` / `F → L` | `L(r, N)` / `F(r, 1)` | `F(r, 1)` / `L(r, N)` | `r → r` / `l → l`   |
| `F → R` / `R → F` | `F(r, N)` / `R(r, 1)` | `R(r, 1)` / `F(r, N)` | `r → r` / `l → l`   |
| `R → B` / `B → R` | `R(r, N)` / `B(r, 1)` | `B(r, 1)` / `R(r, N)` | `r → r` / `l → l`   |
| `B → L` / `L → B` | `B(r, N)` / `L(r, 1)` | `L(r, 1)` / `B(r, N)` | `r → r` / `l → l`   |

### 90° Edges

| Transition | Source Cell | Target Cell   | Direction | Pushed Pusher Rotation        |
| :--------- | :---------- | :------------ | :-------- | :---------------------------- |
| `U → R`    | `U(r, N)`   | `R(1, N+1-r)` | `r → d`   | Clockwise (CW) 90°: `r→d, d→l, l→u, u→r`          |
| `R → U`    | `R(1, c)`   | `U(N+1-c, N)` | `u → l`   | Counter-Clockwise (CCW) 90°: `u→l, l→d, d→r, r→u` |
| `U → L`    | `U(r, 1)`   | `L(1, r)`     | `l → d`   | CCW 90°: `l→d, d→r, r→u, u→l` |
| `L → U`    | `L(1, c)`   | `U(c, 1)`     | `u → r`   | CW 90°: `u→r, r→d, d→l, l→u`  |
| `D → R`    | `D(r, N)`   | `R(N, r)`     | `r → u`   | CCW 90°: `r→u, u→l, l→d, d→r` |
| `R → D`    | `R(N, c)`   | `D(c, N)`     | `d → l`   | CW 90°: `d→l, l→u, u→r, r→d`  |
| `D → L`    | `D(r, 1)`   | `L(N, N+1-r)` | `l → u`   | CW 90°: `l→u, u→r, r→d, d→l`  |
| `L → D`    | `L(N, c)`   | `D(N+1-c, 1)` | `d → r`   | CCW 90°: `d→r, r→u, u→l, l→d` |

### 180° Edges

| Transition        | Source Cell           | Target Cell                   | Direction         | Pushed Pusher Rotation |
| :---------------- | :-------------------- | :---------------------------- | :---------------- | :--------------------- |
| `U → B` / `B → U` | `U(1, c)` / `B(1, c)` | `B(1, N+1-c)` / `U(1, N+1-c)` | `u → d` / `u → d` | 180°: `u↔d, l↔r`       |
| `D → B` / `B → D` | `D(N, c)` / `B(N, c)` | `B(N, N+1-c)` / `D(N, N+1-c)` | `d → u` / `d → u` | 180°: `u↔d, l↔r`       |

On open 6-face loops (length `4N`), a pusher's own base is always immovable (max pipe length `4N - 1`, or `4N - 2` when pushing one object).

## Syntax

### Symbols

Parsers ignore whitespace, `|`, and `[U]/[L]/[F]/[R]/[B]/[D]` anchor lines.

| Symbol    | Meaning                     |
| :-------- | :-------------------------- |
| `_`       | Empty cell                  |
| `#`       | Wall                        |
| `.`       | Target                      |
| `$` / `*` | Crate / Crate on target     |
| `u d l r` | Pusher (up/down/left/right) |
| `U D L R` | Pusher on target            |

- **Initial extensions**: optional `extended = ["U12:2"]` (`"<face><row><col>:<length>"`, or `"U10,2:2"` for `size ≥ 10`).
- **Move notation**: `<Face><row><col>` for `size ≤ 9`, `<Face><row>,<col>` for `size ≥ 10`.
- **Face modes**: full `net` string or sparse `[faces]` table with `default_face = "wall"` (default) or `"empty"`.
- **Level packs**: TOML array-of-tables `[[levels]]`.

## Examples

### 6-Face (`net`)

```toml
format = "cwl/1"
id = "cw-6face-001"
title = "Six-Sided Echo"
size = 4
par = 18
extended = ["R11:1"]

net = """
            [U]
            _ r * _
            _ _ _ _
            . _ _ _
            # _ _ #
[L]         [F]         [R]         [B]
_ _ # _  |  . $ $ _  |  l _ l _  |  _ _ _ _
_ r _ _  |  _ u _ _  |  _ _ . *  |  _ $ _ _
_ _ . _  |  _ _ _ #  |  # $ _ _  |  _ _ # _
_ _ _ _  |  _ _ _ _  |  _ r _ _  |  _ u _ _
            [D]
            _ _ _ _
            _ $ _ _
            _ . _ _
            # _ _ #
"""

solution = "U12 F22 R11 L22 D22 B42"
```

### Sparse 3-Face (`[faces]`)

```toml
format = "cwl/1"
id = "pm3d-12-001"
title = "Impossible #1"
pack = "12_Impossible"
size = 4
default_face = "wall"

[faces]
U = """
r d * _
r _ _ _
. _ _ _
# _ _ #
"""

F = """
. $ $ _
_ u _ _
_ _ _ #
_ _ _ _
"""

R = """
l _ l _
_ _ . *
# $ _ _
_ r _ _
"""
```
