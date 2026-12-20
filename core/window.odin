package core

import "base:runtime"

// A custom cursor kept by the window backend. 0 is no cursor.
Cursor_Handle :: distinct u32

Window_Mode :: enum {
	Windowed, // Resizable window with title bar
	Windowed_Fixed, // Non-resizable window with title bar
	Fullscreen, // Exclusive fullscreen
	Borderless, // Borderless window covering the entire screen
}

// Window_Backend abstracts over different windowing libraries (SDL3, GLFW, JS).
// Each backend provides an implementation of these procedures.
Window_Backend :: struct {
	// Create the window with the given dimensions and title.
	// on_resize is called when the framebuffer size changes so the engine
	// can reconfigure the renderer.
	init:                 proc(width, height: int, title: string, on_resize: proc()),

	// Destroy the window and clean up platform resources.
	shutdown:             proc(),

	// Poll for window/input events. Returns false when the user has requested to close the window.
	poll_events:          proc() -> bool,

	// Create a GPU surface for the window. The instance and return value are
	// renderer-specific opaque pointers (e.g. wgpu.Instance / wgpu.Surface).
	get_surface:          proc(instance: rawptr) -> rawptr,

	// Get the framebuffer size in physical pixels.
	get_framebuffer_size: proc() -> (width: u32, height: u32),

	// Get the window size in logical pixels (points). On high-DPI displays
	// this differs from the framebuffer size by the scale factor.
	get_window_size:      proc() -> (width: u32, height: u32),

	// Return buffered input events since the last call, then clear the buffer.
	get_events:           proc() -> []Event,

	// Cursor control. Showing the cursor again shows whichever one was set
	// last, system or custom.
	set_cursor_visible:   proc(visible: bool),
	set_system_cursor:    proc(cursor: System_Cursor),

	// Custom cursors: made once from straight-alpha RGBA8 (row 0 at the
	// top) and kept by the backend until destroyed, so switching between
	// them costs nothing. create_cursor returns 0 if the platform refused
	// the image. Destroying the cursor being shown goes back to Default.
	create_cursor:        proc(pixels: []u8, width, height, hot_x, hot_y: int) -> Cursor_Handle,
	set_custom_cursor:    proc(cursor: Cursor_Handle),
	destroy_cursor:       proc(cursor: Cursor_Handle),

	// Window mode control.
	set_window_mode:      proc(mode: Window_Mode),

	// The system clipboard's text ("" if it holds none), allocated with
	// `allocator`, and setting it.
	get_clipboard:        proc(allocator: runtime.Allocator) -> string,
	set_clipboard:        proc(text: string),
}
