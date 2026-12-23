// MOS 6507: the NMOS 6502 core in a 28-pin package. Every bus access costs one CPU cycle and goes through
// bus_read or bus_write, which advance the rest of the machine, so timing falls out of doing the right accesses.
package vcs

FLAG_C :: 0x01
FLAG_Z :: 0x02
FLAG_I :: 0x04
FLAG_D :: 0x08
FLAG_B :: 0x10
FLAG_U :: 0x20
FLAG_V :: 0x40
FLAG_N :: 0x80

Cpu :: struct {
	pc:          u16,
	a, x, y, sp: u8,
	p:           u8,
	jammed:      bool,
}

Op :: enum u8 {
	ADC, AND, ASL, BCC, BCS, BEQ, BIT, BMI, BNE, BPL, BRK, BVC, BVS, CLC, CLD, CLI, CLV, CMP, CPX, CPY, DEC, DEX, DEY,
	EOR, INC, INX, INY, JMP, JMI, JSR, LDA, LDX, LDY, LSR, NOP, ORA, PHA, PHP, PLA, PLP, ROL, ROR, RTI, RTS, SBC, SEC,
	SED, SEI, STA, STX, STY, TAX, TAY, TSX, TXA, TXS, TYA,
	// Undocumented, but real cartridges use them.
	ALR, ANC, ANE, ARR, DCP, ISC, JAM, LAS, LAX, LXA, RLA, RRA, SAX, SBX, SHA, SHX, SHY, SLO, SRE, TAS,
}

Mode :: enum u8 {Implied, Immediate, Zero, Zero_X, Zero_Y, Absolute, Absolute_X, Absolute_Y, Indirect_X, Indirect_Y, Relative}

@(rodata)
OPS := [256]Op {
	.BRK, .ORA, .JAM, .SLO, .NOP, .ORA, .ASL, .SLO, .PHP, .ORA, .ASL, .ANC, .NOP, .ORA, .ASL, .SLO,
	.BPL, .ORA, .JAM, .SLO, .NOP, .ORA, .ASL, .SLO, .CLC, .ORA, .NOP, .SLO, .NOP, .ORA, .ASL, .SLO,
	.JSR, .AND, .JAM, .RLA, .BIT, .AND, .ROL, .RLA, .PLP, .AND, .ROL, .ANC, .BIT, .AND, .ROL, .RLA,
	.BMI, .AND, .JAM, .RLA, .NOP, .AND, .ROL, .RLA, .SEC, .AND, .NOP, .RLA, .NOP, .AND, .ROL, .RLA,
	.RTI, .EOR, .JAM, .SRE, .NOP, .EOR, .LSR, .SRE, .PHA, .EOR, .LSR, .ALR, .JMP, .EOR, .LSR, .SRE,
	.BVC, .EOR, .JAM, .SRE, .NOP, .EOR, .LSR, .SRE, .CLI, .EOR, .NOP, .SRE, .NOP, .EOR, .LSR, .SRE,
	.RTS, .ADC, .JAM, .RRA, .NOP, .ADC, .ROR, .RRA, .PLA, .ADC, .ROR, .ARR, .JMI, .ADC, .ROR, .RRA,
	.BVS, .ADC, .JAM, .RRA, .NOP, .ADC, .ROR, .RRA, .SEI, .ADC, .NOP, .RRA, .NOP, .ADC, .ROR, .RRA,
	.NOP, .STA, .NOP, .SAX, .STY, .STA, .STX, .SAX, .DEY, .NOP, .TXA, .ANE, .STY, .STA, .STX, .SAX,
	.BCC, .STA, .JAM, .SHA, .STY, .STA, .STX, .SAX, .TYA, .STA, .TXS, .TAS, .SHY, .STA, .SHX, .SHA,
	.LDY, .LDA, .LDX, .LAX, .LDY, .LDA, .LDX, .LAX, .TAY, .LDA, .TAX, .LXA, .LDY, .LDA, .LDX, .LAX,
	.BCS, .LDA, .JAM, .LAX, .LDY, .LDA, .LDX, .LAX, .CLV, .LDA, .TSX, .LAS, .LDY, .LDA, .LDX, .LAX,
	.CPY, .CMP, .NOP, .DCP, .CPY, .CMP, .DEC, .DCP, .INY, .CMP, .DEX, .SBX, .CPY, .CMP, .DEC, .DCP,
	.BNE, .CMP, .JAM, .DCP, .NOP, .CMP, .DEC, .DCP, .CLD, .CMP, .NOP, .DCP, .NOP, .CMP, .DEC, .DCP,
	.CPX, .SBC, .NOP, .ISC, .CPX, .SBC, .INC, .ISC, .INX, .SBC, .NOP, .SBC, .CPX, .SBC, .INC, .ISC,
	.BEQ, .SBC, .JAM, .ISC, .NOP, .SBC, .INC, .ISC, .SED, .SBC, .NOP, .ISC, .NOP, .SBC, .INC, .ISC,
}

