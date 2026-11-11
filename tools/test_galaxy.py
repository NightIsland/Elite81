#!/usr/bin/env python3
"""F9 tests: galaxy generation and token text in the Z80 emulator.

An independent Python model of Elite's galaxy 1 (seed twisting, system data,
names from pairs, species, productivity, radius, distance as TT111) is
checked against values known from Elite (system order, Lave's data screen,
well-known names); GNEXT/GSYS bit-exact against it for all 256 systems
(seeds, record, name); the token table decodes to tools/mktext.py's text;
DATA screens and CHARTs pixel-exact against a model (stand-in font with
unique glyphs, so the data screen is also read back as text and compared
with Elite's own wording); both buffers; no writes outside GALWS, the view
of DRAWBUF, SMC/work bytes and the stack; T-states; a PNG.
Usage: test_galaxy.py [--p build/elite81.p] [--sym build/elite81.sym]
                      [--png build/galaxy.png] [--rom zx81.rom] [-n 48]"""
import argparse, math, os, random, re, sys
import _vendorpath  # noqa: F401  (prebuilt z80 if not installed)
import z80
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mktext

ap = argparse.ArgumentParser()
ap.add_argument('--p', default='build/elite81.p')
ap.add_argument('--sym', default='build/elite81.sym')
ap.add_argument('--png')
ap.add_argument('--rom')
ap.add_argument('-n', type=int, default=48, help='data screens and charts to check')
a = ap.parse_args()

S = {}
for line in open(a.sym):
    mm = re.match(r'(\S+): EQU 0x([0-9A-Fa-f]+)', line)
    if mm:
        S[mm.group(1)] = int(mm.group(2), 16)
NL, VH, BG = S['NLINES'], S['VIEWH'], S['BG']
SCR = (S['SCREEN'], S['SCREEN_B'])
WS = S['GALWS']

m = z80.Z80Machine()
m.set_memory_block(0x4009, open(a.p, 'rb').read())
rnd = random.Random(9)
while True:                     # stand-in font: char 0 blank, all glyphs distinct
    FONT = bytes(8) + bytes(rnd.randrange(256) for _ in range(504))
    if len({FONT[i * 8:i * 8 + 8] for i in range(64)}) == 64:
        break
if a.rom:
    FONT = open(a.rom, 'rb').read()[0x1E00:0x2000]
m.set_memory_block(0x1E00, FONT)
GLYPH = {FONT[i * 8:i * 8 + 8]: i for i in range(64)}
TRAP = 0x3FF0
m.memory[TRAP] = 0x76
m.set_breakpoint(TRAP)
m.set_input_callback(lambda port: 0xFF)

def mem(lo, hi): return bytes(m.memory[lo:hi])
def setbuf(b): m.memory[S['DRAWBUF']] = SCR[b] >> 8
ALLOWED = set(range(WS, WS + S['GALWSZ'])) | set(range(S['STACKTOP'] - 64, S['STACKTOP']))
for mod in ('GFX', 'MATHS'):            # SMC (GMODE), CLIP/multiply work bytes
    ALLOWED |= set(range(S[mod + '_START'], S[mod + '_END']))
LOW = (0x4009, 0xC000)

fails = 0
def check(name, ok, info=''):
    global fails
    if not ok:
        fails += 1
        if fails <= 25:
            print(f"FAIL {name} {info}")

def call(label, buf=0, **regs):
    """Run a routine drawing into buffer buf; returns T-states."""
    setbuf(buf)
    before = mem(*LOW)
    for r, v in regs.items():
        setattr(m, r, v)
    m.iy, m.ix = 0x4000, 0x1234
    m.sp = S['STACKTOP'] - 2
    m.memory[m.sp], m.memory[m.sp + 1] = TRAP & 0xFF, TRAP >> 8
    m.pc = S[label]
    t = 0
    while m.pc != TRAP and t < 50_000_000:
        m.ticks_to_stop = 200_000
        m.run()
        t += 200_000 - m.ticks_to_stop
    assert m.pc == TRAP and m.ix == 0x1234 and m.iy == 0x4000, label
    after = mem(*LOW)
    view = range(SCR[buf], SCR[buf] + VH * 32)
    bad = [LOW[0] + i for i in range(len(after)) if after[i] != before[i]
           and LOW[0] + i not in ALLOWED and LOW[0] + i not in view]
    check(f'{label} writes', not bad, [hex(x) for x in bad[:6]])
    return t - 10

# ---- independent model of Elite's galaxy 1 ------------------------------------
PAIRS = "..LEXEGEZACEBISOUSESARMAINDIREA.ERATENBERALAVETIEDORQUANTEISRION"
ECO = ['RICH INDUSTRIAL', 'AVERAGE INDUSTRIAL', 'POOR INDUSTRIAL', 'MAINLY INDUSTRIAL',
       'MAINLY AGRICULTURAL', 'RICH AGRICULTURAL', 'AVERAGE AGRICULTURAL', 'POOR AGRICULTURAL']
GOV = ['ANARCHY', 'FEUDAL', 'MULTI-GOVERNMENT', 'DICTATORSHIP', 'COMMUNIST',
       'CONFEDERACY', 'DEMOCRACY', 'CORPORATE STATE']
A1, A2 = ['LARGE', 'FIERCE', 'SMALL'], ['GREEN', 'RED', 'YELLOW', 'BLUE', 'BLACK', 'HARMLESS']
A3 = ['SLIMY', 'BUG-EYED', 'HORNED', 'BONY', 'FAT', 'FURRY']
SPC = ['RODENT', 'FROG', 'LIZARD', 'LOBSTER', 'BIRD', 'HUMANOID', 'FELINE', 'INSECT']

def galaxy():
    s = [0x5A4A, 0x0248, 0xB753]
    def twist():
        s[:] = [s[1], s[2], (s[0] + s[1] + s[2]) & 0xFFFF]
    out = []
    for _ in range(256):
        w0, w1, w2 = s
        d = dict(seeds=bytes([w0 & 255, w0 >> 8, w1 & 255, w1 >> 8, w2 & 255, w2 >> 8]))
        d['x'], d['y'] = w1 >> 8, w0 >> 8
        gov = (w1 >> 3) & 7
        eco = (w0 >> 8) & 7 | (2 if gov <= 1 else 0)
        tech = ((w1 >> 8) & 3) + (eco ^ 7) + (gov >> 1) + (gov & 1)
        pop = 4 * tech + eco + gov + 1
        d.update(gov=gov, eco=eco, tech=tech, pop=pop,
                 prod=((eco ^ 7) + 3) * (gov + 4) * pop * 8,
                 rad=256 * (((w2 >> 8) & 15) + 11) + d['x'])
        if not w2 & 0x80:
            d['species'] = 'HUMAN COLONIALS'
        else:
            h, w = w2 >> 8, []
            if (h >> 2) & 7 < 3: w.append(A1[(h >> 2) & 7])
            if h >> 5 < 6: w.append(A2[h >> 5])
            c = ((w0 >> 8) ^ (w1 >> 8)) & 7
            if c < 6: w.append(A3[c])
            w.append(SPC[(c + (h & 3)) & 7] + 'S')
            d['species'] = ' '.join(w)
        pr = []
        for _ in range(4):
            pr.append((s[2] >> 8) & 31)
            twist()
        pr = [p for p in pr[:4 if w0 & 64 else 3] if p]
        d['pairs'] = pr
        d['name'] = ''.join(PAIRS[2 * p:2 * p + 2] for p in pr).replace('.', '')
        out.append(d)
    return out

G = galaxy()
def dist(a, b):                 # 0.1 LY, Elite TT111 (16-bit sum, high byte capped)
    dx, dy = abs(a['x'] - b['x']), abs(a['y'] - b['y']) >> 1
    q = dx * dx + dy * dy
    if q > 0xFFFF:
        q = (q & 0xFF) | 0xFF00
    return 4 * math.isqrt(q)

# ---- 1. the model against Elite ------------------------------------------------
FIRST = ['TIBEDIED', 'QUBE', 'LELEER', 'BIARGE', 'XEQUERIN', 'TIRAOR', 'RABEDIRA', 'LAVE',
         'ZAATXE', 'DIUSREZA', 'TEAATIS', 'RIINUS']
check('first names', [g['name'] for g in G[:12]] == FIRST, [g['name'] for g in G[:12]])
for nm in ('DISO', 'LEESTI', 'RIEDQUAT', 'ZAONCE', 'REORTE', 'ORERVE'):
    check('known system ' + nm, any(g['name'] == nm for g in G))
L = G[7]
check('Lave', (L['x'], L['y'], L['eco'], L['gov'], L['tech'] + 1, L['pop'], L['prod'], L['rad'],
               L['species']) == (20, 173, 5, 3, 5, 25, 7000, 4116, 'HUMAN COLONIALS'), L)

ALLOWED |= set(range(S['SQLO'], S['SQLO'] + 512))
call('MKSQ')                    # quarter squares for MULS (the game's INIT does this)

# ---- 2. GNEXT / GSYS bit-exact ------------------------------------------------
def rec():
    r = mem(WS + 12, WS + 29)
    nm = []
    for b in r[12:]:
        if b == mktext.END:
            break
        nm.append(b - 64)
    return r[:6], tuple(r[6:12]), nm
def want(g): return g['seeds'], (g['x'], g['y'], g['gov'], g['eco'], g['tech'], g['pop']), g['pairs']
call('GFIRST')
tn = []
for i in range(256):
    tn.append(call('GNEXT'))
    check(f'GNEXT {i}', rec() == want(G[i]), (rec(), want(G[i])))
tg = {}
for n in (0, 7, 128, 255) + tuple(rnd.randrange(256) for _ in range(8)):
    tg[n] = call('GSYS', a=n)
    check(f'GSYS {n}', rec() == want(G[n]))
call('GINIT')
check('GINIT', mem(WS + 30, WS + 33) == bytes([7, 20, 173]), mem(WS + 30, WS + 33))
for n in (0, 255, 7):
    call('SETCUR', a=n)
    check(f'SETCUR {n}', mem(WS + 30, WS + 33) == bytes([n, G[n]['x'], G[n]['y']]))

# ---- 3. token table round trip -----------------------------------------------
def expand(name_i):
    t = mktext.TOKENS[name_i][1]
    return re.sub(r'\[(\w+)\]', lambda q: expand(mktext.NAMES[q.group(1)]), t)
def decode(addr):
    out = ''
    while True:
        b = m.memory[addr]
        addr += 1
        if b == mktext.END:
            return out
        if b < 64: out += mktext.CHR[b]
        elif b < 96:
            p = mktext.PAIRS[b - 64]
            out += p
        elif b < 128: out += '{' + mktext.CTRL[b - 96] + '}'
        else:
            k, ad = b - 128, S['TOKTAB']
            for _ in range(k):
                while m.memory[ad] != mktext.END: ad += 1
                ad += 1
            out += decode(ad)
ad = S['TOKTAB']
for i in range(len(mktext.TOKENS)):
    check(f'token {i}', decode(ad) == expand(i), (decode(ad), expand(i)))
    while m.memory[ad] != mktext.END: ad += 1
    ad += 1
check('pairs', mem(S['PAIRS'], S['PAIRS'] + 64) == bytes(mktext.pairbytes()))

# ---- 4. screens: pixel models --------------------------------------------------
ZX = mktext.ZX
def blank(): return [[0] * 256 for _ in range(VH)]
def text(px, col, row, s):
    for ch in s:
        if ch == '\n':
            col, row = 0, row + 1
            continue
        g = FONT[ZX[ch] * 8:ZX[ch] * 8 + 8]
        for yy in range(8):
            for xx in range(8):
                if g[yy] & (0x80 >> xx):
                    px[row * 8 + yy][col * 8 + xx] ^= 1
        col += 1
        assert col <= 32, s
def span(px, x0, x1, y):
    for x in range(x0, x1 + 1): px[y][x] = 1
def tobytes(px):
    out = bytearray()
    for row in px:
        for xb in range(32):
            v = 0
            for k in range(8): v |= row[xb * 8 + k] << (7 - k)
            out.append(v ^ BG)
    return bytes(out)
def screen(px, title):
    span(px, 0, 255, 9)
    text(px, 0, 0, title)
def ocr(buf):
    lines = []
    for row in range(VH // 8):
        s = ''
        for col in range(32):
            g = bytes((m.memory[SCR[buf] + (row * 8 + y) * 32 + col] ^ BG) for y in range(8))
            s += mktext.CHR[GLYPH[g]] if g in GLYPH else '#'
        lines.append(s.rstrip())
    return lines

def data_text(n, cur):
    g, d = G[n], dist(G[n], G[cur])
    return (f"DATA ON {g['name']}\n\nDISTANCE: {d // 10}.{d % 10} LIGHT YEARS\n\n"
            f"ECONOMY: {ECO[g['eco']]}\nGOVERNMENT: {GOV[g['gov']]}\n"
            f"TECH.LEVEL: {g['tech'] + 1}\nPOPULATION: {g['pop'] // 10}.{g['pop'] % 10} BILLION\n"
            f"({g['species']})\nGROSS PRODUCTIVITY: {g['prod']} M CR\n"
            f"AVERAGE RADIUS: {g['rad']} KM")

def chart_model(cur):
    px = blank()
    screen(px, 'SHORT RANGE CHART')
    span_ = [[32, 0] for _ in range(14)]
    span_[1] = [0, 31]
    c = G[cur]
    for g in G:
        dx, dy = g['x'] - c['x'], g['y'] - c['y']
        if not (-32 <= dx <= 31 and -24 <= dy <= 19):
            continue
        x, y = 128 + 4 * dx, S['CHCY'] + 2 * dy
        span(px, x, x + 1, y)
        span(px, x, x + 1, y + 1)
        col = (x >> 3) + 1
        if col >= 25:
            col -= 9
        end = col - 1 + 2 * len(g['pairs'])
        for row in (y >> 3, (y >> 3) + 1, (y >> 3) - 1):
            f, l = span_[row]
            if end < f or l < col:
                span_[row] = [min(f, col), max(l, end)]
                text(px, col, row, g['name'])
                break
    return tobytes(px)

LAVE = ['DATA ON LAVE', '', 'DISTANCE: 0.0 LIGHT YEARS', '', 'ECONOMY: RICH AGRICULTURAL',
        'GOVERNMENT: DICTATORSHIP', 'TECH.LEVEL: 5', 'POPULATION: 2.5 BILLION',
        '(HUMAN COLONIALS)', 'GROSS PRODUCTIVITY: 7000 M CR', 'AVERAGE RADIUS: 4116 KM']
check('Lave text model', data_text(7, 7).split('\n') == LAVE)

td, tc = [], []
cases = [(7, 7, 0), (7, 7, 1)] + [(rnd.randrange(256), rnd.randrange(256), rnd.randrange(2))
                                  for _ in range(a.n)]
cases += [(n, 7, 0) for n in range(256) if len(G[n]['species']) == 30][:4]   # 32-column lines
check('species fit 32 columns', max(len(g['species']) for g in G) <= 30)
for n, cur, b in cases:
    call('SETCUR', a=cur)
    other = mem(SCR[1 - b], SCR[1 - b] + NL * 32)
    td.append(call('DATA', buf=b, a=n))
    px = blank()
    span(px, 0, 255, 9)
    text(px, 0, 0, data_text(n, cur))
    got = mem(SCR[b], SCR[b] + VH * 32)
    check(f'DATA {n} from {cur}', got == tobytes(px), ocr(b)[:12])
    check(f'DATA {n} other buffer', other == mem(SCR[1 - b], SCR[1 - b] + NL * 32))
    if (n, cur) == (7, 7) and not a.rom:
        r = ocr(b)
        check('Lave screen read back', [r[0]] + r[2:11] == [LAVE[0]] + LAVE[2:], r)
curs = [7, 0, 255] + [rnd.randrange(256) for _ in range(max(1, a.n // 4))]
for k, cur in enumerate(curs):
    call('SETCUR', a=cur)
    tc.append(call('CHART', buf=k & 1))
    check(f'CHART round {cur}', mem(SCR[k & 1], SCR[k & 1] + VH * 32) == chart_model(cur))

# ---- 5. timing and picture ----------------------------------------------------
print(f"GNEXT {sum(tn) / len(tn):,.0f} T mean (max {max(tn):,});  GSYS 0 / 7 / 255: "
      f"{tg[0]:,} / {tg[7]:,} / {tg[255]:,} T")
print(f"DATA {sum(td) / len(td):,.0f} T mean (max {max(td):,});  CHART {sum(tc) / len(tc):,.0f} T mean"
      f" (max {max(tc):,})  [{len(cases)} data screens, {len(curs)} charts]")
if a.png:
    from PIL import Image, ImageDraw, ImageFont
    if not a.rom:               # readable stand-in glyphs for the picture
        f, fb = ImageFont.load_default(), bytearray(512)
        for ch, code in ZX.items():
            im = Image.new('1', (8, 8))
            ImageDraw.Draw(im).text((1, -2), ch, font=f, fill=1)
            for y in range(8):
                fb[code * 8 + y] = sum(im.getpixel((x, y)) << (7 - x) for x in range(8))
        m.set_memory_block(0x1E00, bytes(fb))
    call('SETCUR', a=7)
    call('CHART', buf=0)
    call('DATA', buf=1, a=7)
    img = Image.new('1', (512 + 8, VH))
    p = img.load()
    for b in (0, 1):
        for y in range(VH):
            for x in range(256):
                v = m.memory[SCR[b] + y * 32 + (x >> 3)] ^ BG
                p[b * 264 + x, y] = 0 if v & (0x80 >> (x & 7)) else 1
    img.resize((img.width * 2, VH * 2), Image.NEAREST).save(a.png)
    print(f"wrote {a.png}")
print('PASS' if not fails else f'{fails} FAILURES')
sys.exit(1 if fails else 0)
