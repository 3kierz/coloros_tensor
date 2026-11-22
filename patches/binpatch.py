#!/usr/bin/env python3
"""binpatch.py - same-size byte patches of ColorOS native libraries (v21).

usage: binpatch.py <set> <in.so> <out> [revert=1]
       exit 0 = patched, 3 = already patched (or nothing to revert), 1 = pattern not found

Each patch names exact original instruction bytes that occur once in the file.

Sets
  camfmt  libcameraservice.so  SessionConfigurationUtils::createConfiguredSurface rewrites output formats
          1..5 (RGBA_8888 .. BGRA_8888) to IMPLEMENTATION_DEFINED when the consumer has GPU usage and no CPU
          read. Under ColorOS the Pixel face unlock service's 840x840 RGB_565 (format 4) stream is rewritten
          to format 34, which the Pixel camera HAL only offers for the face stream in its original format:
          "None of the available stream configurations matched stream: format: 34, width: 840" ->
          "Session configuration not supported : -10009" -> face HAL watchdog abort. Keep the rewrite for
          formats 1..3 only:  sub w8, w1, #1 ; cmp w8, #4 -> cmp w8, #2 ; b.hi skip.
  sfblur  surfaceflinger  v42 window blur off-centre (shade, recents, dialogs). The blur filter's surface-size
          helper (0x64ebe4 in the CN01 PLJ110_17.0.0.101 build) checks
          persist.renderengine.window_blur_kawase2_preallocate_buffers (true on this port); when it is set
          it returns the preallocated buffer's size, or 1x1 when no buffer is passed in, so the blur is drawn
          from a 1x1 surface and lands in the wrong place. Use the preallocated size only when there is a
          buffer, otherwise the size computed from the blur rect:  tst w8, w0 ; b.ne prealloc -> cbnz x19,
          use-buffer. Same instruction as teozazaa's "Pixel 8 ColorOS 17 Native Engine" surfaceflinger (his
          three other surfaceflinger edits are not taken).
"""
import sys

H = bytes.fromhex
SETS = {
    "camfmt": [("face unlock: cameraserver keeps RGB_565 streams (no format rewrite)",
                H("28040051" "1f110071" "e8020054"), H("28040051" "1f090071" "e8020054"))],
    "sfblur": [("window blur: blur surface sized from the blur rect when no preallocated buffer (teozazaa)",
                H("1f01206a" "41030054" "e1230091"), H("1f01206a" "730300b5" "e1230091"))],
}

def main():
    if len(sys.argv) < 4 or sys.argv[1] not in SETS: sys.exit(__doc__)
    revert = "revert=1" in sys.argv[4:]
    b = bytearray(open(sys.argv[2], "rb").read()); done = 0
    for what, orig, new in SETS[sys.argv[1]]:
        if revert: orig, new, what = new, orig, "revert: " + what
        if b.count(new) == 1 and b.count(orig) == 0: print("  already: " + what); continue
        if b.count(orig) != 1: print("  pattern for '%s' not found - different ColorOS build?" % what); sys.exit(1)
        i = b.find(orig); b[i:i + len(new)] = new; done += 1
        print("  patched %s (+0x%x)" % (what, i))
    if not done: sys.exit(3)
    open(sys.argv[3], "wb").write(b)

if __name__ == "__main__":
    main()
