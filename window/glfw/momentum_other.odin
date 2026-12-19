#+build !darwin
#+build !js
// Only macOS reports momentum scrolling. See momentum_darwin.odin.

package window_glfw

momentum_init :: proc() {}

momentum_shutdown :: proc() {}

scroll_is_momentum :: proc "contextless" () -> bool {
	return false
}
