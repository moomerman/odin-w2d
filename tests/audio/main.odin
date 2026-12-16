// Audio capture test: checks the WAV that examples/tone wrote when driven
// headless by tests/audio/script.txt with W2D_AUDIO_CAPTURE (just test).
// The capture holds one frame of audio (800 stereo samples at 48 kHz) per
// frame, so a note played on frame N starts at sample frame N * 800.
//
//   odin run tests/audio -- build/tone.wav
package main

import "core:fmt"
import "core:math"
import "core:os"

RATE :: 48000
PER_FRAME :: RATE / 60

failures := 0

main :: proc() {
	if len(os.args) != 2 {
		fmt.eprintln("usage: tests-audio <capture.wav>")
		os.exit(2)
	}
	data, err := os.read_entire_file(os.args[1], context.allocator)
	if err != nil ||
	   len(data) < 44 ||
	   string(data[0:4]) != "RIFF" ||
	   string(data[36:40]) != "data" {
		fmt.eprintfln("%s is not a WAV written by save_audio_capture", os.args[1])
		os.exit(1)
	}
	channels := int(u16(data[22]) | u16(data[23]) << 8)
	rate := int(u32(data[24]) | u32(data[25]) << 8 | u32(data[26]) << 16 | u32(data[27]) << 24)
	check(channels == 2 && rate == RATE, "stereo at 48 kHz", [2]int{channels, rate})

	// The left channel, as floats.
	pcm := data[44:]
	left := make([]f32, len(pcm) / 4)
	for &s, i in left {
		v := i16(u16(pcm[i * 4]) | u16(pcm[i * 4 + 1]) << 8)
		s = f32(v) / 32767
	}
	frames :: proc(left: []f32, first, count: int) -> []f32 {
		return left[min(first * PER_FRAME, len(left)):min((first + count) * PER_FRAME, len(left))]
	}

	check(
		len(left) == 90 * PER_FRAME,
		"90 frames of audio (the script quits before frame 90)",
		len(left) / PER_FRAME,
	)
	check(
		rms(frames(left, 0, 30)) == 0,
		"silent before A is pressed on frame 30",
		rms(frames(left, 0, 30)),
	)
	check(rms(frames(left, 30, 1)) > 0.1, "A4 sounds from frame 30", rms(frames(left, 30, 1)))
	a4 := pitch(frames(left, 30, 12))
	check(abs(a4 - 440) < 5, "A4 is 440 Hz", a4)
	check(
		rms(frames(left, 55, 5)) == 0,
		"silent again once the 0.4 s note ends",
		rms(frames(left, 55, 5)),
	)
	check(
		rms(frames(left, 59, 1)) == 0 && rms(frames(left, 60, 1)) > 0.1,
		"E5 starts on frame 60",
		rms(frames(left, 60, 1)),
	)
	e5 := pitch(frames(left, 60, 12))
	check(abs(e5 - 659.26) < 7, "E5 is 659 Hz", e5)

	if failures > 0 {
		fmt.println("FAILED audio capture")
		os.exit(1)
	}
	fmt.println("ok (audio capture)")
}

check :: proc(ok: bool, what: string, got: any) {
	if !ok {
		failures += 1
		fmt.printfln("  FAIL %s (got %v)", what, got)
	}
}

rms :: proc(s: []f32) -> f32 {
	sum: f64
	for v in s {
		sum += f64(v) * f64(v)
	}
	return len(s) == 0 ? 0 : f32(math.sqrt(sum / f64(len(s))))
}

// The pitch of a steady tone, from how often it crosses zero.
pitch :: proc(s: []f32) -> f32 {
	crossings := 0
	for i in 1 ..< len(s) {
		if (s[i - 1] < 0) != (s[i] < 0) {
			crossings += 1
		}
	}
	return f32(crossings) / 2 / (f32(len(s)) / RATE)
}
