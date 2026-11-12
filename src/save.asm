;=============================================================================
; save.asm - F13: save and load the commander
;
; The ZX81 way: data travels with the program.  The commander slot CMDR
; (CMSZ bytes) is part of the .P itself, between the end of VARS and E_LINE
; (main.asm), so SAVE writes the whole game with the commander in it and
; LOADing that file brings it back.  Docked menu (F12's keys 1..5, plus):
;   6 SAVE  the commander block $B840-$B89F (MKTWS, HYPWS, CMDRX), the
;           current system and a "saved" mark are copied into CMDR, then the
;           program is saved as JAMESON: ZXpand overlay ROM present (its API
;           at $1FF2-$1FFF; the internal ROM has the font's blank top row of
;           "Z" at $1FF8): API_FILEOP save ">JAMESON" (">": overwrite) to the
;           SD card as JAMESON.P; else the ROM's own tape SAVE from its leader
;           (HEADER, $02FF: name "JAMESON", then $4009..E_LINE).  NXTLIN is
;           set to line 2 first, so the saved file autoruns as the game does,
;           and CDFLAG to FAST now / SLOW wanted (as the ROM's SET-FAST, and as
;           the .P has it, so the ROM restarts the display after LOADing it).
;           BREAK (SPACE) during a tape save: the ROM's error return goes
;           through ERR_SP, which points at CMBRK: back to the docked menu.
;   7 LOAD  the commander in CMDR, if one was saved (the file loaded, or the
;           last save in this session, e.g. after GAME OVER): block copied
;           back, its system made current (SETCUR), then the docked menu.
; New game (CMNEW, from DKINIT: power on or GAME OVER): F11's new commander,
; then the saved one if CMDR holds one, then docked.  So LOAD "JAMESON"
; (SD card or tape) starts with that commander, and GAME OVER brings back the
; last save; 7 does the same from the docked menu.
;
; Entry points (none touch IX, IY or AF')
;   CMKEY    DOCKED's key wait: 6 save, 7 load (neither returns: both end in
;            DOCKED, SP reset); else Z = none of 1..5 down, A = keys 1..5
;            (bits 0..4)                                Clobbers A, BC
;   CMREL    Z = keys 1..0 all up (both rows read at once)  Clobbers A
;   CMNEW    DKINIT's new game: HINIT, the saved commander if any, DOCKED
;=============================================================================

SV_ERRSP  equ $4002             ; ROM error: SP from here, then RET
SV_NXTLIN equ $4029
CMBLK     equ MKTWS             ; commander block: MKTWS, HYPWS, CMDRX
CMBSZ     equ 96
CMSZ      equ CMBSZ+2           ; CMDR: block, system, saved mark (main.asm)
        ASSERT HYPWS == MKTWS+64 && HYPWS+8 == $B888 && CMBLK+CMBSZ == $B8A0
ROM_HDR   equ $02FF             ; ROM SAVE after NAME: HL = name, DE = leader
ROM_SLOWF equ $0207             ; ROM SLOW/FAST: display back on (SLOW)
API_FILEOP equ $1FF8            ; ZXpand: DE = name (HBT), A = $FF save

SAVE_START:

CMKEY:  ld a,$EF                ; row 6..0: bit 4 = 6, bit 3 = 7
        in a,($FE)
        bit 4,a
        jr z,CMSAVE
        bit 3,a
        jr z,CMLOAD
        ld a,$F7                ; DOCKED's keys 1..5
        db $01                  ; (LD BC,nn: skips LD A,$E7)
CMREL:  ld a,$E7                ; rows 1..5 and 6..0 at once
        in a,($FE)
        cpl
        and 31
        ret

CMNEW:  call HINIT              ; new commander at Lave, then the saved one
        call CMLOAD             ; (returns only if there is none)
        jp DOCKED

CMLOAD: ld a,(CMDR+CMSZ-1)      ; saved?
        or a
        ret z                   ; no: as if no key (Z)
        ld hl,CMDR
        ld de,CMBLK
        ld bc,CMBSZ
        ldir
        ld a,(hl)               ; its system
        call SETCUR
        jr CMEND

CMSAVE: ld hl,CMBLK             ; block, system, mark into the program
        ld de,CMDR
        ld bc,CMBSZ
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
