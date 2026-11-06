;=============================================================================
; ELITE81 - Stage 1: rotating Cobra Mk III in a WRX view screen
; Target: ZX81 + ZXpand+ (32K), real hardware and EightyOne (WRX hi-res on)
;
; Build:  sjasmplus -DINVERT=0 cobra.asm   -> ELCOB_BW.P  (black on white)
;         sjasmplus -DINVERT=1 cobra.asm   -> ELCOB_WB.P  (white on black)
;
; Display : WRX hi-res (Wilf Rigter), 256 x 144 window, double buffered
; 3D      : Elite BBC Cobra Mk III blueprint (28 verts, 38 edges, 13 faces)
;           back-face culling, perspective projection, Bresenham lines
; Controls: Q/A/O/P or ZXpand+ joystick = rotate by hand
;           SPACE / M / fire = resume auto-spin (with an AY "ping")
;
; Register rules while WRX runs (ROM NMI display driver):
;   never touch IX (display vector), IY (=$4000), AF' (NMI line counter)
;   and keep interrupts disabled.
;=============================================================================

        IFNDEF INVERT
        DEFINE INVERT 0
        ENDIF

        IF INVERT
        OUTPUT "ELCOB_WB.P"
BG      equ $FF                 ; background byte (all ink = black)
MASK0   equ $7F                 ; inverted pixel mask, leftmost pixel
        ELSE
        OUTPUT "ELCOB_BW.P"
BG      equ $00
MASK0   equ $80
        ENDIF

; ---- ROM / system variables ------------------------------------------------
SV_FRAMES equ $4034
SV_MARGIN equ $4028
ROM_DISP1 equ $0220             ; push regs, VSYNC, keyboard, FRAMES, top margin
ROM_D3BOT equ $029B             ; inside DISPLAY-3: start bottom margin (Z=0)
ROM_POPRT equ $02A4             ; pop HL,DE,BC,AF and return to user code

; ---- fixed RAM map (all below $8000, 16K-compatible) -----------------------
WORK    equ $5900               ; small page-aligned arrays (runtime only)
VIS     equ WORK+$00            ; 16  face visible flags
NEED    equ WORK+$10            ; 32  vertex needed flags
PX      equ WORK+$30            ; 32  projected x
PY      equ WORK+$50            ; 32  projected y
EDLIST  equ WORK+$70            ; 2*38+1 visible edge list
STACKTOP equ WORK               ; machine stack grows down from $5900
SQLO    equ $5A00               ; quarter-square table, low bytes
SQHI    equ $5B00               ; quarter-square table, high bytes
BUF0    equ $5C00               ; 144*32 = $1200 bytes
BUF1    equ $6E00               ; ends at $7FFF
BUFSIZE equ 144*32

;=============================================================================
; .P file: system variables from $4009
;=============================================================================
        org $4009
        db 0                    ; VERSN
        dw 2                    ; E_PPC
        dw DFILE                ; D_FILE
        dw DFILE+1              ; DF_CC
        dw VARSA                ; VARS
        dw 0                    ; DEST
        dw ELINE                ; E_LINE
        dw ELINE-1              ; CH_ADD
        dw 0                    ; X_PTR
        dw ELINE+5              ; STKBOT
        dw ELINE+5              ; STKEND
        db 0                    ; BERG
        dw $405D                ; MEM
        db 0                    ; spare
        db 2                    ; DF_SZ
        dw 2                    ; S_TOP
        dw $FFFF                ; LAST_K
        db 0                    ; DEBOUNCE
        db 55                   ; MARGIN
        dw LINE2                ; NXTLIN (autorun line 2)
        dw 0                    ; OLDPPC
        db 0                    ; FLAGX
        dw 0                    ; STRLEN
        dw $0C8D                ; T_ADDR
        dw 0                    ; SEED
        dw $FFFF                ; FRAMES
        dw 0                    ; COORDS
        db $BC                  ; PR_CC
        dw $1821                ; S_POSN
        db $40                  ; CDFLAG (SLOW)
        ds 32,0                 ; PRBUFF
        db $76
        ds 30,0                 ; MEMBOT
        dw 0

;=============================================================================
; BASIC line 1: REM <machine code>
;=============================================================================
LINE1   db 0,1
        dw L1END-L1TXT
L1TXT   db $EA                  ; REM

        ASSERT $ == $4082
START:  jp INIT

