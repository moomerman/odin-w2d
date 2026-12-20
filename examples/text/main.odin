// odin run examples/text
package main

import w "../.."

main :: proc() {
	w.init(1280, 720, "Text Rendering")
	w.run(init, frame, shutdown)
}

mono: w.Font
pixel: w.Font
pixel_rt: w.Render_Texture

STORY :: "Take this Old Key. The door to the crypt is north of the well, past the old mill."

init :: proc() {
	mono = w.load_font(#load("BerkeleyMono-Regular.ttf"))
	pixel = w.load_font(#load("../../fonts/Micro5-Regular.ttf"))
	pixel_rt = w.create_render_texture(150, 30)
}

frame :: proc(dt: f32) {
	w.clear(w.DARK_GRAY)

	// Different sizes
	w.draw_text("Hello, World!", {50, 50}, 48)
	w.draw_text("Text rendering with fontstash", {50, 120}, 32)
	w.draw_text("Small text at 16px", {50, 170}, 16)

	// Different colors
	w.draw_text("Red text", {50, 220}, 32, w.RED)
	w.draw_text("Green text", {50, 270}, 32, w.GREEN)
	w.draw_text("Blue text", {50, 320}, 32, w.BLUE)
	w.draw_text("Yellow text", {50, 370}, 32, w.YELLOW)

	// Custom font
	w.draw_text_ex(mono, "Berkeley Mono at 24px", {650, 220}, 24, w.LIGHT_GRAY)
	w.draw_text_ex(mono, "Custom fonts work too!", {650, 260}, 20, w.LIGHT_BLUE)

	// Measure text for positioning
	label := "Centered text"
	size := w.measure_text(label, 32)
	w.draw_text(label, {(1280 - size.x) / 2, 450}, 32, w.ORANGE)

	// Draw a rect behind measured text
	info := "Text with background"
	info_size := w.measure_text(info, 24)
	w.draw_rect({48, 518, info_size.x + 4, info_size.y + 4}, {0, 0, 0, 128})
	w.draw_text(info, {50, 520}, 24)

	// Outlined text
	w.draw_text_outlined("Outlined text!", {50, 580}, 48, w.WHITE, w.BLACK)
	w.draw_text_outlined("Thick outline", {50, 640}, 36, w.YELLOW, w.DARK_RED, 2)

	// Wrapped, aligned text in a box, with a coloured word
	box := w.Rect{740, 320, 500, 0}
	key := w.Text_Span{10, 17, {255, 205, 117, 255}}
	for align, i in ([]w.Text_Align{.Left, .Center, .Right}) {
		y := box.y + f32(i) * 64
		box_size := w.measure_text_boxed(STORY, 20, {width = box.w, align = align})
		w.draw_rect({box.x - 6, y - 4, box.w + 12, box_size.y + 8}, {0, 0, 0, 90})
		w.draw_text_boxed(STORY, {box.x, y}, 20, {width = box.w, align = align}, spans = {key})
	}

	// A typewriter: the first n characters, on the lines of the whole text
	shown := int(w.get_time() * 20) % (len(STORY) + 30)
	w.draw_text_boxed(STORY, {box.x, 520}, 20, {width = 300}, w.LIGHT_BLUE, shown)

	// A pixel font at its pixel size in a small texture, scaled up 3x
	pixel_size, _ := w.get_font_pixel_size(pixel)
	w.set_render_texture(pixel_rt, w.Color{26, 28, 44, 255})
	w.draw_text_boxed_ex(pixel, STORY, {4, 3}, pixel_size, {width = 142}, spans = {key})
	w.reset_render_texture()
	w.draw_texture_rect(pixel_rt.texture, {0, 0, 150, 30}, {740, 585, 450, 90})

	// Stats bar
	w.draw_stats()

	w.present()
}

shutdown :: proc() {
	w.destroy_render_texture(&pixel_rt)
}
