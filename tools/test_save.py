#!/usr/bin/env python3
"""F13 tests: save and load the commander, through stubbed devices.

No ROM is in the harness, so the device entry points are stubbed: the tape
(ROM HEADER, $02FF: the ROM saves $4009..E_LINE, i.e. the program, under the
name at HL) and the ZXpand overlay ROM's API_FILEOP ($1FF8: DE = name, A =
$FF save; present when $1FF8 is not the internal ROM font's 0), ROM SLOW/FAST
($0207) returns; DISPON returns at once.  A stub "saves" by keeping the bytes
$4009..E_LINE, which is what either device writes, as a .P.
Docked (power-on through START and FLY: new commander at Lave), a random
commander (cash, hold, market, fuel, chart state, CMDRX, current system) is
saved with key 6, on tape and on the ZXpand; checked: the call sequence
(HALT, NMIs off, CDFLAG $40, then the device), the name (">JAMESON" for the
API, "JAMESON" with the $12CB leader for the tape), the saved image (the
.P's length, NXTLIN = line 2, CDFLAG $40, E_LINE/STKBOT/STKEND as built,
the slot = block + system + mark), and that the game is back at the docked
menu, commander unchanged.  The image is then loaded into a fresh machine
(zero RAM above it) and run from START, as the ROM's LOAD and autorun do:
docked with the saved commander exactly (block, CURSYS, CURX/Y; auto-load)
and the docked screen shows its system's data, fuel and cash; 7 restores it
again.  Also: a restart (GAME OVER) brings it back; nothing saved: a new
commander at Lave, and 7 changes nothing; BREAK during a tape save (ROM error through ERR_SP)
gets back to the menu; repeated 6/7 don't grow the stack; no writes outside
the allowed areas.
Usage: test_save.py [--p build/test.p] [--sym build/test.sym] [-n 6]"""
import argparse, random, sys, os
import _vendorpath  # noqa: F401
import z80
import z81
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fontdata, mktext

ap = argparse.ArgumentParser()
ap.add_argument('--p', default='build/test.p')
ap.add_argument('--sym', default='build/test.sym')
ap.add_argument('-n', type=int, default=6, help='random commanders per device')
a = ap.parse_args()
rnd = random.Random(13)

S = z81.symbols(a.sym)
NL, BG = S['NLINES'], S['BG']
SCR = (S['SCREEN'], S['SCREEN_B'])
WAIT, STACKTOP = S['DOCKED.wait'], S['STACKTOP']
BLK, BSZ, CMDR, CMSZ = S['CMBLK'], S['CMBSZ'], S['CMDR'], S['CMSZ']
CURSYS, CASH, FUEL = S['CURSYS'], S['CASH'], S['FUEL']
HDR, SLOWF, API = S['ROM_HDR'], S['ROM_SLOWF'], S['API_FILEOP']
E_LINE, STKBOT, STKEND, NXTLIN, ERRSP, CDFLAG = 0x4014, 0x401A, 0x401C, 0x4029, 0x4002, 0x403B
PFILE = open(a.p, 'rb').read()
EXT = open(os.path.splitext(a.p)[0] + '_ext.bin', 'rb').read() if 'TEST_EXT' in S else b''

fails = 0
def check(name, ok, info=''):
    global fails
    if not ok:
        fails += 1
        if fails <= 40:
            print(f"FAIL {name} {info}")

# ---- machine, keys, device stubs ------------------------------------------------------
ROWS = {n: (0xF7, 1 << (n - 1)) for n in range(1, 6)}
ROWS.update({6: (0xEF, 16), 7: (0xEF, 8)})
once = {}                               # row -> bits pressed for one read of that row
events = []                             # (kind, info) in order
def port_in(port):
    if (port & 0xFF) == 0xCF or port & 1:
        return 0xFF
    v = once.pop(port >> 8, 0)
    return 0xFF & ~v
def port_out(port, v):
    if port & 0xFF == 0xFD:
        events.append(('nmi off', None))

def machine(image=None, zxpand=False):
    mm = z80.Z80Machine()
    if image is None:
        z81.load(mm, a.p, S)
    else:                               # what the ROM's LOAD leaves: the .P at $4009
        mm.set_memory_block(0x4009, image)
        if EXT:
            mm.set_memory_block(S['TEST_EXT'], EXT)
    mm.memory[API] = 0xC3 if zxpand else 0     # internal ROM: "Z"'s blank top row
    mm.set_input_callback(port_in)
    mm.set_output_callback(port_out)
    return mm
m = None
def mem(lo, hi): return bytes(m.memory[lo:hi])
def rd16(ad): return m.memory[ad] | m.memory[ad + 1] << 8
def wr16(ad, v): m.memory[ad], m.memory[ad + 1] = v & 255, (v >> 8) & 255
def pop():
    v = rd16(m.sp)
    m.sp = (m.sp + 2) & 0xFFFF
    return v
def hbt(ad):
    s = []
    while True:
        c = m.memory[ad]
        s.append(c & 127)
        ad += 1
        if c & 128:
            return s
ZXC = {v: k for k, v in mktext.ZX.items()}
def zxs(codes): return ''.join(ZXC.get(c, '#') for c in codes)

saved = {}                              # what the last device stub wrote
def device(kind):
    """The stubs: save $4009..E_LINE; 'break' = ROM error after BREAK."""
    el = rd16(E_LINE)
    if kind == 'api':
        events.append(('api', (zxs(hbt(m.de)), m.a)))
        saved['image'] = mem(0x4009, el)
        m.a = 0x40
        m.pc = pop()
    else:
        events.append(('tape', (zxs(hbt(m.hl)), m.de)))
        if kind == 'break':             # ROM ERROR-3: SP from ERR_SP, SLOW/FAST, SET-MIN, RET
            m.sp = rd16(ERRSP)
            m.memory[rd16(E_LINE)] = 0x76
            m.pc = pop()
        else:                           # saved; LOAD/SAVE drops OUT-PROG's return, SLOW/FAST returns
            saved['image'] = mem(0x4009, el)
            m.pc = pop()
    events.append(('cdflag', m.memory[CDFLAG]))

def run(pc, stops, tape='ok', limit=400_000_000):
    stops = set(stops)
    bps = stops | {S['DISPON'], HDR, API, SLOWF, S['CMSAVE.fast']}
    m.iy, m.ix = 0x4000, 0x1234
    t = 0
    m.pc = pc
    if pc in bps:
        m.ticks_to_stop = 30
        m.run()
        t += 30 - m.ticks_to_stop
    for bp in bps:
        m.set_breakpoint(bp)
    while t < limit:
        p = m.pc
        if p in stops:
            break
        if p == S['DISPON'] or p == SLOWF:
            if p == SLOWF:
                events.append(('slow', None))
            m.pc = pop()
            continue
        if p == S['CMSAVE.fast']:
            events.append(('halt', None))
            m.pc += 1                   # an NMI ends the HALT
            continue
        if p == API:
            events.append(('cdflag', m.memory[CDFLAG]))
            device('api')
            continue
        if p == HDR:
            events.append(('cdflag', m.memory[CDFLAG]))
            device(tape)
            continue
        m.ticks_to_stop = 200_000
        m.run()
        t += 200_000 - m.ticks_to_stop
    for bp in bps:
        m.clear_breakpoint(bp)
    assert m.pc in stops and m.ix == 0x1234 and m.iy == 0x4000, (hex(pc), hex(m.pc))
    return t
def key(n, **kw):
    r, b = ROWS[n]
    once[r] = b
    t = run(WAIT, (WAIT,), **kw)
    once.clear()
    return t
def power_on():
    return run(S['START'], (WAIT,))

# ---- models ---------------------------------------------------------------------------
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
TXMX, TXMY, DROW, DCASH = S['TXMX'], S['TXMY'], S['DROW'], S['DCASH']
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
def tenths(v): return f"{v // 10}.{v % 10}"
def shown():
    b = m.memory[S['SHOWBUF'] + 1] << 8
    return [ocr(b, 0)] + [ocr(b, r) for r in range(DROW, DROW + 4)]
HELP = '1:MARKET  2:CHART  3:DATA  4:FUEL  5:LAUNCH  6:SAVE  7:LOAD'
def screen_model(sysn, fuel, cr):
    c = tenths(cr)
    return ['DATA ON ' + G[sysn]['name'], f'FUEL: {tenths(fuel)} LIGHT YEARS',
            'CASH:' + ' ' * (DCASH - 5 - len(c)) + c + ' CR', '', HELP]
def cmdr():
    return mem(BLK, BLK + BSZ), m.memory[CURSYS], rd16(S['CURX'])
