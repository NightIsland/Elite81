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
; Screen (MARKET): row 0 system name, cash (ending under the prices) " CR",
; free hold (ending under "held") "T"; then the 17 items from row MR0: name,
; unit, price, for sale, held (numbers right-aligned).  Two fonts (F10c),
; chosen at build time: the 4x5 font (default, user 12 Nov: 64 columns,
; 6-line rows; the whole screen cleared, row 1 blank, items on rows 2..18,
; key help on row MRHLP; TCHR switched to SCHR while MARKET runs, as CHART
; does) or, with -DMSXMKT, MSX 6x8 (42 columns, 8-line rows, items on rows
; 1..17 over all NLINES lines; column = low byte of TXCUR, F9b).  A trade
; redraws its row and row 0.
; Keys (read from the ports every frame; held keys repeat): Q / A cursor up
; / down, P buy, O sell, SPACE done.  The cursor is an EOR ">" in column 0.
;
; Entry points                                              Clobbers
;   MINIT    new commander: 100.0 Cr, empty hold, MFLUCT 0, then MKMKT  all
;   MKMKT    market of the system in SYS (SECO) at MFLUCT -> MKT        all
;   MARKET   market screen and trading until SPACE; needs SYS = the
;            current system (after CHART call SETCUR again)  all but IX,IY
;   MNUM     HL = number, E = 1 if in tenths (one decimal), A = column after
;            its last character on the current row: printed right-aligned
;            by subtracting powers of ten (F10c)       all but IX,IY,AF'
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
MKTWSZ  equ 63
NITEM   equ 17
NTON    equ 13                  ; items 0..12 count against the hold
HOLD    equ 20
        IFNDEF MSXMKT
MSMALL  equ 1                   ; 4x5 font, 64 columns (default, user 12 Nov)
MRH     equ 6                   ; lines per text row
MR0     equ 2                   ; first item row (row 1 left blank)
MRHLP   equ 21                  ; key help row
MCNAM   equ 2                   ; columns: name, unit, and one past the last
MCUNI   equ 16                  ; character of price, for sale and held
MCPRI   equ 30                  ; (right-aligned)
MCSAL   equ 42
MCHLD   equ 54
        ELSE
MSMALL  equ 0                   ; MSX 6x8, 42 columns (-DMSXMKT)
MRH     equ 8
MR0     equ 1
MCNAM   equ 2
MCUNI   equ 15
MCPRI   equ 24
MCSAL   equ 31
MCHLD   equ 38
        ENDIF
MCX     equ 4*MSMALL+1-MSMALL       ; column -> MCOL's unit (4x5: pixels)
        MACRO MCOL              ; A = column x MCX on the current row
        IF MSMALL
        ld (SCPX),a
        ELSE
        ld (TXCUR),a
        ENDIF
        ENDM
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

MARKET:
        IF MSMALL
        ld hl,SCHR              ; 4x5 font while the market runs
        ld (TCHR+1),hl
        ld c,0                  ; whole screen clear, key help at the bottom
        ld a,NLINES
        call CLRLINES
        ld c,MRHLP
        call MRSET
        ld a,TK_MKEYS
        call TPRINT
        ENDIF
        ld a,NITEM-1            ; all item rows, then the header
.s:     push af
        call MROW
        pop af
        sub 1
        jr nc,.s
        call MHEAD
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
        jr nc,.x                ; SPACE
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
        jr .r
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
        call MHEAD
        jr .k
.x:
        IF MSMALL
        ld hl,MCHR
        ld (TCHR+1),hl
        ENDIF
        ret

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
        IF MSMALL
        add a,a
        add a,c
        add a,a
        ELSE
        add a,a
        add a,a
        add a,a
        ENDIF
        ld c,a
        ld a,MRH
        call CLRLINES
        pop bc
MRSET:                          ; cursor to column 0 of text row C
        IF MSMALL
        ld a,c                  ; SCL = DRAWBUF page + 6 C lines, SCPX 0
        add a,a
        add a,c
        add a,a
        ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        ld a,(DRAWBUF)
        add a,h
        ld h,a
        ld (SCL),hl
        xor a
        ld (SCPX),a
        ret
        ELSE
        ld b,0
        jp TXAT
        ENDIF

MHEAD:  ld c,0                  ; row 0: name, " CR", "T", cash, free hold
        call MCLR
        ld a,CC_NAME
        call TPRINT
        ld a,MCPRI*MCX
        MCOL
        ld a,TK_CR
        call TPRINT
        ld a,MCHLD*MCX
        MCOL
        ld a,TK_T
        call TPRINT
MHNUM:  ld e,1
        ld a,MCPRI
        call MNUMC
        call MUSED
        neg
        add a,HOLD
        ld l,a
        ld h,0
        ld e,h
        ld a,MCHLD
        jr MNUM

MROW:   ld c,a                  ; item A on row A+MR0
        DUP MR0
        inc c
        EDUP
        push af
        call MCLR
        ld a,MCNAM*MCX
        MCOL
        pop af
        push af
        add a,a
        add a,TK_ITEM
        push af
        call TPRINT
        ld a,MCUNI*MCX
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
        sub b
        sub c
        IF MSMALL
        add a,a
        add a,a
        ENDIF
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
.pr:    push hl                 ; TCHR (MCHR, SCHR) keep the alternate set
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
