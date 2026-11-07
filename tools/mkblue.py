#!/usr/bin/env python3
"""Generate src/blueprints.asm (F4 ship blueprints) from the prototype's data.

The Coriolis station (F7) is Elite's, scaled to fit (see coriolis()).
The Cobra Mk III comes from Resources/TestRenderer/gen.py (Elite BBC blueprint,
scaled; face normals |n| = 60, plane offsets d = n.v).  Format per ship:
  db NV, NE, NF, radius, visdist (dot beyond z >= visdist*256),
     NEH (hull edges, always drawn), detail (the other edges drawn while
     z < detail*16)
  NV x  db x,y,z            |c| <= 62 (inline multiply needs |m +- c| <= 127)
  NE x  db v1,v2,f1,f2      hull edges first, then detail
  NF x  db nx,ny,nz / dw d
  db NPAIR                  vertices 2k, 2k+1 (k < NPAIR) are mirror pairs
                            (x,y,z), (-x,y,z), found automatically; then singles
  NF x  db nx,ny,nz / dw d  face visible when n.(camera->ship in ship axes) + d < 0
Usage: tools/mkblue.py [out.asm]"""
import math, os, sys
sys.dont_write_bytecode = True          # keep Resources/ untouched
sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'Resources', 'TestRenderer'))
import gen

def blueprint(name, verts, edges, faces, visdist, detail_verts, detail):
    r = math.ceil(max(math.sqrt(sum(c * c for c in v)) for v in verts))
    assert all(abs(c) <= 62 for v in verts for c in v), name
    assert len(verts) <= 32 and len(faces) <= 14 and len(edges) <= 47 and r <= 127
    hull = [e for e in edges if not {e[0], e[1]} & detail_verts]
    edges = hull + [e for e in edges if {e[0], e[1]} & detail_verts]
    used, order = set(), []                 # mirror pairs first, then singles
    for i, v in enumerate(verts):
        if i not in used and v[0]:
            j = next((j for j in range(len(verts)) if j not in used and j != i
                      and verts[j] == (-v[0], v[1], v[2])), None)
            if j is not None:
                order += [i, j]; used |= {i, j}
    npair = len(order) // 2
    order += [i for i in range(len(verts)) if i not in used]
    new = {o: k for k, o in enumerate(order)}
    verts = [verts[o] for o in order]
    edges = [(new[a], new[b], f1, f2) for a, b, f1, f2 in edges]
    out = [f"{name}:", f"        db {len(verts)},{len(edges)},{len(faces)},{r},{visdist},"
           f"{len(hull)},{detail}   ; NV, NE, NF, radius, visdist*256, NEH, detail*16"]
    out += [f"        db {x},{y},{z}" for x, y, z in verts]
    out += [f"        db {a},{b},{f1},{f2}" for a, b, f1, f2 in edges]
    out += [f"        db {n[0]},{n[1]},{n[2]}\n        dw {d}" for n, d, _ in faces]
    out += [f"        db {npair}                ; NPAIR"]
    return out

# Coriolis station (Elite BBC blueprint, 160 -> 62 so |c| <= 62: scale 0.3875,
# radius 88).  The docking slot (vertices 12-15, edges on face 0) is on the
# nose (+z) face; it is detail, drawn while z < 2048 (>= 3 px tall).  Face
# normals |n| = 60 along Elite's directions, d = n.v.
CV = [(160,0,160),(0,160,160),(-160,0,160),(0,-160,160),(160,-160,0),(160,160,0),
      (-160,160,0),(-160,-160,0),(160,0,-160),(0,160,-160),(-160,0,-160),(0,-160,-160),
      (10,-30,160),(10,30,160),(-10,30,160),(-10,-30,160)]
CE = [(0,3,0,1),(0,1,0,2),(1,2,0,3),(2,3,0,4),(3,4,1,5),(0,4,1,6),(0,5,2,6),(5,1,2,8),
      (1,6,3,8),(2,6,3,7),(2,7,4,7),(3,7,4,5),(8,11,10,13),(8,9,11,13),(9,10,12,13),
      (10,11,9,13),(4,11,5,10),(4,8,6,10),(5,8,6,11),(5,9,8,11),(6,9,8,12),(6,10,7,12),
      (7,10,7,9),(7,11,5,9),(12,13,0,0),(13,14,0,0),(14,15,0,0),(15,12,0,0)]
CFN = [(0,0,160),(107,-107,107),(107,107,107),(-107,107,107),(-107,-107,107),(0,-160,0),
       (160,0,0),(-160,0,0),(0,160,0),(-107,-107,-107),(107,-107,-107),(107,107,-107),
       (-107,107,-107),(0,0,-160)]

def coriolis():
    vs = [tuple(int(round(c * 62 / 160)) for c in v) for v in CV]
    faces = []
    for f, n in enumerate(CFN):
        l = math.sqrt(sum(c * c for c in n))
        ni = tuple(int(round(c * 60 / l)) for c in n)
        on = {i for a, b, f1, f2 in CE if f in (f1, f2) for i in (a, b)} - set(range(12, 16))
        ds = [sum(p * q for p, q in zip(ni, vs[i])) for i in on]
        faces.append((ni, int(round(sum(ds) / len(ds))), sorted(on)))
    return blueprint('CORIOLIS', vs, CE, faces, 88, set(range(12, 16)), 128)

