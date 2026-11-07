#!/usr/bin/env python3
"""X2: write build/blue.asm (+ build/blue_map.json) for one vertex format.

  A (rot 0): as tools/mkblue.py (db x,y,z per vertex).
  B (rot 1): vertex = 3 entry offsets (db ox,oy,oz) into the per-ship product
     table PT; after the faces: db NX,NY,NZ, then per entry db value,twin
     (column x first, then y, z; in each column values >= 0 first, then
     negatives; twin = offset of the positive entry with the same magnitude,
     $FF if none).  Entry k is at offset 6k.
  C (rot 2): vertices reordered into mirror pairs (2k, 2k+1) = (x,y,z),
     (-x,y,z), then the rest; edges renumbered; after the faces: db NPAIR.
Header, edges (hull first) and faces as tools/mkblue.py.
Usage: mkblue_x2.py ROT"""
import json, math, os, sys
sys.dont_write_bytecode = True
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..')
sys.path.insert(0, os.path.join(ROOT, 'Resources', 'TestRenderer'))
import gen

rot = int(sys.argv[1])
V, E, F = list(gen.VS), list(gen.E), gen.FACES
DETAIL_V, VISD, DET = set(range(12, 28)), 28, 24
r = math.ceil(max(math.sqrt(sum(c * c for c in v)) for v in V))
hull = [e for e in E if not {e[0], e[1]} & DETAIL_V]
E = hull + [e for e in E if {e[0], e[1]} & DETAIL_V]

order = list(range(len(V)))               # new index -> original index
npair = 0
if rot == 2:
    used, pairs = set(), []
    for i, v in enumerate(V):
        if i in used or v[0] == 0:
            continue
        for j in range(len(V)):
            if j not in used and j != i and V[j] == (-v[0], v[1], v[2]):
                pairs += [i, j]; used |= {i, j}; break
    order = pairs + [i for i in range(len(V)) if i not in used]
    npair = len(pairs) // 2
new = {o: n for n, o in enumerate(order)}
V = [V[o] for o in order]
E = [(new[a], new[b], f1, f2) for a, b, f1, f2 in E]

out = ["COBRA:", f"        db {len(V)},{len(E)},{len(F)},{r},{VISD},{len(hull)},{DET}"]
tail = []
if rot == 1:
    ent, off = [], {}
    for c in range(3):
        vals = sorted({v[c] for v in V}, key=lambda x: (x < 0, abs(x)))
        for x in vals:
            off[c, x] = 6 * len(ent)
            ent.append((c, x))
    assert len(ent) * 6 <= 256
    cnt = [sum(1 for c, x in ent if c == k) for k in range(3)]
    out += [f"        db {off[0, x]},{off[1, y]},{off[2, z]}" for x, y, z in V]
    tail += [f"        db {cnt[0]},{cnt[1]},{cnt[2]}   ; NX, NY, NZ"]
    tail += [f"        db {x},{off.get((c, -x), 255) if x < 0 else 255}" for c, x in ent]
else:
    out += [f"        db {x},{y},{z}" for x, y, z in V]
out += [f"        db {a},{b},{f1},{f2}" for a, b, f1, f2 in E]
out += [f"        db {n[0]},{n[1]},{n[2]}\n        dw {d}" for n, d, _ in F]
if rot == 2:
    tail += [f"        db {npair}              ; NPAIR"]
os.makedirs('build', exist_ok=True)
with open('build/blue.asm', 'w') as f:
    f.write("BLUE_START:\nBLUETAB dw COBRA\n" + "\n".join(out + tail) + "\nBLUE_END:\n")
json.dump({'order': order, 'npair': npair}, open('build/blue_map.json', 'w'))
