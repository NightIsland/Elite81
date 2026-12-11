;=============================================================================
; main.asm - ELITE81: .P file layout and module includes
;
; Target : ZX81, 32K RAM, WRX hi-res (see docs/ARCHITECTURE.md)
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
        IFDEF BUILD_INTRO
        IFDEF INTRO_B
        OUTPUT  "build/intro_b.p"       ; tools/build.sh: X5 title, layout B (the drawing)
        ELSE
        OUTPUT  "build/intro.p"         ; tools/build.sh: X5 title program
        ENDIF
        ELSE
        IFDEF BUILD_CARD
        OUTPUT  "build/card.p"          ; tools/build.sh: F2 test card build
        ELSE
        IFDEF BUILD_DEMO
        OUTPUT  "build/demo.p"          ; tools/build.sh: M1 demo build
        ELSE
        IFDEF BUILD_GAL
        OUTPUT  "build/galaxy.p"        ; tools/build.sh: F9 galaxy viewer
        ELSE
        IFDEF BUILD_TEST
        OUTPUT  "build/test.p"          ; what the tests load: the game, as elite81.p, plus
                                        ; test.asm and demo.asm at $C000 in build/test_ext.bin (T1)
        ELSE
        OUTPUT  "build/elite81.p"       ; the game alone (sizes and free RAM are measured on this)
        ENDIF
        ENDIF
        ENDIF
        ENDIF
        ENDIF
; test.asm (card, viewers, KEYSCAN) and demo.asm (M1) are left out of the
; game build (architect, 11 Nov): they cost ~1.2K below $8000.  In the test
; build (T1) they are assembled at TEST_EXT = $C000 into build/test_ext.bin,
; which tools/z81.py loads beside test.p: test-only code then takes no room
; from the game, and test.p's game bytes are elite81.p's.  (Harness only: a
; ZX81 has no RAM there, and code above $8000 couldn't run anyway.)
        IFDEF BUILD_CARD
        DEFINE WITH_TEST
        ENDIF
        IFDEF BUILD_GAL
        DEFINE WITH_TEST
        ENDIF
        IFDEF BUILD_DEMO
        DEFINE WITH_DEMO
        ENDIF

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
START:
        IFDEF BUILD_INTRO
        jp INTRO                ; X5: title, then LOAD "ELITE81" (intro.asm)
        ELSE
        IFDEF BUILD_CARD
        jp INIT                 ; F2 test card (test.asm)
        ELSE
        IFDEF BUILD_DEMO
        jp DEMO                 ; M1: spinning Cobra (demo.asm)
        ELSE
        IFDEF BUILD_GAL
        jp GVIEW                ; F9: chart and data screens (test.asm)
        ELSE
        jp FLY                  ; M2: flight (flight.asm)
        ENDIF
        ENDIF
        ENDIF
        ENDIF
MAIN_END:

        IFDEF BUILD_INTRO       ; X5: a separate program, intro.p (not size-checked)
        INCLUDE "display.asm"
        INCLUDE "maths.asm"
        INCLUDE "gfx.asm"
        INCLUDE "ship.asm"
        INCLUDE "demo.asm"      ; SHIP, ORIENT, ADVANCE
        INCLUDE "intro.asm"
        INCLUDE "blueprints.asm"
        INCLUDE "text.asm"      ; FPACK (the 4x5 font)
        ELSE
        INCLUDE "display.asm"
        INCLUDE "maths.asm"
        INCLUDE "gfx.asm"
        INCLUDE "ship.asm"
        INCLUDE "flight.asm"
        INCLUDE "planet.asm"
        INCLUDE "dash.asm"
        INCLUDE "combat.asm"
        INCLUDE "galaxy.asm"
        INCLUDE "market.asm"
        INCLUDE "hyper.asm"
        INCLUDE "dock.asm"
        INCLUDE "save.asm"
        INCLUDE "shop.asm"      ; F15 equipment shop
        IFDEF WITH_TEST
        INCLUDE "test.asm"      ; test card and viewers (not in the game build)
        ENDIF
        IFDEF WITH_DEMO
        INCLUDE "demo.asm"      ; M1 demo (not in the game build)
        ENDIF
        INCLUDE "blueprints.asm"
        INCLUDE "text.asm"      ; F9 tokens (tools/mktext.py)
        ENDIF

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
        IFNDEF BUILD_INTRO
CMDR    ds CMSZ,0               ; F13: commander slot (save.asm), saved and
                                ; loaded with the program; E_LINE follows it
        ENDIF
ELINE:

;---- memory map checks ------------------------------------------------------
FREE_LO  equ ELINE+5+32         ; ROM calculator stack margin above E_LINE
FREE_HI  equ SCREEN             ; $8000: code and static data end here (stack in upper RAM)
        ASSERT FREE_LO <= FREE_HI
        IFDEF BUILD_INTRO
        ASSERT FREE_LO <= BGBUF         ; X5: room for the calculator stack (LOAD's NAME)
        ENDIF
        ASSERT (SCREEN & $FF) == 0 && (SCREEN_B & $FF) == 0
        ASSERT SCREEN_B+NLINES*32 <= SQLO
        ASSERT SQHI+$100 <= RECIP && RECIP+$100 <= SHIPWS && SHIPWS+$100 <= $C000
        ASSERT SHIPWS+$100 <= FLYWS && FLYWS+$100 <= DUSTWS && DUSTWS+$100 <= $C000

;---- test build (T1): test card, viewers' code and the M1 demo at $C000 ------
        IFDEF BUILD_TEST
        OUTEND
        OUTPUT  "build/test_ext.bin"
        org $C000
TEST_EXT:
        INCLUDE "test.asm"
        INCLUDE "demo.asm"
        OUTEND
        ENDIF
