;=============================================================================
; galaxy.asm - F9: galaxy generation and token text
;
; Galaxy 1 from Elite's seeds: each system is 4 twists of three 16-bit seeds
; (s0 s1 s2 -> s1 s2 s0+s1+s2), data and name from the seeds as in Elite
; (TT24, cpl, TT25).  Text is tokenised (src/text.asm, tools/mktext.py):
; TPRINT prints one token byte, recursively.  Screens draw into DRAWBUF's
; view (lines 0..VIEWH-1); text rows are 8 lines, 32 columns.
;
; Entry points                                              Clobbers
;   GINIT    galaxy 1, current system Lave (7)               all but IX,IY
;   SETCUR   A = system: make it current (CURSYS, CURX, CURY) and GSYS it
;   GSYS     A = system 0..255 -> SYS (SYSX..SNAME, SSEED)    all but IX,IY
;   GFIRST   start a walk over the galaxy: SEED = GSEED       BC,DE,HL
;   GNEXT    next system of the walk -> SYS                   all but IX,IY
;   GDIST    HL = distance current -> SYS in 0.1 LY (Elite)  all but IX,IY
;   CHART    short-range chart round the current system     all but IX,IY
;   DATA     A = system: its data screen (distance from current)  all
;   SCRN     A = token: clear the view, rule, print the token from row 0
;   TXAT     B = column, C = text row: text cursor TXCUR        A,HL
;   TPRINT   A = token byte (char, pair, control, token) at TXCUR, which
;            advances; lines are <= 32 characters (no wrap)  all but IX,IY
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
CMAP    equ GALWS+35            ; chart: first, last name column per text row (14 x 2)
GALWSZ  equ 63
        ASSERT (CMAP & $FF) + 28 <= $100

CHCY    equ 64                  ; chart centre line (x: CENX)

GALAXY_START:

GINIT:  ld a,7                  ; Lave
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
CHART:  ld a,TK_SRC
        call SCRN
        ld hl,CMAP              ; per text row the columns its names use,
        ld b,14                 ; first..last: none yet (32..0)
.z:     ld (hl),32
        inc hl
        ld (hl),0
        inc hl
        djnz .z
        call GFIRST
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
        jp nc,.nx               ; dx in -32..31
        inc hl
        ld a,(SYSY)
        sub (hl)
        ld e,a
        rra
        add a,10
        cp 20
        jr nc,.nx               ; dy in -20..19 (rows 3..12: above >= 2)
        ld a,d                  ; x = CENX + 4 dx, y = CHCY + 2 dy
        add a,a
        add a,a
        add a,CENX
        ld b,a
        ld a,e
        add a,a
        add a,CHCY
        ld c,a
        push bc                 ; star: 2 x 2
        ld d,b
        inc d
        push bc
        call HSPAN
        pop bc
        inc c
        ld d,b
        inc d
        call HSPAN
        pop bc
        ld a,b                  ; E = the star's column
        rrca
        rrca
        rrca
        and 31
        ld e,a
        ld d,0                  ; D = width: 2 per pair (an "A?" pair is
        ld hl,SNAME             ; 1: the estimate is never short)
.l:     ld a,(hl)
        cp TEND
        jr z,.w
        inc d
        inc d
        inc hl
        jr .l
.w:     ld a,e                  ; columns E+1..E+D, or if that passes
        add a,d                 ; column 31, E-D..E-1 (ending by the star)
        ld b,e
        inc b
        cp 32
        jr c,.k
        ld a,e
        sub d
        ld b,a
        ld a,e
        dec a
.k:     ld d,a                  ; B..D
.e:     ld a,c                  ; row y/8 (3..12), else below, else above,
        rrca                    ; wherever columns B..D are still free
        rrca
        rrca
        and 31
        add a,a
        add a,CMAP&255
        ld l,a
        ld h,CMAP>>8
        call .fit
        jr c,.r
        inc hl
        inc hl
        call .fit
        jr c,.r
        dec hl
        dec hl
        dec hl
        dec hl
        call .fit
        jr nc,.nx
.r:     ld a,b                  ; row's span takes in B..D
        cp (hl)
        jr nc,.r1
        ld (hl),a
.r1:    inc hl
        ld a,d
        cp (hl)
        jr c,.r2
        ld (hl),a
.r2:    dec hl
        ld a,l
        sub CMAP&255
        rra
        ld c,a
        call TXAT
        ld hl,SNAME
        call TSTR
.nx:    pop af
        dec a
        jp nz,.sys
        ret
.fit:   ld a,d                  ; Carry if B..D is clear of the row's span:
        cp (hl)                 ; D < first
        ret c
        inc hl                  ; or last < B
        ld a,(hl)
        dec hl
        cp b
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
        ld hl,TOKTAB            ; token A: skip A TENDs
        jr z,TSTR
        ld e,a
        ld a,TEND
        ld bc,0
.f:     cpir
        dec e
        jr nz,.f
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

TCHR:   ld hl,(TXCUR)          ; (a full 32-column line is fine before TNL)
        call PCHAR
        ld (TXCUR),hl
        ret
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

CTAB:   dw TRET,TNL,CNAME,CDIST,CECO,CGOV,CTECH,CPOP,CSPEC,CPROD,CRAD
        ASSERT CC_END == 96 && CC_RAD == 106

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

GSEED:  dw $5A4A,$0248,$B753    ; galaxy seeds (1; phase 2 rotates them)

GALAXY_END:
