#+build !js
package vcs

import "core:fmt"
import "core:slice"
import "core:strings"
import "core:testing"
import isa "core:rexcode/isa/mos6502"

@(private = "file")
machine :: proc(program: []u8) -> ^Console {
	c := new(Console)
	rom: [4096]u8
	copy(rom[:], program)
	rom[0xFFC], rom[0xFFD] = 0x00, 0xF0
	cart_load(&c.cart, rom[:], .Plain)
	power_on(c)
	return c
}

// Cycles for every opcode with no page crossed and no branch taken, from the published tables. 0 is a jam.
@(rodata)
CYCLES := [256]u8 {
	7, 6, 0, 8, 3, 3, 5, 5, 3, 2, 2, 2, 4, 4, 6, 6, 2, 5, 0, 8, 4, 4, 6, 6, 2, 4, 2, 7, 4, 4, 7, 7,
	6, 6, 0, 8, 3, 3, 5, 5, 4, 2, 2, 2, 4, 4, 6, 6, 2, 5, 0, 8, 4, 4, 6, 6, 2, 4, 2, 7, 4, 4, 7, 7,
	6, 6, 0, 8, 3, 3, 5, 5, 3, 2, 2, 2, 3, 4, 6, 6, 2, 5, 0, 8, 4, 4, 6, 6, 2, 4, 2, 7, 4, 4, 7, 7,
	6, 6, 0, 8, 3, 3, 5, 5, 4, 2, 2, 2, 5, 4, 6, 6, 2, 5, 0, 8, 4, 4, 6, 6, 2, 4, 2, 7, 4, 4, 7, 7,
	2, 6, 2, 6, 3, 3, 3, 3, 2, 2, 2, 2, 4, 4, 4, 4, 2, 6, 0, 6, 4, 4, 4, 4, 2, 5, 2, 5, 5, 5, 5, 5,
	2, 6, 2, 6, 3, 3, 3, 3, 2, 2, 2, 2, 4, 4, 4, 4, 2, 5, 0, 5, 4, 4, 4, 4, 2, 4, 2, 4, 4, 4, 4, 4,
	2, 6, 2, 8, 3, 3, 5, 5, 2, 2, 2, 2, 4, 4, 6, 6, 2, 5, 0, 8, 4, 4, 6, 6, 2, 4, 2, 7, 4, 4, 7, 7,
	2, 6, 2, 8, 3, 3, 5, 5, 2, 2, 2, 2, 4, 4, 6, 6, 2, 5, 0, 8, 4, 4, 6, 6, 2, 4, 2, 7, 4, 4, 7, 7,
}

@(private = "file")
step_cycles :: proc(c: ^Console) -> int {
	before := c.cycles
	cpu_step(c)
	return int(c.cycles - before)
}

@(test)
opcode_cycles :: proc(t: ^testing.T) {
	for want, code in CYCLES {
		if want == 0 {continue}
		c := machine({u8(code), 0x80, 0x00}) // RAM at $80, whichever mode reads it
		defer free(c)
		c.cpu.x, c.cpu.y = 1, 1
		// Flags that leave the branch not taken: clear for BMI, BVS, BCS, BEQ, set for the others.
		if code & 0x1F == 0x10 && code & 0x20 == 0 {c.cpu.p = 0xC3}
		else if code & 0x1F == 0x10 {c.cpu.p = 0}
		got := step_cycles(c)
		testing.expectf(t, got == int(want), "$%02X %v: %d cycles, want %d", code, OPS[code], got, want)
	}
}

@(test)
page_crossing_cycles :: proc(t: ^testing.T) {
	Case :: struct {code: []u8, x, y: u8, want: int}
	for k in ([]Case{
		{{0xBD, 0xFF, 0xF0}, 1, 0, 5}, // LDA abs,X across a page
		{{0xBD, 0xFE, 0xF0}, 1, 0, 4},
		{{0xB9, 0xFF, 0xF0}, 0, 1, 5},
		{{0x9D, 0xFF, 0xF0}, 1, 0, 5}, // STA never varies
		{{0xD0, 0x10}, 0, 0, 3},       // taken
		{{0xD0, 0x80}, 0, 0, 4},       // taken, across a page
	}) {
		c := machine(k.code)
		defer free(c)
		c.cpu.x, c.cpu.y, c.cpu.p = k.x, k.y, 0
		testing.expect_value(t, step_cycles(c), k.want)
	}
}

// Odin's own 6502 tables, made by someone else, must agree on what each opcode is.
@(test)
opcodes_match_odins_tables :: proc(t: ^testing.T) {
	matched := 0
	for entry in isa.DECODE_ENTRIES {
		if entry.cpu != .NMOS && entry.cpu != .NMOS_UNDOC {continue}
		ours := fmt.tprint(OPS[entry.opcode])
		theirs := fmt.tprint(entry.mnemonic)
		if ours == "JMI" {ours = "JMP"}
		same := strings.has_prefix(theirs, ours)
		// Other names for the same instructions.
		for pair in ([][2]string{{"ISC", "ISB"}, {"SBX", "AXS"}, {"JAM", "KIL"}, {"ANE", "XAA"}, {"SHA", "AHX"}, {"LXA", "LAX"}, {"NOP", "DOP"}, {"NOP", "TOP"}, {"SBC", "USBC"}}) {
			if ours == pair[0] && strings.has_prefix(theirs, pair[1]) {same = true}
		}
		testing.expectf(t, same, "$%02X: %s here, %s there", entry.opcode, ours, theirs)
		size := 2
		#partial switch mode_of(entry.opcode) {
		case .Implied:                            size = 1
		case .Absolute, .Absolute_X, .Absolute_Y: size = 3
		}
		if OPS[entry.opcode] == .JMI {size = 3}
		if entry.opcode & 0x9F == 0 && entry.opcode != 0x20 {size = 1} // BRK, RTI, RTS
		if entry.opcode == 0x20 {size = 3}
		if entry.opcode != 0 && ours != "JAM" {testing.expectf(t, size == int(entry.length), "$%02X %s: %d bytes, want %d", entry.opcode, ours, size, entry.length)}
		matched += 1
	}
	testing.expectf(t, matched >= 151, "only %d opcodes compared", matched)
}

@(test)
arithmetic :: proc(t: ^testing.T) {
	c := machine({})
	defer free(c)
	bcd :: proc(n: int) -> u8 {return u8(n / 10 << 4 | n % 10)}
	for a in 0 ..< 256 {
		for b in 0 ..< 256 {
			for carry in 0 ..= 1 {
				c.cpu.a, c.cpu.p = u8(a), u8(carry)
				adc(c, u8(b))
				sum := a + b + carry
				signed := int(i8(u8(a))) + int(i8(u8(b))) + carry
				ok := c.cpu.a == u8(sum) && (c.cpu.p & FLAG_C != 0) == (sum > 255) && (c.cpu.p & FLAG_V != 0) == (signed < -128 || signed > 127)
				c.cpu.a, c.cpu.p = u8(a), u8(carry)
				sbc(c, u8(b))
				diff := a - b - 1 + carry
				signed = int(i8(u8(a))) - int(i8(u8(b))) - 1 + carry
				ok &&= c.cpu.a == u8(diff) && (c.cpu.p & FLAG_C != 0) == (diff >= 0) && (c.cpu.p & FLAG_V != 0) == (signed < -128 || signed > 127)
				if a < 100 && b < 100 {
					c.cpu.a, c.cpu.p = bcd(a), FLAG_D | u8(carry)
					adc(c, bcd(b))
					ok &&= c.cpu.a == bcd(sum % 100) && (c.cpu.p & FLAG_C != 0) == (sum > 99)
					c.cpu.a, c.cpu.p = bcd(a), FLAG_D | u8(carry)
					sbc(c, bcd(b))
					ok &&= c.cpu.a == bcd((diff + 100) % 100) && (c.cpu.p & FLAG_C != 0) == (diff >= 0)
				}
				if !ok {
					testing.expectf(t, false, "%d and %d with carry %d", a, b, carry)
					return
				}
			}
		}
	}
}

// A 16-bit counter, a subroutine, the stack and an indirect jump, checked by what is left in RAM.
@(test)
small_program :: proc(t: ^testing.T) {
	c := machine({
		0xA2, 0xFF, 0x9A,       // LDX #$FF, TXS
		0xA0, 0x0A,             // LDY #10
		0x20, 0x20, 0xF0,       // JSR $F020
		0x88, 0xD0, 0xFA,       // DEY, BNE
		0xA9, 0x40, 0x85, 0x90, // LDA #$40, STA $90
		0xA9, 0xF0, 0x85, 0x91, // LDA #$F0, STA $91
		0x6C, 0x90, 0x00,       // JMP ($0090)
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		// $F020: add 300 to the counter at $80
		0x18, 0xA5, 0x80, 0x69, 0x2C, 0x85, 0x80, 0xA5, 0x81, 0x69, 0x01, 0x85, 0x81, 0x60,
		0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
		0xBA, 0x86, 0x92, 0x02, // $F040: TSX, STX $92, JAM
	})
	defer free(c)
	c.riot.ram = {}
	for _ in 0 ..< 500 {cpu_step(c)}
	testing.expect_value(t, int(c.riot.ram[0]) | int(c.riot.ram[1]) << 8, 3000)
	testing.expect_value(t, c.riot.ram[0x12], 0xFF)
	testing.expect(t, c.cpu.jammed)
}

@(test)
wsync_and_timer :: proc(t: ^testing.T) {
	c := machine({
		0x85, 0x02,             // STA WSYNC
		0xA9, 0x05,             // LDA #5
		0x8D, 0x96, 0x02,       // STA TIM64T
		0xAD, 0x84, 0x02,       // LDA INTIM
	})
	defer free(c)
	cpu_step(c)
	cpu_step(c)
	testing.expect_value(t, c.tia.h, 6) // two cycles into a new line
	testing.expect_value(t, c.tia.line, 1)
	cpu_step(c)
	cpu_step(c)
	testing.expect_value(t, c.cpu.a, 4)
	for _ in 0 ..< 5 * 64 + 1 {riot_clock(&c.riot)}
	testing.expect(t, c.riot.expired)
	before := c.riot.timer
	riot_clock(&c.riot)
	testing.expect_value(t, c.riot.timer, before - 1) // once a cycle after it runs out
}

// Runs the beam to colour clock h.
@(private = "file")
beam_to :: proc(c: ^Console, h: int) {
	tia_clock(c)
	for c.tia.h != h {tia_clock(c)}
}

@(private = "file")
lit :: proc(c: ^Console, color: u8) -> (first, count, row: int) {
	beam_to(c, 0)
	row = c.tia.line
	beam_to(c, 0)
	first = -1
	for v, x in c.picture[row] {
		if v == color {
			if first < 0 {first = x}
			count += 1
		}
	}
	return
}

@(test)
sprite_positions :: proc(t: ^testing.T) {
	c := machine({})
	defer free(c)
	tia_write(c, COLUP0, 0x40)
	tia_write(c, COLUPF, 0x80)
	tia_write(c, GRP0, 0xFF)

	place :: proc(c: ^Console, reg: u8, h: int) {
		beam_to(c, h)
		tia_write(c, reg, 0)
		beam_to(c, 0)
	}
	// Strobed in the blank, players land at 3 and missiles and the ball at 2.
	place(c, RESP0, 30)
	first, count, row := lit(c, 0x40)
	testing.expect_value(t, first, 3)
	testing.expect_value(t, count, 8)

	// Every value of HMOVE, from 7 left to 8 right.
	for motion in 0 ..< 16 {
		place(c, RESP0, HBLANK + 60)
		still, _, _ := lit(c, 0x40)
		tia_write(c, HMP0, u8(motion) << 4)
		beam_to(c, 9)
		tia_write(c, HMOVE, 0)
		beam_to(c, 200)
		moved, _, _ := lit(c, 0x40)
		left := motion if motion < 8 else motion - 16
		testing.expectf(t, still - moved == left, "HMP0 $%X0: moved %d, want %d", motion, still - moved, left)
		tia_write(c, HMCLR, 0)
	}

	tia_write(c, NUSIZ0, 6) // three copies, 32 apart
	place(c, RESP0, 30)
	first, count, row = lit(c, 0x40)
	testing.expect_value(t, first, 3)
	testing.expect_value(t, count, 24)
	testing.expect_value(t, c.picture[row][3 + 64], 0x40)
	tia_write(c, NUSIZ0, 7) // one, four times as wide
	first, count, row = lit(c, 0x40)
	testing.expect_value(t, first, 4)
	testing.expect_value(t, count, 32)

	tia_write(c, GRP0, 0)
	tia_write(c, NUSIZ0, 0x20)
	tia_write(c, ENAM0, 2)
	place(c, RESM0, 30)
	first, count, row = lit(c, 0x40)
	testing.expect_value(t, first, 2)
	testing.expect_value(t, count, 4)

	tia_write(c, ENAM0, 0)
	tia_write(c, ENABL, 2)
	tia_write(c, CTRLPF, 0x30)
	place(c, RESBL, 30)
	first, count, row = lit(c, 0x80)
	testing.expect_value(t, first, 2)
	testing.expect_value(t, count, 8)
}

@(test)
playfield_and_collisions :: proc(t: ^testing.T) {
	c := machine({})
	defer free(c)
	tia_write(c, COLUPF, 0x80)
	tia_write(c, PF0, 0x10)
	first, count, row := lit(c, 0x80)
	testing.expect_value(t, first, 0)
	testing.expect_value(t, count, 8) // the leftmost block of each half
	testing.expect_value(t, c.picture[row][80], 0x80)
	tia_write(c, CTRLPF, 1)
	_, _, row = lit(c, 0x80)
	testing.expect_value(t, c.picture[row][159], 0x80)

	testing.expect_value(t, tia_read(c, 2), 0)
	tia_write(c, GRP0, 0x80)
	beam_to(c, 30)
	tia_write(c, RESP0, 0)
	lit(c, 0x80)
	testing.expect_value(t, tia_read(c, 2), 0x80) // player 0 at pixel 3 touches the playfield
	tia_write(c, CXCLR, 0)
	testing.expect_value(t, tia_read(c, 2), 0)
}

@(test)
sound_periods :: proc(t: ^testing.T) {
	Case :: struct {control: u8, period: int}
	for k in ([]Case{{1, 15}, {2, 465}, {3, 465}, {4, 2}, {6, 31}, {7, 31}, {8, 511}, {9, 31}, {12, 6}, {14, 93}, {15, 93}}) {
		v := Voice{control = k.control, volume = 1}
		voice_init(&v)
		samples: [4096]u8
		for _ in 0 ..< 1000 {voice_clock(&v)}
		for &s in samples {s = voice_clock(&v)}
		period := 1
		for !slice.equal(samples[period:], samples[:len(samples) - period]) {
			period += 1
			if period == 1200 {break}
		}
		testing.expectf(t, period == k.period, "AUDC %d repeats every %d, want %d", k.control, period, k.period)
	}
}

@(test)
banks :: proc(t: ^testing.T) {
	rom := make([]u8, 32768)
	defer delete(rom)
	c := new(Console)
	defer free(c)
	for size in ([]int{8192, 12288, 16384, 32768}) {
		// Each 4K bank is filled with its number, with the first bytes unlike so no RAM is assumed.
		for &b, i in rom {b = u8(i >> 12)}
		for i := 0; i < size; i += 4096 {rom[i] = 0xEE}
		testing.expect(t, cart_load(&c.cart, rom[:size]))
		first := 0xFF8 if size <= 12288 else 0xFF6 if size == 16384 else 0xFF4
		for bank in 0 ..< size / 4096 {
			bus_read(c, u16(0x1000 + first + bank))
			testing.expect_value(t, bus_read(c, 0x1300), u8(bank))
		}
	}
	for &b, i in rom {b = u8(i >> 10)}
	testing.expect(t, cart_load(&c.cart, rom[:8192], .E0))
	bus_read(c, 0x1FE3); bus_read(c, 0x1FE9); bus_read(c, 0x1FF6)
	testing.expect_value(t, bus_read(c, 0x1000), 3)
	testing.expect_value(t, bus_read(c, 0x1400), 1)
	testing.expect_value(t, bus_read(c, 0x1800), 6)
	testing.expect_value(t, bus_read(c, 0x1C00), 7)

	for &b, i in rom {b = u8(i >> 11)}
	testing.expect(t, cart_load(&c.cart, rom[:8192], .TV))
	bus_write(c, 0x3F, 2)
	testing.expect_value(t, bus_read(c, 0x1000), 2)
	testing.expect_value(t, bus_read(c, 0x1800), 3)

	testing.expect(t, cart_load(&c.cart, rom[:16384], .E7))
	bus_read(c, 0x1FE5)
	testing.expect_value(t, bus_read(c, 0x1000), 5)
	testing.expect_value(t, bus_read(c, 0x1A00), 7)
	bus_read(c, 0x1FE7)
	bus_write(c, 0x1010, 99)
	testing.expect_value(t, bus_read(c, 0x1410), 99)
	bus_read(c, 0x1FE9)
	bus_write(c, 0x1810, 98)
	testing.expect_value(t, bus_read(c, 0x1910), 98)

	// FE: the high byte that follows $01FE picks the bank.
	for &b, i in rom {b = u8(i >> 12)}
	testing.expect(t, cart_load(&c.cart, rom[:8192], .FE))
	bus_write(c, 0x01FE, 0)
	bus_write(c, 0x0100, 0xD0)
	testing.expect_value(t, bus_read(c, 0x1000), 1)

	testing.expect(t, !cart_load(&c.cart, rom[:5000]))
	testing.expect(t, !cart_load(&c.cart, rom[:0]))
	testing.expect(t, !cart_load(&c.cart, rom[:4096], .F8))
}

DEMO :: #load("../build/demo.a26")

@(test)
demo_cartridge :: proc(t: ^testing.T) {
	c := new(Console)
	defer free(c)
	run :: proc(c: ^Console, frames: int) {
		for until := c.frames + frames; c.frames < until; {
			run_lines(c, 1)
			c.audio_count = 0
		}
	}
	testing.expect(t, cart_load(&c.cart, DEMO))
	power_on(c)
	run(c, 10)
	testing.expect_value(t, c.frame_lines, 262)
	testing.expect_value(t, c.riot.ram[0], 76)
	c.input.joy[0] = {.Right}
	run(c, 20)
	testing.expect_value(t, c.riot.ram[0], 96)
	testing.expect_value(t, c.frame_lines, 262)
	run(c, 200) // into the wall, which the collision register must stop
	testing.expect(t, c.riot.ram[0] > 130 && c.riot.ram[0] < 160)
	c.input.joy[0] = {.Fire}
	run(c, 2)
	testing.expect_value(t, c.tia.sound[0].volume, 8)

	// A copy is a save state: both go on the same.
	twin := new_clone(c^)
	defer free(twin)
	run(c, 50)
	run(twin, 50)
	testing.expect(t, c.frame == twin.frame && c.cpu == twin.cpu)

	// So is a State, put into a machine that has only just been switched on with the same cartridge.
	fresh := new(Console)
	defer free(fresh)
	cart_load(&fresh.cart, c.cart.rom[:c.cart.size])
	power_on(fresh)
	load_state(fresh, save_state(c))
	fresh.input = c.input
	for m in ([]^Console{c, fresh}) {run_lines(m, 262 * 50)}
	testing.expect(t, c.frame == fresh.frame && save_state(c) == save_state(fresh))
}

// Cosmic Ark's stars: a motion value changed during the move misses its stop, and the missile then gets an extra
// clock every fourth clock of every blank, 17 a line.
@(test)
missed_motion_stop :: proc(t: ^testing.T) {
	c := machine({})
	defer free(c)
	tia_write(c, COLUP0, 0x40)
	tia_write(c, ENAM0, 2)
	beam_to(c, HBLANK + 100)
	tia_write(c, RESM0, 0)
	tia_write(c, HMM0, 0x70)
	beam_to(c, 9)
	tia_write(c, HMOVE, 0)
	beam_to(c, 66) // the count is past 1, the stop it is about to be given
	tia_write(c, HMM0, 0x90)
	beam_to(c, 0)
	last, _, _ := lit(c, 0x40)
	for _ in 0 ..< 4 {
		next, _, _ := lit(c, 0x40)
		testing.expect_value(t, (last - next + WIDTH) % WIDTH, 2 * 17) // lit goes on two lines
		last = next
	}
}
