;=============================================================================
; test.asm - test cards (not part of the game; excluded from size budgets)
;
; INIT shows the F2 card (below) and spins one spoke: draw, wait a frame,
; redraw = erase.
;
; F1 card (TESTCARD, harness only now) shows: a frame round the whole window (all lines and both edges visible),
; an X on the right (pixel aspect), the line count, free T-states per frame
; measured with WRX running, and live key bars for all 40 keys.
;
; Entry points
;   INIT      program start (never returns)
;   TESTCARD  F1: draw the static card into SCREEN   Clobbers: all but IX, IY
;   MEASURE   F1: Out: DE = free T-states per frame (counted over 29 frames)
;   CARD      F2: EOR card: frame, 32-spoke star (all octants, alternate
;             spokes reversed), 16-bit lines clipped to the view (two fully
;             outside), span disc, dotted PLOT row, normal and inverse text.
;             Drawing it twice leaves the screen blank.  Clobbers: all but IX,IY
;   CLS       clear the whole screen to BG               Clobbers: A, BC, DE, HL
;=============================================================================

TEST_START:

INIT:   di
        ld sp,STACKTOP
        call MKSQ               ; F3 tables (the game's INIT must do this too)
        call CLS
        call CARD
        call DISPON
        ld c,0
.spin:  push bc
        call SPOKE
        ld hl,SV_FRAMES
        ld a,(hl)
.w:     cp (hl)
        jr z,.w
        pop bc
        push bc
        call SPOKE              ; erase
        pop bc
        inc c
        jr .spin

; SPOKE: C = spoke number (any; uses C & 31) from the star centre outward
SPOKE:  ld a,c
        and 31
        add a,a
        add a,a
        ld l,a
        ld h,0
        ld de,STAR
        add hl,de
        ld b,(hl)
        inc hl
        ld c,(hl)
        inc hl
        ld d,(hl)
        inc hl
        ld e,(hl)
        jp LINE


TESTCARD:
        ld hl,SCREEN            ; clear
        ld de,SCREEN+1
        ld bc,NLINES*32-1
        ld (hl),BG
        ldir
        ld hl,SCREEN            ; frame
        ld b,32
.t:     ld (hl),$FF^BG
        inc hl
        djnz .t
        ld b,NLINES-2
        ld de,31
.s:     ld (hl),$80^BG
        add hl,de
        ld (hl),$01^BG
        inc hl
        djnz .s
        ld b,32
.b:     ld (hl),$FF^BG
        inc hl
        djnz .b
        ld c,0                  ; X: (144+i, 20+i) and (247-i, 20+i)
.x:     ld a,c
        add a,144
        ld b,a
        ld a,c
        add a,20
        push bc
        ld c,a
        call PLOT
        pop bc
        push bc
        ld a,247
        sub c
        ld b,a
        ld a,c
        add a,20
        ld c,a
        call PLOT
        pop bc
        inc c
        ld a,c
        cp 104
        jr nz,.x
        ld hl,SCREEN+12*32+4
        ld de,S_TITLE
        call PSTR
        ld hl,SCREEN+28*32+4
        ld de,S_LINES
        call PSTR
        ld hl,SCREEN+28*32+12
        ld de,NLINES
        call PNUM
        ld hl,SCREEN+44*32+4
        ld de,S_FREE
        call PSTR
        ld hl,SCREEN+60*32+4
        ld de,S_KEYS
        jp PSTR

; PLOT and PSTR: now in gfx.asm (F2), same registers

; PNUM: print DE as 5 decimal digits at HL
PNUM:   push hl
        ex de,hl
        ld de,NUMBUF
        ld bc,-10000
        call .d
        ld bc,-1000
        call .d
        ld bc,-100
        call .d
        ld bc,-10
        call .d
        ld a,l
        add a,$1C
        ld (de),a
        inc de
        ld a,$FF
        ld (de),a
        pop hl
        ld de,NUMBUF
        jp PSTR
.d:     ld a,$1C-1
.dl:    inc a
        add hl,bc
        jr c,.dl
        sbc hl,bc
        ld (de),a
        inc de
        ret

; MEASURE: user-code T-states per frame.  The loop is 29 T, counted over
; 29 frames, so DE = T-states per frame directly.
MEASURE:
        ld hl,SV_FRAMES
        ld a,(hl)
.w:     cp (hl)
        jr z,.w
        ld a,(hl)
        sub 29                  ; FRAMES counts down
        ld c,a
        ld de,0
.l:     inc de                  ; 6
        ld a,(hl)               ; 7
        cp c                    ; 4
        jr nz,.l                ; 12
        ret

; KEYSCAN: read all 8 keyboard half-rows into KEYS (1 = pressed, bits 0-4).
; Clobbers A, BC, HL.  (From display.asm, F8b: the game itself uses KEYFR.)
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

; SHOWKEYS: 8 rows x 5 boxes, filled = pressed
SHOWKEYS:
        ld hl,KEYS
        ld de,SCREEN+60*32+12
        ld c,8
.row:   ld a,(hl)
        inc hl
        push hl
        push de
        ld b,5
.k:     rra
        push af
        ld a,$42^BG
        jr nc,.u
        ld a,$7E^BG
.u:     push de
        ex de,hl
        push bc
        ld b,6
        ld de,32
.ln:    ld (hl),a
        add hl,de
        djnz .ln
        pop bc
        pop de
        inc de
        pop af
        djnz .k
        pop de
        ld hl,9*32
        add hl,de
        ex de,hl
        pop hl
        dec c
        jr nz,.row
        ret

; ZX81 character codes: space 0, '0'-'9' = $1C-$25, 'A'-'Z' = $26-$3F
S_TITLE db 'E'-27,'L'-27,'I'-27,'T'-27,'E'-27,'8'-20,'1'-20,0
        db 'W'-27,'R'-27,'X'-27,0,'T'-27,'E'-27,'S'-27,'T'-27,$FF
S_LINES db 'L'-27,'I'-27,'N'-27,'E'-27,'S'-27,$FF
S_FREE  db 'F'-27,'R'-27,'E'-27,'E'-27,0,'T'-27,$FF
S_KEYS  db 'K'-27,'E'-27,'Y'-27,'S'-27,$FF
NUMBUF  ds 6

;---- F2 card -----------------------------------------------------------------
CLS:    ld c,0
        ld a,NLINES
        jp CLRLINES

CARD:   ld a,GM_EOR             ; the card is all EOR (drawn twice = blank)
        call GMODE
        ld bc,0                 ; frame: spans top and bottom, lines at sides
        ld d,255
        call HSPAN
        ld bc,VIEWH-1
        ld d,255
        call HSPAN
        ld bc,1
        ld de,VIEWH-2
        call LINE
        ld bc,$FF01
        ld de,$FF00+VIEWH-2
        call LINE
        ld hl,STAR              ; star
        ld a,32
.s:     push af
        ld b,(hl)
        inc hl
        ld c,(hl)
        inc hl
        ld d,(hl)
        inc hl
        ld e,(hl)
        inc hl
        push hl
        call LINE
        pop hl
        pop af
        dec a
        jr nz,.s
        ld hl,CLIPS             ; clipped 16-bit lines
        ld a,NCLIPS
.c:     push af
        ld de,CX0
        ld bc,8
        ldir
        push hl
        call LINE16
        pop hl
        pop af
        dec a
        jr nz,.c
        ld hl,SUN               ; disc of spans, centre (224,100)
        ld c,100-14
.u:     ld e,(hl)
        inc hl
        push hl
        push bc
        ld a,224
        sub e
        ld b,a
        ld a,224
        add a,e
        ld d,a
        call HSPAN
        pop bc
        pop hl
        inc c
        ld a,c
        cp 100+15
        jr nz,.u
        ld bc,$0478             ; dotted row at y 120
.d:     push bc
        call PLOT
        pop bc
        ld a,b
        add a,3
        ld b,a
        cp 253
        jr c,.d
        ld bc,$1004             ; digits inside the view, column 2, line 4
        call ADDR
        ld de,S_DIG
        call PSTR
        ld bc,$0800+VIEWH+4     ; dashboard: column 1
        call ADDR
        ld de,S_F2TTL
        call PSTR
        ld bc,$B800+VIEWH+4     ; column 23, inverse
        call ADDR
        ld de,S_INV
        jp PSTR

STAR    ; x0,y0,x1,y1 x 32: centre (64,64), radius 8..56, odd spokes reversed
        db 72,64,120,64, 119,53,72,62, 71,61,116,43, 111,33,71,60
        db 70,58,104,24, 95,17,68,57, 67,57,85,12, 75,9,66,56
        db 64,56,64,8, 53,9,62,56, 61,57,43,12, 33,17,60,57
        db 58,58,24,24, 17,33,57,60, 57,61,12,43, 9,53,56,62
        db 56,64,8,64, 9,75,56,66, 57,67,12,85, 17,95,57,68
        db 58,70,24,104, 33,111,60,71, 61,71,43,116, 53,119,62,72
        db 64,72,64,120, 75,119,66,72, 67,71,85,116, 95,111,68,71
        db 70,70,104,104, 111,95,71,68, 71,67,116,85, 119,75,72,66
CLIPS   ; CX0,CY0,CX1,CY1 (16-bit); the last two are fully outside
        dw -3000,20,4000,110
        dw 180,-5000,240,6000
        dw 130,300,300,-40
        dw -100,-100,400,300
        dw 200,60,16000,70
        dw -16000,-16000,16000,16000
        dw -20,140,40,-20
        dw 255,-30,140,200
        dw -50,-50,-10,500
        dw 300,10,260,120
NCLIPS  equ 10
SUN     db 4,6,8,9,10,11,12,13,13,14,14,14,14,14,14,14,14,14,14,14,13,13,12,11,10,9,8,6,4         ; half-widths, lines 86..114
S_DIG   db 28,29,30,31,32,33,34,35,36,37,255
S_F2TTL db 42,49,46,57,42,36,29,0,43,30,0,44,43,61,255
S_INV   db 128,170,180,183,128,185,170,189,185,128,255

        IFDEF BUILD_GAL
; GVIEW: F9/F10 team check (build/galaxy.p).  Chart or data screen of the
; current system; P / O next / previous system (held: repeats), Q chart,
; A data, M market (F10: Q / A cursor, P buy, O sell, SPACE back; the
; market is made afresh at MFLUCT 0 each time, cash and hold are kept).
; Reads the rates KEYFR keeps (VSHOOK, every frame).
GVIEW:  di
        ld sp,STACKTOP
        call MKSQ
        call GINIT
        call MINIT
        call DISPON
.h:     ld c,0
        ld a,NLINES
        call CLRLINES
        ld bc,22                ; help line: column 0, text row 22 (dashboard)
        call TXAT
        ld hl,GVHELP
        call TSTR
        xor a
.m:     ld (GVM),a
.d:     ld a,(GVM)
        or a
        ld a,(CURSYS)
        jr z,.c
        call DATA
        jr .k
.c:     call CHART
.k:     ld hl,FIREL             ; M: market
        ld a,(hl)
        or a
        jr z,.k0
        ld a,(CURSYS)
        call SETCUR
        call MKMKT
        call MARKET
        xor a                   ; M stays latched while held as the market
        ld (FIREL),a            ; opens: clear it after, not before
        jr .h
.k0:    ld a,(KR)               ; roll rate: P +, O -
        or a
        ld a,(CURSYS)
        jr z,.q
        jp m,.o
        inc a
        inc a
.o:     dec a
        call SETCUR
        jr .d
.q:     ld a,(KP)               ; pitch rate: A +, Q -
        or a
        jr z,.k
        ld a,0
        jp m,.m
        inc a
        jr .m
GVM     db 0
GVHELP  db 53,24,52,14,56,62,56,57,42,50,0,54,14,40,45,38,55,57,0,38,14,41,38,57,38,0,50,14,50,48,57,TEND
        ENDIF

TEST_END:
