#!/bin/sh
# Normally NOT needed on Linux: tools/vendor holds a static sjasmplus for
# x86_64 and aarch64 and the z80 Python package for x86_64/Python 3.13 and
# aarch64/Python 3.10, used automatically by build.sh and the test tools.
# Run this only on another platform or Python version (e.g. macOS, or a new
# Python): it builds sjasmplus (z00m128, USE_LUA=0) and pip-installs z80.
set -e
cd "$(dirname "$0")/.."
V="tools/vendor/linux-$(uname -m)/sjasmplus"
if [ "$(uname -s)" = Linux ] && [ -x "$V" ]; then
  echo "sjasmplus: prebuilt $V"
elif command -v sjasmplus >/dev/null 2>&1; then
  echo "sjasmplus: $(command -v sjasmplus)"
else
  SJ_DIR="${SJ_DIR:-$HOME/sjasmplus}"
  [ -d "$SJ_DIR" ] || git clone --depth 1 https://github.com/z00m128/sjasmplus.git "$SJ_DIR"
  make -C "$SJ_DIR" -j4 USE_LUA=0
  echo "sjasmplus: $SJ_DIR/sjasmplus  (add it to PATH or set SJASMPLUS)"
fi
python3 -c "import sys; sys.path.insert(0,'tools'); import _vendorpath" 2>/dev/null \
  && echo "z80: available" || python3 -m pip install --user -q z80
python3 -c "import PIL" 2>/dev/null || python3 -m pip install --user -q pillow
