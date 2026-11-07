"""X2: the candidate variants write only where DRAWSHIP may (as test_ship.py)."""
import sys
names = sys.argv[1:] or ['D10', 'CD10', 'C']
sys.argv = ['x2.py', '-n', '300', '--only', 'A']
exec(open('x2.py').read().split('# ---- run')[0])
for name in names:
    m, sym, order = load(name)
    call(m, sym, 'MKSQ'); call(m, sym, 'MKRECIP')
    for i in range(1, 256 * sym['LOGN']):
        v = round(256 * math.log2(i)); m.memory[sym['LOGLO'] + i], m.memory[sym['LOGHI'] + i] = v & 255, v >> 8
    for f in range(256):
        m.memory[sym['ALOG'] + f] = int(256 * 2 ** (f / 256)) - 256
    ok = set()
    for lo, hi in ((sym['STACKTOP'] - 96, sym['STACKTOP']), (sym['SHIP_START'], sym['SHIP_END']),
                   (sym['GFX_START'], sym['GFX_END']), (sym['SHIPWS'], sym['SHIPWS'] + 256),
                   (sym['CACHE0'], sym['CACHE0'] + sym['CACHESZ']), (sym['SCREEN'], sym['SCREEN'] + 4608),
                   (sym['X2V'], sym['X2V'] + 32), (sym['BOXA'], sym['BOXA'] + 4),
                   (sym['PT'], sym['PT'] + 256), (sym['MARK'], sym['MARK'] + 256)):
        ok.update(range(lo, hi))
    bad = 0
    for pos, axes in POSES:
        m.set_memory_block(sym['SHIP'], bytes(ship_bytes(pos, axes)))
        before = bytes(m.memory[0x4000:0xC000])
        call(m, sym, 'DRAWSHIP', hl=sym['SHIP'], de=sym['BOXA'])
        after = bytes(m.memory[0x4000:0xC000])
        w = [0x4000 + i for i in range(len(after)) if after[i] != before[i] and 0x4000 + i not in ok]
        bad += bool(w)
        if w and bad < 3: print(name, pos, [hex(x) for x in w[:6]])
    print(f"{name}: {len(POSES)} poses, {bad} with writes outside DRAWSHIP's areas")
