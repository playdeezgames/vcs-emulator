// The TIA draws the picture one colour clock at a time, with no frame buffer of its own: 228 clocks a line, of
// which the last 160 are visible. The sprites have no position registers. Each has a counter that runs only while
// the picture is visible, and strobing RESPx and friends resets it, so "where" is "when".
package vcs

HBLANK :: 68

Tia :: struct {
	h:             int, // colour clock in the line, 0 ..< 228
	line:          int, // since the end of VSYNC
	total_lines:   int, // since run_lines was called
	since_frame:   int, // lines since the last finished frame

	vsync:         bool,
	vblank:        u8,
	wait_sync:     bool,
	late_blank:    bool, // HMOVE holds the blank for 8 more clocks (the "comb")

	color_p:       [2]u8,
	color_pf:      u8,
	color_bk:      u8,
	ctrlpf:        u8,
	playfield:     u32, // 20 bits, bit 0 leftmost
	pf_on:         bool,

	player:        [2]Sprite,
	missile:       [2]Sprite,
	ball:          Sprite,

	graphics:      [2]u8, // GRPx as written
	graphics_old:  [2]u8, // shown instead when VDELPx is set
	delay_p:       [2]bool,
	reflect:       [2]bool,
	enable_m:      [2]bool,
	locked:        [2]bool, // RESMPx
	enable_bl:     bool,
	enable_bl_old: bool,
	delay_bl:      bool,

	moving:        bool,
	move_clock:    int,

	pending:       [16]Pending_Write,
	pending_count: int,

	collisions:    u16,
	trigger_latch: [2]bool,
	dump_released: u64, // CPU cycle when the paddle capacitors were let go

	sound:         [2]Voice,
	dc:            f32,
}

Sprite :: struct {
	counter:  int, // 0 ..< 160, one step per visible clock
	phase:    int, // clocks since a copy was triggered, 0 when idle
	copies:   u8,  // bit n set: a copy starts at 16 * n clocks (0, 1, 2, 4)
	scale:    int, // player: clocks per pixel. missile and ball: width
	motion:   int, // extra clocks an HMOVE gives, 0 ..= 15; 8 stands still
	in_motion: bool,
}

// A few registers take effect some colour clocks after the write.
Pending_Write :: struct {
	reg, value: u8,
	clocks:     int,
}

Collision :: enum u16 {
	M0_P1, M0_P0, M1_P0, M1_P1, P0_PF, P0_BL, P1_PF, P1_BL,
	M0_PF, M0_BL, M1_PF, M1_BL, BL_PF, P0_P1, M0_M1,
}

VSYNC :: 0x00; VBLANK :: 0x01; WSYNC :: 0x02; RSYNC :: 0x03; NUSIZ0 :: 0x04; NUSIZ1 :: 0x05
COLUP0 :: 0x06; COLUP1 :: 0x07; COLUPF :: 0x08; COLUBK :: 0x09; CTRLPF :: 0x0A; REFP0 :: 0x0B; REFP1 :: 0x0C
PF0 :: 0x0D; PF1 :: 0x0E; PF2 :: 0x0F; RESP0 :: 0x10; RESP1 :: 0x11; RESM0 :: 0x12; RESM1 :: 0x13; RESBL :: 0x14
AUDC0 :: 0x15; AUDC1 :: 0x16; AUDF0 :: 0x17; AUDF1 :: 0x18; AUDV0 :: 0x19; AUDV1 :: 0x1A
GRP0 :: 0x1B; GRP1 :: 0x1C; ENAM0 :: 0x1D; ENAM1 :: 0x1E; ENABL :: 0x1F
HMP0 :: 0x20; HMP1 :: 0x21; HMM0 :: 0x22; HMM1 :: 0x23; HMBL :: 0x24; VDELP0 :: 0x25; VDELP1 :: 0x26; VDELBL :: 0x27
RESMP0 :: 0x28; RESMP1 :: 0x29; HMOVE :: 0x2A; HMCLR :: 0x2B; CXCLR :: 0x2C

tia_init :: proc(t: ^Tia) {
	for s in ([]^Sprite{&t.player[0], &t.player[1], &t.missile[0], &t.missile[1], &t.ball}) {
		s^ = {copies = 1, scale = 1, motion = 8}
	}
	voice_init(&t.sound[0])
	voice_init(&t.sound[1])
}

@(private)
in_blank :: proc(t: ^Tia) -> bool {
	return t.h < (HBLANK + 8 if t.late_blank else HBLANK)
}

// One clock of a sprite's counter. `lead` is how long after its trigger a copy's first pixel comes out, `length`
// how many clocks it lasts. Returns which clock of the copy this is, or -1.
@(private)
sprite_clock :: proc(s: ^Sprite, lead, length: int) -> int {
	at := -1
	if s.phase > 0 {
		if s.phase >= lead {at = s.phase - lead}
		s.phase += 1
		if at >= length {
			s.phase = 0
			at = -1
		}
	}
	// Copies trigger four clocks before their multiple of 16.
	if s.counter & 15 == 12 {
		slot := uint(s.counter + 4) / 16 % 10
		if slot < 8 && s.copies >> slot & 1 != 0 {s.phase = 1}
	}
	s.counter += 1
	if s.counter == WIDTH {s.counter = 0}
	return at
}

@(private)
player_clock :: proc(t: ^Tia, i: int) -> bool {
	s := &t.player[i]
	at := sprite_clock(s, 6 if s.scale == 1 else 7, 8 * s.scale)
	if at < 0 {return false}
	bit := uint(at / s.scale)
	if !t.reflect[i] {bit = 7 - bit}
	bits := t.graphics_old[i] if t.delay_p[i] else t.graphics[i]
	return bits >> (bit & 7) & 1 != 0
}

@(private)
missile_clock :: proc(t: ^Tia, i: int) -> bool {
	s := &t.missile[i]
	at := sprite_clock(s, 5, s.scale)
	return at >= 0 && t.enable_m[i] && !t.locked[i]
}

@(private)
ball_clock :: proc(t: ^Tia) -> bool {
	at := sprite_clock(&t.ball, 5, t.ball.scale)
	return at >= 0 && (t.enable_bl_old if t.delay_bl else t.enable_bl)
}

// HMOVE: every fourth clock, sprites still in motion get an extra clock, which only counts during the blank.
@(private)
motion_clock :: proc(t: ^Tia) {
	if t.h & 3 != 0 {return}
	blank := in_blank(t)
	step := t.move_clock if t.move_clock < 16 else 0 // the counter runs once, then rests at zero
	any_left := false
	advance :: proc(s: ^Sprite, step: int) -> bool {
		if s.in_motion && step == s.motion {s.in_motion = false}
		return s.in_motion
	}
	for i in 0 ..< 2 {
		if advance(&t.player[i], step) {
			any_left = true
			if blank {player_clock(t, i)}
		}
		if advance(&t.missile[i], step) {
			any_left = true
			if blank {missile_clock(t, i)}
		}
	}
	if advance(&t.ball, step) {
		any_left = true
		if blank {ball_clock(t)}
	}
	// A motion value changed mid-move can miss its stop. The sprite then keeps getting extra clocks, line after
	// line, until the next HMOVE: Cosmic Ark draws its stars that way.
	if t.move_clock < 16 {t.move_clock += 1}
	t.moving = any_left
}

tia_clock :: proc(c: ^Console) {
	t := &c.tia
	if t.pending_count > 0 {run_pending(c)}
	if t.moving {motion_clock(t)}

	if t.h >= HBLANK {
		x := t.h - HBLANK
		if x & 3 == 0 {
			column := uint(x >> 2)
			if column >= 20 {column = 39 - column if t.ctrlpf & 1 != 0 else column - 20}
			t.pf_on = t.playfield >> column & 1 != 0
		}
		color: u8
		if !in_blank(t) {
			p0 := player_clock(t, 0)
			p1 := player_clock(t, 1)
			m0 := missile_clock(t, 0)
			m1 := missile_clock(t, 1)
			bl := ball_clock(t)
			pf := t.pf_on
			if p0 || p1 || m0 || m1 || bl {
				hit :: proc(t: ^Tia, both: bool, what: Collision) {
					if both {t.collisions |= 1 << uint(what)}
				}
				hit(t, m0 && p1, .M0_P1); hit(t, m0 && p0, .M0_P0)
				hit(t, m1 && p0, .M1_P0); hit(t, m1 && p1, .M1_P1)
				hit(t, p0 && pf, .P0_PF); hit(t, p0 && bl, .P0_BL)
				hit(t, p1 && pf, .P1_PF); hit(t, p1 && bl, .P1_BL)
				hit(t, m0 && pf, .M0_PF); hit(t, m0 && bl, .M0_BL)
				hit(t, m1 && pf, .M1_PF); hit(t, m1 && bl, .M1_BL)
				hit(t, bl && pf, .BL_PF); hit(t, p0 && p1, .P0_P1); hit(t, m0 && m1, .M0_M1)
			}
			field_first := t.ctrlpf & 4 != 0
			field := t.color_pf
			if pf && !bl && t.ctrlpf & 6 == 2 {field = t.color_p[0 if x < 80 else 1]} // score mode
			switch {
			case field_first && (pf || bl): color = field
			case p0 || m0:                  color = t.color_p[0]
			case p1 || m1:                  color = t.color_p[1]
			case pf || bl:                  color = field
			case:                           color = t.color_bk
			}
			if t.vblank & 2 != 0 {color = 0}
		}
		c.picture[t.line][x] = color
	}

	if t.h == 36 || t.h == 148 {push_audio(c)}

	t.h += 1
	if t.h == LINE_CLOCKS {
		t.h = 0
		t.late_blank = false
		t.total_lines += 1
		t.since_frame += 1
		t.line += 1
		if t.line == MAX_LINES {end_frame(c)} // the program is not sending VSYNC; roll the picture like a TV would
	}
}

@(private)
end_frame :: proc(c: ^Console) {
	t := &c.tia
	for row in t.line ..< MAX_LINES {c.picture[row] = {}}
	c.frame = c.picture
	c.frame_lines = t.since_frame
	c.frames += 1
	t.since_frame = 0
	t.line = 0
}

// Colour clocks between a write and its effect. Registers not listed here act at once.
@(private)
write_delay :: proc(reg: u8) -> int {
	switch reg {
	case HMOVE:                                          return 6
	case PF0, PF1, PF2, HMP0 ..= HMBL, HMCLR:            return 2
	case GRP0, GRP1, REFP0, REFP1, ENAM0 ..= ENABL, VBLANK: return 1
	}
	return 0
}

tia_write :: proc(c: ^Console, reg: u8, v: u8) {
	t := &c.tia
	delay := write_delay(reg)
	if delay == 0 || t.pending_count == len(t.pending) {
		apply_write(c, reg, v)
		return
	}
	t.pending[t.pending_count] = {reg, v, delay}
	t.pending_count += 1
}

@(private)
run_pending :: proc(c: ^Console) {
	t := &c.tia
	kept := 0
	for i in 0 ..< t.pending_count {
		w := t.pending[i]
		if w.clocks == 0 {
			apply_write(c, w.reg, w.value)
		} else {
			w.clocks -= 1
			t.pending[kept] = w
			kept += 1
		}
	}
	t.pending_count = kept
}

// The counter value a position strobe leaves behind. During the blank the counter stands still, so the sprite
// lands at the left edge.
@(private)
strobe_counter :: proc(t: ^Tia) -> int {
	if !in_blank(t) {return 157}
	return 158 if t.h >= 73 else 159
}

