#!/usr/bin/env python3
"""X2 (optional): how often does the Cobra's face visibility change from one
update to the next?  Exact geometry: random poses at z 384-7000 inside the
view, the ship turned by a random axis through theta per update and moved
along its nose by 4 units; a change = any of the 13 faces flips."""
import math, random, os, sys
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'Resources', 'TestRenderer'))
import gen
rnd = random.Random(5)
def rot(axis, a):
    x, y, z = axis; c, s = math.cos(a), math.sin(a); t = 1 - c
    return [[t*x*x+c, t*x*y-s*z, t*x*z+s*y], [t*x*y+s*z, t*y*y+c, t*y*z-s*x], [t*x*z-s*y, t*y*z+s*x, t*z*z+c]]
def mul(A, B): return [[sum(A[i][k] * B[k][j] for k in range(3)) for j in range(3)] for i in range(3)]
def vis(R, P):          # columns of R = ship axes in camera space
    W = [sum(R[r][c] * P[r] for r in range(3)) for c in range(3)]
    return tuple(sum(n[i] * W[i] for i in range(3)) + d < 0 for n, d, _ in gen.FACES)
def randrot():
    a = [rnd.gauss(0, 1) for _ in range(3)]; n = math.sqrt(sum(x * x for x in a))
    return rot([x / n for x in a], rnd.uniform(0, math.pi))
print("theta/update   P(visibility changes)   (z 384-7000)")
for th in (0.01, 0.02, 0.05, 0.1, 0.2):
    ch = 0; N = 4000
    for _ in range(N):
        z = math.exp(rnd.uniform(math.log(384), math.log(7000)))
        P = [rnd.uniform(-0.4, 0.4) * z, rnd.uniform(-0.2, 0.2) * z, z]
        R = randrot()
        a = [rnd.gauss(0, 1) for _ in range(3)]; n = math.sqrt(sum(x * x for x in a))
        R2 = mul(rot([x / n for x in a], th), R)
        P2 = [P[i] + 4 * R[i][2] for i in range(3)]
        ch += vis(R, P) != vis(R2, P2)
    print(f"  {th:5.2f} rad      {100 * ch / N:5.1f}%")
