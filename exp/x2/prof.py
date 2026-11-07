#!/usr/bin/env python3
"""X2 profiler: T-states of one DRAWSHIP call by routine / local label.
Usage: prof.py VARIANT [pose indices...]  (poses as x2.py)"""
import sys, bisect, collections
name = sys.argv[1]; idx = [int(x) for x in sys.argv[2:]] or [0]
sys.argv = ['x2.py', '-n', '200', '--only', 'A']
exec(open(__file__.replace('prof.py', 'x2.py')).read().split('# ---- run')[0])
m, sym, order = load(name)
call(m, sym, 'MKSQ'); call(m, sym, 'MKRECIP')
for i in range(1, 256 * sym['LOGN']):
    v = round(256 * math.log2(i)); m.memory[sym['LOGLO'] + i], m.memory[sym['LOGHI'] + i] = v & 255, v >> 8
for f in range(256):
    m.memory[sym['ALOG'] + f] = int(256 * 2 ** (f / 256)) - 256
labs = sorted((v, k) for k, v in sym.items() if 0x4082 <= v < 0x8000)
addrs = [v for v, k in labs]
def lab(pc):
    i = bisect.bisect_right(addrs, pc) - 1
    return labs[i][1]
tot = collections.Counter()
NVTOT = 0
for k in idx:
    pos, axes = POSES[k]
    m.set_memory_block(sym['SHIP'], bytes(ship_bytes(pos, axes)))
    m.hl, m.de = sym['SHIP'], sym['BOXA']
    m.iy, m.ix = 0x4000, 0x1234
    m.sp = sym['STACKTOP'] - 2
    m.memory[m.sp], m.memory[m.sp + 1] = TRAP & 0xFF, TRAP >> 8
    m.pc = sym['DRAWSHIP']
    inside = False
    while m.pc != TRAP:
        pc = m.pc
        if pc == sym['DSVS']: inside = True
        if pc == sym['DSVE']: inside = False
        if pc == sym['BOXPT'] and inside: NVTOT += 1
        ft = m.frame_tick
        m.ticks_to_stop = 1
        m.run()
        d = (m.frame_tick - ft) % 100000
        assert 4 <= d <= 23, d
        if inside or '--all' in sys.argv[0:0]:
            tot[lab(pc)] += d
    print(f"pose {k} {pos}")
s = sum(tot.values())
print(f"vertex stage {s // len(idx)} T per call")
for k, v in tot.most_common(40):
    print(f"  {k:16} {v // len(idx):7}  {100 * v / s:5.1f}%")
def cat(k):
    if k.startswith(('XVERT', 'XYZ', 'XAX', 'BCOL', 'BPATCH', 'DSV2', 'BZ', 'BSH')) or k in ('DSV.m', 'DSV.mn', 'DSV.g1', 'DSVS'):
        return 'rotation'
    if k.startswith(('PROJ', 'PMUL', 'MUL', 'SHR', 'LOG', 'MTAB')):
        return 'projection'
    if k.startswith('BOXPT'):
        return 'box, outcode'
    return 'loop, patching, stores'
cs = collections.Counter()
for k, v in tot.items():
    cs[cat(k)] += v
nv = NVTOT
print("per vertex by category (%d vertices):" % nv)
for k, v in cs.most_common():
    print(f"  {k:24} {v / nv:6.0f} T")