@(private)
apply_write :: proc(c: ^Console, reg: u8, v: u8) {
	t := &c.tia
	i := int(reg & 1)
	switch reg {
	case VSYNC:
		on := v & 2 != 0
		// A glitch of a few lines is not a frame.
		if t.vsync && !on && t.since_frame > 50 {end_frame(c)}
		t.vsync = on
	case VBLANK:
		if t.vblank & 0x80 != 0 && v & 0x80 == 0 {t.dump_released = c.cycles}
		if v & 0x40 == 0 {t.trigger_latch = {}}
		t.vblank = v
	case WSYNC:
		t.wait_sync = true
	case RSYNC:
		t.h = 225
	case NUSIZ0, NUSIZ1:
		@(static, rodata) COPIES := [8]u8{0b1, 0b11, 0b101, 0b111, 0b10001, 0b1, 0b10101, 0b1}
		i = int(reg - NUSIZ0)
		t.player[i].copies = COPIES[v & 7]
		t.missile[i].copies = COPIES[v & 7]
		t.player[i].scale = 2 if v & 7 == 5 else 4 if v & 7 == 7 else 1
		t.missile[i].scale = 1 << uint(v >> 4 & 3)
	case COLUP0, COLUP1:
		t.color_p[reg - COLUP0] = v & 0xFE
	case COLUPF:
		t.color_pf = v & 0xFE
	case COLUBK:
		t.color_bk = v & 0xFE
	case CTRLPF:
		t.ctrlpf = v
		t.ball.scale = 1 << uint(v >> 4 & 3)
	case REFP0, REFP1:
		t.reflect[reg - REFP0] = v & 8 != 0
	case PF0:
		t.playfield = t.playfield & 0xFFFF0 | u32(v >> 4)
	case PF1:
		bits: u32
		for b in uint(0) ..< 8 {bits |= u32(v >> b & 1) << (7 - b)}
		t.playfield = t.playfield & 0xFF00F | bits << 4
	case PF2:
		t.playfield = t.playfield & 0x00FFF | u32(v) << 12
	case RESP0, RESP1:
		t.player[i].counter = strobe_counter(t)
	case RESM0, RESM1:
		t.missile[i].counter = strobe_counter(t)
	case RESBL:
		// Unlike the others, the ball starts drawing on the strobe itself.
		t.ball.counter = strobe_counter(t)
		t.ball.phase = t.ball.counter - 156
	case AUDC0, AUDC1:
		t.sound[reg - AUDC0].control = v & 15
	case AUDF0, AUDF1:
		t.sound[reg - AUDF0].divide = v & 31
	case AUDV0, AUDV1:
		t.sound[reg - AUDV0].volume = v & 15
	case GRP0:
		t.graphics[0] = v
		t.graphics_old[1] = t.graphics[1]
	case GRP1:
		t.graphics[1] = v
		t.graphics_old[0] = t.graphics[0]
		t.enable_bl_old = t.enable_bl
	case ENAM0, ENAM1:
		t.enable_m[reg - ENAM0] = v & 2 != 0
	case ENABL:
		t.enable_bl = v & 2 != 0
	case HMP0, HMP1:
		t.player[i].motion = int(v >> 4 ~ 8)
	case HMM0, HMM1:
		t.missile[i].motion = int(v >> 4 ~ 8)
	case HMBL:
		t.ball.motion = int(v >> 4 ~ 8)
	case VDELP0, VDELP1:
		t.delay_p[reg - VDELP0] = v & 1 != 0
	case VDELBL:
		t.delay_bl = v & 1 != 0
	case RESMP0, RESMP1:
		lock := v & 2 != 0
		if t.locked[i] && !lock {
			// Released from the middle of the player.
			back := 5 if t.player[i].scale == 1 else 9 if t.player[i].scale == 2 else 12
			t.missile[i].counter = (t.player[i].counter + WIDTH - back) % WIDTH
			t.missile[i].phase = 0
		}
		t.locked[i] = lock
	case HMOVE:
		t.moving = true
		t.move_clock = 0
		if t.h < HBLANK {t.late_blank = true}
		for s in ([5]^Sprite{&t.player[0], &t.player[1], &t.missile[0], &t.missile[1], &t.ball}) {s.in_motion = true}
	case HMCLR:
		for s in ([5]^Sprite{&t.player[0], &t.player[1], &t.missile[0], &t.missile[1], &t.ball}) {s.motion = 8}
	case CXCLR:
		t.collisions = 0
	}
}

// Only the top two bits are driven; the caller fills the rest from the bus.
tia_read :: proc(c: ^Console, reg: u8) -> u8 {
	t := &c.tia
	pair :: proc(t: ^Tia, d7, d6: Collision) -> u8 {
		return u8(t.collisions >> uint(d7) & 1) << 7 | u8(t.collisions >> uint(d6) & 1) << 6
	}
	switch reg {
	case 0x0: return pair(t, .M0_P1, .M0_P0)
	case 0x1: return pair(t, .M1_P0, .M1_P1)
	case 0x2: return pair(t, .P0_PF, .P0_BL)
	case 0x3: return pair(t, .P1_PF, .P1_BL)
	case 0x4: return pair(t, .M0_PF, .M0_BL)
	case 0x5: return pair(t, .M1_PF, .M1_BL)
	case 0x6: return u8(t.collisions >> uint(Collision.BL_PF) & 1) << 7
	case 0x7: return pair(t, .P0_P1, .M0_M1)
	case 0x8 ..= 0xB:
		// A paddle is a resistor charging a capacitor. The program times how long the bit takes to go high.
		if t.vblank & 0x80 != 0 {return 0}
		if c.input.controller != .Paddles {return 0x80}
		turn := clamp(c.input.paddle[reg - 8], 0, 1)
		return 0x80 if f32(c.cycles - t.dump_released) >= turn * PADDLE_LINES * 76 else 0
	case 0xC, 0xD:
		port := int(reg - 0xC)
		down := c.input.controller == .Joysticks && .Fire in c.input.joy[port]
		if t.vblank & 0x40 != 0 {
			if down {t.trigger_latch[port] = true}
			down = t.trigger_latch[port]
		}
		return 0 if down else 0x80
	}
	return 0
}

// Scanlines for a full 1 megohm turn to charge.
PADDLE_LINES :: 380
