// Public audio API. Delegates to the active Audio_Backend (miniaudio on desktop,
// Web Audio on web). Users call init_audio() in their init proc and
// shutdown_audio() in their shutdown proc. The engine calls update_audio() each
// frame and shutdown_audio() as a safety net on exit.

package engine

import "core:fmt"
import "core:math"

import "core"

//---------------------//
// LIFECYCLE           //
//---------------------//

// Initialize the audio system. Call this in your init proc.
//
// In a headless run (init_headless or W2D_HEADLESS) there is no output
// device: the mix advances one frame's worth of audio per frame, so it stays
// in step with the frame count, and nothing is heard. begin_audio_capture
// keeps that mix for a test to read; W2D_AUDIO_CAPTURE=out.wav saves it.
init_audio :: proc() -> bool {
	if ctx.headless {
		if ctx.audio.init_offline(nil, AUDIO_CAPTURE_SAMPLE_RATE) {
			audio_offline = true
			if path := automation_audio_capture_path(); path != "" {
				begin_audio_capture()
			}
			return true
		}
		// No offline mixing here: play on the device, muted.
		ok := ctx.audio.init(nil)
		if ok {
			ctx.audio.set_bus_muted(ctx.audio.get_main_bus(), true)
		}
		return ok
	}
	if automation_audio_capture_path() != "" {
		automation_audio_capture_failed("W2D_AUDIO_CAPTURE needs W2D_HEADLESS=1")
	}
	return ctx.audio.init(nil)
}

// Shut down the audio system. Call this in your shutdown proc.
shutdown_audio :: proc() {
	if path := automation_audio_capture_path(); path != "" && audio_capture.active {
		if save_audio_capture(path) {
			fmt.printfln(
				"[w2d] wrote %s (%d frames of audio)",
				path,
				len(audio_capture.frame_starts),
			)
			automation_audio_capture_saved()
		} else {
			automation_audio_capture_failed("W2D_AUDIO_CAPTURE: could not write the WAV")
		}
	}
	end_audio_capture()
	delete(audio_mix.scratch)
	audio_mix = {}
	ctx.audio.shutdown()
	audio_offline = false
}

//---------------------//
// SOURCE MANAGEMENT   //
//---------------------//

// Load audio from a registered asset path (works on all platforms — see
// register_assets) or, for paths outside the registry, from a file on disk
// (desktop only).
load_audio :: proc(path: string, type: Audio_Source_Type = .Static) -> Audio_Source {
	source: Audio_Source
	if type == .Stream && path not_in asset_registry.files {
		// Unregistered streams use the backend's own file loader so large
		// music files stream from disk instead of being copied into memory.
		source = ctx.audio.load(path, type)
	} else if data, owned, ok := asset_resolve(path); ok {
		source = ctx.audio.load_from_bytes(data, type)
		if owned {
			delete(data)
		}
	} else {
		source = ctx.audio.load(path, type)
	}
	when DEV {
		// Static sources are watched and hot-reloaded; playing instances of a
		// reloaded source are stopped. Streams read from their file already.
		if type == .Static && source != AUDIO_SOURCE_NONE {
			assets_watch_add_audio(path, source)
		}
	}
	return source
}

// Load audio from raw bytes in memory (works on all platforms).
load_audio_from_bytes :: proc(data: []u8, type: Audio_Source_Type = .Static) -> Audio_Source {
	return ctx.audio.load_from_bytes(data, type)
}

// Load audio from PCM samples (works on all platforms): `channels` (1 or 2)
// interleaved f32 samples per frame, from -1 to 1, at `sample_rate` Hz. The
// samples are copied, and the source plays at once (there is nothing to
// decode). For sounds a game makes itself.
load_audio_from_samples :: proc(
	samples: []f32,
	channels: int = 1,
	sample_rate: int = AUDIO_CAPTURE_SAMPLE_RATE,
) -> Audio_Source {
	return ctx.audio.load_from_samples(samples, channels, sample_rate)
}

// Replace a source's audio with new samples, keeping its handle (as an
// editor does while a sound is being changed). Playing instances of it stop.
// False, keeping the old audio, if the source is unknown or streamed.
reload_audio_from_samples :: proc(
	source: Audio_Source,
	samples: []f32,
	channels: int = 1,
	sample_rate: int = AUDIO_CAPTURE_SAMPLE_RATE,
) -> bool {
	return ctx.audio.reload_from_samples(source, samples, channels, sample_rate)
}

// Destroy a loaded audio source.
destroy_audio :: proc(source: Audio_Source) {
	ctx.audio.destroy(source)
}

// Get the duration of a loaded audio source in seconds.
get_audio_duration :: proc(source: Audio_Source) -> f32 {
	return ctx.audio.get_duration(source)
}

//---------------------//
// PLAYBACK            //
//---------------------//

// Play an audio source. Overloaded: call with just a source, or with params.
play_audio :: proc {
	play_audio_with_params,
	play_audio_default,
}

play_audio_default :: proc(source: Audio_Source) -> Audio_Instance {
	return ctx.audio.play(source, default_audio_play_params())
}

play_audio_with_params :: proc(source: Audio_Source, params: Audio_Play_Params) -> Audio_Instance {
	return ctx.audio.play(source, params)
}

// Stop a playing audio instance immediately.
stop_audio :: proc(instance: Audio_Instance) {
	ctx.audio.stop(instance)
}

// Pause a playing audio instance (can be resumed).
pause_audio :: proc(instance: Audio_Instance) {
	ctx.audio.pause(instance)
}

// Resume a paused audio instance.
resume_audio :: proc(instance: Audio_Instance) {
	ctx.audio.resume(instance)
}

// Stop all playing audio, optionally filtered by bus.
stop_all_audio :: proc(bus: Audio_Bus = AUDIO_BUS_NONE) {
	ctx.audio.stop_all(bus)
}

//---------------------//
// LIVE CONTROL        //
//---------------------//

// Set the volume of a playing instance (0.0 to 1.0+).
set_audio_volume :: proc(instance: Audio_Instance, volume: f32) {
	ctx.audio.set_volume(instance, volume)
}

// Set the stereo pan of a playing instance (-1.0 left, 0.0 center, 1.0 right).
set_audio_pan :: proc(instance: Audio_Instance, pan: f32) {
	ctx.audio.set_pan(instance, pan)
}

// Set the pitch of a playing instance (1.0 = normal speed).
set_audio_pitch :: proc(instance: Audio_Instance, pitch: f32) {
	ctx.audio.set_pitch(instance, pitch)
}

// Set whether a playing instance should loop.
set_audio_looping :: proc(instance: Audio_Instance, loop: bool) {
	ctx.audio.set_looping(instance, loop)
}

// Set the 2D position of a spatial audio instance.
set_audio_position :: proc(instance: Audio_Instance, position: Vec2) {
	ctx.audio.set_position(instance, position)
}

//---------------------//
// QUERIES             //
//---------------------//

// Check if an audio instance is currently playing.
is_audio_playing :: proc(instance: Audio_Instance) -> bool {
	return ctx.audio.is_playing(instance)
}

// Check if an audio instance is paused.
is_audio_paused :: proc(instance: Audio_Instance) -> bool {
	return ctx.audio.is_paused(instance)
}

// Get the current playback time of an instance in seconds.
get_audio_time :: proc(instance: Audio_Instance) -> f32 {
	return ctx.audio.get_time(instance)
}

//---------------------//
// BUSES               //
//---------------------//

// Create a named audio bus for grouping sounds.
create_audio_bus :: proc(name: string) -> Audio_Bus {
	return ctx.audio.create_bus(name)
}

// Destroy a user-created audio bus.
destroy_audio_bus :: proc(bus: Audio_Bus) {
	ctx.audio.destroy_bus(bus)
}

// Get the main (master) audio bus handle.
get_main_audio_bus :: proc() -> Audio_Bus {
	return ctx.audio.get_main_bus()
}

// Set the volume of an audio bus.
set_audio_bus_volume :: proc(bus: Audio_Bus, volume: f32) {
	ctx.audio.set_bus_volume(bus, volume)
}

// Get the volume of an audio bus.
get_audio_bus_volume :: proc(bus: Audio_Bus) -> f32 {
	return ctx.audio.get_bus_volume(bus)
}

// Set whether an audio bus is muted.
set_audio_bus_muted :: proc(bus: Audio_Bus, muted: bool) {
	ctx.audio.set_bus_muted(bus, muted)
}

// Check if an audio bus is muted.
is_audio_bus_muted :: proc(bus: Audio_Bus) -> bool {
	return ctx.audio.is_bus_muted(bus)
}

//---------------------//
// LISTENER            //
//---------------------//

// Set the listener position for spatial audio.
set_audio_listener_position :: proc(position: Vec2) {
	ctx.audio.set_listener_position(position)
}

// Get the current listener position for spatial audio.
get_audio_listener_position :: proc() -> Vec2 {
	return ctx.audio.get_listener_position()
}

//---------------------//
// DEFAULT PARAMS      //
//---------------------//

// Helper to get default play parameters.
default_audio_play_params :: core.default_audio_play_params

//---------------------//
// CAPTURE (HEADLESS)  //
//---------------------//

// The rate a headless run mixes at, and the default for
// load_audio_from_samples. At 60 frames a second a frame is 800 samples.
AUDIO_CAPTURE_SAMPLE_RATE :: 48000

// The mix is stereo: get_audio_capture's samples are left, right, left, ...
AUDIO_CAPTURE_CHANNELS :: core.AUDIO_MIX_CHANNELS

// Headless only: from now on, keep everything the game plays, as the player
// would have heard it (after volumes, pans and buses). Starts over if
// already capturing. False when there is no headless audio to capture
// (a windowed run, web, or init_audio not called).
begin_audio_capture :: proc() -> bool {
	if !audio_offline {
		return false
	}
	end_audio_capture()
	audio_capture.active = true
	audio_capture.first_frame = ctx.frame_count
	return true
}

// Stop capturing and free what was kept.
end_audio_capture :: proc() {
	delete(audio_capture.samples)
	delete(audio_capture.frame_starts)
	audio_capture = {}
}

// Everything captured so far: interleaved stereo at
// AUDIO_CAPTURE_SAMPLE_RATE. Valid until the next frame ends.
get_audio_capture :: proc() -> []f32 {
	return audio_capture.samples[:]
}

// The captured audio of `count` frames from frame `first` (get_frame_count
// numbering): what was mixed after those frames' frame procs ran, so a sound
// played during frame N starts at the beginning of frame N's audio. Clipped
// to what was captured.
get_audio_capture_frames :: proc(first: int, count: int = 1) -> []f32 {
	starts := audio_capture.frame_starts[:]
	from := clamp(first - audio_capture.first_frame, 0, len(starts))
	to := clamp(first + count - audio_capture.first_frame, from, len(starts))
	begin := from < len(starts) ? starts[from] : len(audio_capture.samples)
	end := to < len(starts) ? starts[to] : len(audio_capture.samples)
	return audio_capture.samples[begin:end]
}

// Save the capture as a 16-bit stereo WAV file. Desktop only.
save_audio_capture :: proc(path: string) -> bool {
	if !audio_capture.active {
		return false
	}
	wav := encode_wav(audio_capture.samples[:], AUDIO_CAPTURE_CHANNELS, AUDIO_CAPTURE_SAMPLE_RATE)
	defer delete(wav)
	return write_file(path, wav)
}

// The loudness of some samples: the root mean square, 0 for silence, about
// 0.707 for a full-scale sine wave.
audio_rms :: proc(samples: []f32) -> f32 {
	if len(samples) == 0 {
		return 0
	}
	sum: f64
	for s in samples {
		sum += f64(s) * f64(s)
	}
	return f32(math.sqrt(sum / f64(len(samples))))
}

// True when the engine mixes audio itself, one frame at a time (headless).
@(private = "package")
audio_offline: bool

@(private = "file")
audio_capture: struct {
	active:       bool,
	first_frame:  int, // the frame capture began on
	samples:      [dynamic]f32,
	frame_starts: [dynamic]int, // per captured frame: its first sample
}

@(private = "file")
audio_mix: struct {
	scratch: [dynamic]f32, // the frame's mix when not capturing
	carry:   f64, // fractional sample frames owed by earlier frames
}

// After frame N's frame proc: mix frame N's audio. A headless run's frames
// last a fixed dt, so every frame mixes the same number of samples (800 at
// 1/60 s); with real time, the fraction carries over.
@(private = "package")
audio_end_frame :: proc() {
	if !audio_offline {
		return
	}
	dt := ctx.fixed_frame_time > 0 ? f64(ctx.fixed_frame_time) : f64(ctx.frame_time)
	exact := dt * AUDIO_CAPTURE_SAMPLE_RATE + audio_mix.carry
	frames := int(exact)
	audio_mix.carry = exact - f64(frames)
	n := frames * AUDIO_CAPTURE_CHANNELS

	out: []f32
	if audio_capture.active {
		append(&audio_capture.frame_starts, len(audio_capture.samples))
		start := len(audio_capture.samples)
		resize(&audio_capture.samples, start + n)
		out = audio_capture.samples[start:]
	} else {
		resize(&audio_mix.scratch, n)
		out = audio_mix.scratch[:]
	}
	ctx.audio.render(out)
}


// Encode interleaved f32 samples as a 16-bit PCM WAV file's bytes. Samples
// outside -1..1 are clipped.
encode_wav :: proc(
	samples: []f32,
	channels: int,
	sample_rate: int,
	allocator := context.allocator,
) -> []u8 {
	data_size := len(samples) * 2
	out := make([]u8, 44 + data_size, allocator)
	put_u32 :: proc(b: []u8, at: int, v: u32) {
		b[at], b[at + 1], b[at + 2], b[at + 3] = u8(v), u8(v >> 8), u8(v >> 16), u8(v >> 24)
	}
	put_u16 :: proc(b: []u8, at: int, v: u16) {
		b[at], b[at + 1] = u8(v), u8(v >> 8)
	}
	copy(out[0:], "RIFF")
	put_u32(out, 4, u32(36 + data_size))
	copy(out[8:], "WAVEfmt ")
	put_u32(out, 16, 16)
	put_u16(out, 20, 1) // PCM
	put_u16(out, 22, u16(channels))
	put_u32(out, 24, u32(sample_rate))
	put_u32(out, 28, u32(sample_rate * channels * 2))
	put_u16(out, 32, u16(channels * 2))
	put_u16(out, 34, 16)
	copy(out[36:], "data")
	put_u32(out, 40, u32(data_size))
	for s, i in samples {
		v := i16(math.round(clamp(s, -1, 1) * 32767))
		put_u16(out, 44 + i * 2, u16(v))
	}
	return out
}
