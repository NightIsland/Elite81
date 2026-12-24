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
; byte of the other component (one MULS).  The angle is the sum of
; KEYFR's per-frame rates with the remainder carried (exact on average).
; TIDY (Gram-Schmidt): nose normalised (one Newton step, v += v(1-|v|^2)/2),
; roof made orthogonal to nose and normalised, side made orthogonal to both
; and normalised; dot products to 2^-14.  Axis components
; are clamped to -$4100..$40FF (XVERT's s.6 matrix then stays within +-65).
;
; Units: 1 = blueprint unit; speeds (ours, S_SPEED) 1 = 1/4 unit per frame;
; turn rates 1/2048 rad per frame.  Keys: O/P roll left/right, Q/A dive/
; climb, SPACE/Z faster/slower, read every frame by KEYFR (F8b); the
; HANDLING constants below set rates and ramps.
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
;   KEYFR    per-frame input (F8b): VSHOOK calls it every TV frame
;   STEPF    one update of UFR frames (turn, universe, dust), drawn into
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
        IFNDEF B_MAXSH
        DEFINE B_MAXSH 2        ; F8c: balance (see combat.asm)
        ENDIF
        IFNDEF B_SPAWN
        DEFINE B_SPAWN 255      ; spawn chance frames/(B_SPAWN+1) per update
                                ; (31 or 255)
        ENDIF
MAXSH   equ B_MAXSH             ; ships the spawner keeps alive (M2)
NEARZ   equ 512                 ; re-project every update below this z,
MIDZ    equ 1536                ; every 2nd below this, else every 4th
                                ; (every 2nd while turning)
SPMAX   equ 40                  ; our top speed (10 units per frame)
; ---- HANDLING (F8b): tune here.  Rates in 1/2048 rad per frame (8 = 1 px
; of a distant target per frame); limits, UP and DN all <= 48
        IFNDEF B_RLIM
        DEFINE B_RLIM 24        ; F8c: trial override
        ENDIF
        IFNDEF B_PLIM
        DEFINE B_PLIM 24
        ENDIF
        IFNDEF B_PKNEE
        DEFINE B_PKNEE 8        ; 0, or pitch rate above which it grows
        ENDIF                   ; only every (B_PSLOW+1)th frame
        IFNDEF B_PSLOW
        DEFINE B_PSLOW 3
        ENDIF
RLIM    equ B_RLIM                  ; roll: top rate (24 = 0.59 rad/s); was 48
RUP     equ 1                   ;  ramp while the rate grows (per frame)
RDN     equ 8                   ;  ramp while it shrinks or reverses
PLIM    equ B_PLIM                   ; pitch: 1/3 of roll (11 Nov: pitch moves the whole view, roll only spins it; Elite: pitch max 8 vs roll 31)
PUP     equ 1
PKNEE   equ B_PKNEE             ; (for the tests: KEYFR's knee)
PSLOW   equ B_PSLOW
PDN     equ 8
DMAX    equ 256                 ; summed rates per update kept below this
        IFNDEF JOY
        DEFINE JOY 1            ; 1 = also read the ZXpand+ joystick
        ENDIF
YLIM    equ CENY/2              ; dust y limit, high byte (1/128 px)
        IF 2*YLIM >= 64           ; new dust: y high byte in a power-of-two
YMSK    equ 63                  ; band within +-YLIM (RNDV masks): all of
        ELSE                    ; the view at VIEWH 128, the middle
YMSK    equ 31                  ; +-32 lines at 64 <= VIEWH < 128
        ENDIF
DSZ     equ 10                  ; dust: x, y, w words, then old x,y in A, B
XX      equ PW                  ; F8b: held-picture point (SHIPWS scratch,
YY      equ PW+1                ; free outside DRAWSHIP)
XHALF   equ PW+2                ; F8b: H, the centre before the turn
XX0     equ PW+3
YY0     equ PW+4
XCEN    equ PW+5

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
        ld a,SCREEN>>8          ; clear both buffers, then draw into B (A
        ld (DRAWBUF),a          ; first: after docking, a jump or GAME OVER
        call CLRALL             ; DRAWBUF may already be B, F12)
        ld a,SCREEN_B>>8
        ld (DRAWBUF),a
        call CLRALL
        call FLINIT
        call DINIT              ; F6 dashboard
        call DKINIT             ; F12: launch, arrival (F11) or new game
                                ; (F11, then docked); then F8's CBINIT
                                ; (then F7's PLINIT: planet, sun, station)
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
        call DKUPD              ; F12 docking checks, then F8 combat and
                                ; F6's DASH
        call HUPD               ; FLIPW: tactics and TIDY in the wait (P1),
                                ; then F11's chart if C is down
        jr .lp

;---- FLINIT -----------------------------------------------------------------
FLINIT: ld hl,FLYWS             ; slots and boxes: empty
        ld bc,UVARS-FLYWS-1
        ld a,$FF
        call FILL
        ex de,hl                ; variables, dust, template: 0
        ld bc,DUSTWS+255-UVARS
        xor a
        call FILL
        ld hl,CACHE0            ; caches: invalid
        ld bc,NSLOT*CACHESZ-1
        ld a,$FF
        call FILL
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
STEPF:  ld a,(UFR)
        add a,a
        add a,a
        add a,a
        add a,a
        ld (UF16),a
        ld hl,KR+KACC           ; roll, then pitch (F8b): t = (rem + 16 d) / 256,
        ld bc,UAX+1             ; d = KEYFR's rates summed over the frames
.ax:    ld (.rd+2),hl           ; since the last update.  SMC: this axis
.rd:    ld de,(0)               ; acc: one instruction, so KEYFR can't split it
        inc hl
        inc hl
        ld a,e                  ; d = acc - last; last = acc
        sub (hl)
        ld (hl),e
        ld e,a
        inc hl
        ld a,d
        sbc a,(hl)
        ld (hl),d
        ld d,a
        push hl
        ld hl,DMAX              ; |d| < DMAX: |t| <= 16 (ROT2Q's range)
        add hl,de
        ld a,h
        cp 2*DMAX>>8
        jr c,.d1
        rla
        ld hl,0
        jr c,.d1
        ld hl,2*DMAX-1
.d1:    add hl,hl               ; 16 (d + DMAX)
        add hl,hl
        add hl,hl
        add hl,hl
        ld a,(bc)
        add a,l
        ld (bc),a               ; rem
        ld a,h
        adc a,-(DMAX>>4)
        inc bc
        ld d,a
        neg
        ld (bc),a               ; -t
        inc bc
        ld a,d
        add a,a
        ld (bc),a               ; s
        inc bc
        inc bc
        pop hl
        inc hl                  ; next axis' sum (KROW 5)
        inc hl
        ld a,c
        cp (UAX+9)&255
        jr nz,.ax
        ld a,(USPEED)           ; (KEYFR sets it every frame)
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

        ld a,(UNACT)            ; spawn: chance frames/(B_SPAWN+1) while < MAXSH alive
        cp MAXSH
        jr nc,.ns
        call RAND
        and B_SPAWN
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
        ld e,3                  ; far: every 4th, turning too (F8b: .xc)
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
        ld a,(UAX+2)            ; F8b: held, and we turned this update: turn
        ld c,a                  ; the cached picture with us first (.xc)
        ld a,(UAX+6)
        or c
        push de
        call nz,.xc
        pop de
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

;---- STEPF.xc (F8b): turn the held picture in the cache at HL with us, in
; place, about the view centre, on X = x - CENX, Y = CENY - y: roll by two
; shears, X -= s Y, then Y += s X (as 2s (X >> 1), within the 8-bit
; quarter squares), each rounded (as the dust: a rotation to first order,
; s = 2t = the angle in 1/256 rad); pitch
; as a shift, Y -= s (angle 2t/256 at 256 px per radian).  The cache box
; becomes the new points' box.  A clipped line (an end on the view's edge)
; or a point leaving the view: the cache is marked full, so DRAWCACHE
; returns carry and STEPF re-projects.  Keeps HL; uses the alternate set
.xq:    ld c,a                  ; A = round(A B / 256) (|A| + |B| <= 128)
        add a,b
        ld e,a
        ld a,c
        sub b
        ld l,a
        SQDIFF
        ld a,l
        rla
        ld a,h
        adc a,0
        ret
.xg:    exx                     ; not done: re-project
        pop hl
        push hl
        ld de,4
        add hl,de
        ld (hl),$FF
.xe:    pop hl
        ret
.xc:    push hl
        ld de,4
        add hl,de
        ld a,(hl)               ; NL: 0 nothing drawn, $FF not cached
        inc a
        cp 2
        jr c,.xe
        dec a
        add a,a
        add a,a
        inc a
        add a,l
        ld (.xn+1),a            ; SMC: low byte of the lines' end
        ld a,(UAX+7)
        ld (.x3+1),a            ; SMC: s (pitch)
        ld de,$00FF
        ld (SBOX+2),de          ; miny, maxy
        inc hl
        push hl
        exx
        pop hl                  ; HL' -> point
        ld bc,$00FF             ; C' = min x, B' = max x
        exx
.xp:    exx
        ld a,(hl)               ; X = x - CENX
        inc a
        cp 2
        jr c,.xg                ; on the edge: a clipped line
        add a,$7F
        ld d,a
        inc hl
        ld a,(hl)               ; Y = CENY - y
        dec a
        cp VIEWH-2
        jr nc,.xg
        cpl
        add a,CENY
        ld e,a
        exx
        ld b,a
        ld a,(UAX+2)            ; -2t Y
        add a,a
        call .xq
        exx
        add a,d                 ; X += -t Y
        jp pe,.xg
        ld d,a
        sra a
        exx
        ld b,a
        ld a,(UAX+3)            ; 2s (X >> 1)
        add a,a
        call .xq
        exx
        add a,e                 ; Y += s X
.x3:    sub 0                   ; SMC s: Y -= s (pitch)
        cpl
        add a,CENY+1            ; y = CENY - Y
        cp VIEWH
        jp nc,.xg
        ld (hl),a
        ld e,a
        ld a,(SBOX+2)
        cp e
        jr c,$+6
        ld a,e
        ld (SBOX+2),a
        ld a,(SBOX+3)
        cp e
        jr nc,$+6
        ld a,e
        ld (SBOX+3),a
        dec hl
        ld a,d
        xor $80                 ; x
        ld (hl),a
        cp c
        jr nc,$+3
        ld c,a
        cp b
        jr c,$+3
        ld b,a
        inc hl
        inc hl
        ld a,l
.xn:    cp 0                    ; SMC end
        exx
        jp nz,.xp
        exx
        ld (SBOX),bc            ; min x, max x
        exx
        pop de                  ; cache box = the new points' box
        push de
        ld hl,SBOX
        ld bc,4
        ldir
        pop hl
        ret

;---- KEYFR (F8b): per-frame input.  VSHOOK calls it every TV frame (top
; margin, NMIs running; A, BC, DE, HL are the ROM's to restore).  Reads the
; game's keys (and the ZXpand+ joystick: up Q, down A, left O, right P, fire
; M) straight from the ports; M (or fire) is latched in FIREL until CBUPD
; takes it; speed +-1 per frame held; per axis the rate moves toward the
; keys' target (-LIM, 0, +LIM) by UP while it grows, by DN while it shrinks
; or reverses, and is added to the axis' 16-bit sum, which STEPF turns into
; this update's angle (KAX).  So a 1-2 frame tap gives a tiny turn at any update
; rate, and no tap is lost.  Only KEYFR writes rates and sums, only STEPF
; the "last" words.  (KEYSCAN and KEYS are test-card only now.)
KEYFR:  IF JOY
        ld bc,$E007             ; ZXpand+ joystick: 0 = on in bits 7-3
        ld a,$A0                ; (up down left right fire); $FF if absent
        out (c),a
        nop
        nop
        nop
        in a,(c)
        cpl
        and $F8
        ld e,a                  ; E: 1 = on
        ENDIF
        ld a,$DF                ; P O I U Y
        in a,($FE)
        cpl
        and 3
        ld c,a                  ; C = roll: bit 0 P (+), bit 1 O (-)
        ld a,$FD                ; A S D F G
        in a,($FE)
        rra                     ; carry = A up
        ld a,$FB                ; Q W E R T
        in a,($FE)
        rla
        cpl
        and 3
        ld b,a                  ; B = pitch: bit 0 A (+, climb), bit 1 Q (-)
        ld a,$7F                ; SPACE . M N B
        in a,($FE)
        cpl
        ld d,a                  ; D: bit 0 SPACE, bit 2 M
        and FIREM
        IF JOY
        jr z,.j0
        set 3,e                 ; M = joystick fire
.j0:    ld a,e
        or a
        jr z,.j1
        rrca                    ; joystick: left, right -> roll bits 1, 0
        rrca
        rrca
        rrca
        ld l,a
        and 3
        or c
        ld c,a
        ld a,l
        rrca                    ; up, down -> pitch bits 1, 0
        rrca
        and 3
        or b
        ld b,a
        ld a,e
        and 8                   ; fire
.j1:
        ENDIF
        ld hl,FIREL
        or (hl)
        ld (hl),a
        ld hl,USPEED
        rr d                    ; SPACE: faster
        jr nc,.s1
        ld a,(hl)
        cp SPMAX
        jr nc,.s1
        inc (hl)
.s1:    ld a,$FE                ; Z: slower
        in a,($FE)
        and $02
        jr nz,.s2
        dec (hl)
        jp p,.s2
        inc (hl)
.s2:    ld a,c                  ; idle (no keys, rates 0): nothing to do
        or b
        jr nz,.go
        ld a,(KR)
        ld hl,KP
        or (hl)
        ret z
.go:    push bc
        ld a,c                  ; roll
        ld c,RLIM
        ld de,RDN*256+RUP
        ld hl,KR
        call KAX
        pop af                  ; A = B: pitch
        ld c,PLIM
        ld de,PDN*256+PUP
        ld hl,KP
; KAX: one axis.  A = keys (1 plus, 2 minus, else none), C = LIM, D = DN,
; E = UP, HL -> rate, then its sum
KAX:    ld b,a
        ld a,(hl)
        dec b
        jr z,.kp
        dec b
        jr z,.km
        or a                    ; none: toward 0 by DN
        ret z
        jp p,.n
        add a,d
        jp m,.st
        xor a
        jr .st
.n:     sub d
        jp p,.st
        xor a
        jr .st
.km:    neg                     ; minus: plus, mirrored
        call .pl
        neg
        jr .st
.kp:    call .pl
        jr .st
.pl:    or a                    ; rate >= 0: + UP, up to LIM; < 0: + DN
        jp m,.pd
        IF B_PKNEE              ; F8c: pitch above the knee grows only on
        cp B_PKNEE              ; frames where FRAMES & B_PSLOW = 0 (taps
        jr c,.u                 ; as before, a held key reaches PLIM later)
        ld b,a
        ld a,l                  ; (roll: as before)
        cp KP&255
        ld a,b
        jr nz,.u
        ld a,(SV_FRAMES)
        and B_PSLOW
        ld a,b
        ret nz
.u:
        ENDIF
        add a,e
        cp c
        ret c
        ld a,c
        ret
.pd:    add a,d
        ret
.st:    ld (hl),a               ; sum += rate
        inc hl
        ld e,a
        rla
        sbc a,a
        ld d,a
        ld a,(hl)
        add a,e
        ld (hl),a
        inc hl
        ld a,(hl)
        adc a,d
        ld (hl),a
        ret

; per axis (F8b): rate, sum, STEPF's last sum.  Limits and ramps: HANDLING
KR      db 0                    ; roll (O, P)
        dw 0,0
KP      db 0                    ; pitch (Q dive, A climb)
        dw 0,0
FIREL   db 0                    ; non-zero if M (or fire) was down since CBUPD
KRATE   equ 0                   ; last looked
KACC    equ 1
KROW    equ KP-KR
        ASSERT KROW == 5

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
; spin) are clamped to +-$4100, so |rh| <= 66, with |t| <= 21 (STEPF 16 by
; DMAX, F8b; TURN 14, spin 7); dust (2 shears, below) has |rh(y)| <= 42 and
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
