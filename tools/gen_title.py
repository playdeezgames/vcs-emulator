#!/usr/bin/env python3
"""Prints the demo's title as playfield bytes, bottom row first: tools/gen_title.py > demo/title.inc"""
GLYPHS = {
    "S": ".### #... .##. ...# ###.", "P": "###. #..# ###. #... #...", "L": "#... #... #... #... ####",
    "O": ".##. #..# #..# #..# .##.", "R": "###. #..# ###. #.#. #..#", "!": "# # # . #",
}
rows = [" ".join(GLYPHS[c].split()[r] for c in "SPLORR!!").replace(" ", ".") for r in range(5)]
rows = [("..." + r).ljust(40, ".") for r in rows]
assert all(len(r) == 40 for r in rows), [len(r) for r in rows]
tables = {n: [] for n in ("PF0L", "PF1L", "PF2L", "PF0R", "PF1R", "PF2R")}
for row in ["." * 40] + rows[::-1] + ["." * 40]:
    for half, side in ((row[:20], "L"), (row[20:], "R")):
        bit = lambda i: half[i] == "#"
        tables["PF0" + side].append(sum(bit(i) << (4 + i) for i in range(4)))
        tables["PF1" + side].append(sum(bit(4 + i) << (7 - i) for i in range(8)))
        tables["PF2" + side].append(sum(bit(12 + i) << i for i in range(8)))
for name, data in tables.items():
    print(f"{name}: .byte " + ", ".join(f"${b:02X}" for b in data))
