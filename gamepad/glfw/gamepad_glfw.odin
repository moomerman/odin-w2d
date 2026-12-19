#+build !js
// GLFW gamepad backend for desktop platforms. GLFW reads joysticks itself
// (IOKit on macOS, XInput/DirectInput on Windows, evdev on Linux) and maps
// them with its built-in copy of SDL_GameControllerDB to the same
// Xbox-style layout core.Gamepad_Button uses. GLFW has no rumble, so
// set_vibration does nothing.

package gamepad_glfw

import "core:c"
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
