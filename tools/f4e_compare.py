#!/usr/bin/env python3
"""F4e: small-ship tiers against the full pipeline, at the same poses.

Uses test_ship.py's Python model (bit-exact against the Z80 there; this
script only compares models, so it runs in seconds).  Per type and band of
projected radius rho = 256 r / z (px): the tier drawn (from tier 0, i.e.
going out), the outline's affine vertices against the full pipeline's
(same vertices, on screen), pixels that differ from the full drawing with
every visible edge drawn affinely ('affine'), and as actually drawn
(silhouette for outlines, the pattern for blobs).  --png: a sheet of
magnified crops, full pipeline (left) and tiered (right), rho 10 down to 2.
Usage: f4e_compare.py [-n 200] [--png build/f4e_tiers.png]"""
import argparse, math, os, random, sys
here = os.path.dirname(os.path.abspath(__file__))
ap = argparse.ArgumentParser()
ap.add_argument('-n', type=int, default=200)
ap.add_argument('--png')
ap.add_argument('--p', default='build/elite81.p')
ap.add_argument('--sym', default='build/elite81.sym')
opt = ap.parse_args()
sys.argv = [sys.argv[0], '-n', '0', '--p', opt.p, '--sym', opt.sym]
sys.path.insert(0, here)
src = open(os.path.join(here, 'test_ship.py')).read()
exec(src.split('# demo orientations at demo distances')[0].split('V, E, F, RAD, VD, NEH, DET = blueprint')[0])
rnd = random.Random(11)
pc = lambda a, b: sum(bin(x ^ y).count('1') for x, y in zip(a, b))
TYPES = (('Cobra', sym['T_COBRA']), ('Sidewinder', sym['T_SIDEW']), ('Viper', sym['T_VIPER']))
BANDS = ((2, 2.5), (2.5, 3), (3, 4), (4, 6), (6, 8), (8, 9))
print(f"{'type':11}{'rho px':>8}{'tiers':>16}{'vertex diff':>13}{'px full':>8}{'affine':>8}{'drawn':>7}  (pixels differing from the full pipeline, mean per pose)")
for name, typ in TYPES:
    r, vd = blueprint(typ)[3], blueprint(typ)[4]
    for lo, hi in BANDS:
        tiers, dv, dvm, nfull, daff, ddrawn, nv = {}, 0.0, 0.0, 0, 0, 0, 0
        n = 0
        while n < opt.n:
            rho = math.exp(rnd.uniform(math.log(lo), math.log(hi)))
            z = int(256 * r / rho)
            if z >= vd * 256:
                continue
            pos = (int(rnd.uniform(-0.3, 0.3) * z), int(rnd.uniform(-0.15, 0.15) * z), z)
            ax = rand_axes()
            full = model(pos, ax, typ, force=0)
            got = model(pos, ax, typ, 0)
            if full['vis'] is None:
                continue
            n += 1
            t = got['tier']
            tiers[t] = tiers.get(t, 0) + 1
            nfull += bin(int.from_bytes(full['pix'], 'big')).count('1')
            ddrawn += pc(full['pix'], got['pix'])
            if t <= 1:
                aff = model(pos, ax, typ, force=1, sil=False)
                daff += pc(full['pix'], aff['pix'])
                for i, (sx, sy, oc, _) in aff['verts'].items():
                    fx, fy, foc, _ = full['verts'][i]
                    if not oc | foc:
                        d = max(abs(sx - fx), abs(sy - fy))
                        dv = max(dv, d); dvm += d; nv += 1
        print(f"{name:11}{f'{lo}-{hi}':>8}{str(dict(sorted(tiers.items()))):>16}"
              f"{f'{dvm / max(nv, 1):.2f}/{dv:.0f}':>13}{nfull / n:8.1f}{daff / n:8.1f}{ddrawn / n:7.1f}")
print("vertex diff: mean/max px, outline (affine) vertex vs the full pipeline's")
if opt.png:
    from PIL import Image
    RHOS = (10, 8.5, 7, 5.5, 4.5, 3.5, 3.1, 2.7, 2.3, 2.05)
    CW, CH, MAG = 32, 24, 4
    img = Image.new('L', ((2 * CW * len(TYPES) + 4 * len(TYPES)) * MAG, CH * len(RHOS) * MAG), 128)
    for ti, (name, typ) in enumerate(TYPES):
        r, vd = blueprint(typ)[3], blueprint(typ)[4]
        ax = axes_from(40, 30)
        tier = 0
        for ri, rho in enumerate(RHOS):
            z = min(int(256 * r / rho), vd * 256 - 1)
            pos = (0, 0, z)
            for k, pic in enumerate((model(pos, ax, typ, force=0), model(pos, ax, typ, tier))):
                if k:
                    tier = pic['tier']
                ox = (ti * (2 * CW + 4) + k * CW) * MAG
                for y in range(CH):
                    for x in range(CW):
                        sx, sy = CENX - CW // 2 + x, CENY - CH // 2 + y
                        ink = pic['pix'][sy * 32 + (sx >> 3)] & (0x80 >> (sx & 7))
                        for dy in range(MAG - 1):
                            for dx in range(MAG - 1):
                                img.putpixel((ox + x * MAG + dx, (ri * CH + y) * MAG + dy), 255 if ink else 0)
    img.save(opt.png)
    print(f"wrote {opt.png}: columns Cobra, Sidewinder, Viper (full | tiered), rows rho {RHOS} px")
