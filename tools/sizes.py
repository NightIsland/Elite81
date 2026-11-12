#!/usr/bin/env python3
"""Per-module size check.  Modules bracket themselves with NAME_START/NAME_END;
each maps to a feature whose code budget is read from the Status table in
docs/PLAN.md.  Exit 1 if any module is over budget.
Usage: sizes.py build/elite81.sym docs/PLAN.md [--budget F1=10 ...]"""
import re, sys

MODULES = {'MAIN': 'F0', 'DISPLAY': 'F1', 'GFX': 'F2', 'MATHS': 'F3',
           'SHIP': 'F4', 'FLIGHT': 'F5', 'DASH': 'F6', 'PLANET': 'F7',
           'COMBAT': 'F8', 'GALAXY': 'F9', 'MARKET': 'F10', 'HYPER': 'F11',
           'DOCK': 'F12', 'SAVE': 'F13'}
PHASE2 = {'P2b': 'F6', 'P2c': 'F11', 'P2e': None}         # phase-2 rows whose "+N" extends one feature's module
UNBUDGETED = {'TEST'}           # test cards etc.: reported, never checked
STATIC = {'MTAB': 512, 'BLUE': 1500, 'TEXT': 1200, 'FONT': 260}  # static data: fixed budgets, not code

args = [a for a in sys.argv[1:] if not a.startswith('--budget')]
over = dict(a.split('=', 1)[1].split('=') for a in sys.argv[1:]
            if a.startswith('--budget='))
symfile, planfile = args[0], args[1]

sym = {}
for line in open(symfile):
    m = re.match(r'(\S+): EQU 0x([0-9A-Fa-f]+)', line)
    if m:
        sym[m.group(1)] = int(m.group(2), 16)

budget = {}
for line in open(planfile):
    c = [x.strip() for x in line.split('|')]
    if len(c) > 5 and re.fullmatch(r'F\d+', c[1]):
        n = re.match(r'[\d,]+', c[4])
        if n:
            budget[c[1]] = budget.get(c[1], 0) + int(n.group().replace(',', ''))
    elif len(c) > 5 and (re.fullmatch(r'F\d+[a-z]', c[1]) or c[1] in PHASE2):  # extension: F2b
        if PHASE2.get(c[1], '') is None:                      # several: "+94 F11, +17 F6"
            for v, f in re.findall(r'\+([\d,]+) (F\d+)', c[4]):
                budget[f] = budget.get(f, 0) + int(v.replace(',', ''))
            continue
        n = re.match(r'\+([\d,]+)', c[4])                     # adds "+250" to F2's module
        if n:
            f = PHASE2.get(c[1], c[1][:-1])
            budget[f] = budget.get(f, 0) + int(n.group(1).replace(',', ''))
budget.update({k: int(v) for k, v in over.items()})

fail = False
total = 0
print(f"{'module':10} {'feature':7} {'bytes':>6} {'budget':>6}")
for name in sorted({k[:-6] for k in sym if k.endswith('_START')}):
    if name + '_END' not in sym:
        continue
    size = sym[name + '_END'] - sym[name + '_START']
    if name in STATIC:
        flag = '  << OVER BUDGET' if size > STATIC[name] else ''
        fail |= bool(flag)
        print(f"{name:10} {'static':7} {size:6} {STATIC[name]:6}{flag}")
        continue
    if name in UNBUDGETED:
        print(f"{name:10} {'-':7} {size:6} {'-':>6}")
        continue
    feat = MODULES.get(name, '?')
    b = budget.get(feat)
    total += size
    flag = ''
    if b is None or size > b:
        flag = '  << OVER BUDGET' if b is not None else '  << no budget'
        fail = True
    print(f"{name:10} {feat:7} {size:6} {b if b is not None else '-':>6}{flag}")
print(f"{'code total':18} {total:6}")
if 'FREE_LO' in sym and 'FREE_HI' in sym:
    print(f"free RAM between program and stack: {sym['FREE_HI'] - sym['FREE_LO']} bytes")
sys.exit(1 if fail else 0)
