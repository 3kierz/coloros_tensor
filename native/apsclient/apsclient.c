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
static jmethodID mPost, mResultInit, mDecisionInit, mAddRef, mGetTimeStamp, mGetMetaObj, mGetCaptureMode,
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
// still capture: not implemented yet (phase 2) - report failure so the SDK does not wait for a result
static jint n_addFrameBuff1(JNIEnv *e, jobject t, jobject p, jobject o) { LOGE("addFrameBuff: capture not implemented"); return -1; }
static jint n_addFrameBuff2(JNIEnv *e, jobject t, jobjectArray a, jobjectArray b, jobjectArray c) { LOGE("addFrameBuff[]: capture not implemented"); return -1; }
static jint n_processImages1(JNIEnv *e, jobject t, jobjectArray a, jobjectArray b, jobjectArray c, jbyteArray d) { return -1; }
static jint n_processImages2(JNIEnv *e, jobject t, jobjectArray a, jobjectArray b, jobject w, jobject o) { return -1; }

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

static inline uint8_t clamp8(int v) { return v < 0 ? 0 : v > 255 ? 255 : v; }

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
    if (!mPost || !rImageBuffer || !mResultInit) return 0;
    pthread_mutex_lock(&gLock);
    jobject weak = gWeak ? (*e)->NewLocalRef(e, gWeak) : NULL;
    pthread_mutex_unlock(&gLock);
    if (!weak) return 0;
    jobject res = (*e)->NewObject(e, cApsResult, mResultInit);
    if (clearExc(e, "new ApsResult") || !res) return 0;
    (*e)->CallIntMethod(e, ib, mAddRef);                 // the result holds the buffer until the app closes it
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
    if (meta && cTotalResult && (*e)->IsInstanceOf(e, meta, cTotalResult)) (*e)->SetObjectField(e, res, rMetadata, meta);
    if (cDecision && mDecisionInit) {
        jobject dr = (*e)->NewObject(e, cDecision, mDecisionInit);
        if (!clearExc(e, "new DecisionResult") && dr) {
            if (dCameraId) (*e)->SetIntField(e, dr, dCameraId, 0);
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

static jint n_addPreviewFrameBuff(JNIEnv *e, jobject t, jobject param, jobject wm) {
    if (!param || !fImageBufferArray) return 0;
    jobjectArray arr = (jobjectArray)(*e)->GetObjectField(e, param, fImageBufferArray);
    if (!arr || (*e)->GetArrayLength(e, arr) < 1) return 0;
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
        if (!postPreview(e, param, ib, &d) && gFrames % 120 == 0)
            LOGE("preview frame %ux%u: no surface and result not posted", d.width, d.height);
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
        mGetTimeStamp = (*e)->GetMethodID(e, pp, "getTimeStamp", "()J");
        mGetMetaObj = (*e)->GetMethodID(e, pp, "getMetaObj", "()Landroid/hardware/camera2/CaptureResult;");
        mGetCaptureMode = (*e)->GetMethodID(e, pp, "getCaptureMode", "()Ljava/lang/String;");
        mGetProcParams = (*e)->GetMethodID(e, pp, "getProcessParamters", "()[Ljava/lang/String;");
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
    gPipelinePreview = (*e)->NewGlobalRef(e, (*e)->NewStringUTF(e, "pipeline_preview"));
    (*e)->ExceptionClear(e);
    LOGI("colorport APS replacement loaded: %d natives, preview fields %s", n, fImageBufferArray && fHardwareBuffer ? "ok" : "MISSING");
    return JNI_VERSION_1_6;
}
