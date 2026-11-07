"""X2: LOGC (log projection, D/D9/D10 builds) against its Python model
(logmodel.py) for on-screen offsets, and the error of the exact off-screen path.
Usage: test_logc.py D10"""
import sys, math, random
name = sys.argv[1]
sys.argv = ['x2.py', '-n', '0', '--only', 'A']
exec(open('x2.py').read().split('# ---- poses')[0])
exec(open('logmodel.py').read().split("rnd = random")[0])
m, sym, order = load(name)
call(m, sym, 'MKSQ'); call(m, sym, 'MKRECIP')
N = sym['LOGN']
LOG = [0] + [round(256 * math.log2(i)) for i in range(1, 256 * N)]
for i in range(1, 256 * N):
    m.memory[sym['LOGLO'] + i], m.memory[sym['LOGHI'] + i] = LOG[i] & 255, LOG[i] >> 8
for f in range(256):
    m.memory[sym['ALOG'] + f] = int(256 * 2 ** (f / 256)) - 256
rnd = random.Random(1); bad = 0; big = []
for _ in range(3000):
    M = rnd.randint(64, 383); q = rnd.randint(-4000, 4000)
    if N == 1 and M >= 256: lm = LOG[128 + ((M - 256 + 1) >> 1)] + 256
    else: lm = LOG[M]
    lz = (lm - 1024) & 0xFFFF
    m.memory[sym['LOGP.lz'] + 1], m.memory[sym['LOGP.lz'] + 2] = lz & 255, lz >> 8
    m.memory[sym['LMV']], m.memory[sym['LMV']+1] = M & 255, M >> 8
    call(m, sym, 'LOGC', hl=q & 0xFFFF)
    got = s16(m.hl); want = model(q, M, N=N, alog_bits=9)
    if abs(16*q/M) >= 250:
        big.append(abs(got - 16*q/M)); continue
    if got != want:
        bad += 1
        if bad < 6: print('q', q, 'M', M, 'got', got, 'model', want, 'exact', 16*q/M)
print(name, 'mismatches (on screen)', bad, ' off-screen max err %.2f' % max(big))
