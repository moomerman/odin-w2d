package engine

import "core:math"
import "vendor:fontstash"

// Text is rasterised at the size it lands on the target, in physical
// pixels: the requested size times the target's pixel density (the HiDPI
// scale on screen, 1 in a render texture), the camera's zoom and the
// transform stack's scale. Glyphs are then placed in whole target pixels
// whenever the mapping is an unrotated, uniform scale, so text is drawn
// 1:1 from the atlas and stays sharp. Rotated or skewed text is drawn from
// the same atlas with linear filtering. Sizes and positions given to the
// text procs stay in drawing units (logical pixels on screen).

FONT_ATLAS_SIZE :: 1024

@(private = "file")
Font_Data :: struct {
	fs_font: int, // fontstash font index
	atlas:   Texture,
}

@(private = "package")
Text_State :: struct {
	fs:       fontstash.FontContext,
	fonts:    [dynamic]Font_Data,
	rgba_buf: [dynamic]u8, // reusable staging buffer for atlas RGBA expansion
}

@(private = "package")
text_state: Text_State

@(private = "file")
DEFAULT_FONT :: #load("fonts/roboto.ttf")

// Initialize the text subsystem. Called from on_renderer_initialized.
@(private = "package")
text_init :: proc() {
	fontstash.Init(&text_state.fs, FONT_ATLAS_SIZE, FONT_ATLAS_SIZE, .TOPLEFT)
	fontstash.SetAlignVertical(&text_state.fs, .TOP)

	// Set up the atlas resize callback so we can recreate the GPU texture.
	text_state.fs.callbackResize = _on_atlas_resize

	// Sentinel at index 0 (invalid font).
	text_state.fonts = make([dynamic]Font_Data)
	append(&text_state.fonts, Font_Data{})

	// Load the embedded default font.
	_ = load_font(DEFAULT_FONT)
}

// Shut down the text subsystem. Called from engine_shutdown.
@(private = "package")
text_shutdown :: proc() {
	// Destroy font atlas textures.
	for &fd in text_state.fonts {
		if fd.atlas.handle != {} {
			ctx.renderer.destroy_texture(fd.atlas.handle)
			fd.atlas.handle = {}
		}
	}
	delete(text_state.fonts)
	delete(text_state.rgba_buf)
	fontstash.Destroy(&text_state.fs)
}

// Load a font from TTF data. Returns a Font handle.
load_font :: proc(data: []u8) -> Font {
	fs := &text_state.fs
	idx := fontstash.AddFontMem(fs, "font", data, false)
	if idx == fontstash.INVALID {
		return Font(0)
	}

	// Create the atlas texture for this font entry.
	// All fonts share the same fontstash atlas, so only create a texture once.
	atlas_tex: Texture
	if len(text_state.fonts) == 1 {
		// First real font — create the atlas texture.
		atlas_tex = Texture {
			handle = ctx.renderer.create_texture_empty(fs.width, fs.height),
			width  = fs.width,
			height = fs.height,
		}
		set_texture_filter(atlas_tex, .Linear) // for rotated text; aligned text is 1:1
	} else {
		// Reuse the atlas texture from the first font.
		atlas_tex = text_state.fonts[1].atlas
	}

	append(&text_state.fonts, Font_Data{fs_font = idx, atlas = atlas_tex})
	return Font(len(text_state.fonts) - 1)
}

// Get the default font handle.
get_default_font :: proc() -> Font {
	return Font(1) // First loaded font after sentinel.
}

// Draw text at the given position with the default font.
draw_text :: proc(text: string, pos: Vec2, size: f32, color: Color = WHITE) {
	draw_text_ex(get_default_font(), text, pos, size, color)
}

// Draw text at the given position with a specific font.
draw_text_ex :: proc(font: Font, text: string, pos: Vec2, size: f32, color: Color = WHITE) {
	if int(font) <= 0 || int(font) >= len(text_state.fonts) {
		return
	}

	fd := &text_state.fonts[int(font)]
	fs := &text_state.fs

	// Map drawing units to target pixels and rasterise at that scale.
	m := _units_to_pixels()
	scale := math.sqrt(abs(m.a * m.d - m.b * m.c))
	if scale <= 0 {
		return
	}
	fontstash.SetFont(fs, fd.fs_font)
	fontstash.SetSize(fs, size * scale)

	// Sync atlas to GPU before drawing.
	_update_font(fd)

	// Axis aligned: lay the glyphs out in target pixels from a whole-pixel
	// origin (fontstash places each glyph on whole pixels from there), then
	// map the quads back to drawing units. Otherwise lay out in drawing
	// units scaled up, and scale the quads back down.
	eps := 1e-4 * scale
	aligned := abs(m.b) < eps && abs(m.c) < eps && m.a > 0 && abs(m.a - m.d) < eps
	origin := pos * scale
	if aligned {
		p := transform_point(m, pos)
		origin = {math.round(p.x), math.round(p.y)}
	}

	iter := fontstash.TextIterInit(fs, origin.x, origin.y, text)
	quad: fontstash.Quad

	for fontstash.TextIterNext(fs, &iter, &quad) {
		// After iterating, new glyphs may have been rasterized.
		_update_font(fd)

		// Build UV coordinates (already normalized 0-1 from fontstash).
		uv := [4][2]f32 {
			{quad.s0, quad.t0}, // top-left
			{quad.s1, quad.t0}, // top-right
			{quad.s1, quad.t1}, // bottom-right
			{quad.s0, quad.t1}, // bottom-left
		}

		// Destination rect in drawing units.
		dst := Rect {
			x = quad.x0 / scale,
			y = quad.y0 / scale,
			w = (quad.x1 - quad.x0) / scale,
			h = (quad.y1 - quad.y0) / scale,
		}
		if aligned {
			dst.x = (quad.x0 - m.tx) / m.a
			dst.y = (quad.y0 - m.ty) / m.d
		}

		emit_quad(dst, uv, fd.atlas.handle, color)
	}
}

// Draw outlined text with the default font.
draw_text_outlined :: proc(
	text: string,
	pos: Vec2,
	size: f32,
	color: Color = WHITE,
	outline_color: Color = BLACK,
	outline_size: f32 = 1,
) {
	draw_text_outlined_ex(get_default_font(), text, pos, size, color, outline_color, outline_size)
}

// Draw outlined text with a specific font.
draw_text_outlined_ex :: proc(
	font: Font,
	text: string,
	pos: Vec2,
	size: f32,
	color: Color = WHITE,
	outline_color: Color = BLACK,
	outline_size: f32 = 1,
) {
	d := int(outline_size)
	if d < 1 {
		d = 1
	}

	// Draw outline passes at surrounding offsets.
	for dy in -d ..= d {
		for dx in -d ..= d {
			if dx == 0 && dy == 0 {
				continue
			}
			draw_text_ex(font, text, {pos.x + f32(dx), pos.y + f32(dy)}, size, outline_color)
		}
	}

	// Draw main text on top.
	draw_text_ex(font, text, pos, size, color)
}

// Measure the dimensions of text with the default font.
measure_text :: proc(text: string, size: f32) -> Vec2 {
	return measure_text_ex(get_default_font(), text, size)
}

// Measure the dimensions of text with a specific font.
measure_text_ex :: proc(font: Font, text: string, size: f32) -> Vec2 {
	if int(font) <= 0 || int(font) >= len(text_state.fonts) {
		return {}
	}

	fd := &text_state.fonts[int(font)]
	fs := &text_state.fs

	// Measured at the screen's pixel density, as draw_text lays text out
	// there, so a measured width matches the drawn one.
	density := _screen_density()
	fontstash.SetFont(fs, fd.fs_font)
	fontstash.SetSize(fs, size * density)

	bounds: [4]f32
	advance := fontstash.TextBounds(fs, text, 0, 0, &bounds)
	_, _, line_height := fontstash.VerticalMetrics(fs)

	return {advance / density, line_height / density}
}

// Target pixels per drawing unit on screen: the HiDPI scale.
@(private = "file")
_screen_density :: proc() -> f32 {
	ww, _ := ctx.window.get_window_size()
	fw, _ := ctx.window.get_framebuffer_size()
	if ww <= 0 || fw <= 0 {
		return 1
	}
	return f32(fw) / f32(ww)
}

// The map from the current drawing units to target pixels: the transform
// stack, then the camera, then the target's pixel density.
@(private = "file")
_units_to_pixels :: proc() -> Transform {
	density: f32 = 1 // a render texture's units are its pixels
	if _, in_texture := ctx.target_size.?; !in_texture {
		density = _screen_density()
	}
	m := Transform {
		a = density,
		d = density,
	}
	if c, ok := ctx.camera.?; ok {
		z := c.zoom if c.zoom != 0 else 1
		view := transform_mul(
			Transform{a = z, d = z, tx = c.offset.x, ty = c.offset.y},
			transform_make({}, c.rotation),
		)
		view = transform_mul(view, Transform{a = 1, d = 1, tx = -c.target.x, ty = -c.target.y})
		m = transform_mul(m, view)
	}
	return transform_mul(m, get_transform())
}

// Vertical metrics of a font at a given size, in pixels. draw_text places
// the TOP of the line box at pos.y, so to put text on a baseline at y use
// pos.y = y - ascent. descent is negative (below the baseline).
get_font_metrics :: proc(font: Font, size: f32) -> (ascent, descent, line_height: f32) {
	if int(font) <= 0 || int(font) >= len(text_state.fonts) {
		return
	}
	fd := &text_state.fonts[int(font)]
	fs := &text_state.fs
	fontstash.SetFont(fs, fd.fs_font)
	fontstash.SetSize(fs, size)
	return fontstash.VerticalMetrics(fs)
}

// Sync any dirty atlas regions to the GPU texture.
@(private = "file")
_update_font :: proc(fd: ^Font_Data) {
	fs := &text_state.fs
	dirty: [4]f32

	if !fontstash.ValidateTexture(fs, &dirty) {
		return
	}

	// Extract dirty region dimensions.
	dx := int(dirty[0])
	dy := int(dirty[1])
	dw := int(dirty[2]) - dx
	dh := int(dirty[3]) - dy

	if dw <= 0 || dh <= 0 {
		return
	}

	// Expand single-channel atlas coverage to premultiplied white (a, a, a, a)
	// for the dirty region.
	// Reuse the persistent staging buffer, growing only when needed.
	needed := dw * dh * 4
	resize(&text_state.rgba_buf, needed)

	for row in 0 ..< dh {
		for col in 0 ..< dw {
			src_idx := (dy + row) * fs.width + (dx + col)
			alpha := fs.textureData[src_idx]
			dst_idx := (row * dw + col) * 4
			text_state.rgba_buf[dst_idx + 0] = alpha
			text_state.rgba_buf[dst_idx + 1] = alpha
			text_state.rgba_buf[dst_idx + 2] = alpha
			text_state.rgba_buf[dst_idx + 3] = alpha
		}
	}

	ctx.renderer.update_texture(fd.atlas.handle, text_state.rgba_buf[:needed], dx, dy, dw, dh)
}

// Called by fontstash when the atlas needs to expand.
@(private = "file")
_on_atlas_resize :: proc(data: rawptr, w, h: int) {
	// Destroy old atlas texture and create a new, larger one.
	if len(text_state.fonts) > 1 {
		old_handle := text_state.fonts[1].atlas.handle
		if old_handle != {} {
			ctx.renderer.destroy_texture(old_handle)
		}

		new_atlas := Texture {
			handle = ctx.renderer.create_texture_empty(w, h),
			width  = w,
			height = h,
		}
		set_texture_filter(new_atlas, .Linear)

		// Update all font entries to point to the new atlas.
		for i in 1 ..< len(text_state.fonts) {
			text_state.fonts[i].atlas = new_atlas
		}
	}
}
