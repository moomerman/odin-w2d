package engine

import "core"
import "core:image"
import "core:log"
import "core:strings"
import "core:unicode/utf8"

@(private = "file")
MOUSE_BUTTON_COUNT :: len(core.Mouse_Button)

@(private = "file")
KEY_COUNT :: int(max(core.Key)) + 1

@(private = "package")
Input_State :: struct {
	mouse_pos:                Vec2,
	mouse_delta:              Vec2,
	scroll_delta:             Vec2,
	scroll_delta_no_momentum: Vec2,
	mouse_held:               [MOUSE_BUTTON_COUNT]bool,
	mouse_went_down:          [MOUSE_BUTTON_COUNT]bool,
	mouse_went_up:            [MOUSE_BUTTON_COUNT]bool,
	mouse_deferred_up:        [MOUSE_BUTTON_COUNT]bool,
	key_held:                 [KEY_COUNT]bool,
	key_went_down:            [KEY_COUNT]bool,
	key_went_up:              [KEY_COUNT]bool,
	key_repeated:             [KEY_COUNT]bool,
	// The text typed this frame, UTF-8 (see get_text_input).
	text:                     [dynamic]u8,
	// Files dropped on the window this frame (owned), and where.
	dropped:                  [dynamic]string,
	drop_pos:                 Vec2,
	// Gamepad snapshots. The backend fills `gamepads_curr` each frame; `gamepads_prev`
	// holds the previous frame so the accessors can derive went-down / went-up edges.
	gamepads_curr:            [core.MAX_GAMEPADS]core.Gamepad_State,
	gamepads_prev:            [core.MAX_GAMEPADS]core.Gamepad_State,
	// Set by init_gamepad. The gamepad subsystem is opt-in, so games that never
	// touch a gamepad don't pay its startup cost (~hundreds of ms on some platforms).
	gamepad_active:           bool,
	// Events queued by the inject_* procs, applied at the start of the next
	// frame after the window backend's own events.
	injected:                 [dynamic]core.Event,
	inject_pos:               Vec2, // pointer position after the queued events
	// W2D_SCRIPT_ONLY: drop the window's keyboard and mouse events, so only
	// the script (and inject_*) drive the game.
	ignore_window_events:     bool,
}

@(private = "package")
input: Input_State

// Process input events from the window backend. Called once per frame
// before the user's frame callback.
@(private = "package")
process_input :: proc() {
	// Clear per-frame state.
	input.mouse_delta = {}
	input.scroll_delta = {}
	input.scroll_delta_no_momentum = {}
	input.mouse_went_down = {}
	input.mouse_went_up = {}
	input.key_went_down = {}
	input.key_went_up = {}
	input.key_repeated = {}
	resize(&input.text, 0)
	clear_dropped()

	// Apply deferred mouse-up events from the previous frame. If a new
	// down event arrives this frame it will cancel the defer below.
	for btn in 0 ..< MOUSE_BUTTON_COUNT {
		if input.mouse_deferred_up[btn] {
			input.mouse_deferred_up[btn] = false
			input.mouse_held[btn] = false
			input.mouse_went_up[btn] = true
		}
	}

	// Drain events from the window backend, then any injected ones. Closing
	// and resizing the window are not events, so they work either way.
	window_events := ctx.window.get_events()
	if !input.ignore_window_events {
		for event in window_events {
			apply_event(event)
		}
	}
	for event in input.injected {
		apply_event(event)
		// inject_file_drop's copies: apply_event made its own.
		if drop, is_drop := event.(core.File_Drop_Event); is_drop {
			for path in drop.paths {delete(path)}
			delete(drop.paths)
		}
	}
	// (the builtin clear is shadowed by the engine's own clear proc)
	resize(&input.injected, 0)
	automation_record_frame() // W2D_RECORD

	// macOS trackpads can deliver DOWN+UP in the same event batch when the
	// user clicks, then send a sustained DOWN ~500ms later once the OS
	// confirms a hold/drag. When both fire in the same frame, keep held
	// true and defer the UP to the next frame, so a click that starts and ends
	// within one frame is still seen as held for that frame.
	for btn in 0 ..< MOUSE_BUTTON_COUNT {
		if input.mouse_went_down[btn] && input.mouse_went_up[btn] {
			input.mouse_held[btn] = true
			input.mouse_went_up[btn] = false
			input.mouse_deferred_up[btn] = true
		}
	}

	// Poll gamepads once the subsystem has been activated by first use. Keep last
	// frame's snapshot so the went-down / went-up accessors can diff against it.
	if input.gamepad_active {
		input.gamepads_prev = input.gamepads_curr
		ctx.gamepad.poll(&input.gamepads_curr)
	}
}


@(private = "file")
apply_event :: proc(event: core.Event) {
	automation_record_event(event) // W2D_RECORD
	switch e in event {
	case core.Mouse_Move_Event:
		input.mouse_pos = e.pos
		input.mouse_delta += e.delta
	case core.Mouse_Button_Event:
		input.mouse_pos = e.pos
		btn := int(e.button)
		if e.down {
			input.mouse_held[btn] = true
			input.mouse_went_down[btn] = true
			input.mouse_deferred_up[btn] = false
		} else {
			input.mouse_held[btn] = false
			input.mouse_went_up[btn] = true
		}
	case core.Mouse_Scroll_Event:
		input.scroll_delta += e.delta
		if !e.momentum {
			input.scroll_delta_no_momentum += e.delta
		}
	case core.Key_Event:
		k := int(e.key)
		if e.down {
			if e.repeat {
				input.key_repeated[k] = true
			} else {
				input.key_went_down[k] = true
			}
			input.key_held[k] = true
		} else {
			input.key_held[k] = false
			input.key_went_up[k] = true
		}
	case core.Text_Event:
		if is_text_char(e.char) {
			bytes, n := utf8.encode_rune(e.char)
			append(&input.text, ..bytes[:n])
		}
	case core.File_Drop_Event:
		input.mouse_pos = e.pos
		input.drop_pos = e.pos
		for path in e.paths {append(&input.dropped, strings.clone(path))}
	}
}

@(private = "file")
clear_dropped :: proc() {
	for path in input.dropped {delete(path)}
	resize(&input.dropped, 0)
}

// A character that can be typed: not a control character, a surrogate, or
// one of the private-use codes macOS gives function and arrow keys.
@(private = "package")
is_text_char :: proc(r: rune) -> bool {
	switch r {
	case 0 ..< 0x20, 0x7f ..< 0xa0, 0xd800 ..= 0xdfff, 0xe000 ..= 0xf8ff:
		return false
	}
	return r <= utf8.MAX_RUNE
}

@(private = "package")
input_shutdown :: proc() {
	delete(input.injected)
	input.injected = nil
	delete(input.text)
	input.text = nil
	clear_dropped()
	delete(input.dropped)
	input.dropped = nil
}


//------------//
// PUBLIC API //
//------------//

// Get the current mouse position in window coordinates.
get_mouse_position :: proc() -> Vec2 {
	return input.mouse_pos
}

// The files dropped on the window this frame, as full paths, in the order
// the OS gave them: usually empty. Valid until the next frame. Desktop
// only (a browser gives no paths); headless, only inject_file_drop's.
get_dropped_files :: proc() -> []string {
	return input.dropped[:]
}

// Where the pointer was when this frame's files were dropped (window
// coordinates).
get_drop_position :: proc() -> Vec2 {
	return input.drop_pos
}

// Get the mouse movement delta since the last frame.
get_mouse_delta :: proc() -> Vec2 {
	return input.mouse_delta
}

// Get the scroll wheel delta since the last frame, in wheel steps: one
// notch of a mouse wheel is 1 on every platform, and trackpads give
// fractions. Positive Y = up/away from user, positive X = right.
// Set include_momentum to false to ignore OS-generated inertia events
// (macOS trackpad/Magic Mouse momentum scrolling).
get_scroll_delta :: proc(include_momentum: bool = true) -> Vec2 {
	return include_momentum ? input.scroll_delta : input.scroll_delta_no_momentum
}

// Returns true if the mouse button was pressed this frame.
mouse_button_went_down :: proc(button: Mouse_Button) -> bool {
	return input.mouse_went_down[int(button)]
}

// Returns true if the mouse button was released this frame.
mouse_button_went_up :: proc(button: Mouse_Button) -> bool {
	return input.mouse_went_up[int(button)]
}

// Returns true if the mouse button is currently held down.
mouse_button_is_held :: proc(button: Mouse_Button) -> bool {
	return input.mouse_held[int(button)]
}

// Returns true if the key was pressed this frame (ignores repeats).
key_went_down :: proc(key: Key) -> bool {
	return input.key_went_down[int(key)]
}

// Returns true if the key was released this frame.
key_went_up :: proc(key: Key) -> bool {
	return input.key_went_up[int(key)]
}

// Returns true if the key is currently held down.
key_is_held :: proc(key: Key) -> bool {
	return input.key_held[int(key)]
}

// Returns true if the key was pressed this frame, or the OS repeated it
// because it is held: what a text field wants for Backspace or the arrows.
key_pressed :: proc(key: Key) -> bool {
	return input.key_went_down[int(key)] || input.key_repeated[int(key)]
}

// The text typed this frame, UTF-8, in order: the characters the keyboard
// layout produced (Shift, AltGr and dead keys applied). Empty most frames.
// Valid until the next frame. Use the key procs for Backspace, Return and
// the arrows, which are not text.
get_text_input :: proc() -> string {
	return string(input.text[:])
}

//-----------//
// CLIPBOARD //
//-----------//

// The system clipboard's text, "" if it holds none (allocated with
// `allocator`). On the web it is the text of the user's last paste
// (Ctrl/Cmd+V or the browser's Paste), available the frame the paste's
// keys arrive: browsers give a page the clipboard no other way. Headless,
// the clipboard is the program's own.
get_clipboard_text :: proc(allocator := context.temp_allocator) -> string {
	if ctx.window.get_clipboard == nil {return ""}
	return ctx.window.get_clipboard(allocator)
}

// Put `text` on the system clipboard. On the web this needs a secure
// context (https or localhost); the page keeps the text either way, so
// get_clipboard_text returns it until the next paste.
set_clipboard_text :: proc(text: string) {
	if ctx.window.set_clipboard != nil {ctx.window.set_clipboard(text)}
}

//---------//
// GAMEPAD //
//---------//

// Initialize the gamepad subsystem. Opt-in (like init_audio) so games that
// don't use a gamepad pay none of its startup cost. Call this once, before
// `run()`. Until it is called, the gamepad queries below report no
// controllers and vibration is a no-op.
init_gamepad :: proc() {
	if input.gamepad_active {
		return
	}
	input.gamepad_active = true
	ctx.gamepad.init()
}

// Shut down the gamepad subsystem and release any open controllers. Optional —
// the engine also does this automatically on exit if init_gamepad was called.
shutdown_gamepad :: proc() {
	if !input.gamepad_active {
		return
	}
	ctx.gamepad.shutdown()
	input.gamepad_active = false
}

// Returns true if a controller is connected in the given slot (0..3).
// Out-of-range slots return false.
is_gamepad_connected :: proc(gamepad: Gamepad_Index) -> bool {
	if gamepad < 0 || gamepad >= core.MAX_GAMEPADS {
		return false
	}
	return input.gamepads_curr[gamepad].connected
}

// Returns the human-readable name of the controller in the given slot, or ""
// if the slot is empty or out of range. The string is valid until the next frame.
get_gamepad_name :: proc(gamepad: Gamepad_Index) -> string {
	if gamepad < 0 || gamepad >= core.MAX_GAMEPADS {
		return ""
	}
	return input.gamepads_curr[gamepad].name
}

// Returns true if the gamepad button was pressed this frame.
gamepad_button_went_down :: proc(gamepad: Gamepad_Index, button: Gamepad_Button) -> bool {
	if gamepad < 0 || gamepad >= core.MAX_GAMEPADS {
		return false
	}
	return(
		input.gamepads_curr[gamepad].button_held[button] &&
		!input.gamepads_prev[gamepad].button_held[button] \
	)
}

// Returns true if the gamepad button was released this frame.
gamepad_button_went_up :: proc(gamepad: Gamepad_Index, button: Gamepad_Button) -> bool {
	if gamepad < 0 || gamepad >= core.MAX_GAMEPADS {
		return false
	}
	return(
		!input.gamepads_curr[gamepad].button_held[button] &&
		input.gamepads_prev[gamepad].button_held[button] \
	)
}

// Returns true if the gamepad button is currently held down.
gamepad_button_is_held :: proc(gamepad: Gamepad_Index, button: Gamepad_Button) -> bool {
	if gamepad < 0 || gamepad >= core.MAX_GAMEPADS {
		return false
	}
	return input.gamepads_curr[gamepad].button_held[button]
}

// Returns the value of an analog axis. Sticks range -1..1 (negative = left/up),
// triggers range 0..1. Disconnected or out-of-range slots return 0.
get_gamepad_axis :: proc(gamepad: Gamepad_Index, axis: Gamepad_Axis) -> f32 {
	if gamepad < 0 || gamepad >= core.MAX_GAMEPADS {
		return 0
	}
	return input.gamepads_curr[gamepad].axes[axis]
}

// Set the rumble motor intensities (0..1) for a controller. `left` drives the
// low-frequency (heavy) motor, `right` the high-frequency (light) motor.
// `duration` is in seconds; 0 means "until changed" (refresh by calling each
// frame). No-op for empty or out-of-range slots, or backends without rumble,
// which today is every desktop (GLFW has none); the web has it.
set_gamepad_vibration :: proc(gamepad: Gamepad_Index, left, right: f32, duration: f32 = 0) {
	ctx.gamepad.set_vibration(gamepad, left, right, duration)
}

// Show the OS cursor: whichever one was set last, system or custom.
show_cursor :: proc() {
	ctx.window.set_cursor_visible(true)
}

// Hide the OS cursor.
hide_cursor :: proc() {
	ctx.window.set_cursor_visible(false)
}

// Show a system cursor shape, or a custom cursor made with create_cursor or
// load_cursor:
//
//     w.set_cursor(.Pointer)
//     w.set_cursor(sword_cursor)
set_cursor :: proc {
	set_system_cursor,
	set_cursor_image,
}

// Show a system cursor shape.
set_system_cursor :: proc(cursor: System_Cursor) {
	ctx.window.set_system_cursor(cursor)
}

// Show a custom cursor made with create_cursor or load_cursor. A zero
// Cursor (one that failed to be made, or was destroyed) changes nothing.
set_cursor_image :: proc(cursor: Cursor) {
	if cursor.handle == 0 {return}
	ctx.window.set_custom_cursor(cursor.handle)
}

// A custom OS cursor: an image the platform draws at the pointer, so it
// moves with no lag, made once and then shown with set_cursor as often as
// you like.
Cursor :: struct {
	handle:       core.Cursor_Handle, // 0: no cursor
	width:        int, // in the image's pixels, after scaling
	height:       int,
	hot_x, hot_y: int, // the pixel that is the pointer's position
}

// Make a custom cursor from straight-alpha RGBA8 pixels (row 0 at the top),
// the same form load_texture takes. `hot_x, hot_y` is the pixel, in the
// unscaled image, that is the pointer's position: 0, 0 for an arrow
// pointing up-left, the middle for a crosshair. `scale` repeats each pixel
// that many times across and down, to show pixel art bigger with its edges
// kept sharp; the hot spot moves to the middle of its pixel's block
// (hot_x * scale + scale / 2).
//
// Size: the OS draws the image at one image pixel per point, so on a 2x
// (Retina) display macOS shows each pixel as a 2x2 block. 32x32 (after
// scale) works everywhere; browsers ignore cursors over 128x128.
//
// Returns a zero Cursor if the platform refuses the image (and always under
// a window backend with no cursor of its own). Free it with destroy_cursor.
create_cursor :: proc(
	pixels: []u8,
	width, height: int,
	hot_x: int = 0,
	hot_y: int = 0,
	scale: int = 1,
) -> Cursor {
	if width <= 0 || height <= 0 || len(pixels) < width * height * 4 {return {}}
	s := max(scale, 1)
	src := pixels[:width * height * 4]
	if s > 1 {
		src = scale_pixels(src, width, height, s)
	}
	defer if s > 1 {delete(src)}
	hx := clamp(hot_x, 0, width - 1) * s + s / 2
	hy := clamp(hot_y, 0, height - 1) * s + s / 2
	handle := ctx.window.create_cursor(src, width * s, height * s, hx, hy)
	if handle == 0 {return {}}
	return Cursor{handle = handle, width = width * s, height = height * s, hot_x = hx, hot_y = hy}
}

// Make a custom cursor from an encoded image (PNG, BMP or TGA), as
// create_cursor does from pixels.
load_cursor :: proc(bytes: []u8, hot_x: int = 0, hot_y: int = 0, scale: int = 1) -> Cursor {
	img, err := decode_image(bytes)
	if err != nil {
		log.errorf("[engine] failed to load cursor: %v", err)
		return {}
	}
	defer image.destroy(img)
	return create_cursor(img.pixels[:], img.width, img.height, hot_x, hot_y, scale)
}

// Free a custom cursor. If it is the cursor being shown, the Default
// system cursor shows instead.
destroy_cursor :: proc(cursor: ^Cursor) {
	if cursor.handle != 0 {
		ctx.window.destroy_cursor(cursor.handle)
	}
	cursor^ = {}
}

// Make a custom cursor from RGBA8 pixels and show it, in one call: for a
// cursor set once. Each call frees the cursor the call before made, so to
// switch between cursors, make them once with create_cursor instead.
set_custom_cursor :: proc(pixels: []u8, width, height: int, hot_x: int = 0, hot_y: int = 0) {
	previous := one_off_cursor
	one_off_cursor = create_cursor(pixels, width, height, hot_x, hot_y)
	set_cursor_image(one_off_cursor)
	destroy_cursor(&previous)
}

@(private = "file")
one_off_cursor: Cursor

// Each pixel repeated `scale` times across and down.
@(private = "file")
scale_pixels :: proc(pixels: []u8, width, height, scale: int) -> []u8 {
	out := make([]u8, width * height * scale * scale * 4)
	out_width := width * scale
	for y in 0 ..< height * scale {
		for x in 0 ..< out_width {
			src := ((y / scale) * width + x / scale) * 4
			dst := (y * out_width + x) * 4
			copy(out[dst:dst + 4], pixels[src:src + 4])
		}
	}
	return out
}

//-----------------//
// INPUT INJECTION //
//-----------------//
// Queue synthetic input, for scripted tests and demos. Works with any window
// backend (it is the only input there is under init_headless). Queued events
// are applied at the start of the next frame, exactly as if the OS had
// delivered them, so the went_down / went_up / is_held queries see them from
// that frame's frame proc onwards.

// Queue a key press (down = true) or release. A repeat is the OS repeating
// a held key: key_pressed sees it, key_went_down does not.
inject_key :: proc(key: Key, down: bool, repeat := false) {
	append(
		&input.injected,
		core.Event(core.Key_Event{key = key, down = down, repeat = repeat && down}),
	)
}

// Queue typed text: one text event per character, as a keyboard would send
// them. get_text_input returns it on the next frame. Only text: it presses
// no keys, so inject Backspace or Return with inject_key.
inject_text :: proc(text: string) {
	for r in text {
		append(&input.injected, core.Event(core.Text_Event{char = r}))
	}
}

// Queue files dropped on the window at `pos` (window coordinates), as if
// dragged from the desktop: get_dropped_files returns them on the next
// frame. The paths are copied.
inject_file_drop :: proc(paths: []string, pos: Vec2) {
	copies := make([]string, len(paths))
	for path, i in paths {copies[i] = strings.clone(path)}
	input.inject_pos = pos
	append(&input.injected, core.Event(core.File_Drop_Event{paths = copies, pos = pos}))
}

// Queue a pointer move to `pos` (window coordinates). The mouse delta is the
// distance from the pointer's previous position.
inject_mouse_move :: proc(pos: Vec2) {
	inject_mouse_move_delta(pos, pos - inject_pointer())
}

// A pointer move that reports `delta`, which need not be the change in
// position (relative motion). For scripts and their recordings.
@(private = "package")
inject_mouse_move_delta :: proc(pos: Vec2, delta: Vec2) {
	input.inject_pos = pos
	append(&input.injected, core.Event(core.Mouse_Move_Event{pos = pos, delta = delta}))
}

// Queue a mouse button press or release at the pointer's current position
// (move it first with inject_mouse_move).
inject_mouse_button :: proc(button: Mouse_Button, down: bool) {
	pos := inject_pointer()
	input.inject_pos = pos
	append(
		&input.injected,
		core.Event(core.Mouse_Button_Event{button = button, down = down, pos = pos}),
	)
}

// Queue a scroll of `delta` (positive Y = up) at the pointer's current position.
// `momentum` marks it as OS inertia scrolling, which
// get_scroll_delta(include_momentum = false) leaves out.
inject_scroll :: proc(delta: Vec2, momentum := false) {
	pos := inject_pointer()
	input.inject_pos = pos
	append(
		&input.injected,
		core.Event(core.Mouse_Scroll_Event{delta = delta, pos = pos, momentum = momentum}),
	)
}

// Where the pointer will be once the events queued so far have been applied.
@(private = "file")
inject_pointer :: proc() -> Vec2 {
	return len(input.injected) == 0 ? input.mouse_pos : input.inject_pos
}
