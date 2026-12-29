# Clockwork 性能基准测试报告

> **测试日期**：2026-12-29  
> **报告用途**：为后续优化计划提供完整、可复现的 Release 实测数据与 Godot 4.8 剖析器（Profiler）逐通道/逐函数数据。  
> **代码状态**：未对仓库代码与 `project.godot` 做任何永久修改；测试产生的临时导出包已清理。

---

## 1. 测试环境与基线配置

| 项目 | 参数 / 数值 |
| :--- | :--- |
| **引擎版本** | Godot Engine `4.8-stable` (official) |
| **渲染器 / 图形 API** | Forward+ / **Direct3D 12** (`api_version: 12_0`) |
| **GPU** | NVIDIA GeForce RTX 5070 Laptop GPU |
| **CPU** | Intel(R) Core(TM) i9-14900HX（32 线程） |
| **系统内存** | 31.6 GB RAM |
| **显示器 / 窗口分辨率** | 2560×1600 @ 240 Hz；测试窗口尺寸 `1596×898` |
| **项目原始显示设置** | `vsync=1`（开启）、`run/low_processor_mode=true`（开启）、`ssao_enabled=true` |
| **本次测试运行时设置** | 强制 `DisplayServer.VSYNC_DISABLED`（`vsync=0`）、`OS.low_processor_usage_mode = false`、`Engine.max_fps = 0` |
| **Release 产物体积** | `Clockwork.exe` **99.66 MB** + `Clockwork.pck` **9.4 MB**（`windows_release_x86_64.exe`） |
| **轻度测试关卡** | `pm3d-01-018`（`01_practice #18`） |
| **重度测试关卡** | `pm3d-03-363`（`03_amateur #363`）：76 墙体、7 活塞、1 箱子、1 目标（全 12 个关卡包预览中前 3 面物体数最高） |

---

## 2. 测试方法

### 2.1 双轨采集策略（Release 实测 + Debug MCP Profiler）

Godot 4 的官方 Release 导出模板（`windows_release_x86_64.exe`）会编译移除远程调试器客户端，因此 Godot MCP 的 `game_manage(op="profiler_start" / "profiler_get")` **无法挂载到纯 Release 进程**。为兼顾“真实 Release 性能”与“逐 Pass / 逐函数深度剖析”，本次测试采用双轨互补方案：

1. **轨道 A — 真实 Release 导出包实测（`R1`–`R9`）**
   - 使用 `D:\apps\Scoop\apps\godot\current\godot.console.exe --headless --export-release "Windows Desktop"` 导出至 `.gitignore` 忽略的 `builds/bench/`。
   - 由于 Release 模板默认启用 `disable_path_overrides=yes` 且 `script_export_mode=2`（GDScript 编译为 `.gdc`），外部 `--main-pack` 与 `--script` 无法直接驱动未打包的测试脚本。因此仅在导出期间**临时备份并替换** `project.godot` 中的 `run/main_scene` 为临时测量节点 `_bench_main.tscn`，导出完成后**立即还原 `project.godot` 并删除临时源码**。
   - 使用对应的官方控制台 Release 模板（`windows_release_x86_64_console.exe`）配合 `--disable-vsync` 启动导出的 `Clockwork_bench_console.pck`，将结构化 JSON 写入本地 scratch 目录。
   - 采样方式：每个场景开启 `RenderingServer.viewport_set_measure_render_time(vp_rid, true)`，先执行 **30 帧预热**，再连续采样 **300 帧**，记录：
     - `wall_ms`：相邻两帧 `process_frame` 的 `Time.get_ticks_usec()` 墙钟间隔（计算 avg / min / p50 / p90 / p99 / max）。
     - `cpu_ms`：`viewport_get_measured_render_time_cpu(vp_rid) + get_frame_setup_time_cpu()`。
     - `gpu_ms`：`viewport_get_measured_render_time_gpu(vp_rid)`。
     - 渲染统计与内存：`RENDER_TOTAL_DRAW_CALLS_IN_FRAME`、`RENDER_TOTAL_PRIMITIVES_IN_FRAME`、`RENDER_TOTAL_OBJECTS_IN_FRAME`、`OBJECT_NODE_COUNT`、`RENDER_VIDEO_MEM_USED`、`RENDER_TEXTURE_MEM_USED`、`MEMORY_STATIC`。

2. **轨道 B — Godot MCP Profiler 全量剖析（`S1`–`S9`）**
   - 通过 Godot MCP `project_run(mode="main")` 启动 Editor/Debug 运行时。
   - 通过 `editor_manage(op="game_eval")` 强制关闭 VSync 与 `low_processor_usage_mode`，并精确切换场景/关卡/状态。
   - 调用 `game_manage(op="profiler_start", params={"profilers": ["scripts", "visual", "monitors"], "max_functions": 128, "include_native": false})`，每场景持续采集约 **3.5–7.7 秒**（`2,940–6,507` 帧），全部满足 `dropped_frames = 0`、`truncated = false`。
   - 调用 `profiler_stop` 与 `profiler_get(sort_by="self", top_n=20)` 获取完整聚合数据，再用 Python 脚本提取 `frame_times`、`visual.areas` 叶子渲染通道（leaf passes）、热点脚本函数及关键 `monitors`。

### 2.2 九个测试场景定义

| 编号 | 场景名 | 构造方式与覆盖目标 |
| :--- | :--- | :--- |
| `R1 / S1` | **MainMenu Idle** | 主菜单界面静止，背后渲染实时 3D 棋盘（`pm3d-01-018`） |
| `R2 / S2` | **Gameplay Light Idle** | 进入游戏界面，轻度关卡 `pm3d-01-018` 静止 |
| `R3 / S3` | **Gameplay Heavy Idle** | 进入游戏界面，重度关卡 `pm3d-03-363`（76 墙体、7 活塞）静止 |
| `R4 / S4` | **Gameplay Heavy Orbiting** | `pm3d-03-363` 上连续每帧更新 `OrbitCameraRig._target_yaw` 模拟玩家持续拖动旋转相机 |
| `R5 / S5` | **Settings Overlay (Blur)** | `pm3d-03-363` 上打开 `SettingsOverlay`，测试 `blur.gdshader`（`hint_screen_texture` + `textureLod`）与叠加 UI 开销 |
| `R6 / S6` | **Gameplay Heavy (SSAO Off)** | 与 `R3/S3` 完全相同场景，仅将 `WorldEnvironment.environment.ssao_enabled = false`，做 SSAO 消融对比 |
| `R7 / S7` | **LevelSelect Scroll + ThumbBurst** | 清空缩略图 LRU 缓存后进入 `LevelSelect`，持续高速滚动 `VirtualLevelGrid`，触发 `LevelThumbnailRenderer` 的 `SubViewport` 离屏渲染与 `get_image()` 同步回读 |
| `R8 / S8` | **LevelSelect Cached Idle** | `LevelSelect` 停止滚动且缩略图队列清空、缓存命中后静止 |
| `R9 / S9` | **Gameplay Piston Animation** | `pm3d-01-018` 上反复触发合法活塞伸出/收缩动画（`R9` 每帧检查动画结束立即触发；`S9` 使用 0.05s `Timer` 触发） |

### 2.3 方法局限性与已知说明

- **Release `MEMORY_STATIC` 为 `0.0`**：Godot Release 模板禁用静态内存追踪器，故静态内存以 Debug MCP Profiler（`S1–S9`）为准。
- **高帧率下 Debug 管道开销**：关闭 VSync 后运行帧率达 1,200–2,000 FPS，开启全量 `scripts+visual` 剖析器会在 Debug 进程引入少量调试管道负载，因此绝对帧率以 **Release 实测（`R1–R9`）** 为准，相对占比与逐 Pass / 逐函数归因以 **MCP Profiler（`S1–S9`）** 为准。
- **`R9` 单帧异常尖峰**：`R9` 300 帧采样中出现 **1 次 `1,007.836 ms`（CPU `1,006.086 ms`）尖峰**，使平均值被拉高至 `4.026 ms`；分析稳态性能应以 `p50=0.648 ms`、`p90=0.752 ms`、`p99=1.262 ms` 为准。
- **硬件上限差异**：测试机为 RTX 5070 Laptop GPU + i9-14900HX，绝对耗时较低；对集成显卡、核显笔记本或移动平台（Android/Web 导出预设已启用），需重点关注**相对倍率与 GPU Pass 占比**。

---

## 3. Release 导出包基准测试总表（VSync 关闭，300 帧/场景）

| 场景 | Avg FPS | Wall Avg (ms) | Wall p50 | Wall p90 | Wall p99 | Wall Max | GPU Avg (ms) | GPU p99 | CPU Avg (ms) | Draw Calls | 三角形数 (Primitives) | Objects | Nodes | VRAM (MB) | Tex Mem (MB) |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **R1 MainMenu Idle** | 1205.7 | 0.829 | 0.598 | 1.699 | 2.036 | 3.302 | 0.600 | 1.020 | 0.145 | 78 | 236,518 | 209 | 341 | 215.5 | 154.1 |
| **R2 Gameplay Light Idle** | 1618.9 | 0.618 | 0.605 | 0.644 | 0.824 | 1.611 | 0.533 | 0.541 | 0.133 | 82 | 235,884 | 212 | 341 | 215.9 | 154.3 |
| **R3 Gameplay Heavy Idle** | 1577.9 | 0.634 | 0.627 | 0.662 | 0.786 | 1.062 | 0.555 | 0.564 | 0.135 | 79 | 254,986 | 225 | 353 | 215.9 | 154.3 |
| **R4 Gameplay Heavy Orbiting** | **990.2** | **1.010** | 1.033 | 1.148 | 1.256 | 1.597 | **0.899** | 1.050 | 0.149 | 77 | 254,738 | 225 | 353 | 215.9 | 154.3 |
| **R5 Settings Overlay (Blur)** | 1453.3 | 0.688 | 0.683 | 0.729 | 0.789 | 1.045 | 0.603 | 0.658 | 0.147 | 101 | 256,364 | 314 | 353 | 217.1 | 154.5 |
| **R6 Gameplay Heavy (SSAO Off)** | **2014.9** | **0.496** | 0.483 | 0.535 | 0.681 | 0.735 | **0.416** | 0.460 | 0.116 | 79 | 254,986 | 225 | 353 | 217.1 | 154.5 |
| **R7 LevelSelect Scroll + ThumbBurst** | **445.7** | **2.244** | 2.205 | 2.412 | 2.735 | **6.468** | 0.635 | 0.686 | 0.193 | **239** | **508,292** | **698** | **969** | **284.0** | **200.9** |
| **R8 LevelSelect Cached Idle** | 1301.2 | 0.768 | 0.783 | 0.851 | 0.945 | 0.973 | 0.675 | 0.727 | 0.175 | 157 | 263,444 | 494 | 969 | 283.8 | 200.7 |
| **R9 Gameplay Piston Animation** | 248.4\* | 4.026\* | **0.648** | **0.752** | **1.262** | **1007.836\*** | 0.575 | 0.717 | 3.507\* | 97 | 246,340 | 252 | 982 | 284.1 | 200.7 |

> \* 受单帧 `1007.836 ms`（CPU `1006.086 ms`）尖峰影响，稳态参考 `p50=0.648 ms`（约 1,543 FPS）。

---

## 4. Godot MCP Profiler 总表（Debug，VSync 关闭）

| 场景 | 采样帧数 | 时长 (s) | Frame Avg (ms) | p90 / p99 / Max (ms) | Script Avg / Max (ms) | Visual CPU Avg (ms) | Visual GPU Avg (ms) | Static Mem (MB) | Draw Calls | 三角形数 | Nodes | VRAM (MB) |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **S1 MainMenu Idle** | 3,936 | 4.595 | 0.718 | 0.752 / 0.849 / 1.951 | 0.005 / 0.082 | 0.152 | 0.676 | 166.4 | 78 | 236,518 | 341 | 226.5 |
| **S2 Gameplay Light Idle** | 3,784 | 4.597 | 0.729 | 0.767 / 0.829 / 2.494 | 0.005 / 0.045 | 0.157 | 0.690 | 166.7 | 82 | 235,884 | 341 | 226.9 |
| **S3 Gameplay Heavy Idle** | 6,507 | 7.697 | 0.776 | 0.819 / 0.877 / 1.209 | 0.005 / 0.028 | 0.162 | 0.731 | 169.8 | 79 | 254,986 | 353 | 226.9 |
| **S4 Gameplay Heavy Orbiting** | 2,940 | 3.498 | **0.931** | 1.001 / 1.077 / 1.633 | 0.008 / 0.063 | 0.174 | **0.882** | 166.8 | 79 | 254,903 | 353 | 226.9 |
| **S5 Settings Overlay Blur** | 3,300 | 3.897 | 0.803 | 0.843 / 0.918 / 1.301 | 0.005 / 0.072 | 0.171 | 0.755 | 167.0 | 101 | 256,364 | 353 | 228.2 |
| **S6 Gameplay Heavy (SSAO Off)** | 3,444 | 3.897 | **0.617** | 0.652 / 0.707 / 2.027 | 0.005 / 0.055 | 0.139 | **0.583** | 167.1 | 79 | 254,986 | 353 | 228.2 |
| **S7 LevelSelect Scroll + ThumbBurst** | 3,394 | 6.096 | **1.711** | **2.819 / 3.190 / 6.844** | **0.942 / 5.630** | **0.303** | **1.019** | **188.4** | **181** | 263,521 | **969** | **298.2** |
| **S8 LevelSelect Cached Idle** | 3,497 | 4.196 | 0.841 | 0.881 / 0.952 / 1.612 | 0.005 / 0.051 | 0.217 | 0.794 | 188.4 | 181 | 263,494 | 969 | 297.9 |
| **S9 Gameplay Piston Animation** | 5,291 | 6.296 | 0.784 | 0.819 / 0.954 / 2.655 | 0.015 / **1.417** | 0.180 | 0.733 | 189.9 | 93 | 242,274 | 983 | 298.0 |

*所有 MCP Profiler 采集均 `dropped_frames = 0`、`truncated = false`、`object_orphan_node_count = 0`。*

---

## 5. GPU 渲染通道（Render Pass）耗时拆解

### 5.1 主视口 `Render Viewport 1`（单位：ms/frame，GPU Avg）

| Render Pass | S1 主菜单 | S2 轻度静止 | S3 重度静止 | **S4 旋转相机** | S5 设置模糊 | **S6 关闭 SSAO** | S7 选关滚动 | S8 选关静止 | S9 活塞动画 |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `Render Opaque Pass` | 0.1826 | 0.1865 | 0.2014 | 0.2037 | 0.2023 | 0.1906 | 0.1873 | 0.2058 | 0.1987 |
| `Render Depth Pre-Pass` | 0.1137 | 0.1171 | 0.1291 | 0.1274 | 0.1301 | **0.0899** | 0.1184 | 0.1333 | 0.1250 |
| **`Setup Sky`** | 0.0041 | 0.0060 | 0.0040 | **0.1753 (×43.8)** | 0.0041 | 0.0040 | **0.1446 (×36.2)** | 0.0048 | 0.0054 |
| `Render Directional/SpotLight Shadows` | 0.0751 | 0.0764 | 0.0831 | 0.0732 | 0.0838 | 0.0776 | 0.0681 | 0.0846 | 0.0802 |
| `Process SSAO` | 0.0727 | 0.0741 | 0.0767 | 0.0806 | 0.0772 | **0.0000** | 0.0722 | 0.0791 | 0.0781 |
| `Tonemap` | 0.0380 | 0.0387 | 0.0399 | 0.0417 | 0.0400 | 0.0381 | 0.0373 | 0.0410 | 0.0405 |
| `Process Pre Opaque Compositor Effects` | 0.0269 | 0.0271 | 0.0278 | 0.0068 | 0.0278 | 0.0271 | 0.0054 | 0.0287 | 0.0292 |
| `Setup Shadows` | 0.0227 | 0.0229 | 0.0238 | 0.0208 | 0.0238 | 0.0222 | 0.0188 | 0.0241 | 0.0242 |
| `Prepare Depth for SSAO/SSIL` | 0.0080 | 0.0078 | 0.0081 | 0.0078 | 0.0081 | **0.0000** | 0.0072 | 0.0087 | 0.0088 |
| `Render Canvas 1 / Render CanvasItems` | 0.0078 | 0.0071 | 0.0073 | 0.0078 | **0.0280 (×3.8)** | 0.0067 | **0.0451** | **0.0485** | 0.0073 |
| `Setup 3D Scene` | 0.0036 | 0.0039 | 0.0041 | 0.0041 | 0.0039 | 0.0037 | — | 0.0039 | 0.0042 |
| `Render 3D Transparent Pass` | 0.0032 | 0.0032 | 0.0033 | 0.0034 | 0.0032 | 0.0032 | — | 0.0044 | 0.0034 |

### 5.2 离屏缩略图 `SubViewport`（`Render Viewport 0`，S7 期间额外开销）

| Render Pass | GPU Avg (ms) | CPU Avg (ms) | 说明 |
| :--- | ---: | ---: | :--- |
| **`Setup Sky`** | **0.0608** | 0.0061 | `level_thumbnail_stage.tscn` 独立 `ProceduralSkyMaterial` |
| `Render Directional/SpotLight Shadows` | **0.0302** | 0.0080 | `192×192` 缩略图仍开启实时投影阴影 |
| `Render Opaque Pass` | 0.0275 | 0.0073 | 且 `SubViewport` 开启了 `msaa_3d = 1` (2x) |
| `Render Depth Pre-Pass` | 0.0141 | 0.0059 | — |
| `Setup Shadows` | 0.0069 | 0.0005 | — |

---

## 6. 脚本热点函数（MCP Script Profiler）

### 6.1 S7（LevelSelect 高速滚动 + 缩略图突发生成）