# F8 ships from Elite's (BBC) hull vertices, scaled like the Cobra (128 -> 54).
# Faces and hull edges come from the convex hull of the hull vertices (exact
# integer planes, coplanar faces merged); the engine detail lies on the back
# face (f1 = f2 = back).
SCALE = 54 / 128
SIDEW_V = [(-32,0,36),(32,0,36),(64,0,-28),(-64,0,-28),(0,16,-28),(0,-16,-28)]
SIDEW_D = [(-12,6,-28),(12,6,-28),(12,-6,-28),(-12,-6,-28)]
VIPER_V = [(0,0,72),(0,16,24),(0,-16,24),(48,0,-24),(-48,0,-24),(24,-16,-24),
           (-24,-16,-24),(24,16,-24),(-24,16,-24)]
VIPER_D = [(8,8,-24),(-8,8,-24),(-8,-8,-24),(8,-8,-24)]

def hull_ship(name, hv, dv, visdist, detail):
    from math import gcd
    sub = lambda a, b: tuple(p - q for p, q in zip(a, b))
    dotp = lambda a, b: sum(p * q for p, q in zip(a, b))
    planes = {}
    n_ = len(hv)
    for i in range(n_):
        for j in range(i + 1, n_):
            for k in range(j + 1, n_):
                u, w = sub(hv[j], hv[i]), sub(hv[k], hv[i])
                n = (u[1]*w[2]-u[2]*w[1], u[2]*w[0]-u[0]*w[2], u[0]*w[1]-u[1]*w[0])
                if n == (0, 0, 0):
                    continue
                g = gcd(gcd(abs(n[0]), abs(n[1])), abs(n[2]))
                n = tuple(c // g for c in n)
                s = [dotp(n, sub(v, hv[i])) for v in hv]
                if all(x <= 0 for x in s):
                    pass
                elif all(x >= 0 for x in s):
                    n = tuple(-c for c in n)
                else:
                    continue
                planes[n] = frozenset(v for v in range(n_) if dotp(n, sub(hv[v], hv[i])) == 0)
    fl = sorted(planes.items(), key=lambda t: (-t[0][2], t[0]))   # outward normals
    back = next(f for f, (n, _) in enumerate(fl) if n[0] == n[1] == 0 and n[2] < 0)
    edges = []
    for a in range(n_):
        for b in range(a + 1, n_):
            fs = [f for f, (_, vs) in enumerate(fl) if a in vs and b in vs]
            if len(fs) == 2:
                edges.append((a, b, fs[0], fs[1]))
    nd = len(dv)
    edges += [(n_ + i, n_ + (i + 1) % nd, back, back) for i in range(nd)]
    vs = [tuple(int(round(c * SCALE)) for c in v) for v in hv + dv]
    faces = []
    for n, on in fl:
        l = math.sqrt(dotp(n, n))
        ni = tuple(int(round(c * 60 / l)) for c in n)
        ds = [dotp(ni, vs[i]) for i in on]
        faces.append((ni, int(round(sum(ds) / len(ds))), sorted(on)))
    assert len(edges) == n_ + len(fl) - 2 + nd, name    # Euler: a closed hull
    return blueprint(name, vs, edges, faces, visdist, set(range(n_, n_ + nd)), detail)

def main(path):
    # Cobra radius 57: about 2 pixels across at z = 7168 (28*256).  Detail:
    # engines, vents and gun (vertices 12-27), drawn while z < 384 (vents
    # >= 4 px across)
    cobra = blueprint('COBRA', gen.VS, gen.E, gen.FACES, 28, set(range(12, 28)), 24)
    cor = coriolis()
    # radius 27 / 30: dot beyond z 3,840 / 4,096 (same size as the Cobra's
    # dot distance); engines drawn while z < 256
    sidew = hull_ship('SIDEWINDER', SIDEW_V, SIDEW_D, 15, 16)
    viper = hull_ship('VIPER', VIPER_V, VIPER_D, 16, 16)
    with open(path, 'w') as f:
        f.write(";" + "=" * 77 + "\n; blueprints.asm - F4 ship blueprints (generated by "
                "tools/mkblue.py; do not edit)\n;" + "=" * 77 + "\n\nBLUE_START:\n"
                "T_COBRA  equ 0                  ; S_TYPE values\n"
                "T_CORIOLIS equ 1\n"
                "T_SIDEW  equ 2\n"
                "T_VIPER  equ 3\n"
                "BLUETAB dw COBRA,CORIOLIS,SIDEWINDER,VIPER ; S_TYPE -> blueprint\n")
        f.write("\n".join(cobra + cor + sidew + viper) + "\nBLUE_END:\n")

if __name__ == '__main__':
    main(sys.argv[1] if len(sys.argv) > 1 else 'src/blueprints.asm')
