;=============================================================================
; maths.asm - F3 maths core: multiply, divide, square root, sine
;
; Numbers are two's complement.  Multiplies use quarter squares
;   b*c = q(b+c) - q(b-c),  q(n) = floor(n*n/4)
; from two runtime tables (SQLO/SQHI, built by MKSQ) indexed by a signed byte.
; When b+c or b-c overflows a byte (at most one of them can) the table entry
; for the wrapped index w is corrected by q(w+-256) - q(w) = 128*(128-|w|),
; so MULS is exact over the full -128..127 range.
;
; Entry points                                            Clobbers
;   MKSQ     build SQLO/SQHI (call once at start)         A,C,DE,HL
;   MULS     HL = B*C            signed 8x8               A,C,DE   (B kept)
;   MUL168   A:HL = DE*B         signed 16x8 -> 24        C,DE     (B kept)
;   MUL1616  DE:HL = DE*BC       signed 16x16 -> 32       A,BC
;   DIV16    HL = HL/C, A = rem  unsigned, C <> 0         B
;   DIV8     L = A:L/C, A = rem  unsigned, needs A < C    B,H
;   DIVS     HL = HL/C           HL signed, C unsigned,   A,B
;                                rounds toward zero
;   SQRT     A = floor(sqrt(HL)) unsigned                 B,DE,HL
;   SIN/COS  A = 127*sin(A*2pi/256) (s.7)                 HL
; IX, IY and AF' are never touched.
;=============================================================================

MATHS_START:

;---- MKSQ: q(n) for n = 0..128 stored at n and -n (prototype) ---------------
MKSQ:   ld hl,0                 ; q
        ld c,l                  ; n
.l:     ld d,SQLO>>8
        ld e,c
        ld a,l
        ld (de),a
        inc d
        ld a,h
        ld (de),a
        ld a,c
        neg
        ld e,a
        dec d
        ld a,l
        ld (de),a
        inc d
        ld a,h
        ld (de),a
        ld a,c                  ; q += (n+1)>>1
        inc a
        srl a
        ld e,a
        ld d,0
        add hl,de
        inc c
        ld a,c
        cp 129
        jr nz,.l
        ret

;---- MULS: HL = B*C, signed, full range -------------------------------------
        MACRO SQDIFF            ; HL = q(E) - q(L).  Clobbers A,C,D
        ld d,SQLO>>8
        ld h,d
        ld a,(de)
        sub (hl)
        ld c,a
        inc d
        inc h
        ld a,(de)
        sbc a,(hl)
        ld h,a
        ld l,c
        ENDM
        MACRO SQCOR w           ; A = 128-|w|, then DE = 128*A.  Clobbers A
        ld a,w
        or a
        jp p,.p
        neg
.p:     neg
        add a,128
        srl a
        ld d,a
        ld a,0
        rra
        ld e,a
        ENDM

MULS:   ld a,b
        add a,c
        ld e,a                  ; E = b+c (wrapped)
        ld a,b
        jp pe,.so
        sub c
        ld l,a                  ; L = b-c (wrapped)
        jp pe,.do
        SQDIFF
        ret
.so:    sub c                   ; b+c overflowed: add 128*(128-|E|)
        ld l,a
        SQDIFF
        SQCOR e
        add hl,de
        ret
.do:    ld c,l                  ; b-c overflowed: subtract 128*(128-|L|)
        push bc
        SQDIFF
        pop bc
        SQCOR c
        or a
        sbc hl,de
        ret

;---- MUL168: A:HL = DE*B = 256*(d*b + [e7]*b) + s8(e)*b ---------------------
MUL168: ld c,e
        push de
        call MULS               ; HL = s8(e)*b
        ex (sp),hl              ; stack = low product, HL = x
        ld c,h
        ld a,l
        rla
        sbc a,a
        and b                   ; A = e7 ? b : 0
        push af
        call MULS               ; HL = d*b
        pop af
        ld e,a
        rla
        sbc a,a
        ld d,a
        add hl,de               ; high product
        pop de                  ; low product
        ld a,d
        rla
        sbc a,a
        ld c,a                  ; its sign extension
        ld a,l
        add a,d
        ld d,a
        ld a,h
        adc a,c
        ld h,d
        ld l,e
        ret

