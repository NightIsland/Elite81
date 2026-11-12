#!/usr/bin/env python3
"""F8 tests: combat in the Z80 emulator.

Spawn rules (CBSPN: types, roles, energy; safe zone: Cobra traders only;
F5's spawner uses it); laser hit test against the boxes drawn this update
(ships in the crosshairs hit, others, the station and explosions not; cooldown;
traders turn hostile); laser lines drawn and erased from their buffer two
updates later (compared with a run that never fired); damage -> explosion ->
slot freed, every explosion dot inside its box, and both buffers identical
to a run without the ship afterwards; explosion projection (centre, radius)
against 256 v / z; collisions at max(2r, 64); OUCH (shields, then energy),
recharge, death -> DEAD; tactics: hostile ships turn to face us (and away
when fleeing), fire only when aligned, in range and outside the safe zone,
traders fly straight; AY detection and silence without one; writes outside
the allowed areas; T-states of STEPF + CBUPD with 0-3 attackers.
P2a: an enemy's shot draws its beam (box centre -> bottom centre) in the next
update's buffer only, erased two updates later in both buffers (a held planet
under it repaired: compared with a run whose shot drew no beam); kills pay the
bounty by spawn kind (also after the trader/pirate is shot: bit 7 of S_ROLE)
and by collision, count KILLS; RATING at every Elite threshold.
Usage: test_combat.py [--p build/test.p] [--sym build/test.sym] [--png out.png]"""
import argparse, math, random, re
import _vendorpath  # noqa: F401  (prebuilt z80 if not installed)
import z80
import z81                      # T1: shared loader (.P + test extension)

ap = argparse.ArgumentParser()
ap.add_argument('--p', default='build/test.p')
ap.add_argument('--sym', default='build/test.sym')
ap.add_argument('--png')
a = ap.parse_args()

S = z81.symbols(a.sym)
s8 = lambda x: (x & 255) - 256 if x & 0x80 else x & 255
s16 = lambda x: (x & 0xFFFF) - 65536 if x & 0x8000 else x & 0xFFFF
NL, VH, BG = S['NLINES'], S['VIEWH'], S['BG']
SSIZE = NL * 32
SCR = (S['SCREEN'], S['SCREEN_B'])
SL, SZ, NSLOT, CSZ, C0 = S['SLOTS'], S['SHIPSZ'], S['NSLOT'], S['CACHESZ'], S['CACHE0']
O = {k: S[k] for k in ('S_X', 'S_Y', 'S_Z', 'S_SIDE', 'S_ROOF', 'S_NOSE', 'S_SPEED', 'S_TYPE',
                       'S_EXPL', 'S_ENRG', 'S_ROLE', 'S_LCD', 'S_SEED')}
T_COBRA, T_COR, T_SW, T_VIP = S['T_COBRA'], S['T_CORIOLIS'], S['T_SIDEW'], S['T_VIPER']
CTYP = {t: (None) for t in range(4)}

m = z80.Z80Machine()
z81.load(m, a.p, S)
TRAP = 0x3FF0
m.memory[TRAP] = 0x76
m.set_breakpoint(TRAP)
m.set_breakpoint(S['DEAD'])
keys = {}
ay = {'on': False, 'sel': 0, 'regs': [0] * 16, 'outs': []}
def port_in(port):
    if (port & 0xFF) == 0xCF:
        return ay['regs'][ay['sel'] & 15] if ay['on'] else 0xFF
    if port & 1:
        return 0xFF
    v = 0
    for row, bits in keys.items():
        if (port >> 8) == row:
            v |= bits
    return 0xFF & ~v
def port_out(port, val):
    p = port & 0xFF
    if p == 0xCF:
        ay['sel'] = val
        ay['outs'].append(('sel', val))
    elif p == 0x0F:
        if ay['on']:
            ay['regs'][ay['sel'] & 15] = val
        ay['outs'].append(('val', val))
m.set_input_callback(port_in)
m.set_output_callback(port_out)

def mem(lo, hi): return bytes(m.memory[i] for i in range(lo, hi))
def rd16(ad): return m.memory[ad] | m.memory[ad + 1] << 8
def wr16(ad, v): m.memory[ad], m.memory[ad + 1] = v & 255, (v >> 8) & 255

ALLOWED = set()
def allow(lo, hi): ALLOWED.update(range(lo, hi))
allow(S['STACKTOP'] - 96, S['STACKTOP'])
for mod in ('FLIGHT', 'SHIP', 'GFX', 'PLANET', 'DASH', 'COMBAT'):
    allow(S[mod + '_START'], S[mod + '_END'])           # SMC and work bytes
allow(S['M32'], S['M32'] + 3)
allow(S['KEYS'], S['KEYS'] + 8)
for ws in ('SHIPWS', 'FLYWS', 'DUSTWS', 'PLWS', 'DASHWS', 'CBWS'):
    allow(S[ws], S[ws] + 256)
allow(S['FCACHE0'], S['FCACHE0'] + 5 * CSZ)
allow(C0, C0 + NSLOT * CSZ)
allow(S['CASH'], S['CASH'] + 4)                         # P2a: bounties
allow(S['CMDRX'], S['CMDRX'] + S['CMDRXSZ'])            # P2a: KILLS, RATING
allow(S['HWN'], S['HWN'] + 512)                         # F7b sun half-widths, states (planet on)
allow(S['GALAXY_START'], S['GALAXY_END'])               # safe-zone "S": SCHR's work bytes
allow(S['SCL'], S['SCPX'] + 1)                          # and its text cursor
LOW = (0x4009, 0xC000)

def call(label, guard=True, **regs):
    scr = SCR[0] if m.memory[S['DRAWBUF']] == SCR[0] >> 8 else SCR[1]
    before = mem(*LOW) if guard else None
    for r, v in regs.items():
        setattr(m, r, v)
    m.iy, m.ix = 0x4000, 0x1234
    m.sp = S['STACKTOP'] - 2
    m.memory[m.sp], m.memory[m.sp + 1] = TRAP & 0xFF, TRAP >> 8
    m.pc = S[label] if isinstance(label, str) else label
    t = 0
    while m.pc not in (TRAP, S['DEAD']) and t < 50_000_000:
        m.ticks_to_stop = 200_000
        m.run()
        t += 200_000 - m.ticks_to_stop
    assert m.pc in (TRAP, S['DEAD']) and m.ix == 0x1234 and m.iy == 0x4000, label
    if guard:
        after = mem(*LOW)
        bad = [LOW[0] + i for i in range(len(after)) if after[i] != before[i]
               and LOW[0] + i not in ALLOWED and not scr <= LOW[0] + i < scr + SSIZE]
        assert not bad, f"{label} wrote outside its areas at {[hex(x) for x in bad[:5]]}"
    return t - 10

def cb(guard=True):
    """CBUPD as FLY runs it: CBUPD, then (FLIPW) CBIDLE's tactics (P1).
    F8b: KEYFR first (at least one frame passes between updates; M latches)."""
    call('KEYFR', guard)
    t = call('CBUPD', guard)
    if m.pc != S['DEAD']:
        t += call('CBIDLE', guard)
    return t

fails = 0
def check(name, ok, info=''):
    global fails
    if not ok:
        fails += 1
        if fails <= 40:
            print(f"FAIL {name} {info}")

# ---- set-up ------------------------------------------------------------------------
call('MKSQ', guard=False)
call('MKRECIP', guard=False)
for t in range(4):
    p = S['CTYP'] + 3 * t
    CTYP[t] = tuple(m.memory[p + i] for i in range(3))
ENRG = {t: CTYP[t][0] for t in range(4)}

def slot(i): return SL + i * SZ
def axes_from(nose, roof):
    """Axes (2.14) with the given unit nose and roof (side = roof x nose)."""
    side = [roof[1] * nose[2] - roof[2] * nose[1], roof[2] * nose[0] - roof[0] * nose[2],
            roof[0] * nose[1] - roof[1] * nose[0]]
    f = lambda v: [int(round(16384 * c)) for c in v]
    return {'s': f(side), 'r': f(roof), 'n': f(nose)}
def rand_axes(r):
    while True:
        n = [r.gauss(0, 1) for _ in range(3)]
        l = math.sqrt(sum(c * c for c in n))
        n = [c / l for c in n]
        t = [r.gauss(0, 1) for _ in range(3)]
        d = sum(p * q for p, q in zip(t, n))
        t = [p - d * q for p, q in zip(t, n)]
        l = math.sqrt(sum(c * c for c in t))
        if l > 0.1:
            return axes_from(n, [c / l for c in t])
FACE_US = axes_from([0, 0, -1], [0, 1, 0])
def put_ship(i, pos, ax=FACE_US, typ=T_COBRA, role=1, energy=None, speed=0, expl=0, lcd=0):
    b = slot(i)
    for k, p in enumerate(pos):
        for j in range(3):
            m.memory[b + 3 * k + j] = (p >> (8 * j)) & 255
    for n, o in (('s', 'S_SIDE'), ('r', 'S_ROOF'), ('n', 'S_NOSE')):
        for k in range(3):
            wr16(b + O[o] + 2 * k, ax[n][k])
    m.memory[b + O['S_SPEED']], m.memory[b + O['S_TYPE']] = speed, typ
    m.memory[b + O['S_EXPL']] = expl
    m.memory[b + O['S_ENRG']] = ENRG.get(typ, 100) if energy is None else energy
    m.memory[b + O['S_ROLE']] = role
    m.memory[b + O['S_LCD']] = lcd
    m.memory[b + O['S_SEED']] = 0x5A
    m.memory[C0 + i * CSZ + 4] = 0xFF
def get(i, k): return m.memory[slot(i) + O[k]]
def axes(i):
    b = slot(i)
    return {n: [s16(rd16(b + O[o] + 2 * k)) / 16384 for k in range(3)]
            for n, o in (('s', 'S_SIDE'), ('r', 'S_ROOF'), ('n', 'S_NOSE'))}
def pos(i):
    b = slot(i)
    return [s16(rd16(b + 3 * k)) for k in range(3)]

KEY = {'M': (0x7F, 4)}
def press(*names):
    keys.clear()
    for n in names:
        r, b = KEY[n]
        keys[r] = keys.get(r, 0) | b
pat = bytes([0x3A, S['UNACT'] & 255, S['UNACT'] >> 8, 0xFE, S['MAXSH']])
SPAWNCP = S['FLIGHT_START'] + mem(S['FLIGHT_START'], S['FLIGHT_END']).index(pat) + 4
def spawning(on): m.memory[SPAWNCP] = S['MAXSH'] if on else 0
def bufidx(): return 0 if m.memory[S['DRAWBUF']] == SCR[0] >> 8 else 1
def flip(): m.memory[S['DRAWBUF']] ^= (SCR[0] ^ SCR[1]) >> 8
def update(fr=4, fire=False, guard=True):
    """One FLY iteration without FLIP's wait: STEPF, CBUPD (+DASH), flip."""
    press('M') if fire else press()
    for _ in range(fr):                 # F8b: VSHOOK's KEYFR every frame
        call('KEYFR', guard)
    m.memory[S['UFR']] = fr
    t1 = call('STEPF', guard)
    t2 = call('CBUPD', guard)
    dead = m.pc == S['DEAD']
    if not dead:
        t2 += call('CBIDLE', guard)     # P1: tactics in FLIPW's wait
    flip()
    return t1, t2, dead
def reset(planet=False):
    m.memory[S['DRAWBUF']] = SCR[0] >> 8
    for b in SCR:
        m.set_memory_block(b, bytes([BG]) * SSIZE)
    call('FLINIT', guard=False)
    call('DINIT', guard=False)
    call('CBINIT', guard=False)
    m.memory[S['PLON']] = 1 if planet else 0
    m.memory[S['PLSAFE']] = 0
    m.memory[S['USH']] = 0
    spawning(False)
    press()
def ink(b, x, y):
    v = m.memory[SCR[b] + y * 32 + x // 8] & (0x80 >> (x & 7))
    return bool(v) != bool(BG)
def snapshot(): return bytes(m.memory[0x4000:0xC000])
def restore(sn): m.set_memory_block(0x4000, sn)

# ---- AY detection --------------------------------------------------------------------
ay['on'] = False; ay['outs'] = []
reset()
check('no AY: AYON 0', m.memory[S['AYON']] == 0)
n0 = len(ay['outs'])
put_ship(0, [0, 0, 600], typ=T_SW)
update(fire=True)
check('no AY: silent', len(ay['outs']) == n0, ay['outs'][n0:])
ay['on'] = True; ay['outs'] = []
reset()
check('AY found', m.memory[S['AYON']] != 0)
check('AY silenced at start', ay['regs'][8] == 0 and ay['regs'][9] == 0 and ay['regs'][10] == 0
      and ay['regs'][7] == 0x3F)
ay['outs'] = []
update(fire=True)
check('AY laser sound', ay['regs'][0] == 0x38 and ay['regs'][7] == 0x3E and ay['regs'][8] == 0x10,
      ay['regs'])
ay['on'] = False

# ---- CBSPN: types and states ------------------------------------------------------------
reset()
UT = S['UT']
cnt = {}
for i in range(800):
    m.memory[S['PLSAFE']] = 0
    call('CBSPN')
    t, r = m.memory[UT + O['S_TYPE']], m.memory[UT + O['S_ROLE']]
    cnt[(t, r != 0)] = cnt.get((t, r != 0), 0) + 1
    check('spawn state', m.memory[UT + O['S_EXPL']] == 0 and m.memory[UT + O['S_LCD']] == 0
          and m.memory[UT + O['S_ENRG']] == ENRG[t], i)
want = {(T_COBRA, False), (T_COBRA, True), (T_SW, True), (T_VIP, True)}
check('spawn kinds', set(cnt) == want, cnt)
check('spawn mix', all(120 <= c <= 280 for c in cnt.values()), cnt)
for i in range(200):
    m.memory[S['PLSAFE']] = 1
    call('CBSPN')
    check('safe zone: Cobra traders only', m.memory[UT + O['S_TYPE']] == T_COBRA
          and m.memory[UT + O['S_ROLE']] == 0, i)
print("spawns outside the safe zone (type, hostile): " +
      ", ".join(f"{k}: {v}" for k, v in sorted(cnt.items())))
reset()                                          # F5's spawner calls CBSPN
spawning(True)
seen = set()
for i in range(300):
    update(7, guard=False)
    for k in range(NSLOT):
        if get(k, 'S_TYPE') != 0xFF:
            seen.add(get(k, 'S_TYPE'))
    if i % 10 == 0:
        for k in range(NSLOT):
            m.memory[slot(k) + O['S_TYPE']] = 0xFF
check('STEPF spawns all three types', seen == {T_COBRA, T_SW, T_VIP}, seen)

# ---- laser hit test ---------------------------------------------------------------------
reset()
put_ship(0, [0, 0, 700], typ=T_SW, role=0)          # in the crosshairs, a trader
put_ship(1, [500, 0, 1500], typ=T_COBRA)            # off-centre
put_ship(2, [0, 0, 2500], typ=T_VIP)                # behind ship 0, also in the crosshairs
put_ship(3, [0, 30, 3500], typ=T_COR, role=0, energy=0)   # the station: never hit
update(fire=False)
update(fire=False)                                  # boxes drawn in both buffers
e0 = [get(k, 'S_ENRG') for k in range(4)]
m.memory[S['UFR']] = 4
press('M')
call('KEYFR')                           # F8b: latches M (LASOFF looks at it)
call('STEPF')
cb()
LD = S['LDMG']
check('hit: centre ship', get(0, 'S_ENRG') == e0[0] - LD, (e0[0], get(0, 'S_ENRG')))
check('hit: trader turns hostile', get(0, 'S_ROLE') != 0)
check('hit: ship behind it in the crosshairs too', get(2, 'S_ENRG') == e0[2] - LD)
check('miss: off-centre ship', get(1, 'S_ENRG') == e0[1])
check('miss: station', get(3, 'S_ENRG') == 0 and get(3, 'S_TYPE') == T_COR and get(3, 'S_EXPL') == 0)
check('laser cooldown', m.memory[S['CLCD']] == S['LASRATE'])
check('laser flag in its buffer', m.memory[S['CBWS'] + m.memory[S['DRAWBUF']]] == 1)
cb()                                       # cooling down: no second shot
check('cooldown: no shot', get(0, 'S_ENRG') == e0[0] - LD)
for k in range(2):                                  # hit until it dies
    m.memory[S['CLCD']] = 0
    cb()
check('dies at 0 energy', get(0, 'S_ENRG') == 0 and get(0, 'S_EXPL') == 1, (get(0, 'S_ENRG'), get(0, 'S_EXPL')))
m.memory[S['CLCD']] = 0
eb = get(0, 'S_EXPL')
cb()
check('exploding ship not hit, counts up', get(0, 'S_EXPL') == eb + 4, get(0, 'S_EXPL'))
check('exploding ship not hit, ship behind still hit', get(2, 'S_ENRG') <= e0[2] - 2 * LD)

# ---- laser lines: drawn, then erased two updates later -----------------------------------
reset()
put_ship(0, [3000, 2000, 9000], typ=T_COBRA)        # something on screen, never in the crosshairs
update(); update()
sn = snapshot()
update(fire=True)
b = 1 - bufidx()                                    # the buffer just drawn
check('laser drawn', ink(b, 0, VH - 1) and ink(b, 255, VH - 1) and ink(b, S['CENX'], S['CENY'])
      and any(ink(b, 64, y) for y in range(S['CENY'], VH)))
for _ in range(3):
    update()
got = (mem(SCR[0], SCR[0] + SSIZE), mem(SCR[1], SCR[1] + SSIZE))
restore(sn)
for _ in range(4):
    update()
want = (mem(SCR[0], SCR[0] + SSIZE), mem(SCR[1], SCR[1] + SSIZE))
check('laser erased in both buffers (same as never fired)', got == want)

# ---- explosion: drawn inside its box, gone afterwards --------------------------------------
reset()
put_ship(0, [40, -20, 900], ax=axes_from([0.6, 0, 0.8], [0, 1, 0]), typ=T_COBRA, energy=LD)
put_ship(1, [-2500, 800, 6000], typ=T_SW, role=0)
update(); update()
update(fire=True)                                   # kills ship 0
check('explosion starts', get(0, 'S_EXPL') == 1)
sn = snapshot()
m.memory[slot(0) + O['S_TYPE']] = 0xFF              # control: the ship just vanishes
ctrl = []
for _ in range(20):
    update()
    ctrl.append((mem(SCR[0], SCR[0] + SSIZE), mem(SCR[1], SCR[1] + SSIZE)))
restore(sn)
n_upd, outside, shown, freed_at = 0, 0, 0, None
boxes = []
for k in range(20):
    bi = bufidx()
    update()
    n_upd += 1
    box = [m.memory[S['BOXES'] + bi * NSLOT * 4 + i] for i in range(4)]
    cur = (mem(SCR[0], SCR[0] + SSIZE), mem(SCR[1], SCR[1] + SSIZE))
    if k >= 2 and get(0, 'S_TYPE') != 0xFF:
        diff = [i for i in range(VH * 32) if cur[bi][i] != ctrl[k][bi][i]]
        for i in diff:
            y, xb = divmod(i, 32)
            bits = cur[bi][i] ^ ctrl[k][bi][i]
            for bit in range(8):
                if bits & (0x80 >> bit):
                    x = xb * 8 + bit
                    shown += 1
                    if box[2] == 0xFF or not (box[0] <= x <= box[1] and box[2] <= y <= box[3]):
                        outside += 1
    if get(0, 'S_TYPE') == 0xFF and freed_at is None:
        freed_at = k
    if freed_at is not None and k >= freed_at + 2:
        check('after the explosion both buffers as without it', cur == ctrl[k], k)
        break
check('explosion dots inside the box', outside == 0, outside)
check('explosion visible', shown > 30, shown)
check('slot freed after EXPLEN frames', freed_at is not None and (freed_at + 1) * 4 + 1 >= S['EXPLEN'],
      freed_at)
print(f"explosion: {shown} dot changes over its updates, slot freed after {freed_at + 1} updates")

# ---- explosion projection -------------------------------------------------------------------
reset()
worst = [0, 0]
rnd = random.Random(8)
for i in range(400):
    z = int(math.exp(rnd.uniform(math.log(64), math.log(16000))))
    x = int(rnd.uniform(-0.5, 0.5) * z)
    y = int(rnd.uniform(-0.22, 0.22) * z)
    ex = rnd.randrange(1, 49)
    put_ship(0, [x, y, z], expl=ex)
    BX = S['BOXES']
    call('EXPDRAW', hl=slot(0) + O['S_TYPE'], de=BX, bc=C0)
    R = 2 * ex + 8
    sx, sy = 128 + 256 * x / z, S['CENY'] - 256 * y / z
    rad = min(127, 256 * min(R, z // 2) / z)
    box = [m.memory[BX + k] for k in range(4)]
    if 0 <= round(sx) <= 255 and 0 <= round(sy) < VH and abs(x) <= z // 2 and abs(y) <= z // 2:
        if box[2] == 0xFF:
            check('explosion in view drawn', abs(sy - VH / 2) > VH / 2 - 2 or abs(sx - 128) > 126,
                  (x, y, z))
            continue
        ex_, ey_, er = m.memory[S['ESX']], m.memory[S['ESY']], m.memory[S['ERAD']]
        worst = [max(worst[0], abs(ex_ - sx), abs(ey_ - sy)), max(worst[1], abs(er - rad))]
        check('cache invalidated', m.memory[C0 + 4] == 0xFF)
        check('box', box == [max(ex_ - er, 0), min(ex_ + er, 255), max(ey_ - er, 0),
                             min(ey_ + er, VH - 1)], (box, ex_, ey_, er))
    else:
        check('explosion off view: nothing', box[2] == 0xFF, (x, y, z, box))
for z in (63, -100, 0):
    put_ship(0, [0, 0, z], expl=5)
    call('EXPDRAW', hl=slot(0) + O['S_TYPE'], de=S['BOXES'], bc=C0)
    check('explosion too near: nothing', m.memory[S['BOXES'] + 2] == 0xFF, z)
check('explosion projection within 2 px', worst[0] <= 2 and worst[1] <= 2, worst)
print(f"explosion projection: centre within {worst[0]:.2f} px, radius within {worst[1]:.2f} px")

# ---- collisions -------------------------------------------------------------------------------
for typ, p, hit in ((T_COBRA, [20, -10, 40], True), (T_COBRA, [0, 0, 113], True),
                    (T_COBRA, [0, 0, 114], False), (T_COBRA, [113, -113, 0], True),
                    (T_SW, [0, 0, 63], True), (T_SW, [0, 0, 64], False), (T_VIP, [-63, 0, -10], True),
                    (T_COR, [0, 0, 30], False)):
    reset()
    m.memory[S['DSHLD']] = 200
    put_ship(0, p, typ=typ, role=0, energy=90)
    m.memory[S['UFR']] = 4
    cb()
    if hit:
        check('collision', get(0, 'S_ENRG') == 0 and m.memory[S['DSHLD']] == 200 - S['CDMG'] + 1,
              (typ, p, get(0, 'S_ENRG'), m.memory[S['DSHLD']]))
        cb()
        check('collision -> explosion', get(0, 'S_EXPL') == 1, (typ, p))
    else:
        check('no collision', get(0, 'S_ENRG') == 90 and m.memory[S['DSHLD']] == 201, (typ, p))

# ---- OUCH, recharge, death --------------------------------------------------------------------
for sh, en, d in ((100, 200, 24), (10, 100, 24), (0, 30, 12), (5, 3, 64), (255, 255, 64)):
    reset()
    m.memory[S['DSHLD']], m.memory[S['DENRG']] = sh, en
    call('OUCH', af=d << 8)
    esh = max(sh - d, 0)
    een = en - max(d - sh, 0) if d > sh else en
    check('OUCH', (m.memory[S['DSHLD']], m.memory[S['DENRG']]) == (esh, max(een, 0)),
          (sh, en, d, m.memory[S['DSHLD']], m.memory[S['DENRG']]))
reset()
m.memory[S['DSHLD']], m.memory[S['DENRG']] = 250, 254
m.memory[S['UFR']] = 7
cb()
check('recharge: 1 per update', (m.memory[S['DSHLD']], m.memory[S['DENRG']]) == (251, 255))
m.memory[S['DSHLD']], m.memory[S['DENRG']] = 10, 1
put_ship(0, [0, 0, 50], typ=T_SW)
cb()                                    # collision in CBIDLE (P1) ...
call('CBUPD')                           # ... the next CBUPD finds us dead
check('death -> DEAD', m.pc == S['DEAD'] and m.memory[S['DENRG']] == 0)

# ---- tactics ---------------------------------------------------------------------------------------
def angle_to_us(i, away=False):
    n = axes(i)['n']
    p = pos(i)
    d = [-c for c in p] if not away else p
    l = math.sqrt(sum(c * c for c in d)) * math.sqrt(sum(c * c for c in n))
    return math.degrees(math.acos(max(-1, min(1, sum(x * y for x, y in zip(n, d)) / l))))
def ortho(i):
    ax = axes(i)
    d = lambda p, q: sum(x * y for x, y in zip(p, q))
    return max(max(abs(math.sqrt(d(v, v)) - 1) for v in ax.values()),
               abs(d(ax['s'], ax['r'])), abs(d(ax['s'], ax['n'])), abs(d(ax['r'], ax['n'])))
conv, n_runs, upd_needed, worst_o, shots_ok, in_range = 0, 60, [], 0, 0, 0
rnd = random.Random(3)
for run in range(n_runs):
    reset()
    m.memory[S['DSHLD']], m.memory[S['DENRG']] = 255, 255
    dist = rnd.uniform(800, 2800)
    v = [rnd.gauss(0, 1) for _ in range(3)]
    l = math.sqrt(sum(c * c for c in v))
    p = [int(dist * c / l) for c in v]
    typ = rnd.choice((T_COBRA, T_SW, T_VIP))
    put_ship(0, p, ax=rand_axes(rnd), typ=typ, role=1)
    m.memory[S['UFR']] = 4
    done = None
    shots = 0
    for k in range(80):
        sh0 = m.memory[S['DSHLD']]
        cb()
        if m.memory[S['DSHLD']] < sh0 + 1 and sh0 + 1 <= 255:
            shots += 1
            ang = angle_to_us(0)
            check('fires only when aligned', ang < 14 and max(abs(c) for c in p) < 3072, (ang, p))
        m.memory[S['DSHLD']] = 254 if m.memory[S['DSHLD']] >= 254 else m.memory[S['DSHLD']]
        if done is None and angle_to_us(0) < 11:
            done = k
    check('attack speed', get(0, 'S_SPEED') == CTYP[typ][1])
    worst_o = max(worst_o, ortho(0))
    if done is not None:
        conv += 1
        upd_needed.append(done)
        if max(abs(c) for c in p) < 3072:
            in_range += 1
            shots_ok += shots > 0
check('tactics: turns to face us', conv >= n_runs - 1, f"{conv} of {n_runs}")
check('tactics: axes stay orthonormal (no TIDY here)', worst_o < 0.03, worst_o)
check('tactics: aligned ships within range fire', shots_ok >= 0.9 * in_range, (shots_ok, in_range))
print(f"tactics: {conv}/{n_runs} turned to within 11 degrees (dead zone c/8 per axis), median {sorted(upd_needed)[len(upd_needed)//2]}"
      f" updates of 4 frames; axes error <= {worst_o:.4f}")
# fleeing (low energy) turns away; traders fly straight; safe zone: no shots
for case in ('flee', 'trader', 'safe', 'far'):
    reset()
    p = [300, -200, 1500] if case != 'far' else [300, -200, 4000]
    ax = axes_from([0, 0, -1], [0, 1, 0])
    en = ENRG[T_SW] // 4 - 1 if case == 'flee' else ENRG[T_SW]
    put_ship(0, p, ax=ax, typ=T_SW, role=0 if case == 'trader' else 1, energy=en)
    ax0 = axes(0)
    m.memory[S['UFR']] = 4
    shots = 0
    for k in range(70):
        if case == 'safe':
            m.memory[S['PLSAFE']] = 1
        m.memory[S['DSHLD']] = 200
        cb()
        shots += m.memory[S['DSHLD']] < 201
    if case == 'flee':
        check('flee: turns away', angle_to_us(0, away=True) < 10, angle_to_us(0, away=True))
        check('flee: no shots', shots == 0)
    elif case == 'trader':
        check('trader: flies straight', axes(0) == ax0 and shots == 0)
    elif case == 'safe':
        check('safe zone: no shots', shots == 0 and angle_to_us(0) < 11)
    else:
        check('out of range: no shots', shots == 0 and angle_to_us(0) < 11)

def wr24(ad, v):
    for j in range(3):
        m.memory[ad + j] = (v >> (8 * j)) & 255
# ---- F15: equipment: beam laser x2, extra energy unit +2, fuel scoops -------------------------------
EQ = S['EQUIP']
allow(S['FUEL'], S['FUEL'] + 2)                         # (scooped fuel)
for eq, want in ((0, LD), (S['EQ_BEAM'], 2 * LD), (15, 2 * LD), (15 & ~S['EQ_BEAM'], LD)):
    reset()
    m.memory[EQ] = eq
    put_ship(0, [0, 0, 700], typ=T_COBRA, role=0)
    update(); update()
    e0 = get(0, 'S_ENRG')
    m.memory[S['UFR']] = 4
    m.memory[S['CLCD']] = 0
    press('M')
    call('KEYFR')
    call('STEPF')
    cb()
    check(f'F15 laser damage, equipment {eq:04b}', e0 - get(0, 'S_ENRG') == want, (e0, get(0, 'S_ENRG'), want))
for eq, en0, want in ((0, 100, 103), (S['EQ_EEU'], 100, 106), (15, 100, 106), (S['EQ_EEU'], 254, 255),
                      (S['EQ_EEU'], 255, 255), (15 & ~S['EQ_EEU'], 254, 255)):
    reset()
    m.memory[EQ] = eq
    m.memory[S['DSHLD']], m.memory[S['DENRG']] = 100, en0
    for fr in (1, 4, 7):
        m.memory[S['UFR']] = fr
        cb()
    check(f'F15 recharge, equipment {eq:04b}, energy {en0}', (m.memory[S['DSHLD']], m.memory[S['DENRG']]) == (103, want),
          (m.memory[S['DSHLD']], m.memory[S['DENRG']]))
SCP, R = S['EQ_SCP'], 65536
def scoop(eq, sun, speed=20, fuel=10, ups=64, fr=4):
    """ups updates of fr frames (FRAMES counting down as the ROM does) with the
    sun at sun: fuel scooped"""
    reset()
    m.memory[EQ] = eq
    for k in range(3):
        wr24(S['SPOS'] + 3 * k, sun[k] & 0xFFFFFF)
    m.memory[S['USPEED']] = speed
    wr16(S['FUEL'], fuel)
    m.memory[S['SV_FRAMES']] = 0x37
    for _ in range(ups):
        m.memory[S['SV_FRAMES']] = (m.memory[S['SV_FRAMES']] - fr) & 255
        m.memory[S['UFR']] = fr
        cb()
    return rd16(S['FUEL']) - fuel
for name, args, want in (('near, 256 frames of 4', (SCP, [0, 0, R]), 8),
                         ('near, 7-frame updates (35 x 7 = 245 frames; FRAMES reached 0 mod 32 in 8 of them)',
                          (SCP, [R, -R, 2 * R - 1], 20, 10, 35, 7),
                          sum(((55 - 7 * k) & 31) < 7 for k in range(1, 36))),
                         ('edge: -2 x 65,536 in x', (SCP, [-2 * R, 0, R]), 8),
                         ('edge: 2 x 65,536 - 1 in y', (SCP, [0, 2 * R - 1, -R]), 8),
                         ('too far: -2 x 65,536 - 1 in x', (SCP, [-2 * R - 1, 0, R]), 0),
                         ('too far: 2 x 65,536 in z', (SCP, [0, 0, 2 * R]), 0),
                         ('no scoops', (15 & ~SCP, [0, 0, R]), 0),
                         ('speed 0', (SCP, [0, 0, R], 0), 0),
                         ('full at 7.0 LY', (SCP, [0, 0, R], 20, 66), 4),
                         ('all equipment', (15, [0, 0, R]), 8)):
    got = scoop(*args)
    check(f'F15 fuel scoops: {name}', got == want, (got, want))
wr16(S['FUEL'], 0)
m.memory[EQ] = 0

# ---- shields recharge 1 per update (user's play test); "S" in the safe zone (permanent) ----------------
reset()
m.memory[S['DSHLD']], m.memory[S['DENRG']] = 100, 100
for fr in (1, 4, 7):
    m.memory[S['UFR']] = fr
    cb()
check('shields +1 per update whatever the frames', (m.memory[S['DSHLD']], m.memory[S['DENRG']]) == (103, 103))
SIX, SIY = S['SIX'], S['SIY']
def scell(b): return [m.memory[SCR[b] + (SIY + r) * 32 + SIX // 8] for r in range(5)]
for b in range(2):
    m.memory[S['DRAWBUF']] = SCR[b] >> 8
    for r in range(5):                              # junk in the cell first
        m.memory[SCR[b] + (SIY + r) * 32 + SIX // 8] = 0x5A
    m.memory[S['PLSAFE']] = 1
    cb()
    on = scell(b)
    m.memory[S['PLSAFE']] = 0
    cb()
    off = scell(b)
    blank = [BG] * 5
    check('S cell: glyph in the safe zone, blank outside', off == blank and on != blank
          and sum(bin(v ^ BG).count('1') for v in on) >= 7, (b, on, off))
    m.memory[S['PLSAFE']] = 1
    cb()
    check('S drawn the same every update', scell(b) == on, b)
    m.memory[S['PLSAFE']] = 0

# ---- crosshair: ink in every update (P1 fix: STEPF leaves GMODE at EOR for the dust) ----------
reset()
okx = []
for u in range(6):
    update()
    b = 1 - bufidx()
    okx.append(ink(b, S['CENX'] - 7, S['CENY']) and ink(b, S['CENX'], S['CENY'] - 5))
check('crosshair drawn (ink) in every update', all(okx), okx)

# ---- P2a: enemy beam ----------------------------------------------------------------------------
def unit(v):
    l = math.sqrt(sum(c * c for c in v))
    return [c / l for c in v]
def facing(p):
    n = unit([-c for c in p])
    r = [0, 1, 0]
    d = sum(a_ * b_ for a_, b_ in zip(r, n))
    return axes_from(n, unit([a_ - d * b_ for a_, b_ in zip(r, n)]))
def bufs(): return (mem(SCR[0], SCR[0] + SSIZE), mem(SCR[1], SCR[1] + SSIZE))
def on_seg(x, y, x0, y0, x1, y1):
    dx, dy = x1 - x0, y1 - y0
    t = max(0, min(1, ((x - x0) * dx + (y - y0) * dy) / (dx * dx + dy * dy or 1)))
    return math.hypot(x0 + t * dx - x, y0 + t * dy - y) <= 0.75
EBOT = (S['CENX'], VH - 1)
nbeam = 0
def wr24(ad, v):
    for j in range(3):
        m.memory[ad + j] = (v >> (8 * j)) & 255
# the last case: a held planet (r ~60 px, centre at the top of the view) whose outline the beam
# crosses, the ship inside its inner box (its box clears don't repaint it): only LASOFF's PLDMG
# can repair the outline after the beam's erase
for case, (p, planet) in enumerate((([300, 150, 1500], False), ([-420, -90, 1200], True),
                                    ([60, 200, 900], True), ([-700, 300, 2600], False),
                                    ([0, 122, 1200], [0, 4915, 34952]))):
    reset(bool(planet))
    m.memory[S['STBLK'] + O['S_Z'] + 1] |= 0x80     # station far: outside the safe zone
    if isinstance(planet, list):
        for k in range(3):
            wr24(S['PPOS'] + 3 * k, planet[k])
    m.memory[S['DSHLD']] = m.memory[S['DENRG']] = 255
    put_ship(0, p, ax=facing(p), typ=T_SW, role=1)
    put_ship(1, [2500, -600, 5000], typ=T_COBRA, role=0)   # something else on screen
    fired = None
    for u in range(12):
        sh = m.memory[S['DSHLD']]
        update()
        if m.memory[S['EFIRE']]:
            fired = u
            break
    check('beam: the enemy fires', fired is not None and m.memory[S['EFIRE']] == 1, case)
    check('beam: it hit us', m.memory[S['DSHLD']] < 255, case)
    sn = snapshot()
    m.memory[S['EFIRE']] = 0                    # control: the same shot, no beam
    ctrl = []
    for _ in range(4):
        update()
        ctrl.append(bufs())
    restore(sn)
    bi = bufidx()
    update()                                    # the beam, in buffer bi
    rec = [m.memory[S['CBWS'] + (SCR[bi] >> 8) + k] for k in range(5)]
    box = [m.memory[S['BOXES'] + bi * NSLOT * 4 + k] for k in range(4)]
    x0, y0 = (box[0] + box[1]) // 2, (box[2] + box[3]) // 2
    check('beam: record', rec == [2, x0, y0, EBOT[0], EBOT[1]] and m.memory[S['EFIRE']] == 0,
          (case, rec, box))
    cur = bufs()
    diff = [(i % 32 * 8 + bit, i // 32) for i in range(VH * 32) if cur[bi][i] != ctrl[0][bi][i]
            for bit in range(8) if (cur[bi][i] ^ ctrl[0][bi][i]) & (0x80 >> bit)]
    check('beam: drawn from the box centre to the bottom centre (ink)',
          ink(bi, x0, y0) and ink(bi, *EBOT) and diff and
          all(on_seg(x, y, x0, y0, *EBOT) for x, y in diff), (case, len(diff)))
    check('beam: only in the buffer drawn', cur[1 - bi] == ctrl[0][1 - bi], case)
    nbeam += len(diff)
    for k in range(1, 4):
        update()
        if k >= 2:                              # the beam's buffer redrawn
            check('beam: erased, both buffers as with no beam', bufs() == ctrl[k], (case, k))
    check('beam: record cleared', m.memory[S['CBWS'] + (SCR[bi] >> 8)] & 2 == 0, case)
# our laser and a beam in the same buffer, M held (LASOFF keeps our laser, erases the beam)
reset(True)
m.memory[S['STBLK'] + O['S_Z'] + 1] |= 0x80
m.memory[S['DSHLD']] = m.memory[S['DENRG']] = 255
p = [250, 120, 1400]
put_ship(0, p, ax=facing(p), typ=T_VIP, role=1, energy=250)
for u in range(12):
    update(fire=True)
    if m.memory[S['EFIRE']]:
        break
sn = snapshot()
m.memory[S['EFIRE']] = 0
ctrl = []
for _ in range(4):
    update(fire=True)
    ctrl.append(bufs())
restore(sn)
got = []
for _ in range(4):
    update(fire=True)
    got.append(bufs())
check('beam + our laser held: same as no beam after its erase', got[2:] == ctrl[2:] and got[0] != ctrl[0])
print(f"enemy beam: {nbeam} pixels over 4 shots, drawn one update, erased in both buffers")

# ---- P2a: kills, bounties, rating ------------------------------------------------------------------
def cash(): return int.from_bytes(mem(S['CASH'], S['CASH'] + 4), 'little')
BNT = [m.memory[S['BOUNTY'] + k] for k in range(4)]
check('bounties (0.1 Cr): trader 0, Cobra pirate 17.5, Sidewinder 5.0, Viper 10.0', BNT == [0, 175, 50, 100], BNT)
KILLS, RATING = S['KILLS'], S['RATING']
for kind, typ in enumerate((T_COBRA, T_COBRA, T_SW, T_VIP)):
    for how in ('laser', 'collision'):
        reset()
        m.set_memory_block(S['CASH'], (12345).to_bytes(4, 'little'))
        wr16(KILLS, 41)
        if how == 'laser':
            put_ship(0, [0, 0, 700], typ=typ, role=kind, energy=LD)
            update(); update()
            m.memory[S['UFR']] = 4
            press('M')
            call('KEYFR')
            call('STEPF')
            cb()
            check('laser kill: role turned hostile, kind kept', get(0, 'S_ROLE') == 0x80 | kind, get(0, 'S_ROLE'))
        else:
            put_ship(0, [0, 0, 40], typ=typ, role=kind, energy=90)
            m.memory[S['UFR']] = 4
            cb(); cb()
        check(f'kill ({how}) explodes', get(0, 'S_EXPL') == 1, (kind, how))
        check(f'kill ({how}): bounty', cash() == 12345 + BNT[kind], (kind, how, cash()))
        check(f'kill ({how}): KILLS + 1', rd16(KILLS) == 42, (kind, how, rd16(KILLS)))
        n0, c0 = rd16(KILLS), cash()
        cb()                                    # exploding: no second kill
        check('exploding ship: no second kill', (rd16(KILLS), cash()) == (n0, c0))
# a trader shot (role $80) pays nothing; a station never counts
reset()
put_ship(0, [0, 0, 700], typ=T_COBRA, role=0x80, energy=0)
put_ship(1, [0, 300, 3000], typ=T_COR, role=0, energy=0)
wr16(KILLS, 0)
c0 = cash()
cb()
check('shot trader: no bounty, a kill', cash() == c0 and rd16(KILLS) == 1)
EDGES = [(1, 0), (7, 0), (8, 1), (15, 1), (16, 2), (31, 2), (32, 3), (63, 3), (64, 4), (127, 4),
         (128, 5), (255, 5), (256, 5), (511, 5), (512, 6), (2559, 6), (2560, 7), (6399, 7), (6400, 8),
         (9999, 8), (65535, 8)]
def rating(k): return sum(k >= t for t in (8, 16, 32, 64, 128, 512, 2560, 6400))
for k, want in EDGES:
    reset()
    wr16(KILLS, k - 1)
    m.memory[RATING] = 0x55
    put_ship(0, [0, 0, 900], typ=T_SW, role=2, energy=0)
    cb()
    check('rating', rd16(KILLS) == k and m.memory[RATING] == want == rating(k), (k, m.memory[RATING], want))
for k in range(1, 700):                         # every kill count up to 700, a sample beyond
    reset()
    wr16(KILLS, k - 1)
    put_ship(0, [0, 0, 900], typ=T_SW, role=2, energy=0)
    cb()
    if m.memory[RATING] != rating(k):
        check('rating (all counts)', False, (k, m.memory[RATING]))
        break
print("kills: bounty by spawn kind (laser and collision), KILLS, RATING at every threshold")

# ---- T-states: STEPF + CBUPD with 0-3 attackers -------------------------------------------------
print("T-states per update (4 frames, ships at z 400-1500 attacking, planet off; M held):")
for n in range(4):
    tot = [0, 0]
    reps = 0
    for rep in range(4):
        reset()
        rnd = random.Random(10 + rep)
        for k in range(n):
            z = rnd.randint(400, 1500)
            put_ship(k, [rnd.randint(-z // 4, z // 4), rnd.randint(-z // 8, z // 8), z],
                     ax=rand_axes(rnd), typ=(T_COBRA, T_SW, T_VIP)[k % 3], role=1, energy=250, speed=10)
        for u in range(6):
            t1, t2, dead = update(fire=True)
            m.memory[S['DSHLD']] = m.memory[S['DENRG']] = 255
            if u >= 2:
                tot[0] += t1; tot[1] += t2; reps += 1
    t1, t2 = tot[0] / reps, tot[1] / reps
    fr = (t1 + t2) / 22909
    print(f"  {n} attackers: STEPF {t1:7.0f}  CBUPD (incl. DASH) {t2:6.0f}  total {t1 + t2:7.0f} T"
          f" = {fr:.2f} frames, ~{50 / math.ceil(fr + 0.5):.1f} updates/s")

if a.png:
    from PIL import Image
    reset()
    put_ship(0, [0, 5, 500], typ=T_SW, energy=LD)
    put_ship(1, [-400, 120, 1400], ax=axes_from([0.5, 0, -0.866], [0, 1, 0]), typ=T_VIP)
    put_ship(2, [500, -150, 1800], ax=axes_from([-0.7, 0, -0.714], [0, 1, 0]), typ=T_COBRA, role=0)
    frames = []
    for k in range(8):
        update(fire=(k == 1))
        frames.append(1 - bufidx())
        img = Image.new('1', (256, NL))
        px = img.load()
        b = 1 - bufidx()
        for y in range(NL):
            for x in range(256):
                px[x, y] = 0 if ink(b, x, y) else 1
        frames[-1] = img
    out = Image.new('1', (256 * 4, NL * 2), 1)
    for k, f in enumerate(frames):
        out.paste(f, ((k % 4) * 256, (k // 4) * NL))
    out.resize((out.width * 2, out.height * 2), Image.NEAREST).save(a.png)
    print(f"wrote {a.png}")

print("ALL PASS" if not fails else f"{fails} FAILURES")
