// The two sound channels. Each divides a clock of two ticks a scanline by AUDF + 1, then feeds it through
// shift registers and dividers picked by AUDC. The sound is what falls out.
package vcs

Voice :: struct {
	control, divide, volume: u8,
	count:                   u8,
	poly4, poly5:            u8,
	poly9:                   u16,
	div31, div3:             u8,
	out:                     bool,
}

voice_init :: proc(v: ^Voice) {
	v.poly4 = 0xF
	v.poly5 = 0x1F
	v.poly9 = 0x1FF
}

@(private)
voice_clock :: proc(v: ^Voice) -> u8 {
	if v.count < v.divide {
		v.count += 1
	} else {
		v.count = 0
		voice_step(v)
	}
	return v.volume if v.out else 0
}

@(private)
voice_step :: proc(v: ^Voice) {
	v.poly5 = v.poly5 >> 1 | (v.poly5 ~ v.poly5 >> 2) & 1 << 4
	v.div31 = v.div31 + 1 if v.div31 < 30 else 0
	noise := v.poly5 & 1 != 0
	slow := v.div31 == 0 || v.div31 == 18 // twice in 31, unevenly

	thirds :: proc(v: ^Voice) {
		v.div3 += 1
		if v.div3 >= 3 {
			v.div3 = 0
			v.out = !v.out
		}
	}
	poly4 :: proc(v: ^Voice) {
		v.poly4 = v.poly4 >> 1 | (v.poly4 ~ v.poly4 >> 1) & 1 << 3
		v.out = v.poly4 & 1 != 0
	}

	switch v.control {
	case 0x0, 0xB: v.out = true // a constant level: programs play samples by writing AUDV
	case 0x1:      poly4(v)
	case 0x2:      if slow {poly4(v)}
	case 0x3:      if noise {poly4(v)}
	case 0x4, 0x5: v.out = !v.out
	case 0x6, 0xA: if slow {v.out = !v.out}
	case 0x7:      if noise {v.out = !v.out}
	case 0x8:
		v.poly9 = v.poly9 >> 1 | (v.poly9 ~ v.poly9 >> 4) & 1 << 8
		v.out = v.poly9 & 1 != 0
	case 0x9:      v.out = noise
	case 0xC, 0xD: thirds(v)
	case 0xE:      if slow {thirds(v)}
	case 0xF:      if noise {thirds(v)}
	}
}

@(private)
push_audio :: proc(c: ^Console) {
	t := &c.tia
	level := f32(voice_clock(&t.sound[0]) + voice_clock(&t.sound[1])) / 30
	t.dc += (level - t.dc) * 0.002 // the TV's coupling capacitor: a held level is silence
	if c.audio_count < AUDIO_CAPACITY {
		c.audio[c.audio_count] = level - t.dc
		c.audio_count += 1
	}
}
