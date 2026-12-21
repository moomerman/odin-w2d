// Headless render and input tests.
//
// Runs the engine with no window (init_headless), draws known pictures and
// checks them with read_pixels. Each test owns one or more frames; a failed
// expectation is printed and the process exits with status 1.
//
//   odin run tests/render          (or: just test)
//   odin run tests/render -- 2     simulate a 2x HiDPI backing scale
//   odin run tests/render -- 1 projection   only tests whose name contains "projection"
//
// Adding a test: write a `proc(step: int) -> (done: bool)` and add it to
// `tests`. It is called once per frame between clear and present, with step
// counting from 0, until it returns true. Draw in logical coordinates
// (WIDTH x HEIGHT); `snap` + `at` read pixels back in the same coordinates
// whatever the scale.
package main

import "core:fmt"
import "core:image"
import "core:image/png"
import "core:math"
import "core:os"
import "core:strconv"
import "core:strings"

import w "../.."
import "../../backend"
import "../../core"
import window_null "../../window/null"

WIDTH :: 640
HEIGHT :: 360
DT :: 1.0 / 60.0

Test :: struct {
	name:    string,
	run:     proc(step: int) -> (done: bool),
	// Optional: called before the frame begins (outside clear/present), for
	// things that must happen between frames such as a resize.
	between: proc(step: int),
}

tests := []Test {
	{name = "fixed_timestep", run = test_fixed_timestep},
	{name = "projection_before_camera", run = test_projection_before_camera},
	{name = "projection_after_render_texture", run = test_projection_after_render_texture},
	{name = "many_camera_changes", run = test_many_camera_changes},
	{name = "transform_stack", run = test_transform_stack},
	{name = "uniforms_per_draw", run = test_uniforms_per_draw},
	{name = "uniform_buffer_growth", run = test_uniform_buffer_growth},
	{name = "uniforms_set_at_init", run = test_uniforms_set_at_init},
	{name = "uniform_type_conversion", run = test_uniform_type_conversion},
	{name = "many_quads", run = test_many_quads},
	{name = "stats_so_far", run = test_stats_so_far},
	{name = "draw_log", run = test_draw_log},
	{name = "alpha_render_texture_compositing", run = test_alpha_render_texture_compositing},
	{name = "alpha_texture_pixels", run = test_alpha_texture_pixels},
	{name = "alpha_gradient_to_transparent", run = test_alpha_gradient_to_transparent},
	{name = "alpha_readback_is_straight", run = test_alpha_readback_is_straight},
	{name = "blend_additive", run = test_blend_additive},
	{name = "blend_multiply", run = test_blend_multiply},
	{name = "scissor_clips", run = test_scissor_clips},
	{name = "scissor_out_of_bounds", run = test_scissor_out_of_bounds},
	{name = "scissor_render_texture", run = test_scissor_render_texture},
	{name = "invalid_render_target", run = test_invalid_render_target},
	{name = "text_draws", run = test_text_draws},
	{name = "text_pixel_aligned", run = test_text_pixel_aligned},
	{name = "text_boxed_wraps", run = test_text_boxed_wraps},
	{name = "text_boxed_align", run = test_text_boxed_align},
	{name = "text_boxed_typewriter", run = test_text_boxed_typewriter},
	{name = "text_boxed_spans", run = test_text_boxed_spans},
	{name = "text_pixel_font", run = test_text_pixel_font},
	{name = "input_injection", run = test_input_injection},
	{name = "text_input", run = test_text_input},
	{name = "file_drop", run = test_file_drop},
	{name = "clipboard", run = test_clipboard},
	{name = "cursors", run = test_cursors},
	{name = "scroll_units", run = test_scroll_units},
	{name = "resize", run = test_resize, between = between_resize},
	{name = "sampling_linear_filter", run = test_sampling_linear_filter},
	{name = "sampling_wrap", run = test_sampling_wrap},
	{name = "sampling_change_mid_frame", run = test_sampling_change_mid_frame},
	{name = "sampling_render_texture_shader", run = test_sampling_render_texture_shader},
	{name = "many_textures", run = test_many_textures},
	{name = "fragment_shader_draws", run = test_fragment_shader_draws},
	{name = "fragment_shader_compile_error", run = test_fragment_shader_compile_error},
	{name = "frame_count", run = test_frame_count},
	{name = "save_render_texture", run = test_save_render_texture},
	{name = "negative_source_flips", run = test_negative_source_flips},
	{name = "nine_slice", run = test_nine_slice},
	{name = "audio_samples_play_on_their_frame", run = test_audio_samples_play},
	{name = "audio_samples_resampled", run = test_audio_samples_resampled},
	{name = "audio_reload_samples", run = test_audio_reload_samples},
	{name = "audio_volume_and_pan", run = test_audio_volume_and_pan},
	{name = "audio_capture_wav", run = test_audio_capture_wav},
}

scale: f32 = 1
filter: string
current: int
step: int
failures: int
test_failures: int

tint_shader: w.Shader
glow_shader: w.Shader
small_rt: w.Render_Texture

main :: proc() {
	if len(os.args) > 1 {
		if v, ok := strconv.parse_f32(os.args[1]); ok && v > 0 {
			scale = v
		}
	}
	if len(os.args) > 2 {
		filter = os.args[2]
	}

	w.init_headless(WIDTH, HEIGHT, scale, DT)
	w.run(init, frame, shutdown)

	if failures > 0 {
		fmt.printfln("FAILED: %d expectation(s) at scale %v", failures, scale)
		os.exit(1)
	}
	fmt.printfln("ok (scale %v)", scale)
}

init :: proc() {
	tint_shader = w.load_shader(TINT_SHADER)
	// Some uniforms are set once here and never again; others every draw.
	glow_shader = w.load_shader(GLOW_SHADER)
	w.set_shader_uniform(&glow_shader, "color_r", f32(0))
	w.set_shader_uniform(&glow_shader, "color_g", f32(0))
	w.set_shader_uniform(&glow_shader, "color_b", f32(1))
	w.set_shader_uniform(&glow_shader, "intensity", f32(1))
	w.set_shader_uniform(&glow_shader, "falloff", f32(8))
	small_rt = w.create_render_texture(16, 16)
	if !w.init_audio() {
		fmt.println("init_audio failed")
		os.exit(1)
	}
	skip_filtered()
}

shutdown :: proc() {
	w.destroy_shader(&tint_shader)
	w.destroy_shader(&glow_shader)
	w.destroy_render_texture(&small_rt)
}

frame :: proc(dt: f32) {
	if current >= len(tests) {
		w.quit()
		return
	}
	t := tests[current]
	if t.between != nil {
		t.between(step)
	}

	w.clear(w.BLACK)
	done := t.run(step)
	w.present()

	step += 1
	frames_run += 1
	if done {
		fmt.printfln("%s %s", test_failures == 0 ? "PASS" : "FAIL", t.name)
		test_failures = 0
		step = 0
		current += 1
		skip_filtered()
	}
	free_all(context.temp_allocator)
}

skip_filtered :: proc() {
	for current < len(tests) && filter != "" && !strings.contains(tests[current].name, filter) {
		current += 1
	}
}

//---------//
// HELPERS //
//---------//

Snap :: struct {
	pixels: []u8,
	width:  int,
	height: int,
}

// Read back the screen as drawn so far this frame (temp-allocated).
snap :: proc() -> Snap {
	pixels, width, height, ok := w.read_pixels(context.temp_allocator)
	if !ok {
		fail("read_pixels failed")
	}
	return {pixels, width, height}
}

// Pixel at a logical coordinate.
at :: proc(s: Snap, x, y: f32) -> w.Color {
	px := int(x * f32(s.width) / WIDTH)
	py := int(y * f32(s.height) / HEIGHT)
	if px < 0 || py < 0 || px >= s.width || py >= s.height {
		return {}
	}
	i := (py * s.width + px) * 4
	return {s.pixels[i], s.pixels[i + 1], s.pixels[i + 2], s.pixels[i + 3]}
}

fail :: proc(format: string, args: ..any) {
	failures += 1
	test_failures += 1
	fmt.printf("  [%s step %d] ", tests[current].name, step)
	fmt.printfln(format, ..args)
}

expect :: proc(cond: bool, what: string) {
	if !cond {
		fail("expected %s", what)
	}
}

// Colours match within `tolerance` per channel.
expect_color :: proc(got, want: w.Color, what: string, tolerance := 0) {
	for i in 0 ..< 4 {
		if abs(int(got[i]) - int(want[i])) > tolerance {
			fail("%s: got %v, want %v", what, got, want)
			return
		}
	}
}

// Draws with a solid colour taken from uniforms: tint * gain.
TINT_SHADER :: `
struct VertexInput {
    @location(0) position: vec2<f32>,
    @location(1) texcoord: vec2<f32>,
    @location(2) color: vec4<f32>,
};
struct VertexOutput {
    @builtin(position) position: vec4<f32>,
};
@group(0) @binding(0) var<uniform> projection: mat4x4<f32>;
struct Params {
    tint: vec4<f32>,
    gain: f32,
};
@group(1) @binding(0) var<uniform> params: Params;
@vertex
fn vs_main(in: VertexInput) -> VertexOutput {
    var out: VertexOutput;
    out.position = projection * vec4<f32>(in.position, 0.0, 1.0);
    return out;
}
@fragment
fn fs_main(in: VertexOutput) -> @location(0) vec4<f32> {
    return vec4<f32>(params.tint.rgb * params.gain, 1.0);
}
`

// A radial glow: five scalar uniforms (a 20-byte struct), colour times a
// falloff from the quad's centre, returned premultiplied.
GLOW_SHADER :: `
struct VertexInput {
    @location(0) position: vec2<f32>,
    @location(1) texcoord: vec2<f32>,
    @location(2) color: vec4<f32>,
};
struct VertexOutput {
    @builtin(position) position: vec4<f32>,
    @location(0) texcoord: vec2<f32>,
};
@group(0) @binding(0) var<uniform> projection: mat4x4<f32>;
struct Params {
    color_r: f32,
    color_g: f32,
    color_b: f32,
    intensity: f32,
    falloff: f32,
};
@group(1) @binding(0) var<uniform> params: Params;
@vertex
fn vs_main(in: VertexInput) -> VertexOutput {
    var out: VertexOutput;
    out.position = projection * vec4<f32>(in.position, 0.0, 1.0);
    out.texcoord = in.texcoord;
    return out;
}
@fragment
fn fs_main(in: VertexOutput) -> @location(0) vec4<f32> {
    let d = distance(in.texcoord, vec2<f32>(0.5, 0.5)) * 2.0;
    let glow = clamp(exp(-d * d * params.falloff) * params.intensity, 0.0, 1.0);
    return vec4<f32>(vec3<f32>(params.color_r, params.color_g, params.color_b) * glow, glow);
}
`

//-------//
// TESTS //
//-------//

// init_headless's frame_time: every frame after the first reports exactly
// DT, and get_time advances by it.
last_time: f64

test_fixed_timestep :: proc(step: int) -> bool {
	if step > 0 {
		expect(w.get_frame_time() == DT, "dt == 1/60")
		expect(abs(w.get_time() - last_time - DT) < 1e-6, "get_time advances by 1/60")
	}
	last_time = w.get_time()
	return step == 2
}

// Drawing before the first set_camera of a frame must stay in screen space,
// in that frame and the next (the camera matrix once overwrote slot 0).
test_projection_before_camera :: proc(step: int) -> bool {
	w.draw_rect({0, 0, 100, 100}, w.RED)
	if step == 0 {
		w.set_camera(w.Camera{target = {0, 0}, offset = {320, 180}, zoom = 1})
		w.draw_rect({-10, -10, 20, 20}, w.GREEN)
		w.set_camera(nil)
	}
	s := snap()
	expect_color(at(s, 50, 50), w.RED, "screen-space rect")
	expect_color(at(s, 370, 230), w.BLACK, "screen-space rect not moved by the camera")
	if step == 0 {
		expect_color(at(s, 320, 180), w.GREEN, "world rect at the camera offset")
	}
	return step == 1
}

// Same, for the render-texture projection: a 16x16 target's projection must
// not leak into screen drawing in this frame or the next.
test_projection_after_render_texture :: proc(step: int) -> bool {
	w.draw_rect({600, 320, 20, 20}, w.RED)
	if step == 0 {
		w.set_render_texture(small_rt, w.BLANK)
		w.draw_rect({0, 0, 16, 16}, w.BLUE)
		w.reset_render_texture()
		w.draw_rect({500, 320, 20, 20}, w.GREEN)
	}
	s := snap()
	expect_color(at(s, 610, 330), w.RED, "rect drawn before the render texture")
	expect_color(at(s, 300, 100), w.BLACK, "nothing stretched across the screen")
	if step == 0 {
		expect_color(at(s, 510, 330), w.GREEN, "rect drawn after the render texture")
	}
	return step == 1
}

// More camera changes and render-texture switches in one frame than the
// projection buffer starts with (a scene with layers, lights and post
// effects once asserted): the buffer grows, and every draw keeps its own
// camera, in this frame and the next.
test_many_camera_changes :: proc(step: int) -> bool {
	w.draw_rect({0, 0, 20, 20}, w.RED)
	for i in 0 ..< 100 {
		if i % 3 == 0 {
			w.set_render_texture(small_rt, w.BLANK)
			w.draw_rect({0, 0, 16, 16}, w.BLUE)
			w.reset_render_texture()
		}
		offset := w.Vec2{300 + f32(i % 10) * 20, 40 + f32(i / 10) * 20}
		w.set_camera(w.Camera{offset = offset, zoom = 1})
		w.draw_rect({0, 0, 10, 10}, w.GREEN if i % 2 == 0 else w.BLUE)
	}
	w.set_camera(nil)
	w.draw_rect({20, 0, 20, 20}, w.WHITE)
	s := snap()
	expect_color(at(s, 10, 10), w.RED, "screen rect before the cameras")
	expect_color(at(s, 305, 45), w.GREEN, "first camera's rect")
	expect_color(at(s, 325, 45), w.BLUE, "second camera's rect")
	expect_color(at(s, 315, 45), w.BLACK, "nothing between them")
	expect_color(at(s, 485, 225), w.BLUE, "last camera's rect")
	expect_color(at(s, 30, 10), w.WHITE, "screen rect after the cameras")
	return step == 1
}

test_transform_stack :: proc(step: int) -> bool {
	w.push_transform({200, 100}, scale = {2, 2})
	w.draw_rect({0, 0, 10, 10}, w.RED)
	w.pop_transform()
	w.draw_rect({0, 0, 10, 10}, w.GREEN)
	s := snap()
	expect_color(at(s, 215, 115), w.RED, "translated, scaled rect")
	expect_color(at(s, 225, 125), w.BLACK, "scaled rect is 20x20")
	expect_color(at(s, 5, 5), w.GREEN, "rect after pop_transform")
	return true
}

// Each draw sees the uniform values set when it was issued.
test_uniforms_per_draw :: proc(step: int) -> bool {
	w.set_shader(&tint_shader)
	w.set_shader_uniform(&tint_shader, "gain", f32(1))
	w.set_shader_uniform(&tint_shader, "tint", [4]f32{1, 0, 0, 1})
	w.draw_rect({0, 0, 100, 100}, w.WHITE)
	w.set_shader_uniform(&tint_shader, "tint", [4]f32{0, 1, 0, 1})
	w.draw_rect({200, 0, 100, 100}, w.WHITE)
	w.reset_shader()
	s := snap()
	expect_color(at(s, 50, 50), {255, 0, 0, 255}, "first draw keeps its tint")
	expect_color(at(s, 250, 50), {0, 255, 0, 255}, "second draw gets the new tint")
	return true
}

// More uniform changes in a frame than the buffer's initial slots.
test_uniform_buffer_growth :: proc(step: int) -> bool {
	N :: 40
	w.set_shader(&tint_shader)
	w.set_shader_uniform(&tint_shader, "gain", f32(1))
	for i in 0 ..< N {
		t := f32(i) / (N - 1)
		w.set_shader_uniform(&tint_shader, "tint", [4]f32{t, 0, 1 - t, 1})
		w.draw_rect({f32(i) * 16, 0, 16, 16}, w.WHITE)
	}
	w.reset_shader()
	s := snap()
	expect_color(at(s, 8, 8), {0, 0, 255, 255}, "first of 40")
	expect_color(at(s, 20 * 16 + 8, 8), {131, 0, 124, 255}, "21st of 40", 1)
	expect_color(at(s, 39 * 16 + 8, 8), {255, 0, 0, 255}, "last of 40")
	return true
}

// Uniforms set once in the init proc keep their values in every later frame,
// alongside ones that change per draw (and the quad's UVs span 0..1).
test_uniforms_set_at_init :: proc(step: int) -> bool {
	for i in 0 ..< 2 {
		w.set_shader_uniform(&glow_shader, "color_r", f32(i))
		w.set_shader_uniform(&glow_shader, "color_b", f32(1 - i))
		w.set_shader(&glow_shader)
		w.draw_rect({f32(i) * 200, 0, 200, 200}, w.WHITE)
		w.reset_shader()
	}
	s := snap()
	expect_color(at(s, 100, 100), {0, 0, 255, 255}, "first glow's centre", 2)
	expect_color(at(s, 300, 100), {255, 0, 0, 255}, "second glow's centre", 2)
	expect_color(at(s, 10, 100), w.BLACK, "glow has fallen off at the quad's edge", 2)
	expect_color(at(s, 100, 190), w.BLACK, "glow has fallen off at the bottom", 2)
	return step == 2
}

// Untyped constants arrive in an `any` as f64 / int; they must be converted,
// and values that do not fit must be ignored rather than copied as garbage.
test_uniform_type_conversion :: proc(step: int) -> bool {
	w.set_shader(&tint_shader)
	w.set_shader_uniform(&tint_shader, "tint", [4]f64{1, 1, 1, 1})
	w.set_shader_uniform(&tint_shader, "gain", 0.5)
	w.draw_rect({0, 0, 50, 50}, w.WHITE)
	w.set_shader_uniform(&tint_shader, "gain", 1)
	w.draw_rect({100, 0, 50, 50}, w.WHITE)
	w.set_shader_uniform(&tint_shader, "tint", f32(0)) // wrong shape: ignored (logs once)
	w.draw_rect({200, 0, 50, 50}, w.WHITE)
	w.reset_shader()
	s := snap()
	expect_color(at(s, 25, 25), {128, 128, 128, 255}, "f64 gain 0.5", 1)
	expect_color(at(s, 125, 25), {255, 255, 255, 255}, "int gain 1")
	expect_color(at(s, 225, 25), {255, 255, 255, 255}, "scalar for a vec4 is ignored")
	return true
}

// More quads than one vertex buffer holds, with a camera change and a render
// target switch part-way; the first quad drawn must survive.
test_many_quads :: proc(step: int) -> bool {
	w.draw_rect({0, 0, 100, 100}, w.RED)
	for i in 0 ..< 50_000 {
		if i == 20_000 {
			w.set_camera(w.Camera{zoom = 1})
			w.set_camera(nil)
		}
		if i == 30_000 {
			w.set_render_texture(small_rt, w.BLANK)
			w.reset_render_texture()
		}
		w.draw_rect({300 + f32(i % 100), 100 + f32(i / 100 % 100), 1, 1}, w.BLUE)
	}
	w.draw_rect({500, 0, 100, 100}, w.GREEN)
	s := snap()
	expect_color(at(s, 50, 50), w.RED, "first quad")
	expect_color(at(s, 350, 150), w.BLUE, "middle quads")
	expect_color(at(s, 550, 50), w.GREEN, "last quad")
	expect(w.get_stats().quads >= 0, "stats readable")
	return true
}

// get_stats_so_far counts what this frame has drawn up to now, flushing
// the batch first: taken before and after a part of the frame, the
// difference is what that part drew, whether it changed render texture or
// not.
test_stats_so_far :: proc(step: int) -> (done: bool) {
	w.clear(w.BLACK)
	w.draw_rect({0, 0, 10, 10}, w.RED)
	before := w.get_stats_so_far()
	w.set_render_texture(small_rt, w.BLANK)
	for i in 0 ..< 3 {w.draw_rect({f32(i), 0, 1, 1}, w.BLUE)}
	w.reset_render_texture()
	after := w.get_stats_so_far()
	expect(after.quads - before.quads == 3, "three quads drawn into the render texture")
	expect(after.draw_calls - before.draw_calls == 1, "one draw call for them")
	expect(before.quads == 1, "the quad before counted")
	for i in 0 ..< 2 {w.draw_rect({20 + f32(i), 0, 1, 1}, w.GREEN)}
	last := w.get_stats_so_far()
	expect(last.quads - after.quads == 2, "two quads in the same batch counted")
	return true
}

// The draw log: each draw call between begin and end, with its texture,
// quads, why it ended, and its quads' tags; with the tint, each call's
// quads in draw_log_color of its number.
test_draw_log :: proc(step: int) -> (done: bool) {
	tex := red_blue_texture()
	defer w.destroy_texture(&tex)
	w.clear(w.BLACK)
	w.draw_rect({0, 0, 10, 10}, w.RED) // before the log: not in it
	w.begin_draw_log(tint = true)
	w.set_draw_tag(1)
	w.draw_rect({100, 100, 40, 40}, w.WHITE)
	w.set_draw_tag(2)
	w.draw_rect({150, 100, 40, 40}, w.WHITE)
	w.draw_rect({200, 100, 40, 40}, w.WHITE)
	w.set_draw_tag(3)
	w.draw_texture(tex, {300, 100})
	w.set_draw_tag(0)
	w.draw_rect({500, 100, 40, 40}, w.WHITE) // untagged: logged, not tinted
	calls := w.end_draw_log()
	w.draw_rect({400, 100, 40, 40}, w.WHITE) // after it: not tinted
	expect(len(calls) == 3, fmt.tprintf("three draw calls logged (%d)", len(calls)))
	if len(calls) == 3 {
		expect(calls[0].quads == 3, "the first: three white quads")
		expect(calls[0].reason == .Texture, "ended by a texture change")
		expect(
			len(calls[0].tags) == 2 && calls[0].tags[0] == 1 && calls[0].tags[1] == 2,
			"tagged 1 and 2, each once",
		)
		expect(calls[1].texture == tex.handle, "the second draws from the texture")
		expect(calls[1].width == 2 && calls[1].height == 1, "of its size")
		expect(len(calls[1].tags) == 1 && calls[1].tags[0] == 3, "tagged 3")
		expect(len(calls[2].tags) == 1 && calls[2].tags[0] == 0, "the third untagged")
	}
	s := snap()
	expect_color(at(s, 120, 120), w.draw_log_color(0), "the first call's quads in colour 0")
	expect_color(at(s, 420, 120), w.WHITE, "a quad after the log as drawn")
	expect_color(at(s, 520, 120), w.WHITE, "an untagged call as drawn")
	expect_color(at(s, 5, 5), w.RED, "and one before it")
	return true
}

// The renderer works in premultiplied alpha, so translucent content drawn
// into a transparent render texture and then composited looks exactly like
// the same content drawn directly.
test_alpha_render_texture_compositing :: proc(step: int) -> bool {
	HALF_RED :: w.Color{255, 0, 0, 128}
	w.draw_rect({0, 0, WIDTH, HEIGHT}, w.WHITE)
	w.draw_rect({10, 10, 50, 50}, HALF_RED)

	w.set_render_texture(small_rt, w.BLANK)
	w.draw_rect({0, 0, 16, 16}, HALF_RED)
	w.reset_render_texture()
	w.draw_texture_rect(small_rt.texture, {0, 0, 16, 16}, {110, 10, 50, 50})
	// Tinting a render texture with a translucent colour fades it further.
	w.draw_texture_rect(small_rt.texture, {0, 0, 16, 16}, {210, 10, 50, 50}, {255, 255, 255, 128})

	s := snap()
	expect_color(at(s, 35, 35), {255, 127, 127, 255}, "50% red on white, drawn directly", 1)
	expect_color(at(s, 135, 35), at(s, 35, 35), "same via a render texture", 1)
	expect_color(at(s, 235, 35), {255, 191, 191, 255}, "render texture at 50% tint", 2)
	return true
}

// Texture pixels are given with straight alpha (as image files store them).
test_alpha_texture_pixels :: proc(step: int) -> bool {
	pixels := [8]u8{255, 0, 0, 128, 0, 255, 0, 255}
	tex := w.load_texture(pixels[:], 2, 1)
	defer w.destroy_texture(&tex)
	if step == 1 {
		// update_texture takes straight alpha too.
		blue := [4]u8{0, 0, 255, 128}
		w.update_texture(tex, blue[:], 0, 0, 1, 1)
	}

	w.draw_rect({0, 0, 100, 100}, w.WHITE)
	w.draw_texture_rect(tex, {0, 0, 2, 1}, {0, 0, 100, 50})
	w.draw_texture_rect(tex, {0, 0, 2, 1}, {200, 0, 100, 50})
	s := snap()
	if step == 0 {
		expect_color(at(s, 25, 25), {255, 127, 127, 255}, "50% red texel on white", 1)
		expect_color(at(s, 225, 25), {128, 0, 0, 255}, "50% red texel on black", 1)
	} else {
		expect_color(at(s, 25, 25), {127, 127, 255, 255}, "updated 50% blue texel on white", 1)
	}
	expect_color(at(s, 75, 25), {0, 255, 0, 255}, "opaque green texel")
	return step == 1
}

// Per-vertex colours interpolate in premultiplied space: a fade to BLANK
// keeps its hue instead of darkening on the way.
test_alpha_gradient_to_transparent :: proc(step: int) -> bool {
	w.draw_rect({0, 0, WIDTH, HEIGHT}, w.WHITE)
	w.draw_rect_gradient_h({0, 100, 200, 20}, {255, 0, 0, 255}, w.BLANK)
	s := snap()
	expect_color(
		at(s, 100, 110),
		{255, 128, 128, 255},
		"midpoint of red-to-transparent on white",
		3,
	)
	expect_color(at(s, 2, 110), {255, 3, 3, 255}, "opaque end", 4)
	expect_color(at(s, 198, 110), {255, 252, 252, 255}, "transparent end", 4)
	return true
}

// read_render_texture returns straight alpha, the form load_texture takes.
test_alpha_readback_is_straight :: proc(step: int) -> bool {
	if step == 0 {
		w.set_render_texture(small_rt, w.BLANK)
		w.draw_rect({0, 0, 16, 16}, w.Color{255, 255, 255, 128})
	} else {
		w.set_render_texture(small_rt, w.Color{255, 0, 0, 128}) // translucent clear colour
	}
	w.reset_render_texture()
	p, _, _, ok := w.read_render_texture(small_rt, context.temp_allocator)
	expect(ok, "read_render_texture ok")
	if ok {
		got := w.Color{p[0], p[1], p[2], p[3]}
		if step == 0 {
			expect_color(got, {255, 255, 255, 128}, "50% white drawn on clear", 1)
		} else {
			expect_color(got, {255, 0, 0, 128}, "cleared to 50% red", 1)
		}
	}
	return step == 1
}

// Additive adds colour scaled by alpha and never changes coverage, so
// additive drawing into a transparent render texture still adds when the
// texture is composited.
test_blend_additive :: proc(step: int) -> bool {
	w.draw_rect({0, 0, WIDTH, HEIGHT}, {0, 0, 255, 255})
	w.set_blend_mode(.Additive)
	w.draw_rect({0, 0, 50, 50}, {255, 0, 0, 255})
	w.draw_rect({100, 0, 50, 50}, {255, 0, 0, 128})
	w.reset_blend_mode()

	w.set_render_texture(small_rt, w.BLANK)
	w.set_blend_mode(.Additive)
	w.draw_rect({0, 0, 16, 16}, {255, 0, 0, 128})
	w.reset_blend_mode()
	w.reset_render_texture()
	w.draw_texture_rect(small_rt.texture, {0, 0, 16, 16}, {200, 0, 50, 50})

	s := snap()
	expect_color(at(s, 25, 25), {255, 0, 255, 255}, "opaque red added to blue")
	expect_color(at(s, 125, 25), {128, 0, 255, 255}, "50% red added to blue", 1)
	expect_color(at(s, 225, 25), {128, 0, 255, 255}, "additive glow via a render texture", 1)
	return true
}

// Multiply darkens by the source colour, in proportion to its alpha.
test_blend_multiply :: proc(step: int) -> bool {
	w.draw_rect({0, 0, WIDTH, HEIGHT}, {200, 200, 200, 255})
	w.set_blend_mode(.Multiply)
	w.draw_rect({0, 0, 50, 50}, {128, 128, 128, 255})
	w.draw_rect({100, 0, 50, 50}, {0, 0, 0, 0})
	w.draw_rect({200, 0, 50, 50}, {0, 0, 0, 128})
	w.reset_blend_mode()
	s := snap()
	expect_color(at(s, 25, 25), {100, 100, 100, 255}, "200 x 50% grey", 1)
	expect_color(at(s, 125, 25), {200, 200, 200, 255}, "fully transparent source leaves it alone")
	expect_color(at(s, 225, 25), {100, 100, 100, 255}, "50% black halves it", 1)
	return true
}

test_scissor_clips :: proc(step: int) -> bool {
	w.set_scissor_rect({50, 50, 100, 100})
	w.draw_rect({0, 0, WIDTH, HEIGHT}, w.RED)
	w.reset_scissor_rect()
	w.draw_rect({300, 300, 20, 20}, w.GREEN)
	s := snap()
	expect_color(at(s, 100, 100), w.RED, "inside the scissor")
	expect_color(at(s, 52, 52), w.RED, "just inside the scissor's corner")
	expect_color(at(s, 147, 147), w.RED, "just inside the far corner")
	expect_color(at(s, 45, 100), w.BLACK, "left of the scissor")
	expect_color(at(s, 155, 100), w.BLACK, "right of the scissor")
	expect_color(at(s, 100, 155), w.BLACK, "below the scissor")
	expect_color(at(s, 310, 310), w.GREEN, "drawing after reset_scissor_rect")
	return true
}

// Rects that are partly or wholly off the target must clip, not crash.
test_scissor_out_of_bounds :: proc(step: int) -> bool {
	w.set_scissor_rect({-50, -50, 100, 100}) // negative origin: clips to 50x50
	w.draw_rect({0, 0, WIDTH, HEIGHT}, w.RED)
	w.set_scissor_rect({600, 300, 500, 500}) // hangs off the bottom-right
	w.draw_rect({0, 0, WIDTH, HEIGHT}, w.GREEN)
	w.set_scissor_rect({700, 0, 50, 50}) // wholly outside: draws nothing
	w.draw_rect({0, 0, WIDTH, HEIGHT}, w.BLUE)
	w.set_scissor_rect({100, 100, 0, 50}) // zero area: draws nothing
	w.draw_rect({0, 0, WIDTH, HEIGHT}, w.BLUE)
	w.reset_scissor_rect()
	s := snap()
	expect_color(at(s, 25, 25), w.RED, "negative-origin scissor keeps its visible part")
	expect_color(at(s, 55, 25), w.BLACK, "negative-origin scissor is not widened")
	expect_color(at(s, 620, 340), w.GREEN, "scissor hanging off the edge")
	expect_color(at(s, 590, 340), w.BLACK, "left of the hanging scissor")
	expect_color(at(s, 300, 200), w.BLACK, "off-target and zero-area scissors draw nothing")
	return true
}

// On a render texture the scissor is in the texture's own pixels, whatever
// the window's scale, and is clamped to the texture.
test_scissor_render_texture :: proc(step: int) -> bool {
	w.set_render_texture(small_rt, w.BLACK)
	w.set_scissor_rect({8, 0, 100, 100})
	w.draw_rect({0, 0, 16, 16}, w.RED)
	w.reset_scissor_rect()
	w.reset_render_texture()
	p, pw, _, ok := w.read_render_texture(small_rt, context.temp_allocator)
	expect(ok, "read_render_texture ok")
	if ok {
		px :: proc(p: []u8, pw, x, y: int) -> w.Color {
			i := (y * pw + x) * 4
			return {p[i], p[i + 1], p[i + 2], p[i + 3]}
		}
		expect_color(px(p, pw, 7, 8), w.BLACK, "texel left of the scissor")
		expect_color(px(p, pw, 8, 8), w.RED, "first texel inside the scissor")
		expect_color(px(p, pw, 15, 15), w.RED, "last texel")
	}
	return true
}

// A destroyed render texture must be ignored, and drawing must carry on.
test_invalid_render_target :: proc(step: int) -> bool {
	dead := w.create_render_texture(8, 8)
	stale := dead
	w.destroy_render_texture(&dead)
	w.set_render_texture(stale) // logs, target unchanged
	w.reset_render_texture()
	w.draw_rect({0, 0, 100, 100}, w.RED)
	s := snap()
	expect_color(at(s, 50, 50), w.RED, "screen drawing after an invalid render target")
	return true
}

test_text_draws :: proc(step: int) -> bool {
	size := w.measure_text("HHHH", 64)
	expect(size.x > 40 && size.y > 40, "measure_text gives a plausible size")
	w.draw_text("HHHH", {20, 20}, 64, w.WHITE)
	s := snap()
	lit := 0
	for y := f32(20); y < 20 + size.y; y += 2 {
		for x := f32(20); x < 20 + size.x; x += 2 {
			if at(s, x, y).r > 200 {
				lit += 1
			}
		}
	}
	expect(lit > 50, "glyph pixels inside the measured box")
	expect_color(at(s, 20 + size.x + 30, 40), w.BLACK, "nothing right of the text")
	return true
}

// Micro 5, a pixel font (SIL OFL, fonts/OFL-Micro5.txt): its outlines lie on a
// 150-unit grid, 11 grid squares from descent to ascent.
micro5: w.Font

micro5_font :: proc() -> w.Font {
	if micro5 == 0 {micro5 = w.load_font(#load("../../fonts/Micro5-Regular.ttf"))}
	return micro5
}

// Text drawn into a fresh render texture of w x h (units are its pixels,
// whatever the screen's scale), read back. The texture is gone after.
draw_in_texture :: proc(width, height: int, draw: proc()) -> (pixels: []u8, ok: bool) {
	rt := w.create_render_texture(width, height)
	defer w.destroy_render_texture(&rt)
	w.set_render_texture(rt, w.BLANK)
	draw()
	w.reset_render_texture()
	pixels, _, _, ok = w.read_render_texture(rt, context.temp_allocator)
	return
}

// The rows that have ink (alpha over `min_alpha`), as runs of consecutive
// rows: one per line of text. And the rightmost inked column.
Ink :: struct {
	lines:     int,
	left:      int,
	right:     int,
	first_row: int,
}

ink_of :: proc(pixels: []u8, width, height: int, min_alpha: u8 = 60) -> Ink {
	ink := Ink {
		left      = width,
		right     = -1,
		first_row = -1,
	}
	in_line := false
	for y in 0 ..< height {
		row := false
		for x in 0 ..< width {
			if pixels[(y * width + x) * 4 + 3] > min_alpha {
				row = true
				ink.left = min(ink.left, x)
				ink.right = max(ink.right, x)
			}
		}
		if row && ink.first_row < 0 {ink.first_row = y}
		if row && !in_line {ink.lines += 1}
		in_line = row
	}
	return ink
}

TB_W :: 320
TB_H :: 160
LONG :: "The door to the crypt is north of the well, past the old mill by the river."

// Text wider than the box wraps between words: several lines, none
// wider than the box, and measure_text_boxed agrees with what was drawn.
test_text_boxed_wraps :: proc(step: int) -> bool {
	pixels, ok := draw_in_texture(TB_W, TB_H, proc() {
		w.draw_text_boxed(LONG, {10, 10}, 16, {width = 150})
	})
	expect(ok, "read the render texture")
	if !ok {return true}
	ink := ink_of(pixels, TB_W, TB_H)
	expect(ink.lines >= 3, fmt.tprintf("wrapped into several lines (got %d)", ink.lines))
	expect(ink.right < 10 + 150, fmt.tprintf("no line past the box (ink to %d)", ink.right))
	one_line := w.measure_text(LONG, 16)
	size := w.measure_text_boxed(LONG, 16, {width = 150})
	expect(size.x <= 150 && size.x > 100, fmt.tprintf("measured width fits the box (%v)", size.x))
	expect(
		abs(size.y - f32(ink.lines) * one_line.y) < 1,
		fmt.tprintf("measured height is %d lines (%v, line %v)", ink.lines, size.y, one_line.y),
	)
	// A line break starts a new line even with no width.
	pixels2, _ := draw_in_texture(TB_W, TB_H, proc() {
			w.draw_text_boxed("one\ntwo\n\nfour", {10, 10}, 16, {})
		})
	expect(ink_of(pixels2, TB_W, TB_H).lines == 3, "three inked lines for one\\ntwo\\n\\nfour")
	gap :=
		w.measure_text_boxed("a\nb", 16, {line_gap = 5}).y - w.measure_text_boxed("a\nb", 16, {}).y
	expect(abs(gap - 5) < 0.01, "line_gap adds space between lines")
	return true
}

// Centre and right alignment place each line within the box.
test_text_boxed_align :: proc(step: int) -> bool {
	right, ok := draw_in_texture(TB_W, TB_H, proc() {
		w.draw_text_boxed("Hi\nHello there", {10, 10}, 16, {width = 200, align = .Right})
	})
	expect(ok, "read the render texture")
	if !ok {return true}
	r := ink_of(right, TB_W, TB_H)
	expect(
		r.right >= 10 + 200 - 4 && r.right < 10 + 200,
		fmt.tprintf("right-aligned ink ends at the box's edge (%d)", r.right),
	)
	centre, _ := draw_in_texture(TB_W, TB_H, proc() {
			w.draw_text_boxed("Hello", {10, 10}, 16, {width = 200, align = .Center})
		})
	c := ink_of(centre, TB_W, TB_H)
	mid := f32(c.left + c.right) / 2
	expect(abs(mid - 110) < 3, fmt.tprintf("centred ink is centred in the box (%v)", mid))
	return true
}

// Showing the first n characters draws exactly what the whole text draws
// there, on the same lines: a word being typed never jumps to the next one.
test_text_boxed_typewriter :: proc(step: int) -> bool {
	full, ok := draw_in_texture(TB_W, TB_H, proc() {
		w.draw_text_boxed(LONG, {10, 10}, 16, {width = 150})
	})
	part, _ := draw_in_texture(TB_W, TB_H, proc() {
		w.draw_text_boxed(LONG, {10, 10}, 16, {width = 150}, shown = 30)
	})
	none, _ := draw_in_texture(TB_W, TB_H, proc() {
		w.draw_text_boxed(LONG, {10, 10}, 16, {width = 150}, shown = 0)
	})
	expect(ok, "read the render textures")
	if !ok {return true}
	lit_part, lit_full, moved := 0, 0, 0
	for i := 3; i < len(full); i += 4 {
		if full[i] > 0 {lit_full += 1}
		if part[i] > 0 {
			lit_part += 1
			if part[i] != full[i] {moved += 1}
		}
	}
	expect(
		lit_part > 50 && lit_part < lit_full / 2,
		fmt.tprintf("some of the text shows (%d of %d)", lit_part, lit_full),
	)
	expect(
		moved == 0,
		fmt.tprintf("what shows is where the full text has it (%d pixels differ)", moved),
	)
	expect(ink_of(none, TB_W, TB_H).lines == 0, "shown = 0 draws nothing")
	return true
}

// A span colours its bytes; the rest keeps the text's colour.
test_text_boxed_spans :: proc(step: int) -> bool {
	pixels, ok := draw_in_texture(TB_W, TB_H, proc() {
		spans := []w.Text_Span{{start = 5, end = 9, color = {255, 0, 0, 255}}}
		w.draw_text_boxed("Take this key", {10, 10}, 24, {}, w.WHITE, spans = spans)
	})
	expect(ok, "read the render texture")
	if !ok {return true}
	head := w.measure_text("Take ", 24).x
	tail := w.measure_text("Take this", 24).x
	red, white_in_span, red_outside := 0, 0, 0
	for y in 0 ..< TB_H {
		for x in 0 ..< TB_W {
			p := pixels[(y * TB_W + x) * 4:]
			if p[3] < 250 {continue}
			fx := f32(x - 10)
			in_span := fx > head + 1 && fx < tail - 1
			is_red := p[0] > 200 && p[1] < 40
			if is_red && in_span {red += 1}
			if is_red && !in_span && (fx < head - 1 || fx > tail + 1) {red_outside += 1}
			if !is_red && in_span {white_in_span += 1}
		}
	}
	expect(red > 20, "the span's word is red")
	expect(white_in_span == 0, "nothing else in the span's word")
	expect(red_outside == 0, "no red outside the span")
	return true
}

// A pixel font at its pixel size (or a whole multiple) lands every glyph
// edge on a target pixel: coverage is all or nothing, no grey edges. A
// smooth font has no pixel size.
test_text_pixel_font :: proc(step: int) -> bool {
	size, ok := w.get_font_pixel_size(micro5_font())
	expect(ok && size == 11, fmt.tprintf("Micro 5's pixel size is 11 (got %v, %v)", size, ok))
	_, smooth := w.get_font_pixel_size(w.get_default_font())
	expect(!smooth, "Roboto is not a pixel font")
	for k in 1 ..= 3 {
		@(static) kk: int
		kk = k
		pixels, read := draw_in_texture(TB_W, TB_H, proc() {
			w.draw_text_boxed_ex(micro5_font(), LONG, {3, 4}, 11 * f32(kk), {width = 300})
		})
		expect(read, "read the render texture")
		if !read {continue}
		lit, grey := 0, 0
		for i := 3; i < len(pixels); i += 4 {
			if pixels[i] == 255 {lit += 1} else if pixels[i] != 0 {grey += 1}
		}
		expect(lit > 100, "the pixel font drew")
		expect(
			grey == 0,
			fmt.tprintf("no partly covered pixels at size %d (%d grey)", 11 * k, grey),
		)
	}
	// On the screen, at its scale (2x: rasterised at 22), still all or nothing.
	w.draw_text_boxed_ex(micro5_font(), "Old Key", {20.4, 20.6}, 11, {})
	s := snap()
	grey := 0
	for i := 0; i < len(s.pixels); i += 4 {
		if s.pixels[i] != 0 && s.pixels[i] != 255 {grey += 1}
	}
	expect(
		grey == 0 || scale != math.floor(scale),
		fmt.tprintf("no grey pixels on screen at scale %v (%d)", scale, grey),
	)
	return true
}

// Text is rasterised at the target's pixel size and placed on whole pixels:
// drawn at a fractional logical position on a scaled screen (and through a
// fractional transform), it is pixel for pixel the same as the same string
// drawn at size × scale at the rounded pixel position in a 1:1 render
// texture. Before, glyphs were rasterised at 1x and stretched.
test_text_pixel_aligned :: proc(step: int) -> bool {
	TEXT :: "Hag 123 ~ Wq"
	fw, fh := w.get_framebuffer_size()
	rt := w.create_render_texture(fw, fh)
	defer w.destroy_render_texture(&rt)

	w.draw_text(TEXT, {20.3, 30.6}, 16)
	w.push_transform({0.4, 0.2})
	w.draw_text(TEXT, {20, 80}, 13)
	w.pop_transform()

	w.set_render_texture(rt, w.BLACK)
	w.draw_text(TEXT, {math.round(20.3 * scale), math.round(30.6 * scale)}, 16 * scale)
	w.draw_text(TEXT, {math.round(20.4 * scale), math.round(80.2 * scale)}, 13 * scale)
	w.reset_render_texture()

	screen := snap()
	baked, bw, bh, ok := w.read_render_texture(rt, context.temp_allocator)
	expect(ok && bw == screen.width && bh == screen.height, "read the render texture")
	if !ok || bw != screen.width {return true}
	lit, different := 0, 0
	for i := 0; i < len(baked); i += 4 {
		if baked[i] > 128 {lit += 1}
		if abs(int(baked[i]) - int(screen.pixels[i])) > 1 {different += 1}
	}
	expect(lit > 100, "the text drew")
	expect(different == 0, "screen text matches 1:1 text at the rounded position")
	if different != 0 {fail("%d pixels differ", different)}

	// What measure_text reports is what draw_text covers (top text only).
	size := w.measure_text(TEXT, 16)
	right := 0
	for y in 0 ..< screen.height / 3 {
		for x in 0 ..< screen.width {
			if screen.pixels[(y * screen.width + x) * 4] > 60 {right = max(right, x)}
		}
	}
	// The ink ends just inside the advance (the last glyph's side bearing).
	ink, end := f32(right) / scale, 20.3 + size.x
	expect(
		ink <= end + 1 && ink >= end - 4,
		fmt.tprintf(
			"the measured width matches the drawn width (ink to %v, advance to %v)",
			ink,
			end,
		),
	)
	return true
}

// Injected events are applied at the start of the next frame.
test_input_injection :: proc(step: int) -> bool {
	switch step {
	case 0:
		expect(!w.key_is_held(.Space), "Space starts released")
		w.inject_key(.Space, true)
		w.inject_mouse_move({100, 50})
		w.inject_mouse_button(.Left, true)
		w.inject_scroll({0, 3})
	case 1:
		expect(w.key_went_down(.Space), "Space went down")
		expect(w.key_is_held(.Space), "Space held")
		expect(w.get_mouse_position() == w.Vec2{100, 50}, "mouse at 100,50")
		expect(w.mouse_button_went_down(.Left), "left button went down")
		expect(w.get_scroll_delta() == w.Vec2{0, 3}, "scroll delta 0,3")
		w.inject_mouse_move({110, 70})
	case 2:
		expect(!w.key_went_down(.Space), "went_down lasts one frame")
		expect(w.key_is_held(.Space), "Space still held")
		expect(w.mouse_button_is_held(.Left), "left button still held")
		expect(w.get_mouse_delta() == w.Vec2{10, 20}, "mouse delta 10,20")
		expect(w.get_scroll_delta() == w.Vec2{}, "scroll delta cleared")
		w.inject_key(.Space, false)
		w.inject_mouse_button(.Left, false)
	case 3:
		expect(w.key_went_up(.Space), "Space went up")
		expect(!w.key_is_held(.Space), "Space released")
		expect(w.mouse_button_went_up(.Left), "left button went up")
		expect(!w.mouse_button_is_held(.Left), "left button released")
		return true
	}
	return false
}

// Typed text is per frame, separate from keys; key_pressed sees repeats.
// Scrolling is in wheel steps on every platform: what macOS and browsers
// report is converted (the window backends call these).
test_scroll_units :: proc(step: int) -> bool {
	// A trackpad's 25 points are 2.5 steps; a wheel's steps stay as they are.
	expect(core.scroll_steps_from_points({0, 25}, precise = true) == {0, 2.5}, "points to steps")
	expect(core.scroll_steps_from_points({0, 1}, precise = false) == {0, 1}, "a wheel notch")
	// The DOM's Y points down: one notch is 100 pixels, 3 lines.
	expect(core.scroll_steps_from_dom({0, 100}, .Pixel) == {0, -1}, "100 DOM pixels")
	expect(core.scroll_steps_from_dom({-3, 0}, .Line) == {1, 0}, "3 DOM lines")
	expect(core.scroll_steps_from_dom({0, -1}, .Page) == {0, 80}, "a DOM page")
	return true
}

test_text_input :: proc(step: int) -> bool {
	switch step {
	case 0:
		expect(w.get_text_input() == "", "no text before any is typed")
		w.inject_text("Hé")
		w.inject_text("\b\t\n\x7f\uf700") // control and macOS function-key codes
		w.inject_text("#1 \"€\"")
		w.inject_key(.Backspace, true)
	case 1:
		expect(w.get_text_input() == "Hé#1 \"€\"", "text arrives in order, controls dropped")
		expect(!w.key_went_down(.H), "text presses no keys")
		expect(w.key_pressed(.Backspace) && w.key_went_down(.Backspace), "a press is pressed")
		w.inject_key(.Backspace, true, repeat = true)
	case 2:
		expect(w.get_text_input() == "", "text lasts one frame")
		expect(!w.key_went_down(.Backspace), "a repeat is not a new press")
		expect(w.key_pressed(.Backspace), "key_pressed sees the repeat")
		w.inject_key(.Backspace, false)
	case 3:
		expect(!w.key_pressed(.Backspace), "released")
		return true
	}
	return false
}

// Files dropped on the window: injected, or as the window delivers them;
// copied, so the event's strings can go; and gone the frame after.
window_drop: [1]string

test_file_drop :: proc(step: int) -> bool {
	switch step {
	case 0:
		expect(len(w.get_dropped_files()) == 0, "nothing dropped yet")
		paths := []string{"/tmp/hero sheet.png", "/tmp/props.png"}
		w.inject_file_drop(paths, {30, 40})
	case 1:
		files := w.get_dropped_files()
		expect(len(files) == 2, "both files arrive")
		expect(
			len(files) == 2 && files[0] == "/tmp/hero sheet.png" && files[1] == "/tmp/props.png",
			"in order",
		)
		expect(w.get_drop_position() == {30, 40}, "where they were dropped")
		expect(w.get_mouse_position() == {30, 40}, "the pointer is there too")
		// The window's own strings, kept until the engine has copied them.
		window_drop[0] = strings.clone("/home/me/über.png")
		backend.headless_push_event(core.File_Drop_Event{paths = window_drop[:], pos = {5, 6}})
	case 2:
		delete(window_drop[0])
		window_drop[0] = ""
		files := w.get_dropped_files()
		expect(len(files) == 1 && files[0] == "/home/me/über.png", "a window's drop arrives")
		expect(w.get_drop_position() == {5, 6}, "at its position")
	case 3:
		expect(len(w.get_dropped_files()) == 0, "a drop lasts one frame")
		return true
	}
	return false
}

// The clipboard: headless, the program's own, holding any text.
test_clipboard :: proc(_: int) -> bool {
	expect(w.get_clipboard_text() == "", "the clipboard starts empty")
	w.set_clipboard_text("local x = 1\n-- é €")
	expect(w.get_clipboard_text() == "local x = 1\n-- é €", "what is set is got back")
	w.set_clipboard_text("")
	expect(w.get_clipboard_text() == "", "and it can be emptied")
	return true
}

// Cursors: system shapes, custom cursors made once and switched between,
// scaled pixel art and its hot spot, hiding, and destroying the one shown.
test_cursors :: proc(_: int) -> bool {
	state := backend.headless_cursor_state()
	expect(
		state.visible && state.custom == 0 && state.system == .Default,
		"the default cursor to start",
	)

	w.set_cursor(.Pointer)
	expect(backend.headless_cursor_state().system == .Pointer, "a system shape is shown")

	// A 2x2 picture: red, green / blue, clear. Hot spot on the blue pixel.
	pixels := [2 * 2 * 4]u8{255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 0, 0, 0, 0}
	arrow := w.create_cursor(pixels[:], 2, 2, 0, 1)
	big := w.create_cursor(pixels[:], 2, 2, 1, 1, scale = 3)
	expect(
		arrow.handle != 0 && big.handle != 0 && arrow.handle != big.handle,
		"two cursors are made",
	)
	expect(arrow.width == 2 && arrow.hot_x == 0 && arrow.hot_y == 1, "the hot spot as given")
	expect(
		big.width == 6 && big.height == 6 && big.hot_x == 4 && big.hot_y == 4,
		"scale 3: 6x6, hot spot in the middle of its block, 4,4",
	)
	expect(backend.headless_cursor_state().system == .Pointer, "making a cursor does not show it")

	img, ok := backend.headless_cursor_image(big.handle)
	expect(
		ok && img.width == 6 && img.height == 6 && img.hot_x == 4 && img.hot_y == 4,
		"the window gets the scaled image",
	)
	if ok {
		px :: proc(img: window_null.Cursor_Image, x, y: int) -> [4]u8 {
			i := (y * img.width + x) * 4
			return {img.pixels[i], img.pixels[i + 1], img.pixels[i + 2], img.pixels[i + 3]}
		}
		expect(px(img, 2, 2) == {255, 0, 0, 255}, "the top-left 3x3 block is red")
		expect(px(img, 3, 0) == {0, 255, 0, 255}, "the top-right block is green")
		expect(px(img, 0, 3) == {0, 0, 255, 255}, "the bottom-left block is blue")
		expect(px(img, 5, 5) == {0, 0, 0, 0}, "the bottom-right block is clear")
	}

	w.set_cursor(arrow)
	expect(backend.headless_cursor_state().custom == arrow.handle, "a custom cursor is shown")
	w.set_cursor(big)
	expect(backend.headless_cursor_state().custom == big.handle, "and another, by switching")
	w.hide_cursor()
	expect(!backend.headless_cursor_state().visible, "hidden")
	w.show_cursor()
	state = backend.headless_cursor_state()
	expect(state.visible && state.custom == big.handle, "shown again: still the custom cursor")

	w.destroy_cursor(&arrow)
	expect(arrow.handle == 0, "destroy_cursor zeroes the Cursor")
	expect(
		backend.headless_cursor_state().custom == big.handle,
		"destroying another cursor leaves this one",
	)
	w.set_cursor(arrow)
	expect(
		backend.headless_cursor_state().custom == big.handle,
		"setting a destroyed cursor changes nothing",
	)
	w.destroy_cursor(&big)
	state = backend.headless_cursor_state()
	expect(
		state.custom == 0 && state.system == .Default,
		"destroying the cursor shown goes back to Default",
	)

	bad := w.create_cursor(pixels[:], 4, 4)
	expect(bad.handle == 0, "too few pixels for the size makes no cursor")

	// set_custom_cursor: made and shown in one call; the next call frees it.
	w.set_custom_cursor(pixels[:], 2, 2, 1, 0)
	first := backend.headless_cursor_state().custom
	expect(first != 0, "set_custom_cursor shows a cursor")
	w.set_custom_cursor(pixels[:], 2, 2)
	second := backend.headless_cursor_state().custom
	_, first_lives := backend.headless_cursor_image(first)
	expect(second != 0 && !first_lives, "the next one replaces it and frees it")

	w.set_cursor(.Default)
	return true
}

// Resizing between frames: screen size, framebuffer and projection follow.
between_resize :: proc(step: int) {
	switch step {
	case 1:
		w.set_headless_size(320, 200)
	case 2:
		w.set_headless_size(WIDTH, HEIGHT)
	}
}

test_resize :: proc(step: int) -> bool {
	sw, sh := w.get_screen_size()
	if step == 1 {
		expect(sw == 320 && sh == 200, "screen size 320x200 after resize")
		fw, fh := w.get_framebuffer_size()
		expect(
			fw == int(320 * scale) && fh == int(200 * scale),
			"framebuffer size is the screen size times the scale",
		)
		w.draw_rect({300, 180, 20, 20}, w.RED)
		pixels, pw, ph, ok := w.read_pixels(context.temp_allocator)
		expect(ok, "read_pixels after resize")
		if ok {
			expect(
				pw == int(320 * scale) && ph == int(200 * scale),
				"framebuffer follows the resize",
			)
			i := ((ph - 2) * pw + (pw - 2)) * 4
			expect_color(
				{pixels[i], pixels[i + 1], pixels[i + 2], pixels[i + 3]},
				w.RED,
				"bottom-right corner in the new projection",
			)
		}
		return false
	}
	expect(sw == WIDTH && sh == HEIGHT, "screen size 640x360")
	w.draw_rect({620, 340, 20, 20}, w.RED)
	s := snap()
	expect(s.width == int(WIDTH * scale) && s.height == int(HEIGHT * scale), "framebuffer size")
	expect_color(at(s, 630, 350), w.RED, "bottom-right corner")
	return step == 2
}

//----------//
// SAMPLING //
//----------//

// A 2x1 texture: a red texel then a blue one.
red_blue_texture :: proc() -> w.Texture {
	pixels := [8]u8{255, 0, 0, 255, 0, 0, 255, 255}
	return w.load_texture(pixels[:], 2, 1)
}

// Nearest returns one texel or the other; linear blends them, half and half
// on the texel boundary and 70/30 at u = 0.4.
test_sampling_linear_filter :: proc(step: int) -> bool {
	nearest := red_blue_texture()
	defer w.destroy_texture(&nearest)
	linear := red_blue_texture()
	defer w.destroy_texture(&linear)
	expect(w.get_texture_filter(linear) == .Nearest, "textures start .Nearest")
	w.set_texture_filter(linear, .Linear)
	expect(w.get_texture_filter(linear) == .Linear, "get_texture_filter reports .Linear")

	w.draw_texture_rect(nearest, {0, 0, 2, 1}, {0, 0, 200, 20})
	w.draw_texture_rect(linear, {0, 0, 2, 1}, {0, 40, 200, 20})
	s := snap()
	expect_color(at(s, 80, 10), {255, 0, 0, 255}, "nearest at u=0.4 is the red texel")
	expect_color(at(s, 120, 10), {0, 0, 255, 255}, "nearest at u=0.6 is the blue texel")
	expect_color(at(s, 80, 50), {178, 0, 77, 255}, "linear at u=0.4 blends 70/30", 2)
	expect_color(at(s, 100, 50), {128, 0, 128, 255}, "linear on the texel boundary", 2)
	expect_color(at(s, 10, 50), {255, 0, 0, 255}, "linear clamps at the left edge", 1)
	return true
}

// A source rect four texels wide over a two-texel texture: clamp stretches
// the last texel, repeat tiles, mirror tiles flipped.
test_sampling_wrap :: proc(step: int) -> bool {
	clamped := red_blue_texture()
	defer w.destroy_texture(&clamped)
	repeated := red_blue_texture()
	defer w.destroy_texture(&repeated)
	mirrored := red_blue_texture()
	defer w.destroy_texture(&mirrored)
	expect(w.get_texture_wrap(clamped) == .Clamp, "textures start .Clamp")
	w.set_texture_wrap(repeated, .Repeat)
	w.set_texture_wrap(mirrored, .Mirror)
	expect(w.get_texture_wrap(repeated) == .Repeat, "get_texture_wrap reports .Repeat")

	src := w.Rect{0, 0, 4, 1}
	w.draw_texture_rect(clamped, src, {0, 0, 200, 20})
	w.draw_texture_rect(repeated, src, {0, 40, 200, 20})
	w.draw_texture_rect(mirrored, src, {0, 80, 200, 20})
	s := snap()
	RED :: w.Color{255, 0, 0, 255}
	BLUE :: w.Color{0, 0, 255, 255}
	expect_color(at(s, 25, 10), RED, "clamp: first texel")
	expect_color(at(s, 125, 10), BLUE, "clamp: past the edge is the edge texel")
	expect_color(at(s, 175, 10), BLUE, "clamp: still the edge texel")
	expect_color(at(s, 75, 50), BLUE, "repeat: second texel")
	expect_color(at(s, 125, 50), RED, "repeat: second copy starts red")
	expect_color(at(s, 175, 50), BLUE, "repeat: second copy ends blue")
	expect_color(at(s, 125, 90), BLUE, "mirror: flipped copy starts blue")
	expect_color(at(s, 175, 90), RED, "mirror: flipped copy ends red")
	return true
}

// The same texture drawn three times in one frame, its filter changed
// between the draws: each draw keeps the filter it was issued with (the
// third reuses the first's cached bind group).
test_sampling_change_mid_frame :: proc(step: int) -> bool {
	tex := red_blue_texture()
	defer w.destroy_texture(&tex)
	w.draw_texture_rect(tex, {0, 0, 2, 1}, {0, 0, 200, 20})
	w.set_texture_filter(tex, .Linear)
	w.draw_texture_rect(tex, {0, 0, 2, 1}, {0, 40, 200, 20})
	w.set_texture_filter(tex, .Nearest)
	w.draw_texture_rect(tex, {0, 0, 4, 1}, {0, 80, 200, 20})
	w.set_texture_wrap(tex, .Repeat)
	w.draw_texture_rect(tex, {0, 0, 4, 1}, {0, 120, 200, 20})
	s := snap()
	expect_color(at(s, 80, 10), {255, 0, 0, 255}, "draw before the change stays nearest")
	expect_color(at(s, 80, 50), {178, 0, 77, 255}, "draw after the change is linear", 2)
	expect_color(at(s, 40, 90), {255, 0, 0, 255}, "draw after changing back is nearest")
	expect_color(at(s, 125, 90), {0, 0, 255, 255}, "draw before set_texture_wrap clamps")
	expect_color(at(s, 125, 130), {255, 0, 0, 255}, "draw after set_texture_wrap repeats")
	return true
}

// Passes the sample through with red and blue swapped, so the result shows
// both that the custom shader ran and how it sampled.
SWAP_SHADER :: `
struct VertexInput {
    @location(0) position: vec2<f32>,
    @location(1) texcoord: vec2<f32>,
    @location(2) color: vec4<f32>,
};
struct VertexOutput {
    @builtin(position) position: vec4<f32>,
    @location(0) texcoord: vec2<f32>,
};
@group(0) @binding(0) var<uniform> projection: mat4x4<f32>;
@group(0) @binding(1) var tex_sampler: sampler;
@group(0) @binding(2) var tex: texture_2d<f32>;
@vertex
fn vs_main(in: VertexInput) -> VertexOutput {
    var out: VertexOutput;
    out.position = projection * vec4<f32>(in.position, 0.0, 1.0);
    out.texcoord = in.texcoord;
    return out;
}
@fragment
fn fs_main(in: VertexOutput) -> @location(0) vec4<f32> {
    return textureSample(tex, tex_sampler, in.texcoord).bgra;
}
`

// The motivating case: a low-resolution render texture with linear
// filtering, stretched over the screen by a post-process shader.
swap_shader: w.Shader
sampling_rt: w.Render_Texture

test_sampling_render_texture_shader :: proc(step: int) -> bool {
	if step == 1 {
		w.destroy_shader(&swap_shader)
		w.destroy_render_texture(&sampling_rt)
		return true
	}
	swap_shader = w.load_shader(SWAP_SHADER)
	sampling_rt = w.create_render_texture(2, 1)
	w.set_texture_filter(sampling_rt.texture, .Linear)

	w.set_camera(nil)
	w.set_render_texture(sampling_rt, w.BLACK)
	w.draw_rect({0, 0, 1, 1}, {255, 0, 0, 255})
	w.draw_rect({1, 0, 1, 1}, {0, 0, 255, 255})
	w.reset_render_texture()

	w.set_shader(&swap_shader)
	w.draw_texture_rect(sampling_rt.texture, {0, 0, 2, 1}, {0, 0, 200, 20})
	w.reset_shader()
	s := snap()
	expect_color(at(s, 10, 10), {0, 0, 255, 255}, "red texel, swapped to blue", 1)
	expect_color(at(s, 80, 10), {77, 0, 178, 255}, "linear blend through the shader", 2)
	expect_color(at(s, 190, 10), {255, 0, 0, 255}, "blue texel, swapped to red", 1)
	return false
}

// More distinct textures in one frame than the bind group list once held
// (256), each drawn twice with a sampler change between.
test_many_textures :: proc(step: int) -> bool {
	N :: 300
	textures: [N]w.Texture
	for i in 0 ..< N {
		pixel := [4]u8{u8(i % 256), 0, 255, 255}
		textures[i] = w.load_texture(pixel[:], 1, 1)
	}
	defer for &tex in textures {
		w.destroy_texture(&tex)
	}
	for i in 0 ..< N {
		x, y := f32(i % 30) * 20, f32(i / 30) * 20
		w.draw_texture_rect(textures[i], {0, 0, 1, 1}, {x, y, 10, 20})
		w.set_texture_filter(textures[i], .Linear)
		w.draw_texture_rect(textures[i], {0, 0, 1, 1}, {x + 10, y, 10, 20})
	}
	s := snap()
	expect_color(at(s, 5, 10), {0, 0, 255, 255}, "first texture")
	expect_color(at(s, 29 * 20 + 15, 9 * 20 + 10), {299 % 256, 0, 255, 255}, "last texture")
	return true
}

//-----------------------//
// FRAGMENT-ONLY SHADERS //
//-----------------------//

// Only the fragment stage and a uniform; the prelude supplies VertexOutput,
// tex, tex_sampler and the vertex stage.
FRAGMENT_TINT_SHADER :: `
struct Params {
    tint: vec4<f32>,
};
@group(1) @binding(0) var<uniform> params: Params;

@fragment
fn fs_main(in: VertexOutput) -> @location(0) vec4<f32> {
    return textureSample(tex, tex_sampler, in.texcoord) * in.color * params.tint;
}
`

fragment_tint_shader: w.Shader

test_fragment_shader_draws :: proc(step: int) -> bool {
	if step == 1 {
		w.destroy_shader(&fragment_tint_shader)
		return true
	}
	ok: bool
	fragment_tint_shader, ok = w.load_fragment_shader(FRAGMENT_TINT_SHADER)
	expect(ok, "fragment-only shader compiles")
	tex := red_blue_texture()
	defer w.destroy_texture(&tex)

	w.set_shader(&fragment_tint_shader)
	w.set_shader_uniform(&fragment_tint_shader, "tint", [4]f32{1, 0.5, 0, 1})
	w.draw_rect({0, 0, 100, 50}, w.WHITE)
	w.draw_rect({100, 0, 100, 50}, {255, 255, 255, 128}) // arrives premultiplied
	w.draw_texture_rect(tex, {0, 0, 2, 1}, {200, 0, 100, 50})
	w.reset_shader()
	w.draw_rect({300, 0, 100, 50}, w.WHITE)
	s := snap()
	expect_color(at(s, 50, 25), {255, 128, 0, 255}, "white times the tint uniform", 1)
	expect_color(at(s, 150, 25), {128, 64, 0, 255}, "premultiplied vertex colour", 1)
	expect_color(at(s, 225, 25), {255, 0, 0, 255}, "texture sampled through the prelude", 1)
	expect_color(at(s, 275, 25), {0, 0, 0, 255}, "blue texel tinted away", 1)
	expect_color(at(s, 350, 25), w.WHITE, "default shader after reset_shader")
	return false
}

// A syntax error: ok = false, no crash, and drawing with the shader falls
// back to the default shader, the same as for a full shader.
BROKEN_FRAGMENT_SHADER :: `
@fragment
fn fs_main(in: VertexOutput) -> @location(0) vec4<f32> {
    return this is not wgsl;
}
`

broken_fragment: w.Shader
broken_full: w.Shader

test_fragment_shader_compile_error :: proc(step: int) -> bool {
	if step == 1 {
		w.destroy_shader(&broken_fragment)
		w.destroy_shader(&broken_full)
		return true
	}
	ok_fragment, ok_full: bool
	broken_fragment, ok_fragment = w.load_fragment_shader(BROKEN_FRAGMENT_SHADER)
	broken_full, ok_full = w.load_shader(BROKEN_FRAGMENT_SHADER)
	expect(!ok_fragment, "fragment-only shader with a syntax error reports ok = false")
	expect(!ok_full, "full shader with a syntax error reports ok = false")

	w.set_shader(&broken_fragment)
	w.draw_rect({0, 0, 100, 50}, w.RED)
	w.set_shader(&broken_full)
	w.draw_rect({100, 0, 100, 50}, w.GREEN)
	w.reset_shader()
	s := snap()
	expect_color(at(s, 50, 25), w.RED, "broken fragment-only shader draws with the default")
	expect_color(at(s, 150, 25), w.GREEN, "broken full shader draws with the default")
	return false
}

// get_frame_count is the frame being run: one more each frame, and (as this
// test program counts its own frames) equal to the number of frames so far.
frames_run: int
first_frame_count: int

test_frame_count :: proc(step: int) -> bool {
	if step == 0 {
		first_frame_count = w.get_frame_count()
		expect(first_frame_count == frames_run, "get_frame_count == frames run before this one")
	} else {
		expect(w.get_frame_count() == first_frame_count + step, "get_frame_count advances by 1")
	}
	return step == 2
}

// save_render_texture writes the texture at its own pixel size (whatever the
// window's scale) with straight alpha, like read_render_texture.
test_save_render_texture :: proc(step: int) -> bool {
	OUT :: "build/tests-render-rt.png"
	rt := w.create_render_texture(24, 8)
	defer w.destroy_render_texture(&rt)
	w.set_render_texture(rt, w.BLANK)
	w.draw_rect({0, 0, 12, 8}, w.RED)
	w.draw_rect({12, 0, 12, 8}, w.Color{0, 255, 0, 128})
	w.reset_render_texture()
	expect(w.save_render_texture(rt, OUT), "save_render_texture ok")
	expect(!w.save_render_texture(rt, "build/no-such-dir/rt.png"), "unwritable path fails")

	img, err := png.load_from_file(OUT, {.alpha_add_if_missing}, context.temp_allocator)
	expect(err == nil, "PNG loads")
	if err != nil {
		return true
	}
	defer image.destroy(img, context.temp_allocator)
	expect(img.width == 24 && img.height == 8, "PNG is the texture's size")
	expect(img.channels == 4 && img.depth == 8, "PNG is RGBA8")
	if img.width == 24 && img.height == 8 && img.channels == 4 {
		p := img.pixels[:]
		px :: proc(p: []u8, x, y: int) -> w.Color {
			i := (y * 24 + x) * 4
			return {p[i], p[i + 1], p[i + 2], p[i + 3]}
		}
		expect_color(px(p, 2, 4), w.RED, "opaque red half")
		expect_color(px(p, 20, 4), {0, 255, 0, 128}, "50% green half, straight alpha", 1)
	}
	return true
}

// A source rect is taken literally (left edge x, right edge x + w), so the
// flip idiom is {x + w, y, -w, h}: the same texels, mirrored. The texture
// is 4x2: black on the left, red/green over blue/white on the right.
test_negative_source_flips :: proc(step: int) -> bool {
	K :: w.Color{0, 0, 0, 255}
	R :: w.Color{255, 0, 0, 255}
	G :: w.Color{0, 255, 0, 255}
	B :: w.Color{0, 0, 255, 255}
	W :: w.Color{255, 255, 255, 255}
	rows := [2][4]w.Color{{K, K, R, G}, {K, K, B, W}}
	tex := w.load_texture((cast([^]u8)&rows)[:size_of(rows)], 4, 2)
	defer w.destroy_texture(&tex)

	Case :: struct {
		src:            w.Rect,
		tl, tr, bl, br: w.Color,
		what:           string,
	}
	cases := [?]Case {
		{{2, 0, 2, 2}, R, G, B, W, "unflipped"},
		{{4, 0, -2, 2}, G, R, W, B, "negative width"},
		{{2, 2, 2, -2}, B, W, R, G, "negative height"},
		{{4, 2, -2, -2}, W, B, G, R, "both negative"},
		{
			{2, 0, -2, 2},
			K,
			K,
			K,
			K,
			"negative width from the near edge samples the neighbouring texels",
		},
	}
	for c, i in cases {
		x := f32(i) * 120
		w.draw_texture_rect(tex, c.src, {x, 0, 100, 100})
		w.draw_texture_ex(tex, c.src, {x, 120, 100, 100}, {}, 0)
	}
	s := snap()
	for c, i in cases {
		x := f32(i) * 120
		for y in ([2]f32{0, 120}) {
			name := fmt.tprintf("%s %s", y == 0 ? "draw_texture_rect" : "draw_texture_ex", c.what)
			expect_color(at(s, x + 25, y + 25), c.tl, fmt.tprintf("%s: top left", name), 4)
			expect_color(at(s, x + 75, y + 25), c.tr, fmt.tprintf("%s: top right", name), 4)
			expect_color(at(s, x + 25, y + 75), c.bl, fmt.tprintf("%s: bottom left", name), 4)
			expect_color(at(s, x + 75, y + 75), c.br, fmt.tprintf("%s: bottom right", name), 4)
		}
	}
	return true
}

//-------//
// AUDIO //
//-------//

// Headless audio mixes one frame's worth per frame (800 stereo samples at
// 48 kHz and 1/60 s) and keeps it while capturing; the tests below play
// generated tones and read the mix back.

AUDIO_FRAME :: w.AUDIO_CAPTURE_SAMPLE_RATE / 60

audio_first: int // the frame capture began on
tone_source: w.Audio_Source

// `seconds` of a sine at `hz`, mono, at `rate` (temp-allocated).
tone :: proc(
	hz: f32,
	seconds: f32,
	rate: int = w.AUDIO_CAPTURE_SAMPLE_RATE,
	amplitude: f32 = 0.5,
) -> []f32 {
	n := int(seconds * f32(rate))
	out := make([]f32, n, context.temp_allocator)
	for &s, i in out {
		s = amplitude * math.sin(2 * math.PI * hz * f32(i) / f32(rate))
	}
	return out
}

// One channel (0 left, 1 right) of interleaved stereo.
channel :: proc(stereo: []f32, c: int) -> []f32 {
	out := make([]f32, len(stereo) / 2, context.temp_allocator)
	for &s, i in out {
		s = stereo[i * 2 + c]
	}
	return out
}

// The pitch of a steady tone, from how often it crosses zero.
pitch_of :: proc(samples: []f32) -> f32 {
	crossings := 0
	for i in 1 ..< len(samples) {
		if (samples[i - 1] < 0) != (samples[i] < 0) {
			crossings += 1
		}
	}
	return f32(crossings) / 2 / (f32(len(samples)) / w.AUDIO_CAPTURE_SAMPLE_RATE)
}

near :: proc(got, want, tolerance: f32) -> bool {
	return abs(got - want) <= tolerance
}

// A tone played on frame N starts at the very start of frame N's audio and
// is silent before it; it has the pitch and length it was made with, and
// nothing is left after it ends.
test_audio_samples_play :: proc(step: int) -> bool {
	switch step {
	case 0:
		tone_source = w.load_audio_from_samples(tone(440, 0.1))
		expect(tone_source != w.AUDIO_SOURCE_NONE, "load_audio_from_samples gives a source")
		expect(near(w.get_audio_duration(tone_source), 0.1, 0.001), "duration 0.1 s")
		expect(w.begin_audio_capture(), "begin_audio_capture in a headless run")
		audio_first = w.get_frame_count()
	case 2:
		w.play_audio(tone_source)
	case 10:
		frames := w.get_audio_capture_frames(audio_first, 10)
		expect(len(frames) == 10 * AUDIO_FRAME * 2, "10 frames of stereo captured")
		expect(len(w.get_audio_capture()) == 10 * AUDIO_FRAME * 2, "the whole capture so far")
		expect(
			w.audio_rms(w.get_audio_capture_frames(audio_first, 2)) == 0,
			"silent before the play",
		)
		played := w.get_audio_capture_frames(audio_first + 2)
		// The sine's first samples, 0 then 0.029, a sample late: the sound's
		// resampler holds one.
		expect(
			played[2] == 0 && near(played[4], 0.0288, 0.001),
			"the tone starts on its frame's first samples",
		)
		expect(played[5] == played[4], "mono plays in both channels")
		loud := w.get_audio_capture_frames(audio_first + 2, 6) // 0.1 s
		rms := w.audio_rms(channel(loud, 0))
		if !near(rms, 0.5 * math.SQRT_TWO / 2, 0.02) {fail("tone rms %v, want about 0.354", rms)}
		hz := pitch_of(channel(loud, 0))
		if !near(hz, 440, 10) {fail("tone pitch %v Hz, want 440", hz)}
		expect(
			w.audio_rms(w.get_audio_capture_frames(audio_first + 8, 2)) == 0,
			"silent once the 0.1 s tone ends",
		)
		w.end_audio_capture()
		w.destroy_audio(tone_source)
		return true
	}
	return false
}

// Samples at another rate are resampled to the mix's: a 440 Hz tone made at
// 22050 Hz still sounds at 440 Hz for its 0.1 s.
test_audio_samples_resampled :: proc(step: int) -> bool {
	switch step {
	case 0:
		tone_source = w.load_audio_from_samples(tone(440, 0.1, 22050), 1, 22050)
		expect(near(w.get_audio_duration(tone_source), 0.1, 0.001), "duration 0.1 s")
		w.begin_audio_capture()
		audio_first = w.get_frame_count()
		w.play_audio(tone_source)
	case 8:
		loud := channel(w.get_audio_capture_frames(audio_first, 6), 0)
		hz := pitch_of(loud[100:len(loud) - 100])
		if !near(hz, 440, 10) {fail("resampled pitch %v Hz, want 440", hz)}
		expect(w.audio_rms(w.get_audio_capture_frames(audio_first + 7)) == 0, "ends after 0.1 s")
		w.end_audio_capture()
		w.destroy_audio(tone_source)
		return true
	}
	return false
}

// reload_audio_from_samples swaps the sound behind a handle: what was
// playing stops, and the next play is the new sound.
test_audio_reload_samples :: proc(step: int) -> bool {
	@(static) playing: w.Audio_Instance
	switch step {
	case 0:
		tone_source = w.load_audio_from_samples(tone(440, 1))
		w.begin_audio_capture()
		audio_first = w.get_frame_count()
		playing = w.play_audio(tone_source)
	case 3:
		expect(w.is_audio_playing(playing), "the 1 s tone is still playing")
		expect(w.reload_audio_from_samples(tone_source, tone(880, 0.5)), "reload ok")
		expect(!w.is_audio_playing(playing), "reloading stopped it")
		expect(near(w.get_audio_duration(tone_source), 0.5, 0.001), "new duration")
	case 4:
		expect(
			w.audio_rms(w.get_audio_capture_frames(audio_first + 3)) == 0,
			"silent after the reload",
		)
		w.play_audio(tone_source)
	case 10:
		hz := pitch_of(channel(w.get_audio_capture_frames(audio_first + 4, 6), 0))
		if !near(hz, 880, 15) {fail("reloaded pitch %v Hz, want 880", hz)}
		expect(
			!w.reload_audio_from_samples(w.AUDIO_SOURCE_NONE, tone(1, 0.1)),
			"unknown source fails",
		)
		w.stop_all_audio()
		w.end_audio_capture()
		w.destroy_audio(tone_source)
		return true
	}
	return false
}

// The capture is the mix as heard: volume scales it, and a sound panned
// hard left is silent on the right.
test_audio_volume_and_pan :: proc(step: int) -> bool {
	switch step {
	case 0:
		tone_source = w.load_audio_from_samples(tone(440, 0.2))
		w.begin_audio_capture()
		audio_first = w.get_frame_count()
		params := w.default_audio_play_params()
		params.volume = 0.5
		params.pan = -1
		w.play_audio(tone_source, params)
	case 4:
		mix := w.get_audio_capture_frames(audio_first, 4)
		left := w.audio_rms(channel(mix, 0))
		right := w.audio_rms(channel(mix, 1))
		if !near(
			left,
			0.5 * 0.5 * math.SQRT_TWO / 2,
			0.02,
		) {fail("left rms %v, want about 0.177", left)}
		if right > 0.001 {fail("right rms %v, want silence", right)}
		w.end_audio_capture()
		w.destroy_audio(tone_source)
		return true
	}
	return false
}

// save_audio_capture writes a 16-bit stereo WAV that loads back as audio of
// the same length.
test_audio_capture_wav :: proc(step: int) -> bool {
	OUT :: "build/tests-render-capture.wav"
	switch step {
	case 0:
		tone_source = w.load_audio_from_samples(tone(440, 0.05))
		w.begin_audio_capture()
		w.play_audio(tone_source)
	case 5:
		expect(w.save_audio_capture(OUT), "save_audio_capture ok")
		data, err := os.read_entire_file(OUT, context.temp_allocator)
		expect(err == nil, "WAV readable")
		expect(len(data) == 44 + 5 * AUDIO_FRAME * 2 * 2, "header + 5 frames of 16-bit stereo")
		expect(string(data[0:4]) == "RIFF" && string(data[8:12]) == "WAVE", "RIFF WAVE header")
		back := w.load_audio(OUT)
		expect(near(w.get_audio_duration(back), 5.0 / 60, 0.001), "loads back, 5 frames long")
		w.destroy_audio(back)
		w.end_audio_capture()
		w.destroy_audio(tone_source)
		return true
	}
	return false
}

// A 6x6 picture with 2-pixel margins: red corners, green top and bottom
// edges, yellow sides, and a middle of a blue column and a cyan one.
// Drawn 4x, the corners keep their 8x8 size however big the box; with
// Repeat the middle shows whole copies; a box smaller than its corners
// shrinks them.
test_nine_slice :: proc(step: int) -> bool {
	R :: [4]u8{255, 0, 0, 255}
	G :: [4]u8{0, 255, 0, 255}
	Y :: [4]u8{255, 255, 0, 255}
	B :: [4]u8{0, 0, 255, 255}
	C :: [4]u8{0, 255, 255, 255}
	rows := [6][6][4]u8 {
		{R, R, G, G, R, R},
		{R, R, G, G, R, R},
		{Y, Y, B, C, Y, Y},
		{Y, Y, B, C, Y, Y},
		{R, R, G, G, R, R},
		{R, R, G, G, R, R},
	}
	pixels: [6 * 6 * 4]u8
	for row, y in rows {
		for c, x in row {
			c := c
			copy(pixels[(y * 6 + x) * 4:], c[:])
		}
	}
	tex := w.load_texture(pixels[:], 6, 6)
	defer w.destroy_texture(&tex)
	margins := w.Nine_Slice{2, 2, 2, 2}

	w.draw_texture_nine_slice(tex, {0, 0, 6, 6}, margins, {10, 10, 200, 100}, scale = 4)
	w.draw_texture_nine_slice(
		tex,
		{0, 0, 6, 6},
		margins,
		{10, 150, 202, 100},
		scale = 4,
		middle = .Repeat,
	)
	w.draw_texture_nine_slice(tex, {0, 0, 6, 6}, margins, {300, 10, 10, 10}, scale = 4)
	s := snap()
	expect_color(at(s, 12, 12), {255, 0, 0, 255}, "top-left corner")
	expect_color(at(s, 16, 16), {255, 0, 0, 255}, "corner keeps its 8 px size")
	expect_color(at(s, 20, 12), {0, 255, 0, 255}, "top edge starts after the corner")
	expect_color(at(s, 205, 12), {255, 0, 0, 255}, "top-right corner")
	expect_color(at(s, 12, 60), {255, 255, 0, 255}, "left edge")
	expect_color(at(s, 205, 105), {255, 0, 0, 255}, "bottom-right corner")
	expect_color(at(s, 60, 60), {0, 0, 255, 255}, "stretched middle: blue half")
	expect_color(at(s, 150, 60), {0, 255, 255, 255}, "stretched middle: cyan half")
	expect_color(at(s, 20, 200), {0, 0, 255, 255}, "repeated middle, first copy blue")
	expect_color(at(s, 24, 200), {0, 255, 255, 255}, "repeated middle, first copy cyan")
	expect_color(at(s, 28, 200), {0, 0, 255, 255}, "repeated middle, second copy")
	expect_color(at(s, 203, 200), {0, 0, 255, 255}, "repeated middle, last copy cut short")
	expect_color(at(s, 207, 200), {255, 255, 0, 255}, "right edge after the cut copy")
	expect_color(at(s, 301, 11), {255, 0, 0, 255}, "small box: top-left corner")
	expect_color(at(s, 308, 18), {255, 0, 0, 255}, "small box: corners shrink to fit")
	return true
}
