#!/usr/bin/env python3
"""F10 tests: market and cargo in the Z80 emulator.

An independent Python model of Elite's market (QQ23 table, GVL / TT151:
price = base + (f & mask) + eco*factor, quantity = bq + (f & mask) -
eco*factor, both mod 256, quantity 0 if bit 7 then & 63, no alien items for
sale) is checked against values worked out by hand for Lave; MKMKT bit-exact
against it for all 256 systems at several fluctuation bytes; MINIT; MNUM and
MNUMC (right-aligned numbers, tenths, 32-bit cash) read back from the screen;
MARKET driven by random key sequences (MKEY trapped) against a model of the
trading rules (cash, 20 t hold, 200 per kg/g item, stock, can't-afford) with
the whole screen pixel-exact after every key; MKEY on simulated ports and TV
frames (new press, repeat after 20 frames then every 4); no writes outside
MKTWS, GALWS, the screen, SMC/work bytes and the stack; T-states; a PNG.
Usage: test_market.py [--p build/test.p] [--sym build/test.sym]
                      [--png build/market.png] [--rom zx81.rom] [-n 300]"""
import argparse, os, random, re, sys
import _vendorpath  # noqa: F401
import z80
import z81                      # T1: shared loader (.P + test extension)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mktext, fontdata

ap = argparse.ArgumentParser()
ap.add_argument('--p', default='build/test.p')
ap.add_argument('--sym', default='build/test.sym')
ap.add_argument('--png')
ap.add_argument('--rom')
ap.add_argument('-n', type=int, default=300, help='random keys in the trading test')
a = ap.parse_args()

S = z81.symbols(a.sym)
NL, BG = S['NLINES'], S['BG']
SCR = (S['SCREEN'], S['SCREEN_B'])
WS, GWS = S['MKTWS'], S['GALWS']
CASH, CARGO, MKT, MCUR, MFL = S['CASH'], S['CARGO'], S['MKT'], S['MCUR'], S['MFLUCT']

m = z80.Z80Machine()
z81.load(m, a.p, S)
rnd = random.Random(10)
while True:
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
KEYROWS = {}                    # half-row -> bits down (1 = down)
def port_in(port):
    hi, v = port >> 8, 0
    for r, bits in KEYROWS.items():
        if (~r & 255) & ~hi & 255:
            v |= bits
    return 0xFF ^ v
m.set_input_callback(port_in)

def mem(lo, hi): return bytes(m.memory[lo:hi])
def setbuf(b): m.memory[S['DRAWBUF']] = SCR[b] >> 8
ALLOWED = set(range(WS, WS + S['MKTWSZ'])) | set(range(GWS, GWS + S['GALWSZ'])) \
    | set(range(S['STACKTOP'] - 64, S['STACKTOP'])) | {S['SV_FRAMES']} | set(range(S['SQLO'], S['SQLO'] + 512))
ALLOWED |= set(range(S['TOKIX'], S['TOKIX'] + 2 * S['NTOK']))
ALLOWED |= set(range(S['SINTAB'], S['SINTAB'] + 256)) | set(range(S['FSML'], S['FSML'] + 250))  # S1: MKSQ builds them
for mod in ('GFX', 'MATHS', 'GALAXY', 'MARKET', 'HYPER'):        # SMC (GMODE, DRAWG), work bytes
    ALLOWED |= set(range(S[mod + '_START'], S[mod + '_END']))
LOW = (0x4009, 0xC000)

fails = 0
def check(name, ok, info=''):
    global fails
    if not ok:
        fails += 1
        if fails <= 25:
            print(f"FAIL {name} {info}")

KEYQ = []                       # MARKET test: masks handed out at MKEY
def call(label, buf=0, keys=None, frames=False, **regs):
    """Run a routine; with keys, MKEY is trapped and returns the next mask;
    with frames, FRAMES ticks every 65,000 T.  Returns T-states."""
    setbuf(buf)
    before = mem(*LOW)
    for r, v in regs.items():
        setattr(m, r, v)
    m.iy, m.ix = 0x4000, 0x1234
    m.sp = S['STACKTOP'] - 2
    m.memory[m.sp], m.memory[m.sp + 1] = TRAP & 0xFF, TRAP >> 8
    m.pc = S[label]
    if keys is not None:
        m.set_breakpoint(S['MKEY'])
    t, hook = 0, keys
    while m.pc != TRAP and t < 200_000_000:
        if keys is not None and m.pc == S['MKEY']:
            mask = hook()
            m.a = mask
            m.pc = m.memory[m.sp] | m.memory[m.sp + 1] << 8
            m.sp += 2
            continue
        m.ticks_to_stop = 65_000 if frames else 200_000
        m.run()
        t += (65_000 if frames else 200_000) - m.ticks_to_stop
        if frames and m.ticks_to_stop == 0:
            m.memory[S['SV_FRAMES']] = (m.memory[S['SV_FRAMES']] - 1) & 255
            frames()
    if keys is not None:
        m.clear_breakpoint(S['MKEY'])
    assert m.pc == TRAP and m.ix == 0x1234 and m.iy == 0x4000, label
    after = mem(*LOW)
    scr = range(SCR[buf], SCR[buf] + NL * 32)
    bad = [LOW[0] + i for i in range(len(after)) if after[i] != before[i]
           and LOW[0] + i not in ALLOWED and LOW[0] + i not in scr]
    check(f'{label} writes', not bad, [hex(x) for x in bad[:6]])
    return t

# ---- 1. model -------------------------------------------------------------------
QQ23 = [  # name, base price, factor, unit, base quantity, mask  (Elite QQ23)
    ('FOOD', 19, -2, 'T', 6, 0x01), ('TEXTILES', 20, -1, 'T', 10, 0x03),
    ('RADIOACTIVES', 65, -3, 'T', 2, 0x07), ('SLAVES', 40, -5, 'T', 226, 0x1F),
    ('LIQUOR/WINES', 83, -5, 'T', 251, 0x0F), ('LUXURIES', 196, 8, 'T', 54, 0x03),
    ('NARCOTICS', 235, 29, 'T', 8, 0x78), ('COMPUTERS', 154, 14, 'T', 56, 0x03),
    ('MACHINERY', 117, 6, 'T', 40, 0x07), ('ALLOYS', 78, 1, 'T', 17, 0x1F),
    ('FIREARMS', 124, 13, 'T', 29, 0x07), ('FURS', 176, -9, 'T', 220, 0x3F),
    ('MINERALS', 32, -1, 'T', 53, 0x03), ('GOLD', 97, -1, 'KG', 66, 0x07),
    ('PLATINUM', 171, -2, 'KG', 55, 0x1F), ('GEM-STONES', 45, -1, 'G', 250, 0x0F),
    ('ALIEN ITEMS', 53, 15, 'T', 192, 0x07)]

def market(eco, f):
    out = []
    for i, (_, base, fac, _, bq, mask) in enumerate(QQ23):
        ch, pr = f & mask, eco * fac
        q = (bq + ch - pr) & 255
        q = 0 if q & 128 else q & 63
        out.append(((base + ch + pr) & 255, 0 if i == 16 else q))
    return out

# Lave (rich agricultural, eco 5) at f = 0, by hand: food 19-10 = 9 (3.6 Cr),
# 6+10 = 16 t; textiles 15 (6.0), 15 t; radioactives 50 (20.0), 17 t; slaves
# 15 (6.0), 251 -> 0 t; luxuries 236 (94.4), 14 t; narcotics 235+145 = 124
# (49.6), 8-145 -> 119 -> 55 t; gold 92 (36.8), 71 & 63 = 7 kg; alien items 128 (51.2), none
mk = market(5, 0)
check('Lave by hand', (mk[0], mk[1], mk[2], mk[3], mk[5], mk[6], mk[13], mk[16]) ==
      ((9, 16), (15, 15), (50, 17), (15, 0), (236, 14), (124, 55), (92, 7), (128, 0)), mk)

call('MKSQ')
call('MINIT')
check('MINIT', mem(WS, WS + 22) == bytes([0]) + (1000).to_bytes(4, 'little') + bytes(17)
      and m.memory[MCUR] == 0, mem(WS, WS + 22).hex())

# ---- 2. MKMKT for every system ---------------------------------------------------
call('GFIRST')
tm = []
for i in range(256):
    call('GNEXT')
    eco = m.memory[S['SECO']]
    for f in (0, 255, rnd.randrange(256), rnd.randrange(256)):
        m.memory[MFL] = f
        tm.append(call('MKMKT'))
        got = mem(MKT, MKT + 34)
        want = bytes(b for pq in market(eco, f) for b in pq)
        check(f'MKMKT system {i} f {f}', got == want, (got.hex(), want.hex()))
call('GINIT')                                   # Lave current, SYS = Lave
m.memory[MFL] = 0
call('MKMKT')
check('MKMKT Lave f 0', mem(MKT, MKT + 34) == bytes(b for pq in mk for b in pq))

# ---- 3. screen model -------------------------------------------------------------
ZX = mktext.ZX
def blank(): return [[0] * 256 for _ in range(NL)]
SMALL, RH = 1, S['MRH']             # the 4x5 font, the only one since F9c
NCOL, NROW = (64 if SMALL else 42), NL // RH
R0 = S['MR0']                            # first item row (4x5: row 1 blank)
AREA = NL * 32                           # the market owns the whole screen
def flat(t): return re.sub(r'\[(\w+)\]', lambda q: flat(mktext.TOKENS[mktext.NAMES[q.group(1)]][1]), t)
DHELP = flat(mktext.TOKENS[mktext.NAMES['DHLP']][1])     # P2e: row 22, the digits (docked)
def text(px, col, row, s):          # 4x5, 64 columns (SCHR)
    for ch in s:
        if ch != ' ':
            for yy, b in enumerate(fontdata.SMALL[ch]):
                for xx in range(3):
                    if b & (0x80 >> xx):
                        px[row * RH + S['TXMY'] + yy][4 * col + S['TXMX'] + xx] ^= 1
        col += 1
        assert col <= NCOL, s
def rtext(px, end, row, s): text(px, end - len(s), row, s)
def tenths(v): return f'{v // 10}.{v % 10}'
def tobytes(px):
    out = bytearray()
    for row in px:
        for xb in range(32):
            v = 0
            for k in range(8): v |= row[xb * 8 + k] << (7 - k)
            out.append(v ^ BG)
    return bytes(out)
GL = mktext.glyphs()
SGLY = {tuple(g): c for c, g in fontdata.SMALL.items() if c in GL}
def ocr(buf, rows=NROW):            # read the text back from the screen
    lines = []
    for row in range(rows):
        s = ''
        for col in range(NCOL):
            x0, w, h = 4 * col + S['TXMX'], 3, 5
            g = []
            for y in range(h):
                v = 0
                for k in range(w):
                    x = x0 + k
                    if (m.memory[SCR[buf] + (row * RH + S['TXMY'] + y) * 32 + (x >> 3)] ^ BG) & (0x80 >> (x & 7)):
                        v |= 0x80 >> k
                g.append(v)
            s += ' ' if not any(g) else SGLY.get(tuple(g), '#')
        lines.append(s.rstrip())
    return lines
def sysname():
    out, ad = '', S['SNAME']
    while m.memory[ad] != mktext.END:
        out += mktext.PAIRS[m.memory[ad] - 64]
        ad += 1
    return out

C_NAM, C_UNI, C_PRI, C_SAL, C_HLD = (S[k] for k in ('MCNAM', 'MCUNI', 'MCPRI', 'MCSAL', 'MCHLD'))
check('columns', (C_NAM, C_UNI, C_PRI, C_SAL, C_HLD) == ((2, 16, 30, 42, 54) if SMALL else (2, 15, 24, 31, 38)))
def textrow(parts):                 # expected read-back: (column, text) pairs
    r = [' '] * NCOL
    for c, t in parts:
        r[c:c + len(t)] = t
    return ''.join(r).rstrip()
def screen_model(st, cursor):
    px = blank()
    text(px, 0, 0, st['name'])
    rtext(px, C_PRI, 0, tenths(st['cash']))
    text(px, C_PRI, 0, ' CR')
    rtext(px, C_HLD, 0, str(st['hold'] - sum(st['cargo'][:13])))
    text(px, C_HLD, 0, 'T')
    for i, (nm, *_r) in enumerate(QQ23):
        p, q = st['mkt'][i]
        text(px, C_NAM, i + R0, nm)
        text(px, C_UNI, i + R0, QQ23[i][3])
        rtext(px, C_PRI, i + R0, tenths(4 * p))
        rtext(px, C_SAL, i + R0, str(q))
        rtext(px, C_HLD, i + R0, str(st['cargo'][i]))
    if cursor:
        text(px, 0, st['cur'] + R0, '>')
    if SMALL:
        text(px, 0, S['MRHLP'], DHELP)      # P2e: the digits only
    return tobytes(px)[:AREA]

def state():
    return dict(name=sysname(), cash=int.from_bytes(mem(CASH, CASH + 4), 'little', signed=True),
                cargo=list(mem(CARGO, CARGO + 17)), cur=m.memory[MCUR],
                mkt=[tuple(mem(MKT + 2 * i, MKT + 2 * i + 2)) for i in range(17)],
                hold=35 if m.memory[S['EQUIP']] & 1 else 20)     # F15: the large cargo bay

# ---- 4. MNUM / MNUMC ---------------------------------------------------------------
def mnum_case(v, dec, col, cash=False):
    m.set_memory_block(SCR[0], bytes([BG]) * 32 * (RH + S['TXMY']))
    call('MRSET', c=0)
    if cash:
        m.set_memory_block(CASH, v.to_bytes(4, 'little'))
        t = call('MNUMC', a=col, e=dec)
    else:
        t = call('MNUM', h=v >> 8, l=v & 255, a=col, e=dec)
    s = tenths(v) if dec else str(v)
    want = ' ' * (col - len(s)) + s
    got = ocr(0, 1)[0]
    check(f'MNUM {v} {dec} {col} {cash}', got == want, (got, want))
    return t
tn = []
for v in (0, 1, 9, 10, 99, 100, 1020, 65535):
    for dec in (0, 1):
        tn.append(mnum_case(v, dec, 21))
for _ in range(60):
    v = rnd.choice([rnd.randrange(65536), rnd.randrange(1000)])
    tn.append(mnum_case(v, rnd.randrange(2), rnd.randrange(11, 43)))
tc = [mnum_case(v, 1, 24, True) for v in (0, 1000, 99999, 123456789, 2**31 - 1,
                                         rnd.randrange(2**24), rnd.randrange(2**31))]

# ---- 5. MARKET: random trading against the rules --------------------------------
KP, KO, KA, KQ, KSP = 1, 2, 4, 8, 16
def apply(st, key):
    i = st['cur']
    if key == KQ:
        st['cur'] = (i - 1) % 17
    elif key == KA:
        st['cur'] = (i + 1) % 17
    elif key == KP:
        p, q = st['mkt'][i]
        if i < 13 and sum(st['cargo'][:13]) >= st['hold']: return
        if st['cargo'][i] >= 200 or q == 0 or st['cash'] < 4 * p: return
        st['cash'] -= 4 * p
        st['mkt'][i] = (p, q - 1)
        st['cargo'][i] += 1
    elif key == KO:
        p, q = st['mkt'][i]
        if st['cargo'][i] == 0: return
        st['cash'] += 4 * p
        st['mkt'][i] = (p, min(q + 1, 255))
        st['cargo'][i] -= 1

tk, tdraw = [], []
for run, (sysn, f, cash, cargo) in enumerate([
        (7, 0, 1000, [0] * 17),
        (7, 0x55, 30, [0] * 17),                       # nearly broke
        (rnd.randrange(256), rnd.randrange(256), 2**31 - 5000, [0] * 17),
        (rnd.randrange(256), rnd.randrange(256), 500000, [1] * 11 + [4, 5] + [198, 199, 200, 1]),
        (rnd.randrange(256), rnd.randrange(256), 123456, [rnd.randrange(3) for _ in range(17)]),
        (7, 0, 50000, [0] * 17),                       # F15: the large cargo bay (35 t)
        (7, 0x2A, 50000, [3] * 6 + [0] * 11)]):
    m.memory[S['EQUIP']] = 0 if run < 5 else (1 if run == 5 else 15)
    call('SETCUR', a=sysn)
    m.memory[MFL] = f
    call('MKMKT')
    m.set_memory_block(CASH, cash.to_bytes(4, 'little'))
    m.set_memory_block(CARGO, bytes(cargo))
    m.memory[MCUR] = 5 if run == 0 else rnd.randrange(17)
    if run == 5:
        m.memory[MCUR] = 0
        for i in range(17):
            m.memory[MKT + 2 * i + 1] = 63
    model = state()
    buf = run & 1
    seq = [rnd.choice([KP, KP, KP, KO, KO, KA, KQ, KA | KQ, KP | KSP]) for _ in range(a.n)] + [KSP]
    if run == 3:                                         # sell up to 255 for sale
        seq = [KO] * 8 + seq
    if run == 5:                                         # F15: fill the 35 t hold (40 buys)
        seq = [KP] * 40 + seq
    pos = [0]
    last = [None]
    def hook():
        k = pos[0]
        if k:                                            # screen after the previous key
            got = mem(SCR[buf], SCR[buf] + AREA)
            check(f'MARKET run {run} key {k} screen', got == screen_model(model, True), ocr(buf)[:4])
            check(f'MARKET run {run} key {k} state', state() == model, (state(), model))
        if run == 0 and k == 0 and not a.rom:
            r = ocr(buf)
            want = [textrow([(0, 'LAVE'), (C_PRI - 5, '100.0'), (C_PRI, ' CR'), (C_HLD - 2, '20'), (C_HLD, 'T')]),
                    textrow([(C_NAM, 'FOOD'), (C_UNI, 'T'), (C_PRI - 3, '3.6'), (C_SAL - 2, '16'), (C_HLD - 1, '0')]),
                    textrow([(C_NAM, 'TEXTILES'), (C_UNI, 'T'), (C_PRI - 3, '6.0'), (C_SAL - 2, '15'), (C_HLD - 1, '0')])]
            got = [r[0], r[R0], r[R0 + 1]]
            check('Lave read back', got == want and all(not r[k] for k in range(1, R0)), (got, want))
            if SMALL:
                check('key help read back', r[S['MRHLP']] == DHELP, r[S['MRHLP']])
        mask = seq[k]
        low = mask & -mask                               # MARKET acts on the lowest bit
        if k < len(seq) - 1:
            apply(model, low)
        pos[0] += 1
        return mask
    other = mem(SCR[1 - buf], SCR[1 - buf] + NL * 32)
    below = mem(SCR[buf] + AREA, SCR[buf] + NL * 32)
    tk.append(call('MARKET', buf=buf, keys=hook))
    check(f'MARKET run {run} exit', pos[0] == len(seq))
    check(f'MARKET run {run} final screen', mem(SCR[buf], SCR[buf] + AREA) == screen_model(model, False))
    check(f'MARKET run {run} below the market', below == mem(SCR[buf] + AREA, SCR[buf] + NL * 32))
    check(f'MARKET run {run} TCHR is SCHR', S['TCHR'] == S['SCHR'])
    check(f'MARKET run {run} other buffer', other == mem(SCR[1 - buf], SCR[1 - buf] + NL * 32))
m.memory[S['EQUIP']] = 0                                 # (F15 runs)
# draw time alone: the whole screen, then one row + header (a trade)
call('SETCUR', a=7); call('MINIT')
seqs = iter([KSP])
tdraw.append(call('MARKET', keys=lambda: next(seqs)))
seqs = iter([KP, KSP])
tt = call('MARKET', keys=lambda: next(seqs))
tdraw.append(tt - tdraw[0])

# ---- 6. MKEY on ports and frames ---------------------------------------------------
ROWS = {KP: (0xDF, 1), KO: (0xDF, 2), KA: (0xFD, 1), KQ: (0xFB, 1), KSP: (0xEF, 4)}   # KSP: P2e's command bit (key 8)
def press(mask):
    KEYROWS.clear()
    for k, (r, b) in ROWS.items():
        if mask & k:
            KEYROWS[r] = KEYROWS.get(r, 0) | b
    KEYROWS[0xFE] = 0x02 if mask & 32 else 0          # Z (not ours) when bit 5
script, fr = [], [0]
def tick():
    fr[0] += 1
    press(script[fr[0]] if fr[0] < len(script) else 0)
def mkey(sc):
    script[:] = sc
    fr[0] = 0
    press(sc[0])
    call('MKEY', frames=tick)
    return m.a, fr[0]
def more():
    press(script[fr[0]] if fr[0] < len(script) else 0)
    call('MKEY', frames=tick)
    return m.a, fr[0]
for k in (KP, KO, KA, KQ, KSP, KP | KQ):
    m.memory[S['MKOLD']] = 0
    got = mkey([0, 0, k] + [0] * 5)
    check(f'MKEY new {k}', got == (k, 2), got)       # keys are read after each tick
m.memory[S['MKOLD']] = 0
fl = [mkey([KA] * 80)[1]] + [more()[1] for _ in range(4)]
check('MKEY repeat 20 then 4', fl == [1, 21, 25, 29, 33] and m.a == KA, fl)
m.memory[S['MKOLD']] = 0
fl = [mkey([0, KA, 0, KA, KA])[1], more()[1]]
check('MKEY release and press again', fl == [1, 3], fl)
m.memory[S['MKOLD']], m.memory[S['MKRPT']] = KA, 20
got = mkey([KA, KA, KA | KP, KA | KP])
check('MKEY second key while held', got == (KA | KP, 2), got)
m.memory[S['MKOLD']], m.memory[S['MKRPT']] = 0, 20
got = mkey([KSP] * 60 + [KA] * 3)
check('MKEY: CKEY index of key 8', got == (KSP, 1) and m.memory[S['SDISP'] + 1] == 2, got)
fl = [got[1], more()[1]]
check('MKEY: a command key held does not repeat (P2e)', fl == [1, 60] and m.a == KA, fl)

print(f"MKMKT {sum(tm) / len(tm):,.0f} T mean (max {max(tm):,}); MNUM {sum(tn) / len(tn):,.0f} T mean"
      f" (max {max(tn):,}); MNUMC {sum(tc) / len(tc):,.0f} T mean (max {max(tc):,})")
print(f"MARKET whole screen {tdraw[0]:,} T, one trade (row + header) {tdraw[1]:,} T")
if a.png:
    from PIL import Image
    call('SETCUR', a=7); call('MINIT')
    seqs = iter([KA, KP, KP, KP, KA, KA, KA, KA, KP, KP, KQ, KSP][::1])
    hold = [None]
    def h():
        k = next(seqs)
        if k == KSP:
            hold[0] = mem(SCR[0], SCR[0] + NL * 32)
        return k
    call('MARKET', keys=h)
    m.set_memory_block(SCR[0], hold[0])
    img = Image.new('1', (256, NL))
    p = img.load()
    for y in range(NL):
        for x in range(256):
            v = m.memory[SCR[0] + y * 32 + (x >> 3)] ^ BG
            p[x, y] = 0 if v & (0x80 >> (x & 7)) else 1
    img.resize((512, NL * 2), Image.NEAREST).save(a.png)
    print(f"wrote {a.png}")
print('PASS' if not fails else f'{fails} FAILURES')
sys.exit(1 if fails else 0)
