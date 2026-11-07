"""X2: Python model of the log projection (LOGC) and its error for table
choices: N = log-table pages (q mantissa 8 or 9 bits), frac = log units per
octave, alog_bits = 8 (rounded mantissa), 9 (the build: floor, implicit top
bit, exactly rounded output) or 16 (exact).  Run it to print the error table;
also compares the F4c PMUL path."""
import math, random
def model(q, M, N=1, rnd_in=True, alog_bits=8, frac=256):
    LOG = lambda i: round(frac * math.log2(i))
    if N == 1 and M >= 256: lm = LOG(128 + ((M - 256 + 1) >> 1)) + frac
    else: lm = LOG(M)
    s = -1 if q < 0 else 1; a = abs(q)
    if a == 0: return 0
    c = 0
    while a >= 256 * N:
        c += 1; bit = a & 1; a >>= 1
    if c and rnd_in and bit:
        a += 1
        if a >= 256 * N: a >>= 1; c += 1
    L = LOG(a) + c * frac - (lm - 4 * frac)
    h, f = L // frac, L % frac
    if h < 0: return s * (1 if h == -1 else 0)
    if alog_bits == 9:
        T = int(256 * 2 ** (f / frac))
        if h <= 7:
            n = 7 - h; v = (T + (1 << n)) >> (n + 1)
        else:
            v = (T << (h - 7)) >> 1
    elif alog_bits == 8:
        mant = round(128 * 2 ** (f / frac))
        if h <= 7:
            n = 7 - h
            v = mant if n == 0 else ((mant >> (n - 1)) + 1) >> 1
        else:
            v = mant << (h - 7)
    else:
        v = round(2 ** (h + f / frac))
    return s * v
rnd = random.Random(1)
cases = [(rnd.randint(-4000, 4000), rnd.randint(64, 383)) for _ in range(20000)]
for kw in [dict(N=1), dict(N=1, rnd_in=False), dict(N=2), dict(N=2, frac=512), dict(N=2, alog_bits=16), dict(N=4)]:
    e = [abs(model(q, M, **kw) - 16 * q / M) for q, M in cases if abs(16 * q / M) <= 128]
    e2 = sorted(e)
    print(kw, 'max %.2f p99 %.2f mean %.3f' % (max(e), e2[int(.99 * len(e2))], sum(e) / len(e)))
print('exact rounding only: max 0.5')
print('---')
for kw in [dict(N=2, frac=512, alog_bits=16), dict(N=4, frac=512, alog_bits=16), dict(N=1, frac=512, alog_bits=16), dict(N=1, alog_bits=16), dict(N=4, frac=1024, alog_bits=16)]:
    e = [abs(model(q, M, **kw) - 16 * q / M) for q, M in cases if abs(16 * q / M) <= 128]
    eo = [abs(model(q, M, **kw) - 16 * q / M) / max(1, abs(16 * q / M)) for q, M in cases if abs(16 * q / M) > 256]
    e2 = sorted(e)
    print(kw, 'max %.2f p99 %.2f mean %.3f   off-screen rel max %.4f' % (max(e), e2[int(.99 * len(e2))], sum(e) / len(e), max(eo)))
print('--- A PMUL')
RT = {M: round(2 ** 22 / (M + 0.5)) for M in range(128, 256)}
def pm(q, M):
    if M >= 256: M, q = M >> 1, q >> 1
    elif M < 128: M, q = 2 * M, 2 * q
    rh, rl = RT[M] >> 8, RT[M] & 255
    return (q * rh + 2 * ((q >> 8) * (rl >> 1)) + 0x240) >> 10
e = [abs(pm(q, M) - 16 * q / M) for q, M in cases if abs(16 * q / M) <= 128]
e2 = sorted(e); print('PMUL max %.2f p99 %.2f mean %.3f' % (max(e), e2[int(.99*len(e2))], sum(e)/len(e)))
