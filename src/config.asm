;=============================================================================
; config.asm - build-time constants (ARCHITECTURE.md §5)
;=============================================================================

; ---- display ----------------------------------------------------------------
NLINES   equ 144                        ; WRX lines shown (do not change lightly:
                                        ; memory map and timing depend on it)
VIEWH    equ 128                        ; space-view height: lines are clipped
                                        ; to x 0-255, y 0-VIEWH-1 (F6 may change)
SCREEN   equ $8000-NLINES*32            ; display file, top of 16K RAM ($6E00)

        IFNDEF INVERT
        DEFINE INVERT 1                 ; 1 = white on black (Elite look)
        ENDIF
        IF INVERT
BG       equ $FF                        ; background byte
        ELSE
BG       equ $00
        ENDIF

; ---- stack ------------------------------------------------------------------
STACKTOP  equ SCREEN                    ; grows down from the display file
STACKSIZE equ 128

; ---- maths (F3) -------------------------------------------------------------
SQLO     equ ((STACKTOP-STACKSIZE) & $FF00) - $200  ; quarter squares, low bytes
SQHI     equ SQLO+$100                  ; high bytes (built by MKSQ, $6B00/$6C00)

; ---- ROM and system variables ----------------------------------------------
SV_MARGIN equ $4028
SV_FRAMES equ $4034                     ; counts DOWN once per TV frame
ROM_DISP1 equ $0220                     ; VSYNC, keyboard, FRAMES, top margin
ROM_D3BOT equ $029B                     ; DISPLAY-3: start bottom margin (Z=0)
ROM_POPRT equ $02A4                     ; pop HL,DE,BC,AF, return to user code
ROM_FONT  equ $1E00                     ; 64 chars x 8 bytes
