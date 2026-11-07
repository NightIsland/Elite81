;=============================================================================
; ship.asm - F4: 3D ship pipeline, projection cache, buffer flip, reciprocals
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
; per-ship pre-normalisation (Zc = (z*4) >> s in 128..255, Xc, Yc alike, the
; shifts patched into PROJ); level of detail (detail edges only while
; z < detail*16); s.6 matrix from the 2.14 axes patched into XVERT; back
; faces: P scaled to bytes, W = A^T.P (9 MULS) scaled to <= 67,
; face visible when n.W + d >> (k+j-6) < 0; visible edges are listed and
; mark their vertices; each marked vertex is rotated (inline quarter squares,
; exact in range: |m| <= 65, |v| <= 62) and projected by real Z: M = Zc +
; rz >> (s+4), one shift into 128..255, then 16*q/M via RECIP[M] and PMUL
; (16x8 + 8x8, no divide).  Lines on screen go to LINE, others to CLIP
; first.  Beyond visdist the ship is a single pixel.  Every line drawn
; (after clipping) is also kept in the slot's cache for DRAWCACHE (F4c).
; Accuracy: projected vertices within 1.25 px of exact for this matrix.
;
; Entry points (none touch IX, IY or AF'; MKRECIP uses the alternate set)
;   MKRECIP   build RECIP; DSCACHE = CACHE0 (call once at start).
;             Clobbers all
;   DRAWSHIP  HL = ship block, DE = 4-byte box: draw the ship into DRAWBUF in
;             the current GMODE and write the area drawn to (DE) as
;             minx,maxx,miny,maxy (miny = $FF: nothing drawn).
;             Not drawn when |position| >= 32768 in any axis, behind, outside
;             the view, or nearer than max(2 * radius, 64).   Clobbers all
;             Also fills the cache at (DSCACHE) with the lines it drew.
;             DSCACHE = CACHE0 after MKRECIP; set it per slot before calling.
;   DRAWCACHE HL = cache, DE = box: redraw exactly what the DRAWSHIP call that
;             filled the cache drew (current GMODE), copy its box to (DE).
;             Carry = that drawing had more than CMAXL lines: use DRAWSHIP
;             (only a near ship with its detail, z < 384 for the Cobra).
;             Clobbers all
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
VIS     equ SHIPWS+$80          ; per face: 1 = visible (16 faces)
NEED    equ SHIPWS+$90          ; per vertex: 1 = used by a visible edge,
POC     equ NEED                ; then its outcode (0 = on screen)
EDL     equ SHIPWS+$B0          ; visible edge numbers, $FF-terminated (47 max)
PW      equ SHIPWS+$E0          ; position, 3 words
BP      equ SHIPWS+$E6          ; blueprint
SBOX    equ SHIPWS+$E8          ; minx, maxx, miny, maxy
VIDX    equ SHIPWS+$EC
RVX     equ SHIPWS+$ED          ; rotated vertex (1/64 units); first P >> k
RVY     equ RVX+2
RVZ     equ RVX+4
WW      equ SHIPWS+$F3          ; camera->ship in ship axes, 3 words
DSCACHE equ SHIPWS+$F9          ; cache DRAWSHIP fills (see header)

; Projection cache (CACHESZ bytes, one per slot from CACHE0, stride <= 102):
;   +0 box (4), +4 NL lines ($FF = more than CMAXL: not cached),
;   +5 NL x (x0,y0,x1,y1) bytes: every line drawn, after clipping
CACHE0  equ $AA00
CMAXL   equ 24
CACHESZ equ 5+4*CMAXL           ; 101
        ASSERT (SHIPWS & $FF) == 0

        MACRO QMI               ; HL = B*C, quarter squares, exact while
                                ; |B +- C| <= 127.  Clobbers A, C, DE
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
        ENDM
        MACRO WCOL col           ; WW[c] = sum_r M[r][col] * Ps[r] (MULS: full range)
        ld a,(XVERT+1+col*MQS)
        ld b,a
        ld a,(RVX)
        ld c,a
        call MULS
        push hl
        ld a,(XVERT+1+RS+col*MQS)
        ld b,a
        ld a,(RVY)
        ld c,a
        call MULS
        push hl
        ld a,(XVERT+1+2*RS+col*MQS)
        ld b,a
        ld a,(RVZ)
        ld c,a
        call MULS
        pop de
        add hl,de
        pop de
        add hl,de
        ld (WW+2*col),hl
        ENDM

SHIP_START:

;---- DRAWSHIP ---------------------------------------------------------------
DRAWSHIP:
        ld (DSBOX+1),de         ; SMC
        ld (DSHIP+1),hl         ; SMC
        ld a,4                  ; cache: no lines yet
        call CPTR
        ld (hl),0
        ld hl,(DSHIP+1)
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
        push bc                 ; pre-normalise: Zc = (Pz*4) >> s in 128..255,
        ld hl,(PW+4)            ; Xc = (Px*64) >> s, Yc likewise
        ld c,1
        ld a,h
        or a
        jr nz,.r
        bit 7,l
        jr nz,.r
        add hl,hl               ; Pz 64..127: s = 1
        jr .zc
.r:     ld c,2
.r1:    ld a,h
        or a
        jr z,.zc
        srl h
        rr l
        inc c
        jr .r1
.zc:    ld (PROJ.zc+1),hl       ; SMC Zc
        ld a,c                  ; SMC shift entries: >> s for x, y; s+4 for z
        add a,a
        add a,a
        ld e,a
        ld d,0
        ld hl,SHREND
        sbc hl,de               ; NC from ADD A,A (s <= 9)
        ld (PROJ.shx+1),hl
        ld (PROJ.shy+1),hl
        ld a,c
        add a,4
        ld hl,SHRZ
        call SHRSET
        ld (PROJ.shz+1),hl
        ld hl,(PW)
        call SCALEC
        ld (PROJ.xc+1),hl
        ld hl,(PW+2)
        call SCALEC
        ld (PROJ.yc+1),hl
        pop bc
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
.far:   ld hl,(BP)              ; level of detail: hull edges only when
        ld de,5                 ; z >= detail*16
        add hl,de
        ld b,(hl)               ; NEH
        inc hl
        ld a,(hl)
        ld hl,(PW+4)
        ld e,a
        ld d,0
        ex de,hl
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        scf
        sbc hl,de               ; NC: z <= detail*16 - 1
        jr nc,DSHIP
        ld a,b
        ld (DSNE1+1),a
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
        ld hl,PW                ; back faces: Ps = P >> k (|Ps| <= 127),
        ld de,RVX               ; W[c] = sum_r M[r][c] * Ps[r] >> j
        ld bc,6                 ; (|W| <= 67), face visible when
        ldir                    ; n.W + d >> (k+j-6) < 0
        ld hl,RVX
        ld a,127
        call FIT
        push bc
        WCOL 0
        WCOL 1
        WCOL 2
        ld hl,WW
        ld a,67
        call FIT
        ld a,c                  ; j
        pop bc
        add a,c                 ; + k
        sub 6
        jr nc,$+3
        xor a
        cp 16
        jr c,$+4
        ld a,15
        ld hl,SHRF
        call SHRSET
        ld (DSNF.sh+1),hl
        ld a,(WW)
        ld (DSNF.wx+1),a
        ld a,(WW+2)
        ld (DSNF.wy+1),a
        ld a,(WW+4)
        ld (DSNF.wz+1),a
DSF:    ld hl,0                 ; SMC faces
        ld de,VIS
DSNF:   ld b,0                  ; SMC NF
.f:     push bc
        push de
        ld b,(hl)
        inc hl
        push hl
.wx:    ld c,0                  ; SMC W[0]
        QMI
        ex (sp),hl
        ld b,(hl)
        inc hl
        push hl
.wy:    ld c,0                  ; SMC W[1]
        QMI
        pop de
        ex de,hl
        ex (sp),hl
        add hl,de
        ex (sp),hl
        ld b,(hl)
        inc hl
        push hl
.wz:    ld c,0                  ; SMC W[2]
        QMI
        pop de
        ex de,hl
        ex (sp),hl
        add hl,de
        ex (sp),hl
        ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
.sh:    call 0                  ; SMC: DE = d >> e
        ex (sp),hl              ; HL = sum, stack = next face
        add hl,de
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
        ld hl,EDL
        ld (DSNE1.l+1),hl
DSE1:   ld hl,0                 ; SMC edges
DSNE1:  ld b,0                  ; SMC NE (or NEH)
        ld c,0                  ; edge number
.e:     push bc
        ld a,c
        ld (.num+1),a
        ld e,(hl)               ; v1, v2, f1, f2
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
        jr z,.en
        ld a,e
        add a,NEED&255
        ld l,a
        ld (hl),h               ; nonzero
        ld a,d
        add a,NEED&255
        ld l,a
        ld (hl),h
.l:     ld hl,0                 ; SMC list pointer
.num:   ld (hl),0               ; SMC edge number
        inc l
        ld (.l+1),hl
.en:    pop hl
        pop bc
        inc c
        djnz .e
        ld hl,(.l+1)
        ld (hl),$FF
        ld de,NEED              ; rotate and project the marked vertices
DSV:    ld hl,0                 ; SMC vertices
.nv:    ld b,0                  ; SMC NV
.v:     ld a,(de)
        or a
        jr nz,.do
.vn:    inc e
        inc hl
        inc hl
        inc hl
        djnz .v
        jr .vd
.do:    push bc
        push hl
        push de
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
        pop hl                  ; -> NEED[i]
        ld (hl),a               ; POC = NEED
        push hl
        ld a,l
        sub NEED&255
        add a,a                 ; PV + 4*i: x, y words
        add a,a
        ld l,a
        ld (hl),e
        inc l
        ld (hl),d
        inc l
        ld (hl),c
        inc l
        ld (hl),b
        pop de
        pop hl
        pop bc
        jr .vn
.vd:
        ld hl,EDL               ; draw the listed edges
DSDRAW: ld a,(hl)
        inc a
        jr z,DSOUT
        dec a
        inc l
        push hl
        add a,a
        add a,a
        ld l,a
        ld h,0
DSE2:   ld de,0                 ; SMC edges
        add hl,de
        ld e,(hl)
        inc hl
        ld d,(hl)
        ld h,SHIPWS>>8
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
        call XLINE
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
        call CLIP
        call nc,XLINE
.en:    pop hl
        jr DSDRAW
DSOUT:  ld hl,SBOX
DSBOX:  ld de,0                 ; SMC box
        ld bc,4
        ldir
        ld hl,SBOX
        ld de,(DSCACHE)
        ld c,4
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
        ld b,e                  ; a one-pixel line, so the cache holds it
        ld d,e
        ld e,c
        call XLINE
        jr DSOUT

; XLINE: draw line B,C-D,E and append it to the cache (or mark the cache
; full).  Clobbers all
XLINE:  push bc
        ld a,4
        call CPTR
        ld a,(hl)
        cp CMAXL                ; also stops at $FF
        jr nc,.ov
        inc (hl)
        add a,a
        add a,a
        add a,5
        call CPTR
        pop bc
        ld (hl),b
        inc hl
        ld (hl),c
        inc hl
        ld (hl),d
        inc hl
        ld (hl),e
        jp LINE
.ov:    ld (hl),$FF
        pop bc
        jp LINE

; CPTR: HL = (DSCACHE) + A.  Clobbers A
CPTR:   ld hl,(DSCACHE)
        add a,l
        ld l,a
        ret nc
        inc h
        ret

;---- DRAWCACHE ----------------------------------------------------------------
DRAWCACHE:
        ld (DSCACHE),hl
        push de
        ld a,4
        call CPTR
        ld a,(hl)
        inc a
        jr nz,.ok
        pop de
        scf
        ret
.ok:    ld b,a                  ; NL+1
        inc hl
        jr .n
.l:     push bc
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
        pop bc
.n:     djnz .l
        ld hl,(DSCACHE)         ; box
        pop de
        ld bc,4
        ldir
        or a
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

;---- PROJ: RVX..RVZ -> DE = screen x, HL = screen y (16-bit) -----------
; Pre-normalised per ship (DRAWSHIP patches Xc, Yc, Zc and the shifts):
;   qx = Xc + (RVX >> s), qy = Yc + (RVY >> s), M = Zc + (RVZ >> (s+4))
; M is 64..383 (z within z_ship +- r, z_ship >= 2r); one shift brings it to
; 128..255 with qx, qy.  Then offset = q * RECIP[M] / 2^18 = 256 * X / Z.
PROJ:   ld de,(RVY)
.shy:   call 0                  ; SMC DE >>= s
.yc:    ld hl,0                 ; SMC Yc
        add hl,de
        push hl
        ld de,(RVX)
.shx:   call 0                  ; SMC
.xc:    ld hl,0                 ; SMC Xc
        add hl,de
        push hl
        ld de,(RVZ)
.shz:   call 0                  ; SMC DE >>= s+4
.zc:    ld hl,0                 ; SMC Zc
        add hl,de               ; M
        pop de                  ; qx
        pop bc                  ; qy
        ld a,h
        or a
        jr z,.lo
        srl h                   ; M >= 256
        rr l
        sra d
        rr e
        sra b
        rr c
        jr .m
.lo:    bit 7,l
        jr nz,.m
        add hl,hl               ; M < 128
        sla e
        rl d
        sla c
        rl b
.m:     push bc
        ld a,l                  ; BC = RECIP[M]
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
        pop bc                  ; RECIP[M]
        ex (sp),hl              ; stack = x, HL = qy
        ex de,hl
        call PMUL
        ex de,hl
        ld hl,CENY
        or a
        sbc hl,de
        pop de
        ret

; SHRCH: DE >>= n (arithmetic), n = 0..13: call SHREND - 4n
SHRCH:  REPT 13
        sra d
        rr e
        ENDR
SHREND: ret

; SHRSET: A = n (0..15), HL = a stub (SHRZ / SHRF) -> HL = what to call for
; DE >>= n: SHREND-4n, or for n >= 8 the stub (byte step, then jp into SHRCH).
; Clobbers A, DE
SHRSET: cp 8
        jr nc,.b
        add a,a
        add a,a
        ld e,a
        ld d,0
        ld hl,SHREND
        sbc hl,de               ; NC from ADD
        ret
.b:     sub 8
        add a,a
        add a,a
        push hl
        ld e,a
        ld d,0
        ld hl,SHREND
        sbc hl,de
        ex de,hl
        pop hl
        push hl
        inc hl
        inc hl
        inc hl
        inc hl
        inc hl
        inc hl
        ld (hl),e               ; patch the stub's JP
        inc hl
        ld (hl),d
        pop hl
        ret
SHRZ:   ld e,d                  ; DE >>= 8, then JP (SMC)
        ld a,d
        rla
        sbc a,a
        ld d,a
        jp 0
SHRF:   ld e,d
        ld a,d
        rla
        sbc a,a
        ld d,a
        jp 0

; SCALEC: HL = floor(HL * 64 / 2^C), C = s (1..9).  Clobbers A, DE
SCALEC: ld a,6
        sub c
        jr c,.r
        ret z
.l:     add hl,hl
        dec a
        jr nz,.l
        ret
.r:     neg
        ex de,hl
.rl:    sra d
        rr e
        dec a
        jr nz,.rl
        ex de,hl
        ret


; FIT: n = shifts until max|w| >> n < A over the 3 words at HL, then shift
; them all right by n (arithmetic): each is then within -A..A (n <= 13).
; Out: C = n.  Clobbers A, B, DE
FIT:    ld (.l+1),a
        push hl
        ld de,0                 ; DE = max |w|
        ld b,3
.m:     ld a,(hl)
        inc hl
        push hl
        ld h,(hl)
        ld l,a
        bit 7,h
        call nz,NEGHL
        or a
        sbc hl,de
        jr c,.s
        add hl,de
        ex de,hl
.s:     pop hl
        inc hl
        djnz .m
        ld c,b                  ; B = 0
.n:     ld a,d
        or a
        jr nz,.sh
        ld a,e
.l:     cp 0                    ; SMC A
        jr c,.d
.sh:    srl d
        rr e
        inc c
        jr .n
.d:     ld a,c
        add a,a
        add a,a
        ld e,a
        ld d,b
        ld hl,SHREND
        sbc hl,de               ; NC from ADD
        ld (.c+1),hl
        pop hl
        push hl
        ld b,3
.w:     ld e,(hl)
        inc hl
        ld d,(hl)
.c:     call 0                  ; SMC DE >>= n
        ld (hl),d
        dec hl
        ld (hl),e
        inc hl
        inc hl
        djnz .w
        pop hl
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
        ld hl,CACHE0
        ld (DSCACHE),hl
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
