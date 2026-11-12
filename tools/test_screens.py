#!/usr/bin/env python3
"""P2c tests: the screens in flight (status, data on the target, prices) in
the Z80 emulator.

HUPD (entered after its FLIPW) with a digit key down on the port (row $E7:
F13's CMREL reads both digit rows): 1 status, 2 data on the target, 3 prices;
inside, 1 / 2 / 3 change screen and another digit goes back to flight.  Each
time a screen waits for a key, the view of the buffer on show must be, pixel
for pixel: status = a model (rule on line 9, 4x5 text: system, fuel, cash
ending before column DCASH, legal status, rating name, kills, tonnes held,
key help); data = F9's DATA picture of the first system at the target's x, y
(HTX); prices = a model of F10's header and 17 rows, a row higher than the
docked market.  Meanwhile the dashboard lines, the other buffer and the
commander block must not change (view only), and that buffer is the one on
show.  Back in flight (as F11's chart test): speed restored, turns summed
meanwhile dropped, that buffer's view clear with its dust redrawn and its
planet and sun records invalid, the other buffer untouched, and then
(lockstep) both buffers identical, update after update, to a run that never
opened a screen.  Random commanders and systems for each screen, every
rating; a digit that is not 1..3 opens nothing; no writes outside the
allowed areas; T-states; a PNG of the three screens.
Usage: test_screens.py [--p build/test.p] [--sym build/test.sym]
                       [--png build/screens.png] [-n 12]"""
import argparse, random, re, sys, os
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
ap.add_argument('-n', type=int, default=12, help='random commanders per screen')
a = ap.parse_args()

S = z81.symbols(a.sym)
NL, VH, BG = S['NLINES'], S['VIEWH'], S['BG']
SSIZE, VSIZE = NL * 32, VH * 32
SCR = (S['SCREEN'], S['SCREEN_B'])
FUEL, HTX, CASH, CARGO, MKT = S['FUEL'], S['HTX'], S['CASH'], S['CARGO'], S['MKT']
KILLS, RATING = S['KILLS'], S['RATING']
CMB = (S['MKTWS'], S['CMDRX'] + S['CMDRXSZ'])           # the commander block
SK, SW = S['HUPD.sk'], S['HUPD.sw']
DIGROW = 0xE7                                           # CMREL: rows 1..5 and 6..0 at once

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
        if (port >> 8) == row:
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
for mod in ('FLIGHT', 'SHIP', 'GFX', 'PLANET', 'DASH', 'COMBAT', 'GALAXY', 'MARKET', 'HYPER', 'MATHS'):
    allow(S[mod + '_START'], S[mod + '_END'])           # SMC, work bytes, KR/KP
for ws in ('SHIPWS', 'FLYWS', 'DUSTWS', 'PLWS', 'DASHWS', 'CBWS', 'CLIST', 'TOKIX', 'BST', 'HWN'):
    allow(S[ws], S[ws] + 256)
allow(S['GALWS'], S['GALWS'] + S['GALWSZ'])
allow(S['FCACHE0'], S['FCACHE0'] + 5 * S['CACHESZ'])
allow(S['CACHE0'], S['CACHE0'] + 5 * S['CACHESZ'])
allow(S['SV_FRAMES'], S['SV_FRAMES'] + 1)
allow(S['SHOWBUF'], S['SHOWBUF'] + 2)
for b in SCR:
    allow(b, b + SSIZE)
SETUP = set(ALLOWED)                    # the commander block: only the setup may write it
SETUP.update(range(*CMB))
LOW = (0x4009, 0xC000)

fails = 0
def check(name, ok, info=''):
    global fails
    if not ok:
        fails += 1
        if fails <= 30:
            print(f"FAIL {name} {info}")

def call(label, guard=True, stops=None, allowed=ALLOWED, **regs):
    """Run a routine to its return.  stops: {address: handler}; a handler runs
    when the pc gets there, then the run goes on.  Returns T-states."""
    before = mem(*LOW) if guard else None
    for r, v in regs.items():
        setattr(m, r, v)
    m.iy, m.ix = 0x4000, 0x1234
    m.sp = S['STACKTOP'] - 2
    m.memory[m.sp], m.memory[m.sp + 1] = TRAP & 0xFF, TRAP >> 8
    m.pc = S[label] if isinstance(label, str) else label
    stops = stops or {}
    for bp in stops:
        m.set_breakpoint(bp)
    m.set_breakpoint(TRAP)
    t = 0
    while m.pc != TRAP and t < 400_000_000:
        if m.pc in stops:
            stops[m.pc](t)
            m.clear_breakpoint(m.pc)    # step off it (into its CALL)
            bp = m.pc
            m.ticks_to_stop = 20
            m.run()
            t += 20 - m.ticks_to_stop
            m.set_breakpoint(bp)
            continue
        m.ticks_to_stop = 200_000
        m.run()
        t += 200_000 - m.ticks_to_stop
    for bp in stops:
        m.clear_breakpoint(bp)
    assert m.pc == TRAP and m.ix == 0x1234 and m.iy == 0x4000, label
    if guard:
        after = mem(*LOW)
        bad = [LOW[0] + i for i in range(len(after)) if after[i] != before[i] and LOW[0] + i not in allowed]
        check(f'{label} writes', not bad, [hex(x) for x in bad[:6]])
    return t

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
def first_at(n):                        # the first system at system n's x, y (HWALK)
    return next(i for i, g in enumerate(G) if (g['x'], g['y']) == (G[n]['x'], G[n]['y']))

TXMX, TXMY = S['TXMX'], S['TXMY']
def blank(): return [[0] * 256 for _ in range(VH)]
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
def px_of(buf):                         # view of a buffer -> pixel rows (1 = ink)
    v = mem(buf, buf + VSIZE)
    return [[((v[y * 32 + x // 8] ^ BG) >> (7 - (x & 7))) & 1 for x in range(256)] for y in range(VH)]
GL = mktext.glyphs()
SGLY = {tuple(g): c for c, g in fontdata.SMALL.items() if c in GL}
def ocr(px, row):                       # read a text row back
    s = ''
    for col in range(63):
        g = tuple(sum(px[TXMY + 6 * row + y][TXMX + 4 * col + k] << (7 - k) for k in range(3)) for y in range(5))
        s += ' ' if not any(g) else SGLY.get(g, '#')
    return s.rstrip()

RATINGS = ['HARMLESS', 'MOSTLY HARMLESS', 'POOR', 'AVERAGE', 'ABOVE AVERAGE', 'COMPETENT',
           'DANGEROUS', 'DEADLY', 'ELITE']
HELP = '1:STATUS  2:DATA  3:PRICES  4:FLIGHT'
def cash(): return int.from_bytes(mem(CASH, CASH + 4), 'little')
def used(): return sum(mem(CARGO, CARGO + 13)) & 255
def status_rows():                      # (column, text) per row, from the machine's commander
    c = tenths(cash())
    return {0: [(0, 'STATUS')], 2: [(0, 'SYSTEM: ' + G[m.memory[S['CURSYS']]]['name'])],
            3: [(0, f'FUEL: {tenths(rd16(FUEL))} LIGHT YEARS')],
            4: [(0, 'CASH:'), (S['DCASH'] - len(c), c + ' CR')],
            6: [(0, 'LEGAL STATUS: CLEAN')], 7: [(0, 'RATING: ' + RATINGS[m.memory[RATING]])],
            8: [(0, f'KILLS: {rd16(KILLS)}')], 9: [(0, f'CARGO: {used()} T')], 11: [(0, HELP)]}
def status_model():
    px = blank()
    for x in range(256):
        px[9][x] = 1                    # SCRN's rule
    for row, parts in status_rows().items():
        for col, s in parts:
            text(px, col, row, s)
    return px
def flat(t): return re.sub(r'\[(\w+)\]', lambda q: flat(mktext.TOKENS[mktext.NAMES[q.group(1)]][1]), t)
ITEMS = [(flat(mktext.TOKENS[mktext.NAMES['ITEM'] + 2 * i][1]), flat(mktext.TOKENS[mktext.NAMES['ITEM'] + 2 * i + 1][1]))
         for i in range(17)]
check('17 items, units T / KG / G', [u for _, u in ITEMS] == ['T'] * 13 + ['KG', 'KG', 'G', 'T'] and
      ITEMS[0][0] == 'FOOD' and ITEMS[16][0] == 'ALIEN ITEMS')
C_NAM, C_UNI, C_PRI, C_SAL, C_HLD = (S[k] for k in ('MCNAM', 'MCUNI', 'MCPRI', 'MCSAL', 'MCHLD'))
def prices_model():                     # F10's header and rows, items on rows 1..17
    px = blank()
    text(px, 0, 0, G[m.memory[S['CURSYS']]]['name'])
    rtext(px, C_PRI, 0, tenths(cash()))
    text(px, C_PRI, 0, ' CR')
    rtext(px, C_HLD, 0, str((20 - used()) & 255))
    text(px, C_HLD, 0, 'T')
    for i, (nm, un) in enumerate(ITEMS):
        text(px, C_NAM, i + 1, nm)
        text(px, C_UNI, i + 1, un)
        rtext(px, C_PRI, i + 1, tenths(4 * m.memory[MKT + 2 * i]))
        rtext(px, C_SAL, i + 1, str(m.memory[MKT + 2 * i + 1]))
        rtext(px, C_HLD, i + 1, str(m.memory[CARGO + i]))
    return px
def data_ref(buf):
    """F9's DATA picture, in buffer buf, of the first system at HTX (state restored)."""
    n = next(i for i, g in enumerate(G) if (g['x'], g['y']) == (m.memory[HTX], m.memory[HTX + 1]))
    sn = snapshot()
    m.memory[S['DRAWBUF']] = buf >> 8
    call('DATA', guard=False, a=n)
    px = px_of(buf)
    restore(sn)
    return px
MODEL = {1: status_model, 2: None, 4: prices_model}
NAME = {1: 'status', 2: 'data', 4: 'prices'}

def session(seq, hook=None, guard=True):
    """HUPD with the digit keys of seq (masks on row $E7) pressed in turn: a
    key is released when its screen waits for that (.sk), and at each wait for
    a press (.sw) hook(i, key) runs, then the next key goes down.  Returns T
    and the T each screen took from its key to its wait."""
    seq = list(seq)
    st = dict(i=0, pending=False, t0=0, ts=[])
    def at_sk(t):
        if keys:
            keys.clear()
            st['pending'] = True
            st['ts'].append(t - st['t0'])
    def at_sw(t):
        if st['pending']:
            st['pending'] = False
            if hook:
                hook(st['i'], seq[st['i']])
            st['i'] += 1
            keys[DIGROW] = seq[st['i']]
            st['t0'] = t
    keys.clear()
    keys[DIGROW] = seq[0]
    t = call(HUPD3, guard=guard, stops={SK: at_sk, SW: at_sw})
    keys.clear()
    return t, st['ts'], st['i']

# ---- 1. flight from a new game -------------------------------------------------------
call('MKSQ', guard=False)
call('MKRECIP', guard=False)
for b in SCR:
    m.set_memory_block(b, bytes([BG]) * SSIZE)
m.memory[S['DRAWBUF']] = SCR[1] >> 8
m.memory[S['HJUMP']] = 0
call('FLINIT', guard=False)
call('DINIT', guard=False)
call('HINIT', guard=False)
m.memory[S['USEED']] = 0x5C
for _ in range(10):
    update()

rnd = random.Random(23)
def commander(cur=None, tgt=None, rating=None):
    """A random commander, current system and chart target."""
    cur = rnd.randrange(256) if cur is None else cur
    call('SETCUR', allowed=SETUP, a=cur)
    tgt = rnd.randrange(256) if tgt is None else tgt
    m.memory[HTX], m.memory[HTX + 1] = G[tgt]['x'], G[tgt]['y']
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
    return cur, tgt

# ---- 2. no screen key: nothing; a digit that is not 1..3: nothing ------------------------
def nostack(sn):                        # RAM without the stack's dead bytes
    lo = S['STACKTOP'] - S['STACKSIZE'] - 0x4000
    return sn[:lo] + sn[lo + S['STACKSIZE']:]
sn = snapshot()
keys.clear()
t_idle = call(HUPD3)
check('no key: nothing changes', nostack(snapshot()) == nostack(sn))
for k in (8, 16, 24):
    keys.clear()
    keys[DIGROW] = k
    call(HUPD3)
    check(f'digit mask {k} (not 1..3): nothing changes', nostack(snapshot()) == nostack(sn))
keys.clear()

# ---- 3. one session through all three screens and back; lockstep ------------------------
commander(cur=7, tgt=129, rating=3)     # Lave; target Zaonce
sn = snapshot()
shown = SCR[bufidx()]                   # the back buffer: screens go there
back = SCR[1 - bufidx()]                # FLIPW just showed this one
before_shown, before_back = mem(shown, shown + SSIZE), mem(back, back + SSIZE)
cmb = mem(*CMB)
spd = m.memory[S['USPEED']]
racc = rd16(S['KR'] + 1)
PNG = {}
DREF = [data_ref(shown)]             # (not from inside a run: it runs DATA)
def hook(i, key):
    want = DREF[0] if key == 2 else MODEL[key]()
    got = px_of(shown)
    check(f'{NAME[key]} ({i}): picture', got == want, [ocr(got, r) for r in range(18)] if a.debug else '')
    check(f'{NAME[key]} ({i}): dashboard kept', mem(shown + VSIZE, shown + SSIZE) == before_shown[VSIZE:])
    check(f'{NAME[key]} ({i}): other buffer kept', mem(back, back + SSIZE) == before_back)
    check(f'{NAME[key]} ({i}): on show', m.memory[S['SHOWBUF'] + 1] == shown >> 8)
    check(f'{NAME[key]} ({i}): commander unchanged', mem(*CMB) == cmb)
    m.memory[S['USPEED']] = (spd + 5 + i) & 63           # KEYFR while a screen is up
    wr16(S['KR'] + 1, racc + 100 * (i + 1))
    wr16(S['KP'] + 1, rd16(S['KP'] + 1) - 7)
    PNG.setdefault(key, got)
seq = [1, 2, 4, 2, 1, 4, 1, 8]
t_sess, ts, n = session(seq, hook)
check('screens shown', n == len(seq) - 1, n)
rb = [ocr(PNG[1], r) if r != 1 else '' for r in range(12)]     # (row 1: the rule)
check('status read back', rb == ['STATUS', '', 'SYSTEM: LAVE', f'FUEL: {tenths(rd16(FUEL))} LIGHT YEARS',
                                 'CASH:' + (tenths(cash()) + ' CR').rjust(S['DCASH'] - 2), '', 'LEGAL STATUS: CLEAN',
                                 'RATING: AVERAGE', f'KILLS: {rd16(KILLS)}', f'CARGO: {used()} T', '', HELP], rb)
check('data read back: the target', ocr(PNG[2], 0) == 'DATA ON ZAONCE', ocr(PNG[2], 0))
check('prices read back: header, first and last rows',
      ocr(PNG[4], 0).startswith('LAVE') and ocr(PNG[4], 1).startswith('  FOOD') and
      ocr(PNG[4], 17).startswith('  ALIEN ITEMS') and all(ocr(PNG[4], r) for r in range(18)),
      [ocr(PNG[4], r) for r in (0, 1, 17)])
check('back to flight: the flight picture on show, the screens\' buffer drawn next',
      m.memory[S['SHOWBUF'] + 1] == back >> 8 and db() == shown >> 8)
check('speed restored', m.memory[S['USPEED']] == spd)
check('turns summed meanwhile dropped', rd16(S['KR'] + 1) == rd16(S['KR'] + 3) and rd16(S['KP'] + 1) == rd16(S['KP'] + 3))
want = blank()
doff = m.memory[S['UDOLD']] ^ 6 ^ 8     # that buffer's dust offset
for k in range(S['NDUST']):
    d = S['DUST'] + k * S['DSZ'] + doff
    want[m.memory[d + 1]][m.memory[d]] ^= 1
check('repaired view: clear, dust at its old positions', px_of(shown) == want)
check('repaired: dashboard kept', mem(shown + VSIZE, shown + SSIZE) == before_shown[VSIZE:])
check('other buffer untouched', mem(back, back + SSIZE) == before_back)
bst = S['BST'] + (0 if shown == SCR[0] else 2 * S['RSZ'])
check('planet, sun records invalid', m.memory[bst + S['RS_R']] == 0xFF and m.memory[bst + S['RSZ'] + S['RS_R']] == 0xFF)
check('commander unchanged by the session', mem(*CMB) == cmb)
check('HJUMP still 0', m.memory[S['HJUMP']] == 0)
after = snapshot()
def lockstep(name, after):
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
lockstep('the session', after)
T1 = {}
for key in (1, 2, 4):                   # each screen alone, then back
    restore(sn)
    t, ts1, _ = session([key, 16])
    T1[key] = (t, ts1[0])
    lockstep(NAME[key], snapshot())
restore(sn)
update()                                # the other buffer is the back one now
commander(cur=7, tgt=129, rating=3)
sn = snapshot()
shown, back = SCR[bufidx()], SCR[1 - bufidx()]
before_shown, before_back = mem(shown, shown + SSIZE), mem(back, back + SSIZE)
cmb = mem(*CMB)
spd, racc = m.memory[S['USPEED']], rd16(S['KR'] + 1)
DREF[0] = data_ref(shown)
session([4, 2, 1, 8], hook)
lockstep('a session in the other buffer', snapshot())

# ---- 4. random commanders and systems, every rating ----------------------------------------
restore(sn)
for k in range(max(a.n, 9)):
    cur, tgt = commander(rating=k if k < 9 else None)
    for _ in range(2):
        update()
    shown, back = SCR[bufidx()], SCR[1 - bufidx()]
    before_shown, before_back = mem(shown, shown + SSIZE), mem(back, back + SSIZE)
    cmb = mem(*CMB)
    spd, racc = m.memory[S['USPEED']], rd16(S['KR'] + 1)
    DREF[0] = data_ref(shown)
    bad = fails
    session(rnd.sample([1, 2, 4], 3) + [rnd.choice([8, 16])], hook)
    if fails != bad:
        print(f'  (commander {k}: system {cur} {G[cur]["name"]}, target {tgt}, cash {cash()}, '
              f'kills {rd16(KILLS)}, rating {m.memory[RATING]})')
    check(f'commander {k}: back in flight', m.memory[S['SHOWBUF'] + 1] == back >> 8 and m.memory[S['USPEED']] == spd)

# ---- T-states ----------------------------------------------------------------------
print(f"HUPD after FLIPW, no key: {t_idle} T")
for key in (1, 2, 4):
    print(f"{NAME[key]}: drawn in {T1[key][1]:,} T ({T1[key][1] / 22909 / 50:.2f} s at F1's 22,909 T per frame); "
          f"open + back {T1[key][0]:,} T")

if a.png:
    from PIL import Image
    im = Image.new('1', (256, 3 * VH + 8), 1)
    for j, key in enumerate((1, 2, 4)):
        for y in range(VH):
            for x in range(256):
                im.putpixel((x, j * (VH + 4) + y), 0 if PNG[key][y][x] else 1)
    im.resize((512, 2 * (3 * VH + 8))).save(a.png)
    print('wrote', a.png)
print('FAILED' if fails else 'all P2c tests passed', f'({fails} failures)' if fails else '')
sys.exit(1 if fails else 0)
