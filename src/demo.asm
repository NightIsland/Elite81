;=============================================================================
; demo.asm - M1 demo: one Cobra spins and drifts between z = 146 and 654,
; double buffered, ink lines, each buffer's old box cleared with CLRBOX.
; Not part of the game; not size-checked.
;
;   DEMO     program start (never returns)
;   STEP     one update into DRAWBUF from YAW, PITCH, ZPH (harness-callable)
;            Clobbers all but IX, IY
;=============================================================================

DEMO:   di
        ld sp,STACKTOP
        call MKSQ
        call MKRECIP
        ld c,0                  ; clear both buffers, then draw into B
        ld a,NLINES
        call CLRLINES
        ld a,SCREEN_B>>8
        ld (DRAWBUF),a
        ld c,0
        ld a,NLINES
        call CLRLINES
        ld a,(SV_FRAMES)
        ld (LASTFR),a
        call DISPON
.loop:  call ADVANCE
        call STEP
        call FLIP
        jr .loop

; ADVANCE: angles and distance phase move with the TV frames elapsed (max 8)
ADVANCE:
        ld hl,SV_FRAMES
        ld a,(LASTFR)
        sub (hl)                ; FRAMES counts down
        ld c,(hl)
        ld hl,LASTFR
        ld (hl),c
        cp 9
        jr c,.e
        ld a,8
.e:     or a
        ret z
        ld b,a
.l:     ld hl,(YAW)
        ld de,$00D0
        add hl,de
        ld (YAW),hl
        ld hl,(PITCH)
        ld de,$0058
        add hl,de
        ld (PITCH),hl
        ld hl,(ZPH)
        ld de,$0060
        add hl,de
        ld (ZPH),hl
        djnz .l
        ret

STEP:   call ORIENT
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
        call nz,CLRBOX          ; miny = $FF: empty
        pop de
        ld hl,SHIP
        jp DRAWSHIP

; ORIENT: axes from yaw a, pitch b (2.14, s.7 sines: 127*128 = 0.99):
;   side = (ca, sb*sa, -cb*sa), roof = (0, cb, sb), nose = (sa, -sb*ca, cb*ca)
; and z = 400 + 2*sin(ZPH)
ORIENT: ld hl,SHIP+S_SIDE
        ld (OPTR),hl
        ld a,(YAW+1)
        call SIN
        ld (SA),a
        ld a,(YAW+1)
        call COS
        ld (CA),a
        ld a,(PITCH+1)
        call SIN
        ld (SB),a
        ld a,(PITCH+1)
        call COS
        ld (CB),a
        ld a,(CA)
        call X128
        ld bc,(SA-1)            ; B = sa
        ld a,(SB)
        call MULST
        ld bc,(SA-1)
        ld a,(CB)
        call MULSN
        ld hl,0
        call STW
        ld a,(CB)
        call X128
        ld a,(SB)
        call X128
        ld a,(SA)
        call X128
        ld bc,(CA-1)            ; B = ca
        ld a,(SB)
        call MULSN
        ld bc,(CA-1)
        ld a,(CB)
        call MULST
        ld a,(ZPH+1)
        call SIN
        ld l,a
        rla
        sbc a,a
        ld h,a
        add hl,hl
        ld de,400
        add hl,de
        ld (SHIP+S_Z),hl
        ret

X128:   ld h,a                  ; store A*128
        ld l,0
        sra h
        rr l
        jr STW
MULSN:  ld c,a                  ; store -(B*A)
        call MULS
        call NEGHL
        jr STW
MULST:  ld c,a                  ; store B*A
        call MULS
STW:    ex de,hl
        ld hl,(OPTR)
        ld (hl),e
        inc hl
        ld (hl),d
        inc hl
        ld (OPTR),hl
        ret

SHIP    ds SHIPSZ,0             ; x = y = 0, type 0 (Cobra)
BOXA    db 255,0,255,0          ; drawn area in buffer A (empty)
BOXB    db 255,0,255,0
YAW     dw 0
PITCH   dw 0
ZPH     dw 0
LASTFR  db 0
OPTR    dw 0
        db 0
SA      db 0                    ; each follows a byte, so ld bc,(X-1)
CA      db 0                    ; gives B = X
SB      db 0
CB      db 0
