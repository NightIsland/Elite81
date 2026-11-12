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
STACKTOP  equ $BA00                     ; $B980-$B9FF: in upper RAM (data only; the
                                        ; NMI's pushes are fine there), architect 12 Nov:
                                        ; frees 128 bytes below $8000 for code
STACKSIZE equ 128

; ---- maths (F3) -------------------------------------------------------------
SQLO     equ $A400                      ; quarter squares, low bytes
SQHI     equ SQLO+$100                  ; high bytes (built by MKSQ)
SINTAB   equ $BA00                      ; S1: sine page (MKSIN, from MKSQ)
FSML     equ $BB00                      ; S1: 4x5 font, 5 bytes per ZX81 code
                                        ; GF0..63 (250; MKFNT, from MKSQ)

; ---- 3D (F4) ----------------------------------------------------------------
RECIP    equ $A600                      ; reciprocals, built by MKRECIP
SHIPWS   equ $A700                      ; F4 workspace page (vertices, flags)
CENX     equ 128                        ; projection centre
CENY     equ VIEWH/2

; ---- projection caches (F4c) ------------------------------------------------
CACHE0   equ $AA00                      ; one per slot, CACHESZ apart
CMAXL    equ 24                         ; lines a cache holds
CACHESZ  equ 5+4*CMAXL                  ; 101: box, count, lines

; ---- small-ship tiers (F4e) -------------------------------------------------
; Tier by projected radius rho = 256 r / z px: 0 full pipeline, 1 outline
; (affine, silhouette), 2/3 blob (large/small pattern), 4 dot (visdist).
; Boundaries as 256 log2(rho): a ship moves out a tier when rho falls below
; one, and back in only once rho is THYST above it (x1.125).  Tune by eye.
T_BLOB   equ 2
T_DOT    equ 4
TOUT1    equ 768                        ; full / outline at rho 8 (back at 9)
TOUT2    equ 406                        ; outline / blob at rho 3 (3.375)
TOUT3    equ 338                        ; large / small blob at rho 2.5 (2.8)
THYST    equ 43                         ; 256 log2(1.125)
TRENEW   equ 2                          ; tiers >= this re-projected every
                                        ; update (not held from the F4c cache)
OUTSIL   equ 1                          ; outline: silhouette edges only

; ---- universe (F5) ----------------------------------------------------------
FLYWS    equ $A800                      ; ship slots, boxes, flight variables
DUSTWS   equ $A900                      ; stardust, spawn template

; ---- planet, sun, station (F7) ----------------------------------------------
PLWS     equ $AD00                      ; bodies, station block, boxes, work

; ---- combat (F8) -----------------------------------------------------------
CBWS     equ $B700                      ; lasers, tactics, explosion work

; ---- galaxy and text (F9) ------------------------------------------------
GALWS    equ $B800                      ; seeds, system record, text cursor,
                                        ; chart cursors (42 bytes; provisional)
CLIST    equ $BE00                      ; F9b chart: visible systems, 7 bytes
                                        ; each (<= 21; provisional, sec. 6b)
TOKIX    equ $BF00                      ; F9b: token addresses (2 x NTOK;
                                        ; built by GINIT; provisional)

; ---- market and cargo (F10) ------------------------------------------------
MKTWS    equ $B840                      ; fluctuation, cash, cargo, market,
                                        ; cursor, keys (63 bytes; provisional)

; ---- hyperspace and fuel (F11) ---------------------------------------------
HYPWS    equ $B880                      ; chart cursor, target, fuel (8 bytes;
                                        ; provisional, from the pool)

; ---- commander extras (phase 2; F13 saves MFLUCT..CARGO, FUEL and CMDRX) ----
CMDRX    equ $B888                      ; $B888-$B89F, cleared at a new game
CMDRXSZ  equ 24                         ; (MINIT)
KILLS    equ CMDRX                      ; P2a: kills (word)
RATING   equ CMDRX+2                    ; P2a: 0 Harmless .. 8 Elite
                                        ; +3 legal, +4 equipment (F15),
                                        ; +5 missiles: reserved

; ---- dashboard (F6) ----------------------------------------------------------
DASHWS   equ $AC00                      ; inputs, per-buffer last-drawn state

; ---- ROM and system variables ----------------------------------------------
SV_MARGIN equ $4028
SV_FRAMES equ $4034                     ; counts DOWN once per TV frame
ROM_DISP1 equ $0220                     ; VSYNC, keyboard, FRAMES, top margin
ROM_D3BOT equ $029B                     ; DISPLAY-3: start bottom margin (Z=0)
ROM_POPRT equ $02A4                     ; pop HL,DE,BC,AF, return to user code
ROM_FONT  equ $1E00                     ; 64 chars x 8 bytes
