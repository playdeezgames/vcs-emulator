// MOS 6532 RIOT: 128 bytes of RAM, the interval timer, and the two ports (joysticks, console switches).
package vcs

Riot :: struct {
	ram:            [128]u8,
	timer:          u8,
	interval:       int, // cycles per count: 1, 8, 64 or 1024
	until:          int, // cycles until the next count
	expired:        bool, // counting every cycle since the timer passed zero
	flag:           bool,
	port_a, dir_a:  u8,
	port_b, dir_b:  u8,
}

riot_init :: proc(r: ^Riot) {
	r.interval = 1024
	r.until = 1024
	r.timer = 0x5A // real hardware powers up with anything here; some games seed their randomness from it
}

riot_clock :: proc(r: ^Riot) {
	r.until -= 1
	if r.until > 0 && !r.expired {return}
	r.timer -= 1
	r.until = r.interval
	if r.timer == 0xFF {
		r.expired = true
		r.flag = true
	}
}

riot_read :: proc(c: ^Console, reg: u8) -> u8 {
	r := &c.riot
	if reg & 0x04 != 0 {
		if reg & 1 != 0 {return 0x80 if r.flag else 0}
		if r.expired && r.timer != 0xFF {
			r.expired = false
			r.until = r.interval
		}
		r.flag = false
		return r.timer
	}
	switch reg & 3 {
	case 0:
		pins := port_a_pins(&c.input)
		return (r.port_a & r.dir_a | ~r.dir_a) & pins
	case 1:
		return r.dir_a
	case 2:
		return r.port_b & r.dir_b | port_b_pins(&c.input) & ~r.dir_b
	}
	return r.dir_b
}

riot_write :: proc(r: ^Riot, reg: u8, v: u8) {
	if reg & 0x04 != 0 {
		if reg & 0x10 == 0 {return} // interrupt edge control; the 6507 has no interrupt pin
		@(static, rodata) INTERVALS := [4]int{1, 8, 64, 1024}
		r.timer = v
		r.interval = INTERVALS[reg & 3]
		r.until = 1 // the first count comes one cycle after the write
		r.expired = false
		r.flag = false
		return
	}
	switch reg & 3 {
	case 0: r.port_a = v
	case 1: r.dir_a = v
	case 2: r.port_b = v
	case 3: r.dir_b = v
	}
}

@(private)
port_a_pins :: proc(input: ^Input) -> u8 {
	v: u8 = 0xFF
	switch input.controller {
	case .Joysticks:
		for joy, port in input.joy {
			nibble: u8
			// A real stick cannot push both ways at once, and some games break if it does.
			if .Up in joy && .Down not_in joy {nibble |= 0x10}
			if .Down in joy && .Up not_in joy {nibble |= 0x20}
			if .Left in joy && .Right not_in joy {nibble |= 0x40}
			if .Right in joy && .Left not_in joy {nibble |= 0x80}
			v &~= nibble if port == 0 else nibble >> 4
		}
	case .Paddles:
		@(static, rodata) FIRE_BITS := [4]u8{0x80, 0x40, 0x08, 0x04}
		for fire, i in input.paddle_fire {
			if fire {v &~= FIRE_BITS[i]}
		}
	}
	return v
}

@(private)
port_b_pins :: proc(input: ^Input) -> u8 {
	v: u8 = 0x3F
	if .Reset in input.switches {v &~= 0x01}
	if .Select in input.switches {v &~= 0x02}
	if .Black_White in input.switches {v &~= 0x08}
	if .Left_Expert in input.switches {v |= 0x40}
	if .Right_Expert in input.switches {v |= 0x80}
	return v
}
