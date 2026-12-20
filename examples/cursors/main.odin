// Custom cursors: pixel art made in code, turned into OS cursors with
// create_cursor, and switched between as the pointer moves.
//
// Click a card (or press 1-3) to use its cursor; D goes back to the system
// arrow. S cycles the scale (1x, 2x, 3x): each pixel of the art becomes an
// SxS block, and the cursors are made again at the new size. While the
// pointer is over a card, the system Pointer shows instead: switching
// between cursors made once costs nothing.
package main

import "core:fmt"

import w "../.."

// One cursor's art: rows of palette letters, and the hot spot (the pixel
// that is the pointer's position).
Art :: struct {
	name:  string,
	rows:  []string,
	hot_x: int,
	hot_y: int,
}

ARTS := [?]Art {
	{
		name = "Arrow",
		hot_x = 0,
		hot_y = 0,
		rows = {
			"k...........",
			"kk..........",
			"kwk.........",
			"kwwk........",
			"kwwwk.......",
			"kwwwwk......",
			"kwwwwwk.....",
			"kwwwwwwk....",
			"kwwwwwwwk...",
			"kwwwwwkkkk..",
			"kwwkwwk.....",
			"kwk.kwwk....",
			"kk..kwwk....",
			"k....kwwk...",
			".....kwwk...",
			"......kk....",
		},
	},
	{
		name = "Sword",
		hot_x = 0,
		hot_y = 0,
		rows = {
			"kk..............",
			"kwk.............",
			"kswk............",
			".kswk...........",
			"..kswk..........",
			"...kswk.........",
			"....kswk........",
			".....kswk.......",
			"......kswk..kk..",
			".......kswk.kyk.",
			"........kswkyk..",
			".........ksyk...",
			"........kykykk..",
			".......kyk.kbbk.",
			"........k...kbbk",
			".............kk.",
		},
	},
	{
		name = "Crosshair",
		hot_x = 7,
		hot_y = 7,
		rows = {
			"......kkk......",
			"......kwk......",
			"......kwk......",
			"......kwk......",
			"......kkk......",
			"...............",
			"kkkkk.....kkkkk",
			"kwwwk..r..kwwwk",
			"kkkkk.....kkkkk",
			"...............",
			"......kkk......",
			"......kwk......",
			"......kwk......",
			"......kwk......",
			"......kkk......",
		},
	},
}

palette :: proc(letter: u8) -> [4]u8 {
	switch letter {
	case 'k':
		return {20, 20, 28, 255}
	case 'w':
		return {255, 255, 255, 255}
	case 's':
		return {190, 200, 215, 255}
	case 'y':
		return {240, 190, 60, 255}
	case 'b':
		return {130, 80, 45, 255}
	case 'r':
		return {230, 50, 60, 255}
	}
	return {} // '.': clear
}

// The art as RGBA8 pixels (temp allocated).
art_pixels :: proc(art: Art) -> (pixels: []u8, width, height: int) {
	width, height = len(art.rows[0]), len(art.rows)
	pixels = make([]u8, width * height * 4, context.temp_allocator)
	for row, y in art.rows {
		for x in 0 ..< width {
			c := palette(row[x])
			copy(pixels[(y * width + x) * 4:][:4], c[:])
		}
	}
	return
}

cursors: [len(ARTS)]w.Cursor
previews: [len(ARTS)]w.Texture
chosen := -1 // -1: the system arrow
scale := 2

main :: proc() {
	w.init(960, 540, "Custom Cursors")
	w.run(init, frame, shutdown)
}

init :: proc() {
	for art, i in ARTS {
		pixels, width, height := art_pixels(art)
		previews[i] = w.load_texture(pixels, width, height)
	}
	make_cursors()
}

// (Re)make every cursor at the current scale. A Cursor is made once and
// then shown as often as needed; only a change of picture or size needs a
// new one.
make_cursors :: proc() {
	for &c in cursors {
		w.destroy_cursor(&c)
	}
	for art, i in ARTS {
		pixels, width, height := art_pixels(art)
		cursors[i] = w.create_cursor(pixels, width, height, art.hot_x, art.hot_y, scale)
	}
}

card_rect :: proc(i: int) -> w.Rect {
	screen_w, _ := w.get_screen_size()
	card := w.Vec2{220, 260}
	gap: f32 = 40
	total := card.x * len(ARTS) + gap * (len(ARTS) - 1)
	x := (f32(screen_w) - total) / 2 + f32(i) * (card.x + gap)
	return {x, 140, card.x, card.y}
}

frame :: proc(_: f32) {
	for i in 0 ..< len(ARTS) {
		if w.key_went_down(w.Key(int(w.Key.Key_1) + i)) {chosen = i}
	}
	if w.key_went_down(.D) {chosen = -1}
	if w.key_went_down(.S) {
		scale = scale % 3 + 1
		make_cursors()
	}

	mouse := w.get_mouse_position()
	hovered := -1
	for i in 0 ..< len(ARTS) {
		r := card_rect(i)
		if mouse.x >= r.x && mouse.x < r.x + r.w && mouse.y >= r.y && mouse.y < r.y + r.h {
			hovered = i
		}
	}
	if hovered >= 0 && w.mouse_button_went_down(.Left) {chosen = hovered}

	// Which cursor shows: the Pointer over a card, else the one chosen.
	if hovered >= 0 {
		w.set_cursor(.Pointer)
	} else if chosen >= 0 {
		w.set_cursor(cursors[chosen])
	} else {
		w.set_cursor(.Default)
	}

	w.clear({30, 34, 48, 255})
	w.draw_text("Custom cursors", {40, 36}, 32)
	w.draw_text(
		"Click a card or press 1-3 to use its cursor.  D: system arrow.  S: scale.",
		{40, 84},
		18,
		w.LIGHT_GRAY,
	)

	for art, i in ARTS {
		r := card_rect(i)
		bg := w.Color{48, 54, 74, 255}
		if i == hovered {bg = {60, 68, 94, 255}}
		w.draw_rect(r, bg)
		if i == chosen {
			w.draw_rect_outline(r, 3, {240, 190, 60, 255})
		}

		// The art at 8x, with its hot spot marked.
		tex := previews[i]
		zoom: f32 = 8
		dst := w.Rect {
			r.x + (r.w - f32(tex.width) * zoom) / 2,
			r.y + 24,
			f32(tex.width) * zoom,
			f32(tex.height) * zoom,
		}
		w.draw_texture_rect(tex, {0, 0, f32(tex.width), f32(tex.height)}, dst)
		hot := w.Vec2{dst.x + f32(art.hot_x) * zoom, dst.y + f32(art.hot_y) * zoom}
		w.draw_rect_outline({hot.x - 1, hot.y - 1, zoom + 2, zoom + 2}, 2, {80, 220, 255, 255})

		c := cursors[i]
		w.draw_text(fmt.tprintf("%d  %s", i + 1, art.name), {r.x + 16, r.y + r.h - 56}, 22)
		w.draw_text(
			fmt.tprintf("%dx%d, hot spot %d,%d", c.width, c.height, c.hot_x, c.hot_y),
			{r.x + 16, r.y + r.h - 28},
			16,
			w.LIGHT_GRAY,
		)
	}

	w.draw_text(
		fmt.tprintf(
			"Scale %dx   Showing: %s",
			scale,
			chosen >= 0 ? ARTS[chosen].name : "system arrow",
		),
		{40, 440},
		20,
	)
	w.draw_text(
		"Blue square: the hot spot, the pixel that is the pointer's position.",
		{40, 472},
		16,
		w.LIGHT_GRAY,
	)

	w.present()
}

shutdown :: proc() {
	for &c in cursors {
		w.destroy_cursor(&c)
	}
	for &t in previews {
		w.destroy_texture(&t)
	}
}
