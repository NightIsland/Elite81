#!/bin/sh
# Build build/elite81.p (+ .sym, .lst), check module sizes against PLAN.md,
# then build/card.p (the F2 test card, -DBUILD_CARD), build/demo.p (M1 demo)
# and build/galaxy.p (F9 chart/data viewer, -DBUILD_GAL).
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
"$SJ" --nologo --msg=war -Isrc -DBUILD_CARD --sym=build/card.sym "$@" src/main.asm   # F2 card: build/card.p
"$SJ" --nologo --msg=war -Isrc -DBUILD_DEMO --sym=build/demo.sym "$@" src/main.asm   # M1 demo: build/demo.p
"$SJ" --nologo --msg=war -Isrc -DBUILD_GAL --sym=build/galaxy.sym "$@" src/main.asm    # F9 viewer: build/galaxy.p
