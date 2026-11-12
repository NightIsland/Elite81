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
;   MKSQ     build SQLO/SQHI, then (S1) SINTAB from the    A,BC,DE,HL
;            quarter wave SINQ and the 4x5 font FSML from
;            FPACK (call once at start; FLY does)
;   MULS     HL = B*C            signed 8x8               A,C,DE   (B kept)
;   MUL168   A:HL = DE*B         signed 16x8 -> 24        C,DE     (B kept)
;   MUL1616  DE:HL = DE*BC       signed 16x16 -> 32       A,BC
;   DIV16    HL = HL/C, A = rem  unsigned, C <> 0         B
;   DIV8     L = A:L/C, A = rem  unsigned, needs A < C    B,H
;   DIVS     HL = HL/C           HL signed, C unsigned,   A,B
;                                rounds toward zero
;   SQRT     A = floor(sqrt(HL)) unsigned                 B,DE,HL
;   FILL     BC+1 bytes from HL = A (S1)                  BC,DE,HL
;   SIN/COS  A = 127*sin(A*2pi/256) (s.7)                 HL
; S1: SINTAB (256) and FSML (250) are built in upper RAM (config.asm);
; only the quarter wave (65) and the packed font (100) ship in the .P.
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
                                ; (falls into MKSIN)

;---- MKSIN (S1): SINTAB from q = SINQ[i], i = 0..64: T[i] = T[128-i] = q,
; T[128+i] = T[-i] = -q (exact: the table is symmetric)
MKSIN:  ld de,SINQ
        ld h,SINTAB>>8
        ld c,0                  ; i
.s:     ld a,(de)
        inc de
        ld l,c
        ld (hl),a               ; T[i] = q
        ld b,a
        neg
        set 7,l
        ld (hl),a               ; T[128+i] = -q
        push af
        xor a
        sub c
        ld l,a
        pop af
        ld (hl),a               ; T[-i] = -q
        res 7,l                 ; (i = 0: T[0] again; q = 0)
        ld (hl),b               ; T[128-i] = q
        inc c
        ld a,c
        cp 65
        jr nz,.s
                                ; (falls into MKFNT)

;---- MKFNT (S1): the 4x5 font FSML (5 rows per ZX81 code GF0..63, bits 7-5)
; from FPACK (text.asm), a word per code: rows r0..r4 (3 bits each) in bits
; 15-13, 12-10, 9-7, 6-4, 3-1
MKFNT:  ld hl,FPACK
        ld de,FSML
.g:     ld c,(hl)
        inc hl
        ld b,(hl)
        inc hl
        push hl
        ld h,b
        ld l,c
        ld b,5
.r:     ld a,h
        and $E0
        ld (de),a
        inc e                   ; (FSML: one page)
        add hl,hl
        add hl,hl
        add hl,hl
        djnz .r
        pop hl
        ld a,e
        cp 5*(64-GF0)
        jr nz,.g
        ret
        ASSERT (FSML & $FF) == 0 && 5*(64-GF0) < 256 && (SINTAB & $FF) == 0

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

;---- FILL (S1): BC+1 bytes from HL set to A (the init code's clears) -------
FILL:   ld (hl),a
        ld d,h
        ld e,l
        inc de
        ldir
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
SIN:    ld h,SINTAB>>8          ; (S1: SINTAB a page in upper RAM)
        ld l,a
        ld a,(hl)
        ret

MATHS_END:

;---- static table (budget: F3 static 512) -----------------------------------
MTAB_START:
SINQ:                           ; round(127*sin(i*2pi/256)), i = 0..64 (MKSIN)
        db 0,3,6,9,12,16,19,22,25,28,31,34,37,40,43,46
        db 49,51,54,57,60,63,65,68,71,73,76,78,81,83,85,88
        db 90,92,94,96,98,100,102,104,106,107,109,111,112,113,115,116
        db 117,118,120,121,122,122,123,124,125,125,126,126,126,127,127,127
        db 127
MTAB_END:
