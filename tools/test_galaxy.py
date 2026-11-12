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
Usage: test_galaxy.py [--p build/test.p] [--sym build/test.sym]
                      [--png build/galaxy.png] [--rom zx81.rom] [-n 48]"""
import argparse, math, os, random, re, sys
import _vendorpath  # noqa: F401  (prebuilt z80 if not installed)
import z80
import z81                      # T1: shared loader (.P + test extension)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mktext

ap = argparse.ArgumentParser()
ap.add_argument('--p', default='build/test.p')
ap.add_argument('--sym', default='build/test.sym')
ap.add_argument('--png')
ap.add_argument('--scom', help="scom32.asm: also check the glyphs against exp/x3/fonts.py's")
ap.add_argument('-n', type=int, default=48, help='data screens and charts to check')
a = ap.parse_args()

S = z81.symbols(a.sym)
NL, VH, BG = S['NLINES'], S['VIEWH'], S['BG']
SCR = (S['SCREEN'], S['SCREEN_B'])
WS = S['GALWS']

m = z80.Z80Machine()
z81.load(m, a.p, S)
rnd = random.Random(9)
import fontdata
TRAP = 0x3FF0
m.memory[TRAP] = 0x76
m.set_breakpoint(TRAP)
m.set_input_callback(lambda port: 0xFF)

def mem(lo, hi): return bytes(m.memory[lo:hi])
def setbuf(b): m.memory[S['DRAWBUF']] = SCR[b] >> 8
ALLOWED = set(range(WS, WS + S['GALWSZ'])) | set(range(S['STACKTOP'] - 64, S['STACKTOP']))
ALLOWED |= set(range(S['CLIST'], S['CLIST'] + 7 * 21)) | set(range(S['TOKIX'], S['TOKIX'] + 256))
ALLOWED |= set(range(S['SINTAB'], S['SINTAB'] + 256)) | set(range(S['FSML'], S['FSML'] + 250))  # S1: MKSQ builds them
for mod in ('GFX', 'MATHS', 'GALAXY'):  # SMC (GMODE, DRAWG, chart masks), work bytes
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
    view = range(SCR[buf], SCR[buf] + NL * 32)      # P2e: screens are full-screen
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
starts, ad = [], S['TOKTAB']
for i in range(len(mktext.TOKENS)):
    starts.append(ad)
    while m.memory[ad] != mktext.END: ad += 1
    ad += 1
check('TOKIX', [m.memory[S['TOKIX'] + 2 * i] | m.memory[S['TOKIX'] + 2 * i + 1] << 8
                for i in range(len(starts))] == starts)
check('pairs', mem(S['PAIRS'], S['PAIRS'] + 64) == bytes(mktext.pairbytes()))

# ---- 4. fonts ------------------------------------------------------------------
gf0, idx, fs = mktext.fontbytes()
check('GF0', S['GF0'] == gf0)
check('no MSX table', 'FMSX' not in S and 'MCHR' not in S)
fp = mktext.fontpack()                  # S1: packed in the .P, built by MKSQ (MKFNT)
check('FPACK', [m.memory[S['FPACK'] + 2 * i] | m.memory[S['FPACK'] + 2 * i + 1] << 8 for i in range(len(fp))] == fp)
check('FSML (MKFNT)', mem(S['FSML'], S['FSML'] + 5 * len(idx)) == bytes(mktext.fontrows()))
check('FSML glyphs', all(mem(S['FSML'] + 5 * c, S['FSML'] + 5 * c + 5) == bytes(fs[5 * idx[c]:5 * idx[c] + 5])
                         for c in range(len(idx)) if idx[c]))
if a.scom:                          # the glyphs as X3 showed them
    sys.argv = ['fonts.py', a.scom]
    x3 = open('exp/x3/fonts.py').read()
    x3 = x3[:x3.index("def text(")]
    ns = {'re': re, 'sys': sys}
    exec(x3[x3.index('asm = open'):].replace("asm = open(sys.argv[1]).read()", f"asm = open({a.scom!r}).read()"),
         ns)
    for k, c in enumerate(mktext.glyphs()):
        if c in ns['SMALL']:     # ('>' came later, with F10)
            check(f'X3 small {c}', fs[5 * k:5 * k + 5] == ns['SMALL'][c])

# ---- 5. screens: pixel models --------------------------------------------------
ZX = mktext.ZX
def blank(): return [[0] * 256 for _ in range(VH)]
MX, MY = S['TXMX'], S['TXMY']       # text margins
def text(px, col, row, s):          # 4x5, 64 columns, 6-line rows; \v = NL2 (8 lines)
    y = 6 * row + MY
    for ch in s:
        if ch in '\n\v':
            col, y = 0, y + (8 if ch == '\v' else 6)
            continue
        small(px, col, y, ch, MX)
        col += 1
        assert col <= 64, s
def small(px, cell, y, s, dx=0):    # 4x5 in 4-pixel cells (SCHR)
    for ch in s:
        if ch != ' ':
            for yy, b in enumerate(fontdata.SMALL[ch]):
                for xx in range(3):
                    if b & (0x80 >> xx):
                        px[y + yy][cell * 4 + dx + xx] ^= 1
        cell += 1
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
SGLY = {tuple(g): c for c, g in fontdata.SMALL.items() if c in mktext.glyphs()}
DATAY = [y + S['TXMY'] for y in (0, 12, 24, 32, 40, 48, 56, 64, 72)]   # data screen lines (NL2: 8 apart)
def ocr(buf, ys=DATAY):             # read 4x5 text back from the screen
    lines = []
    for top in ys:
        s = ''
        for col in range(64):
            g = []
            for y in range(5):
                v = 0
                for k in range(3):
                    x = 4 * col + S['TXMX'] + k
                    if (m.memory[SCR[buf] + (top + y) * 32 + (x >> 3)] ^ BG) & (0x80 >> (x & 7)):
                        v |= 0x80 >> k
                g.append(v)
            s += ' ' if not any(g) else SGLY.get(tuple(g), '#')
        lines.append(s.rstrip())
    return lines

def data_text(n, cur):
    g, d = G[n], dist(G[n], G[cur])
    return (f"DATA ON {g['name']}\n\nDISTANCE: {d // 10}.{d % 10} LIGHT YEARS\n\n"
            f"ECONOMY: {ECO[g['eco']]}\vGOVERNMENT: {GOV[g['gov']]}\v"
            f"TECH.LEVEL: {g['tech'] + 1}\vPOPULATION: {g['pop'] // 10}.{g['pop'] % 10} BILLION\v"
            f"({g['species']})\vGROSS PRODUCTIVITY: {g['prod']} M CR\v"
            f"AVERAGE RADIUS: {g['rad']} KM")

def chart_model(cur):
    px = blank()
    span(px, 0, 255, 9)
    text(px, 0, 0, 'SHORT RANGE CHART')
    c, L = G[cur], []
    for g in G:                     # pass 1: stars
        dx, dy = g['x'] - c['x'], g['y'] - c['y']
        if not (-32 <= dx <= 31 and -24 <= dy <= 21):
            continue
        x, y = 128 + 4 * dx, S['CHCY'] + 2 * dy
        span(px, x, x + 1, y)
        span(px, x, x + 1, y + 1)
        L.append((x, y, g))
    for x, y, g in L:               # pass 2: names where the screen is empty
        d, e = 2 * len(g['pairs']), x >> 2
        a = e + 1 if e + 1 + d <= 63 else e - d
        for t in (y - 2, y + 4, y - 8):
            if 11 <= t <= 106 and not any(px[r][a * 4 + k] for r in range(t - 1, t + 6)
                                          for k in range(4 * d)):
                small(px, a, t, g['name'])
                break
    return tobytes(px)

LAVE = ['DATA ON LAVE', '', 'DISTANCE: 0.0 LIGHT YEARS', '', 'ECONOMY: RICH AGRICULTURAL',
        'GOVERNMENT: DICTATORSHIP', 'TECH.LEVEL: 5', 'POPULATION: 2.5 BILLION',
        '(HUMAN COLONIALS)', 'GROSS PRODUCTIVITY: 7000 M CR', 'AVERAGE RADIUS: 4116 KM']
check('Lave text model', data_text(7, 7).replace('\v', '\n').split('\n') == LAVE)

td, tc = [], []
cases = [(7, 7, 0), (7, 7, 1)] + [(rnd.randrange(256), rnd.randrange(256), rnd.randrange(2))
                                  for _ in range(a.n)]
cases += [(n, 7, 0) for n in range(256) if len(G[n]['species']) == 30][:4]   # longest lines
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
    if (n, cur) == (7, 7):
        r = ocr(b)
        check('Lave screen read back', r == [l for l in LAVE if l], r)
curs = [7, 0, 255] + [rnd.randrange(256) for _ in range(max(1, a.n // 4))]
for k, cur in enumerate(curs):
    call('SETCUR', a=cur)
    tc.append(call('CHART', buf=k & 1))
    check(f'CHART round {cur}', mem(SCR[k & 1], SCR[k & 1] + VH * 32) == chart_model(cur))

# ---- 6. timing and picture ----------------------------------------------------
print(f"GNEXT {sum(tn) / len(tn):,.0f} T mean (max {max(tn):,});  GSYS 0 / 7 / 255: "
      f"{tg[0]:,} / {tg[7]:,} / {tg[255]:,} T")
print(f"DATA {sum(td) / len(td):,.0f} T mean (max {max(td):,});  CHART {sum(tc) / len(tc):,.0f} T mean"
      f" (max {max(tc):,})  [{len(cases)} data screens, {len(curs)} charts]")
if a.png:
    from PIL import Image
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
