#!/usr/bin/env python3
"""X1: line-algorithm experiment (docs/PLAN.md, X1).  Not part of the game tests.

Runs the four routines in exp/build/lines.bin (exp/build.sh) on
  - the visible lines of the 64 F4 demo poses (tools/test_ship.py's model,
    clipped exactly as DRAWSHIP clips them), drawn one pose at a time;
  - random lines by octant and length (5-255 px along the major axis).
A, B and C must match Bresenham as gen.py draws it, pixel for pixel; D
(Elite's DDA) is scored by differing pixels and worst distance from the true
line.  Also checks no variant changes memory outside the screen.
Prints bytes, T per pose (mean/max), T/px by slope class, exactness.
Usage (repo root): sh exp/build.sh && python3 exp/x1.py [-n 2000]"""
import argparse, math, random, re, sys
import z80

ap = argparse.ArgumentParser()
ap.add_argument('-n', type=int, default=2000, help='random lines')
ap.add_argument('--guard', type=int, default=300, help='lines checked for stray writes')
a = ap.parse_args()

# ---- ship model from tools/test_ship.py (its definitions only) ---------------
src = open('tools/test_ship.py').read()
argv, sys.argv = sys.argv, ['test_ship.py', '--p', 'exp/build/game.p',
                            '--sym', 'exp/build/game.sym', '-n', '0']
G = {'__name__': 'test_ship'}
exec(compile(src[:src.index('# demo orientations')], 'tools/test_ship.py', 'exec'), G)
sys.argv = argv

poses = []
for i in range(64):
    want = G['model']((0, 0, 146 + 8 * i), G['axes_from']((i * 37) & 255, (i * 11) & 255))
    segs = []
    for v1, v2, f1, f2 in want['E']:
        if want['vis'][f1] or want['vis'][f2]:
            A, B = want['verts'][v1], want['verts'][v2]
            s = (A[0], A[1], B[0], B[1]) if not A[2] | B[2] else G['clip'](A[0], A[1], B[0], B[1])
            if s:
                segs.append(tuple(s))
    poses.append(segs)

# ---- the line machine ---------------------------------------------------------
sym = {}
for line in open('exp/build/lines.sym'):
    mm = re.match(r'(\S+): EQU 0x([0-9A-Fa-f]+)', line)
    if mm:
        sym[mm.group(1)] = int(mm.group(2), 16)
SCR, NL, VH = sym['SCREEN'], sym['NLINES'], sym['VIEWH']
SSIZE = NL * 32
m = z80.Z80Machine()
m.set_memory_block(0x6000, open('exp/build/lines.bin', 'rb').read())
TRAP, SP = 0x3FF0, 0x7F00
m.memory[TRAP] = 0x76
m.set_breakpoint(TRAP)
BLANK = bytes(SSIZE)

def mem(lo, hi):
    return bytes(m.memory[i] for i in range(lo, hi))

def call(label, x0, y0, x1, y1):
    m.b, m.c, m.d, m.e = x0, y0, x1, y1
    m.iy, m.ix = 0x4000, 0x1234
    m.sp = SP - 2
    m.memory[m.sp], m.memory[m.sp + 1] = TRAP & 0xFF, TRAP >> 8
    m.pc = sym[label]
    t = 0
    while m.pc != TRAP and t < 2_000_000:
        m.ticks_to_stop = 100_000
        m.run()
        t += 100_000 - m.ticks_to_stop
    assert m.pc == TRAP and m.ix == 0x1234 and m.iy == 0x4000, label
    return t - 10                     # the final HALT fetch

def bres(x0, y0, x1, y1):
    if x1 < x0:
        x0, y0, x1, y1 = x1, y1, x0, y0
    dx, dy, sy = x1 - x0, abs(y1 - y0), 1 if y1 >= y0 else -1
    x, y, P = x0, y0, []
    if dx >= dy:
        err = dx // 2
        for _ in range(dx + 1):
            P.append((x, y)); x += 1; err -= dy
            if err < 0: err += dx; y += sy
    else:
        err = dy // 2
        for _ in range(dy + 1):
            P.append((x, y)); y += sy; err -= dx
            if err < 0: err += dy; x += 1
    return P

def draw(P):
    s = bytearray(SSIZE)
    for x, y in P:
        s[y * 32 + (x >> 3)] |= 0x80 >> (x & 7)
    return bytes(s)

def pixels(scr):
    return {(xb * 8 + b, y) for y in range(NL) for xb in range(32) if scr[y * 32 + xb]
            for b in range(8) if scr[y * 32 + xb] & (0x80 >> b)}

def dist(P, x0, y0, x1, y1):
    """worst distance of the pixel centres from the true segment"""
    dx, dy = x1 - x0, y1 - y0
    L2 = dx * dx + dy * dy
    w = 0.0
    for x, y in P:
        t = 0 if not L2 else max(0, min(1, ((x - x0) * dx + (y - y0) * dy) / L2))
        w = max(w, math.hypot(x - x0 - t * dx, y - y0 - t * dy))
    return w

def klass(x0, y0, x1, y1):
    dx, dy = abs(x1 - x0), abs(y1 - y0)
    if dy > dx: return 'steep'
    if 8 * dy < dx: return 'v.shallow'
    if 2 * dy < dx: return 'shallow'
    return '45deg'
CLASSES = ('v.shallow', 'shallow', '45deg', 'steep')
VAR = {'A': 'LINE', 'B': 'LINEB', 'C': 'LINEC', 'D': 'LINED'}

fit = {v: {k: [] for k in CLASSES} for v in VAR}
feats = {False: {False: [], True: []}, True: {False: [], True: []}}   # [y-major][demo]
fails = 0
def fail(msg):
    global fails
    fails += 1
    if fails <= 20:
        print('FAIL', msg)

guarded = 0
def run(v, seg):
    """draw seg with variant v on a blank screen -> (T, screen bytes)"""
    global guarded
    m.set_memory_block(SCR, BLANK)
    g = guarded < a.guard
    if g:
        before = mem(0x4000, 0x10000)
    t = call(VAR[v], *seg)
    scr = mem(SCR, SCR + SSIZE)
    if g:
        after = mem(0x4000, 0x10000)
        bad = [0x4000 + i for i in range(len(after)) if after[i] != before[i]
               and not SCR <= 0x4000 + i < SCR + SSIZE and not 0x6000 <= 0x4000 + i < 0x8000]
        if bad:
            fail(f"{v} {seg} wrote outside the screen at {[hex(x) for x in bad[:4]]}")
    return t, scr

stats = {v: {'pose': [], 'cls': {k: [0, 0, 0] for k in CLASSES},      # lines, px, T
             'rcls': {k: [0, 0, 0] for k in CLASSES}} for v in VAR}
dstat = {'demo': [0, 0, 0, 0.0], 'rand': [0, 0, 0, 0.0]}               # lines, lines differing, px differing, worst
adist = 0.0

def one(seg, where):
    global adist, guarded
    P = bres(*seg)
    want = draw(P)
    n = len(P)
    k = klass(*seg)
    out = {}
    for v in VAR:
        t, scr = run(v, seg)
        out[v] = t
        st = stats[v]['cls' if where == 'demo' else 'rcls'][k]
        st[0] += 1; st[1] += n; st[2] += t
        if where == 'rand':
            fit[v][k].append((n, t))
        if v == 'A':
            dx, dy = abs(seg[2] - seg[0]), abs(seg[3] - seg[1])
            lo, hi = min(seg[0], seg[2]), max(seg[0], seg[2])
            feats[dy > dx][where == 'demo'].append(
                ((1, n, dy, (hi >> 3) - (lo >> 3)) if dx >= dy else (1, n, dx), t))
        if v in 'ABC':
            if scr != want:
                fail(f"{v} {where} {seg}: pixels differ")
        else:
            Q = pixels(scr)
            d = dstat[where]
            diff = len(Q - set(P))
            d[0] += 1; d[1] += diff > 0; d[2] += diff
            d[3] = max(d[3], dist(Q, *seg))
            if len(Q) != n:
                fail(f"D {seg}: {len(Q)} pixels, Bresenham {n}")
    adist = max(adist, dist(P, *seg))
    guarded += 1
    return out

for i, segs in enumerate(poses):
    tot = {v: 0 for v in VAR}
    for seg in segs:
        for v, t in one(seg, 'demo').items():
            tot[v] += t
    for v in VAR:
        stats[v]['pose'].append(tot[v])

rnd = random.Random(81)
for i in range(a.n):
    steep = rnd.random() < 0.4
    L = int(math.exp(rnd.uniform(math.log(5), math.log(127 if steep else 255))))
    mn = rnd.randint(0, L - 1 if steep else L)
    if rnd.random() < 0.25:                     # more very shallow / near-45 cases
        mn = rnd.choice([0, 1, L // 9, L // 2, L])
        if steep: mn = min(mn, L - 1)
    dx, dy = (mn, L) if steep else (L, min(mn, VH - 1))
    x0 = rnd.randint(0, 255 - dx)
    y0 = rnd.randint(0, VH - 1 - dy)
    seg = [x0, y0, x0 + dx, y0 + dy]
    if rnd.random() < 0.5:                      # up-right
        seg[1], seg[3] = seg[3], seg[1]
    if rnd.random() < 0.5:                      # either end first
        seg = seg[2:] + seg[:2]
    one(tuple(seg), 'rand')

# ---- report -----------------------------------------------------------------
size = {'A': sym['CLIP'] - sym['LINE'] + 4,     # LINE..FYSTEP + FLUSH
        'B': sym['B_END'] - sym['B_START'],
        'C': sym['C_END'] - sym['C_START'],
        'D': sym['D_END'] - sym['D_START']}
tables = {'A': 0, 'B': 0, 'C': 3 * 128 + 9, 'D': 0}
nl = sum(len(s) for s in poses)
print(f"QMIN = {sym['QMINV']}   demo: 64 poses, {nl} lines; random: {a.n} lines")
print(f"{'':3}{'bytes':>12} {'T/pose mean':>12} {'max':>7} {'vs A':>6}   T/px demo (random):")
print(f"{'':42}" + ''.join(f"{k:>18}" for k in CLASSES))
mA = sum(stats['A']['pose']) / 64
for v in VAR:
    p = stats[v]['pose']
    mean = sum(p) / 64
    row = f"{v:3}{size[v]:>6}{('+' + str(tables[v])) if tables[v] else '':>6} {mean:>12.0f} {max(p):>7} {mA / mean:>5.2f}x  "
    for k in CLASSES:
        d, r = stats[v]['cls'][k], stats[v]['rcls'][k]
        row += f"{d[2] / d[1] if d[1] else 0:>9.1f} ({r[2] / r[1] if r[1] else 0:5.1f})"
    print(row)
print("demo lines by class (lines, px, mean px/line):  " + ', '.join(
    f"{k} {stats['A']['cls'][k][0]} / {stats['A']['cls'][k][1]} / {stats['A']['cls'][k][1] / max(1, stats['A']['cls'][k][0]):.1f}"
    for k in CLASSES))
for v in VAR:
    print(f"  {v} share of T by class (demo): " + ', '.join(
        f"{k} {100 * stats[v]['cls'][k][2] / sum(stats[v]['pose']):.0f}%" for k in CLASSES))
def lsq(pts):
    n = len(pts)
    if n < 2:
        return 0, 0
    sx = sum(x for x, y in pts); sy = sum(y for x, y in pts)
    sxx = sum(x * x for x, y in pts); sxy = sum(x * y for x, y in pts)
    b = (n * sxy - sx * sy) / (n * sxx - sx * sx)
    return (sy - b * sx) / n, b
print("random lines, least-squares T = fixed + per-px * pixels:")
for v in VAR:
    print(f"  {v}: " + ', '.join(f"{k} {lsq(fit[v][k])[0]:5.0f} + {lsq(fit[v][k])[1]:5.1f}/px" for k in CLASSES))
def solve(rows):
    """least squares by normal equations (Gauss-Jordan)"""
    k = len(rows[0][0])
    M = [[sum(r[i] * r[j] for r, t in rows) for j in range(k)] + [sum(r[i] * t for r, t in rows)]
         for i in range(k)]
    for i in range(k):
        piv = M[i][i]
        M[i] = [x / piv for x in M[i]]
        for j in range(k):
            if j != i:
                f = M[j][i]
                M[j] = [x - f * y for x, y in zip(M[j], M[i])]
    return [M[i][k] for i in range(k)]
cx = solve(feats[False][False] + feats[False][True])
cy = solve(feats[True][False] + feats[True][True])
print(f"A model: x-major T = {cx[0]:.0f} + {cx[1]:.1f}/px + {cx[2]:.1f}/y-step + {cx[3]:.1f}/byte; "
      f"y-major T = {cy[0]:.0f} + {cy[1]:.1f}/px + {cy[2]:.1f}/x-step")
tot = [0] * 6
for r, t in feats[False][True]:
    tot[0] += cx[0]; tot[1] += cx[1] * r[1]; tot[2] += cx[2] * r[2]; tot[3] += cx[3] * r[3]
for r, t in feats[True][True]:
    tot[0] += cy[0]; tot[4] += cy[1] * r[1]; tot[5] += cy[2] * r[2]
T = sum(tot)
print(f"A on the demo poses, by the model: per-line fixed {100 * tot[0] / T:.0f}%, x-major pixels "
      f"{100 * tot[1] / T:.0f}%, x-major y-steps {100 * tot[2] / T:.0f}%, x-major byte stores "
      f"{100 * tot[3] / T:.0f}%, y-major pixels {100 * tot[4] / T:.0f}%, y-major x-steps {100 * tot[5] / T:.0f}%")
for w, d in dstat.items():
    print(f"D {w}: {d[1]} of {d[0]} lines differ from Bresenham, {d[2]} pixels moved, "
          f"worst distance {d[3]:.2f} px (Bresenham {adist:.2f})")
print("A, B, C pixel-exact" if not fails else f"{fails} FAILURES")
sys.exit(1 if fails else 0)
