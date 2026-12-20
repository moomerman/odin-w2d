package engine

// Nine-slice: one small picture drawn at any size without stretching its
// corners. Four margin lines cut the source into nine pieces; the corners
// are drawn at their own size, the top and bottom edges stretch (or repeat)
// across, the left and right edges down, and the middle both ways. The
// usual way to draw a dialog box, a button or a frame from one picture.
//
//	// a 12x12 window with 4-pixel borders, drawn 4x as a 304x50 box
//	w.draw_texture_nine_slice(window, {0, 0, 12, 12}, {4, 4, 4, 4}, {8, 124, 304, 50}, scale = 4)

// The margins, in source pixels, from each side of the source rect.
Nine_Slice :: struct {
	left, top, right, bottom: f32,
}

// How an edge or the middle fills its space.
Nine_Slice_Fill :: enum u8 {
	Stretch, // one piece, stretched
	Repeat, // whole copies at the source size (times `scale`), the last one cut short
}

// Draw `src` (a region of `tex`) into `dst`, cut by `margins`. `scale` sizes
// the corners and the repeat step on screen (pixel art drawn bigger); a
// `dst` smaller than its corners shrinks them evenly to fit. `edges` and
// `middle` say how those pieces fill their space. Follows the transform
// stack like any other draw.
draw_texture_nine_slice :: proc(
	tex: Texture,
	src: Rect,
	margins: Nine_Slice,
	dst: Rect,
	tint: Color = WHITE,
	scale: f32 = 1,
	edges: Nine_Slice_Fill = .Stretch,
	middle: Nine_Slice_Fill = .Stretch,
) {
	if dst.w <= 0 || dst.h <= 0 || src.w <= 0 || src.h <= 0 || scale <= 0 {
		return
	}
	m := margins
	// Margins that meet or cross leave no middle: keep them inside the source.
	m.left, m.right = fit_margins(m.left, m.right, src.w)
	m.top, m.bottom = fit_margins(m.top, m.bottom, src.h)

	// The corners on screen, shrunk evenly if the box is too small for them.
	kx, ky := scale, scale
	if (m.left + m.right) * kx > dst.w {kx = dst.w / (m.left + m.right)}
	if (m.top + m.bottom) * ky > dst.h {ky = dst.h / (m.top + m.bottom)}

	sx := [4]f32{src.x, src.x + m.left, src.x + src.w - m.right, src.x + src.w}
	sy := [4]f32{src.y, src.y + m.top, src.y + src.h - m.bottom, src.y + src.h}
	dx := [4]f32{dst.x, dst.x + m.left * kx, dst.x + dst.w - m.right * kx, dst.x + dst.w}
	dy := [4]f32{dst.y, dst.y + m.top * ky, dst.y + dst.h - m.bottom * ky, dst.y + dst.h}

	for j in 0 ..< 3 {
		for i in 0 ..< 3 {
			s := Rect{sx[i], sy[j], sx[i + 1] - sx[i], sy[j + 1] - sy[j]}
			d := Rect{dx[i], dy[j], dx[i + 1] - dx[i], dy[j + 1] - dy[j]}
			if s.w <= 0 || s.h <= 0 || d.w <= 0 || d.h <= 0 {continue}
			fill := middle if i == 1 && j == 1 else edges
			if fill == .Stretch || (i != 1 && j != 1) {
				draw_texture_rect(tex, s, d, tint)
				continue
			}
			// Repeat along the piece's stretching direction(s): across for
			// the middle column, down for the middle row.
			step := Vec2{s.w * scale, s.h * scale}
			if i != 1 {step.x = d.w}
			if j != 1 {step.y = d.h}
			for y: f32 = 0; y < d.h - 0.001; y += step.y {
				ph := min(step.y, d.h - y)
				for x: f32 = 0; x < d.w - 0.001; x += step.x {
					pw := min(step.x, d.w - x)
					// The part of the source this copy shows: all of it,
					// or the leading part of the last, cut-short copy.
					cut := s
					if i == 1 {cut.w = s.w * pw / step.x}
					if j == 1 {cut.h = s.h * ph / step.y}
					draw_texture_rect(tex, cut, {d.x + x, d.y + y, pw, ph}, tint)
				}
			}
		}
	}
}

@(private = "file")
fit_margins :: proc(a, b, size: f32) -> (f32, f32) {
	lo, hi := max(a, 0), max(b, 0)
	if lo + hi > size {
		k := size / (lo + hi)
		return lo * k, hi * k
	}
	return lo, hi
}
