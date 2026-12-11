;=============================================================================
; intro.asm - X5: the title program, build/intro.p (-DBUILD_INTRO), loaded
; before the game.  One screen: a ringed planet, a Cobra spinning beside
; it, the title ELITE81 and PRESS ANY KEY; a key (after all keys are up)
; loads the game, ELITE81.  Not part of the game; not size-checked.
;
; Picture (PICTURE, drawn once into buffer A, ink): stars from a table; the
; planet's outline, equator and four rings, each an ellipse about the planet's
; centre, point(t) = ((P cos t + Q sin t) / 128, (R cos t + S sin t) / 128)
; for t = 0..255 (256 LINEs); the rings and equator tilted by -0.24 rad and
; seen from 0.24 above their plane.  On the far half (sin t < 0) a point
; inside the planet's disc is hidden, and so is every segment touching one:
; the far side of the rings and the equator pass behind the planet.  Text in
; the 4x5 font (FSML), scaled: title in 3x3 blocks on a 4-pixel grid.
; The picture is then copied to buffer B and to BGBUF ($6E00, below $8000 at
; run time; the .P ends well before it).
;
; Layout B (-DINTRO_B -> build/intro_b.p; the user's friend's drawing,
; docs/ref/intro_b.jpg): the ship spinning at the top, smaller than drawn so
; it has room; PRESS ANY KEY between two lines; the title ELITE '81 as a
; bitmap from the drawing (tools/mkintro.py -> introb.asm); the planet's upper
; edge as a wide arc (ARC: y = IAY - sqrt(IAR^2 - dx^2) column by column);
; the credits line in the 4x5 font (capitals only).
;
; Ship (as demo.asm's STEP, its ORIENT and ADVANCE reused): yaw and pitch
; from the TV frames, fixed distance, double buffered; every NTURNS turns of
; yaw the next ship (SEQ: Cobra, Viper, Sidewinder, Coriolis, again), its
; place scaled by its radius so all look the same size; each buffer's old box
; is restored from BGBUF (RESTBOX), not cleared, so the planet is untouched.
;
; Loading: FAST (as F13's save), ERR_SP -> INTRO (an error, e.g. BREAK while
; the tape is searched, comes back to the title), START ($4082) as the return
; address: what the ROM returns to once the game is in, i.e. the game's own
; start (its autorun runs the same code).  ZXpand overlay ROM present (F13's
; test: API_FILEOP's byte not the internal ROM's 0): its API, file op 0 =
; load, "ELITE81" (ELITE81.P on the card), returning through ROM SLOW/FAST
; (display back on).  Else the ROM's LOAD command ($0340) as BASIC's
; LOAD "ELITE81" runs it: CH_ADD at the quoted name (NAME scans it), FLAGS
; run time; the ROM's LOAD/SAVE ends through SLOW/FAST's RET to START.
;
; Entry points
;   INTRO    program start (never returns)
;   ISTEP    one ship update into DRAWBUF (harness-callable).  Clobbers all
;   PICTURE  the background into DRAWBUF (harness-callable).   Clobbers all
;   RESTBOX  copy bytes x B..D (pixels), lines C..E from BGBUF to DRAWBUF.
;            Clobbers A, BC, DE, HL
;=============================================================================

        IFNDEF INTRO_B
IPX       equ 92                ; layout A: planet centre and radius (screen)
IPY       equ 84
IPR       equ 34
ZSHIP     equ 420               ; ship: fixed distance, position
XSHIP     equ 135               ; (centre near x 211, y 69; F4: 256 x / z;
YSHIP     equ -22               ; spinning, it stays in x 175..250, y 34..105)
        ELSE
IAX       equ 128               ; layout B (the friend's drawing): planet's
IAY       equ 195               ; centre and radius, top at y 60
IAR       equ 135
TITX      equ 32                ; title bitmap (introb.asm) at byte x 32,
TITY      equ 94                ; lines 94..118
PAKY      equ 76                ; PRESS ANY KEY
CRY       equ 136               ; credits line
ZSHIP     equ 560               ; ship above the planet, centre near (128, 32):
XSHIP     equ 0                 ; it stays in y 7..57 (smaller and higher than
YSHIP     equ 52                ; in the drawing: room to spin)
        ENDIF
BGBUF     equ $8000-NLINES*32   ; background copy, $6E00 (run time only)
SV_FLAGS  equ $4001
SV_ERRSP  equ $4002
SV_CHADD  equ $4016
SV_LASTK  equ $4025             ; ROM keyboard (each frame): $FFFF = no key
ROM_LOAD  equ $0340             ; LOAD command, before NAME
ROM_SLOWF equ $0207
API_FILEOP equ $1FF8            ; ZXpand: DE = name (HBT), A = 0 load

INTRO_START:

INTRO:  di
        ld sp,STACKTOP
        call MKSQ               ; squares, sine, 4x5 font
        call MKRECIP
        ld a,SCREEN>>8
        ld (DRAWBUF),a
        call CLRALL
        call PICTURE
        ld hl,SCREEN            ; A -> background copy, A -> B
        ld de,BGBUF
        ld bc,NLINES*32
        ldir
        ld hl,SCREEN
        ld de,SCREEN_B
        ld bc,NLINES*32
        ldir
        ld hl,SEQ               ; the first ship, NTURNS turns each
        ld (SQP),hl
        ld a,NTURNS
        ld (TURNS),a
        ld a,(YAW+1)
        ld (YLAST),a
        ld hl,$FFFF             ; nothing drawn in either buffer yet
        ld (BOXA+2),hl
        ld (BOXB+2),hl
        ld a,SCREEN_B>>8        ; A shown, draw into B
        ld (DRAWBUF),a
        ld a,(SV_FRAMES)
        ld (LASTFR),a
        xor a
        ld (KST),a
        call DISPON
.loop:  call ADVANCE
        call ISTEP
        call FLIP
        ld hl,(SV_LASTK)        ; a key once all keys have been up
        inc hl
        ld a,h
        or l
        ld hl,KST
        jr nz,.key
        ld (hl),1
        jr .loop
.key:   bit 0,(hl)
        jr z,.loop

GOLOAD: ld sp,STACKTOP
        ld hl,INTRO             ; ROM error: back to the title
        push hl
        ld (SV_ERRSP),sp
        ld hl,START             ; the ROM returns here once the game is in
        push hl
.fast:  halt                    ; FAST (ROM SET-FAST): sync to an NMI, then
        out ($FD),a             ; NMIs off
        ld (iy+$3B),$40         ; CDFLAG: FAST, SLOW wanted
        ld a,(API_FILEOP)       ; ZXpand overlay ROM?
        or a
        jr z,.tape
        ld hl,ROM_SLOWF         ; then the display back on, then START
        push hl
        ld de,LDNAME+1          ; "ELITE81" (HBT)
        xor a                   ; 0 = load
        jp API_FILEOP
.tape:  ld hl,LDNAME            ; LOAD "ELITE81"
        ld (SV_CHADD),hl
        set 7,(iy+SV_FLAGS-$4000)   ; run time
        jp ROM_LOAD

; "ELITE81" with its quotes, as a BASIC line holds it ($0B quote, $76 end);
; last letter +128 (NAME marks it so anyway; the API wants it)
LDNAME  db 11,'E'-27,'L'-27,'I'-27,'T'-27,'E'-27,'8'-20,'1'-20+128,11,$76

ISTEP:  ld a,(YAW+1)            ; a full turn of yaw (YAW only grows)?
        ld hl,YLAST
        cp (hl)
        ld (hl),a
        jr nc,.s
        ld hl,TURNS
        dec (hl)
        jr nz,.s
        ld (hl),NTURNS          ; NTURNS turns: the next ship
        ld hl,(SQP)
        ld de,7
        add hl,de
        ld a,(hl)
        inc a
        jr nz,.n
        ld hl,SEQ
.n:     ld (SQP),hl
.s:     call ORIENT             ; demo.asm: axes from YAW, PITCH
        ld hl,(SQP)             ; type, then x, y, z (24-bit from words):
        ld a,(hl)               ; fixed (not demo's drift), scaled by the
        ld (SHIP+S_TYPE),a      ; ship's radius so each looks the same size
        inc hl
        ld de,SHIP+S_X
        call .w
        ld de,SHIP+S_Y
        call .w
        ld de,SHIP+S_Z
        call .w
        ld a,(DRAWBUF)          ; this buffer's box from two updates ago
        cp SCREEN>>8
        ld hl,BOXA
        jr z,.a
        ld hl,BOXB
.a:     push hl
        ld b,(hl)
        inc hl
        ld d,(hl)
        inc hl
        ld c,(hl)
        inc hl
        ld e,(hl)
        ld a,c
        inc a
        call nz,RESTBOX         ; miny = $FF: empty
        pop de
        ld hl,SHIP
        jp DRAWSHIP
.w:     ld a,(hl)               ; (DE) = 24-bit from the word at HL
        ld (de),a
        inc hl
        inc de
        ld a,(hl)
        ld (de),a
        inc hl
        inc de
        rla
        sbc a,a
        ld (de),a
        ret

; the ships in turn: type, x, y, z words (the Cobra's place scaled by r / 57)
        MACRO SHIPQ t, r
        db t
        dw (XSHIP*r/57)&$FFFF, (YSHIP*r/57)&$FFFF, ZSHIP*r/57
        ENDM
SEQ:    SHIPQ T_COBRA, 57
        SHIPQ T_VIPER, 30
        SHIPQ T_SIDEW, SIDR
        SHIPQ T_CORIOLIS, 88
        db $FF
NTURNS  equ 3                   ; turns of yaw each (about 6 s a turn)
        IFDEF INTRO_B
SIDR    equ 24                  ; the Sidewinder looks small at its radius:
        ELSE                    ; nearer in B (A's corner has no room)
SIDR    equ 30
        ENDIF

RESTBOX:
        call ADDR               ; HL = top-left byte in DRAWBUF
        ld a,e
        sub c
        inc a
        ld (.n+1),a             ; SMC: rows
        ld a,d
        rrca
        rrca
        rrca
        and 31
        inc a
        ld d,a
        ld a,l
        and 31
        neg
        add a,d                 ; bytes = last+1 - first
        ld (.w+1),a             ; SMC
.r:     ld a,(DRAWBUF)
        ld d,a
        ld a,h
        sub d
        add a,BGBUF>>8
        ld d,a
        ld e,l
        ex de,hl                ; HL = BGBUF's byte, DE = DRAWBUF's
        push de
.w:     ld bc,0                 ; SMC
        ldir
        pop hl
        ld de,32
        add hl,de
.n:     ld a,0                  ; SMC
        dec a
        ld (.n+1),a
        jr nz,.r
        ret
        ASSERT (BGBUF & $FF) == 0

;---- the picture ---------------------------------------------------------------
        IFNDEF INTRO_B
PICTURE:
        ld hl,STARS
        ld b,NSTARS
.s:     push bc
        ld b,(hl)
        inc hl
        ld c,(hl)
        inc hl
        push hl
        call PLOT
        pop hl
        pop bc
        djnz .s
        ld hl,ELLS
        ld b,NELLS
.e:     push bc
        call ELL
        pop bc
        djnz .e
        ld hl,TTL               ; title: 3x3 blocks, 4-pixel grid
        ld bc,4*256+3
        ld (TS),bc
        ld bc,(128-27*4/2)*256+4
        call TEXT
        ld hl,PAK               ; PRESS ANY KEY: 1x1
        ld bc,1*256+1
        ld (TS),bc
        ld bc,(128-51/2)*256+NLINES-9
        ; (falls into TEXT)

        ELSE
; Layout B (the user's friend's drawing): the title bitmap, the planet's
; upper edge (ARC), PRESS ANY KEY between two lines, the credits line
PICTURE:
        ld hl,TITBMP            ; title: copied over the paper
        ld c,TITY
.t:     push hl
        ld b,TITX
        call ADDR
        pop de
        ld b,TITW
.tb:    ld a,(de)
        xor BG
        ld (hl),a
        inc de
        inc l
        djnz .tb
        ex de,hl
        inc c
        ld a,c
        cp TITY+TITH
        jr nz,.t
        call ARC
        ld bc,74*256+PAKY+2     ; lines either side of PRESS ANY KEY
        ld d,96
        call HSPAN
        ld bc,160*256+PAKY+2
        ld d,182
        call HSPAN
        ld bc,1*256+1           ; 1x1 from here
        ld (TS),bc
        ld hl,CRL
        ld bc,14*256+CRY
        call TEXT
        ld hl,CRR
        ld bc,(243-25*4)*256+CRY
        call TEXT
        ld hl,PAK
        ld bc,(128-51/2)*256+PAKY
        jp TEXT

; ARC: the planet's upper edge, y = IAY - sqrt(IAR^2 - dx^2) for x = 0..255
; (IAR wider than the screen), joined column to column where both ends are
; on screen
ARC:    xor a
        ld (AXC),a
        ld a,255
        ld (AYP),a
.l:     ld a,(AXC)
        sub IAX
        ld b,a
        ld c,a
        call MULS               ; dx^2
        ex de,hl
        ld hl,IAR*IAR
        or a
        sbc hl,de               ; n
        push hl
        call SQRT               ; s = floor(sqrt n)
        pop hl
        ld e,a
        ld d,0
        add hl,de
        call SQRT               ; floor(sqrt(n + s)) = sqrt n rounded
        ld b,a
        ld a,IAY
        sub b
        ld e,a                  ; y
        ld hl,AYP
        ld c,(hl)               ; previous y
        ld (hl),a
        cp NLINES
        jr nc,.n
        ld a,c
        cp NLINES
        jr nc,.n
        ld a,(AXC)
        ld d,a
        dec a
        ld b,a
        call LINE
.n:     ld hl,AXC
        inc (hl)
        jr nz,.l                ; to x = 255
        ret
        ASSERT IAX == 128 && IAR >= 128 && IAR < 182 && IAY-IAR >= 0 && IAY < 256

AXC     db 0
AYP     db 0
; "32K LITE VERSION 1.01", "PROGRAMMED BY IAN WELLOCK" (4x5 font: capitals)
CRL     db '3'-20,'2'-20,'K'-27,0,'L'-27,'I'-27,'T'-27,'E'-27,0
        db 'V'-27,'E'-27,'R'-27,'S'-27,'I'-27,'O'-27,'N'-27,0,'1'-20,27,'0'-20,'1'-20,$FF
CRR     db 'P'-27,'R'-27,'O'-27,'G'-27,'R'-27,'A'-27,'M'-27,'M'-27,'E'-27,'D'-27,0
        db 'B'-27,'Y'-27,0,'I'-27,'A'-27,'N'-27,0
        db 'W'-27,'E'-27,'L'-27,'L'-27,'O'-27,'C'-27,'K'-27,$FF
        INCLUDE "introb.asm"
        ENDIF

; TEXT: string at HL (ZX81 codes, $FF ends) in the 4x5 font from pixel B,
; line C, each font pixel a TB x TB block on a TS grid (TS, TB variables)
TEXT:   ld (TX),bc
.c:     ld a,(hl)
        inc hl
        cp $FF
        ret z
        push hl
        or a
        jr z,.adv               ; space
        sub GF0                 ; HL = FSML + 5 (A - GF0)
        ld l,a
        add a,a
        add a,a
        add a,l
        ld l,a
        ld h,FSML>>8
        ld a,(TY)
        ld (GY),a
        ld b,5
.row:   push bc
        ld e,(hl)               ; bits 7-5
        inc hl
        push hl
        ld a,(TX+1)
        ld (GX),a
        ld b,3
.bit:   push bc
        sla e
        push de
        call c,BLOCK
        pop de
        ld a,(TS+1)
        ld hl,GX
        add a,(hl)
        ld (hl),a
        pop bc
        djnz .bit
        ld a,(TS+1)
        ld hl,GY
        add a,(hl)
        ld (hl),a
        pop hl
        pop bc
        djnz .row
.adv:   ld a,(TS+1)             ; next character: 4 grid steps
        add a,a
        add a,a
        ld hl,TX+1
        add a,(hl)
        ld (hl),a
        pop hl
        jr .c

BLOCK:  ld a,(GY)               ; TB lines of TB pixels at GX, GY
        ld c,a
        ld a,(TS)
.l:     push af
        push bc
        ld a,(GX)
        ld b,a
        ld a,(TS)
        dec a
        add a,b
        ld d,a
        call HSPAN
        pop bc
        inc c
        pop af
        dec a
        jr nz,.l
        ret

        IFNDEF INTRO_B
; ELL: draw the ellipse record at HL (P, Q, R, S, hide); HL -> next record
ELL:    ld de,EP
        ld bc,5
        ldir
        push hl
        xor a
        ld (ET),a
        call EPT
        sbc a,a
        ld (EPV),a              ; $FF = previous point hidden
        ld hl,(EXN)
        ld (EXP),hl
.l:     ld hl,ET
        inc (hl)
        call EPT
        sbc a,a
        ld hl,EPV
        ld c,(hl)
        ld (hl),a
        or c
        jr nz,.n                ; an end hidden: no segment
        ld hl,(EXP)
        ld b,l
        ld c,h
        ld hl,(EXN)
        ld d,l
        ld e,h
        call LINE
.n:     ld hl,(EXN)
        ld (EXP),hl
        ld a,(ET)
        or a
        jr nz,.l                ; to t = 256 = 0
        pop hl
        ret

; EPT: point at angle ET -> EXN (x), EXN+1 (y); Carry = hidden
EPT:    ld a,(ET)
        call COS
        ld (ECS),a
        ld a,(ET)
        call SIN
        ld (ESN),a
        ld hl,(EP)              ; P, Q
        ld de,EDX
        call .ax
        ld hl,(EP+2)            ; R, S
        ld de,EDY
        call .ax
        ld a,(EDX)
        add a,IPX
        ld l,a
        ld a,(EDY)
        add a,IPY
        ld h,a
        ld (EXN),hl
        ld a,(EHIDE)            ; far half inside the disc?
        or a
        ret z                   ; (NC)
        ld a,(ESN)
        or a
        ret p                   ; (NC)
        ld a,(EDX)
        ld b,a
        ld c,a
        call MULS
        push hl
        ld a,(EDY)
        ld b,a
        ld c,a
        call MULS
        pop de
        add hl,de
        ld de,IPR*IPR
        or a
        sbc hl,de               ; C = inside
        ret
.ax:    push de                 ; (DE) = (L cos + H sin) / 128, rounded
        ld b,l
        ld c,h
        push bc
        ld a,(ECS)
        ld c,a
        call MULS
        pop bc
        push hl
        ld b,c
        ld a,(ESN)
        ld c,a
        call MULS
        pop de
        add hl,de               ; |a| <= 127: |HL| <= 16,129
        ld de,64
        add hl,de
        add hl,hl
        pop de
        ld a,h
        ld (de),a
        ret

; P, Q, R, S for an ellipse of semi-axes a, 0.24a tilted by -0.24 rad
; (cos 0.9713, sin -0.2377); hide = 1: far half hidden inside the disc
        MACRO RING a
        db (a*9713+5000)/10000, (a*571+5000)/10000
        db -((a*2377+5000)/10000), (a*2331+5000)/10000, 1
        ENDM
ELLS:   db IPR,0,0,IPR,0        ; outline
        RING IPR                ; equator
        RING 54                 ; rings
        RING 60
        RING 68
        RING 80
NELLS   equ ($-ELLS)/5

; stars: x, y (fixed; clear of the planet, the rings and the text)
STARS:  db 232,86, 196,122, 8,40, 0,81, 147,91, 119,114, 125,114, 221,89
        db 50,41, 115,48, 58,47, 152,97, 88,34, 199,61, 18,89, 7,58
        db 189,116, 215,78, 241,48, 180,73, 9,120, 171,48, 140,103, 129,110
        db 21,42, 38,62, 109,41, 228,43, 36,60, 204,79, 184,54, 170,88
        db 196,78, 221,31, 34,39, 189,54, 233,33, 214,61, 224,120, 88,125
NSTARS  equ ($-STARS)/2

TTL     db 'E'-27,'L'-27,'I'-27,'T'-27,'E'-27,'8'-20,'1'-20,$FF
        ENDIF
PAK     db 'P'-27,'R'-27,'E'-27,'S'-27,'S'-27,0,'A'-27,'N'-27,'Y'-27,0
        db 'K'-27,'E'-27,'Y'-27,$FF

KEYFR:  ret                     ; display.asm's VSHOOK hook: keys come from
                                ; the ROM's LAST_K here

KST     db 0                    ; 1 = all keys have been up
SQP     dw SEQ                  ; ship now (SEQ entry)
TURNS   db 0                    ; turns left for it
YLAST   db 0                    ; YAW's high byte last update
TS      db 0                    ; TEXT: block size TB, then grid TS
        db 0
TX      db 0                    ; line, then pixel
TY      equ TX
        db 0
GX      db 0
GY      db 0
EP      ds 4                    ; ELL: P, Q, R, S, hide
EHIDE   db 0
ET      db 0
ECS     db 0
ESN     db 0
EDX     db 0
EDY     db 0
EXN     dw 0                    ; this point x, y
EXP     dw 0                    ; previous
EPV     db 0

INTRO_END:
