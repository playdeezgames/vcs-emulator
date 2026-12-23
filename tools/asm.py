#!/usr/bin/env python3
"""A small 6502 assembler, enough for the demo cartridge: asm.py in.asm out.a26

Lines are `label:`, `NAME = expr`, `.org expr`, `.byte a, b`, `.word a, b`, or an instruction. Expressions are
Python's, with $hex and %binary, `<` and `>` in front for the low and high byte, and `*` alone for here.
"""
import re, sys

IMPLIED = {m: c for c, m in {
    0x00: "brk", 0x08: "php", 0x18: "clc", 0x28: "plp", 0x38: "sec", 0x40: "rti", 0x48: "pha", 0x58: "cli", 0x60: "rts",
    0x68: "pla", 0x78: "sei", 0x88: "dey", 0x8A: "txa", 0x98: "tya", 0x9A: "txs", 0xA8: "tay", 0xAA: "tax", 0xB8: "clv",
    0xBA: "tsx", 0xC8: "iny", 0xCA: "dex", 0xD8: "cld", 0xE8: "inx", 0xEA: "nop", 0xF8: "sed",
    0x0A: "asl", 0x2A: "rol", 0x4A: "lsr", 0x6A: "ror"}.items()}
BRANCH = {"bpl": 0x10, "bmi": 0x30, "bvc": 0x50, "bvs": 0x70, "bcc": 0x90, "bcs": 0xB0, "bne": 0xD0, "beq": 0xF0}
MODES = {}
for m, base in {"ora": 0x01, "and": 0x21, "eor": 0x41, "adc": 0x61, "sta": 0x81, "lda": 0xA1, "cmp": 0xC1, "sbc": 0xE1}.items():
    MODES[m] = {"izx": base, "zp": base + 4, "imm": base + 8, "abs": base + 12, "izy": base + 16, "zpx": base + 20,
                "aby": base + 24, "abx": base + 28}
del MODES["sta"]["imm"]
for m, base in {"asl": 0x06, "rol": 0x26, "lsr": 0x46, "ror": 0x66, "dec": 0xC6, "inc": 0xE6}.items():
    MODES[m] = {"zp": base, "abs": base + 8, "zpx": base + 16, "abx": base + 24}
MODES |= {
    "bit": {"zp": 0x24, "abs": 0x2C}, "jmp": {"abs": 0x4C, "ind": 0x6C}, "jsr": {"abs": 0x20},
    "stx": {"zp": 0x86, "zpy": 0x96, "abs": 0x8E}, "sty": {"zp": 0x84, "zpx": 0x94, "abs": 0x8C},
    "ldx": {"imm": 0xA2, "zp": 0xA6, "zpy": 0xB6, "abs": 0xAE, "aby": 0xBE},
    "ldy": {"imm": 0xA0, "zp": 0xA4, "zpx": 0xB4, "abs": 0xAC, "abx": 0xBC},
    "cpx": {"imm": 0xE0, "zp": 0xE4, "abs": 0xEC}, "cpy": {"imm": 0xC0, "zp": 0xC4, "abs": 0xCC}}
SHAPES = [("imm", r"#(.+)"), ("izx", r"\((.+),\s*x\)"), ("izy", r"\((.+)\),\s*y"), ("ind", r"\((.+)\)"),
          ("x", r"(.+),\s*x"), ("y", r"(.+),\s*y"), ("", r"(.+)")]


class Assembler:
    def __init__(self, text):
        self.lines, self.names, self.final = text.splitlines(), {}, False

    def value(self, text):
        text = text.strip()
        if text[0] in "<>":
            v = self.value(text[1:])
            return v & 255 if text[0] == "<" else v >> 8 & 255
        if text == "*":
            return self.pc
        text = re.sub(r"\$([0-9a-fA-F]+)", r"0x\1", text)
        text = re.sub(r"%([01]+)", r"0b\1", text)
        try:
            return eval(text, {"__builtins__": {}}, self.names)
        except NameError:
            if self.final:
                raise
            return 0xFFFF  # not known yet: assume a long address

    def instruction(self, name, arg):
        if not arg or arg.lower() == "a":
            return [IMPLIED[name]]
        if name in BRANCH:
            offset = self.value(arg) - self.pc - 2
            if self.final and not -128 <= offset <= 127:
                raise ValueError("branch too far")
            return [BRANCH[name], offset & 255]
        for shape, pattern in SHAPES:
            if match := re.fullmatch(pattern, arg, re.I):
                break
        v, modes = self.value(match[1]), MODES[name]
        if shape in ("", "x", "y"):
            short, long = ("zp" + shape), ("ab" + (shape or "s"))
            shape = short if 0 <= v < 256 and short in modes or long not in modes else long
        code = modes[shape]
        if shape in ("abs", "abx", "aby", "ind"):
            return [code, v & 255, v >> 8 & 255]
        if self.final and not -128 <= v < 256:
            raise ValueError(f"{v} does not fit in a byte")
        return [code, v & 255]

    def once(self):
        self.pc, out = 0, {}
        for number, line in enumerate(self.lines, 1):
            line = line.split(";")[0].strip()
            try:
                if match := re.match(r"(\w+):\s*", line):
                    self.names[match[1]] = self.pc
                    line = line[match.end():]
                if not line:
                    continue
                if match := re.fullmatch(r"(\w+)\s*=\s*(.+)", line):
                    self.names[match[1]] = self.value(match[2])
                    continue
                name, _, arg = line.partition(" ")
                name, arg = name.lower(), arg.strip()
                if name == ".org":
                    self.pc = self.value(arg)
                    continue
                if name == ".byte":
                    code = [self.value(v) & 255 for v in arg.split(",")]
                elif name == ".word":
                    code = [b for v in arg.split(",") for b in self.value(v).to_bytes(4, "little")[:2]]
                else:
                    code = self.instruction(name, arg)
                for b in code:
                    if self.pc in out:
                        raise ValueError(f"${self.pc:04X} written twice")
                    out[self.pc] = b
                    self.pc += 1
            except Exception as e:
                sys.exit(f"line {number}: {line}\n  {type(e).__name__}: {e}")
        return out

    def run(self):
        before = None
        while before != self.names:
            before = dict(self.names)
            self.once()
        self.final = True
        return self.once()


if __name__ == "__main__":
    image = Assembler(open(sys.argv[1]).read()).run()
    start = min(image) & ~0xFFF
    open(sys.argv[2], "wb").write(bytes(image.get(start + i, 0xFF) for i in range(4096)))
