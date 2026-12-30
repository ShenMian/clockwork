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
- **Format**: `.wav` masters are `48 kHz / 16-bit Pulse-Code Modulation (PCM)` (mono sound effects (SFX), stereo completion fanfares); runtime uses `.ogg` (`libvorbis -q:a 5`). Exclude `*.wav` from release exports if desired.

```powershell
Get-ChildItem 'assets/audio/sfx' -Filter '*.wav' | ForEach-Object {
    ffmpeg -y -hide_banner -loglevel error -i $_.FullName -c:a libvorbis -q:a 5 ([IO.Path]::ChangeExtension($_.FullName, '.ogg'))
}
```

| File                 | Duration / Ch | Trigger                  | Prompt                                                                                                                                    |
| :------------------- | :-----------: | :----------------------- | :---------------------------------------------------------------------------------------------------------------------------------------- |
| `sfx_piston_extend`  | `0.24s` / 1ch | Pusher extend            | Crisp brass latch click followed by smooth brushed-steel pneumatic piston slide out, tactile clockwork mechanism, clean                   |
| `sfx_piston_retract` | `0.22s` / 1ch | Pusher retract           | Smooth metallic piston retracting inward, slightly lower pitch than extend, ending with a soft crisp mechanical seat click                |
| `sfx_piston_blocked` | `0.13s` / 1ch | Pusher blocked           | Short muted mechanical thud, metal pin hitting a rubber bumper, subtle blocked gear clunk, soft low-mid frequency                         |
| `sfx_crate_slide`    | `0.22s` / 1ch | Crate slide              | Solid wooden crate sliding across smooth carved stone surface, warm woody friction resonance, clean short glide                           |
| `sfx_edge_flip`      | `0.18s` / 1ch | Cross-edge 90° flip/pipe | Crisp clockwork hinge gear fold and subtle wooden-stone settle click, 90-degree mechanical flip accent                                    |
| `sfx_impact_stop`    | `0.13s` / 1ch | Crate stop / wall hit    | Tight solid impact of wooden crate stopping against heavy stone block with rubber damper, crisp low-end thump                             |
| `sfx_target_lock`    | `0.47s` / 1ch | Crate enters target      | Soft mechanical lock click layered with a warm crystalline brass bell / music-box chime single note, satisfying positive feedback         |
| `sfx_target_leave`   | `0.19s` / 1ch | Crate leaves target      | Subtle mechanical release click with a very soft muted downward harmonic tone, unobtrusive                                                |
| `sfx_undo`           | `0.16s` / 1ch | Undo                     | Crisp pocket-watch ratchet rewinding 2-3 tiny ticks backward, subtle downward pitch contour, clean clockwork                              |
| `sfx_redo`           | `0.16s` / 1ch | Redo                     | Crisp pocket-watch ratchet stepping forward 2 ticks, subtle upward pitch contour, light and precise                                       |
| `sfx_reset`          | `0.40s` / 1ch | Reset level              | Smooth rapid clockwork spring rewind burst ending in a clean metallic reset click, tidy and refreshing                                    |
| `sfx_level_complete` | `1.60s` / 2ch | Level cleared            | Warm bright clockwork music-box and celesta 4-note ascending major arpeggio chord, gentle stereo shimmer, rewarding puzzle victory jingle |
| `sfx_par_bonus`      | `0.60s` / 2ch | Par achieved             | Sparkling high-pitched brass chime ping with delicate harmonic tail, achievement star sparkle, clean                                      |
| `sfx_ui_hover`       | `0.05s` / 1ch | Hover button / pusher    | Ultra-subtle soft mechanical wristwatch tick, very quiet and short high-mid transient                                                     |
| `sfx_ui_click`       | `0.08s` / 1ch | UI button click          | Clean tactile brass push-button click, crisp mechanical micro-switch press, warm and refined                                              |
| `sfx_ui_back`        | `0.09s` / 1ch | Back / close             | Soft lower-pitched brass button release click, gentle muted mechanical back action                                                        |
