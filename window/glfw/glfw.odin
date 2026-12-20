#+build !js
// GLFW window backend for desktop platforms (macOS, Windows, Linux X11 and
// Wayland). Odin's vendor:glfw links GLFW statically on macOS and Windows,
// so this needs nothing installed there; Linux links the system libglfw.
//
// GLFW delivers input through callbacks during PollEvents; they append to
// `events`, which the engine drains with get_events each frame.

package window_glfw

import "base:runtime"
import "core:c"
import "core:fmt"
import "core:strings"

import "vendor:glfw"
import "vendor:wgpu"
import "vendor:wgpu/glfwglue"

import core "../../core"

@(private = "file")
window: glfw.WindowHandle

@(private = "file")
on_resize: proc()

@(private = "file")
events: [dynamic]core.Event

// The paths of dropped files, until the engine has had them: those not yet
// handed out with get_events, and those it got last time (freed next time).
@(private = "file")
drops, handed_drops: [dynamic][]string

@(private = "file")
odin_ctx: runtime.Context

@(private = "file")
last_mouse_pos: core.Vec2

@(private = "file")
have_mouse_pos: bool

// The cursor shown (nil: GLFW's default arrow), the system shapes made so
// far (each made once, on first use), and the custom cursors by handle
// (handle N is custom_cursors[N - 1]; nil once destroyed).
@(private = "file")
current_cursor: glfw.CursorHandle

@(private = "file")
system_cursors: [core.System_Cursor]glfw.CursorHandle

@(private = "file")
custom_cursors: [dynamic]glfw.CursorHandle

@(private = "file")
current_window_mode: core.Window_Mode

// The windowed position and size to return to from Fullscreen or Borderless.
@(private = "file")
windowed_rect: [4]c.int

// Returns a Window_Backend vtable for GLFW.
backend :: proc() -> core.Window_Backend {
	return core.Window_Backend {
		init = glfw_init,
		shutdown = glfw_shutdown,
		poll_events = glfw_poll_events,
		get_surface = glfw_get_surface,
		get_framebuffer_size = glfw_get_framebuffer_size,
		get_window_size = glfw_get_window_size,
		get_events = glfw_get_events,
		set_cursor_visible = glfw_set_cursor_visible,
		set_system_cursor = glfw_set_system_cursor,
		create_cursor = glfw_create_cursor,
		set_custom_cursor = glfw_set_custom_cursor,
		destroy_cursor = glfw_destroy_cursor,
		set_window_mode = glfw_set_window_mode,
		get_clipboard = glfw_get_clipboard,
		set_clipboard = glfw_set_clipboard,
	}
}

@(private = "file")
glfw_init :: proc(width, height: int, title: string, resize_cb: proc()) {
	on_resize = resize_cb
	odin_ctx = context

	glfw.SetErrorCallback(proc "c" (code: c.int, description: cstring) {
		context = odin_ctx
		fmt.eprintfln("[w2d] GLFW error %x: %s", code, description)
	})

	init_hints()
	if !glfw.Init() {
		desc, code := glfw.GetError()
		fmt.panicf("glfw.Init error %x: %s", code, desc)
	}

	// wgpu makes its own surface: no OpenGL context.
	glfw.WindowHint(glfw.CLIENT_API, glfw.NO_API)
	glfw.WindowHint(glfw.RESIZABLE, true)
	// High-DPI: on macOS the framebuffer is in pixels and the window in
	// points; on Windows and X11 this scales the window to the monitor.
	glfw.WindowHint(glfw.SCALE_FRAMEBUFFER, true)
	glfw.WindowHint(glfw.SCALE_TO_MONITOR, true)

	window = glfw.CreateWindow(
		c.int(width),
		c.int(height),
		strings.clone_to_cstring(title, context.temp_allocator),
		nil,
		nil,
	)
	if window == nil {
		desc, code := glfw.GetError()
		fmt.panicf("glfw.CreateWindow error %x: %s", code, desc)
	}

	glfw.SetFramebufferSizeCallback(window, proc "c" (_: glfw.WindowHandle, _, _: c.int) {
		context = odin_ctx
		if on_resize != nil {on_resize()}
	})
	glfw.SetWindowContentScaleCallback(window, proc "c" (_: glfw.WindowHandle, _, _: f32) {
		context = odin_ctx
		if on_resize != nil {on_resize()}
	})
	glfw.SetKeyCallback(window, key_callback)
	glfw.SetCharCallback(window, proc "c" (_: glfw.WindowHandle, codepoint: rune) {
		context = odin_ctx
		append(&events, core.Event(core.Text_Event{char = codepoint}))
	})
	glfw.SetDropCallback(window, proc "c" (_: glfw.WindowHandle, count: c.int, paths: [^]cstring) {
		context = odin_ctx
		copies := make([]string, int(count))
		for i in 0 ..< int(count) {copies[i] = strings.clone_from_cstring(paths[i])}
		append(&drops, copies)
		x, y := glfw.GetCursorPos(window)
		append(&events, core.Event(core.File_Drop_Event{paths = copies, pos = {f32(x), f32(y)}}))
	})
	glfw.SetMouseButtonCallback(window, mouse_button_callback)
	glfw.SetCursorPosCallback(window, proc "c" (_: glfw.WindowHandle, x, y: f64) {
		context = odin_ctx
		pos := core.Vec2{f32(x), f32(y)}
		delta := pos - last_mouse_pos if have_mouse_pos else core.Vec2{}
		last_mouse_pos = pos
		have_mouse_pos = true
		append(&events, core.Event(core.Mouse_Move_Event{pos = pos, delta = delta}))
	})
	glfw.SetScrollCallback(
		window,
		proc "c" (_: glfw.WindowHandle, dx, dy: f64) {
			context = odin_ctx
			// GLFW already reports steps: on macOS it divides trackpad points
			// by ten, as core.scroll_steps_from_points does.
			x, y := glfw.GetCursorPos(window)
			append(
				&events,
				core.Event(
					core.Mouse_Scroll_Event {
						delta = {f32(dx), f32(dy)},
						pos = {f32(x), f32(y)},
						momentum = scroll_is_momentum(),
					},
				),
			)
		},
	)

	momentum_init()

	x, y := glfw.GetWindowPos(window)
	windowed_rect = {x, y, c.int(width), c.int(height)}
	current_window_mode = .Windowed
}

// Init hints take effect only on the first glfw.Init, which may be the
// gamepad backend's (gamepad/glfw sets the same ones).
init_hints :: proc() {
	// GLFW would otherwise chdir into Contents/Resources when run from a
	// macOS .app bundle, moving relative asset paths.
	glfw.InitHint(glfw.COCOA_CHDIR_RESOURCES, 0)
}

@(private = "file")
glfw_shutdown :: proc() {
	delete(events)
	free_drops(&drops)
	free_drops(&handed_drops)
	delete(drops)
	delete(handed_drops)
	momentum_shutdown()
	for &cursor in system_cursors {
		if cursor != nil {glfw.DestroyCursor(cursor)}
		cursor = nil
	}
	for cursor in custom_cursors {
		if cursor != nil {glfw.DestroyCursor(cursor)}
	}
	delete(custom_cursors)
	custom_cursors = nil
	current_cursor = nil
	if window != nil {
		glfw.DestroyWindow(window)
		window = nil
	}
	glfw.Terminate()
}

@(private = "file")
glfw_poll_events :: proc() -> bool {
	glfw.PollEvents()
	return !glfw.WindowShouldClose(window)
}

@(private = "file")
glfw_get_surface :: proc(instance: rawptr) -> rawptr {
	return glfwglue.GetSurface(wgpu.Instance(instance), window)
}

@(private = "file")
glfw_get_events :: proc() -> []core.Event {
	// The paths of drops handed out last time: the engine has copied them.
	free_drops(&handed_drops)
	handed_drops, drops = drops, handed_drops
	result := events[:]
	clear(&events)
	return result
}

@(private = "file")
free_drops :: proc(list: ^[dynamic][]string) {
	for paths in list {
		for path in paths {delete(path)}
		delete(paths)
	}
	clear(list)
}

@(private = "file")
glfw_get_framebuffer_size :: proc() -> (width: u32, height: u32) {
	w, h := glfw.GetFramebufferSize(window)
	return u32(w), u32(h)
}

@(private = "file")
glfw_get_window_size :: proc() -> (width: u32, height: u32) {
	w, h := glfw.GetWindowSize(window)
	return u32(w), u32(h)
}

@(private = "file")
glfw_set_cursor_visible :: proc(visible: bool) {
	glfw.SetInputMode(window, glfw.CURSOR, glfw.CURSOR_NORMAL if visible else glfw.CURSOR_HIDDEN)
}

@(private = "file")
glfw_set_system_cursor :: proc(cursor: core.System_Cursor) {
	shape: c.int
	switch cursor {
	case .Default:
		shape = glfw.ARROW_CURSOR
	case .Text:
		shape = glfw.IBEAM_CURSOR
	case .Crosshair:
		shape = glfw.CROSSHAIR_CURSOR
	case .Pointer:
		shape = glfw.POINTING_HAND_CURSOR
	case .Resize_EW:
		shape = glfw.RESIZE_EW_CURSOR
	case .Resize_NS:
		shape = glfw.RESIZE_NS_CURSOR
	case .Resize_NWSE:
		shape = glfw.RESIZE_NWSE_CURSOR
	case .Resize_NESW:
		shape = glfw.RESIZE_NESW_CURSOR
	case .Move:
		shape = glfw.RESIZE_ALL_CURSOR
	case .Not_Allowed:
		shape = glfw.NOT_ALLOWED_CURSOR
	}
	// Some platforms lack a shape (GLFW reports CURSOR_UNAVAILABLE); keep
	// the current cursor then.
	if system_cursors[cursor] == nil {
		system_cursors[cursor] = glfw.CreateStandardCursor(shape)
	}
	show_cursor(system_cursors[cursor])
}

@(private = "file")
glfw_create_cursor :: proc(pixels: []u8, width, height, hot_x, hot_y: int) -> core.Cursor_Handle {
	if width <= 0 || height <= 0 || len(pixels) < width * height * 4 {return 0}
	image := glfw.Image {
		width  = c.int(width),
		height = c.int(height),
		pixels = raw_data(pixels),
	}
	cursor := glfw.CreateCursor(&image, c.int(hot_x), c.int(hot_y))
	if cursor == nil {return 0}
	for slot, i in custom_cursors {
		if slot == nil {
			custom_cursors[i] = cursor
			return core.Cursor_Handle(i + 1)
		}
	}
	append(&custom_cursors, cursor)
	return core.Cursor_Handle(len(custom_cursors))
}

@(private = "file")
glfw_set_custom_cursor :: proc(handle: core.Cursor_Handle) {
	show_cursor(custom_cursor(handle))
}

@(private = "file")
glfw_destroy_cursor :: proc(handle: core.Cursor_Handle) {
	cursor := custom_cursor(handle)
	if cursor == nil {return}
	if cursor == current_cursor {
		// GLFW reverts the window to its default arrow too.
		glfw.SetCursor(window, nil)
		current_cursor = nil
	}
	glfw.DestroyCursor(cursor)
	custom_cursors[handle - 1] = nil
}

@(private = "file")
custom_cursor :: proc(handle: core.Cursor_Handle) -> glfw.CursorHandle {
	if handle == 0 || int(handle) > len(custom_cursors) {return nil}
	return custom_cursors[handle - 1]
}

@(private = "file")
show_cursor :: proc(cursor: glfw.CursorHandle) {
	if cursor == nil || cursor == current_cursor {return}
	glfw.SetCursor(window, cursor)
	current_cursor = cursor
}

@(private = "file")
glfw_set_window_mode :: proc(mode: core.Window_Mode) {
	if mode == current_window_mode {return}

	// Remember where the window was, to come back to.
	if current_window_mode == .Windowed || current_window_mode == .Windowed_Fixed {
		x, y := glfw.GetWindowPos(window)
		w, h := glfw.GetWindowSize(window)
		windowed_rect = {x, y, w, h}
	}

	monitor := window_monitor()
	switch mode {
	case .Windowed, .Windowed_Fixed:
		glfw.SetWindowMonitor(
			window,
			nil,
			windowed_rect[0],
			windowed_rect[1],
			windowed_rect[2],
			windowed_rect[3],
			glfw.DONT_CARE,
		)
		glfw.SetWindowAttrib(window, glfw.DECORATED, 1)
		glfw.SetWindowAttrib(window, glfw.RESIZABLE, 1 if mode == .Windowed else 0)
	case .Fullscreen:
		vid := glfw.GetVideoMode(monitor)
		glfw.SetWindowMonitor(window, monitor, 0, 0, vid.width, vid.height, vid.refresh_rate)
	case .Borderless:
		vid := glfw.GetVideoMode(monitor)
		mx, my := glfw.GetMonitorPos(monitor)
		glfw.SetWindowMonitor(window, nil, mx, my, vid.width, vid.height, glfw.DONT_CARE)
		glfw.SetWindowAttrib(window, glfw.DECORATED, 0)
		glfw.SetWindowPos(window, mx, my)
		glfw.SetWindowSize(window, vid.width, vid.height)
	}

	current_window_mode = mode
}

// The monitor the window is mostly on (GLFW only tracks this for a
// fullscreen window), falling back to the primary one.
@(private = "file")
window_monitor :: proc() -> glfw.MonitorHandle {
	if m := glfw.GetWindowMonitor(window); m != nil {return m}
	wx, wy := glfw.GetWindowPos(window)
	ww, wh := glfw.GetWindowSize(window)
	cx, cy := wx + ww / 2, wy + wh / 2
	for m in glfw.GetMonitors() {
		mx, my := glfw.GetMonitorPos(m)
		vid := glfw.GetVideoMode(m)
		if cx >= mx && cx < mx + vid.width && cy >= my && cy < my + vid.height {
			return m
		}
	}
	return glfw.GetPrimaryMonitor()
}

