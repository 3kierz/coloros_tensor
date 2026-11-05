#!/usr/bin/env python3
"""dextool.py - tiny dex inspector (no Java needed).
  dextool.py <apk|jar|dex> classes <regex>            list matching classes (and which dex)
  dextool.py <apk|jar|dex> methods <class-regex>      list methods of matching classes
  dextool.py <apk|jar|dex> dis <class-regex> <method-regex>   disassemble (file offsets shown)
  dextool.py <apk|jar|dex> strings <regex>            matching strings
  dextool.py <apk|jar|dex> xref <regex>               methods whose code references a matching string/method/field/type
Environment: DEXF=<regex> limits the search to matching dex entries (e.g. DEXF=classes3.dex) - much faster.
Written for the ColorOS port; formats follow the Dalvik bytecode spec (source.android.com/docs/core/runtime).
"""
import os, sys, re, struct, zipfile

FMT = {}
def _f(rng, name, fmt, kind=None):
    for i, n in zip(rng, name if isinstance(name, list) else [name] * len(rng)):
        FMT[i] = (n, fmt, kind)
_f([0], 'nop', '10x'); _f([1], 'move', '12x'); _f([2], 'move/from16', '22x'); _f([3], 'move/16', '32x')
_f([4], 'move-wide', '12x'); _f([5], 'move-wide/from16', '22x'); _f([6], 'move-wide/16', '32x')
_f([7], 'move-object', '12x'); _f([8], 'move-object/from16', '22x'); _f([9], 'move-object/16', '32x')
_f(range(0xa, 0xe), ['move-result', 'move-result-wide', 'move-result-object', 'move-exception'], '11x')
_f([0xe], 'return-void', '10x'); _f(range(0xf, 0x12), ['return', 'return-wide', 'return-object'], '11x')
_f([0x12], 'const/4', '11n'); _f([0x13], 'const/16', '21s'); _f([0x14], 'const', '31i'); _f([0x15], 'const/high16', '21h')
_f([0x16], 'const-wide/16', '21s'); _f([0x17], 'const-wide/32', '31i'); _f([0x18], 'const-wide', '51l'); _f([0x19], 'const-wide/high16', '21h')
_f([0x1a], 'const-string', '21c', 's'); _f([0x1b], 'const-string/jumbo', '31c', 's'); _f([0x1c], 'const-class', '21c', 't')
_f([0x1d], 'monitor-enter', '11x'); _f([0x1e], 'monitor-exit', '11x'); _f([0x1f], 'check-cast', '21c', 't')
_f([0x20], 'instance-of', '22c', 't'); _f([0x21], 'array-length', '12x'); _f([0x22], 'new-instance', '21c', 't')
_f([0x23], 'new-array', '22c', 't'); _f([0x24], 'filled-new-array', '35c', 't'); _f([0x25], 'filled-new-array/range', '3rc', 't')
_f([0x26], 'fill-array-data', '31t'); _f([0x27], 'throw', '11x'); _f([0x28], 'goto', '10t'); _f([0x29], 'goto/16', '20t')
_f([0x2a], 'goto/32', '30t'); _f([0x2b], 'packed-switch', '31t'); _f([0x2c], 'sparse-switch', '31t')
_f(range(0x2d, 0x32), ['cmpl-float', 'cmpg-float', 'cmpl-double', 'cmpg-double', 'cmp-long'], '23x')
_f(range(0x32, 0x38), ['if-eq', 'if-ne', 'if-lt', 'if-ge', 'if-gt', 'if-le'], '22t')
_f(range(0x38, 0x3e), ['if-eqz', 'if-nez', 'if-ltz', 'if-gez', 'if-gtz', 'if-lez'], '21t')
_f(range(0x3e, 0x44), 'unused', '10x')
_a = ['', '-wide', '-object', '-boolean', '-byte', '-char', '-short']
_f(range(0x44, 0x4b), ['aget' + s for s in _a], '23x'); _f(range(0x4b, 0x52), ['aput' + s for s in _a], '23x')
_f(range(0x52, 0x59), ['iget' + s for s in _a], '22c', 'f'); _f(range(0x59, 0x60), ['iput' + s for s in _a], '22c', 'f')
_f(range(0x60, 0x67), ['sget' + s for s in _a], '21c', 'f'); _f(range(0x67, 0x6e), ['sput' + s for s in _a], '21c', 'f')
_inv = ['invoke-virtual', 'invoke-super', 'invoke-direct', 'invoke-static', 'invoke-interface']
_f(range(0x6e, 0x73), _inv, '35c', 'm'); _f([0x73], 'unused', '10x')
_f(range(0x74, 0x79), [i + '/range' for i in _inv], '3rc', 'm'); _f([0x79, 0x7a], 'unused', '10x')
_un = 'neg-int not-int neg-long not-long neg-float neg-double int-to-long int-to-float int-to-double long-to-int long-to-float long-to-double float-to-int float-to-long float-to-double double-to-int double-to-long double-to-float int-to-byte int-to-char int-to-short'.split()
_f(range(0x7b, 0x90), _un, '12x')
_bin = 'add-int sub-int mul-int div-int rem-int and-int or-int xor-int shl-int shr-int ushr-int add-long sub-long mul-long div-long rem-long and-long or-long xor-long shl-long shr-long ushr-long add-float sub-float mul-float div-float rem-float add-double sub-double mul-double div-double rem-double'.split()
_f(range(0x90, 0xb0), _bin, '23x'); _f(range(0xb0, 0xd0), [b + '/2addr' for b in _bin], '12x')
_l16 = 'add-int rsub-int mul-int div-int rem-int and-int or-int xor-int'.split()
_f(range(0xd0, 0xd8), [b + '/lit16' for b in _l16], '22s')
_l8 = 'add-int rsub-int mul-int div-int rem-int and-int or-int xor-int shl-int shr-int ushr-int'.split()
_f(range(0xd8, 0xe3), [b + '/lit8' for b in _l8], '22b'); _f(range(0xe3, 0xfa), 'unused', '10x')
_f([0xfa], 'invoke-polymorphic', '45cc', 'm'); _f([0xfb], 'invoke-polymorphic/range', '4rcc', 'm')
_f([0xfc], 'invoke-custom', '35c'); _f([0xfd], 'invoke-custom/range', '3rc')
_f([0xfe], 'const-method-handle', '21c'); _f([0xff], 'const-method-type', '21c')
SIZE = {'10x': 1, '12x': 1, '11n': 1, '11x': 1, '10t': 1, '20t': 2, '22x': 2, '21t': 2, '21s': 2, '21h': 2, '21c': 2, '23x': 2,
        '22b': 2, '22t': 2, '22s': 2, '22c': 2, '30t': 3, '32x': 3, '31i': 3, '31t': 3, '31c': 3, '35c': 3, '3rc': 3, '51l': 5,
        '45cc': 4, '4rcc': 4}

def uleb(b, p):
    r = s = 0
    while True:
        x = b[p]; p += 1; r |= (x & 0x7f) << s; s += 7
        if x < 0x80: return r, p

class Dex:
    def __init__(self, b, name='dex'):
        self.b = b; self.name = name
        u = lambda o: struct.unpack_from('<II', b, o)
        self.ns, self.so = u(56); self.nt, self.to = u(64); self.np, self.po = u(72)
        self.nf, self.fo = u(80); self.nm, self.mo = u(88); self.nc, self.co = u(96)
        self._s = {}
    def s(self, i):
        if i not in self._s:
            off = struct.unpack_from('<I', self.b, self.so + 4 * i)[0]
            _, p = uleb(self.b, off); e = self.b.index(b'\0', p)
            self._s[i] = self.b[p:e].decode('utf-8', 'replace')
        return self._s[i]
    def t(self, i): return self.s(struct.unpack_from('<I', self.b, self.to + 4 * i)[0])
    def proto(self, i):
        sh, rt, po = struct.unpack_from('<III', self.b, self.po + 12 * i)
        args = []
        if po:
            n = struct.unpack_from('<I', self.b, po)[0]
            args = [self.t(struct.unpack_from('<H', self.b, po + 4 + 2 * k)[0]) for k in range(n)]
        return '(' + ''.join(args) + ')' + self.t(rt)
    def f(self, i):
        c, ty, n = struct.unpack_from('<HHI', self.b, self.fo + 8 * i)
        return '%s->%s:%s' % (self.t(c), self.s(n), self.t(ty))
    def m(self, i):
        c, pr, n = struct.unpack_from('<HHI', self.b, self.mo + 8 * i)
        return '%s->%s%s' % (self.t(c), self.s(n), self.proto(pr))
    def classes(self):
        for k in range(self.nc):
            o = self.co + 32 * k
            ci, acc, sup, ifo, src, ann, cd, sv = struct.unpack_from('<8I', self.b, o)
            yield self.t(ci), cd
    def methods(self, cd):
        b = self.b
        if not cd: return
        p = cd; sf, p = uleb(b, p); inf, p = uleb(b, p); dm, p = uleb(b, p); vm, p = uleb(b, p)
        for _ in range(sf + inf): _, p = uleb(b, p); _, p = uleb(b, p)
        idx = 0
        for k in range(dm + vm):
            if k == dm: idx = 0
            d, p = uleb(b, p); idx += d; acc, p = uleb(b, p); co, p = uleb(b, p)
            yield idx, acc, co
    def ref(self, kind, i):
        try:
            return {'s': lambda: repr(self.s(i)), 't': lambda: self.t(i), 'f': lambda: self.f(i), 'm': lambda: self.m(i)}[kind]()
        except Exception:
            return '#%d' % i
    def dis(self, co):
        b = self.b
        regs, ins, outs, tries, dbg, n = struct.unpack_from('<HHHHII', b, co)
        base = co + 16; out = ['    .registers %d ins %d  code @0x%x (%d units)' % (regs, ins, base, n)]
        pc = 0
        while pc < n:
            o = base + 2 * pc; op = b[o]; hi = b[o + 1]
            if op == 0 and hi in (1, 2, 3):
                if hi == 1: sz = struct.unpack_from('<H', b, o + 2)[0] * 2 + 4
                elif hi == 2: sz = struct.unpack_from('<H', b, o + 2)[0] * 4 + 2
                else:
                    w, cnt = struct.unpack_from('<HI', b, o + 2); sz = (w * cnt + 1) // 2 + 4
                out.append('    %04x: <payload %d units>' % (pc, sz)); pc += sz; continue
            name, fmt, kind = FMT[op]; sz = SIZE[fmt]
            raw = b[o:o + 2 * sz]
            A = hi & 0xf; B = hi >> 4; AA = hi
            w = lambda k: struct.unpack_from('<H', b, o + 2 * k)[0]
            sw = lambda k: struct.unpack_from('<h', b, o + 2 * k)[0]
            if fmt == '10x': a = ''
            elif fmt == '12x': a = 'v%d, v%d' % (A, B)
            elif fmt == '11n': a = 'v%d, %d' % (A, (B ^ 8) - 8)
            elif fmt == '11x': a = 'v%d' % AA
            elif fmt == '10t': a = '-> %04x' % (pc + ((AA ^ 0x80) - 0x80))
            elif fmt == '20t': a = '-> %04x' % (pc + sw(1))
            elif fmt == '30t': a = '-> %04x' % (pc + struct.unpack_from('<i', b, o + 2)[0])
            elif fmt == '22x': a = 'v%d, v%d' % (AA, w(1))
            elif fmt == '32x': a = 'v%d, v%d' % (w(1), w(2))
            elif fmt == '21t': a = 'v%d, -> %04x' % (AA, pc + sw(1))
            elif fmt == '21s': a = 'v%d, %d' % (AA, sw(1))
            elif fmt == '21h': a = 'v%d, 0x%x' % (AA, w(1))
            elif fmt == '21c': a = 'v%d, %s' % (AA, self.ref(kind, w(1)) if kind else w(1))
            elif fmt == '23x': a = 'v%d, v%d, v%d' % (AA, b[o + 2], b[o + 3])
            elif fmt == '22b': a = 'v%d, v%d, %d' % (AA, b[o + 2], struct.unpack_from('<b', b, o + 3)[0])
            elif fmt == '22t': a = 'v%d, v%d, -> %04x' % (A, B, pc + sw(1))
            elif fmt == '22s': a = 'v%d, v%d, %d' % (A, B, sw(1))
            elif fmt == '22c': a = 'v%d, v%d, %s' % (A, B, self.ref(kind, w(1)))
            elif fmt == '31i': a = 'v%d, %d' % (AA, struct.unpack_from('<i', b, o + 2)[0])
            elif fmt == '31t': a = 'v%d, -> %04x' % (AA, pc + struct.unpack_from('<i', b, o + 2)[0])
            elif fmt == '31c': a = 'v%d, %s' % (AA, self.ref(kind, struct.unpack_from('<I', b, o + 2)[0]))
            elif fmt in ('35c', '45cc'):
                c = B; g = A; r = w(2)
                regs_ = [r & 0xf, (r >> 4) & 0xf, (r >> 8) & 0xf, r >> 12, g][:c]
                a = '{%s}, %s' % (', '.join('v%d' % x for x in regs_), self.ref(kind, w(1)) if kind else w(1))
            elif fmt in ('3rc', '4rcc'): a = '{v%d .. v%d}, %s' % (w(2), w(2) + AA - 1, self.ref(kind, w(1)) if kind else w(1))
            elif fmt == '51l': a = 'v%d, %d' % (AA, struct.unpack_from('<q', b, o + 2)[0])
            out.append('    %04x: %-24s %-28s %s' % (pc, raw.hex(), name, a))
            pc += sz
        return '\n'.join(out)

def load(path):
    if path.endswith('.dex'): return [Dex(open(path, 'rb').read(), path)]
    z = zipfile.ZipFile(path)
    return [Dex(z.read(n), n) for n in sorted(z.namelist(), key=lambda x: (len(x), x)) if re.fullmatch(r'classes\d*\.dex', n)]

def main():
    path, cmd = sys.argv[1], sys.argv[2]; rx = re.compile(sys.argv[3])
    for d in [x for x in load(path) if re.fullmatch(os.environ.get("DEXF", ".*"), x.name)]:
        if cmd == 'strings':
            for i in range(d.ns):
                s = d.s(i)
                if rx.search(s): print('%s: %r' % (d.name, s))
            continue
        for cname, cd in d.classes():
            if cmd == 'classes':
                if rx.search(cname): print(d.name, cname)
                continue
            if cmd in ('methods', 'dis') and not rx.search(cname): continue
            for idx, acc, co in d.methods(cd):
                mn = d.m(idx)
                if cmd == 'methods': print(d.name, mn, 'code@0x%x' % (co + 16) if co else '')
                elif cmd == 'dis':
                    if re.search(sys.argv[4], mn.split('->', 1)[1]) and co:
                        print('%s %s' % (d.name, mn)); print(d.dis(co))
                elif cmd == 'xref' and co:
                    txt = d.dis(co)
                    hits = [l for l in txt.splitlines()[1:] if rx.search(l.split(None, 3)[-1] if len(l.split(None, 3)) > 3 else '')]
                    if hits:
                        print('%s %s' % (d.name, mn))
                        for h in hits[:6]: print('   ', h.strip())

if __name__ == '__main__':
    main()
