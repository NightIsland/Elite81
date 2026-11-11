# ZX81 Elite — Development Plan & Status

Owner: architect thread. Feature threads update **only** their own row in the Status table and their result notes.
Read `docs/ARCHITECTURE.md` first. Last revised: 2026-11-06 (v3.1 — F0/F1 passed).

## Roles

- **Architect thread** (the original planning chat): owns `docs/ARCHITECTURE.md`, the Status table layout, budgets, the memory map and all design decisions; co-ordinates feature threads and reviews their reports. Brings only non-obvious choices to the user.
- **Feature threads**: build one feature to its spec, update only their own Status row and Results notes, commit their own work. Anything that changes an interface, the memory map, a budget or another module goes to the architect first.
- **User / team**: runs team checks (emulator, later hardware), relays reports between threads, makes the choices the architect escalates.

## Parallel threads in one folder

**The shared folder always stays on `main`** (7 Nov: a `git checkout f8` there silently put other threads' commits on `f8`). Never `git checkout`/`switch` in `~/Desktop/Projects/Elite81`. If your work must go on a branch (e.g. over budget), use a worktree inside the folder: `git worktree add .worktrees/<name> -b <name>`, build and test there, and say so in your report; `.worktrees/` is ignored.


Two feature threads may work at the same time only on disjoint modules. Shared files (`src/main.asm` include list, `src/config.asm`, `src/test.asm`, `tools/sizes.py`, `README.md`, this file) take small additive edits only. Commit **only your own hunks**, and check that the committed tree builds and passes on its own (e.g. `git stash -u --keep-index`, build + tests, `git stash pop`), as F3 did. Never commit, revert or "fix" another thread's uncommitted work: report it to the architect.

## How a feature thread works

1. Start a new chat in the "ZX81 Elite" Project, linked to the Mac, with: **"Feature Fn — <name>. Read docs/ARCHITECTURE.md and docs/PLAN.md in ~/Desktop/Projects/Elite81 and build it."**
2. Work in `~/Desktop/Projects/Elite81`. **Do not build or install the toolchain**: `tools/vendor/` holds a static sjasmplus for Linux x86_64 and aarch64 and the `z80` Python package for x86_64/Python 3.13 (cloud workspace) and aarch64/Python 3.10 (the Mac's Linux VM); `tools/build.sh` and every `tools/*.py` use them automatically (Pillow is already installed in both). Only on another platform or Python version run `tools/setup.sh`, and ask the architect to add a prebuilt copy. Git needs file deletion allowed in that folder (for its lock files): ask the user for it once at the start.
3. Build only what the spec says. Stay inside the byte budget; if you can't, stop and report rather than squeeze other modules.
4. Meet every acceptance check. Headless tests run in the harness; anything needing a real display is a **team check** (EightyOne with WRX on, or the ZX81 + ZXpand+).
5. Update your Status row (state, bytes used, notes) and finish with a short report: what was built, sizes, measured speeds, open issues.
6. Design questions come back to the architect thread, not into code.

## Status

| ID | Feature | Depends on | Code budget | State | Bytes used | Notes |
|---|---|---|---|---|---|---|
| F0 | Toolchain, .P skeleton, harness, size check | — | 40 | done (6 Nov) | 3 | autoruns in emulator ✓ |
| F1 | WRX display + keyboard | F0 | 150 | done (6 Nov) | 138 | test card correct in emulator ✓; FREE T = 22,909 |
| F2 | Pixels, EOR lines, clipping, text | F1 | 650 | done (6 Nov) | 649 | all harness tests pass; draws via `DRAWBUF`; 100-px line 7.1–10.6K T; clip within 0.5 px |
| F2b | Ink/paper/EOR modes, CLRBOX, faster lines | F2 | +250 (F2 total 900) | done (6 Nov) | 871 (F2 total) | all tests pass, 3 modes × 2 builds; horizontal line 1.7× faster, 45° 1.2× slower; CLRBOX 64×48 = 6,796 T |
| F3 | Maths core | F0 | 650 (+512 static, 512 runtime) | done (6 Nov) | 304 (+256 static, 512 runtime) | all harness tests pass; `MULS` now full-range |
| F4 | 3D ship pipeline (one ship) | F2, F3 | 1,400 | done (7 Nov): emulator check passed (`card.p` at $8000, `elite81.p` Cobra double-buffered) | 1,368 (+308 static blueprints) | all harness tests pass, both builds; Cobra update ≈ 165K T (7.2 frames), vertices ≈ 70% of it; **emulator check of `card.p` and `elite81.p` at $8000 needed** |
| F4b | Ship drawing speed | F4 | +400 (F4 total 1,800) | done (7 Nov), accepted; targets revised (ARCH §6a); team check pending | 1,708 (F4 total; +2 blueprint) | all tests pass, both builds; demo 175K → 130K T, far 136K → 74K, near 159K → 139K; floor analysis and options in Results |
| F4c | Projection cache per slot | F4b | +100 (F4 total 1,900) | done (7 Nov), accepted; team check pending | 1,832 (F4 total) | all tests pass, both builds; cache 101 bytes (≤ 24 lines), redraw bit-identical; DRAWCACHE ≈ 6K T far, 12K mid, 24K near |
| X1 | Experiment: line algorithms | F2b, F4 | none (not in the game build) | done (7 Nov) | — (`exp/` only) | A stays fastest on ship lines (B 0.76×, C 0.95×, D 0.81× per pose); A's time is per-line setup (25%) and x-major y-steps (20%): F14 should target those |
| X2 | Experiment: vertex pipeline | F4c | none (not in the game build) | done (7 Nov) | — (`exp/x2/` only) | baseline is ≈ 4.3K T/vertex (projection 2.4K), not 3.1K; **D10 log projection: −0.8K/vertex, −7 to −14K per ship, accuracy ≥ F4c** (+205 code, 1,280 tables); C mirror pairs −0.3K more, exact; B and E slower: rejected |
| F4d | Vertex & face speed (X2: log projection, mirror pairs, exact face reuse) | X2 | +860 (F4 total 2,760, raised 7 Nov) | done (7 Nov), accepted: −11% straight, −10% turning on the 2-ship update; emulator check passed (combined build with F6, F7) | 2,684 (F4 total) | all tests bit-exact, both builds, Cobra + Coriolis; accuracy = X2 D10 (1.74 / 0.93 px); 2-ship update 182K → 162K straight, 227K → 205K turning |
| F5 | Universe & flight model, stardust | F4 | 1,930 (raised 7 Nov; F8 + F7b hooks; P1 +280; F8b +140: per-frame input) | done (7 Nov): **M2 reached**; emulator: flies correctly, jerky (accepted while optimising) | 1,456 | all tests pass, both builds; 10,000 frames of hard turning: axes \|len−1\| ≤ 1.2%, \|dot\| ≤ 0.9%; re-projection every 1st/2nd/4th update by z via F4c; 2 ships at z 400–1,500: 182K T straight, 227K turning |
| F6 | Dashboard & scanner | F5 | 1,050 (raised 7 Nov) | done (7 Nov): emulator check passed | 1,003 (+6 in F5) | all tests pass, both builds; view 112 + dashboard 32; 3 ships moving 7.3K T, 3 still 6.2K (target 4K), none 3.5K; budget request and cuts in Results |
| F7 | Planet, sun, station, safe zone | F5 | 1,150 (raised 7 Nov) | done (7 Nov), accepted and merged; emulator check passed | 1,139 (+13 in F5, +19 in F2) | all tests pass, both builds (view 112, with F4d and F6); Coriolis blueprint on `main` (`9d1fc4a`); compass → planet; **speed targets missed**: start view (planet r 88) ≈ 127K T, sun r 16 ≈ 43K, r 32 ≈ 87K; options in Results |
| F7b | Planet & sun speed: hold unchanged bodies, sun span heap, on-screen polygon path | F7 | +390 (F7 total 1,540, raised 7 Nov) | done (7 Nov), accepted: EOR dust and dropped span heap approved; merged; emulator check passed | 1,537 (F7 total; +5 in F5) | all tests pass, both builds; start view still **226K → 74K T**, flying straight 250K → 130K, rolling 238K → 156K; hold = repaint, frame for frame; details in Results |
| F8 | Combat | F6, F7 | 1,390 (+10 for the laser/planet damage fix at merge; P1 +80) | done (7 Nov), merged: **M3** — works end to end in the emulator (laser, hit, explosion, collision, shields); not yet *playable* (see F8b) | 1,296 (+21 in F5, +291 static blueprints) | all tests pass, both builds (`test_combat.py` new); Sidewinder + Viper (hull-generated); hit = every ship whose drawn box touches the crosshair; STEPF + CBUPD: 0 / 1 / 2 / 3 attackers 48K / 121K / 175K / 236K T (2-ship dogfight ≈ 6 updates/s, planet off); **M3** |
| F4e | Small-ship tier (cheap rendering when a ship is only a few pixels) | F4d, P1 | +450 (F4 total 3,210, raised 9 Nov: tiers + orientation cache) | done (9 Nov), accepted: tiers built; orientation cache dropped (0–3% hits in combat, architect agrees); tier boundaries to set by eye; emulator team check pending | 3,151 (F4 total; +467) | all suites pass, both builds; blob (< 3 px) 42–68K → 12K and re-projected every update; outline (3–8 px) −12 to −30%, still held; `far` 101K → 87K T (10.4 → 11.9 upd/s), combat ≈ unchanged; see Results |
| P1 | Performance pass (whole-frame profile, then best T per byte) | F8 | +367 (used; the other 233 moved to F8b) | done (8 Nov), accepted (9 Nov). With `NDUST` 8 (architect, 9 Nov): 2 attackers ≈ 7.1 upd/s, 3 attackers ≈ 5.0 (`test_combat`); emulator team check pending (crosshair steady, no tearing from `FLIPW`) | +367 (F5 +287, F8 +79, F7 +1); 233 left | all suites pass, both builds; 2-ship turning 215K → 184K T (5.1 → 6.2 upd/s), 3 attackers 276K → 239K (4.0 → 4.8), dogfight straight 5.9 → 7.1, start view flying 6.0 → 8.0; `tools/prof.py` |
| F8b | Handling & feel | P1 | +210 (raised 9 Nov to +350 for the 2D transform of held ships; 140 moved to F5 for items 1 and 3) | items (1) and (3) done, accepted and **play-tested (11 Nov): with pitch 8, playable**; item (2) released, not started | +116 net (FLIGHT +140, DISPLAY −23: `KEYSCAN`/`KEYS` moved to test.asm, COMBAT +1, DASH −2); 210 left for item 2 | all suites pass, both builds (new `KEYFR` model test in `test_flight`); roll capped at 0.59 rad/s, ramp 1 up / 8 down per frame; `KEYFR` ≈ 370 T per frame idle, 650 one axis, 770 both (+≈ 100 with the joystick in use); `prof` (with F4e) within ±2% of before: dog 7.54 → 7.47 upd/s, dogturn 6.61 → 6.49, att3turn 5.14 → 5.18, others unchanged |
| F9 | Galaxy generation & token text | F2 | 600 | built (11 Nov), **over budget**: code on branch `f9` (not merged: `sizes.py` would fail on `main`); team check pending (`build/f9_galaxy.p`) | 710 (+502 static text: new `TEXT` static budget 1,200) | all suites pass, both builds; galaxy 1 = Elite (Tibedied, Qube, Leleer … Lave 7th; Lave's data screen word for word); all 256 systems bit-exact against an independent model; DATA ≈ 0.44M T (≈ 19 frames), CHART ≈ 0.53M T (≈ 23 frames); **request F9 = 720**, or cuts in Results |
| F10 | Market & cargo | F9 | 400 | not started | | |
| F11 | Hyperspace & fuel | F8, F9 | 250 | not started | | |
| F12 | Docking, launch, docked menu | F8, F10, F11 | 500 | not started | | **M4** |
| F13 | Save/load commander (ZXpand+ file or tape) | F12 | 150 | optional | | |
| F14 | Performance & polish | M4 | headroom | not started | | |
| | **Total code** | | built 10,315 | | | measured 9 Nov: 3,448 free below $8000 + test card 821, against F8b item 2 (≤ 210) + F9–F13 (1,900) + text (≈ 1,200): ≈ 960 left for phase 2 |

Milestones: **M1** a Cobra spins (as the prototype does, but EOR single-buffer, 16-bit orientation, inside the 16K map) · **M2** fly among drifting ships · **M3** a playable dogfight · **M4** trade, jump, fight, dock.

## Results

### F0 (6 Nov)
- `tools/build.sh` → `build/elite81.p` (+ `.sym`, `.lst`), then `tools/sizes.py` checks module sizes against the table above (`--budget=F1=100` proves it fails).
- `tools/run.py LABEL [--png] [--dump KEYS:8] [--keys FE=01] [--rom zx81.rom]`: headless Z80 (pip `z80`), returns T-states. No ULA, so it runs routines, not the display; text needs `--rom`.
- `.P` layout: code from $4082, collapsed D_FILE; 10,904 bytes free between program and stack.

### F1 (6 Nov)
- `src/display.asm`: `HR`/`VSHOOK`/`HRLINE` (byte-identical to the prototype bar one pointer), `DISPON`, `KEYSCAN` (8 half-rows → `KEYS`, 1 = pressed; 473 T).
- `src/test.asm` test card: frame, X, line count, FREE T (user T-states per frame, measured live over 29 frames), key bars. **Team check:** stable picture, key bars respond, **passed 6 Nov** (Mac emulator, WRX on). FREE T = **22,909 T-states per frame** at 144 lines ≈ 35% of the 65,000 T frame ≈ 1.15 MHz effective (estimate was 39%). Budget the game loop on ~22,900 T per frame; a 25 fps game has ~45,800 T per update.

### F2 (6 Nov)
- `src/gfx.asm` (649 bytes incl. 17 table + 16 work bytes). Entry points and clobbers are in its header: `ADDR` (B,C → HL), `PLOT`, `LINE` (8-bit ends, both drawn), `CLIP` (16-bit `CX0,CY0,CX1,CY1` → B,C,D,E or Carry = not visible), `LINE16` (= CLIP + LINE), `HSPAN`, `CLRLINES`, `PCHAR`/`PSTR` (ROM font, EOR, +128 = inverse). **Everything is EOR**, so one code path serves both INVERT builds. IX, IY, AF' untouched.
- **`DRAWBUF`** (32K requirement): one byte, high byte of the buffer being drawn, initially `SCREEN>>8`. Every drawing routine goes through `ADDR`, and `DRAWBUF` is `ADDR`'s own `ADD A,n` operand (SMC), so a swap is `ld a,hi / ld (DRAWBUF),a` and costs no bytes or T-states. Harness redraws lines, a span, a box and the card through `DRAWBUF` into a second buffer (`SCREEN_B` once F4 defines it, else a page clear of `SCREEN`) and checks `SCREEN` is untouched; also run against a simulated post-F4 build (`SCREEN` $8000, `SCREEN_B` $9200). Buffers must be page-aligned. F2 does not touch `SCRPTR`/`SHOWBUF` (F1/F4).
- `LINE` is the prototype's Bresenham with XOR, the SMC step kept, end-swap so x0 ≤ x1 (same pixels whichever end comes first, as `gen.py`), loops reordered so the common case falls through.
- `CLIP`: Cohen–Sutherland; each crossing is computed from the **original** line (exact, rounded once) with its own 16×16 multiply and 32/16 divide (≈ 60 bytes; F3's routines were not yet there). Clipping one end against the already-clipped other end, or bisecting with integer midpoints, was measured at 3–16 px off on long or shallow lines, so neither is used. Inputs −16384..16383. A line grazing a corner within half a pixel draws that corner pixel. New constant `VIEWH` = 128 in `config.asm` (clip window y 0..VIEWH−1; F6 may change it).
- `tools/test_gfx.py` (≈ 30 s for -n 2000): LINE pixel-exact against the Bresenham model on all octants and 2,000 random lines, each redrawn reversed (screen must return to blank); PLOT, HSPAN, CLRLINES, PCHAR exact; CLIP on 7,000+ cases (random at 3 scales + corner grazers) against exact Liang–Barsky: worst distance between drawn and true visible segment **0.50 px**; LINE16 drawn twice = blank; CARD drawn twice = blank; every call checked for writes outside the screen. Both INVERT builds pass. `--png` writes the test card (`build/gfxcard.png`).
- No ROM in the repo, so the harness checks PCHAR against random "font" bytes and draws the PNG with a stand-in font; `--rom zx81.rom` uses real glyphs (the ROM is not committed: copyright).
- `src/test.asm`: INIT now shows the F2 card and spins one spoke (draw, wait a frame, redraw = erase) as an optional team check of EOR on the display. The F1 card stays callable (`run.py TESTCARD`); its PLOT/PSTR moved to gfx.asm.
- T-states (excluding CALL):

| Operation | T | Notes |
|---|---|---|
| LINE 100 px horizontal / vertical | 7,061 / 7,766 | 65 T/px x-major, 72 T/px y-major inner loop |
| LINE 100 px at 45° | 10,569 | 99 T/px: every pixel steps both ways |
| LINE 100 px dx 99 dy 41 / dx 41 dy 99 | 8,500 / 9,073 | |
| PLOT | 154 | |
| HSPAN 100 px | 727 | 38 T per middle byte |
| PCHAR | 684 | |
| CLIP | 481 min, ≈ 7,400 mean on off-screen lines | ≈ 4,000 T per crossing; trivial accept/reject ≈ 500 |
| CLRLINES, 128-line view | 86,218 | LDIR: ≈ 4 frames; for screen changes, not per frame |

- For the architect: (1) **Line speed vs the frame:** a 100-px line is 31–46% of the 22,909 T frame. A Cobra (~25 visible edges × ~30 px) costs ≈ 65K T to draw and the same to erase, ≈ 5–6 frames per update. F4/F14 should budget for this; a byte-accumulating or unrolled x-major loop could roughly halve shallow lines but costs bytes F2 does not have. (2) **EOR at shared vertices:** where an even number of lines meet, the vertex pixel cancels (visible as a 1-pixel gap at each wireframe corner). F4 can live with it, or skip the first pixel of each edge (a flag in LINE, a few bytes). (3) CLIP has its own multiply/divide; switching to F3's `MUL1616` + a 32/16 divide would save little because F3 has no 32/16 divide and the call conventions differ. (4) CLRLINES could be ≈ 2× faster with an unrolled store loop (+≈ 50 bytes) if any per-frame clearing appears.

### F2b (6 Nov)
- **Modes:** `GMODE` with `A = GM_INK / GM_PAPER / GM_EOR` (equates in `gfx.asm`, polarity resolved there) patches 10 opcode bytes; the mode stays until changed, default ink. Inner loops are unchanged in cost: AND modes use a pre-inverted mask (and a flipped byte-wrap test) rather than an extra CPL per pixel. Text stays EOR. The test card selects EOR itself.
- **`CLRBOX`** (B = x0, D = x1, C = y0, E = y1; whole bytes): jumps into a 32-store unrolled run (`ld (hl),c / inc l`, prototype `CLRUN` style) per row, 11 T per byte + 49 T per row. `CLRLINES` is now a 6-byte front end to it (was LDIR).
- **Faster lines:** every x-major line now runs an 8-block unrolled loop (one block per bit: `set n,d / sub e / call c,step / dec b / ret z`), collecting pixels in D and storing once per byte or when y steps. The F2 per-pixel x-major loop is gone (it did not fit the budget alongside the new one, and averaged over 0–45° the two cost the same). y-major lines keep the F2 loop. Entry addresses into both unrolled runs are computed in 16 bits, so they can sit anywhere.
- `tools/test_gfx.py`: LINE, PLOT, HSPAN pixel-exact in all three modes, drawn over random screens (so ink, paper and EOR are each checked against existing pixels); ink then paper and EOR twice both leave the screen blank for every line and every clipped LINE16; CLRBOX exact on 500+ random boxes and edge cases (1-byte, full width, full screen), nothing outside the box changed; all F2 tests as before. Both INVERT builds pass. `tools/sizes.py` adds an extension row's `+N` (F2b) to its feature's module budget.
- T-states (ink mode, excluding CALL; F2 figures in brackets):

| Operation | T | F2 | |
|---|---|---|---|
| LINE 100 px horizontal | 4,133 | 7,061 | 1.71× |
| LINE dx 99 dy 10 / dy 20 | 5,012 / 5,904 | 7,410 / 7,772 | 1.48× / 1.32× |
| LINE dx 99 dy 32 / dy 41 | 6,945 / 7,736 | 8,185 / 8,500 | 1.18× / 1.10× |
| LINE 100 px at 45° | 12,921 | 10,569 | **0.82×** |
| LINE y-major, vertical | 9,085 / 7,778 | 9,073 / 7,766 | same |
| PLOT | 168 | 154 | |
| HSPAN 100 px | 1,416 | 727 | slower: one mode-patched store routine per byte |
| CLRBOX 64×48 | 6,796 | — | ≈ 30% of a frame |
| CLRBOX 256×128 (view) | 51,554 | 86,218 (LDIR) | |

- For the architect: (1) **Target ≈ 2× missed: 1.7× on horizontal lines.** The rest is the per-pixel `dec b / ret z` count (9 of 31 T); removing it means patching a RET at the last pixel's block for the final byte (measured design ≈ +45 bytes), which does not fit in 900. (2) **45° lines are 22% slower** than F2, because each y step stores the byte (88 T). Cobra edges are mostly shallow in typical views, so the net effect on a ship should be a gain; F4 should measure. Restoring the old loop for steep x-major lines costs ≈ 45 bytes. (3) HSPAN gave up speed for bytes; if the sun needs it, a mode-specific middle-byte store is ≈ +15 bytes. (4) 29 bytes left in the F2 budget.

### F3 (6 Nov)
- `src/maths.asm` (304 code bytes + 256-byte `SINTAB`). Entry points and clobbers are in its header: `MKSQ`, `MULS` (HL = B×C), `MUL168` (A:HL = DE×B, 24-bit), `MUL1616` (DE:HL = DE×BC, 32-bit), `DIV16` (HL/C, A = rem), `DIV8` (A:L/C with A < C, 8 steps), `DIVS` (signed HL / unsigned C, toward zero), `SQRT` (A = ⌊√HL⌋), `SIN`/`COS` (s.7, 127·sin, index 0–255). All signed results are two's complement; IX, IY, AF' untouched.
- **Prototype `MULS` was only correct when B+C and B−C fit a signed byte** (true for its s.6 matrix, false in general, and fatal for 16-bit products whose low bytes are unsigned). Same quarter-square table, but on overflow (at most one of B±C can) the wrapped entry is corrected by 128·(128−|w|). Exact for all 65,536 pairs.
- Quarter squares at `SQLO`/`SQHI` = $6B00/$6C00 (`config.asm`), built by `MKSQ` (19,101 T). `FREE_HI` in `main.asm` now = `SQLO`. $6D00–$6D7F (128 bytes) between the tables and the stack is unused, free for workspaces. Test-card `INIT` calls `MKSQ`; **the game's INIT must too**.
- `tools/test_maths.py` (≈1 s): exhaustive `MULS`, `SQRT`, `SIN`/`COS`, `DIV8` (every divisor, edge + sampled dividends); 20k random + edge cases for `MUL168`, `MUL1616`, `DIV16`, `DIVS`. `tools/sizes.py` also checks static tables (`MTAB_START/_END`, 512).
- T-states per call (excluding CALL):

| Routine | min | mean | max | Notes |
|---|---|---|---|---|
| MULS | 103 | 146 | 215 | 103 whenever \|B±C\| ≤ 127 (the prototype's domain; prototype was 96) |
| MUL168 | 416 | 503 | 640 | 2 × MULS |
| MUL1616 | 1,124 | 1,314 | 1,574 | 2 × MUL168 |
| DIV16 | 798 | 829 | 870 | rolled; unrolling (+≈130 bytes) saves ≈200 T |
| DIV8 | 402 | 427 | 450 | |
| DIVS | 821 | 896 | 984 | |
| SQRT | 752 | 773 | 800 | |
| SIN / COS | 37 / 44 | | | unaligned table (16-bit add) |

- For the architect: (1) ARCHITECTURE §6's "≈60 T" for MULS is optimistic; budget ≈100 T. (2) Sine scale chosen s.7 (127) for precision; 2.14 orientation wants ×128 (`<<7`), if s.6 is preferred it is a one-line change in the generator. (3) The other 256 static bytes (perspective/reciprocal) are left for F4: one divide per ship plus a multiply per vertex is far cheaper than ≈830 T per vertex coordinate. (4) Not built (no consumer yet): unsigned 8×8, 24-bit ops; F4/F5 add them if needed.

### F4 (6 Nov)
- **32K map:** `config.asm` now `SCREEN`/`SCREEN_B` = $8000/$9200, `STACKTOP` = $8000, `SQLO` = $A400, `RECIP` = $A600, `SHIPWS` = $A700, `CENX`/`CENY`; `main.asm` `FREE_HI` = $7F80 with map ASSERTs. `SCRPTR` → `SHOWBUF` (same 16 T load in `HR`). `FLIP` (ship.asm): show `DRAWBUF`, wait for FRAMES to tick (the old buffer is then off screen), then draw into the other. `tools/build.sh` also builds `build/card.p` (`-DBUILD_CARD`: the F2 card at $8000) for the team check; `build/elite81.p` is now the M1 demo (`src/demo.asm`, unbudgeted like `test.asm`).
- **Team check needed:** `card.p` (card as before, now from $8000) and `elite81.p` (Cobra spins smoothly, no tearing or flicker, both buffers) in the emulator, 32K + WRX. `FLIP` cannot be run headless.
- `src/ship.asm` (1,368 bytes): `DRAWSHIP` (HL = ship block, DE = 4-byte box: draws in the current mode, returns minx,maxx,miny,maxy, miny $FF = nothing), `MKRECIP` (the game's INIT must call it, after `MKSQ`), `FLIP`. Ship block offsets `S_X`…`S_TYPE`, `SHIPSZ` = 36: 24-bit x,y,z (9), side/roof/nose 2.14 (18), speed, flags, type, **6 spare** for F5/F8. Boxes are the caller's (one per slot per buffer): clear all old boxes first, then draw all ships, since one ship's clear would cut into another already drawn.
- **Blueprints** (`src/blueprints.asm`, generated by `tools/mkblue.py` from `gen.py`; new static budget `BLUE` 1,500 in `sizes.py`): NV, NE, NF, radius, visdist (×256), vertices (|c| ≤ 62), edges (v1,v2,f1,f2), faces (normal |n| = 60, d word). Cobra = 308 bytes.
- **Pipeline:** 24-bit position must fit 16 bits; culled when behind, outside the view (|x| − z/2 or |y| − z/4 beyond 1.125 r), or nearer than max(2r, 64) (F8: that is collision range); beyond visdist a single `PLOT`. s.6 matrix (rounded from 2.14) patched into an inline 9-multiply `XVERT` (unchecked quarter squares: |m| ≤ 65, |v| ≤ 62). Back faces: W = Aᵀ·P (9 × `MUL168`) scaled to bytes, face visible when n·W + (2d >> (k−5)) < 0. Projection by real Z, no divide: Z (24-bit, 1/64 units) normalised to an 8-bit mantissa M with X, Y shifted alike, then offset = q·RECIP[M]/2¹⁸ with RECIP = round(2²²/(M+½)) (built at start, 256 bytes at $A600) via one `MUL168` + one `MULS` (`PMUL`). Lines with both ends on screen go to `LINE`, others to `LINE16`.
- **Accuracy** (`tools/test_ship.py`, 1,500 random poses + 64 demo poses + edge cases, both INVERT builds): bit-exact against a Python model (vertices, visible faces, box, every pixel incl. clipped lines), no writes outside screen/SHIPWS/SMC/stack. Projection within **0.96 px** of exact for the s.6 matrix; whole pipeline within 2.1 px of the exact 2.14 pose (the s.6 matrix's quantisation, worst at close range). Back-face decisions: 0 wrong of 12,155 outside the 3% edge-on band. Demo `STEP` checked frame by frame in both buffers. `gen.py`'s renderer has a fixed camera distance, so it is used for the data, not as the oracle.
- **Frame time:** demo update (orient + CLRBOX + DRAWSHIP), z 146–654: **164,700 T mean = 7.2 frames** (≈ 7 updates/s), 226K max. DRAWSHIP alone ≈ 165–185K T at any distance: a Cobra needs 17–20 of its 28 vertices (27 when the engine face shows), ≈ 1.2K T rotation + 2.8K T projection each (≈ 0.9K of it the normalising shifts, ≈ 1.6K the two multiplies), ≈ 12K for the matrix, W and faces, ≈ 35K for lines.
- **Edge mix** (64 demo poses, 1,431 drawn lines, LINE ≈ 34.7K T per pose): x-major shallow 35% of lines / 47% of pixels / 36% of line T (76 T/px); x-major ≈45° 24% / 18% / 25% (137 T/px); y-major 41% / 34% / 39% (114 T/px). F2b's 1.2× slowdown on 45° lines costs ≈ 1.4K T per pose, under 1% of the update: **it does not matter**; lines are ≈ 21% of the update.
- **Memory gate:** code F0–F4 **2,684** of 3,140 budgeted (−456): F0 3, F1 138, F2 871, F3 304, F4 1,368. Static: sine 256 (MTAB's other 256 unused: RECIP is built at run time), Cobra 308 of 1,500. Projection: 2,684 + F5–F13 budgets 5,000 = **≈ 7,700 of 11,000** code, ≈ 3,300 spare; static ≈ 3,500 as budgeted. .P now ends at $51E4 incl. 795 test card + 362 demo; 11,639 bytes free below the stack. Upper RAM: $A700–$A7FF used by F4, $A800–$BFFF (6,144) still free for workspaces.
- **For the architect:** (1) **`SHIPWS` = $A700–$A7FF taken provisionally** (vertex x,y words ×32, face/vertex flags, outcodes, 32 bytes of scalars), please confirm or move (one `config.asm` line). (2) **Speed is the M2 risk:** ≈ 7 frames per Cobra, so 3 ships ≈ 3 updates/s. Cheapest wins, in order: per-edge visibility distances as in Elite (skip the engine/gun detail far away: the Cobra's 28 vertices drop to ≈ 11, −40% at range); an 8-bit projection for small/far ships (prototype-style, ≈ 1 px); a per-ship pre-shift so vertices skip most normalising shifts (≈ −0.6K T each); spreading ships across frames. Lines are not the bottleneck. (3) Ships nearer than max(2r, 64) are not drawn (needed for the 16-bit projection bound); F8 should treat that range as a collision. (4) F5's orientation vectors must stay ≤ $4080 per component (s.6 rounding to 65) or `XVERT`'s unchecked multiply overflows; orthonormalising keeps them at ≤ $4000. (5) PROJ uses the alternate BC/DE/HL (not reserved; the ROM display path does not use them). (6) Not built (superseded by the box decision): per-ship line heap for EOR erase.

### F4b (7 Nov)
- **Result: targets not met.** Per update (demo `STEP`: orient + CLRBOX + DRAWSHIP; 64 poses evenly over the demo's z 146–654), far = DRAWSHIP at z 1,000–7,000, near = DRAWSHIP at z 146–180:

| Step | Demo mean (max) | Far mean | Near mean (max) | SHIP bytes |
|---|---|---|---|---|
| F4 baseline | 174,968 (271,201) | 136,462 | 159,373 (245,469) | 1,368 |
| 1. Level of detail + visible-edge list | 146,047 | 90,628 | 154,274 | 1,431 |
| 2. Per-ship pre-normalisation; 8-bit back-face test | 136,291 | 80,545 | 144,965 | 1,609 |
| 3. Tight vertex loop; byte-step shifts | 134,657 | 78,312 | 143,626 | 1,652 |
| 4. `FIT` by max-abs + one chained shift; inline face multiplies and edge test | 130,194 | 73,195 | 139,113 | 1,727 |
| 5. W products by checked `MULS` (back-face precision back to F4's) | **130,460 (251,556)** | **73,508** | **139,150 (225,381)** | **1,708** |
| Target (ARCHITECTURE §6a) | ≤ 40,000 | ≤ 15,000 | ≤ 80,000 worst | 1,800 |

- **Where the time goes now** (DRAWSHIP phases, mean of 16 poses):

| z | Tests + pre-norm | Matrix + W | Faces (13) | Edge pass | Vertices | Lines | Total |
|---|---|---|---|---|---|---|---|
| 200 | 2.2K | 5.9K | 10.0K | 8.5K | 57.2K (≈ 3.2K × 18) | 44.5K | 128K |
| 400 | 2.1K | 6.0K | 10.2K | 5.3K | 36.9K (≈ 3.1K × 12) | 23.3K | 84K |
| 600 | 2.3K | 5.9K | 10.3K | 5.3K | 36.8K | 18.2K | 79K |
| 3,000 | 2.2K | 6.2K | 10.8K | 5.3K | 37.2K | 10.7K | 73K |

  Per vertex ≈ 3.1K T: rotation (9 inline multiplies) ≈ 0.85K, projection multiplies (2 × `PMUL`) ≈ 1.0K, shifts/adds/normalising ≈ 0.6K, patching + box + store ≈ 0.6K. **Lines alone are 18–45K at the demo's distances**, so the 40K demo target cannot be met by the drawing pipeline: it needs faster lines too, or a different budget. The 80K worst case is likewise taken by lines (≈ 45K at z 200) plus ≈ 18 vertices.
- **What changed:** (1) blueprint header gains NEH (hull edges, always drawn) and detail (detail edges drawn while z < detail × 16); `mkblue.py` puts hull edges first; the Cobra's engines, vents and gun (vertices 12–27, 15 edges) show while z < 384 (vents ≥ 4 px), so 28 vertices drop to 12 beyond that. The **demo crosses z = 384**, so the detail appears and disappears as it moves (as in Elite). Pass 1 lists visible edges (`EDL`), pass 2 draws the list. (2) Per ship: s with Zc = (4z) >> s in 128..255; Xc = 64x >> s, Yc alike, patched into `PROJ`; per vertex qx = Xc + rx >> s, M = Zc + rz >> (s+4), one shift brings M into 128..255 (z ≥ 2r keeps it in 64..383); no 24-bit work. Back faces: P scaled into bytes, W = Aᵀ·P with 9 multiplies, scaled to ≤ 67, face visible when n·W + d >> (k+j−6) < 0. (3)–(4) shift chains with SMC entry points (`SHRCH`, byte-step stubs), `FIT`, inline `QMI`. SHIPWS layout: PV $00, VIS $80 (16 faces), NEED/outcodes $90, edge list $B0 (47 edges), scalars $E0–$F8.
- **Accuracy:** bit-exact against the updated Python model in `test_ship.py` (1,500 random + 64 demo poses + edge cases, both INVERT builds, no stray writes). Projection within **1.43 px** of exact for the s.6 matrix (F4: 0.96; the pre-normalised centre and offsets are truncated separately), whole pipeline 2.06 px (s.6 matrix). Back faces: 0 of 12,155 wrong outside the 3% edge-on band (with W from ±62 bytes and the unchecked multiply it was 2 of 12,155, both 3.2–3.3%, hence step 5).
- **Options to reach §6a, for the architect** (none fits in the 92 bytes left):
  1. **Spread work across frames (F5):** redraw far ships every 2nd–4th update (Elite does this). This is the one lever that scales with ship count.
  2. **Affine projection for far ships** (z ≥ ≈ 24r): sx = X0 + Σ C·v with per-ship 7-bit coefficients, 6 inline multiplies per vertex instead of rotation + projection: ≈ −2K T per vertex (≈ −20K far), measured-error switch ≤ 1.5 px. ≈ +150 bytes.
  3. **Cheaper exact projection:** an 8-bit-mantissa reciprocal and one 16×8 multiply per coordinate (≈ −0.5K per vertex) at ≈ 2 px worst instead of 1.4.
  4. **Faster lines** (F14 list): lines are 20–35% of an update at the demo's distances and dominate near.
  5. **Fewer faces tested:** 13 faces cost ≈ 10K per ship whatever the distance; caching visibility for a frame when the ship turns slowly would halve that.
- **Team check:** the demo should look the same as F4's apart from the detail switching at z = 384.

### F4c (7 Nov)
- **Cache = the lines themselves.** Every line `DRAWSHIP` draws, after clipping, goes through `XLINE`, which appends its 4 end bytes (x0,y0,x1,y1) to the slot's cache before calling `LINE`; the beyond-visdist dot is a one-pixel line. Layout (`CACHESZ` = 101 bytes): +0 box (4), +4 NL (count, $FF = more than `CMAXL` = 24 lines, not cached), +5 the lines. `DRAWCACHE` (HL = cache, DE = box) just replays them through `LINE` in the current mode and copies the box; Carry = not cached, use `DRAWSHIP`. No CLIP or vertex lookups on redraw.
- A point-table + edge-bitmask form (2 bytes per vertex, clipped lines separate) was also built: it fits more near poses but cost ≈ 300 bytes of code (over the 1,900 budget), against ≈ 125 for this.
- **Interface: unchanged for existing callers.** The cache pointer is the variable `DSCACHE` (SHIPWS+$F9), set by `MKRECIP` to `CACHE0` ($AA00, slot 0); **F5 sets `DSCACHE` to the slot's cache before each `DRAWSHIP`** (`ld hl,CACHE0+n*102 / ld (DSCACHE),hl`). `CACHE0`, `CACHESZ`, `CMAXL` are in `ship.asm`; move them to `config.asm` when convenient (F5 has it open now).
- **When a cache overflows:** only a near ship showing its detail (Cobra z < 384, i.e. ≥ 25 lines): 55 of 1,579 poses in the test set, **none at z ≥ 384**. Those ships are re-projected every update under the §6a scheduling anyway, so F5 only needs to treat Carry as "re-project".
- **Tests** (`test_ship.py`, both INVERT builds, 1,500 random + 64 demo poses + edge cases incl. clipped, off-screen, dot, not-drawn): after every `DRAWSHIP` call, `DRAWCACHE` into a cleared buffer must give the identical buffer and box (1,524 cached poses, all identical), and the full flag must be set exactly when the model draws > 24 lines; EOR round trip (`DRAWSHIP` then `DRAWCACHE` in EOR mode leaves the buffer blank, 40 poses); no writes outside the cache, screen, SHIPWS, SMC, stack.
- **T-states:** `DRAWCACHE` (lines only, + ≈ 150 T per line of overhead): z ≥ 1,000: **6,412 mean** (25,883 max, 7.5 lines); z 384–1,000: 11,659 mean (41,101 max); z < 384: 24,007 mean (72,355 max). `DRAWSHIP` costs ≈ 3K more than F4b for the bookkeeping (demo 130K → 134K, far 74K → 76K, near 139K → 143K). So a far ship held for 4 updates averages ≈ (76K + 3 × 6K) / 4 ≈ **24K per update**, inside §6a's 25K.

### F5 (7 Nov)
- **Over budget: 1,456 bytes against 900.** Code, tests and the M2 build are on branch **`f5`** (not merged: `sizes.py` would fail `build.sh` for everyone). Merge = raise F5's budget, then `git merge f5`. Built and accepted against every spec point; the cuts below would save ≈ 150 bytes but 900 is not reachable without dropping spec features (TIDY + DOT alone are ≈ 170, the draw loop with F4c scheduling ≈ 210).
- **`src/flight.asm`:** `FLY` (M2 program: `elite81.p` is now flight; the M1 demo moves to `build/demo.p`, `-DBUILD_DEMO`, built by `build.sh`), `FLINIT`, `STEPF` (one update of `UFR` frames: keys, universe, dust, draw into `DRAWBUF`), `TIDY`, `RAND`. Workspace: slots $A800 (5 × 36), boxes $A8B4 (2 buffers × 5 × 4), variables $A8DC–$A8FC; dust $A900 (12 × 10), spawn template $A980; caches $AA00 (F4c). `CACHE0`/`CACHESZ`/`CMAXL` moved to `config.asm`; `FLYWS`/`DUSTWS` added. Ship block unchanged (spare bytes unused); empty slot = `S_TYPE` $FF.
- **Flight model:** keys O/P roll, Q/A dive/climb, SPACE/Z faster/slower (one table, `UKEYS`). Roll ≤ 48, pitch ≤ 24 (1/2048 rad per frame ≈ 1.2 and 0.6 rad/s), ramp 4 per frame toward the key's target, back to 0 when released; speed 0–40 (1/4 unit per frame), ±1 per frame. Angles = rate × frames with the remainder carried, so turns are exact on average at any update rate (180 frames of full roll: 4.110 rad vs 4.113 expected). Frames per update capped at 7.
- **Rotating the universe:** each plane is three shears (Paeth): u −= t·v, v += s·u, u −= t·v, t = θ/2, s = 2t (1/256). Positions use exact 16×8 products; axes and dust use the rounded high byte (one `MULS`). Positions are kept within ±16,383 (a ship beyond in any axis is removed), so the 16-bit word is exact and the sign byte is rewritten every update. Ships move along their noses (`S_SPEED` × frames), then everything moves back by our speed. Conventions checked: roll right turns +x toward +y; climbing moves things ahead down.
- **TIDY:** Gram-Schmidt in 6 table-driven steps (nose normalised by one Newton step, roof ⊥ nose, roof normalised, side ⊥ nose, side ⊥ roof, side normalised); dot products to 2⁻¹⁴ (a·bh exact + ah·bl); ≈ 34K T. Measured without any tidy, axes drift only ≈ 1% per 200 updates of hard turning, so one slot is tidied every 4th update (each slot every 32 updates, only if it has turned): ≈ 8.5K T per update on average. **10,000 frames** (2,540 updates, random hard manoeuvres, spawning): \|len−1\| ≤ 1.2% (newly spawned ships, 127/128 sines; turned ships ≤ 0.9%), \|dot\| ≤ 0.9%, max component $4048. Components are clamped to −$4100..$40FF (XVERT's s.6 rounding stays within ±65); with the clamp disabled the max was $402D, so it never fired.
- **Spawn/despawn (M2 placeholder for F8):** while < `MAXSH` = 3 alive, chance frames/32 per update: a Cobra at x ±2,048, y ±1,024, z 4,096–8,191, speed 0–15, random heading in the x–z plane. Removed beyond ±16,383; its box is cleared and its cache invalidated.
- **Stardust:** 12 dots, screen x,y (1/128 px) and inverse depth w (z = 4,096/w): flying dz forward scales x, y, w by 1 + dz·w/4,096 (no divide); roll rotates x,y (same shears); pitch moves y. Re-scattered when off the view or nearer than q ≥ ½. Erased per buffer (paper) before the boxes, drawn (ink) after the ships. Radial steps within 30% of exact perspective for 1/16 ≤ q < ¼ (first order plus a truncated q).
- **Re-projection schedule (F4c):** z < `NEARZ` (512): every update; < `MIDZ` (1,536): every 2nd; else every 4th (every 2nd while turning, so far ships don't lag the dust by 4 updates); staggered by slot; held ships redrawn with `DRAWCACHE` (Carry → `DRAWSHIP`); behind = every update (cheap). Harness: re-projections in 16 updates at z 300/1,000/3,000/6,000 = 16/8/4/4 straight, 16/8/8/8 rolling.
- **Tests:** `tools/test_flight.py` (≈ 55 s): bit-exact Python models of `SHEAR` (all modes), `ROT2`, `ROTPL`, `DOT` (and its precision), `TIDY`; the conventions, roll angle, speed, own motion, despawn; the 10,000-frame run with and without the clamp; spawn ranges and the ship cap; dust range, perspective and exact pixels in both buffers; schedule; no writes outside F5/F4c/SHIPWS/screen/SMC/stack. Both INVERT builds pass, as do `test_maths`, `test_gfx` and `test_ship`. `--png` writes 8 updates (`build/flight.png`).
- **T-states** (`STEPF`, mean of 4 consecutive updates × 12 poses, ships at z 400–1,500, speed 20, 4 frames per update; includes the scheduled tidy):

| Ships | Straight | Rolling + climbing |
|---|---|---|
| 0 (dust only) | 38,436 | 54,796 |
| 1 | 109,110 | 136,709 |
| 2 | 181,739 | 227,288 |
| 3 | 261,320 | 310,246 |

  Flight model alone (no drawing): ≈ 3.3K per ship straight; ≈ 12.2K more per ship when rolling and climbing (`ROTPL` 6.1K per plane); dust ≈ 35K straight, ≈ 50K turning. Against §6a: 2 ships at combat range straight ≈ 182K (target ≤ 180K), turning 227K (over).
- **Bytes** (≈): controls and speed 135, spawn 110, ship loop 230, dust 165, draw + schedule 210, rotation/shear 180, TIDY + DOT 170, init and loop 130, random 80.
- **For the architect:** (1) **Budget: request F5 = 1,500** (F4 reported ≈ 3,300 spare, F4b/F4c used 432 of it). Possible cuts if needed: the clamp (28, never fired), the spawn heading (≈ 40, ships would all face away), the rate ramp (≈ 25, abrupt turns), the dz remainder (≈ 10, no motion at very low speed). (2) **Dust is the largest fixed cost** (≈ 35K): `NDUST` 8 saves ≈ 12K; an inline zoom (≈ +20 bytes) ≈ 7K. (3) **Turning costs ≈ 12K per ship**: a specialised high-byte rotate (≈ +40 bytes) would save ≈ 25%. (4) F7: the planet, sun and station need a 24-bit position path (F5 keeps ships within ±16,383); ≈ +40 bytes in `ROTPL`. (5) `FLIP` busy-waits ≈ ½ frame per update on average; F14 could put TIDY there. (6) ZXpand+ joystick not added (F1 never folded it in). (7) **Team check:** `build/f5_m2.p` / `f5_m2_bw.p` (branch `f5` build): does flying feel right? (rates, ramp, speed; far ships stepping every 2nd/4th update; spawn rate).

### X1 (7 Nov)
- **Built:** `exp/lines.asm` (A = the game's `LINE`, `src/gfx.asm` included unchanged; B `LINEB`, C `LINEC`, D `LINED`), `exp/build.sh` (raw binary at $6000, INVERT=0 so ink = OR; also builds the game `.P` in a temporary copy of `src/` for the ship model, so `build/` is untouched), `exp/x1.py` (harness). Run: `sh exp/build.sh && python3 exp/x1.py` (≈ 3 min). Nothing in `src/` or the game build changed.
- **Data:** the 64 F4 demo poses' visible lines, clipped as `DRAWSHIP` clips them (from `tools/test_ship.py`'s model: **1,164 lines**, fewer than F4's 1,431 since F4b's level of detail), each pose drawn line by line; 2,000 random lines over all octants, 5–255 px (y-major ≤ 127, the view height), biased towards horizontal / 1/9 / ½ / 45° slopes. Classes: very shallow < 1/8, shallow 1/8–½, ≈45° ½–1 (x-major), steep (y-major).
- **Exactness:** A, B and C pixel-exact against Bresenham (as `gen.py`) on all 3,164 lines; no writes outside the screen and the experiment's code/SMC area (300 lines checked against all of $4000–$FFFF). D: 323 of 1,164 demo lines differ (803 pixels moved), 934 of 2,000 random; worst distance from the true line **0.68 px demo, 1.34 px random** (Bresenham 0.50).
- **Results** (T excluding CALL; T/px = total T / pixels drawn):

| | Bytes | T per pose mean (max) | vs A | Very shallow | Shallow | ≈45° | Steep |
|---|---|---|---|---|---|---|---|
| A current | 229 | **31,892** (68,367) | 1.00× | 60.8 (47.7) | 81.8 (72.4) | 130.6 (105.7) | 109.2 (98.5) |
| B mirrored | 622 | 41,868 (83,886) | 0.76× | 88.4 (56.2) | 114.8 (82.1) | 180.4 (117.0) | 127.0 (101.3) |
| C slices < 1/8, else A | 406 + 393 tables | 33,736 (71,722) | 0.95× | 59.5 (**29.5**) | 88.9 (74.6) | 138.3 (107.1) | 115.2 (101.1) |
| D Elite DDA | 250 | 39,226 (82,796) | 0.81× | 79.7 (54.1) | 101.0 (75.9) | 150.6 (103.7) | 137.1 (109.0) |

  T/px on the demo lines, random lines in brackets. Demo lines are short: mean 24 / 22 / 15 / 16 px by class; A's line time per pose splits very shallow 10%, shallow 29%, ≈45° 24%, steep 37%.
- **Fixed + per-pixel cost** (least squares over the random lines): A 430 + 41/px very shallow, 390 + 67 shallow, 320 + 90 steep; B 1,160 + 39, 1,150 + 64, 740 + 81; C 810 + **17**, 550 + 66 (A's loop); D 910 + 40, 890 + 62, 820 + 86.
- **Where A's time goes** (fit: x-major T = 480 + 31/px + 89/y-step + 47/byte; y-major T = 364 + 74/px + 33/x-step), applied to the demo poses: **per-line fixed cost 25%**, x-major pixels 22%, **x-major y-steps 20%**, x-major byte stores 4%, y-major pixels 25%, y-major x-steps 4%.
- **Why the alternatives lose on the Z80:**
  - **B:** A's error update is already only 14 T of a 31 T pixel, and the far end costs more than that: its pixel bit changes with (x0+x1)&7, so its 8 `SET` opcodes are patched per line (skipped when unchanged) and it keeps two partial bytes, both stored at every y-step. Per pixel it gains ≈ 3 T x-major and ≈ 9 T y-major (81 vs 90), but setup is ≈ 1,150 T (two `ADDR`, the patches, 10 direction stores) against A's ≈ 400. x-major it never pays (a 255-px line breaks even); y-major it pays beyond ≈ 47 px, longer than any demo line (mean 16). Tie rule (needed for exactness): when the major delta is even and the error hits exactly 0, the far end steps one pair early and skips its next step.
  - **C:** runs are q = dx/dy or q+1 (one divide; the first run is q/2+1, the last is what is left; a remainder tally picks q or q+1). Per run ≈ 180 T for short runs (3-table lookup) against A's ≈ 31 T/px + 89 per step, so slicing pays only for runs ≥ ≈ 4 px. Threshold sweep (demo T per pose): QMIN 2 35.2K, 3 34.2K, 4 33.8K, 6 33.75K, 8 33.74K; A 31.9K. Even sliced, the demo's very shallow lines (24 px) barely gain (59.5 vs 60.8 T/px) because of ≈ 800 T setup, and every other line pays ≈ 100 T for the dispatch test. On long very shallow lines it is **2.4× faster per pixel** (17 vs 41 T/px).
  - **D:** on the Z80, A's Bresenham step (`sub e` / carry) costs the same as the DDA's `add a,e` / carry; the DDA only saves the 7 T correction per minor step and adds a ≈ 350 T 8-bit divide per line. Its 8-bit slope also moves pixels (above), and with Elite's Q = 255 for 45° a 45° line longer than 128 px loses a step. Elite skips one end pixel for EOR; D draws both, like A.
- **For the architect / F14:** (1) **Keep A; do not adopt B or D.** (2) Line time on ship poses is dominated by things none of the variants address: **per-line setup (≈ 480 / 364 T, 25%)** and the **x-major y-step (89 T, 20%)**. Candidates (not measured here): §6b's row-address table for `ADDR` and the steps; separate up/down copies of the loops instead of the 4 direction SMC stores; inlining the y-step in each unrolled block (removes the `CALL`/`RET` and the A save/restore, an estimated 25–35 of the 89 T, for 8 copies of the step code). (3) **Slices (C) are worth it only for long very shallow lines** (near ships, planet edges, the horizon if any). If a frame profile shows them, fold the q ≥ 8 test into A's own prologue (no dispatch cost) and put the 393 bytes of tables in upper RAM (§6b); code is 406 bytes as built standalone (less once it shares A's prologue).
- **F14, one line:** keep the current Bresenham; spend the effort on its per-line setup and x-major y-step (≈ 45% of line time on ship poses), not on a different algorithm; add very-shallow slices only if a profile shows long shallow edges.

### X2 (7 Nov)
- **Built:** `exp/x2/` only; `src/` and the game build are unchanged. `ship_x2.asm` is `src/ship.asm` (F4c) with the vertex stage and `PROJ` switchable (`-DROT`, `-DPRJ`, `-DPSH`), assembled with the game's own `display`, `maths` and `gfx` into a raw binary at $4082; `mkblue_x2.py` writes the Cobra in each variant's format; `x2.py` is the harness, `prof.py` an instruction-level profiler. Run: `exp/x2/vars.sh && python3 exp/x2/x2.py -n 600` (seconds); `exp/x2/README.md` lists the rest. Data: the 64 F4 demo poses + 600 random poses (z 146–8,000 log-uniform, |x| ≤ 0.45 z, |y| ≤ 0.2 z, random axes): 653 drawn, 7,582 on-screen and 392 off-screen vertices. The log tables are poked by the harness (no Z80 builder yet).
- **Baseline correction: F4c's vertex costs ≈ 4.3K T, not 3.1K.** Profile per vertex: projection **2.37K** (two `PMUL` ≈ 1.6K, the >> s shifts, centring, normalising M), rotation 1.19K (`XVERT`), patching/loop/stores 0.50K, box/outcode 0.21K. Far `DRAWSHIP` is ≈ 88K mean here and 90K in today's `tools/test_ship.py -n 200` (the F4b/F4c figures above say 74–76K). Fixed per drawn ship ≈ 26K: tests 2.3K, matrix + W 6K, 13 faces 10–11K, edge pass 5.7K (9K with the detail edges).
- **Variants:**
  - **B shared products:** vertex = 3 offsets into a per-ship table of (matrix column × distinct coordinate value), 6-byte entries; only entries used by needed vertices are computed (generation marks, no clearing), a negative value from its positive twin by negation; RV = X + Y + Z. Cobra: 30 entries (15/10/5 by column).
  - **C mirror pairs:** `mkblue_x2.py` reorders the vertices into 12 pairs (x,y,z), (−x,y,z) + 4 singles (x = 0); per pair YZ = M·(0,y,z) and AX = M·(x,0,0) (9 multiplies), RV = YZ ± AX; singles use `XVERT`.
  - **D log projection:** offset = 16q/M = antilog(log|q| − log M + 4). Logs 8.8 (octave, 1/256), |q| ≥ 256 shifted to 8 bits (rounded) with the count added. Antilog table = floor(256·2^(f/256)) − 256 (implicit top bit): one `SCF`/`RRA`, then the shift with round-on-last-bit gives the **exactly rounded** 2^(octave + f/256) (an 8-bit rounded table double-rounds: +0.3 px). Offsets ≥ 256 px (off screen) take F4c's exact RECIP + `PMUL` path, so clipping keeps its precision. **D9:** log tables over 1..511 (q and M to 9 bits). **D10:** D9 with the per-ship pre-normalisation one bit finer (Zc 256..511, s' = s − 1), possible because M no longer indexes RECIP.
  - **E pre-shift:** the per-ship pre-normalisation is already in the baseline (F4b step 2). What X2 tried on top: B's table entries pre-shifted (rounded) and centred, so each vertex's sum is qx, qy, M with no per-vertex shift (`PROJE`).
- **Results** (T per vertex includes per-ship table work; ship T = whole `DRAWSHIP`, mean by z band, max over all; error = max / 99th percentile Chebyshev px of on-screen vertices vs the exact 2.14 pose; off-screen = max px error of vertices within 2,000 px, which feed `CLIP`; tables = run-time bytes in upper RAM):

| Variant | SHIP bytes (Δ) | Tables | T/vertex | z < 384 | 384–1k | 1k–3k | 3k–7k | Max | Demo mean | Error max / p99 | Off-screen |
|---|---|---|---|---|---|---|---|---|---|---|---|
| A baseline (F4c) | 1,832 | 0 | 4,269 | 168.6K | 98.1K | 89.9K | 87.9K | 295K | 125.4K | 1.83 / 0.98 | 1.37 |
| B shared products | 2,205 (+373) | 512 | 4,586 | 169.9K | 103.0K | 94.7K | 92.8K | 291K | 128.5K | = A (bit-exact) | 1.37 |
| C mirror pairs | 2,318 (+486) | 0 | 3,943 | 162.7K | 94.9K | 86.5K | 84.7K | 284K | 120.8K | = A (bit-exact) | 1.37 |
| D log | 1,976 (+144) | 768 | 3,449 | 154.3K | 90.0K | 81.4K | 79.6K | 274K | 113.5K | 2.05 / 1.35 | 2.08 |
| D9 | 1,965 (+133) | 1,280 | 3,349 | 152.4K | 89.1K | 80.3K | 78.5K | 272K | 112.7K | 1.94 / 1.32 | 1.87 |
| **D10** | 2,037 (+205) | 1,280 | **3,479** | 154.4K | 90.8K | 81.8K | 80.0K | 275K | 114.0K | **1.74 / 0.93** | 1.37 |
| BE (B + E) | 2,471 (+639) | 512 | 5,550 | 181.8K | 114.3K | 106.3K | 104.9K | 305K | 140.1K | 1.88 / 1.03 | 2.53 |
| BD | 2,349 (+517) | 1,280 | 3,766 | 155.6K | 94.9K | 86.2K | 84.5K | 271K | 116.7K | 2.05 / 1.35 | 2.08 |
| CD | 2,462 (+630) | 768 | 3,124 | 148.4K | 86.8K | 78.0K | 76.4K | 264K | 108.9K | 2.05 / 1.35 | 2.08 |
| CD9 | 2,451 (+619) | 1,280 | 3,023 | 146.5K | 85.8K | 76.9K | 75.3K | 262K | 108.1K | 1.94 / 1.32 | 1.87 |
| **CD10** | 2,523 (+691) | 1,280 | **3,154** | 148.5K | 87.6K | 78.4K | 76.8K | 265K | 109.4K | **1.74 / 0.93** | 1.37 |
| BED (B + E + D) | 2,601 (+769) | 1,280 | 4,731 | 167.2K | 106.2K | 97.9K | 96.7K | 281K | 128.2K | 2.04 / 1.14 | 1.89 |

  Per vertex by part (profile, 512 vertices): A projection 2,372 / rotation 1,187 / loop, patching, stores 498 / box 205; C 2,372 / 692 / 657 / 205; D10 1,575 / 1,187 / 498 / 205; CD10 1,575 / 692 / 657 / 205. Needed vertices: 17.8 near (z < 384, detail on), 10.1–10.2 beyond.
- **Checks:** B and C bit-identical to A on every pose (pixels, box, every projected vertex). `LOGC` bit-exact against its Python model (`logmodel.py`, `test_logc.py`). No writes outside `DRAWSHIP`'s areas (and the experiment's own tables) for any variant, 364 poses each (`guard.py`). Back faces: face code is the same in every variant, 1 of 8,489 decisions wrong beyond 3% edge-on.
- **Findings:**
  1. **D is the win, and D10 is its accurate form:** projection 2.37K → 1.58K per vertex; **−0.8K T per vertex, −14K per near ship, −7 to −8K beyond (−7 to −9%)**, and slightly *more* accurate than F4c (1.74 / 0.93 against 1.83 / 0.98; against the s.6 matrix 1.38 vs 1.39). F4c's own projection error comes mostly from M's 8 bits (the RECIP index); D10 gives M a 9th bit, which pays for the log rounding. Plain D and D9 are 0.1K cheaper per vertex but less accurate (p99 1.3) and are not worth it.
  2. **C is exact and saves 0.33K per vertex** (rotation 1.19K → 0.69K, pair loop +0.16K): −3 to −6K per ship; on top of D10, CD10 is −20K near and −10.5 to −11.5K beyond (−11 to −13%). Both vertices of a pair are needed for 4.4 of 5.7 needed pairs beyond z 384 and 7.3 of 8.8 near. The experiment keeps `XVERT` alongside the new pair routines (+486 bytes); making `XVERT` itself the YZ/AX pair should bring it to ≈ +250 (estimate).
  3. **B loses at every distance** (+0.3K per vertex near, +0.5K beyond): the marked entries (15–28) × 3 multiplies cost about what they save, and the 3 × 3-word sum per vertex (≈ 0.65K) is over half the rotation it replaces. **E on B makes it worse** (+1.3K): the table has more entries than there are needed vertices, so pre-shifting per entry shifts more often than per vertex. B and E are not worth pursuing; the per-vertex shift work left in the baseline is ≈ 0.2K.
  4. **Face caching** (optional item, `facecache.py`, exact geometry, z 384–7,000): visibility changes in 4% / 7% / 16% / 27% / 43% of updates at 0.01 / 0.02 / 0.05 / 0.1 / 0.2 rad of turn per update (F5's full roll is ≈ 0.09–0.16 rad per 4–7-frame update). Reusing faces + edge list would save ≈ 16–19K per re-projected ship when nothing flips; it needs a turn-accumulator trigger and accepts a face appearing an update late. Not built.
  5. After D10 (and C), a far ship is ≈ 77–80K: fixed ≈ 26K, vertices ≈ 32–36K, lines ≈ 18K. With F4c holding far ships for 3 of 4 updates (DRAWCACHE ≈ 6K), a far ship averages ≈ 24.5K per update with D10 (≈ 23.7K with CD10) against ≈ 26.5K now.
- **Recommendation (F4d):** adopt **D10** in `PROJ`: ≈ +205 bytes of code (SHIP → ≈ 2,040 against F4's 1,900 budget) plus a table builder at start (not written; estimate 60–90 bytes: one octave of logs and the antilog from a 2^(1/512) recurrence, the other log octaves from LOG[i] = LOG[2i] − 256), **1,280 bytes of tables** from the §6b pool (suggest LOGLO $AE00–$AFFF, LOGHI $B000–$B1FF, ALOG $B200–$B2FF; LOGHI must be LOGLO + 512). `PROJ`'s interface is unchanged, the RECIP + `PMUL` path stays for off-screen vertices, and `test_ship.py`'s model swaps its `PMUL` lines for the `logmodel.py` function (bit-exact). It buys ≈ 0.8K T per vertex (≈ 7–9% of a re-projected ship) at equal or better accuracy. **Add C** if the bytes allow (≈ +250 once `XVERT` is restructured; a further ≈ 0.3K per vertex, exact, vertex order changes in `mkblue.py`). **Do not adopt B or E.** If F14 adopts §6b's 9-bit quarter squares, `PMUL` gets ≈ 0.25K per vertex cheaper and D10's lead shrinks to ≈ 0.5K. The bigger remaining targets are the fixed ≈ 26K per ship (faces 10–11K: cached visibility, item 4) and the lines (X1).

### F6 (7 Nov)
- **Over budget: 1,003 bytes against 650.** Code, tests and the M2 build are on branch **`f6`** (not merged: `sizes.py` would fail `build.sh` for everyone), built and tested from `main` at `9d1fc4a` on its own, without F7's uncommitted work. Merge = raise F6's budget (request **1,050**), then `git merge f6`; or take cuts from the list below first.
- **Split: view 112 + dashboard 32** (`VIEWH` 112). Dashboard lines 112–143: rule at 112; scanner ellipse 47 × 15 at (128, 128). `CENY` (56), clip window and dust bounds follow from `VIEWH`. **One fix outside that:** new dust's y came from `RNDV` with mask `2*YLIM-1`, which is only a valid mask when `VIEWH` is 128 or 64 (at 112 it would be 55 = `%110111`: dust in bands). `flight.asm` now uses `YMSK` (largest 2ⁿ−1 that fits): the same bytes at `VIEWH` 128, and new dust in the middle ±32 lines at 112 (it streams outward from there). A uniform spawn would need a few bytes in `RNDV`/`STARNEW` (F5's).
- **Cost/benefit of the smaller view:** `STEPF` with 0–3 ships at z 400–1,500 is within 0.3% of the 128-line figures (those ships are near the centre: nothing to clip); full-view `CLRBOX` 45.1K vs 51.6K T; rolling dust +2K T (more re-scatters at the band edges). The gain is mainly at close range (clipping, boxes). `ship.asm`'s frustum test still assumes a 2:1 view (|y| > z/4), so ships just above or below the 112-line view are projected and clipped instead of culled: correct, a little wasted time (F14: z·7/32).
- **`src/dash.asm`:** `DINIT` (clear the dashboard of both buffers, draw the frame once into A, copy it to B; keeps `DRAWBUF`), `DASH` (update `DRAWBUF`'s dashboard). `flight.asm` gains only the two calls (`DINIT` after `FLINIT`, `DASH` between `STEPF` and `FLIP`: 6 bytes, F5 now 1,462). Contents:
  - **Bars** SH / EN / SP (left, after 2-char labels): 4 lines, 0–63 px from x 16; shield/energy 0–255 ÷ 4, speed × 1.5. Per buffer the drawn length is kept: a change inks the growth or papers the shrink (`HSPAN`), nothing else.
  - **Scanner** (Elite's SCAN): per slot, from the high bytes h of the 16-bit position words (shown only when the 24-bit coordinate is within ±16,383, i.e. F5's whole range): x = 128 + hx − hx/4 (±48, even), base = 128 − clamp(hz/4, ±14) on the ellipse plane, head = clamp(base − hy/4, 114..143); 2×2 head, 1-px stick between base and head. Static 45° view V from the centre.
  - **RL / DC markers** (right): 2×4 at 208 + roll/4, 208 + pitch/2 (±12 px, even x), over a static track line.
  - **Compass** (circle r 12 at (240,128)): |x|,|y|,|z| of the target's 24-bit position scaled alike to ≤ 63, len = ⌊√Σ⌋, dot offset = c·10/len; 2×2 in front, 1×2 behind. Recomputed only when the raw position changes, and the sqrt/divides only when the scaled vector changes.
  - Markers, compass dot and blips are **EOR objects**: per buffer the last-drawn (x, row, rows/base) is kept; a change EORs the old one off and the new one on, so the frame under them (ellipse, V, tracks) is restored exactly. Text labels from the ROM font (EOR, drawn once).
- **Interfaces for other features:** `DENRG`, `DSHLD` ($AC00/1, 0–255) are inputs for F8 (`DINIT` sets 255 as a placeholder). `DCPTR` ($AC02) points at the compass target: a block with 24-bit `S_X`/`S_Y`/`S_Z` at +0 and `S_TYPE` at +29 ($FF = show nothing), 0 = none. **Stub: `DINIT` points it at slot 0** (so in M2 the compass follows whichever ship is in slot 0); F7 sets it to the planet after `DINIT`. Workspace used: $AC00–$AC7F (inputs, compass work, 2 × 32 bytes per-buffer state).
- **Tests** (`tools/test_dash.py`, ≈ 1 min, both INVERT builds; maths, gfx, ship and flight suites also pass at `VIEWH` 112): the frame pixel-exact against a Python model (Bresenham lines, ellipse chords from `SINTAB`, labels EORed from a random stand-in font) and identical in both buffers; 3,000 random sequences on alternating buffers (random ships incl. empty slots, edge values, out-of-range and 24-bit positions; random speed, rates, energy, shield; compass on slots, a 24-bit target, zero vector, none; repeats with nothing changed): after every `DASH` the buffer's dashboard equals frame + bars + every object from the model, and the view rows are untouched; placement table for ships at known positions; 400 `STEPF` + `DASH` updates with flipping and random keys: `STEPF` never writes into the dashboard; no writes outside the dashboard of `DRAWBUF`, $AC00 page, SMC and stack. `--png` writes bars at min/mid/max with ships, both buffers (`build/dash.png`).
- **T-states** (`DASH`, excluding CALL):

| Case | Mean | Max | Target |
|---|---|---|---|
| Nothing changed, no ships, compass none | 3,475 | | ≤ 4K |
| Nothing changed, 3 ships, still compass target | 6,212 | 6,215 | **≤ 4K: missed** |
| 3 ships moving (blips redrawn), still compass target | 7,325 | 9,146 | ≤ 10K ✓ |
| 3 ships moving, compass on a moving ship (slot 0 stub) | 12,747 | 14,868 | |
| In flight (`STEPF` + `DASH` loop, 3 ships, stub compass) | 14,162 | 20,755 | |
| Everything changing (random) | 23,479 | 35,350 | |

  Fixed cost ≈ 3.5K (7 object compares, 5 slot checks, 3 bar compares) + ≈ 0.9K per live ship (3 coordinate checks, mapping, compare). A compass recompute is ≈ 5K (24-bit fit ≈ 2.5K, sqrt + 2 divides ≈ 2.4K): every update for a moving ship, rarely for a far planet.
- **Bytes:** frame (DINIT, ellipse by `SIN`/`COS` chords, line and label tables) 255; compass 240 + ≈ 75 in `DASH`; scanner 132; EOR objects and markers 123; bars 48; rest of `DASH` ≈ 130.
- **For the architect:** (1) **Budget: request F6 = 1,050** (32K total then ≈ 5,600 built + remaining budgets). Cuts if needed: compass dot by max-norm instead of Euclidean (dot on a square, ≈ −60 bytes); no compass change detection (≈ −60 bytes, +2.5–5K T every update); no labels (≈ −50); no view V and tracks (−16). (2) **No-change target:** 6.2K with 3 still ships. Options: scan half the slots per update (≈ −1.5K, blips update every 2nd update), or per-slot lookup tables in upper RAM for the mapping (≈ −0.3K per ship, ≈ +40 code bytes to build them). (3) `ship.asm` frustum and the dust spawn band, above. (4) F7: set `DCPTR` to the planet block (needs `S_TYPE` ≠ $FF at +29); the dashboard has no planet or station marker on the scanner beyond the slot blips. (5) **Team check:** `build/f6_m2.p` / `f6_m2_bw.p`: dashboard frame and labels (real ROM font), bars move with speed, markers with O/P/Q/A, blips track the Cobras, compass follows slot 0's ship; no flicker in the dashboard while flying.

### F4d (7 Nov)
- **Timing** (T-states. Ship = DRAWSHIP mean on X2's 664 poses by z band, each pose independent, so face reuse never hits there; STEPF = F5's update, 2 ships at z 400–1,500, speed 20, 4 frames, mean of 4 updates × 12 poses, from `test_flight.py`):

| Step | z < 384 | 384–1k | 1k–3k | 3k–8k | STEPF 2 ships straight | turning | SHIP bytes |
|---|---|---|---|---|---|---|---|
| F4c | 168,564 | 98,131 | 89,859 | 82,035 | 181,739 | 227,288 | 1,832 |
| 1. D10 log projection + table builder | 156,568 | 92,642 | 83,603 | 76,296 | 174,635 | 221,326 | 2,143 |
| 2. + exact face reuse | 160,403 † | 96,596 † | 88,158 † | 80,171 † | **165,497** | **213,013** | **2,458** |

  † every call a miss (independent poses): the full path costs ≈ 6.3K more (slack bytes, storing the cache). In flight (below) the hits outweigh it.
- **1. D10** exactly as X2 built it: per-ship pre-normalisation one bit finer (Zc 256..511, s′ = s − 1), M 128..767, offset = antilog(log\|q\| − log M + 4) with 8.8 logs over 1..511 and the implicit-top-bit antilog (exactly rounded); offsets ≥ 256 px keep RECIP + `PMUL`. Tables LOGLO $AE00, LOGHI $B000, ALOG $B200. **Accuracy on X2's poses: max 1.74 / p99 0.93 px**, identical to X2's D10 (F4c 1.83 / 0.98); against the s.6 matrix 1.35 px max (test_ship set). `LOGM` is one routine (`LOG16`) called from `PROJ` and `LOGC`, to fit the budget: ≈ 2K per ship slower than X2's inline form (≈ +38 bytes to inline).
  - **Table builder `MKLOG`** (≈ 170 bytes, not 60–90): e(k) = 256·2^(k/512) in 9.23 fixed point, e(k+1) = e(k) + e(k)(2^(1/512) − 1), the product by Horner over the 11 set bits of 2^(1/512) − 1 to 32 bits (33-bit intermediate sums). ALOG[g] = e(2g); LOG[i] = 2048 + g for e(2g−1) ≤ i < e(2g+1); lower octaves LOG[2i] − 256. e(k) never comes nearer an integer than 6.2e-4 and the recurrence's error stays below 1e-4, so every entry is exact (`test_ship.py` checks all 767). Shorter recurrences (fewer bits of 2^(1/512) − 1) failed in simulation below 22 bits. ≈ 2.0M T at start (≈ 0.6 s). **`MKRECIP` falls into it**, so no INIT changes (F5/F6 files untouched).
- **2. Exact face reuse.** Face cache per slot at `DSCACHE + $900` (**$B300–$B4F8, 5 × 101, provisional: please allocate**), so F5's slot stride carries over and F5 needs no change; `MKRECIP` clears it. Contents: blueprint, NE, e, W (bytes), one byte per face (side in bit 7, slack \|n·W + d>>e\| in 64ths, capped at 127), then NEED and the edge list (80). On re-projection, if blueprint, NE (level of detail) and e match: bound = 60·(\|ΔWx\|+\|ΔWy\|+\|ΔWz\|) against the cached W; a face whose slack exceeds the bound keeps its side (exact, \|n\| components ≤ 60); the others are re-tested. If none changes side, NEED and the edge list come back from the cache (the reference W stays); if one does, VIS is still right, the edges are re-listed, and the cache is marked stale so the next re-projection tests every face and refreshes it. Faces per blueprint ≤ 14 (`mkblue.py` asserts; Coriolis 14).
  - A single global test (bound < smallest slack of all faces) was tried first: 18–33% hits, about break-even, because some face is nearly always near edge-on. Storing only the edge list and rebuilding NEED was also tried: slower on hits and over budget.
  - **Flight sequences** (`test_ship.py`: 12 starts × 16 updates of 5 frames each, F5's schedule of every 1st / 2nd / 4th update by z (2nd while turning), we fly 25 units/update, the ship 12 along its nose; rolling 0.117 rad/update = F5's full roll; hard turn adds 0.059 pitch; Cobra; every re-projection bit-exact against the model):

| Sequence | Hits | Saved per hit | Mean DRAWSHIP | Every face tested | ≈ vs D10 only |
|---|---|---|---|---|---|
| Straight | 73 of 103 (71%) | 13,861 | 101,551 | 111,730 | −3.9K |
| Rolling | 63 of 90 (70%) | 14,377 | 94,535 | 104,863 | −4.0K |
| Hard turn | 31 of 56 (55%) | 15,490 | 109,390 | 118,098 | −2.4K |

  ("vs D10 only" = mean − (every-face mean − 6.3K overhead).) STEPF with 2 ships gains ≈ 9K straight, 8K turning on top of step 1.
- **3. C mirror pairs: not built.** F7's Coriolis is now committed (16 vertices, mirror-symmetric in x), so it is unblocked, but SHIP is 2,458 bytes against the 2,470 the build enforces (the spec text says 2,400; F4 1,400 + 400 + 100 + 570 = 2,470) and C needs ≈ +250 (≈ −0.3K per vertex, exact). **Decision needed:** raise F4 to ≈ 2,720, or trade: inline `LOGM` is worth more per byte (+38 bytes, ≈ −2K per ship).
- **Tests:** `test_ship.py` (both INVERT builds; Cobra and `--type 1` Coriolis; 1,500 random + 64 demo poses, edge cases, cache redraw, EOR round trip, demo STEP, the flight sequences above): bit-exact against the updated model (D10 `logm`/`logc` written from the code, incl. M ≥ 512 and the off-screen `PMUL` path), all log/antilog entries checked, 0 of 12,155 back faces wrong beyond 3% edge-on. `test_flight.py`: passes (3 lines added to allow the face-cache area), `test_gfx`, `test_maths` pass.
- **Team check:** `elite81.p` (flight) and `demo.p` should look as before (the log projection moves some vertices by a pixel).

- **Steps 3 and after (7 Nov, approved: inline `LOGM`, then C, then the frustum fix).** Timing on HEAD after F6 (view 112 lines), same method as above (X2's 664 poses, every pose a face-cache miss; STEPF 2 ships):

| Step | z < 384 | 384–1k | 1k–3k | 3k–8k | STEPF straight | turning | SHIP bytes |
|---|---|---|---|---|---|---|---|
| Steps 1–2 (HEAD, 112 lines) | 161,669 | 98,326 | 88,217 | 80,171 | 165,880 | 212,723 | 2,458 |
| a. `LOGM` inline in `LOGC` | 160,706 | 97,783 | 87,664 | 79,656 | 165,223 | 212,100 | 2,502 |
| b. C mirror pairs | 155,576 | 94,816 | 84,496 | 76,987 | 162,009 | 209,119 | 2,665 |
| c. y frustum 7z/32 | 155,660 | 94,900 | 84,580 | 77,071 | **162,114** | **205,048** | **2,684** |

  - **a.** Only ≈ −0.5K per ship, not the −2K I estimated: the earlier gap came from elsewhere. Kept (approved, +44 bytes). `LOG16` stays for M.
  - **b.** `mkblue.py` reorders every blueprint's vertices into mirror pairs (x,y,z), (−x,y,z) first, singles after, renumbers the edges and writes `db NPAIR` after the faces (header unchanged, so readers of NV..detail are unaffected): Cobra 12 pairs + 4 singles, Coriolis 6 + 4. `XVERT` now gives YZ = M·(0,y,z) and AX = M·(x,0,0) per row (the same 9 inline multiplies, one more pop/store per row); a pair with either vertex needed rotates once, then RV = YZ + AX and YZ − AX (m·(−x) is exactly −(m·x) in quarter squares, so every RV is identical to before: bit-exact with the unchanged model); singles take YZ + AX. YZW/AXW reuse PW/WW (free by then); `VROT`/`VADD`/`VSUB`/`VPROJ` replace the inline vertex body. +163 bytes (target ≈ 250): **≈ −3K per ship** (≈ −0.3K per vertex, as X2 measured), −3K on the 2-ship update.
  - **c.** The y test was \|y\| − z/4 (2:1 view); now \|y\| − (z/4 − z/32) = 7z/32, the 112-line view's half-height (`ASSERT VIEWH == 112`). New check in `test_ship.py`: every pose culled by the frustum has no vertex in view (exact geometry; 389 culled poses). Drawn ships cost the same (+0.1K); STEPF turning −4K (ships above/below the view no longer projected and clipped).
- **Totals for F4d:** 2-ship update 181.7K (F4c) → **162.1K straight** (−11%), 227.3K → **205.0K turning** (−10%); a drawn ship −7 to −13K per band before face reuse, and face reuse a further ≈ 2.4–4K per re-projection in flight. SHIP 2,684 of 2,760. Tests (both INVERT builds): `test_ship.py` (Cobra and `--type 1` Coriolis), `test_flight`, `test_dash`, `test_gfx`, `test_maths`: all pass; accuracy on X2's poses still max 1.74 / p99 0.93 px; back faces 0 wrong beyond 3% edge-on.
- **For F7:** `mkblue.py` changed (pairs + `NPAIR` after the faces); branch `f7` should take this version when it merges (its Coriolis data is unchanged; the generated `blueprints.asm` is reordered).
- **Team check:** `elite81.p` (flight) and `demo.p`: ships and station look as before.

### F7 (7 Nov)
- **Over budget: 1,139 bytes against 650**, and the speed targets are missed (below). Code, tests and the build are on branch **`f7`** (one commit on `ae20c21`, i.e. with F4d steps 1–2 and F6 merged; nothing else in it; `sizes.py` would fail `build.sh` on `main`). The **Coriolis blueprint is already on `main`** (`9d1fc4a`: `mkblue.py`, `T_CORIOLIS` = 1, `test_ship.py --type`). Merge = raise F7's budget, then `git merge f7` (fast-forward unless `main` moves).
- **Scale:** 1 unit = 3 Elite units for the system: planet radius **8,192** (Elite 24,576; a power of two, so the projected radius is a shift), station **21,845** from the planet's centre (Elite 65,536), sun radius 65,536. Ships keep their blueprint scale (Cobra ≈ Elite/2.36; Coriolis Elite/2.58, the largest that fits \|c\| ≤ 62, radius 88). Start: station at z 2,000 with its slot (nose) facing the planet at z 23,845 (r 88 px), sun at (−400,000, 150,000, 1,000,000) (r 16, up-left).
- **`src/planet.asm`** (workspace $AD00–$ADC0): `PLINIT` (F7 is idle until it is called, `PLON` = 0, so the other harnesses are unaffected), `PLMOVE` (after F5's ship loop), `PLDRAW` (after F5's box clears, before the ships).
  - **Workspace** ($AD00–$ADC0): planet x,y,z at $AD00 with a 0 at +29 (`PLTYP`), so it is a valid compass block: **`PLINIT` (called by `FLY` after `DINIT`) points F6's `DCPTR` at the planet**; sun $AD09; `PLON` $AD12, `STPTR` $AD13, `PLSAFE` $AD15; station block $AD1E; boxes $AD42; work to $AD66; `r·cos` table $AD80–$ADC0.
  - **24-bit path:** `SHEAR` gets a mode `USH` = $81 (24-bit (HL) += B × 24-bit (DE) / 256 = B·(v>>8) + round(B·(v&254)/256), F7's `SH24X`, within 1 unit of exact), so planet and sun rotate with F5's own `ROT2`, and the far station with F5's `ROTPL` (its position immediate patched to $81 via label `RPM`). F5 changes: 3 calls, the `RPM` label, `rrca / jp c,SH24X` in `SHEAR` (+13 bytes, F5 1,475 of 1,500; ships' exact path +14 T per shear).
  - **Station:** a full ship block. While within ±16,383 in every axis it lives in a **free ship slot** (copied in, that slot's F4c cache invalidated), so F5 moves, tidies, draws, caches and schedules it like a ship; when F5 drops it at range it is copied back (sign bytes rebuilt from the exact 16-bit words); further out F7 rotates and moves it (24-bit). Spins about its nose (2·frames/256 rad per update: one turn in 16 s); tidied every 32 updates. **Safe zone: `PLSAFE` = 1 while it is in a slot.** No free slot: it stays a record (not drawn) that update.
  - **Projection:** z ≥ 4,096; shift x,y,z by j until z < 8,192; 1/z from F4's `RECIP[z>>5]` (≈ 2^27/z); sx = 128 + x·R >> 19 (`MUL1616`), sy alike, r = R >> (19 − log2 R + j), rounded; drawn if r < 256 and the circle touches the view. Accuracy: centre within 1.1 px of 256x/z, radius within 0.5 px + 0.4%.
  - **Planet:** polygon of 8 / 16 / 32 sides (r < 8 / 40 / else; sagitta ≤ 0.8 px), r·cos from `SINTAB` for one quadrant (corrected for its 127 scale), the rest by 90° turns, `LINE16`. Drawn pixels within 1.5 px of the true circle. No meridian/equator (no bytes).
  - **Sun:** filled disc, midpoint circle, one `HSPAN` per row (rows clipped, x by `RANGE`).
  - Erase: per buffer, each body's box from two updates ago is cleared (`CLRBOX`), as ships.
- **`gfx.asm`:** `HSPAN`'s middle bytes run `APPLY` inline (GMODE patches two more bytes): 100 px **1,416 → 836 T**, all modes (+19 bytes, F2 890 of 900).
- **Tests** (`tools/test_planet.py`, ≈ 20 s; maths, gfx, ship (both blueprints), flight and dash suites also pass, both INVERT builds, view 112): bit-exact models of `SH24X` (4,000 cases), `PLMOVE` (400 random states: bodies, far station, spin, station in a slot) and `PLDRAW` (700 cases incl. behind, off-view, clipped, every size; projection, box, polygon through the CLIP + Bresenham models, disc spans); two draws into one buffer leave only the second (boxes cover everything drawn); hand-off: entry into the first free slot with its cache invalidated and others untouched, exit with stale sign bytes rebuilt, re-entry at ±16,383, no free slot; 10,000 frames of `STEPF` with spawning and turning: station axes \|len−1\| ≤ 0.9%, \|dot\| ≤ 0.9%; no writes outside F5/F4c/F7 workspaces, SMC, screen and stack. `--png` (`build/planet.png`): planet at 5 distances, sun 3 ways (clipped), 10 updates flying from the start view. `test_ship.py --type 1`: Coriolis `DRAWSHIP` bit-exact, 0 of 12,852 back faces wrong, cache never full, 98–140K T re-projected (all 12 hull vertices usually needed).
- **T-states** (`PLDRAW`, clear old box + project + draw, centred; nothing visible 1K):

| r (px) | 4 | 8 | 16 | 32 | 64 | 96 |
|---|---|---|---|---|---|---|
| Planet | 25,279 | 41,811 | 47,858 | 60,887 | 124,733 | 127,042 |
| Sun | 19,211 | 24,979 | 42,862 | 87,396 | 192,352 | 256,728 |

  Planet: projection ≈ 5–6K; `r·cos` table 2–6K; then per side ≈ 1.9K fixed (point ≈ 0.4K, `CLIP` trivial accept ≈ 0.5K, `LINE` setup ≈ 0.4K, copies) + pixels; box clear 1K (r 8) → 42K (r 96). Sun: ≈ 1.2K per row (2 `RANGE`, `HSPAN` setup, middles 42 T/byte) plus the box. `PLMOVE`: 4.4K straight, 16.5K turning (station in a slot); 5.8K / 31.7K with the station far (ROTPL on its axes). **Whole update at the start view, straight: ≈ 226K T** (≈ 10 frames, ≈ 5 updates/s) of which F7 ≈ 208K (planet ≈ 127K, sun ≈ 43K, station ≈ 100K on its re-projection updates with F4d, cache redraws between).
- **Bytes:** move (`PLMOVE` with hand-off ≈ 140, spin, dz; `ZSUB`, `PLR`, `RNG`, `SH24X`) ≈ 375; projection (`PPROJ`, `R19`, `RANGE`) 264; planet polygon 183; sun disc ≈ 160; init 100 (27 of it start positions); boxes and dispatch ≈ 58.
- **For the architect:** (1) **Budget:** request **F7 = 1,150**. Cuts if needed: sun as an outline (reuse the polygon, no disc or spans: ≈ −160 bytes, and cheaper); no spin (−35, then no tidy needed for the far station either: −10 more); one polygon size (≈ −12). The 24-bit path, hand-off and projection are the spec. (2) **Speed** (the targets assumed a small planet; the start view puts an r 88 planet behind the station, the most expensive case), in order of gain:
  1. **Hold an unchanged planet:** when this buffer's (sx, sy, r) is unchanged, skip both its clear and draw (straight flight changes r by < 1 px for many updates). Needs a redraw if a cleared ship box or an erased dust dot crossed the outline (or accept dust holes until it moves). ≈ +40 bytes; start view −135K → ≈ 2K while flying straight.
  2. **Sun span heap per buffer** (Elite's SUN): keep each row's span per buffer and ink/paper only the difference; steady sun ≈ 2–3K whatever its size. ≈ +100 bytes, 2 × 112 × 2 bytes from the §6b pool; same repair rule as 1.
  3. **On-screen polygon fast path** (8-bit points, `LINE` direct, no `CLIP`): ≈ +40 bytes, −0.6K per side (−5 to −20K for r 8–40).
  4. Big box clears (planet r ≥ 64 ≈ 30–42K): F14's PUSH band for wide `CLRBOX` (≈ 2.2× faster), or clear only the outline's byte runs per row.
  5. Coriolis re-projection (98–140K): F4d's D10/C apply (the station is mirror-symmetric); it is held 3 updates in 4 at z ≥ 1,536 like any ship.
  (3) **Compass:** done as specified (`DCPTR` → planet, `S_TYPE` 0 at +29). (4) The station counts against F5's `MAXSH`, so only 2 Cobras spawn while it is near (M2 placeholder; F8 owns spawning). `DRAWSHIP` does not draw it within 2r = 176 (F12 docking must handle that range). (5) **Team check:** `build/f7.p` / `f7_bw.p` (branch `f7`: M2 flight, dashboard, F7): station spinning ahead, planet circle behind it, sun up-left; fly at and past the station and around it (compass dot follows the planet); turn until the planet is clipped at the edges; it should stay round and the sun filled, with no leftover pixels or flicker; expect ≈ 5 updates/s in the start view.

### F7b (7 Nov)
- **Over budget: F7 total 1,537 bytes against 1,330**, plus **two departures from the spec** that need the architect's yes: dust is now drawn and erased in **EOR** (an F5 change, +5 bytes, F5 1,480 of 1,500), and the **sun span heap is not used** (measured slower than repainting). Code, tests and builds on branch **`f7b`** (one commit on `2bd7d3c`; `sizes.py` would fail on `main`). F8 is editing `flight.asm` in the working tree: the EOR change is two `ld a,GM_EOR / call GMODE` lines, one replacing `GM_PAPER` before the dust erase, one added before the dust draw.
- **Hold:** per buffer and body the drawn (sx, sy, r, box) is kept (`BST`, 14-byte records at $B600); each update both bodies are projected into `NEWS` (≈ 5–6K each) and a body is redrawn only if sx, sy or r changed or it was **damaged** in that buffer. Damage = a box cleared over its drawing this update: `PLDMG` (B..D x, C..E y; whole bytes in x), run by `PLDRAW` over F5's cleared ship boxes and **callable by F8** for anything else it clears before `PLDRAW` (explosions, laser lines). Order: planet damaged → clear its old box (a damage to the sun); sun damaged → clear its old box, draw it (old and new areas are a damage to the planet); planet damaged → draw it. A moved body is marked damaged, so one rule covers both.
- **Why the spec's dust test was not enough, and EOR dust:** the start view puts the station and most of the dust inside the planet's box. With rectangle/point tests the planet was "damaged" nearly every update and the start view got slower (226K → 243K). Two fixes, both built: (1) the planet's record carries an **inner box** (half-side r − r/4 − r/16 − 2 < 0.69r − 2) that no outline pixel is in (every polygon pixel is ≥ r − 1.8 from the centre), and clears inside it are no damage: covers the station in front of the planet; (2) a precise ring test for dust would still fail ≈ 63% of updates (≈ 8% of the view is within 2 px of an r 88 ring, 12 dots), so **dust is EOR**: nothing touches a buffer between its dust draw (last in the update) and its dust erase (first, two updates later), so an EOR erase restores exactly what was under the dot and dust never damages anything (and `PLDRAW` needs no dust scan). Visible change: a dust dot over the sun or a line shows as a dark dot. `test_flight.py` passes unchanged (its dust pixel check is on a blank screen).
- **Sun span heap: built, measured, dropped.** Per-row difference (paper old − new, ink new − old; and an EOR symmetric-difference version) costs two span calculations and two `HSPAN` setups per row whatever the spans' size, more than one full span: moved sun r 16 / 32 / 64 = 87K / 155K / 257K against 43K / 87K / 209K repainting (F7). What is kept: the sun is held, or its old box cleared and one span per row drawn from a half-width table built by the midpoint circle (`GEN`, $B500–$B5FF; every |dy| gets one width, checked for all r).
- **Polygon fast path:** a side whose ends are all on screen (the whole polygon inside the view) goes to `LINE` on the low bytes, no `CLIP`: **−8.9K per moved planet**, r 8–39 (16 sides).
- **Radius:** r 0 and 255 are now "not drawn" (r < 0.5 px, or skimming the surface), which keeps the records' $FF marks unambiguous.
- **T-states** (`STEPF`, 4 frames per update, no spawning; start view = station at z 2,000 in front of the r 88 planet, sun r 16):

| Start view | F7 | F7b as specced (box/point dust test) | **F7b (EOR dust)** |
|---|---|---|---|
| Still | 226,031 | 242,591 | **73,768** |
| Flying straight, speed 20 | 249,732 | 266,625 | **129,503** |
| Rolling | 238,259 | 253,063 | **155,821** |

  `PLDRAW`, centred: held 11–13K (projection of both bodies + damage tests); moved 2 px: planet r 4 / 16 / 32 / 96 = 27K / 45K / 59K / 134K (F7 25K / 48K / 61K / 127K), sun r 4 / 16 / 32 / 64 = 24K / 52K / 99K / 206K (F7 19K / 43K / 87K / 192K). A moved body costs ≈ 2–6K more than in F7 (the other body's projection, damage tests, state); a held one ≈ 11K instead of a full repaint. While rolling the planet's centre stays put, so it is held; flying straight its r changes by 1 px every ≈ 7 of a buffer's updates.
- **Tests** (`tools/test_planet.py`, all earlier checks kept): the 700-case `PLDRAW` pixel test (every draw must equal the model of the new bodies, whatever was held); **lockstep: 700 `STEPF` updates in two scenes (start view; sun over the planet with the station in front), with spawning, random keys, turning and speed changes, identical in every update's buffer to a run that forces both bodies to repaint every update**; `PLDMG` from outside: a cleared box across the ring forces a redraw and the result equals the model, one inside the inner box holds. All suites pass in both builds (maths, gfx, ship both blueprints, flight, dash, planet).
- **Bytes** (F7 1,139 → 1,537): hold, records and damage ≈ +290 (`PLDMG` with inner-box test 77, inner box in `PPROJ` ≈ 49, `PMARK`, `DMG`, `BSTB`, `INV2`, `CLRD`/`LDBOX`, the order in `PLDRAW`); sun rows by table ≈ −30 against F7's disc; polygon fast path 58; r checks 7.
- **For the architect:** (1) **Accept EOR dust** (F5 +5 bytes)? Without it hold barely works in the start view (dust is everywhere in the planet's box); with it, dust also stops costing anything to repair later (F8's explosions excepted, which must call `PLDMG`). (2) **Budget: request F7 = 1,540.** Possible cuts: the polygon fast path (−58 bytes, +8.9K per moved medium planet); nothing else I'd cut (the inner box is what makes hold work with the station in front). (3) Span heap dropped for speed (above). (4) **F8:** anything F8 clears or un-plots in `DRAWBUF` before `PLDRAW` (explosion boxes not in F5's ship boxes, laser lines) must be passed to `PLDMG`, else a held planet or sun keeps a hole until it moves. (5) **Team check:** `build/f7b.p` / `f7b_bw.p`: start view still and flying straight should feel clearly faster than `f7.p`; no holes in the planet or sun when ships, the station or dust pass over them; no leftovers; dust over the sun shows dark.

### F8 (7 Nov)
Branch `f8`. New `src/combat.asm` (COMBAT 1,296 of 1,300); `mkblue.py` adds **Sidewinder** (10 v, 15 e, 7 f, r 30) and **Viper** (13 v, 18 e, 7 f, r 30) from Elite's hull vertices at the Cobra's scale: faces and hull edges come from an exact integer convex hull (coplanar faces merged, Euler-checked), engines are detail on the back face (BLUE 842 of 1,500). `test_ship.py --type 2/3` pass bit-exact.
- **Hooks in F5 (+21 bytes, FLIGHT 1,496 of 1,500):** FLY calls `CBINIT` (which ends in `PLINIT`) and `CBUPD` (which ends in `DASH`) in place of those two calls; the spawner calls `CBSPN` before copying the template; `LASOFF` after the dust erase (paper mode, before the box clears); the draw loop sends an exploding slot (S_EXPL 1..$80) to `EXPDRAW` instead of `DRAWSHIP`/`DRAWCACHE`. `test_flight.py`'s spawn test now counts all three types.
- **Ship spare bytes:** S_EXPL (+30, must follow S_TYPE), S_ENRG, S_ROLE (0 trader), S_LCD, S_SEED. FLINIT's $FF and the station's 0 both mean "not exploding". The station never takes part.
- **Laser:** M, every 8 frames, 24 damage. Hit = every live ship whose box drawn **this update** (UBOX) touches the view centre ±2 px (Elite-like; a ship behind another in the crosshairs is hit too: the nearest-only version cost 38 bytes). The two lines are erased from their buffer by `LASOFF` in that buffer's next STEPF, in paper, before anything is redrawn. Per-buffer flag at `CBWS + DRAWBUF` ($B780 / $B792). **F7b note:** a held planet/sun under the laser lines must be redrawn when that flag is set for the buffer.
- **Explosion:** the slot stays (F5 moves it); cloud of 16 dots, radius 2·S_EXPL+8 units projected (z normalised to 32768..65535, 3 DIVS; centre and radius within 1 px of 256 v/z), box = centre ± radius clipped, so F5's box clears erase it in both buffers (test: both buffers identical to a run without the ship afterwards). Slot freed after 48 frames.
- **Tactics:** hostile ships yaw and pitch (no roll) toward us at 2·UFR/128 rad per update, dead zone c/8 (≈ 7° per axis); attack speed per type; flee (turn away) below ¼ energy or within 512 units, so passes repeat; fire (12 damage, every 32 frames) when aligned, within 3,072 units and not in the safe zone. Test: 60/60 random starts aligned within 11°, median 19 updates; axes stay within 0.6% without TIDY.
- **Collisions:** max(|x|,|y|,|z|) < max(2r, 64) (Cobra 114, others 64): the ship dies, we take 64. Station excluded (F12).
- **Us:** OUCH takes damage from DSHLD first, then DENRG; recharge shields +UFR, energy +1 per update; DENRG 0 → `DEAD`: GAME OVER in the view for 3 s, then `jp FLY` (restarts everything; F12 replaces this).
- **Spawning:** safe zone (PLSAFE): Cobra traders only; else ¼ each Cobra trader / Cobra pirate / Sidewinder / Viper. F5's MAXSH 3 still counts the station and explosions.
- **AY:** detected at ZON X / ZXpand+ ports (select $CF, data $0F, read $CF: reg 2 written and read back); silent otherwise (tested with and without a fake AY). Laser zap, explosion and hit noises. **Team check:** whether the real ZXpand+ answers the read; if not, the game is simply silent.
- **T-states** (4-frame updates, ships at z 400–1,500 attacking, M held, planet off): STEPF + CBUPD (incl. DASH) = 0: 47.7K, 1: 120.7K, 2: 175.1K (7.6 frames, ≈ 6 updates/s), 3: 235.8K (10.3 frames, ≈ 4.5/s). CBUPD ≈ 19K base (DASH, crosshair, laser) + ≈ 14K per attacker. Explosion ≈ 13K per update.
- **Open / for the architect:** FLIGHT has 4 bytes left; COMBAT 4. `LASOFF` sets paper mode itself, so it still works if F7b's EOR dust lands (merge note: keep `call LASOFF` after the dust erase, before the box clears). Two PLAN commits meant for `main` (642cb4a, 71efa78) were made while `f8` was checked out in the shared folder, so they are on `f8`, not `main`; merging `f8` brings them. Not built: enemy laser lines (only the shield bar shows hits), missiles/ECM (phase 2), police reaction to shooting the station. Emulator team check needed: a playable dogfight.

### P1 (8 Nov)
On `main`. **Profiler:** `tools/prof.py` runs STEPF + CBUPD (and FLIPW's work) instruction by instruction with a shadow call stack: T by phase, call site, label and routine (`--sites`, `--phase PH[,SITE]`), `--cats` (the categories below), `--table` (before/after). FRAMES ticks with emulated time, so a FLIP that works past the tick, and the frames each update really takes, are modelled. Scenarios (8 random starts each, schedule phase random, 4 measured updates after 3): `start` (start view, still), `startfly` (start view, speed 20), `dog` (2 attackers at z 400–1,500, M held), `dogturn` (the same, P held, ships near the centre so they stay in view), `att3turn` (3 attackers, P held), `far` (3 traders at z 2,000–5,000); `…nf` = the same without firing.

**Before / after** (T per update incl. work in FLIP's wait; frames as shown on screen):

| Scenario | before T | frames | upd/s | after T | frames | upd/s |
|---|---|---|---|---|---|---|
| start view, still | 83.6K | 4.53 | 11.0 | 83.1K | 4.50 | 11.1 |
| start view, flying | 174.7K | 8.38 | 6.0 | 142.2K | 6.29 | **8.0** |
| 2-ship dogfight, straight | 180.6K | 8.53 | 5.9 | 162.4K | 7.09 | **7.1** |
| 2-ship dogfight, turning | 215.0K | 9.84 | 5.1 | 183.8K | 8.04 | **6.2** (target 7) |
| 3 attackers, turning | 275.6K | 12.62 | 4.0 | 238.6K | 10.41 | **4.8** (target 5) |
| far ships only | 115.0K | 5.44 | 9.2 | 110.4K | 5.22 | 9.6 |
| 2-ship turning, not firing | 193.7K | 8.91 | 5.6 | 172.9K | 7.56 | 6.6 |
| 3 attackers turning, not firing | 254.3K | 11.66 | 4.3 | 227.7K | 9.94 | **5.0** |

**Where an update goes** (`prof.py --cats`, T; frames × 22,909):

| T per update | dog before | after | dogturn before | after | att3turn before | after |
|---|---|---|---|---|---|---|
| dust | 32.8K | 27.0K | 48.0K | 34.6K | 48.0K | 34.6K |
| lines (ships, incl. cache redraws) | 28.9K | 28.9K | 29.6K | 29.6K | 39.8K | 39.7K |
| vertices | 22.8K | 22.7K | 24.8K | 24.8K | 35.2K | 35.2K |
| faces, edges | 17.5K | 17.5K | 19.8K | 19.8K | 26.2K | 26.2K |
| ship other (set-up, cache) | 8.4K | 8.4K | 8.9K | 8.9K | 12.6K | 12.6K |
| flight model, keys | 12.9K | 13.1K | 25.4K | 22.8K | 35.1K | 31.1K |
| combat: tactics etc. | 27.9K | 22.6K | 26.1K | 21.5K | 37.7K | 30.6K |
| combat: laser, crosshair lines | 23.0K | 13.0K | 23.0K | 13.0K | 23.0K | 13.0K |
| DASH | 6.1K | 6.1K | 6.4K | 6.3K | 7.2K | 7.0K |
| box clears | 3.6K | 3.6K | 3.8K | 3.8K | 4.8K | 4.8K |
| TIDY (average) | 2.1K | 1.9K | 0 | 0 | 8.5K | 5.5K |
| FLIP wait (idle) | 14.4K | 0 | 10.5K | 0.8K | 14.1K | 0 |
| **total** | 200.5K | 165.0K | 226.2K | 185.9K | 292.1K | 240.4K |

Start view flying: planet 93.7K → 61.8K: with fewer frames per update the planet moves less than a pixel more often and F7b holds it.

**Built, in order of T saved per byte:**
1. **Work in FLIP's wait (F5 `FLIPW`, F8 `CBIDLE`, +~90 bytes):** FLY calls `FLIPW` instead of `FLIP`: it shows the buffer from the next frame as before, then runs logic that draws nothing — **F8's tactics** (`TACT` for the ships CBUPD marked in `CPEND`, `CBWS+40`) and **TIDY steps** — and only then waits for the tick, or carries straight on if it has passed. The half frame FLIP used to waste per update (≈ 10–14K) is now used: ≈ −0.6 to −0.8 frames per combat update. Consequences: damage from enemy fire and collisions shows in the next update's DASH, and a death is found by the next CBUPD (one update later); tests call `CBIDLE` after `CBUPD` (`test_combat.py`'s `cb()`), and the death test runs one more CBUPD.
2. **TIDY queued and split (F5 `TIDYW`, `TSTEP`; F7's station too):** STEPF and PLMOVE queue a slot bit in `UTQ` (bit 7 = the station) instead of calling TIDY; `TIDYW` does one Gram-Schmidt step (one TTAB pair, ≤ 6.4K) per call, FLIPW at least one per update, two while others wait (so each slot's interval stays as before), more until the tick. **Removes TIDY's 34K spike** (1.5 frames, every 10–16 updates in a turning fight). `TIDY` = 6 × `TSTEP`, bit-exact as before; new test: queued TIDYW = TIDY. New variables `UTQ`, `UTC`, `UTK` = `UVARS+33..35` (FLYWS is now full to $A8FF).
3. **`ROT2Q` (F5, +~110 bytes):** ROT2 for the rounded-high-byte mode (ship axes in ROTPL, F8's TURN, F7's station spin) with values in the alternate set and inline quarter squares (QMI): ROT2W 1,190 → 720 T, bit-exact (s = 2t for every caller; every product within QMI's exact range, bounds in the header; tested over the callers' ranges). ≈ −13K turning.
4. **LASOFF keeps the laser when CBUPD fires again (F8, +15 bytes):** with M held and the cooldown done, the paper erase and CBUPD's identical ink redraw were 10.5K of waste (plus a repaint of any held planet); now only the redraw runs, which also restores whatever the box clears and dust cut. −10K per firing update.
5. **Dust:** zoom inline with MULS (no SHEAR: −6K flying), and the dust roll as **two shears** (area-preserving, a rotation to first order: −2.4K turning; `ROT2Q`'s dust mode, switched by STEPF around the dust loop). Dust outputs other than the roll are unchanged; the dust tests are property tests and pass.
6. **TACT's dot products by QMI** (exact: |CV| ≤ 63, axis high bytes ≤ 65; −0.5K per attacker).

**Fixed (bug):** STEPF leaves GMODE at EOR (F7b's dust) and CBUPD drew the **laser and crosshair in EOR**: with nothing over the centre the crosshair was on for two updates and off for two. CBUPD now sets ink first; `test_combat.py` checks the crosshair in every update. Also `test_dash.py` lacked `import _vendorpath` (it only ran where z80 was pip-installed).

**Evaluated, not built:**
- **9-bit quarter squares:** no gain. MULS averages 115 T and is almost always on its fast path; a full-range table multiply is ≈ 116–123 T inline (the 9-bit index costs what the overflow test costs). Inline QMI where operands are provably in range (3, 6 above) is the better tool.
- **Row-address table for ADDR:** ADDR is 87 T with the rrca trick; a table version with DRAWBUF's base is ≈ 81 T. ≈ 0.3K per update: not worth 288 bytes of table.
- **x-major y-step inline:** needs 3 SMC stores × 8 blocks per line or a spare register; per-pixel `jr nc` costs more than the `call c` it replaces. No gain (agrees with X1).
- **PUSH band for wide CLRBOX:** box clears are 2% of a combat update; the ROM NMI pushes below SP while SP points into the buffer, so a band would need guard handling at its ends. Not worth it now (start view: planet box clears ≈ 10K would gain ≈ 5K).
- **Split WRX dashboard (from ELEET06):** DASH is 3–6% (5.5–7.8K); a fixed dashboard buffer could save only the half drawn twice (≈ 2–3K) against new driver code and a timing re-test. **Not adopted** (the spec's condition: only if the profile says DASH matters).
- **DASH half-slot scan:** ≤ 1.5K, halves the blip update rate. Not built.
- **W by QMI with P fitted to 63:** −1.5K but halves the face-normal precision. Not built.
- **Laser by precompiled stamps/code:** a table of (address, mask) is slower than Bresenham's ≈ 30 T/px here; generated code would need ≈ 1–4K of RAM below $8000. Not built.

**Why the targets are missed, and the options (for the architect / user):** what is left is spread thin: ship drawing (lines 30–40K, vertices 25–35K, faces 20–26K: X1/X2/F4d already took the cheap wins), dust ≈ 35K, tactics ≈ 10K per attacker. Measured options:
- **NDUST 12 → 8: −12K** (0 bytes; ELEET06 has 8): 2-ship turning → ≈ 6.6 updates/s, 3 attackers ≈ 5.0.
- **Not firing** saves ≈ 11K (laser draw and crosshair): 3 attackers turning already reach 5.0 without firing; NDUST 8 + not firing ≈ 7 for 2 ships.
- A **shorter laser beam** (e.g. ¾ length: ≈ −2.5K per firing update) — a look-and-feel choice for F8b.
- **Bigger:** ship drawing needs a deeper change (affine projection for far ships, held-ship skip when a buffer already holds the same cached picture), or F8b's 2D transform of cached lines.
- **F8b note:** re-projecting every ship every update while turning (F8b's option 2a) would cost ≈ +50K per update at combat range; option 2b (2D transform of the cache) is the affordable one.

**Bytes:** FLIGHT 1,788 (+287; F5 row raised to 1,790), COMBAT 1,384 (+79; F8 row raised to 1,390 so F8b keeps its +120), PLANET 1,538 (+1). P1 total +367 of +600; 233 left (the code total row is updated). No new tables, no pool memory used.

**Team check (emulator):** `elite81.p`: flight, dogfight, firing (the crosshair must now be steady), the planet start view; FLIPW changes when updates start (they no longer always start on a frame boundary), so watch for tearing or a buffer drawn while shown (there should be none).

### F4e (9 Nov)
**Measured first.** Drawn ships by projected radius ρ = 256 r / z (`prof.py --radii`, % per update):

| scenario | < 2 | 2–3 | 3–4 | 4–6 | 6–8 | 8–12 | > 12 |
|---|---|---|---|---|---|---|---|
| dog | 0 | 0 | 0 | 9 | 12 | 23 | 56 |
| dogturn | 0 | 0 | 0 | 5 | 25 | 13 | 57 |
| att3turn | 0 | 0 | 0 | 3 | 29 | 23 | 45 |
| far | 29 | 17 | 38 | 12 | 4 | 0 | 0 |

(start/startfly: the station only, 8–12 and > 12.)  `DRAWSHIP` cost was flat with radius (`f4e_bands.py`, warm = face cache hits): Cobra 66–73K, Sidewinder 42–48K, Viper 50–56K at every band from 2 to 20 px.

**Built (ship.asm, config.asm):** tier from L = 256 log2 ρ (one `LOG16` of z + `LOGLO/LOGHI[r]`), kept in **`S_TIER` = ship block byte 35** (the last spare; F8 uses +30..+34), hysteresis ×1.125 on every boundary (constants `TOUT1–3`, `THYST` in `config.asm`, to be set by eye):
- **0 full** (ρ ≥ 8; back in at 9): as before, bit-exact.
- **1 outline** (3 ≤ ρ < 8; back at 3.375): faces as before (face cache keyed separately), **silhouette edges only** (`OUTSIL`, edge test patched OR → XOR), vertices by an **affine map** set once per ship (`AFSET`): a = 1024 (m − t·m_z) / z per row and column, where t = the centre's screen offset / 256: first-order perspective, which matters for off-centre ships (zeroth order gave 2.1 px errors). XVERT's z row is skipped (patched RET). In range for the inline multiply when 26 ≤ r ≤ 101 (all ships; asserted by the model).
- **2/3 blob** (ρ < 3; large/small at 2.5): a fixed 6×3 / 4×2 pattern at the projected centre, no rotation (`DSBLOB`, `BLOBP`), drawn through the normal edge/clip loop so box and cache behave.
- **4 dot**: beyond visdist as before, now staying a dot until z < (visdist − 1)·256.

| px band | Cobra before → after | Sidewinder | Viper |
|---|---|---|---|
| 2–3 (blob) | 67.8K → **11.7K** | 42.5K → **11.7K** | 50.6K → **12.2K** |
| 3–4 (outline) | 66.7K → 47.8K | 42.4K → 37.1K | 52.8K → 39.4K |
| 4–6 (outline) | 65.6K → 47.9K | 42.3K → 37.3K | 50.9K → 40.5K |
| 6–8 (outline) | 69.6K → 49.0K | 43.3K → 37.6K | 52.3K → 40.5K |

The outline keeps the fixed costs (prologue ≈ 3.5K, matrix and W ≈ 7K, faces ≈ 4.5K with cache hits, AFSET ≈ 6K); vertices fall from ≈ 3K to ≈ 1.7K each, lines by the dropped interior edges.

**Accuracy** (`f4e_compare.py`, model vs model; the model is bit-exact against the Z80 in `test_ship.py`): outline vertices within **1 px** of the full pipeline's (mean 0.41–0.50); against exact 2.14 geometry max 1.15 px (the full pipeline: 2.06). Pixels differing from the full drawing per pose: affine with every visible edge 6–17 of 14–34; as drawn (silhouette) 8–23; blob 6–9 of 8–11. Crops for eyeballing: `build/f4e_tiers.png` (full | tiered, ρ 10 → 2, Cobra / Sidewinder / Viper).

**Schedule:** tiers ≥ `TRENEW` (= 2: blobs and dots) leave their F4c cache marked full, so F5's loop re-projects them **every update** (no flight.asm change): no distant blob or dot steps any more. Outline ships stay on F5's z-based hold: making them every update (`TRENEW` 1) measured **far 87K → 136K**, dog 152K → 161K, att3turn 223K → 244K, so **F8b's 2D transform still has to cover ships down to 3 px** (outline and full tiers).

**P1 table** (`prof.py --table`, before → after): start 78.3K → 78.6K, startfly 133.1K → 133.2K, dog 153.3K → 152.2K (7.47 → 7.52 upd/s), dogturn 173.3K → 173.2K (6.60), att3turn 227.3K → 223.5K (5.04 → 5.13), **far 101.4K → 86.8K (10.40 → 11.94)**.

**Orientation cache: measured, not built.** Hit rate = full-tier re-projections whose s.6 matrix is unchanged since that slot's last one (`prof.py --ocache`; the s.6 matrix is all the rotated vertices depend on, so this is the exact condition): dog 3%, dogturn 0%, att3turn 0%, start / startfly 12% (the station spins), `midnf` (new: 3 straight traders at z 600–1,500) 50%. At ≈ 10–15K per hit that is ≈ 0 in combat and ≈ 5–7K per mid-range trader (held every 2nd update anyway), against ≈ 100 bytes of code (59 left in F4) and ≈ 1K of pool. **Recommendation: drop it**, or revisit if a later profile is dominated by straight-flying traders. No pool memory requested.

**Not done / for the architect:** (1) the outline still costs ≈ 37–49K: a much cheaper one needs to skip the matrix/W/face work (silhouette as the 2D convex hull of projected hull vertices, or face visibility held across updates); not worth it at 59 bytes. (2) Pre-existing, not tiers: `test_ship.py` with a different random stream found one back-face decision 3.1% edge-on (limit 3%: Cobra at (−431, −268, 1,111)); the suite keeps its old pose stream. (3) `S_TIER` is not cleared on spawn: harmless (the tier settles in one call; hysteresis only). Tests: `test_ship.py` models every tier bit-exact (tier going in drawn at random, tier out, cache count byte), `test_flight.py`'s schedule check follows the tiers; new `tools/f4e_bands.py`, `tools/f4e_compare.py`, `prof.py --radii / --ocache`.

**Team check (emulator):** `elite81.p`: far traders (2,000–7,000 units) and distant attackers while rolling: blobs and dots should now move every update (no stepping); look at the tier boundaries (`TOUT1` 8 px, `TOUT2` 3 px, `TOUT3` 2.5 px, `THYST`) and say where they should be; no ship should flicker between tiers.

### F9 (11 Nov)
**Over budget: GALAXY 710 bytes against 600** (static text 502 of a new `TEXT` budget of 1,200). Code, tests and builds on branch **`f9`** (one commit on `bf5863f`; `main` untouched apart from this file, since `sizes.py` would fail `build.sh` there). Merge = raise F9's budget, then `git merge f9` (shared-file edits are additive: `main.asm` includes and `BUILD_GAL`, `config.asm` `GALWS`, `test.asm` viewer, `sizes.py` `TEXT`, `build.sh`, `README.md`).
- **`src/galaxy.asm`.** `GINIT` (galaxy 1, current = Lave), `SETCUR` (A = system: `CURSYS`, `CURX`/`CURY`), `GSYS` (A = system → record), `GFIRST`/`GNEXT` (walk the galaxy in order), `GDIST` (HL = distance current → record, 0.1 LY), `CHART`, `DATA` (A = system), `SCRN` (clear view, rule on line 9, token from row 0), text: `TXAT` (B column, C row), `TPRINT` (one token byte, recursive), `TSTR` (bytes at HL to `TEND`), `TNUM`/`TNUMD` (decimal, and /10 with one decimal), `TNL`. Galaxy seeds live in the code (`GSEED`, 6 bytes, so phase 2's galactic hyperdrive just rotates them).
- **Generation as Elite** (TT54 twist s0 s1 s2 → s1 s2 s0+s1+s2, 4 per system; TT24/TT25/cpl): x = s1 hi, y = s0 hi, government (s1 lo >> 3) & 7, economy s0 hi & 7 (| 2 for anarchy/feudal), tech (eco ^ 7) + (s1 hi & 3) + ⌈gov/2⌉ (shown +1), population 4 tech + eco + gov + 1, productivity ((eco ^ 7) + 3)(gov + 4) pop · 8, radius 256((s2 hi & 15) + 11) + x, species (TT25), name = 3 pairs (4 if s0 lo bit 6) of s2 hi & 31 (0 = none). Record (`GALWS` +12…+28): `SSEED` (the system's six seed bytes), `SYSX`, `SYSY`, `SGOV`, `SECO`, `STECH` (0-based), `SPOP`, `SNAME` (pair bytes, `TEND`). Productivity, radius and species are computed when printed.
- **Text** (`tools/mktext.py` → `src/text.asm`, generated like the blueprints): byte 0–63 = ZX81 character, 64–95 = one of Elite's 32 name pairs (also used to compress text; "A?" prints "A"), 96–127 = control code, 128–255 = token 0–127 (recursive). Tokens are found by skipping `TEND`s with `CPIR`; controls dispatch through `CTAB` (END, NL, NAME, DIST, ECO, GOV, TECH, POP, SPEC, PROD, RAD), so the whole data screen is one token. **F10–F12 append tokens and controls** in `mktext.py` (and `CTAB`). Lines must be ≤ 32 characters (no wrap: galaxy 1's longest is exactly 32, Xeesenri's "(LARGE YELLOW BUG-EYED LOBSTERS)"; a wrap made those lines print a spurious blank line). ZX81 has no lower case: all text is capitals.
- **Data screen** (Elite's TT25 lines): DATA ON name / DISTANCE x.y LIGHT YEARS / ECONOMY / GOVERNMENT / TECH.LEVEL / POPULATION x.y BILLION / (species) / GROSS PRODUCTIVITY n M CR / AVERAGE RADIUS n KM. Distance as TT111: 4·⌊√(dx² + (⌊\|dy\|/2⌋)²)⌋ with the 16-bit sum's high byte capped at $FF. No goat-soup description (bytes).
- **Short-range chart:** systems with dx −32…31, dy −24…19 round the current system, at x = 128 + 4 dx, y = 64 + 2 dy (Elite's 4:2 scale; our 112-line view is why the window is ±24 rows of y, not Elite's ±38), each a 2 × 2 star (Elite varies the size: bytes) with its name from column x/8 + 1 (or 9 columns left near the right edge), one name per text row: its row, else the row below, else no name (Elite's rule, without the row above). No cross on the current system and no fuel circle: those belong to F11's cursor and range.
- **Tests** (`tools/test_galaxy.py`, ≈ 1 s; `-n 256` checks every data screen): an independent model (written from txtelite/Elite, not from the asm) checked against Elite: first 12 systems Tibedied … Riinus, Lave 7th at (20, 173), rich agricultural, dictatorship, tech 5, 2.5 billion, 7000 M CR, 4116 km, human colonials; Diso, Leesti, Riedquat, Zaonce, Reorte, Orerve present. `GNEXT` bit-exact for all 256 (seeds, record, name), `GSYS`, `GINIT`, `SETCUR`; the token table decodes to `mktext.py`'s text; `DATA` (259 screens incl. the 32-column species) and `CHART` (67 centres) pixel-exact against a model, in both buffers (the other untouched), with a stand-in font of distinct glyphs, so Lave's screen is also read back as text and equals Elite's wording; no writes outside `GALWS`, the view, GFX/MATHS work bytes and the stack. Both INVERT builds; every other suite passes too.
- **T-states:** `GNEXT` 1,434; `GSYS` 0 / 7 / 255 = 1.8K / 12K / 385K (it walks from system 0); `DATA` 0.43M mean (0.65M max) ≈ 19 frames ≈ 0.4 s; `CHART` 0.53M ≈ 23 frames ≈ 0.5 s. Fine for docked screens. If F11's chart cursor needs faster lookups: an x,y table for all 256 systems (512 bytes upper RAM, built once) makes "which system is nearest" a table scan.
- **Bytes** (710): generation 177 (`GNEXT` 104, twist 25), chart 130, printer and screens 163 (`CTAB` 22), numbers 40, species 71, distance 56, productivity 30, eco/gov/tech/pop/radius 43.
- **For the architect:** (1) **Budget: request F9 = 720.** Cuts if needed: species (−71 code, ≈ −110 static: "(HUMAN COLONIALS)" for all), productivity (−30), the chart's name-clash map (≈ −25: names may overlap), distance on the data screen (−3 only: `GDIST` stays for F11). (2) **`GALWS` = $B800–$B832 (51 bytes) taken provisionally** from the §6b pool: seeds, record, current system, text cursor, chart row map. (3) `TEXT` static budget added to `sizes.py` (1,200, ARCHITECTURE §3's figure); 502 used, 698 for F10–F12's words. (4) Free below $8000 on branch `f9`: 2,236 bytes (was 3,448). (5) **Team check:** `build/f9_galaxy.p` / `f9_galaxy_bw.p` (copies of branch `f9`'s `galaxy.p`): starts on Lave's chart; P / O step through the galaxy (hold to repeat), Q chart, A data; text in the real ROM font, names readable, nothing in the dashboard area but the help line. It redraws into the shown buffer (flicker while redrawing is expected in this viewer only).

## Feature specs

### F0 — Toolchain, .P skeleton, harness, size check
- `tools/setup.sh`: clone z00m128/sjasmplus, `make USE_LUA=0`.
- `src/main.asm`: the prototype's `.P` header (system variables at $4009, `1 REM`, `2 RAND USR 16514`, autorun) with a **collapsed D_FILE** (25 × $76). Start code: DI, set SP, loop.
- Headless harness `tools/run.py` (Python Z80 emulator package or equivalent): load the .P image at $4009, call a routine by label from the `.sym` file, read memory, dump the display area to PNG.
- `tools/sizes.py`: per-module sizes from `<MODULE>_START/_END` in the `.sym` file, fails on any budget overrun.
- `make` (or `tools/build.sh`) builds `build/elite81.p` plus `.sym` and `.lst`.
- Accept: builds; loads and autoruns (team check); harness runs a trivial routine and writes a PNG; size check fails when a budget is lowered.

### F1 — WRX display + keyboard
- Port `HR`, `VSHOOK`, `HRLINE` from the prototype into `src/display.asm`; one buffer at $6E00, line count from `config.asm`.
- Keyboard: read all 8 rows each frame (ours, or reuse the ROM's LAST_K from $0220) into an 8-byte buffer; ZXpand+ joystick folded in when present.
- Measure free T-states per frame at 128/144/192 lines (count a busy loop between FRAMES ticks) and record them here.
- Accept: stable test pattern (team check); key buffer test; measured CPU free recorded.

### F2 — Pixels, EOR lines, clipping, text
- **Added 6 Nov (32K):** address the screen through a variable (`DRAWBUF`, high byte of the buffer being drawn), never the `SCREEN` constant directly, so double buffering can be switched on later without touching F2 code.
- EOR plot and line (from prototype `DRAWLINE`, switch OR→XOR, keep the SMC step), fast horizontal span, clip 16-bit endpoints to the view rectangle, clear a line range, ROM-font text.
- Accept: harness PNG test card (all octants, clipped lines, text); drawing every line twice leaves the screen blank; T-states for a 100-pixel line recorded.

### F2b — Ink/paper/EOR modes, CLRBOX, faster lines (6 Nov)
- **Modes:** `LINE`, `LINE16`, `PLOT`, `HSPAN` take a mode — ink (default), paper (erase), EOR — selected per call by SMC so the inner loops cost nothing extra. Polarity (`INVERT`) handled inside `gfx.asm` (masks/opcodes), never by callers. Text keeps its current behaviour.
- **`CLRBOX`:** fill a byte-aligned rectangle of `DRAWBUF` with paper; in: x0, x1, y0, y1 (pixels); fast enough to clear a ship's box every frame (unrolled stores, prototype `CLRUN` style). Record T for a 64×48 box and the full 256×128 view.
- **Faster lines:** speed up shallow (x-major) lines, e.g. accumulate pixels within a byte and store once per byte; target ≈ 2× on near-horizontal lines with no pixel changes (`test_gfx.py` must still pass pixel-exact). Re-measure the T-state table.
- Budget: F2 total 900 bytes. Accept: all existing tests pass in all three modes and both INVERT builds; drawing ink then paper over the same lines leaves the screen blank; CLRBOX exact and never writes outside the box.

### F3 — Maths core
- Quarter-square tables built at start (prototype `MKSQ`), signed 8×8 (`MULS`); add signed 16×8 and 16×16 as F4/F5 need, 16/8 divide, 16-bit sqrt, sine table.
- Accept: harness tests against Python over exhaustive 8-bit / random 16-bit inputs; T-state table.

### F4 — 3D ship pipeline (M1 + gate)
- **32K layout first (6 Nov):** move to the map in ARCHITECTURE §5 — `SCREEN`/`SCREEN_B` = $8000/$9200, `STACKTOP` = $8000, `SQLO` = $A400, reciprocal at $A600, `FREE_HI` = $7F80; `SHOWBUF` (rename `SCRPTR`, keep the 16 T load in `HR`) and `DRAWBUF`, swapped after each completed frame. Re-run the test card in the emulator (team check) before the 3D work.
- Measure the Cobra's edge mix (shallow vs ≈45°) and the draw time with F2b's lines; report whether the 45° slowdown matters (feeds the F14 list).
- Back-buffer erase is decided (ARCHITECTURE §4): ink-mode drawing, clear each ship's bounding box from two frames ago with F2b's `CLRBOX`; keep one box per buffer in the ship block or alongside it. Until F2b lands, develop with EOR and switch over.
- Ship data block (≤ 36 bytes: 24-bit position, 3 × 2.14 orientation vectors, speed, flags), blueprint format (vertices, edges, faces, visibility distance), projection with perspective divide by real Z, back-face culling, clipping via F2, per-ship line heap for EOR erase.
- Reuse the prototype's Cobra data (`gen.py` → `model.inc`) and use `gen.py`'s renderer as the test oracle.
- Perspective: one reciprocal per ship (`DIV16` or a 256-byte reciprocal table in the reserved `MTAB` space, F4's choice), then multiply per vertex. No divide per vertex.
- Matrix × vertex may use the inline unchecked quarter-square multiply where operands are provably in range (ARCHITECTURE §6). Ask the architect if you need any of the 128 workspace bytes at $6D00.
- Accept: harness PNG sequence of a correctly culled rotating Cobra; frame time measured; **memory gate report** (actual vs budget for F0–F4, projected total).

### F4b — Ship drawing speed (6 Nov)
- Goal: meet ARCHITECTURE §6a for one ship: mean over the F4 demo's distances ≤ 40K T per update, far ships ≤ 15K T, worst (screen-filling) ≤ 80K T. Report what each change bought.
- Suggested order (F4's own list): (1) level of detail: per-vertex or per-edge visibility distances in the blueprint format (`mkblue.py`), so detail such as the Cobra's engines and guns drops out with distance; (2) per-ship pre-normalisation: shift the ship's centre once so each vertex is a small offset and skips most normalising shifts; (3) a cheaper projection when the ship is small relative to its distance (e.g. first-order perspective about the centre, or the prototype's 8-bit path), with the exact path kept for close ships; switch on a measured error bound (≤ 1.5 px).
- Constraints: same `DRAWSHIP` interface and box output; F5 is working at the same time in its own module; blueprint format changes go through `mkblue.py` and stay within `BLUE` 1,500. `test_ship.py` stays the oracle (update the model with the code, bit-exact).
- Accept: timing table before/after per change; all tests pass in both builds; emulator team check that the demo looks the same at every distance.

### F4c — Projection cache per slot (7 Nov)
- Split drawing so a slot's projection can be reused: `DRAWSHIP` also writes, to a caller-given cache, the projected points it used and the visible-edge list (with each line's clipped/unclipped form); a new `DRAWCACHE` (HL = cache, DE = box) redraws a cache into `DRAWBUF` in the current mode and returns the same box.
- Cache size per slot: fix the maximum (≤ 102 bytes) in a compact form (e.g. byte coordinates for on-screen points, a flag for clipped edges) and report it. Workspace: $AA00–$ABFF (5 slots), or ask for more.
- Accept: `DRAWCACHE` output bit-identical to the `DRAWSHIP` call that filled the cache (harness, both builds, random poses incl. clipped ones); T-states for `DRAWCACHE` near/far recorded. Budget F4 total 1,900.

### X1 — Experiment: line algorithms (7 Nov)
- Purpose: measure, not ship. Compare four x-major/y-major line routines on real data, so the F14 "faster lines" decision rests on figures.
  - **A. Current** `LINE` (F2b: Bresenham, x-major collects pixels per byte).
  - **B. Mirrored Bresenham:** one error update per pair of pixels, drawing from both ends; the far end's address, mask and collected byte in BC'/DE'/HL' (free, ARCHITECTURE §6). Must give exactly A's pixels (tie-break rule as needed).
  - **C. Run-length slice** for x-major lines (whole runs via a mask table), A's loop or B for the rest. Must give exactly A's pixels.
  - **D. Elite's DDA:** one divide per line for an 8-bit slope, accumulator + carry per pixel (bbcelite.com "Elite's line-drawing algorithm"). Pixels may differ: count differing pixels per line and the worst distance from the true line.
- Data: the 64 F4 demo poses (their visible line lists, from `tools/test_ship.py`'s model), plus random lines by octant and length (5–255 px).
- Rules: work only in `exp/` (e.g. `exp/lines.asm` assembled by its own script, and a harness in `exp/`); **do not change `src/` or the game build**. Ink mode only; one INVERT build is enough.
- Report: per variant — bytes, T per pose (mean/max over the 64), T per pixel by class (shallow / ≈45° / steep / very shallow < 1/8), and pixel exactness. Add the result under Results and a one-line recommendation for F14.

### X2 — Experiment: vertex pipeline (7 Nov)
- Purpose: measure ways to cut F4b's ≈ 3.1K T per vertex (rotation ≈ 0.85K, perspective ≈ 1.0K, normalising ≈ 0.6K, bookkeeping ≈ 0.6K) and the ≈ 21K fixed cost per ship.
  - **A. Current** `DRAWSHIP` vertex path (F4c), as the baseline.
  - **B. Shared products:** per ship, multiply each *distinct* coordinate value by its matrix column once (the Cobra has ≈ 22 distinct values; 18 of 28 vertices share z = −40); each vertex is then 3 three-word additions. Needs an indexed vertex format from `mkblue.py`.
  - **C. Symmetry only:** a ±x vertex pair shares its y and z products (cheaper format change than B; most Elite ships are left–right symmetric).
  - **D. Log-table perspective** (as in the later Elites; bbcelite.com "Multiplication and division using logarithms"): log|X| − log Z, one antilog lookup per coordinate; tables built at run time in upper RAM (ask the architect for space). Report the pixel error distribution against exact projection.
  - **E. Per-ship pre-shift** removing most per-vertex normalising shifts (F4b's estimate ≈ −0.6K per vertex).
  - Also worth a measurement if time allows: fewer face tests (cached visibility while the ship turns slowly).
- Data: the 64 F4 demo poses plus random poses at z 146–8,000; Cobra blueprint.
- Memory may be traded for speed freely (ARCHITECTURE §6b): tables in upper RAM are cheap; report bytes of code and of table separately.
- Rules: work only in `exp/x2/` with its own build and harness; **do not change `src/` or the game build**; X1 is also using `exp/`, keep to your subfolder.
- Report: per variant and combination — bytes, T per vertex, T per ship (mean/max by distance band), pixel error (max / 99th percentile vs exact 2.14 pose), back-face decisions vs exact. One-paragraph recommendation for which to adopt (feeds an F4d build task).

### F4d — Vertex & face speed (7 Nov, from X2)
- **1. D10 log projection** in `PROJ` exactly as X2 built it (`exp/x2/`): logs 8.8 over 1..511, antilog with implicit top bit and round-on-last-bit, per-ship pre-normalisation one bit finer (Zc 256..511); offsets ≥ 256 px keep the RECIP + `PMUL` path. Write the run-time **table builder** (est. 60–90 bytes; called from INIT after `MKRECIP`). Tables: **LOGLO $AE00–$AFFF, LOGHI $B000–$B1FF, ALOG $B200–$B2FF** (allocated). `test_ship.py`'s model takes `logmodel.py`'s function, bit-exact.
- **2. Exact face reuse** (X2 item 4, made exact): keep per slot the last W and, per face, the slack |n·W + d|; when re-projecting, if |n|·|ΔW| (a cheap bound, e.g. 60·(|Δx|+|Δy|+|Δz|)) is below the smallest slack, every face keeps its side, so reuse the visibility flags and edge list (no late faces, no wrong faces). Otherwise recompute and store. Report hit rate and T saved for straight flight, rolling, and F5's hard turns. Per-slot state: put it in each slot's F4c cache area or ask for space.
- **3. C mirror pairs**, last and only after F7 has committed its Coriolis blueprint: restructure `XVERT` into the YZ/AX pair form (target ≈ +250 bytes, not X2's +486); `mkblue.py` finds mirror pairs automatically for any blueprint (singles otherwise), so F7's station and later ships benefit with no hand work.
- **Not adopted:** B (shared products) and E (pre-shift on B) — X2 showed both slower.
- **Also (from F6):** the frustum test assumes a 2:1 view (|y| > z/4); with `VIEWH` 112 use z·7/32 so ships above/below the view are culled, not projected and clipped.
- Budget: F4 total **2,760** (7 Nov: the earlier "2,400" was the architect's arithmetic slip; 1,400 + 400 + 100 + 570 = 2,470, then +290 for inline `LOGM` (+38, ≈ −2K per ship) and step 3 C (≈ +250, ≈ −0.3K per vertex)). **Approved next:** inline `LOGM`, then C, then the frustum fix. Face cache allocated at $B300–$B4FF. Accept: all ship/flight tests bit-exact against the updated model, both builds; accuracy at least X2's D10 (max 1.74 / p99 0.93 px); T table before/after each step (near / mid / far ship, F5's 2-ship update straight and turning); emulator team check.

### F5 — Universe & flight model
- **From F4c (7 Nov):** set `DSCACHE` to the slot's cache (`CACHE0 + n*CACHESZ`) before each `DRAWSHIP`; `DRAWCACHE` Carry = not cached (> 24 lines, only close ships) → re-project. Move `CACHE0`/`CACHESZ`/`CMAXL` from `ship.asm` to `config.asm` while you have it open.
- **Notes from F4 (6 Nov):** orientation vectors must stay ≤ $4080 per component (s.6 rounding to 65; `XVERT`'s unchecked multiply) — orthonormalising keeps them ≤ $4000; ship positions must fit 16 bits for drawing (24-bit store); use the 6 spare bytes in the 36-byte block, ask before growing it; boxes are one per slot per buffer, all clears before all draws. Workspace allocated: slots + boxes $A800–$A8FF, stardust $A900–$A9FF (ARCHITECTURE §5). Work to the revised frame targets in ARCHITECTURE §6a: re-project near ships every update, mid every 2nd, far every 4th (tune the thresholds), and redraw held ships from F4c's cache with `DRAWCACHE`. Until F4c lands, call `DRAWSHIP` every update.
- 5 slots, roll/pitch/speed from keys, rotating the universe, ships move along their noses, orthonormalise every N frames, ≈ 12 stardust particles, spawn/despawn at range.
- Accept: flying feels right (team check); orientation vectors stay unit length within tolerance over 10,000 frames (harness).

### F6 — Dashboard & scanner
- **Split:** decide the space view / dashboard split within the 144 lines (now 128 + 16; Elite-like scanner probably wants ≈ 104–112 + 32–40). Change only `VIEWH` in `config.asm`; everything else must follow from it (`CENY`, clip window, dust bounds). Re-run every test (`test_gfx`, `test_ship`, `test_flight`) after the change and report the cost/benefit (a smaller view also makes lines and dust cheaper).
- **Contents:** 3D elliptical scanner with sticks for each slot, speed / energy / shield bars, roll and pitch indicators, compass (to the planet once F7 exists: take a position from F7's interface, or stub it).
- **Double buffering:** the dashboard lives in both buffers. Draw the frame once into both at start; per update redraw only what changed **in that buffer** (keep last-drawn values per buffer). Scanner blips: un-draw the old blip/stick for that buffer, draw the new.
- **Cost target:** ≤ 10K T per update with 3 ships, ≤ 4K with none moving.
- **Workspace:** $AC00–$ACFF (per-buffer last-drawn state). Code: new module `src/dash.asm`; the only edit to `flight.asm` is the call(s) in the update loop (additive; F7 is editing the same file).
- Accept: harness PNGs with ships at known positions (scanner placement checked numerically against a Python model), bars at min/mid/max, both buffers; emulator team check.

### F7 — Planet, sun, station
- **From F6 (7 Nov):** set `DCPTR` ($AC02) to the planet block after `DINIT` (24-bit `S_X/S_Y/S_Z` at +0, `S_TYPE` ≠ $FF at +29); the view is now 112 lines (`VIEWH`). The station shows on the scanner as an ordinary slot blip; no separate planet marker is needed.
- **24-bit positions (note from F5):** F5 keeps ships within ±16,383; planet, sun and station need a 24-bit position path in `ROTPL` (≈ +40 bytes, in F7's budget). Edits to `flight.asm` are limited to that path and the update-loop calls (F6 is editing the same file: small additive changes only).
- **Planet:** projected circle (radius from distance via the reciprocal path), clipped to the view; one meridian/equator ellipse if it fits the budget; drawn every update but cheap (circle by symmetric octants, memory-for-speed tables allowed).
- **Sun:** filled disc by `HSPAN`; F7 may take the faster HSPAN middle store (≈ +15 bytes, ARCHITECTURE F14 note) into `gfx.asm` — coordinate that edit with no other thread touching `gfx.asm` (none is now).
- **Station:** Coriolis blueprint via `mkblue.py` (within `BLUE` 1,500), spinning, occupying a ship slot type so F5's drawing, caching and scheduling apply; placed near the planet; safe-zone flag when within range of it.
- **Scale:** choose world units so the planet and station are far apart in game terms (Elite's planet radius ≈ 24,576 and station 65,536 units from the planet's centre, in a 24-bit space); state the scale in the report.
- **Workspace:** $AD00–$ADFF (planet/sun/station state). Erase per buffer by bounding box, as ships.
- **Cost target:** planet ≤ 8K T per update, sun ≤ 15K when large.
- Accept: harness PNGs (planet scales with distance and stays round; sun filled and clipped; station spins); emulator team check flying toward the planet and station.

### F7b — Planet & sun speed (7 Nov, F7's own options 1–3)
- **Hold unchanged bodies:** when a body's (sx, sy, r) in this buffer is unchanged, skip its clear and redraw. **Must redraw** if, this update, anything else cleared or un-plotted pixels inside the body's box in that buffer (a ship's or explosion's `CLRBOX`, a dust dot erased): test those against the body box (cheap rectangle / point tests), so no holes are left.
- **Sun span heap** (Elite's SUN): per buffer, each row's span; ink/paper only the difference. Allocated **$B500–$B6FF**. Same repair rule.
- **On-screen polygon fast path:** 8-bit points straight to `LINE`, no `CLIP`, when the whole polygon is on screen.
- Budget F7 total 1,330. Accept: bit-exact models updated; the hold/repair rule tested against ships and dust crossing the planet and sun in both buffers; start view and flying-straight timings before/after; emulator team check (no holes, no leftovers).

### F8 — Combat
- **Context (7 Nov):** view 112 + dashboard 32 (`VIEWH`); F6's `DENRG`/`DSHLD` ($AC00/$AC01, 0–255) are the dashboard inputs: F8 owns the values. F5's spawning is a placeholder (`MAXSH` 3, Cobras only): F8 owns spawning and must allow for the station occupying a slot near the planet (F7, `PLSAFE` = 1 then: no pirates attack inside the safe zone, Elite-style). Ship blueprints come from `mkblue.py` (mirror pairs automatic; faces ≤ 14); add **2 ship types** (e.g. Sidewinder, Mamba or Viper; small vertex counts help speed), static blueprints within ARCHITECTURE §3. Workspace: **$B700–$B7FF** plus the 6 spare bytes in each 36-byte ship block.
- **Laser:** fire key, crosshair at the view centre; hit test against each drawn ship's projected bounding box / near its centre (Elite's "in the crosshairs"); laser drawn as two lines from the bottom corners for one update (ink, cleared by box like everything else).
- **Damage and death:** ship energy per type; on 0, an explosion: an expanding dot cloud drawn and erased per buffer by box, then the slot freed. Our shields/energy drop when hit; recharge slowly; at 0 we die (game-over screen and restart; F12 handles a proper commander later).
- **Tactics (simplified Elite TACTICS):** turn toward us (roll/pitch toward the direction vector), fire when aligned and in range, flee when energy low; some ships are traders that ignore us unless hit.
- **Collision:** ships nearer than max(2r, 64) (not drawable, F4) count as a collision: damage both.
- **AY sound** only when ZXpand+ is present (detect; otherwise silent).
- **Speed:** a 2-ship dogfight should stay at ≥ 5 updates/s (ARCHITECTURE §6a); report `STEPF` + combat T for 0–3 attackers.
- Accept: playable dogfight (team check); harness tests of the hit test, damage, tactics steering (converges on a target), explosion box cleanup in both buffers, spawn rules incl. the safe zone.

### F4e — Small-ship tier (9 Nov, user's idea)
- **Problem:** between ≈ 2 px radius (beyond visdist we already plot one dot: Cobra 7,168, Sidewinder 3,840, Viper 4,096 units) and ≈ 6–8 px radius (Cobra ≈ z 2,000–7,000), a ship is a small blob but still costs the full pipeline: ≈ 76–90K T per re-projection (≈ 26K fixed: matrix, W, 13 faces, edge pass; ≈ 3K per vertex; clipping; lines). That is why far ships are held for 2–4 updates, and the holding is what makes them step (ELEET06 analysis). If a small ship cost a few K, it could be re-projected **every** update: smoother and cheaper at once.
- **1. Measure first:** projected radius distribution of drawn ships in P1's scenarios (`tools/prof.py`), and current cost by radius band (≤ 2, 2–4, 4–6, 6–8, > 8 px).
- **Tiers (user, 9 Nov) — replaces a single threshold:** full pipeline (radius > ≈ 8 px) → **outline** (once the ship is narrower on screen than its smallest feature can show: hull outline only, by the 8-bit affine path below; no face tests, no clipping) → **blob** (≈ ≤ 3 px: a size-indexed pixel pattern at the projected centre, **no rotation**; only the centre is projected) → **dot** (beyond visdist, as now). Hysteresis on every boundary so a ship doesn't flicker between tiers; set the outline/blob boundaries by eye in the emulator, report them in px and per type.
- **Orientation cache (user, 9 Nov), after the tiers, measured:** when a ship's orientation relative to us is unchanged since its last re-projection (we did not roll/pitch, it did not turn, no TIDY step on it), reuse its s.6 matrix and **rotated vertex offsets** (keep RV per slot in upper RAM: ≤ 28 vertices × 3 words; ask for pool space) — ≈ 10–15K T per full-tier ship; position-dependent work (cull, pre-normalise, W, projection) still runs, faces keep F4d's slack reuse. Report the hit rate in each P1 scenario (expected high for traders and straight flight, low in dogfights). Optional if it measures well: a ship whose orientation is unchanged and whose depth changed < 1–2% can have its cached 2D lines **shifted** instead of re-projected (same family as F8b's 2D transform).
- **2. Then build a cheaper path for small ships, chosen by projected radius** (threshold from the measurements and an eyeball check, likely ≈ 6 px). Candidates, in the order I expect them to win:
  - **(a) 8-bit affine projection:** at that size perspective across the ship is sub-pixel, so screen = centre + A·v with a per-ship 2×3 matrix A (rotation rows × scale, computed once per ship: 6 multiplies); per vertex 6 inline quarter-square multiplies of small numbers (no z, no log/reciprocal, no normalising); no clipping when the whole box is in view (8-bit `LINE` direct). Hull edges only (the detail is already off at that range).
  - **(b) cheaper face handling for small ships:** reuse F4d's per-face slack (it hits most often for small ships), or for the very smallest band draw the hull **silhouette** without face tests.
  - **(c) "walking":** for the smallest band, plot the projected hull vertices only (a dot cloud of ≈ 10 points) or a size-scaled fixed blob; judge by eye against (a).
  - Sprite tables by orientation were considered: a small ship's look depends on all three rotation angles (view direction *and* roll about it), so tables get large fast; only worth it if (a)–(c) disappoint.
- **3. Then change the schedule:** small ships re-projected every update (no hold), so nothing distant steps; report how this changes F4c/F5's hold logic (likely only mid-range ships are still held, and F8b's 2D transform then only has to cover those).
- Interface unchanged (`DRAWSHIP`, box, cache); hit test and scanner unaffected. Workspace: ask for pool space if needed ($B800–$BFFF). Budget F4 total 3,210.
- Accept: pixel comparison against the full pipeline at the same poses (report differing pixels per band; for (a) expect ≤ 1 px differences), cost per band before/after, P1 scenario table (esp. `far` and `dogturn`), all suites pass; emulator team check (distant ships move smoothly while turning).

### P1 — Performance pass (7 Nov, pulled forward from F14)
- **Why now:** M3 works, but at ≈ 4–6 updates/s each update turns ≈ 14° at full roll, so distant ships can't be aimed at, and close ships jump. Frame rate is the base of playability; tune handling (F8b) after it.
- **1. Profile first:** a whole-update profile (instruction-level, as X2's `prof.py`) for: start view still and straight; 2-ship dogfight straight and turning; 3 attackers turning; far ships only. Break down by module and routine: dust, flight model, TIDY, vertices, faces, lines, clears, planet/sun, DASH, combat, FLIP wait.
- **2. Then implement in order of T saved per byte**, re-measuring after each, from the F14 list (below) and whatever the profile shows. Expected leaders: dust (35–50K per update: inline zoom, cheaper re-scatter, or fewer dots), 9-bit quarter-square table (every multiply on the fast path; 1K table in upper RAM), screen row-address table for line/plot setup, x-major y-step inline, PUSH band for wide `CLRBOX`, TIDY in `FLIP`'s idle wait, `DASH` half-slot scan.
- Memory for speed (ARCHITECTURE §6b): tables from the pool $B800–$BFFF (ask for addresses); code budget +600 for P1 overall, in whichever modules it lands (raise each module's row as you go and report).
- **Also evaluate (from ELEET06):** a **single-buffered dashboard via a split WRX display**: `HR` shows `VIEWH` lines from `SHOWBUF`, re-syncs, then 32 lines from one fixed dashboard buffer (ELEET06 does 128 + 56 this way). Each dashboard change is then drawn once, not once per buffer, and F6's per-buffer state goes. Measure the DASH saving against the driver bytes and the emulator timing check; adopt only if the profile says DASH matters.
- Accept: every suite bit-exact (update models where outputs change, e.g. dust); before/after table per scenario; target **2-ship dogfight turning ≥ 7 updates/s, 3 attackers ≥ 5**; emulator team check.

### F8b — Handling & feel (after P1; refreshed 9 Nov)
- Controls tuned to the measured update rate: maximum roll/pitch rates and ramp so that a tap gives a small, precise turn (aiming at a distant ship possible) and holding gives a full turn; consider a non-linear ramp. Enemy attack speeds and turn rates per type tuned so close ships don't jump across the view between updates. Laser hit tolerance (±2 px now) reviewed against the update rate.
- **Why ELEET06 looks smoother (measured 7 Nov, harness):** it is *not* faster — ≈ 154K T per update for one far ship, 8 stars and its dashboard, with 184 display lines (≈ 14.6K T free per frame), so ≈ 4.7 updates/s, like ours. The differences: (a) **every ship is re-projected every update**, so nothing steps; our F4c/F5 schedule holds far ships for 2–4 updates (2 while turning), which makes exactly the distant targets jump relative to the crosshair; (b) **gentle turn rates**: rate ramps 1 per update to a cap of ±3/256 rad per frame (≈ 0.6 rad/s on both axes, ≈ 7° per update) against our roll 1.17 rad/s (≈ 14° per update); (c) it never waits for the frame in its flip (it accepts the odd torn frame). It reads steering keys once per update like us; only fire is latched every frame.
- **Do in F8b:** (1) cap roll near ELEET06's ≈ 0.6 rad/s (pitch is already there) with a gentler ramp, tunable; (2) **never show a stepping target while we turn**: either re-project every ship every update while our roll/pitch is non-zero, or (cheaper, preferred if it measures well) apply our own roll/pitch to a held ship's cached 2D lines — for a far ship, our roll is a 2D rotation of its points about the view centre and our pitch a vertical shift (≈ 2 multiplies per point, ≈ 15 points: a few K T against ≈ 76K to re-project); (3) per-frame input below.
- **Per-frame input:** read the keys (and ZXpand+ joystick) in `VSHOOK` every TV frame and accumulate per key the number of frames it was held since the last update; latch fire presses. Apply roll/pitch as rate × frames actually held, so a 1–2 frame tap gives a tiny turn even at 5 updates/s and no tap is lost between updates. Keep `HR`'s timing untouched; `VSHOOK` may use A, BC, HL (restored by `ROM_POPRT`); measure the added T per frame.
- **Item (2) released (9 Nov, after F4e):** blobs and dots are now re-projected every update, so the 2D transform covers held **outline (3–8 px) and full-tier** ships; F4e measured that re-projecting outline ships every update instead would cost far 87K → 136K. Budget: the 210 bytes left. Our roll = rotation of cached points about the view centre, our pitch = vertical shift; the ship's own motion while held is ignored as now. Measure the error against re-projection and stepping removed.
- **Order (9 Nov, superseded):** do items (1) rates and (3) per-frame input first; item (2) waits for **F4e**, which may make far ships cheap enough to re-project every update, so the 2D transform then only covers mid-range held ships (and both touch `ship.asm`).
- **From P1 (9 Nov):** re-projecting every ship every update while turning would cost ≈ +50K per update at combat range, so build the **2D transform of held ships' cached lines** (our roll = rotation about the view centre, our pitch = vertical shift), not 2a. `NDUST` is now 8. A shorter laser beam (≈ ¾ length, ≈ −2.5K per firing update) is yours to choose by feel. Remember `FLIPW` now runs tactics and TIDY steps in the flip wait: damage shows one update later.
- **Pitch rate (11 Nov, user play test):** pitch felt like much bigger steps than roll at the same rate — pitch shifts the whole view (≈ 25 px per update at 0.59 rad/s and ≈ 6 updates/s, in a 112-line view) while roll only spins it about the crosshair. `PLIM` 24 → **8** (⅓ of roll; Elite: pitch max 8 vs roll 31). **Confirmed by the user, 11 Nov: "I actually feel like I can play this now" — M3 playable.** Builds `build/pitch8.p` (= `elite81.p`) and `build/pitch12.p` for comparison.
- Constants should live in one table so the team can tune by ear. Accept: team play check ("can I zero in on a distant ship and follow a close one?").

**Results (items 1 and 3, 9 Nov).**
- **Per-frame input (`KEYFR`, flight.asm).** `VSHOOK` calls it every TV frame after re-arming IX (top margin, NMIs running; uses A, BC, DE, HL, which `ROM_POPRT` restores; `HR` untouched). It reads the five key rows straight from the ports (no `KEYSCAN`) and the ZXpand+ joystick (`$E007`, as the prototype: up Q, down A, left O, right P, fire M; build with `-DJOY=0` to drop it: −43 bytes, −100 T per frame). Per frame: M (or fire) is ORed into `FIREL`; SPACE/Z change `USPEED` by 1; per axis (`KAX`) the rate moves toward the keys' target (−LIM, 0, +LIM) by UP while it grows and by DN while it shrinks or reverses, and is added to a 16-bit sum per axis.
- **STEPF** no longer reads keys or runs the rate ramp: per axis d = sum − last (the sum read with one `ld de,(nn)`, SMC, so the NMI can't split it), last = sum, t = (rem + 16 d) / 256 as before. One update's d is capped below `DMAX` 256, so |t| ≤ 16 (ROT2Q's range, was 21). No `MULS` per axis any more. Turning stays exact on average (180-frame roll test within 0.006 rad).
- **Handling (item 1).** Constants in one place: the HANDLING block at the top of flight.asm (`RLIM`, `RUP`, `RDN`, `PLIM`, `PUP`, `PDN`, all ≤ 48; `SPMAX` beside them). Set: roll and pitch 24 (0.59 rad/s, ELEET06's figure; roll was 48), UP 1, DN 8 per frame (full rate after 24 frames ≈ 0.5 s; stops within 3 frames of release). A tap now turns by its own length, whatever the update rate (8 = 1 px of a distant target in pitch): 2 frames 0.4 px, 3 frames 0.8 px, 4 frames 1.2 px, 6 frames 2.6 px, 12 frames 10 px, 24 frames 40 px (9°), 1 s 26°. Non-linear ramp not needed: the linear UP 1 gives the fine taps and still reaches full rate in ½ s; try UP 2 if it feels sluggish.
- **Fire latch.** `CBUPD` takes `FIREL` (and clears it); `LASOFF` reads it without clearing, so its "fires again this update" guess can only be too cautious. A 1-frame M press that lands between `CBUPD`'s two instructions that take the latch is lost; a held key (≥ 2 frames) never is.
- **Interfaces changed:** the rates moved from `UAX+0`/`UAX+4` to `KR`/`KP` (+`KRATE`) and `DASH` reads them there (roll marker shift by `RLIM`); `UAX`'s rem, −t, s are unchanged. `KEYSCAN`/`KEYS` are test-card only (test.asm). Tests and `prof.py` call `KEYFR` once per frame before `STEPF`, and `prof`'s T per update includes it. `test_flight` checks `KEYFR` against a Python model over 3,000 frames of random keys and joystick (rates, sums, speed, latch), a 3-frame tap inside a 7-frame update, and the `DMAX` cap.
- **Cost:** `KEYFR` ≈ 370 T per frame with no keys and both rates 0, ≈ 650 one axis turning, ≈ 770 both, ≈ 930 at most (joystick in use); `STEPF` −1.3K per update (keys and ramp gone). `prof --table` on HEAD with F4e, before → after: start 14.26 → 14.26 upd/s, startfly 8.00 → 8.00, dog 7.54 → 7.47, dogturn 6.61 → 6.49, att3turn 5.14 → 5.18, far 11.94 → 11.94. (Turning scenarios now ramp over 24 frames to half the old roll rate, so they are not like for like.)
- **Team check:** `build/f8b.p` (white on black) and `build/f8b_bw.p`: tap O/P/Q/A briefly — small, even nudges, none missed; hold — full turn in about ½ s; let go — stops at once; fire taps always shoot; aim at a distant ship and hold it. Item (2) (held ships stepping while we turn) is still open, so distant ships will step while turning. Tune the HANDLING constants by ear.

### F9 — Galaxy & text
- Galaxy 1 seeds and twisting, system data, names from 2-letter tokens, recursive token printer, short-range chart, system data screen.
- Accept: first systems match Elite's known values (Tibedied, Lave…) in a harness test.

### F10 — Market & cargo
- Price/availability formula, buy/sell screen, credits, 20 t hold. Accept: Lave prices match Elite at the same fluctuation byte.

### F11 — Hyperspace & fuel
- Target selection on the chart, range check, fuel, jump effect, arrival.

### F12 — Docking, launch, docked menu
- **Note from F7 (7 Nov):** `DRAWSHIP` does not draw the station within 2r = 176 units; docking must handle that range (approach checks before it, then the docking sequence).
- Approach checks, docked loop with menu (market, chart, data, launch), launch tunnel. Accept: M4 loop end to end (team check).

### F13 — Save/load (optional)
- Commander block via ZXpand+ file save or tape.

### F14 — Performance & polish
- **From F4e (9 Nov):** combat ships are mostly full tier (dog 56% > 12 px, 79% ≥ 8 px), so combat speed now rests on the full pipeline and lines; outline tier still ≈ 37–49K (a cheaper one: 2D convex hull of projected hull vertices, skipping matrix/W/faces); orientation cache dropped (revisit only if straight-flying traders dominate a profile); one pre-existing back-face edge case at 3.1% edge-on (limit 3%).
- **Note (7 Nov):** much of this list moves into **P1**; F14 keeps what P1 leaves and the polish.
- **From F8 (7 Nov), not built:** enemy laser lines (only the shield bar shows hits), missiles/ECM (phase 2), police reaction to shooting the station.
- **Candidates recorded so far (architect, 6 Nov):** F2b's RET-patch on the last x-major byte (≈ +45 bytes, removes 9 of 31 T per pixel); restoring the per-pixel loop for steep x-major lines (≈ +45 bytes) if F4's measurements show 45°-ish edges dominate; mode-specific HSPAN middle store (≈ +15 bytes, F7 may take it for the sun); unrolled `DIV16` (≈ +130 bytes, −200 T). PUSH clearing (ARCHITECTURE §6): (a) `CLRLINES` for full-width clears — 256×128 view ≈ 23,400 T vs 51,554 now, ≈ +40 bytes; (b) `CLRBOX` switching to a full-width PUSH band when a box is ≥ 12 bytes (96 px) wide, the break-even point, which speeds the worst frames (a close ship) by up to 2.2×. From F6 (7 Nov): `DASH` with nothing changing is 6.2K with 3 ships (target 4K; accepted) — scan half the slots per update (−1.5K) or upper-RAM mapping tables (−0.3K/ship); new dust spawns only in the middle ±32 lines at `VIEWH` 112 (uniform spawn needs a few bytes in `RNDV`/`STARNEW`). From F5 (7 Nov): dust is ≈ 35K T per update straight / 50K turning — inline zoom (≈ +20 bytes, −7K) or `NDUST` 8 (−12K); specialised high-byte rotate for turning (≈ +40 bytes, −3K per ship); run TIDY in `FLIP`'s busy-wait (≈ ½ frame per update otherwise idle); ZXpand+ joystick. **Lines, from X1 (7 Nov): keep the current Bresenham** (mirrored 0.76×, Elite DDA 0.81×, slices 0.95× on ship poses). Target instead the per-line setup (≈ 25% of line time: row-address table for `ADDR`, separate up/down loop copies instead of 4 direction SMC stores) and the x-major y-step (≈ 20%: inline it in each unrolled block, est. −25–35 of 89 T); run slices only for long very-shallow lines if a profile shows them (2.4× per pixel there; tables in upper RAM). Also from F4b (7 Nov): affine projection for far ships (≈ −20K far, +150 bytes); 8-bit-mantissa reciprocal (≈ −0.5K/vertex, ≈ 2 px); cached face visibility (≈ −5K); 128 display lines (+14% CPU). Decide from a whole-frame profile, not in isolation.
- **From X1 (7 Nov):** keep the current Bresenham (mirrored, run-slice and DDA variants all slower on ship lines); target its per-line setup (≈ 25% of line time) and x-major y-step (≈ 20%); very-shallow run slices (2.4× per pixel below 1/8, ≈ 400 code + 393 table bytes as built) only if a profile shows long shallow edges.
- Profile the frame, spread work across frames, tune spawning, reduce flicker, spend leftover bytes.

## Decisions

| # | Question | Answer |
|---|---|---|
| 1 | WRX hardware accepted? | Yes (user, 6 Nov). Testing first in a Mac ZX81 emulator with WRX on; compatible hardware to follow. A software driver cannot remove the WRX RAM requirement (refresh-cycle reads are a hardware property) |
| 2 | Where does source live? | `~/Desktop/Projects/Elite81` (user, 31 Oct). `git init` recommended |
| 3 | 16K Elite-lite or 32K? | **32K** (user, 6 Nov). Screen placement (and so double buffering) depends on the `wrx_screen_8000.p` test: ARCHITECTURE §5a |
