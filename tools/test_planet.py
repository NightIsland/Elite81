#!/usr/bin/env python3
"""F7 tests: planet, sun, Coriolis station and safe zone in the Z80 emulator.

Bit-exact Python models of SHEAR's 24-bit mode (SH24X), PLMOVE (24-bit roll,
pitch and dz of the bodies, the far station's axes, its spin) and PLDRAW
(projection, box, planet polygon through CLIP + Bresenham or LINE, sun disc
by midpoint spans) must match the Z80.  F7b: holding unchanged bodies must
give exactly the frames of repainting everything every update (lockstep, both
buffers, Cobras, station and EOR dust crossing planet and sun); PLDMG on the
outline forces a redraw, inside the planet's inner box it does not.  Floats check the integers: SH24X against
the exact product, the projection against 256x/z, the drawn planet against a
true circle (roundness), the spin rate.  Two updates in one buffer must leave
only the second drawing (the box covers everything drawn).  Station hand-off
between its record and a ship slot (entry, cache invalidated, exit with sign
bytes, re-entry), PLSAFE, and a long STEPF run with spawning and turning
(writes outside the allowed areas, axes stay unit).  T-states; PNGs.
Usage: test_planet.py [--p build/test.p] [--sym build/test.sym]
                      [--png build/planet.png] [--frames 10000]"""
import argparse, math, random, re, sys
import _vendorpath  # noqa: F401  (prebuilt z80 if not installed)
import z80
import z81                      # T1: shared loader (.P + test extension)

ap = argparse.ArgumentParser()
ap.add_argument('--p', default='build/test.p')
ap.add_argument('--sym', default='build/test.sym')
ap.add_argument('--png')
ap.add_argument('--frames', type=int, default=10000)
a = ap.parse_args()

S = z81.symbols(a.sym)
s8 = lambda x: (x & 255) - 256 if x & 0x80 else x & 255
s16 = lambda x: (x & 0xFFFF) - 65536 if x & 0x8000 else x & 0xFFFF
s24 = lambda x: (x & 0xFFFFFF) - (1 << 24) if x & 0x800000 else x & 0xFFFFFF
VH, CENX, CENY, BG = S['VIEWH'], S['CENX'], S['CENY'], S['BG']
SSIZE = S['NLINES'] * 32
PLWS, STBLK, SZ, NSLOT = S['PLWS'], S['STBLK'], S['SHIPSZ'], S['NSLOT']
O_SIDE, O_ROOF, O_NOSE, O_TYPE = S['S_SIDE'], S['S_ROOF'], S['S_NOSE'], S['S_TYPE']
TCOR = S['T_CORIOLIS']

m = z80.Z80Machine()
z81.load(m, a.p, S)
TRAP = 0x3FF0
m.memory[TRAP] = 0x76
m.set_breakpoint(TRAP)
rnd = random.Random(7)
keys = {}
def port_in(port):
    if port & 1:
        return 0xFF
    v = 0
    for row, bits in keys.items():
        if (port >> 8) == row:
            v |= bits
    return 0xFF & ~v
m.set_input_callback(port_in)

def mem(lo, hi): return bytes(m.memory[i] for i in range(lo, hi))
def rd16(ad): return m.memory[ad] | m.memory[ad + 1] << 8
def wr16(ad, v): m.memory[ad], m.memory[ad + 1] = v & 255, (v >> 8) & 255
def rd24(ad): return s24(m.memory[ad] | m.memory[ad + 1] << 8 | m.memory[ad + 2] << 16)
def wr24(ad, v):
    for i in range(3):
        m.memory[ad + i] = (v >> 8 * i) & 255

ALLOWED = set()
def allow(lo, hi): ALLOWED.update(range(lo, hi))
allow(S['STACKTOP'] - 96, S['STACKTOP'])
for mod in ('FLIGHT', 'SHIP', 'GFX', 'PLANET'):
    allow(S[mod + '_START'], S[mod + '_END'])
for k in ('M32',):
    if k in S:
        allow(S[k], S[k] + 3)
allow(S['KEYS'], S['KEYS'] + 8)
for ws in ('SHIPWS', 'FLYWS', 'DUSTWS', 'PLWS'):
    allow(S[ws], S[ws] + 256)
allow(S['CACHE0'], S['CACHE0'] + NSLOT * S['CACHESZ'])
if 'DASHWS' in S:                       # F6, when present
    allow(S['DASHWS'], S['DASHWS'] + 256)
allow(S['HWN'], S['HWN'] + 512)          # F7b sun half-widths, states
allow(S['GALWS'], S['GALWS'] + S['GALWSZ'])  # P2d: PLINIT generates the current system
if 'FCACHE0' in S:                      # F4d face caches
    allow(S['FCACHE0'], S['FCACHE0'] + NSLOT * S['CACHESZ'])
LOW = (0x4009, 0xC000)

def call(label, guard=True, **regs):
    scr = S['SCREEN'] if m.memory[S['DRAWBUF']] == S['SCREEN'] >> 8 else S['SCREEN_B']
    before = mem(*LOW) if guard else None
    for r, v in regs.items():
        setattr(m, r, v)
    m.iy, m.ix = 0x4000, 0x1234
    m.sp = S['STACKTOP'] - 2
    m.memory[m.sp], m.memory[m.sp + 1] = TRAP & 0xFF, TRAP >> 8
    m.pc = S[label] if isinstance(label, str) else label
    t = 0
    while m.pc != TRAP and t < 50_000_000:
        m.ticks_to_stop = 200_000
        m.run()
        t += 200_000 - m.ticks_to_stop
    assert m.pc == TRAP and m.ix == 0x1234 and m.iy == 0x4000, label
    if guard:
        after = mem(*LOW)
        bad = [LOW[0] + i for i in range(len(after)) if after[i] != before[i]
               and LOW[0] + i not in ALLOWED and not scr <= LOW[0] + i < scr + SSIZE]
        assert not bad, f"{label} wrote outside its areas at {[hex(x) for x in bad[:5]]}"
    return t - 10

fails = 0
def check(name, ok, info=''):
    global fails
    if not ok:
        fails += 1
        if fails <= 30:
            print(f"FAIL {name} {info}")

call('MKSQ', guard=False)
call('MKRECIP', guard=False)
call('FLINIT')
SIN = [s8(m.memory[S['SINTAB'] + i]) for i in range(256)]
RECIP = [rd16(S['RECIP'] + 2 * i) for i in range(128)]

# ---- models: SHEAR (F5) and its 24-bit mode -----------------------------------
def rhi(w): return s8(((w & 0xFFFF) + 0x80) >> 8)
def shear(dest, src, b, ush):                   # F5's 16-bit SHEAR
    if ush & 0x80:
        p = s16(src) * b
        v = (p >> 8) + ((p >> 7) & 1)
    else:
        v = b * rhi(src)
        if ush:
            v = (v >> ush) + ((v >> (ush - 1)) & 1)
    return s16(dest + v)
def sh24(dest, src, b):
    lo = (b * ((src & 255) >> 1) + 64) * 2 >> 8
    return s24(dest + b * (src >> 8) + lo)
def rot(u, v, nt, s, f):
    u = f(u, v, nt); v = f(v, u, s); u = f(u, v, nt)
    return u, v

# ---- SH24X -------------------------------------------------------------------
D, SRC = PLWS + 0xC8, PLWS + 0xCC
worst = 0
for i in range(4000):
    dest = rnd.randint(-(1 << 22), 1 << 22)
    src = rnd.choice([rnd.randint(-(1 << 23), (1 << 23) - 1), rnd.randint(-300, 300),
                      rnd.randint(-40000, 40000)])
    b = rnd.randint(-128, 127)
    wr24(D, dest); wr24(SRC, src)
    m.memory[S['USH']] = 0x81
    call('SHEAR', hl=D, de=SRC, b=b & 255)
    got = rd24(D)
    check('SH24X model', got == sh24(dest, src, b), f"{dest} {src} {b} got {got}")
    worst = max(worst, abs(got - (dest + b * src / 256)))
    check('SH24X keeps HL, B', m.hl == D and m.b == b & 255)
m.memory[S['USH']] = 0
print(f"SH24X: 4,000 random cases bit-exact; worst |error| vs exact {worst:.2f} units")

# ---- PLMOVE model ---------------------------------------------------------------
def get_blk(ad):
    pos = [rd24(ad + 3 * c) for c in range(3)]
    ax = [[s16(rd16(ad + O_SIDE + 6 * k + 2 * c)) for c in range(3)] for k in range(3)]
    return pos, ax
def put_blk(ad, pos, ax, typ=TCOR):
    m.set_memory_block(ad, bytes(SZ))
    for c in range(3):
        wr24(ad + 3 * c, pos[c])
    for k in range(3):
        for c in range(3):
            wr16(ad + O_SIDE + 6 * k + 2 * c, ax[k][c])
    m.memory[ad + O_TYPE] = typ
BSTRIDE = S['SPOS'] - S['PPOS']
def bodies():
    return [[rd24(PLWS + BSTRIDE * b + 3 * c) for c in range(3)] for b in range(2)]
def set_bodies(bs, ks=None):
    for b, p in enumerate(bs):
        for c in range(3):
            wr24(PLWS + BSTRIDE * b + 3 * c, p[c])
    if ks:
        m.memory[S['PK']], m.memory[S['SK']] = ks
def ks_now(): return [m.memory[S['PK']], m.memory[S['SK']]]

# ---- P2d: each system's look, from its seeds (an independent model) ----------
def gseeds(n):
    s = [0x5A4A, 0x0248, 0xB753]                 # galaxy 1, Elite's twist
    for _ in range(4 * n):
        s = [s[1], s[2], (s[0] + s[1] + s[2]) & 0xFFFF]
    return [s[0] & 255, s[0] >> 8, s[1] & 255, s[1] >> 8, s[2] & 255, s[2] >> 8]
def look(n):
    """-> planet pos, planet k, sun pos, sun k, Elite radius (km)"""
    b = gseeds(n)
    rad = ((b[5] & 15) + 11) * 256 + b[3]           # x = s1 hi
    return ([((b[0] & 31) - 16) * 256, 0, S['PLZ']], (rad * 4) >> 8,
            [((b[4] & 7) - 4) << 16, ((b[3] & 3) - 2) << 16, ((b[1] & 15) + 4) << 16], (b[2] & 63) | 64, rad)
def stptr(): return rd16(S['STPTR'])
UAX = S['UAX']
def set_ctl(roll, pitch, dz, fr, cnt):
    """roll, pitch = t (shear units), as STEPF leaves them: -t, s = 2t"""
    for off, t in ((2, roll), (6, pitch)):
        m.memory[UAX + off] = (-t) & 255
        m.memory[UAX + off + 1] = (2 * t) & 255
    m.memory[S['UDZ']], m.memory[S['UFR']], m.memory[S['UCNT']] = dz, fr, cnt

def model_move(bs, st, far, roll, pitch, dz, fr):
    """bs: [planet, sun] positions; st: (pos, axes) of the station block."""
    bs = [list(p) for p in bs]
    pos, ax = list(st[0]), [list(v) for v in st[1]]
    for t, (iu, iv) in ((roll, (0, 1)), (pitch, (1, 2))):
        if not t:
            continue
        nt, s = s8(-t), s8(2 * t)
        for p in bs + ([pos] if far else []):
            p[iu], p[iv] = rot(p[iu], p[iv], nt, s, sh24)
        if far:
            for v in ax:
                v[iu], v[iv] = rot(v[iu], v[iv], nt, s, lambda d, sr, b: shear(d, sr, b, 0))
    for p in bs + ([pos] if far else []):
        p[2] = s24(p[2] - dz)
    nt, s = s8(-fr), s8(2 * fr)                 # spin about the nose
    for c in range(3):
        ax[0][c], ax[1][c] = rot(ax[0][c], ax[1][c], nt, s, lambda d, sr, b: shear(d, sr, b, 0))
    return bs, (pos, ax)

def ident(): return [[16384, 0, 0], [0, 16384, 0], [0, 0, 16384]]
def rand_axes():
    yaw, pit = rnd.randrange(256), rnd.randrange(256)
    sa, ca, sb, cb = (math.sin(yaw / 40.7), math.cos(yaw / 40.7), math.sin(pit / 40.7), math.cos(pit / 40.7))
    R = [[ca, 0, sa], [sa * sb, cb, -ca * sb], [-sa * cb, sb, ca * cb]]
    return [[round(R[r][c] * 16384) for r in range(3)] for c in range(3)]

looks, lave = [], None
for n in [7, 0, 1, 255] + rnd.sample(range(2, 255), 28):
    m.memory[S['CURSYS']] = n
    call('PLINIT')
    pp, pk, sp, sk, rad = look(n)
    check('P2d look', (bodies(), ks_now()) == ([pp, sp], [pk, sk]), f"system {n}: {bodies()} {ks_now()} want {pp} {sp} {pk} {sk}")
    looks.append((n, pk, pp[0], sp, sk))
    if n == 7:
        lave = (rad, pk, pp, sp, sk)
check('Lave', lave[0] == 4116, lave)
allk = [look(n)[1] for n in range(256)]
print(f"P2d: {len(looks)} systems' looks equal the seed model (Lave: radius {lave[0]} km, planet R {128 * lave[1]}, "
      f"x {lave[2][0]}, sun {lave[3]} R {512 * lave[4]}); planet R over the galaxy {128 * min(allk)}..{128 * max(allk)}")
m.memory[S['CURSYS']] = 0
call('PLINIT')
check('PLINIT positions', bodies() == [look(0)[0], look(0)[2]])
check('PLINIT station', get_blk(STBLK) == ([0, 0, 2000], ident()) and stptr() == STBLK
      and m.memory[STBLK + O_TYPE] == TCOR and m.memory[S['PLON']] == 1)
if 'DCPTR' in S:
    check('PLINIT compass: DCPTR = planet, S_TYPE 0', rd16(S['DCPTR']) == S['PPOS']
          and m.memory[S['PPOS'] + O_TYPE] == 0)
check('PLINIT nothing drawn', all(m.memory[S['BST'] + S['RSZ'] * i + 7] == 0xFF for i in range(4)))

# random states, station far (beyond +-16,383) and in a slot
for i in range(400):
    call('FLINIT'); call('PLINIT')
    bs = [[rnd.randint(-(1 << 22), 1 << 22) for _ in range(3)] for _ in range(2)]
    set_bodies(bs)
    far = i % 2 == 0
    sp = [rnd.choice([1, -1]) * rnd.randint(17000, 1 << 21), rnd.randint(-(1 << 21), 1 << 21),
          rnd.randint(-(1 << 21), 1 << 21)]
    st = (sp if far else [rnd.randint(-15000, 15000) for _ in range(3)], rand_axes())
    put_blk(STBLK, *st)
    if not far:                                  # put it in slot 2 by hand
        put_blk(S['SLOTS'] + 2 * SZ, *st)
        wr16(S['STPTR'], S['SLOTS'] + 2 * SZ)
    roll, pitch = rnd.choice([0, rnd.randint(-21, 21)]), rnd.choice([0, rnd.randint(-10, 10)])
    fr, dz = rnd.randint(1, 7), rnd.randint(0, 70)
    set_ctl(roll, pitch, dz, fr, 1)
    call('PLMOVE')
    ebs, est = model_move(bs, st, far, roll, pitch, dz, fr)
    check('PLMOVE bodies', bodies() == ebs, f"case {i}")
    blk = STBLK if far else S['SLOTS'] + 2 * SZ
    gp, gax = get_blk(blk)
    if far:
        check('PLMOVE far station', (gp, gax) == est, f"case {i}")
    check('PLMOVE spin', gax == est[1], f"case {i} far={far}")
    check('PLMOVE USH, UBIT', m.memory[S['USH']] == 0 and m.memory[S['RPM'] + 1] == 0x80)
    check('PLSAFE', m.memory[S['PLSAFE']] == (0 if far else 1), f"case {i}")
print("PLMOVE: 400 random cases bit-exact (bodies, far station, spin)")

# spin rate: 128 updates of 4 frames, no turning: angle vs 2*fr/256 rad each
call('FLINIT'); call('PLINIT')
set_bodies([[0, 0, 1 << 22], [0, 0, 1 << 22]])
put_blk(STBLK, [0, 0, 1 << 20], ident())
for k in range(128):
    set_ctl(0, 0, 0, 4, 1 + k % 31)
    call('PLMOVE')
_, ax = get_blk(STBLK)
ang = math.atan2(ax[0][1], ax[0][0])
want = -(128 * 8 / 256) % (2 * math.pi) - 2 * math.pi
check('spin rate', abs(ang - math.remainder(want, 2 * math.pi)) < 0.05, f"{ang:.3f} vs {want:.3f}")
check('spin keeps the nose', ax[2] == [0, 0, 16384])
spin_per_s = abs(math.remainder(want, 2 * math.pi)) / (128 * 4 / 50)
print(f"spin: {math.degrees(ang):.1f} deg after 512 frames (model {math.degrees(math.remainder(want, 2*math.pi)):.1f}); "
      f"one turn every {2 * math.pi / (8 / 256 / 4 * 50):.0f} s")

# ---- hand-off ----------------------------------------------------------------------
def slot_of(p): return (p - S['SLOTS']) // SZ if S['SLOTS'] <= p < S['SLOTS'] + NSLOT * SZ else None
call('FLINIT'); call('PLINIT')
for c in range(NSLOT):                           # stale caches, slot 0 and 1 busy
    m.memory[S['CACHE0'] + c * S['CACHESZ'] + 4] = 3
put_blk(S['SLOTS'], [100, 0, 3000], ident(), 0)
put_blk(S['SLOTS'] + SZ, [100, 0, 3000], ident(), 0)
set_ctl(0, 0, 0, 2, 1)
call('PLMOVE')
sl = slot_of(stptr())
check('entry: slot', sl == 2, sl)
check('entry: block copied', sl is not None and mem(stptr(), stptr() + SZ) == mem(STBLK, STBLK + SZ))
check('entry: cache invalid', m.memory[S['CACHE0'] + 2 * S['CACHESZ'] + 4] == 0xFF)
check('entry: other caches kept', m.memory[S['CACHE0'] + 3 * S['CACHESZ'] + 4] == 3)
check('entry: PLSAFE', m.memory[S['PLSAFE']] == 1)
# exit: roll the slot copy out of range as F5 would, then F5 drops it ($FF)
ad = stptr()
for c, v in enumerate([16000, -5000, 300]):
    wr24(ad + 3 * c, v)
wr16(ad + 0, 17000)                              # x word beyond range, sign byte stale
m.memory[ad + 2] = 0
wr16(ad + 3, -16500 & 0xFFFF)                    # y word beyond range, sign byte stale
m.memory[ad + 5] = 0
m.memory[ad + O_TYPE] = 0xFF
call('PLMOVE')
check('exit: record', stptr() == STBLK and get_blk(STBLK)[0] == [17000, -16500, 300]
      and m.memory[STBLK + O_TYPE] == TCOR and m.memory[S['PLSAFE']] == 0, get_blk(STBLK)[0])
call('PLMOVE')
check('stays out of range', stptr() == STBLK)
wr24(STBLK, 16383); wr24(STBLK + 3, -16384)
call('PLMOVE')
check('re-entry at the edge', slot_of(stptr()) is not None and m.memory[S['PLSAFE']] == 1)
call('FLINIT'); call('PLINIT')                   # no free slot: stays a record
for c in range(NSLOT):
    put_blk(S['SLOTS'] + c * SZ, [0, 0, 3000], ident(), 0)
call('PLMOVE')
check('no free slot', stptr() == STBLK and m.memory[S['PLSAFE']] == 0)

# ---- projection and drawing model -----------------------------------------------
def outc(x, y):
    return (x < 0) | (x > 255) << 1 | (y < 0) << 2 | (y >= VH) << 3
def clip(x0, y0, x1, y1):
    """gfx CLIP exactly (as test_ship.py)."""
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
        if sw:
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
def rng(c, e, lim):
    lo = max(0, c - e)
    if lo > 255 or lo > lim:
        return None
    hi = c + e
    if hi < 0:
        return None
    return lo, min(hi, lim)
def proj(pos, rs, k):
    x, y, z = pos
    if z < 4096:
        return None
    j = 0
    while z >= 8192:
        x, y, z, j = x >> 1, y >> 1, z >> 1, j + 1
    if not (-16384 <= x <= 16383 and -16384 <= y <= 16383):
        return None
    R = RECIP[(z >> 5) - 128]
    Rk = (R * k) >> 8
    r = (Rk + (1 << (rs + j - 1))) >> (rs + j)
    if r >= 255 or r == 0:
        return None
    sx = CENX + ((((x * R) >> 16) + 4) >> 3)
    sy = CENY - ((((y * R) >> 16) + 4) >> 3)
    bx, by = rng(sx, r, 255), rng(sy, r, VH - 1)
    if not bx or not by:
        return None
    return sx, sy, r, (bx[0], bx[1], by[0], by[1])
def circle(scr, sx, sy, r):
    step = 32 if r < 8 else 16 if r < 40 else 8
    def pc(p): return ((p + (p >> 7 & 255) + 64) * 2 >> 8) & 255
    pct = {a: pc(r * SIN[(a + 64) & 255]) for a in range(0, 65, step)}
    prev, ang, segs = (sx + pct[0], sy), 0, 0
    while True:
        ang = (ang + step) & 255
        c = ang & 63
        u, v = pct[c], pct[64 - c]
        for _ in range(ang >> 6):
            u, v = -v, u
        cur = (sx + u, sy - v)
        seg = clip(*prev, *cur)
        if seg:
            bres(scr, *seg)
        prev, segs = cur, segs + 1
        if not ang:
            return segs
def disc(scr, sx, sy, r):
    def span2(off, hw):
        for row in (sy + off, sy - off):
            if 0 <= row < VH:
                xr = rng(sx, hw, 255)
                if xr:
                    for x in range(xr[0], xr[1] + 1):
                        scr[row * 32 + (x >> 3)] |= 0x80 >> (x & 7)
    x, y, err = r, 0, 1 - r
    while True:
        span2(y, x)
        if err >= 0:
            span2(x, y)
        y += 1
        if err < 0:
            err += 2 * y + 1
        else:
            x -= 1
            err += 2 * y + 1 - 2 * x
        if x < y:
            return
PRS, SRS = S['PLRS'], S['SURS']
def model_draw(bs, ks=None):
    ks = ks or ks_now()
    pix = bytearray(SSIZE)
    out = []
    for b, (pos, rs, f) in enumerate(((bs[0], PRS, circle), (bs[1], SRS, disc))):
        p = proj(pos, rs, ks[b])
        out.append(p)
        if p:
            f(pix, p[0], p[1], p[2])
    return pix, out
def to_screen(pix): return bytes(BG ^ b for b in pix)
def drawbuf(): return S['SCREEN'] if m.memory[S['DRAWBUF']] == S['SCREEN'] >> 8 else S['SCREEN_B']
def boxes_now():
    R = S['RSZ']
    base = S['BST'] + (0 if m.memory[S['DRAWBUF']] == S['SCREEN'] >> 8 else 2 * R)
    return [tuple(m.memory[base + R * b + 5 + i] for i in range(4)) for b in range(2)]

call('FLINIT'); call('PLINIT')
m.memory[S['DRAWBUF']] = S['SCREEN'] >> 8
m.set_memory_block(S['SCREEN'], bytes([BG]) * SSIZE * 2)
stats = {'drawn': [0, 0], 'err': 0.0, 'rerr': 0.0, 'round': 0.0, 'cases': 0}
def rand_body(rs):
    R = 1 << (19 - rs)                         # true radius at k = 256
    z = int(math.exp(rnd.uniform(math.log(4000), math.log(min(R * 300, 7 << 20)))))
    k = rnd.uniform(-0.9, 0.9)
    lim = lambda v: max(-(1 << 23), min((1 << 23) - 1, int(v)))
    return [lim(k * z + rnd.uniform(-1, 1) * R * 1.2), lim(rnd.uniform(-0.5, 0.5) * z), z]
prev_pix = None
for i in range(700):
    bs = [rand_body(PRS), rand_body(SRS)]
    if i % 7 == 0:
        bs[1][2] = -bs[1][2]                     # behind
    if i < 40:                                   # planet near the centre, all sizes
        z = 8200 + i * 4000
        bs[0] = [rnd.randint(-z // 8, z // 8), rnd.randint(-z // 16, z // 16), z]
    ks = [rnd.choice([44, 107, rnd.randint(44, 107)]), rnd.randint(64, 127)]
    set_bodies(bs, ks)
    t = call('PLDRAW')
    want, pr = model_draw(bs)
    S0 = drawbuf()
    got = mem(S0, S0 + SSIZE)
    check('PLDRAW pixels', got == to_screen(want), f"case {i} {bs} {pr}")
    bx = boxes_now()
    for b in range(2):
        check('box', (bx[b][2] == 0xFF) if pr[b] is None else bx[b] == pr[b][3], f"case {i} b{b} {bx[b]} {pr[b]}")
        if pr[b]:
            stats['drawn'][b] += 1
            x, y, z = bs[b]
            R = (1 << (19 - (PRS, SRS)[b])) * ks[b] / 256
            ex, ey, er = CENX + 256 * x / z, CENY - 256 * y / z, 256 * R / z
            stats['err'] = max(stats['err'], abs(ex - pr[b][0]), abs(ey - pr[b][1]))
            stats['rerr'] = max(stats['rerr'], abs(er - pr[b][2]) - 0.004 * er)
    if pr[0] and pr[0][2] >= 8:                  # roundness: drawn pixels vs the circle
        sx, sy, r = pr[0][:3]
        pl = bytearray(SSIZE)
        circle(pl, sx, sy, r)
        d = [abs(math.hypot(x - sx, y - sy) - r) for y in range(VH) for x in range(256)
             if pl[y * 32 + (x >> 3)] & (0x80 >> (x & 7))] if i % 10 == 0 else []
        if d:
            stats['round'] = max(stats['round'], max(d) / 1)
    stats['cases'] += 1
    # the other buffer next time; every second case the same buffer again
    if i % 2:
        m.memory[S['DRAWBUF']] ^= (S['SCREEN'] ^ S['SCREEN_B']) >> 8
print(f"PLDRAW: {stats['cases']} cases bit-exact (planet drawn {stats['drawn'][0]}, sun {stats['drawn'][1]}); "
      f"centre within {stats['err']:.2f} px of 256x/z, radius within {stats['rerr']:.2f} px + 0.4%, "
      f"planet pixels within {stats['round']:.2f} px of the circle")

# ---- PLDMG from others: on the outline -> redraw; inside the inner box -> held ----
def hold_case(box, want_redraw):
    call('FLINIT'); call('PLINIT')
    wr16(S['UBOX'], S['BOXES'])
    set_bodies([[0, 0, 40000], [0, 0, -1000]])      # planet r 52 at the centre
    m.memory[S['DRAWBUF']] = S['SCREEN'] >> 8
    m.set_memory_block(S['SCREEN'], bytes([BG]) * SSIZE)
    call('PLDRAW')
    t_hold = call('PLDRAW')
    b0, d0, c0, e0 = box
    call('CLRBOX', b=b0, d=d0, c=c0, e=e0)
    call('PLDMG', b=b0, d=d0, c=c0, e=e0)
    t = call('PLDRAW')
    S0 = drawbuf()
    want, _ = model_draw([[0, 0, 40000], [0, 0, -1000]])
    check('PLDMG repair', mem(S0, S0 + SSIZE) == to_screen(want), box)
    check('PLDMG decision', (t > 2 * t_hold) == want_redraw, f"{box} {t} {t_hold}")
    return t_hold, t
th, tr = hold_case((120, 140, 0, 10), True)           # across the top of the ring
hold_case((110, 150, 40, 70), False)                  # inside the inner box
hold_case((176, 190, 50, 60), True)                   # across the right edge
print(f"PLDMG: outline hit redraws ({tr} T), inner box hit holds ({th} T)")

# ---- T-states -------------------------------------------------------------------
def time_draw(pos, body, dx):
    call('FLINIT'); call('PLINIT')
    wr16(S['UBOX'], S['BOXES']); m.memory[S['UDOLD']] = 6    # as STEPF leaves them
    for d in range(S['NDUST']):                               # dust out of the way
        m.memory[S['DUST'] + d * S['DSZ'] + 6] = 0
        m.memory[S['DUST'] + d * S['DSZ'] + 7] = VH - 1
    set_bodies([pos, [0, 0, -1000]] if body == 0 else [[0, 0, -1000], pos])
    m.memory[S['DRAWBUF']] = S['SCREEN'] >> 8
    m.set_memory_block(S['SCREEN'], bytes([BG]) * SSIZE)
    call('PLDRAW')
    p2 = [pos[0] + dx * pos[2] // 256, pos[1], pos[2]]       # dx pixels across
    set_bodies([p2, [0, 0, -1000]] if body == 0 else [[0, 0, -1000], p2])
    return call('PLDRAW')
print("PLDRAW T-states, centred (moved 2 px since this buffer's last update / held):")
for body, name, R in ((0, 'planet', 8192), (1, 'sun', 65536)):
    row = []
    for r in (4, 8, 16, 32, 64, 96):
        z = 256 * R // r
        row.append(f"r {r:2}: {time_draw([0, 0, z], body, 2):6} / {time_draw([0, 0, z], body, 0):5}")
    print(f"  {name:6} " + ', '.join(row))
call('FLINIT'); call('PLINIT')
set_bodies([[0, 0, -1000], [0, 0, -1000]])
t_none = call('PLDRAW')
for far in (True, False):
    for turn in (0, 1):
        call('FLINIT'); call('PLINIT')
        if not far:
            set_ctl(0, 0, 0, 4, 1); call('PLMOVE')
        set_ctl(21 * turn, 10 * turn, 20, 4, 1)
        t = call('PLMOVE')
        print(f"PLMOVE, station {'far' if far else 'in a slot'}, {'turning' if turn else 'straight'}: {t} T")
print(f"PLDRAW, nothing visible: {t_none} T")

# ---- long run through STEPF -------------------------------------------------------
KEY = {'O': (0xDF, 2), 'P': (0xDF, 1), 'Q': (0xFB, 1), 'A': (0xFD, 1), 'SP': (0x7F, 1), 'Z': (0xFE, 2)}
def press(*names):
    keys.clear()
    for n in names:
        r, b = KEY[n]
        keys[r] = keys.get(r, 0) | b
def step(fr, guard=True):
    for _ in range(fr):                 # F8b: VSHOOK's KEYFR every frame
        call('KEYFR', guard)
    m.memory[S['UFR']] = fr
    t = call('STEPF', guard)
    call('TIDYW', guard)                # P1: FLIPW's minimum: one TIDY step,
    if m.memory[S['UTQ']]:              # two while others are queued
        call('TIDYW', guard)
    m.memory[S['DRAWBUF']] ^= (S['SCREEN'] ^ S['SCREEN_B']) >> 8
    return t
call('FLINIT'); call('PLINIT')
m.memory[S['DRAWBUF']] = S['SCREEN'] >> 8
m.set_memory_block(S['SCREEN'], bytes([BG]) * SSIZE * 2)
frames, upd, worst_len, worst_dot, seen = 0, 0, 0.0, 0.0, set()
plan = [('SP',), ('SP', 'P'), ('Q', 'O'), (), ('A',), ('P', 'A'), ('Z',), ('O', 'Q', 'SP')]
while frames < a.frames:
    if upd % 40 == 0:
        press(*plan[(upd // 40) % len(plan)])
    fr = rnd.randint(2, 7)
    step(fr, guard=upd % 25 == 0)
    frames += fr
    upd += 1
    p = stptr()
    seen.add('slot' if slot_of(p) is not None else 'record')
    _, ax = get_blk(p)
    for k in range(3):
        worst_len = max(worst_len, abs(math.sqrt(sum(c * c for c in ax[k])) / 16384 - 1))
    for k1, k2 in ((0, 1), (0, 2), (1, 2)):
        worst_dot = max(worst_dot, abs(sum(x * y for x, y in zip(ax[k1], ax[k2]))) / 16384 ** 2)
    if slot_of(p) is not None:
        check('slot type', m.memory[p + O_TYPE] == TCOR)
        check('PLSAFE in slot', m.memory[S['PLSAFE']] == 1)
check('station axes unit', worst_len < 0.02 and worst_dot < 0.02, f"{worst_len:.4f} {worst_dot:.4f}")
print(f"STEPF run: {frames} frames, {upd} updates, station seen as {sorted(seen)}; "
      f"axes |len-1| <= {100 * worst_len:.2f}%, |dot| <= {100 * worst_dot:.2f}%")

# ---- hold and repair: identical to repainting everything every update ----------
def flight(seed, n, repaint, setup):
    r2 = random.Random(seed)
    call('FLINIT'); call('PLINIT'); setup()
    m.memory[S['DRAWBUF']] = S['SCREEN'] >> 8
    m.set_memory_block(S['SCREEN'], bytes([BG]) * SSIZE * 2)
    views, held = [], 0
    for u in range(n):
        if u % 12 == 0:
            press(*r2.choice([(), (), ('SP',), ('Z',), ('P',), ('O', 'Q'), ('A',), ('SP', 'P')]))
        if repaint:                                  # both bodies damaged in this buffer
            for b in range(2):
                R = S['RSZ']
                m.memory[S['BST'] + (0 if m.memory[S['DRAWBUF']] == S['SCREEN'] >> 8 else 2 * R) + R * b + 9] = 1
        b = drawbuf()
        before = mem(S['BST'], S['BST'] + 40)
        step(r2.randint(1, 5), guard=u % 50 == 0)
        views.append(mem(b, b + VH * 32))
    return views
def lockstep(name, setup, n=700):
    snap = mem(0x4000, 0x10000)                  # both runs from the same RAM
    a = flight(11, n, False, setup)              # (combat etc. keep state
    m.set_memory_block(0x4000, snap)             # FLINIT does not reset)
    b = flight(11, n, True, setup)
    bad = [u for u in range(n) if a[u] != b[u]]
    check(f'hold = repaint ({name})', not bad, f"first differing update {bad[:3]}")
    return n - len(bad)
def start_view(): pass
def crowded():                                   # sun and planet overlapping mid-view
    set_bodies([[2500, -600, 60000], [-6000, 3000, 420000]])
    put_blk(STBLK, [300, 100, 2500], ident())
hold_stats = {}
orig_pldraw = None
for name, setup in (('start view', start_view), ('sun over planet', crowded)):
    k = lockstep(name, setup)
    print(f"hold vs repaint, {name}: {k} updates identical (both buffers, spawning, turning, dust)")

# ---- PNGs -------------------------------------------------------------------------
if a.png:
    from PIL import Image
    shots = []
    def shot(title):
        b = drawbuf()
        shots.append(mem(b, b + SSIZE))
    for z in (9000, 14000, 24000, 48000, 120000):       # planet scales
        call('FLINIT'); call('PLINIT')
        set_bodies([[z // 5, -z // 12, z], [0, 0, -1]])
        m.memory[S['DRAWBUF']] = S['SCREEN'] >> 8
        m.set_memory_block(S['SCREEN'], bytes([BG]) * SSIZE)
        call('PLDRAW'); shot(f"planet z {z}")
    for pos in ([-300000, 100000, 1000000], [-200000, 20000, 400000], [-270000, 0, 280000]):
        call('FLINIT'); call('PLINIT')                 # sun, clipped at the edge last
        set_bodies([[0, 0, -1], pos])
        m.set_memory_block(S['SCREEN'], bytes([BG]) * SSIZE)
        call('PLDRAW'); shot('sun')
    call('FLINIT'); call('PLINIT')                     # the start view, flying in
    m.memory[S['DRAWBUF']] = S['SCREEN'] >> 8
    m.set_memory_block(S['SCREEN'], bytes([BG]) * SSIZE * 2)
    keys.clear()
    for k in range(40):
        if k == 2:
            press('SP')
        step(4, guard=False)
        if k % 4 == 3:
            m.memory[S['DRAWBUF']] ^= (S['SCREEN'] ^ S['SCREEN_B']) >> 8
            shot('flight'); m.memory[S['DRAWBUF']] ^= (S['SCREEN'] ^ S['SCREEN_B']) >> 8
    cols = 4
    rows = (len(shots) + cols - 1) // cols
    img = Image.new('1', (256 * cols + cols - 1, VH * rows + rows - 1), 0)
    px = img.load()
    for k, scr in enumerate(shots):
        ox, oy = (k % cols) * 257, (k // cols) * (VH + 1)
        for y in range(VH):
            for x in range(256):
                ink = bool(scr[y * 32 + (x >> 3)] & (0x80 >> (x & 7))) != bool(BG)
                px[ox + x, oy + y] = 1 if ink else 0
    img.resize((img.width * 2, img.height * 2), Image.NEAREST).save(a.png)
    print(f"wrote {a.png}")

print("ALL PASS" if not fails else f"{fails} FAILURES")
sys.exit(1 if fails else 0)
