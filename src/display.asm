;=============================================================================
; display.asm - F1: WRX hi-res display and keyboard
;
; WRX handler hooked into the ROM's NMI display chain (Wilf Rigter's method,
; timing as proven in Resources/TestRenderer): the ROM's JP (IX) lands in HR,
; which shows NLINES lines of 32 bytes from SHOWBUF at 207 T per line, gives
; the bottom margin back to the ROM, and VSHOOK lets the ROM do VSYNC,
; keyboard and FRAMES before re-arming IX.
;
; Entry points
;   DISPON   switch WRX on at the next frame.       In: -   Out: IX = HR
;                                                   Clobbers: A, HL
;   KEYSCAN  read all 8 keyboard half-rows into KEYS (1 = pressed, bits 0-4)
;            Clobbers: A, BC, HL
;
; Never touch IX, IY or AF' and keep interrupts disabled once DISPON is
; called.  Do not change instruction timing in HR without re-testing.
;=============================================================================

DISPLAY_START:

HR:     ld b,6                  ; left-edge delay
.w:     djnz .w
        ld hl,0                 ; fine tuning (do not change)
        nop
        dec b                   ; Z=0 for RET NZ in HRLINE
        ld hl,(SHOWBUF)         ; 16 T - keep (timing)
        ld de,32
        ld b,NLINES
.line:  ld a,h
        ld i,a
        ld a,l
        call HRLINE+$8000       ; executed in the upper-memory mirror
        add hl,de
        dec b
        jp nz,.line
        ld ix,VSHOOK            ; bottom margin, then VSHOOK
        ld a,(SV_MARGIN)
        add a,(192-NLINES)/2    ; window centred: same total line count
        ld c,a
        and a                   ; Z=0 -> SLOW path in ROM
        jp ROM_D3BOT

VSHOOK: call ROM_DISP1          ; VSYNC, keyboard, FRAMES, top margin
        halt                    ; sync to an NMI so the next edit is safe
        ex af,af'               ; A' = NMI line counter (counts up to 0)
        sub (192-NLINES)/2      ; extra blank lines above the window
        ex af,af'
        ld ix,HR
        jp ROM_POPRT

HRLINE: ld r,a                  ; R = low byte of line address
        ds 32,0                 ; 32 "NOPs" -> 256 pixels from I:R
        ret nz                  ; 11 T, keeps 207 T per line

SHOWBUF dw SCREEN               ; buffer shown (page-aligned); see FLIP

DISPON: ld hl,SV_FRAMES+1       ; keep FRAMES bit 15 set (avoids ROM PAUSE path)
        set 7,(hl)
        ld hl,SV_FRAMES
        ld a,(hl)
.sync:  cp (hl)                 ; wait for a new frame: ROM is then in the
        jr z,.sync              ; top margin with IX = $0281
        ld ix,HR
        ret

KEYSCAN:
        ld hl,KEYS
        ld bc,$FEFE             ; B = half-row select, C = port $FE
.r:     in a,(c)
        cpl
        and $1F
        ld (hl),a
        inc hl
        rlc b                   ; $FE,$FD,...,$7F then carry clear
        jr c,.r
        ret

; half-rows in order: SHIFT Z X C V / A S D F G / Q W E R T / 1 2 3 4 5 /
;                     0 9 8 7 6 / P O I U Y / ENTER L K J H / SPACE . M N B
KEYS    ds 8

DISPLAY_END:
