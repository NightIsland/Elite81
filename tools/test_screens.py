#!/usr/bin/env python3
"""P2c/P2e tests: the screens, docked and in flight, in the Z80 emulator.

P2e's key map (Elite's function keys on the digits): docked 0 launch, 1 2 7 9
market (trading), 3 equip ship (F15's shop), 4 5 chart, 6 data on the target, 8
status, S save; in flight 0 back to the front view, 4 5 chart, 6 data, 7 9
market (view only), 8 status, H hyperspace; 1..3 nothing in flight.
CKEY on the ports: every one of the 40 keys alone, in both modes, gives its
index (or none).  The screens are driven through the real dispatcher with
MKEY trapped (a digit: the command bit and CKEY's index): at every wait for
a key the buffer on show is, all 144 lines, pixel for pixel: status = a
model (rule, text from the commander), data = F9's DATA picture of the
target, market = a model of F10's screen (header, 17 rows, cursor), shop =
a model of F15's (header, the items the tech level offers, prices or OWNED,
cursor), chart =
CHART's picture EOR the target marker; plus the key help row (22: the
digits of the mode; no letter keys listed).  Docked: one buffer, shown;
trading and the shop change the commander, nothing else does.  F15: the
shop's buys (fuel fill-up, each item; owned, can't afford, tech levels) and
the status's EQUIPMENT: rows.  In flight:
the other buffer is never touched, P / O in the market trade nothing, and
back in flight (0, or H out of range) the view is clear with its dust
redrawn, the planet and sun records invalid, the dashboard lines and state
copied from the other buffer, speed restored, turns dropped, and then
(lockstep) both buffers are identical, update after update, to a run that
never opened a screen.  H in range jumps (FLY) from flight and from any
screen.  Random key sequences over random commanders and systems; no writes
outside the allowed areas; T-states; a PNG of the screens.
Usage: test_screens.py [--p build/test.p] [--sym build/test.sym]
                       [--png build/screens.png] [-n 12]"""
import argparse, math, random, re, sys, os
import _vendorpath  # noqa: F401
import z80
import z81
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fontdata, mktext

ap = argparse.ArgumentParser()
ap.add_argument('--p', default='build/test.p')
ap.add_argument('--sym', default='build/test.sym')
ap.add_argument('--png')
ap.add_argument('--debug', action='store_true')
ap.add_argument('-n', type=int, default=12, help='random sessions per mode')
a = ap.parse_args()

S = z81.symbols(a.sym)
NL, VH, BG = S['NLINES'], S['VIEWH'], S['BG']
SSIZE, VSIZE = NL * 32, VH * 32
SCR = (S['SCREEN'], S['SCREEN_B'])
FUEL, HTX, HDST, CASH, CARGO, MKT = S['FUEL'], S['HTX'], S['HDST'], S['CASH'], S['CARGO'], S['MKT']
KILLS, RATING, CKT, MKEY = S['KILLS'], S['RATING'], S['CKTAB'], S['MKEY']
EQUIP = S['EQUIP']                                      # F15
CMB = (S['MKTWS'], S['CMDRX'] + S['CMDRXSZ'])           # the commander block
def cmdr():                             # ... less the chart's cursor, target, distance
    b = bytearray(mem(*CMB))
    o = S['HCP'] - CMB[0]
    b[o:o + 6] = bytes(6)
    o = S['MCUR'] - CMB[0]                  # ... and the market's cursor and key state
    b[o:S['MKTWS'] + S['MKTWSZ'] - CMB[0]] = bytes(S['MKTWS'] + S['MKTWSZ'] - S['MCUR'])
    return bytes(b)
DOCKED_KEYS = bytes([0x1F, 0xFD, 0x02])                 # CKTAB+3..5 (DOCKED, DKINIT)
FLIGHT_KEYS = bytes([0x18, 0xBF, 0x10])

m = z80.Z80Machine()
z81.load(m, a.p, S)
TRAP = 0x3FF0
m.memory[TRAP] = 0x76
keys = {}
def port_in(port):
    if (port & 0xFF) == 0xCF or port & 1:
        return 0xFF                     # no AY; not the ULA
    v = 0
    for row, bits in keys.items():
        if (port >> 8) & 0xFF == row:
            v |= bits
    return 0xFF & ~v
m.set_input_callback(port_in)
m.set_output_callback(lambda p, v: None)

def mem(lo, hi): return bytes(m.memory[lo:hi])
def rd16(ad): return m.memory[ad] | m.memory[ad + 1] << 8
def wr16(ad, v): m.memory[ad], m.memory[ad + 1] = v & 255, (v >> 8) & 255
def snapshot(): return bytes(m.memory[0x4000:0xC000])
def restore(sn): m.set_memory_block(0x4000, sn)

ALLOWED = set()
def allow(lo, hi): ALLOWED.update(range(lo, hi))
allow(S['STACKTOP'] - 96, S['STACKTOP'])
for mod in ('FLIGHT', 'SHIP', 'GFX', 'PLANET', 'DASH', 'COMBAT', 'GALAXY', 'MARKET', 'HYPER', 'MATHS', 'DOCK'):
    allow(S[mod + '_START'], S[mod + '_END'])           # SMC, work bytes, KR/KP
for ws in ('SHIPWS', 'FLYWS', 'DUSTWS', 'PLWS', 'DASHWS', 'CBWS', 'CLIST', 'TOKIX', 'BST', 'HWN'):
    allow(S[ws], S[ws] + 256)
allow(S['GALWS'], S['GALWS'] + S['GALWSZ'])
allow(S['FCACHE0'], S['FCACHE0'] + 5 * S['CACHESZ'])
allow(S['CACHE0'], S['CACHE0'] + 5 * S['CACHESZ'])
allow(S['SV_FRAMES'], S['SV_FRAMES'] + 1)
allow(S['SHOWBUF'], S['SHOWBUF'] + 2)
allow(S['MCUR'], S['MKTWS'] + S['MKTWSZ'])              # market cursor and key state
allow(S['HCP'], S['HCP'] + 2)                           # chart cursor
allow(HTX, HTX + 4)                                     # chart target, its distance
for b in SCR:
    allow(b, b + SSIZE)
TRADE = set(ALLOWED) | set(range(*CMB))                 # docked: trading, refuelling
LOW = (0x4009, 0xC000)

fails = 0
def check(name, ok, info=''):
    global fails
    if not ok:
        fails += 1
        if fails <= 30:
            print(f"FAIL {name} {info}")

BPS = []                                # the running session's breakpoints
REGS = ('af', 'bc', 'de', 'hl', 'alt_af', 'alt_bc', 'alt_de', 'alt_hl', 'ix', 'iy', 'sp', 'pc')
def run(pc, stops=(), mkey=None, allowed=ALLOWED, guard=True, regs=None):
    """Run from pc (with a return to TRAP on the stack) until TRAP or one of
    stops.  DISPON returns at once.  MKEY, if mkey is given, is trapped: it
    returns mkey(), or the run stops there if that is None.  Returns (where
    it stopped, T)."""
    before = mem(*LOW) if guard else None
    for r, v in (regs or {}).items():
        setattr(m, r, v)
    m.iy, m.ix = 0x4000, 0x1234
    m.sp = S['STACKTOP'] - 2
    m.memory[m.sp], m.memory[m.sp + 1] = TRAP & 0xFF, TRAP >> 8
    m.pc = pc
    bps = set(stops) | {TRAP, S['DISPON']} | ({MKEY} if mkey else set())
    outer = BPS[:]
    BPS[:] = list(bps)
    for bp in bps:
        m.set_breakpoint(bp)
    t, stop = 0, None
    while t < 900_000_000:
        if m.pc in stops or m.pc == TRAP:
            stop = m.pc
            break
        if m.pc == S['DISPON'] or (mkey and m.pc == MKEY):
            if m.pc == MKEY:
                v = mkey(t)
                if v is None:
                    stop = MKEY
                    break
                m.a = v
            m.pc = rd16(m.sp)
            m.sp += 2
            continue
        m.ticks_to_stop = 200_000
        m.run()
        t += 200_000 - m.ticks_to_stop
    for bp in bps:
        m.clear_breakpoint(bp)
    BPS[:] = outer
    assert stop is not None and m.ix == 0x1234 and m.iy == 0x4000, hex(m.pc)
    if guard:
        after = mem(*LOW)
        bad = [LOW[0] + i for i in range(len(after)) if after[i] != before[i] and LOW[0] + i not in allowed]
        check(f'{pc:04X} writes', not bad, [hex(x) for x in bad[:6]])
    return stop, t
def call(label, **regs): return run(S[label], guard=False, regs=regs)[1]

def db(): return m.memory[S['DRAWBUF']]
def bufidx(): return 0 if db() == SCR[0] >> 8 else 1
def flip():                             # FLIPW without the wait: show, swap
    m.memory[S['SHOWBUF'] + 1] = db()
    m.memory[S['DRAWBUF']] ^= (SCR[0] ^ SCR[1]) >> 8
def update(fr=4):
    keys.clear()
    for _ in range(fr):
        call('KEYFR')
    m.memory[S['UFR']] = fr
    call('STEPF')
    call('CBUPD')
    call('CBIDLE')
    flip()
HUPD3 = S['HUPD'] + 3
check('HUPD starts with call FLIPW', mem(S['HUPD'], HUPD3) == bytes([0xCD, S['FLIPW'] & 255, S['FLIPW'] >> 8]))

# ---- models ------------------------------------------------------------------------
PAIRS = "..LEXEGEZACEBISOUSESARMAINDIREA.ERATENBERALAVETIEDORQUANTEISRION"
def galaxy():
    s = [0x5A4A, 0x0248, 0xB753]
    def twist(): s[:] = [s[1], s[2], (s[0] + s[1] + s[2]) & 0xFFFF]
    out = []
    for _ in range(256):
        w0, w1, w2 = s
        d = dict(x=w1 >> 8, y=w0 >> 8)
        pr = []
        for _ in range(4):
            pr.append((s[2] >> 8) & 31)
            twist()
        pr = [p for p in pr[:4 if w0 & 64 else 3] if p]
        d['name'] = ''.join(PAIRS[2 * p:2 * p + 2] for p in pr).replace('.', '')
        out.append(d)
    return out
G = galaxy()
def dist(a_, b_):                       # 0.1 LY (Elite TT111)
    dx, dy = abs(a_['x'] - b_['x']), abs(a_['y'] - b_['y']) >> 1
    q = dx * dx + dy * dy
    if q > 0xFFFF:
        q = (q & 0xFF) | 0xFF00
    return 4 * math.isqrt(q)
def visible(cur):                       # chart window, galaxy order (as CHART)
    c = G[cur]
    return [i for i, g in enumerate(G) if -32 <= g['x'] - c['x'] <= 31 and -24 <= g['y'] - c['y'] <= 21]

TXMX, TXMY = S['TXMX'], S['TXMY']
def blank(): return [[0] * 256 for _ in range(NL)]
def text(px, col, row, s):              # 4x5 (SCHR), 64 columns, 6-line rows, EOR
    for ch in s:
        if ch != ' ':
            for yy, b in enumerate(fontdata.SMALL[ch]):
                for xx in range(3):
                    if b & (0x80 >> xx):
                        px[TXMY + 6 * row + yy][TXMX + 4 * col + xx] ^= 1
        col += 1
        assert col <= 64, s
def rtext(px, end, row, s): text(px, end - len(s), row, s)
def tenths(v): return f"{v // 10}.{v % 10}"
def px_of(buf):
    v = mem(buf, buf + SSIZE)
    return [[((v[y * 32 + x // 8] ^ BG) >> (7 - (x & 7))) & 1 for x in range(256)] for y in range(NL)]
GL = mktext.glyphs()
SGLY = {tuple(g): c for c, g in fontdata.SMALL.items() if c in GL}
def ocr(px, row):                       # read a text row back
    s = ''
    for col in range(63):
        g = tuple(sum(px[TXMY + 6 * row + y][TXMX + 4 * col + k] << (7 - k) for k in range(3)) for y in range(5))
        s += ' ' if not any(g) else SGLY.get(g, '#')
    return s.rstrip()
def flat(t): return re.sub(r'\[(\w+)\]', lambda q: flat(mktext.TOKENS[mktext.NAMES[q.group(1)]][1]), t)
def tok(n): return flat(mktext.TOKENS[mktext.NAMES[n]][1]).replace('{NL}', '')
DIGITS = {True: tok('DHLP'), False: tok('FHLP')}
def docked(): return mem(CKT + 3, CKT + 6) == DOCKED_KEYS
def helprows(px, screen):               # the digits of the mode; no letter keys listed
    text(px, 0, S['MRHLP'], DIGITS[docked()])

RATINGS = ['HARMLESS', 'MOSTLY HARMLESS', 'POOR', 'AVERAGE', 'ABOVE AVERAGE', 'COMPETENT',
           'DANGEROUS', 'DEADLY', 'ELITE']
def cash(): return int.from_bytes(mem(CASH, CASH + 4), 'little')
def used(): return sum(mem(CARGO, CARGO + 13)) & 255
def status_model():
    px = blank()
    for x in range(256):
        px[9][x] = 1                    # SCRN's rule
    c = tenths(cash())
    rows = {0: [(0, 'STATUS')], 2: [(0, 'SYSTEM: ' + G[m.memory[S['CURSYS']]]['name'])],
            3: [(0, f'FUEL: {tenths(rd16(FUEL))} LIGHT YEARS')],
            4: [(0, 'CASH:'), (S['DCASH'] - len(c), c + ' CR')],
            6: [(0, 'LEGAL STATUS: CLEAN')], 7: [(0, 'RATING: ' + RATINGS[m.memory[RATING]])],
            8: [(0, f'KILLS: {rd16(KILLS)}')], 9: [(0, f'CARGO: {used()} T')]}
    eq = [EQNAMES[i + 1] for i in range(4) if m.memory[EQUIP] >> i & 1]
    for k, nm in enumerate(eq):         # F15: "EQUIPMENT: " two rows down, one name a row
        rows[11 + k] = [(S['ECOL'], nm)] + ([(0, 'EQUIPMENT:')] if k == 0 else [])
    for row, parts in rows.items():
        for col, s in parts:
            text(px, col, row, s)
    helprows(px, 'status')
    return px
ITEMS = [(flat(mktext.TOKENS[mktext.NAMES['ITEM'] + 2 * i][1]), flat(mktext.TOKENS[mktext.NAMES['ITEM'] + 2 * i + 1][1]))
         for i in range(17)]
check('17 items, units T / KG / G', [u for _, u in ITEMS] == ['T'] * 13 + ['KG', 'KG', 'G', 'T'] and
      ITEMS[0][0] == 'FOOD' and ITEMS[16][0] == 'ALIEN ITEMS')
C_NAM, C_UNI, C_PRI, C_SAL, C_HLD, MR0 = (S[k] for k in ('MCNAM', 'MCUNI', 'MCPRI', 'MCSAL', 'MCHLD', 'MR0'))
def header(px):                         # F10's header row (F15: the bay's 35 t)
    text(px, 0, 0, G[m.memory[S['CURSYS']]]['name'])
    rtext(px, C_PRI, 0, tenths(cash()))
    text(px, C_PRI, 0, ' CR')
    rtext(px, C_HLD, 0, str(((35 if m.memory[EQUIP] & 1 else 20) - used()) & 255))
    text(px, C_HLD, 0, 'T')
def market_model():                     # F10's header, rows MR0.., cursor, key help
    px = blank()
    header(px)
    for i, (nm, un) in enumerate(ITEMS):
        text(px, C_NAM, i + MR0, nm)
        text(px, C_UNI, i + MR0, un)
        rtext(px, C_PRI, i + MR0, tenths(4 * m.memory[MKT + 2 * i]))
        rtext(px, C_SAL, i + MR0, str(m.memory[MKT + 2 * i + 1]))
        rtext(px, C_HLD, i + MR0, str(m.memory[CARGO + i]))
    if docked():                        # in flight the market is a view: no cursor
        text(px, 0, m.memory[S['MCUR']] + MR0, '>')
    helprows(px, 'market')
    return px
# F15: the shop.  Elite's items (cassette EQSHP: item n offered if n <= tech
# level + 3; Elite's numbers fuel 0, bay 2, beam 5, scoops 6, energy unit 9)
EQNAMES = ['FUEL', 'LARGE CARGO BAY', 'BEAM LASER', 'EXTRA ENERGY UNIT',   # (fuel scoops deferred)
           'DOCKING COMPUTERS']                                             # F15b
EQELITE = [0, 2, 5, 9, 10]
EQPRICE = [None, 4000, 10000, 15000, 15000]             # 0.1 Cr
def tech(n):                            # Elite's TT24, 0-based (shown + 1)
    s = [0x5A4A, 0x0248, 0xB753]
    for _ in range(4 * n):
        s[:] = [s[1], s[2], (s[0] + s[1] + s[2]) & 0xFFFF]
    gov = (s[1] >> 3) & 7
    eco = (s[0] >> 8) & 7
    if gov <= 1:
        eco |= 2
    return (eco ^ 7) + ((s[1] >> 8) & 3) + ((gov + 1) >> 1)
def offered():                          # the shop's items here
    t = tech(m.memory[S['CURSYS']])
    return [i for i in range(5) if EQELITE[i] <= t + 3]
def shop_model():
    px = blank()
    header(px)
    for i in offered():
        text(px, C_NAM, i + MR0, EQNAMES[i])
        if i == 0:
            rtext(px, C_PRI, i + MR0, tenths(2 * (70 - rd16(FUEL))))
        elif m.memory[EQUIP] >> (i - 1) & 1:
            rtext(px, C_PRI, i + MR0, 'OWNED')
        else:
            rtext(px, C_PRI, i + MR0, tenths(EQPRICE[i]))
    text(px, 0, m.memory[S['MCUR']] + MR0, '>')
    helprows(px, 'shop')
    return px
def ref_of(label, buf, **regs):
    """label's own picture (DATA, CHART) in buffer buf; memory, registers
    and the session's breakpoints restored (it runs inside a session)."""
    sn = snapshot()
    rg = {r: getattr(m, r) for r in REGS}
    outer = BPS[:]
    m.memory[S['DRAWBUF']] = buf >> 8
    call(label, **regs)
    px = px_of(buf)
    restore(sn)
    for r, v in rg.items():
        setattr(m, r, v)
    BPS[:] = outer
    for bp in outer:
        m.set_breakpoint(bp)
    return px
def data_model(buf):
    n = next(i for i, g in enumerate(G) if (g['x'], g['y']) == (m.memory[HTX], m.memory[HTX + 1]))
    px = ref_of('DATA', buf, a=n)
    helprows(px, 'data')
    return px
def chart_model(buf):                   # CHART EOR the marker of the entry at HCP
    px = ref_of('CHART', buf)
    helprows(px, 'chart')
    cur = m.memory[S['CURSYS']]
    k = (rd16(S['HCP']) - S['CLIST']) // 7
    t, c = G[visible(cur)[k]], G[cur]
    x, y = 128 + 4 * (t['x'] - c['x']), S['CHCY'] + 2 * (t['y'] - c['y'])
    for yy in (y - 2, y + 3):
        for xx in range(max(x - 1, 0), x + 3):
            px[yy][xx] ^= 1
    text(px, S['HCOL'], 0, f"{t['name']} {tenths(dist(c, t))}/{tenths(rd16(FUEL))}")
    return px

# ---- 1. keys: CKEY on the ports, both modes -------------------------------------------
IX = {'0': 0, '9': 1, '8': 2, '7': 3, '6': 4, '1': 5, '2': 6, '3': 7, '4': 8, '5': 9, 'S': 11, 'H': S['CKH']}
KEYMAP = {0xFE: 'SZXCV', 0xFD: 'ASDFG', 0xFB: 'QWERT', 0xF7: '12345', 0xEF: '09876', 0xDF: 'POIUY',
          0xBF: 'ELKJH', 0x7F: ' .MNB'}         # (row $FE bit 0 is SHIFT, row $BF bit 0 ENTER)
for mode, kb in (('docked', DOCKED_KEYS), ('flight', FLIGHT_KEYS)):
    m.set_memory_block(CKT + 3, kb)
    bad = []
    for row, names in KEYMAP.items():
        for bit, nm in enumerate(names):
            if row == 0xFE and bit == 0:
                nm = 'shift'
            keys.clear()
            keys[row] = 1 << bit
            run(S['CKEY'], guard=False)
            got = m.c if m.f & 1 else None
            want = IX.get(nm)
            if want is not None and ((mode == 'flight' and nm in '123S') or (mode == 'docked' and nm == 'H')):
                want = None
            if got != want or (got is not None and m.memory[S['SDISP'] + 1] != got):
                bad.append((nm, got, want))
    keys.clear()
    run(S['CKEY'], guard=False)
    check(f'CKEY {mode}: every key alone', not bad and not m.f & 1, bad)
keys[0xF7], keys[0xEF] = 0x10, 0x10     # 5 and 6 together: rows read apart
run(S['CKEY'], guard=False)
check('CKEY: 5 and 6 at once: 6 (its row first)', m.f & 1 and m.c == 4)
keys.clear()

# ---- the session driver ----------------------------------------------------------------
SCREEN_OF = {'docked': {'1': 'market', '2': 'market', '7': 'market', '9': 'market', '3': 'shop',
                        '4': 'chart', '5': 'chart', '6': 'data', '8': 'status', '0': None},
             'flight': {'7': 'market', '9': 'market', '4': 'chart', '5': 'chart', '6': 'data',
                        '8': 'status', '0': None, 'H': None}}
LETTER = {'P': 1, 'O': 2, 'A': 4, 'Q': 8}
PORT = {'4': (0xF7, 8), '5': (0xF7, 16), '6': (0xEF, 16), '7': (0xEF, 8), '8': (0xEF, 4), '9': (0xEF, 2),
        'H': (0xBF, 16)}
PNG = {}
def session(entry, seq, first=None, scr=None, allowed=ALLOWED):
    """Run from entry with keys seq (digits, 'H', letters).  first: the key
    on the ports for HUPD; scr: the screen entry starts on (DOCKED: status).
    At each wait for a key the screen on show is checked.  Returns (stop, T,
    screens seen)."""
    mode = 'docked' if docked() else 'flight'
    st = dict(scr=scr, seen=[])
    shown = SCR[bufidx()]
    other = SCR[1 - bufidx()]
    before_other = mem(other, other + SSIZE)
    cmb = cmdr()
    q = list(seq)
    def mk(t):
        keys.clear()
        if mode == 'flight' and not st['seen']:     # as KEYFR could while paused
            m.memory[S['USPEED']] = (m.memory[S['USPEED']] + 9) & 63
            wr16(S['KR'] + 1, rd16(S['KR'] + 1) + 123)
            wr16(S['KP'] + 1, rd16(S['KP'] + 1) - 7)
        s_ = st['scr']
        buf = db() << 8
        check(f'{mode} {s_}: drawn in the buffer on show', m.memory[S['SHOWBUF'] + 1] == db() and buf == shown)
        want = {'status': status_model, 'market': market_model, 'shop': shop_model,
                'data': lambda: data_model(buf), 'chart': lambda: chart_model(buf)}[s_]()
        got = px_of(buf)
        ok = got == want
        check(f'{mode} {s_}: picture', ok, [(r, ocr(got, r), ocr(want, r)) for r in range(24)
                                            if ocr(got, r) != ocr(want, r)][:3] if not ok else '')
        if mode == 'flight':
            check(f'flight {s_}: other buffer untouched', mem(other, other + SSIZE) == before_other)
            check(f'flight {s_}: commander unchanged', cmdr() == cmb)
        PNG.setdefault((mode, s_), got)
        st['seen'].append(s_)
        if not q:
            return None
        k = q.pop(0)
        if k in LETTER:
            return LETTER[k]
        m.memory[S['SDISP'] + 1] = IX[k]
        st['scr'] = SCREEN_OF[mode].get(k)
        return 16
    keys.clear()
    if first:                           # HUPD: the key on the ports
        row, bit = PORT[first]
        keys[row] = bit
        st['scr'] = SCREEN_OF[mode][first]
    stop, t = run(entry, (S['FLY'],), mkey=mk, allowed=allowed)
    keys.clear()
    return stop, t, st['seen']

# ---- 2. flight from a new game -------------------------------------------------------
call('MKSQ')
call('MKRECIP')
for b in SCR:
    m.set_memory_block(b, bytes([BG]) * SSIZE)
m.memory[S['DRAWBUF']] = SCR[1] >> 8
m.memory[S['HJUMP']] = m.memory[S['DKLAU']] = 0
call('FLINIT')
call('DINIT')
call('HINIT')
m.set_memory_block(CKT + 3, FLIGHT_KEYS)
m.memory[S['USEED']] = 0x5C
for _ in range(10):
    update()

rnd = random.Random(23)
def commander(cur=None, tgt=None, rating=None):
    """A random commander, current system and chart target (HDST as the
    chart would leave it)."""
    cur = rnd.randrange(256) if cur is None else cur
    call('SETCUR', a=cur)
    m.memory[S['HCP']] = 0              # (a new system: as a jump leaves it)
    tgt = rnd.choice(visible(cur)) if tgt is None else tgt
    m.memory[HTX], m.memory[HTX + 1] = G[tgt]['x'], G[tgt]['y']
    wr16(HDST, dist(G[cur], G[tgt]))
    m.set_memory_block(CASH, rnd.choice([0, 5, 1000, rnd.randrange(10 ** 6), rnd.randrange(2 ** 31),
                                        2 ** 31 - 1]).to_bytes(4, 'little'))
    wr16(FUEL, rnd.randrange(71))
    wr16(KILLS, rnd.choice([0, 9, rnd.randrange(65536), 65535]))
    m.memory[RATING] = rnd.randrange(9) if rating is None else rating
    cg = [0] * 17
    for _ in range(rnd.randrange(21)):
        cg[rnd.randrange(13)] += 1
    for i in range(13, 17):
        cg[i] = rnd.choice([0, 0, rnd.randrange(201)])
    m.set_memory_block(CARGO, bytes(cg))
    m.set_memory_block(MKT, bytes(v for _ in range(17) for v in (rnd.randrange(256), rnd.randrange(64))))
    m.memory[S['MCUR']] = rnd.randrange(17)
    m.memory[EQUIP] = rnd.randrange(16)             # F15, F15b
    return cur, tgt

def back_ok(name, shown, back, before_back, spd):
    """Back in flight after a session drawn in buffer `shown`."""
    check(f'{name}: the flight picture on show, the screens\' buffer drawn next',
          m.memory[S['SHOWBUF'] + 1] == back >> 8 and db() == shown >> 8)
    check(f'{name}: speed restored', m.memory[S['USPEED']] == spd)
    check(f'{name}: turns dropped', rd16(S['KR'] + 1) == rd16(S['KR'] + 3) and rd16(S['KP'] + 1) == rd16(S['KP'] + 3))
    want = [[0] * 256 for _ in range(VH)]
    doff = m.memory[S['UDOLD']] ^ 6 ^ 8     # that buffer's dust offset
    for k in range(S['NDUST']):
        d = S['DUST'] + k * S['DSZ'] + doff
        want[m.memory[d + 1]][m.memory[d]] ^= 1
    check(f'{name}: view clear, dust at its old positions', px_of(shown)[:VH] == want)
    check(f'{name}: dashboard lines copied from the other buffer', mem(shown + VSIZE, shown + SSIZE) == before_back[VSIZE:])
    d0, n = S['DSTA'], S['DSTSZ']
    check(f'{name}: dashboard state copied', mem(d0, d0 + n) == mem(d0 + n, d0 + 2 * n))
    check(f'{name}: other buffer untouched', mem(back, back + SSIZE) == before_back)
    bst = S['BST'] + (0 if shown == SCR[0] else 2 * S['RSZ'])
    check(f'{name}: planet, sun records invalid', m.memory[bst + S['RS_R']] == 0xFF and
          m.memory[bst + S['RSZ'] + S['RS_R']] == 0xFF)
def lockstep(name, sn, after):
    pics = []
    restore(after)
    for _ in range(8):
        update()
        pics.append((mem(SCR[0], SCR[0] + SSIZE), mem(SCR[1], SCR[1] + SSIZE)))
    restore(sn)
    same = 0
    for k in range(8):
        update()
        same += (mem(SCR[0], SCR[0] + SSIZE), mem(SCR[1], SCR[1] + SSIZE)) == pics[k]
    check(f'lockstep: 8 updates after {name} = never opened', same == 8, f'{same} of 8')

def flight_session(name, first, seq, lock=True):
    """From flight (HUPD, `first` down on the ports), seq ending in 0 (or a
    refused H): back-in-flight checks, then lockstep against no session."""
    sn = snapshot()
    shown, back = SCR[bufidx()], SCR[1 - bufidx()]
    before_back = mem(back, back + SSIZE)
    spd = m.memory[S['USPEED']]
    stop, t, seen = session(HUPD3, seq, first=first)
    check(f'{name}: back in flight', stop == TRAP, hex(stop))
    back_ok(name, shown, back, before_back, spd)
    if lock:
        lockstep(name, sn, snapshot())
        restore(sn)
        session(HUPD3, seq, first=first)
    return t, seen

# ---- 3. in flight: each screen alone, then from every other ------------------------------
commander(cur=7, tgt=129, rating=3)     # Lave; target Zaonce
for _ in range(2):
    update()
T = {}
for k in '456789':
    sn = snapshot()
    t, seen = flight_session(f'flight {k}', k, ['0'])
    T[SCREEN_OF['flight'][k]] = t
    check(f'flight {k}: its screen', seen == [SCREEN_OF['flight'][k]], seen)
    restore(sn)
t, seen = flight_session('flight tour', '8',
                         ['6', '4', 'P', 'P', 'O', 'A', 'Q', '7', 'A', 'P', 'O', 'Q', '9', '5', '8', '7', '6', '0'])
check('flight tour: screens', seen == ['status', 'data', 'chart', 'chart', 'chart', 'chart', 'chart', 'chart', 'market',
                                      'market', 'market', 'market', 'market', 'market', 'chart', 'status', 'market', 'data'],
      seen)
check('flight tour: the chart\'s choice is the target (kept by the second visit)', (m.memory[HTX], m.memory[HTX + 1]) ==
      (G[visible(7)[1]]['x'], G[visible(7)[1]]['y']) and m.memory[S['HCP']] == 7)
for _ in range(1):                      # the other buffer
    update()
flight_session('flight, in the other buffer', '7', ['8', '0'])
pngs = dict(PNG)

# ---- 4. H: a jump from flight, the chart, the status; refused -----------------------------
def jump_case(name, first, seq, cur, tgt, fuel, want_jump):
    commander(cur=cur, tgt=tgt)
    wr16(FUEL, fuel)
    d = dist(G[cur], G[tgt])
    stop, _, _ = session(HUPD3, seq, first=first, allowed=TRADE)
    if want_jump:
        check(f'{name}: FLY, fuel - {d}, the target current', stop == S['FLY'] and rd16(FUEL) == fuel - d and
              m.memory[S['CURSYS']] == tgt and m.memory[S['HJUMP']] != 0 and rd16(HDST) == 0,
              (hex(stop), rd16(FUEL), m.memory[S['CURSYS']]))
    else:
        check(f'{name}: refused, back in flight', stop == TRAP and rd16(FUEL) == fuel and m.memory[S['CURSYS']] == cur
              and m.memory[S['SHOWBUF'] + 1] != db(), (hex(stop), rd16(FUEL)))
sn = snapshot()
vis = visible(7)
near = min((i for i in vis if i != 7), key=lambda i: dist(G[7], G[i]))
dn = dist(G[7], G[near])
for name, first, seq in (('H from flight', 'H', []), ('H from the status', '8', ['H']),
                         ('H from the data', '6', ['H'])):
    restore(sn)
    jump_case(name, first, seq, 7, near, 70, True)
    restore(sn)
    jump_case(name + ', exactly the fuel', first, seq, 7, near, dn, True)
restore(sn)                             # from the chart: its marker chooses the target
commander(cur=7, tgt=7)
wr16(FUEL, 70)                          # (F15: commander() draws more randoms now)
k = vis.index(near)
stop, _, _ = session(HUPD3, ['P'] * k + ['H'], first='4', allowed=TRADE)
check('H from the chart: jumps to the star chosen', stop == S['FLY'] and m.memory[S['CURSYS']] == near)
check('a jump: the chart cursor back to the first star', m.memory[S['HCP']] == 0)
for name, first, seq in (('H from the status', '8', ['H']), ('H from the market', '7', ['H'])):
    restore(sn)
    jump_case(name + ' beyond the fuel', first, seq, 7, near, dn - 1, False)
    restore(sn)
    jump_case(name + ' at distance 0', first, seq, 7, 7, 70, False)
restore(sn)

# ---- 5. random sessions in flight ----------------------------------------------------------
FK = ['4', '5', '6', '7', '8', '9']
for k in range(a.n):
    cur, tgt = commander(rating=k % 9)
    for _ in range(2):
        update()
    first = rnd.choice(FK)
    seq = [rnd.choice(FK + ['P', 'O', 'A', 'Q']) for _ in range(rnd.randrange(1, 6))] + ['0']
    bad = fails
    flight_session(f'flight session {k}', first, seq, lock=(k < 3))
    if fails != bad:
        print(f'  (session {k}: system {cur} {G[cur]["name"]}, target {tgt}, keys {first} {seq})')

# ---- 6. docked: the map, trading, refuelling, launch -----------------------------------------
def docked_session(name, seq):
    """DOCKED (status first), then seq; stops at the last wait, or FLY."""
    m.set_memory_block(CKT + 3, DOCKED_KEYS)    # (DOCKED sets them too: checked)
    stop, t, seen = session(S['DOCKED'], seq, scr='status', allowed=TRADE)
    check(f'{name}: one buffer, shown', m.memory[S['SHOWBUF'] + 1] == db())
    return stop, t, seen
commander(cur=7, tgt=129, rating=3)
m.set_memory_block(CKT + 3, FLIGHT_KEYS)
run(S['DOCKED'], (S['MKEY'],), guard=False)
check('DOCKED sets the docked keys', docked())
stop, t_dock, seen = docked_session('docked tour', ['6', '4', 'P', 'P', 'O', '5', '1', 'A', '2', '7', '9', '8'])
check('docked tour: screens', seen == ['status', 'data', 'chart', 'chart', 'chart', 'chart', 'chart', 'market',
                                      'market', 'market', 'market', 'market', 'status'], seen)
check('docked tour: the chart\'s choice is the target', (m.memory[HTX], m.memory[HTX + 1]) ==
      (G[visible(7)[1]]['x'], G[visible(7)[1]]['y']))
m.set_memory_block(CASH, (1000).to_bytes(4, 'little'))  # trading: food at 8.0 Cr, 30 for sale
m.set_memory_block(CARGO, bytes(17))
m.set_memory_block(MKT, bytes([20, 30] * 17))
m.memory[S['MCUR']] = 0
docked_session('docked trade', ['1', 'P', 'P', 'P', 'O', '8'])
check('docked: the market trades (3 bought, 1 sold)', (m.memory[CARGO], m.memory[MKT + 1], cash()) ==
      (2, 28, 1000 - 2 * 80), (m.memory[CARGO], m.memory[MKT + 1], cash()))
check('F15: tech levels as GSYS has them', all((call('GSYS', a=n), m.memory[S['STECH']])[1] == tech(n)
                                               for n in range(256)))
call('SETCUR', a=7)
for fuel0, cash0 in ((30, 50), (0, 1000), (69, 1), (70, 5), (0, 139)):  # F15: the shop's fuel row
    wr16(FUEL, fuel0)
    m.set_memory_block(CASH, cash0.to_bytes(4, 'little'))
    m.memory[EQUIP] = 0
    stop, t_fuel, seen = docked_session(f'refuel {fuel0} {cash0}', ['3', 'P', '8'])
    n = min(70 - fuel0, cash0 // S['DKFP'])
    check(f'refuel {fuel0}, {cash0} Cr', (rd16(FUEL), cash()) == (fuel0 + n, cash0 - S['DKFP'] * n) and
          seen == ['status', 'shop', 'shop', 'status'], (rd16(FUEL), cash(), seen))
# F15: each item bought (cash exact, flag set), owned, can't afford; every tech level's rows
bytech = {}
for n in range(256):
    bytech.setdefault(min(tech(n), 7), n)
check('F15: systems of tech level 0..7 (0-based)', sorted(bytech) == list(range(8)), sorted(bytech))
for t_, n in sorted(bytech.items()):
    call('SETCUR', a=n)
    off = offered()
    check(f'F15: tech {t_}: rows', off == [i for i, e in enumerate(EQELITE) if e <= t_ + 3], off)
    for i in off[1:]:
        for cash0, owned in ((EQPRICE[i] + 7, 0), (EQPRICE[i] - 1, 0), (10 ** 6, 1 << (i - 1)), (EQPRICE[i], 0)):
            eq0 = owned | (0b101 & ~(1 << (i - 1)))       # other items as they may be
            m.memory[EQUIP] = eq0
            m.set_memory_block(CASH, cash0.to_bytes(4, 'little'))
            wr16(FUEL, 35)
            m.memory[S['MCUR']] = 9
            docked_session(f'F15 buy {EQNAMES[i]} at tech {t_}, {cash0}', ['3'] + ['A'] * i + ['P', 'P', '8'])
            buys = not owned and cash0 >= EQPRICE[i]
            want = (eq0 | (1 << (i - 1)) if buys else eq0, cash0 - EQPRICE[i] if buys else cash0, 35)
            check(f'F15 buy {EQNAMES[i]} at tech {t_}, {cash0} Cr, owned {owned}: flag, cash once, fuel',
                  (m.memory[EQUIP], cash(), rd16(FUEL)) == want, ((m.memory[EQUIP], cash(), rd16(FUEL)), want))
for k in range(a.n):                    # random docked sessions
    commander()
    seq = [rnd.choice(['1', '2', '3', '4', '5', '6', '7', '8', '9', 'P', 'O', 'A', 'Q']) for _ in range(rnd.randrange(1, 7))]
    bad = fails
    docked_session(f'docked session {k}', seq)
    if fails != bad:
        print(f'  (docked session {k}: keys {seq})')
stop, _, seen = docked_session('docked: launch', ['7', '0'])
check('docked 0: launch (FLY, DKLAU set)', stop == S['FLY'] and m.memory[S['DKLAU']] != 0, hex(stop))
for _ in range(2):                      # flight from here on: the docked keys are gone
    m.memory[S['DKLAU']] = 0
    m.memory[S['HJUMP']] = 1
    run(S['DKINIT'], guard=False)
    check('DKINIT: the flight keys', mem(CKT + 3, CKT + 6) == FLIGHT_KEYS)

# ---- T-states ----------------------------------------------------------------------
m.set_memory_block(CKT + 3, FLIGHT_KEYS)
keys.clear()
_, t_idle = run(HUPD3, guard=False)
print(f"HUPD after FLIPW, no key: {t_idle} T (CKEY)")
for s_ in ('status', 'data', 'market', 'chart'):
    print(f"flight {s_}: open, draw, back {T[s_]:,} T ({T[s_] / 22909 / 50:.2f} s at F1's 22,909 T per frame)")
print(f"docked: shop, fill up, status {t_fuel:,} T")

if a.png:
    from PIL import Image
    order = [('flight', 'status'), ('flight', 'data'), ('flight', 'market'), ('flight', 'chart'),
             ('docked', 'shop'), ('docked', 'status')]                   # F15: the shop
    pngs.update({k: v for k, v in PNG.items() if k[0] == 'docked'})
    im = Image.new('1', (2 * 256 + 8, 3 * NL + 16), 1)
    for j, key in enumerate(order):
        px = pngs[key]
        ox, oy = (j % 2) * (256 + 8), (j // 2) * (NL + 8)
        for y in range(NL):
            for x in range(256):
                im.putpixel((ox + x, oy + y), 0 if px[y][x] else 1)
    im.resize((2 * im.width, 2 * im.height)).save(a.png)
    print('wrote', a.png)
print('FAILED' if fails else 'all P2e screen tests passed', f'({fails} failures)' if fails else '')
sys.exit(1 if fails else 0)
