# Assets

## 3D Models (`assets/models/*.glb`)

Uniform `1.0 m` voxel grid, Godot Y-Up (`Blender (X, +Y, +Z) → Godot (X, +Z, -Y)`).

| File                       | Key Dimensions / Orientation                                      | Material Slots (Order)                                                                                         |
| :------------------------- | :---------------------------------------------------------------- | :------------------------------------------------------------------------------------------------------------- |
| `core_cell.glb`            | `1.0³ m`, centered                                                | `Mat_Core_Body`, `Mat_Core_Recess`, `Mat_Core_Brass`                                                           |
| `crate.glb`                | `0.92³ m`, centered                                               | `Mat_Wood_Frame`, `Mat_Wood_Plank`, `Mat_Wood_Plank_Alt`, `Mat_Dark_Iron`, `Mat_Core_Brass`                    |
| `obstacle_block.glb`       | `0.96³ m`, centered                                               | `Mat_Stone_Body`, `Mat_Stone_Inset`, `Mat_Dark_Iron`, `Mat_Steel_Dark`                                         |
| `target_zone.glb`          | Outer `1.008 m`, inner clearance `0.924 m`                        | `Mat_Hazard_Yellow`, `Mat_Hazard_Black`, `Mat_Dark_Iron`, `Mat_Glow_Amber`                                     |
| `piston_base.glb`          | Base body centered, face `y=-0.5` (`-Y`), nozzle front `z=-0.522` | `Mat_Steel_Brushed`, `Mat_Steel_Dark`, `Mat_Steel_Chrome`, `Mat_Dark_Iron`, `Mat_Core_Brass`, `Mat_Glow_Amber` |
| `piston_pipe_straight.glb` | Along `Z` `[-0.5, +0.5]`, radius `0.175 m`                        | `Mat_Steel_Brushed`, `Mat_Steel_Chrome`                                                                        |
| `piston_pipe_elbow.glb`    | `R=0.50 m` 1/4 torus connecting `+Z` and `-Y`                     | `Mat_Steel_Brushed`, `Mat_Steel_Chrome`                                                                        |
| `piston_head.glb`          | `z` `[-0.066, +0.15]`, radius `0.293 m`                           | `Mat_Steel_Brushed`, `Mat_Steel_Dark`, `Mat_Steel_Chrome`, `Mat_Core_Brass`, `Mat_Rubber_Bumper`               |

## Materials & Textures

All 16 shared Physically Based Rendering (PBR) materials live in `assets/materials/mat_*.tres` and reference seamless Portable Network Graphics (PNG) files in `assets/textures/*.png` (source `1024×1024`, imported with `process/size_limit=512`).

- **Blender export**: Origin at `(0,0,0)`, binary glTF (GLB), `use_selection=True`, `export_yup=True`, `export_materials="PLACEHOLDER"`, `export_apply=True`, external textures.
- **Godot `.glb.import`**: `gltf/embedded_image_handling=0`, binding each slot under `_subresources.materials` to `res://assets/materials/mat_*.tres`.

## Audio

- **Source**: OpenAI Text-to-Audio model (released 2026-12-23; official model name not yet announced).
- **Format**: `.wav` masters are `48 kHz / 16-bit Pulse-Code Modulation (PCM)` (mono sound effects (SFX), stereo chimes/fanfares); runtime uses `.ogg` (`libvorbis -q:a 5`). Exclude `*.wav` from release exports if desired.

```powershell
Get-ChildItem 'assets/audio/sfx' -Filter '*.wav' | ForEach-Object {
    ffmpeg -y -hide_banner -loglevel error -i $_.FullName -c:a libvorbis -q:a 5 ([IO.Path]::ChangeExtension($_.FullName, '.ogg'))
}
```

