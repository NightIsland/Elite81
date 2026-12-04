#!/usr/bin/env python3
"""F12 tests: docking, launch and the docked menu in the Z80 emulator.

DKUPD against a model of Elite's checks (ISDK), on random and edge cases:
station in a slot (PLSAFE) within DKR in every axis, else straight on to
CBUPD with nothing changed; near: docks (DOCK) when z > 0, |x|, |y| < z/2,
|roof x hi| >= 53 and nose z hi <= -58, else crashes (energy 0) at speed >=
DKSLOW or bumps (speed 0, station z + 256, DKDMG through OUCH).
DOCKED (new game through DKINIT: F11's commander, then docked at Lave): the
docked keys set and the status screen up (P2e: read back; the docked screens
and keys themselves are test_screens.py's); 0 launches: tunnel over the
screen, FLY reached; DKINIT after it: the commander kept, station DKBEH
behind, planet ahead, KEYFR sums and the fire latch cleared, the flight keys
set; arrival goes to F11.  Flight: after a launch nothing docks
or crashes; flying at a station with the slot facing us and horizontal
docks through STEPF and DKUPD; with the slot vertical it crashes.  No writes
outside the allowed areas; T-states; a PNG of the docked screen.
Usage: test_dock.py [--p build/test.p] [--sym build/test.sym]
                    [--png build/dock.png] [-n 4000]"""
import argparse, math, random, sys, os
import _vendorpath  # noqa: F401
import z80
import z81
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fontdata, mktext

ap = argparse.ArgumentParser()
ap.add_argument('--p', default='build/test.p')
ap.add_argument('--sym', default='build/test.sym')
ap.add_argument('--png')
ap.add_argument('-n', type=int, default=4000, help='random DKUPD cases')
a = ap.parse_args()
rnd = random.Random(12)

S = z81.symbols(a.sym)
NL, VH, BG = S['NLINES'], S['VIEWH'], S['BG']
SSIZE, VSIZE = NL * 32, VH * 32
SCR = (S['SCREEN'], S['SCREEN_B'])
CENX, CENY = S['CENX'], S['CENY']
FUEL, HTX, CASH = S['FUEL'], S['HTX'], S['CASH']
DKR, DKSLOW, DKDMG, DKBEH, DKFP = (S[k] for k in ('DKR', 'DKSLOW', 'DKDMG', 'DKBEH', 'DKFP'))
DKFAST, DKHOR, DKSIDE, DKROOF = (S[k] for k in ('DKFAST', 'DKHOR', 'DKSIDE', 'DKROOF'))
SZ, SNOSE, SSIDE = S['S_Z'], S['S_NOSE'], S['S_SIDE']
WAIT = S['MKEY']                        # P2e: every screen waits in MKEY

m = z80.Z80Machine()
z81.load(m, a.p, S)
TRAP = 0x3FF0
m.memory[TRAP] = 0x76
once = [0]                              # keys 1..5: pressed for one read of row $F7
ckey = [0]                              # F15b: C down
def port_in(port):
    if (port & 0xFF) == 0xCF or port & 1:
        return 0xFF
    v = 0
    if port >> 8 == 0xF7 and once[0]:
        v, once[0] = once[0], 0
    if port >> 8 == 0xFE and ckey[0]:       # F15b: C held (row $FE bit 3)
        v |= 8
    return 0xFF & ~v
m.set_input_callback(port_in)
m.set_output_callback(lambda p, v: None)

def mem(lo, hi): return bytes(m.memory[lo:hi])
def rd16(ad): return m.memory[ad] | m.memory[ad + 1] << 8
def wr16(ad, v): m.memory[ad], m.memory[ad + 1] = v & 255, (v >> 8) & 255
def rds16(ad):
    v = rd16(ad)
    return v - 65536 if v & 0x8000 else v
def rd24(ad):
    v = m.memory[ad] | m.memory[ad + 1] << 8 | m.memory[ad + 2] << 16
    return v - (1 << 24) if v & 0x800000 else v
