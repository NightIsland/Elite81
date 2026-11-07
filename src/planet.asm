;=============================================================================
; planet.asm - F7: planet, sun, Coriolis station, safe zone
;
; Scale: 1 unit = 3 Elite units for the system: planet radius 8,192 (Elite
; 24,576), station 21,845 from the planet's centre (Elite 65,536), sun
; radius 65,536.  Ships keep their blueprint scale (Cobra 1/2.36 of Elite,
; Coriolis 1/2.58, the largest that fits |c| <= 62).
;
; Bodies (PLWS): planet and sun are 24-bit positions (camera space, like
; ship blocks); the station is a full ship block (STBLK, S_TYPE T_CORIOLIS).
; Per update (PLMOVE, after F5's ship loop) they are rotated by our roll and
; pitch (F5's ROT2 with SHEAR's 24-bit mode, USH = $81) and moved back by our
; speed; the station spins about its nose.  While the station is within
; +-16,383 in every axis it lives in a free ship slot instead (copied in, its
; cache invalidated), so F5 moves, tidies, draws, caches and schedules it like
; a ship; when F5 drops it at range it is copied back (sign bytes restored).
; STPTR points to whichever block holds it; PLSAFE = 1 while it is in a slot
; (the safe zone).  Placed with its slot facing the planet.
;
; Drawing (PLDRAW, per buffer after F5's box clears, before the ships): each
; body's box from two updates ago is cleared, then each is projected: shift
; x,y,z right by j until z < 8192 (z >= 4096 required), M = z >> 5, 1/z from
; F4's RECIP[M] ~ 2^27/z: sx = 128 + x*RECIP >> 19, sy likewise,
; r = RECIP >> (19 - log2 R + j), rounded.  Drawn if r < 256 and the circle touches
; the view.  Planet: polygon of 8 / 16 / 32 sides (r < 8 / 40 / else), the
; points r*cos from SINTAB (one quadrant, the rest by rotation), LINE16.
; Sun: filled disc, midpoint circle, one HSPAN per row (clipped).
;
; Entry points (none touch IX, IY or AF'; all clobber everything)
;   PLINIT   bodies at their start positions, PLON = 1 (F7 is idle until
;            this is called: PLON = 0)
;   PLMOVE   one update of the bodies (F5's STEPF, after the ship loop)
;   PLDRAW   clear and draw planet and sun in DRAWBUF, current GMODE ink
;            (F5's STEPF, after the ship box clears)
;   SH24X    SHEAR's 24-bit mode (jumped to from SHEAR, not called):
;            24-bit (dest) += B * 24-bit (HL) / 256, rounded
; Interface for others: PPOS (planet x,y,z 24-bit; PLINIT points F6's
; DCPTR at it, PPOS+S_TYPE = 0), SPOS (sun), STPTR, PLSAFE.
;=============================================================================

PPOS    equ PLWS                ; planet x, y, z (24-bit), and a "block" for
SPOS    equ PLWS+$09            ; F6's compass: PPOS+S_TYPE = PLTYP; sun
PLON    equ PLWS+$12            ; 0 = F7 idle
STPTR   equ PLWS+$13            ; station: STBLK or its slot
PLSAFE  equ PLWS+$15            ; 1 = in the station's safe zone
PBP     equ PLWS+$16            ; box being written
PSX     equ PLWS+$18            ; centre, radius
PSY     equ PLWS+$1A
PR      equ PLWS+$1C
PLTYP   equ PLWS+$1D            ; 0: the planet's S_TYPE for DCPTR (not $FF)
STBLK   equ PLWS+$1E            ; station block while not in a slot
PBOX    equ PLWS+$42            ; [buffer][planet, sun] boxes (16)
PT      equ PLWS+$52            ; projection: shifted x, y, z (9)
PSTEP   equ PLWS+$5B            ; polygon angle step, angle
PTH     equ PLWS+$5C
PP      equ PLWS+$5D            ; previous point x, y (words)
DXX     equ PLWS+$61            ; disc: x, y, error, half-width, row
DYY     equ PLWS+$62
DERR    equ PLWS+$63
SHW     equ PLWS+$65
SROW    equ PLWS+$66
PCT     equ PLWS+$80            ; r*cos(a) for a = 0..64 (by angle)
PLRS    equ 6                   ; 19 - log2 radius: planet 8,192
SURS    equ 3                   ;                   sun 65,536
        ASSERT (PLWS & $FF) == 0 && SROW < PCT && PLTYP == PPOS+S_TYPE && STBLK+SHIPSZ <= PBOX

PLANET_START:

;---- PLINIT -----------------------------------------------------------------
PLINIT: ld hl,PLWS              ; all 0, boxes empty
        ld de,PLWS+1
        ld bc,$7F
        ld (hl),b
        ldir
        ld hl,PLPOS             ; planet, sun, station positions
        ld de,PLWS
        ld c,18
        ldir
        ld de,STBLK
        ld c,9
        ldir
        ld hl,PBOX
        ld de,PBOX+1
        ld c,15
        ld (hl),$FF
        ldir
        ld a,$40                ; station axes = ours: slot (nose) to the planet
        ld (STBLK+S_SIDE+1),a
        ld (STBLK+S_ROOF+3),a
        ld (STBLK+S_NOSE+5),a
        ld a,T_CORIOLIS
        ld (STBLK+S_TYPE),a
        ld hl,STBLK
        ld (STPTR),hl
        ld a,1
        ld (PLON),a
        ld hl,PPOS              ; F6's compass points at the planet
        ld (DCPTR),hl
        ret
PLPOS   d24 0,0,23845                   ; planet: 21,845 beyond the station
        d24 -400000,150000,1000000      ; sun: ahead, up and left
        d24 0,0,2000                    ; station

;---- PLMOVE -----------------------------------------------------------------
PLMOVE: ld a,(PLON)
        or a
        ret z
        xor a
        ld (UBIT),a             ; ROTPL below marks no slot dirty
        ld de,UAX+2
        ld c,0
        call PLR                ; planet and sun: roll, pitch
        ld de,UAX+6
        ld c,2
        call PLR
        ld a,(UDZ)              ; z -= dz: planet, sun
        ld c,a
        ld hl,PPOS+6
        call ZSUB
        ld l,SPOS+6&255
        call ZSUB
        ld hl,(STPTR)
        ld a,h
        cp FLYWS>>8
        jr z,.spn               ; station in a slot: F5 moves it
        ld a,$81                ; else ROTPL with 24-bit positions
        ld (RPM+1),a
        ld de,UAX+2
        ld c,0
        call ROTPL
        ld de,UAX+6
        ld c,2
        call ROTPL
        ld a,$80
        ld (RPM+1),a
        ld a,(UDZ)
        ld c,a
        ld hl,STBLK+S_Z
        call ZSUB
.spn:   ld a,(UFR)              ; spin: side, roof about the nose by
        ld b,a                  ; 2*frames/256 rad
        neg
        ld l,a
        ld a,b
        add a,a
        ld h,a
        ld (UPNT),hl
        ld hl,(STPTR)
        ld a,l
        add a,S_SIDE
        ld l,a
        ld b,3
.sp:    push bc
        ld d,h
        ld a,l
        add a,6
        ld e,a
        call ROT2
        inc hl
        inc hl
        pop bc
        djnz .sp
        ld a,(UCNT)             ; tidy every 32 updates
        and 31
        ld hl,(STPTR)
        call z,TIDY
        ld hl,(STPTR)           ; ---- station: slot <-> record
        ld a,h
        cp FLYWS>>8
        jr nz,.far
        ld a,l
        add a,S_TYPE
        ld l,a
        ld a,(hl)
        cp T_CORIOLIS
        jr z,.safe
        ld a,l                  ; F5 dropped it at range: take it back
        sub S_TYPE
        ld l,a
        ld de,STBLK
        ld bc,SHIPSZ
        ldir
        ld a,T_CORIOLIS
        ld (STBLK+S_TYPE),a
        ld hl,STBLK+1           ; sign bytes from the exact 16-bit words
        ld b,3
.x:     ld a,(hl)
        rla
        sbc a,a
        inc hl
        ld (hl),a
        inc hl
        inc hl
        djnz .x
        ld hl,STBLK
        ld (STPTR),hl
        jr .out
.far:   ld hl,STBLK+1           ; within +-16,383: into a free slot
        ld b,3
        call RNG
        jr nz,.out
        ld hl,SLOTS+S_TYPE
        ld de,CACHE0+4
.f:     ld a,(hl)
        inc a
        jr z,.got
        ld bc,SHIPSZ
        add hl,bc
        ex de,hl
        ld bc,CACHESZ
        add hl,bc
        ex de,hl
        ld a,l
        cp (SLOTS+NSLOT*SHIPSZ+S_TYPE)&255
        jr nz,.f
.out:   xor a
        jr .sf
.got:   ld a,$FF                ; its cache: invalid
        ld (de),a
        ld a,l
        sub S_TYPE
        ld l,a
        ld (STPTR),hl
        ex de,hl
        ld hl,STBLK
        ld bc,SHIPSZ
        ldir
.safe:  ld a,1
.sf:    ld (PLSAFE),a
        ret

; ZSUB: 24-bit (HL) -= C.  Clobbers A, HL
ZSUB:   ld a,(hl)
        sub c
        ld (hl),a
        inc hl
        ld a,(hl)
        sbc a,0
        ld (hl),a
        inc hl
        ld a,(hl)
        sbc a,0
        ld (hl),a
        ret

; PLR: rotate planet and sun in the plane at DE (-t, s), C = 0 (x,y) or 2
PLR:    ld a,(de)
        or a
        ret z
        ex de,hl
        ld e,(hl)
        inc hl
        ld d,(hl)
        ld (UPNT),de
        ld a,$81
        ld (USH),a
        ld a,c
        rrca
        add a,c
        ld l,a                  ; u = x or y, v = u + 3 (PPOS low byte 0)
        ld h,PLWS>>8
        ld b,2
.b:     push bc
        ld d,h
        ld e,l
        inc de
        inc de
        inc de
        call ROT2
        ld a,l
        add a,9
        ld l,a
        pop bc
        djnz .b
        xor a
        ld (USH),a
        ret

; RNG: Z if the B 24-bit values whose middle bytes are HL, HL+3.. are all
; within -16,384..16,383.  Clobbers A, B, HL
RNG:    ld a,(hl)
        add a,$40
        ret m
        ld a,(hl)
        rla
        sbc a,a
        inc hl
        cp (hl)
        ret nz
        inc hl
        inc hl
        djnz RNG
        ret

;---- SH24X: from SHEAR (dest on the stack, HL = source, B multiplier) ------
SH24X:  ld a,(hl)
        inc hl
        ld e,(hl)
        inc hl
        ld d,(hl)               ; DE = v >> 8, A = v & 255
        push de
        srl a
        ld c,a
        call MULS
        ld de,64
        add hl,de
        add hl,hl               ; H = round(B * (v & 254) / 256)
        pop de
        ld a,h
        push af
        call MUL168             ; A:HL = B * (v >> 8)
        ld c,a
        pop af
        ld e,a
        rla
        sbc a,a
        ld d,a
        add hl,de
        ld a,c
        adc a,d
        ex de,hl
        ld c,a                  ; C:DE = B * v / 256
        pop hl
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
        dec hl
        dec hl
        ret

;---- PLDRAW -----------------------------------------------------------------
PLDRAW: ld a,(PLON)
        or a
        ret z
        ld a,(DRAWBUF)          ; this buffer's boxes
        cp SCREEN>>8
        ld hl,PBOX
        jr z,.a
        ld l,(PBOX+8)&255
.a:     push hl
        call CLRB
        pop hl
        push hl
        ld a,l
        add a,4
        ld l,a
        call CLRB
        pop hl
        ld (PBP),hl
        ld hl,PPOS
        ld a,PLRS
        call PPROJ
        call nc,CIRCLE
        ld hl,(PBP)
        ld a,l
        add a,4
        ld l,a
        ld (PBP),hl
        ld hl,SPOS
        ld a,SURS
        call PPROJ
        ret c                   ; sun: filled disc (midpoint circle)
        ld a,(PR)
        ld (DXX),a
        ld e,a
        xor a
        ld (DYY),a
        ld d,a
        ld hl,1
        sbc hl,de
.l:     ld (DERR),hl            ; err = 1 - r
        ld a,(DYY)
        ld b,a
        ld a,(DXX)
        call SPAN2              ; rows cy +- y, half-width x
        ld hl,(DERR)
        bit 7,h
        jr nz,.n
        ld a,(DXX)
        ld b,a
        ld a,(DYY)
        call SPAN2              ; x about to change: rows cy +- x, width y
.n:     ld hl,DYY
        inc (hl)
        ld e,(hl)
        ld d,0
        ld hl,(DERR)
        bit 7,h                 ; err < 0?  (ADD HL, INC HL keep Z)
        add hl,de
        add hl,de
        inc hl                  ; err += 2y + 1
        jr nz,.s
        ld a,(DXX)              ; err was >= 0: x--, err -= 2x
        dec a
        ld (DXX),a
        ld e,a
        ex de,hl
        add hl,hl
        ex de,hl
        or a
        sbc hl,de
.s:     ld a,(DYY)
        ld b,a
        ld a,(DXX)
        cp b
        jr nc,.l
        ret

; CLRB: clear the box at HL (minx, maxx, miny, maxy; miny $FF = none)
CLRB:   ld b,(hl)
        inc hl
        ld d,(hl)
        inc hl
        ld c,(hl)
        inc hl
        ld e,(hl)
        ld a,c
        inc a
        ret z
        jp CLRBOX

; SPAN2: B = row offset, A = half-width: spans on rows PSY +- B
SPAN2:  ld (SHW),a
        ld e,b
        ld d,0
        push de
        ld hl,(PSY)
        add hl,de
        call SPAN1
        pop de
        ld hl,(PSY)
        or a
        sbc hl,de
SPAN1:  ld a,h                  ; row HL, if in the view
        or a
        ret nz
        ld a,l
        cp VIEWH
        ret nc
        ld (SROW),a
        ld hl,(PSX)
        ld a,(SHW)
        ld e,a
        ld c,255
        call RANGE
        ret c
        ld a,(SROW)
        ld c,a
        jp HSPAN

; RANGE: HL = centre, E = half-width, C = limit -> B = max(0, HL - E),
; D = min(C, HL + E); Carry = empty.  Clobbers A, DE, HL
RANGE:  ld d,0
        push hl
        or a
        sbc hl,de
        jp p,.a
        ld hl,0
.a:     ld a,h
        or a
        jr nz,.e
        ld a,c
        cp l
        jr c,.e
        ld b,l
        pop hl
        add hl,de
        bit 7,h
        scf
        ret nz
        ld a,h
        or a
        ld a,c
        jr nz,.h
        cp l
        jr c,.h
        ld a,l
.h:     ld d,a
        or a
        ret
.e:     pop hl
        scf
        ret


;---- PPROJ: project the body at HL (24-bit x,y,z), A = radius shift; write
; its box at (PBP).  Carry = not drawn (box empty), else PSX, PSY, PR
PPROJ:  ld (.rs+1),a
        ld de,PT
        ld bc,9
        ldir
        ld a,(PT+8)             ; z >= 4096
        or a
        jp m,.no
        jr nz,.l
        ld a,(PT+7)
        cp $10
        jp c,.no
.l:     ld a,(PT+8)             ; shift x, y, z until z < 8192
        or a
        jr nz,.s
        ld a,(PT+7)
        cp $20
        jr c,.d
.s:     inc b
        ld hl,PT+8
        ld c,3
.s2:    sra (hl)
        dec hl
        rr (hl)
        dec hl
        rr (hl)
        dec hl
        dec c
        jr nz,.s2
        jr .l
.d:     push bc                 ; B = j
        ld hl,PT+1              ; x, y within +-16,383 (else off the view)
        ld b,2
        call RNG
        pop bc
        jp nz,.no
        ld hl,(PT+6)            ; M = z >> 5, RECIP[M] ~ 2^27 / z
        add hl,hl
        add hl,hl
        add hl,hl
        ld a,h
        add a,a
        ld l,a
        ld h,RECIP>>8
        ld e,(hl)
        inc hl
        ld d,(hl)
        push de
.rs:    ld a,0                  ; SMC: radius shift
        add a,b
        ld b,a
.r:     srl d
        rr e
        djnz .r
        jr nc,.rr               ; rounded
        inc de
.rr:    pop bc                  ; BC = RECIP[M]
        ld a,d
        or a
        jp nz,.no               ; r >= 256: too near
        ld a,e
        ld (PR),a
        push bc
        ld de,(PT)
        call MUL1616
        call R19
        ld de,CENX
        add hl,de
        ld (PSX),hl
        pop bc
        ld de,(PT+3)
        call MUL1616
        call R19
        ex de,hl
        ld hl,CENY
        or a
        sbc hl,de
        ld (PSY),hl
        ld hl,(PSX)             ; box, clipped to the view
        ld a,(PR)
        ld e,a
        ld c,255
        call RANGE
        jp c,.no
        ld hl,(PBP)
        ld (hl),b
        inc hl
        ld (hl),d
        ld hl,(PSY)
        ld a,(PR)
        ld e,a
        ld c,VIEWH-1
        call RANGE
        jp c,.no
        ld hl,(PBP)
        inc hl
        inc hl
        ld (hl),b
        inc hl
        ld (hl),d
        ret
.no:    ld hl,(PBP)
        inc hl
        inc hl
        ld (hl),$FF
        scf
        ret

; R19: HL = (DE:HL) >> 19, rounded (from the high word)
R19:    ld hl,4
        add hl,de
        sra h
        rr l
        sra h
        rr l
        sra h
        rr l
        ret

;---- CIRCLE: planet outline, polygon round (PSX, PSY), radius PR -----------
CIRCLE: ld a,(PR)
        ld b,32
        cp 8
        jr c,.q
        ld b,16
        cp 40
        jr c,.q
        ld b,8
.q:     ld a,b
        ld (PSTEP),a
        ld c,0                  ; PCT[a] = r cos a, a = 0, step .. 64
.c:     ld a,c
        call COS
        ld b,a
        ld a,(PR)
        ld e,a
        ld d,0
        push bc
        call MUL168             ; HL = p = r * 127 cos a
        pop bc
        ld a,l
        rla
        ld a,h
        rla                     ; A = p >> 7
        add a,64
        ld e,a
        ld a,0
        adc a,a
        ld d,a
        add hl,de
        add hl,hl               ; H = (p + p/128 + 64) >> 7 ~ p/127
        ld a,c
        or PCT&255
        ld e,a
        ld d,PCT>>8
        ld a,h
        ld (de),a
        ld a,(PSTEP)
        add a,c
        ld c,a
        cp 65
        jr c,.c
        ld a,(PCT)              ; first point (sx + r, sy)
        ld e,a
        ld d,0
        ld hl,(PSX)
        add hl,de
        ld (PP),hl
        ld hl,(PSY)
        ld (PP+2),hl
        xor a
.p:     ld hl,PSTEP             ; next angle: (u, v) = (r cos a, r sin a) of
        add a,(hl)              ; a mod 64, turned by 90 deg (a >> 6) times
        ld (PTH),a
        ld b,a
        and 63
        ld c,a
        or PCT&255
        ld l,a
        ld h,PCT>>8
        ld e,(hl)
        ld a,64
        sub c
        or PCT&255
        ld l,a
        ld l,(hl)
        ld h,0
        ld d,h
        ex de,hl                ; HL = u, DE = v
        ld a,b
        rlca
        rlca
        and 3
        jr z,.n
        ld c,a
.t:     ex de,hl                ; (u, v) -> (-v, u)
        call NEGHL
        dec c
        jr nz,.t
.n:     ld bc,(PSX)
        add hl,bc
        ld (CX1),hl
        ld hl,(PSY)
        or a
        sbc hl,de
        ld (CY1),hl
        ld hl,(PP)
        ld (CX0),hl
        ld hl,(PP+2)
        ld (CY0),hl
        ld hl,(CX1)
        ld (PP),hl
        ld hl,(CY1)
        ld (PP+2),hl
        call LINE16
        ld a,(PTH)
        or a
        jr nz,.p
        ret

PLANET_END:
