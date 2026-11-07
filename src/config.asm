;=============================================================================
; config.asm - build-time constants (ARCHITECTURE.md §5)
;=============================================================================

; ---- display ----------------------------------------------------------------
NLINES   equ 144                        ; WRX lines shown (do not change lightly:
                                        ; memory map and timing depend on it)
VIEWH    equ 112                        ; space-view height: lines are clipped
                                        ; to x 0-255, y 0-VIEWH-1; the dashboard
                                        ; is lines VIEWH..NLINES-1 (F6)
SCREEN   equ $8000                      ; WRX buffer A ($8000-$91FF)
SCREEN_B equ SCREEN+NLINES*32           ; WRX buffer B ($9200-$A3FF)

        IFNDEF INVERT
        DEFINE INVERT 1                 ; 1 = white on black (Elite look)
        ENDIF
        IF INVERT
BG       equ $FF                        ; background byte
        ELSE
BG       equ $00
        ENDIF

; ---- stack ------------------------------------------------------------------
STACKTOP  equ $8000                     ; $7F80-$7FFF; code runs below $8000
STACKSIZE equ 128

; ---- maths (F3) -------------------------------------------------------------
SQLO     equ $A400                      ; quarter squares, low bytes
SQHI     equ SQLO+$100                  ; high bytes (built by MKSQ)

; ---- 3D (F4) ----------------------------------------------------------------
RECIP    equ $A600                      ; reciprocals, built by MKRECIP
SHIPWS   equ $A700                      ; F4 workspace page (vertices, flags)
CENX     equ 128                        ; projection centre
CENY     equ VIEWH/2

; ---- projection caches (F4c) ------------------------------------------------
CACHE0   equ $AA00                      ; one per slot, CACHESZ apart
CMAXL    equ 24                         ; lines a cache holds
CACHESZ  equ 5+4*CMAXL                  ; 101: box, count, lines

; ---- universe (F5) ----------------------------------------------------------
FLYWS    equ $A800                      ; ship slots, boxes, flight variables
DUSTWS   equ $A900                      ; stardust, spawn template

; ---- planet, sun, station (F7) ----------------------------------------------
PLWS     equ $AD00                      ; bodies, station block, boxes, work

; ---- combat (F8) -----------------------------------------------------------
CBWS     equ $B700                      ; lasers, tactics, explosion work

; ---- dashboard (F6) ----------------------------------------------------------
DASHWS   equ $AC00                      ; inputs, per-buffer last-drawn state

; ---- ROM and system variables ----------------------------------------------
SV_MARGIN equ $4028
SV_FRAMES equ $4034                     ; counts DOWN once per TV frame
ROM_DISP1 equ $0220                     ; VSYNC, keyboard, FRAMES, top margin
ROM_D3BOT equ $029B                     ; DISPLAY-3: start bottom margin (Z=0)
ROM_POPRT equ $02A4                     ; pop HL,DE,BC,AF, return to user code
ROM_FONT  equ $1E00                     ; 64 chars x 8 bytes
