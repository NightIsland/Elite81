;=============================================================================
; main.asm - ELITE81: .P file layout and module includes
;
; Target : ZX81, 16K RAM, WRX hi-res (see docs/ARCHITECTURE.md)
; Build  : tools/build.sh   ->  build/elite81.p, .sym, .lst
;
; The whole program lives in the REM of BASIC line 1 (from 16514 = $4082);
; line 2 is RAND USR 16514 and the .P autoruns it.  D_FILE is collapsed
; (25 x NEWLINE) because WRX never shows it.
;
; Reserved while WRX runs: IX (display vector), IY (= $4000), AF' (NMI line
; counter).  Interrupts stay disabled.
;=============================================================================

        INCLUDE "config.asm"
        OUTPUT  "build/elite81.p"

;---- system variables from $4009 (saved in the .P) --------------------------
        org $4009
        db 0                    ; VERSN
        dw 2                    ; E_PPC
        dw DFILE                ; D_FILE
        dw DFILE+1              ; DF_CC
        dw VARSA                ; VARS
        dw 0                    ; DEST
        dw ELINE                ; E_LINE
        dw ELINE-1              ; CH_ADD
        dw 0                    ; X_PTR
        dw ELINE+5              ; STKBOT
        dw ELINE+5              ; STKEND
        db 0                    ; BERG
        dw $405D                ; MEM
        db 0                    ; spare
        db 2                    ; DF_SZ
        dw 2                    ; S_TOP
        dw $FFFF                ; LAST_K
        db 0                    ; DEBOUNCE
        db 55                   ; MARGIN (PAL)
        dw LINE2                ; NXTLIN -> autorun line 2
        dw 0                    ; OLDPPC
        db 0                    ; FLAGX
        dw 0                    ; STRLEN
        dw $0C8D                ; T_ADDR
        dw 0                    ; SEED
        dw $FFFF                ; FRAMES
        dw 0                    ; COORDS
        db $BC                  ; PR_CC
        dw $1821                ; S_POSN
        db $40                  ; CDFLAG (SLOW)
        ds 32,0                 ; PRBUFF
        db $76
        ds 30,0                 ; MEMBOT
        dw 0

;---- line 1: REM <program> --------------------------------------------------
LINE1   db 0,1
        dw L1END-L1TXT
L1TXT   db $EA                  ; REM
        ASSERT $ == $4082

MAIN_START:
START:  jp INIT
MAIN_END:

        INCLUDE "display.asm"
        INCLUDE "maths.asm"
        INCLUDE "gfx.asm"
        INCLUDE "test.asm"      ; test card - replaced by the game later

        db $76                  ; end of REM line
L1END:

;---- line 2: RAND USR 16514 -------------------------------------------------
LINE2   db 0,2
        dw L2END-L2TXT
L2TXT   db $F9,$D4,$1D,$22,$21,$1D,$20,$7E,$8F,$01,$04,$00,$00,$76
L2END:

DFILE   db $76                  ; collapsed display file
        ds 24,$76
VARSA   db $80
ELINE:

;---- memory map checks ------------------------------------------------------
FREE_LO  equ ELINE+5+32         ; ROM calculator stack margin above E_LINE
FREE_HI  equ SQLO               ; maths tables sit below the stack
        ASSERT FREE_LO <= FREE_HI
        ASSERT (SCREEN & $FF) == 0
