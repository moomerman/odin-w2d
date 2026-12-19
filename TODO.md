# TODO

What is still open. Items come from an API review (June 2026) comparing w2d
against raylib, Love2D, macroquad and Usagi, and from building The Bench
(Oct 2026). Shipped work is in `API.md`; it is listed under "Done" at the end
only so nobody re-plans it.

## Decisions

- **No public package split.** Usagi's `gfx.` / `input.` / `sfx.` namespaces are
  Lua tables — free to create. In Odin a public split costs import-cycle
  plumbing (shared engine `ctx` would move into `core/` and every subpackage
  imports it) and worse caller ergonomics (four import lines per game file vs
  `import w "w2d"`). The internal split (`core/`, `backend/`, `render/`,
  `audio/`, `window/`, `gamepad/`) already provides modularity where it pays
  off; the flat prefix-namespaced facade (`draw_*`, `key_*`, `set_audio_*`) is
  the Odin idiom (raylib bindings, karl2d, sokol-odin) and stays.
- **No engine-level "juice" features.** Usagi's effects module (hitstop, screen
  shake, flash, slow-mo), palettes, sprite-sheet conventions, and pause menu are
  framework opinions, not library features. A "juice" example showing screen
  shake via camera offset would cover the need.
- **No DLL-based hot reload for now.** State-preserving code reload
  (Zylinski's odin-raylib-hot-reload approach) requires the engine `ctx` to
  live in a host process with the game behind a proc table. Watch, rebuild and
  restart plus the in-process asset hot reload (shipped, `W2D_DEV`) gets most
  of the value.

## High priority — blocks whole categories of games

### Text input events + clipboard

There is no way to receive typed characters. Reconstructing text from
`key_went_down` breaks on shift, layouts, and IME. Needed for name entry, chat,
dev consoles, and the `ui` package's text fields.

- Rune stream à la raylib `GetCharPressed()` / Love2D `love.textinput`:
  `get_char_pressed :: proc() -> rune` (0 when queue empty), or a
  `get_typed_text :: proc() -> string` per-frame buffer.
- Backends: GLFW's char callback, web `keypress`/`beforeinput` on the canvas. Scripts
  (`W2D_SCRIPT` / `W2D_RECORD`) would need a `text` command.
- Clipboard: `get_clipboard_text() -> string`, `set_clipboard_text(text)`.
  GLFW has it natively; web is async (`navigator.clipboard`) so the getter may
  need to be best-effort/cached.

### Close handling for JS hosts and the window button

`quit()` shipped (desktop loop exits cleanly; web `step` shuts down once and
returns false). Still open:

- Export `@(export) request_quit :: proc "c" ()` so a JS host can stop the
  engine from a hook's `destroyed()`. `@(fini)` only fires when the wasm
  module is torn down, which never happens when a host merely unmounts the
  canvas, so today the rAF loop keeps running.
- Optional `set_close_callback` so games can intercept the window close
  button (unsaved-progress prompts).

### Window control

`Window_Backend` only takes the title at init and exposes `set_window_mode`.
Add:

- `set_window_title :: proc(title: string)`
- `set_window_size :: proc(width, height: int)`
- vsync toggle + target FPS / frame cap (raylib `SetTargetFPS`); at minimum
  document the current vsync behaviour
- focus / minimized queries (auto-pause), and possibly a focus-change callback
- window icon (lower priority; desktop only)
- **Live-resize rendering on macOS**: dragging a window edge enters AppKit's
  modal resize tracking loop, so `glfw.PollEvents` in `window/glfw` blocks
  the frame loop and the compositor stretches the last presented drawable
  (content squashes until release). Fix: render a frame from GLFW's
  framebuffer-size or window-refresh callback (both fire throughout the
  drag; the engine needs a "pump one frame" hook). For gap-free polish, set
  `CAMetalLayer.presentsWithTransaction = true` during live resize.

## Medium priority — common conveniences

### Text layout

`measure_text` and `get_font_metrics` exist, but every centred or wrapped
label is still caller code.

- Alignment (left/centre/right) on a `draw_text_aligned` or a param.
- Wrapped/bounded text (`draw_text_boxed(text, rect, ...)`) with a matching
  measure.
- Baseline-positioned drawing built on `get_font_metrics`.
- Letter spacing (HUD labels).
- Variable fonts render only their default instance: a weight parameter or a
  documented "ship static instances" rule.

### Soft shadows / SDF shapes

`draw_rounded_rect` is a triangle fan with hard edges. An SDF rounded-rect
shader would give anti-aliased edges and blurred drop shadows directly; today
a shadow is a baked 9-slice texture. The `ui` package wants the same
primitive.

### Scissor in camera space

`set_scissor_rect` takes window (logical) pixels; with a camera
(letterboxing) callers convert through `world_to_screen` by hand.

### Geometry / collision helpers

`examples/collisions` hand-rolls `aabb_intersects_aabb` and `get_overlap` —
a sign they belong in the library (raylib `CheckCollisionRecs`, Usagi
`util.rect_overlap`):

- `point_in_rect`, `point_in_circle`
- `rect_overlap(a, b) -> bool`, `rect_intersection(a, b) -> Rect`
- `circles_overlap`, `circle_rect_overlap`

### Touch input

We ship a web target; mouse events alone won't cut it on mobile browsers.
Touch events on the canvas mapped to a small API (`get_touch_count`,
`get_touch_position(index)`), with single-touch optionally aliased to mouse.

### Desktop gamepad rumble and IME

GLFW, the desktop window and gamepad backend, has no rumble and no IME
composition. Rumble could come back per OS beside it: XInput on Windows,
the GameController framework (`GCController.haptics`) on macOS. IME would
need GLFW's preedit API, if a release adds it, or native code per OS.

### Gamepad action mapping

The raw gamepad API shipped (desktop via GLFW, web via the Gamepad API). An
optional layer where one named action unions keyboard + gamepad buttons +
analog stick behind a single `pressed(action)` (Usagi's nicest input idea)
could be a separate file or an example.

## Worth considering — plays to the cross-platform pitch

### Save-data helper

On web there's no filesystem, only localStorage. A minimal
`save_data(key: string, bytes: []u8)` / `load_data(key: string) -> []u8`
mapping to the OS app-data dir on desktop and localStorage on web fits "one
codebase runs everywhere".

### Colour utilities

`fade(color, alpha)`, hex constructor, `color_from_hsv`. Tiny, but raylib
users will miss `Fade()` immediately.

### Audio link weight

`backend/backend_desktop.odin` imports miniaudio
unconditionally, so every game links the audio stack even if it never calls
`init_audio`. Odin forbids imports inside `when` blocks, so a
`#config(W2D_NO_AUDIO, false)` switch on the import itself won't work; it
would need a separate backend file selected by build tag, or a null audio
backend chosen at link time. (Headless runs need no null backend: miniaudio
runs there with no device, mixing one frame at a time for capture.)

### Video recording

Screenshots shipped (`save_screenshot`, `read_pixels`, `W2D_SCREENSHOT`).
Recording in dev mode would build on the same readback, encoding frames to
video.

### More automation

`W2D_HEADLESS` / `W2D_SCRIPT` / `W2D_RECORD` and `tests/` cover headless
screenshots and scripted input. Ideas not built:

- Comparing a screenshot against a golden image (the render tests check
  individual pixels instead).
- Dumping game-provided state alongside frames.
- Running `just test` in CI (needs a GPU runner, or a software adapter).

### Networking

`PHOENIX_CHANNELS.md` has research notes for a Phoenix Channels client
(`vendor:curl` WebSocket on desktop, browser `WebSocket` on web). Nothing is
built yet.

## Dev tooling: `w2d` CLI

Usagi-inspired (`init` / `dev` / `export`), adapted for a compiled language.
The enabling pieces have shipped: the asset registry (`register_assets`,
`load_*_from_file`) and dev-mode hot reload of textures, shaders, audio
and data files (not fonts) (`-define:W2D_DEV=true`, see `assets.odin`). A project
template is being gathered in `tools/cli/init_template`, but there is no CLI
program yet.

### `w2d dev` (watch-rebuild-restart)

1. `odin build . -define:W2D_DEV=true -debug -o:none -out:.w2d/game`
2. Run the child; inherit stdout/stderr so `fmt.println` debugging works.
3. Watch `*.odin` via mtime polling (~200 ms; no fs-watcher in core, and
   polling tens of files is invisible — FSEvents/inotify is a later
   optimization).
4. On change: rebuild. **If the compile fails, keep the old binary running
   and print the errors** — the game never dies because you saved mid-edit.
5. On success: SIGTERM the child (graceful, so `shutdown` runs), start the
   new one. If the child crashes, wait for the next save instead of respawn
   looping.

State across restarts: **v1 is restart-only, no preservation** (decided).
Optional save/restore hooks (engine calls them on SIGTERM/boot in dev mode;
user serializes a plain-data state struct) are a possible v2 — requires the
convention that asset handles are acquired in `init`, never persisted.

Web variant: wrap `build_web --serve` + rebuild-on-save + browser
auto-refresh (served page polls a `/build-id` endpoint).

### `w2d init`

Scaffold a project from `tools/cli/init_template`; the template is how the
conventions ship — users never read a conventions doc:

- `main.odin` with `init`/`frame`/`shutdown` stubs and asset loading by path
  (the template still imports the engine by relative path and has the
  registry call commented out)
- `assets/` directory registered with `register_assets`
- `justfile`, `ols.json`, `.gitignore`, a GitHub Actions build
- w2d dependency wired up (vendor/pin via the existing `.deps/` convention)

Only two conventions, neither enforced (break them and you just lose the dev
niceties): assets live under `assets/` and are loaded by path; game state is
one plain-data struct with handles acquired in `init`.

### `w2d export` (later)

- v1: host platform + web (web is mostly `build_web` already; single binary
  falls out of the asset registry).
- Full cross-platform matrix is real cross-compilation (native deps — GLFW on Linux,
  wgpu-native, miniaudio — need per-target prebuilt libs). Prebuilt dep
  archives per target, fetched on first use, if demand appears.

Build order: `dev` supervisor → `init` scaffold → export.

## API consistency

- `load_texture(bytes, width=0, height=0)` doing double duty for encoded
  images *and* raw pixels is magic; split out `load_texture_from_pixels`.
- `set_camera(Maybe(Camera))` takes nil to reset, but render textures,
  shaders, blend modes and scissor use paired `set_` / `reset_` procs. Pick
  one.
- A hot-reloaded texture that changes size leaves stale `width`/`height` in
  `Texture` copies held by the game. Today dev mode logs a warning; a
  `get_texture_size(tex)` that reads through the handle would fix it.

## Web / embedding notes

`js_get_framebuffer_size` and `js_get_window_size` read from
`id="wgpu-canvas"`, so the library is agnostic to the surrounding page.

- **Document the embedder caveat in the README**: when the canvas is sized
  purely via its `width`/`height` attributes (no CSS), `wgpuSurfaceConfigure`
  writes back `canvas.width/height`, which also grows the displayed CSS size —
  a feedback loop where each frame configures the surface bigger than the
  last. Embedders should pin the canvas's display size with CSS (e.g.
  `style="width: 640px; height: 400px"`); the bundled template already does
  this implicitly via `width: 100%; height: 100%` against a fixed-size body.
- **`ResizeObserver` instead of window resize**: `js_size_callback` is wired
  to `window.resize`, which misses anything that resizes the canvas without
  resizing the window (parent layout change, sidebar toggle, devtools
  docking). A `ResizeObserver` on `#wgpu-canvas` is the correct trigger.
- **Configurable selector**: hardcoding `#wgpu-canvas` blocks two w2d
  instances on one page (or just a different id). Pass the selector through
  `core.Window_Backend.init` and store it in module state. Not needed yet.
- **Offset coords for embedded canvases**: viewport coords break hit-testing
  when the canvas isn't at viewport origin.
- **Event listener hygiene**: `js_init` adds window event listeners without
  storing identities; verify `js_shutdown` unhooks cleanly across multiple
  init/shutdown cycles so embedders that mount/unmount/re-mount don't
  accumulate listeners.

## Suggested order

1. **Text input + clipboard** — unblocks text fields everywhere
2. **Close handling** (`request_quit`) — small, fixes the web embedding leak
3. **Window control** — incremental backend additions
4. **`w2d dev` / `w2d init`** — the asset side is done
5. Medium-priority conveniences as they itch

## Done

Kept as one-liners so they aren't re-planned; details are in `API.md`.

- Camera, render textures, rotation on draw calls, scissor rect
- Transform stack, shape primitives (rounded rect, ellipse, polygon, polyline,
  Bézier, arc, gradients), per-vertex colour quads, `draw_triangle`
- Gamepad input, desktop (GLFW) and web (Gamepad API)
- Blend modes (`Alpha`, `Additive`, `Multiply`), premultiplied alpha end to end
- Per-texture filter and wrap modes
- Sprite flipping via negative source width/height, documented and tested
- Fragment-only shaders
- `get_font_metrics`
- Asset registry, path loaders, dev-mode hot reload
- Screenshot and pixel readback, `save_render_texture`
- `quit()`, input injection (`inject_*`), headless mode (`init_headless`)
- Automation: `W2D_HEADLESS`, `W2D_SCRIPT`, `W2D_FRAMES`, `W2D_SCREENSHOT`,
  `W2D_RECORD`, `W2D_SCRIPT_ONLY`; `just test` and `just shot`
- Per-frame camera / render-target limit documented in `API.md`
