# Elite81 — Elite-like game for the ZX81 (16K, WRX hi-res)

Design and plan: `docs/ARCHITECTURE.md`, `docs/PLAN.md` (status table there).
Reference prototype (do not edit): `Resources/TestRenderer`.

## Build
    tools/setup.sh          # once: builds sjasmplus (USE_LUA=0) if not on PATH, pip installs z80 + pillow
    tools/build.sh          # -> build/elite81.p, prints module sizes, fails on budget overrun
    tools/build.sh -DINVERT=0   # black-on-white build

## Run
Load `build/elite81.p` in an emulator set to **16K RAM with WRX hi-res enabled**
(real hardware: WRX-capable RAM such as ZXpand/ZXpand+). It autoruns.

Current program is the F2 test card: view frame, a 32-spoke star, lines
clipped to the 128-line view, a span-filled disc, a dotted row, text in the
dashboard area, and one spoke spinning (drawn and erased with EOR).

## Headless tests
    python3 tools/run.py TESTCARD --png build/testcard.png
    python3 tools/run.py KEYSCAN --keys 7F=01 --dump KEYS:8
    python3 tools/test_maths.py     # F3 maths vs Python, prints T-state table
    python3 tools/test_gfx.py --png build/gfxcard.png   # F2 graphics (add --rom zx81.rom for real glyphs)
