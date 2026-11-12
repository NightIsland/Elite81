;=============================================================================
; dock.asm - F12: docking, launch, the docked menu (M4)
;
; Docking (DKUPD, FLY's loop in place of CBUPD): while the station is in a
; slot (PLSAFE) and nearer than DKR (= 2r: DRAWSHIP stops drawing it there)
; in every axis, we dock if all of these hold (Elite's ISDK, made stricter
; after the user's play test, 12 Nov; constants in DOCKING below):
;   it is ahead (z > 0) and we are slower than DKFAST
;   the slot is horizontal: |roof x| >= DKHOR/64 (~20 deg)
;   its nose (slot) points at us within ~27 deg: nose z <= -58/64
;   we are on the slot's axis: |P.side| < DKSIDE, |P.roof| < DKROOF units
;   (P = the station's position; in the station's frame, so where we are
;   relative to the slot, not where it is on screen)
; All pass: dock (DOCK: tunnel, then the docked menu).  Else, as Elite: at
; speed >= DKSLOW we crash (energy 0: CBUPD shows GAME OVER); slower, we
; take DKDMG and bounce (speed 0, station 256 further ahead).
;
; Docked (DOCKED): one buffer, drawn while shown; all text 4x5 (F9c) through
; TXAT/TPRINT/TNL.  View: data on the target system (F11's HTX; set to the
; current system on docking).  Text rows 19..22 (the dashboard's lines):
; fuel, cash, a blank row, the key help of the screen on show (the chart's
; while it is up; the market draws its own).  Keys 1..5 (one port row, like
; Elite's function keys):
;   1 MARKET  F10's screen (SETCUR first; it covers all lines: redrawn after)
;   2 CHART   F11's chart session (HUPD.chart): O / P choose a target, which
;             then gets the data screen; SPACE, Q, A leave (no jump docked:
;             HUPD.q's limit is patched to 8, HUPD.rep to RET while docked)
;   3 DATA    data on the target again
;   4 FUEL    refuel 0.1 LY at a time, DKFP (0.2 Cr, as Elite) each, up to
;             FUELMX or the cash
;   5 LAUNCH  tunnel, then FLY with DKLAU set
;   6 SAVE, 7 LOAD the commander: F13 (save.asm: CMKEY in the key wait)
; FLY's start (DKINIT, in place of HINIT): a launch keeps the commander
; (CBINIT: bodies as at the start, then the station DKBEH behind us and the
; planet as far ahead of it as at the start; KEYFR's turns summed while
; docked dropped, the fire latch cleared); an arrival is F11's; a new game
; (power on, or after GAME OVER) is F11's new commander, then docked at Lave.
;
; Entry points (none touch IX, IY or AF'; all clobber everything)
;   DKINIT   FLY's start: launch, arrival or new game (-> DOCKED)
;   DKUPD    FLY's loop after STEPF: docking checks, then CBUPD (or DOCK)
;   DOCK     docking sequence (tunnel over the shown picture), then DOCKED
;   DOCKED   the docked menu; leaves only by launching (jp FLY)
;=============================================================================

DKR     equ 176                 ; 2r of the Coriolis (88): not drawn nearer
DKSLOW  equ 5                   ; failed docking at this speed or more: crash
DKDMG   equ 16                  ; slower: this damage and a bounce
; ---- DOCKING: tune here (user, 12 Nov: Elite's checks were too forgiving)
DKFAST  equ 16                  ; dock only below this speed (40%; top 40)
DKHOR   equ 60                  ; |roof x| >= DKHOR/64: slot within ~20 deg
                                ; of horizontal (Elite: 80/96, ~34 deg)
DKSIDE  equ 10                  ; on the slot's axis: |P.side| < DKSIDE and
DKROOF  equ 20                  ; |P.roof| < DKROOF units (the slot is
                                ; +-4 x +-12: Coriolis 10 x 30 x 0.3875)
DKBEH   equ 400                 ; launch: the station this far behind us
DKFP    equ 2                   ; fuel: 0.2 Cr per 0.1 LY (Elite)
DCASH   equ 17                  ; cash ends before this column
DROW    equ 19                  ; fuel row (4x5 text rows, F9c): the
        ASSERT TXMY+6*DROW >= VIEWH && TXMY+6*(DROW+3)+5 <= NLINES ; dashboard's lines
        ASSERT DKR < 256 && (SLOTS & $FF) == 0 && SLOTS+NSLOT*SHIPSZ <= SLOTS+256

DOCK_START:

;---- DKINIT -----------------------------------------------------------------
DKINIT: ld hl,DKLAU
        ld a,(hl)
        ld (hl),0
        or a
        jr nz,.lau
        ld a,(HJUMP)
        or a
        jp nz,HINIT             ; arrival
        jp CMNEW                ; new game: commander, Lave, a saved
                                ; commander if there is one (F13), docked
.lau:   call CBINIT             ; launch: bodies as PLINIT puts them, then
        ld hl,-DKBEH            ; the station behind us, the planet ahead
        ld (STBLK+S_Z),hl
        ld a,$FF                ; (DKBEH > 0: negative)
        ld (STBLK+S_Z+2),a
        ld hl,23845-2000-DKBEH  ; (PLINIT's planet and station z)
        ld (PPOS+S_Z),hl
        ld hl,(KR+KACC)         ; turns summed while docked: dropped
        ld (KR+KACC+2),hl
        ld hl,(KP+KACC)
        ld (KP+KACC+2),hl
        xor a
        ld (FIREL),a
        ret

;---- DOCK, DOCKED -----------------------------------------------------------
DOCK:   ld a,(DRAWBUF)          ; the new picture, then the tunnel over it
        ld (SHOWBUF+1),a
        call DTUN
DOCKED: call DISPON             ; (a new game: the display is not on yet)
        ld a,8                  ; F11's chart while docked: SPACE leaves it,
        ld (HUPD.q+1),a         ; and it returns without repairing a flight
        ld a,$C9                ; picture (RET)
        ld (HUPD.rep),a
        ld a,(DRAWBUF)          ; one buffer, drawn while shown
        ld (SHOWBUF+1),a
        ld hl,(CURX)            ; target: here
        ld (HTX),hl
.all:   ld a,TK_DKHLP           ; the menu's key help
        call .bot
.dat:   call GFIRST             ; data on the target: walk the galaxy to it
.w:     call GNEXT
        ld hl,(SYSX)
        ld de,(HTX)
        or a
        sbc hl,de
        jr nz,.w
        ld a,TK_DATA
        call SCRN
.key:   call CMREL              ; keys 1..7: released, then a press (F13:
        jr nz,.key              ; CMKEY handles 6 save, 7 load)
.wait:  call CMKEY
        jr z,.wait
        rra
        jr nc,.k2
        ld a,(CURSYS)           ; 1: market
        call SETCUR
        call MARKET
        jr .all
.k2:    rra
        jr nc,.k3
        ld a,TK_DKCHH           ; 2: chart (its own key help), then data on
        call .bot               ; the target
        call HUPD.chart
        jr .all
.k3:    rra
        jr c,.dat               ; 3: data
        rra
        jr nc,.lau
        ld hl,FUEL              ; 4: fuel, 0.1 LY at a time
.f:     ld a,(hl)
        cp FUELMX
        jr nc,.fd
        ld bc,DKFP
        call CRSUB
        jp p,.f1
        call CRSUB              ; can't pay: given back
        jr .fd
.f1:    inc (hl)
        jr .f
.fd:    ld a,TK_DKHLP
        call .bot
        jr .key
.lau:   ld a,4                  ; 5: launch.  F11's chart back to flight
        ld (HUPD.q+1),a
        ld a,$0E                ; (LD C,n)
        ld (HUPD.rep),a
        ld a,1
        ld (DKLAU),a
        call DTUN
        jp FLY

; .bot: lines VIEWH.. cleared; fuel, cash, key help token A (rows DROW..)
.bot:   ld (.hl+1),a            ; SMC
        ld c,VIEWH
        ld a,NLINES-VIEWH
        call CLRLINES
        ld bc,DROW
        call TXAT
        ld a,TK_DOCK            ; "FUEL: "
        call TPRINT
        ld hl,(FUEL)
        call TNUMD
        ld a,TK_DOCK2           ; " LIGHT YEARS", then "CASH:" on the next
        call TPRINT
        ld e,1
        ld a,DCASH
        call MNUMC
        ld a,TK_DOCK3           ; " CR", a blank row
        call TPRINT
.hl:    ld a,0                  ; SMC: the key help
        jp TPRINT

DTUN:   ld a,GM_EOR             ; F11's tunnel in EOR
        call GMODE
        jp HTUN

;---- DKUPD ------------------------------------------------------------------
DKUPD:  ld a,(PLSAFE)
        or a
        jp z,CBUPD
        ld hl,(STPTR)           ; in a slot: 16-bit words exact
        call DCO
        jp c,CBUPD
        call DCO
        jp c,CBUPD
        call DCO
        jp c,CBUPD              ; near: dock or crash.  HL = block + S_SIDE
        bit 7,d
        jr nz,.bad              ; behind us
        ld a,(USPEED)
        cp DKFAST
        jr nc,.bad              ; too fast to dock
        ld a,l
        add a,S_ROOF+1-S_SIDE
        ld l,a
        ld a,(hl)               ; roof x (high byte)
        or a
        jp p,$+5
        neg
        cp DKHOR
        jr c,.bad               ; slot not horizontal
        ld a,l
        add a,S_NOSE+5-S_ROOF-1
        ld l,a
        ld a,(hl)               ; nose z (high byte)
        add a,57
        jp p,.bad               ; > -58: the slot doesn't face us
        ld hl,(STPTR)           ; on the slot's axis: P/2 into DQ, then
        ld de,DQ                ; |P.side|, |P.roof| (station frame)
        ld b,3
.q:     ld c,(hl)
        inc hl
        ld a,(hl)
        inc hl
        inc hl
        sra a
        rr c
        ld a,c
        ld (de),a
        inc de
        djnz .q
        ld de,DKSIDE*32         ; (HL = block + S_SIDE)
        call DDOT
        jr nc,.bad
        ld hl,(STPTR)
        ld a,l
        add a,S_ROOF
        ld l,a
        ld de,DKROOF*32
        call DDOT
        jp c,DOCK
.bad:   ld a,(USPEED)
        cp DKSLOW
        jr c,.bump
        xor a                   ; crashed
        ld (DENRG),a
        jp CBUPD
.bump:  xor a
        ld (USPEED),a
        ld hl,(STPTR)
        ld a,l
        add a,S_Z+1
        ld l,a
        inc (hl)                ; station 256 further ahead
        ld a,DKDMG
        call OUCH
        jp CBUPD

; DCO: NC if |16-bit word at HL| < DKR, else Carry; D bit 7 = its sign;
; HL += 3.  Clobbers A, E
DCO:    ld e,(hl)
        inc hl
        ld a,(hl)
        ld d,a
        inc hl
        inc hl
        or a
        jp p,.p
        xor a
        sub e
        ld e,a
        sbc a,a
        sub d
.p:     or a
        scf
        ret nz
        ld a,e
        cp DKR
        ccf
        ret

; DDOT: HL -> an axis (3 words, 2.14) of the station block, DE = limit x 32.
; Carry if |sum of DQ[i] * axis high byte[i]| (= 32 |P.axis|) < DE.
; Clobbers all and HL'.
DDOT:   push de
        ld de,DQ
        exx
        ld hl,0                 ; HL' = sum
        exx
        ld a,3
.l:     push af
        inc hl
        ld b,(hl)               ; axis high byte
        inc hl
        ld a,(de)
        inc de
        push hl
        push de
        ld c,a
        call MULS               ; |B| <= 65, |C| <= 88
        push hl
        exx
        pop de
        add hl,de
        exx
        pop de
        pop hl
        pop af
        dec a
        jr nz,.l
        exx
        push hl
        exx
        pop hl
        bit 7,h
        call nz,NEGHL
        pop de
        or a
        sbc hl,de
        ret

DKLAU   db 0                    ; 1 = FLY is starting after a launch
DQ      ds 3                    ; P/2 (DKUPD)

DOCK_END:
