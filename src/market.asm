;=============================================================================
; market.asm - F10: market and cargo
;
; Prices and availability as Elite (GVL, TT151; QQ23 below): per item, with
; e = the system's economy and f = the fluctuation byte MFLUCT,
;   price    = (base + (f & mask) + e*factor) mod 256       (x 0.4 Cr)
;   quantity = (bq + (f & mask) - e*factor) mod 256, 0 if bit 7, & 63;
; alien items are never for sale.  Credits CASH: 32-bit, 0.1 Cr.  Hold:
; items 0..12 (tonnes) share HOLD = 20 t; gold, platinum, gem-stones and
; alien items 200 each (Elite's tnpr).  One unit per trade, as Elite's
; later versions.
;
; Screen (MARKET): all NLINES lines, 18 text rows of 42 MSX columns (F10b).
; Row 0: system name, cash (ending under the prices) " CR", free hold
; (ending under "held") "T"; rows 1..17 the items: name (column 2), unit
; (15), price (ends 23), for sale (ends 30), held (ends 37).  Columns are
; the low byte of TXCUR (F9b).
; Keys (read from the ports every frame; held keys repeat): Q / A cursor up
; / down, P buy, O sell, SPACE done.  The cursor is an EOR ">" in column 0.
;
; Entry points                                              Clobbers
;   MINIT    new commander: 100.0 Cr, empty hold, MFLUCT 0, then MKMKT  all
;   MKMKT    market of the system in SYS (SECO) at MFLUCT -> MKT        all
;   MARKET   market screen and trading until SPACE; needs SYS = the
;            current system (after CHART call SETCUR again)  all but IX,IY
;   MNUM     HL = number, E = 1 if in tenths (one decimal), B = column after
;            its last character on TXCUR's row: printed right-aligned   all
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
MWK     equ MKTWS+59            ; MNUM: 4-byte number
MKTWSZ  equ 63
NITEM   equ 17
NTON    equ 13                  ; items 0..12 count against the hold
HOLD    equ 20
MCNAM   equ 2                   ; columns (MSX, 0..41): name, unit, and one
MCUNI   equ 15                  ; past the last character of price, for
MCPRI   equ 24                  ; sale and held (right-aligned)
MCSAL   equ 31
MCHLD   equ 38
        ASSERT (MKTWS & $FF) + MKTWSZ <= $100

MARKET_START:

MINIT:  ld hl,MKTWS
        ld de,MKTWS+1
        ld bc,MKTWSZ-1
        ld (hl),b
        ldir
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

MARKET: ld a,NITEM-1            ; all item rows, then the header
.s:     push af
        call MROW
        pop af
        sub 1
        jr nc,.s
.t:     call MHEAD
.k:     call MCURS
        call MKEY
        push af
        call MCURS
        pop af
        ld hl,MCUR
        rra
        jr c,.buy
        rra
        jr c,.sell
        rra
        jr c,.dn
        rra
        ret nc                  ; SPACE
        dec (hl)                ; Q: up
        jp p,.k
        ld (hl),NITEM-1
        jr .k
.dn:    inc (hl)                ; A: down
        ld a,(hl)
        sub NITEM
        jr c,.k
        ld (hl),a
        jr .k
.buy:   ld a,(hl)
        cp NTON
        jr nc,.b1
        call MUSED
        cp HOLD
        jr nc,.k                ; hold full
.b1:    call MITEMC
        ld a,(de)
        cp 200
        jr nc,.k
        ld a,(hl)
        or a
        jr z,.k                 ; none for sale
        call CRSUB
        jp p,.b2
        call CRSUB              ; can't afford it: give it back
        jr .k
.b2:    dec (hl)
        ex de,hl
        inc (hl)
        jr .r
.sell:  call MITEMC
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
.r:     ld a,(MCUR)
        call MROW
        jr .t

; MKEY: wait for a key: A = bit 0 P, 1 O, 2 A, 3 Q, 4 SPACE (1 = down),
; on a new press, or every 4th frame once held for 20
MKEY:   ld hl,SV_FRAMES         ; next TV frame
        ld a,(hl)
.f:     cp (hl)
        jr z,.f
        ld hl,MKROWS
        ld b,3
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
        dec (hl)
        jr nz,MKEY
        ld c,4
.n:     ld (hl),c
        ret
MKROWS: db $7F,$FB,$FD          ; SPACE, Q, A (bit 0 of each row)

MCURS:  ld a,(MCUR)             ; ">" at column 0 of the cursor's row (EOR)
        inc a
        ld c,a
        ld b,0
        call TXAT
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

MUSED:  ld hl,CARGO             ; A = tonnes held of items 0..12
        ld b,NTON
        xor a
.s:     add a,(hl)
        inc hl
        djnz .s
        ret

; CRSUB: CASH -= BC (BC negated); CRADD: CASH += BC (signed).  S = the new
; cash is negative.  Keep BC, DE, HL
CRSUB:  xor a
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
        add a,a
        add a,a
        ld c,a
        ld a,8
        call CLRLINES
        pop bc
        ld b,0
        jp TXAT

MHEAD:  ld c,0                  ; row 0: name, cash, free hold
        call MCLR
        ld a,CC_NAME
        call TPRINT
        ld e,1
        ld b,MCPRI
        call MNUMC
        ld a,TK_CR
        call TPRINT
        call MUSED
        neg
        add a,HOLD
        ld l,a
        ld h,0
        ld e,h
        ld b,MCHLD
        call MNUM
        ld a,TK_T
        jp TPRINT

MROW:   ld c,a                  ; item A on row A+1
        inc c
        push af
        call MCLR
        ld a,MCNAM
        ld (TXCUR),a
        pop af
        push af
        add a,a
        add a,TK_ITEM
        push af
        call TPRINT
        ld a,MCUNI
        ld (TXCUR),a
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
        ld b,MCPRI
        call MNUM
        pop hl
        ld b,MCSAL
        call MNUMB
        pop hl
        ld b,MCHLD
MNUMB:  ld l,(hl)               ; the byte at HL
        ld h,0
        ld e,h
MNUM:   xor a
        ld (MWK+2),a
        ld (MWK+3),a
.w:     ld (MWK),hl
        ld a,$FF                ; end mark for TNUM.p
        push af
        ld d,0                  ; D = characters
.d:     xor a                   ; MWK /= 10, A = remainder
        ld c,32
.s:     ld hl,MWK
        sla (hl)
        inc hl
        rl (hl)
        inc hl
        rl (hl)
        inc hl
        rl (hl)
        rla
        cp 10
        jr c,.n
        sub 10
        ld hl,MWK
        inc (hl)
.n:     dec c
        jr nz,.s
        add a,28                ; "0"
        push af
        inc d
        dec e
        jr nz,.z
        ld a,27                 ; "." after the first digit; then at least
        push af                 ; one more digit
        inc d
        jr .d
.z:     ld hl,(MWK)
        ld a,h
        or l
        ld hl,(MWK+2)
        or h
        or l
        jr nz,.d
        ld a,b
        sub d
        ld (TXCUR),a
        jp TNUM.p
MNUMC:  ld hl,(CASH+2)
        ld (MWK+2),hl
        ld hl,(CASH)
        jr MNUM.w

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
