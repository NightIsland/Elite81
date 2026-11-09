;=============================================================================
; flight.asm - F5: universe, flight model, stardust; the M2 flight loop
;
; Universe: NSLOT ship blocks (ship.asm layout, camera space) at SLOTS;
; S_TYPE = $FF marks an empty slot.  Positions stay within -16384..16383 in
; every axis (a ship further out is removed), so the low word of each 24-bit
; coordinate is exact; the sign bytes are rewritten every update.  Per
; update, each ship moves along its nose (S_SPEED), is rotated by our roll
; and pitch, moves back by our speed (z), is removed if out of range, has
; its axes clamped, and is queued for TIDY when its turn comes (each slot
; every 32 updates) and it has turned since (FLIPW tidies it, P1).
;
; Rotation by angle a in the plane (u,v) is three shears (Paeth):
;   u -= t v,  v += s u,  u -= t v,     t = a/2, s = 2t (units 1/256)
; Roll right: (u,v) = (x,y); climb: (u,v) = (y,z).  Positions use exact
; 16x8 products (SHEAR with USH = $80); axes and dust use the rounded high
; byte of the other component (one MULS).  The angle is rate * frames with
; the remainder carried, so turns are exact on average at any update rate.
; TIDY (Gram-Schmidt): nose normalised (one Newton step, v += v(1-|v|^2)/2),
; roof made orthogonal to nose and normalised, side made orthogonal to both
; and normalised; dot products to 2^-14.  Axis components
; are clamped to -$4100..$40FF (XVERT's s.6 matrix then stays within +-65).
;
; Units: 1 = blueprint unit; speeds (ours, S_SPEED) 1 = 1/4 unit per frame;
; turn rates 1/2048 rad per frame.  Keys: O/P roll left/right, Q/A dive/
; climb, SPACE/Z faster/slower.
;
; Stardust: NDUST dots: screen x,y (1/128 px from the centre) and inverse
; depth w (8.8, z = 4096/w).  Flying dz forward scales x, y and w by
; 1 + dz*w/4096 (no divide); roll rotates x,y; pitch moves y.  A dot that
; leaves the view or comes too near is scattered again.  Drawn and erased in
; EOR (F7b): an erase restores what was under the dot.
;
; Entry points (none touch IX, IY or AF'; all clobber everything but RAND)
;   FLY      program start (M2): init, then STEPF, CBUPD and FLIPW forever
;   FLINIT   empty the slots, boxes and caches, zero the controls, scatter
;            the dust
;   STEPF    one update of UFR frames (keys, universe, dust), drawn into
;            DRAWBUF: old dust erased, old boxes cleared, ships (re-projected
;            or redrawn from their F4c caches by distance, see NEARZ), dust
;   TIDY     re-orthonormalise the axes of the ship block at HL (6 TSTEPs)
;   TIDYW    one TIDY step of the queued block (UTQ: slot bits, bit 7 = the
;            station); Z = nothing queued (P1: STEPF and PLMOVE queue, FLIPW
;            runs them)
;   FLIPW    FLIP that first runs F8's CBIDLE and TIDY steps (P1)
;   ROT2Q    ROT2 for USH 0 by inline quarter squares, bit-exact in its
;            callers' ranges (P1); keeps HL
;   RAND     A = random byte (16-bit xorshift).  Keeps all but A, F
;=============================================================================

NSLOT   equ 5
NDUST   equ 8                   ; 12 -> 8 (architect, 9 Nov: P1 option, -12K T per update)
MAXSH   equ 3                   ; ships the spawner keeps alive (M2)
NEARZ   equ 512                 ; re-project every update below this z,
MIDZ    equ 1536                ; every 2nd below this, else every 4th
                                ; (every 2nd while turning)
SPMAX   equ 40                  ; our top speed (10 units per frame)
YLIM    equ CENY/2              ; dust y limit, high byte (1/128 px)
        IF 2*YLIM >= 64           ; new dust: y high byte in a power-of-two
YMSK    equ 63                  ; band within +-YLIM (RNDV masks): all of
        ELSE                    ; the view at VIEWH 128, the middle
YMSK    equ 31                  ; +-32 lines at 64 <= VIEWH < 128
        ENDIF
DSZ     equ 10                  ; dust: x, y, w words, then old x,y in A, B

SLOTS   equ FLYWS
BOXES   equ SLOTS+NSLOT*SHIPSZ  ; [buffer][slot]: minx, maxx, miny, maxy
UVARS   equ BOXES+NSLOT*8       ; zeroed by FLINIT:
UAX     equ UVARS               ; roll: rate, rem, -t, s; pitch: the same
USPEED  equ UVARS+8
UDZREM  equ UVARS+9
UDZ     equ UVARS+10            ; our move this update (z)
UFR     equ UVARS+11            ; frames this update (1..7)
ULAST   equ UVARS+12
USEED   equ UVARS+13
UDIRTY  equ UVARS+15            ; slots rotated since their last tidy
UTIDY   equ UVARS+16            ; slot bit to tidy this update (or 0)
UBIT    equ UVARS+17            ; slot bit being updated
UNACT   equ UVARS+18            ; ships alive
USH     equ UVARS+19            ; SHEAR: $80 exact, else shift count
UPNT    equ UVARS+20            ; -t, s of the plane being rotated
UACC    equ UVARS+22            ; DOT accumulator, 24-bit, 1.0 = 2^20
UF16    equ UVARS+25            ; 16 * frames
UDOLD   equ UVARS+26            ; this buffer's old-dust offset
UCNT    equ UVARS+27            ; update counter
UBOX    equ UVARS+28            ; this buffer's boxes
UCP     equ UVARS+30            ; draw loop: slot's cache, slot index
UIDX    equ UVARS+32
UTQ     equ UVARS+33            ; TIDY queue (P1): slot bits, bit 7 = station
UTC     equ UVARS+34            ; slot bit being tidied (0 = none), its step
UTK     equ UVARS+35
UEND    equ UVARS+36
DUST    equ DUSTWS
UT      equ DUSTWS+$80          ; spawn template (a ship block)
        ASSERT UEND <= FLYWS+256 && (FLYWS & $FF) == 0
        ASSERT NSLOT*CACHESZ <= $200 && (CACHE0 & $FF) == 0
        ASSERT NDUST*DSZ <= $80 && (DUSTWS & $FF) == 0 && UT+SHIPSZ <= DUSTWS+256

FLIGHT_START:

;---- FLY --------------------------------------------------------------------
FLY:    di
        ld sp,STACKTOP
        call MKSQ
        call MKRECIP
        ld c,0                  ; clear both buffers, then draw into B
        ld a,NLINES
        call CLRLINES
        ld a,SCREEN_B>>8
        ld (DRAWBUF),a
        ld c,0
        ld a,NLINES
        call CLRLINES
        call FLINIT
        call DINIT              ; F6 dashboard
        call CBINIT             ; F8 (then F7's PLINIT: planet, sun, station)
        ld a,r
        ld (USEED),a
        call DISPON
        ld a,(SV_FRAMES)
        ld (ULAST),a
.lp:    ld hl,SV_FRAMES         ; frames since the last update, at most 7
        ld a,(ULAST)
        sub (hl)
        ld c,(hl)
        ld hl,ULAST
        ld (hl),c
        cp 8
        jr c,.f
        ld a,7
.f:     ld (UFR),a
        call STEPF
        call CBUPD              ; F8 combat, then F6's DASH
        call FLIPW              ; tactics and TIDY in the wait (P1)
        jr .lp

;---- FLINIT -----------------------------------------------------------------
FLINIT: ld hl,FLYWS             ; slots and boxes: empty
        ld de,FLYWS+1
        ld bc,UVARS-FLYWS-1
        ld (hl),$FF
        ldir
        ld h,d                  ; variables, dust, template: 0
        ld l,e
        inc de
        ld bc,DUSTWS+255-UVARS
        ld (hl),0
        ldir
        ld hl,CACHE0            ; caches: invalid
        ld de,CACHE0+1
        ld bc,NSLOT*CACHESZ-1
        ld (hl),$FF
        ldir
        ld hl,$ACE1
        ld (USEED),hl
        ld hl,DUST
        ld b,NDUST
.d:     call STARNEW
        ld a,l
        add a,DSZ
        ld l,a
        djnz .d
        ret

;---- STEPF ------------------------------------------------------------------
STEPF:  call KEYSCAN
        ld a,(UFR)
        add a,a
        add a,a
        add a,a
        add a,a
        ld (UF16),a
        ld hl,UKEYS             ; roll and pitch rates move toward the keys'
        ld de,UAX               ; target by 4 per frame
.ax:    ld b,(hl)               ; limit
        inc hl
        ld c,0
        call KEYT
        jr z,.k1
        ld a,c
        sub b
        ld c,a
.k1:    call KEYT
        jr z,.k2
        ld a,c
        add a,b
        ld c,a
.k2:    push hl
        ld a,(UFR)
        add a,a
        add a,a
        ld b,a
        ld a,(de)
        sub c
        jp p,.k3
        add a,b
        jp m,.k4
        xor a
        jr .k4
.k3:    sub b
        jp p,.k4
        xor a
.k4:    add a,c
        ld (de),a
        ld b,a                  ; t = (rem + 16 rate frames) / 256
        ld a,(UF16)
        ld c,a
        push de
        call MULS
        pop de
        inc de
        ld a,(de)
        add a,l
        ld (de),a
        ld a,h
        adc a,0
        inc de
        ld b,a
        neg
        ld (de),a               ; -t
        inc de
        ld a,b
        add a,a
        ld (de),a               ; s
        inc de
        pop hl
        ld a,e
        cp (UAX+8)&255
        jr nz,.ax
        ld a,(UFR)              ; speed: 1 per frame
        ld b,a
        ld a,(USPEED)
        ld c,a
        call KEYT
        jr z,.s1
        ld a,c
        add a,b
        cp SPMAX
        jr c,$+4
        ld a,SPMAX
        ld c,a
.s1:    call KEYT
        jr z,.s2
        ld a,c
        sub b
        jr nc,$+3
        xor a
        ld c,a
.s2:    ld a,c
        ld (USPEED),a
        ld b,a                  ; dz = (rem + 64 speed frames) / 256
        ld a,(UF16)
        ld c,a
        call MULS
        add hl,hl
        add hl,hl
        ld a,(UDZREM)
        add a,l
        ld (UDZREM),a
        ld a,h
        adc a,0
        ld (UDZ),a

        ld a,(UNACT)            ; spawn: chance frames/32 while < MAXSH alive
        cp MAXSH
        jr nc,.ns
        call RAND
        and 31
        ld hl,UFR
        cp (hl)
        jr nc,.ns
        ld hl,UT                ; template: position, speed, heading
        ld bc,SPTAB
        call RNDV
        call RAND
        and 15
        ld (UT+S_SPEED),a
        call RAND               ; side = (c,0,-s), roof = (0,1,0), nose = (s,0,c)
        ld c,a
        call SIN
        ld h,a
        ld l,0
        sra h
        rr l
        ld (UT+S_NOSE),hl
        call NEGHL
        ld (UT+S_SIDE+4),hl
        ld a,c
        call COS
        ld h,a
        ld l,0
        sra h
        rr l
        ld (UT+S_SIDE),hl
        ld (UT+S_NOSE+4),hl
        ld a,$40
        ld (UT+S_ROOF+3),a
        call CBSPN              ; F8: type and state
        ld hl,SLOTS+S_TYPE      ; first empty slot (there is one)
        ld de,SHIPSZ
.fe:    ld a,(hl)
        inc a
        jr z,.fs
        add hl,de
        jr .fe
.fs:    ld de,-S_TYPE
        add hl,de
        ex de,hl
        ld hl,UT
        ld bc,SHIPSZ
        ldir
.ns:
        ld hl,UCNT              ; every 4th update one slot's turn to be
        inc (hl)                ; tidied: each slot every 32 updates
        ld a,(hl)
        and 3
        ld a,0
        jr nz,.t0
        ld a,(hl)
        rrca
        rrca
        and 7
        ld b,a
        inc b
        ld a,$80
.t1:    rlca
        djnz .t1
.t0:    ld (UTIDY),a
        xor a
        ld (UNACT),a
        ld hl,SLOTS
        inc a
.sl:    ld (UBIT),a             ; ---- each ship
        push hl
        ld a,l
        add a,S_TYPE
        ld e,a
        ld d,h
        ld a,(de)
        inc a
        jp z,.nx
        ld hl,UNACT
        inc (hl)
        dec de
        dec de
        ld a,(de)               ; k = S_SPEED*frames/4
        ld b,a
        ld a,(UF16)
        ld c,a
        call MULS
        add hl,hl
        add hl,hl
        ld b,h
        ld a,6                  ; position += k * nose (s.6 / 64)
        ld (USH),a
        pop hl
        push hl
        ld a,l
        add a,S_NOSE
        ld e,a
        ld d,h
        call V1
        inc hl
        call V1
        inc hl
        call V1
        xor a
        ld (USH),a
        pop hl
        push hl
        ld de,UAX+2             ; roll, then pitch
        ld c,0
        call ROTPL
        ld de,UAX+6
        ld c,2
        call ROTPL
        ld a,l                  ; z -= dz
        add a,S_Z
        ld e,a
        ld d,h
        ld a,(UDZ)
        ld c,a
        ld a,(de)
        sub c
        ld (de),a
        inc de
        ld a,(de)
        sbc a,0
        ld (de),a
        ld b,3                  ; out of range: remove; else sign bytes
.bd:    inc hl
        ld a,(hl)
        add a,$40
        jp m,.out
        sub $40
        rla
        sbc a,a
        inc hl
        ld (hl),a
        inc hl
        djnz .bd
        ld b,9                  ; clamp the axes to -$4100..$40FF
.cl:    inc hl
        ld a,(hl)
        add a,$41
        cp $82
        jr c,.c2
        cp $C1
        ld a,$40
        jr c,.c1
        ld a,$C0
.c1:    ld (hl),a
        dec hl
        ld (hl),0
        inc hl
.c2:    inc hl
        djnz .cl
        ld a,(UTIDY)            ; tidy if it is this slot's turn and it
        ld hl,UBIT              ; has turned since its last tidy
        and (hl)
        ld hl,UDIRTY
        and (hl)
        jr z,.nx
        xor (hl)
        ld (hl),a
        ld a,(UBIT)             ; queue it: FLIPW tidies in FLIP's wait (P1)
        ld hl,UTQ
        or (hl)
        ld (hl),a
        jr .nx
.out:   pop hl
        push hl
        ld a,l
        add a,S_TYPE
        ld l,a
        ld (hl),$FF
.nx:    pop hl
        ld a,l
        add a,SHIPSZ
        ld l,a
        ld a,(UBIT)
        add a,a
        cp 1<<NSLOT
        jp nz,.sl
        call PLMOVE             ; F7: planet, sun, station

        ld a,(DRAWBUF)          ; ---- this buffer's boxes and old dust
        cp SCREEN>>8
        ld hl,BOXES
        ld a,6
        jr z,.b0
        ld hl,BOXES+NSLOT*4
        ld a,8
.b0:    ld (UBOX),hl
        ld (UDOLD),a
        ld a,GM_EOR             ; (dust is EOR: erasing restores what was
        call GMODE              ; under it, so held planets keep, F7b)
        ld hl,(UAX+2)           ; ---- dust: erase, move
        ld (UPNT),hl
        ld a,$01                ; ROT2Q in dust mode: 2 shears (P1)
        ld (ROT2Q.c2),a
        ld a,$29
        ld (ROT2Q.d2),a
        ld hl,DUST
        ld b,NDUST
.du:    push bc
        push hl
        ld a,(UDOLD)
        add a,l
        ld l,a
        ld b,(hl)
        inc hl
        ld c,(hl)
        call PLOT
        pop hl
        push hl
        ld a,(UDZ)
        or a
        jr z,.dr
        ld b,a
        ld a,l
        add a,5
        ld l,a
        ld c,(hl)
        call MULS               ; dz*w (w < $70)
        ld a,h
        cp 8
        jr nc,.new              ; dz*w/4096 >= 1/2: too near
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        ld b,h                  ; q = dz*w/16 (1/256)
        pop hl
        push hl
        ld a,3                  ; x, y, w *= 1 + q: word += q rh(word)
.dz:    push af                 ; (SHEAR's USH 0 sum, inline; P1)
        ld a,(hl)
        rla
        inc l
        ld a,(hl)
        adc a,0
        ld c,a
        push hl
        call MULS
        ex de,hl
        pop hl
        dec l
        ld a,(hl)
        add a,e
        ld (hl),a
        inc l
        ld a,(hl)
        adc a,d
        ld (hl),a
        inc l
        pop af
        dec a
        jr nz,.dz
.dr:    pop hl
        push hl
        ld a,(UAX+2)            ; roll
        or a
        call nz,ROT2W
        ld a,(UAX+7)            ; pitch: y -= s*128
        or a
        jr z,.dc
        ld d,a
        ld e,0
        sra d
        rr e
        inc hl
        inc hl
        ld a,(hl)
        sub e
        ld (hl),a
        inc hl
        ld a,(hl)
        sbc a,d
        ld (hl),a
.dc:    pop hl                  ; in view and not too near?
        push hl
        inc hl
        inc hl
        inc hl
        ld a,(hl)
        add a,YLIM
        cp 2*YLIM
        jr nc,.new
        dec hl
        dec hl
        ld a,(hl)
        add a,$40
        jp m,.new
        inc hl
        inc hl
        inc hl
        inc hl
        ld a,(hl)
        cp $70
        jr c,.dk
.new:   pop hl
        push hl
        call STARNEW
.dk:    pop hl
        ld a,l
        add a,DSZ
        ld l,a
        pop bc
        dec b
        jp nz,.du
        ld a,$CD                ; ROT2Q back to 3 exact shears
        ld (ROT2Q.c2),a
        xor a
        ld (ROT2Q.d2),a
        call LASOFF             ; F8: our laser, in paper

        ld hl,(UBOX)            ; ---- draw: clear every box, then ships
        ld b,NSLOT
.cb:    push bc
        push hl
        ld b,(hl)
        inc hl
        ld d,(hl)
        inc hl
        ld c,(hl)
        inc hl
        ld e,(hl)
        ld a,c
        inc a
        call nz,CLRBOX
        pop hl
        ld a,l
        add a,4
        ld l,a
        pop bc
        djnz .cb
        ld a,GM_INK
        call GMODE
        call PLDRAW             ; F7: planet, sun
        ld hl,CACHE0
        ld (UCP),hl
        xor a
        ld (UIDX),a
        ld hl,SLOTS
        ld de,(UBOX)
.ds:    push hl                 ; re-project every 1st, 2nd or 4th update by
        push de                 ; z (staggered by slot), else redraw the cache
        ld bc,(UCP)
        ld a,l
        add a,S_TYPE
        ld l,a
        ld a,(hl)
        inc a
        jr z,.dm
        inc l                   ; F8: exploding (S_EXPL 1..$80)?
        ld a,(hl)
        dec l
        dec a
        jp p,.dx
        ld a,l
        sub S_TYPE-S_Z-1
        ld l,a
        ld e,0
        ld a,(hl)               ; z high byte; behind: every update
        or a
        jp m,.ph
        cp NEARZ>>8
        jr c,.ph
        inc e
        cp MIDZ>>8
        jr c,.ph
        ld e,3
        ld a,(UAX+2)            ; far: every 2nd update while turning
        ld hl,UAX+6
        or (hl)
        jr z,.ph
        dec e
        dec e
.ph:    ld a,(UCNT)
        ld hl,UIDX
        add a,(hl)
        and e
        pop de
        pop hl
        push hl
        push de
        jr z,.rp
        push hl
        ld h,b
        ld l,c
        call DRAWCACHE
        pop hl
        pop de
        push de
        jr nc,.dn               ; else not cached: re-project
        jr .rs
.rp:    ld (DSCACHE),bc
.rs:    call DRAWSHIP
        jr .dn
.dx:    pop de                  ; F8: explosion cloud instead
        push de
        call EXPDRAW
        jr .dn
.dm:    ld a,$FF                ; empty: no box, cache invalid
        inc bc
        inc bc
        inc bc
        inc bc
        ld (bc),a
        ex de,hl
        inc hl
        inc hl
        ld (hl),a
.dn:    ld hl,(UCP)
        ld de,CACHESZ
        add hl,de
        ld (UCP),hl
        ld hl,UIDX
        inc (hl)
        pop de
        pop hl
        ld a,e
        add a,4
        ld e,a
        ld a,l
        add a,SHIPSZ
        ld l,a
        cp (SLOTS+NSLOT*SHIPSZ)&255
        jp nz,.ds
        ld a,GM_EOR             ; dust (EOR, F7b)
        call GMODE
        ld hl,DUST
        ld b,NDUST
.dp:    push bc
        push hl
        ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
        sla e
        rl d
        ld a,d
        xor $80
        ld b,a                  ; x = 128 + x/128
        ld e,(hl)
        inc hl
        ld d,(hl)
        sla e
        rl d
        ld a,CENY-1
        sub d
        ld c,a                  ; y = CENY-1 - y/128
        pop hl
        push hl
        ld a,(UDOLD)
        add a,l
        ld l,a
        ld (hl),b
        inc hl
        ld (hl),c
        call PLOT
        pop hl
        ld a,l
        add a,DSZ
        ld l,a
        pop bc
        djnz .dp
        ret

; KEYT: NZ if the key at (HL) (KEYS row low byte, mask) is down; HL += 2
KEYT:   ld a,(hl)
        inc hl
        push hl
        ld l,a
        ld h,KEYS>>8
        ld a,(hl)
        pop hl
        and (hl)
        inc hl
        ret

; UKEYS: per axis limit, minus key, plus key; then faster, slower
UKEYS   db 48,(KEYS+5)&255,$02,(KEYS+5)&255,$01 ; roll: O, P
        db 24,(KEYS+2)&255,$01,(KEYS+1)&255,$01 ; pitch: Q (dive), A (climb)
        db (KEYS+7)&255,$01,(KEYS+0)&255,$02    ; SPACE, Z
        ASSERT KEYS>>8 == (KEYS+7)>>8

;---- ROTPL: rotate ship HL (position and axes) in the plane (-t, s) at DE,
; C = 0 for (x,y), 2 for (y,z); marks the slot UBIT dirty.  Keeps HL
ROTPL:  ld a,(de)
        or a
        ret z
        push hl
        ex de,hl
        ld e,(hl)
        inc hl
        ld d,(hl)
        ld (UPNT),de
        ld hl,UDIRTY
        ld a,(UBIT)
        or (hl)
        ld (hl),a
        pop hl
        push hl
        ld a,l
        add a,c
        add a,S_SIDE
        ld e,a                  ; first axis u
        ld a,c
        srl a
        add a,c
        add a,l
        ld l,a                  ; position u (x or y)
        push de
RPM:    ld a,$80                ; SMC: $81 = 24-bit positions (F7)
        ld (USH),a
        ld d,h
        ld e,l
        inc de
        inc de
        inc de
        call ROT2
        xor a
        ld (USH),a
        pop de
        ld l,e
        ld b,3
.v:     push bc
        call ROT2W
        ld a,l
        add a,6
        ld l,a
        pop bc
        djnz .v
        pop hl
        ret

;---- ROT2Q (P1): ROT2 for the rounded-high-byte mode (USH 0: axes, dust,
; F8's TURN, F7's spin), bit-exact, values in HL', DE', products by QMI:
;   u -= t rh(v),  v += 2t rh(u),  u -= t rh(v)      (-t = UPNT; s = 2t)
; Every caller has s = 2t (so v += s rh(u) = v - 2 (-t rh(u)) exactly) and
; |t| + |rh| <= 128 at every multiply, QMI's exact range: axes (STEPF, TURN,
; spin) are clamped to +-$4100, so |rh| <= 66, with |t| <= 21 (rate 48 x 7
; frames; TURN 14, spin 7); dust (2 shears, below) has |rh(y)| <= 42 and
; |rh(x)| <= 103 (64 x 1.5 zoom + the first shear), |t| <= 21.
; Dust mode (STEPF's dust loop, P1): two shears, u -= 2t rh(v), v += 2t rh(u)
; (area-preserving, a rotation to first order; dust needs no more).
; ROT2W: (HL), (HL+2).  Keeps HL; clobbers A, BC, DE, BC', DE', HL'
ROT2W:  ld d,h                  ; (HL), (HL+2)
        ld e,l
        inc de
        inc de
ROT2Q:  ld a,(UPNT)
        ld b,a                  ; B = -t
        ld (.lu+1),hl           ; SMC: u, v addresses
        ld (.su+1),hl
        ex de,hl
        ld (.lv+1),hl
        ld (.sv+1),hl
        exx
.lv:    ld hl,(0)               ; SMC
        ex de,hl                ; DE' = v
.lu:    ld hl,(0)               ; SMC: HL' = u
        call .tu                ; u -= t rh(v)
        ld a,l                  ; v -= 2 (-t rh(u))
        rla
        ld a,h
        adc a,0
        exx
        ld c,a
        QMI
        add hl,hl
        push hl
        exx
        pop bc
        ex de,hl
        or a
        sbc hl,bc
        ex de,hl
.c2:    call .tu                ; u -= t rh(v) (SMC: ld bc,nn = skip)
.su:    ld (0),hl               ; SMC
        ex de,hl
.sv:    ld (0),hl               ; SMC
        exx
        ld hl,(.su+1)
        ret
.tu:    ld a,e                  ; (alternate set) HL' += B rh(DE')
        rla
        ld a,d
        adc a,0
        exx
        ld c,a
        QMI
.d2:    nop                     ; SMC: ADD HL,HL doubles (dust mode)
        push hl
        exx
        pop bc
        add hl,bc
        ret

;---- ROT2: rotate words (HL), (DE) by UPNT (three shears).  Keeps HL
ROT2:   push de
        ld a,(UPNT)
        ld b,a
        call SHEAR              ; u -= t v
        pop de
        ex de,hl
        push de
        ld a,(UPNT+1)
        ld b,a
        call SHEAR              ; v += s u
        pop de
        ex de,hl
        ld a,(UPNT)
        ld b,a
        jp SHEAR                ; u -= t v

;---- SHEAR: word (HL) += B * word (DE) (B signed), rounded:
;   USH = $80: B * (DE) / 256 exact; else B * high byte of (DE), rounded,
;   / 2^USH.  Keeps HL, B.  V1: SHEAR, then HL += 2, DE += 2.
;   USH = $81 (F7): 24-bit (HL) += B * 24-bit (DE) / 256 (SH24X).
; AXPY: vector (HL) += B * vector (DE) (SHEAR three times)
AXPY:   call V1
        call V1
V1:     push de
        call SHEAR
        pop de
        inc de
        inc de
        inc hl
        inc hl
        ret
SHEAR:  push hl
        ex de,hl
        ld a,(USH)
        or a
        jp m,.x
        push af
        call RHI
        call MULS
        pop af
        or a
        jr z,ADDTO
.s:     sra h
        rr l
        dec a
        jr nz,.s
        jr nc,ADDTO
        inc hl
        jr ADDTO
.x:     rrca                    ; USH $81: 24-bit (F7's SH24X)
        jp c,SH24X
        ld e,(hl)
        inc hl
        ld d,(hl)
        call MUL168
        sla l
        ld l,h
        ld h,a
        jr nc,ADDTO
        inc hl
ADDTO:  ex de,hl                ; (dest on the stack) += DE
        pop hl
        ld a,(hl)
        add a,e
        ld (hl),a
        inc hl
        ld a,(hl)
        adc a,d
        ld (hl),a
        dec hl
        ret

; RHI: C = high byte of the word at HL, rounded.  HL += 1, clobbers A
RHI:    ld a,(hl)
        add a,$80
        inc hl
        ld a,(hl)
        adc a,0
        ld c,a
        ret

;---- TIDY: Gram-Schmidt on the axes of ship HL, one step per TTAB pair
; (v, w): v += c w, c = (1 - v.v)/2 if v = w (normalise), else -v.w.
; TSTEP: step A (0..5) only (P1: FLIPW runs them one at a time)
TIDY:   xor a
.a:     push af
        push hl
        call TSTEP
        pop hl
        pop af
        inc a
        cp 6
        jr c,.a
        ret
TSTEP:  add a,a
        add a,TTAB&255
        ld c,a
        adc a,TTAB>>8
        sub c
        ld b,a
        ld a,4
        ld (USH),a
        ld a,(bc)
        inc bc
        push hl
        push bc
        add a,l
        ld e,a                  ; v
        ld a,(bc)
        add a,l
        ld l,a                  ; w
        ld d,h
        ex de,hl
        push hl
        push de
        call DOT
        pop de
        pop hl
        ld a,l
        sub e
        push hl
        push de
        ld hl,(UACC+1)          ; v.w (1/4096)
        jr nz,.o
        ld de,-$1000
        add hl,de
        sra h
        rr l
.o:     call NEGHL
        call CLAMP8
        ld b,a
        pop de
        pop hl
        call AXPY
        pop bc
        pop hl
        xor a
        ld (USH),a
        ret
TTAB    db S_NOSE,S_NOSE, S_ROOF,S_NOSE, S_ROOF,S_ROOF
        db S_SIDE,S_NOSE, S_SIDE,S_ROOF, S_SIDE,S_SIDE

;---- FLIPW (P1): FLIP that works while it waits.  Shows DRAWBUF from the
; next frame, then does the logic that draws nothing: F8's tactics for
; this update (CBIDLE, always), and TIDY steps (TIDYW: at least one if any
; is queued, two if more are waiting, more until the frame ticks); waits
; for the tick if it has not
; come, then draws into the other buffer.  Clobbers all
FLIPW:  ld a,(DRAWBUF)
        ld (SHOWBUF+1),a
        ld a,(SV_FRAMES)
        ld (.fr+1),a            ; SMC
        call CBIDLE
        call TIDYW              ; one step, and a second while others wait
        jr z,.w                 ; (keeps TIDY's interval as before P1)
        ld a,(UTQ)
        or a
        call nz,TIDYW
.t:     ld hl,SV_FRAMES
        ld a,(.fr+1)
        cp (hl)
        jr nz,.w                ; the frame has ticked
        call TIDYW              ; not yet: another step, if any
        jr nz,.t
.w:     ld a,(DRAWBUF)          ; FLIP's wait and swap
        xor (SCREEN^SCREEN_B)>>8
        ld c,a
        ld hl,SV_FRAMES
.fr:    ld a,0                  ; SMC frames at the flip
        jp FLIP.w

;---- TIDYW: one TIDY step of the queued block (UTC), starting the next one
; (lowest bit of UTQ; bit 7: the station at STPTR) when none is in hand.
; Z = nothing queued.  Clobbers all
TIDYW:  ld a,(UTC)
        or a
        jr nz,.go
        ld a,(UTQ)
        or a
        ret z
        ld b,a                  ; take the lowest bit
        neg
        and b
        ld (UTC),a
        xor b
        ld (UTQ),a
        xor a
        ld (UTK),a
        ld a,(UTC)
.go:    ld hl,(STPTR)
        cp $80
        jr z,.st
        ld hl,SLOTS
        ld de,SHIPSZ
.f:     rra
        jr c,.st
        add hl,de
        jr .f
.st:    ld a,(UTK)
        call TSTEP
        ld hl,UTK
        inc (hl)
        ld a,(hl)
        sub 6
        jr c,.nz
        ld (UTC),a              ; 0: done
.nz:    or 1                    ; NZ
        ret

; DOT: UACC = vector (HL) . vector (DE), 2.14 words, UACC 1.0 = 2^20.
; Each term a*b = a*bh + ah*bl with b = 256 bh + bl, bl the signed low
; byte (exact) and ah a rounded to its high byte: error < 2^-14 per term.
DOT:    ld b,3
        xor a
        ld (UACC),a
        ld (UACC+1),a
        ld (UACC+2),a
.t:     push bc
        push de
        push hl
        ex de,hl
        ld a,(hl)
        ld (.bl+1),a
        call RHI
        ld b,c
        pop hl
        push hl
        ld e,(hl)
        inc hl
        ld d,(hl)
        call MUL168             ; A:HL = a*bh
        call ADDACC
        pop hl
        push hl
        call RHI
.bl:    ld b,0                  ; SMC bl
        call MULS               ; HL = bl*ah
        ld a,h
        rla
        sbc a,a
        call ADDACC
        pop hl
        inc hl
        inc hl
        pop de
        inc de
        inc de
        pop bc
        djnz .t
        ret

ADDACC: ld de,(UACC)            ; UACC += A:HL
        add hl,de
        ld (UACC),hl
        ld hl,UACC+2
        adc a,(hl)
        ld (hl),a
        ret

; CLAMP8: A = HL limited to -127..127 (HL = -128 gives -128)
CLAMP8: ld a,l
        add a,a
        ld a,h
        adc a,0
        ld a,l
        ret z
        ld a,h
        rla
        ld a,127
        ret nc
        ld a,-127
        ret

;---- RNDV: random words at HL from the table at BC: per word mask, base,
; gap: low byte random, high byte (random & mask) + base; HL += 2 + gap.
; Ends at mask 0.  Clobbers A, BC, E, HL
RNDV:   ld a,(bc)
        or a
        ret z
        call RAND
        ld (hl),a
        inc hl
        call RAND
        ld e,a
        ld a,(bc)
        and e
        inc bc
        ld e,a
        ld a,(bc)
        add a,e
        inc bc
        ld (hl),a
        inc hl
        ld a,(bc)
        inc bc
        add a,l
        ld l,a
        jr RNDV
SPTAB   db $0F,-8,1, $07,-4,1, $0F,$10,1, 0     ; ship: x, y, z
SNTAB   db $7F,-$40,0, YMSK,-(YMSK+1)/2,0, $1F,4,0, 0 ; dust: x, y, w

; STARNEW: scatter the dust particle at HL (keeps its old positions)
STARNEW:
        push hl
        push bc
        ld bc,SNTAB
        call RNDV
        pop bc
        pop hl
        ret

;---- RAND: 16-bit xorshift (J. Metcalf) ------------------------------------
RAND:   push hl
        ld hl,(USEED)
        ld a,h
        rra
        ld a,l
        rra
        xor h
        ld h,a
        ld a,l
        rra
        ld a,h
        rra
        xor l
        ld l,a
        xor h
        ld h,a
        ld (USEED),hl
        pop hl
        ret

FLIGHT_END:
