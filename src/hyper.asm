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
; Entry points (none touch IX, IY or AF'; all clobber everything)
;   HINIT    FLY's start (in place of CBINIT): new game (GINIT, MINIT, full
;            fuel) or, after a jump, arrival; then CBINIT
;   HUPD     FLY's loop (in place of FLIPW): FLIPW, then the chart if C is
;            down (returns to the loop, or jumps and restarts FLY)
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
        ld a,$FE                ; SHIFT Z X C V: C opens the chart
        in a,($FE)
        and 8
        ret nz
.chart: ld a,(USPEED)           ; F12's docked menu enters here
        push af
        ld a,(DRAWBUF)          ; show the back buffer and draw the chart
        ld (SHOWBUF+1),a        ; in it (the other keeps the flight picture)
        call CHART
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
.q:     cp 4                    ; A, Q: back to flight (SMC: F12 sets 8
        jr c,.out               ; while docked, so SPACE leaves too)
        ld hl,(HDST)            ; SPACE: jump if 0 < distance <= fuel
        ld a,h
        or a
        jr nz,.k
        or l
        jr z,.k
        ld a,(FUEL)
        sub l
        jr c,.k
        ld (FUEL),a
        ld hl,(DENRG)           ; P2a: energy and shields kept for arrival
        ld (HKEEP),hl
        call GFIRST             ; the target's number: walk the galaxy to
.w:     push bc                 ; its x, y (GFIRST's LDIR leaves B = 0)
        call GNEXT
        pop bc
        ld hl,(SYSX)
        ld de,(HTX)
        or a
        sbc hl,de
        jr z,.f
        inc b
        jr .w
.f:     ld a,b
        call SETCUR
        call HTUN               ; tunnel over the chart (HMARK left EOR on)
        ld (HJUMP),a            ; (NC here, C from .q: kept to .out's jp)
.out:   ld hl,(KR+KACC)         ; KEYFR: turns summed while on the chart
                                ; dropped (one LD each: KEYFR can't split
                                ; it), speed restored; flags kept
        ld (KR+KACC+2),hl
        ld hl,(KP+KACC)
        ld (KP+KACC+2),hl
        pop hl
        ld a,h
        ld (USPEED),a
        jp nc,FLY               ; jumped: start the new system
.rep:   ld c,0                  ; the chart's buffer back to a flight (SMC:
                                ; F12 makes it RET while docked)
        ld a,VIEWH              ; picture: view clear, planet and sun not
        call CLRLINES           ; drawn, dust at its old positions (EOR
        call BSTB               ; still on from HMARK; this buffer's dust
        call INV2               ; offset is the other one's, UDOLD, 6 <-> 8)
        ld a,(UDOLD)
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
        ld a,(DRAWBUF)          ; show the other at once (STEPF draws this
        xor (SCREEN^SCREEN_B)>>8 ; one again, and FLIPW shows it)
        ld (SHOWBUF+1),a
        ret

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
