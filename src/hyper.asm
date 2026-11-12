;=============================================================================
; hyper.asm - F11: hyperspace and fuel
;
; In flight, C opens the short-range chart (F9's CHART), drawn in the back
; buffer, which is shown; flight is paused meanwhile.  A target is chosen
; among the stars on it (CLIST order): O / P previous / next, marked by EOR
; bars above and below the star, with "NAME d.d/f.f" (distance / fuel, LY)
; on text row 0.  SPACE jumps if 0 < distance <= fuel (Elite: a neighbour
; with the same x and dy 1 is at distance 0); Q or A goes back to flight.
; Jump: fuel -= distance, the target becomes current (SETCUR), a tunnel of
; EOR-filled rectangles r = 2..54 over the chart (concentric rings), then
; FLY starts the system afresh with HJUMP set.  Arrival (HINIT): new market
; (MFLUCT from R, MKMKT), energy and shields as they were at the jump (P2a:
; Elite, no refill), bodies placed by PLINIT, then planet and station
; moved 32,768 further out (station z 34,768: outside the safe zone; planet
; r ~37 px; the sun stays where PLINIT puts it).
; Fuel: 0.1 LY as Elite (FUELMX 7.0 LY at a new game); refuelling is F12's.
;
; KEYFR goes on reading the flight keys while the chart is up, so on leaving
; it our speed is restored and the turns summed meanwhile are dropped (the
; rates are left: they follow the keys held now).  Back in flight, the other
; buffer (the flight picture) is shown at once, and the chart's buffer has
; its view cleared, its dust redrawn (EOR at its old positions: STEPF's EOR
; erase then takes it off) and its planet and sun records marked not drawn
; (PLDRAW draws them afresh); ship boxes, laser and crosshair need nothing.
; STEPF then draws that buffer again (each buffer's records describe what
; is in it, so two in a row are fine).  SYS is left at the target's x, y (F12:
; SETCUR before MARKET, as F10 says).
;
; P2c, screens in flight: 1 status (token STAT: system, fuel, cash, legal
; status, rating, kills, tonnes of cargo), 2 data on the target (F9's
; screen for HTX), 3 prices (F10's market rows, a row higher so that all 17
; fit the view; nothing to trade with).  They share the chart's way in and
; out: drawn in the view of the back buffer, which is shown (the dashboard
; under it stays), flight paused; inside, 1 / 2 / 3 change screen and any
; other digit (4) goes back to flight: speed restored, turns dropped, that
; buffer repaired (.rep).  Keys through F13's CMREL, which reads both digit
; rows at once, so 0 / 9 / 8 do as 1 / 2 / 3.  The status values are control
; codes of the token printer (CFUEL.. below; CTAB moved here from
; galaxy.asm with them); F12's docked rows use the same token for fuel and
; cash.
;
; Entry points (none touch IX, IY or AF'; all clobber everything)
;   HINIT    FLY's start (in place of CBINIT): new game (GINIT, MINIT, full
;            fuel) or, after a jump, arrival; then CBINIT
;   HUPD     FLY's loop (in place of FLIPW): FLIPW, then the chart if C is
;            down (returns to the loop, or jumps and restarts FLY), or a
;            screen if 1 / 2 / 3 is (P2c)
;   HWALK    SYS = the target system (HTX), A = its number
;=============================================================================

FUEL    equ HYPWS               ; fuel, 0.1 LY (a word: high byte 0)
HCP     equ HYPWS+2             ; chart cursor: its CLIST entry
HTX     equ HYPWS+4             ; target x, y (galaxy)
HDST    equ HYPWS+6             ; distance to it, 0.1 LY
HYPWSZ  equ 8
FUELMX  equ 70                  ; 7.0 LY
HCOL    equ 20                  ; chart row 0: target, distance / fuel from
                                ; this 4x5 column (the title ends at 16)
        ASSERT (DUST & $FF) == 0 && (CLIST & $FF) == 0
        ASSERT ((23845|2000) & $8000) == 0 ; PLINIT's planet, station z: bit 15
                                          ; clear, so SET 7 adds 32,768

HYPER_START:

;---- HINIT ------------------------------------------------------------------
HINIT:  ld hl,HJUMP
        ld a,(hl)
        ld (hl),0
        or a
        jr nz,.arr
        call GINIT              ; new game: galaxy 1 at Lave, new commander
        call MINIT
        ld hl,FUELMX
        ld (FUEL),hl
        ld hl,(CURX)            ; target: here (HDST 0: MINIT)
        ld (HTX),hl
        jp CBINIT
.arr:   ld a,r                  ; arrival (SYS = current: SETCUR at the jump)
        ld (MFLUCT),a
        call MKMKT
        call CBINIT
        ld hl,(HKEEP)           ; P2a: no free refill (DINIT's 255 undone)
        ld (DENRG),hl
        ld hl,PPOS+S_Z+1        ; planet and station 32,768 further out
        set 7,(hl)              ; (ASSERT above)
        ld hl,STBLK+S_Z+1
        set 7,(hl)
        ret

;---- HUPD -------------------------------------------------------------------
HUPD:   call FLIPW
        call CKEY               ; P2e: a command key (flight: 0, 4..9, H)?
        ret nc
        ld a,c
        or a
        ret z                   ; 0: in the front view already
        cp CKH
        jr nz,.go
        call HRNG
        ret c                   ; H out of range: nothing
.go:    ld a,(USPEED)           ; pause (HOUT restores the speed)
        push af
        ld a,(DRAWBUF)          ; screens are drawn in the back buffer,
        ld (SHOWBUF+1),a        ; shown (the other keeps the flight picture)
                                ; (falls into SDISP)

;---- the screens (P2e): one dispatcher, docked and in flight ----------------
; SDISP: the screen for the command key CKEY found last (its index, SMC);
; SCRK: for index C.  Each screen ends here again (any command key leaves
; it) or in FLY (launch, jump) or HOUT (back to flight).
SDISP:  ld c,0                  ; SMC: CKEY's index
SCRK:   ld a,$10                ; MKEY: that key counts as held (no repeat)
        ld (MKOLD),a
        ld b,0
        ld hl,STAB
        add hl,bc
        ld c,(hl)
        ld hl,SBASE
        add hl,bc
        jp (hl)
STAB:   db S0-SBASE,SMKT-SBASE,SSTAT-SBASE,SMKT-SBASE,SDATA-SBASE  ; 0 9 8 7 6
        db SMKT-SBASE,SMKT-SBASE,SFUEL-SBASE,SCHT-SBASE,SCHT-SBASE ; 1 2 3 4 5
        db 0,SSAVE-SBASE,0,0,SJUMP-SBASE                            ; S, H

SBASE:
S0:     ld a,(CKTAB+3)          ; 0: launch (docked) / front view (flight)
        rra
        jp nc,HOUT
        ld (DKLAU),a            ; (A <> 0)
        call DTUN
        jp FLY
SSAVE:  jp CMSAVE               ; S (docked)
SFUEL:  ld hl,FUEL              ; 3 (docked): refuel 0.1 LY at a time, DKFP
.f:     ld a,(hl)               ; each (F12), then the status
        cp FUELMX
        jr nc,SSTAT
        ld bc,DKFP
        call CRSUB
        jp p,.f1
        call CRSUB              ; can't pay: given back
        jr SSTAT
.f1:    inc (hl)
        jr .f
SSTAT:  call HCUR               ; 8: status of here
        ld a,TK_STAT
        jr SDATA.w
SDATA:  call HWALK              ; 6: data on the target
        ld a,TK_DATA
.w:     call SCRN               ; status, data: no letters; wait for a
        ld a,CC_END             ; command key
        call SHELP
.k:     call MKEY
        bit 4,a
        jr z,.k
        jr SDISP
SMKT:   call HCUR               ; 1 2 7 9: F10's market (trading only
        call MARKET             ; docked: MITEMC)
        jr SDISP
SJUMP:  call HRNG               ; H (flight): jump, if 0 < distance <= fuel
        jr c,HOUT               ; (out of range: back to flight)
        ld (FUEL),a
        ld hl,(DENRG)           ; P2a: energy and shields kept for arrival
        ld (HKEEP),hl
        xor a                   ; the target is here now
        ld (HDST),a
        call HWALK              ; its number
        call SETCUR
        call DTUN               ; tunnel over the screen on show
        ld (HJUMP),a            ; (A <> 0)
        jp FLY
SCHT:   call CHART              ; 4 5: the short-range chart; O / P choose
        ld a,TK_CHH             ; the target
        call SHELP
        ld hl,CLIST
.cur:   ld (HCP),hl
.k:     call HMARK              ; marker and text on, key, off again
        call MKEY
        push af
        call HMARK
        pop af
        ld hl,(HCP)
        rra                     ; P: next star
        jr nc,.o
        ld de,7
        add hl,de
        ld a,(CLP)
        cp l
        jr nz,.cur
        ld l,CLIST&255
        jr .cur
.o:     rra                     ; O: previous star
        jr nc,.q
        ld a,l
        or a                    ; (CLIST & $FF = 0)
        jr nz,.o1
        ld a,(CLP)
.o1:    sub 7
        ld l,a
        jr .cur
.q:     cp 4                    ; A, Q: nothing; a command key: its screen
        jr c,.k
        jp SDISP
        ASSERT SCHT-SBASE < 256

;---- HOUT: back to flight from a screen (flight; HUPD's AF on the stack) ---
HOUT:   call HDROP              ; turns summed meanwhile dropped, speed back
        pop hl
        ld a,h
        ld (USPEED),a
        ld a,GM_EOR
        call GMODE
        ld c,0                  ; the screens' buffer back to a flight
        ld a,VIEWH              ; picture: view clear, planet and sun not
        call CLRLINES           ; drawn, dust at its old positions (EOR;
        call BSTB               ; this buffer's dust offset is the other
        call INV2               ; one's, UDOLD, 6 <-> 8), dashboard copied
        ld a,(UDOLD)            ; from the other buffer (DREST)
        xor 6^8
        ld l,a
        ld h,DUST>>8
        ld b,NDUST
.d:     push bc
        push hl
        ld b,(hl)
        inc hl
        ld c,(hl)
        call PLOT
        pop hl
        ld a,l
        add a,DSZ
        ld l,a
        pop bc
        djnz .d
        call DREST
        ld a,(DRAWBUF)          ; show the other at once (STEPF draws this
        xor (SCREEN^SCREEN_B)>>8 ; one again, and FLIPW shows it)
        ld (SHOWBUF+1),a
        ret

; HDROP: KEYFR's turns summed since the last update dropped (one LD each:
; KEYFR can't split it)
HDROP:  ld hl,(KR+KACC)
        ld (KR+KACC+2),hl
        ld hl,(KP+KACC)
        ld (KP+KACC+2),hl
        ret

; HRNG: NC if 0 < HDST <= fuel, A = fuel - HDST; else Carry.  Clobbers HL
HRNG:   ld hl,(HDST)
        ld a,h
        or a
        scf
        ret nz
        or l
        scf
        ret z
        ld a,(FUEL)
        sub l
        ret

HCUR:   ld a,(CURSYS)           ; SYS = here (the status's name, the
        jp SETCUR               ; market's header)

; SHELP: key help: token A (the screen's letters, or CC_END) on row 21, the
; digits on row 22 (docked or flight)
SHELP:  push af
        ld bc,21
        call TXAT
        pop af
        call TPRINT
        call TNL
        ld a,(CKTAB+3)          ; $1F docked, $18 flight
        and 1
        add a,TK_FHLP           ; (TK_DHLP = TK_FHLP + 1)
        jp TPRINT
        ASSERT TK_DHLP == TK_FHLP+1

; CKEY: Carry and C = the index of the first command key down, in CKTAB's
; order (5 keys a row: 0 9 8 7 6, 1 2 3 4 5, then S docked or H in flight),
; else NC.  The index is left in SDISP.  Digits are read a row at a time
; (no aliasing).  Clobbers A, B, HL
CKEY:   ld hl,CKTAB
        ld c,0
.r:     ld a,(hl)               ; row
        inc hl
        in a,($FE)
        cpl
        and (hl)                ; mask
        inc hl
        ld b,5
.b:     rra
        jr c,.f
        inc c
        djnz .b
        ld a,c
        cp 15
        jr c,.r                 ; (NC after the last row: none)
.f:     ld a,c
        ld (SDISP+1),a
        ret
CKTAB:  db $EF,$1F              ; 0 9 8 7 6
        db $F7,$1F              ; 1..5 (DKINIT: $18 in flight, 1..3 off)
        db $FD,$02              ; S, bit 1 (DKINIT: $BF,$10: H, bit 4)
CKH     equ 14                  ; H's index

;---- HWALK: SYS = the system at HTX (walking the galaxy), A = its number ----
HWALK:  call GFIRST             ; (its LDIR leaves B = 0)
.w:     push bc
        call GNEXT
        pop bc
        ld hl,(SYSX)
        ld de,(HTX)
        or a
        sbc hl,de
        ld a,b
        ret z
        inc b
        jr .w

;---- the token printer's control codes (TCTL, galaxy.asm; mktext.py CTRL) ----
CTAB:   dw TRET,TNL,CNAME,CDIST,CECO,CGOV,CTECH,CPOP,CSPEC,CPROD,CRAD,CNL2
        dw CFUEL,CCASH,CRATE,CKILL,CHOLD        ; P2c
        ASSERT CC_END == 96 && CC_RAD == 106 && CC_NL2 == 107
        ASSERT CC_FUEL == 108 && CC_HOLD == 112

CFUEL:  ld hl,(FUEL)            ; x.x light years
        jp TNUMD
CCASH:  ld e,1                  ; cash, ending before column DCASH
        ld a,DCASH
        jp MNUMC
CRATE:  ld a,(RATING)           ; Harmless .. Elite
        add a,TK_RATE
        jp TPRINT
CHOLD:  call MUSED              ; tonnes in the hold
        ld l,a
        ld h,0
        jr CKILL.n
CKILL:  ld hl,(KILLS)
.n:     jp TNUM

;---- HTUN: the tunnel, in the current GMODE (EOR); A = CENY+, NC on return ---
HTUN:   ld a,2                  ; EOR-filled 4r x 2r rectangles about the
                                ; centre, r = 2..54: concentric rings
                                ; (F12's launch and docking too)
.e:     push af
        ld e,a
        add a,a
        ld d,a
        ld a,CENX
        sub d
        ld b,a                  ; x0 = CENX - 2r
        ld a,CENX-1
        add a,d
        ld d,a                  ; x1 = CENX-1 + 2r
        ld a,CENY
        sub e
        ld c,a                  ; y0 = CENY - r, 2r rows
        sla e
.r:     push bc
        push de
        call HSPAN
        pop de
        pop bc
        inc c
        dec e
        jr nz,.r
        pop af
        add a,2
        cp CENY
        jr c,.e
        ret

;---- HMARK: the target at HCP: HTX, HTY, HDST; marker and text (EOR) --------
HMARK:  ld a,GM_EOR
        call GMODE
        ld hl,(HCP)
        ld b,(hl)               ; star x, y on the chart
        inc hl
        ld c,(hl)
        inc hl
        push hl                 ; its name
        ld a,b                  ; galaxy x = CURX + (x - CENX)/4
        sub CENX
        sra a
        sra a
        ld hl,CURX
        add a,(hl)
        ld e,a
        ld a,c                  ; galaxy y = CURY + (y - CHCY)/2
        sub CHCY
        sra a
        inc hl
        add a,(hl)
        ld d,a
        ld (SYSX),de
        ld (HTX),de
        ld d,b                  ; bars x-1..x+2 (from 0) on lines y-2, y+3
        inc d
        inc d
        ld a,b
        sub 1
        adc a,0
        ld b,a
        dec c
        dec c
        push bc
        push de
        call HSPAN
        pop de
        pop bc
        ld a,c
        add a,5
        ld c,a
        call HSPAN
        call GDIST
        ld (HDST),hl
        ld bc,HCOL<<8           ; row 0: "NAME d.d/f.f" (distance / fuel)
        call TXAT
        pop hl
        call TSTR
        xor a
        call TCHR
        ld hl,(HDST)
        call TNUMD
        ld a,24                 ; "/"
        call TCHR
        ld hl,(FUEL)
        jp TNUMD

HJUMP   db 0                    ; 1 = FLY is starting after a jump
HKEEP   dw 0                    ; DENRG, DSHLD at the jump (P2a)

HYPER_END:
