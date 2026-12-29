# Clockwork 性能优化方案（Windows / Android / Web）

> **依据**：[performance_benchmark.md](file:///d:/Users/sms/Desktop/Repos/clockwork/docs/performance_benchmark.md)（2026-12-29，Godot 4.8，Forward+/D3D12，Release + Debug Profiler 双轨数据）  
> **补充审计**：本方案额外审计了 `assets/models/*.glb` 面数、贴图导入参数、`export_presets.cfg`、`project.godot` 及相关脚本（见第 2 节）。  
> **状态**：**已执行核心优化并完成 Release 实测**（2026-12-29，见第 8 节前后对比数据）；OPT-10（Blender 减面）、OPT-18（自定义 Web 模板）及 Android/Web 真机测试为后续待办。

---

## 0. 结论摘要

1. **基准测试是在 RTX 5070 + Forward+ 上测的，而 Android 与 Web 会自动切换到完全不同的渲染器**（Mobile / Compatibility）。桌面端约 0.6 ms 的帧时间不能代表移动端；必须先在目标设备上补测基线（阶段 0）。
2. 对 Android 和 Web 影响最大的问题，按重要程度排列：
   - **约 25 万三角形/帧**，其中 **约 82% 来自核心格与墙体两个 MultiMesh**（见 2.1），且 MultiMesh 没有按实例裁剪，永远背对相机的 3 个面也照样提交绘制。Compatibility 渲染器给带阴影的灯光额外加一个 Pass，会把这项开销再放大。
   - **缩略图通过 `get_image()` 同步回读 GPU**：在 WebGL 上会触发 `glReadPixels` 管线停顿（Web 导出为单线程），在移动 GPU 上会打断 Tile 渲染流水线。
   - **每走一步都同步写盘**：Web 端 `user://` 由 IndexedDB 承载，每次关闭文件都会触发一次整个文件系统的同步。
   - **选关界面背后的 3D 场景仍在渲染**，相机旋转时 **Sky 也会每帧重新计算**：在移动端这会直接带来功耗和发热。
3. **SSAO 在 Android（Mobile 渲染器）和 Web（Compatibility 渲染器）上不受支持**：设置项在这两个平台上无效，应当隐藏。它的优化收益（桌面 +27.7% FPS）只对 Windows 有效。
4. 建议引入**分级画质系统**（Low / Medium / High），根据平台与渲染器自动选择档位，并结合运行时帧时间做动态降级。**阴影**与**环境光照（Sky / 简化）**作为设置中的独立可选项：档位只决定默认值，玩家可以自行覆盖。
5. Web 版本只面向**桌面浏览器**，托管在 **GitHub Pages**（无法自定义 COOP/COEP 响应头，只提供 gzip 压缩），因此保持单线程导出。

---

## 1. 平台差异与优化目标

### 1.1 渲染管线差异

| 项目 | Windows（已实测） | Android | Web |
| :--- | :--- | :--- | :--- |
| 渲染器 | Forward+ | **Mobile**（Vulkan；不支持时回退到 GLES3 Compatibility） | **Compatibility**（WebGL 2，仅此一种） |
| SSAO | ✅ 支持（约 0.077 ms + Depth Pre-Pass 额外开销） | ❌ 不支持（被忽略） | ❌ 不支持（被忽略） |
| Depth Pre-Pass | 有 | 无 | 无 |
| 带阴影的 DirectionalLight | 在主 Pass 内处理 | 在主 Pass 内处理 | **额外增加一个 Pass，整个场景再画一遍** |
| `ProceduralSkyMaterial` 辐射度更新 | 计算着色器 | 计算着色器（移动 GPU 上更贵） | CPU/GL 路径 |
| 多线程 | 渲染线程 + 线程池 | 有 | **`variant/thread_support=false`：所有工作都在浏览器主线程**（GitHub Pages 无法设置 COOP/COEP，维持单线程） |
| 着色器编译卡顿 | D3D12 PSO 编译（推测是 R9 那次 1 s 尖峰的原因） | Vulkan 管线编译，卡顿更明显 | WebGL 在首次绘制时编译 |
| 纹理格式 | S3TC/BPTC | ETC2/ASTC（`import_etc2_astc=true`，已启用） | S3TC/BPTC（`for_desktop=true`；暂不支持移动浏览器，`for_mobile=false` 保持不变） |
| 存档 `user://` | 本地文件 | 本地文件 | **IndexedDB（每次写入后整库同步）** |

### 1.2 性能预算（建议的验收目标）

| 指标 | Windows（独显） | Windows（核显） | Android 中端（Adreno 6xx / Mali-G57 级） | Web 桌面（Chrome/Edge/Firefox，核显） |
| :--- | ---: | ---: | ---: | ---: |
| 目标帧率 | 显示器刷新率 | 60 | **60 稳定**（Low 档 30） | 60 |
| 帧时间 p99 | < 4 ms | < 16.6 ms | < 16.6 ms | < 16.6 ms |
| 游戏中每帧三角形 | — | < 150k | **< 60k** | < 120k |
| 选关滚动最长帧 | < 8 ms | < 25 ms | < 33 ms | < 33 ms |
| 显存 / 内存 | — | — | RSS < 400 MB | JS heap + WASM < 512 MB |
| 安装包 / 下载体积 | — | — | APK < 60 MB | 首次下载（GitHub Pages gzip）< 25 MB |
| 持续 10 分钟发热 | — | — | 不出现降频导致的掉帧 | — |

---

## 2. 补充审计结果（基准报告中未覆盖的部分）

### 2.1 三角形来源（解决基准报告 §8 的第一个疑问）

| 模型 | 顶点 | 三角形 | 表面数 | 在重度关卡 `pm3d-03-363` 中的数量 | 三角形小计 | 占比 |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: |
| `core_cell.glb` | 2,120 | **1,164** | 3 | **96**（6 面 × 4 × 4，全部绘制） | **111,744** | **~44%** |
| `obstacle_block.glb` | 2,568 | **1,284** | 4 | **76** | **97,584** | **~38%** |
| `piston_base.glb` + `piston_head.glb` | 5,276 | 3,928 | 6 + 5 | 7 | 27,496 | ~11% |
| `crate.glb` | 5,520 | 2,628 | 5 | 1 | 2,628 | ~1% |
| `target_zone.glb` | 3,552 | 1,744 | 4 | 1 | 1,744 | ~1% |
| 管道（直管 988 / 弯头 1,612） | — | — | 4 | 数量随关卡变化 | ~1–14k | — |
| **合计（估算）** | | | | | **~241k + 管道 ≈ 255k** | 与实测的 254,986 一致 |

**结论**：
- 单块核心格面板有 1,164 个三角形，墙体有 1,284 个三角形，对于"4×4 小方块"来说明显偏高（倒角和细节过多）。
- `BoardView3D` 中的 `_core_multimesh` / `_wall_multimesh` 各是**一个**整体实例（[board_view_3d.gd](file:///d:/Users/sms/Desktop/Repos/clockwork/src/view/board_view_3d.gd#L465-L522)），**无法做视锥体裁剪或背面裁剪**：在等轴视角下，始终有 3 个面背对相机，但它们的顶点仍然全部要处理，阴影 Pass 也要处理。
- 被墙体覆盖的核心格面板仍然会被绘制（重度关卡中有 76 块）。**已确认**：当前墙体模型并不能完全盖住下面的面板，所以不能直接跳过这些面板（见 OPT-09）。

### 2.2 其他审计发现

| 编号 | 发现 | 位置 | 影响的平台 |
| :--- | :--- | :--- | :--- |
| A1 | 贴图共 19 张 1024² PNG，导入时已设 `size_limit=512` 和 VRAM 压缩 ✅ | `assets/textures/*.import` | — |
| A2 | `.wav` 与 `.ogg` 两套音效都在工程里，代码只用 `.ogg`，但 `export_filter=all_resources` 会把 `.wav` 也打进包 | `assets/audio/sfx/` | Web 下载体积、APK 体积 |
| A3 | `_mcp_game_helper`（godot_ai 运行时）和 `DebugMenu` 都是 autoload，Release 版本中也会加载 | `project.godot [autoload]` | 全平台（Web 单线程最敏感） |
| A4 | Web 预设 `vram_texture_compression/for_mobile=false` | `export_presets.cfg` preset.4 | 暂不处理（不考虑移动浏览器） |
| A5 | 所有预设都是 `shader_baker/enabled=false` | `export_presets.cfg` | Android、Windows 首帧卡顿 |
| A6 | 平行光阴影图集使用默认的 4096²（桌面），而 `directional_shadow_max_distance=25` 远大于场景尺寸（立方体约 4 单位，相机距离 7–24） | `main.tscn` KeyLight | 显存约 64 MB；阴影精度被浪费 |
| A7 | 主场景 Environment 只把 Sky 用于**环境光**（`ambient_light_source=3`）和**反射**（`reflected_light_source=2`），背景本身是纯色（`background_mode=1`） | `main.tscn` | Sky 重新计算的收益几乎为零 |
| A8 | 设置界面中的 SSAO 开关在 Android 和 Web 上没有效果 | `main_controller.gd` L338–372 | 用户体验 |
| A12 | `LevelSelect/Backdrop` 是 `ColorRect`，颜色为 `Color(0.095, 0.11, 0.138, **0.97**)`，有 3% 透明，背后的 3D 场景会透出来 | [level_select.tscn](file:///d:/Users/sms/Desktop/Repos/clockwork/scenes/ui/level_select.tscn) | 全平台（目前必须渲染 3D 背景） |
| A9 | `_notification` 只处理了 `APPLICATION_PAUSED` 和 `WM_CLOSE_REQUEST`，Web 端关闭标签页时不一定会触发 | [main_controller.gd](file:///d:/Users/sms/Desktop/Repos/clockwork/src/ui/main_controller.gd#L58-L60) | Web |
| A10 | 弯头动画每次都会 `ShaderMaterial.new()` × 表面数 | [board_view_3d.gd](file:///d:/Users/sms/Desktop/Repos/clockwork/src/view/board_view_3d.gd#L361-L394) | 全平台（会产生 GC 和材质分配压力） |
| A11 | `rebuild_dynamic()` 会 `queue_free` 并重新实例化全部活塞和管道（包括其 `Area3D` 和 Jolt 物理体） | [board_view_3d.gd](file:///d:/Users/sms/Desktop/Repos/clockwork/src/view/board_view_3d.gd#L105-L141) | Web 单线程、Android 低端 CPU |

---

## 3. 优化项清单

> 优先级：**P0** = 改动小、收益确定，或会阻碍移动端可用性；**P1** = 收益显著，改动中等；**P2** = 长期或可选项。  
> "预期收益"一栏中的桌面数据由基准实测推算；移动端和 Web 的数据是**定性估计**，需要在阶段 0/4 的实测中确认。

### 3.1 P0 — 立即执行

#### OPT-01 让三盏灯不再触发 Sky 重新计算（对应基准发现 #1）
- **问题**：灯光挂在 `OrbitCameraRig` 下，相机一旋转，灯光方向就变，进而触发 `ProceduralSkyMaterial` 重新计算辐射度：`Setup Sky` 从 0.004 ms 增至 0.175 ms（×43.8），R4 帧率从 1,578 降到 990 FPS。
- **方案**（任选其一，推荐 a）：
  - a. 三盏 `DirectionalLight3D` 设置 `sky_mode = SKY_MODE_LIGHT_ONLY`：灯光不再参与天空着色器计算，保持"跟随相机的摄影棚布光"的视觉设计不变。
  - b. 环境光改为 `AMBIENT_SOURCE_COLOR`，反射改为 `REFLECTION_SOURCE_DISABLED` 或静态 `PanoramaSkyMaterial`（预先导出一张小尺寸 HDR）。
  - 同时设置 `Sky.process_mode = PROCESS_MODE_QUALITY` 或 `INCREMENTAL`，`radiance_size = 64`（移动端 / Web 用 32）。
- **平台**：全平台。在 Android 上收益最大，因为 Sky 重新计算用的是计算着色器，每帧都要跑。
- **预期**：桌面 R4 GPU 帧时间 −0.17 ms，帧率应回到 R3 的水平（约 1,500 FPS）；移动端旋转时不再出现 GPU 尖峰。
- **验证**：重跑 R4/S4，确认 `Setup Sky` ≤ 0.01 ms。

#### OPT-02 选关界面打开时关闭主视口的 3D 渲染（对应基准发现 #2）
- **方案**（已确认把选关界面改为完全不透明）：
  1. 把 `LevelSelect/Backdrop` 的颜色 alpha 从 0.97 改为 **1.0**（A12）。
  2. 在 `_show_screen()` 中设置 `get_viewport().disable_3d = (scr == Screen.LEVEL_SELECT)`，离开选关界面时恢复。注意不能只隐藏 `World` 节点：那样 Sky、阴影、Tonemap 这些 Pass 依然会执行。
  3. 从选关界面进入游戏时，先关卡加载（`_load_level`）再恢复 3D，避免闪出上一关的画面。
  4. 缩略图 `SubViewport` 不受影响（`disable_3d` 只作用于主视口）。
- **预期**：S7/S8 GPU 帧时间 −0.58~0.73 ms（桌面）。在移动端相当于选关界面的 GPU 负载接近于零，可以把预算全部留给缩略图渲染。

#### OPT-03 缩略图改为 ViewportTexture 池，去掉 `get_image()` 回读（对应基准发现 #3）
- **问题**：`LevelThumbnailRenderer._process` 开销 0.60 ms/帧，S7 最长帧 5.6 ms，R7 最长帧 6.5 ms；显存 +71 MB。在 WebGL 上同步回读的代价是数量级更高的。
- **方案**：
  1. 创建 N 个（等于可见卡片数 + 缓冲，约 24–36 个）`SubViewport`。这些视口**共享同一个 `World3D`**（`world_3d = stage_world`，`own_world_3d = false`），每个视口放一个参数相同的 `Camera3D`。
  2. 每帧只摆放一次关卡布局，并让一个池中视口执行一次 `UPDATE_ONCE`。渲染完成后该视口不再更新，它的渲染目标纹理会一直保留这一帧的内容。卡片直接显示 `ViewportTexture`，**不需要 CPU 回读，也不需要重新上传**。
  3. 池中视口按 LRU 复用。缓存容量就是池的大小（`MAX_CACHE` 从 200 降到池大小；也可以额外保留一个小的 CPU 端 LRU，只用于桌面 High 档）。
  4. 缩略图舞台简化：去掉 `ProceduralSkyMaterial`（环境光改为 Color），**关闭 KeyLight 阴影**，Low/Medium 档使用 `msaa_3d = 0`，缩略图尺寸按档位设为 128/160/192。
  5. 每帧渲染数量限制：Web 和 Android Low 档每 2 帧渲染 1 张；High 档每帧 1 张（与现在相同）。
- **预期**：S7 脚本耗时从 0.94 ms 降到 < 0.1 ms，最长帧主要只剩一次 192² 视口渲染的开销；显存额外占用从 71 MB 降到约 5 MB（36 × 192² × 4 B）。
- **备选方案**：离线预渲染缩略图图集。由于关卡总数很大（共 12 个关卡包），会明显增加 Web 下载体积，**不推荐**作为主方案。

#### OPT-04 存档防抖，并适配 Web 端（对应基准发现 #7）
- **问题**：`_try_activate`、`_do_undo`、`_do_redo`、`_do_reset` 每次都会调用 `_persist_session()` → `save_to_disk()`（约 0.37 ms/次）。在 Web 端每次写入还会触发一次 IndexedDB 整库同步。
- **方案**：
  - `SaveManager` 增加 `mark_dirty()`，由一个 `Timer` 在**最后一次修改约 1.5 s 后**再写盘。通关和退出设置界面属于重要节点，仍然立即写盘。
  - 以下时机强制立即写盘：`NOTIFICATION_APPLICATION_PAUSED`（Android）、`NOTIFICATION_APPLICATION_FOCUS_OUT`、`NOTIFICATION_WM_CLOSE_REQUEST`；Web 端再通过 `JavaScriptBridge` 监听 `visibilitychange`（变为 hidden 时）和 `pagehide`。
- **预期**：消除每步约 0.37 ms 的 CPU 尖峰，Web 端连续操作时不再卡顿。

#### OPT-05 导出包清理（对应基准发现 #8，以及 A2、A3）
- 所有预设的 `exclude_filter` 增加 `addons/godot_ai/*, assets/audio/sfx/*.wav`。
- `_mcp_game_helper` autoload：由于 Release 包中排除了它的脚本，需要同时确保 autoload 不会因此报错。推荐做法是写一个 `EditorExportPlugin`，导出时移除该 autoload；或者在插件侧只在 Debug 运行时注册它。
- `DebugMenu`：Release 版本中在 `_ready()` 内执行 `if not OS.is_debug_build(): queue_free()`，或者同样在导出时排除。
- **预期**：PCK 体积减少（WAV 约 0.7 MB，加上 godot_ai 脚本），Web 端少加载两个常驻节点和它们的 `_process` 开销。

#### OPT-06 着色器预编译，消除首帧卡顿（对应 R9 中 1,007 ms 尖峰）
- Windows 和 Android 预设设置 `shader_baker/enabled=true`（只对 RD 渲染器生效）。
- Web（Compatibility）无法预烘焙：在启动和加载界面时，把所有用到的材质组合在屏幕外各渲染一帧作为预热（核心格 / 墙 / 箱子 / 活塞 / 直管 / 弯头 `elbow_reveal` / `outline` 叠加 / `mat_glow_amber` 发光 / `blur`）。
- 定位方法：使用 4.4 及以上版本的 `Performance.PIPELINE_COMPILATIONS_*` 监视器，确认那次尖峰是否来自管线编译。如果不是，再排查首次音频播放和首次写盘。
- **验收**：R9 的最长帧 < 20 ms（桌面）；Android 首次推动活塞时没有可感知的卡顿。

#### OPT-07 按平台隐藏 SSAO 选项（A8）
- 通过 `RenderingServer.get_current_rendering_method()` 检测渲染器；结果不是 `forward_plus` 时隐藏 `SsaoRow`，并且不调用 `ssao_enabled` 的写入逻辑。

### 3.2 P1 — 主要的 GPU 和几何优化

#### OPT-08 按面拆分 MultiMesh，剔除背对相机的面（对应基准发现 #4）
- **方案**：把 `_core_multimesh` 和 `_wall_multimesh` 拆成 **6 个面 × 2 = 12 个** `MultiMeshInstance3D`。在 `OrbitCameraRig._apply_transform()` 之后（只在相机变化时）计算每个面法线与"面中心指向相机方向"的点积，低于阈值（建议约 −0.25，给突出的墙体在掠射角下留余量）就设为不可见。活塞、箱子和管道同样按所在的面统一隐藏。
- **注意**：KeyLight 跟随相机，位于前上方，背对相机的面基本不会把阴影投到可见面上。即便如此，仍需目视确认轮廓边缘没有缺失。
- **预期**：三角形数大约减半（等轴视角下 255k 降到约 130k），Opaque 和阴影 Pass 的顶点负载同步下降。在 Compatibility 渲染器上，这项收益会叠加到额外的灯光 Pass 上。

#### OPT-09 ~~不绘制被墙体覆盖的核心格面板~~（暂缓）
- **已确认当前不可行**：墙体模型不能完全覆盖下面的核心格面板，直接跳过会露出空洞。
- **后续可选**：在 OPT-10 重做模型时，为"墙体下方的格子"做一个简化面板变体，只保留墙体遮不住的边缘部分（第三个 MultiMesh），或者调整墙体底座让它完全覆盖面板。这样仍可节省重度关卡约 60–80k 三角形，但需要美术参与，归入 P2。

#### OPT-10 模型减面，并为各档位准备 LOD
- 在 Blender（`assets/blend/clockwork_assets.blend`）中为 `core_cell` 和 `obstacle_block` 制作低模版本，目标为 **≤ 300 三角形**，倒角细节改用法线贴图表现；`piston_base` 的目标为 ≤ 1,200 三角形。
- 导入已开启 `generate_lods=true`。按档位提高 `rendering/mesh_lod/lod_change/threshold_pixels`（Medium 设 2，Low 设 4），让自动 LOD 真正发挥作用。
- **预期**：结合 OPT-08，游戏中三角形数降到 **< 60k**，满足 Android 的预算。

#### OPT-11 阴影参数按档位调整（A6）
- `directional_shadow_max_distance` 从 25 降到约 18（按 `camera.distance + 板子半径` 动态设置更好），提高阴影纹素密度。
- 阴影图集尺寸：`rendering/lights_and_shadows/directional_shadow/size` 桌面设为 2048，`size.mobile` 和 `size.web` 设为 1024。
- **阴影作为设置中的独立开关**（见 4.3）：Low 档默认关闭 KeyLight 阴影，Medium/High 档默认开启，玩家可以随时覆盖。关闭时可以用烘焙进贴图的 AO，或在墙体底部放一块简单的接触阴影贴片来弥补。
- **预期**：桌面显存约减少 48 MB；Compatibility 渲染器上省掉一整次阴影 Pass 和一次额外的灯光 Pass（这是 Web 端最大的单项收益）。

#### OPT-12 3D 分辨率缩放 + 帧率上限（移动端必需）
- 3D 分辨率缩放：`rendering/scaling_3d/scale.mobile = 0.75`（Mobile 渲染器可使用 FSR1），`scale.web = 0.75`。Low 档设为 0.6。UI 仍保持原生分辨率（`canvas_items` 拉伸模式不受影响）。
- **保留** `vsync=1` 和 `low_processor_mode=true`（基准测试中关闭它们只是为了测量）。Android 默认 `Engine.max_fps = 60`，设置中提供"高刷新率"选项。
- 验证静止画面是否真的停止重绘：在 low processor 模式下，主菜单和游戏静止时 `frames_drawn` 应当停止增长。DebugMenu 和 godot_ai 的 `_process` 不应导致持续重绘。
- **预期**：在 1080×2400 的手机上，3D 像素数降为原来的 56%（0.75²）；静止画面功耗接近于零。

#### OPT-13 设置界面模糊降级（对应基准发现 #9）
- `blur.gdshader` 每帧都要拷贝全屏 back buffer 并生成 mipmap。设置界面打开期间相机交互已被禁用，3D 画面是静止的，因此：
  - High 档保持现状。
  - Medium 和 Low 档改为纯色半透明遮罩（`ColorRect`，alpha 约 0.6），不使用 `hint_screen_texture`。
- **预期**：移动端每帧节省一次全屏拷贝和一条 mip 链的带宽。

### 3.3 P1 — CPU 与脚本优化

#### OPT-14 `rebuild_dynamic()` 改为增量更新 + 对象池（对应基准发现 #7、A11）
- 活塞、箱子、直管、弯头都使用对象池（参考 `LevelThumbnailRenderer._acquire_from_pool` 的写法），回收时只设 `visible=false` 并禁用 `ClickArea`。
- 动画结束后不再全量重建，只根据 `event` 更新被推动的物体以及当前活塞的管道。撤销、重做、重置操作可以继续走全量路径，但也使用对象池。
- 每个弯头实例缓存自己的 `elbow_reveal` 材质，不再每次动画都 `new()`（A10）。
- **预期**：每步约 0.53 ms 的重建开销降到 < 0.1 ms；Web 端不再频繁创建和销毁 Jolt 物理体。

#### OPT-15 `VirtualLevelGrid._update_visible` 优化（对应基准发现 #6）
- `setup()` 时为当前关卡包预先生成 `PackedStringArray` 形式的关卡 ID，循环中不再调用 `GameCatalog.level_id()`（目前每帧 38 次 `String.format`）。
- 缓存上一次的 `first_idx` / `last_idx`：范围没变时跳过绑定循环，也不调用 `prune_requests`。
- **预期**：`_update_visible` 从 0.16 ms 降到 < 0.03 ms/帧。

#### OPT-16 音效
- 启动时对全部 SFX 调用 `AudioServer.register_stream_as_sample()`（Web 端使用 Sample 播放模式），避免首次播放时卡顿（基准中 `_play` 约 0.49 ms/次）。
- 短音效（< 1 s）可以改用 WAV + QOA/IMA-ADPCM 压缩以降低解码 CPU；`level_complete` 和 `par_bonus` 保留 OGG。需要先在 Android 上实测再决定。
- 验证 Web Sample 模式下 `pitch_scale` 的表现（`play_extend` 依赖变调）。

### 3.4 P2 — Web 和 Android 专项

| 编号 | 项目 | 说明 |
| :--- | :--- | :--- |
| ~~OPT-17~~ | ~~Web 纹理格式~~ | **取消**：暂不考虑移动浏览器，保持 `for_mobile=false` |
| OPT-18 | Web 引擎体积 | 自定义编译导出模板：`optimize=size`、`lto=full`，关闭不用的模块（如 `text_server_adv` → `fb`，前提是界面只有英文）。**GitHub Pages 只提供 gzip（不支持 brotli，也不能自定义响应头）**，所以缩小 WASM 本身更重要。预计 WASM 体积可减少 30–50% |
| OPT-19 | Web 多线程 | **保持 `variant/thread_support=false`**。GitHub Pages 无法设置 COOP/COEP 响应头；虽然 PWA 选项 `ensure_cross_origin_isolation_headers=true` 可以用 Service Worker 注入这两个头，但首次访问需要刷新一次，且会影响跨域资源加载，**不推荐**。另外：已开启的 PWA 可以缓存引擎文件，缓解 GitHub Pages 默认只缓存 10 分钟的问题 |
| OPT-20 | Android 构建 | 只保留 arm64（已是如此）；可选开启 Gradle 构建以启用 `compress_native_libraries`；在 Vulkan 回退到 GLES3 的设备上自动使用 Low 档 |
| OPT-21 | 动态降级 | `QualityManager` 统计最近 120 帧的 p90 帧时间，连续超出预算 3 秒就降一档（只降不升，或在设置中手动恢复）；可选接入 Android 热状态（Thermal API，需要插件） |
| OPT-22 | 主菜单背景 | Low 档主菜单只渲染一帧 3D 后冻结（截图作为背景），或者直接使用静态图 |

---

## 4. 分级画质系统（QualityManager）

建议新增 autoload `src/core/quality_manager.gd`，启动时决定初始档位，并在设置界面中提供"画质：自动 / 低 / 中 / 高"选项。档位只提供**默认值**；阴影和环境光照可以在设置中单独覆盖（见 4.3）。

### 4.1 初始档位判定

```text
rendering_method = RenderingServer.get_current_rendering_method()
if OS.has_feature("web"):
    tier = MEDIUM           # 只支持桌面浏览器
elif OS.has_feature("android"):
    tier = LOW  if rendering_method == "gl_compatibility" else MEDIUM
else:
    tier = HIGH
```

### 4.2 档位参数表

| 参数 | High（Windows / Forward+） | Medium（Android Vulkan / Web 桌面） | Low（Android GLES3 / 降级） |
| :--- | :--- | :--- | :--- |
| SSAO | 开（可选） | —（渲染器不支持） | — |
| KeyLight 阴影（**可在设置中覆盖**） | 默认开，2048 | 默认开，1024 | **默认关**（开启时 1024） |
| `scaling_3d/scale` | 1.0 | 0.75（Mobile 渲染器用 FSR1） | 0.6 |
| MSAA 3D | 关 / 2x | 2x（Tile GPU 上开销低） | 关 |
| 环境光照（**可在设置中覆盖**） | Sky（静态，OPT-01） | Sky（静态，`radiance_size=32`） | **默认简化**：环境光改为 Color，不使用 Sky |
| 设置界面模糊 | 着色器模糊 | 纯色遮罩 | 纯色遮罩 |
| LOD 阈值（像素） | 1 | 2 | 4 |
| 缩略图尺寸 / 每帧数量 | 192 / 1 | 160 / 1 | 128 / 每 2 帧 1 张 |
| 缩略图池大小 | 48 | 36 | 24 |
| 帧率上限 | 跟随 VSync | 60 | 60（可选 30） |
| 主菜单 3D 背景 | 实时 | 实时 | 冻结一帧 |

### 4.3 设置界面中的可选项（玩家覆盖）

| 设置项 | 选项 | 存储键（`SaveManager`） | 生效方式 | 适用平台 |
| :--- | :--- | :--- | :--- | :--- |
| 画质 | 自动 / 低 / 中 / 高 | `settings/quality_tier` | 应用整套档位默认值 | 全平台 |
| 阴影 | 跟随画质 / 开 / 关 | `settings/shadows` | `KeyLight.shadow_enabled` | 全平台 |
| 环境光照 | 跟随画质 / 标准（Sky）/ 简化（纯色） | `settings/ambient_mode` | 切换 `Environment.ambient_light_source` 与 `reflected_light_source` | 全平台 |
| SSAO | 开 / 关 | `settings/ssao_enabled`（已有） | 仅在 Forward+ 下显示 | 仅 Windows |

- 选"跟随画质"时使用档位默认值；玩家手动选择后，这一项不再受档位切换和动态降级（OPT-21）影响。
- 缩略图舞台（`level_thumbnail_stage.tscn`）固定使用无阴影 + 纯色环境光，不跟随这些设置（保证缩略图风格统一、成本最低）。

### 4.4 project.godot 的特性标签覆盖（静态默认值）

```ini
[rendering]
lights_and_shadows/directional_shadow/size=2048
lights_and_shadows/directional_shadow/size.mobile=1024
lights_and_shadows/directional_shadow/size.web=1024
scaling_3d/scale.mobile=0.75
scaling_3d/scale.web=0.75
scaling_3d/mode.mobile=1          ; FSR1（Mobile 渲染器）
mesh_lod/lod_change/threshold_pixels.mobile=2.0
mesh_lod/lod_change/threshold_pixels.web=2.0
```

---

## 5. 实施路线

```mermaid
flowchart LR
    P0["阶段 0<br/>目标设备补测基线"] --> P1["阶段 1<br/>P0 快速修复<br/>OPT-01~07"]
    P1 --> P2["阶段 2<br/>几何与 GPU<br/>OPT-08~13"]
    P2 --> P3["阶段 3<br/>CPU 与脚本<br/>OPT-14~16"]
    P3 --> P4["阶段 4<br/>QualityManager<br/>和平台专项<br/>OPT-17~22"]
    P4 --> V["回归测试<br/>三平台验收"]
```

| 阶段 | 内容 | 预估工作量 | 风险 |
| :--- | :--- | :--- | :--- |
| **0** | 在 Android 中端机（Vulkan）、一台 GLES3 回退设备、桌面核显机器的 Chrome（以 GitHub Pages 实际部署的地址测试）上，跑同样的 R1–R9 场景（复用基准报告中的 `_bench_main` 方法，把 JSON 输出到 `user://`）。同时用 Android GPU Inspector 或 Perfetto、Chrome DevTools Performance 面板采集数据 | 1–2 天 | 低 |
| **1** | OPT-01~07 | 1–2 天 | 低（OPT-03 需要重写缩略图渲染器，约占一半工作量） |
| **2** | OPT-08、OPT-10~13（OPT-09 暂缓） | 3–5 天（其中模型减面需要美术参与） | 中：按面裁剪和模型减面需要目视回归 |
| **3** | OPT-14~16 | 2–3 天 | 中：增量重建需要撤销/重做/重置、跨面推动等用例覆盖（`tests/` 中已有可复用的测试） |
| **4** | QualityManager、Web/Android 专项 | 3–4 天 | 中：OPT-18 需要搭建自定义模板的编译环境 |

---

## 6. 验证方案与验收标准

### 6.1 回归方法
- **桌面**：完全复用 [performance_benchmark.md](file:///d:/Users/sms/Desktop/Repos/clockwork/docs/performance_benchmark.md) §2 的双轨方法（Release 300 帧 + MCP Profiler），以便与 R1–R9 / S1–S9 直接对比。
- **Android**：导出 Release APK，`adb` 安装后运行基准场景，用 `adb logcat` 或 `user://` 中的 JSON 收集数据；GPU 数据用 AGI（Adreno/Mali 计数器）；连续 10 分钟游玩记录温度和频率曲线。Debug APK 可以通过远程调试使用 MCP Profiler 获取各函数的耗时拆解。
- **Web**：部署到 GitHub Pages（可用独立分支或 Actions 自动部署），用 Chrome DevTools Performance 面板（关注 Main 线程长任务和 GPU 栏）记录数据；记录首次加载体积（Network 面板，gzip 传输大小）、二次加载（PWA 缓存命中）和 JS heap。Firefox 和 Edge 各做一次冒烟测试。
- **视觉回归**：每个档位截取 6 个固定视角（等轴视角 + 6 个面），与优化前对比。重点检查按面裁剪后的轮廓边缘和关闭阴影后的效果。

### 6.2 验收标准

| 场景 | 指标 | 当前（桌面实测） | 桌面目标 | Android 中端目标 | Web 桌面目标 |
| :--- | :--- | ---: | ---: | ---: | ---: |
| R4 旋转相机 | `Setup Sky` GPU | 0.1753 ms | ≤ 0.01 ms | 旋转与静止帧时间差 < 10% | 同左 |
| R3 重度静止 | 三角形/帧 | 254,986 | < 130k（OPT-08）/ < 60k（加上 OPT-10） | < 60k | < 120k |
| R7 选关滚动 | Wall 最长帧 | 6.468 ms | < 2 ms | < 33 ms | < 33 ms |
| R7 选关滚动 | 额外显存 | +71 MB | < +10 MB | < +10 MB | < +10 MB |
| R8 选关静止 | 主视口 3D GPU | ~0.6 ms | ≈ 0 | ≈ 0 | ≈ 0 |
| R9 活塞动画 | CPU 最长帧（排除首帧） | 1.417 ms | < 0.5 ms | < 8 ms | < 8 ms |
| R9 首次操作 | 单帧尖峰 | 1,007.8 ms | < 20 ms | < 50 ms | < 100 ms |
| 静止画面 | 每秒重绘帧数（low processor 模式开启） | — | 0 | 0 | 0 |
| 体积 | PCK / Web 首次下载 | 9.4 MB / — | −1 MB | APK < 60 MB | < 25 MB（gzip） |
| 设置项 | 阴影 / 环境光照切换 | — | 即时生效，重启后保留 | 同左 | 同左 |

---

## 7. 已确认决策与剩余风险

### 7.1 已确认决策（2026-12-29）

| # | 问题 | 决策 | 对方案的影响 |
| :--- | :--- | :--- | :--- |
| 1 | `LevelSelect` 是否不透明 | **改为完全不透明** | OPT-02：`Backdrop` alpha 改为 1.0，并设置 `disable_3d` |
| 2 | 能否接受关闭阴影或使用纯色环境光 | **可以接受，但应作为设置中的可选项** | 新增 4.3 设置项：阴影、环境光照；档位只决定默认值 |
| 3 | Web 是否支持移动浏览器 | **暂不考虑** | 取消 OPT-17；Web 只按桌面浏览器设定预算，归入 Medium 档 |
| 4 | 托管平台 | **GitHub Pages** | OPT-19 保持单线程；OPT-18 按 gzip 评估体积；利用 PWA 缓存 |
| 5 | 墙体能否完全覆盖核心格面板 | **目前不能** | OPT-09 暂缓，降为 P2，并入 OPT-10 的模型重做 |

### 7.2 剩余风险

1. 共享 `World3D` 的多视口缩略图池（OPT-03）需要先做原型，验证在 Compatibility 渲染器下 `UPDATE_ONCE` 渲染后纹理内容能否保留（理论上可以，但需实测）。
2. 现有基准中 R9 的 1 s 尖峰尚未确定原因。如果不是着色器编译导致的，OPT-06 可能无效，需要按 §3.1 中的方法继续定位。
3. 由于 OPT-09 暂缓，Android 的三角形预算（< 60k）主要依赖 OPT-08（按面裁剪）和 OPT-10（模型减面）。如果模型减面推迟，Android Medium 档的三角形数约为 130k，需要靠 LOD 阈值和 3D 分辨率缩放来补偿。
4. 在 GitHub Pages 上，单线程 Web 导出的音频与渲染共用主线程，选关快速滚动时可能出现音频爆音。需要在阶段 0 中确认。

---

## 8. 执行结果与 Release 实测对比（2026-12-29）

### 8.1 已落地的优化项

- **OPT-01**：`scenes/main.tscn` 三盏 `DirectionalLight3D` 设为 `sky_mode = 1`（`LIGHT_ONLY`），`Sky` 使用 `PROCESS_MODE_INCREMENTAL` + `RADIANCE_SIZE_64`（中/低档 `32`）。
- **OPT-02**：`scenes/ui/level_select.tscn` `Backdrop` alpha 改为 `1.0`；`main_controller.gd` 在选关界面设置 `get_viewport().disable_3d = true`。
- **OPT-03**：重写 `src/ui/level_thumbnail_renderer.gd`，改为共享单一 `World3D` 的 `SubViewport` 池（`ViewportTexture` + `UPDATE_ONCE` + LRU 复用），完全消除 `get_image()` GPU→CPU 回读；`level_thumbnail_stage.tscn` 移除 `ProceduralSkyMaterial`、关闭阴影与 MSAA。
- **OPT-04**：`main_controller.gd` 增加 1.5s 存档防抖（`Timer`），并在 `APPLICATION_PAUSED` / `FOCUS_OUT` / `WM_CLOSE_REQUEST` 与 Web `pagehide` / `visibilitychange` 时立即落盘。
- **OPT-05**：`export_presets.cfg` 全预设排除 `addons/godot_ai/*, assets/audio/sfx/*.wav`；`addons/debug_menu/debug_menu.gd` 在非 Debug 构建下直接 `queue_free()`。实测 Release 自动加载中 `DebugMenu=false`、`_mcp_game_helper=false`、`QualityManager=true`。
- **OPT-06**：Windows Desktop 与 Android 预设启用 `shader_baker/enabled=true`。
- **OPT-07**：仅在 `forward_plus` 渲染器下显示并应用 `SSAO` 开关。
- **OPT-08**：`src/view/board_view_3d.gd` 将核心格与墙体拆分为 6 个面的 `MultiMeshInstance3D`（共 12 个），随 `OrbitCameraRig.camera_moved` 信号剔除背对相机的面（点积阈值 `-0.25`）。
- **OPT-11**：`KeyLight.directional_shadow_max_distance` 从 `25.0` 降至 `18.0`；`project.godot` 配置阴影图集桌面 `2048`、Android/Web `1024`。
- **OPT-12**：`project.godot` 配置 `scaling_3d/scale.mobile=0.75`、`scaling_3d/scale.web=0.75`、`scaling_3d/mode.mobile=1`（FSR1）、`lod_change/threshold_pixels`；Android/Web 默认 `Engine.max_fps = 60`。
- **OPT-14**：`BoardView3D` 对箱子、活塞、目标点、直管与弯头实施对象池复用，并缓存弯头 `elbow_reveal` `ShaderMaterial`。
- **OPT-15**：`VirtualLevelGrid` 在 `setup()` 预计算 `_level_ids` 并缓存 `first_idx`/`last_idx`，滚动范围未变时跳过重绑。
- **OPT-16**：`SfxPlayer` 在 Web 端启动时调用 `AudioServer.register_stream_as_sample()`。
- **QualityManager**：新增 autoload `src/core/quality_manager.gd`，并在 `settings_overlay.tscn` 的 Video 页签增加 Quality / Shadows / Ambient Lighting 可选项。
- *(注：核实 `settings_overlay.tscn` 当前未使用 `blur.gdshader`，已为纯色半透明 `ColorRect`，无需额外降级 OPT-13。)*

### 8.2 单元测试验证

- `tests/test_core.gd`：**453 checks, 0 failures**
- `tests/test_view_math.gd`：**955 checks, 0 failures**

### 8.3 Release 导出包实测对比（VSync 关闭，300 帧/场景，Windows D3D12）

- **Release PCK 体积**：`9.40 MB` → **`7.63 MB`**（**−1.77 MB / −18.8%**）

| 场景 | FPS (前 → 后) | Wall Avg ms (前 → 后) | GPU Avg ms (前 → 后) | 三角形数 (前 → 后) | Draw Calls (前 → 后) | VRAM MB (前 → 后) | Wall Max ms (前 → 后) |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **R1 MainMenu Idle** | 1205.7 → **1851.8 (+53.6%)** | 0.829 → **0.540** | 0.600 → **0.394** | 236,518 → **127,942** | 78 → 99 | 215.5 → **120.4** | 3.302 → **1.163** |
| **R2 Gameplay Light Idle** | 1618.9 → **1910.8 (+18.0%)** | 0.618 → **0.523** | 0.533 → **0.394** | 235,884 → **127,308** | 82 → 103 | 215.9 → **120.8** | 1.611 → **1.417** |
| **R3 Gameplay Heavy Idle** | 1577.9 → **1902.8 (+20.6%)** | 0.634 → **0.526** | 0.555 → **0.428** | 254,986 → **146,410** | 79 → 108 | 215.9 → **120.8** | 1.062 → 1.100 |
| **R4 Gameplay Heavy Orbiting** | 990.2 → **1890.4 (+90.9%)** | 1.010 → **0.529** | 0.899 → **0.425 (−52.7%)** | 254,738 → **153,582** | 77 → 117 | 215.9 → **120.8** | 1.597 → **1.025** |
| **R5 Settings Overlay** | 1453.3 → **1517.6 (+4.4%)** | 0.688 → **0.659** | 0.603 → **0.564** | 256,364 → **147,788** | 101 → 130 | 217.1 → **122.1** | 1.045 → **0.825** |
| **R6 Heavy (SSAO Off)** | 2014.9 → **2039.7 (+1.2%)** | 0.496 → **0.490** | 0.416 → **0.339** | 254,986 → **146,410** | 79 → 108 | 217.1 → **122.1** | 0.735 → 1.206 |
| **R7 LevelSelect Scroll+Thumb** | 445.7 → **817.1 (+83.3%)** | 2.244 → **1.224 (−45.5%)** | 0.635 → **0.039 (−93.9%)** | 508,292 → **131,280** | 239 → **121** | 284.0 → **214.2** | 6.468 → 6.596 |
| **R8 LevelSelect Cached Idle** | 1301.2 → **2650.0 (+103.7%)** | 0.768 → **0.377** | 0.675 → **0.050 (−92.6%)** | 263,444 → **8,856** | 157 → **90** | 283.8 → **214.2** | 0.973 → 1.470 |
| **R9 Piston Animation** | 248.4 → 267.6\* | p50: 0.648 → **0.536** | 0.575 → **0.434** | 246,340 → **137,764** | 97 → 123 | 284.1 → **214.4** | 1007.8 → 950.8\* |

- **纹理显存**：`R1` `154.1 → 58.4 MB`（**−62.1%**），`R7` `200.9 → 95.1 MB`（**−52.7%**）。
- **R9 单帧尖峰仍存在**（`1007.8 → 950.8 ms`，`cpu.p50 = 0.147 ms`、`cpu.p99 = 0.256 ms`）：说明即使启用 `shader_baker/enabled=true`，首次触发活塞操作仍有约 0.95 s 阻塞，需单独排查（候选：首次 WASAPI 音频设备初始化 / 首次 OGG 解码）。
- **后续可选收紧项**：
  1. `LevelSelect` 打开后 VRAM 从 `120.8 MB` 升至 `214.2 MB`（`+93.4 MB`），因为 Forward+ 下 `SubViewport` 池最多分配 48 个 HDR/Depth 缓冲。可将桌面 `HIGH` 档池大小从 `48` 调至 `24–30` 或默认 `128–160px`。
  2. `OPT-10`：在 Blender 中对 `core_cell.glb` / `obstacle_block.glb` 减面（目前仍占约 82% 三角形）。
  3. 排查 `R9` 约 `950 ms` 的首帧尖峰。
  4. 在 Android 真机和 GitHub Pages 桌面浏览器上补测。
