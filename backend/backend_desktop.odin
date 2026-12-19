#+build !js
// Desktop backend wiring (macOS, Windows, Linux): GLFW for the window and
// gamepads, wgpu for rendering, miniaudio for audio. Odin's vendor:glfw
// links GLFW statically on macOS and Windows, so nothing needs installing
// there; Linux links the system libglfw (3.4 or later).

package backend

import "../audio/miniaudio"
import gamepad_glfw "../gamepad/glfw"
import "../render/wgpu"
import window_glfw "../window/glfw"

default :: proc() -> Backends {
	return Backends {
		window = window_glfw.backend(),
		renderer = wgpu.backend(),
		audio = miniaudio.backend(),
		gamepad = gamepad_glfw.backend(),
	}
}
