# CLAUDE.md

VCS Emulator (working title), an Atari 2600 emulator. Read `README.md` for what it does and the commands.

- `vcs/` is the machine, with no browser code: `cpu.odin`, `tia.odin` (picture, collisions, triggers), `audio.odin`, `riot.odin`, `cart.odin` (bank switching), `video.odin` (palettes, the visible window), `console.odin` (the bus). Every CPU bus access advances the TIA three clocks and the RIOT one; timing comes from that, so never skip a dummy read. `Console` holds no pointers, so a copy is a save state; `State` is the small part of it that the game pages keep in `localStorage`. Raise `STATE_VERSION` when any field in `State` changes, or saved games load as garbage.
- `src/web/main.odin` exports the machine to `web/index.html`, which owns the clock, canvas, keys and sound. The `Mapper`, `Joy` and `Switch` orders are read by position in the page: keep both in step.
- `src/runrom` runs a cartridge natively. `tools/asm.py` is the assembler for `demo/demo.asm`.

## Rules (from the vault, `/home/yermom/git/bok-of-splorr/splorr`, `Home.md` first; note `Games/VCS Emulator.md`)

- Never commit a commercial ROM. `.gitignore` blocks `*.a26` and `*.bin`.
- Do not copy code from Stella or other GPL emulators; this one is written from how the hardware behaves.
- Never `git push`, publish or ship unless the author says so.
- Page copy calls this a "Toy", not a game.
