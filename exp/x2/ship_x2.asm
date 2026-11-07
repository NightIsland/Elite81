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

; Projection cache (CACHESZ bytes, one per slot from CACHE0; config.asm):
;   +0 box (4), +4 NL lines ($FF = more than CMAXL: not cached),
;   +5 NL x (x0,y0,x1,y1) bytes: every line drawn, after clipping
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

        MACRO LOGM              ; HL = 256 log2 HL (HL > 0).  Clobbers A, BC, DE
        ld bc,0                 ; C = shifts, B collects the bit shifted out
        ld a,h
        cp LOGN
        jr c,.lk
.s:     inc c                   ; shift q below LOGN*256, rounded
        srl h
        rr l
        rl b
        ld a,h
        cp LOGN
        jr nc,.s
        rr b
        jr nc,.lk
        inc hl
        ld a,h
        cp LOGN
        jr c,.lk
        srl h                   ; rounded up to LOGN*256: one more shift
        rr l
        inc c
.lk:    ld a,h                  ; DE = 256 log2 |q| (table LOGLO/LOGHI)
        add a,LOGLO>>8
        ld h,a
        ld e,(hl)
        add a,LOGN
        ld h,a
        ld a,(hl)
        add a,c
        ld d,a
        ex de,hl
        ENDM
        MACRO PBACK             ; HL = M, stack: qx, qy -> DE = x, HL = y
        IF PRJ == 0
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
        ELSE
        ld (LMV),hl
        IF PRJ == 3             ; M 128..767: full log
        call LOG16
        ld de,-1024
        add hl,de
        ex de,hl
        ELSE
        IF LOGN == 1            ; 256 log2 M (M 64..383)
        ld a,h                  ; M >= 256 halved (rounded) for the table
        or a
        ld a,l
        ld b,0
        jr z,.m1
        inc a
        srl a
        or 128
        inc b
.m1:    ld l,a
        ld h,LOGLO>>8
        ld e,(hl)
        inc h
        ld a,(hl)
        add a,b
        ELSE
        ld a,h                  ; 9-bit table: M direct
        add a,LOGLO>>8
        ld h,a
        ld e,(hl)
        add a,LOGN
        ld h,a
        ld a,(hl)
        ENDIF
        sub 4
        ld d,a
        ENDIF
        ld (LOGP.lz+1),de
        pop hl                  ; qx
        call LOGC
        ld de,CENX
        add hl,de
        ex (sp),hl              ; stack = x, HL = qy
        call LOGC
        ex de,hl
        ld hl,CENY
        or a
        sbc hl,de
        pop de
        ret
        ENDIF
        ENDM
        MACRO MULQB             ; HL = m*v; exact while |m +- v| <= 127
        ld b,0                  ; SMC m
        ld c,0                  ; SMC v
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
        MACRO BPROD             ; (DE) word = q(C) - q(L), DE += 2
        ld a,(bc)
        sub (hl)
        ld (de),a
        inc b
        inc h
        ld a,(bc)
        sbc a,(hl)
        dec b
        dec h
        inc e
        ld (de),a
        inc e
        ENDM
        MACRO BSUM k, zl, dest  ; dest = PT[B+k] + PT[C+k] + PT[zl+k]
        ld a,b
        IF k
        add a,k
        ENDIF
        ld l,a
        ld e,(hl)
        inc l
        ld d,(hl)
        ld a,c
        IF k
        add a,k
        ENDIF
        ld l,a
        ld a,(hl)
        inc l
        ld h,(hl)
        ld l,a
        add hl,de
        ex de,hl
        ld h,PT>>8
zl:     ld l,0                  ; SMC oz+k
        ld a,(hl)
        inc l
        ld h,(hl)
        ld l,a
        add hl,de
        ld (dest),hl
        ld h,PT>>8
        ENDM
        MACRO CPM col, row, dst
        ld a,(XVERT+1+row*RS+col*MQS)
        ld (dst),a
        ENDM
        MACRO CSUM sub_
        ld hl,(YZW)
        ld de,(AXW)
        IF sub_
        or a
        sbc hl,de
        ELSE
        add hl,de
        ENDIF
        ld (RVX),hl
        ld hl,(YZW+2)
        ld de,(AXW+2)
        IF sub_
        or a
        sbc hl,de
        ELSE
        add hl,de
        ENDIF
        ld (RVY),hl
        ld hl,(YZW+4)
        ld de,(AXW+4)
        IF sub_
        or a
        sbc hl,de
        ELSE
        add hl,de
        ENDIF
        ld (RVZ),hl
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
        IF ROT == 1
        ld (DSV2N+1),a
        ENDIF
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
        IF ROT == 1
        ld (DSV2+1),hl
        ENDIF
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
.zc:
        IF PRJ == 3                     ; X2 D10: Zc in 256..511, s' = s - 1
        ld hl,(PW+4)
        dec c
        jr nz,.z1
        add hl,hl                       ; s' = 0: 4 Pz
        add hl,hl
        jr .z3
.z1:    ld a,c
        dec a
        jr nz,.z2
        add hl,hl                       ; s' = 1: 2 Pz
        jr .z3
.z2:    cp 1                            ; s' >= 2: Pz >> (s' - 2)
        jr z,.z3
        srl h
        rr l
        dec a
        jr .z2
.z3:
        ENDIF
        ld (PROJ.zc+1),hl       ; SMC Zc
        ld a,c
        IF PSH
        ld (PSHS),a
        ENDIF
                        ; SMC shift entries: >> s for x, y; s+4 for z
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
        IF ROT == 0
;---- A: baseline (F4c) - per vertex: patch v into XVERT, 9 multiplies --------
DSVS:   ld de,NEED              ; rotate and project the marked vertices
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
        jr DSVE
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
        IF PSH
        call PROJE
        ELSE
        call PROJ
        ENDIF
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
        ENDIF

        IF ROT == 1
;---- B: shared products.  Vertex record = 3 offsets into PT (6-byte entries:
; column c of the matrix times one coordinate value, rows x,y,z as words).
; Per ship: mark the entries the needed vertices use, compute each marked
; entry once (3 multiplies; a negative value whose positive twin is marked
; is negated from it), then each vertex is RV = X + Y + Z (3 x 3 words).
DSVS:   ld hl,BGEN              ; generation: marks need no clearing
        inc (hl)
        ld a,(hl)
        ld (DSV.g1+1),a
        ld (BCOL.g+1),a
        ld (BCOL.gp+1),a
        IF PSH
        ld (BSH.g+1),a
        ENDIF
        ld de,NEED
DSV:    ld hl,0                 ; SMC vertex records
.nv:    ld b,0                  ; SMC NV
.m:     ld a,(de)
        or a
        jr z,.mn
        push de
        ld d,MARK>>8
.g1:    ld a,0                  ; SMC generation
        ld e,(hl)
        ld (de),a
        inc hl
        ld e,(hl)
        ld (de),a
        inc hl
        ld e,(hl)
        ld (de),a
        dec hl
        dec hl
        pop de
.mn:    inc e
        inc hl
        inc hl
        inc hl
        djnz .m
        ld a,(DSNF+1)           ; entry list after the faces (5 bytes each)
        ld e,a
        add a,a
        add a,a
        add a,e
        ld e,a
        ld d,0
        ld hl,(DSF+1)
        add hl,de               ; -> NX, NY, NZ, then (value, twin) pairs
        ld (BHDR),hl
        ld de,3
        add hl,de
        ld (BENT),hl
        ld de,PT                ; E = entry offset
        xor a
.col:   ld (BCN),a
        push de
        call BPATCH
        ld hl,(BHDR)
        ld a,(BCN)
        add a,l
        ld l,a
        jr nc,$+3
        inc h
        ld b,(hl)               ; entries in this column
        ld hl,(BENT)
        pop de
        call BCOL
        ld (BENT),hl
        ld a,(BCN)
        inc a
        cp 3
        jr c,.col
.built:
        IF PSH
        call BSH                ; pre-shift the marked entries, add centres
        ENDIF
        ld de,NEED              ; RV = X + Y + Z for each needed vertex
DSV2:   ld hl,0                 ; SMC vertex records
DSV2N:  ld b,0                  ; SMC NV
DSV2L:     ld a,(de)
        or a
        jr nz,DSV2D
DSV2X:    inc e
        inc hl
        inc hl
        inc hl
        djnz DSV2L
        jr DSVE
DSV2D:    push bc
        push hl
        push de
        ld b,(hl)               ; ox
        inc hl
        ld c,(hl)               ; oy
        inc hl
        ld a,(hl)               ; oz
        ld (BZ0+1),a
        add a,2
        ld (BZ1+1),a
        add a,2
        ld (BZ2+1),a
        ld h,PT>>8
        BSUM 0, BZ0, RVX
        BSUM 2, BZ1, RVY
        BSUM 4, BZ2, RVZ
        pop hl                  ; -> NEED[i]
        push hl
        call VTAIL
        pop de
        pop hl
        pop bc
        jp DSV2X
        ENDIF

        IF ROT == 2
;---- C: left-right symmetry.  Vertices 2k, 2k+1 (k < NPAIR) are (x,y,z),
; (-x,y,z): YZ = M.(0,y,z) (6 multiplies), AX = M.(x,0,0) (3), then
; RV = YZ + AX and YZ - AX.  Other vertices go through XVERT.
DSVS:                           ; copy the matrix into XYZ and XAX
        CPM 1, 0, XYZ+1
        CPM 2, 0, XYZ+1+MQS
        CPM 1, 1, XYZ+1+RS2
        CPM 2, 1, XYZ+1+RS2+MQS
        CPM 1, 2, XYZ+1+2*RS2
        CPM 2, 2, XYZ+1+2*RS2+MQS
        CPM 0, 0, XAX+1
        CPM 0, 1, XAX+1+XQS
        CPM 0, 2, XAX+1+2*XQS
DSV:    ld hl,0                 ; SMC vertices
        push hl
.nv:    ld c,0                  ; SMC NV
        ld a,(DSNF+1)           ; NPAIR after the faces
        ld e,a
        add a,a
        add a,a
        add a,e
        ld e,a
        ld d,0
        ld hl,(DSF+1)
        add hl,de
        ld b,(hl)               ; NPAIR
        ld a,c
        sub b
        sub b
        ld (.ns+1),a
        pop hl
        ld de,NEED
        inc b
        jp .pe
.p:     ex de,hl                ; either vertex of the pair needed?
        ld a,(hl)
        inc l
        ld c,(hl)
        dec l
        or c
        ex de,hl
        jp z,.pn
        push bc
        push hl
        push de
        ld a,(hl)               ; x
        ld (XAX+3),a
        ld (XAX+XQS+3),a
        ld (XAX+2*XQS+3),a
        inc hl
        ld a,(hl)               ; y
        ld (XYZ+3),a
        ld (XYZ+RS2+3),a
        ld (XYZ+2*RS2+3),a
        inc hl
        ld a,(hl)               ; z
        ld (XYZ+MQS+3),a
        ld (XYZ+RS2+MQS+3),a
        ld (XYZ+2*RS2+MQS+3),a
        call XYZ
        call XAX
        pop hl                  ; NEED[2k]
        push hl
        ld a,(hl)
        or a
        jr z,.p1
        CSUM 0
        pop hl
        push hl
        call VTAIL
.p1:    pop hl
        inc l                   ; NEED[2k+1]
        push hl
        ld a,(hl)
        or a
        jr z,.p2
        CSUM 1
        pop hl
        push hl
        call VTAIL
.p2:    pop de
        dec e
        pop hl
        pop bc
.pn:    inc e
        inc e
        ld a,l
        add a,6
        ld l,a
        jr nc,$+3
        inc h
.pe:    dec b
        jp nz,.p
.ns:    ld b,0                  ; SMC singles
        inc b
        jr .se
.s:     ld a,(de)
        or a
        jr z,.sn
        push bc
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
        pop hl
        push hl
        call VTAIL
        pop de
        pop hl
        pop bc
.sn:    inc e
        inc hl
        inc hl
        inc hl
.se:    djnz .s
        jr DSVE
        ENDIF
DSVE:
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
; then offset = 16 q / M:  PRJ 0 (F4c): M normalised to 128..255 with qx,
; qy, offset = q * RECIP[M] / 2^18 (PMUL).  PRJ 1 (X2 D): logarithms,
; offset = antilog(log|q| - log M + 4), no multiply, no normalising.
; PROJE (X2 E): RVX..RVZ are already qx, qy, M (pre-shifted, centred).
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
        PBACK
        IF PSH
PROJE:  ld hl,(RVY)
        push hl
        ld hl,(RVX)
        push hl
        ld hl,(RVZ)
        PBACK
        ENDIF

        IF PRJ == 3
LOG16:  LOGM
        ret
        ENDIF
        IF PRJ > 0
; LOGC: HL = q (signed) -> HL = round(16 q / M), M as patched into .lz by
; PBACK.  |q| >= 256 is shifted to 8 bits (rounded) and the shift count
; added to the log; offset >= 256 (off screen) is shifted up as needed.
; Clobbers A, BC, DE
LOGC:   bit 7,h
        jr z,LOGP
        xor a
        sub l
        ld l,a
        sbc a,a
        sub h
        ld h,a
        call LOGP
        xor a
        sub l
        ld l,a
        sbc a,a
        sub h
        ld h,a
        ret
LOGP:   ld a,h
        or l
        ret z                   ; q = 0
        ld (LQV),hl
        LOGM
.lz:    ld de,0                 ; SMC 256 (log2 M - 4)
        or a
        sbc hl,de               ; H = octave, L = fraction of log2(16q/M)
        bit 7,h
        jr nz,.sm
        ld a,7
        sub h                   ; n = 7 - octave
        jr c,.up
        ld b,a
        ld e,l
        ld d,ALOG>>8
        ld a,(de)               ; T = floor(256 * 2^(L/256)) - 256
        scf                     ; (256 + T) >> (n+1), rounded: exact
        rra                     ; rounding of 2^(octave + L/256)
        inc b
        jr .rn
.rs:    srl a
.rn:    djnz .rs
        adc a,0
        ld l,a
        ld h,0
        ret
.up:                            ; offset >= 256 (off screen): exact path,
        ld hl,(LMV)             ; as F4c, so that clipping keeps its precision:
        ld de,(LQV)             ; M to 128..255 with |q|, |q| RECIP[M] / 2^18
.n:     ld a,h
        or a
        jr z,.lo
        srl h
        rr l
        srl d
        rr e
        jr .n
.lo:    bit 7,l
        jr nz,.m
        add hl,hl
        sla e
        rl d
        jr .lo
.m:     ld a,l
        add a,a
        ld l,a
        ld h,RECIP>>8
        ld c,(hl)
        inc l
        ld b,(hl)
        jp PMUL
.sm:    inc h                   ; offset < 1: 1 if >= 1/2
        ld hl,0
        ret nz
        inc l
        ret
        ENDIF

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

        IF ROT > 0
; VTAIL: project RVX..RVZ for the vertex whose NEED byte is at HL: PV,
; outcode, box (as the A loop does inline).  Clobbers all
VTAIL:  push hl
        IF PSH
        call PROJE
        ELSE
        call PROJ
        ENDIF
        ld b,h
        ld c,l
        call BOXPT
        pop hl
        ld (hl),a
        ld a,l
        sub NEED&255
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
        ret
        ENDIF

        IF ROT == 1
; BPATCH: patch BCOL's multipliers for matrix column A (M[r][A], r = 0..2)
BPATCH: ld hl,XVERT+1
        ld de,MQS
        or a
        jr z,.p
.a:     add hl,de
        dec a
        jr nz,.a
.p:     ld de,RS
        ld a,(hl)               ; m0
        ld (BCOL.m0+1),a
        ld c,a
        add a,a
        ld (BCOL.m0n+1),a
        add hl,de
        ld a,(hl)               ; m1
        ld b,a
        sub c
        ld (BCOL.m1+1),a
        ld a,b
        add a,a
        ld (BCOL.m1n+1),a
        add hl,de
        ld a,(hl)               ; m2
        ld c,a
        sub b
        ld (BCOL.m2+1),a
        ld a,c
        add a,a
        ld (BCOL.m2n+1),a
        ret

; BCOL: B entries (value, twin) at HL, results to PT at DE (6 bytes each):
; marked entries only.  m+v and v-m from one running sum (q(v-m) = q(m-v)).
; Out: HL, DE past the entries.  Clobbers all
BCOL:   inc b
        jr .n
.l:     push bc
        ld b,MARK>>8
        ld c,e
        ld a,(bc)
.g:     cp 0                    ; SMC generation
        jr nz,.skip
        ld c,(hl)               ; value
        inc hl
        ld a,(hl)               ; twin offset, $FF = none
        inc hl
        push hl
        cp $FF
        jr z,.q
        ld l,a
        ld h,MARK>>8
        ld a,(hl)
.gp:    cp 0                    ; SMC generation
        jr nz,.q
        ld h,PT>>8              ; twin computed: negate it (3 words)
        ld b,3
.ng:    xor a
        sub (hl)
        ld (de),a
        inc l
        inc e
        ld a,0
        sbc a,(hl)
        ld (de),a
        inc l
        inc e
        djnz .ng
        jr .d
.q:     ld a,c
        ld b,SQLO>>8
        ld h,b
.m0:    add a,0                 ; SMC m0
        ld c,a
.m0n:   sub 0                   ; SMC 2*m0: v - m0
        ld l,a
        BPROD
        ld a,c
.m1:    add a,0                 ; SMC m1 - m0
        ld c,a
.m1n:   sub 0                   ; SMC 2*m1
        ld l,a
        BPROD
        ld a,c
.m2:    add a,0                 ; SMC m2 - m1
        ld c,a
.m2n:   sub 0                   ; SMC 2*m2
        ld l,a
        BPROD
.d:     pop hl
        pop bc
.n:     djnz .l
        ret
.skip:  inc hl
        inc hl
        ld a,e
        add a,6
        ld e,a
        pop bc
        djnz .l
        ret

        IF PSH
; BSH (X2 E): marked entries pre-shifted, rounded (x, y rows >> s, z row
; >> s+4), and Xc, Yc, Zc added to the z-column entries, so that each
; vertex's sum is qx, qy, M directly (PROJE).  Clobbers all
BSH:    ld a,(PSHS)             ; halves 2^(s-1), 2^(s+3)
        ld hl,1
        dec a
        jr z,.h1
.h0:    add hl,hl
        dec a
        jr nz,.h0
.h1:    ld (.hx+1),hl
        ld (.hy+1),hl
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        ld (.hz+1),hl
        ld hl,(PROJ.shx+1)
        ld (.cx+1),hl
        ld (.cy+1),hl
        ld hl,(PROJ.shz+1)
        ld (.cz+1),hl
        ld hl,(BHDR)
        ld a,(hl)
        inc hl
        add a,(hl)
        inc hl
        ld c,(hl)               ; NZ
        add a,c
        ld b,a                  ; all entries
        ld hl,PT
.e:     push bc
        push hl
        ld d,MARK>>8
        ld e,l
        ld a,(de)
.g:     cp 0                    ; SMC generation
        jr nz,.sk
        ld e,(hl)
        inc l
        ld d,(hl)
        push hl
.hx:    ld hl,0
        add hl,de
        ex de,hl
.cx:    call 0                  ; SMC >> s
        pop hl
        ld (hl),d
        dec l
        ld (hl),e
        inc l
        inc l
        ld e,(hl)
        inc l
        ld d,(hl)
        push hl
.hy:    ld hl,0
        add hl,de
        ex de,hl
.cy:    call 0
        pop hl
        ld (hl),d
        dec l
        ld (hl),e
        inc l
        inc l
        ld e,(hl)
        inc l
        ld d,(hl)
        push hl
.hz:    ld hl,0
        add hl,de
        ex de,hl
.cz:    call 0                  ; SMC >> s+4
        pop hl
        ld (hl),d
        dec l
        ld (hl),e
        inc l
        inc l
        pop hl
        pop bc
        push bc
        push hl
        ld a,b                  ; z column (last NZ entries): add centres
        dec a
        cp c
        jr nc,.sk
        ld e,(hl)
        inc l
        ld d,(hl)
        push hl
        ld hl,(PROJ.xc+1)
        add hl,de
        ex de,hl
        pop hl
        ld (hl),d
        dec l
        ld (hl),e
        inc l
        inc l
        ld e,(hl)
        inc l
        ld d,(hl)
        push hl
        ld hl,(PROJ.yc+1)
        add hl,de
        ex de,hl
        pop hl
        ld (hl),d
        dec l
        ld (hl),e
        inc l
        inc l
        ld e,(hl)
        inc l
        ld d,(hl)
        push hl
        ld hl,(PROJ.zc+1)
        add hl,de
        ex de,hl
        pop hl
        ld (hl),d
        dec l
        ld (hl),e
        inc l
        inc l
.sk:    pop hl
        ld a,l
        add a,6
        ld l,a
        pop bc
        djnz .e
        ret
        ENDIF
        ENDIF

        IF ROT == 2
;---- XYZ: YZW = M.(0,y,z); XAX: AXW = M.(x,0,0)  (C: symmetric pairs) ------
        MACRO MROW2 dest
        MULQ
        MULQ
        pop de
        pop hl
        add hl,de
        ld (dest),hl
        ENDM
XYZ:    MROW2 YZW
.r1:    MROW2 YZW+2
.r2:    MROW2 YZW+4
        ret
RS2     equ XYZ.r1-XYZ
XAX:    MULQB
        ld (AXW),hl
.r1:    MULQB
        ld (AXW+2),hl
.r2:    MULQB
        ld (AXW+4),hl
        ret
XQS     equ XAX.r1-XAX
        ENDIF

SHIP_END:
