#!/usr/bin/env python3
"""X5 tests: the title program, build/intro.p (-DBUILD_INTRO).

No ROM and no ULA in the harness: DISPON returns at once, FLIP is done here
(buffers swapped, FRAMES moved on by the update's T at 22,909 T per frame, as
prof.py), the HALT before loading is skipped (an NMI ends it), and the ROM's
LOAD ($0340), SLOW/FAST ($0207) and the ZXpand API ($1FF8) are stubs.
Checked:
- picture: buffer A = buffer B = the background copy (BGBUF) after start;
  the title and PRESS ANY KEY pixel-exact against fontdata.SMALL (3x3 blocks
  on a 4-pixel grid; 1x1), alone in their rows; every star set; planet,
  equator and rings against a float model of the ellipses: every ink pixel
  of the middle rows is within 1.5 px of a star or a visible part of a curve,
  every visible part away from the hiding edge is drawn (ink within 1.5 px),
  and the far halves of the rings and the equator inside the planet's disc
  (more than 2 px from anything visible) are not drawn: hidden behind it;
- spinning ship: each update (ADVANCE, ISTEP) leaves its buffer equal to
  the background outside the ship's box, and every background ink pixel
  inside the box still ink (the ship only adds ink): the planet untouched;
  the box restored from the background two updates later; T per update;
- keys: a key held from the start does nothing until all keys are up; then
  a key loads: HALT, NMIs off, CDFLAG $40; tape: the ROM's LOAD with CH_ADD
  at "ELITE81" quoted (last letter +128), FLAGS run time; ZXpand: API file op
  0 with "ELITE81" (HBT), through SLOW/FAST; both with START ($4082) as the
  return address and ERR_SP at INTRO; after a stubbed load of elite81.p the
  ROM's return lands on the game's START (jp FLY); a ROM error (BREAK) comes
  back to the title, redrawn.
Writes build/intro.png (the title screen with the ship) and
build/intro_spin.png (a sequence of updates).
Layout B (build/intro_b.p, the friend's drawing; found by its TITBMP):
the title bitmap, PRESS ANY KEY with its lines and the credits pixel-exact,
every other ink pixel on the planet's arc and the arc all drawn; the ship
inside the sky above PRESS ANY KEY.
Usage: test_intro.py [--p build/intro.p] [--sym build/intro.sym] [-n 200]
       test_intro.py --p build/intro_b.p --sym build/intro_b.sym --png build/intro_b.png"""
import argparse, math, os, sys
import _vendorpath  # noqa: F401
import z80
import z81
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fontdata

ap = argparse.ArgumentParser()
ap.add_argument('--p', default='build/intro.p')
ap.add_argument('--sym', default='build/intro.sym')
ap.add_argument('--game', default='build/elite81.p')
ap.add_argument('--gsym', default='build/elite81.sym')
ap.add_argument('-n', type=int, default=1100, help='ship updates (1,100: every ship, then the Cobra again)')
ap.add_argument('--png', default='build/intro.png')
a = ap.parse_args()

S = z81.symbols(a.sym)
NL, BG = S['NLINES'], S['BG']
SCR = (S['SCREEN'], S['SCREEN_B'])
BGB = S['BGBUF']
FREE = 22909                            # T per frame (F1)
CDFLAG, FLAGS, ERRSP, CHADD, LASTK, FRAMES = 0x403B, 0x4001, 0x4002, 0x4016, 0x4025, 0x4034
LOAD, SLOWF, API = S['ROM_LOAD'], S['ROM_SLOWF'], S['API_FILEOP']
START, INTRO = S['START'], S['INTRO']

fails = 0
def check(name, ok, info=''):
    global fails
    if not ok:
        fails += 1
        if fails <= 40:
            print(f"FAIL {name} {info}")

events = []
def port_out(port, v):
    if port & 0xFF == 0xFD:
        events.append('nmi off')
m = z80.Z80Machine()
z81.load(m, a.p, S)
m.set_input_callback(lambda port: 0xFF)
m.set_output_callback(port_out)
def rd16(ad): return m.memory[ad] | m.memory[ad + 1] << 8
def wr16(ad, v): m.memory[ad], m.memory[ad + 1] = v & 255, (v >> 8) & 255
def pop():
    v = rd16(m.sp)
    m.sp = (m.sp + 2) & 0xFFFF
    return v
def buf(base): return bytes(m.memory[base:base + NL * 32])
def ink(b, x, y): return ((b[y * 32 + (x >> 3)] ^ BG) >> (7 - (x & 7))) & 1

clock = {'t': 0}
def frames():                           # FRAMES counts down, bit 15 kept set
    wr16(FRAMES, (0xFFFF - clock['t'] // FREE) | 0x8000)

def run(pc, stops, limit=300_000_000):
    """Run from pc until a stop; DISPON, FLIP, SLOW/FAST and the HALT done here."""
    stops = set(stops)
    bps = stops | {S['DISPON'], S['FLIP'], SLOWF, S['GOLOAD.fast']}
    m.iy, m.ix = 0x4000, 0x1234
    m.pc, t = pc, 0
    if pc in stops:                     # leave the stop first (one instruction)
        m.ticks_to_stop = 1
        m.run()
        t += 1 - m.ticks_to_stop
    for bp in bps:
        m.set_breakpoint(bp)
    while t < limit:
        p = m.pc
        if p in stops:
            break
        if p == S['DISPON'] or p == SLOWF:
            if p == SLOWF:
                events.append('slow')
            m.pc = pop()
            continue
        if p == S['FLIP']:
            d = m.memory[S['DRAWBUF']]
            m.memory[S['SHOWBUF'] + 1] = d
            m.memory[S['DRAWBUF']] = d ^ ((SCR[0] ^ SCR[1]) >> 8)
            clock['t'] = (clock['t'] // FREE + 1) * FREE     # shown from the next frame
            frames()
            m.pc = pop()
            continue
        if p == S['GOLOAD.fast']:
            events.append('halt')
            m.pc += 1
            continue
        m.ticks_to_stop = 100_000
        m.run()
        d = 100_000 - m.ticks_to_stop
        t += d
        clock['t'] += d
        frames()
    for bp in bps:
        m.clear_breakpoint(bp)
    assert m.pc in stops and m.iy == 0x4000, (hex(pc), hex(m.pc))
    return t

TRAP = 0x3FF0
def call(label):
    m.memory[TRAP] = 0x76
    m.sp -= 2
    wr16(m.sp, TRAP)
    return run(S[label], {TRAP})

# ---- start: picture, copies --------------------------------------------------------------
wr16(LASTK, 0xFFFF)
frames()
run(START, {S['INTRO.loop']})
A, B, G = buf(SCR[0]), buf(SCR[1]), buf(BGB)
check('A = background', A == G)
check('B = background', B == G)
check('drawing into B', m.memory[S['DRAWBUF']] == SCR[1] >> 8)

# text, pixel-exact against fontdata.SMALL
def text_model(s, x0, y0, grid, blk):
    px = set()
    for i, ch in enumerate(s):
        if ch == ' ':
            continue
        for r, bits in enumerate(fontdata.SMALL[ch]):
            for c in range(3):
                if bits & (0x80 >> c):
                    for dy in range(blk):
                        for dx in range(blk):
                            px.add((x0 + 4 * grid * i + grid * c + dx, y0 + grid * r + dy))
    return px
def grid_of(pts):
    g = {}
    for x, y in pts:
        g.setdefault((int(x) >> 2, int(y) >> 2), []).append((x, y))
    return g
def near(g, x, y, d):
    for gx in range((int(x) >> 2) - 1, (int(x) >> 2) + 2):
        for gy in range((int(y) >> 2) - 1, (int(y) >> 2) + 2):
            for px, py in g.get((gx, gy), ()):
                if (px - x) ** 2 + (py - y) ** 2 <= d * d:
                    return True
    return False
LAYOUT_B = 'TITBMP' in S
if not LAYOUT_B:
    TITLE = text_model('ELITE81', 128 - 27 * 4 // 2, 4, 4, 3)
    KEYL = text_model('PRESS ANY KEY', 128 - 51 // 2, NL - 9, 1, 1)
    for name, rows, want in (('title', range(0, 28), TITLE), ('key line', range(129, NL), KEYL)):
        got = {(x, y) for y in rows for x in range(256) if ink(G, x, y)}
        check(name, got == want, f"{len(got ^ want)} pixels differ")

    # stars
    st = S['STARS']
    STARS = [(m.memory[st + 2 * i], m.memory[st + 2 * i + 1]) for i in range(S['NSTARS'])]
    check('stars', all(ink(G, x, y) for x, y in STARS))

    # ellipses: float model of the records
    el = S['ELLS']
    def sb(v): return v - 256 if v > 127 else v
    ELLS = [[sb(m.memory[el + 5 * i + k]) for k in range(5)] for i in range(S['NELLS'])]
    IPX, IPY, IPR = S['IPX'], S['IPY'], S['IPR']
    check('records', len(ELLS) == 6 and ELLS[0] == [IPR, 0, 0, IPR, 0])
    vis, hid = [], []
    for P, Q, R, Sv, hide in ELLS:
        for k in range(4096):
            t = 2 * math.pi * k / 4096
            x = IPX + (P * math.cos(t) + Q * math.sin(t)) * 127 / 128
            y = IPY + (R * math.cos(t) + Sv * math.sin(t)) * 127 / 128
            far = math.sin(t) < 0
            inside = (x - IPX) ** 2 + (y - IPY) ** 2 < IPR ** 2
            (hid if hide and far and inside else vis).append((x, y))
    GV = grid_of(vis + [(x, y) for x, y in STARS])
    INK = {(x, y) for y in range(28, 129) for x in range(256) if ink(G, x, y)}
    GI = grid_of([(x, y) for x, y in INK])
    stray = [(x, y) for x, y in INK if not near(GV, x, y, 1.5)]
    check('every ink pixel on a visible curve or a star', not stray, f"{len(stray)}: {stray[:6]}")
    edge = lambda x, y: abs(math.hypot(x - IPX, y - IPY) - IPR) < 2.5
    missing = [(x, y) for x, y in vis[::4] if not edge(x, y) and not near(GI, x, y, 1.5)]
    check('visible curves drawn', not missing, f"{len(missing)}: {missing[:6]}")
    GVc = grid_of(vis)
    deep = [(x, y) for x, y in hid if not near(GVc, x, y, 2.0)]
    shown = [(x, y) for x, y in deep if near(GI, x, y, 1.0)]
    check('far halves hidden behind the planet', len(deep) > 1000 and not shown, f"{len(deep)} hidden samples, {len(shown)} drawn")

else:
    # layout B: title bitmap, arc, PRESS ANY KEY and its lines, credits
    TW, TH = S['TITW'], S['TITH']
    bm = S['TITBMP']
    want = set()
    for r in range(TH):
        for x in range(TW * 8):
            if (m.memory[bm + r * TW + (x >> 3)] >> (7 - (x & 7))) & 1:
                want.add((S['TITX'] + x, S['TITY'] + r))
    nt = len(want)
    py, cy = S['PAKY'], S['CRY']
    want |= text_model('PRESS ANY KEY', 128 - 51 // 2, py, 1, 1)
    want |= {(x, py + 2) for x in list(range(74, 97)) + list(range(160, 183))}
    want |= text_model('32K LITE VERSION 1.01', 14, cy, 1, 1)
    want |= text_model('PROGRAMMED BY IAN WELLOCK', 243 - 100, cy, 1, 1)
    IAX, IAY, IAR = S['IAX'], S['IAY'], S['IAR']
    arc = [(x, IAY - math.sqrt(IAR * IAR - (x - IAX) ** 2)) for x in [k / 8 for k in range(256 * 8)]]
    arc = [(x, y) for x, y in arc if y < NL - 2]      # (the last column before the edge has its end off screen)
    GA = grid_of(arc)
    INK = {(x, y) for y in range(NL) for x in range(256) if ink(G, x, y)}
    stray = [p for p in INK - want if not near(GA, p[0], p[1], 1.2)]
    check('every ink pixel: title, text, lines or the arc', not stray, f"{len(stray)}: {stray[:6]}")
    lost = want - INK
    check('title, text and lines all drawn', not lost, f"{len(lost)}: {sorted(lost)[:6]}")
    GI = grid_of(list(INK))
    gap = [(x, y) for x, y in arc[::4] if not near(GI, x, y, 1.2)]
    check('arc drawn', not gap, f"{len(gap)}: {gap[:6]}")
    check('title bitmap', nt > 800, str(nt))

# ---- the ship spinning ---------------------------------------------------------------------
from PIL import Image
def img(b):
    im = Image.new('1', (256, NL))
    im.putdata([255 if ink(b, x, y) ^ (BG == 0) else 0 for y in range(NL) for x in range(256)])
    return im
spin, ts, sizes, ext, types = [], [], [], [], []
for i in range(a.n):
    d = m.memory[S['DRAWBUF']]
    t = call('ADVANCE') + call('ISTEP')
    ts.append(t)
    box = S['BOXA'] if d == SCR[0] >> 8 else S['BOXB']
    x0, x1, y0, y1 = (m.memory[box + k] for k in range(4))
    D = buf(d << 8)
    check(f'update {i}: drawn', y0 != 255)
    sizes.append((x1 - x0 + 1, y1 - y0 + 1))
    ext.append((x0, x1, y0, y1))
    bad = 0
    for y in range(NL):
        for bx in range(32):
            o = y * 32 + bx
            inbox = y0 <= y <= y1 and x0 >> 3 <= bx <= x1 >> 3
            if not inbox and D[o] != G[o]:
                bad += 1
            if inbox and ((D[o] ^ BG) & (G[o] ^ BG)) != (G[o] ^ BG):
                bad += 1
    check(f'update {i}: background untouched', bad == 0, f"{bad} bytes")
    check(f'update {i}: clear of the planet', LAYOUT_B or x0 > S['IPX'] + 82)
    ty = m.memory[S['SHIP'] + S['S_TYPE']]
    if not types or types[-1][0] != ty:
        types.append([ty, 0])
    types[-1][1] += 1
    if types[-1][1] in (12, 40) and len(spin) < 8:
        spin.append(img(D))
    # FLIP, as the loop does
    m.memory[S['DRAWBUF']] = d ^ ((SCR[0] ^ SCR[1]) >> 8)
avg = sum(ts) / len(ts)
print(f"ship: {avg:.0f} T per update (max {max(ts)}), {avg / FREE:.2f} frames, "
      f"{50 * FREE / avg:.1f} updates/s; box up to {max(w for w, _ in sizes)} x {max(h for _, h in sizes)}, "
      f"x {min(e[0] for e in ext)}..{max(e[1] for e in ext)}, y {min(e[2] for e in ext)}..{max(e[3] for e in ext)}")
ORDER = [S['T_COBRA'], S['T_VIPER'], S['T_SIDEW'], S['T_CORIOLIS']]
seq = [t for t, _ in types]
check('ships in turn: Cobra, Viper, Sidewinder, Coriolis, Cobra',
      seq == (ORDER + ORDER)[:len(seq)] and len(seq) >= 5, str(types))
print('ships (type, updates):', types)
check('ship never at the screen edge (not clipped)', min(e[0] for e in ext) > 0 and max(e[1] for e in ext) < 255
      and min(e[2] for e in ext) >= (1 if LAYOUT_B else 28)
      and max(e[3] for e in ext) < (S['PAKY'] - 2 if LAYOUT_B else S['VIEWH'] - 1))
img(D).resize((768, NL * 3), Image.NEAREST).save(a.png)
strip = Image.new('1', (256 * 2 + 4, (NL + 4) * 4), 1)    # two frames per ship
for k, im in enumerate(spin):
    strip.paste(im, ((k & 1) * 260, (k >> 1) * (NL + 4)))
strip.resize((strip.width * 2, strip.height * 2), Image.NEAREST).save(os.path.splitext(a.png)[0] + '_spin.png')

# ---- keys and loading ---------------------------------------------------------------------
GS = z81.symbols(a.gsym)
GAME = open(a.game, 'rb').read()
def hbt(ad):
    s = []
    while True:
        c = m.memory[ad]
        s.append(c & 127)
        ad += 1
        if c & 128:
            return s, ad
ZX = {c: 38 + i for i, c in enumerate('ABCDEFGHIJKLMNOPQRSTUVWXYZ')}
ZX.update({str(i): 28 + i for i in range(10)})
NAME = [ZX[c] for c in 'ELITE81']

def to_load(zxpand):
    """Key held from the start, released, pressed: to the device's entry."""
    global events
    m.memory[API] = 0xC3 if zxpand else 0
    stop = API if zxpand else LOAD
    wr16(LASTK, 0xFDBF)                 # a key down (any value but $FFFF)
    m.memory[S['KST']] = 0
    events = []
    for _ in range(12):                 # held: no load
        run(S['INTRO.loop'], {S['INTRO.loop'], stop})
        if m.pc == stop:
            break
    check('held key ignored', m.pc != stop)
    wr16(LASTK, 0xFFFF)
    run(S['INTRO.loop'], {S['INTRO.loop'], stop})
    check('released: no load', m.pc != stop)
    wr16(LASTK, 0xEFF7)
    run(S['INTRO.loop'], {stop})
    check('pressed: loads', m.pc == stop)
    check('FAST first', events[-2:] == ['halt', 'nmi off'] and m.memory[CDFLAG] == 0x40, str(events[-3:]))

# tape: the ROM's LOAD
to_load(False)
ch = rd16(CHADD)
s = m.memory[ch:ch + 10]
check('CH_ADD at "ELITE81"', list(s) == [11] + NAME[:-1] + [NAME[-1] | 128, 11, 0x76], str(list(s)))
check('FLAGS run time', m.memory[FLAGS] & 0x80)
check('tape: returns to START', rd16(m.sp) == START == 0x4082)
check('tape: ERR_SP -> INTRO', rd16(ERRSP) == m.sp + 2 and rd16(m.sp + 2) == INTRO)
sp_load = m.sp
# the ROM loads the game ($4009..E_LINE), LOAD/SAVE drops its return, SLOW/FAST returns
m.set_memory_block(0x4009, GAME)
events = []
m.pc = SLOWF
run(SLOWF, {START})
check('loaded game started at its START', m.pc == 0x4082 and events == ['slow'])
check('game START is jp FLY', GAME[0x4082 - 0x4009] == 0xC3 and GAME[0x4083 - 0x4009] | GAME[0x4084 - 0x4009] << 8 == GS['FLY'])

# a ROM error (BREAK while the tape is searched): SP from ERR_SP, RET -> the title again
z81.load(m, a.p, S)
wr16(LASTK, 0xFFFF)
run(START, {S['INTRO.loop']})
to_load(False)
for ad in range(SCR[0], SCR[1] + NL * 32):
    m.memory[ad] = 0x55
m.sp = rd16(ERRSP)
m.pc = pop()
check('error: back to INTRO', m.pc == INTRO)
run(INTRO, {S['INTRO.loop']})
check('error: title redrawn', buf(SCR[0]) == G and buf(BGB) == G)

# ZXpand: its API
to_load(True)
nm, _ = hbt(m.de)
check('API name ELITE81', nm == NAME, str(nm))
check('API op 0 = load', m.a == 0)
check('API: SLOW/FAST, then START', rd16(m.sp) == SLOWF and rd16(m.sp + 2) == START)
check('API: ERR_SP -> INTRO', rd16(ERRSP) == m.sp + 4 and rd16(m.sp + 4) == INTRO)
check('API name below $8000', m.de < 0x8000)

print('PASS' if fails == 0 else f'{fails} FAILURES')
sys.exit(1 if fails else 0)
