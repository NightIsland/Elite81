#!/usr/bin/env python3
"""F2 graphics tests: run each routine in the Z80 emulator against Python.
LINE is compared pixel for pixel with a Bresenham model of gen.py's renderer;
CLIP against exact (Liang-Barsky) clipping; every call must leave memory
outside the screen untouched (bar the module's own SMC/work bytes and the
stack).  Prints T-states and can write a PNG of the test card.
The ROM font is needed for real glyphs: without --rom, PCHAR is checked
against random 'font' bytes and the PNG uses a stand-in font.
Usage: test_gfx.py [--p build/elite81.p] [--sym build/elite81.sym]
                   [--rom zx81.rom] [--png build/gfxcard.png] [-n 2000]"""
import argparse, math, random, re, sys
import _vendorpath  # noqa: F401  (prebuilt z80 if not installed)
import z80

ap = argparse.ArgumentParser()
ap.add_argument('--p', default='build/elite81.p')
ap.add_argument('--sym', default='build/elite81.sym')
ap.add_argument('--rom')
ap.add_argument('--png')
ap.add_argument('-n', type=int, default=2000, help='random cases per test')
a = ap.parse_args()

sym = {}
for line in open(a.sym):
    mm = re.match(r'(\S+): EQU 0x([0-9A-Fa-f]+)', line)
    if mm:
        sym[mm.group(1)] = int(mm.group(2), 16)
S, NL, VH, BG = sym['SCREEN'], sym['NLINES'], sym['VIEWH'], sym['BG']
SSIZE = NL * 32

m = z80.Z80Machine()
m.set_memory_block(0x4009, open(a.p, 'rb').read())
rnd = random.Random(81)
if a.rom:
    m.set_memory_block(0, open(a.rom, 'rb').read()[:8192])
else:
    m.set_memory_block(0x1E00, bytes(rnd.randrange(256) for _ in range(512)))
TRAP = 0x3FF0
m.memory[TRAP] = 0x76
m.set_breakpoint(TRAP)

# bytes a call may change outside the screen: GFX work/SMC bytes and stack
ALLOWED = set(range(sym['STACKTOP'] - 64, sym['STACKTOP']))
ALLOWED |= set(range(sym['CX0'], sym['OY1'] + 2))
for lab in ('YS', 'YSH', 'YADD', 'CLIP.bnd', 'FYS', 'FYH', 'FDX',
            'LINE.fj', 'CLRBOX.ent', 'OPM1', 'OPM2', 'OPM3', 'OPC2', 'CPL1', 'CPL2',
            'CPL3', 'CPL4', 'CPL5', 'OPM4', 'JRY'):
    ALLOWED |= set(range(sym[lab], sym[lab] + 3))
LOW = (0x4009, S)

def mem(lo, hi):
    return bytes(m.memory[i] for i in range(lo, hi))

def call(label, guard=True, **regs):
    before = mem(*LOW) if guard else None
    for r, v in regs.items():
        setattr(m, r, v)
    m.iy, m.ix = 0x4000, 0x1234
    m.sp = sym['STACKTOP'] - 2
    m.memory[m.sp], m.memory[m.sp + 1] = TRAP & 0xFF, TRAP >> 8
    m.pc = sym[label]
    t = 0
    while m.pc != TRAP and t < 2_000_000:
        m.ticks_to_stop = 100_000
        m.run()
        t += 100_000 - m.ticks_to_stop
    assert m.pc == TRAP and m.ix == 0x1234 and m.iy == 0x4000, label
    if guard:
        after = mem(*LOW)
        bad = [LOW[0] + i for i in range(len(after)) if after[i] != before[i]
               and LOW[0] + i not in ALLOWED]
        assert not bad, f"{label} wrote outside the screen at {bad[:5]}"
    return t - 10                                   # minus the RET to the trap

def screen():
    return bytearray(mem(S, S + SSIZE))

def fill(byte=BG):
    m.set_memory_block(S, bytes([byte]) * SSIZE)

def blank():
    return [BG] * SSIZE

MODES = ('GM_INK', 'GM_PAPER', 'GM_EOR')
INK = 0xFF ^ BG                                     # ink bits
mode = 'GM_EOR'
def setmode(md):
    global mode
    mode = md
    call('GMODE', a=sym[md])

def xor_px(scr, x, y):                              # apply the current mode
    i, b = y * 32 + (x >> 3), 0x80 >> (x & 7)
    if mode == 'GM_EOR':
        scr[i] ^= b
    else:
        v = INK if mode == 'GM_INK' else BG
        scr[i] = (scr[i] & ~b & 0xFF) | (v & b)

def junkscr():
    j = bytes(rnd.randrange(256) for _ in range(SSIZE))
    m.set_memory_block(S, j)
    return bytearray(j)

def model_line(scr, x0, y0, x1, y1):
    """Bresenham exactly as LINE (and the prototype / gen.py)."""
    if x1 < x0:
        x0, y0, x1, y1 = x1, y1, x0, y0
    dx, dy, sy = x1 - x0, abs(y1 - y0), 1 if y1 >= y0 else -1
    x, y = x0, y0
    if dx >= dy:
        err = dx // 2
        for _ in range(dx + 1):
            xor_px(scr, x, y)
            x += 1
            err -= dy
            if err < 0:
                err += dx
                y += sy
    else:
        err = dy // 2
        for _ in range(dy + 1):
            xor_px(scr, x, y)
            y += sy
            err -= dx
            if err < 0:
                err += dy
                x += 1

fails, times = 0, {}
def check(name, ok, t, args):
    global fails
    times.setdefault(name, []).append(t)
    if not ok:
        fails += 1
        if fails < 20:
            print(f"FAIL {name}{args}")

def rpt():
    return rnd.randrange(256), rnd.randrange(NL)

# ---- LINE / PLOT / HSPAN in all three modes ----------------------------------
lcases = [(128, 70, 128 + dx, 70 + dy) for dx in (-60, -25, -7, 0, 7, 25, 60)
          for dy in (-60, -25, -7, -2, 0, 2, 7, 25, 60)]
lcases += [(0, 0, 255, NL - 1), (255, 0, 0, NL - 1), (0, 5, 255, 5), (7, 0, 7, NL - 1),
           (0, 0, 255, 0), (3, 3, 3, 3), (0, 9, 255, 30), (255, 140, 0, 100), (6, 1, 9, 2)]
lcases += [rpt() + rpt() for _ in range(a.n)]
lcases += [(x, y, x + rnd.randint(0, 255 - x), min(NL - 1, max(0, y + rnd.randint(-20, 20))))
           for x, y in (rpt() for _ in range(a.n))]           # many shallow ones
hcases = [(0, 255), (0, 0), (255, 255), (7, 8), (8, 15), (3, 5), (250, 3)]
hcases += [(rnd.randrange(256), rnd.randrange(256)) for _ in range(a.n)]
for md in MODES:
    setmode(md)
    tag = md[3:].lower()
    for c in lcases[:len(lcases) // (1 if md == 'GM_INK' else 3)]:
        want = junkscr()
        t = call('LINE', b=c[0], c=c[1], d=c[2], e=c[3])
        model_line(want, *c)
        check('LINE ' + tag, screen() == want, t, c)
    for _ in range(a.n // 4):
        x, y = rpt()
        want = junkscr()
        t = call('PLOT', b=x, c=y)
        xor_px(want, x, y)
        check('PLOT ' + tag, screen() == want, t, (x, y))
    for x0, x1 in hcases[:len(hcases) // (1 if md == 'GM_INK' else 3)]:
        y = rnd.randrange(NL)
        want = junkscr()
        t = call('HSPAN', b=x0, d=x1, c=y)
        for x in range(min(x0, x1), max(x0, x1) + 1):
            xor_px(want, x, y)
        check('HSPAN ' + tag, screen() == want, t, (x0, x1, y))

blankscr = bytearray(blank())
for c in lcases:                                    # EOR twice, ink then paper: blank
    fill()
    setmode('GM_EOR')
    call('LINE', b=c[0], c=c[1], d=c[2], e=c[3])
    t = call('LINE', b=c[2], c=c[3], d=c[0], e=c[1])
    check('LINE eor twice', screen() == blankscr, t, c)
    setmode('GM_INK')
    call('LINE', b=c[0], c=c[1], d=c[2], e=c[3])
    setmode('GM_PAPER')
    t = call('LINE', b=c[2], c=c[3], d=c[0], e=c[1])
    check('LINE ink+paper', screen() == blankscr, t, c)
setmode('GM_INK')

# ---- CLRBOX: exact, nothing outside the box ------------------------------------
bcases = [(0, 255, 0, NL - 1), (0, 255, 0, VH - 1), (0, 7, 0, 0), (248, 255, NL - 1, NL - 1),
          (64, 127, 40, 87), (3, 250, 7, 9), (0, 255, 7, 8)]
for _ in range(a.n // 4):
    x0, x1 = sorted((rnd.randrange(256), rnd.randrange(256)))
    y0, y1 = sorted((rnd.randrange(NL), rnd.randrange(NL)))
    bcases.append((x0, x1, y0, y1))
for x0, x1, y0, y1 in bcases:
    want = junkscr()
    t = call('CLRBOX', b=x0, d=x1, c=y0, e=y1)
    for y in range(y0, y1 + 1):
        for xb in range(x0 >> 3, (x1 >> 3) + 1):
            want[y * 32 + xb] = BG
    check('CLRBOX', screen() == want, t, (x0, x1, y0, y1))

# ---- CLRLINES -----------------------------------------------------------------
for first, n in [(0, NL), (0, 1), (NL - 1, 1), (0, VH)] + [
        (f, rnd.randint(1, NL - f)) for f in (rnd.randrange(NL) for _ in range(50))]:
    junk = bytes(rnd.randrange(256) for _ in range(SSIZE))
    m.set_memory_block(S, junk)
    t = call('CLRLINES', a=n, c=first)
    want = bytearray(junk)
    want[first * 32:(first + n) * 32] = bytes([BG]) * (n * 32)
    check('CLRLINES', screen() == want, t, (first, n))

# ---- PCHAR / PSTR -------------------------------------------------------------
font = mem(0x1E00, 0x2000)
for _ in range(a.n // 4):
    code = rnd.randrange(64) | rnd.choice((0, 128))
    col, y = rnd.randrange(32), rnd.randrange(NL - 7)
    junk = bytes(rnd.randrange(256) for _ in range(SSIZE))
    m.set_memory_block(S, junk)
    addr = S + y * 32 + col
    t = call('PCHAR', a=code, hl=addr)
    want = bytearray(junk)
    for r in range(8):
        g = font[(code & 63) * 8 + r] ^ (0xFF if code & 128 else 0)
        want[(y + r) * 32 + col] ^= g
    check('PCHAR', screen() == want and m.hl == addr + 1, t, (code, col, y))

# ---- CLIP / LINE16 -----------------------------------------------------------
def exact_clip(x0, y0, x1, y1):
    """Liang-Barsky on [0,255] x [0,VH-1]; None if nothing visible."""
    t0, t1, dx, dy = 0.0, 1.0, x1 - x0, y1 - y0
    for p, q in ((-dx, x0), (dx, 255 - x0), (-dy, y0), (dy, VH - 1 - y0)):
        if p == 0:
            if q < 0:
                return None
        else:
            r = q / p
            if p < 0:
                t0 = max(t0, r)
            else:
                t1 = min(t1, r)
    if t0 > t1:
        return None
    return (x0 + t0 * dx, y0 + t0 * dy), (x0 + t1 * dx, y0 + t1 * dy)

def dist_seg(p, a_, b_):
    (px, py), (ax, ay), (bx, by) = p, a_, b_
    vx, vy = bx - ax, by - ay
    ll = vx * vx + vy * vy
    u = 0 if ll == 0 else max(0, min(1, ((px - ax) * vx + (py - ay) * vy) / ll))
    return math.hypot(px - (ax + u * vx), py - (ay + u * vy))

def w16(lab, v):
    v &= 0xFFFF
    m.memory[sym[lab]], m.memory[sym[lab] + 1] = v & 255, v >> 8

R = 16383
def rc(span):
    return rnd.randint(max(-R - 1, -span), min(R, span + 255))
cases = [(-3000, 20, 4000, 110), (-16384, -16384, 16383, 16383), (-1, -1, 256, VH),
         (-50, -50, -10, 500), (0, 0, 255, VH - 1), (-16384, 64, 16383, 64),
         (128, -16384, 128, 16383), (-1, 0, 0, -1), (300, -1, -1, 300)]
for span in (40, 400, 20000):
    cases += [(rc(span), rc(span), rc(span), rc(span)) for _ in range(a.n // 2)]
for _ in range(a.n):                                # lines grazing the corners
    cx, cy = rnd.choice((0, 255)), rnd.choice((0, VH - 1))
    px_, py_ = cx + rnd.uniform(-3, 3), cy + rnd.uniform(-3, 3)
    ang, l0, l1 = rnd.uniform(0, math.pi), rnd.uniform(5, 3000), rnd.uniform(5, 3000)
    cases.append((round(px_ - l0 * math.cos(ang)), round(py_ - l0 * math.sin(ang)),
                  round(px_ + l1 * math.cos(ang)), round(py_ + l1 * math.sin(ang))))
worst = 0
for c in cases:
    for lab, v in zip(('CX0', 'CY0', 'CX1', 'CY1'), c):
        w16(lab, v)
    t = call('CLIP')
    ex = exact_clip(*c)
    if m.f & 1:                                     # rejected: nothing (or a
        ok = ex is None or math.dist(*ex) <= 2.0    # corner sliver) visible
    else:                                           # accepted: ends inside, on the
        p = [(m.b, m.c), (m.d, m.e)]                # line, covering the visible part
        d = max(dist_seg(q, c[:2], c[2:]) for q in p)
        if ex is not None:                          # two-way (Hausdorff) distance
            d = max(d, max(dist_seg(e_, *p) for e_ in ex))
        worst = max(worst, d)
        ok = all(0 <= y < VH for _, y in p) and d <= 1.5
    check('CLIP', ok, t, c)
print(f"CLIP: worst distance {worst:.2f} px between drawn and exactly clipped segment")

for c in cases[:300]:                               # LINE16: EOR twice, ink + paper
    for pair in (('GM_EOR', 'GM_EOR'), ('GM_INK', 'GM_PAPER')):
        fill()
        for md in pair:
            setmode(md)
            for lab, v in zip(('CX0', 'CY0', 'CX1', 'CY1'), c):
                w16(lab, v)
            t = call('LINE16')
        check('LINE16 ' + pair[1][3:].lower(), screen() == bytearray(blank()), t, c)
setmode('GM_INK')

# ---- test card: CARD twice leaves the screen blank -------------------------
call('CLS')
t_card = call('CARD')
mode = 'GM_EOR'                                     # CARD selects EOR itself
card = screen()
call('CARD')
check('CARD twice', screen() == bytearray(blank()), t_card, ())

# ---- DRAWBUF: everything follows it, into a second buffer --------------------
# SCREEN_B once the 32K map defines it (F4); until then any page-aligned
# buffer clear of SCREEN.  Never the same as SCREEN, or the test proves nothing.
S0 = S
m.set_memory_block(S0, bytes([0x5A]) * SSIZE)       # marker: must stay as is
S = sym.get('SCREEN_B', 0x9200 if S0 == 0x8000 else 0x8000)
assert S & 0xFF == 0 and abs(S - S0) >= SSIZE, f"bad second buffer {S:04X}"
m.memory[sym['DRAWBUF']] = S >> 8
setmode('GM_INK')
for c in [rpt() + rpt() for _ in range(a.n // 4)]:
    want = junkscr()
    t = call('LINE', b=c[0], c=c[1], d=c[2], e=c[3])
    model_line(want, *c)
    check('LINE @DRAWBUF', screen() == want, t, c)
call('CLRBOX', b=0, d=255, c=0, e=NL - 1)
check('CLRBOX @DRAWBUF', screen() == bytearray(blank()), 0, ())
fill()
setmode('GM_EOR')
call('HSPAN', b=3, d=200, c=NL - 1)
want = bytearray(blank())
for x in range(3, 201):
    xor_px(want, x, NL - 1)
check('HSPAN @DRAWBUF', screen() == want, 0, ())
call('CLS')
call('CARD')
check('CARD @DRAWBUF', screen() == card, 0, ())
check('SCREEN untouched', mem(S0, S0 + SSIZE) == bytes([0x5A]) * SSIZE, 0, ())
setmode('GM_INK')
S = S0
m.memory[sym['DRAWBUF']] = S >> 8

# ---- timings -----------------------------------------------------------------
print(f"\n{'routine':12} {'cases':>6} {'min T':>7} {'mean T':>7} {'max T':>7}")
for k, v in times.items():
    print(f"{k:12} {len(v):6} {min(v):7} {sum(v)/len(v):7.0f} {max(v):7}")
print("\n100-pixel lines, ink mode (T-states, incl. setup, excl. CALL):")
for name, c in [('horizontal', (0, 10, 99, 10)), ('dx 99 dy 10', (0, 0, 99, 10)),
                ('dx 99 dy 20', (0, 20, 99, 0)), ('dx 99 dy 32', (0, 0, 99, 32)),
                ('dx 99 dy 41', (0, 0, 99, 41)), ('45 degrees', (0, 0, 99, 99)),
                ('dx 41 dy 99', (0, 0, 41, 99)), ('vertical', (10, 0, 10, 99))]:
    fill()
    t = call('LINE', b=c[0], c=c[1], d=c[2], e=c[3])
    print(f"  {name:12} {t:6} T  ({t / 100:.0f} T/pixel)")
fill()
print(f"  PLOT         {call('PLOT', b=5, c=5):6} T")
print(f"  HSPAN 0-99   {call('HSPAN', b=0, d=99, c=5):6} T")
print(f"  CLRBOX 64x48 {call('CLRBOX', b=64, d=127, c=40, e=87):6} T")
print(f"  CLRBOX view  {call('CLRBOX', b=0, d=255, c=0, e=VH - 1):6} T  (256 x {VH})")
print(f"  CLRLINES all {call('CLRLINES', a=NL, c=0):6} T  ({NL} lines)")
print(f"  CARD         {t_card:6} T")

if a.png:
    from PIL import Image, ImageDraw, ImageFont
    scr = card
    if not a.rom:                                   # redraw text with a stand-in font
        chars = ' ' + ' ' * 10 + '"#$:?()><=+-*/;,.' + '0123456789' + 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'
        f = ImageFont.load_default()
        glyphs = []
        for ch in chars[:64]:
            im = Image.new('1', (8, 8), 0)
            ImageDraw.Draw(im).text((1, -2), ch, fill=1, font=f)
            glyphs += [sum(im.getpixel((x, y)) << (7 - x) for x in range(8)) for y in range(8)]
        m.set_memory_block(0x1E00, bytes(glyphs))
        call('CLS')
        call('CARD')
        scr = screen()
    img = Image.new('1', (256, NL))
    px = img.load()
    for y in range(NL):
        for x in range(256):
            px[x, y] = 0 if scr[y * 32 + (x >> 3)] & (0x80 >> (x & 7)) else 1
    img.resize((512, NL * 2), Image.NEAREST).save(a.png)
    print(f"wrote {a.png}" + ('' if a.rom else ' (stand-in font: no --rom)'))

print("ALL PASS" if not fails else f"{fails} FAILURES")
sys.exit(1 if fails else 0)
