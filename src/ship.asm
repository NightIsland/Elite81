;=============================================================================
; ship.asm - F4: 3D ship pipeline, buffer flip, reciprocal table
;
; Ship data block (SHIPSZ = 36 bytes; F5 owns the slots):
;   S_X, S_Y, S_Z  24-bit two's complement position, camera space, lo first
;                  (x right, y up, z forward)
;   S_SIDE, S_ROOF, S_NOSE  orientation: the ship's x, y, z axes in camera
;                  space, each x,y,z words, 2.14 (1.0 = $4000)
;   S_SPEED, S_FLAGS, S_TYPE (blueprint index), 6 spare bytes for F5/F8
; Blueprints: see tools/mkblue.py (vertices, edges, faces with normals and
; plane offsets, radius, visibility distance).
;
; Pipeline (DRAWSHIP): position to 16 bits, frustum / near / far tests;
; s.6 matrix from the 2.14 axes patched into XVERT; camera->ship vector in
; ship axes (W = A^T.P) scaled to bytes, back-face test n.W + d < 0 per face;
; edges of visible faces mark their vertices; each marked vertex is rotated
; (inline quarter squares, exact in range: |m| <= 65, |v| <= 62), added to
; P*64 (24-bit, 1/64 units) and projected by real Z: Z is normalised to an
; 8-bit mantissa M, X and Y shifted with it, then X*16/M via RECIP[M] and a
; 16x8 + 8x8 multiply each (no divide).  Lines on screen go to LINE, others to
; LINE16 (clipped).  Beyond visdist the ship is a single PLOT.
; Accuracy: projected vertices within 0.6 px of exact for this matrix.
;
; Entry points (none touch IX, IY or AF'; PROJ uses the alternate BC/DE/HL)
;   MKRECIP   build RECIP (call once at start).        Clobbers all
;   DRAWSHIP  HL = ship block, DE = 4-byte box: draw the ship into DRAWBUF in
;             the current GMODE and write the area drawn to (DE) as
;             minx,maxx,miny,maxy (miny = $FF: nothing drawn).
;             Not drawn when |position| >= 32768 in any axis, behind, outside
;             the view, or nearer than max(2 * radius, 64).   Clobbers all
;   FLIP      show DRAWBUF from the next frame, wait for it, then draw into
;             the other buffer.                   Clobbers A, BC, HL
;=============================================================================

S_X     equ 0
S_Y     equ 3
S_Z     equ 6
S_SIDE  equ 9
S_ROOF  equ 15
S_NOSE  equ 21
S_SPEED equ 27
S_FLAGS equ 28
S_TYPE  equ 29
SHIPSZ  equ 36

; workspace page (SHIPWS, runtime only)
PV      equ SHIPWS+$00          ; per vertex: x word, y word (screen, 16-bit)
VIS     equ SHIPWS+$80          ; per face: 1 = visible
NEED    equ SHIPWS+$A0          ; per vertex: 1 = used by a visible edge
POC     equ SHIPWS+$C0          ; per vertex: 0 = on screen
SPX     equ SHIPWS+$E0          ; P*64, 24-bit x, y, z
SPY     equ SPX+3
SPZ     equ SPX+6
WV      equ SHIPWS+$E9          ; W, 3 x 24-bit, then bytes after scaling
RVX     equ WV                  ; rotated vertex (1/64 units), reuses WV
RVY     equ WV+2
RVZ     equ WV+4
SBOX    equ SHIPWS+$F2          ; minx, maxx, miny, maxy
VIDX    equ SHIPWS+$F6
K5      equ SHIPWS+$F7          ; W shift - 5
PW      equ SHIPWS+$F8          ; position, 3 words
BP      equ SHIPWS+$FE          ; blueprint
        ASSERT (SHIPWS & $FF) == 0

SHIP_START:

;---- DRAWSHIP ---------------------------------------------------------------
DRAWSHIP:
        ld (DSBOX+1),de         ; SMC
        ld (DSHIP+1),hl         ; SMC
        ld de,$00FF
        ld (SBOX),de
        ld (SBOX+2),de
        ld de,PW                ; 24-bit position -> 16-bit
        ld b,3
.p:     ld a,(hl)
        ld (de),a
        inc hl
        inc de
        ld a,(hl)
        ld (de),a
        inc hl
        inc de
        rla
        sbc a,a
        cp (hl)
        jp nz,DSNONE
        inc hl
        djnz .p
        ld de,S_TYPE-S_SIDE     ; blueprint and its sections
        add hl,de
        ld a,(hl)
        add a,a
        ld l,a
        ld h,0
        ld de,BLUETAB
        add hl,de
        ld a,(hl)
        inc hl
        ld h,(hl)
        ld l,a
        ld (BP),hl
        ld a,(hl)               ; NV
        ld (DSV.nv+1),a
        ld c,a
        add a,a
        add a,c
        inc hl
        ld b,(hl)               ; NE
        inc hl
        ld c,(hl)               ; NF
        inc hl
        inc hl
        inc hl
        ld (DSV+1),hl           ; vertices
        ld e,a
        ld d,0
        add hl,de
        ld (DSE1+1),hl          ; edges
        ld (DSE2+1),hl
        ld a,b
        ld (DSNE1+1),a
        ld (DSNE2+1),a
        ld e,b
        add hl,de
        add hl,de
        add hl,de
        add hl,de
        ld (DSF+1),hl           ; faces
        ld a,c
        ld (DSNF+1),a
        ld hl,(BP)              ; tests: B = r, C = r + r/8
        inc hl
        inc hl
        inc hl
        ld a,(hl)
        ld b,a
        srl a
        srl a
        srl a
        add a,b
        ld c,a
        ld hl,(PW+4)            ; Pz > 0
        bit 7,h
        jp nz,DSNONE
        ld a,h
        or l
        jp z,DSNONE
        push bc
        ld b,0
        srl h                   ; |Px| - Pz/2 - (r+r/8) > 0: outside
        rr l
        ex de,hl
        ld hl,(PW)
        call FRUST
        jr z,.fx
        jp p,DSNONE0
.fx:    srl d                   ; |Py| - Pz/4 - (r+r/8) > 0: outside
        rr e
        ld hl,(PW+2)
        call FRUST
        jr z,.fy
        jp p,DSNONE0
.fy:    pop bc
        ld hl,PW                ; SPX.. = P*64
        ld de,SPX
        ld c,3
.s:     ld a,(hl)
        inc hl
        push hl
        ld h,(hl)
        ld l,a
        ld a,h
        rla
        sbc a,a
        push bc
        ld b,6
.sh:    add hl,hl
        rla
        djnz .sh
        pop bc
        ex de,hl
        ld (hl),e
        inc hl
        ld (hl),d
        inc hl
        ld (hl),a
        inc hl
        ex de,hl
        pop hl
        inc hl
        dec c
        jr nz,.s
        ld hl,(BP)              ; beyond visdist: a dot
        ld de,4
        add hl,de
        ld a,(PW+5)
        cp (hl)
        jp nc,DSDOT
        ld a,b                  ; nearer than max(2r, 64): not drawn
        add a,a
        cp 64
        jr nc,.n2
        ld a,64
.n2:    ld hl,(PW+4)
        inc h
        dec h
        jr nz,.far
        cp l
        jr z,.far
        jp nc,DSNONE
.far:
DSHIP:  ld hl,0                 ; SMC ship -> matrix M[r][c] = axis_c[r]
        ld de,S_SIDE
        add hl,de
        ld de,XVERT+1
        ld c,3
.mc:    push de
        ld b,3
.mr:    ld a,(hl)               ; round 2.14 -> s.6
        inc hl
        add a,$80
        ld a,(hl)
        inc hl
        adc a,0
        ld (de),a
        ld a,e
        add a,RS
        ld e,a
        jr nc,$+3
        inc d
        djnz .mr
        pop de
        ld a,e
        add a,MQS
        ld e,a
        jr nc,$+3
        inc d
        dec c
        jr nz,.mc
        ld hl,WV                ; W[c] = sum_r M[r][c] * P[r]  (24-bit)
        ld b,9
.z:     ld (hl),0
        inc hl
        djnz .z
        ld hl,XVERT+1
        ld de,PW
.wr:    push de
        ld a,(de)
        ld (.pr+1),a
        inc de
        ld a,(de)
        ld (.pr+2),a
        ld de,WV
.wc:    ld b,(hl)
        push hl
        push de
.pr:    ld de,0                 ; SMC P[r]
        call MUL168             ; A:HL = P[r] * M[r][c]
        pop de
        ex de,hl
        ld c,a
        ld a,(hl)
        add a,e
        ld (hl),a
        inc hl
        ld a,(hl)
        adc a,d
        ld (hl),a
        inc hl
        ld a,(hl)
        adc a,c
        ld (hl),a
        inc hl
        ex de,hl
        pop hl
        ld a,l
        add a,MQS
        ld l,a
        jr nc,$+3
        inc h
        ld a,e
        cp (WV+9)&255
        jr nz,.wc
        ld bc,RS-3*MQS
        add hl,bc
        pop de
        inc de
        inc de
        ld a,e
        cp (PW+6)&255
        jr nz,.wr
        ld c,0                  ; scale W until each fits a signed byte
.ws:    ld hl,WV
        ld b,3
.f8:    ld a,(hl)
        add a,$80
        inc hl
        ld a,(hl)
        adc a,0
        inc hl
        jr nz,.sr
        ld a,(hl)
        adc a,0
        jr nz,.sr
        inc hl
        djnz .f8
        ld a,c
        sub 5
        jr nc,$+3
        xor a
        ld (K5),a
        jr DSF
.sr:    ld hl,WV+8
        ld b,3
.s1:    sra (hl)
        dec hl
        rr (hl)
        dec hl
        rr (hl)
        dec hl
        djnz .s1
        inc c
        jr .ws

DSF:    ld hl,0                 ; SMC faces: VIS[f] = n.W + (2d >> K5) < 0
        ld de,VIS
DSNF:   ld b,0                  ; SMC NF
.f:     push bc
        push de
        ld b,(hl)
        inc hl
        ld a,(WV)
        ld c,a
        push hl
        call MULS
        ex (sp),hl
        ld b,(hl)
        inc hl
        ld a,(WV+3)
        ld c,a
        push hl
        call MULS
        pop de
        ex de,hl
        ex (sp),hl
        add hl,de
        ex (sp),hl
        ld b,(hl)
        inc hl
        ld a,(WV+6)
        ld c,a
        push hl
        call MULS
        pop de
        ex de,hl
        ex (sp),hl
        add hl,de
        ex (sp),hl
        ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
        ex (sp),hl              ; HL = sum, stack = next face
        ex de,hl
        add hl,hl
        ld a,(K5)
        or a
        jr z,.d0
.ds:    sra h
        rr l
        dec a
        jr nz,.ds
.d0:    add hl,de
        ld a,h
        rlca
        and 1
        pop hl
        pop de
        ld (de),a
        inc de
        pop bc
        djnz .f
        ld hl,NEED              ; NEED: vertices of edges with a visible face
        ld b,32
.c:     ld (hl),0
        inc l
        djnz .c
DSE1:   ld hl,0                 ; SMC edges
DSNE1:  ld b,0                  ; SMC NE
.e:     push bc
        call EDGEVIS
        push hl
        ld h,SHIPWS>>8
        jr z,.en
        ld a,e
        add a,NEED&255
        ld l,a
        ld (hl),1
        ld a,d
        add a,NEED&255
        ld l,a
        ld (hl),1
.en:    pop hl
        pop bc
        djnz .e
        xor a                   ; rotate and project the marked vertices
        ld (VIDX),a
DSV:    ld hl,0                 ; SMC vertices
.v:     ld a,(VIDX)
        add a,NEED&255
        ld e,a
        ld d,SHIPWS>>8
        ld a,(de)
        or a
        jr z,.vn
        push hl
        ld a,(hl)
        ld (XVERT+3),a
        ld (XVERT+RS+3),a
        ld (XVERT+2*RS+3),a
        inc hl
        ld a,(hl)
        ld (XVERT+MQS+3),a
        ld (XVERT+RS+MQS+3),a
        ld (XVERT+2*RS+MQS+3),a
        inc hl
        ld a,(hl)
        ld (XVERT+2*MQS+3),a
        ld (XVERT+RS+2*MQS+3),a
        ld (XVERT+2*RS+2*MQS+3),a
        call XVERT
        call PROJ
        ld b,h
        ld c,l
        call BOXPT              ; A = outcode
        ld h,SHIPWS>>8
        push af
        ld a,(VIDX)
        add a,POC&255
        ld l,a
        pop af
        ld (hl),a
        ld a,(VIDX)             ; PV + 4*i: x, y words
        add a,a
        add a,a
        ld l,a
        ld (hl),e
        inc l
        ld (hl),d
        inc l
        ld (hl),c
        inc l
        ld (hl),b
        pop hl
.vn:    inc hl
        inc hl
        inc hl
        ld a,(VIDX)
        inc a
        ld (VIDX),a
.nv:    cp 0                    ; SMC NV
        jr nz,.v
DSE2:   ld hl,0                 ; SMC edges: draw
DSNE2:  ld b,0                  ; SMC NE
.e:     push bc
        call EDGEVIS
        push hl
        ld h,SHIPWS>>8
        jr z,.en
        ld a,e
        add a,POC&255
        ld l,a
        ld c,(hl)
        ld a,d
        add a,POC&255
        ld l,a
        ld a,c
        or (hl)
        jr nz,.cl
        ld a,e                  ; both ends on screen
        add a,a
        add a,a
        ld l,a
        ld b,(hl)
        inc l
        inc l
        ld c,(hl)
        ld a,d
        add a,a
        add a,a
        ld l,a
        ld d,(hl)
        inc l
        inc l
        ld e,(hl)
        call LINE
        jr .en
.cl:    ld a,e
        add a,a
        add a,a
        ld l,a
        push de
        ld de,CX0
        ld bc,4
        ldir
        pop af                  ; A = second vertex
        add a,a
        add a,a
        ld l,a
        ld de,CX1
        ld c,4
        ldir
        call LINE16
.en:    pop hl
        pop bc
        djnz .e
DSOUT:  ld hl,SBOX
DSBOX:  ld de,0                 ; SMC box
        ld bc,4
        ldir
        ret
DSNONE0:
        pop bc
DSNONE: ld hl,$00FF
        ld (SBOX),hl
        ld (SBOX+2),hl
        jr DSOUT
DSDOT:  ld hl,0                 ; centre only
        ld (RVX),hl
        ld (RVY),hl
        ld (RVZ),hl
        call PROJ
        ld b,h
        ld c,l
        call BOXPT
        or a
        jr nz,DSNONE
        ld b,e
        call PLOT
        jr DSOUT

; EDGEVIS: HL -> edge v1,v2,f1,f2.  Out: E = v1, D = v2, NZ = one of its
; faces is visible, HL -> next edge.  Clobbers A, BC
EDGEVIS:
        ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
        ld a,(hl)
        inc hl
        ld c,(hl)
        inc hl
        push hl
        ld h,SHIPWS>>8
        add a,VIS&255
        ld l,a
        ld b,(hl)
        ld a,c
        add a,VIS&255
        ld l,a
        ld a,b
        or (hl)
        pop hl
        ret

; FRUST: HL = |HL| - DE - BC (flags S, Z of the result).  Clobbers A
FRUST:  bit 7,h
        call nz,NEGHL
        or a
        sbc hl,de
        or a
        sbc hl,bc
        ret

; BOXPT: DE = x, BC = y (16-bit screen): widen SBOX by the point clamped to
; the view.  Out: A = 0 if the point is on screen.  Clobbers HL
BOXPT:  ld hl,SBOX
        ld a,d
        or a
        ld a,e
        jr z,.x
        ld a,d
        cpl
        rla
        sbc a,a                 ; 0 left of the view, 255 right
.x:     cp (hl)
        jr nc,.x1
        ld (hl),a
.x1:    inc hl
        cp (hl)
        jr c,.x2
        ld (hl),a
.x2:    inc hl
        ld a,b
        or a
        ld a,c
        jr nz,.yo
        cp VIEWH
        jr c,.y
        ld a,VIEWH-1
        jr .y
.yo:    ld a,b
        cpl
        rla
        sbc a,a
        and VIEWH-1             ; 0 above the view, VIEWH-1 below
.y:     cp (hl)
        jr nc,.y1
        ld (hl),a
.y1:    inc hl
        cp (hl)
        jr c,.y2
        ld (hl),a
.y2:    ld a,c
        sub VIEWH
        sbc a,a
        cpl
        or d
        or b
        ret

;---- XVERT: RVX, RVY, RVZ = M . v (1/64 units), M and v patched in ----------
        MACRO MULQ              ; push m*v; exact while |m +- v| <= 127
        ld b,0                  ; SMC M[r][c]
        ld c,0                  ; SMC v[c]
        ld a,b
        add a,c
        ld e,a
        ld d,SQLO>>8
        ld a,b
        sub c
        ld l,a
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
        push hl
        ENDM
        MACRO MROW dest
        MULQ
        MULQ
        MULQ
        pop de
        pop hl
        add hl,de
        pop de
        add hl,de
        ld (dest),hl
        ENDM
XVERT:  MROW RVX
.r1:    MROW RVY
.r2:    MROW RVZ
        ret
RS      equ XVERT.r1-XVERT      ; row stride
MQS     equ (RS-8)/3            ; one MULQ
        ASSERT XVERT.r2-XVERT.r1 == RS && RS < 256

;---- PROJ: RVX..RVZ + P*64 -> DE = screen x, HL = screen y (16-bit) --------
; Z24 >> 4 normalised to M in 128..255 with X24, Y24 shifted alike, then
; offset = q * RECIP[M] / 2^18 = 256 * X / Z (PMUL).  Needs Z24 >= 2^11
; and |X|, |Y| <= 3.1 Z (DRAWSHIP's tests guarantee both).
        MACRO ADD24 src, rv     ; C:DE = src + sext(rv).  Clobbers A, HL
        ld hl,(rv)
        ld a,h
        rla
        sbc a,a
        ld de,(src)
        add hl,de
        ex de,hl
        ld hl,src+2
        adc a,(hl)
        ld c,a
        ENDM
PROJ:   ADD24 SPZ,RVZ
        ld b,4
.z4:    srl c
        rr d
        rr e
        djnz .z4
        push de
        push bc
        ADD24 SPY,RVY
        exx                     ; Y in C'D'E'
        ADD24 SPX,RVX           ; X in CDE
        pop hl
        ld a,l
        pop hl                  ; Z' = A:HL
        or a
        jr z,.b
        ld l,h                  ; Z' >= 2^16: shift everything 8 at once
        ld h,a
        ld e,d
        ld d,c
        ld a,c
        rla
        sbc a,a
        ld c,a
        exx
        ld e,d
        ld d,c
        ld a,c
        rla
        sbc a,a
        ld c,a
        exx
.b:     ld a,h
        or a
        jr z,.m
        srl h
        rr l
        sra c
        rr d
        rr e
        exx
        sra c
        rr d
        rr e
        exx
        jr .b
.m:     ld a,l                  ; BC = RECIP[M]
        add a,a
        ld l,a
        ld h,RECIP>>8
        ld c,(hl)
        inc l
        ld b,(hl)
        push bc
        call PMUL
        ld de,CENX
        add hl,de
        ex (sp),hl              ; stack = x, HL = RECIP[M]
        ld b,h
        ld c,l
        exx
        push de
        exx
        pop de
        call PMUL
        ex de,hl
        ld hl,CENY
        or a
        sbc hl,de
        pop de
        ret

; PMUL: HL = q * RT / 2^18, rounded:  RT = 256 RH + RL,
;   S = q*RH + 2*(qh * (RL>>1)) + $240,  HL = S >> 10
; (qh*RL stands for q*RL/256: the dropped ql*RL/256 averages $40, added back)
; In: DE = q, BC = RT.  Clobbers A, BC, DE
PMUL:   push bc
        ld b,d
        srl c
        push de
        call MULS               ; HL = qh * (RL>>1)
        pop de
        add hl,hl
        ex (sp),hl              ; stack = 2U, HL = RT
        ld b,h
        call MUL168             ; A:HL = q * RH
        pop de
        ld c,a
        ld a,d
        rla
        sbc a,a
        add hl,de
        adc a,c
        ld de,$240
        add hl,de
        adc a,0
        ld l,h
        ld h,a
        sra h
        rr l
        sra h
        rr l
        ret

;---- MKRECIP: RECIP[2(M-128)] = round(2^22 / (M+1/2)) = (2^23+M) div (2M+1)
MKRECIP:
        ld de,RECIP
        ld a,128
.m:     ld l,a
        ld h,0
        add hl,hl
        inc hl
        ld b,h
        ld c,l                  ; BC = 2M+1
        exx
        ld e,a                  ; C'D'E' = 2^23 + M, quotient shifts in
        ld d,0
        ld c,$80
        ld b,24
        exx
        ld hl,0                 ; remainder
        exx
.b:     sla e
        rl d
        rl c
        exx
        adc hl,hl
        sbc hl,bc
        jr nc,.q
        add hl,bc
        exx
        djnz .b
        jr .d
.q:     exx
        inc e
        djnz .b
.d:     push de                 ; quotient
        exx
        pop hl
        ex de,hl
        ld (hl),e
        inc l
        ld (hl),d
        inc l
        ex de,hl
        inc a
        jr nz,.m
        ret

;---- FLIP -------------------------------------------------------------------
FLIP:   ld a,(DRAWBUF)
        ld (SHOWBUF+1),a        ; HR picks it up at the start of a frame
        xor (SCREEN^SCREEN_B)>>8
        ld c,a
        ld hl,SV_FRAMES
        ld a,(hl)
.w:     cp (hl)                 ; FRAMES ticks after the window: from then
        jr z,.w                 ; the old buffer is no longer on show
        ld a,c
        ld (DRAWBUF),a
        ret

SHIP_END:
