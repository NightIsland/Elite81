#!/bin/sh
# Build sjasmplus (z00m128) and install the Python harness packages.
# Uses an existing sjasmplus on PATH if there is one.
set -e
if command -v sjasmplus >/dev/null 2>&1; then
  echo "sjasmplus: $(command -v sjasmplus)"
else
  SJ_DIR="${SJ_DIR:-$HOME/sjasmplus}"
  [ -d "$SJ_DIR" ] || git clone --depth 1 https://github.com/z00m128/sjasmplus.git "$SJ_DIR"
  make -C "$SJ_DIR" -j4 USE_LUA=0
  echo "sjasmplus: $SJ_DIR/sjasmplus  (add it to PATH or set SJASMPLUS)"
fi
python3 -m pip install --user -q z80 pillow
