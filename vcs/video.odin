// Turns a frame of colour register values into RGBA.
package vcs

import "core:math"

Region :: enum u8 {NTSC, PAL}

// The part of the frame a TV shows.
VIEW_TOP := [Region]int{.NTSC = 27, .PAL = 32}
VIEW_HEIGHT := [Region]int{.NTSC = 216, .PAL = 260}
VIEW_MAX :: 260
LINES_PER_SECOND := [Region]f64{.NTSC = 3579545.0 / 228, .PAL = 3546894.0 / 228}

palette: [Region][128]u32

guess_region :: proc(c: ^Console) -> Region {
	return .PAL if c.frame_lines > 287 else .NTSC
}

// The TIA makes colour the way a TV reads it, as a phase against the colour burst, so the palettes are computed:
// each hue is an angle in the U, V plane.
palette_init :: proc() {
	for region in Region {
		for i in 0 ..< 128 {
			hue, luma := i >> 3, f64(i & 7)
			degrees := 180 - f64(hue - 1) * 26.2
			grey := hue == 0
			if region == .PAL {
				// PAL alternates sides: even hues run from gold to violet, odd ones from yellow-green to blue.
				grey = hue < 2 || hue > 13
				degrees = 167 - f64(hue - 2) * 14 if hue & 1 == 0 else 205 + f64(hue - 3) * 13.2
			}
			y := 0.02 + luma * 0.13
			u, v: f64
			if !grey {
				y = 0.16 + luma * 0.105
				u = 0.2 * math.cos(math.to_radians(degrees))
				v = 0.2 * math.sin(math.to_radians(degrees))
			}
			if i & 7 == 0 && grey {y = 0}
			r, g, b := y + 1.140 * v, y - 0.395 * u - 0.581 * v, y + 2.032 * u
			byte_of :: proc(x: f64) -> u32 {return u32(clamp(x, 0, 1) * 255 + 0.5)}
			palette[region][i] = byte_of(r) | byte_of(g) << 8 | byte_of(b) << 16 | 0xFF000000
		}
	}
}

// Writes the visible part of the last frame to `pixels` (R, G, B, A bytes) and returns its height. With `blend`,
// averages with what is already there, which steadies sprites that flicker on alternate frames.
render :: proc(c: ^Console, pixels: []u32, region: Region, blend := false) -> int {
	height := VIEW_HEIGHT[region]
	top := VIEW_TOP[region]
	for row in 0 ..< height {
		source := &c.frame[top + row]
		for x in 0 ..< WIDTH {
			color := palette[region][source[x] >> 1]
			out := &pixels[row * WIDTH + x]
			if blend {
				color = (color & 0xFEFEFEFE) >> 1 + (out^ & 0xFEFEFEFE) >> 1 | 0xFF000000
			}
			out^ = color
		}
	}
	return height
}