| File                 | Duration / Ch | Trigger                   | Prompt                                                                                                                                    |
| :------------------- | :-----------: | :------------------------ | :---------------------------------------------------------------------------------------------------------------------------------------- |
| `sfx_piston_extend`  | `0.24s` / 1ch | Pusher extend             | Crisp brass latch click followed by smooth brushed-steel pneumatic piston slide out, tactile clockwork mechanism, clean                   |
| `sfx_piston_retract` | `0.22s` / 1ch | Pusher retract            | Smooth metallic piston retracting inward, slightly lower pitch than extend, ending with a soft crisp mechanical seat click                |
| `sfx_piston_blocked` | `0.13s` / 1ch | Pusher blocked            | Short muted mechanical thud, metal pin hitting a rubber bumper, subtle blocked gear clunk, soft low-mid frequency                         |
| `sfx_crate_slide`    | `0.22s` / 1ch | Crate slide               | Solid wooden crate sliding across smooth carved stone surface, warm woody friction resonance, clean short glide                           |
| `sfx_pusher_slide`   | `0.22s` / 1ch | Pushed piston slide       | Compact brushed-steel and brass clockwork piston body sliding smoothly across carved stone surface, subtle metallic glide, clean short    |
| `sfx_edge_flip`      | `0.18s` / 1ch | Cross-edge 90° flip/pipe  | Crisp clockwork hinge gear fold and subtle wooden-stone settle click, 90-degree mechanical flip accent                                    |
| `sfx_impact_stop`    | `0.13s` / 1ch | Crate stop / wall hit     | Tight solid impact of wooden crate stopping against heavy stone block with rubber damper, crisp low-end thump                             |
| `sfx_pusher_stop`    | `0.13s` / 1ch | Pushed piston stop        | Tight solid metallic clunk of heavy brushed-steel clockwork block settling to a stop with rubber damper, crisp low-mid mechanical thud    |
| `sfx_piston_exhaust` | `0.18s` / 1ch | Piston exhaust puff VFX   | Short soft pneumatic air vent puff from a miniature brass valve, crisp gentle steam release hiss with quick smooth decay, delicate        |
| `sfx_deadlock_warn`  | `0.50s` / 1ch | Deadlock detected         | Short muted two-beat mechanical warning pulse, low brass valve hoot with a subtle sliding ratchet edge, firm hazard alert for a stuck puzzle crate, serious but not harsh |
| `sfx_target_lock`    | `0.47s` / 1ch | Crate enters target       | Soft mechanical lock click layered with a warm crystalline brass bell / music-box chime single note, satisfying positive feedback         |
| `sfx_target_leave`   | `0.19s` / 1ch | Crate leaves target       | Subtle mechanical release click with a very soft muted downward harmonic tone, unobtrusive                                                |
| `sfx_waypoint_select` | `0.20s` / 1ch | Select crate / show waypoint markers | Clean glassy holographic scan ping, soft rising two-note blip with a tiny clockwork tick, waypoint markers revealing on the puzzle surface, delicate and crisp |
| `sfx_undo`           | `0.16s` / 1ch | Undo                      | Crisp pocket-watch ratchet rewinding 2-3 tiny ticks backward, subtle downward pitch contour, clean clockwork                              |
| `sfx_redo`           | `0.16s` / 1ch | Redo                      | Crisp pocket-watch ratchet stepping forward 2 ticks, subtle upward pitch contour, light and precise                                       |
| `sfx_reset`          | `0.40s` / 1ch | Reset level               | Smooth rapid clockwork spring rewind burst ending in a clean metallic reset click, tidy and refreshing                                    |
| `sfx_editor_place`   | `0.09s` / 1ch | Editor place cell         | Crisp small mechanical grid snap, soft stone-and-wood block seating click with a tiny brass tick, tactile level-editor placement cue, clean and short |
| `sfx_editor_erase`   | `0.08s` / 1ch | Editor erase cell         | Soft muted suction pop with a light airy tick, gentle level-editor erase cue, unobtrusive and short                                         |
| `sfx_editor_resize_expand` | `0.32s` / 1ch | Editor expand board | Compact machined ratchet extending a stone-and-steel puzzle cube outward, brief ascending rhythmic mechanical clicks ending in a small brass lock, crisp and tidy |
| `sfx_editor_resize_shrink` | `0.28s` / 1ch | Editor shrink board | Compact machined ratchet folding a stone-and-steel puzzle cube inward, brief descending rhythmic mechanical clicks ending in a soft brass latch, crisp and tidy |
| `sfx_level_load`     | `0.26s` / 1ch | Enter / switch level      | Refined wooden-and-brass puzzle box clicking shut and settling onto a workbench with a tiny soft chime tick, crisp transition accent      |
| `sfx_level_complete` | `1.60s` / 2ch | Level cleared             | Warm bright clockwork music-box and celesta 4-note ascending major arpeggio chord, gentle stereo shimmer, rewarding puzzle victory jingle |
| `sfx_par_bonus`      | `0.60s` / 2ch | Par achieved              | Sparkling high-pitched brass chime ping with delicate harmonic tail, achievement star sparkle, clean                                      |
| `sfx_new_record`     | `0.65s` / 2ch | New best moves record     | Bright uplifting pocket-watch chime trill ascending into a warm crystalline brass bell chord, subtle stereo sparkle, personal best cue    |
| `sfx_solver_start`   | `0.28s` / 1ch | Auto-solver started       | Brief clockwork escapement wind-up ticking rapidly into gear, subtle brass chime resonance, clever solver activation cue, clean and crisp |
| `sfx_solver_solved`  | `0.50s` / 2ch | Auto-solver found path    | Clean bright celesta and brass bell two-note rising confirmation chime, gentle stereo shimmer, calm discovery cue                         |
| `sfx_solver_fail`    | `0.32s` / 1ch | Solver failed / no path   | Muted low clockwork gear winding down and stalling with a soft dull brass double-clunk, short descending pitch, gentle failure feedback   |
| `sfx_ui_hover`       | `0.05s` / 1ch | Hover button / pusher     | Ultra-subtle soft mechanical wristwatch tick, very quiet and short high-mid transient                                                     |
| `sfx_ui_click`       | `0.08s` / 1ch | UI button click           | Clean tactile brass push-button click, crisp mechanical micro-switch press, warm and refined                                              |
| `sfx_ui_toggle`      | `0.07s` / 1ch | Settings toggle / tab     | Tiny crisp brass mechanical toggle switch flick, bright short snap slightly lighter than a push-button click, tactile clockwork UI        |
| `sfx_ui_back`        | `0.09s` / 1ch | Back / close              | Soft lower-pitched brass button release click, gentle muted mechanical back action                                                        |
| `sfx_ui_error`       | `0.14s` / 1ch | Keybind conflict / reject | Subtle muted low brass double-tick rejection tone, very brief and gentle mechanical UI error blip, unobtrusive and clean                  |
