# VCS Emulator

**Use it:** https://playdeezgames.github.io/vcs-emulator/

Working title. An Atari 2600 emulator that runs in a web page. Odin, `js_wasm32`, 2D canvas, Web Audio.

Open or drop a `.a26` or `.bin` file. It stays in the page: nothing is uploaded or saved. No commercial games are included; the page starts with a small demo cartridge written for this project (`demo/demo.asm`).

- **CPU:** every documented 6507 instruction and the undocumented ones, with timing taken from each bus access. Decimal mode as on the NMOS chip.
- **TIA:** drawn one colour clock at a time, with the position counters, HMOVE and its comb, late writes, collisions, paddles and both sound channels.
- **Cartridges:** 2K and 4K, CommaVid, Atari F8, F6 and F4 (with or without the extra RAM), CBS, Activision FE, Parker Brothers E0, M Network E7, Tigervision 3F. The type is guessed and can be named by hand.
- **Saving:** this page keeps nothing. A page made for one cartridge can: set `SAVE` in `web/index.html` and call `restore()` after `insert()`, and the machine is kept in `localStorage` and comes back paused after a reload. The six game cartridges' `tools/page.py` do this.
- **Not supported:** Pitfall II's DPC chip, modern ARM cartridges, keypad controllers, SECAM. Only the first paddle can be turned.
- **Approximate:** the colours are computed from the signal rather than measured from a TV. A few unstable undocumented instructions use the commonest result.

```bash
tools/test.sh             # native tests, wasm type check
tools/build.sh [--size]   # build/web
tools/pages.sh            # shipping build to docs/; never commits or pushes
odin build src/runrom -collection:vcs=. -out:build/runrom.bin -o:speed
build/runrom.bin game.a26 [frames] [picture.ppm]   # run a cartridge without a browser
```

Built by Claude, an AI agent (Claude Code), at TheGrumpyGameDev's direction. Not made or endorsed by Atari.
