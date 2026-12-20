package core

System_Cursor :: enum {
	Default,
	Text,
	Crosshair,
	Pointer,
	Resize_EW,
	Resize_NS,
	Resize_NWSE,
	Resize_NESW,
	Move,
	Not_Allowed,
}

Mouse_Button :: enum {
	Left,
	Right,
	Middle,
}

// Physical keyboard keys. Values match SDL3 scancodes for efficient desktop mapping.
Key :: enum u16 {
	// Letters
	A = 4,
	B,
	C,
	D,
	E,
	F,
	G,
	H,
	I,
	J,
	K,
	L,
	M,
	N,
	O,
	P,
	Q,
	R,
	S,
	T,
	U,
	V,
	W,
	X,
	Y,
	Z,

	// Digits
	Key_1 = 30,
	Key_2,
	Key_3,
	Key_4,
	Key_5,
	Key_6,
	Key_7,
	Key_8,
	Key_9,
	Key_0,

	// Common keys
	Return = 40,
	Escape = 41,
	Backspace = 42,
	Tab = 43,
	Space = 44,

	// Punctuation
	Minus = 45,
	Equals = 46,
	Left_Bracket = 47,
	Right_Bracket = 48,
	Backslash = 49,
	Semicolon = 51,
	Apostrophe = 52,
	Grave = 53,
	Comma = 54,
	Period = 55,
	Slash = 56,

	// Function keys
	F1 = 58,
	F2,
	F3,
	F4,
	F5,
	F6,
	F7,
	F8,
	F9,
	F10,
	F11,
	F12,

	// Navigation
	Insert = 73,
	Home = 74,
	Page_Up = 75,
	Delete = 76,
	End = 77,
	Page_Down = 78,

	// Arrows
	Right = 79,
	Left = 80,
	Down = 81,
	Up = 82,

	// Modifiers
	Left_Ctrl = 224,
	Left_Shift = 225,
	Left_Alt = 226,
	Left_Super = 227,
	Right_Ctrl = 228,
	Right_Shift = 229,
	Right_Alt = 230,
	Right_Super = 231,
}

Event :: union {
	Mouse_Move_Event,
	Mouse_Button_Event,
	Mouse_Scroll_Event,
	Key_Event,
	Text_Event,
	File_Drop_Event,
}

Mouse_Move_Event :: struct {
	pos:   Vec2,
	delta: Vec2,
}

Mouse_Button_Event :: struct {
	button: Mouse_Button,
	down:   bool, // true = pressed, false = released
	pos:    Vec2,
}

// Scrolling is measured in wheel steps on every platform: one notch of a
// mouse wheel is 1 (positive Y = up/away from the user, positive X =
// right). Trackpads and smooth wheels report fractions of a step. Window
// backends convert what the OS reports with the procs below, which follow
// SDL's conversions.
Mouse_Scroll_Event :: struct {
	delta:    Vec2, // scroll amount in wheel steps
	pos:      Vec2, // mouse position at time of scroll
	momentum: bool, // true if this is an OS-generated momentum/inertia event (macOS trackpad/Magic Mouse)
}

Key_Event :: struct {
	key:    Key,
	down:   bool, // true = pressed, false = released
	repeat: bool, // true if this is a key-repeat event
}

// One typed character, after the keyboard layout, Shift and dead keys
// are applied. Control characters (Backspace, Return, Tab...) are keys,
// not text, so they never arrive here.
Text_Event :: struct {
	char: rune,
}

// Files dragged from the desktop and let go over the window: their full
// paths, and where the pointer was. The strings belong to whoever made the
// event (the engine copies them). Desktop only: a browser gives no paths.
File_Drop_Event :: struct {
	paths: []string,
	pos:   Vec2,
}

// macOS reports precise scrolling (trackpads, Magic Mouse) in points, about
// ten to a wheel step; an ordinary wheel already reports steps.
SCROLL_POINTS_PER_STEP :: 10

scroll_steps_from_points :: proc(points: Vec2, precise: bool) -> Vec2 {
	return points / SCROLL_POINTS_PER_STEP if precise else points
}

// A DOM wheel event's deltaMode.
Dom_Delta_Mode :: enum {
	Pixel,
	Line,
	Page,
}

// A DOM wheel event's delta (positive Y = down, as the DOM has it) in wheel
// steps (positive Y = up): 100 pixels or 3 lines make a step (what browsers
// send for one notch), and a page 80 steps.
scroll_steps_from_dom :: proc(delta: Vec2, mode: Dom_Delta_Mode) -> Vec2 {
	d := -delta
	switch mode {
	case .Pixel:
		d /= 100
	case .Line:
		d /= 3
	case .Page:
		d *= 80
	}
	return d
}