@(private = "file")
glfw_get_clipboard :: proc(allocator: runtime.Allocator) -> string {
	return strings.clone(glfw.GetClipboardString(window), allocator)
}

@(private = "file")
glfw_set_clipboard :: proc(text: string) {
	glfw.SetClipboardString(window, strings.clone_to_cstring(text, context.temp_allocator))
}

@(private = "file")
key_callback :: proc "c" (_: glfw.WindowHandle, key, _, action, _: c.int) {
	context = odin_ctx
	k, ok := key_from_glfw(key).?
	if !ok {return}
	append(
		&events,
		core.Event(
			core.Key_Event{key = k, down = action != glfw.RELEASE, repeat = action == glfw.REPEAT},
		),
	)
}

@(private = "file")
mouse_button_callback :: proc "c" (_: glfw.WindowHandle, button, action, _: c.int) {
	context = odin_ctx
	btn: core.Mouse_Button
	switch button {
	case glfw.MOUSE_BUTTON_LEFT:
		btn = .Left
	case glfw.MOUSE_BUTTON_RIGHT:
		btn = .Right
	case glfw.MOUSE_BUTTON_MIDDLE:
		btn = .Middle
	case:
		return
	}
	x, y := glfw.GetCursorPos(window)
	append(
		&events,
		core.Event(
			core.Mouse_Button_Event {
				button = btn,
				down = action == glfw.PRESS,
				pos = {f32(x), f32(y)},
			},
		),
	)
}

// GLFW key tokens are physical keys named by their US-layout label, as
// core.Key is.
@(private = "file")
key_from_glfw :: proc(key: c.int) -> Maybe(core.Key) {
	switch key {
	case glfw.KEY_A ..= glfw.KEY_Z:
		return core.Key(u16(core.Key.A) + u16(key - glfw.KEY_A))
	case glfw.KEY_1 ..= glfw.KEY_9:
		return core.Key(u16(core.Key.Key_1) + u16(key - glfw.KEY_1))
	case glfw.KEY_0:
		return .Key_0
	case glfw.KEY_F1 ..= glfw.KEY_F12:
		return core.Key(u16(core.Key.F1) + u16(key - glfw.KEY_F1))

	case glfw.KEY_ENTER, glfw.KEY_KP_ENTER:
		return .Return
	case glfw.KEY_ESCAPE:
		return .Escape
	case glfw.KEY_BACKSPACE:
		return .Backspace
	case glfw.KEY_TAB:
		return .Tab
	case glfw.KEY_SPACE:
		return .Space

	case glfw.KEY_MINUS:
		return .Minus
	case glfw.KEY_EQUAL:
		return .Equals
	case glfw.KEY_LEFT_BRACKET:
		return .Left_Bracket
	case glfw.KEY_RIGHT_BRACKET:
		return .Right_Bracket
	case glfw.KEY_BACKSLASH:
		return .Backslash
	case glfw.KEY_SEMICOLON:
		return .Semicolon
	case glfw.KEY_APOSTROPHE:
		return .Apostrophe
	case glfw.KEY_GRAVE_ACCENT:
		return .Grave
	case glfw.KEY_COMMA:
		return .Comma
	case glfw.KEY_PERIOD:
		return .Period
	case glfw.KEY_SLASH:
		return .Slash

	case glfw.KEY_INSERT:
		return .Insert
	case glfw.KEY_HOME:
		return .Home
	case glfw.KEY_PAGE_UP:
		return .Page_Up
	case glfw.KEY_DELETE:
		return .Delete
	case glfw.KEY_END:
		return .End
	case glfw.KEY_PAGE_DOWN:
		return .Page_Down

	case glfw.KEY_RIGHT:
		return .Right
	case glfw.KEY_LEFT:
		return .Left
	case glfw.KEY_DOWN:
		return .Down
	case glfw.KEY_UP:
		return .Up

	case glfw.KEY_LEFT_CONTROL:
		return .Left_Ctrl
	case glfw.KEY_LEFT_SHIFT:
		return .Left_Shift
	case glfw.KEY_LEFT_ALT:
		return .Left_Alt
	case glfw.KEY_LEFT_SUPER:
		return .Left_Super
	case glfw.KEY_RIGHT_CONTROL:
		return .Right_Ctrl
	case glfw.KEY_RIGHT_SHIFT:
		return .Right_Shift
	case glfw.KEY_RIGHT_ALT:
		return .Right_Alt
	case glfw.KEY_RIGHT_SUPER:
		return .Right_Super
	}
	return nil
}
