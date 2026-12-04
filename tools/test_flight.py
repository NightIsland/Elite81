#!/usr/bin/env python3
"""F5 tests: universe, flight model and stardust in the Z80 emulator.

Bit-exact Python models of SHEAR, ROT2, ROTPL, DOT and TIDY against the Z80;
conventions (roll right turns +x toward +y, climb moves things ahead down,
speed moves things back); ship motion along the nose; 10,000+ frames of hard
manoeuvring: axes stay unit and orthogonal, components within the XVERT bound
(also measured with the clamp disabled); spawn ranges and despawn; stardust
range, perspective and exact pixels in both buffers; F8b's per-frame input
(KEYFR: rates, sums, speed, fire latch, joystick) against a Python model, taps
shorter than an update, and STEPF's angle from the sums; writes outside the F5,
F4 and screen areas; T-states; a PNG of a few updates.
Usage: test_flight.py [--p build/test.p] [--sym build/test.sym]
                      [--png build/flight.png] [--frames 10000]"""
import argparse, math, random, re
import _vendorpath  # noqa: F401  (prebuilt z80 if not installed)
import z80
import z81                      # T1: shared loader (.P + test extension)

ap = argparse.ArgumentParser()
ap.add_argument('--p', default='build/test.p')
ap.add_argument('--sym', default='build/test.sym')
ap.add_argument('--png')
ap.add_argument('--frames', type=int, default=10000)
a = ap.parse_args()

sym = z81.symbols(a.sym)
S = sym
s8 = lambda x: (x & 255) - 256 if x & 0x80 else x & 255
s16 = lambda x: (x & 0xFFFF) - 65536 if x & 0x8000 else x & 0xFFFF
s24 = lambda x: (x & 0xFFFFFF) - (1 << 24) if x & 0x800000 else x & 0xFFFFFF
SSIZE, VH, CENY = S['NLINES'] * 32, S['VIEWH'], S['CENY']
SL, DU, SZ, NSLOT, NDUST, DSZ = S['SLOTS'], S['DUST'], S['SHIPSZ'], S['NSLOT'], S['NDUST'], S['DSZ']
O_SIDE, O_ROOF, O_NOSE = S['S_SIDE'], S['S_ROOF'], S['S_NOSE']

m = z80.Z80Machine()
z81.load(m, a.p, sym)
TRAP = 0x3FF0
m.memory[TRAP] = 0x76
m.set_breakpoint(TRAP)
rnd = random.Random(5)
keys = {}
joy = [0]                               # F8b: ZXpand+ joystick bits (1 = on)
def port_in(port):
    if port & 1:
        return 0xFF & ~joy[0] if port == 0xE007 else 0xFF
    v = 0
    for row, bits in keys.items():
        if (port >> 8) == row:
            v |= bits
    return 0xFF & ~v
m.set_input_callback(port_in)

def mem(lo, hi): return bytes(m.memory[i] for i in range(lo, hi))
def rd16(ad): return m.memory[ad] | m.memory[ad + 1] << 8
def wr16(ad, v): m.memory[ad], m.memory[ad + 1] = v & 255, (v >> 8) & 255

ALLOWED = set()
def allow(lo, hi): ALLOWED.update(range(lo, hi))
allow(S['STACKTOP'] - 96, S['STACKTOP'])
for mod in ('FLIGHT', 'SHIP', 'GFX'):
    allow(S[mod + '_START'], S[mod + '_END'])           # SMC and work bytes
allow(S['M32'], S['M32'] + 3)
allow(S['KEYS'], S['KEYS'] + 8)
allow(S['SHIPWS'], S['SHIPWS'] + 256)
allow(S['FLYWS'], S['FLYWS'] + 256)
allow(S['DUSTWS'], S['DUSTWS'] + 256)
if 'FCACHE0' in S:                                      # F4d face caches
    allow(S['FCACHE0'], S['FCACHE0'] + 5 * S['CACHESZ'])
CSZ, C0 = S['CACHESZ'], S['CACHE0']
allow(C0, C0 + NSLOT * CSZ)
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

# ---- Python models ------------------------------------------------------------
def rhi(w): return s8(((w & 0xFFFF) + 0x80) >> 8)
def shear(dest, src, b, ush):
    if ush & 0x80:
        p = s16(src) * b
        v = (p >> 8) + ((p >> 7) & 1)
    else:
        v = b * rhi(src)
        if ush:
            v = (v >> ush) + ((v >> (ush - 1)) & 1)
    return s16(dest + v)
def rot2(u, v, nt, s, ush):
    u = shear(u, v, nt, ush); v = shear(v, u, s, ush); u = shear(u, v, nt, ush)
    return u, v
def dot(a, b):
    acc = 0
    for x, y in zip(a, b):
        acc += s16(x) * rhi(y) + s8(y) * rhi(x)
    return s24(acc)
def clamp8(h):
    h = s16(h)
    return h if -128 <= h <= 127 else (127 if h > 0 else -127)
def tidy(ax):                                   # ax: dict side/roof/nose -> [3]
    for v, w in (('n', 'n'), ('r', 'n'), ('r', 'r'), ('s', 'n'), ('s', 'r'), ('s', 's')):
        h = s16(dot(ax[v], ax[w]) >> 8)
        if v == w:
            h = s16(h - 0x1000) >> 1
        c = clamp8(s16(-h))
        ax[v] = [shear(ax[v][i], ax[w][i], c, 4) for i in range(3)]
    return ax

