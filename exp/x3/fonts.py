#!/usr/bin/env python3
"""X3 mock-up: F9's chart and data screen in Starship Command's fonts
(4x5 small font in 4x6 cells, 6x8 MSX font), from scom32.asm's own glyph
tables.  Python only (no Z80): layout as an assembler version would do it.
Usage: fonts.py "<path to scom32.asm>" [system ...]  -> build/x3_*.png"""
import math, re, sys
from PIL import Image
sys.path.insert(0, 'tools')
src = open('tools/test_galaxy.py').read()
exec('import math\n' + src[src.index('PAIRS = "'):src.index('G = galaxy()')])
G = galaxy()
def dist(a, b):
    dx, dy = abs(a['x'] - b['x']), abs(a['y'] - b['y']) >> 1
    q = dx * dx + dy * dy
    return 4 * math.isqrt(q if q < 65536 else (q & 255) | 0xFF00)
asm = open(sys.argv[1]).read()

def table(start, end, n):
    body = asm[asm.index('\n' + start):asm.index(end)]
    return [[int(v, 16) for v in re.findall(r'\$([0-9a-f]{2})', l)][:n]
            for l in body.split('\n') if 'fcb' in l]
small = table('font_small', '; draw_char_small', 5)
SMALL = {c: small[i] for i, c in enumerate('0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ')}
SMALL_SCOM = dict(SMALL)
SMALL.update({'M': [0xA0, 0xE0, 0xE0, 0xA0, 0xA0], 'N': [0xC0, 0xA0, 0xA0, 0xA0, 0xA0],
              'W': [0xA0, 0xA0, 0xA0, 0xE0, 0xA0], 'G': [0x60, 0x80, 0xA0, 0xA0, 0x60]})
SMALL.update({' ': [0] * 5, '.': [0, 0, 0, 0, 0x40], ':': [0, 0x40, 0, 0x40, 0],
              '-': [0, 0, 0xE0, 0, 0], '(': [0x20, 0x40, 0x40, 0x40, 0x20],
              ')': [0x80, 0x40, 0x40, 0x40, 0x80], '/': [0x20, 0x20, 0x40, 0x80, 0x80]})
msx = table('msx_font', '; draw_msx_char', 8)
MSX = {chr(32 + i): g for i, g in enumerate(msx)}
FONTS = {'small': (SMALL, 4, 6, 5), 'msx': (MSX, 6, 8, 8), 'scom': (SMALL_SCOM, 4, 6, 5)}   # glyphs, cell w, row pitch, glyph h

def text(px, font, x, y, s):
    gl, cw, rp, gh = FONTS[font]
    for ch in s:
        for r, b in enumerate(gl[ch]):
            for k in range(8):
                if b & (0x80 >> k) and 0 <= y + r < 112 and 0 <= x + k < 256:
                    px[y + r][x + k] = 1
        x += cw

def screen(font, title):
    px = [[0] * 256 for _ in range(112)]
    text(px, font, 0, 0, title)
    rule = FONTS[font][3] + 1
    for x in range(256): px[rule][x] = 1
    return px, rule

def chart(font, cur):
    gl, cw, rp, gh = FONTS[font]
    px, rule = screen(font, 'SHORT RANGE CHART')
    c, spans = G[cur], {}
    for g in G:
        dx, dy = g['x'] - c['x'], g['y'] - c['y']
        if not (-32 <= dx <= 31 and -24 <= dy <= 21):
            continue
        x, y = 128 + 4 * dx, 64 + 2 * dy
        for yy in (y, y + 1):
            px[yy][x] = px[yy][x + 1] = 1
        w = cw * len(g['name']) - 1
        gap = 2
        if font != 'msx':              # 4-pixel cells: nibble-aligned
            x0 = (x + 2 + gap + 3) // 4 * 4
            if x0 + w > 255: x0 = (x - gap - w) // 4 * 4
        else:                            # any pixel (shifted)
            x0 = x + 2 + gap
            if x0 + w > 255: x0 = x - gap - w - 1
        r0 = (y + 1 - (gh - 1) // 2) // rp
        for row in (r0, r0 + 1, r0 - 1):
            if row * rp <= rule + 1 or row * rp + gh > 112:
                continue
            f, l = spans.get(row, (999, -1))
            if x0 + w < f - 2 or l + 2 < x0:
                spans[row] = (min(f, x0), max(l, x0 + w))
                text(px, font, x0, row * rp, g['name'])
                break
    return px

def data(font, n, cur):
    gl, cw, rp, gh = FONTS[font]
    g, d = G[n], dist(G[n], G[cur])
    px, rule = screen(font, f"DATA ON {g['name']}")
    lines = [f"DISTANCE: {d // 10}.{d % 10} LIGHT YEARS", '', f"ECONOMY: {ECO[g['eco']]}",
             f"GOVERNMENT: {GOV[g['gov']]}", f"TECH.LEVEL: {g['tech'] + 1}",
             f"POPULATION: {g['pop'] // 10}.{g['pop'] % 10} BILLION", f"({g['species']})",
             f"GROSS PRODUCTIVITY: {g['prod']} M CR", f"AVERAGE RADIUS: {g['rad']} KM"]
    y = rule + rp
    for l in lines:
        text(px, font, 0, y, l)
        y += rp
    return px

def save(panels, name, scale=3):
    img = Image.new('L', (256 * scale, (112 + 6) * len(panels) * scale), 90)
    for i, px in enumerate(panels):
        for y in range(112):
            for x in range(256):
                v = 255 if px[y][x] else 0
                for a in range(scale):
                    for b in range(scale):
                        img.putpixel((x * scale + b, (i * 118 + y) * scale + a), v)
    img.save(name)
    print('wrote', name)


names = {'ANLE', 'ORESEREN', 'ZAATXE', 'TEANREBI', 'CELABILE', 'RIBILEBI', 'BERAANXE', 'ININES'}
def near(c):
    return {g['name'] for g in G if -32 <= g['x'] - G[c]['x'] <= 31 and -20 <= g['y'] - G[c]['y'] <= 19}
shot = [c for c in range(256) if names <= near(c)]
print('screenshot system:', [(c, G[c]['name']) for c in shot])
s = 8                           # Zaatxe: one P press from Lave
SMALL_SCOM.update({k: v for k, v in SMALL.items() if not k.isalnum()})
SHEET = ['ABCDEFGHIJKLMNOPQRSTUVWXYZ', '0123456789 .:-()/', 'ANLE TEANREBI MAREGEIS ENGEMA',
         'BIRAMABI MALAMA CEMAVE MAESIN']
sheet = [[0] * 256 for _ in range(72)]
for k, l in enumerate(SHEET):
    text(sheet, 'scom', 2, 2 + 8 * k, l)
    text(sheet, 'small', 2, 38 + 8 * k, l)
for f in ('small', 'msx'):
    save([chart(f, s), chart(f, 7), data(f, 7, 7), data(f, s, 7)], f'build/x3_{f}.png')
img = Image.new('L', (256 * 4, 72 * 4), 0)
for y in range(72):
    for x in range(256):
        if sheet[y][x]:
            for a in range(4):
                for b in range(4): img.putpixel((x * 4 + b, y * 4 + a), 255)
img.save('build/x3_glyphs.png'); print('wrote build/x3_glyphs.png')
