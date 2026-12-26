#!/usr/bin/env python3
"""set-stack.py <app executable> <KB>: sets the main thread's stack size (test builds only; re-sign afterwards)."""
import struct, sys
path, kb = sys.argv[1], int(sys.argv[2])
b = bytearray(open(path, "rb").read())
assert struct.unpack_from("<I", b)[0] == 0xFEEDFACF, "expected a 64-bit Mach-O for one architecture"
at = 32
for _ in range(struct.unpack_from("<I", b, 16)[0]):
    cmd, size = struct.unpack_from("<II", b, at)
    if cmd == 0x80000028:   # LC_MAIN: cmd, cmdsize, entryoff, stacksize
        struct.pack_into("<Q", b, at + 16, kb * 1024)
        open(path, "wb").write(b)
        break
    at += size
else:
    sys.exit("no LC_MAIN")
