// Lists the joysticks GLFW can see and, for the first one, walks through
// pressing each button to build its SDL_GameControllerDB mapping line:
//
//	odin run tools/glfw_joysticks
//
// Leave the controller alone until asked to press something. A control not
// pressed within 8 seconds is left out of the mapping. The finished line
// can go in gamepad/glfw/mappings.txt.
package glfw_joysticks

import "core:c"
import "core:fmt"
import "core:math"
import "core:strings"
import "core:time"

import "vendor:glfw"

PLATFORM :: "Mac OS X" when ODIN_OS == .Darwin else "Windows" when ODIN_OS == .Windows else "Linux"

Kind :: enum {
	Button, // a button: b<i>, or a hat direction or an axis if it reads as one
	Stick_Negative, // a stick pushed left or up: a<i>, or a<i>~ if it went positive
	Trigger, // a<i> if it rests at -1, a<i>~ at 1, else +a<i> or -a<i>~; or b<i>
}

Control :: struct {
	name:   string,
	prompt: string,
	kind:   Kind,
}

CONTROLS := []Control {
	{"a", "the bottom face button (Xbox A)", .Button},
	{"b", "the right face button (Xbox B)", .Button},
	{"x", "the left face button (Xbox X)", .Button},
	{"y", "the top face button (Xbox Y)", .Button},
	{"leftshoulder", "the left shoulder button (LB)", .Button},
	{"rightshoulder", "the right shoulder button (RB)", .Button},
	{"lefttrigger", "the left trigger (LT) all the way", .Trigger},
	{"righttrigger", "the right trigger (RT) all the way", .Trigger},
	{"back", "Back / Select / View", .Button},
	{"start", "Start / Menu", .Button},
	{"guide", "the Guide / Home button", .Button},
	{"leftstick", "the left stick in (L3)", .Button},
	{"rightstick", "the right stick in (R3)", .Button},
	{"dpup", "d-pad up", .Button},
	{"dpdown", "d-pad down", .Button},
	{"dpleft", "d-pad left", .Button},
	{"dpright", "d-pad right", .Button},
	{"leftx", "the left stick all the way LEFT", .Stick_Negative},
	{"lefty", "the left stick all the way UP", .Stick_Negative},
	{"rightx", "the right stick all the way LEFT", .Stick_Negative},
	{"righty", "the right stick all the way UP", .Stick_Negative},
}

Snapshot :: struct {
	axes:    [dynamic]f32,
	buttons: [dynamic]u8,
	hats:    [dynamic]u8,
}

main :: proc() {
	glfw.InitHint(glfw.COCOA_CHDIR_RESOURCES, 0)
	// Hats as hats only, so button numbers are the device's own.
	glfw.InitHint(glfw.JOYSTICK_HAT_BUTTONS, 0)
	if !glfw.Init() {
		desc, code := glfw.GetError()
		fmt.panicf("glfw.Init error %x: %s", code, desc)
	}
	defer glfw.Terminate()
	fmt.printfln("GLFW %s", glfw.GetVersionString())

	pump(2 * time.Second)

	jid: c.int = -1
	for j in c.int(glfw.JOYSTICK_1) ..= c.int(glfw.JOYSTICK_LAST) {
		if !glfw.JoystickPresent(j) {continue}
		if jid < 0 {jid = j}
		fmt.printfln("joystick %d: %q", j, glfw.GetJoystickName(j))
		fmt.printfln("  guid %s", glfw.GetJoystickGUID(j))
		fmt.printfln(
			"  axes %d, buttons %d, hats %d",
			len(glfw.GetJoystickAxes(j)),
			len(glfw.GetJoystickButtons(j)),
			len(glfw.GetJoystickHats(j)),
		)
		if glfw.JoystickIsGamepad(j) {
			fmt.printfln("  GLFW's own mapping: %q", glfw.GetGamepadName(j))
		} else {
			fmt.println("  no mapping in GLFW's built-in database")
		}
	}
	if jid < 0 {
		fmt.println("no joysticks found")
		return
	}

	fmt.printfln("\nMapping joystick %d. Leave it alone for a moment...", jid)
	pump(time.Second)
	rest := snapshot(jid)

	parts: [dynamic]string
	for control in CONTROLS {
		fmt.printf("Press %s, then let go: ", control.prompt)
		input, ok := wait_for_input(jid, rest, control.kind)
		if !ok {
			fmt.println("skipped")
			continue
		}
		fmt.println(input)
		append(&parts, fmt.aprintf("%s:%s", control.name, input))
		wait_for_rest(jid, rest)
	}

	fmt.println("\nMapping line:\n")
	fmt.printfln(
		"%s,%s,%s,platform:%s,",
		glfw.GetJoystickGUID(jid),
		glfw.GetJoystickName(jid),
		strings.join(parts[:], ","),
		PLATFORM,
	)
}

pump :: proc(d: time.Duration) {
	start := time.now()
	for time.since(start) < d {
		glfw.PollEvents()
		time.sleep(10 * time.Millisecond)
	}
}

snapshot :: proc(jid: c.int) -> Snapshot {
	s: Snapshot
	append(&s.axes, ..glfw.GetJoystickAxes(jid))
	append(&s.buttons, ..glfw.GetJoystickButtons(jid))
	append(&s.hats, ..glfw.GetJoystickHats(jid))
	return s
}

// The first control that moves away from rest, as a mapping input.
wait_for_input :: proc(jid: c.int, rest: Snapshot, kind: Kind) -> (string, bool) {
	start := time.now()
	for time.since(start) < 8 * time.Second {
		glfw.PollEvents()
		for b, i in glfw.GetJoystickButtons(jid) {
			if i < len(rest.buttons) && b == glfw.PRESS && rest.buttons[i] != glfw.PRESS {
				return fmt.aprintf("b%d", i), true
			}
		}
		for h, i in glfw.GetJoystickHats(jid) {
			if i < len(rest.hats) && h != rest.hats[i] && h != glfw.HAT_CENTERED {
				// Only one direction at a time counts.
				if h == glfw.HAT_UP ||
				   h == glfw.HAT_RIGHT ||
				   h == glfw.HAT_DOWN ||
				   h == glfw.HAT_LEFT {
					return fmt.aprintf("h%d.%d", i, h), true
				}
			}
		}
		for v, i in glfw.GetJoystickAxes(jid) {
			if i >= len(rest.axes) {continue}
			r := rest.axes[i]
			if abs(v - r) < 0.75 {continue}
			switch kind {
			case .Stick_Negative:
				return fmt.aprintf("a%d~", i) if v > r else fmt.aprintf("a%d", i), true
			case .Trigger:
				if r < -0.5 {return fmt.aprintf("a%d", i), true}
				if r > 0.5 {return fmt.aprintf("a%d~", i), true}
				// Rests at 0: use the half it moves through.
				return fmt.aprintf("+a%d", i) if v > r else fmt.aprintf("-a%d~", i), true
			case .Button:
				// An axis standing in for a button (some d-pads): its half.
				return fmt.aprintf("+a%d", i) if v > r else fmt.aprintf("-a%d", i), true
			}
		}
		time.sleep(5 * time.Millisecond)
	}
	return "", false
}

wait_for_rest :: proc(jid: c.int, rest: Snapshot) {
	start := time.now()
	for time.since(start) < 5 * time.Second {
		glfw.PollEvents()
		now := snapshot(jid)
		settled := true
		for b, i in now.buttons {
			if i < len(rest.buttons) && b != rest.buttons[i] {settled = false}
		}
		for h, i in now.hats {
			if i < len(rest.hats) && h != rest.hats[i] {settled = false}
		}
		for v, i in now.axes {
			if i < len(rest.axes) && math.abs(v - rest.axes[i]) > 0.3 {settled = false}
		}
		delete(now.axes)
		delete(now.buttons)
		delete(now.hats)
		if settled {
			pump(150 * time.Millisecond)
			return
		}
		time.sleep(10 * time.Millisecond)
	}
}
