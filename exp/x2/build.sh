#!/bin/sh
# X2: build one variant.  Usage: exp/x2/build.sh NAME ROT PRJ PSH
# -> exp/x2/build/NAME.bin, NAME.sym, NAME.map.json
set -e
cd "$(dirname "$0")"
SJ="${SJASMPLUS:-$(command -v sjasmplus || echo "$HOME/sjasmplus/sjasmplus")}"
mkdir -p build
python3 mkblue_x2.py "$2"
"$SJ" --nologo --msg=war -I../../src -I. -DROT=$2 -DPRJ=$3 -DPSH=$4 \
      --sym=build/$1.sym --lst=build/$1.lst x2.asm
mv build/x2.bin build/$1.bin
mv build/blue_map.json build/$1.map.json
