// Runs a cartridge without a browser: runrom ROM [frames] [out.ppm]. Presses Reset and fire along the way, and
// prints a line about the last frame.
package main

import "core:fmt"
import "core:os"
import "core:strconv"
import "vcs:vcs"

console: vcs.Console

main :: proc() {
	if len(os.args) < 2 {
		fmt.eprintln("usage: runrom ROM [frames] [out.ppm]")
		os.exit(2)
	}
	rom, err := os.read_entire_file(os.args[1], context.allocator)
	if err != nil {
		fmt.eprintln("cannot read", os.args[1], err)
		os.exit(1)
	}
	if !vcs.cart_load(&console.cart, rom) {
		fmt.eprintln("not a cartridge this can run:", len(rom), "bytes")
		os.exit(1)
	}
	frames := 60
	if len(os.args) > 2 {frames = strconv.parse_int(os.args[2]) or_else 60}
	vcs.palette_init()
	vcs.power_on(&console)
	for console.frames < frames {
		// Press Reset two seconds in, then hold fire on and off, to get past the title.
		console.input.switches = {.Reset} if console.frames >= 120 && console.frames < 130 else {}
		fire := console.frames > 150 && console.frames / 20 % 2 == 0
		console.input.joy[0] = {.Fire} if fire else {}
		console.input.paddle_fire[0] = fire
		vcs.run_lines(&console, 1)
		console.audio_count = 0
	}
	fmt.println("mapper", console.cart.mapper, "superchip", console.cart.superchip, "frames", console.frames, "lines", console.frame_lines,
		"pc", console.cpu.pc, "jammed", console.cpu.jammed)
	if len(os.args) > 3 {
		pixels: [vcs.VIEW_MAX * vcs.WIDTH]u32
		height := vcs.render(&console, pixels[:], vcs.guess_region(&console))
		out := make([]u8, height * vcs.WIDTH * 3)
		for p, i in pixels[:height * vcs.WIDTH] {
			out[i * 3], out[i * 3 + 1], out[i * 3 + 2] = u8(p), u8(p >> 8), u8(p >> 16)
		}
		header := fmt.tprintf("P6 %d %d 255\n", vcs.WIDTH, height)
		file := make([dynamic]u8)
		append(&file, header)
		append(&file, ..out)
		if os.write_entire_file(os.args[3], file[:]) != nil {
			fmt.eprintln("cannot write", os.args[3])
			os.exit(1)
		}
	}
}
