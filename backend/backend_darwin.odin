#+build darwin
#+build !js
// macOS backend wiring.
//
// GLFW trial: the window and gamepads come from GLFW, which Odin's
// vendor:glfw links statically, so nothing needs installing (no brew SDL3)
// and a game ships as one binary. GLFW has no rumble (set_gamepad_vibration
// does nothing) and no momentum flag on scrolls (window/glfw adds that with
// an NSEvent monitor).
//
// For A/B testing, -define:W2D_COCOA=true builds the previous wiring: the
// native Cocoa window and SDL3 gamepads (needs `brew install sdl3`). Only
// the backends used are linked, so the default build never needs SDL3.

package backend

import "../audio/miniaudio"
import gamepad_glfw "../gamepad/glfw"
import gamepad_sdl3 "../gamepad/sdl3"
import "../render/wgpu"
import "../window/darwin"
import window_glfw "../window/glfw"

W2D_COCOA :: #config(W2D_COCOA, false)

default :: proc() -> Backends {
	when W2D_COCOA {
		return cocoa_backends()
	} else {
		return glfw_backends()
	}
}

@(private = "file")
glfw_backends :: proc() -> Backends {
	return Backends {
		window = window_glfw.backend(),
		renderer = wgpu.backend(),
		audio = miniaudio.backend(),
		gamepad = gamepad_glfw.backend(),
	}
}

@(private = "file")
cocoa_backends :: proc() -> Backends {
	return Backends {
		window = darwin.backend(),
		renderer = wgpu.backend(),
		audio = miniaudio.backend(),
		gamepad = gamepad_sdl3.backend(),
	}
}
