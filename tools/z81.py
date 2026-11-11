"""Shared loader for the headless tools (T1).

symbols(sym)       -> {label: value} from a sjasmplus .sym file
load(m, p, S)      loads the .P image at $4009 into the z80 machine m and, when
                   the build has a test extension (label TEST_EXT: test.asm and
                   demo.asm assembled at $C000 by -DBUILD_TEST), the binary
                   beside it (build/test.p -> build/test_ext.bin) at TEST_EXT.
                   The game's bytes in test.p are then those of elite81.p.
"""
import os, re

def symbols(path):
    S = {}
    for line in open(path):
        mm = re.match(r'(\S+): EQU 0x([0-9A-Fa-f]+)', line)
        if mm:
            S[mm.group(1)] = int(mm.group(2), 16)
    return S

def load(m, p, S):
    m.set_memory_block(0x4009, open(p, 'rb').read())
    if 'TEST_EXT' in S:
        ext = os.path.splitext(p)[0] + '_ext.bin'
        m.set_memory_block(S['TEST_EXT'], open(ext, 'rb').read())
