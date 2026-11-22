// libAPSClient-jni.so replacement for the ColorOS port on Pixels (phase 1: preview).
//
// OPPO Camera's photo modes draw their preview only through OPPO's APS engine. APS's core (libAlgoProcess.so)
// is built on MediaTek's camera stack and cannot run on a Tensor Pixel. This library implements the JNI natives of
// com.oplus.ocs.camera.consumer.apsAdapter.APSClient itself: preview frames handed to addPreviewFrameBuff() are
// handed back to the SDK unprocessed, the way OPPO's APS returns its processed preview: an ApsResult (message type 2,
// old-JNI field layout) through APSClient.postEventFromNative() -> FullApsImpl.onPreviewCallback() -> OPPO Camera's
// renderer. Surfaces given to attachPreviewSurface() (third-party apps) get a YUV -> RGBA copy instead. Everything
// else reports success (or an empty result); still capture (addFrameBuff/processImages) is not implemented yet.
// See devnotes/aps_replacement.md.
#include <android/hardware_buffer.h>
#include <android/hardware_buffer_jni.h>
#include <android/log.h>
#include <android/native_window.h>
#include <android/native_window_jni.h>
#include <jni.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define TAG "colorport_aps"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, TAG, __VA_ARGS__)
#define CLS "com/oplus/ocs/camera/consumer/apsAdapter/APSClient"
#define AD "com/oplus/ocs/camera/consumer/apsAdapter/adapter/"

#define MAXWIN 4
static ANativeWindow *gWin[MAXWIN];
static int gWinW[MAXWIN], gWinH[MAXWIN];
static pthread_mutex_t gLock = PTHREAD_MUTEX_INITIALIZER;
static jfieldID fImageBufferArray, fHardwareBuffer;
static long gFrames;
// preview results back to Java (APSClient.postEventFromNative(weakThis, ApsResult))
static jobject gWeak;                       // global ref to the WeakReference given to create()
static jclass cAPSClient, cApsResult, cDecision, cTotalResult;
static jmethodID mPost, mResultInit, mDecisionInit, mAddRef, mGetTimeStamp, mGetMetaObj, mGetCaptureMode, mGetRole,
    mGetProcParams;
static jfieldID rImageBuffer, rMessageType, rPipelineName, rIdentity, rWidth, rHeight, rMetadata, rDecision,
    rBufferType, rFrameId, dCameraId, dCaptureMode;
static jstring gPipelinePreview;

static jint ok(void) { return 0; }

static jint n_create(JNIEnv *e, jobject t, jobject weak) {
    pthread_mutex_lock(&gLock);
    if (gWeak) (*e)->DeleteGlobalRef(e, gWeak);
    gWeak = weak ? (*e)->NewGlobalRef(e, weak) : NULL;
    pthread_mutex_unlock(&gLock);
    LOGI("create (preview results %s)", mPost && rImageBuffer ? "on" : "OFF: SDK classes not found");
    return ok();
}
static jint n_destroy(JNIEnv *e, jobject t) {
    pthread_mutex_lock(&gLock);
    if (gWeak) (*e)->DeleteGlobalRef(e, gWeak);
    gWeak = NULL;
    pthread_mutex_unlock(&gLock);
    LOGI("destroy");
    return ok();
}
static jint n_createClient(JNIEnv *e, jobject t, jobject o) { return ok(); }
static jint n_destroyClient(JNIEnv *e, jobject t) { return ok(); }
static jint n_transact(JNIEnv *e, jobject t, jint c, jobject a, jobject b) { return ok(); }
static jint n_algoInit1(JNIEnv *e, jobject t, jobject p, jobject o) { LOGI("algoInit"); return ok(); }
static jint n_algoInit2(JNIEnv *e, jobject t, jobjectArray a, jobjectArray b, jobjectArray c, jobjectArray d) { LOGI("algoInit[]"); return ok(); }
static jint n_unint1(JNIEnv *e, jobject t, jint i, jobjectArray a, jobjectArray b, jobject o) { return ok(); }
static jint n_unint2(JNIEnv *e, jobject t, jobjectArray a, jobjectArray b, jobjectArray c) { return ok(); }
static jint n_clear(JNIEnv *e, jobject t, jobject o) { return ok(); }
static jint n_stop(JNIEnv *e, jobject t, jint i, jobject o) { return ok(); }
static jint n_setParameters(JNIEnv *e, jobject t, jobjectArray a, jobjectArray b, jobjectArray c) { return ok(); }
static jobjectArray n_getParameters(JNIEnv *e, jobject t, jobjectArray a, jobjectArray b, jobjectArray c) { return NULL; }
static void n_setRequestMetadata(JNIEnv *e, jobject t, jobject p) {}
static jint n_setEnableAlgoNode(JNIEnv *e, jobject t, jstring s, jboolean b, jobject o) { return ok(); }
static jint n_setEnablePipeline(JNIEnv *e, jobject t, jstring s, jboolean b, jobject o) { return ok(); }
static jint n_setBufferQAllocEnable(JNIEnv *e, jobject t, jobject s, jboolean b) { return ok(); }
static jint n_releaseBuffer(JNIEnv *e, jobject t, jstring s, jobject hb, jobject o) { return ok(); }
static jint n_exchangeBuffer(JNIEnv *e, jobject t, jobject a, jobject b, jint x, jint y, jlong z) { return ok(); }
static jobject n_getRuntimeInfo(JNIEnv *e, jobject t, jobject o) { return NULL; }
static jobject n_previewDecision1(JNIEnv *e, jobject t, jobject p, jobject o) { return NULL; }
static jobjectArray n_previewDecision2(JNIEnv *e, jobject t, jobject p, jobjectArray a, jobject m) { return NULL; }
static jobjectArray n_roiTranslate(JNIEnv *e, jobject t, jobjectArray r) { return r; }
static jstring n_getAPSVersion(JNIEnv *e, jobject t) { return (*e)->NewStringUTF(e, "V000.000.001"); }
// still capture (old-JNI path): addFrameBuff(ApsCaptureParam) gets the full-size YUV frame, processImages() asks for
// the picture. Like the SDK's own NoneApsImpl, the frame is turned into NV21 and JPEG with ApsUtils and returned
// as a capture result (message type 1, buffer type 256 = JPEG, data in mCopyBuffer).
#define MAXCAP 4
static int clearExc(JNIEnv *e, const char *what);
static struct { jobject nv21; jint w, h, deg; jlong ts; } gCap[MAXCAP];   // frames waiting for processImages()
static jmethodID mCapGetLogicMeta, mResultGet;
static jobject gKeyJpegOrientation;      // CaptureResult.JPEG_ORIENTATION
static jclass cCaptureResult, cInteger;
static jmethodID mIntValue;

// JPEG_ORIENTATION (0/90/180/270) of the capture, -1 if unknown
static int captureOrientation(JNIEnv *e, jobject param) {
    if (!mCapGetLogicMeta || !gKeyJpegOrientation) return -1;
    jobject meta = (*e)->CallObjectMethod(e, param, mCapGetLogicMeta);
    if (clearExc(e, "getLogicMeta") || !meta || !(*e)->IsInstanceOf(e, meta, cCaptureResult)) return -1;
    jobject v = (*e)->CallObjectMethod(e, meta, mResultGet, gKeyJpegOrientation);
    if (clearExc(e, "JPEG_ORIENTATION") || !v || !(*e)->IsInstanceOf(e, v, cInteger)) return -1;
    return (*e)->CallIntMethod(e, v, mIntValue);
}

// prepend a minimal EXIF APP1 segment carrying only the orientation tag (the JPEG from ApsUtils has no EXIF)
static jobject addExifOrientation(JNIEnv *e, jbyteArray jpeg, int deg) {
    int o = deg == 90 ? 6 : deg == 180 ? 3 : deg == 270 ? 8 : 1;
    if (o == 1) return jpeg;
    static const uint8_t tmpl[36] = { 0xff, 0xe1, 0x00, 0x22, 'E', 'x', 'i', 'f', 0, 0, 'M', 'M', 0x00, 0x2a,
        0, 0, 0, 8, 0x00, 0x01, 0x01, 0x12, 0x00, 0x03, 0, 0, 0, 1, 0x00, 0x00, 0, 0, 0, 0, 0, 0 };
    uint8_t seg[36]; memcpy(seg, tmpl, sizeof seg); seg[29] = (uint8_t)o;
    jsize n = (*e)->GetArrayLength(e, jpeg);
    if (n < 4) return jpeg;
    jbyteArray out = (*e)->NewByteArray(e, n + (jsize)sizeof seg);
    if (!out) { (*e)->ExceptionClear(e); return jpeg; }
    jbyte *src = (*e)->GetPrimitiveArrayCritical(e, jpeg, NULL);
    jbyte *dst = (*e)->GetPrimitiveArrayCritical(e, out, NULL);
    if (src && dst) {
        memcpy(dst, src, 2);                                // SOI
        memcpy(dst + 2, seg, sizeof seg);
        memcpy(dst + 2 + sizeof seg, src + 2, n - 2);
    }
    if (dst) (*e)->ReleasePrimitiveArrayCritical(e, out, dst, 0);
    if (src) (*e)->ReleasePrimitiveArrayCritical(e, jpeg, src, JNI_ABORT);
    return (src && dst) ? out : jpeg;
}
static int gCapN;
static jclass cApsUtils;
static jmethodID mCapGetImageBuffer, mIbGetImage, mIbGetTimestamp, mImgW, mImgH, mYuvNoPad, mNv21Jpeg;
static jfieldID rCopyBuffer;

static jint n_addFrameBuff1(JNIEnv *e, jobject t, jobject param, jobject o) {
    if (!param || !mCapGetImageBuffer || !mNv21Jpeg) { LOGE("addFrameBuff: capture classes missing"); return -1; }
    jobject ib = (*e)->CallObjectMethod(e, param, mCapGetImageBuffer);
    if (clearExc(e, "getImageBuffer") || !ib) { LOGE("addFrameBuff: no image buffer"); return -1; }
    jobject img = (*e)->CallObjectMethod(e, ib, mIbGetImage);
    jlong ts = (*e)->CallLongMethod(e, ib, mIbGetTimestamp);
    if (clearExc(e, "ImageBuffer.getImage") || !img) { LOGE("addFrameBuff: no image"); return -1; }
    jint w = (*e)->CallIntMethod(e, img, mImgW), h = (*e)->CallIntMethod(e, img, mImgH);
    jobject nv21 = (*e)->CallStaticObjectMethod(e, cApsUtils, mYuvNoPad, img, 17, NULL);   // 17 = ImageFormat.NV21
    if (clearExc(e, "getYuvDataWithoutPadding") || !nv21) { LOGE("addFrameBuff: YUV copy failed (%dx%d)", w, h); return -1; }
    int deg = captureOrientation(e, param);
    pthread_mutex_lock(&gLock);
    if (gCapN == MAXCAP) {                                  // drop the oldest
        (*e)->DeleteGlobalRef(e, gCap[0].nv21); memmove(gCap, gCap + 1, sizeof gCap[0] * (MAXCAP - 1)); gCapN--;
    }
    gCap[gCapN].nv21 = (*e)->NewGlobalRef(e, nv21); gCap[gCapN].w = w; gCap[gCapN].h = h; gCap[gCapN].deg = deg;
    gCap[gCapN].ts = ts; gCapN++;
    pthread_mutex_unlock(&gLock);
    (*e)->DeleteLocalRef(e, nv21);
    LOGI("addFrameBuff: %dx%d frame, orientation %d (ts %lld)", w, h, deg, (long long)ts);
    return 0;
}

// mirror the picture as it is shown: across the sensor's x axis for 0/180 degrees, its y axis for 90/270
static void mirrorNV21(uint8_t *d, int w, int h, int deg) {
    uint8_t *vu = d + (size_t)w * h;
    if (deg == 90 || deg == 270) {                          // flip rows
        uint8_t *tmp = malloc(w); if (!tmp) return;
        for (int y = 0; y < h / 2; y++) {
            uint8_t *a = d + (size_t)y * w, *b = d + (size_t)(h - 1 - y) * w;
            memcpy(tmp, a, w); memcpy(a, b, w); memcpy(b, tmp, w);
        }
        for (int y = 0; y < h / 4; y++) {
            uint8_t *a = vu + (size_t)y * w, *b = vu + (size_t)(h / 2 - 1 - y) * w;
            memcpy(tmp, a, w); memcpy(a, b, w); memcpy(b, tmp, w);
        }
        free(tmp);
    } else {                                                // reverse each row (VU in pairs)
        for (int y = 0; y < h; y++) {
            uint8_t *r = d + (size_t)y * w;
            for (int i = 0, j = w - 1; i < j; i++, j--) { uint8_t c = r[i]; r[i] = r[j]; r[j] = c; }
        }
        for (int y = 0; y < h / 2; y++) {
            uint16_t *r = (uint16_t *)(vu + (size_t)y * w);
            for (int i = 0, j = w / 2 - 1; i < j; i++, j--) { uint16_t c = r[i]; r[i] = r[j]; r[j] = c; }
        }
    }
}

static jint n_addFrameBuff2(JNIEnv *e, jobject t, jobjectArray a, jobjectArray b, jobjectArray c) { LOGE("addFrameBuff[]: new-JNI capture not implemented"); return -1; }
static jint n_processImages1(JNIEnv *e, jobject t, jobjectArray a, jobjectArray b, jobjectArray c, jbyteArray d) { LOGE("processImages[]: new-JNI capture not implemented"); return -1; }

static int strEq(JNIEnv *e, jobject js, const char *v) {
    if (!js) return 0;
    const char *c = (*e)->GetStringUTFChars(e, (jstring)js, NULL);
    int r = c && !strcmp(c, v);
    if (c) (*e)->ReleaseStringUTFChars(e, (jstring)js, c);
    return r;
}
// a process parameter: keys in a[] with values in b[], or "key, value" pairs in a[] (what OPPO Camera sends)
static int findParam(JNIEnv *e, jobjectArray a, jobjectArray b, const char *key, char *out, size_t outsz) {
    jsize na = a ? (*e)->GetArrayLength(e, a) : 0, nb = b ? (*e)->GetArrayLength(e, b) : 0;
    for (jsize i = 0; i < na; i++) {
        jobject k = (*e)->GetObjectArrayElement(e, a, i);
        int hit = strEq(e, k, key);
        (*e)->DeleteLocalRef(e, k);
        if (!hit) continue;
        jobject v = i < nb && nb == na ? (*e)->GetObjectArrayElement(e, b, i) : (i + 1 < na ? (*e)->GetObjectArrayElement(e, a, i + 1) : NULL);
        if (!v) return 0;
        const char *c = (*e)->GetStringUTFChars(e, (jstring)v, NULL);
        if (c) { snprintf(out, outsz, "%s", c); (*e)->ReleaseStringUTFChars(e, (jstring)v, c); }
        (*e)->DeleteLocalRef(e, v);
        return c != NULL;
    }
    return 0;
}
static int findIdentity(JNIEnv *e, jobjectArray a, jobjectArray b, jlong *out) {
    char v[40];
    if (!findParam(e, a, b, "identity", v, sizeof v)) return 0;
    *out = strtoll(v, NULL, 0); return 1;
}

// ---- v41 filters: OPPO's APS applies the chosen filter's 3D LUT to the picture (the live preview is done by the
// Meishe engine in the app). LUT files (copied from the Find X9 odm by fix_boot.sh):
//   <root>/meishe_lut/<name>  ".MS-LUT" container: u32 N at 0x0c, u32 data offset at 0x28, then N^3 x RGB8
//   <root>/filters_lut/<name> plain N^3 x RGBA8 (N = 16 or 32)
// both with red changing fastest. Applied per pixel (YUV -> RGB -> trilinear LUT -> YUV) on the NV21 frame.
#define LUTROOT "/system/etc/camera/etc/camera/"
typedef struct { int n; uint8_t *rgb; } Lut;          // n^3 entries, 3 bytes each

static int loadFile(const char *path, uint8_t **buf, long *len) {
    FILE *f = fopen(path, "rb"); if (!f) return 0;
    fseek(f, 0, SEEK_END); *len = ftell(f); fseek(f, 0, SEEK_SET);
    *buf = malloc(*len); int ok = *buf && fread(*buf, 1, *len, f) == (size_t)*len; fclose(f);
    if (!ok) { free(*buf); *buf = NULL; } return ok;
}
static int loadLut(const char *name, Lut *l) {
    char p[256]; uint8_t *d = NULL; long n = 0;
    const char *tries[] = { "meishe_lut/%s", "filters_lut/%s", "meishe_lut/%.*s_sdr.bin" };
    for (int i = 0; i < 3 && !d; i++) {
        char rel[200];
        if (i == 2) { const char *dot = strrchr(name, '.'); if (!dot) break; snprintf(rel, sizeof rel, tries[2], (int)(dot - name), name); }
        else snprintf(rel, sizeof rel, tries[i], name);
        snprintf(p, sizeof p, LUTROOT "%s", rel);
        if (!loadFile(p, &d, &n)) d = NULL;
    }
    if (!d) { LOGE("filter: no LUT file for '%s'", name); return 0; }
    l->rgb = NULL;
    if (n > 0x30 && !memcmp(d, ".MS-LUT ", 8)) {
        uint32_t N, off; memcpy(&N, d + 0x0c, 4); memcpy(&off, d + 0x28, 4);
        if (N >= 2 && N <= 128 && off + (long)N * N * N * 3 <= n) {
            l->n = N; l->rgb = malloc((size_t)N * N * N * 3); memcpy(l->rgb, d + off, (size_t)N * N * N * 3);
        }
    } else {
        int N = 0; for (int k = 2; k <= 128; k++) if ((long)k * k * k * 4 == n) N = k;
        if (N) {
            l->n = N; l->rgb = malloc((size_t)N * N * N * 3);
            for (long i = 0; i < (long)N * N * N; i++) memcpy(l->rgb + i * 3, d + i * 4, 3);
        }
    }
    free(d);
    if (!l->rgb) { LOGE("filter: '%s' (%ld bytes) is not a known LUT format", p, n); return 0; }
    LOGI("filter: %s, %d^3 LUT", p, l->n); return 1;
}
static inline uint8_t clamp8(int v) { return v < 0 ? 0 : v > 255 ? 255 : v; }
static void lutLookup(const Lut *l, int r, int g, int b, int *o) {          // r, g, b 0..255 -> trilinear
    int n1 = l->n - 1;
    int fr = r * n1, fg = g * n1, fb = b * n1;                            // fixed point x255
    int r0 = fr / 255, g0 = fg / 255, b0 = fb / 255;
    int r1 = r0 < n1 ? r0 + 1 : r0, g1 = g0 < n1 ? g0 + 1 : g0, b1 = b0 < n1 ? b0 + 1 : b0;
    int dr = fr - r0 * 255, dg = fg - g0 * 255, db = fb - b0 * 255;        // 0..254
    const uint8_t *L = l->rgb; int n = l->n;
#define E(R, G, B, c) L[(((B) * n + (G)) * n + (R)) * 3 + (c)]
    for (int c = 0; c < 3; c++) {
        int c00 = E(r0, g0, b0, c) * (255 - dr) + E(r1, g0, b0, c) * dr;
        int c10 = E(r0, g1, b0, c) * (255 - dr) + E(r1, g1, b0, c) * dr;
        int c01 = E(r0, g0, b1, c) * (255 - dr) + E(r1, g0, b1, c) * dr;
        int c11 = E(r0, g1, b1, c) * (255 - dr) + E(r1, g1, b1, c) * dr;
        int c0 = (c00 * (255 - dg) + c10 * dg) / 255, c1 = (c01 * (255 - dg) + c11 * dg) / 255;
        o[c] = (c0 * (255 - db) + c1 * db) / (255 * 255);
    }
#undef E
}
typedef struct { const Lut *l; uint8_t *d; int w, h, y0, y1; } LutJob;
static void *lutRows(void *arg) {                                         // rows y0..y1 (even), 2x2 blocks
    LutJob *j = arg; uint8_t *vu = j->d + (size_t)j->w * j->h;
    for (int y = j->y0; y < j->y1; y += 2) {
        uint8_t *c = vu + (size_t)(y / 2) * j->w;
        for (int x = 0; x < j->w; x += 2) {
            int V = c[x] - 128, U = c[x + 1] - 128, su = 0, sv = 0;
            for (int k = 0; k < 4; k++) {
                uint8_t *Y = j->d + (size_t)(y + (k >> 1)) * j->w + x + (k & 1);
                int yy = *Y, o[3];
                int r = clamp8(yy + ((359 * V) >> 8)), g = clamp8(yy - ((88 * U + 183 * V) >> 8)), b = clamp8(yy + ((454 * U) >> 8));
                lutLookup(j->l, r, g, b, o);
                *Y = clamp8((77 * o[0] + 150 * o[1] + 29 * o[2]) >> 8);
                su += (-43 * o[0] - 85 * o[1] + 128 * o[2]) >> 8; sv += (128 * o[0] - 107 * o[1] - 21 * o[2]) >> 8;
            }
            c[x] = clamp8(128 + sv / 4); c[x + 1] = clamp8(128 + su / 4);
        }
    }
    return NULL;
}
static void applyLut(const Lut *l, uint8_t *nv21, int w, int h) {
    enum { T = 4 }; pthread_t th[T]; LutJob jb[T]; int rows = (h / 2 + T - 1) / T * 2;
    for (int i = 0; i < T; i++) {
        jb[i] = (LutJob){ l, nv21, w, h, i * rows, (i + 1) * rows < h ? (i + 1) * rows : h };
        if (pthread_create(&th[i], NULL, lutRows, &jb[i])) { lutRows(&jb[i]); th[i] = 0; }
    }
    for (int i = 0; i < T; i++) if (th[i]) pthread_join(th[i], NULL);
}

// ---- v41 watermark: log what OPPO Camera hands over (ApsWatermarkParam), to implement the composite
static void logWatermark(JNIEnv *e, jobject w) {
    if (!w) { LOGI("watermark: no param"); return; }
    jclass c = (*e)->GetObjectClass(e, w);
    const char *ints[] = { "mRefWidth", "mWatermarkWidth", "mWatermarkHeight", "mBackgroundType" };
    char msg[512]; int pos = snprintf(msg, sizeof msg, "watermark param:");
    for (int i = 0; i < 4; i++) {
        jfieldID f = (*e)->GetFieldID(e, c, ints[i], "I");
        if (clearExc(e, ints[i]) || !f) continue;
        pos += snprintf(msg + pos, sizeof msg - pos, " %s=%d", ints[i] + 1, (*e)->GetIntField(e, w, f));
    }
    const char *arrs[] = { "mWatermarkBuffer", "mWatermarkParams", "mWatermarkFilter" };
    for (int i = 0; i < 3; i++) {
        jfieldID f = (*e)->GetFieldID(e, c, arrs[i], "[B");
        if (clearExc(e, arrs[i]) || !f) continue;
        jbyteArray v = (*e)->GetObjectField(e, w, f);
        pos += snprintf(msg + pos, sizeof msg - pos, " %s=%d", arrs[i] + 1, v ? (*e)->GetArrayLength(e, v) : -1);
    }
    jfieldID fb = (*e)->GetFieldID(e, c, "mBitmap", "Landroid/graphics/Bitmap;");
    if (!clearExc(e, "mBitmap") && fb) {
        jobject bm = (*e)->GetObjectField(e, w, fb);
        if (bm) {
            jclass bc = (*e)->GetObjectClass(e, bm);
            jint bw = (*e)->CallIntMethod(e, bm, (*e)->GetMethodID(e, bc, "getWidth", "()I"));
            jint bh = (*e)->CallIntMethod(e, bm, (*e)->GetMethodID(e, bc, "getHeight", "()I"));
            clearExc(e, "Bitmap size");
            pos += snprintf(msg + pos, sizeof msg - pos, " Bitmap=%dx%d", bw, bh);
        } else pos += snprintf(msg + pos, sizeof msg - pos, " Bitmap=null");
    }
    jfieldID fbs = (*e)->GetFieldID(e, c, "mBitmaps", "[Landroid/graphics/Bitmap;");
    if (!clearExc(e, "mBitmaps") && fbs) {
        jobjectArray bs = (*e)->GetObjectField(e, w, fbs);
        snprintf(msg + pos, sizeof msg - pos, " Bitmaps=%d", bs ? (*e)->GetArrayLength(e, bs) : -1);
        LOGI("%s", msg);
        for (jsize i = 0; bs && i < (*e)->GetArrayLength(e, bs); i++) {
            jobject bm = (*e)->GetObjectArrayElement(e, bs, i);
            if (!bm) { LOGI("  bitmap[%d] = null", i); continue; }
            jclass bc = (*e)->GetObjectClass(e, bm);
            jint bw = (*e)->CallIntMethod(e, bm, (*e)->GetMethodID(e, bc, "getWidth", "()I"));
            jint bh = (*e)->CallIntMethod(e, bm, (*e)->GetMethodID(e, bc, "getHeight", "()I"));
            clearExc(e, "Bitmap size");
            LOGI("  bitmap[%d] = %dx%d", i, bw, bh);
        }
    } else LOGI("%s", msg);
    const char *iarr[] = { "mRefWidthArray", "mWatermarkWidthArray", "mWatermarkHeightArray", "mBorderXArray", "mBorderYArray",
                           "mElementsNum", "mCompositeExtInfo", "mImageDisplayRect", "mVideoDisplayRect" };
    for (int i = 0; i < 9; i++) {
        jfieldID f = (*e)->GetFieldID(e, c, iarr[i], "[I");
        if (clearExc(e, iarr[i]) || !f) continue;
        jintArray v = (*e)->GetObjectField(e, w, f);
        if (!v) { LOGI("  %s = null", iarr[i]); continue; }
        jsize n = (*e)->GetArrayLength(e, v); jint tmp[24]; if (n > 24) n = 24;
        (*e)->GetIntArrayRegion(e, v, 0, n, tmp);
        char s[300]; int p = 0; for (jsize k = 0; k < n; k++) p += snprintf(s + p, sizeof s - p, "%d ", tmp[k]);
        LOGI("  %s[%d] = %s", iarr[i], (*e)->GetArrayLength(e, v), s);
    }
    const char *barr[] = { "mElementExtInfosBackground", "mElementExtInfosBottom", "mElementExtInfosLeft",
                           "mElementExtInfosRight", "mElementExtInfosTop", "mElementExtInfosOverlay" };
    for (int i = 0; i < 6; i++) {
        jfieldID f = (*e)->GetFieldID(e, c, barr[i], "[B");
        if (clearExc(e, barr[i]) || !f) continue;
        jbyteArray v = (*e)->GetObjectField(e, w, f);
        if (!v) continue;
        jsize n = (*e)->GetArrayLength(e, v); jbyte tmp[64]; jsize m = n < 64 ? n : 64;
        (*e)->GetByteArrayRegion(e, v, 0, m, tmp);
        char s[200]; int p = 0; for (jsize k = 0; k < m; k++) p += snprintf(s + p, sizeof s - p, "%02x", (uint8_t)tmp[k]);
        LOGI("  %s[%d] = %s", barr[i], n, s);
    }
    const char *sarr[] = { "mBackgroundColor", "mBackgroundPath", "mStyleId" };
    for (int i = 0; i < 3; i++) {
        jfieldID f = (*e)->GetFieldID(e, c, sarr[i], "Ljava/lang/String;");
        if (clearExc(e, sarr[i]) || !f) continue;
        jstring v = (*e)->GetObjectField(e, w, f);
        const char *cs = v ? (*e)->GetStringUTFChars(e, v, NULL) : NULL;
        LOGI("  %s = %s", sarr[i], cs ? cs : "null");
        if (cs) (*e)->ReleaseStringUTFChars(e, v, cs);
    }
}

static jint n_processImages2(JNIEnv *e, jobject t, jobjectArray a, jobjectArray b, jobject w, jobject o) {
    jlong id = 0; int haveId = findIdentity(e, a, b, &id);
    char mv[8] = "0"; int mirror = findParam(e, a, b, "mirror_enable", mv, sizeof mv) && atoi(mv) == 1;
    char ft[128] = "", wme[8] = "0";
    findParam(e, a, b, "filter_type", ft, sizeof ft);
    if (findParam(e, a, b, "watermark_enable", wme, sizeof wme) && atoi(wme) == 1) logWatermark(e, w);
    pthread_mutex_lock(&gLock);
    int n = gCapN;
    jobject nv21 = NULL; jint cw = 0, ch = 0, deg = -1; jlong ts = 0;
    if (n > 0) {
        nv21 = gCap[n - 1].nv21; cw = gCap[n - 1].w; ch = gCap[n - 1].h; deg = gCap[n - 1].deg; ts = gCap[n - 1].ts;
        for (int i = 0; i < n - 1; i++) (*e)->DeleteGlobalRef(e, gCap[i].nv21);
        gCapN = 0;
    }
    jobject weak = gWeak ? (*e)->NewLocalRef(e, gWeak) : NULL;
    pthread_mutex_unlock(&gLock);
    if (!nv21) { LOGE("processImages: no frame was added"); return -1; }
    if (mirror) {
        jbyte *d = (*e)->GetPrimitiveArrayCritical(e, nv21, NULL);
        if (d) { mirrorNV21((uint8_t *)d, cw, ch, deg); (*e)->ReleasePrimitiveArrayCritical(e, nv21, d, 0); }
    }
    if (ft[0] && strcmp(ft, "none") && strcmp(ft, "default") && strcmp(ft, "null")) {
        Lut l;
        if (loadLut(ft, &l)) {
            jbyte *d = (*e)->GetByteArrayElements(e, nv21, NULL);     // not critical: the work takes a while
            if (d) { applyLut(&l, (uint8_t *)d, cw, ch); (*e)->ReleaseByteArrayElements(e, nv21, d, 0); }
            free(l.rgb);
            LOGI("filter: '%s' applied to %dx%d", ft, cw, ch);
        }
    }
    jobject jpeg = (*e)->CallStaticObjectMethod(e, cApsUtils, mNv21Jpeg, nv21, cw, ch);
    (*e)->DeleteGlobalRef(e, nv21);
    if (clearExc(e, "convertNV21DataToJpeg") || !jpeg) { LOGE("processImages: JPEG encoding failed"); return -1; }
    if (deg > 0) jpeg = addExifOrientation(e, (jbyteArray)jpeg, deg);
    jint rc = -1;
    jobject res = weak && mResultInit ? (*e)->NewObject(e, cApsResult, mResultInit) : NULL;
    if (res && !clearExc(e, "new ApsResult")) {
        (*e)->SetIntField(e, res, rMessageType, 1);                   // 1 = capture result
        (*e)->SetObjectField(e, res, rCopyBuffer, jpeg);
        if (rBufferType) (*e)->SetIntField(e, res, rBufferType, 256); // ImageFormat.JPEG
        (*e)->SetIntField(e, res, rWidth, cw);
        (*e)->SetIntField(e, res, rHeight, ch);
        (*e)->SetLongField(e, res, rIdentity, haveId ? id : ts);
        jstring pipe = (*e)->NewStringUTF(e, "pipeline_capture");
        (*e)->SetObjectField(e, res, rPipelineName, pipe);
        (*e)->CallStaticVoidMethod(e, cAPSClient, mPost, weak, res);
        if (!clearExc(e, "postEventFromNative(capture)")) rc = 0;
    }
    LOGI("processImages: JPEG %dx%d, orientation %d%s, identity %lld (%s) -> %s", cw, ch, deg, mirror ? ", mirrored" : "",
         (long long)(haveId ? id : ts), haveId ? "from params" : "frame timestamp", rc == 0 ? "posted" : "FAILED");
    return rc;
}

static void n_attachPreviewSurface(JNIEnv *e, jobject t, jint id, jobject surface, jint flags) {
    if (id < 0 || id >= MAXWIN) id = 0;
    ANativeWindow *w = surface ? ANativeWindow_fromSurface(e, surface) : NULL;
    pthread_mutex_lock(&gLock);
    if (gWin[id]) ANativeWindow_release(gWin[id]);
    gWin[id] = w; gWinW[id] = gWinH[id] = 0;
    pthread_mutex_unlock(&gLock);
    LOGI("attachPreviewSurface id %d window %p (%dx%d) flags %d", id, (void *)w,
         w ? ANativeWindow_getWidth(w) : 0, w ? ANativeWindow_getHeight(w) : 0, flags);
}
static void n_detachPreviewSurface(JNIEnv *e, jobject t, jint id) {
    if (id < 0 || id >= MAXWIN) id = 0;
    pthread_mutex_lock(&gLock);
    if (gWin[id]) ANativeWindow_release(gWin[id]);
    gWin[id] = NULL;
    pthread_mutex_unlock(&gLock);
    LOGI("detachPreviewSurface id %d", id);
}


// YUV (any 4:2:0 layout described by AHardwareBuffer_Planes) -> RGBA_8888 window buffer
static void blit(const AHardwareBuffer_Planes *pl, int w, int h, ANativeWindow_Buffer *ob) {
    const AHardwareBuffer_Plane *Y = &pl->planes[0], *U = &pl->planes[1], *V = &pl->planes[2];
    int ow = ob->width < w ? ob->width : w, oh = ob->height < h ? ob->height : h;
    for (int y = 0; y < oh; y++) {
        const uint8_t *yr = (const uint8_t *)Y->data + (size_t)y * Y->rowStride;
        const uint8_t *ur = (const uint8_t *)U->data + (size_t)(y >> 1) * U->rowStride;
        const uint8_t *vr = (const uint8_t *)V->data + (size_t)(y >> 1) * V->rowStride;
        uint32_t *o = (uint32_t *)ob->bits + (size_t)y * ob->stride;
        for (int x = 0; x < ow; x++) {
            int yy = (yr[x * Y->pixelStride] - 16) * 1192;
            int u = ur[(x >> 1) * U->pixelStride] - 128, v = vr[(x >> 1) * V->pixelStride] - 128;
            int r = (yy + 1634 * v) >> 10, g = (yy - 833 * v - 400 * u) >> 10, b = (yy + 2066 * u) >> 10;
            o[x] = 0xff000000u | ((uint32_t)clamp8(b) << 16) | ((uint32_t)clamp8(g) << 8) | clamp8(r);
        }
    }
}

static int clearExc(JNIEnv *e, const char *what) {
    if (!(*e)->ExceptionCheck(e)) return 0;
    if (gFrames % 120 == 0) { LOGE("%s threw:", what); (*e)->ExceptionDescribe(e); }
    (*e)->ExceptionClear(e);
    return 1;
}

// pipeline name from the "key, value, key, value" process parameters (as NoneApsImpl does)
static jstring pipelineOf(JNIEnv *e, jobject param) {
    jobjectArray kv = mGetProcParams ? (jobjectArray)(*e)->CallObjectMethod(e, param, mGetProcParams) : NULL;
    if (clearExc(e, "getProcessParamters") || !kv) return NULL;
    jsize n = (*e)->GetArrayLength(e, kv);
    for (jsize i = 0; i + 1 < n; i += 2) {
        jstring k = (jstring)(*e)->GetObjectArrayElement(e, kv, i);
        if (!k) continue;
        const char *c = (*e)->GetStringUTFChars(e, k, NULL);
        int hit = c && !strcmp(c, "pipeline");
        if (c) (*e)->ReleaseStringUTFChars(e, k, c);
        (*e)->DeleteLocalRef(e, k);
        if (hit) return (jstring)(*e)->GetObjectArrayElement(e, kv, i + 1);
    }
    return NULL;
}

// hand the camera frame back as the "processed" preview result. Returns 1 if posted.
static int postPreview(JNIEnv *e, jobject param, jobject ib, const AHardwareBuffer_Desc *d) {
    int role = 0;
    if (mGetRole) {
        jintArray ra = (jintArray)(*e)->CallObjectMethod(e, param, mGetRole);
        if (!clearExc(e, "getRole") && ra && (*e)->GetArrayLength(e, ra) > 0) (*e)->GetIntArrayRegion(e, ra, 0, 1, &role);
    }
    if (!mPost || !rImageBuffer || !mResultInit) return 0;
    pthread_mutex_lock(&gLock);
    jobject weak = gWeak ? (*e)->NewLocalRef(e, gWeak) : NULL;
    pthread_mutex_unlock(&gLock);
    if (!weak) return 0;
    jobject res = (*e)->NewObject(e, cApsResult, mResultInit);
    if (clearExc(e, "new ApsResult") || !res) return 0;
    // the result holds its own reference: without it the buffer can be recycled while OPPO Camera still draws it
    // (preview turns black after a few seconds)
    (*e)->CallIntMethod(e, ib, mAddRef);
    if (clearExc(e, "ImageBuffer.addRef")) return 0;
    (*e)->SetObjectField(e, res, rImageBuffer, ib);
    (*e)->SetIntField(e, res, rMessageType, 2);           // 2 = preview result
    jstring pipe = pipelineOf(e, param);
    (*e)->SetObjectField(e, res, rPipelineName, pipe ? pipe : gPipelinePreview);
    jlong ts = (*e)->CallLongMethod(e, param, mGetTimeStamp);
    clearExc(e, "getTimeStamp");
    (*e)->SetLongField(e, res, rIdentity, ts);
    (*e)->SetLongField(e, res, rFrameId, gFrames);
    (*e)->SetIntField(e, res, rWidth, d->width);
    (*e)->SetIntField(e, res, rHeight, d->height);
    if (rBufferType) (*e)->SetIntField(e, res, rBufferType, 35);   // ImageFormat.YUV_420_888
    jobject meta = (*e)->CallObjectMethod(e, param, mGetMetaObj);
    clearExc(e, "getMetaObj");
    int metaOk = meta && cTotalResult && (*e)->IsInstanceOf(e, meta, cTotalResult);
    if (metaOk) (*e)->SetObjectField(e, res, rMetadata, meta);
    if (gFrames % 300 == 0) LOGI("preview metadata: %s", !meta ? "none" : metaOk ? "TotalCaptureResult" : "not a TotalCaptureResult");
    if (cDecision && mDecisionInit) {
        jobject dr = (*e)->NewObject(e, cDecision, mDecisionInit);
        if (!clearExc(e, "new DecisionResult") && dr) {
            if (dCameraId) (*e)->SetIntField(e, dr, dCameraId, role);   // OPPO camera id: 0 rear main, 1 front main
            if (dCaptureMode && mGetCaptureMode) {
                jobject cm = (*e)->CallObjectMethod(e, param, mGetCaptureMode);
                if (!clearExc(e, "getCaptureMode")) (*e)->SetObjectField(e, dr, dCaptureMode, cm);
            }
            (*e)->SetObjectField(e, res, rDecision, dr);
        }
    }
    (*e)->CallStaticVoidMethod(e, cAPSClient, mPost, weak, res);
    if (clearExc(e, "postEventFromNative")) return 0;
    if (gFrames % 300 == 0) LOGI("preview results posted: %ld (%ux%u)", gFrames + 1, d->width, d->height);
    return 1;
}

static jmethodID mIbClose;
static void closeBuffer(JNIEnv *e, jobject ib) {
    if (ib && mIbClose) { (*e)->CallVoidMethod(e, ib, mIbClose); clearExc(e, "ImageBuffer.close"); }
}

static jint n_addPreviewFrameBuff(JNIEnv *e, jobject t, jobject param, jobject wm) {
    if (!param || !fImageBufferArray) return 0;
    jobjectArray arr = (jobjectArray)(*e)->GetObjectField(e, param, fImageBufferArray);
    jsize nb = arr ? (*e)->GetArrayLength(e, arr) : 0;
    if (nb < 1) return 0;
    // only the first buffer (the preview stream) is shown; the others (e.g. OPPO's 640x360 helper streams in video
    // mode) are released at once, or the HAL runs out of buffers ("Failed to get stream buffer", ~2 fps)
    for (jsize i = 1; i < nb; i++) {
        jobject o = (*e)->GetObjectArrayElement(e, arr, i);
        closeBuffer(e, o);
        if (o) (*e)->DeleteLocalRef(e, o);
    }
    jobject ib = (*e)->GetObjectArrayElement(e, arr, 0);
    jobject jhb = ib ? (*e)->GetObjectField(e, ib, fHardwareBuffer) : NULL;
    if (!jhb) { if (gFrames++ % 120 == 0) LOGE("preview frame without HardwareBuffer"); return 0; }
    AHardwareBuffer *hb = AHardwareBuffer_fromHardwareBuffer(e, jhb);
    AHardwareBuffer_Desc d; AHardwareBuffer_describe(hb, &d);
    pthread_mutex_lock(&gLock);
    ANativeWindow *win = gWin[0];
    if (win) ANativeWindow_acquire(win);
    pthread_mutex_unlock(&gLock);
    if (!win) {                                       // system camera: no surface, the app draws our result
        if (!postPreview(e, param, ib, &d)) {
            if (gFrames % 120 == 0) LOGE("preview frame %ux%u: no surface and result not posted", d.width, d.height);
        }
        gFrames++;
        return 0;
    }
    if (gWinW[0] != (int)d.width || gWinH[0] != (int)d.height) {
        ANativeWindow_setBuffersGeometry(win, d.width, d.height, AHARDWAREBUFFER_FORMAT_R8G8B8A8_UNORM);
        ANativeWindow_setBuffersTransform(win, ANATIVEWINDOW_TRANSFORM_ROTATE_90);   // rear sensor (90 degrees)
        gWinW[0] = d.width; gWinH[0] = d.height;
        LOGI("preview %ux%u format 0x%x -> window", d.width, d.height, d.format);
    }
    AHardwareBuffer_Planes pl;
    if (AHardwareBuffer_lockPlanes(hb, AHARDWAREBUFFER_USAGE_CPU_READ_OFTEN, -1, NULL, &pl) == 0) {
        ANativeWindow_Buffer ob;
        if (pl.planeCount >= 3 && ANativeWindow_lock(win, &ob, NULL) == 0) {
            blit(&pl, d.width, d.height, &ob);
            ANativeWindow_unlockAndPost(win);
        }
        AHardwareBuffer_unlock(hb, NULL);
    } else if (gFrames % 120 == 0) LOGE("lockPlanes failed (format 0x%x)", d.format);
    ANativeWindow_release(win);
    if (gFrames++ % 300 == 0) LOGI("preview frames shown: %ld", gFrames);
    return 0;
}

#define M(n, s, f) { n, s, (void *)f }
static const JNINativeMethod kMethods[] = {
    M("addFrameBuff", "(L" AD "ApsCaptureParam;Ljava/lang/Object;)I", n_addFrameBuff1),
    M("addFrameBuff", "([Ljava/lang/String;[Ljava/lang/Object;[Ljava/lang/String;)I", n_addFrameBuff2),
    M("addPreviewFrameBuff", "(L" AD "ApsPreviewParam;L" AD "ApsWatermarkParam;)I", n_addPreviewFrameBuff),
    M("algoInit", "(L" AD "ApsInitParameter;Ljava/lang/Object;)I", n_algoInit1),
    M("algoInit", "([Ljava/lang/String;[Ljava/lang/Object;[Ljava/lang/String;[Ljava/lang/String;)I", n_algoInit2),
    M("attachPreviewSurface", "(ILandroid/view/Surface;I)V", n_attachPreviewSurface),
    M("clear", "(Ljava/lang/Object;)I", n_clear),
    M("create", "(Ljava/lang/Object;)I", n_create),
    M("destroy", "()I", n_destroy),
    M("detachPreviewSurface", "(I)V", n_detachPreviewSurface),
    M("exchangeBuffer", "(Landroid/view/Surface;Landroid/view/Surface;IIJ)I", n_exchangeBuffer),
    M("getAPSVersion", "()Ljava/lang/String;", n_getAPSVersion),
    M("getParameters", "([Ljava/lang/String;[Ljava/lang/Object;[Ljava/lang/String;)[Ljava/lang/String;", n_getParameters),
    M("getRuntimeInfo", "(Ljava/lang/Object;)L" CLS "$APSRuntimeInfo;", n_getRuntimeInfo),
    M("previewDecision", "(L" AD "ApsPreviewDecisionParam;Ljava/lang/Object;)L" AD "ApsAdapterDecision$DecisionResult;", n_previewDecision1),
    M("previewDecision", "(L" AD "ApsPreviewDecisionParam;[Ljava/lang/String;Landroid/hardware/camera2/CameraMetadata;)[Ljava/lang/String;", n_previewDecision2),
    M("processImages", "([Ljava/lang/String;[Ljava/lang/Object;[Ljava/lang/String;[B)I", n_processImages1),
    M("processImages", "([Ljava/lang/String;[Ljava/lang/String;L" AD "ApsWatermarkParam;Ljava/lang/Object;)I", n_processImages2),
    M("releaseBuffer", "(Ljava/lang/String;Landroid/hardware/HardwareBuffer;Ljava/lang/Object;)I", n_releaseBuffer),
    M("roiTranslate", "([Landroid/graphics/Rect;)[Landroid/graphics/Rect;", n_roiTranslate),
    M("setBufferQAllocEnable", "(Landroid/view/Surface;Z)I", n_setBufferQAllocEnable),
    M("setEnableAPSAlgoNode", "(Ljava/lang/String;ZLjava/lang/Object;)I", n_setEnableAlgoNode),
    M("setEnableAPSPipeline", "(Ljava/lang/String;ZLjava/lang/Object;)I", n_setEnablePipeline),
    M("setParameters", "([Ljava/lang/String;[Ljava/lang/Object;[Ljava/lang/String;)I", n_setParameters),
    M("setRequestMetadata", "(L" AD "ApsCaptureRequestParam;)V", n_setRequestMetadata),
    M("stop", "(ILjava/lang/Object;)I", n_stop),
    M("unint", "(I[Ljava/lang/String;[Ljava/lang/String;Ljava/lang/Object;)I", n_unint1),
    M("unint", "([Ljava/lang/String;[Ljava/lang/Object;[Ljava/lang/String;)I", n_unint2),
    M("createClient", "(Ljava/lang/Object;)I", n_createClient),
    M("destroyClient", "()I", n_destroyClient),
    M("transact", "(ILjava/util/Map;Ljava/util/Map;)I", n_transact),
};

JNIEXPORT jint JNI_OnLoad(JavaVM *vm, void *reserved) {
    JNIEnv *e;
    if ((*vm)->GetEnv(vm, (void **)&e, JNI_VERSION_1_6) != JNI_OK) return JNI_ERR;
    jclass c = (*e)->FindClass(e, CLS);
    if (!c) { (*e)->ExceptionClear(e); LOGE("APSClient class not found"); return JNI_VERSION_1_6; }
    int n = 0;
    for (size_t i = 0; i < sizeof kMethods / sizeof *kMethods; i++) {      // one by one: a missing method only skips itself
        if ((*e)->RegisterNatives(e, c, &kMethods[i], 1) == 0) n++;
        else { (*e)->ExceptionClear(e); LOGE("not registered: %s %s", kMethods[i].name, kMethods[i].signature); }
    }
    jclass pp = (*e)->FindClass(e, AD "ApsPreviewParam");
    jclass ib = (*e)->FindClass(e, AD "ApsResult$ImageBuffer");
    if (pp && ib) {
        fImageBufferArray = (*e)->GetFieldID(e, pp, "mImageBufferArray", "[L" AD "ApsResult$ImageBuffer;");
        fHardwareBuffer = (*e)->GetFieldID(e, ib, "mHardwareBuffer", "Landroid/hardware/HardwareBuffer;");
    }
    (*e)->ExceptionClear(e);
    // preview result path
    cAPSClient = (*e)->NewGlobalRef(e, c);
    mPost = (*e)->GetStaticMethodID(e, c, "postEventFromNative", "(Ljava/lang/Object;Ljava/lang/Object;)V");
    (*e)->ExceptionClear(e);
    jclass r = (*e)->FindClass(e, AD "ApsResult");
    jclass dc = (*e)->FindClass(e, AD "ApsAdapterDecision$DecisionResult");
    jclass tr = (*e)->FindClass(e, "android/hardware/camera2/TotalCaptureResult");
    (*e)->ExceptionClear(e);
    if (r && ib && pp) {
        cApsResult = (*e)->NewGlobalRef(e, r);
        mResultInit = (*e)->GetMethodID(e, r, "<init>", "()V");
        rImageBuffer = (*e)->GetFieldID(e, r, "mImageBuffer", "L" AD "ApsResult$ImageBuffer;");
        rMessageType = (*e)->GetFieldID(e, r, "mMessageType", "I");
        rPipelineName = (*e)->GetFieldID(e, r, "mPipelineName", "Ljava/lang/String;");
        rIdentity = (*e)->GetFieldID(e, r, "mIdentity", "J");
        rFrameId = (*e)->GetFieldID(e, r, "mFrameId", "J");
        rWidth = (*e)->GetFieldID(e, r, "mWidth", "I");
        rHeight = (*e)->GetFieldID(e, r, "mHeight", "I");
        rBufferType = (*e)->GetFieldID(e, r, "mBufferType", "I");
        rMetadata = (*e)->GetFieldID(e, r, "mMetadata", "Landroid/hardware/camera2/TotalCaptureResult;");
        rDecision = (*e)->GetFieldID(e, r, "mDecisionResult", "L" AD "ApsAdapterDecision$DecisionResult;");
        mAddRef = (*e)->GetMethodID(e, ib, "addRef", "()I");
        mIbClose = (*e)->GetMethodID(e, ib, "close", "()V");
        mGetTimeStamp = (*e)->GetMethodID(e, pp, "getTimeStamp", "()J");
        mGetMetaObj = (*e)->GetMethodID(e, pp, "getMetaObj", "()Landroid/hardware/camera2/CaptureResult;");
        mGetCaptureMode = (*e)->GetMethodID(e, pp, "getCaptureMode", "()Ljava/lang/String;");
        mGetProcParams = (*e)->GetMethodID(e, pp, "getProcessParamters", "()[Ljava/lang/String;");
        mGetRole = (*e)->GetMethodID(e, pp, "getRole", "()[I");
        if ((*e)->ExceptionCheck(e)) { (*e)->ExceptionDescribe(e); (*e)->ExceptionClear(e); rImageBuffer = NULL; }
    }
    if (dc) {
        cDecision = (*e)->NewGlobalRef(e, dc);
        mDecisionInit = (*e)->GetMethodID(e, dc, "<init>", "()V");
        dCameraId = (*e)->GetFieldID(e, dc, "mCameraId", "I");
        dCaptureMode = (*e)->GetFieldID(e, dc, "mCaptureMode", "Ljava/lang/String;");
        if ((*e)->ExceptionCheck(e)) { (*e)->ExceptionClear(e); mDecisionInit = NULL; }
    }
    if (tr) cTotalResult = (*e)->NewGlobalRef(e, tr);
    // capture path
    jclass cp = (*e)->FindClass(e, AD "ApsCaptureParam");
    jclass au = (*e)->FindClass(e, AD "ApsUtils");
    jclass im = (*e)->FindClass(e, "android/media/Image");
    (*e)->ExceptionClear(e);
    if (cp && au && im && ib && r) {
        cApsUtils = (*e)->NewGlobalRef(e, au);
        mCapGetImageBuffer = (*e)->GetMethodID(e, cp, "getImageBuffer", "()L" AD "ApsResult$ImageBuffer;");
        mIbGetImage = (*e)->GetMethodID(e, ib, "getImage", "()Landroid/media/Image;");
        mIbGetTimestamp = (*e)->GetMethodID(e, ib, "getTimestamp", "()J");
        mImgW = (*e)->GetMethodID(e, im, "getWidth", "()I");
        mImgH = (*e)->GetMethodID(e, im, "getHeight", "()I");
        mYuvNoPad = (*e)->GetStaticMethodID(e, au, "getYuvDataWithoutPadding", "(Landroid/media/Image;I[B)[B");
        mNv21Jpeg = (*e)->GetStaticMethodID(e, au, "convertNV21DataToJpeg", "([BII)[B");
        rCopyBuffer = (*e)->GetFieldID(e, r, "mCopyBuffer", "[B");
        mCapGetLogicMeta = (*e)->GetMethodID(e, cp, "getLogicMeta", "()Landroid/hardware/camera2/CameraMetadata;");
        jclass crc = (*e)->FindClass(e, "android/hardware/camera2/CaptureResult");
        jclass ic = (*e)->FindClass(e, "java/lang/Integer");
        if (crc && ic) {
            cCaptureResult = (*e)->NewGlobalRef(e, crc); cInteger = (*e)->NewGlobalRef(e, ic);
            mResultGet = (*e)->GetMethodID(e, crc, "get", "(Landroid/hardware/camera2/CaptureResult$Key;)Ljava/lang/Object;");
            mIntValue = (*e)->GetMethodID(e, ic, "intValue", "()I");
            jfieldID fk = (*e)->GetStaticFieldID(e, crc, "JPEG_ORIENTATION", "Landroid/hardware/camera2/CaptureResult$Key;");
            if (fk) gKeyJpegOrientation = (*e)->NewGlobalRef(e, (*e)->GetStaticObjectField(e, crc, fk));
        }
        if ((*e)->ExceptionCheck(e)) { (*e)->ExceptionDescribe(e); (*e)->ExceptionClear(e); mNv21Jpeg = NULL; }
    }
    gPipelinePreview = (*e)->NewGlobalRef(e, (*e)->NewStringUTF(e, "pipeline_preview"));
    (*e)->ExceptionClear(e);
    LOGI("colorport APS replacement loaded: %d natives, preview fields %s", n, fImageBufferArray && fHardwareBuffer ? "ok" : "MISSING");
    return JNI_VERSION_1_6;
}
