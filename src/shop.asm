;=============================================================================
; shop.asm - F15: equipment shop (docked key 3, Elite's f3 EQUIP SHIP)
;
; A list in the market's style and with its code (MCLR, MCURS, MKEY, MHEAD,
; MNUM, CRSUB): row 0 F10's header (system, cash, free hold), then one row
; per item offered: name, price (right-aligned under the market's prices).
; Items in Elite's order, offered as Elite's EQSHP does (item n if n <= tech
; level + 3, 0-based, n Elite's number): FUEL and LARGE CARGO BAY always,
; BEAM LASER from tech level 2, EXTRA ENERGY UNIT 6, DOCKING COMPUTERS 7
; (F15b) (shown +1).  (Fuel
; scoops deferred, 12 Nov: the sun can't be reached yet.)  Elite's prices.  Q / A select, P buy (no selling, as Elite),
; O nothing; any command key leaves (P2e).  FUEL fills up 0.1 LY at a time at
; DKFP each while the cash lasts (F12's key 3, P2e); its price is that of a
; full tank.  An owned item shows OWNED; buying it, or without the cash,
; does nothing (a full tank too).  A buy redraws its row and the header
; (as F10's trades).
;
; Equipment: one bit per item in EQUIP (CMDRX+4: saved by F13, cleared by
; MINIT): item n (1..4) is bit n-1 (EQ_BAY .. EQ_DC).  Effects (in their
; modules): F10 hold 20 -> 35 t (MFREE); F8 laser damage x2, energy +2 per
; update (CBUPD); F12 C docks in the safe zone (DKUPD, F15b).
;
; Entry points (none touch IX, IY or AF'; all clobber everything)
;   SHOP     the shop screen and keys (hyper.asm's dispatcher, key 3 docked)
;   CEQUIP   the token printer's control EQUIP (status): nothing if nothing is
;            owned, else "  EQUIPMENT: " and the names, one per row
;=============================================================================

EQUIP   equ CMDRX+4             ; equipment bits (F15)
EQ_BAY  equ 1                   ; large cargo bay: hold 35 t
EQ_BEAM equ 2                   ; beam laser: damage x2
EQ_EEU  equ 4                   ; extra energy unit: recharge x2
EQ_DC   equ 8                   ; docking computer (F15b): C docks (DKUPD)
HOLDBY  equ 35                  ; the hold with the large cargo bay
ECOL    equ 11                  ; status: the names from this column
        ASSERT MR0 == 2 && DKFP == 2

SHOP_START:

SHOP:   call HCUR               ; SYS = here (tech level, header)
        ld a,(STECH)            ; rows offered: fuel and the bay always,
        ld hl,EQTEC             ; then while the tech level reaches the item's
        ld b,2
.t:     cp (hl)
        jr c,.n
        inc hl
        inc b
        jr .t
.n:     ld a,b
        ld (MLIM),a             ; (LSEL's rows)
        xor a
        ld (MCUR),a             ; (the market's cursor: reset)
        call CLRALL
        call SHELP
        ld a,(MLIM)
.r:     dec a                   ; rows N-1 .. 0
        push af
        call EROW
        pop af
        jr nz,.r
.h:     call MHEAD              ; F10's header: system, cash, free hold
.k:     call LSEL               ; (F10's cursor and keys)
        rra
        jr c,.buy               ; P
        rra
        jr c,.k                 ; O: nothing
        jp SDISP                ; a command key
.buy:   ld a,(hl)
        or a
        jr nz,.it
        ld hl,FUEL              ; fuel: fill up 0.1 LY at a time (F12)
        ld d,0                  ; (0.1 LY bought)
.f:     ld a,(hl)
        cp FUELMX
        jr nc,.fe
        ld bc,DKFP
        call CRSUB
        jr c,.fe                ; can't pay
        inc (hl)
        inc d
        jr .f
.fe:    dec d                   ; nothing bought (full, or no cash): as an
        jp m,.k                 ; owned item, no redraw
        jr .rw
.it:    call EITEM
        jr nz,.k                ; owned
        call CRSUB
        jr c,.k                 ; can't afford it
        ld a,e
        or (hl)
        ld (hl),a
.rw:    ld a,(MCUR)             ; a buy: its row and the header (as F10)
        call EROW
        jr .h

; EROW: item A on row A+MR0: name, price (or OWNED)
EROW:   ld c,a
        inc c
        inc c
        push af
        call MCLR
        ld a,MCNAM*MCX+TXMX
        MCOL
        pop af
        push af
        add a,TK_EQN
        call TPRINT
        pop af
        or a
        jr nz,.i
        ld hl,FUEL              ; fuel: a full tank, DKFP per 0.1 LY
        ld a,FUELMX
        sub (hl)
        add a,a
        ld l,a
        ld h,0
        jr .p
.i:     call EITEM
        jr z,.pr
        ld a,(MCPRI-5)*MCX+TXMX
        MCOL
        ld a,TK_OWN
        jp TPRINT
.pr:    ld h,b
        ld l,c
.p:     ld e,1
        ld a,MCPRI
        jp MNUM

; EITEM: A = item 1..4: BC = its price (0.1 Cr), E = its bit, HL = EQUIP,
; Z if not owned.  Clobbers A, D
EITEM:  ld e,a
        add a,a
        ld hl,EQPRI-2
        add a,l
        ld l,a
        adc a,h
        sub l
        ld h,a
        ld c,(hl)
        inc hl
        ld b,(hl)
        xor a
        scf
.m:     rla
        dec e
        jr nz,.m
        ld e,a
        ld hl,EQUIP
        and (hl)
        ret

; CEQUIP: control EQUIP (status, after the cargo row)
CEQUIP: ld a,(EQUIP)
        or a
        ret z
        push af
        ld a,TK_EQH             ; two rows down: "EQUIPMENT: "
        call TPRINT
        pop af
        ld c,TK_EQN+1
.l:     srl a
        push af
        push bc
        jr nc,.n
        ld a,c
        call TPRINT
        call TNL
        ld a,ECOL*4+TXMX
        ld (SCPX),a
.n:     pop bc
        inc c
        pop af
        jr nz,.l
        ret

EQPRI:  dw 4000,10000,15000,15000 ; bay, beam, energy unit, docking
                                ; computer (0.1 Cr)
EQTEC:  db 2,6,7,$FF            ; tech level (0-based) for beam, energy
                                ; unit, docking computer; end

SHOP_END:
