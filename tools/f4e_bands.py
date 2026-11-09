#!/usr/bin/env python3
"""F4e: DRAWSHIP cost by projected radius band, per ship type.

Projected radius rho = 256 r / z px (r = blueprint radius).  Random poses in
each band (x, y within the view, random orientation); each pose is drawn
twice in a row: 'cold' = face cache cleared before the call (every face
tested), 'warm' = the same pose again (face cache hits, tier settled).  The
tier byte (S_TIER, if built) is primed by a call at the same pose first.
Usage: f4e_bands.py [--p build/elite81.p] [--sym build/elite81.sym] [-n 40]"""
import argparse, math, random, re
import _vendorpath  # noqa: F401
import z80

ap = argparse.ArgumentParser()
ap.add_argument('--p', default='build/elite81.p')
ap.add_argument('--sym', default='build/elite81.sym')
ap.add_argument('-n', type=int, default=40)
a = ap.parse_args()
S = {}
for line in open(a.sym):
    mm = re.match(r'(\S+): EQU 0x([0-9A-Fa-f]+)', line)
    if mm:
        S[mm.group(1)] = int(mm.group(2), 16)
m = z80.Z80Machine()
m.set_memory_block(0x4009, open(a.p, 'rb').read())
TRAP = 0x3FF0
m.memory[TRAP] = 0x76
m.set_breakpoint(TRAP)
def call(label, **regs):
    for r, v in regs.items():
        setattr(m, r, v)
    m.iy, m.ix = 0x4000, 0x1234
    m.sp = S['STACKTOP'] - 2
    m.memory[m.sp], m.memory[m.sp + 1] = TRAP & 0xFF, TRAP >> 8
    m.pc = S[label]
    t = 0
    while m.pc != TRAP:
        m.ticks_to_stop = 100_000
        m.run()
        t += 100_000 - m.ticks_to_stop
    return t - 10
call('MKSQ'); call('MKRECIP')
for k in ('MKSQ9', 'MKROW'):
    if k in S:
        call(k)
rd16 = lambda ad: m.memory[ad] | m.memory[ad + 1] << 8
rnd = random.Random(7)
def rand_axes():
    q = [rnd.gauss(0, 1) for _ in range(4)]
    n = math.sqrt(sum(x * x for x in q)); w, x, y, z = (c / n for c in q)
    R = [[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
         [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
         [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]]
    return [tuple(round(R[rr][c] * 16384) for rr in range(3)) for c in range(3)]
def ship_bytes(pos, axes, typ, tier=0):
    b = bytearray(36)
    for i, p in enumerate(pos):
        b[3 * i:3 * i + 3] = (p & 0xFFFFFF).to_bytes(3, 'little')
    for i, w in enumerate(w for ax in axes for w in ax):
        b[9 + 2 * i:11 + 2 * i] = (w & 0xFFFF).to_bytes(2, 'little')
    b[29] = typ
    b[35] = tier
    return b
SCR = S['SCREEN']
m.memory[S['DRAWBUF']] = SCR >> 8
FC, FSZ = S['FCACHE0'], S['FCSZ']
TIER = S.get('S_TIER')
def draw(blk):
    m.set_memory_block(SCR, bytes([S['BG']]) * (S['NLINES'] * 32))
    m.set_memory_block(S['SHIP'], bytes(blk))
    t = call('DRAWSHIP', hl=S['SHIP'], de=S['BOXA'])
    return t, m.memory[S['SHIP'] + TIER] if TIER else 0
BANDS = ((2, 3), (3, 4), (4, 6), (6, 8), (8, 12), (12, 20))
TYPES = (('Cobra', S['T_COBRA']), ('Sidewinder', S['T_SIDEW']), ('Viper', S['T_VIPER']))
print(f"{'type':11}{'band px':>9}{'z range':>13}{'cold T':>9}{'warm T':>9}  tiers")
for name, typ in TYPES:
    r = m.memory[rd16(S['BLUETAB'] + 2 * typ) + 3]
    vd = m.memory[rd16(S['BLUETAB'] + 2 * typ) + 4]
    for lo, hi in BANDS:
        cold, warm, tiers = [], [], {}
        for i in range(a.n):
            rho = math.exp(rnd.uniform(math.log(lo), math.log(hi)))
            z = int(256 * r / rho)
            if z >= vd * 256:
                z = vd * 256 - 1
            pos = (int(rnd.uniform(-0.3, 0.3) * z), int(rnd.uniform(-0.15, 0.15) * z), z)
            ax = rand_axes()
            _, tier = draw(ship_bytes(pos, ax, typ))           # settle the tier
            m.set_memory_block(FC, bytes(FSZ))                 # face cache cleared
            t1, tier = draw(ship_bytes(pos, ax, typ, tier))
            t2, tier = draw(ship_bytes(pos, ax, typ, tier))
            cold.append(t1); warm.append(t2); tiers[tier] = tiers.get(tier, 0) + 1
        zr = f"{int(256 * r / hi)}-{min(int(256 * r / lo), vd * 256)}"
        print(f"{name:11}{f'{lo}-{hi}':>9}{zr:>13}{sum(cold) // len(cold):9}{sum(warm) // len(warm):9}  {dict(sorted(tiers.items()))}")