| 函数 | Self (ms/f) | Total (ms/f) | 总调用次数 | 每帧调用 |
| :--- | ---: | ---: | ---: | ---: |
| `LevelThumbnailRenderer._process`（[level_thumbnail_renderer.gd](file:///d:/Users/sms/Desktop/Repos/clockwork/src/ui/level_thumbnail_renderer.gd)） | **0.6005** | **0.6486** | 1,549 | 0.46 |
| `VirtualLevelGrid._update_visible`（[virtual_level_grid.gd](file:///d:/Users/sms/Desktop/Repos/clockwork/src/ui/virtual_level_grid.gd)） | 0.0802 | 0.1584 | 3,393 | 1.00 |
| `GameCatalog.level_id`（[game_catalog.gd](file:///d:/Users/sms/Desktop/Repos/clockwork/src/core/game_catalog.gd)） | 0.0306 | 0.0306 | **129,138** | **38.05** |
| `LevelPreviewCard.bind`（[level_preview_card.gd](file:///d:/Users/sms/Desktop/Repos/clockwork/src/ui/level_preview_card.gd)） | 0.0300 | 0.0302 | 1,338 | 0.39 |
| `LevelThumbnailRenderer.apply_grid_to_stage` | 0.0134 | 0.0351 | 1,338 | 0.39 |
| `LevelThumbnailRenderer._set_target_glow` | 0.0034 | 0.0092 | 11,460 | 3.38 |
| `LevelPreviewCard.set_thumbnail` | 0.0024 | 0.0026 | 1,339 | 0.39 |
| `CubeTransform.surface_cell_position`（[cube_transform.gd](file:///d:/Users/sms/Desktop/Repos/clockwork/src/view/cube_transform.gd)） | 0.0017 | 0.0017 | 32,058 | 9.45 |

### 6.2 S9（Gameplay 活塞伸出/收缩动画循环，共 13 次动作）

| 函数 | Self (ms/f) | Total (ms/f) | 总调用次数 | 估算单次耗时 |
| :--- | ---: | ---: | ---: | ---: |
| `BoardView3D.<anonymous lambda>`（[board_view_3d.gd](file:///d:/Users/sms/Desktop/Repos/clockwork/src/view/board_view_3d.gd)） | 0.0055 | 0.0055 | 4,922 | 0.006 ms/f |
| `SfxPlayer._play`（[sfx_player.gd](file:///d:/Users/sms/Desktop/Repos/clockwork/src/ui/sfx_player.gd)） | 0.0012 | 0.0012 | 13 | **~0.49 ms/次** |
| `SaveManager.save_to_disk`（[save_manager.gd](file:///d:/Users/sms/Desktop/Repos/clockwork/src/core/save_manager.gd)） | 0.0009 | 0.0009 | 13 | **~0.37 ms/次** |
| `BoardView3D.rebuild_dynamic` | 0.0006 | 0.0013 | 13 | **~0.53 ms/次** |
| `BoardView3D.play_move_event` | 0.0004 | 0.0010 | 13 | **~0.41 ms/次** |
| `BoardView3D._rebuild_all_pipes` | 0.0002 | 0.0007 | 26 | ~0.14 ms/次 |

*(静止场景 S1–S3/S5/S6/S8 中，游戏业务脚本仅有 `OrbitCameraRig._process` 约 `0.0008 ms/f`；其余 `game_helper.gd` 与 `debug_menu.gd` 为调试插件开销。)*

---

## 7. 核心性能发现汇总（供优化规划使用）

1. **相机旋转导致 `Setup Sky` 每帧重烘焙（最高优先级 GPU 浪费）**
   - `KeyLight`、`FillLight`、`RimLight` 作为 `OrbitCameraRig` 的子节点（[main.tscn](file:///d:/Users/sms/Desktop/Repos/clockwork/scenes/main.tscn)），旋转相机时世界空间灯光方向每帧改变，触发 `ProceduralSkyMaterial` 的天空盒辐射度重算。
   - **证据**：`Setup Sky` 从 `0.0040 ms` 暴涨至 **`0.1753 ms`（×43.8）**，使 Release `R4` 从 1,577.9 FPS 降至 **990.2 FPS**（GPU `+0.34 ms`）。

2. **`LevelSelect` 全屏遮挡时，背景 3D 场景仍全分辨率完整渲染**
   - 在 `S7` / `S8` 期间，`Viewport 1` 的 Opaque + Depth Pre-Pass + Shadows + SSAO + Tonemap 依然持续消耗 **`~0.58–0.73 ms` GPU**。

3. **离屏缩略图 `LevelThumbnailRenderer` 同步 GPU→CPU 回读与重烘焙**
   - `tex_vp.get_image()` + `ImageTexture.create_from_image()` 导致 `LevelThumbnailRenderer._process` 达到 **`0.6005 ms/f`**，`S7` `script_ms` 较静止暴涨 **~190×**（`0.005 → 0.942 ms` avg / `5.630 ms` max），Release `R7` 帧率跌至 **445.7 FPS**（Wall max `6.468 ms`）。
   - `Viewport 0`（[level_thumbnail_stage.tscn](file:///d:/Users/sms/Desktop/Repos/clockwork/scenes/ui/level_thumbnail_stage.tscn)）同样使用 `ProceduralSkyMaterial`（`Setup Sky 0.0608 ms`）、实时阴影（`0.0302 ms`）与 `msaa_3d = 1`。
   - 缓存与离屏视口使显存从 `226.9 MB` 增至 **`298.2 MB`（+71.3 MB）**，纹理内存 `+48.7 MB`，静态内存 `+21.4 MB`。

4. **单个解谜立方体的三角形数偏高**
   - 单个 4×4×6 立方体每帧渲染 **`235,884–254,986` 三角形**（`R7` 并发缩略图时达 **`508,292`**），主要压在 `Opaque Pass`、`Depth Pre-Pass` 与 `Directional Shadows`。

5. **SSAO 开销占比显著（直接消融验证）**
   - 关闭 SSAO（`R3→R6` / `S3→S6`）：
     - Release FPS：**1,577.9 → 2,014.9（+27.7%）**；Wall Avg：**0.634 → 0.496 ms（−21.7%）**；GPU Avg：**0.555 → 0.416 ms（−25.0%）**。
     - 除消除 `Process SSAO`（`0.0767 ms`）外，`Render Depth Pre-Pass` 也降低 **30.4%**（`0.1291 → 0.0899 ms`）。

6. **`VirtualLevelGrid._update_visible` 滚动期高频字符串格式化**
   - 每帧调用 `GameCatalog.level_id()` **38.05 次/帧**（共 129,138 次），`VirtualLevelGrid._update_visible` 达 `0.1584 ms/f` total。

7. **活塞操作/落子瞬间存在 CPU 尖峰（`S9 max = 1.417 ms`）**
   - 每次移动同步执行 `SaveManager.save_to_disk()`（约 `0.37 ms/次`）；
   - 动画完成后 `BoardView3D.rebuild_dynamic()` 全量销毁并重新实例化全部动态节点（约 `0.53 ms/次`）。

8. **Release 导出包打包了 `addons/godot_ai/`**
   - 导出日志显示 `res://addons/godot_ai/*.gd.remap` 被打包进 `Clockwork.pck`，[export_presets.cfg](file:///d:/Users/sms/Desktop/Repos/clockwork/export_presets.cfg) 的 `exclude_filter` 当前为 `tests/*, tools/*, docs/*`，未排除 `addons/godot_ai/*`。

9. **全屏模糊着色器开销**
   - `SettingsOverlay` 打开后（`S5`），`Render CanvasItems` 从 `0.0073 ms` 升至 **`0.0280 ms`（×3.8）**，Draw Calls `79 → 101`。

---

## 8. 附：后续排查建议方向（给规划模型）

- 检查 `assets/models/*.glb` 各模型的顶点数/面数，确认 25 万三角形的来源（是 `core_cell` / `obstacle_block` / `crate` / `piston` 哪个模型过高）。
- 检查 `OrbitCameraRig` 与三盏 `DirectionalLight3D` 的层级关系，评估改用固定环境光/静态 `Sky` 贴图或 `process_mode` 调整。
- 检查 `LevelThumbnailRenderer` 是否有必要使用 `get_image()` 回读，或可改用静态预烘焙图集 / `ViewportTexture` / 降低阴影与 MSAA / 关闭 `ProceduralSkyMaterial`。
- 检查 `LevelSelect` 界面显示时是否可隐藏 `World` 节点或将主视口 `render_target_update_mode` 设为暂停。
- 检查 `SaveManager.save_to_disk()` 改为节流/防抖或后台写入，以及 `BoardView3D.rebuild_dynamic()` 改为增量更新。
- 检查 `export_presets.cfg` 中排除 `addons/godot_ai/*`（及确认 `DebugMenu` 是否应保留在 Release 包中）。
- 检查 `R9` 中单帧 `1,007.8 ms` 尖峰的具体触发源（如首次音频设备初始化 / 首次 D3D12 PSO 编译 / 首次磁盘写入）。
