# clockwork-gdextension

Thin godot-rust wrapper exposing the `clockwork` library to Godot as the
`ClockworkBridge` and `ClockworkSession` classes.

## Build

```text
cargo build --release -p clockwork-gdextension
```

The project-level `clockwork.gdextension` manifest points at
`rust/target/release/` for desktop targets. The GDScript wrapper is
`src/core/algorithm_bridge.gd` (`AlgorithmBridge`), which degrades gracefully
when the extension is unavailable.

Cross-platform release builds live in `.github/workflows/cd.yml`. For Web
builds, run Cargo from inside `rust/` (do not pass `--manifest-path`) so
`rust/.cargo/config.toml` is loaded. Linux, Windows, macOS (universal
`aarch64` + `x86_64`), Web, and Android bundle the extension.

## Exposed methods

`ClockworkBridge`:

- `parse_level(text)`, `parse_pack(text)`, `parse_level_from_pack(text, index)`
- `pack_previews(text)`
- `step_topology(face, row, col, dir, size)`
- `transition_delta_cw(from_dir, to_dir)`
- `parse_move(token, size)`, `parse_moves(text, size)`
- `format_move(face, row, col, size)`, `format_moves(moves, size)`
- `compute_stars(par_moves, actual_moves)`, `star_message_key(stars)`
- `dead_cells(size, cells, dest)` computes level-scoped dead cells once per level
- `dead_crates(size, cells, dest, dead_cells)` derives state-scoped dead crates
  from cached `dead_cells`
- `frozen_crates(size, cells, dest)` computes state-scoped frozen crate clusters
- `deadlock_report(size, cells, dest)` returns `{ok, deadlocked, frozen_crates,
  stranded_crates}` combining frozen clusters, dynamic dead cells, target
  matching, and missing-pusher detection
- `active_pushers(size, cells, dest)` computes state-scoped movable pushers
- `solve_from_state(size, cells, dest, options)`
- `crate_waypoints(size, cells, dest, crate_cell, options)`
- `start_solve(size, cells, dest, options)`
- `poll_solve()`
- `stop_solve()`

`ClockworkSession` is a stateful board wrapper used by `BoardState`:
`load_level`, `reset`, `apply_move`, `undo`, `redo`, `can_undo`, `can_redo`,
`moves_count`, `size`, `cells`, `dest`, `get_cell`, `is_dest`, `is_expanded`,
`is_pushable`, `find_owner_pusher`, `is_solved`, `moves_notation`, and
`replay_moves`.

`cells` and `dest` are `PackedByteArray` buffers matching `BoardState`'s
layout. CWL methods take the file contents as text so Godot keeps ownership of
`res://` and `user://` file access. `parse_pack` returns one dictionary per
`[[levels]]` block, preserving per-level parse errors; `pack_previews` returns
`{par, grid}` entries. `BoardState`, `CwlLoader`, and `CubeTopology` keep
GDScript fallbacks when the extension is unavailable.

Search `options` fields are optional integers:

- `algorithm`: `0` BFS (default), `1` A*, `2` IDA*
- `strategy`: `0` optimal (default), `1` quick (A* only)
- `max_nodes`, `max_depth`: non-negative limits

`crate_waypoints` accepts `max_states` and `max_depth` as non-negative limits.
Invalid option types, enum values, or negative limits return
`{"ok": false, "error": "invalid_option: <key>"}`.
