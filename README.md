# w2d

A 2D game development library for [Odin](https://odin-lang.org/) using WebGPU (wgpu-native). One codebase runs on desktop (macOS, Linux, Windows) and web (WASM).

## Quick start

```odin
package main

import w "../.."

main :: proc() {
    w.init(1280, 720, "My Game")
    w.run(init, frame, shutdown)
}

init :: proc() {
    // Load textures, fonts, audio here
}

frame :: proc(dt: f32) {
    w.clear(w.LIGHT_BLUE)
    w.draw_rect({50, 50, 200, 100}, w.RED)
    w.draw_text("Hello!", {60, 60}, 32)
    w.present()
}

shutdown :: proc() {}
```

## Build

```bash
odin run examples/hello                            # Desktop
odin run tools/build_web -- examples/hello         # Web (WASM)
odin run tools/build_web -- examples/hello --serve # Web + dev server
```

## Features

- **Drawing** — rectangles, lines, circles, triangles, rounded rects, ellipses, polygons, polylines, Béziers, arcs, gradients, textures (PNG/BMP/TGA), sub-region blitting and flipping, tinting, nine-slice
- **Textures** — per-texture filter (nearest/linear) and wrap (clamp/repeat/mirror) modes
- **Transforms** — a push/pop transform stack applied on the CPU (no flush), composing with the camera; text follows too
- **Camera, render textures, scissor and blend modes** — alpha, additive and multiply
- **Text** — TTF font loading via fontstash, measurement, font metrics, outlined text, default embedded font
- **Input** — keyboard (went down/up/held), mouse (position, delta, buttons, scroll), gamepads (desktop and web), system and custom cursors, and `inject_*` for synthetic input
- **Audio** — load/play/pause/stop, volume/pan/pitch, buses, spatial audio, looping, sounds made in code (`load_audio_from_samples`), and headless capture for tests
- **Shaders** — custom WGSL shaders (full or fragment-only) with automatic uniform parsing and hot-swapping
- **Assets** — compile-time embedded registry; dev builds read from disk and hot-reload textures, shaders, audio and raw data files
- **Readback** — `read_pixels`, `save_screenshot`, `save_render_texture`
- **Headless and automation** — `init_headless` for tests; `W2D_HEADLESS`, `W2D_SCRIPT`, `W2D_RECORD`, `W2D_SCREENSHOT` and `W2D_AUDIO_CAPTURE` drive any game with no window and no code changes (see `API.md`)
- **Cross-platform** — desktop (GLFW + wgpu) and web (JS canvas + wgpu + Web Audio)
- **Stats** — built-in FPS, frame time, draw calls, quad count overlay via `draw_stats()`

## API overview

### Lifecycle

```
init(width, height, title)
init_headless(width, height, scale?, frame_time?)
run(init_proc, frame_proc, shutdown_proc)
quit()
get_frame_time() -> f32
get_time() -> f64
get_screen_size() -> (int, int)
get_stats() -> Stats
```

### Drawing

```
clear(color)
present()
draw_rect(rect, color)
draw_rect_outline(rect, thickness, color)
draw_line(from, to, thickness, color)
draw_rounded_rect(rect, radius, color)        // + outline, ellipse, polygon, polyline, bezier, arc
draw_rect_gradient_v(rect, top, bottom)       // + _h, draw_quad, draw_circle_gradient
push_transform(translate, rotation?, scale?, origin?) / pop_transform()
draw_texture(texture, pos, tint?)
draw_texture_rect(texture, src, dst, tint?)
draw_texture_nine_slice(texture, src, margins, dst, tint?, scale?, edges?, middle?)
load_texture(bytes, width?, height?) -> Texture
update_texture(texture, data, x, y, w, h)
destroy_texture(&texture)
draw_stats()
```

### Text

```
load_font(ttf_bytes) -> Font
get_default_font() -> Font
draw_text(text, pos, size, color?)
draw_text_ex(font, text, pos, size, color?)
draw_text_outlined(text, pos, size, color, outline_color, outline_size)
measure_text(text, size) -> Vec2
get_font_metrics(font, size) -> (ascent, descent, line_height)
```

### Input

```
key_went_down(key) -> bool
key_went_up(key) -> bool
key_is_held(key) -> bool
get_mouse_position() -> Vec2
get_mouse_delta() -> Vec2
mouse_button_went_down(button) -> bool
mouse_button_went_up(button) -> bool
mouse_button_is_held(button) -> bool
get_scroll_delta() -> Vec2
gamepad_button_went_down/went_up/is_held(pad, button) -> bool
get_gamepad_axis(pad, axis) -> f32
inject_key / inject_mouse_move / inject_mouse_button / inject_scroll
show_cursor() / hide_cursor()
set_cursor(system_cursor or cursor)
create_cursor(pixels, width, height, hot_x, hot_y, scale) -> Cursor
load_cursor_from_file(path, hot_x, hot_y, scale) -> Cursor
destroy_cursor(&cursor)
set_custom_cursor(pixels, width, height, hot_x, hot_y)
```

### Audio

```
init_audio() -> bool
shutdown_audio()
load_audio(path, type?) -> Audio_Source
load_audio_from_bytes(data, type?) -> Audio_Source
load_audio_from_samples(samples, channels?, sample_rate?) -> Audio_Source
play_audio(source, params?) -> Audio_Instance
stop_audio(instance) / pause_audio(instance) / resume_audio(instance)
set_audio_volume/pan/pitch/looping/position(instance, value)
create_audio_bus(name) -> Audio_Bus
set_audio_bus_volume(bus, volume)
set_audio_listener_position(position)
```

### Shaders

```
load_shader(wgsl_source) -> Shader
set_shader_uniform(&shader, name, value)
set_shader(&shader) / reset_shader()
destroy_shader(&shader)
```

## Examples

| Example | What it shows |
|---------|--------------|
| `examples/hello` | Colored rectangles |
| `examples/shapes` | Shape primitives, gradients and the transform stack |
| `examples/texture` | PNG loading, raw pixel textures, sprite sheets |
| `examples/keyboard` | WASD movement, key states |
| `examples/mouse` | Cursor tracking, system/custom cursors, click detection |
| `examples/cursors` | Pixel-art cursors made in code with `create_cursor`, scaled, switched on hover |
| `examples/gamepad` | Sticks, buttons, triggers, hot-plug and rumble |
| `examples/text` | Font loading, measurement, outlined text |
| `examples/slug-text` | GPU Bézier text (Slug) beside the built-in text |
| `examples/audio` | Sound playback |
| `examples/shader` | Custom WGSL shader with uniforms |
| `examples/lighting` | Array uniforms, additive/multiply blend modes, failed-shader fallback |
| `examples/camera` | Pan, zoom and rotate |
| `examples/render_texture` | Drawing into an offscreen texture |
| `examples/scissor` | Clipping to a rectangle |
| `examples/screenshot` | Reading back a frame and saving a PNG |
| `examples/hotreload` | Asset registry and dev-mode hot reload |
| `examples/collisions` | Collision detection |
| `examples/navmesh` | Click to pathfind around obstacles |
| `examples/ui` | The `ui` package: toolbar with hover/click states |
| `examples/showcase` | Most features in one interactive scene |

`just example=shapes shot` renders any example headless and writes `build/shots/shapes.png`.

## Architecture

Backends are selected at compile time — your game code doesn't need to specify them:

- **Desktop** (macOS, Windows, Linux) — GLFW window and gamepads + wgpu renderer + miniaudio. GLFW is linked statically on macOS and Windows, so there is nothing to install; Linux needs the system libglfw, 3.4 or later (`libglfw3-dev` on Debian/Ubuntu: Ubuntu 24.04's is 3.3, too old)
- **Web** — JS canvas + wgpu renderer + Web Audio
- **Headless** — null window (offscreen target) + wgpu renderer, for tests and automation

Gamepads go through GLFW on desktop and the browser Gamepad API on web. GLFW maps controllers with SDL_GameControllerDB (Odin's copy, plus our own lines in `gamepad/glfw/mappings.txt`; `odin run tools/glfw_joysticks` makes one for a controller that maps wrongly). GLFW has no rumble, so `set_gamepad_vibration` does nothing on desktop.

The library is structured as:

```
engine (public API)  ->  core/ (shared types & interfaces)
                     ->  backend/ (platform wiring)
                     ->  window/{glfw,js,null}
                     ->  render/wgpu/
                     ->  audio/{miniaudio,webaudio}
                     ->  gamepad/{glfw,js}
```

## Known issues

### wgpu-native memory leak

Odin's vendor library ships wgpu-native v27.0.2.0 which has a [command encoder memory leak](https://github.com/gfx-rs/wgpu-native/issues/541) — internal cleanup is skipped every frame, causing steady memory growth (~3-4 MB/min).

This is fixed in v27.0.4.0. To upgrade:

1. Download the release for your platform from https://github.com/gfx-rs/wgpu-native/releases/tag/v27.0.4.0

2. Replace the library files in your Odin install:
   ```
   ~/.odin-install/<version>/vendor/wgpu/lib/wgpu-macos-aarch64-release/lib/libwgpu_native.a
   ~/.odin-install/<version>/vendor/wgpu/lib/wgpu-macos-aarch64-release/lib/libwgpu_native.dylib
   ```

3. Relax the version check in `~/.odin-install/<version>/vendor/wgpu/wgpu.odin` (around line 1699). Change:
   ```odin
   if v.xyz != BINDINGS_VERSION.xyz {
   ```
   to:
   ```odin
   if v.xy != BINDINGS_VERSION.xy {
   ```
   This allows the compatible patch release (27.0.4) to pass validation against the 27.0.2 bindings.
