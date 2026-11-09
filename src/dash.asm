;=============================================================================
; dash.asm - F6: dashboard and 3D scanner
;
; The dashboard is lines VIEWH..NLINES-1 (32 lines) of both buffers:
;   left    SH / EN / SP bars (ink spans from BARX, 4 lines, 0-63 px)
;   centre  scanner: ellipse SCA x SCB at SCX,SCY with a 45-degree view V;
;           one blip per slot: 2x2 head on a 1-px stick (Elite's SCAN)
;   right   RL / DC markers (2x4, +-12 px about MRKX), compass circle with
;           a dot toward the target (2x2 in front, 1x2 behind)
; DINIT draws the static frame into buffer A and copies it to B.  Per update
; DASH redraws only what changed in DRAWBUF's buffer, against that buffer's
; last-drawn state (DSTA, DSTSZ apart): bars grow in ink or shrink in paper;
; markers, compass dot and blips are EOR'd off at their old place and on at
; the new one, so the frame under them is restored exactly.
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
; Inputs: USPEED, KR+KRATE (roll), KP+KRATE (pitch) from F5/F8b; DENRG, DSHLD (0-255,
; F8 to write; DINIT sets 255); DCPTR = block with 24-bit S_X,S_Y,S_Z and
; S_TYPE ($FF = none), 0 = none.  DINIT points it at slot 0 until F7.
;
; Entry points (none touch IX, IY or AF'; MKSQ must have run)
;   DINIT    clear the dashboard of both buffers, draw the frame in both,
;            reset the state.  Keeps DRAWBUF.             Clobbers all
;   DASH     update the dashboard in DRAWBUF.  Leaves GMODE ink.
;                                                         Clobbers all
;=============================================================================

SCX     equ 128                 ; scanner centre and half axes
SCY     equ VIEWH+16
SCA     equ 47
SCB     equ 15
YTOP    equ VIEWH+2             ; head row limits (head covers row-1, row)
YBOT    equ NLINES-1
CPX     equ 240                 ; compass centre, circle radius, dot radius
CPY     equ SCY
CPR     equ 12
CDOT    equ 10
BARX    equ 16                  ; bars start (after a 2-char label)
MRKX    equ 208                 ; roll / pitch marker centre
ROW0    equ VIEWH+2             ; text rows (8 lines); bars and markers
ROW1    equ VIEWH+11            ; on rows ROWn+2..ROWn+5
ROW2    equ VIEWH+20
        ASSERT NLINES-VIEWH == 32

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
DSTA    equ DASHWS+$40          ; per buffer: bars SH, EN, SP (length), then
DSTSZ   equ 32                  ; 3-byte objects: RL, DC, compass, NSLOT blips
        ASSERT 3+3*(3+NSLOT) <= DSTSZ && DSTA+2*DSTSZ <= DASHWS+256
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
        ld de,DLAB              ; labels
.t:     ld a,(de)
        cp $FE
        jr z,.te
        ld b,a
        inc de
        ld a,(de)
        ld c,a
        inc de
        call ADDR
        call PSTR
        inc de
        jr .t
.te:    ld hl,SCREEN+VIEWH*32   ; same frame in B
        ld de,SCREEN_B+VIEWH*32
        ld bc,(NLINES-VIEWH)*32
        ldir
        pop af
        ld (DRAWBUF),a
        ld hl,$FFFF             ; full energy and shield (placeholder for F8)
        ld (DENRG),hl
        ld hl,SLOTS             ; compass stub: slot 0 (F7: the planet)
        ld (DCPTR),hl
        ld hl,DCN               ; nothing drawn (bars 0, objects x = 0)
        ld de,DCN+1
        ld bc,DSTA+2*DSTSZ-DCN-1
        ld (hl),0
        ldir
        ret

;---- DASH -------------------------------------------------------------------
DASH:   ld a,(DRAWBUF)
        cp SCREEN>>8
        ld hl,DSTA
        jr z,.b
        ld hl,DSTA+DSTSZ
.b:     ld a,(DSHLD)            ; ---- bars
        rrca
        rrca
        and 63
        ld c,ROW0+2
        call BAR
        ld a,(DENRG)
        rrca
        rrca
        and 63
        ld c,ROW1+2
        call BAR
        ld a,(USPEED)           ; 1.5 * speed: 0-60
        ld b,a
        srl a
        add a,b
        ld c,ROW2+2
        call BAR
        ld (DOP),hl
        ld a,(KR+KRATE)         ; ---- roll, pitch markers (F8b rates)
        sra a
        IF RLIM > 24
        sra a
        ENDIF
        ld c,ROW0+2
        call MARK
        ld a,(KP+KRATE)
        sra a
        ld c,ROW1+2
        call MARK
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
        ret

; BAR: A = length (0-63), (HL) = length drawn, C = top row: 4 lines from
; BARX, drawing only the difference (then GMODE ink).  HL += 1.  Clobbers
; A, BC, DE
BAR:    ld b,(hl)
        ld (hl),a
        inc hl
        cp b
        ret z
        push hl
        ld e,GM_INK
        jr nc,.g                ; grow: ink old..new-1
        ld e,GM_PAPER           ; shrink: paper new..old-1
        ld d,b
        ld b,a
        ld a,d
.g:     add a,BARX-1
        ld d,a
        ld a,b
        add a,BARX
        ld b,a
        ld a,e
        call GMODE
        ld a,4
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
        pop hl
        ret

; MARK: A = offset from MRKX, C = top row: 2x4 marker object
MARK:   add a,MRKX
        and $FE
        ld hl,DNEW
        ld (hl),a
        inc hl
        ld (hl),c
        inc hl
        ld (hl),4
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
        db SCX,SCY,SCX-32,SCY-11                ; scanner: 45-degree view
        db SCX,SCY,SCX+32,SCY-11
        db MRKX-12,ROW0+7,MRKX+13,ROW0+7        ; marker tracks
        db MRKX-12,ROW1+7,MRKX+13,ROW1+7
        db $FF
DLAB    db 0,ROW0,$38,$2D,$FF                   ; SH  (ZX81 codes)
        db 0,ROW1,$2A,$33,$FF                   ; EN
        db 0,ROW2,$38,$35,$FF                   ; SP
        db 176,ROW0,$37,$31,$FF                 ; RL
        db 176,ROW1,$29,$28,$FF                 ; DC
        db $FE

DASH_END:
