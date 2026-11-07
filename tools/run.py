#!/usr/bin/env python3
"""Headless test harness: run one routine from the built .P in a Z80 emulator.

The .P image is loaded at $4009 into 64K of RAM.  The ROM area is empty unless
--rom gives an 8K ZX81 ROM image (needed for text, which uses the ROM font).
There is no ULA: no display NMI, so call routines, not INIT/DISPON.

Usage:
  run.py LABEL [--png out.png] [--rom zx81.rom] [--keys ROWMASK=BITS ...]
         [--p build/elite81.p] [--sym build/elite81.sym]
  --dump KEYS:8  hex-dump memory after the run
  --keys FE=01   presses SHIFT (half-row $FE, bit 0), may be repeated
Prints the T-states taken and the registers on return.
"""
import argparse, re, sys
import _vendorpath  # noqa: F401  (prebuilt z80 if not installed)
import z80

ap = argparse.ArgumentParser()
ap.add_argument('label')
ap.add_argument('--p', default='build/elite81.p')
ap.add_argument('--sym', default='build/elite81.sym')
ap.add_argument('--rom')
ap.add_argument('--png')
ap.add_argument('--keys', action='append', default=[])
ap.add_argument('--dump', action='append', default=[], help='LABEL:N  hex-dump N bytes after the run')
ap.add_argument('--limit', type=int, default=50_000_000)
a = ap.parse_args()

sym = {}
for line in open(a.sym):
    m = re.match(r'(\S+): EQU 0x([0-9A-Fa-f]+)', line)
    if m:
        sym[m.group(1)] = int(m.group(2), 16)

m = z80.Z80Machine()
if a.rom:
    m.set_memory_block(0, open(a.rom, 'rb').read()[:8192])
m.set_memory_block(0x4009, open(a.p, 'rb').read())

pressed = {}
for k in a.keys:
    row, bits = k.split('=')
    pressed[int(row, 16)] = pressed.get(int(row, 16), 0) | int(bits, 16)
def port_in(port):
    if port & 1:
        return 0xFF
    hi, v = port >> 8, 0
    for row, bits in pressed.items():
        if (hi & 0xFF) == row:
            v |= bits
    return 0xFF & ~v
m.set_input_callback(port_in)

TRAP = 0x3FF0
m.memory[TRAP] = 0x76
m.iy = 0x4000
m.sp = sym['STACKTOP'] - 2
m.memory[m.sp] = TRAP & 0xFF
m.memory[m.sp + 1] = TRAP >> 8
m.pc = sym[a.label]
m.set_breakpoint(TRAP)

ticks = 0
while m.pc != TRAP and ticks < a.limit:
    m.ticks_to_stop = 1_000_000
    m.run()
    ticks += 1_000_000 - m.ticks_to_stop
if m.pc != TRAP:
    sys.exit(f"{a.label}: did not return within {a.limit} T-states (pc={m.pc:04X})")
print(f"{a.label}: {ticks} T  AF={m.af:04X} BC={m.bc:04X} DE={m.de:04X} HL={m.hl:04X}")

for d in a.dump:
    lab, n = d.split(':')
    addr = sym[lab] if lab in sym else int(lab, 16)
    print(f"{lab}: " + ' '.join(f'{m.memory[addr+i]:02X}' for i in range(int(n))))

if a.png:
    from PIL import Image
    w, h, base = 256, sym['NLINES'], sym['SCREEN']
    img = Image.new('1', (w, h))
    px = img.load()
    for y in range(h):
        for xb in range(32):
            b = m.memory[base + y * 32 + xb]
            for bit in range(8):
                px[xb * 8 + bit, y] = 0 if b & (0x80 >> bit) else 1   # 1 = ink
    img.resize((w * 2, h * 2), Image.NEAREST).save(a.png)
    print(f"wrote {a.png}")
