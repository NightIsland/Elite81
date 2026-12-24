;=============================================================================
; dash.asm - F6: dashboard and 3D scanner; P2b: Elite/ELEET06 layout
;
; The dashboard is lines VIEWH..NLINES-1 (32 lines) of both buffers, in three
; panels split by vertical rules (LDIV, RDIV), labels in the 4x5 font
; (SCHR), rows ROWn 6 lines apart (label 5 lines, bar on its middle 3):
;   left    FS (our one shield; P2e: AS dropped), FU (fuel) (S1: the CT LT
;           labels dropped: nothing behind them): bars from LBX, 0-BARW px;
;           F8d: below them YELLOW / RED and ALERT (4x5 tokens, lines ALY..)
;   centre  scanner: ellipse SCA x SCB at SCX,SCY with a 45-degree view V;
;           one blip per slot: 2x2 head on a 1-px stick (Elite's SCAN);
;           compass circle top right with a dot toward the target (2x2 in
;           front, 1x2 behind)
;   right   SP bar; RL, DC markers (2x5, +-MRKH px about MRKX, scaled so
;           +-RLIM / +-PLIM reach end to end); EN: four energy banks of 64
;           (2-line bars from BKROW, the bottom bank fills first)
; Every bar is length = value * K / 256 with K from its full value, so each
; reaches BARW at full.
; DINIT draws the static frame into buffer A and copies it to B.  Per update
; DASH redraws only what changed in DRAWBUF's buffer, against that buffer's
; last-drawn state (DSTA, DSTSZ apart): a bar whose value changed grows in
; ink or shrinks in paper; markers, compass dot and blips are EOR'd off at
; their old place and on at the new one, so the frame under them is restored
; exactly.
; F8d alert: Red while CRED (frames, set to RHOLD by OUCH: any hit) is not 0,
; counted down here by UFR; else Yellow while CPEND bit 7 (CBUPD: a live
; hostile, not exploding); else none.  The state (0, TK_YEL, TK_RED) is the
; last byte of each buffer's DSTA; on a change the old words are EORed off
; and the new on (text is EOR), so an unchanged alert costs ~120 T.
;
; Scanner mapping (word high bytes h of x, y, z, valid -64..63; a slot whose
; 24-bit coordinate is outside -16384..16383 is not shown):
;   x = (SCX + hx - hx/4) & $FE         (+-48 px)
;   base = SCY - clamp(hz/4, -14, 14)   (point on the ellipse plane)
;   head row = clamp(base - hy/4, YTOP, YBOT); head rows row-1, row
;   stick rows strictly between base and the head (base included)
; Compass: |x|,|y|,|z| scaled alike to <= 63, len = isqrt(sum of squares),
; d = c*CDOT/len (recomputed only when the scaled vector changes).
;
; Inputs: USPEED, KR+KRATE (roll), KP+KRATE (pitch) from F5/F8b; DENRG, DSHLD
; (0-255, F8; DINIT sets 255); CRED, CPEND (F8, F8d: the alert; DASH counts
; CRED down; GINIT's token table for the words); FUEL (F11, 0-FUELMX); DCPTR = block with 24-bit
; S_X,S_Y,S_Z and S_TYPE ($FF = none), 0 = none (F7 points it at the planet).
;
; Entry points (none touch IX, IY or AF'; MKSQ must have run)
;   DINIT    clear the dashboard of both buffers, draw the frame in both,
;            reset the state.  Keeps DRAWBUF.             Clobbers all
;   DASH     update the dashboard in DRAWBUF.  Leaves GMODE ink.
;                                                         Clobbers all
;   DREST    DRAWBUF's dashboard lines and state = the other buffer's
;            (P2e: after a full-screen screen in flight)  Clobbers all
;=============================================================================

SCX     equ 128                 ; scanner centre and half axes
SCY     equ VIEWH+16
SCA     equ 47
SCB     equ 15
YTOP    equ VIEWH+2             ; head row limits (head covers row-1, row)
YBOT    equ NLINES-1
LDIV    equ 48                  ; panel rules
RDIV    equ 208
CPX     equ 196                 ; compass centre, circle radius, dot radius
CPY     equ VIEWH+10
CPR     equ 8
CDOT    equ 6
ROW0    equ VIEWH+2             ; text rows (6 lines): label on ROWn..+4,
ROW1    equ VIEWH+8             ; bar on ROWn+1..+3, marker on ROWn..+4
ROW2    equ VIEWH+14
ROW3    equ VIEWH+20
ROW4    equ VIEWH+26
LX      equ 2                   ; labels: left, right
RX      equ 210
LBX     equ 14                  ; bars start: left, right panel
RBX     equ 222
BARW    equ 31                  ; bar length at full
BARH    equ 3                   ; bar lines (banks: 2)
BKROW   equ VIEWH+20            ; energy banks: tops BKROW, +3, +6, +9
MRKX    equ RBX+14              ; roll / pitch marker centre (even)
MRKH    equ 14                  ; marker offset at full rate
MRKL    equ 5                   ; marker lines
ALY     equ VIEWH+16            ; F8d: alert words, lines ALY..+4, +6..+10
KOF     macro full              ; bar K: full value -> BARW
        db (BARW*256+full-1)/full
        endm
RLK     equ (MRKH*128+RLIM-1)/RLIM      ; marker offset = |rate|*K/128
PLK     equ (MRKH*128+PLIM-1)/PLIM
        ASSERT NLINES-VIEWH == 32 && BKROW+11 <= NLINES && ROW4+5 <= NLINES
        ASSERT (ALY-TXMY) % 6 == 0 && ALY > ROW1+5 && ALY+11 <= NLINES && TXMX == LX
        ASSERT RLK < 256 && PLK < 256 && (MRKX & 1) == 0
        ASSERT LBX+BARW < LDIV && RBX+BARW < 256 && MRKX+MRKH+1 < 256
        ASSERT SCX+48+2 < CPX-CPR && CPX+CPR < RDIV && CPY-CPR > VIEWH

DENRG   equ DASHWS              ; inputs (F8)
DSHLD   equ DASHWS+1
DCPTR   equ DASHWS+2            ; compass target block (F7), 0 = none
DCN     equ DASHWS+4            ; compass: scaled |x|,|y|,|z|, signs (x,y,z = bits 2,1,0)
DCLAST  equ DASHWS+8            ; DCN of the last DCDOT
DCDOT   equ DASHWS+12           ; its dot: x, top row, rows (+$80 = 1 px)
DNEW    equ DASHWS+15           ; object being placed: x (0 = none), c, e
DOP     equ DASHWS+18           ; next object state
DEAB    equ DASHWS+20           ; ellipse: b, a, cy, cx
DFIT    equ DASHWS+24           ; compass work: 3 x 24-bit
DCRAW   equ DASHWS+33           ; target position of the last DCN (9)
DSTA    equ DASHWS+$40          ; per buffer: values drawn by the bars FS,
DSTSZ   equ 33                  ; FU, SP, then DENRG, banks 1-4 (bottom first),
NBARS   equ 8                   ; then 3-byte objects: RL, DC, compass, blips,
                                ; then the alert (F8d: 0, TK_YEL or TK_RED)
        ASSERT NBARS+3*(3+NSLOT)+1 == DSTSZ && DSTA+2*DSTSZ <= DASHWS+256
        ASSERT (DSTA+2*DSTSZ-1)>>8 == DASHWS>>8     ; inc l over the state
        ASSERT (DASHWS & $FF) == 0

DASH_START:

;---- DINIT ------------------------------------------------------------------
DINIT:  ld a,(DRAWBUF)
        push af
        ld a,SCREEN>>8
        ld (DRAWBUF),a
        ld c,VIEWH
        ld a,NLINES-VIEWH
        call CLRLINES
        ld a,GM_INK
        call GMODE
        ld hl,DFRAME            ; lines
.f:     ld a,(hl)
        inc a
        jr z,.fe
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
        jr .f
.fe:    ld bc,SCA*256+SCB       ; scanner ellipse, compass circle
        ld de,SCX*256+SCY
        call ELL
        ld bc,CPR*256+CPR
        ld de,CPX*256+CPY
        call ELL
        ld de,DLAB              ; labels (4x5): x, line, rows, 2 chars a row
.t:     ld a,(de)
        cp $FE
        jr z,.te
        ld c,a
        inc de
        ld a,(de)
        inc de
        ld l,a
        ld h,SCREEN>>(8+5)      ; HL = SCREEN + 32 * line
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        ld a,(de)
        inc de
        ld b,a
.r:     push bc
        push hl
        ld (SCL),hl
        ld a,c
        ld (SCPX),a
        ld b,2
.c:     ld a,(de)
        inc de
        push bc
        push de
        call SCHR
        pop de
        pop bc
        djnz .c
        pop hl
        ld bc,6*32
        add hl,bc
        pop bc
        djnz .r
        jr .t
.te:    ld a,SCREEN_B>>8        ; same frame in B (S1: DREST; the state
        ld (DRAWBUF),a          ; it copies is cleared below)
        call DREST
        pop af
        ld (DRAWBUF),a
        ld hl,$FFFF             ; full energy and shield (placeholder for F8)
        ld (DENRG),hl
        ld hl,SLOTS             ; compass stub: slot 0 (F7: the planet)
        ld (DCPTR),hl
        ld hl,DCN               ; nothing drawn (bars 0, objects x = 0)
        ld bc,DSTA+2*DSTSZ-DCN-1
        xor a
        jp FILL
        ASSERT (SCREEN & $1FFF) == 0

;---- DREST ------------------------------------------------------------------
DREST:  ld a,(DRAWBUF)
        cp SCREEN>>8
        ld hl,SCREEN_B+VIEWH*32 ; B -> A
        ld de,SCREEN+VIEWH*32
        ld bc,(NLINES-VIEWH)*32
        jr z,.a
        ex de,hl                ; A -> B
.a:     push af
        ldir
        pop af
        ld hl,DSTA+DSTSZ        ; the state likewise (B = 0 after LDIR)
        ld de,DSTA
        ld c,DSTSZ
        jr z,.b
        ex de,hl
.b:     ldir
        ret

;---- DASH -------------------------------------------------------------------
DASH:   ld a,(DRAWBUF)
        cp SCREEN>>8
        ld hl,DSTA
        jr z,.b
        ld hl,DSTA+DSTSZ
.b:     ld de,DBSH              ; ---- bars: FS (our one shield)
        ld a,(DSHLD)
        ld c,ROW0+1
        call BARV
        ld de,DBFU              ; FU
        ld a,(FUEL)
        ld c,ROW1+1
        call BARV
        ld de,DBSP              ; SP
        ld a,(USPEED)
        ld c,ROW0+1
        call BARV
        ld a,(DENRG)            ; energy banks of 64, bottom first
        cp (hl)                 ; (skipped while the energy is unchanged)
        ld (hl),a
        inc hl                  ; (no flags)
        jr nz,.kb
        inc l
        inc l
        inc l
        inc l
        jr .ke
.kb:    ld de,DBEN
        ld c,BKROW+9
        ld b,4
.k:     push bc
        push af
        cp 64
        jr c,.k1
        ld a,63
.k1:    call BARV
        pop af
        pop bc
        sub 64
        jr nc,.k2
        xor a
.k2:    dec c
        dec c
        dec c
        djnz .k
.ke:    ld (DOP),hl
        ld a,(KR+KRATE)         ; ---- roll, pitch markers (F8b rates)
        ld e,RLK
        ld c,ROW1
        call MARKR
        ld a,(KP+KRATE)
        ld e,PLK
        ld c,ROW2
        call MARKR
        ld hl,(DCPTR)           ; ---- compass
        ld a,h
        or l
        jr z,.cn
        push hl
        ld de,S_TYPE
        add hl,de
        ld a,(hl)
        pop hl
        inc a
        jr z,.cn
        ld de,DCRAW             ; same position as last time: same dot
        ld b,9
.rc:    ld a,(de)
        cp (hl)
        jr nz,.rn
        inc hl
        inc de
        djnz .rc
        jr .co
.rn:    ld hl,(DCPTR)
        ld de,DCRAW
        ld bc,9
        ldir
        call CFIT
        jr nz,.cf
        ld hl,DCRAW             ; zero vector: no dot, recompute next time
        inc (hl)
        jr .cn
.cf:    ld hl,DCN               ; recompute the dot only if DCN changed
        ld de,DCLAST
        ld b,4
.cc:    ld a,(de)
        cp (hl)
        jr nz,.cw
        inc hl
        inc de
        djnz .cc
        jr .co
.cw:    ld hl,DCN
        ld de,DCLAST
        ld bc,4
        ldir
        call CDOTXY
.co:    ld hl,DCDOT
        ld de,DNEW
        ld bc,3
        ldir
        jr .cd
.cn:    xor a
        ld (DNEW),a
.cd:    call DOBJC
        ld hl,SLOTS             ; ---- scanner
        ld b,NSLOT
.sl:    push bc
        push hl
        call BLIPN
        ld de,DRBLIP
        call DOBJP
        pop hl
        ld de,SHIPSZ
        add hl,de
        pop bc
        djnz .sl
        ld de,CRED              ; ---- F8d: Red / Yellow Alert, left panel
        ld hl,UFR               ; Red: hit (OUCH) within RHOLD frames
        ld a,(de)
        sub (hl)
        jr nc,$+3
        xor a
        ld (de),a
        ld a,TK_RED
        jr nz,.as
        ld a,(CPEND)            ; Yellow: a live hostile (bit 7, CBUPD)
        add a,a
        sbc a,a
        and TK_YEL
.as:    ld hl,(DOP)             ; this buffer's alert byte (after the blips)
        cp (hl)
        ret z
        ld b,(hl)
        ld (hl),a
        push af
        ld a,b                  ; text is EOR: the old words off, the new on
        call .pr
        pop af
.pr:    or a
        ret z
        push af
        ld bc,(ALY-TXMY)/6      ; TXAT: x TXMX (= LX), line ALY
        call TXAT
        pop af
        call TPRINT
        ld a,TK_ALRT            ; "ALERT" on the next row
        jp TPRINT

; BARV: A = value, (HL) = value drawn (updated), C = top line, DE = bar
; (K, x, lines): length = value*K/256 from x, drawing only the difference
; (then GMODE ink).  HL += 1, DE kept.  Clobbers A, BC
BARV:   ld b,(hl)
        ld (hl),a
        inc hl
        cp b
        ret z
        push hl
        push de
        push bc                 ; C = line
        ld h,b
        ex de,hl                ; HL = bar, D = old value
        ld e,(hl)               ; K
        inc hl
        push hl
        push de
        call MUL8               ; new length
        pop de
        ld c,a
        ld a,d
        push bc
        call MUL8               ; old length
        pop bc
        ld b,a                  ; B = old, C = new length
        pop hl                  ; x, lines
        ld a,c
        cp b
        jr z,.x
        ld e,GM_INK             ; grow: ink old..new-1
        jr nc,.g
        ld e,GM_PAPER           ; shrink: paper new..old-1
        ld a,b
        ld b,c
.g:     dec a                   ; A = last, B = first (lengths)
        add a,(hl)
        ld d,a
        ld a,b
        add a,(hl)
        ld b,a
        inc hl
        ld a,e
        call GMODE
        ld a,(hl)
        pop hl
        ld c,l
.r:     push af
        push bc
        push de
        call HSPAN
        pop de
        pop bc
        inc c
        pop af
        dec a
        jr nz,.r
        ld a,GM_INK
        call GMODE
        jr .y
.x:     pop bc
.y:     pop de
        pop hl
        ret

; MUL8: HL = A*E unsigned, A = H.  Clobbers B, D (not when A = 0)
MUL8:   ld h,a
        ld l,0
        or a
        ret z
        ld d,l
        ld b,8
.l:     add hl,hl
        jr nc,.n
        add hl,de
.n:     djnz .l
        ld a,h
        ret

; MARKR: A = rate (signed), E = K, C = top line: marker at MRKX +
; |rate|*K/128 (rate's sign), 2x5 object
MARKR:  ld b,a
        bit 7,a
        jr z,.p
        neg
.p:     push bc
        call MUL8
        add hl,hl
        ld a,h
        pop bc
        bit 7,b
        jr z,.q
        neg
.q:     add a,MRKX
        and $FE
        ld hl,DNEW
        ld (hl),a
        inc hl
        ld (hl),c
        inc hl
        ld (hl),MRKL
DOBJC:  ld de,DRCOL
DOBJP:  ld hl,(DOP)
        call DOBJ
        ld (DOP),hl
        ret

; DOBJ: HL = object state (x, c, e; x = 0: none), DNEW = new state,
; DE = draw routine (EOR; B = x, C = c, E = e).  If they differ, draw the old
; (erasing it) and the new, and store it.  HL += 3.  Clobbers all
DOBJ:   ld (.dr+1),de
        ld de,DNEW
        ld b,3
        push hl
.c:     ld a,(de)
        cp (hl)
        jr nz,.ch
        or a                    ; none, still none (only x can be 0)
        jr z,.e
        inc de
        inc hl
        djnz .c
.e:     pop hl
        jr .x
.ch:    pop hl
        push hl
        call .ld
        ld hl,DNEW
        call .ld
        pop de
        push de
        ld hl,DNEW
        ld bc,3
        ldir
        pop hl
.x:     inc hl
        inc hl
        inc hl
        ret
.ld:    ld a,(hl)
        or a
        ret z
        ld b,a
        inc hl
        ld c,(hl)
        inc hl
        ld e,(hl)
.dr:    jp 0                    ; SMC

; DRBLIP: B = x (even), C = head row, E = base row: 2x2 head on rows C-1, C;
; 1-px stick on the rows strictly between base and head, base included
DRBLIP: push bc
        push de
        dec c
        ld e,2
        call DRCOL
        pop de
        pop bc
        ld a,e
        sub c                   ; base - head
        jr c,.dn
        ret z
        inc c                   ; head above: rows head+1..base
        jr .st
.dn:    cpl                     ; head below: rows base..head-2
        or a
        ret z
        ld c,e
.st:    or $80
        ld e,a

; DRCOL: EOR B = x (even), C = top row, E = rows (+$80: 1 px wide, else 2)
DRCOL:  call ADDR
        ld a,b
        and 7
        add a,PIXTAB&255
        ld b,e
        ld e,a
        ld d,PIXTAB>>8
        ld a,(de)
        bit 7,b
        jr nz,.s
        ld d,a
        rrca
        or d
.s:     res 7,b
        ld c,a
.l:     ld a,(hl)
        xor c
        ld (hl),a
        ld a,l
        add a,32
        ld l,a
        jr nc,.n
        inc h
.n:     djnz .l
        ret

; BLIPN: DNEW = blip of the ship block at HL (x = 0: empty / out of range)
BLIPN:  xor a
        ld (DNEW),a
        push hl
        ld de,S_TYPE
        add hl,de
        ld a,(hl)
        pop hl
        inc a
        ret z
        call SCRD               ; x
        ret nz
        ld b,a
        call SCRD               ; y
        ret nz
        ld c,a
        call SCRD               ; z
        ret nz
        sra a
        sra a
        add a,14                ; clamp hz/4 to -14..14
        jp p,.z1
        xor a
.z1:    cp 29
        jr c,.z2
        ld a,28
.z2:    neg
        add a,SCY+14
        ld e,a                  ; base
        ld a,c
        sra a
        sra a
        ld d,a
        ld a,e
        sub d                   ; head row
        cp YTOP
        jr nc,.y1
        ld a,YTOP
.y1:    cp YBOT+1
        jr c,.y2
        ld a,YBOT
.y2:    ld (DNEW+1),a
        ld a,e
        ld (DNEW+2),a
        ld a,b                  ; x = SCX + hx - hx/4
        sra a
        sra a
        neg
        add a,b
        add a,SCX
        and $FE
        ld (DNEW),a
        ret

; SCRD: A = high byte of the 24-bit coordinate at HL, HL += 3; Z if it is
; within -16384..16383.  Clobbers D
SCRD:   inc hl
        ld d,(hl)
        inc hl
        ld a,d
        rla
        sbc a,a
        xor (hl)                ; sign byte consistent?
        inc hl
        ret nz
        ld a,d
        add a,$40
        and $80
        ld a,d
        ret

; CFIT: DCN = |x|,|y|,|z| of the 24-bit position in DCRAW scaled alike to
; <= 63, then the signs.  Z = zero vector.  Clobbers all
CFIT:   ld hl,DCRAW
        ld de,DFIT
        ld bc,9
        ldir
        ld hl,DFIT
        ld bc,$0300
.a:     inc hl
        inc hl
        ld a,(hl)
        dec hl
        dec hl
        add a,a
        rl c
        bit 0,c
        jr z,.p
        xor a                   ; negate
        sub (hl)
        ld (hl),a
        inc hl
        ld a,0
        sbc a,(hl)
        ld (hl),a
        inc hl
        ld a,0
        sbc a,(hl)
        ld (hl),a
        dec hl
        dec hl
.p:     inc hl
        inc hl
        inc hl
        djnz .a
        ld a,c
        ld (DCN+3),a
        ld hl,DFIT              ; words: bytes 1,2 if any top byte is set
        ld a,(DFIT+2)
        ld b,a
        ld a,(DFIT+5)
        or b
        ld b,a
        ld a,(DFIT+8)
        or b
        jr z,.w
        inc hl
.w:     push hl
        ld de,0                 ; OR of the words
        ld b,3
.o:     ld a,(hl)
        or e
        ld e,a
        inc hl
        ld a,(hl)
        or d
        ld d,a
        inc hl
        inc hl
        djnz .o
        pop hl
        ld a,d
        or e
        ret z
        ld c,0                  ; shifts until the OR is below 64
.s:     ld a,d
        or a
        jr nz,.sh
        ld a,e
        cp 64
        jr c,.sd
.sh:    srl d
        rr e
        inc c
        jr .s
.sd:    ld de,DCN
        ld b,3
.v:     push bc
        ld a,(hl)
        inc hl
        push hl
        ld h,(hl)
        ld l,a
        ld b,c
        inc b
        jr .k
.kk:    srl h
        rr l
.k:     djnz .kk
        ld a,l
        ld (de),a
        inc de
        pop hl
        inc hl
        inc hl
        pop bc
        djnz .v
        or 1                    ; NZ
        ret

; CDOTXY: DCDOT from DCN
CDOTXY: ld hl,0
        ld de,DCN
        ld b,3
.q:     push bc
        push hl
        ld a,(de)
        inc de
        ld b,a
        ld c,a
        push de
        call MULS
        pop de
        pop bc
        add hl,bc
        pop bc
        djnz .q
        call SQRT
        ld (.len+1),a
        ld a,(DCN+3)
        ld e,a
        ld a,(DCN)
        call .sc
        bit 2,e
        jr z,.x
        neg
.x:     add a,CPX
        and $FE
        ld (DCDOT),a
        ld a,(DCN+1)
        call .sc
        bit 1,e
        jr nz,.y
        neg
.y:     add a,CPY-1
        ld (DCDOT+1),a
        ld a,e
        rrca
        and $80
        or 2
        ld (DCDOT+2),a
        ret
.sc:    push de                 ; A = A*CDOT/len (A <= len)
        ld b,a
        ld c,CDOT
        call MULS
        ld a,h
.len:   ld c,0                  ; SMC
        call DIV8
        ld a,l
        pop de
        ret

;---- ELL: ellipse, B = half width, C = half height, D = cx, E = cy; 64
; chords in the current mode, points rounded from 127*cos, 127*sin
ELL:    ld (DEAB),bc
        ld (DEAB+2),de
        xor a
        call EPT
        xor a
.l:     add a,4
        push af
        push bc
        call EPT
        pop de
        push bc
        call LINE
        pop bc
        pop af
        jr nz,.l
        ret
EPT:    push af                 ; B, C = point at angle A
        call COS
        ld c,a
        ld a,(DEAB+1)
        ld b,a
        call MULS
        call .r7
        ld hl,DEAB+3
        add a,(hl)
        ld (.x+1),a
        pop af
        call SIN
        ld c,a
        ld a,(DEAB)
        ld b,a
        call MULS
        call .r7
        neg
        ld hl,DEAB+2
        add a,(hl)
        ld c,a
.x:     ld b,0                  ; SMC
        ret
.r7:    ld de,64                ; A = round(HL / 128)
        add hl,de
        add hl,hl
        ld a,h
        ret

;---- data -------------------------------------------------------------------
DFRAME  db 0,VIEWH,255,VIEWH                    ; rule
        db LDIV,VIEWH+1,LDIV,NLINES-1           ; panel rules
        db RDIV,VIEWH+1,RDIV,NLINES-1
        db SCX,SCY,SCX-32,SCY-11                ; scanner: 45-degree view
        db SCX,SCY,SCX+32,SCY-11
        db $FF
DLAB    db LX,ROW0,2,$2B,$38,$2B,$3A    ; FS FU (P2e: no AS; S1: no CT, LT)
        db RX,ROW0,3,$38,$35,$37,$31,$29,$28    ; SP RL DC  (ZX81 codes)
        db RX,BKROW+3,1,$2A,$33                 ; EN
        db $FE
DBSH    KOF 255                                 ; bars: K, x, lines
        db LBX,BARH
DBFU    KOF FUELMX
        db LBX,BARH
DBSP    KOF SPMAX
        db RBX,BARH
DBEN    KOF 63
        db RBX,2

DASH_END:
