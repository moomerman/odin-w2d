#+build !js
// GLFW gamepad backend for desktop platforms. GLFW reads joysticks itself
// (IOKit on macOS, XInput/DirectInput on Windows, evdev on Linux) and maps
// them with SDL_GameControllerDB to the same Xbox-style layout
// core.Gamepad_Button uses. GLFW has no rumble, so set_vibration does
// nothing.
//
// GLFW's built-in copy of the database is from 2021, and a mapping only
// applies to the exact GUID, which carries the controller's firmware
// version. So init loads the newer copy Odin ships with vendor:sdl3, and a
// controller with no mapping borrows one for the same vendor and product
// (see borrow_mapping), as SDL itself does.

package gamepad_glfw

import "core:c"
import "core:fmt"
import "core:strings"

import "vendor:glfw"

import core "../../core"

// Trigger value (0..1) above which the digital trigger button reads as pressed.
@(private = "file")
TRIGGER_BUTTON_THRESHOLD :: f32(0.5)

// The GLFW joystick id in each slot, or -1 for an empty slot. A joystick
// keeps its id while it stays connected, so a controller keeps its slot.
@(private = "file")
slots := [core.MAX_GAMEPADS]c.int{-1, -1, -1, -1}

// Name strings handed out in the last poll, valid until the next one.
@(private = "file")
names: [core.MAX_GAMEPADS]string

// A newer SDL_GameControllerDB than GLFW's built-in one (zlib licence).
@(private = "file")
MAPPINGS :: #load(ODIN_ROOT + "vendor/sdl3/gamecontrollerdb.txt", string)

// Mappings of our own, for controllers the database gets wrong, added after
// it so they win. tools/glfw_joysticks makes these lines.
@(private = "file")
OWN_MAPPINGS :: #load("mappings.txt", string)

// The database's name for this platform, as its platform: fields have it.
@(private = "file")
PLATFORM :: "Mac OS X" when ODIN_OS == .Darwin else "Windows" when ODIN_OS == .Windows else "Linux"

// Joysticks already tried in borrow_mapping, so a controller no mapping
// fits is looked up once, not every frame.
@(private = "file")
tried: [glfw.JOYSTICK_LAST + 1]bool

@(private = "file")
BUTTON_MAP := [core.Gamepad_Button]c.int {
	.South          = glfw.GAMEPAD_BUTTON_A,
	.East           = glfw.GAMEPAD_BUTTON_B,
	.West           = glfw.GAMEPAD_BUTTON_X,
	.North          = glfw.GAMEPAD_BUTTON_Y,
	.Left_Shoulder  = glfw.GAMEPAD_BUTTON_LEFT_BUMPER,
	.Right_Shoulder = glfw.GAMEPAD_BUTTON_RIGHT_BUMPER,
	.Left_Trigger   = -1, // from the axis
	.Right_Trigger  = -1,
	.Left_Stick     = glfw.GAMEPAD_BUTTON_LEFT_THUMB,
	.Right_Stick    = glfw.GAMEPAD_BUTTON_RIGHT_THUMB,
	.Dpad_Up        = glfw.GAMEPAD_BUTTON_DPAD_UP,
	.Dpad_Down      = glfw.GAMEPAD_BUTTON_DPAD_DOWN,
	.Dpad_Left      = glfw.GAMEPAD_BUTTON_DPAD_LEFT,
	.Dpad_Right     = glfw.GAMEPAD_BUTTON_DPAD_RIGHT,
	.Start          = glfw.GAMEPAD_BUTTON_START,
	.Select         = glfw.GAMEPAD_BUTTON_BACK,
	.Guide          = glfw.GAMEPAD_BUTTON_GUIDE,
}

backend :: proc() -> core.Gamepad_Backend {
	return core.Gamepad_Backend {
		init = gamepad_init,
		shutdown = gamepad_shutdown,
		poll = gamepad_poll,
		set_vibration = proc(_: core.Gamepad_Index, _, _: f32, _: f32) {},
	}
}

@(private = "file")
gamepad_init :: proc() {
	// init_gamepad may come before the window exists. glfw.Init does
	// nothing if GLFW is already initialized, and the window backend's
	// Terminate at exit covers both.
	// Same init hints as window/glfw: see init_hints there.
	glfw.InitHint(glfw.COCOA_CHDIR_RESOURCES, 0)
	_ = glfw.Init()
	if !glfw.UpdateGamepadMappings(strings.clone_to_cstring(MAPPINGS, context.temp_allocator)) {
		fmt.eprintln("[w2d] glfw.UpdateGamepadMappings failed")
	}
	if !glfw.UpdateGamepadMappings(
		strings.clone_to_cstring(OWN_MAPPINGS, context.temp_allocator),
	) {
		fmt.eprintln("[w2d] glfw.UpdateGamepadMappings failed for gamepad/glfw/mappings.txt")
	}
}

@(private = "file")
gamepad_shutdown :: proc() {
	for &slot, i in slots {
		slot = -1
		delete(names[i])
		names[i] = ""
	}
}

@(private = "file")
gamepad_poll :: proc(state: ^[core.MAX_GAMEPADS]core.Gamepad_State) {
	assign_slots()

	for jid, i in slots {
		s := &state[i]
		s^ = {}
		if jid < 0 {continue}
		gs: glfw.GamepadState
		if !glfw.GetGamepadState(jid, &gs) {continue}

		s.connected = true
		s.name = names[i]
		s.axes[.Left_X] = gs.axes[glfw.GAMEPAD_AXIS_LEFT_X]
		s.axes[.Left_Y] = gs.axes[glfw.GAMEPAD_AXIS_LEFT_Y]
		s.axes[.Right_X] = gs.axes[glfw.GAMEPAD_AXIS_RIGHT_X]
		s.axes[.Right_Y] = gs.axes[glfw.GAMEPAD_AXIS_RIGHT_Y]
		// GLFW triggers rest at -1; ours run 0..1.
		s.axes[.Left_Trigger] = (gs.axes[glfw.GAMEPAD_AXIS_LEFT_TRIGGER] + 1) / 2
		s.axes[.Right_Trigger] = (gs.axes[glfw.GAMEPAD_AXIS_RIGHT_TRIGGER] + 1) / 2

		for b in core.Gamepad_Button {
			if g := BUTTON_MAP[b]; g >= 0 {
				s.button_held[b] = gs.buttons[g] == glfw.PRESS
			}
		}
		s.button_held[.Left_Trigger] = s.axes[.Left_Trigger] > TRIGGER_BUTTON_THRESHOLD
		s.button_held[.Right_Trigger] = s.axes[.Right_Trigger] > TRIGGER_BUTTON_THRESHOLD
	}
}

// Free the slots of controllers that went away, then give each newly
// connected one the lowest free slot.
@(private = "file")
assign_slots :: proc() {
	for &jid, i in slots {
		if jid >= 0 && !glfw.JoystickIsGamepad(jid) {
			jid = -1
			delete(names[i])
			names[i] = ""
		}
	}
	for jid in c.int(glfw.JOYSTICK_1) ..= c.int(glfw.JOYSTICK_LAST) {
		if !glfw.JoystickPresent(jid) {
			tried[jid] = false
			continue
		}
		if !glfw.JoystickIsGamepad(jid) && !tried[jid] {
			tried[jid] = true
			borrow_mapping(jid)
		}
		if !glfw.JoystickIsGamepad(jid) || slot_of(jid) >= 0 {continue}
		free := slot_of(-1)
		if free < 0 {break}
		slots[free] = jid
		names[free] = strings.clone(glfw.GetGamepadName(jid))
	}
}

@(private = "file")
slot_of :: proc(jid: c.int) -> int {
	for s, i in slots {
		if s == jid {return i}
	}
	return -1
}

// Give a joystick with no mapping a copy of this platform's mapping for the
// same vendor and product, under its own GUID. A GUID is 16 bytes in hex:
// bus, vendor, product and version, each 16 bits little-endian and padded
// with zeros. Only the version (firmware) differs between copies of one
// controller, so match the rest, preferring the same bus (USB or Bluetooth).
@(private = "file")
borrow_mapping :: proc(jid: c.int) {
	guid := glfw.GetJoystickGUID(jid)
	if len(guid) != 32 {return}
	vendor_product := guid[8:20]
	best: string
	lines := strings.concatenate({MAPPINGS, "\n", OWN_MAPPINGS}, context.temp_allocator)
	for line in strings.split_lines_iterator(&lines) {
		if len(line) < 33 || line[0] == '#' || line[32] != ',' {continue}
		if !strings.contains(line, "platform:" + PLATFORM) {continue}
		if line[8:20] != vendor_product {continue}
		// Later lines win, so our own mappings beat the database's; but
		// a line on the same bus beats one on another.
		if best == "" || line[:4] == guid[:4] || best[:4] != guid[:4] {
			best = line
		}
	}
	if best == "" {
		fmt.eprintfln("[w2d] no gamepad mapping for %q (%s)", glfw.GetJoystickName(jid), guid)
		return
	}
	mapping := fmt.ctprintf("%s%s", guid, best[32:])
	if !glfw.UpdateGamepadMappings(mapping) {
		fmt.eprintfln("[w2d] glfw.UpdateGamepadMappings failed for %s", guid)
	}
}
