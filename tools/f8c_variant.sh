#!/bin/sh
# F8c: build a balance variant: tools/f8c_variant.sh NAME [-DB_...=n ...]
# -> build/f8c_NAME.p and _bw.p (the game, both INVERT builds) and, for
# tools/f8c_measure.py, build/f8c_NAME.sym and _ext.bin (the test build).
# Leaves build/elite81.p and test.p as the default build (tools/build.sh).
set -e
cd "$(dirname "$0")/.."
N=$1; shift; P=${PREFIX:-f8c}   # F8d: PREFIX=f8d
SJ="${SJASMPLUS:-tools/vendor/linux-$(uname -m)/sjasmplus}"
$SJ --nologo --msg=war -Isrc -DINVERT=0 --sym=build/elite81.sym --lst=build/elite81.lst "$@" src/main.asm >/dev/null
cp build/elite81.p build/${P}_${N}_bw.p
$SJ --nologo --msg=war -Isrc -DBUILD_TEST --sym=build/test.sym --lst=build/test.lst "$@" src/main.asm >/dev/null
cp build/test.p build/${P}_$N.p; cp build/test.sym build/${P}_$N.sym; cp build/test_ext.bin build/${P}_${N}_ext.bin
python3 tools/sizes.py build/test.sym docs/PLAN.md | grep -E "OVER|free" || true
tools/build.sh >/dev/null
