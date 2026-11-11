# Elite81 — Elite-like game for the ZX81 (32K, WRX hi-res)

Design and plan: `docs/ARCHITECTURE.md`, `docs/PLAN.md` (status table there).
Reference prototype (do not edit): `Resources/TestRenderer`.

## Build
    # Linux (x86_64 or aarch64): nothing to install - tools/vendor has a static
    # sjasmplus and the z80 Python package; build.sh and the tests use them.
    tools/setup.sh          # other platforms only (e.g. macOS): builds sjasmplus, pip installs z80
    tools/build.sh          # -> build/elite81.p (the game), prints module sizes, fails on
                            #    budget overrun; build/test.p + test_ext.bin (what the
                            #    tests load: the same game, plus the test card and demo
                            #    at $C000); build/card.p (F2 test card), build/demo.p
                            #    (M1 demo), build/galaxy.p (F9/F10 viewer)
    tools/mkblue.py         # regenerate src/blueprints.asm (ship blueprints)
    tools/mktext.py         # regenerate src/text.asm (F9 text tokens and name pairs)
    tools/build.sh -DINVERT=0   # black-on-white build

## Run
Load `build/elite81.p` in an emulator set to **32K RAM with WRX hi-res enabled**
(real hardware: WRX-capable 32K RAM such as ZXpand+). It autoruns.

`build/elite81.p` is M2 flight: O/P roll, Q/A dive/climb, SPACE/Z faster/
slower, M fire (keys read every frame; ZXpand+ joystick too; roll/pitch
rates and ramps: the HANDLING constants in `src/flight.asm`); up to three
ships (Cobra traders and pirates, Sidewinders, Vipers) attack or trade,
stardust streams past; GAME OVER restarts.  F11: C opens the short-range
chart (flight pauses): O / P pick a star, row 0 shows "NAME d.d/f.f"
(distance / fuel in light years), SPACE jumps there if it is in range (fuel
falls by the distance; 7.0 LY at the start, no refuelling until F12), Q or
A goes back to flight.  After a jump the new system starts with its planet
ahead and the station 34,768 units out (outside the safe zone).  The bottom 32 lines are the F6
dashboard: SH/EN/SP bars, scanner with a blip per ship, RL/DC markers,
compass (pointing at slot 0's ship until F7 adds the planet).
`build/demo.p` is the M1 demo: a Cobra Mk III spins and drifts between
z = 146 and 654, double buffered (screens at $8000/$9200).
`build/galaxy.p` is the F9 viewer: short-range chart or data screen of the
current system (starts at Lave); P / O next / previous system (hold to
repeat), Q chart, A data, M market (F10: Q / A cursor, P buy, O sell, held
keys repeat, SPACE back; 100.0 Cr and an empty 20 t hold at the start).
`build/card.p` is the F2 test card, now at $8000: view frame, a 32-spoke
star, clipped lines, a span-filled disc, a dotted row, text, one spoke
spinning (EOR).

## Headless tests
Every tool loads `build/test.p` and, through `tools/z81.py` (the shared loader),
`build/test_ext.bin` at $C000: test-only code (test card, KEYSCAN, demo) lives
there, so it takes no room from the game (harness only; T1).
    python3 tools/run.py TESTCARD --png build/testcard.png
    python3 tools/run.py KEYSCAN --keys 7F=01 --dump KEYS:8
    python3 tools/test_maths.py     # F3 maths vs Python, prints T-state table
    python3 tools/test_gfx.py --png build/gfxcard.png   # F2 graphics (add --rom zx81.rom for real glyphs)
    python3 tools/test_ship.py --png build/ship_seq.png # F4 ship pipeline vs Python (~10 min; -n 200 is quicker)
    python3 tools/test_flight.py --png build/flight.png # F5 flight model, dust, schedule (~1 min)
    python3 tools/test_dash.py --png build/dash.png     # F6 dashboard and scanner (~1 min)
    python3 tools/test_combat.py --png build/combat.png # F8 combat (~2 min)
    python3 tools/test_galaxy.py --png build/galaxy.png  # F9/F9b galaxy 1 vs Elite, chart, data screens, fonts (-n 256: all; --scom scom32.asm: glyphs vs X3)
    python3 tools/test_market.py --png build/market.png  # F10 market vs Elite's formula, trading rules, screen
    # F10c: 4x5-font market build: assemble with -DBUILD_TEST -DSMALLMKT, copy build/test.p and
    #   build/test_ext.bin to test_small.p / test_small_ext.bin, then: test_market.py --p build/test_small.p --sym <its .sym>
    python3 tools/test_hyper.py --png build/hyper.png    # F11 chart target, range, fuel, jump, arrival, flight picture after the chart
    python3 tools/prof.py --table   # P1 whole-update profile: T, frames, updates/s per scenario
    python3 tools/f4e_bands.py      # F4e: DRAWSHIP T by projected radius band and type
    python3 tools/f4e_compare.py --png build/f4e_tiers.png  # F4e: tiers vs full pipeline (pixels, crops)
    python3 tools/prof.py --radii   # F4e: drawn ships by projected radius; --ocache: orientation-cache hit rate
    python3 tools/prof.py dogturn --sites   # by phase, call site, label, routine; --cats: categories
