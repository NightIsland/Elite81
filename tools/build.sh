#!/bin/sh
# Build build/elite81.p, the game alone (+ .sym, .lst), check module sizes and
# free RAM against PLAN.md; build/test.p (what the test tools load: the game,
# byte for byte elite81.p, plus build/test_ext.bin, the test card and demo at
# $C000, loaded beside it by tools/z81.py; T1),
# then build/intro.p (X5 title program, -DBUILD_INTRO) and build/demo.p (M1 demo).  F12: build/card.p (F2 test card, -DBUILD_CARD)
# and build/galaxy.p (F9 viewer, -DBUILD_GAL) no longer fit below the stack
# with the game, so they are not built (T1: retired once F12's menus exist).
# Usage: tools/build.sh [-DINVERT=0] [extra sjasmplus options]
set -e
cd "$(dirname "$0")/.."
# sjasmplus: $SJASMPLUS, else the prebuilt static Linux binary in tools/vendor,
# else one on PATH, else ~/sjasmplus (tools/setup.sh builds it there).
V="tools/vendor/linux-$(uname -m)/sjasmplus"
[ "$(uname -s)" = Linux ] && [ -x "$V" ] || V=""
SJ="${SJASMPLUS:-${V:-$(command -v sjasmplus || echo "$HOME/sjasmplus/sjasmplus")}}"
mkdir -p build
"$SJ" --nologo --msg=war -Isrc --sym=build/elite81.sym --lst=build/elite81.lst "$@" src/main.asm
python3 tools/sizes.py build/elite81.sym docs/PLAN.md
"$SJ" --nologo --msg=war -Isrc -DBUILD_TEST --sym=build/test.sym --lst=build/test.lst "$@" src/main.asm   # what the tests load: build/test.p
cmp -s build/test.p build/elite81.p || { echo "build/test.p's game differs from build/elite81.p" >&2; exit 1; }
"$SJ" --nologo --msg=war -Isrc -DBUILD_INTRO --sym=build/intro.sym --lst=build/intro.lst "$@" src/main.asm   # X5: build/intro.p, the title program
"$SJ" --nologo --msg=war -Isrc -DBUILD_INTRO -DINTRO_B --sym=build/intro_b.sym --lst=build/intro_b.lst "$@" src/main.asm   # X5 layout B: build/intro_b.p
# retired 12 Nov (no longer fit below $8000; T1): "$SJ" --nologo --msg=war -Isrc -DBUILD_DEMO --sym=build/demo.sym "$@" src/main.asm   # M1 demo: build/demo.p
