// Core types and interfaces shared between the engine and backend implementations.
// This package exists to break circular imports between the engine and its backends.

package core

import hm "core:container/handle_map"

// Opaque handle to a texture managed by the render backend.
// The backend maps this to its internal GPU resources.
Texture_Handle :: distinct u64

// Opaque handle to a shader managed by the render backend.
// The backend maps this to its internal GPU resources.
Shader_Handle :: hm.Handle32

// Opaque handle to a loaded font. Index 0 is reserved as invalid.
Font :: distinct int

Vec2 :: [2]f32

Rect :: struct {
	x, y, w, h: f32,
}

Color :: [4]u8

// One draw call, as begin_draw_log records them (end_draw_log).
Draw_Call :: struct {
	texture: Texture_Handle, // the texture its quads drew from
	width:   int, // the texture's size
	height:  int,
	quads:   int,
	reason:  Flush_Reason, // why the batch ended here
	tags:    []u64, // the draw tags of its quads (set_draw_tag), each once, in order
}

// The colour the draw log's tint gives draw call `i`: twelve that are
// easy to tell apart, then round again.
draw_log_color :: proc(i: int) -> Color {
	PALETTE :: [12]Color {
		{0x4e, 0x9b, 0xff, 255},
		{0xff, 0x8a, 0x3d, 255},
		{0x3d, 0xd6, 0x8c, 255},
		{0xff, 0x5c, 0xa8, 255},
		{0xf5, 0xd0, 0x3b, 255},
		{0xa7, 0x7b, 0xff, 255},
		{0x3d, 0xd9, 0xe8, 255},
		{0xff, 0x55, 0x55, 255},
		{0x9a, 0xe6, 0x3c, 255},
		{0xff, 0xb3, 0xe0, 255},
		{0x8c, 0xa3, 0xc7, 255},
		{0xd9, 0x9a, 0x5b, 255},
	}
	palette := PALETTE
	return palette[i %% len(palette)]
}

// Why a batch was drawn where it was: the next quad needs another texture
// (or sampler), the batch is full, or something else changed (a shader,
// blend mode, camera, scissor or render texture) or the frame ended.
Flush_Reason :: enum u8 {
	Other,
	Texture,
	Full,
}

Stats :: struct {
	frame_time_ms:    f32, // last frame time in milliseconds
	fps:              f32, // frames per second (1 / frame_time)
	draw_calls:       int, // number of flush/draw calls this frame
	quads:            int, // total quads drawn this frame
	vertices:         int, // total vertices drawn this frame
	texture_switches: int, // number of texture changes that triggered a flush
	textures_alive:   int, // currently live textures
	texture_memory:   int, // estimated bytes of live texture data (w * h * 4)
}


//----------//
// COLORS   //
//----------//

BLACK :: Color{0, 0, 0, 255}
WHITE :: Color{255, 255, 255, 255}
BLANK :: Color{0, 0, 0, 0}
GRAY :: Color{128, 128, 128, 255}
DARK_GRAY :: Color{80, 80, 80, 255}
LIGHT_GRAY :: Color{200, 200, 200, 255}
RED :: Color{230, 41, 55, 255}
DARK_RED :: Color{150, 30, 30, 255}
GREEN :: Color{0, 228, 48, 255}
DARK_GREEN :: Color{0, 117, 44, 255}
BLUE :: Color{0, 121, 241, 255}
DARK_BLUE :: Color{0, 82, 172, 255}
LIGHT_BLUE :: Color{102, 191, 255, 255}
ORANGE :: Color{255, 161, 0, 255}
YELLOW :: Color{253, 249, 0, 255}
PURPLE :: Color{200, 122, 255, 255}
MAGENTA :: Color{255, 0, 255, 255}
BROWN :: Color{127, 106, 79, 255}


//----------//
// CAMERA   //
//----------//

Camera :: struct {
	target:   Vec2, // world point the camera looks at
	offset:   Vec2, // screen offset (set to screen_center to center the target)
	rotation: f32, // radians
	zoom:     f32, // 1.0 = normal, >1 = zoomed in
}
