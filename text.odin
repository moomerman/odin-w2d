package engine

import "core:c"
import "core:math"
import "core:unicode/utf8"
import "vendor:fontstash"
import stbtt "vendor:stb/truetype"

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

// Load a font from TTF data. Returns a Font handle; 0 (no font) before the
// renderer is up, as in a test with no window, where text draws nothing
// and measures as nothing.
load_font :: proc(data: []u8) -> Font {
	if text_state.fonts == nil {return Font(0)}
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
	fd, fs, m, scale, ok := _begin_text(font, size)
	if !ok {return}
	_draw_line(fd, fs, text, pos, m, scale, color)
}

// Look up a font, size fontstash for the current target and return the
// map from drawing units to target pixels (see the top of this file).
@(private = "file")
_begin_text :: proc(
	font: Font,
	size: f32,
) -> (
	fd: ^Font_Data,
	fs: ^fontstash.FontContext,
	m: Transform,
	scale: f32,
	ok: bool,
) {
	if int(font) <= 0 || int(font) >= len(text_state.fonts) {
		return
	}
	fd = &text_state.fonts[int(font)]
	fs = &text_state.fs

	// Map drawing units to target pixels and rasterise at that scale.
	m = _units_to_pixels()
	scale = math.sqrt(abs(m.a * m.d - m.b * m.c))
	if scale <= 0 {
		return
	}
	fontstash.SetFont(fs, fd.fs_font)
	fontstash.SetSize(fs, size * scale)

	// Sync atlas to GPU before drawing.
	_update_font(fd)
	return fd, fs, m, scale, true
}

// What _draw_line needs to draw part of a longer text: the characters
// before `first_rune` are drawn, the rest hidden, and each glyph takes the
// colour of the span its byte (offset by `byte_base`) falls in.
@(private = "file")
Line_Style :: struct {
	shown:     int, // draw runes below this index; < 0: all
	rune_base: int, // the index of the line's first rune in the whole text
	byte_base: int, // the line's first byte in the whole text
	spans:     []Text_Span,
}

// Draw one line of text (no line breaks) with fontstash already set up by
// _begin_text.
@(private = "file")
_draw_line :: proc(
	fd: ^Font_Data,
	fs: ^fontstash.FontContext,
	text: string,
	pos: Vec2,
	m: Transform,
	scale: f32,
	color: Color,
	style: Line_Style = {shown = -1},
) {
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
	index := style.rune_base

	for fontstash.TextIterNext(fs, &iter, &quad) {
		// After iterating, new glyphs may have been rasterized.
		_update_font(fd)

		this := index
		index += 1
		if style.shown >= 0 && this >= style.shown {break}
		c := color
		at := style.byte_base + iter.str
		for sp in style.spans {
			if at >= sp.start && at < sp.end {c = sp.color}
		}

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

		emit_quad(dst, uv, fd.atlas.handle, c)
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

// ---- Boxed text: wrapping, alignment, colour spans, a typewriter ----

Text_Align :: enum u8 {
	Left,
	Center,
	Right,
}

// How draw_text_boxed lays text out. The zero value is one left-aligned
// line per \n, as draw_text would draw each.
Text_Box :: struct {
	width:    f32, // wrap at this many drawing units (between words); 0: break only at \n
	align:    Text_Align, // each line within `width`, or within the widest line when width is 0
	line_gap: f32, // extra drawing units between lines
}

// A colour for the bytes start ..< end of a text (later spans win).
Text_Span :: struct {
	start, end: int,
	color:      Color,
}

@(private = "file")
Text_Line :: struct {
	start, end: int, // bytes of the text, trailing spaces left out
	width:      f32, // in the pixels fontstash was sized for
}

// Break `text` into lines no wider than `width` pixels (fontstash already
// sized), at spaces and at \n. A word wider than the box gets a line of its
// own. The break is decided on the whole text, so revealing it a character
// at a time never moves a word to another line.
@(private = "file")
_wrap_lines :: proc(fs: ^fontstash.FontContext, text: string, width: f32) -> [dynamic]Text_Line {
	lines := make([dynamic]Text_Line, context.temp_allocator)
	measure :: proc(fs: ^fontstash.FontContext, s: string) -> f32 {
		return fontstash.TextBounds(fs, s)
	}
	para_start := 0
	for para_start <= len(text) {
		para_end := para_start
		for para_end < len(text) && text[para_end] != '\n' {para_end += 1}
		start := para_start
		fit_end := -1 // end of the last word that fits on the line so far
		i := start
		for i <= para_end {
			if i < para_end && text[i] != ' ' {i += 1; continue}
			// a word ends at i (a space or the paragraph's end)
			if i > start && text[i - 1] != ' ' {
				if width <= 0 || fit_end < 0 || measure(fs, text[start:i]) <= width {
					fit_end = i
				} else {
					append(&lines, Text_Line{start, fit_end, measure(fs, text[start:fit_end])})
					start = fit_end
					for start < i && text[start] == ' ' {start += 1}
					fit_end = i
				}
			}
			i += 1
		}
		end := fit_end if fit_end >= 0 else start
		append(&lines, Text_Line{start, end, measure(fs, text[start:end])})
		para_start = para_end + 1
	}
	return lines
}

// Draw text wrapped and aligned in a box whose top-left is `pos`. With
// `shown` >= 0 only the first `shown` characters (runes, spaces and line
// breaks included) are drawn, for a typewriter: the lines are those of the
// whole text, so nothing moves as more is shown. `spans` colour parts of it.
draw_text_boxed :: proc(
	text: string,
	pos: Vec2,
	size: f32,
	box: Text_Box,
	color: Color = WHITE,
	shown := -1,
	spans: []Text_Span = nil,
) {
	draw_text_boxed_ex(get_default_font(), text, pos, size, box, color, shown, spans)
}

draw_text_boxed_ex :: proc(
	font: Font,
	text: string,
	pos: Vec2,
	size: f32,
	box: Text_Box,
	color: Color = WHITE,
	shown := -1,
	spans: []Text_Span = nil,
) {
	fd, fs, m, scale, ok := _begin_text(font, size)
	if !ok {return}
	lines := _wrap_lines(fs, text, box.width * scale)
	_, _, line_h := fontstash.VerticalMetrics(fs)
	step := line_h / scale + box.line_gap
	widest: f32
	for l in lines {widest = max(widest, l.width)}
	room := box.width if box.width > 0 else widest / scale

	rune_base, byte_at := 0, 0
	for l, row in lines {
		rune_base += utf8.rune_count_in_string(text[byte_at:l.start])
		byte_at = l.start
		if shown >= 0 && rune_base >= shown {break}
		x := pos.x
		switch box.align {
		case .Left:
		case .Center:
			x += (room - l.width / scale) / 2
		case .Right:
			x += room - l.width / scale
		}
		style := Line_Style {
			shown     = shown,
			rune_base = rune_base,
			byte_base = l.start,
			spans     = spans,
		}
		_draw_line(
			fd,
			fs,
			text[l.start:l.end],
			{x, pos.y + f32(row) * step},
			m,
			scale,
			color,
			style,
		)
	}
}

// The size draw_text_boxed covers: the widest line by the lines' height
// (and the gaps between them). Measured at the screen's pixel density,
// like measure_text.
measure_text_boxed :: proc(text: string, size: f32, box: Text_Box) -> Vec2 {
	return measure_text_boxed_ex(get_default_font(), text, size, box)
}

measure_text_boxed_ex :: proc(font: Font, text: string, size: f32, box: Text_Box) -> Vec2 {
	if int(font) <= 0 || int(font) >= len(text_state.fonts) {
		return {}
	}
	fd := &text_state.fonts[int(font)]
	fs := &text_state.fs
	density := _screen_density()
	fontstash.SetFont(fs, fd.fs_font)
	fontstash.SetSize(fs, size * density)
	lines := _wrap_lines(fs, text, box.width * density)
	_, _, line_h := fontstash.VerticalMetrics(fs)
	widest: f32
	for l in lines {widest = max(widest, l.width)}
	n := f32(len(lines))
	return {widest / density, n * line_h / density + (n - 1) * box.line_gap}
}

// The size at which a pixel font (one whose outlines all lie on a square
// grid, such as Micro 5 or Press Start 2P) draws exactly one font pixel per
// target pixel; ok is false for a smooth font. Whole multiples of it are
// exact too; other sizes blur or drop pixels. The number is what the text
// procs take as `size` (fontstash sizes a font by its ascent less its
// descent, not its em), so it is not always the design's nominal size.
get_font_pixel_size :: proc(font: Font) -> (size: f32, ok: bool) {
	if int(font) <= 0 || int(font) >= len(text_state.fonts) {
		return
	}
	fd := &text_state.fonts[int(font)]
	info := &text_state.fs.fonts[fd.fs_font].info

	gcd :: proc(x, y: int) -> int {
		a, b := abs(x), abs(y)
		for b != 0 {a, b = b, a % b}
		return a
	}
	unit := 0
	for cp in "AHMWagmox0@%" {
		verts: [^]stbtt.vertex
		n := int(stbtt.GetCodepointShape(info, cp, &verts))
		if n <= 0 {continue}
		defer stbtt.FreeShape(info, verts)
		for v in verts[:n] {
			if v.type != u8(stbtt.vmove.vmove) && v.type != u8(stbtt.vmove.vline) {
				return // a curve: not a pixel font
			}
			unit = gcd(gcd(unit, int(v.x)), int(v.y))
		}
		advance, lsb: c.int
		stbtt.GetCodepointHMetrics(info, cp, &advance, &lsb)
		unit = gcd(unit, int(advance))
	}
	ascent, descent, gap: c.int
	stbtt.GetFontVMetrics(info, &ascent, &descent, &gap)
	if unit <= 0 {return}
	em := int(ascent - descent)
	pixels := f32(em) / f32(unit)
	if pixels < 4 || pixels > 64 {return} 	// a grid that fine is just a smooth font's units
	return pixels, true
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
