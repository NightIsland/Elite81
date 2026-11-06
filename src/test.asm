;=============================================================================
; test.asm - F1 test card (not part of the game; excluded from size budgets)
;
; Shows: a frame round the whole window (all lines and both edges visible),
; an X on the right (pixel aspect), the line count, free T-states per frame
; measured with WRX running, and live key bars for all 40 keys.
;
; Entry points
;   INIT      program start (never returns)
;   TESTCARD  draw the static card into SCREEN   Clobbers: all but IX, IY
;   MEASURE   Out: DE = free T-states per frame (counted over 29 frames)
;=============================================================================

TEST_START:

INIT:   di
        ld sp,STACKTOP
        call MKSQ
        call TESTCARD
        call DISPON
        call MEASURE
        ld hl,SCREEN+44*32+12
        call PNUM
.loop:  call KEYSCAN
        call SHOWKEYS
        jr .loop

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

; PLOT: XOR pixel at B = x, C = y.  Clobbers A, E, HL
PLOT:   ld l,c
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        ld a,b
        rrca
        rrca
        rrca
        and 31
        or l
        ld l,a
        ld a,h
        add a,SCREEN>>8
        ld h,a
        ld a,b
        and 7
        ld e,a
        ld a,$80
        jr z,.p
.sh:    rrca
        dec e
        jr nz,.sh
.p:     xor (hl)
        ld (hl),a
        ret

; PSTR: print ZX81-coded string at DE ($FF end) to byte address HL
PSTR:   ld a,(de)
        inc de
        cp $FF
        ret z
        push de
        push hl
        ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        ld de,ROM_FONT
        add hl,de
        ex de,hl                ; DE = glyph
        pop hl
        push hl
        ld b,8
.r:     ld a,(de)
        xor BG
        ld (hl),a
        inc de
        ld a,l
        add a,32
        ld l,a
        jr nc,.n
        inc h
.n:     djnz .r
        pop hl
        inc hl
        pop de
        jr PSTR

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
        jr PSTR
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

TEST_END:
