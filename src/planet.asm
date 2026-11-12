;=============================================================================
; planet.asm - F7: planet, sun, Coriolis station, safe zone
;
; Scale: 1 unit = 3 Elite units for the system: station 21,845 from the
; planet's centre (Elite 65,536).  P2d: each system looks different, from
; its seeds (PLINIT): planet radius 2 x Elite's km (5,632..13,696), a small
; x offset; sun direction, distance and radius (32,768..65,024).  Ships keep their blueprint scale (Cobra 1/2.36 of Elite,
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
; body is projected: shift x,y,z right by j until z < 8192 (z >= 4096
; required), M = z >> 5, 1/z from F4's RECIP[M] ~ 2^27/z: sx = 128 +
; x*RECIP >> 19, sy likewise, r = (RECIP k / 256) >> (PLRS or SURS + j),
; rounded (R = 2^(19 - shift) k / 256).
; Drawn if 0 < r < 255 and the circle touches the view.  F7b: what each
; buffer holds (sx, sy, r, box) is kept per body; a body is redrawn only if
; that changed or its drawing there was damaged (see PLDRAW, PLDMG): its old
; box is cleared, then it is drawn.  Planet: polygon of 8 / 16 / 32 sides
; (r < 8 / 40 / else), the points r*cos from SINTAB (one quadrant, the rest
; by rotation), LINE16, or LINE when all on screen.  Sun: filled disc, one
; HSPAN per row, half-widths from a midpoint circle ($B500 by |dy|).
;
; Entry points (none touch IX, IY or AF'; all clobber everything)
;   PLINIT   bodies at their start positions, PLON = 1 (F7 is idle until
;            this is called: PLON = 0)
;   PLMOVE   one update of the bodies (F5's STEPF, after the ship loop)
;   PLDRAW   update planet and sun in DRAWBUF, current GMODE ink (F5's
;            STEPF, after the ship box clears)
;   PLDMG    B..D x, C..E y: an area of DRAWBUF cleared this update before
;            PLDRAW (by anyone but F5's ship boxes, which PLDRAW checks):
;            call it so a held body under it is redrawn.  Clobbers A, HL
;   SH24X    SHEAR's 24-bit mode (jumped to from SHEAR, not called):
;            24-bit (dest) += B * 24-bit (HL) / 256, rounded
; Interface for others: PPOS (planet x,y,z 24-bit; PLINIT points F6's
; DCPTR at it, PPOS+S_TYPE = 0), SPOS (sun), STPTR, PLSAFE.
;=============================================================================

PPOS    equ PLWS                ; planet x, y, z (24-bit), and a "block" for
PK      equ PLWS+$09            ; F6's compass: PPOS+S_TYPE = PLTYP; its
SPOS    equ PLWS+$0A            ; radius factor (P2d: R = 2^(19-PLRS) k/256);
SK      equ PLWS+$13            ; sun, its radius factor
PLON    equ PLWS+$14            ; 0 = F7 idle
STPTR   equ PLWS+$15            ; station: STBLK or its slot
PLSAFE  equ PLWS+$17            ; 1 = in the station's safe zone
PSX     equ PLWS+$18            ; centre, radius
PSY     equ PLWS+$1A
PR      equ PLWS+$1C
PLTYP   equ PLWS+$1D            ; 0: the planet's S_TYPE for DCPTR (not $FF)
STBLK   equ PLWS+$1E            ; station block while not in a slot
HROW    equ PLWS+$42            ; sun: row, last row
HROW1   equ PLWS+$43
PBP     equ PLWS+$44            ; box being written
PT      equ PLWS+$52            ; projection: shifted x, y, z (9)
PSTEP   equ PLWS+$5B            ; polygon angle step, angle
PTH     equ PLWS+$5C
PP      equ PLWS+$5D            ; previous point x, y (words)
PCT     equ PLWS+$80            ; r*cos(a) for a = 0..64 (by angle)
BST     equ $B600               ; [buffer][planet, sun] what is drawn there,
NEWS    equ BST+4*RSZ           ; and [planet, sun] this update, RSZ each:
RS_X    equ 0                   ;   sx, sy (words), r ($FF = not drawn),
RS_R    equ 4                   ;   box minx, maxx, miny ($FF = none), maxy
RS_BOX  equ 5                   ;   (0 when none), damage flag, inner box
RS_DMG  equ 9                   ;   (planet: no outline pixel inside it;
RS_IN   equ 10                  ;   sun: none)
RSZ     equ 14
HWN     equ $B500               ; sun: half-width by |dy| (256 of $B500-$B6FF)
PLZ     equ 23845               ; start: planet and station z (x, y 0)
STZ     equ 2000
PLRS    equ 4                   ; 19 - log2 radius at k = 256: planet 32,768
SURS    equ 2                   ;      (k <= 127)              sun 131,072
        ASSERT (PLWS & $FF) == 0 && PBP+2 <= PT && PLTYP == PPOS+S_TYPE && STBLK+SHIPSZ <= HROW
        ASSERT PK == PPOS+9 && SK == SPOS+9 && PSX+5 == PLTYP
        ASSERT (BST & $FF) == 0 && NEWS+2*RSZ <= BST+$100 && (HWN & $FF) == 0

PLANET_START:

;---- PLINIT -----------------------------------------------------------------
PLINIT: ld hl,PLWS              ; all 0, boxes empty
        ld de,PLWS+1
        ld bc,$7F
        ld (hl),b
        ldir
        ld hl,PLZ               ; planet 21,845 beyond the station (z 2,000)
        ld (PPOS+S_Z),hl
        ld hl,STZ
        ld (STBLK+S_Z),hl
        ld a,(CURSYS)           ; P2d: the current system's look, from its
        call GSYS               ; seeds (SYS may be another star after the
        ld a,(SSEED+5)          ; docked screens).  Planet: radius (km) =
        and 15                  ; 256 ((s2 hi & 15) + 11) + x (Elite),
        add a,11                ; k = radius / 64: R = 128 k = 5,632..13,696
        ld h,a                  ; (k < 128: MUL168 is signed)
        ld a,(SYSX)
        ld l,a
        add hl,hl
        add hl,hl
        ld a,h
        ld (PK),a
        ld a,(SSEED)            ; x 256 ((s0 lo & 31) - 16): +-4,096
        and 31
        sub 16
        ld (PPOS+1),a
        rla
        sbc a,a
        ld (PPOS+2),a
        ld a,(SSEED+4)          ; sun, x 65,536: x (s2 lo & 7) - 4,
        and 7                   ; y (s1 hi & 3) - 2, z (s0 hi & 15) + 4;
        sub 4                   ; k = (s1 lo & 63) | 64: R = 32,768..65,024
        ld (SPOS+2),a
        ld a,(SSEED+3)
        and 3
        sub 2
        ld (SPOS+5),a
        ld a,(SSEED+1)
        and 15
        add a,4
        ld (SPOS+8),a
        ld a,(SSEED+2)
        and $3F
        or $40
        ld (SK),a
        ld hl,BST               ; nothing drawn in either buffer
        call INV2
        call INV2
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
        call ROT2Q
        inc hl
        inc hl
        pop bc
        djnz .sp
        ld a,(UCNT)             ; tidy every 32 updates (queued for
        and 31                  ; F5's TIDYW, P1)
        jr nz,.nt
        ld hl,UTQ
        set 7,(hl)
.nt:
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
        add a,SPOS-PPOS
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
; Per buffer each body's drawing (BST) is kept unless its sx, sy or r
; changed or it was damaged: a box cleared over it this update (PLDMG; F5's
; ship boxes are checked here; dust is drawn and erased in EOR, so it never
; damages).  The planet's records carry an inner box no outline pixel is in:
; areas inside it are no damage.  Order: planet damaged -> clear its old box
; (a damage to the sun); sun damaged -> clear its old box, draw it (both
; areas a damage to the planet); planet damaged -> draw it.
PLDRAW: ld a,(PLON)
        or a
        ret z
        ld hl,NEWS              ; this update: planet, sun
        call INV2
        ld hl,NEWS+RS_BOX
        ld (PBP),hl
        ld hl,PPOS
        ld a,PLRS
        call PPROJ
        ld hl,NEWS+RSZ+RS_BOX
        ld (PBP),hl
        ld hl,SPOS
        ld a,SURS
        call PPROJ
        ld a,$FF                ; the sun is filled: no inner box
        ld (NEWS+RSZ+RS_IN+2),a
        ld hl,(UBOX)            ; damage: F5's cleared ship boxes
        ld a,NSLOT
.sb:    push af
        push hl
        call LDBOX
        call nz,PLDMG
        pop hl
        ld a,l
        add a,4
        ld l,a
        pop af
        dec a
        jr nz,.sb
        call BSTB               ; moved: damaged too
        ld de,NEWS
        call PMARK
        call PMARK
        call BSTB               ; planet damaged: clear its old box (a
        call DMG                ; damage to the sun's drawing)
        call nz,CLRD
        call BSTB               ; sun damaged: clear its old box, ink the
        ld a,l                  ; new disc; both areas are damage to the
        add a,RSZ               ; planet's drawing
        ld l,a
        call DMG
        jr z,.p
        call CLRD
        ld a,(NEWS+RSZ+RS_R)
        ld b,a
        inc a
        jr z,.p
        ld d,HWN>>8
        call GEN
        ld hl,(NEWS+RSZ+RS_BOX+2)
        ld (HROW),hl            ; rows: miny, maxy
        call DISC
        ld hl,NEWS+RSZ+RS_BOX
        call LDBOX
        call PLDMG
.p:     call BSTB               ; planet damaged: draw it
        call DMG
        jr z,.k
        ld hl,NEWS
        ld de,PSX
        ld bc,5
        ldir
        ld a,(PR)
        inc a
        call nz,CIRCLE
.k:     call BSTB               ; keep this update's state
        ex de,hl
        ld hl,NEWS
        ld bc,2*RSZ
        ldir
        ret

; PMARK: HL = drawn record, DE = this update's: sx, sy or r differ -> the
; drawn one is damaged.  HL, DE advance RSZ.  Clobbers A, BC
PMARK:  ld bc,$0500
.m:     ld a,(de)
        xor (hl)
        or c
        ld c,a
        inc hl
        inc de
        djnz .m
        ld a,c
        or a
        ld bc,4
        add hl,bc
        jr z,.u
        ld (hl),1
.u:     ld c,RSZ-RS_DMG
        add hl,bc
        ex de,hl
        ld c,RSZ-5
        add hl,bc
        ex de,hl
        ret

; DMG: HL = record -> HL = its box, NZ if damaged.  Clobbers A, B
DMG:    ld a,l
        add a,RS_DMG
        ld l,a
        ld b,(hl)
        sub RS_DMG-RS_BOX
        ld l,a
        ld a,b
        or a
        ret

; DISC: the sun's rows HROW..HROW1, each one span (ink)
DISC:   call SPANOF
        call nc,SPAN
        ld hl,HROW
        ld a,(hl)
        inc (hl)
        ld hl,HROW1
        cp (hl)
        jr c,DISC
        ret
SPAN:   ld a,(HROW)
        ld c,a
        jp HSPAN

; SPANOF: the new sun's span on row HROW -> B, D (clipped), or Carry = none.
; Clobbers all
SPANOF: ld de,(NEWS+RSZ+2)       ; sy
        ld a,(NEWS+RSZ+RS_R)
        ld c,a
        ld hl,(NEWS+RSZ)
        push hl                 ; sx
        ld a,(HROW)
        ld l,a
        ld h,0
        or a
        sbc hl,de
        jp p,.p
        call NEGHL
.p:     ld a,h                  ; |dy| <= r
        or a
        jr nz,.no
        ld a,c
        cp l
        jr c,.no
        ld h,HWN>>8
        ld e,(hl)
        pop hl
        ld c,255
        jp RANGE
.no:    pop hl
        scf
        ret

; GEN: half-widths of a disc of radius B (1..254) by |dy| into page D
; (midpoint circle: every |dy| 0..B written once).  Clobbers all
GEN:    ld c,0                  ; y; x = B
        ld a,1
        sub b
        ld l,a
        sbc a,a
        ld h,a                  ; err = 1 - r
.l:     ld e,c
        ld a,b
        ld (de),a               ; T[y] = x
        bit 7,h
        jr nz,.n
        ld e,b
        ld a,c
        ld (de),a               ; T[x] = y
.n:     inc c
        push de
        ld e,c
        ld d,0
        bit 7,h                 ; err < 0?  (ADD HL, INC HL keep Z)
        add hl,de
        add hl,de
        inc hl                  ; err += 2y + 1
        jr nz,.s
        dec b                   ; x--, err -= 2x
        ld e,b
        ex de,hl
        add hl,hl
        ex de,hl
        or a
        sbc hl,de
.s:     pop de
        ld a,b
        cp c
        jr nc,.l
        ret

; PLDMG: B..D x, C..E y: an area of DRAWBUF cleared (or a dot un-plotted)
; this update before PLDRAW: marks the bodies whose drawing there it
; touches (whole bytes in x).  Clobbers A, HL
PLDMG:  ld a,b
        and $F8
        ld b,a
        ld a,d
        or 7
        ld d,a
        call BSTB
        ld a,l
        add a,RS_BOX
        ld l,a
        call .t
        ld a,l
        add a,RSZ
        ld l,a
.t:     push hl
        ld a,d                  ; x0 <= maxx etc.
        cp (hl)
        jr c,.x
        inc hl
        ld a,(hl)
        cp b
        jr c,.x
        inc hl
        ld a,(hl)
        inc a
        jr z,.x                 ; none
        ld a,e
        cp (hl)
        jr c,.x
        inc hl
        ld a,(hl)
        cp c
        jr c,.x
        inc hl                  ; inside the inner box: no damage
        inc hl
        ld a,b
        cp (hl)
        jr c,.d
        inc hl
        ld a,(hl)
        cp d
        jr c,.d
        inc hl
        ld a,c
        cp (hl)
        jr c,.d
        inc hl
        ld a,(hl)
        cp e
        jr nc,.x
.d:     pop hl
        push hl
        ld a,l
        add a,RS_DMG-RS_BOX
        ld l,a
        ld (hl),1
.x:     pop hl
        ret

; BSTB: HL = this buffer's states.  Clobbers A
BSTB:   ld a,(DRAWBUF)
        cp SCREEN>>8
        ld hl,BST
        ret z
        ld l,(BST+2*RSZ)&255
        ret

; INV2 / INV1: two / one invisible record(s) at HL, HL advances
INV2:   call INV1
INV1:   ld bc,RSZ
.f:     ld (hl),$FF
        ld a,c
        sub RSZ-RS_DMG          ; maxy, damage: 0
        cp 2
        jr nc,.n
        ld (hl),b
.n:     inc hl
        dec c
        jr nz,.f
        ret

; LDBOX: box at HL -> B, D, C, E; Z = none.  CLRB: clear it.  CLRD: clear it
; and mark it a damage
CLRD:   push hl
        call CLRB
        pop hl
        call LDBOX
        ret z
        jp PLDMG
CLRB:   call LDBOX
        ret z
        jp CLRBOX
LDBOX:  ld b,(hl)
        inc hl
        ld d,(hl)
        inc hl
        ld c,(hl)
        inc hl
        ld e,(hl)
        ld a,c
        inc a
        ret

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


;---- PPROJ: project the body at HL (24-bit x,y,z), A = radius shift into
; the record whose box is at PBP (an invisible record: INV1).  Also PSX..PR
PPROJ:  ld (.rs+1),a
        ld de,PT                ; x, y, z and the radius factor k (PT+9)
        ld bc,10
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
        push af
        ld a,(PT+9)             ; P2d: RECIP k / 256
        ld b,a
        call MUL168
        ld e,h
        ld d,a
        pop bc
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
        dec a
        cp $FE
        jp nc,.no               ; r 0 or 255: not drawn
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
        ld a,(PR)               ; inner box: half-side r - r/4 - r/16 - 2
        ld b,a                  ; (< 0.69r - 2: every outline pixel is at
        srl a                   ; least r - 1.8 from the centre)
        srl a
        ld c,a
        srl a
        srl a
        add a,c
        neg
        add a,b
        sub 2
        jr c,.ni
        ld (PT),a               ; (PT is free now)
        ld e,a
        ld hl,(PSX)
        ld c,255
        call RANGE
        jr c,.ni
        ld hl,(PBP)
        ld a,l
        add a,RS_IN-RS_BOX
        ld l,a
        ld (hl),b
        inc hl
        ld (hl),d
        ld a,(PT)
        ld e,a
        ld hl,(PSY)
        ld c,VIEWH-1
        call RANGE
        jr c,.ni
        ld hl,(PBP)
        ld a,l
        add a,RS_IN-RS_BOX+2
        ld l,a
        ld (hl),b
        inc hl
        ld (hl),d
.ni:    ld de,(PBP)             ; sx, sy, r into the record
        ld hl,-RS_BOX
        add hl,de
        ex de,hl
        ld hl,PSX
        ld bc,5
        ldir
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

;---- CIRCLE: planet outline, polygon round (PSX, PSY), radius PR; NEWS box.
; All on screen (box 2r x 2r): 8-bit points straight to LINE (PSEG)
CIRCLE: ld hl,NEWS+RS_BOX
        ld a,(PR)
        add a,a
        ld c,a
        sbc a,a
        jr nz,.f0
        ld a,(NEWS+RS_BOX+1)
        sub (hl)
        cp c
        jr nz,.f0
        inc hl
        inc hl
        ld a,(NEWS+RS_BOX+3)
        sub (hl)
        cp c
        ld a,1
        jr z,.f
.f0:    xor a
.f:     ld (PSEG+1),a
        ld a,(PR)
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
        call PSEG
        ld a,(PTH)
        or a
        jr nz,.p
        ret

; PSEG: the side CX0,CY0-CX1,CY1: LINE16, or LINE on the low bytes
PSEG:   ld a,0                  ; SMC: 1 = all on screen
        or a
        jp z,LINE16
        ld a,(CX0)
        ld b,a
        ld a,(CY0)
        ld c,a
        ld a,(CX1)
        ld d,a
        ld a,(CY1)
        ld e,a
        jp LINE

PLANET_END:
