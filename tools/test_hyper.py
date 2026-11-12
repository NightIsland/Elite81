#!/usr/bin/env python3
"""F11 tests: hyperspace and fuel in the Z80 emulator (P2e: the chart is key
4 / 5 in flight, any digit leaves it, 0 back to flight; H jumps).

HINIT: a new game (galaxy 1 at Lave, MINIT's commander, 7.0 LY of fuel, the
start view) and an arrival (market of the new system at MFLUCT, commander
kept, planet and station 32,768 further out, outside the safe zone).  HUPD
(entered after its FLIPW; MKEY trapped and fed keys): no key, 0, 1-3, S, C
and H out of range do nothing; 4 opens the chart on the buffer on show, and after every key that buffer must
be exactly CHART's picture EOR the marker (bars x-1..x+2 on lines y-2, y+3)
and "NAME d.d/f.f" on row 0, for the target an independent galaxy model
gives (CLIST order = galaxy order inside the chart window; distance as
Elite); O / P step and wrap, Q / A nothing; 0 returns: speed restored, turns summed on
the chart dropped, that buffer's view cleared with its dust redrawn and its
planet records invalid, the other buffer untouched, and then (lockstep) both
buffers identical, update after update, to a run that never opened the
chart; H refused (back to flight) at distance 0 or beyond the fuel; H in range: fuel
-= distance, the target current (CURSYS, CURX, CURY), the picture = chart
EOR the tunnel model, FLY reached; every chart entry of several systems
(marker, text, jump target number); no writes outside the allowed areas;
T-states; a PNG (chart with marker, tunnel).
Usage: test_hyper.py [--p build/test.p] [--sym build/test.sym]
                     [--png build/hyper.png] [-n 12]"""
import argparse, math, random, re, sys, os
import _vendorpath  # noqa: F401
import z80
import z81                      # T1: shared loader (.P + test extension)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fontdata, mktext

ap = argparse.ArgumentParser()
ap.add_argument('--p', default='build/test.p')
ap.add_argument('--sym', default='build/test.sym')
ap.add_argument('--png')
ap.add_argument('--debug', action='store_true')
ap.add_argument('-n', type=int, default=12, help='systems whose whole chart is checked')
a = ap.parse_args()
DEBUG = a.debug

S = z81.symbols(a.sym)
NL, VH, BG = S['NLINES'], S['VIEWH'], S['BG']
SSIZE, VSIZE = NL * 32, VH * 32
SCR = (S['SCREEN'], S['SCREEN_B'])
HW = S['HYPWS']
FUEL, HCP, HTX, HDST = S['FUEL'], S['HCP'], S['HTX'], S['HDST']
CENX, CENY, CHCY = S['CENX'], S['CENY'], S['CHCY']

m = z80.Z80Machine()
z81.load(m, a.p, S)
TRAP = 0x3FF0
m.memory[TRAP] = 0x76
for bp in (TRAP, S['FLY'], S['DEAD']):
    m.set_breakpoint(bp)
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
def rd24(ad):
    v = m.memory[ad] | m.memory[ad + 1] << 8 | m.memory[ad + 2] << 16
    return v - (1 << 24) if v & 0x800000 else v
def snapshot(): return bytes(m.memory[0x4000:0xC000])
def restore(sn): m.set_memory_block(0x4000, sn)

ALLOWED = set()
def allow(lo, hi): ALLOWED.update(range(lo, hi))
allow(S['STACKTOP'] - 96, S['STACKTOP'])
for mod in ('FLIGHT', 'SHIP', 'GFX', 'PLANET', 'DASH', 'COMBAT', 'GALAXY', 'MARKET', 'HYPER', 'MATHS'):
    allow(S[mod + '_START'], S[mod + '_END'])           # SMC, work bytes, KR/KP, HJUMP
for ws in ('SHIPWS', 'FLYWS', 'DUSTWS', 'PLWS', 'DASHWS', 'CBWS', 'CLIST', 'TOKIX', 'BST', 'HWN'):
    allow(S[ws], S[ws] + 256)
allow(S['GALWS'], S['GALWS'] + S['GALWSZ'])
allow(S['MKTWS'], S['MKTWS'] + S['MKTWSZ'])
allow(HW, HW + S['HYPWSZ'])
allow(S['CMDRX'], S['CMDRX'] + S['CMDRXSZ'])            # P2a: MINIT clears the commander block
allow(S['FCACHE0'], S['FCACHE0'] + 5 * S['CACHESZ'])
allow(S['CACHE0'], S['CACHE0'] + 5 * S['CACHESZ'])
allow(S['SV_FRAMES'], S['SV_FRAMES'] + 1)
allow(S['SHOWBUF'], S['SHOWBUF'] + 2)
for b in SCR:
    allow(b, b + SSIZE)
LOW = (0x4009, 0xC000)

fails = 0
def check(name, ok, info=''):
    global fails
    if not ok:
        fails += 1
        if fails <= 30:
            print(f"FAIL {name} {info}")

KEYHOOK = [None]
def call(label, guard=True, mkey=None, **regs):
    """Run a routine to its return (or FLY / DEAD).  mkey(): the mask MKEY
    returns each time it is called (trapped).  Returns T-states."""
    before = mem(*LOW) if guard else None
    for r, v in regs.items():
        setattr(m, r, v)
    m.iy, m.ix = 0x4000, 0x1234
    m.sp = S['STACKTOP'] - 2
    m.memory[m.sp], m.memory[m.sp + 1] = TRAP & 0xFF, TRAP >> 8
    m.pc = S[label] if isinstance(label, str) else label
    if mkey:
        m.set_breakpoint(S['MKEY'])
    t = 0
    while m.pc not in (TRAP, S['FLY'], S['DEAD']) and t < 400_000_000:
        if mkey and m.pc == S['MKEY']:
            m.a = mkey()
            m.pc = rd16(m.sp)
            m.sp += 2
            continue
        m.ticks_to_stop = 200_000
        m.run()
        t += 200_000 - m.ticks_to_stop
    if mkey:
        m.clear_breakpoint(S['MKEY'])
    assert m.pc in (TRAP, S['FLY'], S['DEAD']) and m.ix == 0x1234 and m.iy == 0x4000, label
    if guard:
        after = mem(*LOW)
        bad = [LOW[0] + i for i in range(len(after)) if after[i] != before[i] and LOW[0] + i not in ALLOWED]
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
        gov = (w1 >> 3) & 7
        d = dict(x=w1 >> 8, y=w0 >> 8, eco=(w0 >> 8) & 7 | (2 if gov <= 1 else 0))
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
QQ23 = [(19, -2, 6, 0x01), (20, -1, 10, 0x03), (65, -3, 2, 0x07), (40, -5, 226, 0x1F),
        (83, -5, 251, 0x0F), (196, 8, 54, 0x03), (235, 29, 8, 0x78), (154, 14, 56, 0x03),
        (117, 6, 40, 0x07), (78, 1, 17, 0x1F), (124, 13, 29, 0x07), (176, -9, 220, 0x3F),
        (32, -1, 53, 0x03), (97, -1, 66, 0x07), (171, -2, 55, 0x1F), (45, -1, 250, 0x0F),
        (53, 15, 192, 0x07)]
def market(eco, f):                     # Elite GVL (see test_market.py)
    out = []
    for i, (base, fac, bq, mask) in enumerate(QQ23):
        ch, pr = f & mask, eco * fac
        q = (bq + ch - pr) & 255
        q = 0 if q & 128 else q & 63
        out += [(base + ch + pr) & 255, 0 if i == 16 else q]
    return bytes(out)

def px_of(buf):                         # view of a buffer -> pixel rows (1 = ink)
    v = mem(buf, buf + VSIZE)
    return [[((v[y * 32 + x // 8] ^ BG) >> (7 - (x & 7))) & 1 for x in range(256)] for y in range(VH)]
def text(px, col, row, s):              # 4x5 (SCHR), 64 columns, 6-line rows, EOR
    for ch in s:
        if ch != ' ':
            for yy, b in enumerate(fontdata.SMALL[ch]):
                for xx in range(3):
                    if b & (0x80 >> xx):
                        px[row * 6 + S['TXMY'] + yy][4 * col + S['TXMX'] + xx] ^= 1
        col += 1
        assert col <= 64
def tenths(v): return f"{v // 10}.{v % 10}"
def marker(px, cur, k, fuel):           # what HMARK EORs for CLIST entry k
    t = G[visible(cur)[k]]
    c = G[cur]
    x, y = 128 + 4 * (t['x'] - c['x']), CHCY + 2 * (t['y'] - c['y'])
    for yy in (y - 2, y + 3):
        for xx in range(max(x - 1, 0), x + 3):
            px[yy][xx] ^= 1
    text(px, S['HCOL'], 0, f"{t['name']} {tenths(dist(c, t))}/{tenths(fuel)}")
def tunnel(px):
    for r in range(2, CENY, 2):
        for yy in range(CENY - r, CENY + r):
            for xx in range(CENX - 2 * r, CENX + 2 * r):
                px[yy][xx] ^= 1
def xor(p, q): return [[u ^ v for u, v in zip(r1, r2)] for r1, r2 in zip(p, q)]
def blank(): return [[0] * 256 for _ in range(VH)]

def flat(t): return re.sub(r'\[(\w+)\]', lambda q: flat(mktext.TOKENS[mktext.NAMES[q.group(1)]][1]), t).replace('{NL}', '')
def help_bytes(letters, digits):        # P2e: lines VIEWH.. of a screen: rows 21, 22
    px = [[0] * 256 for _ in range(NL)]
    text(px, 0, 21, letters)
    text(px, 0, 22, digits)
    return bytes(sum(px[y][8 * x + k] << (7 - k) for k in range(8)) ^ BG for y in range(VH, NL) for x in range(32))
HELPB = help_bytes(flat(mktext.TOKENS[mktext.NAMES['CHH']][1]), flat(mktext.TOKENS[mktext.NAMES['FHLP']][1]))
def chart_ref(buf):
    """CHART's own picture in buffer buf (machine state restored after)."""
    sn = snapshot()
    m.memory[S['DRAWBUF']] = buf >> 8
    call('CHART', guard=False)
    px = px_of(buf)
    lst = mem(S['CLIST'], S['CLIST'] + 7 * 21)
    end = m.memory[S['CLP']]
    restore(sn)
    return px, lst, end

# ---- 1. new game ---------------------------------------------------------------------
t_mksq = call('MKSQ', guard=False)
t_mkrecip = call('MKRECIP', guard=False)
for b in SCR:
    m.set_memory_block(b, bytes([BG]) * SSIZE)
m.memory[S['DRAWBUF']] = SCR[1] >> 8
m.memory[S['HJUMP']] = 0
call('FLINIT', guard=False)
call('DINIT', guard=False)
m.set_memory_block(HW, bytes([0xA5]) * S['HYPWSZ'])      # power-on garbage
t_new = call('HINIT', guard=False)
check('new game: fuel 7.0 LY (word)', rd16(FUEL) == 70, rd16(FUEL))
check('new game: Lave current', (m.memory[S['CURSYS']], m.memory[S['CURX']], m.memory[S['CURY']]) == (7, 20, 173))
check('new game: 100.0 Cr, empty hold', rd16(S['CASH']) == 1000 and mem(S['CARGO'], S['CARGO'] + 17) == bytes(17))
check('new game: start view', (rd24(S['PPOS'] + 6), rd24(S['STBLK'] + 6), m.memory[S['PLON']]) == (23845, 2000, 1))
check('new game: HJUMP 0', m.memory[S['HJUMP']] == 0)
check('new game: TOKIX', rd16(S['TOKIX']) == S['TOKTAB'])
check('new game: target here, distance 0 (P2e)', (m.memory[HTX], m.memory[HTX + 1], rd16(HDST)) == (20, 173, 0))
CKT = S['CKTAB']
m.set_memory_block(CKT + 3, bytes([0x18, 0xBF, 0x10]))  # flight keys (DKINIT): H, 1..3 off
m.memory[S['USEED']] = 0x5C

# a few updates of flight from the start view (traders spawn)
for _ in range(10):
    update()
# ---- 2. HUPD with no key, 0, 1..3, H out of range: nothing -----------------------
def nostack(sn_):                       # (HUPD calls CKEY, which leaves a return address in dead stack)
    lo = S['STACKTOP'] - S['STACKSIZE'] - 0x4000
    lo2 = S['SDISP'] + 1 - 0x4000       # (CKEY's index, SMC)
    sn_ = sn_[:lo2] + sn_[lo2 + 1:]
    return sn_[:lo - 1] + sn_[lo - 1 + S['STACKSIZE']:]
sn = snapshot()
keys.clear()
t_idle = call(HUPD3)
check('no key: nothing changes', nostack(snapshot()) == nostack(sn))
for row, bit, name in ((0xEF, 1, '0'), (0xF7, 1, '1'), (0xF7, 2, '2'), (0xF7, 4, '3'), (0xFD, 2, 'S'), (0xFE, 8, 'C')):
    keys.clear()
    keys[row] = bit
    call(HUPD3)
    check(f'key {name} in flight: nothing changes', nostack(snapshot()) == nostack(sn))
for d, f in ((0, 70), (30, 29)):
    wr16(HDST, d)
    wr16(FUEL, f)
    sn = snapshot()
    keys.clear()
    keys[0xBF] = 0x10
    call(HUPD3)
    check(f'H, distance {d}, fuel {f}: nothing', nostack(snapshot()) == nostack(sn))
keys.clear()
wr16(HDST, 0)
wr16(FUEL, 70)
sn = snapshot()

# ---- 3. chart session, back to flight; lockstep against no chart -------------------
CROW = (0xF7, 0x08)                     # P2e: 4 opens the chart
KM = {'P': 1, 'O': 2, 'A': 4, 'Q': 8, '0': 16, 'H': 16}
KIX = {'0': 0, 'H': S['CKH']}           # CKEY's index for a command key
def session(seq, hook=None, guard=True):
    """HUPD with 4 down; seq = keys for MKEY (a list, consumed; '0', 'H':
    the command bit, with CKEY's index set).  At each MKEY call hook(i) runs
    first.  Returns T, MKEY calls."""
    n = [0]
    def mk():
        if hook:
            hook(n[0])
        n[0] += 1
        k = seq.pop(0)
        if k in KIX:
            m.memory[S['SDISP'] + 1] = KIX[k]
        return KM[k]
    keys.clear()
    keys[CROW[0]] = CROW[1]
    t = call(HUPD3, guard=guard, mkey=mk)
    keys.clear()
    return t, n[0]

cur = m.memory[S['CURSYS']]
shown = SCR[bufidx()]                   # the back buffer: the chart goes there
back = SCR[1 - bufidx()]                # FLIPW just showed this one
ref, lst, end = chart_ref(shown)
vis = visible(cur)
check('CLIST = galaxy order in the window', end == 7 * len(vis) and
      [(lst[7 * k], lst[7 * k + 1]) for k in range(len(vis))] ==
      [((128 + 4 * (G[i]['x'] - G[cur]['x'])) & 255, CHCY + 2 * (G[i]['y'] - G[cur]['y'])) for i in vis])
before_shown, before_back = mem(shown, shown + SSIZE), mem(back, back + SSIZE)
fuel = rd16(FUEL)
N = len(vis)
rnd = random.Random(11)
seq = [rnd.choice('PPPO') for _ in range(2 * N + 3)]
want_k = [0]
for kk in seq:
    want_k.append((want_k[-1] + (1 if kk == 'P' else -1)) % N)
seq.append('0')
spd = m.memory[S['USPEED']]
racc = rd16(S['KR'] + 1)
def hook(i):
    k = want_k[i]
    check(f'cursor {i}', rd16(HCP) == S['CLIST'] + 7 * k, (hex(rd16(HCP)), k))
    t = G[vis[k]]
    check(f'target {i}', (m.memory[HTX], m.memory[HTX + 1], rd16(HDST)) == (t['x'], t['y'], dist(G[cur], t)))
    want = blank()
    marker(want, cur, k, fuel)
    check(f'picture {i}', px_of(shown) == xor(ref, want))
    check(f'help rows {i}', mem(shown + VSIZE, shown + SSIZE) == HELPB)
    check(f'other buffer kept {i}', mem(back, back + SSIZE) == before_back)
    check(f'chart on show {i}', m.memory[S['SHOWBUF'] + 1] == shown >> 8)
    m.memory[S['USPEED']] = (spd + 5 + i) & 63           # KEYFR while on the chart
    wr16(S['KR'] + 1, racc + 100 * (i + 1))
    wr16(S['KP'] + 1, rd16(S['KP'] + 1) - 7)
    if i == 0:
        global PNG_CHART
        PNG_CHART = px_of(shown)
t_sess, ncalls = session(list(seq), hook)
check('MKEY calls', ncalls == len(seq), ncalls)
check('back to flight: the flight picture on show, the chart buffer drawn next',
      m.memory[S['SHOWBUF'] + 1] == back >> 8 and db() == shown >> 8)
check('speed restored', m.memory[S['USPEED']] == spd)
check('turns on the chart dropped', rd16(S['KR'] + 1) == rd16(S['KR'] + 3) and rd16(S['KP'] + 1) == rd16(S['KP'] + 3))
want = blank()
doff = m.memory[S['UDOLD']] ^ 6 ^ 8     # the chart buffer's dust offset
for k in range(S['NDUST']):
    d = S['DUST'] + k * S['DSZ'] + doff
    want[m.memory[d + 1]][m.memory[d]] ^= 1
check('repaired view: clear, dust at its old positions', px_of(shown) == want)
check('repaired: dashboard copied from the other buffer (P2e)', mem(shown + VSIZE, shown + SSIZE) == before_back[VSIZE:])
dst = S['DSTA']
check('repaired: dashboard state copied', mem(dst, dst + S['DSTSZ']) == mem(dst + S['DSTSZ'], dst + 2 * S['DSTSZ']))
check('other buffer untouched', mem(back, back + SSIZE) == before_back)
bst = S['BST'] + (0 if shown == SCR[0] else 2 * S['RSZ'])
check('planet, sun records invalid', m.memory[bst + S['RS_R']] == 0xFF and m.memory[bst + S['RSZ'] + S['RS_R']] == 0xFF)
check('HJUMP still 0', m.memory[S['HJUMP']] == 0)
after_chart = snapshot()
restore(sn)
t_q, _ = session(['0'])                 # open, one marker on/off, back
restore(sn)
t_pq, _ = session(['P', '0'])
restore(after_chart)
pics = []
for _ in range(8):
    update()
    pics.append((mem(SCR[0], SCR[0] + SSIZE), mem(SCR[1], SCR[1] + SSIZE)))
restore(sn)
m.memory[S['USPEED']] = spd
same = 0
for k in range(8):
    update()
    now = (mem(SCR[0], SCR[0] + SSIZE), mem(SCR[1], SCR[1] + SSIZE))
    same += now == pics[k]
    if now != pics[k] and DEBUG:
        for b in range(2):
            diff = [i for i in range(SSIZE) if now[b][i] != pics[k][b][i]]
            if diff:
                print('update', k, 'buffer', b, len(diff), 'bytes', [(i % 32 * 8, i // 32) for i in diff[:12]])
check('lockstep: 8 updates after the chart = never opened', same == 8, f'{same} of 8')
restore(after_chart)

# ---- 4. jumps refused, jump made -------------------------------------------------------
def open_at(k, then, fuel_):
    """Chart of the current system, P k times, then the keys 'then'."""
    wr16(FUEL, fuel_)
    m.memory[HCP] = 0                   # (P2e: the cursor is kept; first star)
    return session(['P'] * k + list(then))
cur = m.memory[S['CURSYS']]
vis = visible(cur)
k0 = vis.index(cur)
_, n = open_at(k0, ['H'], 70)
check('distance 0: refused, back to flight', n == k0 + 1 and m.pc == TRAP and rd16(FUEL) == 70 and
      m.memory[S['SHOWBUF'] + 1] != db())
far = max(range(len(vis)), key=lambda k: dist(G[cur], G[vis[k]]))
dfar = dist(G[cur], G[vis[far]])
_, n = open_at(far, ['H'], dfar - 1)
check('beyond the fuel: refused, back to flight', n == far + 1 and m.pc == TRAP and rd16(FUEL) == dfar - 1)
near = min((k for k in range(len(vis)) if vis[k] != cur), key=lambda k: dist(G[cur], G[vis[k]]))
tgt = vis[near]
dn = dist(G[cur], G[tgt])
m.set_memory_block(S['CASH'], bytes([0x12, 0x34, 0x05, 0]))
cargo = bytes(range(3, 20))
m.set_memory_block(S['CARGO'], cargo)
m.memory[S['DENRG']], m.memory[S['DSHLD']] = 77, 33      # P2a: kept on arrival
wr16(S['KILLS'], 1234)
m.memory[S['RATING']] = 5
shown = SCR[bufidx()]
ref, _, _ = chart_ref(shown)
sn_j = snapshot()
t_jump, n = open_at(near, ['H'], dn)
check('jump: FLY reached', m.pc == S['FLY'] and n == near + 1)
check('jump: fuel -= distance', rd16(FUEL) == 0)
check('jump: target current', (m.memory[S['CURSYS']], m.memory[S['CURX']], m.memory[S['CURY']]) ==
      (tgt, G[tgt]['x'], G[tgt]['y']))
check('jump: HJUMP set', m.memory[S['HJUMP']] != 0)
want = blank()
tunnel(want)
PNG_TUN = px_of(shown)
check('jump: chart EOR tunnel', PNG_TUN == xor(ref, want))
check('jump: distance now 0 (the target is here)', rd16(HDST) == 0)
after_j = snapshot()
restore(sn_j)                           # H from flight, no screen: the same jump
call('HMARK', guard=False)              # (HDST for the chart's first entry...)
m.memory[HTX], m.memory[HTX + 1] = G[tgt]['x'], G[tgt]['y']
wr16(HDST, dn)
wr16(FUEL, dn)
keys.clear()
keys[0xBF] = 0x10
shown_f = SCR[bufidx()]
fl_ref = px_of(shown_f)
call(HUPD3, guard=False)
keys.clear()
check('H from flight: FLY, the target current, fuel 0', m.pc == S['FLY'] and m.memory[S['CURSYS']] == tgt and
      rd16(FUEL) == 0 and m.memory[S['HJUMP']] != 0)
want = blank()
tunnel(want)
check('H from flight: tunnel over the picture on show', px_of(shown_f) == xor(fl_ref, want))
restore(after_j)

# ---- 5. arrival (FLY's start, as FLY runs it) ----------------------------------------
for b in SCR:
    m.set_memory_block(b, bytes([BG]) * SSIZE)
m.memory[S['DRAWBUF']] = SCR[1] >> 8
call('FLINIT', guard=False)
call('DINIT', guard=False)
check('DINIT fills energy and shields', (m.memory[S['DENRG']], m.memory[S['DSHLD']]) == (255, 255))
wr16(S['KR'] + 1, rd16(S['KR'] + 1) + 333)
t_arr = call('DKINIT', guard=False)     # FLY's start: turns dropped, flight keys, HINIT
check('arrival: turns dropped (DKINIT)', rd16(S['KR'] + 1) == rd16(S['KR'] + 3) and rd16(S['KP'] + 1) == rd16(S['KP'] + 3))
check('arrival: flight keys', mem(CKT + 3, CKT + 6) == bytes([0x18, 0xBF, 0x10]))
check('arrival: HJUMP cleared', m.memory[S['HJUMP']] == 0)
check('arrival: energy and shields as at the jump (P2a)',
      (m.memory[S['DENRG']], m.memory[S['DSHLD']]) == (77, 33),
      (m.memory[S['DENRG']], m.memory[S['DSHLD']]))
check('arrival: kills and rating kept', (rd16(S['KILLS']), m.memory[S['RATING']]) == (1234, 5))
check('arrival: commander kept', mem(S['CASH'], S['CASH'] + 4) == bytes([0x12, 0x34, 0x05, 0]) and
      mem(S['CARGO'], S['CARGO'] + 17) == cargo and rd16(FUEL) == 0)
check('arrival: still the target', m.memory[S['CURSYS']] == tgt)
check('arrival: market of the new system', mem(S['MKT'], S['MKT'] + 34) ==
      market(G[tgt]['eco'], m.memory[S['MFLUCT']]))
def look(n):                                    # P2d: the system's look (seeds)
    sd = [0x5A4A, 0x0248, 0xB753]
    for _ in range(4 * n):
        sd = [sd[1], sd[2], (sd[0] + sd[1] + sd[2]) & 0xFFFF]
    b = [sd[0] & 255, sd[0] >> 8, sd[1] & 255, sd[1] >> 8, sd[2] & 255, sd[2] >> 8]
    rad = ((b[5] & 15) + 11) * 256 + b[3]
    return ((((b[0] & 31) - 16) * 256, 0), (rad * 4) >> 8,
            (((b[4] & 7) - 4) << 16, ((b[3] & 3) - 2) << 16, ((b[1] & 15) + 4) << 16), (b[2] & 63) | 64)
lk = look(tgt)
check('arrival: planet, station 32,768 further', (rd24(S['PPOS'] + 6), rd24(S['STBLK'] + 6)) == (23845 + 32768, 2000 + 32768))
check('arrival: the target system\'s look (P2d)', ((rd24(S['PPOS']), rd24(S['PPOS'] + 3)), m.memory[S['PK']],
      tuple(rd24(S['SPOS'] + 3 * c) for c in range(3)), m.memory[S['SK']]) == lk, (tgt, lk))
check('arrival: compass on the planet', rd16(S['DCPTR']) == S['PPOS'])
m.memory[S['USEED']] = 0x33
for _ in range(6):
    update()
check('arrival: outside the safe zone', m.memory[S['PLSAFE']] == 0 and rd16(S['STPTR']) == S['STBLK'])
px = px_of(SCR[1 - bufidx()])
check('arrival: planet drawn', sum(map(sum, px)) > 200)
call('FLINIT', guard=False)            # DEAD -> FLY: a new game again
call('HINIT', guard=False)
check('after arrival, FLY again = new game', (rd16(FUEL), m.memory[S['CURSYS']], rd16(S['CASH'])) == (70, 7, 1000))
check('new game: commander extras clear (kills, rating)', mem(S['CMDRX'], S['CMDRX'] + S['CMDRXSZ']) ==
      bytes(S['CMDRXSZ']))

# ---- 6. every chart entry of several systems ------------------------------------------
rnd = random.Random(5)
systems = [7] + [rnd.randrange(256) for _ in range(a.n - 1)]
t_step = []
same_xy = []
for cur in systems:
    call('SETCUR', guard=False, a=cur)
    m.memory[HCP] = 0                   # (as a jump leaves it: P2e keeps the cursor per system)
    for _ in range(2):
        update()
    vis = visible(cur)
    shown = SCR[bufidx()]
    ref, _, _ = chart_ref(shown)
    fuel = rnd.randrange(200)
    wr16(FUEL, fuel)
    bad = [0]
    def h(i):
        if i < len(vis):
            want = blank()
            marker(want, cur, i, fuel)
            if px_of(shown) != xor(ref, want):
                bad[0] += 1
    sn = snapshot()
    t, n = session(['P'] * len(vis) + ['A', 'Q', '0'], h)
    check(f'system {cur}: every entry; A, Q do nothing', bad[0] == 0 and n == len(vis) + 3, (bad[0], n))
    t_step.append(t)
    for k in rnd.sample(range(len(vis)), min(3, len(vis))):
        if vis[k] == cur:
            continue
        restore(sn)
        wr16(FUEL, 255)
        d = dist(G[cur], G[vis[k]])
        if d == 0:                      # another system at our x, y: refused
            session(['P'] * k + ['H'], guard=False)
            check(f'system {cur} -> {vis[k]}: distance 0 refused', m.pc == TRAP and rd16(FUEL) == 255)
            same_xy.append((cur, vis[k]))
            continue
        session(['P'] * k + ['H'], guard=False)
        check(f'system {cur} -> {vis[k]}', m.pc == S['FLY'] and m.memory[S['CURSYS']] == vis[k] and
              rd16(FUEL) == 255 - d, (m.memory[S['CURSYS']], vis[k]))
    restore(sn)

# ---- T-states ----------------------------------------------------------------------
if same_xy:
    print('targets at distance 0 (same x, dy = 1: Elite halves dy), refused as Elite does:', same_xy)
print(f"HUPD after FLIPW, no key: {t_idle} T")
print(f"HINIT new game {t_new:,} T, arrival {t_arr:,} T (both incl. CBINIT)")
print(f"chart: open + back {t_q:,} T; one step (marker off and on) {t_pq - t_q:,} T; "
      f"session of {ncalls - 1} steps {t_sess:,} T")
print(f"chart, every entry and back, {len(systems)} systems: mean {sum(t_step) // len(t_step):,} T")
print(f"jump (open, {near} steps, walk, SETCUR, tunnel): {t_jump:,} T; "
      f"beyond the chart ~{t_jump - t_q - near * (t_pq - t_q):,} T; then FLY: MKSQ {t_mksq:,} + MKRECIP {t_mkrecip:,} T")

if a.png:
    from PIL import Image
    im = Image.new('1', (256, 2 * VH + 4), 1)
    for y in range(VH):
        for x in range(256):
            im.putpixel((x, y), 0 if PNG_CHART[y][x] else 1)
            im.putpixel((x, VH + 4 + y), 0 if PNG_TUN[y][x] else 1)
    im.resize((512, 2 * (2 * VH + 4))).save(a.png)
    print('wrote', a.png)
print('FAILED' if fails else 'all F11 tests passed', f'({fails} failures)' if fails else '')
sys.exit(1 if fails else 0)