def random_cmdr():
    blk = bytearray(rnd.randrange(256) for _ in range(BSZ))
    blk[FUEL - BLK:FUEL - BLK + 2] = bytes([rnd.randrange(71), 0])
    blk[CASH - BLK + 3] &= 0x3F         # (cash printed to 9 digits)
    m.set_memory_block(BLK, bytes(blk))
    n = rnd.randrange(256)
    m.a = n
    sp = m.sp
    m.sp = STACKTOP - 64
    m.memory[m.sp], m.memory[m.sp + 1] = 0xF0, 0x3F
    m.memory[0x3FF0] = 0x76
    m.pc = S['SETCUR']
    m.set_breakpoint(0x3FF0)
    while m.pc != 0x3FF0:
        m.ticks_to_stop = 100_000
        m.run()
    m.clear_breakpoint(0x3FF0)
    m.sp = sp
    wr16(S['HTX'], rd16(S['CURX']))     # (DOCKED's target: here)
    return n

ALLOWED = set()
def allow(lo, hi): ALLOWED.update(range(lo, hi))
allow(STACKTOP - 96, STACKTOP)
for mod in ('FLIGHT', 'SHIP', 'GFX', 'PLANET', 'DASH', 'COMBAT', 'GALAXY', 'MARKET', 'HYPER', 'MATHS', 'DOCK'):
    allow(S[mod + '_START'], S[mod + '_END'])
for ws in ('SHIPWS', 'FLYWS', 'DUSTWS', 'PLWS', 'DASHWS', 'CBWS', 'CLIST', 'TOKIX'):
    allow(S[ws], S[ws] + 256)
allow(S['GALWS'], S['GALWS'] + S['GALWSZ'])
allow(BLK, BLK + BSZ)
allow(S['SV_FRAMES'], S['SV_FRAMES'] + 1)
allow(S['SHOWBUF'], S['SHOWBUF'] + 2)
for b in SCR:
    allow(b, b + NL * 32)
SAVEW = set(range(CMDR, CMDR + CMSZ)) | {NXTLIN, NXTLIN + 1, CDFLAG}
def guarded(fn, extra=()):
    before = mem(0x4009, 0xC000)
    r = fn()
    after = mem(0x4009, 0xC000)
    ok = ALLOWED | set(extra)
    bad = [0x4009 + i for i in range(len(after)) if after[i] != before[i] and 0x4009 + i not in ok]
    return r, bad

# ---- 0. the build: the slot is in the .P, before E_LINE -------------------------------------
img0 = PFILE
check('slot: end of the .P (E_LINE follows it), empty', S['ELINE'] == CMDR + CMSZ and 0x4009 + len(img0) == S['ELINE']
      and img0[CMDR - 0x4009:] == bytes(CMSZ), (hex(S['ELINE']), len(img0)))
check('.P sysvars: E_LINE, NXTLIN line 2, CDFLAG $40',
      (img0[E_LINE - 0x4009] | img0[E_LINE - 0x4008] << 8, img0[NXTLIN - 0x4009] | img0[NXTLIN - 0x4008] << 8,
       img0[CDFLAG - 0x4009]) == (S['ELINE'], S['LINE2'], 0x40))

# ---- 1. nothing saved: 7 changes nothing --------------------------------------------------
m = machine()
power_on()
check('power on: docked at Lave, new commander', (m.memory[CURSYS], int.from_bytes(mem(CASH, CASH + 4), 'little'),
      rd16(FUEL)) == (7, 1000, 70))
check('power on: menu shows 6 SAVE 7 LOAD', shown() == screen_model(7, 70, 1000), shown())
def nostack(): return mem(0x4000, STACKTOP - 96) + mem(STACKTOP, 0xC000)
sn = nostack()
sp0 = m.sp
_, bad = guarded(lambda: key(7))
check('7, nothing saved: nothing changes (but the stack)', nostack() == sn and m.sp == sp0 and not bad)

# ---- 2. save (tape and ZXpand), load in a fresh machine, 7 ----------------------------------
tsave, tload = [], []
for dev in ('tape', 'api'):
    for i in range(a.n):
        m = machine(zxpand=dev == 'api')
        power_on()
        sp0 = m.sp
        n = random_cmdr()
        want = cmdr()
        events.clear()
        saved.clear()
        t, bad = guarded(lambda: key(6), SAVEW)
        tsave.append(t)
        tag = f'{dev} {i} ({G[n]["name"]})'
        kinds = [e[0] for e in events]
        devev = [e for e in events if e[0] in ('api', 'tape')]
        if dev == 'api':
            check(f'{tag}: halt, NMIs off, CDFLAG $40, API save ">JAMESON", SLOW/FAST',
                  kinds == ['halt', 'nmi off', 'cdflag', 'api', 'cdflag', 'slow'] and events[2][1] == 0x40
                  and devev[0][1] == ('>JAMESON', 0xFF), events)
        else:
            check(f'{tag}: halt, NMIs off, CDFLAG $40, tape "JAMESON" from the leader',
                  kinds == ['halt', 'nmi off', 'cdflag', 'tape', 'cdflag'] and events[2][1] == 0x40
                  and devev[0][1] == ('JAMESON', 0x12CB), events)
        check(f'{tag}: back at the menu, commander kept, stack as before', cmdr() == want and m.sp == sp0
              and shown() == screen_model(n, want[0][FUEL - BLK],
                                          int.from_bytes(want[0][CASH - BLK:CASH - BLK + 4], 'little')), shown())
        check(f'{tag}: writes', not bad, [hex(x) for x in bad[:6]])
        img = saved.get('image', b'')
        def sv(ad): return img[ad - 0x4009] | img[ad - 0x4008] << 8
        check(f'{tag}: image = a .P: length, E_LINE, STKBOT/STKEND, NXTLIN line 2, CDFLAG $40',
              len(img) == len(img0) and (sv(E_LINE), sv(STKBOT), sv(STKEND), sv(NXTLIN), img[CDFLAG - 0x4009]) ==
              (S['ELINE'], S['ELINE'] + 5, S['ELINE'] + 5, S['LINE2'], 0x40))
        check(f'{tag}: slot = block, system, mark', img[CMDR - 0x4009:] == want[0] + bytes([n, 1]))
        # LOAD: a fresh machine, the image at $4009, autorun (START)
        m = machine(img, zxpand=dev == 'api')
        power_on()
        scr = screen_model(n, want[0][FUEL - BLK], int.from_bytes(want[0][CASH - BLK:CASH - BLK + 4], 'little'))
        check(f'{tag}: loaded: starts with it exactly (auto-load)', cmdr() == want, (cmdr()[1:], want[1:]))
        check(f'{tag}: loaded: CURX/Y = its coordinates', want[2] == G[n]['x'] | G[n]['y'] << 8)
        check(f'{tag}: loaded: docked screen of it', shown() == scr, shown())
        sp1 = m.sp
        m.set_memory_block(BLK, bytes(BSZ))     # 7 restores it again
        t, bad = guarded(lambda: key(7))
        tload.append(t)
        check(f'{tag}: 7 restores it exactly', cmdr() == want and shown() == scr, (cmdr()[1:], want[1:]))
        check(f'{tag}: 7: writes, stack', not bad and m.sp == sp1, ([hex(x) for x in bad[:6]], hex(m.sp), hex(sp1)))
        sn = mem(0x4000, 0xC000)        # launch: P2d's bodies from the loaded system
        r, b = ROWS[5]
        once[r] = b
        run(WAIT, (S['STEPF'],))
        once.clear()
        check(f'{tag}: launch: bodies placed for its system (PLINIT after the load)',
              rd16(S['SYSX']) == want[2] and m.memory[CURSYS] == n and cmdr()[0][:22] == want[0][:22])
        m.set_memory_block(0x4000, sn)
        m.sp, m.pc = sp1, WAIT
        for k in range(10):             # 7 and 6 again: the stack doesn't grow
            key(7 if k & 1 else 6)
        check(f'{tag}: repeated 6/7: stack steady, commander kept', m.sp == sp1 and cmdr() == want)
        # GAME OVER: FLY restarts with a new commander; 7 brings the saved one back
        m.set_memory_block(BLK, bytes(BSZ))
        run(S['FLY'], (WAIT,))
        check(f'{tag}: restart (GAME OVER): the saved commander again', cmdr() == want and m.sp == sp1)

# ---- 3. BREAK during a tape save: back to the menu --------------------------------------
m = machine()
power_on()
sp0 = m.sp
n = random_cmdr()
want = cmdr()
events.clear()
saved.clear()
key(6, tape='break')
check('break: back at the docked menu, commander kept, stack steady', cmdr() == want and m.sp == sp0
      and shown()[1:] == screen_model(n, want[0][FUEL - BLK],
                                      int.from_bytes(want[0][CASH - BLK:CASH - BLK + 4], 'little'))[1:], shown())
check('break: ERR_SP pointed at CMBRK', rd16(rd16(ERRSP)) == S['CMBRK'])

print(f"save/load: {a.n} commanders each on tape and ZXpand.  T: key 6 to the menu (stubbed device) "
      f"{sum(tsave) // len(tsave):,}; key 7 to the menu {sum(tload) // len(tload):,}")
print("all F13 tests passed" if not fails else f"{fails} FAILED")
sys.exit(1 if fails else 0)
