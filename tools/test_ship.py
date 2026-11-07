#!/usr/bin/env python3
"""F4 tests: the 3D ship pipeline in the Z80 emulator against Python.

A bit-exact Python model of DRAWSHIP (matrix rounding, back-face test,
rotation, normalised-Z projection with RECIP, outcodes, box, CLIP, Bresenham)
must give the same projected vertices, visible faces, box and pixels.  Floats
check the integer pipeline: projection error against the exact projection of
the s.6-rotated vertex, whole-pipeline error against the 2.14 axes, and
back-face decisions against exact geometry.  Also: RECIP table, writes outside
the allowed areas, T-states, and a PNG sequence of the spinning Cobra.
Usage: test_ship.py [--p build/elite81.p] [--sym build/elite81.sym]
                    [--png build/ship_seq.png] [-n 1500] [--type 1]
--type picks the blueprint for the pose and cache tests (1 = Coriolis);
the demo STEP and edge-mix sections always use the Cobra."""
import argparse, math, random, re, sys
import _vendorpath  # noqa: F401  (prebuilt z80 if not installed)
import z80

ap = argparse.ArgumentParser()
ap.add_argument('--p', default='build/elite81.p')
ap.add_argument('--sym', default='build/elite81.sym')
ap.add_argument('--png')
ap.add_argument('-n', type=int, default=1500, help='random cases')
ap.add_argument('--type', type=int, default=0, help='blueprint (S_TYPE) for the pose tests')
a = ap.parse_args()

sym = {}
for line in open(a.sym):
    mm = re.match(r'(\S+): EQU 0x([0-9A-Fa-f]+)', line)
    if mm:
        sym[mm.group(1)] = int(mm.group(2), 16)
NL, VH, BG = sym['NLINES'], sym['VIEWH'], sym['BG']
CENX, CENY = sym['CENX'], sym['CENY']
SSIZE = NL * 32

m = z80.Z80Machine()
m.set_memory_block(0x4009, open(a.p, 'rb').read())
TRAP = 0x3FF0
m.memory[TRAP] = 0x76
m.set_breakpoint(TRAP)
rnd = random.Random(4)

def mem(lo, hi):
    return bytes(m.memory[i] for i in range(lo, hi))
def rd16(ad): return m.memory[ad] | m.memory[ad + 1] << 8
def wr16(ad, v):
    m.memory[ad], m.memory[ad + 1] = v & 255, (v >> 8) & 255
s8 = lambda x: x - 256 if x & 0x80 else x
s16 = lambda x: (x & 0xFFFF) - 65536 if x & 0x8000 else x & 0xFFFF

ALLOWED = set()
def allow(lo, hi): ALLOWED.update(range(lo, hi))
allow(sym['STACKTOP'] - 96, sym['STACKTOP'])
allow(sym['SHIP_START'], sym['SHIP_END'])            # SMC
allow(sym['GFX_START'], sym['GFX_END'])              # gfx SMC and work
allow(sym['M32'], sym['M32'] + 3)
allow(sym['SHIPWS'], sym['SHIPWS'] + 256)
allow(sym['SHIP'], sym['CB'] + 1)                     # demo variables
allow(sym['CACHE0'], sym['CACHE0'] + sym['CACHESZ'])  # slot 0 projection cache
LOW = (0x4009, 0xC000)

def call(label, guard=True, **regs):
    scr = sym['SCREEN'] if m.memory[sym['DRAWBUF']] == sym['SCREEN'] >> 8 else sym['SCREEN_B']
    before = mem(*LOW) if guard else None
    for r, v in regs.items():
        setattr(m, r, v)
    m.iy, m.ix = 0x4000, 0x1234
    m.sp = sym['STACKTOP'] - 2
    m.memory[m.sp], m.memory[m.sp + 1] = TRAP & 0xFF, TRAP >> 8
    m.pc = sym[label]
    t = 0
    while m.pc != TRAP and t < 20_000_000:
        m.ticks_to_stop = 100_000
        m.run()
        t += 100_000 - m.ticks_to_stop
    assert m.pc == TRAP and m.ix == 0x1234 and m.iy == 0x4000, label
    if guard:
        after = mem(*LOW)
        bad = [LOW[0] + i for i in range(len(after)) if after[i] != before[i]
               and LOW[0] + i not in ALLOWED and not scr <= LOW[0] + i < scr + SSIZE]
        assert not bad, f"{label} wrote outside its areas at {[hex(x) for x in bad[:5]]}"
    return t - 10

call('MKSQ', guard=False)
call('MKRECIP', guard=False)
fails = 0
def check(name, ok, info=''):
    global fails
    if not ok:
        fails += 1
        if fails <= 25:
            print(f"FAIL {name} {info}")

# ---- RECIP ------------------------------------------------------------------
RT = [rd16(sym['RECIP'] + 2 * i) for i in range(128)]
check('RECIP', RT == [round(2 ** 22 / (M + 0.5)) for M in range(128, 256)])

# ---- blueprint from memory ----------------------------------------------------
def blueprint(t):
    bp = rd16(sym['BLUETAB'] + 2 * t)
    nv, ne, nf, r, vd, neh, det = (m.memory[bp + i] for i in range(7))
    p = bp + 7
    V = [tuple(s8(m.memory[p + 3 * i + j]) for j in range(3)) for i in range(nv)]
    p += 3 * nv
    E = [tuple(m.memory[p + 4 * i + j] for j in range(4)) for i in range(ne)]
    p += 4 * ne
    F = [(tuple(s8(m.memory[p + 5 * i + j]) for j in range(3)), s16(rd16(p + 5 * i + 3)))
         for i in range(nf)]
    return V, E, F, r, vd, neh, det

SIN = [s8(m.memory[sym['SINTAB'] + i]) for i in range(256)]

# ---- Python model of DRAWSHIP --------------------------------------------------
def outc(x, y):
    return (x < 0) | (x > 255) << 1 | (y < 0) << 2 | (y >= VH) << 3

def clip(x0, y0, x1, y1):
    """gfx CLIP exactly: Cohen-Sutherland, crossings from the original line."""
    cur, org = [x0, y0, x1, y1], [x0, y0, x1, y1]
    while True:
        c0, c1 = outc(cur[0], cur[1]), outc(cur[2], cur[3])
        if not c0 | c1:
            return cur
        if c0 & c1:
            return None
        if not c0:
            cur = cur[2:] + cur[:2]
            continue
        e = c0 & -c0
        b = {1: 0, 2: 255, 4: 0, 8: VH - 1}[e]
        sw = e < 4
        if sw:                                   # x edge: exchange x and y
            cur = [cur[1], cur[0], cur[3], cur[2]]
            o = [org[1], org[0], org[3], org[2]]
        else:
            o = org
        d, n, dx = abs(o[3] - o[1]), abs(b - o[1]), o[2] - o[0]
        q = (abs(dx) * n + (d >> 1)) // d
        cur[0], cur[1] = o[0] + (-q if dx < 0 else q), b
        if sw:
            cur = [cur[1], cur[0], cur[3], cur[2]]

def bres(scr, x0, y0, x1, y1):
    if x1 < x0:
        x0, y0, x1, y1 = x1, y1, x0, y0
    dx, dy, sy = x1 - x0, abs(y1 - y0), 1 if y1 >= y0 else -1
    x, y = x0, y0
    if dx >= dy:
        err = dx // 2
        for _ in range(dx + 1):
            scr[y * 32 + (x >> 3)] |= 0x80 >> (x & 7)
            x += 1; err -= dy
            if err < 0: err += dx; y += sy
    else:
        err = dy // 2
        for _ in range(dy + 1):
            scr[y * 32 + (x >> 3)] |= 0x80 >> (x & 7)
            y += sy; err -= dx
            if err < 0: err += dy; x += 1

def ship_bytes(pos, axes, typ=0):
    b = bytearray(36)
    for i, p in enumerate(pos):
        b[3 * i:3 * i + 3] = (p & 0xFFFFFF).to_bytes(3, 'little')
    for i, w in enumerate(w for ax in axes for w in ax):
        b[9 + 2 * i:11 + 2 * i] = (w & 0xFFFF).to_bytes(2, 'little')
    b[29] = typ
    return b

def model(pos, axes, typ=0):
    """-> dict(none / dot / verts {i: (x, y, oc)}, vis, box, pixels bytearray)"""
    V, E, F, r, vd, neh, det = blueprint(typ)
    out = {'box': (255, 0, 255, 0), 'pix': bytearray(SSIZE), 'verts': {}, 'vis': None,
           'nlines': 0}
    if any(not -32768 <= p <= 32767 for p in pos):
        return out
    px, py, pz = pos
    r98 = r + (r >> 3)
    if pz <= 0:
        return out
    neg = lambda v: s16(-v)
    if s16(abs(px) if px != -32768 else px) - (pz >> 1) - r98 > 0 or \
       s16(abs(py) if py != -32768 else py) - (pz >> 2) - r98 > 0:
        return out
    if pz < 128:                                        # pre-normalisation
        sh, zc = 1, 2 * pz
    else:
        sh, zc = 2, pz
        while zc >= 256:
            zc >>= 1; sh += 1
    xc, yc = (px * 64) >> sh, (py * 64) >> sh
    box = [255, 0, 255, 0]
    def proj(rv):
        qx, qy, M = s16(xc + (rv[0] >> sh)), s16(yc + (rv[1] >> sh)), zc + (rv[2] >> (sh + 4))
        if M >= 256:
            M, qx, qy = M >> 1, qx >> 1, qy >> 1
        elif M < 128:
            M, qx, qy = 2 * M, s16(2 * qx), s16(2 * qy)
        rh, rl = RT[M - 128] >> 8, RT[M - 128] & 255
        pm = lambda q: (q * rh + 2 * ((q >> 8) * (rl >> 1)) + 0x240) >> 10   # PMUL
        ox, oy = pm(qx), pm(qy)
        sx, sy = s16(CENX + ox), s16(CENY - oy)
        cx = sx if 0 <= sx <= 255 else (0 if sx < 0 else 255)
        cy = sy if 0 <= sy < VH else (0 if sy < 0 else VH - 1)
        box[0], box[1] = min(box[0], cx), max(box[1], cx)
        box[2], box[3] = min(box[2], cy), max(box[3], cy)
        return sx, sy, 0 if 0 <= sx <= 255 and 0 <= sy < VH else 1
    if pz >> 8 >= vd:
        sx, sy, oc = proj((0, 0, 0))
        if oc:
            return out
        out['pix'][sy * 32 + (sx >> 3)] |= 0x80 >> (sx & 7)
        out['box'], out['nlines'] = tuple(box), 1
        out['dot'] = (sx, sy)
        return out
    if pz < max(2 * r, 64):
        return out
    if pz >= det * 16:                                  # level of detail
        E = E[:neh]
    M = [[s8(((axes[c][rr] + 128) >> 8) & 255) for c in range(3)] for rr in range(3)]
    def fit(w, lim):
        mx, n = max(abs(x) for x in w), 0
        while mx >> n >= lim:
            n += 1
        return [x >> n for x in w], n
    Ps, k = fit(list(pos), 127)
    W, j = fit([sum(M[rr][c] * Ps[rr] for rr in range(3)) for c in range(3)], 67)
    e = min(max(k + j - 6, 0), 13)
    vis = [(sum(n[i] * W[i] for i in range(3)) + (d >> e)) < 0 for n, d in F]
    need = set()
    for v1, v2, f1, f2 in E:
        if vis[f1] or vis[f2]:
            need |= {v1, v2}
    for i in sorted(need):
        rv = [sum(M[rr][c] * V[i][c] for c in range(3)) for rr in range(3)]
        out['verts'][i] = proj(rv) + (rv,)
    for v1, v2, f1, f2 in E:
        if vis[f1] or vis[f2]:
            A, B = out['verts'][v1], out['verts'][v2]
            if not A[2] | B[2]:
                bres(out['pix'], A[0], A[1], B[0], B[1])
                out['nlines'] += 1
            else:
                c = clip(A[0], A[1], B[0], B[1])
                if c:
                    bres(out['pix'], *c)
                    out['nlines'] += 1
    out['vis'], out['box'], out['M'], out['E'] = vis, tuple(box), M, E
    return out

def to_screen(pix):
    return bytes((b ^ (0xFF if BG else 0)) for b in pix)

def drawbuf():
    return sym['SCREEN'] if m.memory[sym['DRAWBUF']] == sym['SCREEN'] >> 8 else sym['SCREEN_B']

def run_ship(pos, axes, typ=0):
    S = drawbuf()
    m.set_memory_block(S, bytes([BG]) * SSIZE)
    m.set_memory_block(sym['SHIP'], bytes(ship_bytes(pos, axes, typ)))
    t = call('DRAWSHIP', hl=sym['SHIP'], de=sym['BOXA'])
    return t, mem(S, S + SSIZE), tuple(m.memory[sym['BOXA'] + i] for i in range(4))

def axes_from(yaw, pitch):
    sa, ca, sb, cb = SIN[yaw], SIN[(yaw + 64) & 255], SIN[pitch], SIN[(pitch + 64) & 255]
    return [(ca * 128, sb * sa, -cb * sa), (0, cb * 128, sb * 128), (sa * 128, -sb * ca, cb * ca)]

def rand_axes():
    """Random rotation as 2.14 words (unit vectors, columns orthonormal)."""
    q = [rnd.gauss(0, 1) for _ in range(4)]
    n = math.sqrt(sum(x * x for x in q)); w, x, y, z = (c / n for c in q)
    R = [[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
         [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
         [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]]
    return [tuple(round(R[rr][c] * 16384) for rr in range(3)) for c in range(3)]

V, E, F, RAD, VD, NEH, DET = blueprint(a.type)
stats = {'proj': 0.0, 'pipe': 0.0, 'cull_bad': 0, 'cull_n': 0, 'clipped': 0, 'dots': 0,
         'none': 0, 'drawn': 0}
times = []

cstat = {'cached': 0, 'full': 0, 'full_far': 0, 't': []}
def check_cache(got, box, want, pos, tag):
    """DRAWCACHE must redraw exactly what DRAWSHIP drew, or report full."""
    nl = m.memory[sym['CACHE0'] + 4]
    full = want['nlines'] > sym['CMAXL']
    check('cache full flag', (nl == 0xFF) == full, f"{tag} nl={nl} lines={want['nlines']}")
    if full:
        cstat['full'] += 1
        cstat['full_far'] += pos[2] >= 384
        return
    cstat['cached'] += 1
    S = drawbuf()
    m.set_memory_block(S, bytes([BG]) * SSIZE)
    m.set_memory_block(sym['BOXB'], bytes(4))
    t = call('DRAWCACHE', hl=sym['CACHE0'], de=sym['BOXB'])
    check('DRAWCACHE no carry', not m.f & 1, tag)
    check('DRAWCACHE pixels', mem(S, S + SSIZE) == got, f"{tag} pos={pos}")
    check('DRAWCACHE box', tuple(m.memory[sym['BOXB'] + i] for i in range(4)) == box, tag)
    cstat['t'].append((pos[2], t, nl))

def compare(pos, axes, tag):
    t, got, box = run_ship(pos, axes, a.type)
    want = model(pos, axes, a.type)
    check_cache(got, box, want, pos, tag)
    check('pixels', got == to_screen(want['pix']), f"{tag} pos={pos}")
    check('box', box == want['box'], f"{tag} pos={pos} got {box} want {want['box']}")
    if want['vis'] is not None:
        stats['drawn'] += 1
        times.append((pos[2], t, len(want['verts'])))
        vis = [m.memory[sym['VIS'] + f] for f in range(len(F))]
        check('vis', vis == [int(v) for v in want['vis']], tag)
        for i, (sx, sy, oc, rv) in want['verts'].items():
            p = sym['PV'] + 4 * i
            check('vertex', (s16(rd16(p)), s16(rd16(p + 2))) == (sx, sy), f"{tag} v{i}")
            X, Y, Z = (pos[c] + rv[c] / 64 for c in range(3))            # s.6 rotated
            ex, ey = CENX + 256 * X / Z, CENY - 256 * Y / Z
            if oc == 0:
                stats['proj'] = max(stats['proj'], abs(ex - sx), abs(ey - sy))
                tx, ty, tz = (pos[c] + sum(axes[k][c] / 16384 * V[i][k] for k in range(3))
                              for c in range(3))
                stats['pipe'] = max(stats['pipe'], abs(CENX + 256 * tx / tz - sx),
                                    abs(CENY - 256 * ty / tz - sy))
            else:
                stats['clipped'] += 1
        for f, (n, d) in enumerate(F):                    # exact back-face test
            Wt = [sum(axes[c][rr] / 16384 * pos[rr] for rr in range(3)) for c in range(3)]
            s = sum(n[i] * Wt[i] for i in range(3)) + d
            stats['cull_n'] += 1
            if (s < 0) != want['vis'][f] and abs(s) > 0.03 * 60 * math.dist((0, 0, 0), pos):
                stats['cull_bad'] += 1
                check('cull vs exact', False, f"{tag} face {f} s={s:.0f}")
    elif 'dot' in want:
        stats['dots'] += 1
    else:
        stats['none'] += 1

# demo orientations at demo distances, and random poses
for i in range(64):
    compare((0, 0, 146 + 8 * i), axes_from((i * 37) & 255, (i * 11) & 255), f"demo{i}")
for i in range(a.n):
    z = int(math.exp(rnd.uniform(math.log(60), math.log(12000))))
    x = int(rnd.uniform(-0.7, 0.7) * z)
    y = int(rnd.uniform(-0.4, 0.4) * z)
    compare((x, y, z), rand_axes(), f"rand{i}")
for pos in [(0, 0, 113), (0, 0, 114), (0, 0, 7167), (0, 0, 7168), (0, 0, 32767), (0, 0, -500),
            (0, 0, 0), (40000, 0, 500), (0, -40000, 500), (5000, 0, 500), (0, 0, 70000),
            (-32768, 0, 30000), (300, 0, 400), (0, 150, 400), (-250, -100, 300)]:
    compare(pos, axes_from(20, 40), f"edge{pos}")

# ---- EOR: DRAWSHIP then DRAWCACHE in EOR mode leaves the buffer blank ---------
m.memory[sym['DRAWBUF']] = sym['SCREEN'] >> 8
eor_ok = 0
for i in range(40):
    z = 400 + 150 * i
    S = drawbuf()
    m.set_memory_block(S, bytes([BG]) * SSIZE)
    m.set_memory_block(sym['SHIP'], bytes(ship_bytes((rnd.randint(-z // 3, z // 3), 0, z), rand_axes())))
    call('GMODE', a=sym['GM_EOR'])
    call('DRAWSHIP', hl=sym['SHIP'], de=sym['BOXA'])
    drew = mem(S, S + SSIZE) != bytes([BG]) * SSIZE
    call('DRAWCACHE', hl=sym['CACHE0'], de=sym['BOXB'])
    check('EOR redraw erases', mem(S, S + SSIZE) == bytes([BG]) * SSIZE, f"eor{i}")
    eor_ok += drew
call('GMODE', a=sym['GM_INK'])

# ---- demo STEP: double buffer, box clear --------------------------------------
m.memory[sym['DRAWBUF']] = sym['SCREEN'] >> 8
m.set_memory_block(sym['SCREEN'], bytes([BG]) * SSIZE * 2)
m.set_memory_block(sym['SHIP'], bytes(36))           # as loaded: x = y = 0
for lab in ('BOXA', 'BOXB'):
    m.set_memory_block(sym[lab], bytes([255, 0, 255, 0]))
frames, steps = [], []
for i in range(24):
    wr16(sym['YAW'], i * 0x0D00 // 2)
    wr16(sym['PITCH'], i * 0x0580 // 2)
    wr16(sym['ZPH'], 0x4000 + i * 0x0B00)
    steps.append(call('STEP'))
    S = drawbuf()
    got = mem(S, S + SSIZE)
    ax = [tuple(s16(rd16(sym['SHIP'] + 9 + 6 * c + 2 * k)) for k in range(3)) for c in range(3)]
    zz = s16(rd16(sym['SHIP'] + 6))
    check('STEP axes', ax == axes_from(m.memory[sym['YAW'] + 1], m.memory[sym['PITCH'] + 1]))
    check('STEP z', zz == 400 + 2 * SIN[m.memory[sym['ZPH'] + 1]])
    check('STEP pixels', got == to_screen(model((0, 0, zz), ax)['pix']), f"step{i}")
    frames.append(got)
    m.memory[sym['DRAWBUF']] ^= (sym['SCREEN'] ^ sym['SCREEN_B']) >> 8   # FLIP, no wait

# ---- edge mix: drawn segments by slope, LINE T-states per class ---------------
# x-major shallow (dy/dx < 1/2), x-major steep (1/2..1, ~45 deg), y-major
mix = {k: [0, 0, 0] for k in ('x-shallow', 'x-steep', 'y-major')}   # lines, px, T
segs_all = 0
for i in range(64):
    want = model((0, 0, 146 + 8 * i), axes_from((i * 37) & 255, (i * 11) & 255))
    for v1, v2, f1, f2 in want['E']:
        if not (want['vis'][f1] or want['vis'][f2]):
            continue
        A, B = want['verts'][v1], want['verts'][v2]
        seg = (A[0], A[1], B[0], B[1]) if not A[2] | B[2] else clip(A[0], A[1], B[0], B[1])
        if not seg:
            continue
        dx, dy = abs(seg[2] - seg[0]), abs(seg[3] - seg[1])
        k = 'y-major' if dy > dx else ('x-steep' if 2 * dy >= dx else 'x-shallow')
        t = call('LINE', guard=False, b=seg[0], c=seg[1], d=seg[2], e=seg[3])
        mix[k][0] += 1; mix[k][1] += max(dx, dy) + 1; mix[k][2] += t
        segs_all += 1

# ---- report -------------------------------------------------------------------
print(f"cases: {stats['drawn']} drawn, {stats['dots']} dots, {stats['none']} not drawn; "
      f"{stats['clipped']} off-screen vertices")
print(f"projection error (vs exact for the s.6 matrix): max {stats['proj']:.3f} px")
print(f"whole pipeline error (vs exact 2.14 axes):      max {stats['pipe']:.3f} px")
print(f"cache: {cstat['cached']} redrawn bit-identical, {cstat['full']} over {sym['CMAXL']} lines "
      f"({cstat['full_far']} of them at z >= 384); EOR redraw erased {eor_ok} drawings")
for lo, hi in ((114, 384), (384, 1000), (1000, 7168)):
    c = [(t, n) for z, t, n in cstat['t'] if lo <= z < hi]
    if c:
        print(f"  DRAWCACHE z {lo:5}-{hi:5}: {sum(t for t, n in c) // len(c):6} T mean, "
              f"{max(t for t, n in c):6} max, {sum(n for t, n in c) / len(c):4.1f} lines")
print(f"back faces: {stats['cull_bad']} of {stats['cull_n']} decisions wrong beyond 3% edge-on")
dist = sorted(times)
def band(lo, hi):
    s = [t for z, t, n in dist if lo <= z < hi]
    nv = [n for z, t, n in dist if lo <= z < hi]
    return f"{sum(s) // len(s):7} T mean, {max(s):7} max, {sum(nv) / len(nv):4.1f} vertices" if s else '-'
print("DRAWSHIP T-states (frames at 22,909 T/frame):")
for lo, hi in ((114, 300), (300, 1000), (1000, 7168)):
    print(f"  z {lo:5}-{hi:5}: {band(lo, hi)}")
st = sum(steps) // len(steps)
print(f"demo STEP (orient + CLRBOX + DRAWSHIP), z 146-654: mean {st} T = {st / 22909:.2f} frames, "
      f"max {max(steps)} T")
tl = sum(v[2] for v in mix.values())
print(f"edge mix, demo poses z 146-650 ({segs_all} lines, LINE total {tl // 64} T per pose):")
for k, (n, px, t) in mix.items():
    print(f"  {k:9}: {100 * n / segs_all:4.1f}% of lines, {100 * px / sum(v[1] for v in mix.values()):4.1f}% of pixels, "
          f"{100 * t / tl:4.1f}% of line T, {t / px:5.1f} T/px")
if a.png:
    from PIL import Image
    cols, sc = 6, 1
    img = Image.new('1', (256 * cols, VH * (len(frames) // cols)), 1)
    px = img.load()
    for k, scr in enumerate(frames):
        ox, oy = (k % cols) * 256, (k // cols) * VH
        for y in range(VH):
            for x in range(256):
                ink = bool(scr[y * 32 + (x >> 3)] & (0x80 >> (x & 7))) != bool(BG)
                px[ox + x, oy + y] = 0 if ink else 1
        for y in range(VH):
            px[ox, oy + y] = 0
    img.save(a.png)
    print(f"wrote {a.png}")
print("ALL PASS" if not fails else f"{fails} FAILURES")
sys.exit(1 if fails else 0)
