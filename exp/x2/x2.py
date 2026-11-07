#!/usr/bin/env python3
"""X2 harness: run each vertex-pipeline variant over the same poses.

Per variant: DRAWSHIP T-states (whole call and the vertex stage, DSVS..DSVE,
which includes any per-ship table work) and its phases, SHIP module bytes,
vertex error against the exact projection of the 2.14 pose and of the s.6
matrix (on-screen vertices; off-screen ones within 2,000 px, which feed CLIP),
back-face decisions against exact geometry.  B and C must be bit-identical to
A (pixels, box, every projected vertex).
Usage: exp/x2/x2.py [-n 600] [--only A,B] (after exp/x2/build.sh for each)"""
import argparse, json, math, os, random, re, sys
import z80

HERE = os.path.dirname(os.path.abspath(__file__))
ap = argparse.ArgumentParser()
ap.add_argument('-n', type=int, default=600, help='random poses')
ap.add_argument('--only')
ap.add_argument('--json', default=os.path.join(HERE, 'build', 'results.json'))
a = ap.parse_args()

VARIANTS = [('A', 'baseline (F4c)'), ('B', 'shared products'), ('C', 'symmetric pairs'),
            ('D', 'log projection'), ('D9', 'log, 9-bit tables'), ('D10', 'D9, M 1 bit finer'), ('BE', 'B + E pre-shift'),
            ('BD', 'B + D'), ('CD', 'C + D'), ('CD9', 'C + D9'), ('CD10', 'C + D10'), ('BED', 'B + E + D'),
            ('BED9', 'B + E + D9')]
if a.only:
    VARIANTS = [v for v in VARIANTS if v[0] in a.only.split(',')]

s8 = lambda x: x - 256 if x & 0x80 else x
s16 = lambda x: (x & 0xFFFF) - 65536 if x & 0x8000 else x & 0xFFFF
TRAP = 0x3FF0

def load(name):
    sym = {}
    for line in open(os.path.join(HERE, 'build', name + '.sym')):
        mm = re.match(r'(\S+): EQU 0x([0-9A-Fa-f]+)', line)
        if mm:
            sym[mm.group(1)] = int(mm.group(2), 16)
    m = z80.Z80Machine()
    m.set_memory_block(0x4082, open(os.path.join(HERE, 'build', name + '.bin'), 'rb').read())
    m.memory[TRAP] = 0x76
    order = json.load(open(os.path.join(HERE, 'build', name + '.map.json')))['order']
    return m, sym, order

def call(m, sym, label, marks=(), **regs):
    """Run label; returns total T and {mark label: T at first arrival}."""
    for r, v in regs.items():
        setattr(m, r, v)
    m.iy, m.ix = 0x4000, 0x1234
    m.sp = sym['STACKTOP'] - 2
    m.memory[m.sp], m.memory[m.sp + 1] = TRAP & 0xFF, TRAP >> 8
    m.pc = sym[label]
    bps = {sym[k]: k for k in marks}
    for ad in list(bps) + [TRAP]:
        m.set_breakpoint(ad)
    t, seen = 0, {}
    while t < 20_000_000:
        m.ticks_to_stop = 100_000
        m.run()
        t += 100_000 - m.ticks_to_stop
        if m.pc == TRAP:
            break
        if m.pc in bps:
            seen.setdefault(bps[m.pc], t)
            m.clear_breakpoint(m.pc)
    for ad in bps:
        m.clear_breakpoint(ad)
    m.clear_breakpoint(TRAP)
    assert m.pc == TRAP and m.ix == 0x1234 and m.iy == 0x4000, label
    return t - 10, seen

def rd16(m, ad): return m.memory[ad] | m.memory[ad + 1] << 8

# ---- poses (as tools/test_ship.py) -------------------------------------------
rnd = random.Random(2)
SIN = [round(127 * math.sin(i * 2 * math.pi / 256)) for i in range(256)]
def axes_from(yaw, pitch):
    sa, ca, sb, cb = SIN[yaw], SIN[(yaw + 64) & 255], SIN[pitch], SIN[(pitch + 64) & 255]
    return [(ca * 128, sb * sa, -cb * sa), (0, cb * 128, sb * 128), (sa * 128, -sb * ca, cb * ca)]
def rand_axes():
    q = [rnd.gauss(0, 1) for _ in range(4)]
    n = math.sqrt(sum(x * x for x in q)); w, x, y, z = (c / n for c in q)
    R = [[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
         [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
         [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]]
    return [tuple(round(R[rr][c] * 16384) for rr in range(3)) for c in range(3)]
POSES = [((0, 0, 146 + 8 * i), axes_from((i * 37) & 255, (i * 11) & 255)) for i in range(64)]
for i in range(a.n):
    z = int(math.exp(rnd.uniform(math.log(146), math.log(8000))))
    POSES.append(((int(rnd.uniform(-0.45, 0.45) * z), int(rnd.uniform(-0.2, 0.2) * z), z),
                  rand_axes()))

def ship_bytes(pos, axes):
    b = bytearray(36)
    for i, p in enumerate(pos):
        b[3 * i:3 * i + 3] = (p & 0xFFFFFF).to_bytes(3, 'little')
    for i, w in enumerate(w for ax in axes for w in ax):
        b[9 + 2 * i:11 + 2 * i] = (w & 0xFFFF).to_bytes(2, 'little')
    return b

# ---- exact geometry ------------------------------------------------------------
import sys as _s
_s.dont_write_bytecode = True
_s.path.insert(0, os.path.join(HERE, '..', '..', 'Resources', 'TestRenderer'))
import gen
V0, E0 = gen.VS, gen.E
DETV = set(range(12, 28))
HULL = [e for e in E0 if not {e[0], e[1]} & DETV]
EDGES = HULL + [e for e in E0 if {e[0], e[1]} & DETV]
VH, CENX, CENY = 128, 128, 64

def exact(pos, axes, i, m6=None):
    if m6:                                       # s.6 matrix, as the Z80 rotates
        P = [pos[r] + sum(m6[r][c] * V0[i][c] for c in range(3)) / 64 for r in range(3)]
    else:
        P = [pos[r] + sum(axes[c][r] / 16384 * V0[i][c] for c in range(3)) for r in range(3)]
    return CENX + 256 * P[0] / P[2], CENY - 256 * P[1] / P[2]

def lb_clip(x0, y0, x1, y1):
    """Exact Liang-Barsky to the pixel area x -0.5..255.5, y -0.5..VH-0.5."""
    t0, t1, dx, dy = 0.0, 1.0, x1 - x0, y1 - y0
    for p, q in ((-dx, x0 + .5), (dx, 255.5 - x0), (-dy, y0 + .5), (dy, VH - .5 - y0)):
        if p == 0:
            if q < 0: return None
        else:
            t = q / p
            if p < 0: t0 = max(t0, t)
            else: t1 = min(t1, t)
    if t0 > t1: return None
    return (x0 + t0 * dx, y0 + t0 * dy, x0 + t1 * dx, y0 + t1 * dy)

def outc(x, y):
    return (x < 0) | (x > 255) << 1 | (y < 0) << 2 | (y >= VH) << 3
def clip(x0, y0, x1, y1):
    """gfx CLIP (as test_ship.py's model)."""
    cur, org = [x0, y0, x1, y1], [x0, y0, x1, y1]
    while True:
        c0, c1 = outc(cur[0], cur[1]), outc(cur[2], cur[3])
        if not c0 | c1: return cur
        if c0 & c1: return None
        if not c0:
            cur = cur[2:] + cur[:2]; continue
        e = c0 & -c0
        b = {1: 0, 2: 255, 4: 0, 8: VH - 1}[e]
        sw = e < 4
        if sw:
            cur = [cur[1], cur[0], cur[3], cur[2]]; o = [org[1], org[0], org[3], org[2]]
        else:
            o = org
        d, n, dx = abs(o[3] - o[1]), abs(b - o[1]), o[2] - o[0]
        q = (abs(dx) * n + (d >> 1)) // d
        cur[0], cur[1] = o[0] + (-q if dx < 0 else q), b
        if sw:
            cur = [cur[1], cur[0], cur[3], cur[2]]

def drawn_path(pos):
    px, py, pz = pos
    if pz <= 0: return False
    if abs(px) - (pz >> 1) - 64 > 0 or abs(py) - (pz >> 2) - 64 > 0: return False
    if pz >> 8 >= 28 or pz < 114: return False
    return True

# ---- run ------------------------------------------------------------------------
def pct(xs, p):
    xs = sorted(xs)
    return xs[min(len(xs) - 1, int(p * len(xs)))] if xs else 0

results, ref = {}, {}
PH = ('DSHIP', 'DSF', 'DSE1', 'DSVS', 'DSVE')
PHN = ('tests, pre-norm', 'matrix + W', 'faces', 'edge pass', 'vertices', 'lines')
cull = [0, 0]
NPAIR = 12   # Cobra mirror pairs (C order)
TABLES = {'A': 0, 'B': 512, 'C': 0, 'D': 768, 'D9': 1280, 'D10': 1280, 'BE': 512, 'BD': 1280,
          'CD': 768, 'CD9': 1280, 'CD10': 1280, 'BED': 1280, 'BED9': 1792}
for name, desc in VARIANTS:
    m, sym, order = load(name)
    new = {o: n for n, o in enumerate(order)}
    call(m, sym, 'MKSQ')
    call(m, sym, 'MKRECIP')
    for i in range(1, 256 * sym['LOGN']):
        v = round(256 * math.log2(i))
        m.memory[sym['LOGLO'] + i], m.memory[sym['LOGHI'] + i] = v & 255, v >> 8
    for f in range(256):
        m.memory[sym['ALOG'] + f] = int(256 * 2 ** (f / 256)) - 256
    S, SS = sym['SCREEN'], 144 * 32
    m.memory[sym['DRAWBUF']] = S >> 8
    rows, verr, verr6, cerr, crel, mism = [], [], [], [], [], 0
    for k, (pos, axes) in enumerate(POSES):
        m.set_memory_block(S, bytes([sym['BG']]) * SS)
        m.set_memory_block(sym['SHIP'], bytes(ship_bytes(pos, axes)))
        t, seen = call(m, sym, 'DRAWSHIP', marks=PH, hl=sym['SHIP'], de=sym['BOXA'])
        scr = bytes(m.memory[S:S + SS])
        box = tuple(m.memory[sym['BOXA'] + i] for i in range(4))
        if not ('DSVS' in seen and drawn_path(pos)):
            out = {'t': t, 'drawn': False, 'scr': scr, 'box': box}
        else:
            vis = [m.memory[sym['VIS'] + f] for f in range(13)]
            E = EDGES if pos[2] < 24 * 16 else EDGES[:len(HULL)]
            E = [e for e in E if vis[e[2]] or vis[e[3]]]
            need = sorted({v for e in E for v in e[:2]})
            pv = {}
            for i in need:
                p = sym['PV'] + 4 * new[i]
                pv[i] = (s16(rd16(m, p)), s16(rd16(m, p + 2)))
            ph = [seen['DSHIP']] + [seen[PH[j + 1]] - seen[PH[j]] for j in range(4)] + [t - seen['DSVE']]
            pairs = [(order[2 * j], order[2 * j + 1]) for j in range(NPAIR)]
            both = sum(1 for p, q in pairs if p in need and q in need)
            one = sum(1 for p, q in pairs if (p in need) != (q in need))
            if name == 'A':
                Wt = [sum(axes[c][rr] / 16384 * pos[rr] for rr in range(3)) for c in range(3)]
                for f, (n, d, _) in enumerate(gen.FACES):
                    sv = sum(n[i] * Wt[i] for i in range(3)) + d
                    cull[1] += 1
                    if (sv < 0) != bool(vis[f]) and abs(sv) > 0.03 * 60 * math.dist((0, 0, 0), pos):
                        cull[0] += 1
            out = {'t': t, 'tv': seen['DSVE'] - seen['DSVS'], 'drawn': True, 'nv': len(need),
                   'ph': ph, 'both': both, 'one': one,
                   'scr': scr, 'box': box, 'pv': pv, 'z': pos[2]}
            m6 = [[s8(((axes[c][r] + 128) >> 8) & 255) for c in range(3)] for r in range(3)]
            for i in need:
                sx, sy = pv[i]
                ex, ey = exact(pos, axes, i)
                if 0 <= sx <= 255 and 0 <= sy < VH and 0 <= ex <= 255 and 0 <= ey < VH:
                    verr.append(max(abs(ex - sx), abs(ey - sy)))
                    e6 = exact(pos, axes, i, m6)
                    verr6.append(max(abs(e6[0] - sx), abs(e6[1] - sy)))
            for i in need:                                 # off-screen vertices (for CLIP)
                sx, sy = pv[i]
                ex, ey = exact(pos, axes, i)
                if not (0 <= ex <= 255 and 0 <= ey < VH) and max(abs(ex - CENX), abs(ey - CENY)) < 2000:
                    e = max(abs(ex - sx), abs(ey - sy))
                    cerr.append(e)
                    crel.append(e / max(abs(ex - CENX), abs(ey - CENY)))
        if name == 'A':
            ref[k] = out
        elif name in ('B', 'C'):
            r0 = ref[k]
            if out['scr'] != r0['scr'] or out['box'] != r0['box'] or out.get('pv') != r0.get('pv'):
                mism += 1
                if mism <= 5:
                    print(f"  {name} differs from A at pose {k} {pos}")
        rows.append(out)
    dr = [r for r in rows if r['drawn']]
    bands = {}
    for lo, hi in ((114, 384), (384, 1000), (1000, 3000), (3000, 7168)):
        b = [r for r in dr if lo <= r['z'] < hi]
        bands[f"{lo}-{hi}"] = {
            'n': len(b), 'ship_mean': sum(r['t'] for r in b) // len(b), 'ship_max': max(r['t'] for r in b),
            'vstage_mean': sum(r['tv'] for r in b) // len(b),
            'nv_mean': sum(r['nv'] for r in b) / len(b),
            'phases': [sum(r['ph'][j] for r in b) // len(b) for j in range(6)],
            'pairs_both': sum(r['both'] for r in b) / len(b), 'pairs_one': sum(r['one'] for r in b) / len(b),
            'per_vertex': sum(r['tv'] for r in b) / sum(r['nv'] for r in b)}
    demo = [r for r in rows[:64] if r['drawn']]
    res = {'desc': desc, 'ship_bytes': sym['SHIP_END'] - sym['SHIP_START'], 'table_bytes': TABLES.get(name, 0),
           'blue_bytes': sym['BLUE_END'] - sym['BLUE_START'], 'bands': bands,
           'demo_mean': sum(r['t'] for r in demo) // len(demo), 'demo_max': max(r['t'] for r in demo),
           'demo_vstage': sum(r['tv'] for r in demo) // len(demo),
           'per_vertex_all': sum(r['tv'] for r in dr) / sum(r['nv'] for r in dr),
           'verr_max': max(verr), 'verr_p99': pct(verr, 0.99), 'verr_mean': sum(verr) / len(verr),
           'verr6_max': max(verr6), 'verr6_p99': pct(verr6, 0.99),
           'off_max': max(cerr), 'off_p99': pct(cerr, 0.99), 'off_rel_max': max(crel), 'n_off': len(cerr),
           'n_vert': len(verr), 'n_drawn': len(dr), 'mismatch_vs_A': mism if name in ('B', 'C') else None}
    results[name] = res
    print(f"{name:4} {desc:24} SHIP {res['ship_bytes']:5} B  demo {res['demo_mean']:6} T "
          f"(vertex stage {res['demo_vstage']:6})  per vertex {res['per_vertex_all']:6.0f} T  "
          f"err max {res['verr_max']:.2f} p99 {res['verr_p99']:.2f} (s.6: {res['verr6_max']:.2f})  "
          f"off-screen max {res['off_max']:.2f} p99 {res['off_p99']:.2f} rel {100 * res['off_rel_max']:.2f}%"
          + (f"  mismatches vs A: {mism}" if name in ('B', 'C') else ''))
    for bk, bv in bands.items():
        print(f"       z {bk:10} n {bv['n']:3}  ship {bv['ship_mean']:6} mean {bv['ship_max']:6} max  "
              f"vertex stage {bv['vstage_mean']:6} ({bv['nv_mean']:4.1f} vertices, {bv['per_vertex']:5.0f} T each)")
        if name == 'A':
            print("         phases: " + ", ".join(f"{n} {v}" for n, v in zip(PHN, bv['phases']))
                  + f"; pairs both/one needed {bv['pairs_both']:.1f}/{bv['pairs_one']:.1f}")
    if name == 'A':
        res['cull_wrong'], res['cull_n'] = cull
        print(f"       back faces: {cull[0]} of {cull[1]} decisions wrong beyond 3% edge-on (same code in every variant)")
    sys.stdout.flush()
json.dump(results, open(a.json, 'w'), indent=1)
