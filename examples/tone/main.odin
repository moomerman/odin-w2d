// odin run examples/tone
// odin run tools/build_web -- examples/tone --serve
//
// Sounds made in code: eight notes, computed as samples at start-up and
// loaded with load_audio_from_samples. Keys A S D F G H J K play an A major
// scale from A4 (440 Hz); the last note's waveform is drawn.
//
// Heard headless, with no speakers: W2D_AUDIO_CAPTURE writes what it plays.
//   W2D_HEADLESS=1 W2D_SCRIPT=tests/audio/script.txt W2D_AUDIO_CAPTURE=tone.wav ./tone
package main

import "core:fmt"
import "core:math"

import w "../.."

RATE :: w.AUDIO_CAPTURE_SAMPLE_RATE
NOTE_SECONDS :: 0.4

KEYS := [8]w.Key{.A, .S, .D, .F, .G, .H, .J, .K}
NAMES := [8]string{"A4", "B4", "C#5", "D5", "E5", "F#5", "G#5", "A5"}
SEMITONES := [8]int{0, 2, 4, 5, 7, 9, 11, 12} // above A4

notes: [8]w.Audio_Source
samples: [8][]f32
last := -1
lit: [8]f32 // seconds each key stays lit

main :: proc() {
	w.init(800, 400, "Tone Example")
	w.run(init, frame, shutdown)
}

init :: proc() {
	w.init_audio()
	for i in 0 ..< len(notes) {
		hz := 440 * math.pow(2, f32(SEMITONES[i]) / 12)
		samples[i] = make_note(hz)
		notes[i] = w.load_audio_from_samples(samples[i])
	}
}

// A soft square-ish tone: a sine with a little of its third harmonic, a
// 5 ms attack and an exponential decay, so it neither clicks nor drones.
make_note :: proc(hz: f32) -> []f32 {
	n := int(NOTE_SECONDS * RATE)
	out := make([]f32, n)
	for &s, i in out {
		t := f32(i) / RATE
		phase := 2 * math.PI * hz * t
		attack := min(t / 0.005, 1)
		decay := math.exp(-t * 6)
		s = 0.4 * attack * decay * (math.sin(phase) + 0.25 * math.sin(3 * phase))
	}
	return out
}

frame :: proc(dt: f32) {
	for key, i in KEYS {
		if w.key_went_down(key) {
			w.play_audio(notes[i])
			last = i
			lit[i] = NOTE_SECONDS
		}
		lit[i] = max(lit[i] - dt, 0)
	}

	w.clear(w.DARK_GRAY)
	w.draw_text("Press A S D F G H J K", {40, 30}, 24, w.WHITE)
	for i in 0 ..< len(KEYS) {
		r := w.Rect{40 + f32(i) * 90, 80, 80, 110}
		w.draw_rect(r, lit[i] > 0 ? w.YELLOW : w.LIGHT_GRAY)
		w.draw_text(NAMES[i], {r.x + 10, r.y + 10}, 20, w.BLACK)
		w.draw_text(fmt.tprintf("%v", KEYS[i]), {r.x + 10, r.y + 75}, 20, w.DARK_GRAY)
	}
	if last >= 0 {
		draw_waveform(samples[last], {40, 220, 720, 150})
	}
	w.present()
}

// Each pixel column spans some samples; draw a line from their lowest to
// their highest.
draw_waveform :: proc(s: []f32, r: w.Rect) {
	w.draw_rect(r, w.BLACK)
	mid := r.y + r.h / 2
	w.draw_line({r.x, mid}, {r.x + r.w, mid}, 1, w.DARK_GREEN)
	columns := int(r.w)
	for x in 0 ..< columns {
		from := x * len(s) / columns
		to := max((x + 1) * len(s) / columns, from + 1)
		lo, hi := s[from], s[from]
		for v in s[from:to] {
			lo, hi = min(lo, v), max(hi, v)
		}
		px := r.x + f32(x) + 0.5
		w.draw_line({px, mid - hi * r.h / 2}, {px, mid - lo * r.h / 2 + 1}, 1, w.GREEN)
	}
}

shutdown :: proc() {
	for n in notes {
		w.destroy_audio(n)
	}
	for s in samples {
		delete(s)
	}
	w.shutdown_audio()
}
