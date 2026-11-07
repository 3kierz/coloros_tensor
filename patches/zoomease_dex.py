#!/usr/bin/env python3
"""zoomease_dex.py - writes the extra dex for OPPO Camera's animated zoom buttons (v39).
usage: zoomease_dex.py <out.dex>
       zoomease_dex.py --apk <OplusCamera.apk> <out.apk>   (adds it as the next classesN.dex, stored)

One class, Lcom/oplus/camera/feature/zoom/ui/dz; (implements Supplier and ValueAnimator.AnimatorUpdateListener).
OplusCamera's classes12.dex is patched (dexpatch camuw) so that
  - ZoomUIManager.onZoomClick's log lambda 'new d1(value, fromClickView)' creates a dz instead (the type name
    "Lcom/oplus/camera/feature/zoom/ui/d1;" in classes12.dex is renamed to ".../dz;", same length and string order;
    d1 itself lives in classes24.dex and is untouched): dz remembers the tapped zoom value,
  - ZoomMode.getRealZoomRatio(ui) (hl/h.g, called for every zoom request) returns 'new dz(-ui, false).get()'.
For a request with the tapped value, dz starts a 300 ms ValueAnimator from the last zoom it returned and returns
that last zoom (no jump); every animation frame calls ZoomPresenter.T3(f, f, true) (the normal zoom change path,
presenters found through gb/e1$a.a), whose requests pass through unchanged. Any other request (drag, pinch,
capture) cancels a running animation and passes through.

Java equivalent:
  public final class dz implements Supplier, AnimatorUpdateListener {
    public static float last, clickT; public static long clickTime; public static ValueAnimator anim;
    public static boolean tick; public float a; public boolean b; public Object r;
    public dz(float v, boolean z) {
      a = v; b = z;
      if (!(v < 0)) { if (z) { clickT = v; clickTime = SystemClock.uptimeMillis(); } return; }
      float ui = -v, res = ui;
      if (!tick) {
        if (anim != null) { anim.cancel(); anim = null; }
        if (clickT == ui) { clickT = 0;
          if (SystemClock.uptimeMillis() - clickTime < 1000 && last > 0 && Math.abs(ui - last) >= 0.05f) {
            res = last; ValueAnimator va = ValueAnimator.ofFloat(new float[] {last, ui});
            va.setDuration(300); va.setInterpolator(new DecelerateInterpolator());
            va.addUpdateListener(new dz(0, false)); anim = va; va.start(); } } }
      last = res; r = Float.valueOf(res);
    }
    public Object get() { return r != null ? r : "onZoomClick, clickValue: " + a + ", fromClickView: " + b; }
    public void onAnimationUpdate(ValueAnimator va) {
      float f = (Float) va.getAnimatedValue();
      try { for (Object m : gb.e1.a.a.values()) { il.g0 p = ((gb.e1) m).Z();
              if (p != null) { tick = true; p.T3(f, f, true); tick = false; } } }
      catch (Throwable t) { tick = false; }
    }
  }
"""
import hashlib, struct, sys, zlib

CLS = "Lcom/oplus/camera/feature/zoom/ui/dz;"
OBJ, STR, FLT, VA = "Ljava/lang/Object;", "Ljava/lang/String;", "Ljava/lang/Float;", "Landroid/animation/ValueAnimator;"
SB, SUP, UPD = "Ljava/lang/StringBuilder;", "Ljava/util/function/Supplier;", "Landroid/animation/ValueAnimator$AnimatorUpdateListener;"
DEC, TI = "Landroid/view/animation/DecelerateInterpolator;", "Landroid/animation/TimeInterpolator;"
MGR, MAP, PRES = "Lgb/e1$a;", "Ljava/util/concurrent/ConcurrentHashMap;", "Lil/g0;"

def uleb(v):
    out = bytearray()
    while True:
        b = v & 0x7f; v >>= 7
        if v: out.append(b | 0x80)
        else: out.append(b); return bytes(out)

def mutf8(s): return s.encode("utf-8")      # ASCII only here

class Pool:
    def __init__(self): self.strings, self.types, self.protos, self.fields, self.methods = set(), set(), set(), set(), set()
    def s(self, x): self.strings.add(x); return ("s", x)
    def t(self, x): self.s(x); self.types.add(x); return ("t", x)
    def p(self, ret, *args):
        self.t(ret); [self.t(a) for a in args]; self.s(shorty(ret, args)); self.protos.add((ret, args)); return (ret, args)
    def f(self, cls, name, typ): self.t(cls); self.t(typ); self.s(name); self.fields.add((cls, name, typ)); return ("f", (cls, name, typ))
    def m(self, cls, name, ret, *args):
        self.t(cls); self.s(name); pr = self.p(ret, *args); self.methods.add((cls, name, pr)); return ("m", (cls, name, pr))

def shorty(ret, args):
    c = lambda t: "L" if t[0] in "L[" else t
    return c(ret) + "".join(c(a) for a in args)

P = Pool()
# fields
F_last, F_clickT = P.f(CLS, "last", "F"), P.f(CLS, "clickT", "F")
F_clickTime, F_anim, F_tick = P.f(CLS, "clickTime", "J"), P.f(CLS, "anim", VA), P.f(CLS, "tick", "Z")
F_a, F_b, F_r = P.f(CLS, "a", "F"), P.f(CLS, "b", "Z"), P.f(CLS, "r", OBJ)
F_mgrmap = P.f(MGR, "a", MAP)
# methods
M_init, M_get, M_upd = P.m(CLS, "<init>", "V", "F", "Z"), P.m(CLS, "get", OBJ), P.m(CLS, "onAnimationUpdate", "V", VA)
M_objinit = P.m(OBJ, "<init>", "V")
M_uptime = P.m("Landroid/os/SystemClock;", "uptimeMillis", "J")
M_cancel, M_start = P.m(VA, "cancel", "V"), P.m(VA, "start", "V")
M_ofFloat = P.m(VA, "ofFloat", VA, "[F")
M_setDur = P.m(VA, "setDuration", VA, "J")
M_setInt = P.m(VA, "setInterpolator", "V", TI)
M_addUpd = P.m(VA, "addUpdateListener", "V", UPD)
M_animVal = P.m(VA, "getAnimatedValue", OBJ)
M_decinit = P.m(DEC, "<init>", "V")
M_abs = P.m("Ljava/lang/Math;", "abs", "F", "F")
M_fval, M_fof = P.m(FLT, "floatValue", "F"), P.m(FLT, "valueOf", FLT, "F")
M_sbinit = P.m(SB, "<init>", "V", STR)
M_appF, M_appS, M_appZ = P.m(SB, "append", SB, "F"), P.m(SB, "append", SB, STR), P.m(SB, "append", SB, "Z")
M_tostr = P.m(SB, "toString", STR)
M_values = P.m(MAP, "values", "Ljava/util/Collection;")
M_iter = P.m("Ljava/util/Collection;", "iterator", "Ljava/util/Iterator;")
M_hasNext = P.m("Ljava/util/Iterator;", "hasNext", "Z")
M_next = P.m("Ljava/util/Iterator;", "next", OBJ)
M_Z = P.m("Lgb/e1;", "Z", PRES)
M_T3 = P.m(PRES, "T3", "V", "F", "F", "Z")
T_F_arr, T_FLT, T_DEC, T_CLS, T_SB, T_E1 = P.t("[F"), P.t(FLT), P.t(DEC), P.t(CLS), P.t(SB), P.t("Lgb/e1;")
S1, S2 = P.s("onZoomClick, clickValue: "), P.s(", fromClickView: ")
for x in (SUP, UPD): P.t(x)
P.t("Ljava/lang/Throwable;")

# ---- index tables (sorted as the dex format requires)
strings = sorted(P.strings, key=lambda s: s.encode("utf-16-be"))
sidx = {s: i for i, s in enumerate(strings)}
types = sorted(P.types, key=lambda t: sidx[t]); tidx = {t: i for i, t in enumerate(types)}
protos = sorted(P.protos, key=lambda p: (tidx[p[0]], [tidx[a] for a in p[1]])); pidx = {p: i for i, p in enumerate(protos)}
fields = sorted(P.fields, key=lambda f: (tidx[f[0]], sidx[f[1]], tidx[f[2]])); fidx = {f: i for i, f in enumerate(fields)}
methods = sorted(P.methods, key=lambda m: (tidx[m[0]], sidx[m[1]], pidx[m[2]])); midx = {m: i for i, m in enumerate(methods)}
def ref(r):
    k, v = r
    return {"s": sidx, "t": tidx, "f": fidx, "m": midx}[k][v]

# ---- tiny assembler (only the formats used)
class Asm:
    def __init__(self): self.items, self.labels = [], {}
    def L(self, name): self.labels[name] = sum(len(i) if isinstance(i, list) else i[0] for i in self.items)
    def u(self, *units): self.items.append(list(units))
    def br(self, size, fn): self.items.append((size, fn))     # branch: fn(offset_of_self, labels) -> units
    def code(self):
        out, pos = [], 0
        for it in self.items:
            if isinstance(it, list): out += it; pos += len(it)
            else: out += it[1](pos, self.labels); pos += it[0]
        return out
def op(o, aa=0): return o | (aa << 8)
def i12x(o, a, b): return op(o, (b << 4) | a)
def i35c(a, o, idx, regs):
    regs = list(regs) + [0] * (5 - len(regs))
    return [op(o, (len([r for r in a]) << 4) | 0) if False else op(o, (a << 4) | regs[4]), idx, regs[0] | (regs[1] << 4) | (regs[2] << 8) | (regs[3] << 12)]
def inv(A, o, r, *regs): A.u(*i35c(len(regs), o, ref(r), regs))
INVV, INVS, INVD, INVI = 0x6e, 0x71, 0x70, 0x72
def t21(o, a, lab): return lambda pos, L: [op(o, a), (L[lab] - pos) & 0xffff]
def t22(o, a, b, lab): return lambda pos, L: [op(o, (b << 4) | a), (L[lab] - pos) & 0xffff]
def goto16(lab): return lambda pos, L: [op(0x29), (L[lab] - pos) & 0xffff]
def const4(a, v): return op(0x12, ((v & 0xf) << 4) | a)
def c31(o, a, v): return [op(o, a), v & 0xffff, (v >> 16) & 0xffff]
def x23(o, a, b, c): return [op(o, a), b | (c << 8)]
def r21c(o, a, r): return [op(o, a), ref(r)]
def r22c(o, a, b, r): return [op(o, (b << 4) | a), ref(r)]

# <init>(FZ)V : registers v0..v7 locals, v8 this, v9 f, v10 z
A = Asm()
inv(A, INVD, M_objinit, 8)
A.u(*r22c(0x59, 9, 8, F_a))                 # iput v9 -> this.a
A.u(*r22c(0x5c, 10, 8, F_b))                # iput-boolean v10 -> this.b
A.u(const4(0, 0))
A.u(*x23(0x2e, 1, 9, 0))                    # cmpg-float v1, v9, v0  (NaN -> 1)
A.br(2, t21(0x3a, 1, "query"))              # if-ltz v1, :query
A.br(2, t21(0x38, 10, "ret"))               # if-eqz v10, :ret
A.u(*r21c(0x67, 9, F_clickT))               # sput v9 clickT
inv(A, INVS, M_uptime)
A.u(op(0x0b, 0))                            # move-result-wide v0
A.u(*r21c(0x68, 0, F_clickTime))            # sput-wide v0
A.L("ret"); A.u(op(0x0e))
A.L("query")
A.u(i12x(0x7f, 2, 9))                       # neg-float v2, v9 (ui)
A.u(i12x(0x01, 3, 2))                       # move v3, v2 (res)
A.u(*r21c(0x63, 0, F_tick))                 # sget-boolean v0
A.br(2, t21(0x39, 0, "done"))               # if-nez v0, :done
A.u(*r21c(0x62, 0, F_anim))                 # sget-object v0
A.br(2, t21(0x38, 0, "noanim"))
inv(A, INVV, M_cancel, 0)
A.u(const4(0, 0))
A.u(*r21c(0x69, 0, F_anim))                 # sput-object v0 (null)
A.L("noanim")
A.u(*r21c(0x60, 0, F_clickT))               # sget v0
A.u(*x23(0x2d, 0, 0, 2))                    # cmpl-float v0, v0, v2
A.br(2, t21(0x39, 0, "done"))
A.u(const4(0, 0))
A.u(*r21c(0x67, 0, F_clickT))               # clickT = 0
inv(A, INVS, M_uptime)
A.u(op(0x0b, 0))                            # move-result-wide v0
A.u(*r21c(0x61, 4, F_clickTime))            # sget-wide v4
A.u(i12x(0xbc, 0, 4))                       # sub-long/2addr v0, v4
A.u(op(0x16, 4), 1000)                      # const-wide/16 v4, 1000
A.u(*x23(0x31, 0, 0, 4))                    # cmp-long v0, v0, v4
A.br(2, t21(0x3b, 0, "done"))               # if-gez v0, :done
A.u(*r21c(0x60, 4, F_last))                 # sget v4 last
A.u(const4(0, 0))
A.u(*x23(0x2e, 0, 4, 0))                    # cmpg-float v0, v4, v0
A.br(2, t21(0x3d, 0, "done"))               # if-lez v0, :done
A.u(*x23(0xa7, 0, 2, 4))                    # sub-float v0, v2, v4
inv(A, INVS, M_abs, 0)
A.u(op(0x0a, 0))                            # move-result v0
A.u(*c31(0x14, 1, 0x3d4ccccd))              # const v1, 0.05f
A.u(*x23(0x2e, 0, 0, 1))                    # cmpg-float v0, v0, v1
A.br(2, t21(0x3a, 0, "done"))               # if-ltz v0, :done
A.u(i12x(0x01, 3, 4))                       # move v3, v4 (res = last)
A.u(const4(0, 2))
A.u(*r22c(0x23, 0, 0, T_F_arr))             # new-array v0, v0, [F
A.u(const4(1, 0)); A.u(*x23(0x4b, 4, 0, 1)) # aput v4, v0, v1
A.u(const4(1, 1)); A.u(*x23(0x4b, 2, 0, 1)) # aput v2, v0, v1
inv(A, INVS, M_ofFloat, 0)
A.u(op(0x0c, 0))                            # move-result-object v0
A.u(op(0x16, 4), 300)                       # const-wide/16 v4, 300
inv(A, INVV, M_setDur, 0, 4, 5)
A.u(*r21c(0x22, 1, T_DEC)); inv(A, INVD, M_decinit, 1)
inv(A, INVV, M_setInt, 0, 1)
A.u(*r21c(0x22, 1, T_CLS)); A.u(const4(4, 0)); A.u(const4(5, 0)); inv(A, INVD, M_init, 1, 4, 5)
inv(A, INVV, M_addUpd, 0, 1)
A.u(*r21c(0x69, 0, F_anim))
inv(A, INVV, M_start, 0)
A.L("done")
A.u(*r21c(0x67, 3, F_last))                 # sput v3 last
inv(A, INVS, M_fof, 3)
A.u(op(0x0c, 0))
A.u(*r22c(0x5b, 0, 8, F_r))                 # iput-object v0 -> this.r
A.u(op(0x0e))
code_init = (11, 3, 3, A.code(), b"")

# get() : v0, v1 locals, v2 this
A = Asm()
A.u(*r22c(0x54, 0, 2, F_r))
A.br(2, t21(0x38, 0, "str"))
A.u(op(0x11, 0))
A.L("str")
A.u(*r21c(0x22, 0, T_SB)); A.u(*r21c(0x1a, 1, S1)); inv(A, INVD, M_sbinit, 0, 1)
A.u(*r22c(0x52, 1, 2, F_a)); inv(A, INVV, M_appF, 0, 1)
A.u(*r21c(0x1a, 1, S2)); inv(A, INVV, M_appS, 0, 1)
A.u(*r22c(0x55, 1, 2, F_b)); inv(A, INVV, M_appZ, 0, 1)
inv(A, INVV, M_tostr, 0); A.u(op(0x0c, 0)); A.u(op(0x11, 0))
code_get = (3, 1, 2, A.code(), b"")

# onAnimationUpdate(ValueAnimator) : v0..v3 locals, v4 this, v5 va ; try { loop } catch-all -> tick = false
A = Asm()
inv(A, INVV, M_animVal, 5); A.u(op(0x0c, 0))
A.u(*r21c(0x1f, 0, T_FLT)); inv(A, INVV, M_fval, 0); A.u(op(0x0a, 0))
A.L("try_start")
A.u(*r21c(0x62, 1, F_mgrmap))
inv(A, INVV, M_values, 1); A.u(op(0x0c, 1))
inv(A, INVI, M_iter, 1); A.u(op(0x0c, 1))
A.L("loop")
inv(A, INVI, M_hasNext, 1); A.u(op(0x0a, 2))
A.br(2, t21(0x38, 2, "end"))
inv(A, INVI, M_next, 1); A.u(op(0x0c, 2))
A.u(*r21c(0x1f, 2, T_E1))
inv(A, INVV, M_Z, 2); A.u(op(0x0c, 2))
A.br(2, t21(0x38, 2, "loop"))
A.u(const4(3, 1)); A.u(*r21c(0x6a, 3, F_tick))
inv(A, INVV, M_T3, 2, 0, 0, 3)
A.u(const4(3, 0)); A.u(*r21c(0x6a, 3, F_tick))
A.br(2, goto16("loop"))
A.L("end")
A.L("try_end")
A.u(op(0x0e))
A.L("handler")
A.u(op(0x0d, 2))                            # move-exception v2
A.u(const4(3, 0)); A.u(*r21c(0x6a, 3, F_tick))
A.u(op(0x0e))
upd_units = A.code(); Lb = A.labels
tries = struct.pack("<IHH", Lb["try_start"], Lb["try_end"] - Lb["try_start"], 1)   # handler at byte 1 of the list
handlers = uleb(1) + bytes([0x00]) + uleb(Lb["handler"])   # list size 1; handler size 0 (catch-all only) -> sleb 0
code_upd = (6, 2, 4, upd_units, (tries, handlers))

# ---- layout
def align(b, n):
    while len(b) % n: b.append(0)
HDR = 0x70
n_s, n_t, n_p, n_f, n_m = len(strings), len(types), len(protos), len(fields), len(methods)
off = HDR
o_sid = off; off += 4 * n_s
o_tid = off; off += 4 * n_t
o_pid = off; off += 12 * n_p
o_fid = off; off += 8 * n_f
o_mid = off; off += 8 * n_m
o_cdef = off; off += 32
data_start = off
data = bytearray()
def doff(): return data_start + len(data)

# type lists (proto params + interfaces)
tl_off = {}
tlists = sorted({p[1] for p in protos if p[1]} | {(SUP, UPD)}, key=lambda l: [tidx[x] for x in l])
o_tl = None
for l in tlists:
    align(data, 4)
    if o_tl is None: o_tl = doff()
    tl_off[l] = doff()
    data += struct.pack("<I", len(l)) + b"".join(struct.pack("<H", tidx[x]) for x in l)
align(data, 4)
# code items
o_code = doff(); code_off = {}
for key, (regs, ins, outs, units, tr) in (("init", code_init), ("get", code_get), ("upd", code_upd)):
    align(data, 4)
    code_off[key] = doff()
    ntries = 1 if tr else 0
    data += struct.pack("<HHHHII", regs, ins, outs, ntries, 0, len(units))
    data += b"".join(struct.pack("<H", u) for u in units)
    if tr:
        if len(units) % 2: data += b"\0\0"
        data += tr[0] + tr[1]
# string data
o_sdata = doff(); sdat_off = {}
for s in strings:
    sdat_off[s] = doff(); b = mutf8(s); data += uleb(len(s)) + b + b"\0"
# class data
o_cdata = doff()
static_f = sorted([F_last[1], F_clickT[1], F_clickTime[1], F_anim[1], F_tick[1]], key=lambda f: fidx[f])
inst_f = sorted([F_a[1], F_b[1], F_r[1]], key=lambda f: fidx[f])
direct = [(M_init[1], 0x10001, "init")]
virtual = sorted([(M_get[1], 0x1, "get"), (M_upd[1], 0x1, "upd")], key=lambda m: midx[m[0]])
cd = bytearray(uleb(len(static_f)) + uleb(len(inst_f)) + uleb(len(direct)) + uleb(len(virtual)))
for lst, acc in ((static_f, 0x9), (inst_f, 0x1)):
    prev = 0
    for f in lst: cd += uleb(fidx[f] - prev) + uleb(acc); prev = fidx[f]
for lst in (direct, virtual):
    prev = 0
    for m, acc, key in lst: cd += uleb(midx[m] - prev) + uleb(acc) + uleb(code_off[key]); prev = midx[m]
data += cd
# map list
align(data, 4)
o_map = doff()
items = [(0x0000, 1, 0), (0x0001, n_s, o_sid), (0x0002, n_t, o_tid), (0x0003, n_p, o_pid), (0x0004, n_f, o_fid),
         (0x0005, n_m, o_mid), (0x0006, 1, o_cdef), (0x1001, len(tlists), o_tl), (0x2001, 3, o_code),
         (0x2002, n_s, o_sdata), (0x2000, 1, o_cdata), (0x1000, 1, o_map)]
items.sort(key=lambda x: x[2])
data += struct.pack("<I", len(items)) + b"".join(struct.pack("<HHII", t, 0, n, o) for t, n, o in items)
file_size = data_start + len(data)

out = bytearray(HDR)
for s in strings: out += struct.pack("<I", sdat_off[s])
for t in types: out += struct.pack("<I", sidx[t])
for p in protos: out += struct.pack("<III", sidx[shorty(*p)], tidx[p[0]], tl_off[p[1]] if p[1] else 0)
for f in fields: out += struct.pack("<HHI", tidx[f[0]], tidx[f[2]], sidx[f[1]])
for m in methods: out += struct.pack("<HHI", tidx[m[0]], pidx[m[2]], sidx[m[1]])
out += struct.pack("<8I", tidx[CLS], 0x11, tidx[OBJ], tl_off[(SUP, UPD)], 0xffffffff, 0, o_cdata, 0)
assert len(out) == data_start
out += data
struct.pack_into("<8sII", out, 0, b"dex\n035\0", 0, 0)
struct.pack_into("<IIIIII", out, 32, file_size, HDR, 0x12345678, 0, 0, o_map)
struct.pack_into("<IIIIIIIIIIIIII", out, 56, n_s, o_sid, n_t, o_tid, n_p, o_pid, n_f, o_fid, n_m, o_mid, 1, o_cdef,
                 len(data), data_start)
out[12:32] = hashlib.sha1(out[32:]).digest()
struct.pack_into("<I", out, 8, zlib.adler32(bytes(out[12:])) & 0xffffffff)
def add_to_apk(src, dst, dex):
    apk = open(src, "rb").read()
    eocd = apk.rfind(b"PK\x05\x06")
    n_ent, cd_size, cd_off = struct.unpack_from("<HII", apk, eocd + 10)
    cd = apk[cd_off:cd_off + cd_size]
    names, p = [], 0
    for _ in range(n_ent):
        nlen, xlen, clen = struct.unpack_from("<HHH", cd, p + 28)
        names.append(cd[p + 46:p + 46 + nlen].decode()); p += 46 + nlen + xlen + clen
    for nm in names:
        if nm.startswith("classes") and nm.endswith(".dex"):
            pass
    if any(nm.startswith("classes") and nm.endswith(".dex") and zipdex_is(apk, cd, nm, dex) for nm in names):
        print("  already: %s contains the zoom animation dex" % src); sys.exit(3)
    k = 2
    while "classes%d.dex" % k in names: k += 1
    name = ("classes%d.dex" % k).encode()
    # APK signing block (v2/v3) sits right before the central directory; keep it there
    blk = cd_off
    if apk[cd_off - 16:cd_off] == b"APK Sig Block 42":
        blk = cd_off - struct.unpack_from("<Q", apk, cd_off - 24)[0] - 8
    crc = zlib.crc32(dex) & 0xffffffff
    lho = blk
    pad = (-(lho + 30 + len(name))) % 4            # 4-byte aligned dex data (stored, mmap-able)
    local = struct.pack("<IHHHHHIIIHH", 0x04034b50, 20, 0, 0, 0, 0x21, crc, len(dex), len(dex), len(name), pad) + name + b"\0" * pad
    shift = len(local) + len(dex)
    central = struct.pack("<IHHHHHHIIIHHHHHII", 0x02014b50, 20, 20, 0, 0, 0, 0x21, crc, len(dex), len(dex),
                          len(name), 0, 0, 0, 0, 0, lho) + name
    new_cd_off = cd_off + shift
    eocd_rec = bytearray(apk[eocd:])
    struct.pack_into("<HHII", eocd_rec, 8, n_ent + 1, n_ent + 1, cd_size + len(central), new_cd_off)
    out = apk[:blk] + local + dex + apk[blk:cd_off] + cd + central + bytes(eocd_rec)
    open(dst, "wb").write(out)
    print("  %s: added %s (%d bytes, animated zoom buttons)" % (dst.rsplit("/", 1)[-1], name.decode(), len(dex)))

def zipdex_is(apk, cd, nm, dex):
    p = 0
    while p < len(cd):
        nlen, xlen, clen = struct.unpack_from("<HHH", cd, p + 28)
        if cd[p + 46:p + 46 + nlen].decode() == nm:
            usize = struct.unpack_from("<I", cd, p + 24)[0]; lho = struct.unpack_from("<I", cd, p + 42)[0]
            ln, lx = struct.unpack_from("<HH", apk, lho + 26)
            return usize == len(dex) and apk[lho + 30 + ln + lx:lho + 30 + ln + lx + usize] == dex
        p += 46 + nlen + xlen + clen
    return False

if sys.argv[1] == "--apk":
    add_to_apk(sys.argv[2], sys.argv[3], bytes(out))
else:
    open(sys.argv[1], "wb").write(out)
    print("  %s: %d bytes, class %s" % (sys.argv[1].rsplit("/", 1)[-1], len(out), CLS))
