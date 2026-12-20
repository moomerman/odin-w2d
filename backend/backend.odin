// Shared types for backend wiring. The build-tagged files in this package
// provide the platform-specific `default` proc.

package backend

import core "../core"
import window_null "../window/null"

Backends :: struct {
	window:   core.Window_Backend,
	renderer: core.Render_Backend,
	audio:    core.Audio_Backend,
	gamepad:  core.Gamepad_Backend,
}

// The platform's default backends with the window replaced by the null
// window backend: no OS window and no surface. See window/null.
headless :: proc(scale: f32) -> Backends {
	backends := default()
	backends.window = window_null.backend(scale)
	return backends
}

// Resize the headless window (no-op effect unless `headless` backends are in use).
headless_resize :: proc(width, height: int) {
	window_null.resize(width, height)
}

// Queue an event as if the OS had delivered it to the headless window, for
// tests of how the engine treats window input (as opposed to inject_*).
headless_push_event :: proc(event: core.Event) {
	window_null.push_event(event)
}

// The headless window's cursor: visible or not, and the system shape or
// custom cursor set last. For tests of cursor code.
headless_cursor_state :: proc() -> window_null.Cursor_State {
	return window_null.cursor_state()
}

// A custom cursor's image as the headless window was given it (after
// scaling, with its hot spot), while it lives.
headless_cursor_image :: proc(
	handle: core.Cursor_Handle,
) -> (
	image: window_null.Cursor_Image,
	ok: bool,
) {
	return window_null.cursor_image(handle)
}
