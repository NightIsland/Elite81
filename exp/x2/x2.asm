;=============================================================================
; x2.asm - Experiment X2: vertex pipeline variants (not part of the game)
;
; Builds src/ display, maths and gfx unchanged with exp/x2/ship_x2.asm (a
; copy of src/ship.asm with the vertex stage and PROJ switchable) and a
; blueprint in the variant's format.  Raw binary at $4082 for x2.py.
;   -DROT=0  A: baseline (F4c), 9 multiplies per vertex
;   -DROT=1  B: shared products (per-ship table of column x value)
;   -DROT=2  C: left-right symmetric pairs (9 multiplies per pair)
;   -DPRJ=1  D: log/antilog perspective instead of RECIP + PMUL
;   -DPRJ=2  D9: D with 9-bit log tables (q and M to 9 bits; +512 bytes)
;   -DPRJ=3  D10: D9 with M one bit finer (Zc 256..511, s' = s - 1)
;   -DPSH=1  E: B's table pre-shifted and centred (needs ROT=1)
;=============================================================================
        IFNDEF ROT
        DEFINE ROT 0
        ENDIF
        IFNDEF PRJ
        DEFINE PRJ 0
        ENDIF
        IFNDEF PSH
        DEFINE PSH 0
        ENDIF
        ASSERT PSH == 0 || ROT == 1

        INCLUDE "config.asm"

; ---- experiment-only workspace (upper RAM, unallocated in the game map) ----
        IF PRJ >= 2
LOGN    equ 2                   ; D9: log tables over i = 1..511 (q 9 bits)
        ELSE
LOGN    equ 1                   ; D: log tables over i = 1..255
        ENDIF
LOGLO   equ $AC00               ; 256 log2(i): fraction bytes (LOGN pages)
LOGHI   equ LOGLO+LOGN*256      ;   octave bytes
ALOG    equ $B000               ; floor(256 * 2^(f/256)) - 256, f = 0..255
PT      equ $B100               ; B: product entries (6 bytes each)
MARK    equ $B200               ; B: entry marks (by offset)
X2V     equ $B300               ; variables
BGEN    equ X2V
BHDR    equ X2V+1
BENT    equ X2V+3
BCN     equ X2V+5
PSHS    equ X2V+6
YZW     equ X2V+8
AXW     equ X2V+14
LQV     equ X2V+20                ; D: |q| and M for the exact off-screen path
LMV     equ X2V+22

        OUTPUT "build/x2.bin"
        org $4082
X2_START:
        INCLUDE "display.asm"
        INCLUDE "maths.asm"
        INCLUDE "gfx.asm"
        INCLUDE "ship_x2.asm"
        INCLUDE "build/blue.asm"
SHIP    ds 36                   ; harness ship block and boxes
BOXA    ds 4
BOXB    ds 4
X2_END:
        ASSERT X2_END < $7F80
