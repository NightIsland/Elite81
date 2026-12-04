;=============================================================================
; combat.asm - F8: lasers, damage, explosions, tactics, collisions, spawn
;              rules, game over, AY sound
;
; Ship state in the spare bytes of each 36-byte block (ship.asm layout):
;   S_EXPL  1..$80 = exploding, frames since death; anything else = not
;           (0 from spawns and the station, $FF from FLINIT's empty slots)
;   S_ENRG  energy (0 = dies this update)
;   S_ROLE  bits 0-1 the spawn kind (0 Cobra trader, 1 Cobra pirate,
;           (bit 6: breaking away, F8c's B_BREAK)
;           2 Sidewinder, 3 Viper: BOUNTY's index), bit 7 set by our laser;
;           0 = trader, else hostile
;   S_LCD   its laser's cooldown (frames);  S_SEED explosion cloud seed
; The station (T_CORIOLIS) takes no part: never hit, never steered.
;
; Per update (FLY: STEPF, then CBUPD, which ends in DASH):
;   our laser: M fires every LASRATE frames: two ink lines from the bottom
;     corners to the view centre (erased in that buffer's next STEPF by
;     LASOFF, in paper, before anything is redrawn); every live ship whose
;     box drawn this update (F5's UBOX) touches the centre +-HM is hit: it
;     loses LDMG and turns hostile (traders fight back)
;   each live ship: energy 0 -> explodes (S_EXPL = 1, slot freed after
;     EXPLEN frames); nearer than max(2r, 64) in every axis -> collision
;     (it dies, we take CDMG); hostile ships steer (TACT) and fire, in
;     CBIDLE from FLIP's wait (P1: shown and checked the next update)
;   we recharge (shields UFR, energy 1 per update); energy 0 -> game over
;   an enemy that fired at us in the last CBIDLE (EFIRE): its beam, one ink
;     line from the centre of its box drawn this update to the bottom centre
;     of the view, kept in that buffer's record (CLAS+1..4) and erased by
;     LASOFF two updates later, like our laser (P2a)
;   a ship that dies (laser or collision) is a kill (P2a): BOUNTY by its
;     spawn kind added to CASH (0.1 Cr), KILLS + 1, RATING from KILLS with
;     Elite's thresholds (8 16 32 64 128 512 2560 6400 kills: Harmless,
;     Mostly Harmless, Poor, Average, Above Average, Competent, Dangerous,
;     Deadly, Elite = 0..8)
;   F8d: a live non-exploding ship with S_ROLE not 0 (pirate, or turned
;     hostile) also sets CPEND bit 7, and OUCH (every hit on us) sets CRED
;     to RHOLD frames: DASH's Yellow / Red Alert
;   crosshair redrawn (ink); "S" below the compass while in the safe zone
;     (as Elite; user's play test, 12 Nov: without it you can't tell where
;     the safe zone ends)
; Damage to us (OUCH): DSHLD absorbs, the rest comes off DENRG (F6 shows
; both).
;
; Tactics (simplified Elite TACTICS): d = the vector to us (or away from
; us when fleeing: energy < 1/4 of the type's, or nearer than CLOSE*256),
; scaled so its largest component is 32..63; a, b, c = d . side, roof,
; nose (high bytes).  thr = c/8 (c > 0), else -1 (turn whichever way).
; a > thr: nose toward +side, a < -thr: toward -side (likewise b, roof),
; B_ETURN/256 rad per frame each (ROT2 on the axis pairs; slot marked for
; TIDY; F8c: was fixed at 4/256, 4x our pitch).
; Fires when attacking, |a|, |b| <= thr, c > 0, within FIRER*256 in every
; axis, its cooldown is 0, and we are not in the safe zone.
;
; Explosion (EXPDRAW, from F5's draw loop instead of DRAWSHIP): the centre
; and cloud radius R = 2*S_EXPL+8 units are projected: z shifted left n
; times to 32768..65535, offset = (v << n) / ((z << n) >> 8); NEDOT dots at
; centre + (dx, dy)*rad/128, (dx, dy) from an 8-bit LCG seeded by S_SEED,
; so the cloud keeps its shape as it grows.  The box is centre +- rad,
; clipped, so F5's box clearing erases it in both buffers.  Nothing is
; drawn while z < 64, |x| or |y| > z/2, or the centre is off the view.
;
; Spawning: F5's spawner (MAXSH, position, heading) calls CBSPN for the
; type: in the safe zone (PLSAFE) a Cobra trader only; else 1 in 4 each a
; Cobra trader, Cobra pirate, Sidewinder or Viper (pirates).
;
; Sound: an AY at the ZXpand+ / ZON X ports (select $CF, write $0F, read
; $CF) is detected by CBINIT (register 2 written and read back); without
; it SOUND does nothing.
;
; Entry points (none touch IX, IY or AF'; all clobber everything)
;   CBINIT   reset combat state, detect the AY, then PLINIT (FLY)
;   CBUPD    combat update after STEPF (DRAWBUF still the new picture);
;            ends with DASH; on death shows GAME OVER and restarts FLY.
;            Marks the ships to steer in CPEND; their TACT runs in CBIDLE
;   CBIDLE   tactics and collisions of the marked ships (F5's FLIPW, after
;            the picture is complete; P1)
;   CBSPN    set the spawn template UT's type and state (F5's spawner)
;   LASOFF   erase an enemy beam (P2a) and our laser from DRAWBUF if they
;            are there (STEPF, before the box clears; leaves GMODE paper if
;            it erased), our laser unless CBUPD will fire and redraw it this
;            update (P1)
;   EXPDRAW  HL = S_TYPE of an exploding ship, DE = its box, BC = its F4c
;            cache: invalidate the cache, draw the cloud, write the box
;=============================================================================

S_EXPL  equ S_TYPE+1            ; ship block spare bytes (see above)
S_ENRG  equ S_TYPE+2
S_ROLE  equ S_TYPE+3
S_LCD   equ S_TYPE+4
S_SEED  equ S_TYPE+5
        ASSERT S_SEED < SHIPSZ

FIREM   equ $04                 ; M: KEYS+7 ($7F row) bit 2
LASRATE equ 8                   ; frames between our shots
        IFNDEF B_LDMG
        DEFINE B_LDMG 16        ; F8d: our laser's damage (F15: x2 beam laser);
        ENDIF                   ; was 24
        IFNDEF B_EC
        DEFINE B_EC 160         ; F8d: energies (hits to kill = energy/LDMG
        ENDIF                   ; rounded up): Cobra B_EC, Sidewinder B_ES,
        IFNDEF B_ES             ; Viper B_EV; were 128, 64, 96.  Elite: 150,
        DEFINE B_ES 80          ; 70, 120 against its laser's 15
        ENDIF
        IFNDEF B_EV
        DEFINE B_EV 112
        ENDIF
LDMG    equ B_LDMG
        ASSERT 2*LDMG < 256 && B_EC < 256 && B_ES < 256 && B_EV < 256
; ---- BALANCE (F8c): tune here (B_MAXSH, B_SPAWN in flight.asm);
; tools/f8c_measure.py measures the result.  Each can be overridden for a
; trial build: tools/build.sh -DB_ETURN=2 ...
        IFNDEF B_ETURN
        DEFINE B_ETURN 2        ; enemy turn on each axis, 1/256 rad per frame
        ENDIF                   ; (1, 2 or 4: our pitch is 1, PLIM 8)
        IFNDEF B_SPC
        DEFINE B_SPC 24         ; attack speeds: Cobra B_SPC, Sidewinder
        ENDIF                   ; B_SPS, Viper B_SPV (ours: SPMAX 40)
        IFNDEF B_SPS
        DEFINE B_SPS 32
        ENDIF
        IFNDEF B_SPV
        DEFINE B_SPV 30
        ENDIF
EDMG    equ 12                  ; their laser's damage to us
ECD     equ 32                  ; frames between their shots
CDMG    equ 64                  ; collision damage to us
        IFNDEF B_BREAK
        DEFINE B_BREAK 8        ; 0, or break off within CLOSE until this far
        ENDIF                   ; (x 256 units, max |x|,|y|,|z|)
        IFNDEF B_HM
        DEFINE B_HM 4
        ENDIF
HM      equ B_HM                ; hit margin (px) around the centre
EXPLEN  equ 48                  ; explosion frames
NEDOT   equ 16                  ; dots in a cloud
FIRER   equ $0C                 ; they fire within 3,072 units
        IFNDEF B_CLOSE
        DEFINE B_CLOSE 2
        ENDIF
CLOSE   equ B_CLOSE             ; and break away within 512 (x 256)
SIX     equ 192                 ; safe-zone "S": its byte (x 192-199),
                                ; lines SIY..SIY+4
SIY     equ VIEWH+22
        ASSERT (SIX & 7) == 0 && SIY+4 < NLINES
        ASSERT (SIX+2-TXMX) % 4 == 0 && (SIY-TXMY) % 6 == 0

CLCD    equ CBWS                ; our laser's cooldown
AYON    equ CBWS+1              ; AY found
CV      equ CBWS+2              ; tactics: direction, 3 signed bytes
TDOT    equ CBWS+5              ; a, b, c (words)
TACC    equ CBWS+11
XBLK    equ CBWS+13             ; explosion: block, R (units), then
XR      equ CBWS+15             ; centre x, y, radius (px)
ESX     equ CBWS+21
ESY     equ CBWS+22
ERAD    equ CBWS+23
CSHIP   equ CBWS+24             ; ship being updated, its slot bit
CBIT    equ CBWS+26
CMAX    equ CBWS+31             ; max |x|, |y|, |z|
CTHR    equ CBWS+33             ; tactics: dead zone
CFLEE   equ CBWS+35             ; $FF = flee
CK      equ CBWS+36             ; scaling shifts
EBOX    equ CBWS+37
ESEED   equ CBWS+39
CPEND   equ CBWS+40             ; slots whose TACT CBIDLE runs (P1)
EFIRE   equ CBWS+41             ; slot bit of an enemy that fired (P2a)
CRED    equ CBWS+42             ; F8d: Red Alert frames left (OUCH sets RHOLD,
RHOLD   equ 150                 ; DASH counts them down): 3 s
CLAS    equ CBWS                ; + DRAWBUF: bit 0 our laser drawn there,
                                ; bit 1 an enemy beam (x0,y0,x1,y1 at +1)
        ASSERT SCREEN>>8 > CRED-CBWS && (SCREEN_B-SCREEN)>>8 >= 5 && (SCREEN_B>>8)+4 < 256
        ASSERT CENX == $80
        ASSERT (CBWS & $FF) == 0 && SCREEN>>8 > 39 && (SCREEN_B>>8) < 256
        ASSERT (SLOTS & $FF) == 0 && SLOTS+NSLOT*SHIPSZ <= SLOTS+256
        ASSERT (UT & $FF) + SHIPSZ <= 256

COMBAT_START:

;---- CBINIT -----------------------------------------------------------------
CBINIT: ld hl,CBWS
        ld bc,255
        xor a
        call FILL
        ld a,2                  ; AY: register 2 = $A5, read back
        out ($CF),a
        ld a,$A5
        out ($0F),a
        in a,($CF)
        cp $A5
        jr nz,.n
        ld (AYON),a
        ld hl,AYQ
        call SOUND
.n:     jp PLINIT

;---- CBSPN: type and state of the spawn template ----------------------------
CBSPN:  ld a,(PLSAFE)           ; safe zone: 0 = Cobra trader
        or a
        ld a,0
        call z,RAND
        and 3
        ld e,a
        ld d,0
        ld hl,SPTYP
        add hl,de
        ld a,(hl)
        ld (UT+S_TYPE),a
        call TYPEP
        ld a,(hl)
        ld hl,UT+S_EXPL
        ld (hl),d               ; not exploding
        inc l
        ld (hl),a               ; energy
        inc l
        ld (hl),e               ; role: 0 trader, else hostile
        inc l
        ld (hl),d               ; cooldown
        ret

;---- CBUPD ------------------------------------------------------------------
CBUPD:  ld a,GM_INK              ; STEPF leaves EOR (dust): laser and
        call GMODE              ; crosshair are ink (fix, P1)
        ld a,(UFR)              ; ---- our laser
        ld b,a
        ld hl,FIREL             ; take KEYFR's latch (F8b): M down in any
        ld c,(hl)               ; frame since the last update
        ld (hl),0
        ld hl,CLCD
        ld a,(hl)
        sub b
        jr nc,$+3
        xor a
        ld (hl),a
        jp nz,.nf
        or c
        jr z,.nf
        ld (hl),LASRATE
        ld a,(DRAWBUF)
        ld l,a
        ld (hl),1
        ld hl,ZAPS
        call SOUND
        ld hl,LLAS
        ld b,2
        call LINES
        ld hl,SLOTS             ; hit test: every ship in the crosshairs
        ld de,(UBOX)
.h:     push hl
        push de
        call LIVE
        jr c,.hn
        ex de,hl
        ld a,CENX+HM            ; box touches the centre +- HM?
        cp (hl)
        jr c,.hn
        inc hl
        ld a,(hl)
        cp CENX-HM
        jr c,.hn
        inc hl
        ld a,CENY+HM            ; (miny $FF: nothing drawn)
        cp (hl)
        jr c,.hn
        inc hl
        ld a,(hl)
        cp CENY-HM
        jr c,.hn
        ex de,hl
        ld a,(EQUIP)            ; F15: the beam laser does twice the damage
        and EQ_BEAM
        ld a,LDMG
        jr z,$+3
        add a,a
        call HURT
.hn:    pop de
        pop hl
        ld a,e
        add a,4
        ld e,a
        ld a,l
        add a,SHIPSZ
        ld l,a
        cp (SLOTS+NSLOT*SHIPSZ)&255
        jr nz,.h
.nf:    ld hl,EFIRE             ; ---- an enemy's beam (P2a)
        ld a,(hl)
        ld (hl),0
        or a
        jr z,.nb
        ld hl,(UBOX)            ; its box drawn this update
.bx:    rra
        jr c,.bf
        inc l
        inc l
        inc l
        inc l
        jr .bx
.bf:    ld a,(hl)               ; from the box centre (not drawn: no beam)
        inc l
        add a,(hl)
        rra
        ld b,a
        inc l
        ld a,(hl)
        cp $FF
        jr z,.nb
        inc l
        add a,(hl)
        rra
        ld c,a
        ld de,CENX<<8|(VIEWH-1) ; to the bottom centre of the view
        ld a,(DRAWBUF)
        ld l,a
        ld h,CLAS>>8
        set 1,(hl)
        inc l
        ld (hl),b
        inc l
        ld (hl),c
        inc l
        ld (hl),d
        inc l
        ld (hl),e
        call LINE
.nb:    ld hl,SLOTS             ; ---- each ship
        ld a,1
.sl:    ld (CBIT),a
        ld (CSHIP),hl
        ld a,l
        add a,S_TYPE
        ld l,a
        ld a,(hl)
        cp T_CORIOLIS
        jr z,.nx
        inc a
        jr z,.nx
        inc l
        ld a,(hl)               ; S_EXPL
        dec a
        jp m,.al
        ld a,(UFR)              ; exploding: free the slot after EXPLEN
        add a,(hl)
        ld (hl),a
        cp EXPLEN
        jr c,.nx
        dec l
        ld (hl),$FF
        jr .nx
.al:    inc l
        ld a,(hl)               ; S_ENRG
        or a
        jr nz,.ok
        dec l
        ld (hl),1               ; explode
        ld a,l
        add a,S_SEED-S_EXPL
        ld l,a
        ld a,r
        ld (hl),a
        dec l                   ; a kill (P2a): bounty by spawn kind
        dec l
        ld a,(hl)               ; S_ROLE
        and 3
        ld hl,BOUNTY
        add a,l
        ld l,a
        ld c,(hl)
        ld b,0
        call CRADD
        ld hl,(KILLS)
        inc hl
        ld (KILLS),hl
        ld a,h                  ; rating (Elite's thresholds): >= 6400,
        ld c,8                  ; 2560, 512, 256 kills by the high byte
        cp 25
        jr nc,.rt
        dec c
        cp 10
        jr nc,.rt
        dec c
        cp 2
        jr nc,.rt
        dec c
        or a
        jr nz,.rt               ; 256..511: still Competent
        ld a,l                  ; below: 128 64 32 16 8 by the top set bit
.rb:    rla
        jr c,.rt
        dec c
        jr nz,.rb
.rt:    ld a,c
        ld (RATING),a
        ld hl,BOOMS
        call SOUND
        jr .nx
.ok:    inc l                   ; F8d: a hostile (S_ROLE not 0) also sets
        ld a,(hl)               ; CPEND bit 7: DASH's Yellow Alert
        or a
        ld a,(CBIT)
        jr z,$+4
        or $80
        ld hl,CPEND             ; tactics: in FLIP's wait (CBIDLE, P1)
        or (hl)
        ld (hl),a
.nx:    ld hl,(CSHIP)
        ld a,l
        add a,SHIPSZ
        ld l,a
        ld a,(CBIT)
        add a,a
        cp 1<<NSLOT
        jp nz,.sl
        ld hl,DSHLD             ; ---- recharge: shields 1, energy 1 per
        ld a,(hl)               ; update (user's play test, 12 Nov: shields
        inc a                   ; +1 per frame outran every enemy's fire)
        jr z,$+3
        ld (hl),a
        dec hl
        ld a,(hl)               ; DENRG
        or a
        jr z,DEAD
        ld a,(EQUIP)            ; F15: +2 with the extra energy unit
        and EQ_EEU
        rrca
        rrca
        inc a
        add a,(hl)
        jr nc,$+4
        ld a,$FF
        ld (hl),a
        ASSERT EQ_EEU == 4
        ld hl,LCROSS            ; crosshair
        ld b,4
        call LINES
        ld bc,SIX<<8|SIY        ; "S" on the dashboard below the compass
        ld de,(SIX+7)<<8|(SIY+4) ; while in the safe zone, as Elite; that
        call CLRBOX             ; byte is cleared every update (nothing
        ld a,(PLSAFE)           ; else draws there)
        or a
        jp z,DASH
        ld bc,(SIX+2-TXMX)/4<<8|(SIY-TXMY)/6    ; (F8d: TXAT, x SIX+2)
        call TXAT
        ld a,$38                ; S
        call SCHR
        jp DASH

;---- DEAD: GAME OVER in the view for 3 s, then start again -----------------
DEAD:   call CLRVW
        ld bc,(11*8)<<8|(CENY-4)
        call ADDR
        ld de,GOTXT
        call PSTR
        call FLIP
        ld b,150
        ld hl,SV_FRAMES
.w:     ld a,(hl)
.w2:    cp (hl)
        jr z,.w2
        djnz .w
        jp FLY

;---- CBIDLE (P1): TACT for the ships CBUPD marked in CPEND (F5's FLIPW, after
; the picture is complete: tactics draw nothing; damage to us shows in the
; next update's DASH, and a death is found by the next CBUPD)
CBIDLE: ld hl,SLOTS
        ld a,1
.l:     ld (CBIT),a
        ld (CSHIP),hl
        ld hl,CPEND
        and (hl)
        call nz,TACT
        ld hl,(CSHIP)
        ld a,l
        add a,SHIPSZ
        ld l,a
        ld a,(CBIT)
        add a,a
        cp 1<<NSLOT
        jr nz,.l
        xor a
        ld (CPEND),a
        ret

;---- TACT: collision and tactics for the live ship at (CSHIP) ---------------
TACT:   ld hl,0                 ; CMAX = max |x|, |y|, |z| (low words)
        ld (CMAX),hl
        ld hl,(CSHIP)
        ld b,3
.m:     ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
        inc hl
        push hl
        ex de,hl
        bit 7,h
        call nz,NEGHL
        ex de,hl
        ld hl,(CMAX)
        or a
        sbc hl,de
        jr nc,$+6
        ld (CMAX),de
        pop hl
        djnz .m
        ld hl,(CSHIP)           ; collision: max < max(2r, 64)
        ld a,l
        add a,S_TYPE
        ld l,a
        ld a,(hl)
        call TYPEP
        inc hl
        inc hl
        ld a,(hl)
        ld hl,(CMAX)
        inc h
        dec h
        jr nz,.nc
        cp l
        jr c,.nc
        jr z,.nc
        ld hl,(CSHIP)
        ld a,255
        call HURT
        ld a,CDMG
        jp OUCH
.nc:    ld hl,(CSHIP)           ; its laser cools down
        ld a,l
        add a,S_LCD
        ld l,a
        ld a,(UFR)
        ld b,a
        ld a,(hl)
        sub b
        jr nc,$+3
        xor a
        ld (hl),a
        dec l
        ld a,(hl)               ; trader: nothing more
        or a
        ret z
        ld a,l                  ; speed, flee or attack
        sub S_ROLE-S_TYPE
        ld l,a
        ld a,(hl)
        call TYPEP
        ld a,(hl)
        srl a
        srl a
        ld b,a                  ; energy / 4
        inc hl
        ld c,(hl)               ; speed
        ld hl,(CSHIP)
        ld a,l
        add a,S_SPEED
        ld l,a
        ld (hl),c
        add a,S_ENRG-S_SPEED
        ld l,a
        ld a,(hl)
        cp b
        sbc a,a
        ld b,a
        IF B_BREAK
        inc l                   ; S_ROLE bit 6: breaking away (F8c, as Elite):
        ld a,(CMAX+1)           ; set within CLOSE, kept until B_BREAK away,
        cp CLOSE                ; then it turns to attack again
        jr nc,$+4
        set 6,(hl)
        cp B_BREAK
        jr c,$+4
        res 6,(hl)
        bit 6,(hl)
        jr z,$+4
        ld b,$FF
        ld a,b
        ELSE
        ld a,(CMAX+1)
        cp CLOSE
        sbc a,a
        or b
        ENDIF
        ld (CFLEE),a
        ld hl,(CMAX)            ; scale: largest component to 32..63
        ld b,0
.n:     ld a,h
        cp $20
        jr nc,.nd
        add hl,hl
        inc b
        jr .n
.nd:    ld a,b
        ld (CK),a
        ld hl,(CSHIP)
        ld de,CV
.cv:    push de
        ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
        inc hl
        ex de,hl
        ld a,(CK)
        or a
        jr z,.s0
        ld b,a
.s1:    add hl,hl
        djnz .s1
.s0:    ld a,(CFLEE)            ; to us = -position; fleeing: away
        or a
        ld a,h
        jr nz,$+4
        neg
        ex de,hl
        pop de
        ld (de),a
        inc de
        ld a,e
        cp (CV+3)&255
        jr nz,.cv
        ld hl,(CSHIP)           ; a, b, c = CV . side, roof, nose
        ld a,l
        add a,S_SIDE+1
        ld e,a
        ld d,h
        ld hl,TDOT
.ax:    push hl
        ld hl,0
        ld (TACC),hl
        ld hl,CV
.co:    ld a,(de)
        inc de
        inc de
        ld c,a
        ld b,(hl)
        inc hl
        push hl
        push de
        QMI                     ; P1: exact, |CV| <= 63, |axis hi| <= 65
        ld de,(TACC)
        add hl,de
        ld (TACC),hl
        pop de
        pop hl
        ld a,l
        cp (CV+3)&255
        jr nz,.co
        pop hl
        ld bc,(TACC)
        ld (hl),c
        inc hl
        ld (hl),b
        inc hl
        ld a,l
        cp (TDOT+6)&255
        jr nz,.ax
        ld hl,(TDOT+4)          ; thr = c/8, or -1 when c <= 0
        ld de,-1
        bit 7,h
        jr nz,.t1
        ld a,h
        or l
        jr z,.t1
        ld b,3
.t0:    sra h
        rr l
        djnz .t0
        ex de,hl
.t1:    ld (CTHR),de
        ld hl,(TDOT)
        ld c,S_NOSE-S_SIDE
        call STEER
        ld hl,(TDOT+2)
        ld c,S_NOSE-S_ROOF
        call STEER
        ld a,(CFLEE)            ; ---- fire?
        ld hl,PLSAFE
        or (hl)
        ret nz
        ld a,(CMAX+1)
        cp FIRER
        ret nc
        ld de,(CTHR)
        bit 7,d
        ret nz
        ld h,d                  ; |a|, |b| <= thr
        ld l,e
        add hl,hl
        inc hl
        ld b,h
        ld c,l
        ld hl,(TDOT)
        add hl,de
        or a
        sbc hl,bc
        ret nc
        ld hl,(TDOT+2)
        add hl,de
        or a
        sbc hl,bc
        ret nc
        ld hl,(CSHIP)
        ld a,l
        add a,S_LCD
        ld l,a
        ld a,(hl)
        or a
        ret nz
        ld (hl),ECD
        ld a,(CBIT)             ; its beam in the next CBUPD (P2a)
        ld (EFIRE),a
        ld a,EDMG
                                ; fall through
;---- OUCH: we take A damage: shields first, then energy ---------------------
OUCH:   ld hl,CRED              ; F8d: Red Alert for RHOLD frames
        ld (hl),RHOLD
        ld hl,DSHLD
        ld b,a
        ld a,(hl)
        sub b
        jr nc,.s
        neg
        ld b,a
        xor a
        ld (hl),a
        dec hl                  ; DENRG
        ld a,(hl)
        sub b
        jr nc,.s
        xor a
.s:     ld (hl),a
        ld hl,HITS
                                ; fall through
;---- SOUND: AY register, value pairs at HL ($FF ends), if there is an AY ---
SOUND:  ld a,(AYON)
        or a
        ret z
.l:     ld a,(hl)
        inc a
        ret z
        dec a
        out ($CF),a
        inc hl
        ld a,(hl)
        out ($0F),a
        inc hl
        jr .l

;---- STEER: HL = a, C = nose - axis: turn the nose toward +-axis by
; B_ETURN*UFR/256 rad (TURN's A = 2*UFR, UFR or UFR/2 rounded) if a > CTHR
; / a < -CTHR
STEER:  ld de,(CTHR)
        ld a,(UFR)
        IF B_ETURN == 4
        add a,a
        ENDIF
        IF B_ETURN == 1
        srl a
        adc a,0                 ; UFR/2, rounded
        ENDIF
        ld b,a
        or a
        sbc hl,de
        jr z,.lt
        jp p,TURN-1             ; ld a,b
.lt:    add hl,de
        or a
        adc hl,de
        ret p
        xor a
        sub b
        jr TURN
        ld a,b                  ; (TURN-1)
;---- TURN: rotate the nose of (CSHIP) toward its axis at nose-C by A/128 rad
; (A signed); marks the slot for TIDY
TURN:   ld b,a
        add a,a
        neg
        ld h,a
        ld l,b
        ld (UPNT),hl            ; -t = A, s = -2A
        ld hl,(CSHIP)
        ld a,l
        add a,S_NOSE
        ld l,a
        ld b,3
.t:     push bc
        push hl
        ld a,l
        sub c
        ld e,a
        ld d,h
        call ROT2Q
        pop hl
        inc l
        inc l
        pop bc
        djnz .t
        ld hl,UDIRTY
        ld a,(CBIT)
        or (hl)
        ld (hl),a
        ret

;---- LIVE: Carry = block HL is not a target (empty, station, exploding) -----
LIVE:   push hl
        ld a,l
        add a,S_TYPE
        ld l,a
        ld a,(hl)
        inc l
        cp T_CORIOLIS
        jr z,.n
        inc a
        jr z,.n
        ld a,(hl)
        dec a
        rla
        ccf
        db $3E                  ; ld a,n: skips the scf
.n:     scf
        pop hl
        ret

;---- HURT: ship HL loses A energy and turns hostile -------------------------
HURT:   ld b,a
        ld a,l
        add a,S_ENRG
        ld l,a
        ld a,(hl)
        sub b
        jr nc,$+3
        xor a
        ld (hl),a
        inc l
        set 7,(hl)              ; S_ROLE: hostile, spawn kind kept (P2a)
        ret

;---- TYPEP: HL = CTYP entry for type A (keeps DE) ---------------------------
TYPEP:  ld l,a
        add a,a
        add a,l
        add a,CTYP&255
        ld l,a
        adc a,CTYP>>8
        sub l
        ld h,a
        ret

;---- LASOFF / LINES: B lines (x0,y0,x1,y1 bytes) from HL --------------------
LASOFF: ld a,(DRAWBUF)
        ld l,a
        ld h,CLAS>>8
        bit 1,(hl)              ; P2a: an enemy beam, always erased
        jr z,.l
        res 1,(hl)
        push hl
        call LASDMG
        pop hl
        push hl
        inc l
        ld b,1
        call LINES
        pop hl
.l:     ld a,(hl)
        or a
        ret z
        ld a,(FIREL)            ; P1: CBUPD fires again this update (M latched,
        or a                    ; cooldown <= UFR)?  Then leave the lines:
        jr z,.e                 ; its ink redraw restores whatever the box
        ld a,(CLCD)             ; clears and dust cut, so the picture is the
        ld b,a                  ; same, without the erase or the repaint of
        ld a,(UFR)              ; a held planet under them
        cp b
        ret nc
.e:     ld (hl),0
        call LASDMG
        ld hl,LLAS
        ld b,2
LINES:  push bc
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
        djnz LINES
        ret

;---- LASDMG: before un-drawing lines -----------------------------------------
LASDMG: ld bc,0                 ; F7b: a held planet/sun under the lines
        ld de,$FF00+VIEWH-1     ; must be redrawn: damage the whole view
        call PLDMG              ; (architect, merge of F7b + F8)
        ld a,GM_PAPER           ; whatever mode STEPF's dust left
        jp GMODE

;---- EXPDRAW ----------------------------------------------------------------
EXPDRAW:
        ld a,$FF                ; F4c cache: invalid
        inc bc
        inc bc
        inc bc
        inc bc
        ld (bc),a
        ld (EBOX),de
        inc l
        ld a,(hl)               ; R = 2 S_EXPL + 8
        add a,a
        add a,8
        ld (XR),a
        ld a,l
        add a,S_SEED-S_EXPL
        ld l,a
        ld a,(hl)
        ld (ESEED),a
        ld a,l
        sub S_SEED
        ld l,a
        ld (XBLK),hl
        ld a,S_Z
        add a,l
        ld l,a
        ld e,(hl)
        inc hl
        ld d,(hl)               ; z >= 64
        ld a,d
        or a
        jp m,.none
        jr nz,$+7
        ld a,e
        cp 64
        jr c,.none
        ld h,d                  ; n = shifts putting z's top bit at 15,
        ld l,e                  ; C = (z << n) >> 8 (128..255)
        ld b,0
.n:     bit 7,h
        jr nz,.nd
        add hl,hl
        inc b
        jr .n
.nd:    ld c,h
        ld a,b
        ld (CK),a
        srl d                   ; DE = z/2: |x|, |y| <= z/2
        rr e
        ld hl,(XBLK)
        ld a,(hl)
        inc hl
        ld h,(hl)
        ld l,a
        call ABSLE
        jr c,.none
        call EQ                 ; x: 256 x / z in -128..127
        ld a,l
        rla
        sbc a,a
        cp h
        jr nz,.none
        ld a,l
        xor CENX
        ld (ESX),a
        ld hl,(XBLK)
        inc hl
        inc hl
        inc hl
        ld a,(hl)
        inc hl
        ld h,(hl)
        ld l,a
        call ABSLE
        jr c,.none
        call EQ                 ; y: CENY - 256 y / z in the view
        ld a,l
        rla
        sbc a,a
        cp h
        jr nz,.none
        ld a,CENY
        sub l
        cp VIEWH
        jr nc,.none
        ld (ESY),a
        jr .r
.none:  ld hl,(EBOX)            ; nothing drawn
        inc hl
        inc hl
        ld (hl),$FF
        ret
.r:     ld hl,(XR)              ; R, at most z/2
        ld h,0
        call ABSLE
        jr nc,$+3
        ex de,hl
        call EQ
        ld a,h
        or a
        jr nz,.bg
        ld a,l
        cp 128
        jr c,$+4
.bg:    ld a,127
        ld (ERAD),a
        ld b,a                  ; box: centre +- rad, clipped
        ld hl,(EBOX)
        ld a,(ESX)
        sub b
        jr nc,$+3
        xor a
        ld (hl),a
        inc hl
        ld a,(ESX)
        add a,b
        jr nc,$+4
        ld a,255
        ld (hl),a
        inc hl
        ld a,(ESY)
        sub b
        jr nc,$+3
        xor a
        ld (hl),a
        inc hl
        ld a,(ESY)
        add a,b
        jr c,.y1
        cp VIEWH
        jr c,$+4
.y1:    ld a,VIEWH-1
        ld (hl),a
        ld b,NEDOT              ; the dots
.d:     push bc
        ld a,(ESX)
        call EDIM
        ld d,a
        sbc a,a
        ld e,a
        push de
        ld a,(ESY)
        call EDIM
        pop de
        jr c,.sk
        cp VIEWH
        jr nc,.sk
        inc e
        jr z,.sk
        ld c,a
        ld b,d
        call PLOT
.sk:    pop bc
        djnz .d
        ret

; EQ: HL = (HL << CK) / C, signed
EQ:     ld a,(CK)
        ld b,a
.s:     add hl,hl
        djnz .s
        jp DIVS

; ABSLE: Carry if |HL| > DE (DE >= 0).  Keeps HL, DE
ABSLE:  push hl
        bit 7,h
        call nz,NEGHL
        push de
        ex de,hl
        or a
        sbc hl,de
        pop de
        pop hl
        ret

; EDIM: A = A + d*rad/128 for the next LCG byte d; Carry = outside 0..255
EDIM:   push af
        ld a,(ESEED)            ; d = 5 d + 1
        ld b,a
        add a,a
        add a,a
        add a,b
        inc a
        ld (ESEED),a
        ld b,a
        ld a,(ERAD)
        ld c,a
        call MULS
        add hl,hl
        pop af
        add a,h
        ld c,a
        sbc a,a
        xor h
        rla
        ld a,c
        ret

;---- data -------------------------------------------------------------------
SPTYP   db T_COBRA,T_COBRA,T_SIDEW,T_VIPER     ; trader, then pirates
CTYP    db B_EC,B_SPC,114, 0,0,0, B_ES,B_SPS,64, B_EV,B_SPV,64 ; energy, attack speed,
                                        ; collision range max(2r, 64)
BOUNTY  db 0,175,50,100            ; P2a, 0.1 Cr by spawn kind: trader, Cobra
                                        ; pirate (Elite 17.5), Sidewinder (5.0),
                                        ; Viper (10.0: Elite's are police, 0)
        ASSERT (BOUNTY & $FF) <= 252
LLAS    db 0,VIEWH-1,CENX-1,CENY, 255,VIEWH-1,CENX,CENY
LCROSS  db CENX-10,CENY,CENX-4,CENY, CENX+4,CENY,CENX+10,CENY
        db CENX,CENY-8,CENX,CENY-3, CENX,CENY+3,CENX,CENY+8
ZAPS    db 0,$38, 1,0, 7,$3E, 11,0, 12,6, 8,$10, 13,0, $FF
BOOMS   db 6,$1F, 7,$37, 11,0, 12,$20, 8,$10, 13,0, $FF
HITS    db 6,$0F, 7,$37, 11,0, 12,8, 8,$10, 13,0, $FF
AYQ     db 7,$3F, 8,0, 9,0, 10,0, $FF
GOTXT   db $2C,$26,$32,$2A,0,$34,$3B,$2A,$37,$FF  ; GAME OVER

COMBAT_END:
