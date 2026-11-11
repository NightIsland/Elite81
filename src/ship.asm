;=============================================================================
; ship.asm - F4: 3D ship pipeline, projection cache, buffer flip, reciprocals
;
; Ship data block (SHIPSZ = 36 bytes; F5 owns the slots):
;   S_X, S_Y, S_Z  24-bit two's complement position, camera space, lo first
;                  (x right, y up, z forward)
;   S_SIDE, S_ROOF, S_NOSE  orientation: the ship's x, y, z axes in camera
;                  space, each x,y,z words, 2.14 (1.0 = $4000)
;   S_SPEED, S_FLAGS, S_TYPE (blueprint index), 5 spare bytes for F5/F8,
;   S_TIER (F4e, last byte): the tier last drawn
; Blueprints: see tools/mkblue.py (vertices, edges, faces with normals and
; plane offsets, radius, visibility distance).
;
; Pipeline (DRAWSHIP): position to 16 bits; behind / frustum (|x| > z/2,
; |y| > 7z/32, beyond 1.125 r) / near / far tests; per-ship pre-normalisation
; (Zc = 4z >> s' in 256..511, Xc, Yc alike, the shifts patched into PROJ);
; level of detail (detail edges only while z < detail*16); s.6 matrix from
; the 2.14 axes patched into XVERT; back faces: P scaled to bytes, W = A^T.P
; (9 MULS) scaled to <= 67, face visible when n.W + d >> (k+j-6) < 0, reused
; from the slot's face cache when the change in W cannot flip it (exact);
; visible edges are listed and mark their vertices; each marked vertex is
; rotated (inline quarter squares, exact: |m| <= 65, |v| <= 62; a mirror pair
; (x,y,z), (-x,y,z) shares one rotation as M.(0,y,z) +- M.(x,0,0)) and
; projected by real Z: M = Zc + rz >> (s'+4), offset = 16 q / M by 8.8
; logarithms (LOGC), RECIP + PMUL beyond 256 px.  Lines on screen go to LINE,
; others to CLIP first (LINE16).  Beyond visdist the ship is a single pixel.
; Every line drawn is kept in the slot's cache for DRAWCACHE (F4f: its two
; projected points and the pair of point numbers).
; Accuracy: vertices within 1.74 px (p99 0.93) of the exact 2.14 pose.
;
; Small-ship tiers (F4e), by projected radius 256 r / z (config.asm TOUT*,
; hysteresis THYST; kept in S_TIER): 0 full as above; 1 outline (< 8 px):
; faces as above, silhouette edges only (OUTSIL), vertices by an affine map
; (AFSET: a = 1024 (m - t m_z) / z per row, first-order perspective; XVERT's
; z row skipped; within 1 px of the full pipeline); 2/3 blob (< 3 px): a
; fixed 6x3 / 4x2 pattern at the projected centre, no rotation; 4 dot
; (beyond visdist, until z < (visdist-1)*256).  Tiers >= TRENEW leave their
; cache marked full, so F5 re-projects them every update instead of holding.
;
; Entry points (none touch IX, IY or AF'; MKRECIP uses the alternate set)
;   MKRECIP   build RECIP and the log tables (MKLOG); DSCACHE = CACHE0
;             (call once at start, ~0.6 s).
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
S_TIER  equ 35                  ; F4e: tier last drawn (the last spare byte)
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
YZW     equ PW                  ; vertex stage: M.(0,y,z) (PW is free by then)
AXW     equ WW                  ;               M.(x,0,0) (WW too)
DSCACHE equ SHIPWS+$F9          ; cache DRAWSHIP fills (see header)
LQV     equ SHIPWS+$FB          ; PROJ: |q| and M for the exact path
LMV     equ SHIPWS+$FD
FCHG    equ LMV                 ; faces: a re-tested face changed side
FE      equ SHIPWS+$FF          ; faces: e (bit 7: outline tier, F4e)
TV      equ VIS+15              ; F4e: its tier (S_TIER; VIS holds <= 14 faces)

; Face cache (exact face reuse, F4d), one per slot at DSCACHE + FOFF (F4f:
; in the slot's page; the caches are page-aligned, so just L = FOFF + n): +0 blueprint (2), +2 NE (1), +3 e (1),
; +4 W xor $80 (3), +7 per face (14): side (bit 7) and slack |n.W + d>>e|
; in 64ths (capped 127), +21 NEED and EDL (80).  If blueprint, NE and e match,
; a face whose slack exceeds 60 (|dWx|+|dWy|+|dWz|) keeps its side (exact);
; the rest are re-tested.  If none changes side, NEED and the edge list are
; reused; otherwise the cache is marked stale and the next
; re-projection tests every face and refreshes it.
FOFF    equ C_PT+4*NPMAX        ; F4f: in the slot's page, after the ship cache
FCACHE0 equ CACHE0+FOFF
FCSZ    equ 7+14+32+48
        ASSERT FCSZ+FOFF <= CACHESZ && EDL == NEED+32 && CACHESZ == 256

; log projection tables (built by MKRECIP; ARCHITECTURE §5): 256 log2(i)
; for i = 1..511 as fraction / octave bytes, and floor(256 2^(f/256)) - 256
LOGN    equ 2                   ; log table pages (i < LOGN*256)
LOGLO   equ $AE00
LOGHI   equ LOGLO+LOGN*256      ; $B000
ALOG    equ $B200

; Projection cache (F4f; one page per slot from CACHE0, config.asm):
;   +0 box (4), +4 NL lines ($FF = not cached: more than CMAXL lines, NPMAX
;   points or the record space, or a small tier), +5 NP points, +6 low byte
;   of the next record, +C_RC NL records: a line drawn whole is 2 bytes, its
;   ends' point numbers; a clipped line is $FF and its clipped ends x0, y0,
;   x1, y1 (bytes, as drawn), so DRAWCACHE never clips.  +C_PT NP points:
;   x, y words as projected (before clipping; a clipped line's off-screen
;   end stays among them, so STEPF.xc sees it and re-projects).  DSDRAW puts
;   a vertex in on its first edge: its POC byte becomes $80 + point number,
;   + $40 if off screen (VPROJ leaves POC 0 or $40).
        ASSERT (SHIPWS & $FF) == 0 && PV == SHIPWS && (CACHE0 & $FF) == 0
        ASSERT VIEWH == 112             ; DRAWSHIP's y frustum test is 7z/32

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

SHIP_START:

;---- DRAWSHIP ---------------------------------------------------------------
DRAWSHIP:
        ld (DSBOX+1),de         ; SMC
        ld (DSHIP+1),hl         ; SMC
        ld de,S_TIER            ; F4e: tier last drawn (kept if not drawn)
        add hl,de
        ld a,(hl)
        ld (TV),a
        ld hl,(DSCACHE)         ; cache: no lines, no points yet
        ld l,4
        ld (hl),0
        inc l
        ld (hl),0
        inc l
        ld (hl),C_RC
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
        ld (DSF.fp+1),hl        ; faces
        ld a,c
        ld (DSNF+1),a
        ld e,a                  ; NPAIR after the faces; singles NV - 2 NPAIR
        add a,a
        add a,a
        add a,e
        ld e,a
        add hl,de
        ld a,(hl)
        ld (DSV.np+1),a
        add a,a
        ld e,a
        ld hl,DSV.nv+1
        ld a,(hl)
        sub e
        ld (hl),a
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
.fx:    srl d                   ; |Py| - 7Pz/32 - (r+r/8) > 0: outside
        rr e                    ; (view half-height 56 = 7/32 of 256)
        ld h,d
        ld l,e
        srl h
        rr l
        srl h
        rr l
        srl h
        rr l
        ex de,hl
        or a
        sbc hl,de               ; Pz/4 - Pz/32
        ex de,hl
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
.zc:    ld hl,(PW+4)            ; log projection: M one bit finer,
        dec c                   ; Zc = (z*4) >> s' in 256..511, s' = s - 1
        jr nz,.z1
        add hl,hl               ; s' = 0: 4z
        add hl,hl
        jr .z3
.z1:    ld a,c
        dec a
        jr nz,.z2
        add hl,hl               ; s' = 1: 2z
        jr .z3
.z2:    cp 1                    ; s' >= 2: z >> (s' - 2)
        jr z,.z3
        srl h
        rr l
        dec a
        jr .z2
.z3:    ld (PROJ.zc+1),hl       ; SMC Zc
        ld a,c                  ; SMC shift entries: >> s' for x, y; s'+4 for z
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
        ld hl,(BP)              ; beyond visdist: a dot (once a dot, until
        ld de,4                 ; z < (visdist - 1) * 256: hysteresis)
        add hl,de
        ld e,(hl)
        ld a,(TV)
        cp T_DOT
        jr nz,$+3
        dec e
        ld a,(PW+5)
        cp e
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
.far:   ld hl,(PW+4)            ; F4e tier by L = 256 log2(256 r / z), the
        push bc                 ; projected radius in px, with hysteresis:
        call LOG16              ; out a tier while L < TOUT[t], back in
        pop bc                  ; once L >= TOUT[t-1] + THYST
        ex de,hl
        ld l,b
        ld h,LOGLO>>8
        ld a,(hl)
        inc h
        inc h
        ld h,(hl)
        ld l,a                  ; 256 log2 r (LOGHI = LOGLO + 512)
        ld a,h
        add a,8
        ld h,a
        or a
        sbc hl,de               ; L
        ld a,(TV)
        cp T_DOT
        jr c,$+4
        ld a,T_DOT-1            ; dot (or junk) -> small blob
        ld c,a
.to:    ld a,c
        cp T_DOT-1
        jr nc,.ti
        ld de,TOUT
        call TCMP
        jp p,.ti
        inc c
        jr .to
.ti:    ld a,c
        or a
        jr z,.td
        ld de,TOUT+6-2          ; TIN[t-1]
        call TCMP
        jp m,.td
        dec c
        jr .ti
.td:    ld a,c
        ld (TV),a
        cp T_BLOB
        jp nc,DSBLOB
        ld hl,PROJ              ; full: PROJ, XVERT's 3 rows (D = LD B,n),
        ld de,$06B6             ; every visible edge (E = OR (HL))
        dec c
        jr nz,.tf
        ld hl,AFP               ; outline: affine projection, rows x, y only
        IF OUTSIL
        ld de,$C9AE             ; RET; XOR (HL): silhouette edges only
        ELSE
        ld de,$C9B6
        ENDIF
.tf:    ld (VPROJ.pc+1),hl
        ld a,e
        ld (DSNE1.or),a
        ld a,d
        ld (XVERT.r2),a
        ld hl,(BP)              ; level of detail: hull edges only when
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
        ld hl,XVERT+1           ; W[c] = sum_r M[r][c] Ps[r] (MULS)
        ld de,WW
.wc:    push de
        exx
        ld hl,0                 ; HL' = sum
        exx
        ld de,RVX
.wr:    push hl
        push de
        ld b,(hl)
        ld a,(de)
        ld c,a
        call MULS
        push hl
        exx
        pop de
        add hl,de
        exx
        pop de
        pop hl
        inc de
        inc de
        ld bc,RS
        add hl,bc
        ld a,e
        cp (RVX+6)&255
        jr nz,.wr
        ld bc,MQS-3*RS
        add hl,bc
        exx
        push hl
        exx
        pop bc
        pop de
        ex de,hl
        ld (hl),c
        inc hl
        ld (hl),b
        inc hl
        ex de,hl
        ld a,e
        cp (WW+6)&255
        jr nz,.wc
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
        ld (FE),a
        ld hl,SHRF
        call SHRSET
        ld (DSNF.sh+1),hl
        IF OUTSIL
        ld a,(TV)               ; F4e: outline lists other edges: own key
        rrca
        ld hl,FE
        or (hl)
        ld (hl),a
        ENDIF
        ld a,(WW)
        ld (DSNF.wx+1),a
        ld a,(WW+2)
        ld (DSNF.wy+1),a
        ld a,(WW+4)
        ld (DSNF.wz+1),a
        ld a,DSNF.cf-DSNF.md-2  ; faces: full test unless the cache allows
        ld b,DSNF.fs-DSNF.m2-2
        ld hl,(DSCACHE)         ; face reuse: same blueprint, NE and e?
        ld l,FOFF
        ld de,(BP)
        ld c,a
        ld a,(hl)
        cp e
        jp nz,.mode
        inc hl
        ld a,(hl)
        cp d
        jp nz,.mode
        inc hl
        ld a,(DSNE1+1)
        cp (hl)
        jp nz,.mode
        inc hl
        ld a,(FE)
        cp (hl)
        jp nz,.mode
        ld de,0                 ; DE = sum |dW|
        push bc
        ld bc,WW
.dw:    inc hl
        ld a,(bc)
        xor $80
        sub (hl)
        jr nc,$+4
        neg
        add a,e
        ld e,a
        jr nc,$+3
        inc d
        inc c
        inc c
        ld a,c
        cp (WW+6)&255
        jr nz,.dw
        pop bc
        ex de,hl                ; bound = 60 sum; B6 = bound >> 6
        add hl,hl
        add hl,hl
        ld d,h
        ld e,l
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        or a
        sbc hl,de
        add hl,hl
        add hl,hl               ; H = bound >> 6
        ld a,h
        cp 127
        jp nc,.mode             ; nothing could be kept
        ld (DSNF.b6+1),a
        xor a
        ld (FCHG),a
        ld c,DSNF.rf-DSNF.md-2  ; reuse mode
        ld b,DSNF.rs-DSNF.m2-2
.mode:  ld a,c
        ld (DSNF.md+1),a
        ld a,b
        ld (DSNF.m2+1),a
DSF:    exx                     ; HL' -> this slot's face bytes
        ld hl,(DSCACHE)
        ld l,FOFF+7
        exx
.fp:    ld hl,0                 ; SMC faces
        ld de,VIS
DSNF:   ld b,0                  ; SMC NF
.f:     push bc
        push de
.md:    jr .cf                  ; SMC: .cf (test) or .rf (reuse)
.rf:    exx                     ; slack (64ths) > bound: same side as cached
        ld a,(hl)
        exx
        and $7F
.b6:    cp 0                    ; SMC bound >> 6
        jr z,.cf
        jr c,.cf
        ld de,5
        add hl,de
        push hl
        exx
        ld a,(hl)
        inc hl
        exx
        rlca
        and 1
        jp .st
.cf:    ld b,(hl)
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
        add hl,de               ; S
        ld a,h
        rlca
        and 1
        ld c,a                  ; C = visible (S < 0)
        bit 7,h                 ; A = min(|S| >> 6, 127)
        jr z,.ps
        xor a
        sub l
        ld l,a
        sbc a,a
        sub h
        ld h,a
.ps:    ld a,h
        cp 32
        ld a,127
        jr nc,.m2
        ld a,l
        rlca
        rlca
        and 3
        ld l,a
        ld a,h
        add a,a
        add a,a
        or l
.m2:    jr .fs                  ; SMC: .fs (store) or .rs (compare)
.fs:    ld b,a                  ; full test: keep side and slack
        ld a,c
        rrca
        or b
        exx
        ld (hl),a
        inc hl
        exx
        ld a,c
        jr .st
.rs:    exx                     ; re-tested: did it change side?
        ld a,(hl)
        inc hl
        exx
        rlca
        and 1
        cp c
        jr z,.st
        ld (FCHG),a             ; A = 1 or 0 vs C: store nonzero below
        ld a,1
        ld (FCHG),a
        ld a,c
.st:    pop hl
        pop de
        ld (de),a
        inc de
        pop bc
        dec b
        jp nz,.f
        ld a,(DSNF.md+1)
        cp DSNF.rf-DSNF.md-2
        jr nz,DSFULL
        ld a,(FCHG)
        or a
        jr nz,.redo
        ld hl,(DSCACHE)         ; nothing changed side: NEED, EDL back
        ld l,FOFF+21
        ld de,NEED
        ld bc,80
        ldir
        jp DSVL
.redo:  ld hl,(DSCACHE)         ; a face changed side: VIS is right, but
        ld l,FOFF               ; the cache is stale (full test next time)
        inc hl
        xor a
        ld (hl),a               ; blueprint hi 0: never a match
        jr DSEP
DSFULL: ld a,1                  ; store the face cache after the edge pass
DSEP:   ld (DSST+1),a           ; (A = 0 from .redo: no store)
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
.or:    or (hl)                 ; SMC: OR (HL), or XOR (HL) for silhouettes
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
DSST:   ld a,0                  ; SMC: store?
        or a
        jr z,DSVL
        ld hl,(DSCACHE)         ; face cache: key, W, slack, NEED + EDL
        ld l,FOFF
        ld de,(BP)
        ld (hl),e
        inc hl
        ld (hl),d
        inc hl
        ld a,(DSNE1+1)
        ld (hl),a
        inc hl
        ld a,(FE)
        ld (hl),a
        ld de,WW
.sw:    inc hl
        ld a,(de)
        xor $80
        ld (hl),a
        inc e
        inc e
        ld a,e
        cp (WW+6)&255
        jr nz,.sw
        ld de,15                ; face bytes already stored: +21
        add hl,de
        ex de,hl
        ld hl,NEED
        ld bc,80
        ldir
DSVL:   ld a,(TV)               ; F4e outline: affine matrix and centre
        or a
        call nz,AFSET
        ld de,NEED              ; rotate and project the marked vertices:
DSV:    ld hl,0                 ; SMC vertices
.np:    ld b,0                  ; SMC NPAIR: mirror pairs, one rotation each
        inc b
        jr .pn
.pl:    ld a,(de)
        inc e
        ld c,a
        ld a,(de)
        dec e
        or c
        jr z,.px
        push bc
        push hl
        push de
        call VROT               ; YZ = M.(0,y,z), AX = M.(x,0,0)
        call VADD               ; (x,y,z)
        pop de
        push de
        ld a,(de)
        or a
        call nz,VPROJ
        call VSUB               ; (-x,y,z)
        pop de
        push de
        inc e
        ld a,(de)
        or a
        call nz,VPROJ
        pop de
        pop hl
        pop bc
.px:    ld a,6
        add a,l
        ld l,a
        jr nc,$+3
        inc h
        inc e
        inc e
.pn:    djnz .pl
.nv:    ld b,0                  ; SMC singles (NV - 2 NPAIR)
        inc b
        jr .sn
.v:     ld a,(de)
        or a
        jr z,.vn
        push bc
        push hl
        push de
        call VROT
        call VADD
        pop de
        push de
        call VPROJ
        pop de
        pop hl
        pop bc
.vn:    inc e
        inc hl
        inc hl
        inc hl
.sn:    djnz .v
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
        ld a,e                  ; F4f: both ends into the cache (DSPT)
        call DSPT
        push af
        ld a,d
        call DSPT
        pop bc                  ; B = first end's POC, A = second's
        ld c,a
        or b
        and $40
        ld h,SHIPWS>>8
        jr nz,.cl
        call DSPR               ; the pair
        ld h,SHIPWS>>8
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
        call CLIP
        jr c,.en                ; nothing left: no record
        ld a,5                  ; a clipped line: its ends as drawn
        call DSRQ
        jr c,.ln
        ld (hl),$FF
        inc l
        ld (hl),b
        inc l
        ld (hl),c
        inc l
        ld (hl),d
        inc l
        ld (hl),e
.ln:    call LINE
.en:    pop hl
        jr DSDRAW
DSOUT:  ld hl,(DSHIP+1)         ; F4e: keep the tier; small tiers are not
        ld de,S_TIER            ; held: cache marked full, so F5 re-projects
        add hl,de               ; them every update
        ld a,(TV)
        ld (hl),a
        cp TRENEW
        jr c,.k
        ld hl,(DSCACHE)
        ld l,4
        ld (hl),$FF
.k:     ld hl,SBOX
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
DSDOT:  ld a,T_DOT               ; centre only
        ld (TV),a
        call AFC
        ld b,h
        ld c,l
        call BOXPT
        or a
        jr nz,DSNONE
        ld b,e                  ; a one-pixel line (dots are not cached)
        ld d,e
        ld e,c
        call LINE
        jr DSOUT

; DSBLOB (F4e): A = tier T_BLOB / T_BLOB+1: a fixed pattern at the
; projected centre, no rotation.  Pattern points go through VPROJ (BLOBP),
; then DSDRAW draws edges 0-1, 2-3, ... (BLOBE) with the usual clipping.
DSBLOB: ld hl,BLOBL
        sub T_BLOB
        jr z,.l
        ld hl,BLOBS
.l:     ld b,(hl)               ; points
        inc hl
        ld (BLOBP+1),hl
        push bc
        call AFC
        ld hl,BLOBP
        ld (VPROJ.pc+1),hl
        ld hl,BLOBE
        ld (DSE2+1),hl
        pop bc
        ld de,NEED
.v:     push bc
        push de
        call VPROJ
        pop de
        inc e
        pop bc
        djnz .v
        ld a,e
        sub NEED&255
        rra                     ; edges (NC from SUB)
        ld b,a
        ld hl,EDL
        xor a
.e:     ld (hl),a
        inc l
        inc a
        djnz .e
        ld (hl),$FF
        ld hl,EDL
        jp DSDRAW
; patterns: points, then dx, dy (px, y up); drawn as lines 0-1, 2-3, 4-5
BLOBL:  db 6, -2,1, 1,1, -3,0, 2,0, -2,-1, 1,-1      ; 6 x 3 px
BLOBS:  db 4, -1,1, 0,1, -2,0, 1,0                   ; 4 x 2 px
BLOBE:  db 0,1,0,0, 2,3,0,0, 4,5,0,0

; TCMP: S flag = HL < (DE + 2C), signed (|values| small).  Clobbers A, DE
TCMP:   ld a,c
        add a,a
        add a,e
        ld e,a
        jr nc,$+3
        inc d
        ex de,hl
        ld a,(hl)
        inc hl
        ld h,(hl)
        ld l,a
        ex de,hl
        or a
        sbc hl,de
        add hl,de               ; keeps S
        ret
TOUT:   dw TOUT1,TOUT2,TOUT3                            ; out of tier t
        dw TOUT1+THYST,TOUT2+THYST,TOUT3+THYST          ; back into it (TIN)

; AFC: project the centre (RV = 0): DE = x, HL = y, also kept for AFP; PROJ
; is left set up for M = Zc.  Clobbers all
AFC:    ld hl,0
        ld (RVX),hl
        ld (RVY),hl
        ld (RVZ),hl
        call PROJ
        ld (AFP.cx+1),de
        ld (AFP.cy+1),hl
        ret

; AFSET (F4e outline): the centre (AFC), then rows x and y of XVERT's matrix
; become the affine (first-order perspective) map to screen offsets in 1/256
; px: with t = the centre's offset / 256 px (x right, y up),
;   a = 1024 (m - t m_z) / z = LOGC((256 m - 2 d m_z) >> s'),  d = 128 t
; (16 q / Zc, PROJ left set up for M = Zc).  |m - t m_z| <= 73 (unit column,
; |t| <= 0.55 in the frustum) and z >= 28 r give |a| <= 2632 / r, so with
; |v| <= r, |a +- v| <= 127 (inline MULQ) for 26 <= r <= 101.  Clobbers all
AFSET:  call AFC
        ld bc,-CENX
        ex de,hl
        add hl,bc
        sra h
        rr l
        ld a,l
        ld (PW),a               ; row x: d = (x - CENX) / 2
        ld hl,CENY
        or a
        sbc hl,de
        sra h
        rr l
        ld a,l
        ld (PW+1),a             ; row y: d = (CENY - y) / 2
        ld hl,(PROJ.shx+1)      ; DE >>= s'
        ld (.sh+1),hl
        ld hl,XVERT+1           ; per column c: m_z, then rows x, y
        ld b,3
.c:     push bc
        push hl
        ld de,2*RS
        add hl,de
        ld a,(hl)
        ld (.mz+1),a
        pop hl
        ld de,PW
        call .e
        push hl
        ld de,RS
        add hl,de
        ld de,PW+1
        call .e
        pop hl
        ld de,MQS
        add hl,de
        pop bc
        djnz .c
        ret
.e:     push hl                 ; (HL) = a for m = (HL), d = (DE).  Keeps HL
        ld a,(de)
        ld b,a
.mz:    ld c,0                  ; SMC m_z
        call MULS
        add hl,hl
        ex de,hl                ; DE = 2 d m_z
        pop hl
        push hl
        ld a,(hl)
        ld h,a
        ld l,0
        or a
        sbc hl,de
        ex de,hl
.sh:    call 0                  ; SMC DE >>= s'
        ex de,hl
        call LOGC
        ld a,l
        pop hl
        ld (hl),a
        ret

; AFP: RV (1/256 px, y up) -> DE = centre x + RVX/256, HL = centre y -
; RVY/256, rounded (PROJ's outputs).  BLOBP: the next pattern point as RV.
; Clobbers A, DE, HL
BLOBP:  ld hl,0                 ; SMC pattern pointer
        ld a,(hl)
        ld (RVX+1),a            ; low bytes 0 (AFC)
        inc hl
        ld a,(hl)
        ld (RVY+1),a
        inc hl
        ld (BLOBP+1),hl
AFP:    ld hl,(RVY)
        ld de,128
        add hl,de
        ld e,h
        ld a,h
        rla
        sbc a,a
        ld d,a
.cy:    ld hl,0                 ; SMC centre y
        or a
        sbc hl,de
        push hl
        ld hl,(RVX)
        ld de,128
        add hl,de
        ld e,h
        ld a,h
        rla
        sbc a,a
        ld d,a
.cx:    ld hl,0                 ; SMC centre x
        add hl,de
        ex de,hl
        pop hl
        ret

; DSPT (F4f): A = vertex -> A = its POC byte once it is in the cache: $80 +
; point number, + $40 if off screen.  On its first use its PV entry is
; copied in (more than NPMAX points: the cache is marked not cached).  The
; caches are page-aligned (DSCACHE low byte 0).  Keeps DE.  Clobbers BC, HL
DSPT:   ld b,a
        add a,POC&255
        ld l,a
        ld h,SHIPWS>>8
        ld a,(hl)
        or a
        ret m                   ; already in
        push hl
        ld hl,(DSCACHE)
        ld l,5
        ld a,(hl)               ; NP
        cp NPMAX
        jr nc,.full
        inc (hl)
        push af
        push de
        add a,a
        add a,a
        add a,C_PT
        ld e,a
        ld d,h
        ld a,b
        add a,a
        add a,a
        ld l,a
        ld h,SHIPWS>>8
        ldi
        ldi
        ldi
        ldi
        pop de
        pop af
.mk:    pop hl
        or (hl)
        or $80
        ld (hl),a
        ret
.full:  dec l
        ld (hl),$FF
        jr .mk

; DSPR (F4f): add the record of a whole line, the point numbers in B, C (POC
; bytes).  Clobbers A, HL
DSPR:   ld a,2
        call DSRQ
        ret c
        ld a,b
        and $3F
        ld (hl),a
        inc l
        ld a,c
        and $3F
        ld (hl),a
        ret

; DSRQ (F4f): A = record size: NC, HL -> where it goes; or C: no room (more
; than CMAXL lines or past C_PT), the cache is marked not cached.  Clobbers A
DSRQ:   ld hl,(DSCACHE)
        ld l,6
        push de
        ld e,(hl)               ; next record
        add a,e
        cp C_PT+1
        jr nc,.f
        ld d,a
        ld l,4
        ld a,(hl)
        cp CMAXL                ; also stops at $FF
        jr nc,.f
        inc (hl)
        ld l,6
        ld (hl),d
        ld l,e
        pop de
        or a
        ret
.f:     ld l,4
        ld (hl),$FF
        pop de
        scf
        ret

;---- DRAWCACHE ----------------------------------------------------------------
; F4f: the points' low bytes to PV, then each record: LINE on its two points,
; or on the clipped ends it holds.  The caches are page-aligned
DRAWCACHE:
        ld (DSCACHE),hl
        push de
        ld l,4
        ld a,(hl)               ; NL
        inc a
        jr nz,.ok
        pop de
        scf
        ret
.ok:    push af
        inc l
        ld b,(hl)               ; NP
        ld l,C_PT
        ld de,PV
        inc b
        jr .pn
.p:     ld a,(hl)               ; x, y low bytes
        ld (de),a
        inc e
        inc l
        inc l
        ld a,(hl)
        ld (de),a
        inc e
        inc l
        inc l
.pn:    djnz .p
        pop bc                  ; B = NL+1
        ld l,C_RC
        jr .n
.l:     push bc
        ld a,(hl)
        inc l
        inc a
        jr z,.lc
        dec a                   ; two points
        ld e,(hl)
        inc l
        push hl
        ld h,PV>>8
        add a,a
        ld l,a
        ld b,(hl)
        inc l
        ld c,(hl)
        ld a,e
        add a,a
        ld l,a
        ld d,(hl)
        inc l
        ld e,(hl)
        jr .dl
.lc:    ld b,(hl)               ; a clipped line
        inc l
        ld c,(hl)
        inc l
        ld d,(hl)
        inc l
        ld e,(hl)
        inc l
        push hl
.dl:    call LINE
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

; VROT: HL -> vertex x,y,z: patch them into XVERT and run it.  Clobbers all
VROT:   ld a,(hl)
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
        jp XVERT

; VADD: RV = YZ + AX.  VSUB: RV = YZ - AX (the mirror vertex: m*(-x) =
; -(m*x) exactly in quarter squares).  Clobber A, DE, HL
        MACRO VSUM i, sub_
        ld hl,(YZW+i)
        ld de,(AXW+i)
        IF sub_
        or a
        sbc hl,de
        ELSE
        add hl,de
        ENDIF
        ld (RVX+i),hl
        ENDM
VADD:   VSUM 0,0
        VSUM 2,0
        VSUM 4,0
        ret
VSUB:   VSUM 0,1
        VSUM 2,1
        VSUM 4,1
        ret

; VPROJ: project RV for the vertex whose NEED byte DE points at: 0 there if
; on screen, else $40 (F4f); its screen x, y in PV.  Clobbers all
VPROJ:  push de
.pc:    call PROJ               ; SMC: PROJ, AFP (outline) or BLOBP (blob)
        ld b,h
        ld c,l
        call BOXPT              ; A = 0 on screen
        pop hl
        neg                     ; F4f: POC = 0 or $40 (off screen)
        sbc a,a
        and $40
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

;---- XVERT: YZW = M.(0,y,z), AXW = M.(x,0,0) (1/64 units), M and v patched in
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
        MACRO MROW dyz, dax     ; row r: YZ[r] = m1*y + m2*z, AX[r] = m0*x
        MULQ
        MULQ
        MULQ
        pop de
        pop hl
        add hl,de
        ld (dyz),hl
        pop hl
        ld (dax),hl
        ENDM
XVERT:  MROW YZW, AXW
.r1:    MROW YZW+2, AXW+2
.r2:    MROW YZW+4, AXW+4
        ret
RS      equ XVERT.r1-XVERT      ; row stride
MQS     equ (RS-10)/3           ; one MULQ
        ASSERT XVERT.r2-XVERT.r1 == RS && RS < 256

;---- PROJ: RVX..RVZ -> DE = screen x, HL = screen y (16-bit) -----------
; Pre-normalised per ship (DRAWSHIP patches Xc, Yc, Zc and the shifts):
;   qx = Xc + (RVX >> s), qy = Yc + (RVY >> s), M = Zc + (RVZ >> (s+4))
; Zc is 256..511 (s' = s - 1), so M is 128..767 (z within z_ship +- r,
; z_ship >= 2r).  offset = 16 q / M = 256 * X / Z by logarithms (LOGC):
; antilog(log|q| - log M + 4), exactly rounded from the 8.8 logs; offsets
; >= 256 px (off screen) take RECIP + PMUL so that clipping keeps precision.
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
        add hl,de               ; M (128..767)
        ld (LMV),hl
        call LOG16              ; HL = 256 log2 M
        ld de,-1024
        add hl,de
        ld (LOGP.lz+1),hl       ; SMC 256 (log2 M - 4)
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

LOG16:  LOGM
        ret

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
        ld hl,CACHE0            ; F4f: ship and face caches all $FF: not
        ld de,CACHE0+1          ; cached; blueprint $FFFF never matches
        ld bc,5*CACHESZ-1
        ld (hl),$FF
        ldir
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
        jp MKLOG

; MKLOG (MKRECIP falls into it): LOGLO/LOGHI[i] = round(256 log2 i), i =
; 1..511, and ALOG[f] = floor(256 2^(f/256)) - 256, from e(k) = 256 2^(k/512)
; in 9.23 fixed point: e(k+1) = e(k) + e(k) (2^(1/512) - 1), the product by
; Horner over the 11 set bits of 2^(1/512) - 1 to 32 bits.  ALOG[g] = e(2g);
; LOG[i] = 2048 + g for e(2g-1) <= i < e(2g+1); lower octaves LOG[2i] - 256.
; Exact: e(k) comes no nearer an integer than 6.2e-4, the recurrence's error
; stays below 1e-4 (tools/test_ship.py checks every entry).
MKLOG:  ld hl,0
        ld (EV),hl
        ld h,$80                ; e(0) = 256 << 23
        ld (EV+2),hl
        ld bc,LOGLO+256         ; -> LOG[i], i = 256
        xor a                   ; g
.g:     push af
        ld hl,(EV+2)            ; ALOG[g] = (e >> 23) - 256
        add hl,hl
        ld l,a
        ld a,h
        ld h,ALOG>>8
        ld (hl),a
        push bc
        call ESTEP              ; e(2g+1)
        pop bc
        ld hl,(EV+2)            ; HL = ceil(e >> 16)
        ld de,(EV)
        ld a,d
        or e
        jr z,.i
        inc hl
.i:     ld a,b                  ; while i << 7 < HL (i < e): LOG[i] = 2048+g
        sub LOGLO>>8
        cp LOGN
        jr nc,.n
        ld d,a
        ld e,c
        ex de,hl
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        ex de,hl
        or a
        sbc hl,de
        jr c,.n
        jr z,.n
        add hl,de
        pop af
        push af
        ld (bc),a
        inc b
        inc b
        ld a,8
        ld (bc),a
        dec b
        dec b
        inc bc
        jr .i
.n:     push bc
        call ESTEP              ; e(2g+2)
        pop bc
        pop af
        inc a
        jr nz,.g
        ld c,255                ; LOG[i] = LOG[2i] - 256, i = 255..1
.d:     ld l,c
        ld h,0
        add hl,hl
        ld de,LOGLO
        add hl,de
        ld a,(hl)
        ld e,c
        ld (de),a
        inc h
        inc h
        ld a,(hl)
        dec a
        inc d
        inc d
        ld (de),a
        dec c
        jr nz,.d
        ret
; ESTEP: e += e (2^(1/512) - 1) (33-bit intermediate sums).  Clobbers all
ESTEP:  ld hl,0
        ld d,h
        ld e,l                  ; x = 0 (HL:DE)
        exx
        ld hl,EGAP
        ld b,11
.t:     ld c,(hl)
        inc hl
        exx
        ex de,hl                ; x = (x + e) >> gap
        ld bc,(EV)
        add hl,bc
        ex de,hl
        ld bc,(EV+2)
        adc hl,bc
        rr h                    ; bit 32 back in
        rr l
        rr d
        rr e
        exx
        dec c
        jr z,.e
.s:     exx
        srl h
        rr l
        rr d
        rr e
        exx
        dec c
        jr nz,.s
.e:     djnz .t
        exx
        ex de,hl                ; e += x
        ld bc,(EV)
        add hl,bc
        ld (EV),hl
        ex de,hl
        ld bc,(EV+2)
        adc hl,bc
        ld (EV+2),hl
        ret
EGAP    db 2,1,2,1,5,3,1,4,1,2,10   ; Horner shifts, innermost first
EV      equ LQV                 ; e (4 bytes; LQV, LMV are free at start)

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
