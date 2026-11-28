#!/usr/bin/env python3
"""pixelcam_framework.py - framework.jar: Pixel Camera sees a Pixel identity, every other app sees the port's (v42).

usage: pixelcam_framework.py <in framework.jar> <out framework.jar> <java> <apktool.jar> <work dir>
       exit 0 = patched, 3 = already patched, 1 = failed (in.jar left alone)

Pixel Camera (com.google.android.GoogleCamera) identifies the phone by android.os.Build (MANUFACTURER, DEVICE, ...) and
refuses to run on anything but a Pixel ("Device is not recognized or not supported"). The port is OPPO / OP5E17L1 on
purpose (ColorOS and its apps), so only Pixel Camera's own process gets the Pixel vendor's identity:
  classes.dex   android.app.Instrumentation.newApplication(ClassLoader, String, Context) - every app's Application
                is created here before its providers - first calls a new colorportPixelCameraProps(Context): for that
                package only, Build.X = SystemProperties.get(<Pixel vendor prop>, Build.X) for MANUFACTURER, BRAND,
                MODEL, DEVICE, PRODUCT, FINGERPRINT (ro.product.vendor.*, ro.vendor.build.fingerprint).
  classes3.dex  android.os.Build: those six fields lose ACC_FINAL. Android 17's ART refuses writes to final fields
                (reflection: the write fails, an app process is even SIGKILLed), so the usual reflection trick of
                custom ROMs no longer works; apps only read these fields, so non-final changes nothing for them.
The dex files are disassembled and rebuilt with Apktool (smali); other entries are copied unchanged (same compression,
stored entries 4-byte aligned like zipalign). Tested live on the Pixel 8 (framework.jar bind-mounted, zygote restarted):
Pixel Camera 10.4 starts and works; with also the PIXEL_2019_EXPERIENCE feature (colorport-pixelcamera.xml)."""
import os, shutil, subprocess, sys, zipfile

PKG = "com.google.android.GoogleCamera"
FIELDS = [("MANUFACTURER", "ro.product.vendor.manufacturer"), ("BRAND", "ro.product.vendor.brand"),
          ("MODEL", "ro.product.vendor.model"), ("DEVICE", "ro.product.vendor.device"),
          ("PRODUCT", "ro.product.vendor.name"), ("FINGERPRINT", "ro.vendor.build.fingerprint")]
MARK = b"colorportPixelCameraProps"

NEWAPP_HEAD = '''.method public whitelist newApplication(Ljava/lang/ClassLoader;Ljava/lang/String;Landroid/content/Context;)Landroid/app/Application;
    .locals 1
'''
NEWAPP_CALL = '''    invoke-static {p3}, Landroid/app/Instrumentation;->colorportPixelCameraProps(Landroid/content/Context;)V

'''

def hook_method():
    s = '''
# colorport v42: Pixel Camera (%s) only runs on a Google Pixel and reads android.os.Build; the port is OPPO
# on purpose. In that app's process only, copy the Pixel vendor's identity into Build (fields made non-final).
.method private static blacklist colorportPixelCameraProps(Landroid/content/Context;)V
    .locals 3

    if-eqz p0, :cond_done

    :try_start_0
    invoke-virtual {p0}, Landroid/content/Context;->getPackageName()Ljava/lang/String;

    move-result-object v0

    const-string v1, "%s"

    invoke-virtual {v1, v0}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z

    move-result v1

    if-eqz v1, :cond_done
''' % (PKG, PKG)
    for f, prop in FIELDS:
        s += '''
    const-string v1, "%s"
    sget-object v2, Landroid/os/Build;->%s:Ljava/lang/String;
    invoke-static {v1, v2}, Landroid/os/SystemProperties;->get(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;
    move-result-object v2
    sput-object v2, Landroid/os/Build;->%s:Ljava/lang/String;
''' % (prop, f, f)
    s += '''
    const-string v1, "colorport"
    const-string v2, "Pixel Camera: Build identity set from the Pixel vendor"
    invoke-static {v1, v2}, Landroid/util/Log;->e(Ljava/lang/String;Ljava/lang/String;)I
    :try_end_0
    .catch Ljava/lang/Throwable; {:try_start_0 .. :try_end_0} :catch_0

    :cond_done
    return-void

    :catch_0
    move-exception v0

    const-string v1, "colorport"

    const-string v2, "Pixel Camera: Build identity not set"

    invoke-static {v1, v2, v0}, Landroid/util/Log;->e(Ljava/lang/String;Ljava/lang/String;Ljava/lang/Throwable;)I

    return-void
.end method
'''
    return s

def edit_instrumentation(p):
    s = open(p).read()
    if s.count(NEWAPP_HEAD) != 1: sys.exit("Instrumentation.newApplication(ClassLoader, String, Context) not as expected")
    s = s.replace(NEWAPP_HEAD, NEWAPP_HEAD + NEWAPP_CALL)
    open(p, "w").write(s.rstrip("\n") + "\n" + hook_method())

def edit_build(p):
    s = open(p).read()
    for f, _ in FIELDS:
        old = ".field public static final whitelist %s:Ljava/lang/String;" % f
        if s.count(old) != 1: sys.exit("Build.%s not as expected" % f)
        s = s.replace(old, ".field public static whitelist %s:Ljava/lang/String;" % f)
    open(p, "w").write(s)

def rebuild(java, apktool, work, name, dex, smali_rel, edit):
    d = os.path.join(work, name); shutil.rmtree(d, ignore_errors=True); os.makedirs(d)
    src = os.path.join(d, "in.jar")
    with zipfile.ZipFile(src, "w") as z: z.writestr("classes.dex", dex)
    run = lambda *a: subprocess.run([java, "-jar", apktool, *a], check=True, stdout=subprocess.DEVNULL)
    run("d", "-f", "--no-res", "-o", os.path.join(d, "dec"), src)
    edit(os.path.join(d, "dec", "smali", *smali_rel.split("/")))
    out = os.path.join(d, "out.jar")
    run("b", "-o", out, os.path.join(d, "dec"))
    new = zipfile.ZipFile(out).read("classes.dex")
    shutil.rmtree(d, ignore_errors=True)
    return new

def write_jar(src, dst, repl):
    zin = zipfile.ZipFile(src)
    with open(dst, "wb") as fo:
        zout = zipfile.ZipFile(fo, "w")
        for i in zin.infolist():
            data = repl.get(i.filename) or zin.read(i.filename)
            zi = zipfile.ZipInfo(i.filename, date_time=i.date_time)
            zi.compress_type = i.compress_type; zi.external_attr = i.external_attr; zi.create_system = i.create_system
            if i.compress_type == zipfile.ZIP_STORED:
                pad = (-(fo.tell() + 30 + len(i.filename.encode()) + 4)) % 4
                zi.extra = b"\x35\xd9" + pad.to_bytes(2, "little") + b"\0" * pad
            zout.writestr(zi, data)
        zout.close()
    z = zipfile.ZipFile(dst)
    assert z.testzip() is None
    for n, data in repl.items(): assert z.read(n) == data
    return len(z.infolist())

def main():
    if len(sys.argv) != 6: sys.exit(__doc__)
    src, dst, java, apktool, work = sys.argv[1:6]
    sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "devtools"))
    import dextool
    z = zipfile.ZipFile(src)
    dexes = {n: z.read(n) for n in z.namelist() if n.startswith("classes") and n.endswith(".dex")}
    owner = {}                                   # class descriptor -> dex entry that defines it
    for n, b in dexes.items():
        for c, _ in dextool.Dex(b, n).classes():
            if c in ("Landroid/app/Instrumentation;", "Landroid/os/Build;"): owner[c] = n
    if len(owner) != 2: sys.exit("Instrumentation or Build not defined in %s" % src)
    ni, nb = owner["Landroid/app/Instrumentation;"], owner["Landroid/os/Build;"]
    if MARK in dexes[ni]: print("  already: Pixel Camera identity hook"); sys.exit(3)
    if ni == nb: sys.exit("Instrumentation and Build in one dex - not handled")
    os.makedirs(work, exist_ok=True)
    try:
        repl = {ni: rebuild(java, apktool, work, "inst", dexes[ni], "android/app/Instrumentation.smali", edit_instrumentation),
                nb: rebuild(java, apktool, work, "build", dexes[nb], "android/os/Build.smali", edit_build)}
    except (OSError, subprocess.CalledProcessError) as e:
        sys.exit("smali rebuild failed: %s" % e)
    n = write_jar(src, dst, repl)
    print("  patched %s (Instrumentation hook) and %s (Build fields non-final), %d entries" % (ni, nb, n))

if __name__ == "__main__":
    main()
