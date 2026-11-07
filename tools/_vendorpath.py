"""Use the prebuilt z80 package in tools/vendor/py/<machine>-cp<XY> when z80
is not installed.  Imported by the tools before `import z80`; no effect when
z80 is already importable."""
import os, platform, sys
try:
    import z80  # noqa: F401
except ImportError:
    tag = f"{platform.machine()}-cp{sys.version_info[0]}{sys.version_info[1]}"
    d = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'vendor', 'py', tag)
    if not os.path.isdir(d):
        sys.exit(f"z80 is not installed and there is no prebuilt copy for {tag} "
                 "in tools/vendor/py: run tools/setup.sh")
    sys.path.insert(0, d)
