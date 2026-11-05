#!/usr/bin/env python3
"""a64.py - tiny AArch64 helper for ColorOS native libraries (no binutils needed).
  a64.py lib.so xref <string>          code addresses that build the address of <string> (ADRP+ADD/LDR)
  a64.py lib.so dis <vaddr> [count]    disassemble count instructions (common branch/compare/move/load forms)
Only the instruction forms needed to find and patch simple conditions are decoded; others print as .word.
"""
import struct, sys

def elf(path):
    b = open(path, 'rb').read()
    phoff, = struct.unpack_from('<Q', b, 0x20); phentsize, phnum = struct.unpack_from('<HH', b, 0x36)
    segs = []
    for i in range(phnum):
        t, fl, off, va, pa, fs, ms, al = struct.unpack_from('<IIQQQQQQ', b, phoff + i * phentsize)
        if t == 1: segs.append((off, va, fs, fl))
    return b, segs

def off2va(segs, o):
    for off, va, fs, fl in segs:
        if off <= o < off + fs: return va + o - off
def va2off(segs, v):
    for off, va, fs, fl in segs:
        if va <= v < va + fs: return off + v - va

def sx(v, bits): return v - (1 << bits) if v & (1 << (bits - 1)) else v
CC = 'eq ne cs cc mi pl vs vc hi ls ge lt gt le al nv'.split()
def R(n, w=True): return ('x' if w else 'w') + str(n) if n != 31 else ('xzr' if w else 'wzr')

def dis1(i, pc):
    if (i & 0x9f000000) == 0x90000000:
        imm = ((i >> 29) & 3) | (((i >> 5) & 0x7ffff) << 2)
        return 'adrp %s, #0x%x' % (R(i & 31), (pc & ~0xfff) + (sx(imm, 21) << 12))
    if (i & 0x9f000000) == 0x10000000:
        imm = ((i >> 29) & 3) | (((i >> 5) & 0x7ffff) << 2)
        return 'adr %s, #0x%x' % (R(i & 31), pc + sx(imm, 21))
    if (i & 0x7f800000) == 0x11000000:
        sf = i >> 31; sh = (i >> 22) & 1; imm = ((i >> 10) & 0xfff) << (12 * sh)
        return 'add %s, %s, #0x%x' % (R(i & 31, sf), R((i >> 5) & 31, sf), imm)
    if (i & 0x7f800000) == 0x71000000 and (i & 31) == 31:
        sf = i >> 31; sh = (i >> 22) & 1; imm = ((i >> 10) & 0xfff) << (12 * sh)
        return 'cmp %s, #0x%x' % (R((i >> 5) & 31, sf), imm)
    if (i & 0x7f800000) == 0x31000000 and (i & 31) == 31:
        sf = i >> 31; imm = (i >> 10) & 0xfff
        return 'cmn %s, #0x%x' % (R((i >> 5) & 31, sf), imm)
    if (i & 0xff000010) == 0x54000000:
        return 'b.%s #0x%x' % (CC[i & 15], pc + (sx((i >> 5) & 0x7ffff, 19) << 2))
    if (i & 0x7e000000) == 0x34000000:
        sf = i >> 31; op = 'cbnz' if (i >> 24) & 1 else 'cbz'
        return '%s %s, #0x%x' % (op, R(i & 31, sf), pc + (sx((i >> 5) & 0x7ffff, 19) << 2))
    if (i & 0x7e000000) == 0x36000000:
        bit = ((i >> 31) << 5) | ((i >> 19) & 31); op = 'tbnz' if (i >> 24) & 1 else 'tbz'
        return '%s %s, #%d, #0x%x' % (op, R(i & 31, bit > 31), bit, pc + (sx((i >> 5) & 0x3fff, 14) << 2))
    if (i & 0xfc000000) == 0x14000000: return 'b #0x%x' % (pc + (sx(i & 0x3ffffff, 26) << 2))
    if (i & 0xfc000000) == 0x94000000: return 'bl #0x%x' % (pc + (sx(i & 0x3ffffff, 26) << 2))
    if (i & 0xfffffc1f) == 0xd63f0000: return 'blr %s' % R((i >> 5) & 31)
    if i == 0xd65f03c0: return 'ret'
    if i == 0xd503201f: return 'nop'
    if (i & 0x7f800000) == 0x52800000 or (i & 0x7f800000) == 0x12800000:
        sf = i >> 31; hw = (i >> 21) & 3; imm = ((i >> 5) & 0xffff) << (16 * hw)
        return ('movz' if (i >> 30) & 1 else 'movn') + ' %s, #0x%x' % (R(i & 31, sf), imm)
    if (i & 0x7f200000) == 0x2a000000 and ((i >> 5) & 31) == 31:
        sf = i >> 31; return 'mov %s, %s' % (R(i & 31, sf), R((i >> 16) & 31, sf))
    if (i & 0x7f200000) == 0x6a000000 and (i & 31) == 31:
        sf = i >> 31; return 'tst %s, %s' % (R((i >> 5) & 31, sf), R((i >> 16) & 31, sf))
    if (i & 0x7f800000) == 0x72000000 and (i & 31) == 31:
        return 'tst(imm) %s, #<bitmask %03x>' % (R((i >> 5) & 31, i >> 31), (i >> 10) & 0x1fff)
    if (i & 0x7f200000) == 0x6b000000 and (i & 31) == 31:
        sf = i >> 31; return 'cmp %s, %s' % (R((i >> 5) & 31, sf), R((i >> 16) & 31, sf))
    if (i & 0x3b000000) == 0x39000000:
        size = i >> 30; opc = (i >> 22) & 3; imm = ((i >> 10) & 0xfff) << size
        nm = {0: 'str', 1: 'ldr'}.get(opc, 'ldrs'); sfx = ['b', 'h', '', ''][size]
        rt = R(i & 31, size == 3)
        return '%s%s %s, [%s, #0x%x]' % (nm, sfx, rt, R((i >> 5) & 31), imm)
    if (i & 0x1f800000) == 0x13000000 or (i & 0x7f800000) == 0x53000000: return 'ubfm/sbfm 0x%08x' % i
    if (i & 0x1fe00000) == 0x1a800000:
        sf = i >> 31; return 'csel/csinc %s, %s, %s, %s' % (R(i & 31, sf), R((i >> 5) & 31, sf), R((i >> 16) & 31, sf), CC[(i >> 12) & 15])
    return '.word 0x%08x' % i

def main():
    path, cmd = sys.argv[1], sys.argv[2]
    b, segs = elf(path)
    if cmd == 'xref':
        s = sys.argv[3].encode(); o = b.find(s)
        while o > 0 and b[o - 1] != 0: o -= 1
        target = off2va(segs, o); print('string @ file 0x%x va 0x%x' % (o, target))
        for off, va, fs, fl in segs:
            if not fl & 1: continue
            for k in range(0, fs - 8, 4):
                i, = struct.unpack_from('<I', b, off + k)
                if (i & 0x9f000000) != 0x90000000: continue
                pc = va + k; rd = i & 31
                imm = ((i >> 29) & 3) | (((i >> 5) & 0x7ffff) << 2)
                page = (pc & ~0xfff) + (sx(imm, 21) << 12)
                if page != target & ~0xfff: continue
                for j in range(1, 6):
                    n, = struct.unpack_from('<I', b, off + k + 4 * j)
                    if (n & 0xff800000) == 0x91000000 and ((n >> 5) & 31) == rd and page + ((n >> 10) & 0xfff) == target:
                        print('  ref at 0x%x' % pc); break
    elif cmd == 'dis':
        v = int(sys.argv[3], 16); n = int(sys.argv[4]) if len(sys.argv) > 4 else 40
        o = va2off(segs, v)
        for k in range(n):
            i, = struct.unpack_from('<I', b, o + 4 * k)
            print('%8x: %08x  %s' % (v + 4 * k, i, dis1(i, v + 4 * k)))

if __name__ == '__main__':
    main()
