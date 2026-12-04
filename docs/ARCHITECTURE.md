# ZX81 Elite — Architecture & Decisions

Owner: architect thread. Feature threads read this first and do not change it; propose changes to the architect instead.
Last revised: 2026-10-31 (v2 — after reviewing `Resources/TestRenderer`).

## 0. Decision log

- **6 Nov — target 32K, not 16K** (user). ZX81 + 32K WRX-capable RAM at $4000–$BFFF (e.g. ZXpand+, M=H); emulator set to 32K + WRX. 
- **6 Nov — WRX screen above $8000 works** (emulator test `wrx_screen_8000.p`, identical picture). Adopted: double-buffered screens at $8000/$9200, code below $8000. §3–§5 rewritten. Re-test on the real RAM pack when it arrives; fallback is the single EOR screen at $6E00 (one `config.asm` change plus the erase method).

- **4 Dec — Spectrum Next KS3 ZX81 core** (user): WRX and up to 48K RAM; the game runs well on it. A second real-hardware target beside ZXpand+; the 48K is for v2.0 (PLAN option Z). v1.0 ends with F8d.

## 1. Target

- **Machine:** Sinclair ZX81 (PAL, 50 Hz), Z80 @ 3.25 MHz, 8K ROM. **Memory map must fit 16K RAM at $4000–$7FFF.**
- **Test hardware:** ZX81 + ZXpand+ (as used by the TestRenderer prototype), and EightyOne with WRX on. ZXpand+ joystick and AY sound are optional extras: the game must also run with keyboard only and no sound.
- **Emulators (12 Nov):** day-to-day on the user's Mac ZX81 emulator (32K + WRX); anything needing ZXpand+ (F13 save/load, ZXpand joystick) on **EightyOne (PC)** — the Mac emulator has no ZXpand+ option and ZEsarUX's ZXpand configuration didn't work.
- **Graphics:** WRX true hi-res bitmap, 1 bit per pixel, 32 bytes per line (see §4).
- **Hardware requirement (must be stated to anyone running it):** WRX needs RAM that answers during Z80 refresh cycles — ZXpand/ZXpand+, a WRX-modified static RAM pack, or a modern WRX-capable 16K expansion. The original Sinclair 16K pack (dynamic RAM) cannot show WRX.
- **Assembler:** sjasmplus (z00m128), built with `make USE_LUA=0` (the Lua submodule is not needed). v1.24.0 reproduces the prototype's `.P` files byte for byte.
- **Output:** a ZX81 `.P` file built directly by sjasmplus (`OUTPUT` + `org $4009` system variables + `1 REM` code line + `2 RAND USR 16514`), as the prototype already does.
- **Never returns to BASIC.**

## 2. What Elite is (research summary)

Source studied: Mark Moxon's fully commented BBC Micro cassette Elite (elite.bbcelite.com). Use it as an algorithm reference; we write original Z80 code.

**Memory reality of the original.** Cassette Elite fills a 32K BBC Micro: main code ≈ 18.2K, ship blueprints ≈ 2.5K, text tokens 1K, Python blueprint 0.25K (≈ 22K code + data), ≈ 2K workspaces, 7.75K screen; 144 bytes unused. Disc Elite swapped docked/flight code from disc.

| Subsystem | What it does | Notes for us |
|---|---|---|
| Main flight loop (M%, TT100) | Keys, rotate universe, move ships, tactics, draw, dashboard | Spread work across frames with a loop counter |
| Local bubble (K%, FRIN, INWK) | Fixed slots of ship data blocks | Elite's block is 36 bytes; we cap slots at 5 |
| Rotating the universe (MVEIT, MVS4) | Everything else is rotated by our roll/pitch (small-angle) | Plus orthonormalisation (TIDY) every few frames |
| Ship drawing (LL9) | Project, back-face cull, clip, draw | Prototype already does project + cull + draw |
| Line drawing + clipping (LOIN, LL145) | Bresenham, clip extended coords | Hot path |
| Planet / sun (PLANET, SUN) | Circles, meridians, filled sun | Circle first |
| Stardust (STARS) | Moving dust particles | Cheap, big payoff |
| Scanner (SCAN) | 3D elliptical scanner with sticks | Dashboard |
| Combat (TACTICS, laser, explosions) | Hit test, AI, shields, dot-cloud explosions | Simplified AI |
| Universe generation (seeds, TT54) | 3×16-bit seeds → galaxies, names | Tiny code |
| Market (GVL) | Price formula | Small |
| Text (TT27) | Recursive tokens | Saves bytes |
| Docking | Coriolis, slot checks, safe zone | Late |
| Maths | multiply, divide, sqrt, sin | Two's complement on Z80 |

## 3. Memory verdict (32K)

**32K holds a fuller Elite than 16K could, with flicker-free double buffering.** Code is limited by the space below $8000 (the CPU cannot execute above it); the upper 16K holds the screens and all run-time data.

**Below $8000 — loaded from the .P (code and static data):**

| Item | Budget |
|---|---|
| System vars, BASIC lines, collapsed D_FILE, ROM margin | 200 |
| Code (all features) | 12,600 (raised 7 Nov; measured static data is far below its old 3,500 allowance) |
| Static data: sine 256, ship blueprints 842 (4 types, built), text tokens ≈ 1,200, misc ≈ 150 | 2,450 |
| Stack ($7F80–$7FFF) | 128 |
| **Headroom** | **≈ 300** (the test card, ≈ 800, is also dropped from the final build) |

**$8000–$BFFF — built at run time (data only):**

| Item | Address | Bytes |
|---|---|---|
| Screen buffer A | $8000–$91FF | 4,608 |
| Screen buffer B | $9200–$A3FF | 4,608 |
| Quarter squares SQLO/SQHI | $A400–$A5FF | 512 |
| Reciprocal / perspective table (F4) | $A600–$A6FF | 256 |
| Workspaces (slots, line heaps ×2 buffers, vertex arrays, dust, galaxy cache, commander) | $A700–$BFFF | 6,400 |

**Gate:** F4 still reports actual vs budget and a projection.

**Scope.** Phase 1 (F0–F14) is unchanged: the core trade–jump–fight–dock loop. With the extra room, phase 2 (after M4) can add back what 16K ruled out: more ship types, missiles and ECM, an equipment shop, all 8 galaxies with a galactic hyperdrive, the long-range chart. Phase 2 is planned after M4, against measured sizes.

## 4. Graphics decision

| Option | Hardware | Model | Verdict |
|---|---|---|---|
| Lo-res block graphics | None | 64 × 48 | Rejected: too coarse |
| Pseudo hi-res | None | 256 × 192, only ROM byte patterns | Rejected: lines need arbitrary bytes |
| UDG / CHR$128 | RAM 8–16K + mod | 64/128 redefinable chars | Rejected: too few tiles for wireframes |
| ARX | RAM 8–16K | char-based hi-res | Rejected: no advantage over WRX |
| G007 / Quicksilva / HRG boards | Rare boards | 256 × 192 | Rejected: rare, poorly emulated |
| **WRX** | WRX-capable RAM (ZXpand+) | **Linear 256 × N bitmap** | **Chosen — proven by the prototype** |

**Display driver: adopt the prototype's approach.** It hooks the ROM's own NMI display chain: `JP (IX)` lands in our `HR` routine, which shows N lines at 207 T-states each (`LD I,A` / `LD R,A` + 32 NOP-executed bytes), hands the bottom margin back to ROM at $029B, and `VSHOOK` calls ROM $0220 for VSYNC, keyboard and FRAMES. ≈ 45 bytes, tested on real hardware. We do not write our own NMI handler.

**Screen buffering — double buffered (32K).** Two buffers at $8000 and $9200. The display shows `SHOWBUF` (the existing `SCRPTR` read in `HR`, 16 T, timing unchanged) while the game draws into `DRAWBUF`; they swap once a frame is complete.

**Drawing mode — ink, not EOR (6 Nov).** With double buffering nothing needs erasing by redrawing, so lines and pixels **set ink** (OR in the black-on-white build, AND with an inverted mask in white-on-black). Corners where lines meet stay solid (EOR left a 1-pixel gap wherever an even number of lines met). Erasing the back buffer before redrawing it:
- **ships, planet, sun, explosions:** clear the bounding box each object had in that buffer (`CLRBOX`); each object keeps one box per buffer;
- **stardust and other scattered dots:** un-plot the old positions for that buffer (paper mode);
- **dashboard:** redraw only what changed, in place.
EOR stays available as a third mode for anything that wants it (e.g. a cursor), at no inner-loop cost.
Fallback (single screen at $6E00 if a real pack can't show WRX above $8000): back to EOR with line heaps.

**Line count: 144**: space view 112 (`VIEWH`) + dashboard 32 (F6, 7 Nov). CPU per frame (144 measured in the emulator, others estimated):

| Lines | Display RAM | CPU free (≈) |
|---|---|---|
| 192 | 6,144 | 28% |
| **144** | **4,608** | **35% measured** (22,909 T/frame, F1) |
| 128 | 4,096 | 43% |

Text uses the ROM font at $1E00 (the prototype embeds its own glyphs for one caption; the game should use ROM glyphs).

## 5. Memory map (32K)

```
$0000-$1FFF  ROM: font at $1E00; display chain $0220/$029B/$02A4
$4009-$407C  system variables (in the .P)
$407D-$4081  "1 REM" header
$4082-....   code + static data (the REM line), then line 2, D_FILE (25 x $76), VARS
....         CMDR: 50-byte commander slot after VARS' end marker, before E_LINE (F13: the save is the whole .P; S1: MFLUCT/CASH/CARGO 22, FUEL+CMDRX 26, system, mark)
....         free (FREE_LO..FREE_HI)
(free up to $7FFF: the stack moved to upper RAM, 12 Nov)
$8000-$91FF  screen A        } WRX buffers, 144 x 32 each
$9200-$A3FF  screen B        }
$A400-$A5FF  quarter squares (MKSQ at start; game INIT must call it)
$A600-$A6FF  reciprocal table (F4)
$A700-$A7FF  SHIPWS: ship-drawing scratch (F4, confirmed 6 Nov)
$A800-$A8FF  F5: ship slots $A800 (5 x 36), boxes $A8B4 (2 x 5 x 4), flight variables $A8DC-$A8FC
$A900-$A9FF  F5: stardust $A900 (12 x 10), spawn template $A980
$AA00-$ABFF  F4c: per-slot projection caches (5 x 101) — F4f reverted 11 Nov
$AC00-$ACFF  F6: dashboard ($AC00 DENRG, $AC01 DSHLD, $AC02 DCPTR, per-buffer state to $AC7F)
$AD00-$ADFF  F7: planet, sun, station state
$AE00-$AFFF  F4d: LOGLO (log table low bytes, 1..511)
$B000-$B1FF  F4d: LOGHI (= LOGLO + 512)
$B200-$B2FF  F4d: ALOG (antilog)
$B300-$B4FF  F4d: per-slot face caches (FCACHE0, 5 x 101)
$B500-$B6FF  F7b: sun span heap (2 buffers x 112 rows x 2 bytes)
$B700-$B7FF  F8: combat state (explosions, lasers, tactics)
$B800-$B83F  F9: GALWS (galaxy seeds, system record, current system, text cursor, chart row map)
$B840-$B87F  F10: MKTWS (MFLUCT, CASH, CARGO contiguous for F13; market, cursor, key state)
$B880-$B887  F11: HYPWS (chart cursor HCP +0, target HTX +2, distance HDST +4, FUEL word +6: S1, adjoins CMDRX)
$B888-$B89F  CMDRX: commander extras (kills, rating, legal, equipment, missiles) — phase 2
$B8A0-$B8FF  pool (96)
$B900-$B97F  pool
$B980-$B9FF  stack (STACKTOP $BA00), moved from $7F80 on 12 Nov
$BA00-$BAFF  SINTAB (S1: built at start from a quarter wave)
$BB00-$BBF9  FSML (S1: 4x5 font unpacked at start)
$BC00-$BDFF  pool
$BE00-$BEFF  F9b: chart star list (placement of names)
$BF00-$BFFF  F9b: token address table (built by GINIT)
(pool: $B8A0-$B8FF, $B900-$B97F, $BC00-$BDFF)
```

## 5a. 32K memory rules (6 Nov)

- **Code must run below $8000.** An opcode fetched at $8000+ with bit 6 clear is turned into a display NOP by the ULA, so $8000–$BFFF is **data only**.
- **The .P stays below the screen / $8000.** Everything above $8000 is created at run time (tables built at start, workspaces, line heaps, screen buffers). Static data (blueprints, text, sine) ships in the .P below $8000.
- **Test passed 6 Nov (emulator): the WRX screen can live at $8000+.** `build/wrx_screen_8000.p` is the F1 test card with `SCREEN = $8000`.
  - **If it displays correctly:** two screen buffers at $8000 and $9200 (double buffering, flicker-free like the prototype), runtime tables and workspaces at $A400–$BFFF (7K), and $4082–$7F7F (~15.8K) for code + static data. The 16K-era feature cuts (§3) are revisited.
  - **If not:** single EOR screen at $6E00 as now; $8000–$BFFF holds tables and workspaces, freeing ~1.7K below $8000 for code.
  - Either way the result must be re-checked on the real RAM pack when it arrives: whether RAM above $8000 answers WRX refresh reads depends on the pack.

## 6. Conventions

- **Reserved registers while WRX runs (ROM NMI chain):** IX = display vector, IY = $4000, AF' = NMI line counter; interrupts stay disabled. Game code never touches IX, IY or AF'. The alternate set BC', DE', HL' (via `EXX`) is free for game code: the display path does not use it (F4's projection does). Ship code addresses the current ship block through HL or a pointer variable, not IX.
- **Numbers:** two's complement. Positions 24-bit signed. Orientation vectors 16-bit 2.14 (1.0 = $4000) for flight; the prototype's 8-bit s.6 matrix is fine for drawing one view but not for accumulated rotation.
- **Multiply:** quarter squares (`src/maths.asm`, F3). `MULS` signed 8×8 is exact over the full range: 103 T when |B±C| ≤ 127, ≈ 146 T mean, 215 T max. Budget ≈ 100 T per multiply in hot loops, 150 T elsewhere. A hot loop whose operands are provably in range (|B±C| ≤ 127, e.g. s.6 matrix × vertex coords ≤ 63) may inline the prototype's unchecked form (96 T), with an `ASSERT`/comment stating why it is in range.
- **Divide:** ≈ 830 T (`DIV16`). Never per vertex: one reciprocal per object, then multiplies.
- **Sine:** `SIN`/`COS` give 127·sin (s.7). A product with a 2.14 value needs no rescale beyond the usual shift; treat 127 as 1.0 (0.8% low, acceptable).
- **Drawing:** ink mode by default, back buffer erased per object by bounding box (§4). Polarity (`INVERT`) is handled inside `gfx.asm`; callers never test it.
- **Style:** minimalist and efficiency-focused; don't split one-use blocks into routines unless it removes real duplication or simplifies the caller. Speed beats elegance on hot paths. SMC allowed, marked `; SMC` (the prototype patches matrix immediates into `XVERT`).
- **Files:** `src/main.asm` includes `src/<module>.asm`; header comment per module (purpose, entry points, registers in/out/clobbered). Constants in `src/config.asm`.
- **Sizes:** each module brackets itself with `<MODULE>_START`/`<MODULE>_END`; `tools/sizes.py` reads the `.sym` file and fails the build if a budget in PLAN.md is exceeded.

## 6a. Performance targets (6 Nov, after F4)

Measured: one Cobra update (orient + clear + draw) ≈ 165K T = 7.2 frames ≈ 7 updates/s; ≈ 70% of it is per-vertex work (≈ 4K T per vertex), lines ≈ 21%. On ≈ 22,900 T per frame this would give 2–3 updates/s with three ships, which is too slow.

**Correction 7 Nov (X2):** the real per-vertex cost after F4c is ≈ 4.3K T (projection 2.4K), and a far `DRAWSHIP` ≈ 88–90K, not 74–76K; a held far ship averages ≈ 26.5K per update. F4d (log projection, exact face reuse, mirror pairs) is the response.

**Revised 7 Nov after F4b.** F4b brought one Cobra from ≈ 175K to ≈ 130K T (demo mean) and showed the floor: ≈ 21K T fixed per ship (matrix, 13 faces, edge pass) + ≈ 3.1K T per vertex + lines (10K far, 45K close). The original targets (40K mean, 15K far) are not reachable by drawing alone, so the targets move and the method changes:

- **Targets:** **≥ 6 updates/s with 2 ships at combat range** plus stardust and dashboard (≤ ≈ 8 frames ≈ 180K T per update); **≥ 4 updates/s with 4 ships**; a **far ship ≤ 25K T per update on average**.
- **Method: update distant ships less often, without jitter.** Each slot keeps its last projection (2D points + visible-edge list) in a cache (F4c). Near ships are re-projected every update, mid-range every 2nd, far every 4th; in between the cached lines are redrawn into the back buffer (lines only: ≈ 10K far). Both buffers then show the same image, so a held ship doesn't flicker between two poses. Thresholds are F5's to tune.
- **Held in reserve** (F14, from a whole-frame profile): affine projection for far ships (≈ −20K far, +150 bytes), cheaper exact projection (≈ −0.5K per vertex at ≈ 2 px), cached face visibility for slowly turning ships (≈ −5K), faster lines (20–35% of an update, more when close), 128 instead of 144 display lines (≈ +14% CPU, smaller view).