;---- MUL1616: DE:HL = DE*BC = 256*x*(yH + [yL7]) + x*s8(yL) -----------------
MUL1616:
        push de
        push bc
        ld b,c
        call MUL168             ; A:HL = x*s8(yL)
        ld (M32),hl
        ld (M32+2),a
        pop bc
        pop de
        push de
        push bc
        call MUL168             ; A:HL = x*yH
        pop bc
        pop de
        rl c
        jr nc,.n
        ld c,a                  ; yL7: A:HL += x (sign-extended)
        ld a,d
        rla
        sbc a,a
        ld b,a
        add hl,de
        ld a,c
        adc a,b
.n:     ld c,a                  ; result = (A:HL << 8) + M32 (sign-extended)
        ld de,(M32+1)
        ld a,d
        rla
        sbc a,a
        ld b,a
        ld a,l
        add a,e
        ld l,a
        ld a,h
        adc a,d
        ld h,a
        ld a,c
        adc a,b
        ld d,a
        ld e,h
        ld h,l
        ld a,(M32)
        ld l,a
        ret
M32     ds 3

;---- DIV16 / DIV8: restoring division, remainder in A -----------------------
DIVS:   bit 7,h                 ; signed dividend
        jr z,DIV16
        call NEGHL
        call DIV16
NEGHL:  xor a
        sub l
        ld l,a
        sbc a,a
        sub h
        ld h,a
        ret

DIV8:   ld h,l                  ; 8 quotient bits from A:L
        ld b,8
        jr DIVL
DIV16:  xor a
        ld b,16
DIVL:   add hl,hl
        rla
        jr c,.o                 ; 9-bit remainder: always >= C
        cp c
        jr c,.n
.o:     sub c
        inc l
.n:     djnz DIVL
        ret

;---- SQRT: A = floor(sqrt(HL)), two bits per step ---------------------------
SQRT:   ld de,$0040
        ld a,l
        ld l,h
        ld h,d
        or a
        ld b,8
.l:     sbc hl,de
        jr nc,.s
        add hl,de
.s:     ccf
        rl d
        add a,a
        adc hl,hl
        add a,a
        adc hl,hl
        djnz .l
        ld a,d
        ret

;---- SIN / COS --------------------------------------------------------------
COS:    add a,64
SIN:    ld hl,SINTAB
        add a,l
        ld l,a
        adc a,h
        sub l
        ld h,a
        ld a,(hl)
        ret

MATHS_END:

;---- static table (budget: F3 static 512) -----------------------------------
MTAB_START:
SINTAB:                         ; round(127*sin(i*2pi/256)), i = 0..255
        db 0,3,6,9,12,16,19,22,25,28,31,34,37,40,43,46
        db 49,51,54,57,60,63,65,68,71,73,76,78,81,83,85,88
        db 90,92,94,96,98,100,102,104,106,107,109,111,112,113,115,116
        db 117,118,120,121,122,122,123,124,125,125,126,126,126,127,127,127
        db 127,127,127,127,126,126,126,125,125,124,123,122,122,121,120,118
        db 117,116,115,113,112,111,109,107,106,104,102,100,98,96,94,92
        db 90,88,85,83,81,78,76,73,71,68,65,63,60,57,54,51
        db 49,46,43,40,37,34,31,28,25,22,19,16,12,9,6,3
        db 0,-3,-6,-9,-12,-16,-19,-22,-25,-28,-31,-34,-37,-40,-43,-46
        db -49,-51,-54,-57,-60,-63,-65,-68,-71,-73,-76,-78,-81,-83,-85,-88
        db -90,-92,-94,-96,-98,-100,-102,-104,-106,-107,-109,-111,-112,-113,-115,-116
        db -117,-118,-120,-121,-122,-122,-123,-124,-125,-125,-126,-126,-126,-127,-127,-127
        db -127,-127,-127,-127,-126,-126,-126,-125,-125,-124,-123,-122,-122,-121,-120,-118
        db -117,-116,-115,-113,-112,-111,-109,-107,-106,-104,-102,-100,-98,-96,-94,-92
        db -90,-88,-85,-83,-81,-78,-76,-73,-71,-68,-65,-63,-60,-57,-54,-51
        db -49,-46,-43,-40,-37,-34,-31,-28,-25,-22,-19,-16,-12,-9,-6,-3
MTAB_END:
