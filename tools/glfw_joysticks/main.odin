// Lists the joysticks GLFW can see, for the GLFW gamepad trial:
// odin run tools/glfw_joysticks
// Polls events for two seconds first, as GLFW finds devices from its run
// loop, then prints each joystick's name, GUID, whether GLFW has a gamepad
// mapping for it, and its axis, button and hat counts.
package glfw_joysticks

import "core:fmt"
import "core:time"

import "vendor:glfw"

main :: proc() {
	glfw.InitHint(glfw.COCOA_CHDIR_RESOURCES, 0)
	if !glfw.Init() {
		desc, code := glfw.GetError()
		fmt.panicf("glfw.Init error %x: %s", code, desc)
	}
	defer glfw.Terminate()
	major, minor, rev := glfw.GetVersion()
	fmt.printfln("GLFW %d.%d.%d (%s)", major, minor, rev, glfw.GetVersionString())

	start := time.now()
	for time.since(start) < 2 * time.Second {
		glfw.PollEvents()
		time.sleep(16 * time.Millisecond)
	}

	found := 0
	for jid in glfw.JOYSTICK_1 ..= glfw.JOYSTICK_LAST {
		if !glfw.JoystickPresent(i32(jid)) {continue}
		found += 1
		j := i32(jid)
		fmt.printfln("joystick %d: %q", j, glfw.GetJoystickName(j))
		fmt.printfln("  guid %s", glfw.GetJoystickGUID(j))
		fmt.printfln(
			"  axes %d, buttons %d, hats %d",
			len(glfw.GetJoystickAxes(j)),
			len(glfw.GetJoystickButtons(j)),
			len(glfw.GetJoystickHats(j)),
		)
		if glfw.JoystickIsGamepad(j) {
			fmt.printfln("  gamepad mapping: %q", glfw.GetGamepadName(j))
		} else {
			fmt.println("  no gamepad mapping")
		}
	}
	if found == 0 {
		fmt.println("no joysticks found")
	}
}
