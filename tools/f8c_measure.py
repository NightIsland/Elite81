#!/usr/bin/env python3
"""F8c: combat balance measurements in the Z80 emulator (no display).

Runs the game's own STEPF / CBUPD / CBIDLE with a scripted pilot on the keys
(O/P roll, Q/A pitch, M fire; speed set directly) and the frames per update
taken from each update's T-states (22,909 T per frame, at most 7: FLIPW).

  rates     our roll and pitch (rad/s, held key), each type's turn rate
            (rad/s off its nose) and attack speed
  chase     one pirate per run, placed as the spawner places ships; the
            pilot turns toward it (roll it onto the vertical, then pitch) and
            fires whenever it is in the crosshairs; stopped and at full
            speed: % of time in the crosshairs, time to kill, damage taken
  station   arrival (planet and station 32,768 further out, as F11), full
            speed straight at the station, spawner on, never fighting back:
            time to the safe zone, deaths, pirates spawned per minute
Usage: f8c_measure.py [--p build/test.p] [--sym build/test.sym] [--runs N]
"""
import argparse, math, random
import _vendorpath  # noqa: F401
import z80
import z81

ap = argparse.ArgumentParser()
ap.add_argument('--p', default='build/test.p')
ap.add_argument('--sym', default='build/test.sym')
ap.add_argument('--runs', type=int, default=24)
ap.add_argument('--secs', type=float, default=60)
ap.add_argument('--brief', action='store_true')
ap.add_argument('--lag', type=float, default=0.2, help='pilot reaction time (s)')
a = ap.parse_args()

S = z81.symbols(a.sym)
s16 = lambda x: (x & 0xFFFF) - 65536 if x & 0x8000 else x & 0xFFFF
SCR = (S['SCREEN'], S['SCREEN_B'])
SSIZE = S['NLINES'] * 32
SL, SZ, NSLOT = S['SLOTS'], S['SHIPSZ'], S['NSLOT']
O = {k: S[k] for k in ('S_X', 'S_Y', 'S_Z', 'S_SIDE', 'S_ROOF', 'S_NOSE', 'S_SPEED',
                       'S_TYPE', 'S_EXPL', 'S_ENRG', 'S_ROLE', 'S_LCD')}
T_COBRA, T_COR, T_SW, T_VIP = S['T_COBRA'], S['T_CORIOLIS'], S['T_SIDEW'], S['T_VIPER']
TNAME = {T_COBRA: 'Cobra', T_SW: 'Sidewinder', T_VIP: 'Viper'}
CENX, CENY, HM = S['CENX'], S['CENY'], S['HM']
FRT = 22909                                  # T per frame (F1)

m = z80.Z80Machine()
z81.load(m, a.p, S)
TRAP = 0x3FF0
m.memory[TRAP] = 0x76
m.set_breakpoint(TRAP)
m.set_breakpoint(S['DEAD'])
keys = {}
def port_in(port):
    if (port & 0xFF) == 0xCF or port & 1:
        return 0xFF
    v = 0
    for row, bits in keys.items():
        if (port >> 8) == row:
            v |= bits
    return 0xFF & ~v
m.set_input_callback(port_in)
m.set_output_callback(lambda p, v: None)
def rd16(ad): return m.memory[ad] | m.memory[ad + 1] << 8
def wr16(ad, v): m.memory[ad], m.memory[ad + 1] = v & 255, (v >> 8) & 255
def call(label):
    m.iy, m.ix = 0x4000, 0x1234
    m.sp = S['STACKTOP'] - 2
    m.memory[m.sp], m.memory[m.sp + 1] = TRAP & 0xFF, TRAP >> 8
    m.pc = S[label]
    t = 0
    while m.pc not in (TRAP, S['DEAD']) and t < 50_000_000:
        m.ticks_to_stop = 200_000
        m.run()
        t += 200_000 - m.ticks_to_stop
    assert m.pc in (TRAP, S['DEAD']), label
    return t

KEY = {'M': (0x7F, 4), 'P': (0xDF, 1), 'O': (0xDF, 2), 'A': (0xFD, 1), 'Q': (0xFB, 1)}
def press(names):
    keys.clear()
    for n in names:
        r, b = KEY[n]
        keys[r] = keys.get(r, 0) | b
pat = bytes([0x3A, S['UNACT'] & 255, S['UNACT'] >> 8, 0xFE, S['MAXSH']])
fl = bytes(m.memory[S['FLIGHT_START']:S['FLIGHT_END']])
SPAWNCP = S['FLIGHT_START'] + fl.index(pat) + 4
def spawning(on): m.memory[SPAWNCP] = S['MAXSH'] if on else 0
def bufidx(): return 0 if m.memory[S['DRAWBUF']] == SCR[0] >> 8 else 1
def flip(): m.memory[S['DRAWBUF']] ^= (SCR[0] ^ SCR[1]) >> 8
def slot(i): return SL + i * SZ
def get(i, k): return m.memory[slot(i) + O[k]]
def pos(b): return [s16(rd16(b + 3 * k)) for k in range(3)]
def nose(b): return [s16(rd16(b + O['S_NOSE'] + 2 * k)) / 16384 for k in range(3)]

fr_last = [4]
def update(names, speed=None):
    """One FLY iteration: KEYFR per frame, STEPF, CBUPD, CBIDLE, flip.
    Frames = this update's T-states / FRT, rounded up, 1..7 (FLIPW)."""
    press(names)
    fr = fr_last[0]
    for _ in range(fr):
        if speed is not None:
            m.memory[S['USPEED']] = speed
        m.memory[S['SV_FRAMES']] = (m.memory[S['SV_FRAMES']] - 1) & 255   # the ROM counts down
        call('KEYFR')
    m.memory[S['UFR']] = fr
    bi = bufidx()
    t = call('STEPF') + call('CBUPD')
    dead = m.pc == S['DEAD']
    if not dead:
        t += call('CBIDLE')
    flip()
    fr_last[0] = max(1, min(7, -(-t // FRT)))
    return fr, bi, dead

def reset(planet=False):
    m.memory[S['DRAWBUF']] = SCR[0] >> 8
    for b in SCR:
        m.set_memory_block(b, bytes([S['BG']]) * SSIZE)
    call('MKSQ'); call('MKRECIP'); call('GINIT')   # F8d: GINIT (DASH's alert prints tokens)
    call('FLINIT'); call('DINIT'); call('CBINIT')
    m.memory[S['PLON']] = 1 if planet else 0
    m.memory[S['PLSAFE']] = 0
    m.memory[S['USH']] = 0
    m.memory[S['EQUIP']] = 0
    spawning(False)
    fr_last[0] = 4

def put_ship(i, p, nz, typ, role=1, speed=0):
    b = slot(i)
    for k, v in enumerate(p):
        for j in range(3):
            m.memory[b + 3 * k + j] = (v >> (8 * j)) & 255
    # nose = nz, roof = (0,1,0) orthogonalised, side = roof x nose
    n = nz
    r = [0, 1, 0]
    d = sum(x * y for x, y in zip(r, n))
    r = [x - d * y for x, y in zip(r, n)]
    l = math.sqrt(sum(x * x for x in r)) or 1
    r = [x / l for x in r]
    s = [r[1] * n[2] - r[2] * n[1], r[2] * n[0] - r[0] * n[2], r[0] * n[1] - r[1] * n[0]]
    for v, o in ((s, 'S_SIDE'), (r, 'S_ROOF'), (n, 'S_NOSE')):
        for k in range(3):
            wr16(b + O[o] + 2 * k, int(round(16384 * v[k])))
    m.memory[b + O['S_SPEED']], m.memory[b + O['S_TYPE']] = speed, typ
    m.memory[b + O['S_EXPL']] = 0
    p0 = S['CTYP'] + 3 * typ
    m.memory[b + O['S_ENRG']] = m.memory[p0]
    m.memory[b + O['S_ROLE']] = role
    m.memory[b + O['S_LCD']] = 0
    m.memory[S['CACHE0'] + i * S['CACHESZ'] + 4] = 0xFF

def on_target(bi, i):
    bx = S['BOXES'] + bi * NSLOT * 4 + 4 * i
    x0, x1, y0, y1 = (m.memory[bx + k] for k in range(4))
    return y0 != 0xFF and x0 <= CENX + HM and x1 >= CENX - HM and y0 <= CENY + HM and y1 >= CENY - HM

def ang(u, v):
    c = sum(x * y for x, y in zip(u, v)) / math.sqrt(sum(x * x for x in u) * sum(x * x for x in v))
    return math.acos(max(-1, min(1, c)))

# ---- calibration: which keys turn which way ------------------------------------------
reset()
put_ship(0, [0, 3000, 8000], [0, 0, 1], T_COBRA, role=0)
for _ in range(10):
    update(['P'], speed=0)
P_PLUS = pos(slot(0))[0] > 0                 # P turns the view's angles clockwise
reset()
put_ship(0, [0, 0, 8000], [0, 0, 1], T_COBRA, role=0)
for _ in range(10):
    update(['A'], speed=0)
A_UP = pos(slot(0))[1] > 0                   # A moves what is ahead up

SIDE = [1]
def pilot(p):
    """Keys for a pilot chasing the camera-space point p, as Elite is flown:
    roll the target onto the vertical (up or down, whichever is nearer, kept
    until it is clearly the other), then pitch toward it; no keys once it is
    within about 1.5 px."""
    x, y, z = p
    k = []
    if z > 0 and math.hypot(x, y) * 256 < 1.5 * z:
        return k
    if y * SIDE[0] < -abs(x):                # clearly nearer the other end
        SIDE[0] = -SIDE[0]
    dev = math.atan2(x * SIDE[0], y * SIDE[0])      # 0 = on our chosen end
    far = z <= 0 or math.hypot(x, y) * 256 > 6 * z
    if abs(dev) > 0.12 and far:
        k.append(('O' if P_PLUS else 'P') if dev > 0 else ('P' if P_PLUS else 'O'))
    if abs(dev) < 0.5 or not far:
        if z <= 0 or abs(y) * 256 > 1.5 * z:
            up = y > 0 if z > 0 else SIDE[0] > 0
            k.append(('Q' if A_UP else 'A') if up else ('A' if A_UP else 'Q'))
    return k

def chase(typ, speed, secs, seed):
    rnd = random.Random(seed)
    reset()
    m.memory[S['DSHLD']] = 255
    m.memory[S['DENRG']] = 255
    z = rnd.randrange(4096, 8192)
    x = rnd.randrange(-2048, 2048)
    y = rnd.randrange(-1024, 1024)
    h = rnd.uniform(0, 2 * math.pi)
    put_ship(0, [x, y, z], [math.sin(h), 0, math.cos(h)], typ, role=1,
             speed=rnd.randrange(16))
    frames = on = 0
    killed = None
    dead = False
    seen = []                                # (frame, position): the pilot's lag
    lost = 0
    while frames < secs * 50:
        b = slot(0)
        if get(0, 'S_TYPE') == 0xFF or get(0, 'S_EXPL') not in (0, 0xFF):
            killed = frames
            break
        seen.append((frames, pos(b)))
        while len(seen) > 1 and seen[1][0] <= frames - a.lag * 50:
            seen.pop(0)
        k = pilot(seen[0][1])
        k.append('M')
        fr, bi, dead = update(k, speed=speed)
        frames += fr
        if dead:
            break
        if on_target(bi, 0):
            on += fr
        lost = max(lost, 510 - m.memory[S['DENRG']] - m.memory[S['DSHLD']])
    return dict(on=on / max(frames, 1), kill=killed, dead=dead, frames=frames, lost=lost)

def passed(typ, speed, secs, seed):
    """The pirate has just flown past us: 300-700 behind, flying away.  Time
    until it is first in the crosshairs again, and whether it dies."""
    rnd = random.Random(seed)
    reset()
    m.memory[S['DSHLD']] = m.memory[S['DENRG']] = 255
    h = rnd.uniform(-0.6, 0.6)
    put_ship(0, [rnd.randrange(-200, 200), rnd.randrange(-200, 200), -rnd.randrange(300, 700)],
             [math.sin(h), 0, -math.cos(h)], typ, role=1, speed=m.memory[S['CTYP'] + 3 * typ + 1])
    m.memory[S['USPEED']] = speed
    frames = 0
    first = kill = None
    seen = []
    SIDE[0] = 1
    while frames < secs * 50:
        if get(0, 'S_TYPE') == 0xFF or get(0, 'S_EXPL') not in (0, 0xFF):
            kill = frames
            break
        seen.append((frames, pos(slot(0))))
        while len(seen) > 1 and seen[1][0] <= frames - a.lag * 50:
            seen.pop(0)
        fr, bi, dead = update(pilot(seen[0][1]) + ['M'], speed=speed)
        frames += fr
        if dead:
            break
        if first is None and on_target(bi, 0):
            first = frames
    return first, kill

CLOSEF = [0, 0]
def track(typ, speed, secs, seed):
    """We fly straight at SPEED and never turn or shoot (shields kept full);
    the pirate attacks.  Of the time it is within 3,000 units: the share in
    which its direction from us moves slower than our pitch rate (we could
    keep it on the crosshair), and in which it is within 10 degrees of our
    nose."""
    rnd = random.Random(seed)
    reset()
    z = rnd.randrange(4096, 8192)
    h = rnd.uniform(0, 2 * math.pi)
    put_ship(0, [rnd.randrange(-2048, 2048), rnd.randrange(-1024, 1024), z],
             [math.sin(h), 0, math.cos(h)], typ, role=1, speed=rnd.randrange(16))
    frames = near = slow = ahead = 0
    p0 = pos(slot(0))
    CLOSEF[1] += 0
    while frames < secs * 50 and get(0, 'S_TYPE') != 0xFF:
        m.memory[S['DSHLD']] = m.memory[S['DENRG']] = 255
        fr, bi, dead = update([], speed=speed)
        frames += fr
        p1 = pos(slot(0))
        d = math.sqrt(sum(c * c for c in p1))
        CLOSEF[1] += fr
        if d < 1200:
            CLOSEF[0] += fr
        if d < 3000:
            near += fr
            if ang(p0, p1) / fr * 50 <= PITCH:
                slow += fr
            if math.atan2(math.hypot(p1[0], p1[1]), p1[2]) < math.radians(10):
                ahead += fr
        p0 = p1
    return near, slow, ahead

def station_run(seed, fight=False):
    rnd = random.Random(seed)
    reset(planet=True)
    m.memory[S['DSHLD']] = 255
    m.memory[S['DENRG']] = 255
    m.memory[S['USEED']] = rnd.randrange(1, 256)
    m.memory[S['USEED'] + 1] = rnd.randrange(1, 256)
    wr16(S['KILLS'], 0)
    m.memory[S['PPOS'] + O['S_Z'] + 1] |= 0x80
    m.memory[S['STBLK'] + O['S_Z'] + 1] |= 0x80
    spawning(True)
    frames = 0
    spawned = set()
    nspawn = 0
    seen = [0xFF] * NSLOT
    minE = 510
    while frames < 120 * 50:
        if m.memory[S['PLSAFE']]:
            return dict(t=frames / 50, dead=False, spawns=nspawn, minE=minE, kills=rd16(S['KILLS']))
        st = rd16(S['STPTR'])
        p = pos(st)
        spd = S['SPMAX']
        if fight:                            # the nearest pirate within 3,000
            best = None
            for i in range(NSLOT):
                if get(i, 'S_TYPE') in (0xFF, T_COR) or get(i, 'S_EXPL') not in (0, 0xFF) \
                        or not m.memory[slot(i) + O['S_ROLE']]:
                    continue
                q = pos(slot(i))
                d = math.sqrt(sum(c * c for c in q))
                if d < 3000 and (best is None or d < best[0]):
                    best = (d, q)
            if best:
                p, spd = best[1], S['SPMAX'] // 2
        k = pilot(p) + (['M'] if fight else [])
        fr, bi, dead = update(k, speed=spd)
        kills0 = rd16(S['KILLS'])
        frames += fr
        for i in range(NSLOT):
            t = get(i, 'S_TYPE')
            if t != seen[i] and t not in (0xFF, T_COR):
                nspawn += m.memory[slot(i) + O['S_ROLE']] != 0
            seen[i] = t
        if dead:
            return dict(t=frames / 50, dead=True, spawns=nspawn, minE=0, kills=rd16(S['KILLS']))
        minE = min(minE, m.memory[S['DENRG']] + m.memory[S['DSHLD']])
    return dict(t=None, dead=False, spawns=nspawn, minE=minE, kills=rd16(S['KILLS']))

# ---- rates ---------------------------------------------------------------------------------
def our_rate(key, axis):
    reset()
    put_ship(0, [5000, 0, 16000], [0, 0, 1], T_COBRA, role=0)
    for _ in range(12):
        update([key], speed=0)         # ramp up
    f0 = 0
    p0 = pos(slot(0))
    fr = 0
    for _ in range(20):
        f, _, _ = update([key], speed=0)
        fr += f
    p1 = pos(slot(0))
    if axis == 'roll':
        a0, a1 = math.atan2(p0[1], p0[0]), math.atan2(p1[1], p1[0])
        d = (a1 - a0 + math.pi) % (2 * math.pi) - math.pi
        return abs(d) / fr * 50
    return ang(p0, p1) / fr * 50

print("== rates ==")
roll = our_rate('P', 'roll')
reset()
pitch = None
# pitch: a ship ahead moves vertically
reset()
put_ship(0, [0, 0, 16000], [0, 0, 1], T_COBRA, role=0)
for _ in range(12):
    update(['A'], speed=0)
p0 = pos(slot(0)); fr = 0
for _ in range(20):
    f, _, _ = update(['A'], speed=0); fr += f
p1 = pos(slot(0))
pitch = ang(p0, p1) / fr * 50
PITCH = pitch
print(f"ours: roll {roll:.3f} rad/s, pitch {pitch:.3f} rad/s, top speed {S['SPMAX']} "
      f"({S['SPMAX'] / 4 * 50:.0f} units/s)")
for typ in (T_COBRA, T_SW, T_VIP):
    reset()
    # broadside, far enough to keep attacking: it turns toward us
    put_ship(0, [0, 0, 3000], [1, 0, 0], typ, role=1)
    m.memory[slot(0) + O['S_Y']] = 0
    n0 = nose(slot(0)); fr = 0
    for _ in range(3):
        f, _, _ = update([], speed=0); fr += f
    n1 = nose(slot(0))
    rate = ang(n0, n1) / fr * 50
    spd = m.memory[S['CTYP'] + 3 * typ + 1]
    print(f"{TNAME[typ]}: turns {rate:.3f} rad/s ({rate / pitch:.1f}x our pitch), "
          f"attack speed {spd} ({spd / 4 * 50:.0f} units/s), energy {m.memory[S['CTYP'] + 3 * typ]}")

def still(seed):
    rnd = random.Random(seed)
    reset()
    put_ship(0, [rnd.randrange(-2048, 2048), rnd.randrange(-1024, 1024), rnd.randrange(4096, 8192)],
             [0, 0, 1], T_COBRA, role=0)
    m.memory[S['CTYP'] + 3 * T_COBRA + 1] = 0
    frames = on = 0
    first = None
    while frames < 20 * 50:
        fr, bi, _ = update(pilot(pos(slot(0))), speed=0)
        frames += fr
        if on_target(bi, 0):
            on += fr
            first = first or frames
    m.memory[S['CTYP'] + 3 * T_COBRA + 1] = 24
    return on / frames, first
rs = [still(s) for s in range(a.runs)]
print(f"pilot check (a still trader, 20 s): on target {100 * sum(r[0] for r in rs) / len(rs):.0f}%,"
      f" first on target after median {sorted(r[1] or 9999 for r in rs)[len(rs) // 2] / 50:.1f} s")
print(f"our nose turns 180 degrees by pitch alone in {math.pi / PITCH:.1f} s")
print("== after a pass (it is 300-700 behind us, flying away; 30 s) ==")
PS = []
for speed in (0, S['SPMAX'] // 2):
    for typ in (T_COBRA, T_SW, T_VIP):
        rs = [passed(typ, speed, 30, 31 * typ + s) for s in range(a.runs)]
        PS.extend(rs)
        f = sorted(r[0] / 50 for r in rs if r[0] is not None)
        k = sum(r[1] is not None for r in rs)
        print(f"speed {speed:2d} {TNAME[typ]:10s}: back in the crosshairs {len(f)}/{len(rs)} (median "
              f"{f[len(f) // 2] if f else 0:.1f} s), killed {k}/{len(rs)}")
print("== tracking (we fly straight, never turn; it attacks; within 3,000 units) ==")
TR = [0, 0, 0]
for speed in (0, S['SPMAX'] // 2):
    for typ in (T_COBRA, T_SW, T_VIP):
        rs = [track(typ, speed, a.secs / 2, 77 * typ + s) for s in range(a.runs)]
        n, sl, ah = (sum(r[i] for r in rs) for i in range(3))
        TR = [TR[0] + n, TR[1] + sl, TR[2] + ah]
        print(f"speed {speed:2d} {TNAME[typ]:10s}: slower than our pitch {100 * sl / max(n, 1):4.1f}% of the time,"
              f" within 10 deg of our nose {100 * ah / max(n, 1):4.1f}%")
ALL = []
print("== chase (one pirate, spawner's placement; pilot fires on target) ==")
for speed in (0, S['SPMAX'] // 2, S['SPMAX']):
    for typ in (T_COBRA, T_SW, T_VIP):
        rs = [chase(typ, speed, a.secs, 1000 * typ + s) for s in range(a.runs)]
        ALL.extend(rs)
        on = sum(r['on'] for r in rs) / len(rs)
        ks = [r['kill'] / 50 for r in rs if r['kill'] is not None]
        dd = sum(r['dead'] for r in rs)
        ks.sort()
        kt = f"{ks[len(ks) // 2]:.1f} / {ks[(3 * len(ks)) // 4]:.1f}" if ks else '-'
        lo = sorted(r['lost'] for r in rs)[len(rs) // 2]
        print(f"speed {speed:2d} {TNAME[typ]:10s}: on target {100 * on:4.1f}%, killed {len(ks)}/{len(rs)}"
              f" within {a.secs:.0f} s (median / 75% {kt} s), most lost (median) {lo} of 510, we died {dd}")

print("== arrival -> safe zone at full speed, spawner on, no fighting ==")
rs = [station_run(s) for s in range(2 * a.runs)]
ok = [r for r in rs if r['t'] is not None and not r['dead']]
dd = sum(r['dead'] for r in rs)
tt = sorted(r['t'] for r in ok)
sp = sum(r['spawns'] for r in rs) / sum((r['t'] or 120) for r in rs) * 60
me = sorted(r['minE'] for r in ok)
print(f"reached {len(ok)}/{len(rs)}, died {dd}; time median {tt[len(tt) // 2] if tt else '-'} s; "
      f"pirates spawned {sp:.1f}/min; lowest shields+energy (of 510) median "
      f"{me[len(me) // 2] if me else '-'}")

ks = sorted(r['kill'] / 50 for r in ALL if r['kill'] is not None)
pf = sorted(r[0] / 50 for r in PS if r[0] is not None)
print(f"SUMMARY pass: back {100 * len(pf) / len(PS):.0f}% median {pf[len(pf) // 2] if pf else 0:.1f}s killed {100 * sum(r[1] is not None for r in PS) / len(PS):.0f}%")
print(f"SUMMARY close: within 1,200 units {100 * CLOSEF[0] / max(CLOSEF[1], 1):.0f}% of the time (we fly straight)")
print(f"SUMMARY track {100 * TR[1] / TR[0]:.0f}%/{100 * TR[2] / TR[0]:.0f}% on {100 * sum(r['on'] for r in ALL) / len(ALL):.1f}% kills {100 * len(ks) / len(ALL):.0f}%"
      f" ttk {ks[len(ks) // 2]:.1f}s lost {sum(r['lost'] for r in ALL) / len(ALL):.0f}"
      f" | station {len(ok)}/{len(rs)} died {dd} minE {me[len(me) // 2] if me else '-'} spawns {sp:.1f}/min")
print("== arrival -> safe zone, fighting every pirate within 3,000 (half speed while fighting) ==")
rf = [station_run(s, fight=True) for s in range(2 * a.runs)]
okf = [r for r in rf if r['t'] is not None and not r['dead']]
ddf = sum(r['dead'] for r in rf)
ttf = sorted(r['t'] for r in okf)
mef = sorted(r['minE'] for r in okf)
kf = sum(r['kills'] for r in rf) / len(rf)
print(f"reached {len(okf)}/{len(rf)}, died {ddf}, timed out {len(rf) - len(okf) - ddf}; time median "
      f"{ttf[len(ttf) // 2] if ttf else '-'} s; kills per run {kf:.1f}; lowest shields+energy median "
      f"{mef[len(mef) // 2] if mef else '-'}")
print(f"SUMMARY2 fight: reached {len(okf)}/{len(rf)} died {ddf} t {ttf[len(ttf) // 2] if ttf else '-'} kills {kf:.1f} minE {mef[len(mef) // 2] if mef else '-'}")