def wr24(ad, v):
    for k in range(3):
        m.memory[ad + k] = (v >> 8 * k) & 255
def snapshot(): return bytes(m.memory[0x4000:0xC000])
def restore(sn): m.set_memory_block(0x4000, sn)
def cash(): return int.from_bytes(mem(CASH, CASH + 4), 'little')

ALLOWED = set()
def allow(lo, hi): ALLOWED.update(range(lo, hi))
allow(S['STACKTOP'] - 96, S['STACKTOP'])
for mod in ('FLIGHT', 'SHIP', 'GFX', 'PLANET', 'DASH', 'COMBAT', 'GALAXY', 'MARKET', 'HYPER', 'MATHS', 'DOCK'):
    allow(S[mod + '_START'], S[mod + '_END'])
for ws in ('SHIPWS', 'FLYWS', 'DUSTWS', 'PLWS', 'DASHWS', 'CBWS', 'CLIST', 'TOKIX', 'BST', 'HWN'):
    allow(S[ws], S[ws] + 256)
allow(S['GALWS'], S['GALWS'] + S['GALWSZ'])
allow(S['MKTWS'], S['MKTWS'] + S['MKTWSZ'])
allow(S['HYPWS'], S['HYPWS'] + S['HYPWSZ'])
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
        if fails <= 40:
            print(f"FAIL {name} {info}")

def run(pc, stops, mkey=None, guard=True, call=True, limit=900_000_000):
    """Run from pc until one of stops (DISPON returns at once; MKEY, if
    mkey is given, is trapped and returns mkey()).  call: a return address
    TRAP on the stack (TRAP is then a stop too).  Returns (stop, T)."""
    before = mem(*LOW) if guard else None
    stops = set(stops) | ({TRAP} if call else set())
    bps = stops | {S['DISPON']} | ({S['MKEY']} if mkey else set())
    m.iy, m.ix = 0x4000, 0x1234
    if call:
        m.sp = S['STACKTOP'] - 2
        m.memory[m.sp], m.memory[m.sp + 1] = TRAP & 0xFF, TRAP >> 8
    t = 0
    m.pc = pc
    if pc in bps:                       # starting on a stop: step off it first
        m.ticks_to_stop = 30
        m.run()
        t += 30 - m.ticks_to_stop
    for bp in bps:
        m.set_breakpoint(bp)
    while t < limit:
        if m.pc in stops:
            break
        if m.pc == S['DISPON'] or (mkey and m.pc == S['MKEY']):
            if m.pc == S['MKEY']:
                m.a = mkey()
            m.pc = rd16(m.sp)
            m.sp += 2
            continue
        m.ticks_to_stop = 200_000
        m.run()
        t += 200_000 - m.ticks_to_stop
    for bp in bps:
        m.clear_breakpoint(bp)
    assert m.pc in stops and m.ix == 0x1234 and m.iy == 0x4000, (hex(pc), hex(m.pc))
    if guard:
        after = mem(*LOW)
        bad = [LOW[0] + i for i in range(len(after)) if after[i] != before[i] and LOW[0] + i not in ALLOWED]
        check(f'{pc:04X} writes', not bad, [hex(x) for x in bad[:6]])
    return m.pc, t
def call(label, guard=False, **regs):
    for r, v in regs.items():
        setattr(m, r, v)
    return run(S[label], (), guard=guard)[1]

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
def visible(cur):
    c = G[cur]
    return [i for i, g in enumerate(G) if -32 <= g['x'] - c['x'] <= 31 and -24 <= g['y'] - c['y'] <= 21]

def px_of(buf, lines=NL):
    v = mem(buf, buf + lines * 32)
    return [[((v[y * 32 + x // 8] ^ BG) >> (7 - (x & 7))) & 1 for x in range(256)] for y in range(lines)]
def tobytes(px):
    out = bytearray()
    for row in px:
        for xb in range(32):
            v = 0
            for k in range(8): v |= row[xb * 8 + k] << (7 - k)
            out.append(v ^ BG)
    return bytes(out)
TXMX, TXMY = S['TXMX'], S['TXMY']
def text(px, col, row, s):              # 4x5 (SCHR, F9c), EOR: 64 columns, 6-line rows
    for ch in s:
        if ch != ' ':
            for yy, b in enumerate(fontdata.SMALL[ch]):
                for xx in range(3):
                    if b & (0x80 >> xx):
                        px[TXMY + 6 * row + yy][TXMX + 4 * col + xx] ^= 1
        col += 1
        assert col <= 64, s
def tenths(v): return f"{v // 10}.{v % 10}"
GL = mktext.glyphs()
SGLY = {tuple(g): c for c, g in fontdata.SMALL.items() if c in GL}
def ocr(buf, row):
    s = ''
    for col in range(63):
        x0 = TXMX + 4 * col
        g = []
        for y in range(5):
            v = 0
            for k in range(3):
                x = x0 + k
                if (m.memory[buf + (TXMY + 6 * row + y) * 32 + (x >> 3)] ^ BG) & (0x80 >> (x & 7)):
                    v |= 0x80 >> k
            g.append(v)
        s += ' ' if not any(g) else SGLY.get(tuple(g), '#')
    return s.rstrip()
def tunnel(px):
    for r in range(2, CENY, 2):
        for yy in range(CENY - r, CENY + r):
            for xx in range(CENX - 2 * r, CENX + 2 * r):
                px[yy][xx] ^= 1

def dk_model(pos, axes, speed):
    if not all(abs(v) < DKR for v in pos):
        return 'far'
    rh, nh = axes[1][0] >> 8, axes[2][2] >> 8
    def dot(ax): return abs(sum((p >> 1) * (c >> 8) for p, c in zip(pos, ax)))
    ok = (pos[2] >= 0 and speed < DKFAST and abs(rh) >= DKHOR and nh + 57 < 0
          and dot(axes[0]) < 32 * DKSIDE and dot(axes[1]) < 32 * DKROOF)
    return 'dock' if ok else 'crash' if speed >= DKSLOW else 'bump'

def rotation():                         # random 2.14 axes [side, roof, nose]
    q = [rnd.gauss(0, 1) for _ in range(4)]
    n = math.sqrt(sum(c * c for c in q))
    w, x, y, z = (c / n for c in q)
    R = [[1 - 2 * (y * y + z * z), 2 * (x * y - w * z), 2 * (x * z + w * y)],
         [2 * (x * y + w * z), 1 - 2 * (x * x + z * z), 2 * (y * z - w * x)],
         [2 * (x * z - w * y), 2 * (y * z + w * x), 1 - 2 * (x * x + y * y)]]
    return [[round(R[r][c] * 16384) for r in range(3)] for c in range(3)]
def faced(roll):                        # nose toward us, roof at angle roll from +x
    c, s = math.cos(roll), math.sin(roll)
    return [[round(16384 * s), round(-16384 * c), 0], [round(16384 * c), round(16384 * s), 0], [0, 0, -16384]]

# ---- 1. DKUPD decisions ----------------------------------------------------------------
for b in SCR:
    m.set_memory_block(b, bytes([BG]) * SSIZE)
m.memory[S['DRAWBUF']] = SCR[1] >> 8
call('MKSQ')
call('FLINIT')
SLOT = S['SLOTS'] + 2 * S['SHIPSZ']
counts = {'far': 0, 'dock': 0, 'crash': 0, 'bump': 0}
tfar, tnear = [], []
def dk_case(pos, axes, speed, safe=1, shield=None, energy=None):
    blk = SLOT
    for k, v in enumerate(pos):
        wr24(blk + 3 * k, v)
    for k, ax in enumerate(axes):
        for c in range(3):
            wr16(blk + SSIDE + 6 * k + 2 * c, ax[c])
    m.memory[blk + S['S_TYPE']] = S['T_CORIOLIS']
    m.memory[S['PLSAFE']] = safe
    wr16(S['STPTR'], blk)
    m.memory[S['USPEED']] = speed
    sh = rnd.randrange(256) if shield is None else shield
    en = rnd.randrange(1, 256) if energy is None else energy
    m.memory[S['DSHLD']], m.memory[S['DENRG']] = sh, en
    sn = snapshot()
    stop, t = run(S['DKUPD'], (S['CBUPD'], S['DOCK']))
    want = 'far' if not safe else dk_model(pos, axes, speed)
    counts[want] += 1
    (tfar if want == 'far' else tnear).append(t)
    after = snapshot()
    restore(sn)
    if want in ('dock', 'far'):
        exp = sn
    else:
        if want == 'crash':
            m.memory[S['DENRG']] = 0
        else:
            m.memory[S['USPEED']] = 0
            m.memory[S['CRED']] = S['RHOLD']        # F8d: OUCH's Red Alert
            m.memory[blk + SZ + 1] = (m.memory[blk + SZ + 1] + 1) & 255
            if sh >= DKDMG:
                m.memory[S['DSHLD']] = sh - DKDMG
            else:
                m.memory[S['DSHLD']] = 0
                m.memory[S['DENRG']] = max(0, en - (DKDMG - sh))
        exp = snapshot()
        restore(sn)
    diff = [hex(0x4000 + i) for i in range(len(exp)) if exp[i] != after[i]
            and not S['STACKTOP'] - S['STACKSIZE'] <= 0x4000 + i < S['STACKTOP']   # (stack, DQ)
            and not S['DQ'] <= 0x4000 + i < S['DQ'] + 3]
    check(f'{want} {pos} roof {axes[1][0]} nose {axes[2][2]} speed {speed} sh {sh} en {en}',
          stop == (S['DOCK'] if want == 'dock' else S['CBUPD']) and not diff, (hex(stop), diff[:6]))
    return want

for i in range(a.n):
    k = i % 4
    if k == 0:                          # anywhere near, any pose
        pos = [rnd.randint(-300, 300) for _ in range(3)]
        axes = rotation()
    elif k == 1:                        # near the axis, pose by its high bytes
        z = rnd.randint(1, DKR + 10)
        pos = [rnd.randint(-25, 25), rnd.randint(-25, 25), z]
        axes = faced(rnd.uniform(-0.6, 0.6) + rnd.choice((0, math.pi)))
        axes[1][0] = rnd.choice((rnd.randint(-16640, 16640), rnd.randint(14000, 16640) * rnd.choice((1, -1))))
        axes[2][2] = rnd.choice((rnd.randint(-16640, 16640), -rnd.randint(14000, 16640)))
    elif k == 2:                        # facing us, slot near horizontal
        z = rnd.randint(-20, DKR + 5)
        pos = [rnd.randint(-24, 24), rnd.randint(-12, 12), z]
        axes = faced(rnd.uniform(-0.5, 0.5) + rnd.choice((0, math.pi)))
        axes[2][2] = -rnd.randint(14000, 16640)
    else:                               # edges: |v| at DKR, far words
        pos = [rnd.choice((-DKR, -DKR + 1, DKR - 1, DKR, rnd.randint(-40, 40), rnd.choice((-30000, 300, -256, 256))))
               for _ in range(3)]
        axes = faced(rnd.uniform(-math.pi, math.pi))
    dk_case(pos, axes, rnd.choice((0, 1, 4, 5, 6, 12, 15, 16, 20, 40)), safe=1 if rnd.random() > 0.05 else 0)
for x in range(-24, 25):                # on the axis: x (roof) and y (side) edges
    for y in (0, x):
        want = dk_model([x, y, 100], faced(0), 0)
        check(f'axis edge {x},{y}', dk_case([x, y, 100], faced(0), 0) == want)
check('axis: centre docks, x 20 / y 10 off do not', (dk_model([0, 0, 100], faced(0), 0), dk_model([20, 0, 100], faced(0), 0),
      dk_model([0, 10, 100], faced(0), 0)) == ('dock', 'bump', 'bump'))
for nz, want in ((-58 * 256, 'dock'), (-57 * 256, 'bump'), (-57 * 256 - 1, 'dock')):
    ax = faced(0)
    ax[2][2] = nz
    check(f'nose z {nz}', dk_case([0, 0, 100], ax, 0) == want)
for rx, want in ((DKHOR * 256, 'dock'), (DKHOR * 256 - 1, 'bump'), (-DKHOR * 256, 'dock'), (-(DKHOR - 1) * 256 - 1, 'dock'),
                 (-(DKHOR - 1) * 256, 'bump')):
    ax = faced(0)
    ax[1][0] = rx
    check(f'roof x {rx}', dk_case([0, 0, 100], ax, 0) == want)
check('docking speed edge', (dk_case([0, 0, 100], faced(0), DKFAST - 1), dk_case([0, 0, 100], faced(0), DKFAST)) == ('dock', 'crash'))
check('speed edge: 4 bumps, 5 crashes', (dk_case([30, 0, 0], faced(0), 4), dk_case([30, 0, 0], faced(0), 5)) == ('bump', 'crash'))
check('bump: energy to 0', dk_case([0, 0, -50], faced(0), 0, shield=3, energy=10) == 'bump')
print(f"DKUPD: {a.n} random cases + edges: {counts}")

# ---- 1b. F15b: the docking computer: C in the safe zone docks, anywhere, any speed, attitude ----
EQUIP, EQ_DC = S['EQUIP'], S['EQ_DC']
def c_case(pos, axes, speed, safe, eq):
    """DKUPD with C held: DOCK (nothing changed) if the computer is owned and
    we are in the safe zone; else exactly dk_case's outcome without C."""
    m.memory[EQUIP] = eq
    ckey[0] = 1
    n0 = dict(counts)
    if eq & EQ_DC and safe:
        blk = SLOT
        for k, v in enumerate(pos):
            wr24(blk + 3 * k, v)
        for k, ax in enumerate(axes):
            for c in range(3):
                wr16(blk + SSIDE + 6 * k + 2 * c, ax[c])
        m.memory[blk + S['S_TYPE']] = S['T_CORIOLIS']
        m.memory[S['PLSAFE']] = 1
        wr16(S['STPTR'], blk)
        m.memory[S['USPEED']] = speed
        sn = snapshot()
        stop, _ = run(S['DKUPD'], (S['CBUPD'], S['DOCK']))
        diff = [hex(0x4000 + i) for i, (x, y) in enumerate(zip(sn, snapshot())) if x != y
                and not S['STACKTOP'] - S['STACKSIZE'] <= 0x4000 + i < S['STACKTOP']]
        check(f'C docks: {pos} speed {speed} eq {eq:04b}', stop == S['DOCK'] and not diff, (hex(stop), diff[:6]))
    else:
        dk_case(pos, axes, speed, safe=safe)     # (checks the outcome without C)
    ckey[0] = 0
    counts.update(n0)
    m.memory[EQUIP] = 0
for i in range(a.n):
    pos = [rnd.choice((rnd.randint(-300, 300), rnd.randint(-16000, 16000))) for _ in range(3)]
    axes = rotation()
    sp = rnd.choice((0, 5, 16, 40))
    eq = rnd.randrange(16)
    c_case(pos, axes, sp, safe=1 if rnd.random() > 0.2 else 0, eq=eq)
for eq in (EQ_DC, 15, 0, 15 & ~EQ_DC):
    for safe in (1, 0):
        c_case([0, 0, 100], faced(math.pi / 2), 40, safe, eq)   # (a crash without the computer)
print(f"F15b: C with and without the computer, in and out of the safe zone: {a.n} random cases + edges")

# ---- 2. new game: DKINIT -> HINIT -> docked at Lave -----------------------------------
call('MKRECIP')
for b in SCR:
    m.set_memory_block(b, bytes([BG]) * SSIZE)
m.memory[S['DRAWBUF']] = SCR[1] >> 8
call('FLINIT')
call('DINIT')
m.memory[S['HJUMP']] = 0
m.memory[S['DKLAU']] = 0
stop, t_new = run(S['DKINIT'], (WAIT,), guard=False)
DB = SCR[1]
check('new game: docked, waiting for a key', stop == WAIT)
check('new game: Lave, 100.0 Cr, 7.0 LY', (m.memory[S['CURSYS']], cash(), rd16(FUEL)) == (7, 1000, 70))
check('docked: one buffer, shown', m.memory[S['SHOWBUF'] + 1] == m.memory[S['DRAWBUF']] == DB >> 8)
check('docked: the docked keys (S; 1..3 on)', mem(S['CKTAB'] + 3, S['CKTAB'] + 6) == bytes([0x1F, 0xFD, 0x02]))
check('new game: target here', rd16(HTX) == rd16(S['CURX']))
rb = [ocr(DB, r) for r in (0, 2, 3, 4, 22)]
check('docked: the status screen', rb == ['STATUS', 'SYSTEM: LAVE', 'FUEL: 7.0 LIGHT YEARS', 'CASH:       100.0 CR',
                                          '0:LAUNCH  3:EQUIP  4:CHART  6:DATA  7:MARKET  8:STATUS  S:SAVE'], rb)   # F15: 3 the shop
shot = px_of(DB)

IX = {'0': 0, '9': 1, '8': 2, '7': 3, '6': 4, '1': 5, '2': 6, '3': 7, '4': 8, '5': 9, 'S': 11}
def key(k, stops=(WAIT,)):
    """At a screen's wait for a key (MKEY), command key k: as MKEY returning
    the command bit to the screen's loop, which goes to SDISP."""
    m.memory[S['SDISP'] + 1] = IX[k]
    m.sp += 2
    return run(S['SDISP'], stops, call=False)

# ---- 6. launch -------------------------------------------------------------------------
before = px_of(DB)
cmdr = (mem(S['MKTWS'], S['MKTWS'] + 22), rd16(FUEL), mem(S['GALWS'] + 30, S['GALWS'] + 33))
stop, t_lau = key('0', stops=(S['FLY'],))
check('launch: FLY', stop == S['FLY'] and m.memory[S['DKLAU']] != 0)
pic = [row[:] for row in before]
tunnel(pic)
check('launch: tunnel over the docked screen', px_of(DB) == pic)
m.memory[S['DRAWBUF']] = SCR[1] >> 8
for b in SCR:
    m.set_memory_block(b, bytes([BG]) * SSIZE)
call('FLINIT')
call('DINIT')
for ad in (S['KR'], S['KP']):
    wr16(ad + S['KACC'], rnd.randrange(65536))
    wr16(ad + S['KACC'] + 2, rnd.randrange(65536))
m.memory[S['FIREL']] = 1
m.memory[S['CRED']], m.memory[S['CPEND']] = S['RHOLD'], 0x81     # F8d: a Red Alert from before docking
stop, t_lin = run(S['DKINIT'], ())
AL = [S['DSTA'] + b * S['DSTSZ'] + S['DSTSZ'] - 1 for b in (0, 1)]
check('launch: no alert carried over (F8d)', (m.memory[S['CRED']], m.memory[S['CPEND']], m.memory[AL[0]], m.memory[AL[1]]) == (0, 0, 0, 0))
check('launch: DKINIT returns, flag cleared', stop == TRAP and m.memory[S['DKLAU']] == 0)
check('launch: the flight keys (H; 1..3 off)', mem(S['CKTAB'] + 3, S['CKTAB'] + 6) == bytes([0x18, 0xBF, 0x10]))
check('launch: commander kept', (mem(S['MKTWS'], S['MKTWS'] + 22), rd16(FUEL), mem(S['GALWS'] + 30, S['GALWS'] + 33)) == cmdr)
got = (rd24(S['STBLK'] + SZ), rd24(S['PPOS'] + 6), rd24(S['STBLK']), rd24(S['STBLK'] + 3), rd24(S['PPOS']), rd24(S['PPOS'] + 3))
sd = [0x5A4A, 0x0248, 0xB753]                    # P2d: the planet's x offset from the
for _ in range(4 * m.memory[S['CURSYS']]):       # current system's seeds (s0 lo)
    sd = [sd[1], sd[2], (sd[0] + sd[1] + sd[2]) & 0xFFFF]
check('launch: station behind, planet ahead', got == (-DKBEH, 23845 - 2000 - DKBEH, 0, 0,
      ((sd[0] & 31) - 16) * 256, 0), got)
check('launch: station slot faces the planet', (rds16(S['STBLK'] + SNOSE + 4), m.memory[S['PLSAFE']], rd16(S['STPTR'])) ==
      (16384, 0, S['STBLK']))
check('launch: KEYFR sums dropped, latch clear', all(rd16(ad + S['KACC']) == rd16(ad + S['KACC'] + 2) for ad in (S['KR'], S['KP']))
      and m.memory[S['FIREL']] == 0)
check('launch: compass on the planet', rd16(S['DCPTR']) == S['PPOS'])

def flip():
    m.memory[S['SHOWBUF'] + 1] = m.memory[S['DRAWBUF']]
    m.memory[S['DRAWBUF']] ^= (SCR[0] ^ SCR[1]) >> 8
def update(speed, fr=4):
    m.memory[S['USPEED']] = speed
    m.memory[S['UFR']] = fr
    call('STEPF')
    stop, _ = run(S['DKUPD'], (S['CBUPD'], S['DOCK']), guard=False)
    flip()
    return stop
outs = [update(rnd.choice((0, 10, 40))) for _ in range(30)]
check('after launch: no docking or crash', all(o == S['CBUPD'] for o in outs) and m.memory[S['DENRG']] > 0,
      (outs.count(S['DOCK']), m.memory[S['DENRG']]))
check('after launch: station in a slot (safe zone)', m.memory[S['PLSAFE']] == 1)

# ---- 7. flying in: slot facing us and horizontal docks; vertical crashes -------------------
for roll, x, sp, want in ((0.0, 0, 12, 'dock'), (math.pi, 6, 12, 'dock'), (math.pi / 2, 0, 12, 'crash'),
                          (0.0, 0, 40, 'crash'), (0.0, 40, 12, 'crash')):
    call('FLINIT')
    call('CBINIT')
    blk = S['STBLK']
    wr24(blk + SZ, 250)
    wr24(blk, x)
    for k, ax in enumerate(faced(roll)):
        for c in range(3):
            wr16(blk + SSIDE + 6 * k + 2 * c, ax[c])
    m.memory[S['DENRG']] = 255
    n, stop = 0, S['CBUPD']
    while n < 40 and stop == S['CBUPD'] and m.memory[S['DENRG']]:
        stop = update(sp)
        n += 1
    got = 'dock' if stop == S['DOCK'] else 'crash' if m.memory[S['DENRG']] == 0 else 'none'
    check(f'flying in at {sp}, slot at {roll:.2f} rad, x {x}: {want}', got == want, (got, n))
    if stop == S['DOCK']:
        stop, t_dock = run(S['DOCK'], (WAIT,), call=False, guard=False)
        check('DOCK -> docked: status, docked keys', stop == WAIT and ocr(m.memory[S['DRAWBUF']] << 8, 0) == 'STATUS'
              and mem(S['CKTAB'] + 3, S['CKTAB'] + 6) == bytes([0x1F, 0xFD, 0x02]))

# ---- 7a. F15b: C while flying in the safe zone: DOCK, then docked as a manual dock ends ---------
for eq, want in ((S['EQ_DC'], 'dock'), (0, 'none')):
    call('FLINIT')
    call('CBINIT')
    blk = S['STBLK']
    wr24(blk + SZ, 1500)                # in the safe zone, nowhere near the slot, rolled, fast
    wr24(blk, -400)
    for k, ax in enumerate(faced(1.0)):
        for c in range(3):
            wr16(blk + SSIDE + 6 * k + 2 * c, ax[c])
    m.memory[S['DENRG']] = 255
    m.memory[S['EQUIP']] = eq
    for _ in range(3):
        update(30)                      # (into a slot: the safe zone)
    ckey[0] = 1
    stop = update(30)
    ckey[0] = 0
    got = 'dock' if stop == S['DOCK'] else 'none'
    check(f'F15b: C in flight, equipment {eq:04b}: {want}', got == want and m.memory[S['PLSAFE']] == 1, (got, m.memory[S['PLSAFE']]))
    if stop == S['DOCK']:
        stop, _ = run(S['DOCK'], (WAIT,), call=False, guard=False)
        check('F15b: C -> docked: status, docked keys (as a manual dock)', stop == WAIT and
              ocr(m.memory[S['DRAWBUF']] << 8, 0) == 'STATUS' and mem(S['CKTAB'] + 3, S['CKTAB'] + 6) == bytes([0x1F, 0xFD, 0x02])
              and m.memory[S['SHOWBUF'] + 1] == m.memory[S['DRAWBUF']])
m.memory[S['EQUIP']] = 0

# ---- 7b. FLY clears both buffers whichever one DRAWBUF is (GAME OVER, docking, a jump) ----
for start in (0, 1):
    for b in SCR:
        m.set_memory_block(b, bytes(rnd.randrange(256) for _ in range(SSIZE)))
    m.memory[S['DRAWBUF']] = SCR[start] >> 8
    m.memory[S['HJUMP']] = 0
    m.memory[S['DKLAU']] = 0
    stop, _ = run(S['FLY'], (WAIT,), call=False, guard=False)
    other = SCR[0] if m.memory[S['DRAWBUF']] == SCR[1] >> 8 else SCR[1]
    check(f'FLY from buffer {"AB"[start]}: docked, other view clear', stop == WAIT and
          mem(other, other + VSIZE) == bytes([BG]) * VSIZE)
    m.memory[S['STEPF']] = m.memory[S['STEPF']]
    stop, _ = key('0', stops=(S['STEPF'],))
    check(f'launch from buffer {"AB"[start]}: both views clear at the first update', stop == S['STEPF'] and
          all(mem(b, b + VSIZE) == bytes([BG]) * VSIZE for b in SCR))

# ---- 8. arrival: F11's -----------------------------------------------------------------
m.memory[S['HJUMP']] = 1
m.memory[S['DKLAU']] = 0
stop, _ = run(S['DKINIT'], ())
check('arrival: F11 (HINIT), not docked', stop == TRAP and m.memory[S['HJUMP']] == 0 and rd24(S['STBLK'] + SZ) == 2000 + 32768)

print(f"T: DKUPD far {sum(tfar) // max(1, len(tfar)):,} (max {max(tfar):,}), near {sum(tnear) // max(1, len(tnear)):,} "
      f"(max {max(tnear):,}); new game to the status {t_new:,}; "
      f"launch (tunnel) {t_lau:,}; DKINIT launch {t_lin:,}; DOCK to the status {t_dock:,}")
if a.png:
    from PIL import Image
    img = Image.new('L', (256, NL))
    img.putdata([255 * p for row in shot for p in row])
    img.resize((512, 2 * NL), Image.NEAREST).save(a.png)
    print(f"wrote {a.png}")
print("all F12 tests passed" if not fails else f"{fails} FAILED")
sys.exit(1 if fails else 0)