def slot(i): return SL + i * SZ
def get_ship(i):
    b = slot(i)
    pos = [s24(m.memory[b + 3 * k] | m.memory[b + 3 * k + 1] << 8 | m.memory[b + 3 * k + 2] << 16) for k in range(3)]
    ax = {n: [s16(rd16(b + o + 2 * k)) for k in range(3)] for n, o in (('s', O_SIDE), ('r', O_ROOF), ('n', O_NOSE))}
    return pos, ax, m.memory[b + S['S_TYPE']], m.memory[b + S['S_SPEED']]
def put_ship(i, pos, ax, typ=0, speed=0):
    b = slot(i)
    for k, p in enumerate(pos):
        for j in range(3):
            m.memory[b + 3 * k + j] = (p >> (8 * j)) & 255
    for n, o in (('s', O_SIDE), ('r', O_ROOF), ('n', O_NOSE)):
        for k in range(3):
            wr16(b + o + 2 * k, ax[n][k])
    m.memory[b + S['S_SPEED']], m.memory[b + S['S_TYPE']] = speed, typ
    m.memory[C0 + i * CSZ + 4] = 0xFF                    # cache invalid
def rand_axes(r, jitter=0.0):
    a, b, c = (r.uniform(-math.pi, math.pi) for _ in range(3))
    def rx(t): return [[1, 0, 0], [0, math.cos(t), -math.sin(t)], [0, math.sin(t), math.cos(t)]]
    def rz(t): return [[math.cos(t), -math.sin(t), 0], [math.sin(t), math.cos(t), 0], [0, 0, 1]]
    def mul(p, q): return [[sum(p[i][k] * q[k][j] for k in range(3)) for j in range(3)] for i in range(3)]
    R = mul(rz(a), mul(rx(b), rz(c)))
    f = lambda x: int(round(16384 * (x + r.uniform(-jitter, jitter))))
    return {'s': [f(R[i][0]) for i in range(3)], 'r': [f(R[i][1]) for i in range(3)],
            'n': [f(R[i][2]) for i in range(3)]}
def fl(v): return [x / 16384 for x in v]
def ortho_err(ax):
    s, r, n = fl(ax['s']), fl(ax['r']), fl(ax['n'])
    d = lambda p, q: sum(x * y for x, y in zip(p, q))
    return max(abs(math.sqrt(d(v, v)) - 1) for v in (s, r, n)), max(abs(d(s, r)), abs(d(s, n)), abs(d(r, n)))

# ---- SHEAR / ROT2 bit-exact ----------------------------------------------------
W = S['UACC'] + 8                                  # scratch words inside FLYWS? use dust template area
W = S['UT']
for ush in (0, 4, 6, 0x80):
    for _ in range(3000):
        d, sr, b = rnd.randrange(-20000, 20000), rnd.randrange(-32768, 32768), rnd.randrange(-128, 128)
        if ush != 0x80:
            sr = rnd.randrange(-0x4100, 0x4100)
        wr16(W, d); wr16(W + 2, sr); m.memory[S['USH']] = ush
        call('SHEAR', hl=W, de=W + 2, bc=(b & 255) << 8)
        check(f'SHEAR {ush:02X}', s16(rd16(W)) == shear(d, sr, b, ush), (d, sr, b))
m.memory[S['USH']] = 0
for ush in (0, 0x80):
    for _ in range(2000):
        u, v = (rnd.randrange(-16384, 16384) for _ in range(2))
        t = rnd.randrange(-28, 29)
        wr16(W, u); wr16(W + 3, v); m.memory[S['USH']] = ush
        m.memory[S['UPNT']], m.memory[S['UPNT'] + 1] = (-t) & 255, (2 * t) & 255
        call('ROT2', hl=W, de=W + 3)
        check('ROT2', (s16(rd16(W)), s16(rd16(W + 3))) == rot2(u, v, -t, 2 * t, ush))
m.memory[S['USH']] = 0
# P1: ROT2Q (inline quarter squares) = ROT2 with USH 0 over its callers' ranges
# (axes |c| < $4200, |t| <= 28), and its dust mode (two shears, STEPF's dust
# loop: after the zoom |x| <= 64 x 1.5 < $6000, |y| <= 28 x 1.5 < $2A00, |t| <= 21)
C2, D2 = S['ROT2Q.c2'], S['ROT2Q.d2']
def rot2d(u, v, nt):
    u = s16(u + 2 * nt * rhi(v)); v = s16(v - 2 * nt * rhi(u))
    return u, v
for mode, ulim, vlim, tmax in ((0, 0x4200, 0x4200, 28), (1, 0x6000, 0x2A00, 21)):
    m.memory[C2], m.memory[D2] = (0x01, 0x29) if mode else (0xCD, 0x00)
    for _ in range(3000):
        u, v = rnd.randrange(-ulim, ulim), rnd.randrange(-vlim, vlim)
        t = rnd.randrange(-tmax, tmax + 1)
        wr16(W, u); wr16(W + 3, v)
        m.memory[S['UPNT']], m.memory[S['UPNT'] + 1] = (-t) & 255, (2 * t) & 255
        call('ROT2Q', hl=W, de=W + 3)
        want = rot2d(u, v, -t) if mode else rot2(u, v, -t, 2 * t, 0)
        check('ROT2Q dust' if mode else 'ROT2Q', (s16(rd16(W)), s16(rd16(W + 3))) == want, (u, v, t))
        check('ROT2Q keeps HL', m.hl == W)
m.memory[C2], m.memory[D2] = 0xCD, 0x00

# ---- DOT, TIDY bit-exact and accuracy -------------------------------------------
for _ in range(2000):
    va, vb = ([rnd.randrange(-0x4100, 0x4100) for _ in range(3)] for _ in range(2))
    for k in range(3):
        wr16(W + 2 * k, va[k]); wr16(W + 6 + 2 * k, vb[k])
    call('DOT', hl=W, de=W + 6)
    acc = m.memory[S['UACC']] | m.memory[S['UACC'] + 1] << 8 | m.memory[S['UACC'] + 2] << 16
    check('DOT', s24(acc) == dot(va, vb))
    exact = sum(x * y for x, y in zip(va, vb)) / 2 ** 28
    check('DOT precision', abs(s24(acc) / 2 ** 20 - exact) < 3 * 2 ** -14)
worst = [0, 0]
for i in range(600):
    ax = rand_axes(rnd, 0.005)
    put_ship(0, [0, 0, 1000], ax)
    tt = call('TIDY', hl=slot(0))
    _, got, _, _ = get_ship(0)
    check('TIDY', got == tidy({k: list(v) for k, v in ax.items()}), i)
    le, oe = ortho_err(got)
    worst = [max(worst[0], le), max(worst[1], oe)]
print(f"TIDY from 0.5% perturbed axes: |len-1| <= {worst[0]:.5f}, |dot| <= {worst[1]:.5f}; ~{tt} T")
check('TIDY accuracy', worst[0] < 0.002 and worst[1] < 0.003, worst)
# P1: TIDYW (FLIPW's queue) = TIDY, one step per call; two queued slots in turn
UTQ, UTC = S['UTQ'], S['UTC']
tmax = 0
for i in range(200):
    ax0, ax2 = rand_axes(rnd, 0.005), rand_axes(rnd, 0.005)
    put_ship(0, [0, 0, 1000], ax0); put_ship(2, [0, 0, 1000], ax2)
    m.memory[UTQ], m.memory[UTC] = 0b101, 0
    n = 0
    while True:
        t = call('TIDYW')
        if m.af & 0x40:                         # Z: nothing queued
            break
        n += 1
        tmax = max(tmax, t)
    check('TIDYW steps', n == 12 and m.memory[UTQ] == 0 and m.memory[UTC] == 0, (n, m.memory[UTQ]))
    check('TIDYW = TIDY', get_ship(0)[1] == tidy({k: list(v) for k, v in ax0.items()})
          and get_ship(2)[1] == tidy({k: list(v) for k, v in ax2.items()}), i)
print(f"TIDYW: 6 steps per TIDY, bit-exact; <= {tmax} T per step")

# ---- ROTPL bit-exact -----------------------------------------------------------
for i in range(500):
    pos = [rnd.randrange(-16000, 16000) for _ in range(3)]
    ax = rand_axes(rnd, 0.005)
    put_ship(1, pos, ax)
    t = rnd.randrange(-28, 29) or 1
    c = rnd.choice((0, 2))
    m.memory[S['UAX'] + 2], m.memory[S['UAX'] + 3] = (-t) & 255, (2 * t) & 255
    m.memory[S['UBIT']], m.memory[S['UDIRTY']] = 2, 0
    call('ROTPL', hl=slot(1), de=S['UAX'] + 2, bc=c)
    p2, a2, _, _ = get_ship(1)
    pu = c // 2 * 1                      # 0: (x,y), 1: (y,z)
    ep = list(pos)
    ep[pu], ep[pu + 1] = rot2(pos[pu], pos[pu + 1], -t, 2 * t, 0x80)
    ea = {}
    for n in 'srn':
        v = list(ax[n]); v[pu], v[pu + 1] = rot2(v[pu], v[pu + 1], -t, 2 * t, 0)
        ea[n] = v
    check('ROTPL', [s16(p) for p in p2] == [s16(p) for p in ep] and a2 == ea and m.memory[S['UDIRTY']] == 2, i)

# ---- STEPF helpers --------------------------------------------------------------
KEY = {'O': (0xDF, 2), 'P': (0xDF, 1), 'Q': (0xFB, 1), 'A': (0xFD, 1), 'SP': (0x7F, 1), 'Z': (0xFE, 2)}
def press(*names):
    keys.clear()
    for n in names:
        r, b = KEY[n]
        keys[r] = keys.get(r, 0) | b
# no spawning: patch "cp MAXSH" (ld a,(UNACT); cp MAXSH) to cp 0
pat = bytes([0x3A, S['UNACT'] & 255, S['UNACT'] >> 8, 0xFE, S['MAXSH']])
img = mem(S['FLIGHT_START'], S['FLIGHT_END'])
SPAWNCP = S['FLIGHT_START'] + img.index(pat) + 4
def spawning(on): m.memory[SPAWNCP] = S['MAXSH'] if on else 0
# F8c: the spawn chance, frames/(B_SPAWN+1) per update: "call RAND; and n; ld hl,UFR"
pat = bytes([0xCD, S['RAND'] & 255, S['RAND'] >> 8, 0xE6])
SPAWNCH = S['FLIGHT_START'] + next(i for i in range(len(img)) if img[i:i + 4] == pat
                                    and img[i + 5:i + 8] == bytes([0x21, S['UFR'] & 255, S['UFR'] >> 8])) + 4
SPAWNMASK = m.memory[SPAWNCH]
DS = S['DRAWSHIP']
DS0 = m.memory[DS]
def drawing(on): m.memory[DS] = DS0 if on else 0xC9
def tick():                             # F8d: the ROM counts FRAMES down each frame (the knee reads it)
    m.memory[S['SV_FRAMES']] = (m.memory[S['SV_FRAMES']] - 1) & 255
RSUM = [0, 0]                           # F8b: rates summed over KEYFR's frames
def step(fr, guard=True):
    for _ in range(fr):                 # VSHOOK: KEYFR every TV frame
        tick()
        call('KEYFR', guard)
        RSUM[0] += s8(m.memory[S['KR'] + S['KRATE']])
        RSUM[1] += s8(m.memory[S['KP'] + S['KRATE']])
    m.memory[S['UFR']] = fr
    t = call('STEPF', guard)
    call('TIDYW', guard)                # P1: FLIPW's minimum: one TIDY step,
    if m.memory[S['UTQ']]:              # two while others are queued
        call('TIDYW', guard)
    m.memory[S['DRAWBUF']] ^= (S['SCREEN'] ^ S['SCREEN_B']) >> 8      # FLIP
    return t
def reset():
    call('FLINIT')
    for b in (S['SCREEN'], S['SCREEN_B']):
        m.set_memory_block(b, bytes([S['BG']]) * SSIZE)
    m.memory[S['DRAWBUF']] = S['SCREEN'] >> 8
    m.memory[S['USH']] = 0
def ident(): return {'s': [16384, 0, 0], 'r': [0, 16384, 0], 'n': [0, 0, 16384]}

# ---- F8b: per-frame input (KEYFR) ----------------------------------------------------
def kax(r, k, lim, up, dn, knee=0):
    """one axis, one frame: k = 1 plus, 2 minus, else none.  F8c/F8d knee (pitch): at or
    above it the rate grows only on frames where FRAMES & PSLOW = 0"""
    hold = knee and m.memory[S['SV_FRAMES']] & S['PSLOW']
    pl = lambda r: r + dn if r < 0 else r if hold and r >= knee else min(r + up, lim)
    if k == 1: return pl(r)
    if k == 2: return -pl(-r)
    return max(r - dn, 0) if r > 0 else min(r + dn, 0)
KB = {'P': (0xDF, 1), 'O': (0xDF, 2), 'A': (0xFD, 1), 'Q': (0xFB, 1), 'SP': (0x7F, 1), 'Z': (0xFE, 2),
      'M': (0x7F, 4)}
JB = {'Q': 0x80, 'A': 0x40, 'O': 0x20, 'P': 0x10, 'M': 0x08}
def rd_axis(base): return s8(m.memory[base]), rd16(base + 1)
call('FLINIT')
for base in (S['KR'], S['KP']):
    m.memory[base] = 0; wr16(base + 1, 0); wr16(base + 3, 0)
m.memory[S['FIREL']] = 0
r_ = [0, 0]; sm = [0, 0]; sp = 0; fire = 0
rk = random.Random(77)
tk = {'idle': [], 'one': [], 'two': []}
ok = True
for f in range(3000):
    if f % rk.choice((1, 2, 3, 5, 9)) == 0:
        held = set(n for n in KB if rk.random() < 0.25)
        jheld = set(n for n in JB if rk.random() < 0.1)
    keys.clear()
    for n in held:
        rw, b = KB[n]; keys[rw] = keys.get(rw, 0) | b
    joy[0] = sum(JB[n] for n in jheld)
    on = held | jheld
    if f % 97 == 0:
        m.memory[S['FIREL']] = 0; fire = 0
    tick()
    t = call('KEYFR')
    kr = ('P' in on) + 2 * ('O' in on)
    kp = ('A' in on) + 2 * ('Q' in on)
    for i, (k, lim, up, dn, kn) in enumerate(((kr, S['RLIM'], S['RUP'], S['RDN'], 0), (kp, S['PLIM'], S['PUP'], S['PDN'], S['PKNEE']))):
        r_[i] = kax(r_[i], k, lim, up, dn, kn); sm[i] = (sm[i] + r_[i]) & 0xFFFF
    if 'SP' in held: sp = min(sp + 1, S['SPMAX']) if sp < S['SPMAX'] else sp
    if 'Z' in held: sp = max(sp - 1, 0)
    fire |= ('M' in on)
    got = (rd_axis(S['KR']), rd_axis(S['KP']), m.memory[S['USPEED']], m.memory[S['FIREL']] != 0)
    want = ((r_[0], sm[0]), (r_[1], sm[1]), sp, bool(fire))
    if got != want:
        ok = False; print('KEYFR mismatch at frame', f, got, want); break
    busy = (r_[0] != 0 or kr in (1, 2)) + (r_[1] != 0 or kp in (1, 2))
    tk[('idle', 'one', 'two')[busy]].append(t)
check('KEYFR model (3000 frames: rates, sums, speed, fire latch, joystick)', ok)
print("KEYFR T per frame (mean / max, random keys and joystick): " +
      ', '.join(f"{k} {sum(v) / len(v):.0f} / {max(v)}" for k, v in (('axes idle', tk['idle']),
                ('one axis turning', tk['one']), ('both', tk['two'])) if v))
joy[0] = 0
# a tap shorter than one update still turns, by exactly its summed rates
reset(); spawning(False); drawing(False)
m.memory[S['KR']] = 0
s0 = rd16(S['KR'] + 1)
wr16(S['KR'] + 3, s0)
put_ship(0, [8000, 0, 100], ident())
press('P'); call('KEYFR'); call('KEYFR'); call('KEYFR')
press()
for _ in range(4): call('KEYFR')
m.memory[S['UFR']] = 7
rem0 = m.memory[S['UAX'] + 1]
call('STEPF')
d = (rd16(S['KR'] + 1) - s0) & 0xFFFF
t = (rem0 + 16 * d) >> 8
check('tap: 3 frames inside a 7-frame update', d == 6 and rd16(S['KR'] + 3) == rd16(S['KR'] + 1)
      and s8(m.memory[S['UAX'] + 2]) == -t and m.memory[S['UAX'] + 1] == (rem0 + 16 * d) & 255, (d, t))
# STEPF caps one update's sum below DMAX (|t| <= 16)
wr16(S['KR'] + 1, (s0 + 5000) & 0xFFFF); wr16(S['KR'] + 3, s0)
call('STEPF')
check('DMAX cap', s8(m.memory[S['UAX'] + 2]) in (-16, -15), s8(m.memory[S['UAX'] + 2]))
wr16(S['KR'] + 1, (s0 - 5000) & 0xFFFF); wr16(S['KR'] + 3, s0)
call('STEPF')
check('DMAX cap (negative)', s8(m.memory[S['UAX'] + 2]) in (16, 15), s8(m.memory[S['UAX'] + 2]))

# ---- conventions ------------------------------------------------------------------
reset(); spawning(False); drawing(False)
put_ship(0, [1000, 0, 3000], ident())
put_ship(1, [0, 0, 3000], ident())
press('P')
for _ in range(10):
    step(4)
(x0, y0, _), _, _, _ = get_ship(0)
rate = m.memory[S['KR'] + S['KRATE']]
check('roll right: +x goes to +y', y0 > 0 and s8(rate) > 0, (x0, y0, rate))
reset(); spawning(False); drawing(False)
put_ship(1, [0, 0, 3000], ident())
press('A')
for _ in range(10):
    step(4)
(_, y1, z1), ax1, _, _ = get_ship(1)
check('climb: ahead goes down', y1 < 0, y1)
check('climb: nose tilts down', ax1['n'][1] < 0, ax1['n'])
# turn exactness: total angle vs the sum of KEYFR's per-frame rates / 2048
reset(); spawning(False); drawing(False)
put_ship(0, [8000, 0, 100], ident())
press('P')
tot = -RSUM[0]
for i in range(60):
    step(3)
tot += RSUM[0]
(x, y, _), _, _, _ = get_ship(0)
ang = math.atan2(y, x)
want = tot / 2048
dw = (ang - want + math.pi) % (2 * math.pi) - math.pi
check('roll angle', abs(dw) < 0.02, (ang, want))
print(f"roll for 180 frames: {want + dw:.4f} rad (summed rates say {want:.4f}); radius {math.hypot(x, y):.0f} (8000)")
# speed: things move back by speed*frames/4
reset(); spawning(False); drawing(False)
put_ship(0, [0, 0, 12000], ident())
press('SP')
fr = 0
for _ in range(30):
    step(5); fr += 5
sp = m.memory[S['USPEED']]
press()
step(4)
z0 = get_ship(0)[0][2]
for _ in range(20):
    step(4)
z1 = get_ship(0)[0][2]
check('speed', sp == S['SPMAX'] and z0 - z1 == sp * 80 // 4, (sp, z0 - z1))
# a ship's own motion along its nose
reset(); spawning(False); drawing(False)
ax = rand_axes(rnd)
put_ship(2, [0, 0, 5000], ax, speed=12)
for _ in range(25):
    step(4)
p, _, _, _ = get_ship(2)
d = [p[0], p[1], p[2] - 5000]
want = [12 * 4 * 25 / 4 * c / 16384 for c in ax['n']]
check('own motion', max(abs(x - y) for x, y in zip(d, want)) < 30, (d, want))
# despawn when out of range, and clears its box next update
reset(); spawning(False); drawing(False)
put_ship(3, [0, 0, 16300], ident(), speed=40)
for _ in range(4):
    step(4)
check('despawn', get_ship(3)[2] == 0xFF)

# ---- long run: axes over many frames of hard manoeuvring -------------------------
def long_run(frames, clamp=True, label=''):
    reset(); spawning(True); drawing(False)
    clp = S['STEPF.cl'] + 6                         # "jr c,.c2" after cp $82
    assert m.memory[clp] == 0x38
    m.memory[clp] = 0x38 if clamp else 0x18
    total, n = 0, 0
    wl = wo = 0.0
    big = 0
    seq = [(), ('P',), ('O',), ('A',), ('Q',), ('P', 'A'), ('O', 'Q'), ('P', 'Q'), ('O', 'A'), ('SP',)]
    while total < frames:
        if n % 6 == 0:
            press(*rnd.choice(seq))
        fr = rnd.randint(1, 7)
        step(fr, guard=(n % 50 == 0)); total += fr; n += 1
        for i in range(NSLOT):
            pos, ax, typ, _ = get_ship(i)
            if typ == 0xFF:
                continue
            for v in ax.values():
                for c in v:
                    big = max(big, c if c >= 0 else -c - 1)
            le, oe = ortho_err(ax)
            wl, wo = max(wl, le), max(wo, oe)
    m.memory[clp] = 0x38
    print(f"{label}{total} frames, {n} updates: |len-1| <= {wl:.4f}, |dot| <= {wo:.4f}, max |component| ${big:04X}")
    return wl, wo, big
wl, wo, big = long_run(a.frames)
check('long run', wl < 0.015 and wo < 0.01 and big <= 0x40FF, (wl, wo, hex(big)))
wl, wo, big = long_run(a.frames, clamp=False, label='without the clamp: ')
check('long run, no clamp', big < 0x4100, hex(big))

# ---- spawn ranges ------------------------------------------------------------------
reset(); spawning(True); drawing(False)
press()
check('spawn chance mask', SPAWNMASK in (31, 255), SPAWNMASK)
m.memory[SPAWNCH] = 31                   # F8c: ranges at the old rate (more spawns to see)
seen = 0
for _ in range(400):
    before = [get_ship(i)[2] for i in range(NSLOT)]
    step(7)
    for i in range(NSLOT):
        pos, ax, typ, sp = get_ship(i)
        if before[i] == 0xFF and typ not in (0xFF, 1):     # F8: Cobra, Sidewinder, Viper
            seen += 1
            le, oe = ortho_err(ax)
            check('spawn', -2100 <= pos[0] <= 2100 and -1100 <= pos[1] <= 1100 and 3900 <= pos[2] <= 8300
                  and sp <= 15 and le < 0.015 and oe < 0.005, (pos, sp, le, oe))
    check('max ships', sum(get_ship(i)[2] != 0xFF for i in range(NSLOT)) <= S['MAXSH'])
    for i in range(NSLOT):               # remove ships now and then to see more spawns
        if rnd.random() < 0.05:
            m.memory[slot(i) + S['S_TYPE']] = 0xFF
check('spawns seen', seen > 13 * S['MAXSH'], seen)
m.memory[SPAWNCH] = SPAWNMASK

# ---- stardust ------------------------------------------------------------------------
def dust():
    out = []
    for i in range(NDUST):
        b = DU + i * DSZ
        out.append((s16(rd16(b)), s16(rd16(b + 2)), rd16(b + 4)))
    return out
reset(); spawning(False); drawing(True)
m.memory[S['USPEED']] = 20
press()
err = 0
for n in range(300):
    d0 = dust()
    dz = None
    step(rnd.randint(1, 7))
    dz = m.memory[S['UDZ']]
    d1 = dust()
    for (x0, y0, w0), (x1, y1, w1) in zip(d0, d1):
        check('dust range', -0x4000 <= x1 < 0x4000 and -YL <= y1 < YL if (YL := S['YLIM'] * 256) else 0)
        q = (dz * (w0 >> 8)) >> 4                              # model of the zoom
        if dz and 16 <= q < 64 and (x1, y1, w1) == (shear(x0, x0, q, 0), shear(y0, y0, q, 0), shear(w0, w0, q, 0)) \
           and abs(x0) > 2000:                                 # moved, not re-scattered
            xe = x0 / (1 - dz * w0 / 256 / 4096)               # exact perspective
            err = max(err, abs(x1 - xe) / abs(xe - x0) if xe != x0 else 0)
    # pixels: this buffer has exactly the dust just drawn (no ships)
    buf = S['SCREEN_B'] if m.memory[S['DRAWBUF']] == S['SCREEN'] >> 8 else S['SCREEN']
    scr = mem(buf, buf + SSIZE)
    want = bytearray([S['BG']] * SSIZE)
    for x, y, w in d1:
        px, py = ((x * 2) >> 8) + 128, CENY - 1 - ((y * 2) >> 8)
        want[py * 32 + px // 8] ^= 0x80 >> (px & 7)          # dust is EOR (F7b): coincident dots cancel
    check('dust pixels', scr == bytes(want), n)
print(f"dust: radial step within {100 * err:.1f}% of exact perspective (first order, 1/16 <= q < 1/4)")
check('dust perspective', err < 0.35, err)

# ---- re-projection schedule ------------------------------------------------------
XC = S['STEPF.xc']
XCS = S['STEPF'] + mem(S['STEPF'], XC).index(bytes([0xC4, XC & 255, XC >> 8]))
def xcall(on): m.set_memory_block(XCS, bytes([0xC4, XC & 255, XC >> 8]) if on else b'\x00\x00\x00')
def schedule(turn):
    reset(); spawning(False); drawing(True)
    for i, z in enumerate((300, 1000, 3000, 6000)):
        put_ship(i, [0, 0, z], rand_axes(rnd))
    xcall(not turn)                     # F8b's held-picture turn off: count re-projections
    press(*(('P',) if turn else ()))
    for _ in range(3 + 24 * turn):      # F8b: up to the top roll rate first
        step(1)
    cnt = [0] * 4
    for _ in range(16):
        for i in range(4):
            m.set_memory_block(C0 + i * CSZ, b'\xAA' * 4)
        pz = [get_ship(i)[0][2] for i in range(4)]
        step(1)
        cnt = [c + (mem(C0 + i * CSZ, C0 + i * CSZ + 4) != b'\xAA' * 4) for i, c in enumerate(cnt)]
    return cnt
c0, c1 = schedule(False), schedule(True)
xcall(True)
print(f"re-projections in 16 updates, z 300/1000/3000/6000: straight {c0}, rolling {c1}")
# F4e: Cobra tiers at these z: full, full, outline (rho 4.9), small blob (2.4);
# tiers >= TRENEW are re-projected every update
ev = [1 if t >= S['TRENEW'] else e for t, e in zip((0, 0, 1, 3), (1, 2, 4, 4))]
# F8b: far ships stay at every 4th while turning (STEPF.xc turns their held picture)
check('schedule', c0 == [16 // e for e in ev] and c1 == c0, (c0, c1))

# ---- F8b item 2: held pictures turn with us (STEPF.xc) ---------------------------------
def rnd8(p): return (p + 128) >> 8
def xc_model(c, nt, sr, sp):
    """STEPF.xc on cache bytes c; None = marked full (re-project)"""
    nl = c[4]
    if nl in (0, 0xFF):
        return c
    out, box = bytearray(c), [255, 0, 255, 0]
    for i in range(2 * nl):
        x, y = c[5 + 2 * i], c[6 + 2 * i]
        if x in (0, 255) or y == 0 or y >= VH - 1:
            return None
        X, Y = s8(x - 128), CENY - y
        X += rnd8(2 * nt * Y)
        if not -128 <= X <= 127:
            return None
        Y = s8(Y + rnd8(2 * sr * (X >> 1)) - sp)
        y = (CENY - Y) & 255
        if y >= VH:
            return None
        x = (X + 128) & 255
        out[5 + 2 * i], out[6 + 2 * i] = x, y
        box = [min(box[0], x), max(box[1], x), min(box[2], y), max(box[3], y)]
    out[0:4] = bytes(box)
    return out
rx = random.Random(81)
CT = C0 + 4 * CSZ                                       # slot 4's cache as a scratch
bad = 0
for it in range(400):
    nl = rx.choice((0, 0xFF, 1, 3, 8, 12, 24, rx.randint(1, 24)))
    c = bytearray(rx.randrange(256) for _ in range(5)) + bytearray(4 * 24)
    c[4] = nl
    edge = rx.random() < 0.2
    for i in range(48):
        c[5 + 2 * i] = rx.choice((0, 255)) if edge and rx.random() < 0.1 else rx.randrange(1, 255) if rx.random() < 0.3 else rx.randrange(90, 166)
        c[6 + 2 * i] = rx.randrange(1, VH - 1) if not (edge and rx.random() < 0.1) else rx.choice((0, VH - 1))
    t, tp = rx.randint(-16, 16), rx.randint(-16, 16)
    m.memory[S['UAX'] + 2], m.memory[S['UAX'] + 3] = (-t) & 255, (2 * t) & 255
    m.memory[S['UAX'] + 6], m.memory[S['UAX'] + 7] = (-tp) & 255, (2 * tp) & 255
    m.set_memory_block(CT, bytes(c))
    call(XC, hl=CT)
    got = mem(CT, CT + CSZ)
    want = xc_model(c, -t, 2 * t, 2 * tp)
    ok = (got[4] == 0xFF) if want is None else got == bytes(want)
    bad += not ok
    if not ok and bad < 3:
        print('STEPF.xc mismatch', it, nl, t, tp, got[:12].hex(), want[:12].hex() if want else None)
check('STEPF.xc model (400 caches: shears, shift, edges, box)', bad == 0, bad)

def endpoints(base):
    n = m.memory[base + 4]
    return [(m.memory[base + 5 + 2 * i], m.memory[base + 6 + 2 * i]) for i in range(2 * n)] if n <= S['CMAXL'] else None
def held_error(z, keyset, xform, ups=24):
    """max distance (px) of a held picture's points from a re-projection of the same pose, over
    the held updates of a turn; and the number of held updates measured"""
    reset(); spawning(False); drawing(True)
    m.memory[S['USPEED']] = 0
    xcall(xform)
    press(*keyset)
    for _ in range(RAMP): step(5)                      # up to full rate first (F8d: the knee
    r2 = random.Random(z)                              # takes PLIM 24 72 frames), then the ship
    put_ship(0, [z // 5, z // 12, z], rand_axes(r2))
    worst, n = 0.0, 0
    for _ in range(ups):
        step(5)
        own = endpoints(C0)
        wr16(S['DSCACHE'], CT)
        call('DRAWSHIP', hl=slot(0), de=S['BOXES'] + 16)  # slot 4's box: scratch
        ref = endpoints(CT)
        if own is None or ref is None or not own or not ref or own == ref:
            continue                                    # re-projected this update
        n += 1
        worst = max(worst, max(min(math.hypot(x - u, y - v) for u, v in ref) for x, y in own))
    xcall(True)
    return worst, n
RAMP = -(-max(S['RLIM'], S['PKNEE'] + (S['PLIM'] - S['PKNEE']) * (S['PSLOW'] + 1) if S['PKNEE'] else S['PLIM']) // 5)
print("held pictures while turning: worst point vs re-projection (px), with / without F8b's turn (held updates)")
rows = []
for z in (700, 1200, 2500, 4000):
    for ks in (('P',), ('A',), ('P', 'A')):
        w1, n1 = held_error(z, ks, True)
        w0, n0 = held_error(z, ks, False)
        rows.append((z, ks, w1, w0, n1))
        print(f"  z {z:5}  {'+'.join(ks):4}: {w1:5.2f} / {w0:6.2f}   ({n1} held)")
check('held pictures follow the turn', all(n > 0 and w1 <= 2.5 and w1 < w0 for _, _, w1, w0, n in rows),
      [(z, ks, round(w1, 2), round(w0, 2), n) for z, ks, w1, w0, n in rows])
t_xc = []
for nl in (8, 16, 24):
    c = bytearray([0] * 5 + [rx.randrange(60, 196) if i % 2 == 0 else rx.randrange(10, 100) for i in range(96)])
    c[4] = nl
    m.memory[S['UAX'] + 2], m.memory[S['UAX'] + 3], m.memory[S['UAX'] + 6], m.memory[S['UAX'] + 7] = 0xFB, 10, 0xFF, 2
    m.set_memory_block(CT, bytes(c))
    t_xc.append(call(XC, hl=CT))
print(f"STEPF.xc T (roll and pitch): 8 lines {t_xc[0]}, 16 lines {t_xc[1]}, 24 lines {t_xc[2]}")

# ---- timings -------------------------------------------------------------------------
def timing(nships, turn, fr=4, dz=20):
    reset(); spawning(False); drawing(True)
    tl = []
    for rep in range(12):
        call('FLINIT', guard=False)
        m.memory[S['USH']] = 0
        r2 = random.Random(rep)
        for i in range(nships):
            z = r2.randrange(400, 1500)
            put_ship(i, [r2.randrange(-z // 4, z // 4), r2.randrange(-z // 8, z // 8), z], rand_axes(r2), speed=8)
        m.memory[S['USPEED']] = dz
        press(*(('P', 'A') if turn else ()))
        step(fr, guard=False); step(fr, guard=False)
        m.memory[S['UCNT']] = 0                        # mean of 4 updates: one tidy, every
        tl.append(sum(step(fr, guard=False) for _ in range(4)) / 4)   # slot re-projected
    return int(sum(tl) / len(tl))
print("STEPF T-states, mean of 4 updates x 12 poses (ships at z 400-1500, speed 20, 4 frames):")
for ns in (0, 1, 2, 3):
    print(f"  {ns} ships: straight {timing(ns, False):7}   rolling+climbing {timing(ns, True):7}")
reset(); spawning(False); drawing(False)
for i in range(5):
    put_ship(i, [0, 0, 1000 + 500 * i], rand_axes(rnd))
m.memory[S['USPEED']] = 20
press()
step(4); step(4)
m.memory[S['UCNT']] = 0
t_s = step(4)
press('P', 'A'); step(4); step(4)
m.memory[S['UCNT']] = 0
t_t = step(4)
t_d = step(4)
press()
call('FLINIT', guard=False)
m.memory[S['USPEED']] = 20
step(4); step(4)
m.memory[S['UCNT']] = 0
t_0 = step(4)
print(f"  flight model only, 5 ships, no drawing: straight {t_s}, turning {t_t}; dust and draw loops alone {t_0}")

# ---- PNG ------------------------------------------------------------------------------
if a.png:
    from PIL import Image
    reset(); spawning(False); drawing(True)
    r2 = random.Random(9)
    for i in range(3):
        put_ship(i, [r2.randrange(-300, 300), r2.randrange(-150, 150), 700 + 500 * i], rand_axes(r2), speed=6)
    m.memory[S['USPEED']] = 16
    frames = []
    for k in range(8):
        press(*(('P',) if k < 4 else ('A',)))
        step(4)
        buf = S['SCREEN_B'] if m.memory[S['DRAWBUF']] == S['SCREEN'] >> 8 else S['SCREEN']
        frames.append(mem(buf, buf + SSIZE))
    img = Image.new('1', (256 * 4 + 12, S['NLINES'] * 2 + 4), 1)
    for k, fb in enumerate(frames):
        im = Image.new('1', (256, S['NLINES']))
        px = im.load()
        for y in range(S['NLINES']):
            for xb in range(32):
                bb = fb[y * 32 + xb] ^ S['BG']
                for bit in range(8):
                    px[xb * 8 + bit, y] = 0 if bb & (0x80 >> bit) else 1
        img.paste(im, ((k % 4) * 260, (k // 4) * (S['NLINES'] + 4)))
    img.save(a.png)
    print(f"wrote {a.png}")

print("PASS" if not fails else f"{fails} FAILURES")
raise SystemExit(1 if fails else 0)
