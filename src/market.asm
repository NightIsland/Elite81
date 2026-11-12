;=============================================================================
; market.asm - F10: market and cargo
;
; Prices and availability as Elite (GVL, TT151; QQ23 below): per item, with
; e = the system's economy and f = the fluctuation byte MFLUCT,
;   price    = (base + (f & mask) + e*factor) mod 256       (x 0.4 Cr)
;   quantity = (bq + (f & mask) - e*factor) mod 256, 0 if bit 7, & 63;
; alien items are never for sale.  Credits CASH: 32-bit, 0.1 Cr.  Hold:
; items 0..12 (tonnes) share HOLD = 20 t (F15: HOLDBY 35 t with the large
; cargo bay, MFREE); gold, platinum, gem-stones and
; alien items 200 each (Elite's tnpr).  One unit per trade, as Elite's
; later versions.
;
; Screen (MARKET): row 0 system name, cash (ending under the prices) " CR",
; free hold (ending under "held") "T"; then the 17 items from row MR0: name,
; unit, price, for sale, held (numbers right-aligned).  The 4x5 font (F10c,
; the only font since F9c): 64 columns, 6-line rows; the whole screen
; cleared, row 1 blank, items on rows 2..18, the digits' key help on row
; MRHLP (SHELP).  A trade
; redraws its row and row 0.
; Keys (read from the ports every frame; held keys repeat): Q / A cursor up
; / down, P buy, O sell (P2e: docked only; in flight the market is a view,
; with no cursor, waiting only for a command key), any command key (a digit, S, H: hyper.asm's CKEY) done: MARKET
; returns, the dispatcher reads which.  The cursor is an EOR ">" in column 0.
;
; Entry points                                              Clobbers
;   MINIT    new commander: 100.0 Cr, empty hold, MFLUCT 0, HYPWS and
;            CMDRX clear (P2a), then MKMKT                              all
;   MKMKT    market of the system in SYS (SECO) at MFLUCT -> MKT        all
;   MARKET   market screen and trading until SPACE; needs SYS = the
;            current system (after CHART call SETCUR again)  all but IX,IY
;   MNUM     HL = number, E = 1 if in tenths (one decimal), A = column after
;            its last character on the current row: printed right-aligned
;            by subtracting powers of ten (F10c); A = 0: at the text cursor
;            (S1: galaxy's TNUM, TNUMD)                all but IX,IY,AF'
;   MNUMB    the same for the byte at HL (E = 0)
;   MNUMC    the same for CASH (32-bit)
; F11: on arrival set MFLUCT (random) and SETCUR, then MKMKT.
;=============================================================================

MFLUCT  equ MKTWS               ; fluctuation byte (QQ26)
CASH    equ MKTWS+1             ; credits, 4 bytes, 0.1 Cr
CARGO   equ MKTWS+5             ; units held, 17 bytes
MKT     equ MKTWS+22            ; per item: price, quantity for sale (34)
MCUR    equ MKTWS+56            ; cursor (item)
MKOLD   equ MKTWS+57            ; keys down last frame
MKRPT   equ MKTWS+58            ; frames to the next repeat
MLIM    equ MKTWS+59            ; rows for LSEL (F15: market, shop)
MKTWSZ  equ 63
NITEM   equ 17
NTON    equ 13                  ; items 0..12 count against the hold
HOLD    equ 20
MRH     equ 6                   ; lines per text row
MR0     equ 2                   ; first item row (row 1 left blank)
MRHLP   equ 22                  ; key help row (SHELP: the digits)
MCNAM   equ 2                   ; columns: name, unit, and one past the last
MCUNI   equ 16                  ; character of price, for sale and held
MCPRI   equ 30                  ; (right-aligned)
MCSAL   equ 42
MCHLD   equ 54
MCX     equ 4                   ; column -> pixels (SCPX)
        MACRO MCOL              ; A = pixel x on the current row
        ld (SCPX),a
        ENDM
        ASSERT (MKTWS & $FF) + MKTWSZ <= $100

MARKET_START:

MINIT:  ld hl,MKTWS             ; the whole commander block, HYPWS and
        ld bc,CMDRX+CMDRXSZ-MKTWS-1 ; CMDRX too (P2a: kills, rating)
        xor a
        call FILL
        ld hl,1000
        ld (CASH),hl
MKMKT:  ld hl,MTAB
        ld de,MKT
.i:     ld a,(SECO)             ; product = economy * factor (mod 256:
        ld b,a                  ; economy 0 adds it 256 times)
        ld c,(hl)
        xor a
.m:     add a,c
        djnz .m
        ld c,a
        inc hl
        ld a,(MFLUCT)
        and (hl)
        ld b,a                  ; B = f & mask
        inc hl
        add a,(hl)
        add a,c
        ld (de),a               ; price
        inc de
        inc hl
        ld a,(hl)
        add a,b
        sub c
        jp p,.q
        xor a
.q:     and 63
        ld (de),a               ; quantity
        inc de
        inc hl
        ld a,e
        cp (MKT+2*NITEM)&255
        jr nz,.i
        xor a
        ld (MKT+2*NITEM-1),a    ; alien items: none for sale
        ret

MARKET: ld a,NITEM              ; rows for LSEL (F15)
        ld (MLIM),a
        call CLRALL             ; whole screen clear, key help at the bottom
        call SHELP              ; key help (P2e: the digits, row MRHLP)
        ld a,NITEM-1            ; all item rows, then the header
.s:     push af
        call MROW
        pop af
        sub 1
        jr nc,.s
        call MHEAD
        ld a,(CKTAB+3)          ; in flight a view (P2e): no cursor, no
        rra                     ; letter keys; a command key leaves it
        jr c,.k
        pop hl
        jp SDATA.k
.k:     call LSEL
        rra
        jr c,.buy
        rra
        ret nc                  ; a command key
        call MITEMC             ; O: sell
        ld a,(de)
        or a
        jr z,.k
        call CRADD
        ex de,hl
        dec (hl)
        ex de,hl
        inc (hl)
        jr nz,.r
        dec (hl)                ; for sale stays <= 255
        jr .r
.buy:   ld a,(hl)
        cp NTON
        jr nc,.b1
        call MFREE
        jr z,.k                 ; hold full
.b1:    call MITEMC
        ld a,(de)
        cp 200
        jr nc,.k
        ld a,(hl)
        or a
        jr z,.k                 ; none for sale
        call CRSUB
        jr c,.r                 ; can't afford it
        dec (hl)
        ex de,hl
        inc (hl)
.r:     ld a,(MCUR)
        call MROW
        call MHEAD
        jr .k

; MKEY: wait for a key: A = bit 0 P, 1 O, 2 A, 3 Q, 4 a command key (CKEY:
; its index left in SDISP) (1 = down), on a new press, or every 4th frame
; once held for 20 (a held command key never repeats)
MKEY:   ld hl,SV_FRAMES         ; next TV frame
        ld a,(hl)
.f:     cp (hl)
        jr z,.f
        call CKEY               ; P2e: a command key (hyper.asm): bit 4
        ccf
        rl e
        ld hl,MKROWS
        ld b,2
.r:     ld a,(hl)
        in a,($FE)
        rra
        rl e
        inc hl
        djnz .r
        ld a,$DF                ; P O I U Y
        in a,($FE)
        ld d,a
        rra
        rra
        rl e                    ; O
        rr d
        rl e                    ; P
        ld a,e
        cpl
        and 31
        ld hl,MKOLD
        ld c,(hl)
        ld (hl),a
        or a
        jr z,MKEY
        cp c
        ld hl,MKRPT
        ld c,20
        jr nz,.n
        bit 4,a                 ; a command key held: no repeat
        jr nz,MKEY
        dec (hl)
        jr nz,MKEY
        ld c,4
.n:     ld (hl),c
        ret
MKROWS: db $FB,$FD              ; Q, A (bit 0 of each row)

;LSEL: the cursor (MCUR) over MLIM rows: Q / A move it (wrapping), until
; P, O or a command key: MKEY's A, HL = MCUR (F15: market and shop)
LSEL:   call MCURS
        call MKEY
        push af
        call MCURS
        pop af
        ld hl,MCUR
        ld c,a                  ; (P, O first: as F10's loop)
        and 3
        ld a,c
        ret nz
        bit 2,a
        jr nz,.dn
        bit 3,a
        ret z                   ; P, O, a command key
        dec (hl)                ; Q: up
        jp p,LSEL
        ld a,(MLIM)
        dec a
        ld (hl),a
        jr LSEL
.dn:    inc (hl)                ; A: down
        ld a,(MLIM)
        cp (hl)
        jr nz,LSEL
        ld (hl),0
        jr LSEL

MCURS:  ld a,(MCUR)             ; ">" at column 0 of the cursor's row (EOR)
        add a,MR0
        ld c,a
        call MRSET
        ld a,18
        jp TCHR

; MITEMC: the cursor's item; MITEM: item A.  HL -> its quantity for sale,
; DE -> units held, BC = price in 0.1 Cr
MITEMC: ld a,(MCUR)
MITEM:  ld c,a
        ld b,0
        ld hl,CARGO
        add hl,bc
        ex de,hl
        ld hl,MKT
        add hl,bc
        add hl,bc
        ld c,(hl)
        inc hl
        sla c
        rl b
        sla c
        rl b
        ret

MFREE:  call MUSED              ; A = free tonnes (F15: HOLDBY with the
        ld hl,EQUIP             ; large cargo bay), Z if none.  Clobbers B, HL
        bit 0,(hl)              ; (EQ_BAY)
        jr z,$+4
        sub HOLDBY-HOLD
        neg
        add a,HOLD
        ret
        ASSERT EQ_BAY == 1

MUSED:  ld hl,CARGO             ; A = tonnes held of items 0..12
        ld b,NTON
        xor a
.s:     add a,(hl)
        inc hl
        djnz .s
        ret

; CRSUB: CASH -= BC if it is enough (NC, BC negated), else Carry, CASH
; unchanged (F15: given back here).  CRADD: CASH += BC (signed), Carry out
; of the top byte.  Keep DE, HL
CRSUB:  call .n                 ; Carry: no borrow, the cash was enough
        ccf
        ret nc
.n:     xor a                   ; (not enough: back, Carry out set)
        sub c
        ld c,a
        sbc a,a
        sub b
        ld b,a
CRADD:  push hl
        push de
        ld hl,CASH
        ld a,b
        rla
        sbc a,a
        ld d,a
        ld a,(hl)
        add a,c
        ld (hl),a
        inc hl
        ld a,(hl)
        adc a,b
        ld (hl),a
        inc hl
        ld a,(hl)
        adc a,d
        ld (hl),a
        inc hl
        ld a,(hl)
        adc a,d
        ld (hl),a
        pop de
        pop hl
        ret

MCLR:   push bc                 ; clear text row C, cursor to its column 0
        ld a,c
        add a,a
        add a,c
        add a,a
        add a,TXMY
        ld c,a
        ld a,MRH
        call CLRLINES
        pop bc
MRSET:  ld b,0                  ; cursor to column 0 of text row C
        jp TXAT

MHEAD:  ld c,0                  ; row 0: name, " CR", "T", cash, free hold
        call MCLR
        ld a,CC_NAME
        call TPRINT
        ld a,MCPRI*MCX+TXMX
        MCOL
        ld a,TK_CR
        call TPRINT
        ld a,MCHLD*MCX+TXMX
        MCOL
        ld a,TK_T
        call TPRINT
MHNUM:  ld e,1
        ld a,MCPRI
        call MNUMC
        call MFREE
        ld l,a
        ld h,0
        ld e,h
        ld a,MCHLD
        jr MNUM

MROW:   ld c,a                  ; item A on row A+MR0
        DUP MR0
        inc c
        EDUP
.c:     push af                 ; (P2c's price list: item A on row C)
        call MCLR
        ld a,MCNAM*MCX+TXMX
        MCOL
        pop af
        push af
        add a,a
        add a,TK_ITEM
        push af
        call TPRINT
        ld a,MCUNI*MCX+TXMX
        MCOL
        pop af
        inc a
        call TPRINT
        pop af
        call MITEM
        push de
        push hl
        ld h,b
        ld l,c
        ld e,1
        ld a,MCPRI
        call MNUM
        pop hl
        ld a,MCSAL
        call MNUMB
        pop hl
        ld a,MCHLD
MNUMB:  ld l,(hl)               ; the byte at HL
        ld h,0
        ld e,h
MNUM:   exx
        ld hl,0
        ld bc,PTAB+20           ; 16 bits: from 10^4
        exx
        ld b,5
; Value HL (low), HL' (high), A = column, E = 1: tenths; B = powers to try,
; BC' -> the first.  Leading powers above the value are skipped (keeping
; E+1 digits), then each digit counts the subtractions of its power (DE,
; DE'); C = E
.w:     ld (.c+1),a             ; SMC: column after the number
        ld c,e
.z:     call .lp
        ld a,b
        dec a
        cp c
        jr z,.c                 ; E+1 digits left: no more skipping
        or a
        sbc hl,de               ; value < power?
        exx
        sbc hl,de
        exx
        push af
        add hl,de
        exx
        adc hl,de
        exx
        pop af
        jr nc,.c
        djnz .z                 ; (B >= 2 here)
.c:     ld a,0                  ; SMC: column - digits - "."
        or a                    ; (S1: column 0: at the cursor, TNUM)
        jr z,.dg
        sub b
        sub c
        add a,a
        add a,a
        add a,TXMX
        MCOL
.dg:    ld a,b                  ; last digit of tenths: "." first
        cp c
        ld a,27
        call z,.pr
        ld a,27
.s:     inc a                   ; A = "0" + times the power goes
        or a
        sbc hl,de
        exx
        sbc hl,de
        exx
        jr nc,.s
        add hl,de
        exx
        adc hl,de
        exx
        call .pr
        dec b
        ret z
        call .lp
        jr .dg
.lp:    exx                     ; DE = low word, DE' = high word; BC' += 4
        ld a,(bc)
        ld e,a
        inc bc
        ld a,(bc)
        ld d,a
        inc bc
        push de
        ld a,(bc)
        ld e,a
        inc bc
        ld a,(bc)
        ld d,a
        inc bc
        exx
        pop de
        ret
.pr:    push hl                 ; TCHR (SCHR) keeps the alternate set
        push de
        push bc
        call TCHR
        pop bc
        pop de
        pop hl
        ret
MNUMC:  exx
        ld hl,(CASH+2)
        ld bc,PTAB
        exx
        ld hl,(CASH)
        ld b,10
        jr MNUM.w
PTAB:   dd 1000000000,100000000,10000000,1000000,100000
        dd 10000,1000,100,10,1

; QQ23: factor, mask, base price, base quantity (units: tokens TK_ITEM+2i+1)
MTAB:   db -2,$01,19,6          ; food
        db -1,$03,20,10         ; textiles
        db -3,$07,65,2          ; radioactives
        db -5,$1F,40,226        ; slaves
        db -5,$0F,83,251        ; liquor/wines
        db 8,$03,196,54         ; luxuries
        db 29,$78,235,8         ; narcotics
        db 14,$03,154,56        ; computers
        db 6,$07,117,40         ; machinery
        db 1,$1F,78,17          ; alloys
        db 13,$07,124,29        ; firearms
        db -9,$3F,176,220       ; furs
        db -1,$03,32,53         ; minerals
        db -1,$07,97,66         ; gold
        db -2,$1F,171,55        ; platinum
        db -1,$0F,45,250        ; gem-stones
        db 15,$07,53,192        ; alien items

MARKET_END:
