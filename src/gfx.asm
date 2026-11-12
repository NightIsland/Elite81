;=============================================================================
; gfx.asm - F2/F2b: pixels, lines, clipping, spans, box clear, text
;
; Drawing mode (PLOT, LINE, LINE16, HSPAN): ink (default), paper or EOR,
; chosen by GMODE, which patches opcodes so the inner loops cost nothing.
; Polarity (INVERT) is resolved here: callers pass GM_INK / GM_PAPER /
; GM_EOR and never test INVERT.  Text is always EOR.  Screen = 256 x NLINES,
; 32 bytes per line, bit 7 = leftmost pixel, page-aligned at DRAWBUF*256.
;
; DRAWBUF  1-byte variable: high byte of the buffer being drawn (initially
;          SCREEN>>8).  All drawing goes through ADDR, which reads it; it is
;          ADDR's own operand byte (SMC), so swapping buffers is
;          "ld a,hi / ld (DRAWBUF),a" and costs ADDR nothing.
;
; Entry points (none touch IX, IY or AF')
;   GMODE    A = GM_INK / GM_PAPER / GM_EOR: mode until changed.  Clobbers A
;   ADDR     B = x, C = y           -> HL = screen byte.     Clobbers A
;   PLOT     pixel B = x, C = y.                        Clobbers A, DE, HL
;   LINE     line (B,C)-(D,E), 8-bit screen coords, both ends drawn.
;            Same pixels whichever end comes first (Bresenham as gen.py).
;            x-major lines collect pixels per byte.  Clobbers A, BC, DE, HL
;   CLIP     clip the 16-bit signed line CX0,CY0-CX1,CY1 (words, inputs in
;            -16384..16383) to x 0-255, y 0-VIEWH-1.
;            Out: Carry = nothing visible; else NC and B,C-D,E = clipped
;            ends (endpoints may come back swapped).  CX0..CY1 are changed,
;            OX0..OY1 are work space.
;            Clobbers A, BC, DE, HL
;   LINE16   CLIP then LINE.                                 Clobbers all
;   HSPAN    span x B..D (any order) on line C.        Clobbers A,BC,DE,HL
;   CLRBOX   fill bytes x B..D (pixels, B <= D; whole bytes) by lines C..E
;            (C <= E) with paper; nothing outside them.  Clobbers A,BC,DE,HL
;   CLRLINES fill A lines (A >= 1) from line C with paper.  Same clobbers
;   CLRALL   CLRLINES of the whole screen; CLRVW of the view (S1)
;   PCHAR    EOR ROM-font char A at byte address HL (0-63; +128 inverse),
;            HL advances one column.                     Clobbers A, BC, DE
;   PSTR     PCHAR the string at DE (ends $FF) from HL.  Clobbers A,BC,DE,HL
;   Text addresses: ld b,column*8 / ld c,pixel line / call ADDR.
;
; Clipping moves an outside end to each boundary it crosses with an exact
; rounded intersection (own 16x16 multiply, 32/16 divide).  The same input
; always gives the same pixels.
;=============================================================================

; Mode opcodes (polarity resolved here; callers never test INVERT)
        IF INVERT
GM_INK   equ $A6                ; AND (HL): ink = clear bits
GM_PAPER equ $B6                ; OR (HL)
CPL_INK  equ $2F
        ELSE
GM_INK   equ $B6                ; OR (HL): ink = set bits
GM_PAPER equ $A6                ; AND (HL)
CPL_INK  equ $00
        ENDIF
GM_EOR   equ $AE                ; XOR (HL)
JRY_INK  equ $30 ^ (CPL_INK & 8)

GFX_START:

ADDR:   ld a,c                  ; y = abcdefgh -> fghabcde
        rrca
        rrca
        rrca
        ld h,a
        and $E0
        ld l,a                  ; L = y*32 low
        xor h                   ; A = y>>3
ADDRHI: add a,SCREEN>>8         ; SMC: operand is DRAWBUF
        ld h,a
        ld a,b
        rrca
        rrca
        rrca
        and 31
        or l
        ld l,a
        ret

PLOT:   call ADDR
        ld a,b
        and 7
        add a,PIXTAB&255
        ld e,a
        ld d,PIXTAB>>8
        ld a,(de)
        jp APPLY

; FLUSH: apply the accumulated bits D to (HL), D = 0.  APPLY: A = bits.
FLUSH:  ld a,d
        ld d,0
APPLY:
CPL1:   db CPL_INK              ; SMC: CPL for an AND mode, else NOP
OPM1:   db GM_INK               ; SMC: OR / AND / XOR (HL)
        ld (hl),a
        ret

;---- GMODE ------------------------------------------------------------------
; A = GM_INK, GM_PAPER or GM_EOR: drawing mode for PLOT, LINE, LINE16, HSPAN
; until changed (default ink).  Patches the opcodes below.  Clobbers A
GMODE:  ld (OPM1),a
        ld (OPM2),a
        ld (OPM3),a
        ld (OPM4),a
        sub 5                   ; (HL) op -> C op
        ld (OPC2),a
        cp $A1                  ; AND C?
        ld a,0
        jr nz,.c
        ld a,$2F                ; CPL: AND modes use an inverted mask
.c:     ld (CPL1),a
        ld (CPL2),a
        ld (CPL3),a
        ld (CPL4),a
        ld (CPL5),a
        and 8                   ; inverted mask also flips the byte-wrap test
        xor $30
        ld (JRY),a
        ret

;---- LINE16 / LINE ----------------------------------------------------------
LINE16: call CLIP
        ret c
LINE:   ld a,d
        sub b
        jr nc,.ord
        push bc                 ; swap ends so x0 <= x1
        push de
        pop bc
        pop de
        neg
.ord:   ld d,a                  ; D = dx
        ld a,e
        sub c
        ld hl,$24C6             ; y down: ADD A,32 / INC H
        jr nc,.dn
        neg
        ld hl,$25D6             ; y up:   SUB 32  / DEC H
.dn:    ld e,a                  ; E = |dy|
        ld a,l
        ld (YS),a               ; SMC step direction
        ld (FYS),a
        ld a,h
        ld (YSH),a
        ld (FYH),a
        call ADDR
        ld a,b
        and 7
        ld b,a                  ; B = x0 & 7
        ld a,d
        cp e
        jr c,YMAJ
        ld a,b                  ; ---- x-major: dx >= dy
        add a,a
        add a,a
        add a,a
        add a,FBIT&255          ; SMC entry: block for the first pixel's bit
        ld (.fj+1),a
        ld a,FBIT>>8
        adc a,0
        ld (.fj+2),a
        ld a,d
        ld (FDX+1),a            ; SMC dx
        ld bc,FLUSH             ; the last pixel's RET Z flushes and returns
        push bc
        ld b,d
        inc b                   ; dx+1 pixels (dx=255 -> B=0 -> 256)
        srl a                   ; A = err = dx/2, E = dy
        ld d,0                  ; D = bits for the current byte
.fj:    jp FBIT                 ; SMC

YMAJ:   ld a,b                  ; ---- y-major: dy > dx
        add a,PIXTAB&255
        ld c,a
        ld b,PIXTAB>>8
        ld a,(bc)
CPL2:   db CPL_INK              ; SMC
        ld c,a                  ; C = pixel mask (inverted for AND modes)
        ld a,e
        ld (YADD+1),a
        ld b,a
        inc b
        srl a
        ld e,a                  ; E = err = dy/2, D = dx
YLOOP:  ld a,(hl)               ; 72 T per pixel, 95 T with an x step
OPC2:   db GM_INK-5             ; SMC
        ld (hl),a
        ld a,l
YS:     add a,32                ; SMC ADD/SUB
        ld l,a
        jr c,YSH
YL1:    ld a,e
        sub d
        jr c,YX
        ld e,a
        djnz YLOOP
        ret
YSH:    inc h                   ; SMC INC/DEC
        jr YL1
YX:
YADD:   add a,0                 ; SMC dy
        ld e,a
        rrc c
JRY:    db JRY_INK,YNB-JRY-2    ; SMC: JR NC / JR C (no wrap: skip INC L)
        inc l
YNB:    djnz YLOOP
        ret

; x-major loop: one 8-byte block per bit, pixels collected in D and
; stored once per byte or when y steps.  A = err, E = dy, B = count.
; 31 T per pixel + 51 T per byte; a y step adds 88 T.
FBIT:
        REPT 8,k
        set 7-k,d
        sub e
        call c,FYSTEP
        dec b
        ret z
        ENDR
        ld c,a                  ; byte done: store it
        ld a,d
CPL3:   db CPL_INK              ; SMC
OPM2:   db GM_INK               ; SMC
        ld (hl),a
        ld a,c
        ld d,0
        inc l
        jp FBIT

FYSTEP:
FDX:    add a,0                 ; SMC dx: err += dx
        ld c,a
        ld a,d                  ; store this byte's pixels
CPL4:   db CPL_INK              ; SMC
OPM3:   db GM_INK               ; SMC
        ld (hl),a
        ld d,0
        ld a,l
FYS:    add a,32                ; SMC ADD/SUB
        ld l,a
        jr nc,FYN
FYH:    inc h                   ; SMC INC/DEC
FYN:    ld a,c
        ret

;---- CLIP -------------------------------------------------------------------
CLIP:   ld hl,CX0               ; keep the original line: every crossing is
        ld de,OX0               ; computed from it, never from a clipped end
        ld bc,8
        ldir
.loop:  ld hl,(CX0)
        ld de,(CY0)
        call OUTC
        ld b,a                  ; B = code(P0)
        ld hl,(CX1)
        ld de,(CY1)
        call OUTC               ; A = C = code(P1)
        or b
        jr z,.in
        ld a,c
        and b
        scf
        ret nz                  ; both outside one edge: reject
        ld a,b
        or a
        jr nz,.out
        ld hl,CX0               ; P0 inside: swap so P0 is the outside end
        ld de,CX1
        ld b,4
        call SWAPB
        jr .loop
.out:   neg                     ; A = lowest set bit of code(P0) = edge
        and b
        ld hl,0                 ; boundary: 0, 255, 0 or VIEWH-1
        cp 2
        jr nz,.b1
        ld l,255
.b1:    cp 8
        jr nz,.b2
        ld l,VIEWH-1
.b2:    ld (.bnd+1),hl          ; SMC
        cp 4                    ; Carry = x edge: clip with x and y exchanged
        push af
        call c,SWAPXY
        call .edge
        pop af
        call c,SWAPXY
        jr .loop
.in:    ld a,(CX0)              ; NC from OR
        ld b,a
        ld a,(CY0)
        ld c,a
        ld a,(CX1)
        ld d,a
        ld a,(CY1)
        ld e,a
        ret

; .edge: move P0 to where the original line crosses y = boundary:
;   x0 = ox0 + round((ox1-ox0) * (b-oy0) / (oy1-oy0)),  y0 = b
.edge:  ld hl,(OY1)
        ld de,(OY0)
        or a
        sbc hl,de
        call CABS
        push hl                 ; |d| = |y1-y0|
.bnd:   ld hl,0                 ; SMC boundary
        push hl
        or a
        sbc hl,de
        call CABS
        ex de,hl                ; DE = |n| = |b-y0|
        ld hl,(OX1)
        ld bc,(OX0)
        or a
        sbc hl,bc
        call CABS               ; Carry = x1 < x0
        ld b,h
        ld c,l
        pop hl
        ld (CY0),hl             ; y0 = b
        pop hl                  ; |d|
        push af
        push hl
        call CMUL                ; DEHL = |dx| * |n|
        pop bc
        push bc
        srl b                   ; + |d|/2 to round
        rr c
        add hl,bc
        jr nc,.r
        inc de
.r:     pop bc
        ld a,16                 ; DEHL / BC -> HL (quotient fits: |n| <= |d|)
.dv:    add hl,hl
        ex de,hl
        adc hl,hl               ; no carry: remainder < BC < $8000
        sbc hl,bc
        jr nc,.q
        add hl,bc
        jr .nq
.q:     inc e                   ; quotient bit
.nq:    ex de,hl
        dec a
        jr nz,.dv
        pop af
        call c,CNEG
        ld de,(OX0)
        add hl,de
        ld (CX0),hl
        ret

; CMUL: DEHL = BC * DE (unsigned).  Clobbers A
CMUL:   ld hl,0
        ld a,16
.l:     add hl,hl
        rl e
        rl d
        jr nc,.n
        add hl,bc
        jr nc,.n
        inc de
.n:     dec a
        jr nz,.l
        ret

; CABS: HL = |HL|, Carry = it was negative.  CNEG: HL = -HL, Carry set.  A
CABS:   or a
        bit 7,h
        ret z
CNEG:   xor a
        sub l
        ld l,a
        sbc a,a
        sub h
        ld h,a
        scf
        ret

; SWAPXY: exchange x and y of the current and original points.
; SWAPB: swap B bytes at (HL) and (DE)
SWAPXY: ld hl,CX0
        ld de,CY0
.l:     ld b,2
        call SWAPB
        inc hl
        inc hl
        inc de
        inc de
        ld a,l
        cp (OY1+2)&255
        jr nz,.l
        ret
SWAPB:  ld a,(de)
        ld c,(hl)
        ld (hl),a
        ld a,c
        ld (de),a
        inc hl
        inc de
        djnz SWAPB
        ret

; OUTC: HL = x, DE = y -> A = C = outcode
;       bit 0 x<0, bit 1 x>255, bit 2 y<0, bit 3 y>=VIEWH
OUTC:   ld c,0
        bit 7,h
        jr nz,.xl
        inc h
        dec h
        jr z,.y
        set 1,c
        jr .y
.xl:    set 0,c
.y:     bit 7,d
        jr nz,.yt
        inc d
        dec d
        jr nz,.yb
        ld a,e
        cp VIEWH
        jr c,.r
.yb:    set 3,c
        jr .r
.yt:    set 2,c
.r:     ld a,c
        ret

;---- HSPAN ------------------------------------------------------------------
HSPAN:  ld a,d
        cp b
        jr nc,.o
        ld d,b                  ; order so B <= D
        ld b,a
.o:     call ADDR               ; HL = byte of x0
        ld a,l
        and 31
        ld e,a
        ld a,d
        rrca
        rrca
        rrca
        and 31
        sub e
        ld c,a                  ; C = bytes after the first
        ld a,d
        and 7
        add a,(LMASK+1)&255
        ld e,a
        ld d,LMASK>>8
        ld a,(de)
        cpl
        ld e,a                  ; right mask
        ld a,b
        and 7
        add a,LMASK&255
        ld b,e
        ld e,a
        ld a,(de)               ; A = left mask, D = right mask
        ld d,b
        dec c                   ; C = middle bytes
        jp m,HSONE
        call APPLY              ; first byte
        ld b,c
        inc b
        jr HSM
HSF:    inc l                   ; middle bytes: APPLY inline (F7)
        ld a,$FF
CPL5:   db CPL_INK              ; SMC
OPM4:   db GM_INK               ; SMC
        ld (hl),a
HSM:    djnz HSF
        inc l
        ld a,d                  ; last byte
        jp APPLY
HSONE:  and d                   ; one byte: both masks
        jp APPLY

;---- CLRLINES / CLRBOX --------------------------------------------------------
; S1: CLRVW = CLRLINES 0, VIEWH (the view); CLRALL = CLRLINES 0, NLINES
CLRVW:  ld a,VIEWH
        jr CLRTOP
CLRALL: ld a,NLINES
CLRTOP: ld c,0
CLRLINES:
        add a,c                 ; -> CLRBOX 0,255, C, C+A-1
        dec a
        ld e,a
        ld b,0
        ld d,255

CLRBOX: call ADDR               ; HL = top-left byte
        ld a,e
        sub c
        inc a
        ld b,a                  ; B = rows
        ld a,d
        rrca
        rrca
        rrca
        and 31
        ld d,a                  ; last byte column
        ld a,l
        and 31
        sub d                   ; 1 - width
        add a,31
        ld e,a                  ; E = 32 - width: row step after the run
        add a,a
        add a,CLRUN&255         ; SMC: enter the run (32-width)*2 bytes in
        ld (.ent+1),a
        ld a,CLRUN>>8
        adc a,0
        ld (.ent+2),a
        ld c,BG
.ent:   jp CLRUN                ; SMC
CLRUN:  REPT 31
        ld (hl),c
        inc l
        ENDR
        ld (hl),c
        inc hl                  ; may leave a page when the row is full width
        ld a,l
        add a,e
        ld l,a
        jr nc,.n
        inc h
.n:     djnz CLRBOX.ent
        ret

;---- text -------------------------------------------------------------------
PSTR:   ld a,(de)
        cp $FF
        ret z
        push de
        call PCHAR
        pop de
        inc de
        jr PSTR

PCHAR:  ld c,0
        add a,a                 ; bit 7 (inverse) -> carry
        jr nc,.n
        dec c                   ; C = $FF: invert glyph
.n:     push hl
        add a,$80               ; DE = $1E00 + code*8 = ($0780 + 2*code) * 4
        ld l,a
        ld h,$07
        add hl,hl
        add hl,hl
        ex de,hl
        pop hl
        push hl
        ld b,8
.r:     ld a,(de)
        xor c
        xor (hl)
        ld (hl),a
        inc de
        ld a,l
        add a,32
        ld l,a
        jr nc,.s
        inc h
.s:     djnz .r
        pop hl
        inc hl
        ret

;---- data -------------------------------------------------------------------
DRAWBUF equ ADDRHI+1            ; see header
PIXTAB  db $80,$40,$20,$10,$08,$04,$02,$01
LMASK   db $FF,$7F,$3F,$1F,$0F,$07,$03,$01,$00
        ASSERT (PIXTAB>>8) == ((LMASK+8)>>8)
        ASSERT ROM_FONT == $1E00
CX0     dw 0                    ; CLIP input / work
CY0     dw 0
CX1     dw 0
CY1     dw 0
OX0     dw 0                    ; CLIP: the original line
OY0     dw 0
OX1     dw 0
OY1     dw 0
        ASSERT (CX0>>8) == ((OY1+2)>>8)

GFX_END:
