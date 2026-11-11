#!/usr/bin/env python3
"""P1 whole-update profiler: T-states of STEPF + CBUPD (+ DASH) per update,
instruction by instruction, with a shadow call stack.

Turning = P held (roll right; F8b: ramps to full roll in 24 frames), ships
placed near the view centre so that they stay in view.
Scenarios (planet and station at their start positions unless 'planet off'):
  start      start view, still (speed 0), station and planet ahead
  startfly   start view, flying straight (speed 20)
  dog        2-ship dogfight, straight (attackers at z 400-1500, M held)
  dogturn    2-ship dogfight, rolling and climbing
  att3turn   3 attackers, rolling and climbing
  far        3 traders at z 2000-5000, straight
Each: WARM unprofiled updates, then N profiled ones (4 frames each unless the
measured time says otherwise: UFR follows the frames the last update took, as
FLY does).  Reports T per update, frames (FLIP wait included) and updates/s,
T per update includes KEYFR (F8b: per-frame input, once per frame);
a breakdown by phase and the call site inside it, and the top routines.

Usage: prof.py [scenario ...] [-n N] [--top K] [--sites] [--p .p] [--sym .sym]
       prof.py --table          one line per scenario (for before/after)"""
import argparse, bisect, collections, math, random, re, sys
import _vendorpath  # noqa: F401
import z80

ap = argparse.ArgumentParser()
ap.add_argument('scen', nargs='*')
ap.add_argument('-n', type=int, default=4)
ap.add_argument('--warm', type=int, default=3)
ap.add_argument('--reps', type=int, default=8)
ap.add_argument('--top', type=int, default=25)
ap.add_argument('--sites', action='store_true')
ap.add_argument('--table', action='store_true')
ap.add_argument('--cats', action='store_true', help='breakdown by category, one column per scenario')
ap.add_argument('--phase', help='PHASE[,SITE]: exclusive labels inside it')
ap.add_argument('--ocache', action='store_true', help='F4e: orientation-cache hit rate (s.6 matrix unchanged since the slot\'s last full-tier DRAWSHIP)')
ap.add_argument('--radii', action='store_true', help='F4e: projected radius (256 r / z) of live ships per band')
ap.add_argument('--p', default='build/elite81.p')
ap.add_argument('--sym', default='build/elite81.sym')
a = ap.parse_args()
FREE = 22909                                    # T per frame left by WRX (F1)

S = {}
for line in open(a.sym):
    mm = re.match(r'(\S+): EQU 0x([0-9A-Fa-f]+)', line)
    if mm:
        S[mm.group(1)] = int(mm.group(2), 16)
labs = sorted((v, k) for k, v in S.items() if 0x4082 <= v < 0x8000 and not k.endswith(('_START', '_END')))
addrs = [v for v, k in labs]
def lab(pc):
    i = bisect.bisect_right(addrs, pc) - 1
    return labs[i][1] if i >= 0 else f'{pc:04X}'
def top(name): return name.split('.')[0]

m = z80.Z80Machine()
m.set_memory_block(0x4009, open(a.p, 'rb').read())
TRAP = 0x3FF0
m.memory[TRAP] = 0x76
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
m.set_output_callback(lambda p, v: None)
def rd16(ad): return m.memory[ad] | m.memory[ad + 1] << 8
def wr16(ad, v): m.memory[ad], m.memory[ad + 1] = v & 255, (v >> 8) & 255

CALLOPS = {0xCD, 0xC4, 0xCC, 0xD4, 0xDC, 0xE4, 0xEC, 0xF4, 0xFC}
PHASES = ['CBIDLE', 'TIDYW', 'KEYSCAN', 'KEYFR', 'TIDY', 'PLMOVE', 'PLDRAW', 'DASH', 'EXPDRAW', 'LASOFF', 'CBUPD',
          'DRAWSHIP', 'DRAWCACHE', 'CLRBOX', 'STARNEW']
prof = {'on': False, 'phase': collections.Counter(), 'site': collections.Counter(),
        'excl': collections.Counter(), 'incl': collections.Counter(),
        'calls': collections.Counter(), 'phex': collections.Counter()}

clock = {'now': 0, 'on': False}                 # absolute T; FRAMES follows it
def set_frames():
    if clock['on']:
        wr16(S['SV_FRAMES'], (0xFFFF - clock['now'] // FREE) | 0x8000)
def call(label, profile=False, stop=TRAP):
    m.iy, m.ix = 0x4000, 0x1234
    m.sp = S['STACKTOP'] - 2
    m.memory[m.sp], m.memory[m.sp + 1] = TRAP & 0xFF, TRAP >> 8
    m.pc = S[label]
    t = 0
    if not profile:
        m.set_breakpoint(stop)
        while m.pc != stop:
            m.ticks_to_stop = 2000 if clock['on'] else 200_000
            m.run()
            d = (2000 if clock['on'] else 200_000) - m.ticks_to_stop
            t += d
            clock['now'] += d
            set_frames()
        m.clear_breakpoint(stop)
        return t - (10 if stop == TRAP else 0)
    frames = [(m.sp + 2, label, TRAP + 3)]      # (sp at entry, name, return address)
    P, ST, EX, IN = prof['phase'], prof['site'], prof['excl'], prof['incl']
    while m.pc != stop:
        pc, sp = m.pc, m.sp
        if pc == S['DRAWSHIP'] and a.ocache:
            ocache_hook(m.hl)
        op = m.memory[pc]
        ft = m.frame_tick
        m.ticks_to_stop = 1
        m.run()
        d = (m.frame_tick - ft) % 100000
        t += d
        clock['now'] += d
        if clock['on'] and clock['now'] % FREE < d:
            set_frames()
        nsp = m.sp
        if nsp == sp - 2 and op in CALLOPS and rd16(nsp) == pc + 3:
            frames.append((nsp, lab(m.pc), pc + 3))
            prof['calls'][top(lab(m.pc))] += 1
            # the CALL itself is charged to the caller (below, before the push)
            fr = frames[:-1]
        else:
            while len(frames) > 1 and frames[-1][0] < nsp:
                frames.pop()
            fr = frames
        # phase: innermost phase routine on the stack; site: where in it
        ph, si = 'STEPF', None
        for i in range(len(fr) - 1, -1, -1):
            if top(fr[i][1]) in PHASES:
                ph = top(fr[i][1])
                si = lab(fr[i + 1][2] - 3) if i + 1 < len(fr) else lab(pc)
                break
        if si is None:                          # STEPF / CBUPD body: call site there
            si = lab(fr[1][2] - 3) if len(fr) > 1 else lab(pc)
            ph = top(fr[0][1])
        sub = 'lines' if any(top(f[1]) in ('LINE', 'LINE16', 'CLIP', 'XLINE') for f in fr[1:]) \
            or top(lab(pc)) in ('LINE', 'FBIT', 'FYSTEP', 'YMAJ', 'YLOOP', 'YSH', 'YL1', 'YX', 'YADD',
                                'JRY', 'YNB', 'FLUSH', 'APPLY', 'CPL1', 'OPM1', 'YS', 'FDX', 'CPL4',
                                'OPM3', 'FYS', 'FYH', 'FYN', 'CPL3', 'OPM2') else ''
        P[ph] += d
        ST[(ph, si, sub)] += d
        EX[lab(pc)] += d
        prof['phex'][(ph, si, lab(pc))] += d
        for nm in {top(f[1]) for f in fr} | {top(lab(pc))}:
            IN[nm] += d
    return t - (10 if stop == TRAP else 0)

OC = {'last': {}, 'hit': 0, 'n': 0}
def ocache_hook(b):
    """F4e: would this DRAWSHIP find the slot's s.6 matrix unchanged?"""
    if b + 36 > SL + NSLOT * SZ or b < SL:
        return
    k = (b - SL) // SZ
    s8 = lambda x: x - 256 if x & 128 else x
    mat = tuple(s8(((rd16(b + 9 + 2 * i) + 128) >> 8) & 255) for i in range(9))
    z = m.memory[b + 6] | m.memory[b + 7] << 8 | m.memory[b + 8] << 16
    bp = rd16(S['BLUETAB'] + 2 * m.memory[b + 29])
    full = 0 < z < 32768 and 256 * m.memory[bp + 3] / z >= 8
    if full:
        OC['n'] += 1
        OC['hit'] += OC['last'].get(k) == mat
    OC['last'][k] = mat if full else None

# ---- set-up (as test_combat.py) ----------------------------------------------
SL, SZ, NSLOT, C0, CSZ = S['SLOTS'], S['SHIPSZ'], S['NSLOT'], S['CACHE0'], S['CACHESZ']
SCR = (S['SCREEN'], S['SCREEN_B'])
O = {k: S[k] for k in ('S_SIDE', 'S_ROOF', 'S_NOSE', 'S_SPEED', 'S_TYPE', 'S_EXPL', 'S_ENRG',
                       'S_ROLE', 'S_LCD', 'S_SEED')}
call('MKSQ'); call('MKRECIP')
for k in ('MKSQ9', 'MKROW'):                    # P1 tables, when built
    if k in S:
        call(k)
def axes_from(nose, roof):
    side = [roof[1] * nose[2] - roof[2] * nose[1], roof[2] * nose[0] - roof[0] * nose[2],
            roof[0] * nose[1] - roof[1] * nose[0]]
    f = lambda v: [int(round(16384 * c)) for c in v]
    return {'s': f(side), 'r': f(roof), 'n': f(nose)}
def rand_axes(r):
    while True:
        n = [r.gauss(0, 1) for _ in range(3)]
        l = math.sqrt(sum(c * c for c in n)); n = [c / l for c in n]
        t = [r.gauss(0, 1) for _ in range(3)]
        d = sum(p * q for p, q in zip(t, n)); t = [p - d * q for p, q in zip(t, n)]
        l = math.sqrt(sum(c * c for c in t))
        if l > 0.1:
            return axes_from(n, [c / l for c in t])
def put_ship(i, pos, ax, typ, role, speed):
    b = SL + i * SZ
    for k, p in enumerate(pos):
        for j in range(3):
            m.memory[b + 3 * k + j] = (p >> (8 * j)) & 255
    for n, o in (('s', 'S_SIDE'), ('r', 'S_ROOF'), ('n', 'S_NOSE')):
        for k in range(3):
            wr16(b + O[o] + 2 * k, ax[n][k])
    m.memory[b + O['S_SPEED']], m.memory[b + O['S_TYPE']] = speed, typ
    m.memory[b + O['S_EXPL']] = 0
    m.memory[b + O['S_ENRG']] = 250
    m.memory[b + O['S_ROLE']] = role
    m.memory[b + O['S_LCD']] = 0
    m.memory[b + O['S_SEED']] = 0x5A
    m.memory[C0 + i * CSZ + 4] = 0xFF
pat = bytes([0x3A, S['UNACT'] & 255, S['UNACT'] >> 8, 0xFE, S['MAXSH']])
fl = bytes(m.memory[S['FLIGHT_START']:S['FLIGHT_END']])
SPAWNCP = S['FLIGHT_START'] + fl.index(pat) + 4
KEY = {'M': (0x7F, 4), 'P': (0xDF, 1), 'A': (0xFD, 1), 'SPACE': (0x7F, 1)}
def press(*names):
    keys.clear()
    for n in names:
        r, b = KEY[n]
        keys[r] = keys.get(r, 0) | b
def reset(planet):
    m.memory[S['DRAWBUF']] = SCR[0] >> 8
    for b in SCR:
        m.set_memory_block(b, bytes([S['BG']]) * (S['NLINES'] * 32))
    call('FLINIT'); call('DINIT'); call('CBINIT')
    m.memory[S['PLON']] = 1 if planet else 0
    m.memory[S['PLSAFE']] = 0
    m.memory[S['SPAWNCP'] if 'SPAWNCP' in S else SPAWNCP] = 0     # no spawning
    m.memory[S['USEED']], m.memory[S['USEED'] + 1] = 0xE1, 0xAC
T_COBRA, T_SW, T_VIP = S['T_COBRA'], S['T_SIDEW'], S['T_VIPER']
def ships(rnd, n, zlo, zhi, role, speed=10, spread=4):
    for k in range(n):
        z = rnd.randint(zlo, zhi)
        put_ship(k, [rnd.randint(-z // spread, z // spread), rnd.randint(-z // (2 * spread), z // (2 * spread)), z],
                 rand_axes(rnd), (T_COBRA, T_SW, T_VIP)[k % 3], role, speed)
SCEN = {
    'start':    dict(planet=True, n=0, keys=(), speed=0),
    'startfly': dict(planet=True, n=0, keys=(), speed=20),
    'dog':      dict(planet=False, n=2, keys=('M',), speed=10, z=(400, 1500), role=1),
    'dogturn':  dict(planet=False, n=2, keys=('M', 'P'), speed=10, z=(400, 1500), role=1, spread=12),
    'att3turn': dict(planet=False, n=3, keys=('M', 'P'), speed=10, z=(400, 1500), role=1, spread=12),
    'dogturnnf': dict(planet=False, n=2, keys=('P',), speed=10, z=(400, 1500), role=1, spread=12),
    'att3turnnf': dict(planet=False, n=3, keys=('P',), speed=10, z=(400, 1500), role=1, spread=12),
    'far':      dict(planet=False, n=3, keys=(), speed=10, z=(2000, 5000), role=0),
    'farturnnf': dict(planet=False, n=3, keys=('P',), speed=10, z=(2000, 5000), role=0),
    'midnf':    dict(planet=False, n=3, keys=(), speed=10, z=(600, 1500), role=0),   # F4e: traders at full tier, straight
}
ORDER = [k for k in SCEN if not k.endswith('nf')]

def run(name, reps=4):
    sc = SCEN[name]
    for k in prof:
        if k != 'on':
            prof[k].clear()
    tot, cnt, frs = 0, 0, []
    global drawn, radii
    drawn, radii = [], []
    for rep in range(reps):
        reset(sc['planet'])
        rnd = random.Random(10 + rep)
        if sc['n']:
            ships(rnd, sc['n'], *sc['z'], sc['role'], spread=sc.get('spread', 4))
        m.memory[S['USPEED']] = sc['speed']
        m.memory[S['UCNT']] = rnd.randrange(256)   # random phase: TIDY turns, re-projection stagger
        press(*sc['keys'])
        fr = 4
        clock['on'], clock['now'] = True, 0
        for u in range(a.warm + a.n):
            m.memory[S['UFR']] = fr
            p = u >= a.warm
            start = clock['now']
            set_frames()
            t = sum(call('KEYFR', p) for _ in range(fr)) if 'KEYFR' in S else 0   # F8b: every frame
            t += call('STEPF', p) + call('CBUPD', p)
            m.memory[S['DSHLD']] = m.memory[S['DENRG']] = 255
            kf = clock['now'] // FREE               # FLIP: shown from the next tick
            if 'FLIPW' in S:                        # P1: work in the wait
                t += call('FLIPW', p, stop=S['FLIP.w'])
            nxt = clock['now'] if clock['now'] // FREE > kf else (kf + 1) * FREE
            m.memory[S['DRAWBUF']] ^= (SCR[0] ^ SCR[1]) >> 8
            fr = nxt // FREE - start // FREE        # FLY: frames until the next start
            if p:
                tot += t; cnt += 1; frs.append((nxt - start) / FREE)
                bx = S['BOXES'] + (0 if m.memory[S['DRAWBUF']] == SCR[1] >> 8 else NSLOT * 4)
                drawn.append(sum(m.memory[bx + 4 * k + 2] != 0xFF for k in range(NSLOT)))
                for k in range(NSLOT):              # F4e: radius of each drawn ship
                    b = SL + k * SZ
                    if m.memory[bx + 4 * k + 2] != 0xFF and m.memory[b + O['S_TYPE']] != 0xFF:
                        z = (m.memory[b + 6] | m.memory[b + 7] << 8 | m.memory[b + 8] << 16)
                        bp = rd16(S['BLUETAB'] + 2 * m.memory[b + O['S_TYPE']])
                        radii.append(256 * m.memory[bp + 3] / z if 0 < z < 1 << 23 else 99)
            clock['now'] = nxt
            fr = min(fr, 7)
        clock['on'] = False
    t = tot / cnt
    f = sum(frs) / len(frs)
    return t, f, 50 / f, sum(drawn) / len(drawn)

DUSTS = ('STEPF.du', 'STEPF.dz', 'STEPF.dr', 'STEPF.dc', 'STEPF.dk', 'STEPF.new', 'STEPF.dp', 'STEPF.dn')
def cat(ph, si, sub):
    ad = S.get(si)
    if ad is not None and S['DASH_START'] <= ad < S['DASH_END']:
        return 'DASH'
    if ph in ('LASOFF', 'CBUPD', 'CBIDLE', 'EXPDRAW'):
        return 'combat (laser, crosshair)' if sub else 'combat (tactics etc.)'
    if ph in ('DRAWSHIP', 'DRAWCACHE'):
        if sub:
            return 'lines (ships)'
        if ph == 'DRAWCACHE':
            return 'ship other'
        if si.startswith(('DSV',)):
            return 'vertices'
        if si.startswith(('DSHIP', 'DSF', 'DSNF', 'DSFULL', 'DSEP', 'DSNE1', 'DSST', 'DSE1')):
            return 'faces, edges'
        return 'ship other'
    if ph == 'CLRBOX':
        return 'box clears'
    if ph in ('PLDRAW', 'PLMOVE'):
        return 'planet, sun, station'
    if ph in ('TIDY', 'TIDYW'):
        return 'TIDY'
    if ph == 'STARNEW' or si in DUSTS:
        return 'dust'
    return 'flight model, keys'
if a.cats:
    names = a.scen or ['dogturn', 'att3turn']
    cols, order = {}, collections.Counter()
    for n in names:
        t, f, u, dn = run(n, a.reps)
        s_ = sum(prof['site'].values())
        c = collections.Counter()
        for (ph, si, sub), v in prof['site'].items():
            c[cat(ph, si, sub)] += v * t / s_
        c['FLIP wait (idle)'] = max(0, f * FREE - t)
        c['= total'] = f * FREE
        cols[n] = c
        order.update(c)
    print(f"{'T per update':28}" + ''.join(f"{n:>11}" for n in names))
    for k, _ in order.most_common():
        if k != '= total':
            print(f"{k:28}" + ''.join(f"{cols[n][k]:11.0f}" for n in names))
    print(f"{'= frames x 22,909':28}" + ''.join(f"{cols[n]['= total']:11.0f}" for n in names))
    sys.exit()

RBANDS = ((0, 2), (2, 3), (3, 4), (4, 6), (6, 8), (8, 12), (12, 999))
if a.ocache:
    print(f"{'scenario':10} {'full-tier re-projections':>25} {'s.6 matrix unchanged':>21}")
    for n in a.scen or ORDER:
        OC.update(last={}, hit=0, n=0)
        run(n, a.reps)
        print(f"{n:10} {OC['n']:25} {OC['hit']:14} ({100 * OC['hit'] / max(OC['n'], 1):3.0f}%)")
    sys.exit()

if a.radii:
    print(f"{'scenario':10}" + ''.join(f"{f'{lo}-{hi}' if hi < 999 else f'>{lo}':>8}" for lo, hi in RBANDS) + '   (% of drawn ships per update, by px radius)')
    for n in a.scen or ORDER:
        run(n, a.reps)
        print(f"{n:10}" + ''.join(f"{100 * sum(lo <= r < hi for r in radii) / max(len(radii), 1):8.0f}" for lo, hi in RBANDS))
    sys.exit()

if a.table:
    print(f"{'scenario':10} {'T/update':>9} {'frames':>6} {'upd/s':>6} {'drawn':>5}   (T includes work done in FLIP's wait)")
    for n in a.scen or ORDER:
        t, f, u, d = run(n, a.reps)
        print(f"{n:10} {t:9.0f} {f:6.2f} {u:6.2f} {d:5.2f}")
    sys.exit()

for n in a.scen or ORDER:
    t, f, u, dn = run(n, 2)
    wait = f * FREE - t
    print(f"\n== {n}: {t:.0f} T per update, {f:.2f} frames ({50 / f:.2f} updates/s); FLIP wait ~{wait:.0f} T; {dn:.2f} slots drawn")
    s = sum(prof['phase'].values())
    for k, v in prof['phase'].most_common():
        print(f"  {k:10} {v * t / s:8.0f} {100 * v / s:5.1f}%")
    mods = collections.Counter()
    for (ph, si, sub), v in prof['site'].items():
        ad = S.get(si)
        if ad is not None and S['DASH_START'] <= ad < S['DASH_END']:
            mods['DASH (from CBUPD)'] += v
    for k, v in mods.items():
        print(f"  {k:18} {v * t / s:8.0f} {100 * v / s:5.1f}%")
    if a.sites:
        print("  -- by call site (phase, site, lines):")
        for (ph, si, sub), v in prof['site'].most_common(a.top):
            print(f"    {ph:9} {si:22} {sub:5} {v * t / s:8.0f} {100 * v / s:5.1f}%")
    if a.phase:
        want = a.phase.split(',')
        sel = collections.Counter()
        for (ph, si, l), v in prof['phex'].items():
            if ph == want[0] and (len(want) < 2 or si == want[1]):
                sel[l] += v
        tt = sum(sel.values())
        print(f"  -- inside {a.phase}: {tt * t / s:.0f} T")
        for k, v in sel.most_common(a.top):
            print(f"    {k:22} {v * t / s:8.0f} {100 * v / s:5.1f}%")
    print("  -- exclusive by label:")
    for k, v in prof['excl'].most_common(a.top):
        print(f"    {k:22} {v * t / s:8.0f} {100 * v / s:5.1f}%")
    print("  -- inclusive by routine:")
    nu = 2 * a.n
    for k, v in prof['incl'].most_common(a.top):
        c = prof['calls'][k] / nu
        print(f"    {k:22} {v * t / s:8.0f} {100 * v / s:5.1f}%  {c:6.1f} calls/update" + (f", {v * t / s / c:6.0f} T each" if c else ''))
