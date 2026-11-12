;=============================================================================
; save.asm - F13: save and load the commander
;
; The ZX81 way: data travels with the program.  The commander slot CMDR
; (CMSZ bytes) is part of the .P itself, between the end of VARS and E_LINE
; (main.asm), so SAVE writes the whole game with the commander in it and
; LOADing that file brings it back.  Docked (P2e: hyper.asm's dispatcher):
;   S SAVE  the commander (S1: only what the game doesn't rebuild: MFLUCT,
;           CASH, CARGO; FUEL and CMDRX), the current system and a "saved"
;           mark are copied into CMDR, then the
;           program is saved as JAMESON: ZXpand overlay ROM present (its API
;           at $1FF2-$1FFF; the internal ROM has the font's blank top row of
;           "Z" at $1FF8): API_FILEOP save ">JAMESON" (">": overwrite) to the
;           SD card as JAMESON.P; else the ROM's own tape SAVE from its leader
;           (HEADER, $02FF: name "JAMESON", then $4009..E_LINE).  NXTLIN is
;           set to line 2 first, so the saved file autoruns as the game does,
;           and CDFLAG to FAST now / SLOW wanted (as the ROM's SET-FAST, and as
;           the .P has it, so the ROM restarts the display after LOADing it).
;           BREAK (SPACE) during a tape save: the ROM's error return goes
;           through ERR_SP, which points at CMBRK: back to DOCKED.
; New game (CMNEW, from DKINIT: power on or GAME OVER): F11's new commander,
; then the saved one if CMDR holds one (CMLOAD: the two pieces copied back,
; its system made current, its market rebuilt from the saved MFLUCT, the
; chart's target here; the market cursor and keys and the chart cursor are
; the new game's), then docked.  So LOAD "JAMESON" (SD card or tape) starts
; with that commander, and GAME OVER brings back the last save.  (P2e: the
; LOAD key, 7, is gone: this auto-load does it.)
;
; Entry points (none touch IX, IY or AF')
;   CMSAVE   S (docked): save, then DOCKED (SP reset)
;   CMNEW    DKINIT's new game: HINIT, the saved commander if any, DOCKED
;=============================================================================

SV_ERRSP  equ $4002             ; ROM error: SP from here, then RET
SV_NXTLIN equ $4029
CMB1      equ MKTWS             ; S1: the commander, two pieces: MFLUCT,
CMB1SZ    equ 22                ; CASH, CARGO (MKT, the cursor and keys
CMB2      equ FUEL              ; are rebuilt), then FUEL and CMDRX (HCP,
CMB2SZ    equ 2+CMDRXSZ         ; HTX, HDST are not saved)
CMSZ      equ CMB1SZ+CMB2SZ+2   ; CMDR: pieces, system, saved mark (main.asm)
        ASSERT MKT == CMB1+CMB1SZ && FUEL+2 == CMDRX
ROM_HDR   equ $02FF             ; ROM SAVE after NAME: HL = name, DE = leader
ROM_SLOWF equ $0207             ; ROM SLOW/FAST: display back on (SLOW)
API_FILEOP equ $1FF8            ; ZXpand: DE = name (HBT), A = $FF save

SAVE_START:

CMNEW:  call HINIT              ; new commander at Lave, then the saved one
        call CMLOAD             ; (returns only if there is none)
        jp DOCKED

CMLOAD: ld a,(CMDR+CMSZ-1)      ; saved?
        or a
        ret z                   ; no: as if no key (Z)
        ld hl,CMDR
        ld de,CMB1
        ld bc,CMB1SZ
        ldir
        ld de,CMB2              ; (B = 0)
        ld c,CMB2SZ
        ldir
        ld a,(hl)               ; its system, its market (MFLUCT kept: the
        call SETCUR             ; saved prices), the target here
        call MKMKT
        ld hl,(CURX)
        ld (HTX),hl
        jr CMEND

CMSAVE: ld hl,CMB1              ; pieces, system, mark into the program
        ld de,CMDR
        ld bc,CMB1SZ
        ldir
        ld hl,CMB2              ; (B = 0)
        ld c,CMB2SZ
        ldir
        ld a,(CURSYS)
        ld (de),a
        inc de
        ld a,1
        ld (de),a
        ld hl,LINE2             ; the saved game autoruns line 2
        ld (SV_NXTLIN),hl
        ld sp,STACKTOP          ; ROM error (BREAK): back through CMBRK
        ld hl,CMBRK             ; (any error: its RET ends at STACKTOP)
        push hl
        ld (SV_ERRSP),sp
.fast:  halt                    ; FAST (ROM SET-FAST): sync to an NMI, then
        out ($FD),a             ; NMIs off
        ld (iy+$3B),$40         ; CDFLAG: FAST, SLOW wanted
        ld de,CMNAME
        ld a,(API_FILEOP)       ; ZXpand overlay ROM?
        or a
        jr z,.tape
        ld a,$FF                ; save JAMESON.P on the SD card
        call API_FILEOP
        call ROM_SLOWF
        jr CMEND
.tape:  ex de,hl                ; tape: ROM SAVE from its leader, then
        inc hl                  ; SLOW/FAST (display back on)
        ld de,$12CB
        call ROM_HDR
CMBRK:
CMEND:  ld sp,STACKTOP-2        ; (DOCKED's depth from FLY: call DKINIT)
        jp DOCKED

; ZX81 characters, last one + 128 (HBT): ">JAMESON" for the ZXpand API
; (overwrite), "JAMESON" (from +1) for the tape
CMNAME  db 18,47,38,50,42,56,52,51+128

SAVE_END:
