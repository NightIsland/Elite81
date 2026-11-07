# X2 — vertex pipeline experiment (not part of the game build)

Measures ways to cut DRAWSHIP's per-vertex cost.  `src/` is not changed:
`ship_x2.asm` is a copy of `src/ship.asm` (F4c) with the vertex stage and
`PROJ` switchable, assembled with the game's own `display`, `maths` and `gfx`
modules into a raw binary at $4082.  Report: `docs/PLAN.md`, Results, X2.

| Build | `ROT` `PRJ` `PSH` | What |
|---|---|---|
| A | 0 0 0 | baseline (F4c): patch v into XVERT, 9 multiplies, RECIP + 2 × PMUL |
| B | 1 0 0 | shared products: per-ship table of matrix column × each distinct coordinate value (marked entries only, negatives negated from their twin); vertex = 3 table offsets, RV = X + Y + Z |
| C | 2 0 0 | mirror pairs: vertices reordered into (x,y,z), (−x,y,z); YZ = M·(0,y,z), AX = M·(x,0,0) once per pair, RV = YZ ± AX |
| D | 0 1 0 | log projection: offset = antilog(log\|q\| − log M + 4), 8.8 logs of 1..255 |
| D9 | 0 2 0 | D with log tables over 1..511 |
| D10 | 0 3 0 | D9 with the per-ship pre-normalisation one bit finer (Zc 256..511) |
| E | `PSH=1` | with B: table entries pre-shifted (rounded) and centred, PROJE has no shifts |

Combinations: BE, BD, CD, CD9, CD10, BED, BED9 (see `vars.sh`).  The log
builds keep F4c's RECIP + PMUL for offsets ≥ 256 px (off screen) so clipping
keeps its precision.  Antilog table = floor(256·2^(f/256)) − 256 (implicit top
bit), which makes the shifted result exactly rounded.  Experiment-only upper
RAM: logs $AC00 (2 or 4 pages), antilog $B000, B's table $B100 and marks
$B200, variables $B300.  The harness pokes the log tables (no Z80 builder).

    tools/setup.sh                  # sjasmplus + z80 (as for the game)
    exp/x2/vars.sh                  # build every variant -> exp/x2/build/
    python3 exp/x2/x2.py -n 600     # all variants (a few seconds) -> results.txt format
    python3 exp/x2/prof.py CD10 64 65 66   # instruction-level profile of poses 64..
    python3 exp/x2/guard.py D10 CD10       # no writes outside DRAWSHIP's areas
    python3 exp/x2/test_logc.py D10        # LOGC against logmodel.py
    python3 exp/x2/logmodel.py             # log-table design errors
    python3 exp/x2/facecache.py            # how often face visibility changes per update

`x2.py`: 64 F4 demo poses + N random poses (z 146–8,000 log-uniform, |x| ≤
0.45 z, |y| ≤ 0.2 z, random axes).  B and C are checked bit-identical to A
(pixels, box, every projected vertex); all variants report vertex error against
the exact projection of the 2.14 pose (on-screen vertices, and off-screen ones
within 2,000 px, which feed CLIP).  `results.txt` is the run reported in PLAN.md.
