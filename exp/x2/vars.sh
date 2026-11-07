#!/bin/sh
# X2: build every variant (name ROT PRJ PSH)
cd "$(dirname "$0")"
for v in "A 0 0 0" "B 1 0 0" "C 2 0 0" "D 0 1 0" "D9 0 2 0" "BE 1 0 1" "BD 1 1 0" \
         "D10 0 3 0" "CD 2 1 0" "CD9 2 2 0" "CD10 2 3 0" "BED 1 1 1" "BED9 1 2 1"; do
  set -- $v
  ./build.sh $1 $2 $3 $4 || exit 1
done
