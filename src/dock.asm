;=============================================================================
; dock.asm - F12: docking, launch, the docked menu (M4)
;
; Docking (DKUPD, FLY's loop in place of CBUPD): while the station is in a
; slot (PLSAFE) and nearer than DKR (= 2r: DRAWSHIP stops drawing it there)
; in every axis, Elite's checks (ISDK) decide:
;   its nose (slot) points at us within ~27 deg: nose z <= -58/64
;   it is ahead within the cone |x|, |y| < z/2 (26.6 deg, as disc Elite)
;   the slot is horizontal within ~34 deg: |roof x| >= 53/64
; All pass: dock (DOCK: tunnel, then the docked menu).  Else, as Elite: at
; speed >= DKSLOW we crash (energy 0: CBUPD shows GAME OVER); slower, we
; take DKDMG and bounce (speed 0, station 256 further ahead).
;
; Docked (DOCKED): one buffer, drawn while shown.  View: data on the target
; system (F11's HTX; set to the current system on docking).  Rows 14..17
; (the dashboard's lines): the menu, fuel, cash.  Keys 1..5 (one port row,
; like Elite's function keys):
;   1 MARKET  F10's screen (SETCUR first; it covers all lines: redrawn after)
;   2 CHART   F11's chart session (HUPD.chart): O / P choose a target, which
;             then gets the data screen; SPACE, Q, A leave (no jump docked:
;             HUPD.q's limit is patched to 8, HUPD.rep to RET while docked)
;   3 DATA    data on the target again
;   4 FUEL    refuel 0.1 LY at a time, DKFP (0.2 Cr, as Elite) each, up to
;             FUELMX or the cash
;   5 LAUNCH  tunnel, then FLY with DKLAU set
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
DKBEH   equ 400                 ; launch: the station this far behind us
DKFP    equ 2                   ; fuel: 0.2 Cr per 0.1 LY (Elite)
DCASH   equ 17                  ; cash ends before this column (row 17)
DROW    equ VIEWH/8             ; menu row (14): the dashboard's lines
        ASSERT DROW*8 == VIEWH && DROW+4 <= NLINES/8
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
        call HINIT              ; new game: commander, Lave, then docked
        jr DOCKED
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
.all:   call .bot
.dat:   call GFIRST             ; data on the target: walk the galaxy to it
.w:     call GNEXT
        ld hl,(SYSX)
        ld de,(HTX)
        or a
        sbc hl,de
        jr nz,.w
        ld a,TK_DATA
        call SCRN
.key:   ld a,$F7                ; keys 1..5 (one row): released, then a press
        in a,($FE)
        cpl
        and 31
        jr nz,.key
.wait:  ld a,$F7
        in a,($FE)
        cpl
        and 31
        jr z,.wait
        rra
        jr nc,.k2
        ld a,(CURSYS)           ; 1: market
        call SETCUR
        call MARKET
        jr .all
.k2:    rra
        jr nc,.k3
        call HUPD.chart         ; 2: chart, then data on the target
        jr .dat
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
.fd:    call .bot
        jr .key
.lau:   ld a,4                  ; 5: launch.  F11's chart back to flight
        ld (HUPD.q+1),a
        ld a,$0E                ; (LD C,n)
        ld (HUPD.rep),a
        ld a,1
        ld (DKLAU),a
        call DTUN
        jp FLY

; .bot: rows DROW.. cleared; menu, fuel, cash
.bot:   ld c,VIEWH
        ld a,NLINES-VIEWH
        call CLRLINES
        ld bc,DROW
        call TXAT
        ld a,TK_DOCK            ; menu, then "FUEL: " two rows down
        call TPRINT
        ld hl,(FUEL)
        call TNUMD
        ld a,TK_DOCK2           ; " LIGHT YEARS", then "CASH:" on the next
        call TPRINT
        ld e,1
        ld a,DCASH
        call MNUMC
        ld a,TK_CR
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
        ld b,a                  ; |x|
        call DCO
        jp c,CBUPD
        ld c,a                  ; |y|
        call DCO
        jp c,CBUPD              ; near: dock or crash.  HL = block + S_SIDE
        bit 7,d
        jr nz,.bad              ; behind us
        srl a
        ld e,a                  ; z/2
        ld a,b
        cp e
        jr nc,.bad              ; |x| >= z/2
        ld a,c
        cp e
        jr nc,.bad
        ld a,l
        add a,S_ROOF+1-S_SIDE
        ld l,a
        ld a,(hl)               ; roof x (high byte)
        or a
        jp p,$+5
        neg
        cp 53
        jr c,.bad               ; slot not horizontal
        ld a,l
        add a,S_NOSE+5-S_ROOF-1
        ld l,a
        ld a,(hl)               ; nose z (high byte)
        add a,57
        jp m,DOCK               ; <= -58: the slot faces us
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

; DCO: A = |16-bit word at HL| if < DKR (NC), else Carry; D bit 7 = its
; sign; HL += 3.  Clobbers E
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

DKLAU   db 0                    ; 1 = FLY is starting after a launch

DOCK_END:
