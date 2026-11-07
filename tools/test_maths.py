#!/usr/bin/env python3
"""F3 maths tests: run each routine in the Z80 emulator against Python.
Exhaustive where the input space is 16 bits, random (fixed seed) beyond that.
Prints a T-state table (min / mean / max per call, excluding CALL).
Usage: test_maths.py [--p build/elite81.p] [--sym build/elite81.sym] [-n 20000]"""
import argparse, math, random, re, sys
import _vendorpath  # noqa: F401  (prebuilt z80 if not installed)
import z80

ap = argparse.ArgumentParser()
ap.add_argument('--p', default='build/elite81.p')
ap.add_argument('--sym', default='build/elite81.sym')
ap.add_argument('-n', type=int, default=20000, help='random cases per 16/32-bit test')
a = ap.parse_args()

sym = {}
for line in open(a.sym):
    m = re.match(r'(\S+): EQU 0x([0-9A-Fa-f]+)', line)
    if m:
        sym[m.group(1)] = int(m.group(2), 16)

m = z80.Z80Machine()
m.set_memory_block(0x4009, open(a.p, 'rb').read())
TRAP = 0x3FF0
m.memory[TRAP] = 0x76
m.set_breakpoint(TRAP)

def call(label, **regs):
    for r, v in regs.items():
        setattr(m, r, v)
    m.iy, m.ix = 0x4000, 0x1234
    m.sp = sym['STACKTOP'] - 2
    m.memory[m.sp], m.memory[m.sp + 1] = TRAP & 0xFF, TRAP >> 8
    m.pc = sym[label]
    t = 0
    while m.pc != TRAP and t < 100_000:     # run() can return early
        m.ticks_to_stop = 100_000
        m.run()
        t += 100_000 - m.ticks_to_stop
    assert m.pc == TRAP and m.ix == 0x1234 and m.iy == 0x4000, label
    return t - 10                           # minus the RET to the trap

s8 = lambda x: x - 256 if x & 0x80 else x
s16 = lambda x: x - 65536 if x & 0x8000 else x
times, fails = {}, 0
def check(name, t, got, want, args):
    global fails
    times.setdefault(name, []).append(t)
    if got != want:
        fails += 1
        if fails < 20:
            print(f"FAIL {name}{args}: got {got} want {want}")

rnd = random.Random(81)
EDGE16 = [0, 1, -1, 127, -128, 128, -129, 255, 256, 32767, -32768, -32767, 16384, -16384]

call('MKSQ')
for n in range(-128, 129):
    v = m.memory[sym['SQLO'] + (n & 255)] | m.memory[sym['SQHI'] + (n & 255)] << 8
    if n < 128 or n == 128:
        check('MKSQ', 0, v, (n * n) // 4 if n != 128 else 4096, (n,))

for b in range(-128, 128):                                  # exhaustive
    for c in range(-128, 128):
        t = call('MULS', b=b & 255, c=c & 255)
        check('MULS', t, (s16(m.hl), m.b), (b * c, b & 255), (b, c))

cases = [(x, y) for x in EDGE16 for y in (0, 1, -1, 127, -128)]
cases += [(rnd.randint(-32768, 32767), rnd.randint(-128, 127)) for _ in range(a.n)]
for x, y in cases:
    t = call('MUL168', de=x & 0xFFFF, b=y & 255)
    r = m.a << 16 | m.hl
    check('MUL168', t, (r - (1 << 24) if r & 0x800000 else r, m.b), (x * y, y & 255), (x, y))

cases = [(x, y) for x in EDGE16 for y in EDGE16]
cases += [(rnd.randint(-32768, 32767), rnd.randint(-32768, 32767)) for _ in range(a.n)]
for x, y in cases:
    t = call('MUL1616', de=x & 0xFFFF, bc=y & 0xFFFF)
    r = m.de << 16 | m.hl
    check('MUL1616', t, r - (1 << 32) if r >> 31 else r, x * y, (x, y))

cases = [(x, c) for x in (0, 1, 255, 256, 65535, 32768) for c in (1, 2, 127, 128, 255)]
cases += [(rnd.randint(0, 65535), rnd.randint(1, 255)) for _ in range(a.n)]
for x, c in cases:
    t = call('DIV16', hl=x, c=c)
    check('DIV16', t, (m.hl, m.a), divmod(x, c), (x, c))

for c in range(1, 256):                                     # exhaustive A=c-1, all L; random A
    for hi in {0, c - 1, rnd.randrange(c)}:
        for lo in range(0, 256, 1 if hi == c - 1 else 17):
            t = call('DIV8', a=hi, l=lo, c=c)
            check('DIV8', t, (m.l, m.a), divmod(hi * 256 + lo, c), (hi, lo, c))

cases = [(x, c) for x in EDGE16 for c in (1, 2, 3, 127, 128, 255)]
cases += [(rnd.randint(-32768, 32767), rnd.randint(1, 255)) for _ in range(a.n)]
for x, c in cases:
    t = call('DIVS', hl=x & 0xFFFF, c=c)
    q = abs(x) // c * (1 if x >= 0 else -1)
    check('DIVS', t, s16(m.hl), q, (x, c))

for x in range(65536):                                      # exhaustive
    t = call('SQRT', hl=x)
    check('SQRT', t, m.a, math.isqrt(x), (x,))

for i in range(256):
    t = call('SIN', a=i)
    check('SIN', t, s8(m.a), round(127 * math.sin(2 * math.pi * i / 256)), (i,))
    t = call('COS', a=i)
    check('COS', t, s8(m.a), round(127 * math.cos(2 * math.pi * i / 256)), (i,))

print(f"{'routine':8} {'cases':>7} {'min T':>6} {'mean T':>7} {'max T':>6}")
for k, v in times.items():
    if k != 'MKSQ':
        print(f"{k:8} {len(v):7} {min(v):6} {sum(v)/len(v):7.0f} {max(v):6}")
print(f"MKSQ    {call('MKSQ'):>15} T once at start")
print("ALL PASS" if not fails else f"{fails} FAILURES")
sys.exit(1 if fails else 0)
