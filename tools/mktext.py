#!/usr/bin/env python3
"""F9: generate src/text.asm (two-letter pairs and recursive text tokens).

Token bytes, as TPRINT (src/galaxy.asm) reads them:
   0..63   ZX81 character
  64..95   pair 0..31 from PAIRS (the system-name pairs; "A?" prints "A")
  96..127  control code (CTRL below; 96 = END ends a token)
 128..255  token 0..127 from TOKTAB (recursive)
Plain text in TOKENS is compressed with the pairs (shortest encoding);
{CODE} is a control code, [NAME] another token.  Later features append
tokens here (and their controls to CTRL, matched by galaxy.asm's CTAB).
Usage: mktext.py [> src/text.asm is written directly]"""
import os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fontdata

ZX = {' ': 0, '"': 11, '$': 13, ':': 14, '?': 15, '(': 16, ')': 17, '>': 18,
      '<': 19, '=': 20, '+': 21, '-': 22, '*': 23, '/': 24, ';': 25, ',': 26, '.': 27}
ZX.update({chr(48 + i): 28 + i for i in range(10)})
ZX.update({chr(65 + i): 38 + i for i in range(26)})
CHR = {v: k for k, v in ZX.items()}

PAIRS = ['AL', 'LE', 'XE', 'GE', 'ZA', 'CE', 'BI', 'SO', 'US', 'ES', 'AR', 'MA',
         'IN', 'DI', 'RE', 'A', 'ER', 'AT', 'EN', 'BE', 'RA', 'LA', 'VE', 'TI',
         'ED', 'OR', 'QU', 'AN', 'TE', 'IS', 'RI', 'ON']      # 'A' = "A?"
CTRL = ['END', 'NL', 'NAME', 'DIST', 'ECO', 'GOV', 'TECH', 'POP', 'SPEC',
        'PROD', 'RAD', 'NL2',
        'FUEL', 'CASH', 'RATE', 'KILLS', 'HOLD',    # P2c: commander values (hyper.asm)
        'EQUIP']                                    # F15: equipment owned (shop.asm)

TOKENS = [
    ('INDUS', 'INDUSTRIAL'), ('AGRI', 'AGRICULTURAL'),
    ('RICH', 'RICH '), ('AVG', 'AVERAGE '), ('POOR', 'POOR '), ('MAINLY', 'MAINLY '),
    ('ECO', '[RICH][INDUS]'), ('', '[AVG][INDUS]'), ('', '[POOR][INDUS]'),
    ('', '[MAINLY][INDUS]'), ('', '[MAINLY][AGRI]'), ('', '[RICH][AGRI]'),
    ('', '[AVG][AGRI]'), ('', '[POOR][AGRI]'),
    ('GOV', 'ANARCHY'), ('', 'FEUDAL'), ('', 'MULTI-GOVERNMENT'), ('', 'DICTATORSHIP'),
    ('', 'COMMUNIST'), ('', 'CONFEDERACY'), ('', 'DEMOCRACY'), ('', 'CORPORATE STATE'),
    ('HUM', 'HUMAN COLONIALS'),
    ('ADJ1', 'LARGE '), ('', 'FIERCE '), ('', 'SMALL '),
    ('ADJ2', 'GREEN '), ('RED', 'RED '), ('YEL', 'YELLOW '), ('', 'BLUE '), ('', 'BLACK '),
    ('HARML', 'HARMLESS '),
    ('ADJ3', 'SLIMY '), ('', 'BUG-EYED '), ('', 'HORNED '), ('', 'BONY '), ('', 'FAT '),
    ('', 'FURRY '),
    ('SPC', 'RODENTS'), ('', 'FROGS'), ('', 'LIZARDS'), ('', 'LOBSTERS'), ('', 'BIRDS'),
    ('', 'HUMANOIDS'), ('', 'FELINES'), ('', 'INSECTS'),
    ('SRC', 'SHORT RANGE CHART'),
    ('DATA', 'DATA ON {NAME}{NL}{NL}DISTANCE: {DIST} LIGHT YEARS{NL}{NL}'
             'ECONOMY: {ECO}{NL2}GOVERNMENT: {GOV}{NL2}TECH.LEVEL: {TECH}{NL2}'
             'POPULATION: {POP} BILLION{NL2}({SPEC}){NL2}'
             'GROSS PRODUCTIVITY: {PROD} M CR{NL2}AVERAGE RADIUS: {RAD} KM'),
    # F10 market: units, then each item's name followed by its unit (TK_ITEM + 2i, + 1)
    ('T', 'T'), ('KG', 'KG'), ('G', 'G'), ('CR', ' CR'),
    ('ITEM', 'FOOD'), ('', '[T]'), ('', 'TEXTILES'), ('', '[T]'), ('', 'RADIOACTIVES'), ('', '[T]'),
    ('', 'SLAVES'), ('', '[T]'), ('', 'LIQUOR/WINES'), ('', '[T]'), ('', 'LUXURIES'), ('', '[T]'),
    ('', 'NARCOTICS'), ('', '[T]'), ('', 'COMPUTERS'), ('', '[T]'), ('', 'MACHINERY'), ('', '[T]'),
    ('', 'ALLOYS'), ('', '[T]'), ('', 'FIREARMS'), ('', '[T]'), ('', 'FURS'), ('', '[T]'),
    ('', 'MINERALS'), ('', '[T]'), ('', 'GOLD'), ('', '[KG]'), ('', 'PLATINUM'), ('', '[KG]'),
    ('', 'GEM-STONES'), ('', '[G]'), ('', 'ALIEN ITEMS'), ('', '[T]'),
    # P2e key help, row 22 (hyper.asm SHELP): the digits, flight (TK_FHLP),
    # docked (TK_FHLP+1); the screens' letter keys are not listed (user)
    ('HCOM', '4:CHART  6:DATA  7:MARKET  8:[STS]'),
    ('FHLP', '0:FRONT VIEW  [HCOM]  H:HYPERSPACE'),
    ('DHLP', '0:LAUNCH  3:[EQP]  [HCOM]  S:SAVE'),
    # status screen (P2c; P2e: key 8, docked and in flight; it has F12's
    # fuel and cash rows); ratings TK_RATE + RATING (P2a: 0..8)
    ('STS', 'STATUS'),
    ('STAT', '[STS]{NL}{NL}SYSTEM: {NAME}{NL}[EQN]: {FUEL} LIGHT YEARS{NL}CASH:{CASH} CR{NL}{NL}'
             'LEGAL [STS]: CLEAN{NL}RATING: {RATE}{NL}KILLS: {KILLS}{NL}CARGO: {HOLD} T{EQUIP}'),
    ('RATE', '[HARML]'), ('', 'MOSTLY [HARML]'), ('', '[POOR]'), ('', '[AVG]'), ('', 'ABOVE [AVG]'),
    ('', 'COMPETENT'), ('', 'DANGEROUS'), ('', 'DEADLY'), ('', 'ELITE'),
    # F15 equipment shop (shop.asm): docked key 3; rows TK_EQN + item (Elite's
    # order); the status's EQUIPMENT: line (CEQUIP: TK_EQH, then the names)
    ('EQP', 'EQUIP'),
    ('EQN', 'FUEL'), ('', '[ADJ1]CARGO BAY'), ('', 'BEAM LASER'),
    ('', 'EXTRA ENERGY UNIT'),            # (fuel scoops deferred, 12 Nov)
    ('', 'DOCKING COMPUTERS'),            # F15b
    ('OWN', 'OWNED'),
    ('EQH', '{NL}{NL}[EQP]MENT: '),
    # F8d: Yellow / Red Alert on the dashboard (dash.asm: [RED] or [YEL], then this)
    ('ALRT', '{NL}ALERT'),
]
NAMES = {n: i for i, (n, _) in enumerate(TOKENS) if n}
END = 96


def pack(s):
    """Plain text -> shortest byte list using chars and pairs."""
    best = [(0, [])]
    for i in range(1, len(s) + 1):
        c = best[i - 1]
        cand = (c[0] + 1, c[1] + [ZX[s[i - 1]]])
        if i >= 2 and s[i - 2:i] in PAIRS:
            p = best[i - 2]
            if p[0] + 1 < cand[0]:
                cand = (p[0] + 1, p[1] + [64 + PAIRS.index(s[i - 2:i])])
        best.append(cand)
    return best[-1][1]


def encode(text):
    out = []
    for m in re.finditer(r'\{(\w+)\}|\[(\w+)\]|([^{\[]+)', text):
        if m.group(1):
            out.append(96 + CTRL.index(m.group(1)))
        elif m.group(2):
            out.append(128 + NAMES[m.group(2)])
        else:
            out += pack(m.group(3))
    return out


def table():
    return [encode(t) + [END] for _, t in TOKENS]


def pairbytes():
    b = []
    for p in PAIRS:
        b += [ZX[p[0]], ZX[p[1]] if len(p) > 1 else END]
    return b



def glyphs():
    """F9b: the characters the text can print (token text, name pairs, numbers),
    sorted by ZX81 code, space excluded (the printers skip it)."""
    cs = set('0123456789.>')       # '>': F10's market cursor
    for p in PAIRS:
        cs |= set(p)
    for _, t in TOKENS:
        cs |= set(re.sub(r'\{\w+\}|\[\w+\]', '', t))
    return sorted((c for c in cs if c != ' '), key=lambda c: ZX[c])


MAXCOL = 64                     # 4x5 font: 64 columns (F9c)


def checklines():
    """Each line of fixed text (token refs expanded, controls counted as 0)
    fits the 64 columns; NL / NL2 start a new line."""
    def flat(t):
        return re.sub(r'\[(\w+)\]', lambda q: flat(TOKENS[NAMES[q.group(1)]][1]), t)
    for n, t in TOKENS:
        for line in re.split(r'\{NL2?\}', flat(t)):
            assert len(re.sub(r'\{\w+\}', '', line)) <= MAXCOL, (n, line)


def fontbytes():
    """(GF0, GIDX for codes GF0..63, 4x5 glyphs x 5 rows).  F9c: one font."""
    g = glyphs()
    gf0 = ZX[g[0]]
    idx = [0] * (64 - gf0)
    sml = []
    for k, c in enumerate(g):
        idx[ZX[c] - gf0] = k
        sml += fontdata.SMALL[c]
    return gf0, idx, sml


def fontrows():
    """S1: the font as MKFNT builds it in FSML: 5 rows per ZX81 code GF0..63
    (blank where there is no glyph)."""
    gf0, idx, sml = fontbytes()
    g = glyphs()
    return [b for c in range(len(idx)) for b in
            (sml[5 * idx[c]:5 * idx[c] + 5] if idx[c] or ZX[g[0]] == gf0 + c else [0] * 5)]


def fontpack():
    """S1: FPACK, a word per code GF0..63: rows r0..r4 (bits 7-5 of each
    row byte) in bits 15-13, 12-10, 9-7, 6-4, 3-1."""
    r = fontrows()
    return [sum((r[5 * c + k] >> 5) << (13 - 3 * k) for k in range(5)) for c in range(len(r) // 5)]


if __name__ == '__main__':
    checklines()
    root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
    L = [';' + '=' * 77,
         '; text.asm - F9 static text: name pairs and recursive tokens.',
         '; GENERATED by tools/mktext.py - edit that, not this file.',
         '; Byte classes: 0-63 char, 64-95 pair, 96-127 control, 128+ token.',
         ';' + '=' * 77, '']
    L.append(f'TEND     equ {END}')
    L.append(f'NTOK     equ {len(TOKENS)}')
    for i, c in enumerate(CTRL):
        L.append(f'CC_{c:6} equ {96 + i}')
    i = 0
    for n, _ in TOKENS:
        if n:
            L.append(f'TK_{n:6} equ {128 + NAMES[n]}')
    L += ['', 'TEXT_START:', 'PAIRS:']
    pb = pairbytes()
    for k in range(0, 64, 16):
        L.append('        db ' + ','.join(str(x) for x in pb[k:k + 16]))
    L.append('TOKTAB:')
    for (n, t), b in zip(TOKENS, table()):
        L.append(f'; {128 + TOKENS.index((n, t))}: {t}')
        for k in range(0, len(b), 16):
            L.append('        db ' + ','.join(str(x) for x in b[k:k + 16]))
    L += ['TEXT_END:', '']
    gf0 = fontbytes()[0]
    fp = fontpack()
    L += [f'; F9c font (4x5 only): {len(glyphs())} glyphs ({"".join(glyphs())}), space skipped',
          f'GF0      equ {gf0}', 'FONT_START:',
          'FPACK:                  ; S1: a word per ZX81 code GF0..63, rows r0..r4 in',
          '                        ; bits 15-13 .. 3-1 (MKFNT builds FSML from it)']
    for k in range(0, len(fp), 8):
        L.append('        dw ' + ','.join(f'${x:04X}' for x in fp[k:k + 8]))
    L += ['FONT_END:', '']
    open(os.path.join(root, 'src', 'text.asm'), 'w').write('\n'.join(L))
    n = 64 + sum(len(b) for b in table())
    print(f'src/text.asm: {len(TOKENS)} tokens, {n} bytes; font {2 * len(fontpack())} bytes')
