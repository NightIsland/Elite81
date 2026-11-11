;=============================================================================
; galaxy.asm - F9: galaxy generation and token text
;
; Galaxy 1 from Elite's seeds: each system is 4 twists of three 16-bit seeds
; (s0 s1 s2 -> s1 s2 s0+s1+s2), data and name from the seeds as in Elite
; (TT24, cpl, TT25).  Text is tokenised (src/text.asm, tools/mktext.py):
; TPRINT prints one token byte, recursively.  Screens draw into DRAWBUF's
; view (lines 0..VIEWH-1).  F9b fonts: text screens in the MSX 6x8 font,
; 42 columns of 8-line rows (MCHR); charts in the 4x5 font (SCHR, 4-pixel
; cells at any line); TCHR is switched between them.
;
; Entry points                                              Clobbers
;   GINIT    token table TOKIX; galaxy 1, current Lave (7)   all but IX,IY
;   SETCUR   A = system: make it current (CURSYS, CURX, CURY) and GSYS it
;   GSYS     A = system 0..255 -> SYS (SYSX..SNAME, SSEED)    all but IX,IY
;   GFIRST   start a walk over the galaxy: SEED = GSEED       BC,DE,HL
;   GNEXT    next system of the walk -> SYS                   all but IX,IY
;   GDIST    HL = distance current -> SYS in 0.1 LY (Elite)  all but IX,IY
;   CHART    short-range chart round the current system     all but IX,IY
;   DATA     A = system: its data screen (distance from current)  all
;   SCRN     A = token: clear the view, rule, print the token from row 0
;   TXAT     B = column (0..41), C = text row: TXCUR (and SCUR)  A,HL
;   TPRINT   A = token byte (char, pair, control, token) at TXCUR, which
;            advances; lines are <= 42 characters (no wrap)  all but IX,IY
;   TSTR     print the token bytes at HL up to TEND             all
;   TNUM     HL unsigned in decimal; TNUMD the same /10 with one decimal
;   TNL      text cursor to column 0 of the next row         HL
;
; SYS (the last system generated): SYSX, SYSY (galaxy coordinates), SGOV,
; SECO, STECH (0-based, shown +1), SPOP (in 100 millions), SNAME (pair
; bytes, TEND), SSEED (its six seed bytes: s0 lo, s0 hi, s1 .., s2 ..).
;=============================================================================

SEED    equ GALWS+6             ; walk seeds s0, s1, s2 (words)
SSEED   equ GALWS+12            ; seeds of the system in SYS
SYSX    equ GALWS+18
SYSY    equ GALWS+19
SGOV    equ GALWS+20
SECO    equ GALWS+21
STECH   equ GALWS+22
SPOP    equ GALWS+23
SNAME   equ GALWS+24            ; <= 4 pairs + TEND
CURSYS  equ GALWS+30
CURX    equ GALWS+31            ; CURX, CURY: current system's coordinates
CURY    equ GALWS+32
TXCUR   equ GALWS+33            ; text cursor (screen address of the cell)
SCL     equ GALWS+35            ; 4x5 font cursor: line start address,
SCPX     equ GALWS+37            ; pixel x
CLP     equ GALWS+38            ; chart list: end, current name
CNP     equ GALWS+40
TXOFF   equ GALWS+42            ; MSX text: extra lines x 32 below the row
GALWSZ  equ 43
MX0     equ 2                   ; MSX text: x = MX0 + 6 column (42 columns)
        ASSERT (CLIST & $FF) + 7*21 <= $100
        ASSERT (TOKIX & $FF) == 0 && NTOK <= 128

CHCY    equ 64                  ; chart centre line (x: CENX)

GALAXY_START:

GINIT:  ld hl,TOKTAB            ; token address table (TPRINT indexes it)
        ld de,TOKIX
        ld b,NTOK
.t:     ld a,l
        ld (de),a
        inc e
        ld a,h
        ld (de),a
        inc e
        ld a,TEND
        push bc
        ld bc,0
        cpir
        pop bc
        djnz .t
        ld a,7                  ; Lave
SETCUR: ld (CURSYS),a
        call GSYS
        ld hl,(SYSX)            ; L = x, H = y
        ld (CURX),hl
        ret

GSYS:   push af
        call GFIRST
        pop af
.l:     push af
        call GNEXT
        pop af
        sub 1
        jr nc,.l
        ret

GFIRST: ld hl,GSEED
        ld de,SEED
        ld bc,6
        ldir
        ret

GNEXT:  ld hl,SEED
        ld de,SSEED
        ld bc,6
        ldir                    ; DE = SYSX: the record follows SSEED
        ld hl,(SEED+2)          ; L = s1 lo, H = s1 hi
        ld a,h
        ld (de),a               ; SYSX
        inc de
        ld a,(SEED+1)           ; s0 hi
        ld (de),a               ; SYSY
        inc de
        and 7
        ld b,a                  ; B = economy
        ld a,l
        rrca
        rrca
        rrca
        and 7
        ld (de),a               ; SGOV
        inc de
        ld c,a                  ; C = government
        cp 2
        jr nc,.e
        set 1,b                 ; anarchy, feudal: never rich
.e:     ld a,b
        ld (de),a               ; SECO
        inc de
        xor 7
        ld l,a
        ld a,h
        and 3
        add a,l
        ld l,a
        ld a,c
        inc a
        srl a                   ; (gov + 1) / 2
        add a,l
        ld (de),a               ; STECH
        inc de
        add a,a                 ; population = 4 tech + eco + gov + 1
        add a,a
        add a,b
        add a,c
        inc a
        ld (de),a               ; SPOP
        inc de
        ld a,(SEED)             ; s0 lo bit 6: four name pairs, else three
        and 64
        ld b,3
        jr z,.k
        inc b
.k:     ex de,hl                ; HL = SNAME
.n:     ld a,(SEED+5)           ; pair = s2 hi & 31 (0 = none), then twist
        and 31
        jr z,.s
        add a,64
        ld (hl),a
        inc hl
.s:     push hl
        push bc
        call TWIST
        pop bc
        pop hl
        djnz .n
        ld (hl),TEND
        ld a,(SSEED)
        and 64
        ret nz                  ; short name: fourth twist still due
TWIST:  ld hl,(SEED)
        ld de,(SEED+2)
        add hl,de
        ld bc,(SEED+4)
        add hl,bc
        ld (SEED),de
        ld (SEED+2),bc
        ld (SEED+4),hl
        ret

;---- screens ------------------------------------------------------------------
CHART:  ld hl,SCHR              ; charts print in the 4x5 font
        ld (TCHR+1),hl
        xor a
        ld (SCPX),a
        ld a,TK_SRC
        call SCRN               ; title from the top left (TXAT: SCL)
        ld hl,CLIST
        ld (CLP),hl
        call GFIRST             ; pass 1: stars, and a list of them
        xor a
.sys:   push af
        call GNEXT
        ld hl,CURX
        ld a,(SYSX)
        sub (hl)
        ld d,a                  ; D = dx (low byte)
        rra                     ; dx/2, the borrow as its sign
        add a,16
        cp 32
        jr nc,.nx               ; dx in -32..31
        inc hl
        ld a,(SYSY)
        sub (hl)
        ld e,a
        rra
        add a,12
        cp 23
        jr nc,.nx               ; dy in -24..21
        ld a,d                  ; x = CENX + 4 dx, y = CHCY + 2 dy
        add a,a
        add a,a
        add a,CENX
        ld b,a
        ld a,e
        add a,a
        add a,CHCY
        ld c,a
        ld hl,(CLP)             ; list entry: x, y, name (5 bytes)
        ld (hl),b
        inc hl
        ld (hl),c
        inc hl
        ex de,hl
        ld hl,SNAME
        push bc
        ld bc,5
        ldir
        ld (CLP),de
        pop bc
        ld d,b                  ; star: 2 x 2
        inc d
        push bc
        call HSPAN
        pop bc
        inc c
        ld d,b
        inc d
        call HSPAN
.nx:    pop af
        dec a
        jr nz,.sys
        ld hl,CLIST             ; pass 2: each name where the screen is
.p:     ld a,(CLP)              ; still empty
        cp l
        jr z,.end
        ld b,(hl)
        inc hl
        ld c,(hl)
        inc hl
        ld (CNP),hl
        ld d,0                  ; D = width in cells: 2 per pair (an "A?"
.w:     ld a,(hl)               ; pair is 1: never short)
        cp TEND
        jr z,.x
        inc d
        inc d
        inc hl
        jr .w
.x:     ld a,b                  ; B = first cell: after the star's (x/4),
        rrca                    ; or before it if that would pass cell 63
        rrca
        and 63
        ld e,a
        inc a
        ld b,a
        add a,d
        cp 65
        jr c,.y
        ld a,e
        sub d
        ld b,a
.y:     ld a,c                  ; top line y-2 (level with the star), else
        sub 2                   ; y+4 (below), else y-8 (above)
        call .try
        jr z,.nn
        ld a,c
        add a,4
        call .try
        jr z,.nn
        ld a,c
        sub 8
        call .try
.nn:    ld hl,(CNP)
        ld de,5
        add hl,de
        jr .p
.end:   ld hl,MCHR
        ld (TCHR+1),hl
        ret

; .try: A = top line t; Z and the name printed if cells B..B+D-1 are paper
; on lines t-1..t+5 (t in 11..106), else NZ.  Keeps BC, DE
.try:   cp 11
        jr c,.no
        cp 107
        jr nc,.no
        push bc
        push de
        push af
        ld c,a
        dec c
        ld a,b
        add a,a
        add a,a
        ld b,a
        ld (SCPX),a
        call ADDR               ; HL = line t-1, first cell's byte
        ld e,$F0                ; E = first cell's mask
        bit 2,b
        jr z,.m
        ld e,$0F
.m:     ld c,7
.fr:    push hl
        push de
        ld b,d
.fc:    ld a,(hl)
        xor BG
        and e
        jr nz,.busy
        ld a,e
        xor $FF                 ; next cell; $F0 again: next byte
        ld e,a
        jp p,.k
        inc hl
.k:     djnz .fc
        pop de
        pop hl
        ld a,l
        add a,32
        ld l,a
        jr nc,.c
        inc h
.c:     dec c
        jr nz,.fr
        pop af                  ; free: print from line t
        ld c,a
        ld b,0
        call ADDR
        ld (SCL),hl
        ld hl,(CNP)
        call TSTR
        xor a
        jr .ret
.busy:  pop de
        pop hl
        pop hl                  ; (AF)
.ret:   pop de
        pop bc
        ret
.no:    or 1
        ret

DATA:   call GSYS
        ld a,TK_DATA
SCRN:   push af
        ld c,0
        ld a,VIEWH
        call CLRLINES
        ld a,GM_INK
        call GMODE
        ld bc,9                 ; rule: x 0..255 on line 9
        ld d,255
        call HSPAN
        ld bc,0
        call TXAT
        pop af
        jr TPRINT

;---- text ---------------------------------------------------------------------
TXAT:   ld a,(DRAWBUF)
        add a,c
        ld h,a
        ld l,b
        ld (TXCUR),hl
        ld (SCL),hl             ; (4x5 font: x 0 on its first line if B = 0)
        xor a
        ld (TXOFF),a
TRET:   ret

CECO:   ld a,(SECO)
        add a,TK_ECO
        jr TPRINT

CGOV:   ld a,(SGOV)
        add a,TK_GOV
        jr TPRINT

CSPEC:  ld a,(SSEED+4)          ; s2 lo bit 7: alien species (TT25)
        rla
        ld a,TK_HUM
        jr nc,TPRINT
        ld a,(SSEED+5)
        rrca
        rrca
        and 7
        ld bc,3*256+TK_ADJ1     ; size if (s2 hi >> 2) & 7 < 3
        call .o
        ld a,(SSEED+5)
        rlca
        rlca
        rlca
        and 7
        ld bc,6*256+TK_ADJ2     ; colour if s2 hi >> 5 < 6
        call .o
        ld a,(SSEED+1)
        ld hl,SSEED+3
        xor (hl)
        and 7
        push af
        ld bc,6*256+TK_ADJ3     ; look if (s0 hi ^ s1 hi) & 7 < 6
        call .o
        pop bc
        ld a,(SSEED+5)
        and 3
        add a,b
        and 7
        add a,TK_SPC
        jp TPRINT
.o:     cp b
        ret nc
        add a,c
        jp TPRINT

TPRINT: cp 64
        jr c,TCHR
        cp 96
        jr c,TPAIR
        sub 128
        jr c,TCTL
        add a,a                 ; token A: its address from TOKIX
        ld l,a
        ld h,TOKIX>>8
        ld a,(hl)
        inc l
        ld h,(hl)
        ld l,a
TSTR:   ld a,(hl)
        cp TEND
        ret z
        push hl
        call TPRINT
        pop hl
        inc hl
        jr TSTR

TPAIR:  add a,a
        ld e,a
        ld d,0
        ld hl,PAIRS-128
        add hl,de
        ld a,(hl)
        inc hl
        push hl
        call TCHR
        pop hl
        ld a,(hl)               ; second ("A?": TEND, prints nothing)
        jr TPRINT

TCHR:   jp MCHR                 ; SMC: MCHR (text screens) or SCHR (charts)

TNL:    ld hl,(TXCUR)
        inc h
        ld l,0
        ld (TXCUR),hl
        ret

TCTL:   add a,a                 ; A = byte - 128 (-32..-1): entry 2*(byte-96)
        ld e,a
        ld d,0
        ld hl,CTAB-192
        add hl,de
        ld a,(hl)
        inc hl
        ld h,(hl)
        ld l,a
        jp (hl)

CTAB:   dw TRET,TNL,CNAME,CDIST,CECO,CGOV,CTECH,CPOP,CSPEC,CPROD,CRAD,CNL2
        ASSERT CC_END == 96 && CC_RAD == 106 && CC_NL2 == 107

