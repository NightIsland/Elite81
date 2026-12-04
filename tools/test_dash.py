#!/usr/bin/env python3
"""F6 tests: dashboard and scanner in the Z80 emulator (P2b: Elite/ELEET06
layout, 4x5 labels, fuel gauge, energy banks, rate markers scaled).

Frame (DINIT) pixel-exact against a Python model (rule, panel rules, view V,
ellipse chords from SINTAB, labels EORed in the game's 4x5 font) and
identical in both buffers; bars at zero / mid / full and markers at
+-full rate reaching end to end; DASH against a model of every dynamic
element (bar spans; EOR markers, compass dot, scanner blips with sticks) over
random sequences on alternating buffers, including no-change updates, 24-bit
and out-of-range positions, empty slots and the compass target switching;
placement table for ships at known positions; F8d: Yellow / Red Alert in
the left panel (none / Yellow / Red, every transition in both buffers, Red
held RHOLD frames then back, random states mixed into the sequences);
STEPF + DASH integration
(flight never writes into the dashboard); no writes outside the dashboard of
DRAWBUF, the F6 workspace, SMC and stack; T-states; a PNG.
Usage: test_dash.py [--p build/test.p] [--sym build/test.sym]
                    [--png build/dash.png] [-n 3000]"""
import argparse, math, random, re
import _vendorpath  # noqa: F401  (prebuilt z80 if not installed)
import z80
import z81                      # T1: shared loader (.P + test extension)

ap = argparse.ArgumentParser()
ap.add_argument('--p', default='build/test.p')
ap.add_argument('--sym', default='build/test.sym')
ap.add_argument('--png')
ap.add_argument('-n', type=int, default=3000)
a = ap.parse_args()

S = z81.symbols(a.sym)
s8 = lambda x: (x & 255) - 256 if x & 0x80 else x & 255
s24 = lambda x: (x & 0xFFFFFF) - (1 << 24) if x & 0x800000 else x & 0xFFFFFF
NL, VH = S['NLINES'], S['VIEWH']
SCR = {0: S['SCREEN'], 1: S['SCREEN_B']}
INVERT = S['BG'] == 0xFF
SL, SZ, NSLOT, WS = S['SLOTS'], S['SHIPSZ'], S['NSLOT'], S['DASHWS']
SCX, SCY, YTOP, YBOT = S['SCX'], S['SCY'], S['YTOP'], S['YBOT']
CPX, CPY, CDOT, MRKX = S['CPX'], S['CPY'], S['CDOT'], S['MRKX']
ROW = [S['ROW%d' % i] for i in range(5)]
LBX, RBX, BARW, BARH, BKROW = S['LBX'], S['RBX'], S['BARW'], S['BARH'], S['BKROW']
MRKH, MRKL, NBARS = S['MRKH'], S['MRKL'], S['NBARS']
KOF = lambda full: (BARW * 256 + full - 1) // full      # bar K: full value -> BARW
KSH, KFU, KSP, KEN = KOF(255), KOF(S['FUELMX']), KOF(S['SPMAX']), KOF(63)
RLK, PLK = S['RLK'], S['PLK']
TARGET = 0xBC00                         # a free upper-RAM block (pool) for compass targets (emulator only; F8d: not
                                        # $BF00, GINIT's token table, which the alert's TPRINT reads)

m = z80.Z80Machine()
z81.load(m, a.p, S)
rnd = random.Random(6)
TRAP = 0x3FF0
m.memory[TRAP] = 0x76
m.set_breakpoint(TRAP)
keys = {}
def port_in(port):
    if port & 1:
        return 0xFF
    v = 0
    for row, bits in keys.items():
        if (port >> 8) == row:
            v |= bits
    return 0xFF & ~v
m.set_input_callback(port_in)

def mem(lo, hi): return bytes(m.memory[i] for i in range(lo, hi))
def wr16(ad, v): m.memory[ad], m.memory[ad + 1] = v & 255, (v >> 8) & 255
def wr24(ad, v): m.memory[ad], m.memory[ad + 1], m.memory[ad + 2] = v & 255, (v >> 8) & 255, (v >> 16) & 255
def buf(): return 0 if m.memory[S['DRAWBUF']] == SCR[0] >> 8 else 1
def setbuf(b): m.memory[S['DRAWBUF']] = SCR[b] >> 8
def dash(b): return mem(SCR[b] + VH * 32, SCR[b] + NL * 32)
def view(b): return mem(SCR[b], SCR[b] + VH * 32)

ALLOWED = set()
def allow(lo, hi): ALLOWED.update(range(lo, hi))
allow(S['STACKTOP'] - 96, S['STACKTOP'])
for mod in ('DASH', 'GFX', 'FLIGHT', 'SHIP', 'GALAXY'):   # GALAXY: DRAWG's SMC (labels)
    allow(S[mod + '_START'], S[mod + '_END'])
allow(S['M32'], S['M32'] + 3)
allow(S['KEYS'], S['KEYS'] + 8)
allow(WS, WS + 256)
allow(S['SCL'], S['SCPX'] + 1)          # P2b: the 4x5 text cursor (DINIT's labels)
allow(S['CRED'], S['CRED'] + 1)         # F8d: the Red Alert countdown (DASH)
LOW = (0x4009, 0xC000)

def call(label, scr_ok=None, **regs):
    """Run a routine; scr_ok = (lo, hi) screen range it may write, else the
    dashboard rows of DRAWBUF.  Workspaces outside F6's only for STEPF."""
    if scr_ok is None:
        b = SCR[buf()]
        scr_ok = (b + VH * 32, b + NL * 32)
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
    ok = ALLOWED if label not in ('STEPF', 'KEYFR') else FLY_OK
    bad = [LOW[0] + i for i in range(len(after)) if after[i] != before[i]
           and LOW[0] + i not in ok and not scr_ok[0] <= LOW[0] + i < scr_ok[1]]
    assert not bad, f"{label} wrote outside its areas at {[hex(x) for x in bad[:6]]}"
    return t - 10

fails = 0
def check(name, ok, info=''):
    global fails
    if not ok:
        fails += 1
        if fails <= 25:
            print(f"FAIL {name} {info}")

# ---- pixel models ------------------------------------------------------------
def blankdash(): return bytearray([S['BG']] * ((NL - VH) * 32))
def ink(d, x, y):
    i, bit = (y - VH) * 32 + (x >> 3), 0x80 >> (x & 7)
    if INVERT: d[i] &= ~bit & 255
    else: d[i] |= bit
def eor(d, x, y): d[(y - VH) * 32 + (x >> 3)] ^= 0x80 >> (x & 7)
def model_line(d, x0, y0, x1, y1, f=ink):
    if x1 < x0:
        x0, y0, x1, y1 = x1, y1, x0, y0
    dx, dy, sy = x1 - x0, abs(y1 - y0), 1 if y1 >= y0 else -1
    x, y = x0, y0
    if dx >= dy:
        err = dx // 2
        for _ in range(dx + 1):
            f(d, x, y); x += 1; err -= dy
            if err < 0: err += dx; y += sy
    else:
        err = dy // 2
        for _ in range(dy + 1):
            f(d, x, y); y += sy; err -= dx
            if err < 0: err += dy; x += 1
SIN = [round(127 * math.sin(2 * math.pi * i / 256)) for i in range(256)]   # S1: SINTAB is built by MKSQ
def ell(d, ax, by, cx, cy):
    def pt(t):
        r7 = lambda v: ((v + 64) >> 7)
        return ((cx + r7(ax * SIN[(t + 64) & 255])) & 255, (cy - r7(by * SIN[t & 255])) & 255)
    p = pt(0)
    for t in range(4, 257, 4):
        q = pt(t & 255)
        model_line(d, q[0], q[1], p[0], p[1])
        p = q
def text(d, x, y, s):
    """4x5 labels as SCHR draws them: EOR, glyph bits 7-5, 4 px a character."""
    for ch in s:
        c = 0x26 + ord(ch) - 65
        g = S['FSML'] + 5 * (c - S['GF0'])      # S1: built by MKSQ (MKFNT)
        for r in range(5):
            bits = m.memory[g + r]
            for b in range(8):
                if bits & (0x80 >> b): eor(d, x + b, y + r)
        x += 4
def model_frame():
    d = blankdash()
    for x0, y0, x1, y1 in [(0, VH, 255, VH), (S['LDIV'], VH + 1, S['LDIV'], NL - 1), (S['RDIV'], VH + 1, S['RDIV'], NL - 1),
                           (SCX, SCY, SCX - 32, SCY - 11), (SCX, SCY, SCX + 32, SCY - 11)]:
        model_line(d, x0, y0, x1, y1)
    ell(d, S['SCA'], S['SCB'], SCX, SCY)
    ell(d, S['CPR'], S['CPR'], CPX, CPY)
    for i, lab in enumerate(('FS', 'FU')):     # P2e: one shield (AS gone); S1: CT, LT gone
        text(d, S['LX'], ROW[i], lab)
    for i, lab in enumerate(('SP', 'RL', 'DC')):
        text(d, S['RX'], ROW[i], lab)
    text(d, S['RX'], BKROW + 3, 'EN')
    return d

def coord_h(v):
    v = s24(v)
    return v >> 8 if -16384 <= v <= 16383 else None
def blip_of(blk):
    """(x, head, base) or None for the ship block at blk (Elite-style scanner)."""
    if m.memory[blk + S['S_TYPE']] == 0xFF:
        return None
    h = [coord_h(m.memory[blk + 3*k] | m.memory[blk + 3*k + 1] << 8 | m.memory[blk + 3*k + 2] << 16) for k in range(3)]
    if None in h:
        return None
    hx, hy, hz = h
    x = (SCX + hx - (hx >> 2)) & 0xFE
    base = SCY - max(-14, min(14, hz >> 2))
    head = max(YTOP, min(YBOT, base - (hy >> 2)))
    return x, head, base
def blip_px(x, head, base):
    p = [(x, head - 1), (x + 1, head - 1), (x, head), (x + 1, head)]
    if head < base: p += [(x, r) for r in range(head + 1, base + 1)]
    if head > base + 1: p += [(x, r) for r in range(base, head - 1)]
    return p
def compass():
    ptr = m.memory[S['DCPTR']] | m.memory[S['DCPTR'] + 1] << 8
    if ptr == 0 or m.memory[ptr + S['S_TYPE']] == 0xFF:
        return None
    v = [s24(m.memory[ptr + 3*k] | m.memory[ptr + 3*k + 1] << 8 | m.memory[ptr + 3*k + 2] << 16) for k in range(3)]
    if v == [0, 0, 0]:
        return None
    av = [abs(c) for c in v]
    if max(av) >= 65536:
        av = [c >> 8 for c in av]
    o = av[0] | av[1] | av[2]
    k = 0
    while o >> k >= 64: k += 1
    av = [c >> k for c in av]
    ln = math.isqrt(sum(c * c for c in av))
    d = [c * CDOT // ln for c in av]
    x = (CPX + (-d[0] if v[0] < 0 else d[0])) & 0xFE
    top = CPY - 1 + (d[1] if v[1] < 0 else -d[1])
    return x, top, v[2] < 0
def bars():
    """(x, top line, length, lines) of every bar for the current inputs."""
    rd = lambda lab, o=0: m.memory[S[lab] + o]
    sh, en = rd('DSHLD'), rd('DENRG')
    out = [(LBX, ROW[0] + 1, sh * KSH >> 8, BARH),        # P2e: FS only, FU a row up
           (LBX, ROW[1] + 1, rd('FUEL') * KFU >> 8, BARH), (RBX, ROW[0] + 1, rd('USPEED') * KSP >> 8, BARH)]
    for j in range(4):                                  # banks of 64, bottom (bank 1) first
        out.append((RBX, BKROW + 9 - 3 * j, min(63, max(0, en - 64 * j)) * KEN >> 8, 2))
    return out
def markers():
    """(offset from MRKX, top line) of the roll and pitch markers."""
    out = []
    for lab, k, r in (('KR', RLK, ROW[1]), ('KP', PLK, ROW[2])):
        v = s8(m.memory[S[lab] + S['KRATE']])
        o = abs(v) * k >> 7
        out.append((-o if v < 0 else o, r))
    return out
ALY, LX, CRED, CPEND, RHOLD = S['ALY'], S['LX'], S['CRED'], S['CPEND'], S['RHOLD']
def alert():
    """F8d: the alert DASH shows (after its call: CRED already counted down)"""
    return 'RED' if m.memory[CRED] else 'YELLOW' if m.memory[CPEND] & 0x80 else None
def expected():
    """Dashboard bytes the current inputs should give (frame + bars + objects + alert)."""
    d = bytearray(FRAME)
    al = alert()
    if al:
        text(d, LX, ALY, al)
        text(d, LX, ALY + 6, 'ALERT')
    rd = lambda lab, o=0: m.memory[S[lab] + o]
    for x0, r, L, h in bars():
        for y in range(r, r + h):
            for x in range(x0, x0 + L):
                ink(d, x, y)
    for off, r in markers():
        x = (MRKX + off) & 0xFE
        for y in range(r, r + MRKL):
            eor(d, x, y); eor(d, x + 1, y)
    c = compass()
    if c:
        x, top, behind = c
        for y in (top, top + 1):
            eor(d, x, y)
            if not behind: eor(d, x + 1, y)
    for i in range(NSLOT):
        b = blip_of(SL + i * SZ)
        if b:
            for x, y in blip_px(*b): eor(d, x, y)
    return bytes(d)

# ---- set-up and frame ------------------------------------------------------------
for lab in ('MKSQ', 'MKRECIP', 'GINIT'):      # F8d: GINIT (the alert prints tokens)
    call(lab, scr_ok=(0, 0x10000))
for b in (0, 1):
    for i in range(NL * 32): m.memory[SCR[b] + i] = S['BG']
call('FLINIT', scr_ok=(0, 0x10000))
setbuf(1)
call('DINIT', scr_ok=(SCR[0] + VH * 32, SCR[1] + NL * 32))
FRAME = model_frame()
check('frame A', dash(0) == bytes(FRAME))
check('frame B', dash(1) == bytes(FRAME))
check('DINIT keeps DRAWBUF', buf() == 1)
check('views untouched', view(0) == view(1) == bytes([S['BG']]) * (VH * 32))
check('DINIT inputs', m.memory[S['DENRG']] == 255 and m.memory[S['DSHLD']] == 255
      and m.memory[S['DCPTR']] | m.memory[S['DCPTR'] + 1] << 8 == SL)
# the frame survives a full round of updates and their undoing
print(f"frame: {'ok' if dash(0) == bytes(FRAME) else 'WRONG'}")

def put_ship(i, x, y, z, typ=0):
    blk = SL + i * SZ
    for k, v in enumerate((x, y, z)): wr24(blk + 3 * k, v)
    m.memory[blk + S['S_TYPE']] = typ
def clear_ships():
    for i in range(NSLOT): m.memory[SL + i * SZ + S['S_TYPE']] = 0xFF
def set_inputs(speed=0, roll=0, pitch=0, en=255, sh=255, fuel=None):
    m.memory[S['USPEED']] = speed
    m.memory[S['FUEL']] = S['FUELMX'] if fuel is None else fuel
    m.memory[S['KR'] + S['KRATE']] = roll & 255
    m.memory[S['KP'] + S['KRATE']] = pitch & 255
    m.memory[S['DENRG']], m.memory[S['DSHLD']] = en, sh

def dash_check(name):
    b = buf()
    v0 = view(b)
    c0 = m.memory[CRED]
    t = call('DASH')
    check(name + ' Red countdown', m.memory[CRED] == max(0, c0 - m.memory[S['UFR']]), (c0, m.memory[CRED]))
    al = alert()
    check(name + ' alert state', m.memory[S['DSTA'] + b * S['DSTSZ'] + S['DSTSZ'] - 1]
          == {None: 0, 'YELLOW': S['TK_YEL'], 'RED': S['TK_RED']}[al])
    exp = expected()
    got = dash(b)
    if got != exp:
        diff = [i for i in range(len(got)) if got[i] != exp[i]]
        check(name, False, f"buf {b}: {len(diff)} bytes differ, first at line {VH + diff[0] // 32} byte {diff[0] % 32}")
    check(name + ' view', view(b) == v0)
    return t

# ---- placement table ------------------------------------------------------------
clear_ships()
set_inputs()
POS = [(0, 0, 4096), (-8192, 0, 4096), (8192, 2048, -4096), (0, -4096, 0), (16383, 16383, 16383),
       (-16384, -16384, -16384), (300, -300, 12000), (-2048, 1024, 6000)]
print("placement (x, y, z) -> scanner x, head row, base row")
for k, (x, y, z) in enumerate(POS):
    put_ship(0, x, y, z)
    for b in (1, 0):
        setbuf(b)
        dash_check('placement')
    bx = blip_of(SL)
    got = tuple(m.memory[S['DSTA'] + NBARS + 3 * (3 + 0) + j] for j in range(3))
    want = (bx[0], bx[1], bx[2])
    check('placement state', got == want, f"{got} vs {want}")
    print(f"  ({x:6},{y:6},{z:6}) -> {got[0]:3} {got[1]:3} {got[2]:3}")
put_ship(0, 16384, 0, 0)                    # out of range: not shown
setbuf(0); dash_check('out of range')
check('out of range state', m.memory[S['DSTA'] + NBARS + 9] == 0)

# ---- P2b: bars at zero / mid / full, markers at +-full rate ----------------------------------
clear_ships()
for sp, ro, pi, en, sh, fu in ((0, -S['RLIM'], -S['PLIM'], 0, 0, 0), (S['SPMAX'] // 2, 0, 0, 128, 128, S['FUELMX'] // 2),
                               (S['SPMAX'], S['RLIM'], S['PLIM'], 255, 255, S['FUELMX'])):
    set_inputs(sp, ro, pi, en, sh, fu)
    for b in (0, 1):
        setbuf(b); dash_check('min/mid/max')
    L = [x[2] for x in bars()]
    if en == 255:
        check('bars full', L == [BARW] * 7, L)
    if en == 0:
        check('bars empty', L == [0] * 7, L)
    if ro:
        o = [x[0] for x in markers()]
        check('markers end to end', o == [MRKH if ro > 0 else -MRKH] * 2, o)
check('markers inside the right panel', S['RDIV'] < MRKX - MRKH and MRKX + MRKH + 1 <= 255)
print(f"bars full {BARW} px; markers +-{MRKH} px at +-RLIM {S['RLIM']} / +-PLIM {S['PLIM']}")

# ---- random sequences on alternating buffers -----------------------------------------
def rcoord():
    r = rnd.random()
    if r < 0.7: return rnd.randint(-16384, 16383)
    if r < 0.8: return rnd.choice([-16385, 16384, -16384, 16383, 0, -1, 255, -256])
    if r < 0.9: return rnd.randint(-(1 << 23), (1 << 23) - 1)
    return rnd.randint(-300, 300)
times = {'none': [], 'three': [], 'all': [], 'three_c': [], 'still': []}
tgt = TARGET
m.memory[tgt + S['S_TYPE']] = 0
for it in range(a.n):
    mode = rnd.random()
    if mode < 0.15:                          # nothing changes since this buffer's last update
        setbuf(buf() ^ 1); t = dash_check('repeat a')   # the buffer just drawn
        times['none'].append(t)
        setbuf(buf() ^ 1); dash_check('repeat b')       # the other one catches up
        continue
    for i in range(NSLOT):
        if rnd.random() < 0.25:
            m.memory[SL + i * SZ + S['S_TYPE']] = 0xFF
        else:
            put_ship(i, rcoord(), rcoord(), rcoord())
    if rnd.random() < 0.5:
        set_inputs(rnd.randint(0, S['SPMAX']), rnd.randint(-S['RLIM'], S['RLIM']), rnd.randint(-S['PLIM'], S['PLIM']), rnd.randrange(256), rnd.randrange(256), rnd.randint(0, S['FUELMX']))
    r = rnd.random()
    if r < 0.3:
        wr16(S['DCPTR'], SL + rnd.randrange(NSLOT) * SZ)
    elif r < 0.4:
        wr16(S['DCPTR'], 0)
    elif r < 0.9:
        wr16(S['DCPTR'], tgt)
        for k in range(3):
            v = rnd.choice([rnd.randint(-(1 << 23), (1 << 23) - 1), rnd.randint(-100, 100), 0, rnd.randint(-70000, 70000)])
            wr24(tgt + 3 * k, v)
    if rnd.random() < 0.3:                   # F8d: alert inputs
        m.memory[CPEND] = rnd.choice((0, 0x80, 0x81, 0x1F, 0x9F, 0x04))
        m.memory[CRED] = rnd.choice((0, 0, 0, 1, 3, rnd.randint(1, RHOLD), RHOLD))
        m.memory[S['UFR']] = rnd.randint(1, 7)
    t = dash_check('random')
    times['all'].append(t)
    setbuf(buf() ^ 1)

# ---- F8d: Yellow / Red Alert -------------------------------------------------------------
clear_ships(); set_inputs()
m.memory[S['UFR']] = 4
seen = set()
def upd(name):
    prev = m.memory[S['DSTA'] + buf() * S['DSTSZ'] + S['DSTSZ'] - 1]
    dash_check(name)
    seen.add((buf(), prev, m.memory[S['DSTA'] + buf() * S['DSTSZ'] + S['DSTSZ'] - 1]))
    setbuf(buf() ^ 1)
TRANS = [(0, 0), (0x81, 0), (0x81, RHOLD), (0, 0), (0, RHOLD), (0x80, 0), (0, 0), (0x1F, 0),
         (0x9F, RHOLD), (0x9F, 0), (0, 0)]      # (CPEND, CRED set before the pair of updates)
for cp, cr in TRANS:
    m.memory[CPEND], m.memory[CRED] = cp, cr
    upd('alert'); upd('alert')                  # both buffers
want = {(b, p, n) for b in (0, 1) for p in (0, S['TK_YEL'], S['TK_RED']) for n in (0, S['TK_YEL'], S['TK_RED']) if p != n}
check('alert: every transition in both buffers', want <= seen, sorted(want - seen))
# Red held RHOLD frames from the hit, then back to Yellow (a hostile) or none
for cp in (0x82, 0):
    m.memory[CPEND] = cp
    for _ in range(2): upd('alert hold')        # settle
    m.memory[CRED] = RHOLD
    fr = red = 0
    while True:
        m.memory[S['UFR']] = 4
        upd('alert hold')
        fr += 4
        if alert() != 'RED': break
        red += 4
        if fr > 400: break
    upd('alert hold')                           # the other buffer catches up
    back = m.memory[S['DSTA'] + buf() * S['DSTSZ'] + S['DSTSZ'] - 1]
    check('alert: Red held then back', red == 4 * ((RHOLD - 1) // 4) and back == (S['TK_YEL'] if cp else 0), (red, back))
    print(f"Red Alert held {red} frames ({red / 50:.2f} s) after a hit, then {'Yellow' if cp else 'none'}")
m.memory[CPEND] = m.memory[CRED] = 0
for _ in range(2): upd('alert off')

# ---- timing: three ships moving, nothing else changing -----------------------------------
for key, cptr in (('three', TARGET), ('three_c', SL)):     # compass: still target / slot 0
    clear_ships()
    set_inputs(20, 0, 0)
    wr16(S['DCPTR'], cptr)
    for k, v in enumerate((-30000, 20000, 90000)): wr24(TARGET + 3 * k, v)
    for b in (0, 1):
        setbuf(b); dash_check('timing set-up')
    pos = [[rnd.randint(-3000, 3000), rnd.randint(-1500, 1500), rnd.randint(400, 6000)] for _ in range(3)]
    for it in range(200):
        for i in range(3):
            pos[i][0] += rnd.randint(-120, 120); pos[i][1] += rnd.randint(-60, 60); pos[i][2] -= rnd.randint(40, 200)
            if pos[i][2] < 300: pos[i][2] = 6000
            put_ship(i, *pos[i])
        setbuf(it & 1)
        times[key].append(dash_check('three ships'))
    for it in range(20):                                    # the same three, still
        setbuf(it & 1)
        t = dash_check('still')
        if key == 'three' and it >= 2: times['still'].append(t)

# ---- STEPF + DASH: flight never writes into the dashboard -----------------------------------
FLY_OK = set(ALLOWED)
FLY_OK.update(range(S['FLYWS'], S['FLYWS'] + 256)); FLY_OK.update(range(S['DUSTWS'], S['DUSTWS'] + 256))
FLY_OK.update(range(S['SHIPWS'], S['SHIPWS'] + 256)); FLY_OK.update(range(S['CACHE0'], S['CACHE0'] + NSLOT * S['CACHESZ']))
if 'FCACHE0' in S:                                      # F4d face caches
    FLY_OK.update(range(S['FCACHE0'], S['FCACHE0'] + NSLOT * S['CACHESZ']))
for b in (0, 1):
    for i in range(VH * 32): m.memory[SCR[b] + i] = S['BG']
call('FLINIT', scr_ok=(0, 0x10000))
setbuf(1)
call('DINIT', scr_ok=(SCR[0] + VH * 32, SCR[1] + NL * 32))
KEYSET = [{}, {0xDF: 1}, {0xDF: 2}, {0xFB: 1}, {0xFD: 1}, {0x7F: 1}, {0xFE: 2}, {0xDF: 1, 0xFB: 1}]
steps = []
for it in range(400):
    keys.clear(); keys.update(rnd.choice(KEYSET))
    m.memory[S['UFR']] = rnd.randint(2, 6)
    for _ in range(m.memory[S['UFR']]):             # F8b: KEYFR every frame
        call('KEYFR', scr_ok=(0, 0))
    b = buf()
    d0 = dash(b)
    call('STEPF', scr_ok=(SCR[b], SCR[b] + VH * 32))
    check('STEPF leaves the dashboard', dash(b) == d0, f"update {it}")
    t = dash_check('flight')
    steps.append(t)
    setbuf(b ^ 1)
ships = sum(m.memory[SL + i * SZ + S['S_TYPE']] != 0xFF for i in range(NSLOT))

def st(v): return f"{sum(v) / len(v):7.0f} mean {max(v):6} max" if v else '-'
print(f"T-states: no change {st(times['none'])}")
print(f"          3 ships still, compass target still {st(times['still'])}")
print(f"          3 ships moving, compass target still {st(times['three'])}")
print(f"          3 ships moving, compass on slot 0 (moving) {st(times['three_c'])}")
print(f"          random (all changing) {st(times['all'])}")
print(f"          in flight (STEPF+DASH loop, {ships} ships at the end) {st(steps)}")

# ---- PNG --------------------------------------------------------------------------
if a.png:
    from PIL import Image
    panels = []
    def shot(b):
        img = Image.new('1', (256, NL))
        px = img.load()
        for y in range(NL):
            for xb in range(32):
                v = m.memory[SCR[b] + y * 32 + xb]
                for bit in range(8):
                    on = bool(v & (0x80 >> bit)) != INVERT
                    px[xb * 8 + bit, y] = 0 if on else 1
        return img
    clear_ships()
    for b in (0, 1):
        for i in range(VH * 32): m.memory[SCR[b] + i] = S['BG']
    wr16(S['DCPTR'], TARGET)
    for k, v in enumerate((-30000, 20000, 90000)): wr24(TARGET + 3 * k, v)
    for k, (sp, ro, pi, en, sh, fu) in enumerate([(0, -S['RLIM'], -S['PLIM'], 0, 0, 0), (20, 0, 0, 160, 128, 35), (40, S['RLIM'], S['PLIM'], 255, 255, 70)]):
        for i, p in enumerate(POS[:5]):
            put_ship(i, *p) if k else None
        if k == 2:
            for k2, v in enumerate((30000, -20000, -90000)): wr24(TARGET + 3 * k2, v)
        set_inputs(sp, ro, pi, en, sh, fu)
        m.memory[CPEND], m.memory[CRED] = (0, 0x81, 0x81)[k], (0, 0, RHOLD)[k]     # F8d: none / Yellow / Red
        for b in (0, 1):
            setbuf(b); dash_check('png')
            panels.append(shot(b))
    out = Image.new('1', (256 * 2 + 8, (NL + 8) * 3), 1)
    for i, p in enumerate(panels):
        out.paste(p, ((i & 1) * 264, (i >> 1) * (NL + 8)))
    out.resize((out.width * 2, out.height * 2), Image.NEAREST).save(a.png)
    print(f"wrote {a.png} (rows: bars min / mid / max, alert none / Yellow / Red; columns: buffer A, B)")

print("PASS" if not fails else f"{fails} FAILURES")
raise SystemExit(1 if fails else 0)
