#+build js
// The wasm module. The page owns the clock, the canvas, the keys and the speaker, and calls these exports.
package main

import "vcs:vcs"

DEMO := #load("../../build/demo.a26")

console: vcs.Console
rom_buffer: [vcs.MAX_ROM]u8
pixels: [vcs.VIEW_MAX * vcs.WIDTH]u32
region: vcs.Region
region_forced: bool
owed_lines: f64
shown: int
saved: struct {
	version: u32,
	state:   vcs.State,
}

main :: proc() {
	vcs.palette_init()
	platform_demo()
}

// odin.js ends the program after main when there is no step.
@(export)
step :: proc(dt: f64) -> bool {return true}

@(export)
platform_rom_buffer :: proc "c" () -> [^]u8 {return raw_data(rom_buffer[:])}

// The page copies a file into the ROM buffer, then calls this. On false the old cartridge keeps running.
@(export)
platform_load :: proc "c" (size, mapper: i32) -> bool {
	context = {}
	if size <= 0 || int(size) > len(rom_buffer) {return false}
	if !vcs.cart_load(&console.cart, rom_buffer[:size], vcs.Mapper(mapper)) {return false}
	platform_power()
	return true
}

@(export)
platform_demo :: proc "c" () {
	context = {}
	vcs.cart_load(&console.cart, DEMO)
	platform_power()
}

@(export)
platform_power :: proc "c" () {
	context = {}
	vcs.power_on(&console)
	owed_lines = 0
	if !region_forced {
		// Run a little to count the lines in a frame, then start again on the right TV.
		vcs.run_lines(&console, 312 * 20)
		region = vcs.guess_region(&console)
		vcs.power_on(&console)
	}
	pixels = {}
}

// The machine's state as bytes, for the page to keep. platform_save fills them in; the page may instead write old
// ones there and call platform_restore, with the same cartridge in.
@(export) platform_state_ptr :: proc "c" () -> rawptr {return &saved}
@(export) platform_state_size :: proc "c" () -> i32 {return size_of(saved)}

@(export)
platform_save :: proc "c" () {
	context = {}
	saved.version = vcs.STATE_VERSION
	saved.state = vcs.save_state(&console)
}

// False, with nothing changed, when another version of the emulator made it.
@(export)
platform_restore :: proc "c" () -> bool {
	context = {}
	if saved.version != vcs.STATE_VERSION {return false}
	vcs.load_state(&console, saved.state)
	// The state has no picture in it. Run on to draw one, then go back.
	vcs.run_lines(&console, 312 * 3)
	vcs.render(&console, pixels[:], region, false)
	vcs.load_state(&console, saved.state)
	shown = console.frames
	owed_lines = 0
	return true
}

// -1 picks by counting scanlines.
@(export)
platform_set_region :: proc "c" (n: i32) {
	region_forced = n >= 0
	if region_forced {region = vcs.Region(n)}
}

@(export)
platform_input :: proc "c" (paddles: bool, joy0, joy1, switches, paddle_fire: u8) {
	input := &console.input
	input.controller = .Paddles if paddles else .Joysticks
	input.joy = {transmute(vcs.Joystick)joy0, transmute(vcs.Joystick)joy1}
	input.switches = transmute(bit_set[vcs.Switch; u8])switches
	for &fire, i in input.paddle_fire {fire = paddle_fire >> uint(i) & 1 != 0}
}

@(export)
platform_paddle :: proc "c" (i: i32, turn: f32) {
	if i >= 0 && i < 4 {console.input.paddle[i] = turn}
}

// Advances by `dt` seconds. True when there is a new picture.
@(export)
platform_run :: proc "c" (dt: f64, blend: bool) -> bool {
	context = {}
	owed_lines += min(dt, 0.1) * vcs.LINES_PER_SECOND[region]
	lines := int(owed_lines)
	owed_lines -= f64(lines)
	vcs.run_lines(&console, lines)
	if console.frames == shown {return false}
	shown = console.frames
	vcs.render(&console, pixels[:], region, blend)
	return true
}

@(export) platform_frame_ptr :: proc "c" () -> [^]u32 {return raw_data(pixels[:])}
@(export) platform_frame_height :: proc "c" () -> i32 {return i32(vcs.VIEW_HEIGHT[region])}
@(export) platform_audio_ptr :: proc "c" () -> [^]f32 {return raw_data(console.audio[:])}
@(export) platform_audio_rate :: proc "c" () -> f64 {return vcs.LINES_PER_SECOND[region] * 2}
@(export) platform_region :: proc "c" () -> i32 {return i32(region)}
@(export) platform_mapper :: proc "c" () -> i32 {return i32(console.cart.mapper)}
@(export) platform_jammed :: proc "c" () -> bool {return console.cpu.jammed}

// Samples made since the last call; read them before the next platform_run.
@(export)
platform_take_audio :: proc "c" () -> i32 {
	count := console.audio_count
	console.audio_count = 0
	return i32(count)
}
