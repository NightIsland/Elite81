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

Current program is the F1 test card: a white frame round the 256x144 window,
an X on the right, LINES 144, FREE T (spare CPU per frame) and key bars that
fill when keys are pressed.

## Headless tests
    python3 tools/run.py TESTCARD --png build/testcard.png
    python3 tools/run.py KEYSCAN --keys 7F=01 --dump KEYS:8
    python3 tools/test_maths.py     # F3 maths vs Python, prints T-state table
