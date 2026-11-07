;=============================================================================
; exp/lines.asm - X1: line-algorithm experiment.  NOT part of the game build.
;
; Built by exp/build.sh (raw binary at $6000, INVERT=0, ink = OR) and run by
; exp/x1.py.  All four routines take the same input as gfx LINE:
;   (B,C)-(D,E) 8-bit screen coords, both ends drawn, ink mode.
;   LINE   A: the game's routine, src/gfx.asm included unchanged
;   LINEB  B: mirrored Bresenham, one error update per pixel pair
;   LINEC  C: run-length slices for x-major lines with dx >= QMIN*dy
;             (default 8), everything else goes to LINE (A)
;   LINED  D: Elite's DDA, 8-bit slope from one divide per line
; A, B and C must give exactly the pixels of gen.py's Bresenham; D differs.
; Ink only (OR, the INVERT=0 build): B, C and D hard-code OR, A is patched by
; GMODE to the same.  In the INVERT=1 build every store gains a CPL (4 T).
;=============================================================================

        INCLUDE "config.asm"
        IFNDEF QMIN
        DEFINE QMIN 8                   ; C: slice when dx >= QMIN*dy (8: best
                                        ; of 2,3,4,6,8 on the demo poses)
        ENDIF
QMINV   equ QMIN

        org $6000

;==== A: the game's LINE ======================================================
        INCLUDE "gfx.asm"

;==== B: mirrored Bresenham ===================================================
; Near end walks from (x0,y0), far end from (x1,y1), one shared error.
; When the major delta is even, a tie (error exactly 0) moves the far end's
; minor coordinate one pair early and its next step is skipped: this gives
; exactly A's pixels (proved in Python, exp/x1.py checks it).
;
; x-major: near collects pixels in D (blocks by bit, as A); far collects in
; E' (its current byte) and D' (the byte to its left), its SET opcodes are
; patched per line for S = (x0+x1)&7.  y-major: both ends plot per pixel.
B_START:
LINEB:  ld a,d
        sub b
        jr nc,.o
        push bc                 ; swap so x0 <= x1
        push de
        pop bc
        pop de
.o:     push bc
        ld b,d
        ld c,e
        call ADDR               ; far end address
        push hl
        exx
        pop hl                  ; HL' = far address
        ld de,0                 ; D',E' = far bits
        exx
        pop bc                  ; B,C = x0,y0  D,E = x1,y1
        ld a,d
        sub b
        ld d,a                  ; D = dx
        ld a,e
        sub c
        ld l,$C6                ; near y down: ADD A,32 (far: SUB 32)
        jr nc,.dn
        neg
        ld l,$D6                ; near y up
.dn:    ld e,a                  ; E = |dy|
        ld a,l
        and $10                 ; 0 = down, $10 = up
        rrca
        rrca
        rrca
        rrca
        add a,$24               ; near INC H / DEC H
        ld h,a                  ; H = near h-op, L = near y-op
        ld a,d
        cp e
        jp c,BYMAJ

;---- B x-major -----------------------------------------------------------------
        ld a,l
        ld (PNY),a
        xor $10
        ld (PFY),a
        ld (FFY),a
        ld a,h
        ld (PNH),a
        xor 1
        ld (PFH),a
        ld (FFH),a
        ld a,$0E                ; clear a skip left by the last line
        ld (PSK),a
        ld a,d
        ld (PDX+1),a
        rrca                    ; Carry = dx odd
        ld a,0                  ; NOP: ties matter (dx even)
        jr nc,.ev
        ld a,$C9                ; RET: no ties for odd dx
.ev:    ld (FSTEP),a
        call ADDR               ; HL = near address (B,C)
        ld a,b
        add a,a
        add a,d
        and 7                   ; S = (x0+x1) & 7
        ld c,a
BLASTS: cp 8                    ; SMC: S of the last patch
        jr z,.np
        ld (BLASTS+1),a
        cpl
        and 7                   ; 7-S
        add a,a
        add a,a
        add a,a
        add a,$C3               ; block 0: SET 7-S,E
.k = 0
        REPT 8
        ld (BB0+.k*BLKSZ+4),a
        IF .k < 7
        add a,8
        jr nc,$+4
        ld a,$C2                ; after the far byte boundary: SET 0,D...
        ENDIF
.k = .k + 1
        ENDR
.np:    ld a,b
        and 7                   ; p0
        cp c
        jr z,.nf
        jr c,.nf
        exx                     ; p0 > S: the first far pixels go to D',
        inc hl                  ; so E' starts one byte right (empty)
        exx
.nf:    ld c,a                  ; entry block p0 * BLKSZ (BLKSZ = 15)
        add a,a
        add a,a
        add a,a
        add a,a
        sub c
        add a,BB0&255
        ld (.ent+1),a
        ld a,BB0>>8
        adc a,0
        ld (.ent+2),a
        ld a,d
        srl a
        ld d,0
        ld bc,BXFL
        push bc
        ld b,a
        inc b                   ; B = dx/2+1 pairs
.ent:   jp BB0                  ; SMC; A = err = dx/2, E = dy

BLKSZ   equ 15
BB0:
        REPT 8,k
        set 7-k,d               ; near pixel
        exx
        set 0,e                 ; SMC: far pixel (bit, register)
        exx
        sub e
        call z,FSTEP            ; tie (dx even)
        call c,PSTEP            ; both ends step
        dec b
        ret z
        ENDR
        ld c,a                  ; near byte done (and far: same cadence)
        ld a,d
        or (hl)
        ld (hl),a
        ld d,0
        inc l
        exx
        ld a,e
        or (hl)
        ld (hl),a
        dec hl                  ; 16-bit: E' may sit past the row's end
        ld e,d
        ld d,0
        exx
        ld a,c
        jp BB0

PSTEP:
PDX:    add a,0                 ; SMC dx
        ld c,a
        ld a,d
        or (hl)
        ld (hl),a
        ld d,0
        ld a,l
PNY:    add a,32                ; SMC
        ld l,a
        jr nc,PST1
PNH:    inc h                   ; SMC
PST1:   exx
PSK:    ld c,PSKIP-PSK-2        ; SMC: LD C,n; JR PSKIP after a tie
        ld a,e
        or (hl)
        ld (hl),a
        ld a,d
        or a
        jr z,PST2
        dec hl
        or (hl)
        ld (hl),a
        inc hl
PST2:   ld de,0
        ld a,l
PFY:    sub 32                  ; SMC
        ld l,a
        jr nc,PST3
PFH:    dec h                   ; SMC
PST3:   exx
        ld a,c
        ret
PSKIP:  ld a,$0E
        ld (PSK),a
        exx
        ld a,c
        ret

FSTEP:  nop                     ; SMC: RET when dx is odd
        exx
        ld a,e
        or (hl)
        ld (hl),a
        ld a,d
        or a
        jr z,FST1
        dec hl
        or (hl)
        ld (hl),a
        inc hl
FST1:   ld de,0
        ld a,l
FFY:    sub 32                  ; SMC
        ld l,a
        jr nc,FST2
FFH:    dec h                   ; SMC
FST2:   exx
        ld a,$18                ; next PSTEP: near only
        ld (PSK),a
        xor a                   ; err was 0; NC
        ret

BXFL:   ld a,d
        or (hl)
        ld (hl),a
        exx
        ld a,e
        or (hl)
        ld (hl),a
        ld a,d
        or a
        jr z,BXF1
        dec hl
        or (hl)
        ld (hl),a
BXF1:   exx
        ret

;---- B y-major: both ends plot per pixel ---------------------------------------
BYMAJ:  ld a,l
        ld (YNY),a
        xor $10
        ld (YFY),a
        ld a,h
        ld (YNH),a
        xor 1
        ld (YFH),a
        ld a,$06                ; LD B,n: clear a skip left by the last line
        ld (YSK),a
        ld a,e
        ld (YDY+1),a
        rrca                    ; Carry = dy odd
        ld a,0                  ; JR +0: ties matter
        jr nc,.ev
        ld a,YTN-YT-2           ; JR YTN: no ties
.ev:    ld (YT+1),a
        push de
        ld a,b
        add a,d                 ; x1
        and 7
        add a,PIXTAB&255
        ld e,a
        ld d,PIXTAB>>8
        ld a,(de)
        exx
        ld c,a                  ; C' = far mask
        exx
        ld a,b
        and 7
        add a,PIXTAB&255
        ld e,a
        ld a,(de)
        pop de
        push af
        call ADDR               ; HL = near address
        pop af
        ld c,a                  ; C = near mask
        ld a,e
        srl a
        ld b,a
        inc b                   ; B = dy/2+1 pairs
        ld e,a                  ; E = err = dy/2, D = dx
BYL:    ld a,(hl)
        or c
        ld (hl),a
        ld a,l
YNY:    add a,32                ; SMC
        ld l,a
        jr c,YNHH
YN1:    exx
        ld a,(hl)
        or c
        ld (hl),a
        ld a,l
YFY:    sub 32                  ; SMC
        ld l,a
        jr c,YFHH
YF1:    exx
        ld a,e
        sub d
        jr c,BYX
        jr z,YT
        ld e,a
        djnz BYL
        ret
YNHH:
YNH:    inc h                   ; SMC
        jr YN1
YFHH:
YFH:    dec h                   ; SMC
        jr YF1
BYX:
YDY:    add a,0                 ; SMC dy
        ld e,a
        rrc c                   ; near x+1
        jr nc,YX1
        inc l
YX1:    exx
YSK:    ld b,YSKP-YSK-2         ; SMC: LD B,n; JR YSKP after a tie
        rlc c                   ; far x-1
        jr nc,YX2
        dec l
YX2:    exx
        djnz BYL
        ret
YSKP:   ld a,$06
        ld (YSK),a
        exx
        djnz BYL
        ret
YT:     jr YTN                  ; SMC: JR +0 when dy is even
        ld e,a                  ; tie: far x-1 now, skip its next step
        exx
        rlc c
        jr nc,YT1
        dec l
YT1:    exx
        ld a,$18
        ld (YSK),a
        djnz BYL
        ret
YTN:    ld e,a
        djnz BYL
        ret
B_END:

;==== C: run-length slices (x-major, dx >= QMIN*dy) ===========================
; Runs are q = dx/dy or q+1 pixels (one divide per line); the run choice is a
; remainder tally, the first run is q/2+1 and the last is what is left.
; Short runs (q+1 <= 8): one 3-table lookup per run (left mask, right mask,
; next position).  Long runs: masks for the end bytes, whole bytes between.
C_START:
LINEC:  ld a,d
        sub b
        jr nc,.o
        push bc
        push de
        pop bc
        pop de
        neg
.o:     ld h,a                  ; H = dx
        ld a,e
        sub c
        jr nc,.p
        neg
.p:     or a
        jp z,CHOR
        ld l,a                  ; L = dy
        cp 255/QMIN+1
        jp nc,LINE
        ld a,h
        REPT QMIN
        sub l
        jp c,LINE               ; dx < QMIN*dy: A's loop
        ENDR
        ld a,e                  ; y direction
        sub c
        ld a,$C6
        jr nc,.dn
        ld a,$D6
.dn:    ld (CYS1),a
        ld (CYS2),a
        ld (CYS3),a
        and $10
        rrca
        rrca
        rrca
        rrca
        add a,$24
        ld (CYH1),a
        ld (CYH2),a
        ld (CYH3),a
        ld a,b
        add a,h
        ld (CXE+1),a            ; x1 for the last run
        ld a,l
        ld (CDY1+1),a
        ld (CDY2+1),a
        ld (CDY1S+1),a
        ld (CDY2S+1),a
        dec a
        ld (CNR+1),a            ; dy-1 middle runs
        ; q, r = dx / dy
        ld a,l
        add a,a
        add a,a
        add a,a
        add a,a
        jr c,.sub               ; 16dy > 255: q < 16, subtract
        cp h
        jr z,.sub
        jr nc,.sub
        ld e,h                  ; restoring divide (q >= 16)
        xor a
        ld d,8
.dv:    sla e
        rla
        cp l
        jr c,.dn2
        sub l
        inc e
.dn2:   dec d
        jr nz,.dv
        ld d,e                  ; D = q, A = r
        jr .qr
.sub:   ld a,h
        ld d,-1
.s1:    inc d
        sub l
        jr nc,.s1
        add a,l                 ; A = r
.qr:    ld (CRV1+1),a
        ld (CRV2+1),a
        bit 0,d                 ; b0 = (q odd ? dy+r : r) / 2
        jr z,.e
        add a,l
.e:     srl a
        exx
        ld e,a                  ; E' = remainder tally
        exx
        ld a,d
        ld (CQ1+1),a
        ld (CQ3+1),a
        inc a
        ld (CQ2+1),a
        ld (CQ4+1),a
        ld a,d
        srl a
        inc a
        push af                 ; first run = q/2+1
        call ADDR               ; HL (B,C)
        ld a,b
        and 7
        ld c,a                  ; C = p
        pop af
        ld e,a
        ld a,d
        cp 8
        ld a,e
        jr nc,CLONG

;---- short runs: C = p*16, D = table page -------------------------------------
        ld e,a
        ld a,c
        add a,a
        add a,a
        add a,a
        add a,a
        ld c,a
        ld a,e
        ld d,CT1>>8
CNR:    ld b,0                  ; SMC: dy-1
        inc b
        jr CSR1
CSRL:   exx                     ; next run: q or q+1
        ld a,e
CRV1:   add a,0                 ; SMC r
CDY1:   cp 0                    ; SMC dy
        jr nc,CSQ1
        ld e,a
        exx
CQ1:    ld a,0                  ; SMC q
        jr CSR1
CSQ1:
CDY1S:  sub 0                   ; SMC dy
        ld e,a
        exx
CQ2:    ld a,0                  ; SMC q+1
CSR1:   add a,c                 ; idx = p*16 + n
        ld e,a
        ld a,(de)               ; left byte
        or (hl)
        ld (hl),a
        inc d
        ld a,(de)               ; right byte
        or a
        jr z,.nr
        inc l
        or (hl)
        ld (hl),a
        dec l
.nr:    inc d
        ld a,(de)               ; next p*16, bit 7 = next byte
        dec d
        dec d
        ld c,a
        add a,a
        jr nc,.na
        inc l
        res 7,c
.na:    dec b
        jr z,CLAST
        ld a,l
CYS1:   add a,32                ; SMC
        ld l,a
        jr nc,CSRL
CYH1:   inc h                   ; SMC
        jr CSRL

CLAST:  srl c                   ; p*16 -> p
        srl c
        srl c
        srl c
        jr CLAST2

;---- long runs: C = p ----------------------------------------------------------
CLONG:  ld a,(CNR+1)
        ld b,a
        inc b
        ld a,e
        jr CLR1
CLRL:   exx
        ld a,e
CRV2:   add a,0                 ; SMC r
CDY2:   cp 0                    ; SMC dy
        jr nc,CLQ1
        ld e,a
        exx
CQ3:    ld a,0                  ; SMC q
        jr CLR1
CLQ1:
CDY2S:  sub 0                   ; SMC dy
        ld e,a
        exx
CQ4:    ld a,0                  ; SMC q+1
CLR1:   call CRUN
        dec b
        jr z,CLAST2
        ld a,l
CYS2:   add a,32                ; SMC
        ld l,a
        jr nc,CLRL
CYH2:   inc h                   ; SMC
        jr CLRL

CLAST2: ld a,l                  ; last run: x1 - x + 1 on the next row
CYS3:   add a,32                ; SMC
        ld l,a
        jr nc,CL3N
CYH3:   inc h                   ; SMC
CL3N:   and 31
        add a,a
        add a,a
        add a,a
        add a,c
        ld e,a                  ; x
CXE:    ld a,0                  ; SMC x1
        sub e
        inc a
        ; fall into CRUN

; CRUN: A = n (1-255) pixels from bit C (0-7) of (HL); C, HL move past them.
; Keeps B.  Clobbers A, DE.  One byte: mask = LM[p] xor LM[p+n].
CRUN:   add a,c
        cp 9
        jr nc,CRM
        ld d,LMT>>8
        ld e,c
        ld c,a                  ; new p (8 = byte full)
        ld a,(de)               ; LM[p]
        ld e,c
        ex de,hl
        xor (hl)                ; LM[p+n]
        ex de,hl
        or (hl)
        ld (hl),a
        bit 3,c
        ret z
        ld c,0
        inc l
        ret
CRM:    sub 8                   ; pixels after the first byte
        ld d,LMT>>8
        ld e,c
        ld c,a
        ld a,(de)
        or (hl)
        ld (hl),a
        inc l
        ld a,c
CRF:    sub 8                   ; whole bytes
        jr c,CRT
        ld (hl),$FF
        inc l
        jr CRF
CRT:    add a,8
        ld c,a                  ; new p
        ret z
        ld e,a
        ld a,(de)
        cpl
        or (hl)
        ld (hl),a
        ret

CHOR:   ld a,b                  ; dy = 0: one run, the game's HSPAN
        add a,h
        ld d,a
        jp HSPAN
C_END:

;==== D: Elite's DDA ===========================================================
; S = 128, Q = 256*minor/major (255 when equal), per pixel S += Q and a carry
; steps the minor axis.  A's loops with the error correction removed.
D_START:
LINED:  ld a,d
        sub b
        jr nc,.o
        push bc
        push de
        pop bc
        pop de
        neg
.o:     ld d,a                  ; D = dx
        ld a,e
        sub c
        ld hl,$24C6
        jr nc,.dn
        neg
        ld hl,$25D6
.dn:    ld e,a                  ; E = |dy|
        ld a,l
        ld (DYS),a
        ld (DFYS),a
        ld a,h
        ld (DYSH),a
        ld (DFYH),a
        ld a,d                  ; Q = 256*minor/major
        cp e
        push de
        jr nc,.x
        ld d,e                  ; y-major: divide dx by dy
        ld e,a
.x:     ld a,e                  ; A = minor, D = major
        cp d
        ld e,255
        jr z,.q
        ld e,0
        push bc
        ld b,8
.dv:    sla e
        add a,a
        jr c,.s
        cp d
        jr c,.nn
.s:     sub d
        inc e
.nn:    djnz .dv
        pop bc
.q:     ld a,e                  ; A = Q
        pop de
        push af
        call ADDR
        ld a,b
        and 7
        ld b,a
        ld a,d
        cp e
        jr c,DYMAJ
        pop af
        ld e,a                  ; E = Q
        ld a,b                  ; ---- x-major
        add a,a
        add a,a
        add a,a
        add a,DBIT&255
        ld (.fj+1),a
        ld a,DBIT>>8
        adc a,0
        ld (.fj+2),a
        ld bc,DFLUSH
        push bc
        ld b,d
        inc b
        ld a,128
        ld d,0
.fj:    jp DBIT                 ; SMC

DYMAJ:  ld a,b
        add a,PIXTAB&255
        ld c,a
        ld b,PIXTAB>>8
        ld a,(bc)
        ld c,a                  ; C = mask
        ld b,e
        inc b                   ; dy+1 pixels
        pop af
        ld d,a                  ; D = Q
        ld e,128                ; E = S
DYL:    ld a,(hl)
        or c
        ld (hl),a
        ld a,l
DYS:    add a,32                ; SMC
        ld l,a
        jr c,DYSH
DY1:    ld a,e
        add a,d
        ld e,a
        jr c,DYX
        djnz DYL
        ret
DYSH:   inc h                   ; SMC
        jr DY1
DYX:    rrc c
        jr nc,DYN
        inc l
DYN:    djnz DYL
        ret

DFLUSH: ld a,d
        or (hl)
        ld (hl),a
        ret

DBIT:
        REPT 8,k
        set 7-k,d
        add a,e
        call c,DFYSTEP
        dec b
        ret z
        ENDR
        ld c,a
        ld a,d
        or (hl)
        ld (hl),a
        ld a,c
        ld d,0
        inc l
        jp DBIT

DFYSTEP:
        ld c,a
        ld a,d
        or (hl)
        ld (hl),a
        ld d,0
        ld a,l
DFYS:   add a,32                ; SMC
        ld l,a
        jr nc,DFYN
DFYH:   inc h                   ; SMC
DFYN:   ld a,c
        ret
D_END:

;---- C tables: idx = p*16 + n (p 0-7, n 1-8) -----------------------------------
        ALIGN 256
CT1:                            ; left-byte mask
.i = 0
        REPT 128
.p = .i >> 4
.n = .i & 15
        IF .n >= 1 && .n <= 8
        db ($FF >> .p) & ~($FF >> (.p + .n)) & $FF
        ELSE
        db 0
        ENDIF
.i = .i + 1
        ENDR
        ds 128
CT2:                            ; right-byte mask
.i = 0
        REPT 128
.p = .i >> 4
.n = .i & 15
        IF .n >= 1 && .n <= 8 && .p + .n > 8
        db ~($FF >> (.p + .n - 8)) & $FF
        ELSE
        db 0
        ENDIF
.i = .i + 1
        ENDR
        ds 128
CT3:                            ; next p*16, +128 when the run ends a byte
.i = 0
        REPT 128
.p = .i >> 4
.n = .i & 15
        IF .p + .n >= 8
        db ((.p + .n - 8) << 4) | 128
        ELSE
        db (.p + .n) << 4
        ENDIF
.i = .i + 1
        ENDR
        ALIGN 256
LMT:    db $FF,$7F,$3F,$1F,$0F,$07,$03,$01,$00
CT_END:
        ASSERT CT2 == CT1+256 && CT3 == CT2+256
