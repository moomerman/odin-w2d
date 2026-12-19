// odin run examples/nine_slice -- <scene>
//
// A prototype for in-game dialog windows: one small picture drawn at any
// size without stretching its corners or edges (nine-slice), then used for
// a dialog box, a name tag, a portrait frame, a choice menu and a speech
// bubble in a little RPG town. Scenes: slices, prompt, dialog, choice,
// bubble.
package main

import "core:math"
import "core:os"
import "core:strings"

import w "../.."

SCALE :: 4 // the game is 320x180 pixels, drawn 4x

Skin :: struct {
	tex:    w.Texture,
	margin: f32, // the corners are margin x margin pixels
}

blue, parchment, bubble: Skin
npc_tex, hero_tex, arrow_tex, cursor_tex, tail_tex, portrait_tex: w.Texture
grass_tex: w.Texture

scene := "dialog"
t: f32

main :: proc() {
	if len(os.args) > 1 {scene = os.args[1]}
	w.init(320 * SCALE, 180 * SCALE, "Nine-slice dialog prototype")
	w.run(init, frame, shutdown)
}

// ---- nine-slice ----

// Draw `src` (a region of `tex`) into `dst`: the four corners at their own
// size, the edges stretched one way, the middle both ways. `m` is the
// left, top, right and bottom margin in source pixels; `scale` sizes the
// margins on screen (pixel art drawn bigger).
draw_nine_slice :: proc(tex: w.Texture, src: w.Rect, m: [4]f32, dst: w.Rect, scale: f32 = 1, tint := w.WHITE) {
	sx := [4]f32{src.x, src.x + m[0], src.x + src.w - m[2], src.x + src.w}
	sy := [4]f32{src.y, src.y + m[1], src.y + src.h - m[3], src.y + src.h}
	dx := [4]f32{dst.x, dst.x + m[0] * scale, dst.x + dst.w - m[2] * scale, dst.x + dst.w}
	dy := [4]f32{dst.y, dst.y + m[1] * scale, dst.y + dst.h - m[3] * scale, dst.y + dst.h}
	for j in 0 ..< 3 {
		for i in 0 ..< 3 {
			s := w.Rect{sx[i], sy[j], sx[i + 1] - sx[i], sy[j + 1] - sy[j]}
			d := w.Rect{dx[i], dy[j], dx[i + 1] - dx[i], dy[j + 1] - dy[j]}
			if d.w <= 0 || d.h <= 0 {continue}
			w.draw_texture_rect(tex, s, d, tint)
		}
	}
}

panel :: proc(s: Skin, r: w.Rect) {
	size := f32(s.tex.width)
	draw_nine_slice(s.tex, {0, 0, size, size}, s.margin, r)
}

// ---- pictures, as palette rows like a .sprite file ----

pixels :: proc(rows: []string, palette: map[u8]w.Color) -> w.Texture {
	h := len(rows)
	wd := len(rows[0])
	buf := make([]u8, wd * h * 4, context.temp_allocator)
	for row, y in rows {
		for x in 0 ..< wd {
			c := palette[row[x]] or_else w.Color{}
			copy(buf[(y * wd + x) * 4:], c[:])
		}
	}
	return w.load_texture(buf, wd, h)
}

hex :: proc(s: string) -> w.Color {
	v: [3]u8
	for i in 0 ..< 3 {
		hi, lo := s[i * 2], s[i * 2 + 1]
		v[i] = nib(hi) * 16 + nib(lo)
	}
	return {v[0], v[1], v[2], 255}
}

nib :: proc(c: u8) -> u8 {
	switch c {
	case '0' ..= '9':
		return c - '0'
	case 'a' ..= 'f':
		return c - 'a' + 10
	case 'A' ..= 'F':
		return c - 'A' + 10
	}
	return 0
}

init :: proc() {
	pal := make(map[u8]w.Color, context.temp_allocator)
	pal['k'] = hex("1a1c2c")
	pal['w'] = hex("f4f4f4")
	pal['g'] = hex("94b0c2")
	pal['b'] = hex("29366f")
	pal['B'] = hex("3b5dc9")
	pal['y'] = hex("c28a4a")
	pal['K'] = hex("3b2a20")
	pal['s'] = hex("d8b98a")
	pal['p'] = hex("f1dcb0")
	pal['h'] = hex("e8e8e8")
	pal['f'] = hex("f0c8a0")
	pal['r'] = hex("7a3fa0")
	pal['R'] = hex("4e2770")
	pal['n'] = hex("8a5a2b")
	pal['G'] = hex("38b764")
	pal['D'] = hex("257179")
	pal['o'] = hex("5d3a1a")
	pal['e'] = hex("ef7d57")

	blue = Skin {
		pixels(
			{
				"..kkkkkkkk..",
				".kwwwwwwwwk.",
				"kwwggggggwwk",
				"kwgkkkkkkgwk",
				"kwgkbbbbkgwk",
				"kwgkbbbbkgwk",
				"kwgkbbbbkgwk",
				"kwgkbbbbkgwk",
				"kwgkkkkkkgwk",
				"kwwggggggwwk",
				".kwwwwwwwwk.",
				"..kkkkkkkk..",
			},
			pal,
		),
		4,
	}
	parchment = Skin {
		pixels(
			{
				".KKKKKKKKKK.",
				"KyyyyyyyyyyK",
				"KyKKKKKKKKyK",
				"KyKssssssKyK",
				"KyKspppppKyK",
				"KyKspppppKyK",
				"KyKspppppKyK",
				"KyKspppppKyK",
				"KyKspppppKyK",
				"KyKKKKKKKKyK",
				"KyyyyyyyyyyK",
				".KKKKKKKKKK.",
			},
			pal,
		),
		4,
	}
	bubble = Skin {
		pixels(
			{
				"..kkkkkk..",
				".kwwwwwwk.",
				"kwwwwwwwwk",
				"kwwwwwwwwk",
				"kwwwwwwwwk",
				"kwwwwwwwwk",
				"kwwwwwwwwk",
				"kwwwwwwwwk",
				".kwwwwwwk.",
				"..kkkkkk..",
			},
			pal,
		),
		3,
	}
	tail_tex = pixels({"kwwwwk", ".kwwk.", ".kwk..", "..k..."}, pal)
	arrow_tex = pixels({"kkkkkkk", "kwwwwwk", ".kwwwk.", "..kwk..", "...k..."}, pal)
	cursor_tex = pixels({"kk...", "kwk..", "kwwk.", "kwwwk", "kwwk.", "kwk..", "kk..."}, pal)
	npc_tex = pixels(
		{
			"....kkkk....",
			"...khhhhk...",
			"..khhhhhhk..",
			"..kffffffk..",
			"..kfkffkfkn.",
			"..khffffhkn.",
			"..khhhhhhkn.",
			".krkhhhhkrkn",
			".krrkhhkrrkn",
			".krrrrrrrrfn",
			".krRrrrrRrkn",
			".krRrrrrRrkn",
			".krRrrrrRrkn",
			".krrrrrrrrkn",
			"..kRRkkRRk.n",
			"..kkk..kkk..",
		},
		pal,
	)
	hero_tex = pixels(
		{
			"...kkkkkk...",
			"..kooooook..",
			".koooooooook",
			".kofffffok..",
			".kffkffkfk..",
			".kffffffffk.",
			"..kffeeffk..",
			"..kGGGGGGk..",
			".kfGGGGGGfk.",
			".kfGGyyGGfk.",
			"..kGGGGGGk..",
			"..kDDDDDDk..",
			"..knnkknnk..",
			"..knnkknnk..",
			"..kkk..kkk..",
			"............",
		},
		pal,
	)
	// The sage's face, drawn bigger for the portrait.
	portrait_tex = pixels(
		{
			"....kkkkkkkk....",
			"...khhhhhhhhk...",
			"..khhhhhhhhhhk..",
			".khhhhhhhhhhhhk.",
			".khffffffffffhk.",
			".kfffffffffffk..",
			".kfhhkffffhhkfk.",
			".kffkkffffkkffk.",
			".kffffffffffffk.",
			".khffffeeffffhk.",
			".khhhffffffhhhk.",
			".khhhhkkkkhhhhk.",
			"..khhhhhhhhhhk..",
			"..krhhhhhhhhrk..",
			".krrrkhhhhkrrrk.",
			"krrrrrkhhkrrrrrk",
		},
		pal,
	)
	grass := make([]u8, 16 * 16 * 4, context.temp_allocator)
	for y in 0 ..< 16 {
		for x in 0 ..< 16 {
			c := w.Color{86, 166, 80, 255}
			hsh := (x * 73 + y * 151 + x * y * 7) % 23
			if hsh == 0 {c = {62, 137, 72, 255}}
			if hsh == 5 {c = {115, 190, 96, 255}}
			copy(grass[(y * 16 + x) * 4:], c[:])
		}
	}
	grass_tex = w.load_texture(grass, 16, 16)
}

// ---- the town ----

NPC_POS :: w.Vec2{176, 70}
HERO_POS :: w.Vec2{150, 92}

draw_town :: proc() {
	for y in 0 ..< 12 {
		for x in 0 ..< 20 {
			w.draw_texture(grass_tex, {f32(x * 16), f32(y * 16)})
		}
	}
	// path
	w.draw_rect({0, 100, 320, 22}, {214, 183, 122, 255})
	w.draw_rect({0, 100, 320, 2}, {184, 150, 96, 255})
	w.draw_rect({140, 30, 22, 72}, {214, 183, 122, 255})
	// house
	w.draw_rect({100, 14, 64, 40}, {164, 104, 70, 255})
	w.draw_triangle({{94, 16}, {170, 16}, {132, -6}}, {120, 48, 48, 255})
	w.draw_rect({126, 32, 12, 22}, {80, 50, 30, 255})
	w.draw_rect({108, 26, 10, 9}, {255, 226, 140, 255})
	w.draw_rect({146, 26, 10, 9}, {255, 226, 140, 255})
	// trees
	for p in ([]w.Vec2{{40, 40}, {64, 28}, {262, 36}, {286, 58}, {30, 150}, {290, 150}}) {
		w.draw_rect({p.x - 3, p.y + 6, 6, 12}, {110, 70, 40, 255})
		w.draw_circle(p, 13, {37, 113, 121, 255}, 20)
		w.draw_circle(p - {3, 3}, 9, {56, 183, 100, 255}, 20)
	}
	// flowers
	for i in 0 ..< 14 {
		x := f32((i * 97) % 300 + 10)
		y := f32((i * 53) % 60 + 124)
		w.draw_rect({x, y, 2, 2}, i % 2 == 0 ? w.Color{255, 205, 117, 255} : w.Color{239, 125, 87, 255})
	}
	w.draw_texture(npc_tex, NPC_POS)
	w.draw_texture(hero_tex, HERO_POS)
}

// ---- dialog pieces ----

text :: proc(s: string, pos: w.Vec2, size: f32 = 8, col := w.WHITE) {
	w.draw_text(s, pos, size, col)
}

Line :: struct {
	who:  string,
	text: string,
}

dialog_box :: proc(skin: Skin, l: Line, shown: int, portrait: bool, more: bool) {
	box := w.Rect{8, 124, 304, 50}
	panel(skin, box)
	tx := box.x + 10
	if portrait {
		frame := w.Rect{box.x + 7, box.y + 7, 36, 36}
		panel(parchment, frame)
		w.draw_texture_rect(portrait_tex, {0, 0, 16, 16}, {frame.x + 4, frame.y + 4, 28, 28})
		tx = frame.x + frame.w + 8
	}
	// name tag, sitting on the top edge
	nw := w.measure_text(l.who, 7).x + 14
	panel(parchment, {box.x + 6, box.y - 10, nw, 15})
	text(l.who, {box.x + 13, box.y - 7}, 7, hex("3b2a20"))
	// the words so far, wrapped by hand for the prototype
	col := skin.tex == parchment.tex ? hex("3b2a20") : w.WHITE
	y := box.y + 9
	left := shown
	for line in strings.split_lines(l.text, context.temp_allocator) {
		if left <= 0 {break}
		part := line[:min(left, len(line))]
		text(part, {tx, y}, 8, col)
		left -= len(line)
		y += 11
	}
	if more && math.mod(t, 0.8) < 0.5 {
		w.draw_texture(arrow_tex, {box.x + box.w - 16, box.y + box.h - 10})
	}
}

choices :: proc(options: []string, picked: int) {
	wd: f32 = 0
	for o in options {wd = max(wd, w.measure_text(o, 8).x)}
	r := w.Rect{312 - wd - 30, 124 - f32(len(options)) * 12 - 16, wd + 30, f32(len(options)) * 12 + 12}
	panel(blue, r)
	for o, i in options {
		y := r.y + 7 + f32(i) * 12
		text(o, {r.x + 18, y}, 8, i == picked ? w.WHITE : hex("94b0c2"))
		if i == picked {w.draw_texture(cursor_tex, {r.x + 8, y + 2})}
	}
}

speech_bubble :: proc(s: string, over: w.Vec2) {
	sz := w.measure_text(s, 7)
	r := w.Rect{over.x - sz.x / 2 - 6, over.y - sz.y - 16, sz.x + 12, sz.y + 8}
	panel(bubble, r)
	w.draw_texture(tail_tex, {over.x - 3, r.y + r.h - 1})
	text(s, {r.x + 6, r.y + 4}, 7, hex("1a1c2c"))
}

// ---- scenes ----

frame :: proc(dt: f32) {
	t += dt
	w.clear(scene == "slices" ? hex("333c57") : hex("1a1c2c"))
	w.push_transform({0, 0}, scale = {SCALE, SCALE})

	switch scene {
	case "slices":
		draw_slices()
	case "prompt":
		draw_town()
		speech_bubble("Space: Talk", NPC_POS + {6, 0})
	case "dialog":
		draw_town()
		l := Line{"Old Sage", "Ah, a traveller! The well has run dry\nsince the moon went dark. Will you\nclimb the hill and see what's wrong?"}
		dialog_box(blue, l, 70, true, false)
	case "choice":
		draw_town()
		l := Line{"Old Sage", "Ah, a traveller! The well has run dry\nsince the moon went dark. Will you\nclimb the hill and see what's wrong?"}
		dialog_box(blue, l, len(l.text), true, false)
		choices({"I'll go.", "What's in it for me?", "Not now."}, 0)
	case "bubble":
		draw_town()
		speech_bubble("The well... it's dry!", NPC_POS + {6, 0})
		speech_bubble("Huh?", HERO_POS + {6, 0})
	case "parchment":
		draw_town()
		l := Line{"Old Sage", "Take this map. The old path is\noverrun, so keep to the river and\nyou'll find the stair."}
		dialog_box(parchment, l, len(l.text), false, true)
	}
	w.pop_transform()
	w.present()
}

draw_slices :: proc() {
	text("one 12x12 picture", {10, 6}, 8)
	w.draw_texture_rect(blue.tex, {0, 0, 12, 12}, {14, 22, 36, 36})
	// guides at the margins
	g := w.Color{239, 125, 87, 255}
	for k in ([]f32{4, 8}) {
		w.draw_rect({14 + k * 3, 20, 0.5, 40}, g)
		w.draw_rect({12, 22 + k * 3, 40, 0.5}, g)
	}
	text("4 px margins", {10, 62}, 7, hex("94b0c2"))

	text("stretched", {74, 6}, 8)
	w.draw_texture_rect(blue.tex, {0, 0, 12, 12}, {74, 22, 110, 40})
	w.draw_texture_rect(blue.tex, {0, 0, 12, 12}, {74, 70, 40, 96})

	text("nine-slice", {196, 6}, 8)
	panel(blue, {196, 22, 110, 40})
	panel(blue, {196, 70, 40, 96})
	panel(parchment, {244, 70, 62, 44})
	panel(bubble, {244, 122, 62, 26})
	w.draw_texture(tail_tex, {256, 147})
}

shutdown :: proc() {}
