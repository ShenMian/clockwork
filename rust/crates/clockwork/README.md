# clockwork

A Rust library providing algorithms and data structures for Clockwork cube
puzzles.

## Features

- **Topology**: 6-face `N x N` cube net transitions and precomputed tables.
- **Board rules**: deterministic board state matching the game's GDScript rules,
  including pipe expansion/contraction, single-object pushes, cross-face
  rotations, previews, failure reasons, and replay verification.
- **CWL**: parser and writer for single levels, `net` layouts, sparse `[faces]`,
  initial `extended` pipes, `[[levels]]` packs, lenient per-level pack parsing,
  targeted pack extraction, and lightweight pack previews from files or text.
- **Session**: stateful play with move history, unlimited undo/redo,
  redo-branch truncation, reset, and algebraic replay.
- **Notation**: CWL algebraic move parsing and formatting.
- **Analysis**: pusher previews, active pushers, pushable crates, conservative
  dead cells, dead crates, frozen crate clusters, target-aware deadlock reports
  with frozen blockers, optimistic pusher reachability iterated with frozen
  crates as permanent obstacles, push-direction constraints, and destination
  matching, solution hints, and per-crate point-push waypoint analysis split
  into restorable and pusher-mutating classes, with each waypoint exposing its
  full crate trajectory destinations.
- **Solver**: BFS, A*, and IDA* with optimal and quick strategies, dead-cell,
  frozen-cluster, stranded-crate, and slack-aware deadlock pruning, an
  admissible crate-to-target slide-distance matching heuristic with frozen
  crate filtering, observer callbacks, statistics, node/depth limits, and
  cooperative cancellation.

The crate has no Godot dependency; the separate `clockwork-gdextension` crate
exposes these APIs to the game. Deadlock detection methods and their
soundness assumptions are documented in
[`docs/deadlock_detection.md`](../../../docs/deadlock_detection.md).

## Example

```rust
use clockwork::prelude::*;

let level = parse_level(
    r#"
format = "cwl/1"
id = "demo"
size = 4
par = 1
default_face = "wall"
[faces]
F = """
r $ _ .
_ _ _ _
_ _ _ _
_ _ _ _
"""
"#,
)
.unwrap();

let solver = Solver::new(&level).unwrap();
let result = solver.search(&SearchOptions::default()).unwrap();
assert_eq!(result.solution.moves.len(), 1);

let report = verify_solution(&level, &result.solution).unwrap();
assert_eq!(report.moves_applied, 1);
```

## Development

```text
cargo test --workspace --all-features --lib --tests
cargo test --workspace --all-features --doc
cargo clippy --workspace --all-targets --all-features -- -D warnings
cargo bench
```

The ignored test `solve_all_builtin_levels_optimally` verifies all 10,800
built-in levels with an optimal BFS search:

```text
cargo test --release --test solver solve_all_builtin_levels_optimally -- --ignored
```
