#+build darwin
#+build !js
// GLFW's scroll callback says nothing of macOS momentum (inertia)
// scrolling, which get_scroll_delta(include_momentum = false) leaves out.
// A local NSEvent monitor sees each scroll event just before GLFW handles
// it (in the same PollEvents), so it notes whether that one is momentum.

package window_glfw

import "base:intrinsics"

import NS "vendor:darwin/AppKit"

@(private = "file")
last_scroll_momentum: bool

@(private = "file")
monitor: NS.id

momentum_init :: proc() {
	block := intrinsics.objc_block(proc "c" (event: ^NS.Event) -> ^NS.Event {
		last_scroll_momentum = event->momentumPhase() != NS.EventPhase_None
		return event
	})
	monitor = NS.Event.addLocalMonitorForEventsMatchingMask({.ScrollWheel}, block)
}

momentum_shutdown :: proc() {
	if monitor != nil {
		NS.Event.removeMonitor(monitor)
		monitor = nil
	}
}

scroll_is_momentum :: proc "contextless" () -> bool {
	return last_scroll_momentum
}
