// The Atari 2600: a 6507, a TIA (picture, sound, triggers), a RIOT (RAM, timer, ports) and a cartridge.
// No browser code here. The host sets `input`, calls run_lines, and reads `frame` and `audio`.
package vcs

Joy :: enum u8 {Up, Down, Left, Right, Fire}
Joystick :: bit_set[Joy; u8]

Controller :: enum u8 {Joysticks, Paddles}

Switch :: enum u8 {Reset, Select, Black_White, Left_Expert, Right_Expert}

Input :: struct {
	controller:  Controller,
	joy:         [2]Joystick,
	paddle:      [4]f32, // 0 is fully clockwise (right on most games), 1 fully the other way
	paddle_fire: [4]bool,
	switches:    bit_set[Switch; u8],
}

// Plain data, no pointers: copying a Console is a save state.
Console :: struct {
	cpu:       Cpu,
	tia:       Tia,
	riot:      Riot,
	cart:      Cart,
	input:     Input,
	data_bus:  u8, // the last value on the bus; the TIA leaves its unused read bits floating
	cycles:    u64,

	picture:   [MAX_LINES][WIDTH]u8, // being drawn: colour register values (hue << 4 | luma << 1)
	frame:     [MAX_LINES][WIDTH]u8, // the last whole frame
	frame_lines: int,                // scanlines in it, VSYNC included
	frames:    int,

	audio:       [AUDIO_CAPACITY]f32,
	audio_count: int,
}

WIDTH :: 160
MAX_LINES :: 340
LINE_CLOCKS :: 228
AUDIO_CAPACITY :: 8192

power_on :: proc(c: ^Console) {
	c.tia = {}
	c.riot = {}
	c.data_bus = 0
	c.cycles = 0
	c.audio_count = 0
	c.picture = {}
	tia_init(&c.tia)
	riot_init(&c.riot)
	cart_reset(&c.cart)
	cpu_reset(c)
}

// The machine without its cartridge's ROM, its picture or its sound: small enough to keep between visits. It only
// fits the cartridge it was saved from. Raise STATE_VERSION when a field in it changes, so old ones are refused.
STATE_VERSION :: 1

State :: struct {
	cpu:      Cpu,
	tia:      Tia,
	riot:     Riot,
	cart:     Cart_Live,
	data_bus: u8,
	cycles:   u64,
}

save_state :: proc(c: ^Console) -> State {
	return {c.cpu, c.tia, c.riot, c.cart.live, c.data_bus, c.cycles}
}

// The cartridge must be in already.
load_state :: proc(c: ^Console, s: State) {
	c.cpu, c.tia, c.riot, c.cart.live, c.data_bus, c.cycles = s.cpu, s.tia, s.riot, s.cart, s.data_bus, s.cycles
	c.audio_count = 0
}

// Runs whole instructions until `lines` scanlines have gone by.
run_lines :: proc(c: ^Console, lines: int) {
	c.tia.total_lines = 0 // from zero each time: a saved machine could run long enough to overflow a 32-bit count
	for c.tia.total_lines < lines {
		cpu_step(c)
	}
}

@(private)
clock_cycle :: proc(c: ^Console) {
	c.cycles += 1
	riot_clock(&c.riot)
	tia_clock(c)
	tia_clock(c)
	tia_clock(c)
}

bus_read :: proc(c: ^Console, addr: u16) -> u8 {
	// WSYNC pulls RDY low: the CPU stops at its next read until the beam starts a new line.
	for c.tia.wait_sync && c.tia.h != 0 {
		clock_cycle(c)
	}
	c.tia.wait_sync = false
	clock_cycle(c)

	v := c.data_bus
	switch {
	case addr & 0x1000 != 0:
		v = cart_read(&c.cart, addr & 0xFFF, c.data_bus)
	case addr & 0x80 == 0:
		v = tia_read(c, u8(addr & 0x0F)) | c.data_bus & 0x3F
	case addr & 0x200 == 0:
		v = c.riot.ram[addr & 0x7F]
	case:
		v = riot_read(c, u8(addr & 0x1F))
	}
	cart_snoop(&c.cart, addr & 0x1FFF, v, false)
	c.data_bus = v
	return v
}

bus_write :: proc(c: ^Console, addr: u16, v: u8) {
	clock_cycle(c)
	switch {
	case addr & 0x1000 != 0:
		cart_write(&c.cart, addr & 0xFFF, v)
	case addr & 0x80 == 0:
		tia_write(c, u8(addr & 0x3F), v)
	case addr & 0x200 == 0:
		c.riot.ram[addr & 0x7F] = v
	case:
		riot_write(&c.riot, u8(addr & 0x1F), v)
	}
	cart_snoop(&c.cart, addr & 0x1FFF, v, true)
	c.data_bus = v
}
