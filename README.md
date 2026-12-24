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
                            #    at $C000); build/intro.p (X5 title program, -DBUILD_INTRO);
                            #    build/demo.p (M1 demo).  F12: card.p and
                            #    galaxy.p no longer fit beside the game (not built)
    tools/mkblue.py         # regenerate src/blueprints.asm (ship blueprints)
    tools/mktext.py         # regenerate src/text.asm (text tokens, name pairs, 4x5 font glyphs)
    tools/build.sh -DINVERT=0   # black-on-white build

## Run
Load `build/elite81.p` in an emulator set to **32K RAM with WRX hi-res enabled**
(real hardware: WRX-capable 32K RAM such as ZXpand+). It autoruns.

`build/elite81.p` starts docked at Lave (F12), on the status screen.
**Keys (P2e): the digits are Elite's red function keys**, docked and in
flight; any digit leaves any screen for its own, letters act only inside a
screen (not listed: the bottom row lists the digits); every screen is
full-screen.
Docked: 0 launch (tunnel, then flight with the station behind and the planet
ahead), 1 / 2 / 7 / 9 market (Q / A select, P buy, O sell), 3 equip ship (F15:
Q / A select, P buy: fuel fills up at 0.2 Cr per 0.1 LY, large cargo bay 35 t,
beam laser x2 damage, extra energy unit, docking computer; Elite's
prices and tech levels), 4 / 5 short-range chart (O / P choose the target),
6 data on the target, 8 status (system, fuel, cash, legal status, rating,
kills, cargo, equipment), S save (F13: ZXpand or tape; a loaded save, and GAME OVER,
start with the saved commander).  In flight: 0 back to the front view, 4 / 5
chart, 6 data, 7 / 9 market (prices only: no cursor, no trading), 8 status (flight
pauses on a screen; 1-3 do nothing); H hyperspace to the chart's target
if it is in range, from flight or from any screen (fuel falls by the
distance; 7.0 LY at the start).  The chart keeps its cursor (and so the
target) between visits until you jump.
To dock, fly round to the planet side of the station, roll with its spin
until the slot is level (within ~20 degrees), line up on the slot itself and
come in below 40% speed (SP bar).  Anything else is a bump (damage, pushed
back) below speed 5 and a crash above it.  The tolerances are the DOCKING
constants in src/dock.asm.  F15b: with the docking computer (shop, tech level
8+), C anywhere in the safe zone docks at once.  GAME OVER restarts docked at Lave with a new
commander (or the saved one).  In flight: O/P roll, Q/A dive/climb, SPACE/Z
faster/slower, M fire (keys read every frame; ZXpand+ joystick too;
roll/pitch rates and ramps: the HANDLING constants in `src/flight.asm`;
F8c/F8d: a tap of Q/A pitches gently, holding it past ~8 frames speeds the
pitch up to 3x for looping round); up to two ships (Cobra traders and pirates,
Sidewinders, Vipers) attack or trade, a new one about every 5 s after a kill;
pirates turn about as fast as you pitch and break off after a close pass, then
come back; F8d: a Sidewinder takes 5 pulse hits, a Viper 7, a Cobra 10
(beam laser about half; the balance constants `B_*` in `src/combat.asm` and
`src/flight.asm`); stardust streams past.  P2a: an enemy that fires at you shows its
beam for one update; a kill pays its bounty (pirates; traders nothing) and
counts towards the rating (Harmless .. Elite); a jump keeps your energy and
shields.  After a jump the new system starts with its planet ahead and the
station 34,768 units out (outside the safe zone).  The bottom 32 lines are
the F6 dashboard, laid out as Elite (P2b): left FS (shield) and FU (fuel)
bars (P2e: one shield, AS gone; S1: CT/LT labels gone), and below them
F8d's YELLOW ALERT (a hostile ship about) or RED ALERT (hit in the last 3 s);
centre the scanner
with a blip per ship and the compass (pointing at the planet); right SP bar,
RL/DC markers and the four energy banks (EN).
`build/intro.p` is the X5 title program, loaded **before** the game: a ringed
planet, a Cobra spinning beside it, ELITE81 and PRESS ANY KEY; any key (once
all keys are up) loads the game by the name **ELITE81**.  Tape: `intro.p`
then `elite81.p` on the tape in that order, the game saved under the name
ELITE81; `LOAD ""` (or `LOAD "INTRO"`) starts the intro, which then loads
the game from the tape (the screen is blank while a tape loads: ZX81 LOAD
runs in FAST mode).  ZXpand / Next: both files on the card as INTRO.P and
ELITE81.P; `LOAD "INTRO"`.  BREAK while the tape is searched goes back to
the title.  (A saved commander is JAMESON.P: load that one directly.)
`build/intro_b.p` is layout B of the same program (`-DINTRO_B`), after a
drawing by the user's friend (`docs/ref/intro_b.jpg`): the ship spinning at
the top, PRESS ANY KEY, the title ELITE '81 (a bitmap from the drawing,
`tools/mkintro.py` -> `src/introb.asm`) on a wide planet, credits below.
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
    python3 tools/test_combat.py --png build/combat.png # F8 combat, P2a beam, kills, rating (~3 min)
    python3 tools/test_galaxy.py --png build/galaxy.png  # F9 galaxy 1 vs Elite, chart, data screens, 4x5 font (-n 256: all; --scom scom32.asm: glyphs vs X3)
    python3 tools/test_market.py --png build/market.png  # F10 market vs Elite's formula, trading rules, screen
    python3 tools/test_hyper.py --png build/hyper.png    # F11 chart target, range, fuel, jump, arrival, flight picture after the chart
    python3 tools/test_dock.py --png build/dock.png      # F12 docking checks, docked menu (market, chart, data, fuel), launch
    python3 tools/test_screens.py --png build/screens.png  # P2c/P2e: the key map and every screen, docked and in flight; flight picture after them
    python3 tools/test_intro.py     # X5 title program (build/intro.p): picture, rings hidden behind the planet,
                                    # ship over the background, key -> LOAD (writes build/intro.png, intro_spin.png);
                                    # layout B: --p build/intro_b.p --sym build/intro_b.sym --png build/intro_b.png
    python3 tools/prof.py --table   # P1 whole-update profile: T, frames, updates/s per scenario
    python3 tools/f4e_bands.py      # F4e: DRAWSHIP T by projected radius band and type
    python3 tools/f4e_compare.py --png build/f4e_tiers.png  # F4e: tiers vs full pipeline (pixels, crops)
    python3 tools/prof.py --radii   # F4e: drawn ships by projected radius; --ocache: orientation-cache hit rate
    python3 tools/prof.py dogturn --sites   # by phase, call site, label, routine; --cats: categories
