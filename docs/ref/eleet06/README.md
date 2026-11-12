# ELEET06 (reference only)

`ELEET06.P` is a friend's ZX81 Elite-like program, shared by the user for comparison. It is not part of our game and none of its code is used in ours.

- `all.lst`: the architect's disassembly (7 Nov), annotated in places.
- `*.py`: the harness scripts used on 7 Nov (vendored `z80` path as their 2nd argument): `hdr.py` (sysvars), `dis.py`, `calls.py`, `strs.py`, `runloop.py` (main loop timing; entry $54A1, loop $4159, frame wait at $413F patched to RET), `prof.py`.
- Findings so far: PLAN.md, "Why ELEET06 looks smoother" (P1/F8b) and P2b's dashboard layout.