## 6a-bis. Memory reserves (11 Nov)

(12 Nov: the MSX font is being removed now, F9c, by the user's decision.) If phase 2 runs out of room below $8000, these can be reclaimed, in order of least loss: the MSX 6×8 text font (user, 11 Nov: text screens fall back to the 4×5 font or the ROM font; ≈ 360–400 static + part of F9b's ≈ 115 drawing code), then F9's species and productivity lines (≈ −100) **only as a last resort** (user, 12 Nov: they make it recognisably Elite; cut only if nothing else can be done). The test card and M1 demo (≈ 1,180) are already counted as removed at the end.

## 6b. Memory for speed (user principle, 7 Nov)

**Spend memory to save time wherever it pays** (the "Doom" principle). In our map that means:
- **Gfx's `PIXTAB`/`LMASK` must stay within one page** (ASSERT; at $4604–$4614 after S1): a change in code above it can trip the ASSERT.
- **Tables go in upper RAM ($8000–$BFFF), built at start**: they cost no `.P` size, no load time and no code space below $8000. Pool (11 Nov): $B880–$B8FF, plus $AA00–$ABFF and $B300–$B4FF once F4f lands, allocated by the architect on request.
- **Unrolling and specialised copies of hot loops are welcome** but cost code space below $8000, which is the scarce resource (≈ 14K for code + static data together). Budgets in PLAN.md are raised for proven speed gains; report T saved per byte spent.
- Candidates already known: 9-bit-index quarter squares (1K, removes `MULS`'s overflow correction: every multiply at the fast path), screen row-address table (288 bytes, replaces the y×32 shifts in `ADDR`), log/antilog tables for perspective (512, X2), per-ship product tables (X2), unrolled line and clear loops (X1, F14).

## 7. Where things live

- **Source of truth: `~/Desktop/Projects/Elite81`** on the user's Mac: `docs/`, `src/`, `tools/`, `build/`. `Resources/` holds reference material (the TestRenderer prototype) and is not changed.
- Feature threads link to that computer and work in the folder. The claude.ai Project holds only pointers to these docs.
- Git repo at the Elite81 root (user, 6 Nov); `build/` is ignored. Feature threads commit their own work; the architect commits doc changes.

## 8. Prototype review (Resources/TestRenderer, 31 Oct 2026)

Rotating Cobra Mk III (28 vertices, 38 edges, 13 faces, Elite blueprint scaled), back-face culling, perspective table, Bresenham with SMC step direction, QAOP + ZXpand+ joystick, AY "ping", two builds (black-on-white / white-on-black). `gen.py` generates `model.inc` and is a bit-exact Python reference renderer — a ready-made test oracle.

| Part | Bytes |
|---|---|
| Code ($4082–$4851, incl. 96-byte caption font, AY + joystick) | 2,000 |
| Model (verts 84, edges 152, faces 65) | 301 |
| Tables (sine 256, perspective 256) | 512 |
| Full D_FILE (removable) | 793 |
| Runtime: quarter squares 512, work arrays ≈ 200, two screens 9,216 | — |

Reusable as-is: WRX driver, `.P` packaging, quarter-square multiply, line draw, face culling. Must change for the game: single EOR buffer, 16-bit orientation, clipping, line heaps, 2.14 matrices, collapsed D_FILE.
