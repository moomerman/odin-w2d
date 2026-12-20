// Null window backend: no OS window, no GPU surface and no OS events.
//
// Used by init_headless for tests and CI. The renderer sees a nil surface
// and draws every frame into its offscreen target, so drawing, readback
// (read_pixels, save_screenshot) and render textures work as usual; nothing
// is ever shown. Input comes from the engine's inject_* procs, or, to test
// how the engine treats window input, from push_event.
//
// `scale` stands in for a display's backing scale factor: the framebuffer is
// the logical size multiplied by it, so HiDPI code paths can be exercised on
// any machine.

package window_null

import "base:runtime"
import "core:slice"
import "core:strings"

import core "../../core"

@(private = "file")
state: struct {
	width:     int,
	height:    int,
	scale:     f32,
	on_resize: proc(),
	events:    [dynamic]core.Event,
	clipboard: string, // stands in for the system's
	cursor:    Cursor_State,
	cursors:   [dynamic]Cursor_Image, // handle N is cursors[N - 1]
}

// What the null window shows as its cursor, for tests: whether it is
// visible, and the system shape or the custom cursor (custom != 0) set last.
Cursor_State :: struct {
	visible: bool,
	system:  core.System_Cursor,
	custom:  core.Cursor_Handle,
}

// A custom cursor as the null window was given it: a copy of its pixels.
Cursor_Image :: struct {
	pixels:        []u8,
	width, height: int,
	hot_x, hot_y:  int,
	live:          bool, // false once destroyed
}

// The cursor shown now.
cursor_state :: proc() -> Cursor_State {
	return state.cursor
}

// A custom cursor's image, while it lives.
cursor_image :: proc(handle: core.Cursor_Handle) -> (image: Cursor_Image, ok: bool) {
	if handle == 0 || int(handle) > len(state.cursors) {return}
	image = state.cursors[handle - 1]
	return image, image.live
}

// Returns a Window_Backend vtable for a window that does not exist.
backend :: proc(scale: f32 = 1) -> core.Window_Backend {
	state.scale = scale > 0 ? scale : 1
	return core.Window_Backend {
		init = null_init,
		shutdown = null_shutdown,
		poll_events = null_poll_events,
		get_surface = null_get_surface,
		get_framebuffer_size = null_get_framebuffer_size,
		get_window_size = null_get_window_size,
		get_events = null_get_events,
		set_cursor_visible = null_set_cursor_visible,
		set_system_cursor = null_set_system_cursor,
		create_cursor = null_create_cursor,
		set_custom_cursor = null_set_custom_cursor,
		destroy_cursor = null_destroy_cursor,
		set_window_mode = null_set_window_mode,
		get_clipboard = null_get_clipboard,
		set_clipboard = null_set_clipboard,
	}
}

// Change the logical size, as a user resizing a window would. Calls the
// engine's resize callback when the size changes.
resize :: proc(width, height: int) {
	if width == state.width && height == state.height {
		return
	}
	state.width = width
	state.height = height
	if state.on_resize != nil {
		state.on_resize()
	}
}

// Queue an event as if the OS had delivered it to the window: the engine
// receives it from get_events at the start of the next frame.
push_event :: proc(event: core.Event) {
	append(&state.events, event)
}

@(private = "file")
null_init :: proc(width, height: int, _: string, on_resize: proc()) {
	state.width = width
	state.height = height
	state.on_resize = on_resize
	state.cursor = {
		visible = true,
	}
}

@(private = "file")
null_shutdown :: proc() {
	delete(state.events)
	delete(state.clipboard)
	for image in state.cursors {delete(image.pixels)}
	delete(state.cursors)
	state = {}
}

// Never asks to close; headless programs end with the engine's quit().
@(private = "file")
null_poll_events :: proc() -> bool {
	return true
}

// No surface: the renderer treats nil as "always draw offscreen".
@(private = "file")
null_get_surface :: proc(_: rawptr) -> rawptr {
	return nil
}

@(private = "file")
null_get_framebuffer_size :: proc() -> (width: u32, height: u32) {
	return u32(f32(state.width) * state.scale + 0.5), u32(f32(state.height) * state.scale + 0.5)
}

@(private = "file")
null_get_window_size :: proc() -> (width: u32, height: u32) {
	return u32(state.width), u32(state.height)
}

@(private = "file")
null_get_events :: proc() -> []core.Event {
	result := state.events[:]
	clear(&state.events) // the slice stays valid until the next push_event
	return result
}

@(private = "file")
null_set_cursor_visible :: proc(visible: bool) {
	state.cursor.visible = visible
}

@(private = "file")
null_set_system_cursor :: proc(cursor: core.System_Cursor) {
	state.cursor.system = cursor
	state.cursor.custom = 0
}

@(private = "file")
null_create_cursor :: proc(pixels: []u8, width, height, hot_x, hot_y: int) -> core.Cursor_Handle {
	if width <= 0 || height <= 0 || len(pixels) < width * height * 4 {return 0}
	image := Cursor_Image {
		pixels = slice.clone(pixels[:width * height * 4]),
		width  = width,
		height = height,
		hot_x  = hot_x,
		hot_y  = hot_y,
		live   = true,
	}
	for slot, i in state.cursors {
		if !slot.live {
			delete(slot.pixels)
			state.cursors[i] = image
			return core.Cursor_Handle(i + 1)
		}
	}
	append(&state.cursors, image)
	return core.Cursor_Handle(len(state.cursors))
}

@(private = "file")
null_set_custom_cursor :: proc(handle: core.Cursor_Handle) {
	if _, ok := cursor_image(handle); !ok {return}
	state.cursor.custom = handle
}

@(private = "file")
null_destroy_cursor :: proc(handle: core.Cursor_Handle) {
	if _, ok := cursor_image(handle); !ok {return}
	if state.cursor.custom == handle {
		state.cursor.custom = 0
		state.cursor.system = .Default
	}
	image := &state.cursors[handle - 1]
	delete(image.pixels)
	image^ = {}
}

@(private = "file")
null_set_window_mode :: proc(_: core.Window_Mode) {}

// A clipboard of its own, so code that copies and pastes can be tested
// with no window.
@(private = "file")
null_get_clipboard :: proc(allocator: runtime.Allocator) -> string {
	return strings.clone(state.clipboard, allocator)
}

@(private = "file")
null_set_clipboard :: proc(text: string) {
	delete(state.clipboard)
	state.clipboard = strings.clone(text)
}
