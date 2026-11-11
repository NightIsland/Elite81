#!/usr/bin/env python3
"""X3b mock-up: the data screen with 8-line rows (F9b as built) beside
extra spacing (blank lines after the title and distance, data lines 10
apart).  MSX glyphs from tools/fontdata.py, x = 2 + 6 col.  -> build/x3_spacing.png"""
import math, sys
from PIL import Image
sys.path.insert(0, 'tools')
import fontdata
src = open('tools/test_galaxy.py').read()
exec('import math\n' + src[src.index('PAIRS = "'):src.index('G = galaxy()')])
G = galaxy()
def dist(a, b):
    dx, dy = abs(a['x'] - b['x']), abs(a['y'] - b['y']) >> 1
    q = dx * dx + dy * dy
    return 4 * math.isqrt(q if q < 65536 else (q & 255) | 0xFF00)

def text(px, x, y, s):
    for ch in s:
        if ch != ' ':
            for r, b in enumerate(fontdata.MSX[ch][:7]):
                for k in range(6):
                    if b & (0x80 >> k):
                        px[y + r][x + k] = 1
        x += 6

def lines(n, cur):
    g, d = G[n], dist(G[n], G[cur])
    return [f"DISTANCE: {d // 10}.{d % 10} LIGHT YEARS", f"ECONOMY: {ECO[g['eco']]}",
            f"GOVERNMENT: {GOV[g['gov']]}", f"TECH.LEVEL: {g['tech'] + 1}",
            f"POPULATION: {g['pop'] // 10}.{g['pop'] % 10} BILLION", f"({g['species']})",
            f"GROSS PRODUCTIVITY: {g['prod']} M CR", f"AVERAGE RADIUS: {g['rad']} KM"]

def screen(n, cur, ys):
    px = [[0] * 256 for _ in range(112)]
    text(px, 2, 0, f"DATA ON {G[n]['name']}")
    for x in range(256): px[9][x] = 1
    for y, l in zip(ys, lines(n, cur)):
        text(px, 2, y, l)
    return px

NOW = [16, 32, 40, 48, 56, 64, 72, 80]          # F9b as built (8-line rows)
SPACED = [16, 32, 42, 52, 62, 72, 82, 92]       # option 1: 10-line pitch below the gaps
panels = [screen(7, 7, NOW), screen(7, 7, SPACED), screen(8, 7, NOW), screen(8, 7, SPACED)]
S = 3
img = Image.new('L', ((256 * 2 + 8) * S, (112 * 2 + 8) * S), 90)
for i, px in enumerate(panels):
    ox, oy = (i % 2) * 264, (i // 2) * 120
    for y in range(112):
        for x in range(256):
            if px[y][x] or True:
                v = 255 if px[y][x] else 0
                for a in range(S):
                    for b in range(S):
                        img.putpixel(((ox + x) * S + b, (oy + y) * S + a), v)
img.save('build/x3_spacing.png')
print('wrote build/x3_spacing.png')
