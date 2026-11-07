#!/bin/sh
# X1: build the line experiment -> exp/build/lines.bin (+ .sym), raw at $6000,
# INVERT=0 (ink = OR).  Also builds the game .P in a temporary copy of src/
# (exp/build/game.p + .sym) for tools/test_ship.py's ship model, so build/ is
# never touched.  Extra options go to the lines build, e.g. -DQMIN=2.
set -e
cd "$(dirname "$0")/.."
SJ="${SJASMPLUS:-$(command -v sjasmplus || echo "$HOME/sjasmplus/sjasmplus")}"
mkdir -p exp/build
"$SJ" --nologo --msg=war -Isrc -DINVERT=0 "$@" --sym=exp/build/lines.sym \
      --raw=exp/build/lines.bin exp/lines.asm
T=$(mktemp -d)
cp -r src "$T/"
mkdir "$T/build"
(cd "$T" && "$SJ" --nologo --msg=war -Isrc --sym=build/elite81.sym src/main.asm)
cp "$T/build/elite81.p" exp/build/game.p
cp "$T/build/elite81.sym" exp/build/game.sym
rm -rf "$T"