CNL2:   call TNL                ; new line, then 2 lines lower (MCHR rows
        ld hl,TXOFF             ; 10 apart: data screen)
        ld a,(hl)
        add a,64
        ld (hl),a
        ret nc
        ld hl,TXCUR+1
        inc (hl)
        ret

CNAME:  ld hl,SNAME
        jr TSTR

CTECH:  ld hl,(STECH)
        inc l
        ld h,0
        jr TNUM
CPOP:   ld hl,(SPOP)
        ld h,0
        jr TNUMD

CRAD:   ld a,(SSEED+5)          ; radius = 256 ((s2 hi & 15) + 11) + x
        and 15
        add a,11
        ld h,a
        ld a,(SYSX)
        ld l,a
        jr TNUM

CPROD:  ld a,(SECO)             ; (eco^7 + 3)(gov + 4) pop 8
        xor 7
        add a,3
        ld b,a
        ld a,(SGOV)
        add a,4
        ld c,a
        call MULS
        ld b,l
        ld a,(SPOP)
        ld c,a
        call MULS
        add hl,hl
        add hl,hl
        add hl,hl
        jr TNUM

CDIST:  call GDIST           ; falls into TNUMD
TNUMD:  ld a,$FF                ; HL/10 "." HL%10: chars pushed last first
        push af
        ld c,10
        call DIV16
        add a,28
        push af
        ld a,27                 ; "."
        push af
        jr TNUM.d
TNUM:   ld a,$FF                ; $FF marks the end
        push af
.d:     ld c,10
        call DIV16
        add a,28                ; "0" = 28
        push af
        ld a,h
        or l
        jr nz,.d
.p:     pop af
        inc a
        ret z
        dec a
        call TCHR
        jr .p


GDIST:  ld hl,CURX              ; 4 sqrt(dx^2 + (dy/2)^2) in 0.1 LY (Elite)
        ld a,(SYSX)
        sub (hl)
        jr nc,.x
        neg
.x:     ld e,a
        ld d,0
        ld b,d
        ld c,a
        call MUL1616            ; HL = dx^2
        push hl
        ld hl,CURY
        ld a,(SYSY)
        sub (hl)
        jr nc,.y
        neg
.y:     srl a
        ld b,a
        ld c,a
        call MULS
        pop de
        add hl,de
        jr nc,.s
        ld h,$FF                ; overflow: high byte $FF, as Elite
.s:     call SQRT
        ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        ret

; MCHR: A = char 0..63 in the MSX 6x8 font at column L of TXCUR (x =
; MX0 + 6 col) on text row page H
MCHR:   ld hl,TXCUR
        or a
        jr z,.n                 ; space
        call GLYPH
        add hl,hl               ; x 7 rows
        sbc hl,de
        ld de,FMSX
        add hl,de
        ex de,hl
        ld hl,(TXCUR)
        ld a,(TXOFF)            ; line start: row page + TXOFF lines
        ld c,l
        ld l,a
        ld a,c
        add a,a
        add a,c
        add a,a
        add a,MX0
        ld b,7
        call DRAWG
        ld hl,TXCUR
.n:     inc (hl)
        ret

; SCHR: A = char in the 4x5 font at pixel SCPX of the line starting at SCL
SCHR:   ld hl,SCPX
        or a
        jr z,.n
        call GLYPH
        add hl,de               ; x 5 rows
        ld de,FSML
        add hl,de
        ex de,hl
        ld hl,(SCL)
        ld a,(SCPX)
        ld b,5
        call DRAWG
        ld hl,SCPX
.n:     ld a,(hl)
        add a,4
        ld (hl),a
        ret

; DRAWG: EOR B rows of the glyph at DE (pixels from bit 7) at pixel A of
; the line starting at HL, shifted 0..7 across two bytes.  (At the last
; byte of a line the spill is always 0: harmless.)
DRAWG:  ld c,a
        and 7
        inc a
        ld (.sh+1),a
        ld a,c
        rrca
        rrca
        rrca
        and 31
        add a,l
        ld l,a
.r:     push bc
        ld a,(de)
        inc de
        ld c,0
.sh:    ld b,1                  ; SMC: shift + 1
        jr .t
.s:     srl a
        rr c
.t:     djnz .s
        xor (hl)
        ld (hl),a
        inc hl
        ld a,c
        xor (hl)
        ld (hl),a
        ld bc,31
        add hl,bc
        pop bc
        djnz .r
        ret

; GLYPH: A = char -> DE = glyph number, HL = 4 x it
GLYPH:  sub GF0
        ld e,a
        ld d,0
        ld hl,GIDX
        add hl,de
        ld e,(hl)
        ld l,e
        ld h,d
        add hl,hl
        add hl,hl
        ret

GSEED:  dw $5A4A,$0248,$B753    ; galaxy seeds (1; phase 2 rotates them)

GALAXY_END:
