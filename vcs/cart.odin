// Cartridges. The 6507 sees 4K, so bigger ones swap banks when certain addresses are touched.
package vcs

import "core:bytes"

MAX_ROM :: 512 * 1024

Mapper :: enum u8 {
	Auto,
	Plain, // 2K and 4K
	CV,    // CommaVid: 2K and 1K of RAM
	F8,    // 8K, Atari
	F6,    // 16K, Atari
	F4,    // 32K, Atari
	FA,    // 12K and 256 bytes of RAM, CBS
	FE,    // 8K, Activision: watches the stack
	E0,    // 8K in 1K slices, Parker Brothers
	E7,    // 16K and 2K of RAM, M Network
	TV,    // up to 512K, Tigervision: writes to $3F
}

Cart :: struct {
	rom:       [MAX_ROM]u8,
	size:      int,
	mapper:    Mapper,
	superchip: bool, // Atari's extra 128 bytes of RAM (F8, F6, F4)
	using live: Cart_Live,
}

// The part that changes while a game runs.
Cart_Live :: struct {
	ram:      [2048]u8,
	bank:     int,
	slice:    [3]int,
	ram_bank: int,
	watch:    bool, // FE: the next byte on the bus picks the bank
}

// False when the size is not a cartridge this can run.
cart_load :: proc(cart: ^Cart, rom: []u8, mapper: Mapper = .Auto) -> bool {
	kind := mapper if mapper != .Auto else detect_mapper(rom)
	switch kind {
	case .Auto:       return false
	case .Plain, .CV: if len(rom) == 0 || len(rom) > 4096 || 4096 % len(rom) != 0 {return false}
	case .F8, .FE, .E0: if len(rom) != 8192 {return false}
	case .FA:         if len(rom) != 12288 {return false}
	case .F6, .E7:    if len(rom) != 16384 {return false}
	case .F4:         if len(rom) != 32768 {return false}
	case .TV:         if len(rom) < 4096 || len(rom) > MAX_ROM || len(rom) % 2048 != 0 {return false}
	}
	cart^ = {}
	cart.size = len(rom)
	copy(cart.rom[:], rom)
	cart.mapper = kind
	if kind == .F8 || kind == .F6 || kind == .F4 {cart.superchip = has_superchip(rom)}
	cart_reset(cart)
	return true
}

cart_reset :: proc(cart: ^Cart) {
	cart.ram = {}
	cart.ram_bank = 0
	cart.watch = false
	cart.slice = {4, 5, 6}
	cart.bank = 0
	#partial switch cart.mapper {
	case .F8, .F6, .F4, .FA: cart.bank = cart.size / 4096 - 1
	}
}

@(private)
has_superchip :: proc(rom: []u8) -> bool {
	// The RAM hides the first 256 bytes of every bank, so programs leave them as filler: both halves the same.
	for start := 0; start < len(rom); start += 4096 {
		if !bytes.equal(rom[start:][:128], rom[start + 128:][:128]) {return false}
	}
	return true
}

@(private)
detect_mapper :: proc(rom: []u8) -> Mapper {
	any_of :: proc(rom: []u8, patterns: [][]u8) -> bool {
		for p in patterns {
			if bytes.contains(rom, p) {return true}
		}
		return false
	}
	tigervision := bytes.count(rom, {0x85, 0x3F}) >= 2 // STA $3F
	switch len(rom) {
	case 2048, 4096:
		// Writes to the RAM port: STA $F3FF,X or STA $F400,Y
		if any_of(rom, {{0x9D, 0xFF, 0xF3}, {0x99, 0x00, 0xF4}}) {return .CV}
		return .Plain
	case 1 ..< 2048:
		return .Plain if 4096 % len(rom) == 0 else .Auto
	case 8192:
		// Instructions touching the slice hotspots, then code around the stack trick.
		if any_of(rom, {{0x8D, 0xE0, 0x1F}, {0x8D, 0xE0, 0x5F}, {0x8D, 0xE9, 0xFF}, {0x0C, 0xE0, 0x1F}, {0xAD, 0xE0, 0x1F},
			{0xAD, 0xE9, 0xFF}, {0xAD, 0xED, 0xFF}, {0xAD, 0xF3, 0xBF}}) {return .E0}
		if tigervision {return .TV}
		if any_of(rom, {{0x20, 0x00, 0xD0, 0xC6, 0xC5}, {0x20, 0xC3, 0xF8, 0xA5, 0x82}, {0xD0, 0xFB, 0x20, 0x73, 0xFE},
			{0x20, 0x00, 0xF0, 0x84, 0xD6}}) {return .FE}
		return .F8
	case 12288:
		return .FA
	case 16384:
		if any_of(rom, {{0xAD, 0xE2, 0xFF}, {0xAD, 0xE5, 0xFF}, {0xAD, 0xE5, 0x1F}, {0xAD, 0xE7, 0x1F}, {0x0C, 0xE7, 0x1F},
			{0x8D, 0xE7, 0xFF}, {0x8D, 0xE7, 0x1F}}) {return .E7}
		return .TV if tigervision else .F6
	case 32768:
		return .TV if tigervision else .F4
	}
	if tigervision && len(rom) <= MAX_ROM && len(rom) % 2048 == 0 {return .TV}
	return .Auto
}

// Bank switches that any access triggers, reads and writes alike.
@(private)
hotspot :: proc(cart: ^Cart, addr: int) {
	#partial switch cart.mapper {
	case .F8: if addr >= 0xFF8 && addr <= 0xFF9 {cart.bank = addr - 0xFF8}
	case .F6: if addr >= 0xFF6 && addr <= 0xFF9 {cart.bank = addr - 0xFF6}
	case .F4: if addr >= 0xFF4 && addr <= 0xFFB {cart.bank = addr - 0xFF4}
	case .FA: if addr >= 0xFF8 && addr <= 0xFFA {cart.bank = addr - 0xFF8}
	case .E0: if addr >= 0xFE0 && addr <= 0xFF7 {cart.slice[(addr - 0xFE0) / 8] = addr & 7}
	case .E7:
		if addr >= 0xFE0 && addr <= 0xFE7 {cart.bank = addr & 7}
		if addr >= 0xFE8 && addr <= 0xFEB {cart.ram_bank = addr & 3}
	}
}

@(private)
cart_read :: proc(cart: ^Cart, address: u16, floating: u8) -> u8 {
	addr := int(address)
	hotspot(cart, addr)
	switch cart.mapper {
	case .Auto:
		return floating
	case .Plain:
		return cart.rom[addr % cart.size]
	case .CV:
		if addr < 0x400 {return cart.ram[addr]}
		if addr < 0x800 {return floating}
		return cart.rom[addr % cart.size]
	case .F8, .F6, .F4:
		if cart.superchip && addr < 0x100 {return cart.ram[addr & 0x7F] if addr >= 0x80 else floating}
	case .FA:
		if addr < 0x200 {return cart.ram[addr & 0xFF] if addr >= 0x100 else floating}
	case .FE:
		// one 4K bank at a time
	case .E0:
		slice := addr >> 10
		return cart.rom[(cart.slice[slice] if slice < 3 else 7) << 10 | addr & 0x3FF]
	case .E7:
		switch {
		case addr < 0x800:
			if cart.bank != 7 {return cart.rom[cart.bank << 11 | addr]}
			return cart.ram[addr & 0x3FF] if addr >= 0x400 else floating
		case addr < 0xA00:
			return cart.ram[0x400 | cart.ram_bank << 8 | addr & 0xFF] if addr >= 0x900 else floating
		}
		return cart.rom[7 << 11 | addr & 0x7FF]
	case .TV:
		if addr >= 0x800 {return cart.rom[cart.size - 2048 + addr & 0x7FF]}
		return cart.rom[cart.bank << 11 | addr]
	}
	return cart.rom[cart.bank << 12 | addr]
}

@(private)
cart_write :: proc(cart: ^Cart, address: u16, v: u8) {
	addr := int(address)
	hotspot(cart, addr)
	#partial switch cart.mapper {
	case .CV:
		if addr >= 0x400 && addr < 0x800 {cart.ram[addr & 0x3FF] = v}
	case .F8, .F6, .F4:
		if cart.superchip && addr < 0x80 {cart.ram[addr] = v}
	case .FA:
		if addr < 0x100 {cart.ram[addr] = v}
	case .E7:
		if addr < 0x400 && cart.bank == 7 {cart.ram[addr] = v}
		if addr >= 0x800 && addr < 0x900 {cart.ram[0x400 | cart.ram_bank << 8 | addr & 0xFF] = v}
	}
}

// The cartridge port carries the whole bus, so some boards watch accesses that are not theirs.
@(private)
cart_snoop :: proc(cart: ^Cart, addr: u16, v: u8, write: bool) {
	#partial switch cart.mapper {
	case .TV:
		if write && addr <= 0x3F {cart.bank = int(v) % (cart.size / 2048)}
	case .FE:
		// After $01FE, a JSR or RTS puts the target's high byte on the bus: $Fxxx is bank 0, $Dxxx bank 1.
		if cart.watch {cart.bank = 0 if v & 0x20 != 0 else 1}
		cart.watch = addr == 0x1FE
	}
}