mode_of :: proc "contextless" (code: u8) -> Mode {
	y_index := code & 0xC0 == 0x80 && code & 2 != 0 // the X-register loads and stores index with Y
	switch code & 0x1F {
	case 0x00, 0x02, 0x09, 0x0B: return .Immediate
	case 0x01, 0x03:             return .Indirect_X
	case 0x04 ..= 0x07:          return .Zero
	case 0x0C ..= 0x0F:          return .Absolute
	case 0x10:                   return .Relative
	case 0x11, 0x13:             return .Indirect_Y
	case 0x14 ..= 0x17:          return .Zero_Y if y_index else .Zero_X
	case 0x19, 0x1B:             return .Absolute_Y
	case 0x1C ..= 0x1F:          return .Absolute_Y if y_index else .Absolute_X
	}
	return .Implied
}

cpu_reset :: proc(c: ^Console) {
	c.cpu = {sp = 0xFD, p = FLAG_I | FLAG_U}
	lo := u16(bus_read(c, 0xFFFC))
	c.cpu.pc = lo | u16(bus_read(c, 0xFFFD)) << 8
}

@(private)
fetch :: proc(c: ^Console) -> u8 {
	v := bus_read(c, c.cpu.pc)
	c.cpu.pc += 1
	return v
}

@(private)
set_flag :: proc(c: ^Console, flag: u8, on: bool) {
	if on {c.cpu.p |= flag} else {c.cpu.p &~= flag}
}

@(private)
set_nz :: proc(c: ^Console, v: u8) -> u8 {
	c.cpu.p = c.cpu.p & 0x7D | v & 0x80 | (FLAG_Z if v == 0 else 0)
	return v
}

@(private)
push :: proc(c: ^Console, v: u8) {
	bus_write(c, 0x100 | u16(c.cpu.sp), v)
	c.cpu.sp -= 1
}

@(private)
pull :: proc(c: ^Console) -> u8 {
	c.cpu.sp += 1
	return bus_read(c, 0x100 | u16(c.cpu.sp))
}

// An indexed address. The 6502 adds the low byte first and reads there; the read is wasted when the page was
// crossed, and stores and read-modify-writes always take the extra cycle.
@(private)
index :: proc(c: ^Console, base: u16, by: u8, always: bool) -> u16 {
	addr := base + u16(by)
	if always || addr & 0xFF00 != base & 0xFF00 {
		bus_read(c, base & 0xFF00 | addr & 0xFF)
	}
	return addr
}

@(private)
address :: proc(c: ^Console, mode: Mode, always: bool) -> u16 {
	#partial switch mode {
	case .Immediate:
		c.cpu.pc += 1
		return c.cpu.pc - 1
	case .Zero:
		return u16(fetch(c))
	case .Zero_X, .Zero_Y:
		zp := fetch(c)
		bus_read(c, u16(zp))
		return u16(zp + (c.cpu.x if mode == .Zero_X else c.cpu.y))
	case .Absolute, .Absolute_X, .Absolute_Y:
		lo := u16(fetch(c))
		base := lo | u16(fetch(c)) << 8
		if mode == .Absolute {return base}
		return index(c, base, c.cpu.x if mode == .Absolute_X else c.cpu.y, always)
	case .Indirect_X:
		zp := fetch(c)
		bus_read(c, u16(zp))
		zp += c.cpu.x
		lo := u16(bus_read(c, u16(zp)))
		return lo | u16(bus_read(c, u16(zp + 1))) << 8
	case .Indirect_Y:
		zp := fetch(c)
		lo := u16(bus_read(c, u16(zp)))
		base := lo | u16(bus_read(c, u16(zp + 1))) << 8
		return index(c, base, c.cpu.y, always)
	}
	return 0
}

@(private)
adc :: proc(c: ^Console, v: u8) {
	a := c.cpu.a
	carry := int(c.cpu.p & FLAG_C)
	sum := int(a) + int(v) + carry
	set_nz(c, u8(sum))
	if c.cpu.p & FLAG_D == 0 {
		set_flag(c, FLAG_V, (a ~ u8(sum)) & (v ~ u8(sum)) & 0x80 != 0)
		set_flag(c, FLAG_C, sum > 0xFF)
		c.cpu.a = u8(sum)
		return
	}
	// Decimal: Z comes from the binary sum, N and V from the sum before the high digit is adjusted.
	lo := int(a & 15) + int(v & 15) + carry
	if lo > 9 {lo = (lo + 6) & 15 + 16}
	total := int(a & 0xF0) + int(v & 0xF0) + lo
	set_flag(c, FLAG_N, total & 0x80 != 0)
	set_flag(c, FLAG_V, (a ~ u8(total)) & (v ~ u8(total)) & 0x80 != 0)
	if total > 0x9F {total += 0x60}
	set_flag(c, FLAG_C, total > 0xFF)
	c.cpu.a = u8(total)
}

@(private)
sbc :: proc(c: ^Console, v: u8) {
	a := c.cpu.a
	borrow := 1 - int(c.cpu.p & FLAG_C)
	diff := int(a) - int(v) - borrow
	set_nz(c, u8(diff))
	set_flag(c, FLAG_V, (a ~ v) & (a ~ u8(diff)) & 0x80 != 0)
	set_flag(c, FLAG_C, diff >= 0)
	if c.cpu.p & FLAG_D != 0 {
		lo := int(a & 15) - int(v & 15) - borrow
		if lo < 0 {lo = (lo - 6) & 15 - 16}
		diff = int(a & 0xF0) - int(v & 0xF0) + lo
		if diff < 0 {diff -= 0x60}
	}
	c.cpu.a = u8(diff)
}

@(private)
compare :: proc(c: ^Console, reg, v: u8) {
	set_nz(c, reg - v)
	set_flag(c, FLAG_C, reg >= v)
}

@(private)
shift :: proc(c: ^Console, op: Op, v: u8) -> u8 {
	carry := c.cpu.p & FLAG_C
	out: u8
	#partial switch op {
	case .ASL: out = v << 1
	case .ROL: out = v << 1 | carry
	case .LSR: out = v >> 1
	case .ROR: out = v >> 1 | carry << 7
	}
	set_flag(c, FLAG_C, v & (0x80 if op == .ASL || op == .ROL else 0x01) != 0)
	return set_nz(c, out)
}

@(private)
branch :: proc(c: ^Console, taken: bool) {
	offset := fetch(c)
	if !taken {return}
	bus_read(c, c.cpu.pc)
	target := c.cpu.pc + u16(i16(i8(offset)))
	if target & 0xFF00 != c.cpu.pc & 0xFF00 {
		bus_read(c, c.cpu.pc & 0xFF00 | target & 0xFF)
	}
	c.cpu.pc = target
}

cpu_step :: proc(c: ^Console) {
	r := &c.cpu
	if r.jammed {
		bus_read(c, 0xFFFF)
		return
	}
	code := fetch(c)
	op := OPS[code]
	mode := mode_of(code)

	// Everything that does not follow the read, write or read-modify-write pattern.
	#partial switch op {
	case .BPL: branch(c, r.p & FLAG_N == 0); return
	case .BMI: branch(c, r.p & FLAG_N != 0); return
	case .BVC: branch(c, r.p & FLAG_V == 0); return
	case .BVS: branch(c, r.p & FLAG_V != 0); return
	case .BCC: branch(c, r.p & FLAG_C == 0); return
	case .BCS: branch(c, r.p & FLAG_C != 0); return
	case .BNE: branch(c, r.p & FLAG_Z == 0); return
	case .BEQ: branch(c, r.p & FLAG_Z != 0); return
	case .JAM: r.jammed = true; return
	case .JMP:
		lo := u16(fetch(c))
		r.pc = lo | u16(fetch(c)) << 8
		return
	case .JMI:
		lo := u16(fetch(c))
		ptr := lo | u16(fetch(c)) << 8
		lo = u16(bus_read(c, ptr))
		r.pc = lo | u16(bus_read(c, ptr & 0xFF00 | (ptr + 1) & 0xFF)) << 8 // the pointer never carries
		return
	case .JSR:
		lo := u16(fetch(c))
		bus_read(c, 0x100 | u16(r.sp))
		push(c, u8(r.pc >> 8))
		push(c, u8(r.pc))
		r.pc = lo | u16(bus_read(c, r.pc)) << 8
		return
	case .RTS, .RTI:
		bus_read(c, r.pc)
		bus_read(c, 0x100 | u16(r.sp))
		if op == .RTI {r.p = pull(c) &~ FLAG_B | FLAG_U}
		lo := u16(pull(c))
		r.pc = lo | u16(pull(c)) << 8
		if op == .RTS {
			bus_read(c, r.pc)
			r.pc += 1
		}
		return
	case .BRK:
		fetch(c)
		push(c, u8(r.pc >> 8))
		push(c, u8(r.pc))
		push(c, r.p | FLAG_B | FLAG_U)
		r.p |= FLAG_I
		lo := u16(bus_read(c, 0xFFFE))
		r.pc = lo | u16(bus_read(c, 0xFFFF)) << 8
		return
	case .PHA, .PHP:
		bus_read(c, r.pc)
		push(c, r.a if op == .PHA else r.p | FLAG_B | FLAG_U)
		return
	case .PLA, .PLP:
		bus_read(c, r.pc)
		bus_read(c, 0x100 | u16(r.sp))
		v := pull(c)
		if op == .PLA {r.a = set_nz(c, v)} else {r.p = v &~ FLAG_B | FLAG_U}
		return
	}

	if mode == .Implied {
		bus_read(c, r.pc)
		#partial switch op {
		case .ASL, .ROL, .LSR, .ROR: r.a = shift(c, op, r.a)
		case .CLC: r.p &~= FLAG_C
		case .SEC: r.p |= FLAG_C
		case .CLI: r.p &~= FLAG_I
		case .SEI: r.p |= FLAG_I
		case .CLD: r.p &~= FLAG_D
		case .SED: r.p |= FLAG_D
		case .CLV: r.p &~= FLAG_V
		case .DEX: r.x = set_nz(c, r.x - 1)
		case .DEY: r.y = set_nz(c, r.y - 1)
		case .INX: r.x = set_nz(c, r.x + 1)
		case .INY: r.y = set_nz(c, r.y + 1)
		case .TAX: r.x = set_nz(c, r.a)
		case .TAY: r.y = set_nz(c, r.a)
		case .TSX: r.x = set_nz(c, r.sp)
		case .TXA: r.a = set_nz(c, r.x)
		case .TYA: r.a = set_nz(c, r.y)
		case .TXS: r.sp = r.x
		}
		return
	}

	#partial switch op {
	case .STA, .STX, .STY, .SAX, .SHA, .SHX, .SHY, .TAS:
		addr := address(c, mode, true)
		high := u8(addr >> 8) + 1
		v: u8
		#partial switch op {
		case .STA: v = r.a
		case .STX: v = r.x
		case .STY: v = r.y
		case .SAX: v = r.a & r.x
		case .SHA: v = r.a & r.x & high
		case .SHX: v = r.x & high
		case .SHY: v = r.y & high
		case .TAS:
			r.sp = r.a & r.x
			v = r.sp & high
		}
		bus_write(c, addr, v)

	case .ASL, .ROL, .LSR, .ROR, .INC, .DEC, .SLO, .RLA, .SRE, .RRA, .DCP, .ISC:
		addr := address(c, mode, true)
		v := bus_read(c, addr)
		bus_write(c, addr, v) // the old value goes out first
		#partial switch op {
		case .INC, .ISC: v = set_nz(c, v + 1)
		case .DEC, .DCP: v = set_nz(c, v - 1)
		case .SLO:       v = shift(c, .ASL, v)
		case .RLA:       v = shift(c, .ROL, v)
		case .SRE:       v = shift(c, .LSR, v)
		case .RRA:       v = shift(c, .ROR, v)
		case:            v = shift(c, op, v)
		}
		bus_write(c, addr, v)
		#partial switch op {
		case .SLO: r.a = set_nz(c, r.a | v)
		case .RLA: r.a = set_nz(c, r.a & v)
		case .SRE: r.a = set_nz(c, r.a ~ v)
		case .RRA: adc(c, v)
		case .ISC: sbc(c, v)
		case .DCP: compare(c, r.a, v)
		}

	case:
		v := bus_read(c, address(c, mode, false))
		#partial switch op {
		case .LDA: r.a = set_nz(c, v)
		case .LDX: r.x = set_nz(c, v)
		case .LDY: r.y = set_nz(c, v)
		case .AND: r.a = set_nz(c, r.a & v)
		case .ORA: r.a = set_nz(c, r.a | v)
		case .EOR: r.a = set_nz(c, r.a ~ v)
		case .ADC: adc(c, v)
		case .SBC: sbc(c, v)
		case .CMP: compare(c, r.a, v)
		case .CPX: compare(c, r.x, v)
		case .CPY: compare(c, r.y, v)
		case .BIT:
			set_flag(c, FLAG_Z, r.a & v == 0)
			r.p = r.p & 0x3F | v & 0xC0
		case .LAX, .LXA:
			r.a = set_nz(c, v if op == .LAX else (r.a | 0xEE) & v)
			r.x = r.a
		case .ANE: r.a = set_nz(c, (r.a | 0xEE) & r.x & v)
		case .ANC:
			r.a = set_nz(c, r.a & v)
			set_flag(c, FLAG_C, r.a & 0x80 != 0)
		case .ALR: r.a = shift(c, .LSR, r.a & v)
		case .ARR:
			r.a = shift(c, .ROR, r.a & v)
			set_flag(c, FLAG_C, r.a & 0x40 != 0)
			set_flag(c, FLAG_V, (r.a >> 6 ~ r.a >> 5) & 1 != 0)
		case .SBX:
			both := r.a & r.x
			compare(c, both, v)
			r.x = both - v
		case .LAS:
			r.sp = set_nz(c, r.sp & v)
			r.a = r.sp
			r.x = r.sp
		}
	}
}