;-----------------------------------------------------------------------------
; WRX display handler (entered by the ROM NMI routine via JP (IX))
; Timing copied from the proven Wilf Rigter / HRG_Tool driver: 207T per line
;-----------------------------------------------------------------------------
HR:     ld b,6                  ; left-edge delay
.w:     djnz .w
        ld hl,0                 ; fine tuning (do not change)
        nop
        dec b                   ; Z=0 for RET NZ in HRLINE
        ld hl,(SHOWBUF)
        ld de,32
        ld b,NLINES
.line:  ld a,h
        ld i,a
        ld a,l
        call HRLINE+$8000
        add hl,de
        dec b
        jp nz,.line
        ; bottom margin, then VSHOOK runs after it
        ld ix,VSHOOK
        ld a,(SV_MARGIN)
        add a,(192-NLINES)/2    ; window is centred: same total line count
        ld c,a
        and a                   ; Z=0 -> SLOW path in ROM
        jp ROM_D3BOT

VSHOOK: call ROM_DISP1          ; VSYNC, keyboard, FRAMES, top margin
        halt                    ; sync to an NMI so the next edit is safe
        ex af,af'               ; A' = NMI line counter (counts up to 0)
        sub (192-NLINES)/2      ; extra blank lines above the window
        ex af,af'
        ld ix,HR                ; next frame: our WRX handler again
        jp ROM_POPRT

HRLINE: ld r,a                  ; R = low byte of line address
        ds 32,0                 ; 32 "NOPs" -> 256 pixels from I:R
        ret nz                  ; (11T, keeps 207T per line)

;-----------------------------------------------------------------------------
; INIT
;-----------------------------------------------------------------------------
INIT:   di
        ld sp,STACKTOP
        call MKSQ
        ; clear both buffers
        ld hl,BUF0
        ld de,BUF0+1
        ld bc,2*BUFSIZE-1
        ld (hl),BG
        ldir
        ld hl,BUF0
        call DECOR
        ld hl,BUF1
        call DECOR
        call AYINIT
        ; keep FRAMES bit 15 set (avoids the ROM PAUSE path)
        ld hl,SV_FRAMES+1
        set 7,(hl)
        ld a,(SV_FRAMES)
        ld (LASTFR),a
        ; wait for a new frame (ROM is then in the top margin, IX=$0281)
        ld hl,SV_FRAMES
        ld a,(hl)
.sync:  cp (hl)
        jr z,.sync
        ld ix,HR                ; WRX on from the next display

;-----------------------------------------------------------------------------
; MAIN LOOP
;-----------------------------------------------------------------------------
MAIN:   call CONTROL
        call BUILDM
        call PATCHM
        call FACEVIS
        call EDGEPASS
        call XFORM
        ; clear old picture in the draw buffer
        call BOXPTR             ; HL -> box of DRAWBUF
        push hl
        call CLEARBOX
        call DRAWALL
        ; remember new box
        pop de
        ld hl,MINX
        ld bc,4
        ldir
        ; swap buffers
        ld hl,(DRAWBUF)
        ld (SHOWBUF),hl
        ld a,h
        xor (BUF0>>8)^(BUF1>>8)
        ld h,a
        ld (DRAWBUF),hl
        jp MAIN

BOXPTR: ld a,(DRAWBUF+1)
        cp BUF0>>8
        ld hl,BOXA
        ret z
        ld hl,BOXB
        ret

;-----------------------------------------------------------------------------
; CONTROL: input, auto-spin and angle update
;-----------------------------------------------------------------------------
CONTROL:
        ; elapsed TV frames since last time (FRAMES counts down)
        ld a,(SV_FRAMES)
        ld b,a
        ld a,(LASTFR)
        sub b
        ld c,a
        ld a,b
        ld (LASTFR),a
        ld a,c
        cp 9
        jr c,.e1
        ld a,8
.e1:    ld (ELAPSED),a

        call READIN             ; A = 000FRLDU (1 = active)
        ld c,a
        ld a,(LASTIN)
        cpl
        and c                   ; newly pressed
        ld b,a
        ld a,c
        ld (LASTIN),a
        bit 4,b
        jr z,.nofire
        ld a,1
        ld (AUTO),a
        push bc
        call ZAP
        pop bc
.nofire:
        ld a,c
        and $0F
        jr z,.nodir
        xor a
        ld (AUTO),a
        ; manual rotation
        bit 0,c
        jr z,.n0
        ld de,-MANSPD
        ld hl,PITCH
        call ADDANG
.n0:    bit 1,c
        jr z,.n1
        ld de,MANSPD
        ld hl,PITCH
        call ADDANG
.n1:    bit 2,c
        jr z,.n2
        ld de,-MANSPD
        ld hl,YAW
        call ADDANG
.n2:    bit 3,c
        ret z
        ld de,MANSPD
        ld hl,YAW
        jp ADDANG
.nodir: ld a,(AUTO)
        or a
        ret z
        ld de,YAWSPD
        ld hl,YAW
        call ADDANG
        ld de,PITSPD
        ld hl,PITCH
        jp ADDANG

MANSPD  equ $0200
YAWSPD  equ $00D0
PITSPD  equ $0058

; HL = angle word, DE = speed per frame, times (ELAPSED). Preserves C.
ADDANG: ld a,(ELAPSED)
        or a
        ret z
        ld b,a
        push hl
        ld a,(hl)
        inc hl
        ld h,(hl)
        ld l,a
.a:     add hl,de
        djnz .a
        ex de,hl
        pop hl
        ld (hl),e
        inc hl
        ld (hl),d
        ret

; READIN: keyboard QAOP + SPACE/M and ZXpand joystick -> A = 000FRLDU
READIN: ld e,0
        ld a,$FB                ; Q W E R T
        in a,($FE)
        rra
        jr c,.r1
        set 0,e                 ; Q = up
.r1:    ld a,$FD                ; A S D F G
        in a,($FE)
        rra
        jr c,.r2
        set 1,e                 ; A = down
.r2:    ld a,$DF                ; P O I U Y
        in a,($FE)
        rra
        jr c,.r3
        set 3,e                 ; P = right
.r3:    rra
        jr c,.r4
        set 2,e                 ; O = left
.r4:    ld a,$7F                ; SPACE . M N B
        in a,($FE)
        rra
        jr c,.r5
        set 4,e                 ; SPACE = fire
.r5:    rra
        rra
        jr c,.r6
        set 4,e                 ; M = fire
.r6:    ; ZXpand+ joystick: bits 7 up 6 down 5 left 4 right 3 fire, 0=active
        ld bc,$E007
        ld a,$A0
        out (c),a
        nop
        nop
        nop
        in a,(c)
        cpl
        rla
        jr nc,.j1
        set 0,e
.j1:    rla
        jr nc,.j2
        set 1,e
.j2:    rla
        jr nc,.j3
        set 2,e
.j3:    rla
        jr nc,.j4
        set 3,e
.j4:    rla
        jr nc,.j5
        set 4,e
.j5:    ld a,e
        ret

;-----------------------------------------------------------------------------
; AY-3-8910 via ZXpand+ (select $CF, data $0F)
;-----------------------------------------------------------------------------
AYW:    ld bc,$00CF             ; A = register, E = value
        out (c),a
        ld c,$0F
        out (c),e
        ret

AYINIT: ld hl,AYINI
.l:     ld a,(hl)
        cp $FF
        ret z
        inc hl
        ld e,(hl)
        inc hl
        call AYW
        jr .l
AYINI:  db 7,$3E, 8,0, 9,0, 10,0, 0,0, 1,0, $FF

ZAP:    ld hl,ZAPDAT
        jr AYINIT.l
ZAPDAT: db 0,$38, 1,$00, 7,$3E, 11,$00, 12,$06, 8,$10, 13,$00, $FF

;-----------------------------------------------------------------------------
; MKSQ: quarter-square tables q(n)=floor(n*n/4), n = signed byte (-128..127)
;-----------------------------------------------------------------------------
MKSQ:   ld hl,0                 ; q
        ld c,0                  ; n
.l:     ; store q at n and -n
        ld d,SQLO>>8
        ld e,c
        ld a,l
        ld (de),a
        inc d
        ld a,h
        ld (de),a
        ld a,c
        neg
        ld e,a
        ld d,SQLO>>8
        ld a,l
        ld (de),a
        inc d
        ld a,h
        ld (de),a
        ; q += (n+1)>>1
        ld a,c
        inc a
        srl a
        ld e,a
        ld d,0
        add hl,de
        inc c
        ld a,c
        cp 129
        jr nz,.l
        ret

; MULS: HL = B*C (signed bytes, quarter squares). Destroys A,C,DE
MULS:   ld a,b
        add a,c
        ld e,a
        ld d,SQLO>>8
        ld a,b
        sub c
        ld l,a
        ld h,SQLO>>8
        ld a,(de)
        sub (hl)
        ld c,a
        inc d
        inc h
        ld a,(de)
        sbc a,(hl)
        ld h,a
        ld l,c
        ret

;-----------------------------------------------------------------------------
; BUILDM: rotation matrix (s.6) from YAW and PITCH
;   [ ca        0    sa      ]
;   [ sb*sa     cb  -sb*ca   ]
;   [-cb*sa     sb   cb*ca   ]
;-----------------------------------------------------------------------------
GETSIN: ld hl,SINTAB            ; A = index -> A = sin
        add a,l
        ld l,a
        jr nc,.n
        inc h
.n:     ld a,(hl)
        ret

BUILDM: ld a,(YAW+1)
        call GETSIN
        ld (SA),a
        ld a,(YAW+1)
        add a,64
        call GETSIN
        ld (CA),a
        ld a,(PITCH+1)
        call GETSIN
        ld (SB),a
        ld a,(PITCH+1)
        add a,64
        call GETSIN
        ld (CB),a
        ; row 0
        ld a,(CA)
        ld (MAT+0),a
        xor a
        ld (MAT+1),a
        ld a,(SA)
        ld (MAT+2),a
        ; row 1
        ld a,(SB)
        ld b,a
        ld a,(SA)
        ld c,a
        call MULS
        call SHR6
        ld (MAT+3),a
        ld a,(CB)
        ld (MAT+4),a
        ld a,(SB)
        ld b,a
        ld a,(CA)
        ld c,a
        call MULS
        call SHR6
        neg
        ld (MAT+5),a
        ; row 2
        ld a,(CB)
        ld b,a
        ld a,(SA)
        ld c,a
        call MULS
        call SHR6
        neg
        ld (MAT+6),a
        ld a,(SB)
        ld (MAT+7),a
        ld a,(CB)
        ld b,a
        ld a,(CA)
        ld c,a
        call MULS
        call SHR6
        ld (MAT+8),a
        ret

SHR6:   add hl,hl               ; A = HL >> 6 (arithmetic)
        add hl,hl
        ld a,h
        ret

;-----------------------------------------------------------------------------
; FACEVIS: face visible if d + 4*(row2 . n) < 0
;-----------------------------------------------------------------------------
FACEVIS:
        ld hl,FACES
        ld de,VIS
        ld b,NFACE
.f:     push bc
        push de
        ld (FPTR),hl
        ld a,(MAT+6)
        ld b,a
        ld a,(hl)
        ld c,a
        call MULS
        push hl
        ld hl,(FPTR)
        inc hl
        ld a,(MAT+7)
        ld b,a
        ld a,(hl)
        ld c,a
        call MULS
        push hl
        ld hl,(FPTR)
        inc hl
        inc hl
        ld a,(MAT+8)
        ld b,a
        ld a,(hl)
        ld c,a
        call MULS
        pop de
        add hl,de
        pop de
        add hl,de
        add hl,hl
        add hl,hl               ; 4*nz
        ex de,hl
        ld hl,(FPTR)
        inc hl
        inc hl
        inc hl
        ld c,(hl)
        inc hl
        ld b,(hl)
        inc hl                  ; HL -> next face
        ex de,hl
        add hl,bc               ; + d
        ld a,h
        rlca
        and 1                   ; 1 = visible (negative)
        ex de,hl
        pop de
        ld (de),a
        inc de
        pop bc
        djnz .f
        ret

;-----------------------------------------------------------------------------
; EDGEPASS: list visible edges, flag the vertices they use
;-----------------------------------------------------------------------------
EDGEPASS:
        ld hl,NEED
        ld b,NVERT
        xor a
.c:     ld (hl),a
        inc l
        djnz .c
        ld hl,EDGES
        ld de,EDLIST
        ld b,NEDGE
.e:     push hl
        inc hl
        inc hl
        ld a,(hl)               ; f1
        add a,VIS&255
        ld c,a
        inc hl
        ld a,(hl)               ; f2
        add a,VIS&255
        ld l,a
        ld h,WORK>>8
        ld a,(hl)
        ld l,c
        or (hl)
        pop hl
        jr z,.skip
        ld a,(hl)               ; v1
        ld (de),a
        inc de
        call SETNEED
        inc hl
        ld a,(hl)               ; v2
        ld (de),a
        inc de
        call SETNEED
        inc hl
        inc hl
        inc hl
        djnz .e
        jr .end
.skip:  inc hl
        inc hl
        inc hl
        inc hl
        djnz .e
.end:   ld a,$FF
        ld (de),a
        ret

SETNEED:
        push hl
        add a,NEED&255
        ld l,a
        ld h,WORK>>8
        ld (hl),1
        pop hl
        ret

;-----------------------------------------------------------------------------
; XFORM: rotate + project needed vertices, track bounding box
;-----------------------------------------------------------------------------
XFORM:  ld a,255
        ld (MINX),a
        ld (MINY),a
        xor a
        ld (MAXX),a
        ld (MAXY),a
        ld (VIDX),a
        ld hl,VERTS
.v:     ld (VPTR),hl
        ld a,(VIDX)
        add a,NEED&255
        ld l,a
        ld h,WORK>>8
        ld a,(hl)
        or a
        jp z,.next
        ld hl,(VPTR)
        ld a,(hl)
        ld (XV00+1),a
        ld (XV10+1),a
        ld (XV20+1),a
        inc hl
        ld a,(hl)
        ld (XV01+1),a
        ld (XV11+1),a
        ld (XV21+1),a
        inc hl
        ld a,(hl)
        ld (XV02+1),a
        ld (XV12+1),a
        ld (XV22+1),a
        call XVERT
        ; perspective factor S = STAB[Z+64]
        add a,64
        ld l,a
        ld h,0
        add hl,hl
        ld de,STAB
        add hl,de
        ld e,(hl)
        inc hl
        ld d,(hl)
        ld (SCUR),de
        ; x
        ld a,(XR)
        call PROJ
        add a,CENX
        ld c,a
        ld a,(VIDX)
        add a,PX&255
        ld l,a
        ld h,WORK>>8
        ld (hl),c
        ld a,(MINX)
        cp c
        jr c,.x1
        ld a,c
        ld (MINX),a
.x1:    ld a,(MAXX)
        cp c
        jr nc,.x2
        ld a,c
        ld (MAXX),a
.x2:    ; y
        ld de,(SCUR)
        ld a,(YR)
        call PROJ
        ld c,a
        ld a,CENY
        sub c
        ld c,a
        ld a,(VIDX)
        add a,PY&255
        ld l,a
        ld h,WORK>>8
        ld (hl),c
        ld a,(MINY)
        cp c
        jr c,.y1
        ld a,c
        ld (MINY),a
.y1:    ld a,(MAXY)
        cp c
        jr nc,.next
        ld a,c
        ld (MAXY),a
.next:  ld hl,(VPTR)
        inc hl
        inc hl
        inc hl
        ld a,(VIDX)
        inc a
        ld (VIDX),a
        cp NVERT
        jp nz,.v
        ret

;-----------------------------------------------------------------------------
; XVERT: rotate one vertex. Matrix and vertex are patched into the
; immediates (XMrc+1, XVrc+1). Out: XR, YR and A = Z'
;-----------------------------------------------------------------------------
XVERT:
XM00:   ld b,0
XV00:   ld c,0
        ld a,b
        add a,c
        ld e,a
        ld d,SQLO>>8
        ld a,b
        sub c
        ld l,a
        ld h,SQLO>>8
        ld a,(de)
        sub (hl)
        ld c,a
        inc d
        inc h
        ld a,(de)
        sbc a,(hl)
        ld h,a
        ld l,c
        push hl
XM01:   ld b,0
XV01:   ld c,0
        ld a,b
        add a,c
        ld e,a
        ld d,SQLO>>8
        ld a,b
        sub c
        ld l,a
        ld h,SQLO>>8
        ld a,(de)
        sub (hl)
        ld c,a
        inc d
        inc h
        ld a,(de)
        sbc a,(hl)
        ld h,a
        ld l,c
        push hl
XM02:   ld b,0
XV02:   ld c,0
        ld a,b
        add a,c
        ld e,a
        ld d,SQLO>>8
        ld a,b
        sub c
        ld l,a
        ld h,SQLO>>8
        ld a,(de)
        sub (hl)
        ld c,a
        inc d
        inc h
        ld a,(de)
        sbc a,(hl)
        ld h,a
        ld l,c
        pop de
        add hl,de
        pop de
        add hl,de
        add hl,hl
        add hl,hl
        ld a,h
        ld (XR),a
XM10:   ld b,0
XV10:   ld c,0
        ld a,b
        add a,c
        ld e,a
        ld d,SQLO>>8
        ld a,b
        sub c
        ld l,a
        ld h,SQLO>>8
        ld a,(de)
        sub (hl)
        ld c,a
        inc d
        inc h
        ld a,(de)
        sbc a,(hl)
        ld h,a
        ld l,c
        push hl
XM11:   ld b,0
XV11:   ld c,0
        ld a,b
        add a,c
        ld e,a
        ld d,SQLO>>8
        ld a,b
        sub c
        ld l,a
        ld h,SQLO>>8
        ld a,(de)
        sub (hl)
        ld c,a
        inc d
        inc h
        ld a,(de)
        sbc a,(hl)
        ld h,a
        ld l,c
        push hl
XM12:   ld b,0
XV12:   ld c,0
        ld a,b
        add a,c
        ld e,a
        ld d,SQLO>>8
        ld a,b
        sub c
        ld l,a
        ld h,SQLO>>8
        ld a,(de)
        sub (hl)
        ld c,a
        inc d
        inc h
        ld a,(de)
        sbc a,(hl)
        ld h,a
        ld l,c
        pop de
        add hl,de
        pop de
        add hl,de
        add hl,hl
        add hl,hl
        ld a,h
        ld (YR),a
XM20:   ld b,0
XV20:   ld c,0
        ld a,b
        add a,c
        ld e,a
        ld d,SQLO>>8
        ld a,b
        sub c
        ld l,a
        ld h,SQLO>>8
        ld a,(de)
        sub (hl)
        ld c,a
        inc d
        inc h
        ld a,(de)
        sbc a,(hl)
        ld h,a
        ld l,c
        push hl
XM21:   ld b,0
XV21:   ld c,0
        ld a,b
        add a,c
        ld e,a
        ld d,SQLO>>8
        ld a,b
        sub c
        ld l,a
        ld h,SQLO>>8
        ld a,(de)
        sub (hl)
        ld c,a
        inc d
        inc h
        ld a,(de)
        sbc a,(hl)
        ld h,a
        ld l,c
        push hl
XM22:   ld b,0
XV22:   ld c,0
        ld a,b
        add a,c
        ld e,a
        ld d,SQLO>>8
        ld a,b
        sub c
        ld l,a
        ld h,SQLO>>8
        ld a,(de)
        sub (hl)
        ld c,a
        inc d
        inc h
        ld a,(de)
        sbc a,(hl)
        ld h,a
        ld l,c
        pop de
        add hl,de
        pop de
        add hl,de
        add hl,hl
        add hl,hl
        ld a,h
        ret

; PATCHM: copy MAT into the XVERT immediates (once per frame)
PATCHM:
        ld a,(MAT+0)
        ld (XM00+1),a
        ld a,(MAT+1)
        ld (XM01+1),a
        ld a,(MAT+2)
        ld (XM02+1),a
        ld a,(MAT+3)
        ld (XM10+1),a
        ld a,(MAT+4)
        ld (XM11+1),a
        ld a,(MAT+5)
        ld (XM12+1),a
        ld a,(MAT+6)
        ld (XM20+1),a
        ld a,(MAT+7)
        ld (XM21+1),a
        ld a,(MAT+8)
        ld (XM22+1),a
        ret

; PROJ: A = signed coord, DE = S (8.8) -> A = sign * ((|A|*S) >> 8)
PROJ:   or a
        jp p,UMUL
        neg
        call UMUL
        neg
        ret
UMUL:   ld hl,0                 ; A = 0..127
        add a,a
        REPT 7
        add hl,hl
        add a,a
        jr nc,$+3
        add hl,de
        ENDR
        ld a,h
        ret

;-----------------------------------------------------------------------------
; CLEARBOX: HL -> box (minx,maxx,miny,maxy) of DRAWBUF; fill with BG
;-----------------------------------------------------------------------------
CLEARBOX:
        ld a,(hl)               ; minx
        rrca
        rrca
        rrca
        and 31
        ld c,a                  ; bx0
        inc hl
        ld a,(hl)               ; maxx
        rrca
        rrca
        rrca
        and 31
        sub c
        inc a                   ; width in bytes
        ld b,a
        inc hl
        ld a,(hl)               ; miny
        cp $FF
        ret z
        ld e,a
        inc hl
        ld a,(hl)               ; maxy
        sub e
        inc a
        push af                 ; rows
        ; entry point = CLRUN + (32-width)*2
        ld a,32
        sub b
        add a,a
        ld l,a
        ld h,0
        push de
        ld de,CLRUN
        add hl,de
        ld (.call+1),hl
        pop de
        ; address = DRAWBUF + miny*32 + bx0
        ld l,e
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        ld a,l
        or c
        ld l,a
        ld a,(DRAWBUF+1)
        add a,h
        ld h,a
        pop af
        ld b,a
        ld de,32
.r:     push hl
        ld a,BG
.call:  call CLRUN
        pop hl
        add hl,de
        djnz .r
        ret

CLRUN:  REPT 32
        ld (hl),a
        inc l
        ENDR
        ret

;-----------------------------------------------------------------------------
; DRAWALL: draw every edge in EDLIST
;-----------------------------------------------------------------------------
DRAWALL:
        ld hl,EDLIST
.l:     ld a,(hl)
        cp $FF
        ret z
        ld c,a
        inc hl
        ld e,(hl)
        inc hl
        push hl
        ld h,WORK>>8
        ld a,c
        add a,PX&255
        ld l,a
        ld b,(hl)
        ld a,c
        add a,PY&255
        ld l,a
        ld c,(hl)
        ld a,e
        add a,PX&255
        ld l,a
        ld d,(hl)
        ld a,e
        add a,PY&255
        ld l,a
        ld e,(hl)
        call DRAWLINE
        pop hl
        jr .l

;-----------------------------------------------------------------------------
; DRAWLINE: B=x0 C=y0 D=x1 E=y1 into DRAWBUF (Bresenham, matches gen.py)
;-----------------------------------------------------------------------------
        IF INVERT
        MACRO PLOT
        and c
        ENDM
        ELSE
        MACRO PLOT
        or c
        ENDM
        ENDIF

DRAWLINE:
        ld a,d
        sub b
        jr nc,.ord
        ld a,b                  ; swap ends so x0 <= x1
        ld b,d
        ld d,a
        ld a,c
        ld c,e
        ld e,a
        ld a,d
        sub b
.ord:   ld (LDX),a              ; dx
        ld a,e
        sub c
        ld e,$C6                ; ADD A,n  (y down = +32)
        ld d,$24                ; INC H
        jr nc,.dp
        neg
        ld e,$D6                ; SUB n    (y up = -32)
        ld d,$25                ; DEC H
.dp:    ld (LDY),a
        ld a,e
        ld (XSTEP),a
        ld (YSTEP),a
        ld a,d
        ld (XSTEPH),a
        ld (YSTEPH),a
        ; HL = DRAWBUF + y0*32 + x0/8
        ld l,c
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        ld a,b
        rrca
        rrca
        rrca
        and 31
        or l
        ld l,a
        ld a,(DRAWBUF+1)
        add a,h
        ld h,a
        ; C = mask
        ld a,b
        and 7
        add a,MASKTAB&255
        ld e,a
        ld d,MASKTAB>>8
        ld a,(de)
        ld c,a
        ld a,(LDX)
        ld e,a                  ; E = dx
        ld a,(LDY)              ; A = dy
        cp e
        jr c,.xm
        jr z,.xm
        ; ---- y-major
        ld (YADD+1),a
        ld b,a
        inc b
        srl a
        ld d,e                  ; D = dx
        ld e,a                  ; E = err
        jp YLOOP
.xm:    ; ---- x-major
        ld d,a                  ; D = dy
        ld a,e
        ld (XADD+1),a
        ld b,a
        inc b
        srl a
        ld e,a                  ; E = err
XLOOP:  ld a,(hl)
        PLOT
        ld (hl),a
        rrc c
        IF INVERT
        jr c,XL1
        ELSE
        jr nc,XL1
        ENDIF
        inc l
XL1:    ld a,e
        sub d
        jr nc,XL2
XADD:   add a,0
        ld e,a
        ld a,l
XSTEP:  add a,32
        ld l,a
        jr nc,XL3
XSTEPH: inc h
XL3:    djnz XLOOP
        ret
XL2:    ld e,a
        djnz XLOOP
        ret

YLOOP:  ld a,(hl)
        PLOT
        ld (hl),a
        ld a,l
YSTEP:  add a,32
        ld l,a
        jr nc,YL1
YSTEPH: inc h
YL1:    ld a,e
        sub d
        jr nc,YL2
YADD:   add a,0
        ld e,a
        rrc c
        IF INVERT
        jr c,YL3
        ELSE
        jr nc,YL3
        ENDIF
        inc l
YL3:    djnz YLOOP
        ret
YL2:    ld e,a
        djnz YLOOP
        ret

;-----------------------------------------------------------------------------
; DECOR: view-screen frame + caption into buffer HL
;-----------------------------------------------------------------------------
DECOR:  push hl
        ld b,32                 ; top row
        ld a,$FF^BG
.t:     ld (hl),a
        inc hl
        djnz .t
        ld b,VIEWH-2            ; sides
.s:     ld (hl),$80^BG
        ld de,31
        add hl,de
        ld (hl),$01^BG
        inc hl
        djnz .s
        ld b,32                 ; bottom row
        ld a,$FF^BG
.b:     ld (hl),a
        inc hl
        djnz .b
        ; caption at row 132, centred (glyphs embedded, no ROM font needed)
        pop hl
        ld de,132*32+(32-CAPLEN)/2
        add hl,de
        ld de,CAPFONT
        ld c,CAPLEN
.c:     push hl
        ld b,8
.cr:    ld a,(de)
        xor BG
        ld (hl),a
        inc de
        push de
        ld de,32
        add hl,de
        pop de
        djnz .cr
        pop hl
        inc hl
        dec c
        jr nz,.c
        ret

CAPFONT:                ; 8x8 glyphs for COBRA MK III (ZX81 character set)
        db $00,$3C,$42,$40,$40,$42,$3C,$00
        db $00,$3C,$42,$42,$42,$42,$3C,$00
        db $00,$7C,$42,$7C,$42,$42,$7C,$00
        db $00,$7C,$42,$42,$7C,$44,$42,$00
        db $00,$3C,$42,$42,$7E,$42,$42,$00
        db $00,$00,$00,$00,$00,$00,$00,$00
        db $00,$42,$66,$5A,$42,$42,$42,$00
        db $00,$44,$48,$70,$48,$44,$42,$00
        db $00,$00,$00,$00,$00,$00,$00,$00
        db $00,$3E,$08,$08,$08,$08,$3E,$00
        db $00,$3E,$08,$08,$08,$08,$3E,$00
        db $00,$3E,$08,$08,$08,$08,$3E,$00
CAPLEN  equ 12

;-----------------------------------------------------------------------------
; data
;-----------------------------------------------------------------------------
MASKTAB:
        IF INVERT
        db $7F,$BF,$DF,$EF,$F7,$FB,$FD,$FE
        ELSE
        db $80,$40,$20,$10,$08,$04,$02,$01
        ENDIF
        ASSERT (MASKTAB>>8) == ((MASKTAB+7)>>8)

SHOWBUF dw BUF0
DRAWBUF dw BUF1
BOXA    db 0,0,$FF,0            ; minx,maxx,miny,maxy  ($FF = empty)
BOXB    db 0,0,$FF,0
MINX    db 0
MAXX    db 0
MINY    db 0
MAXY    db 0
YAW     dw $2000
PITCH   dw $1800
AUTO    db 1
LASTIN  db 0
LASTFR  db 0
ELAPSED db 0
SA      db 0
CA      db 0
SB      db 0
CB      db 0
MAT     ds 9,0
FPTR    dw 0
VPTR    dw 0
SCUR    dw 0
VIDX    db 0
XR      db 0
YR      db 0
LDX     db 0
LDY     db 0

        INCLUDE "model.inc"

        db $76                  ; end of REM line
L1END:

;=============================================================================
; BASIC line 2: RAND USR 16514
;=============================================================================
LINE2   db 0,2
        dw L2END-L2TXT
L2TXT   db $F9,$D4,$1D,$22,$21,$1D,$20,$7E,$8F,$01,$04,$00,$00,$76
L2END:

DFILE   db $76
        REPT 24
        ds 32,0
        db $76
        ENDR
VARSA   db $80
ELINE:
        ASSERT ELINE < STACKTOP-$100    ; leave room for the machine stack
        ASSERT VIS+NFACE <= NEED && NEED+NVERT <= PX
