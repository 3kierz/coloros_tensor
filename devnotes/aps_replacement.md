# OPPO Camera: APS replacement (design notes)

## Why
OPPO Camera's photo modes show their preview only through OPPO's APS image engine. The app never hands its own
preview surface to the camera in photo modes. APS cannot run on a Tensor Pixel: its core `libAlgoProcess.so`
(Find X9 odm, 9 MB) is built on MediaTek's camera stack (`libmtkisp_metadata_v3`,
`vendor.mediatek.hardware.camera.isphal`, `libgralloc_extra`, `libion`).

## State reached (v32, tested on the phone)
- The SDK finds the Pixel cameras (roles 0 = rear_main, 1 = front_main), its config is adapted
  (`patches/camconfig_pixel.py`), and the Pixel HAL accepts the session: preview YUV 1440x1080, capture YUV and RAW
  4080x3072, operation mode 0.
- Preview frames arrive in the SDK's internal ImageReader ("PREVIEW_RECEIVING").
- APS mode comes from `AlgoSwitchConfig.getApsMode()`, read from `oplus_camera_algo_switch_config`. That file
  (like `oplus_camera_aps_config` and `oplus_camera_config`) is encrypted and fails to parse here
  ("cannot be converted to JSONObject"), so the mode falls back to `NoneApsImpl`.
  Modes: 1 = FullApsImpl, 2 = CaptureApsImpl, 3 = PreviewApsImpl, other = NoneApsImpl.
- `NoneApsImpl.attachPreviewSurface` is empty; its preview frames only go to a listener ("APS_MISS_FRAME").

## Plan: replace libAPSClient-jni.so (JNI layer), not libAlgoProcess.so
The JNI layer's interface is plain Java: `com.oplus.ocs.camera.consumer.apsAdapter.APSClient` natives (registered
with RegisterNatives). The original library fills a function table `gAPSOps` (pfnXxx) from 57 `camAps*` symbols of
libAlgoProcess.so; replacing the JNI layer avoids reverse-engineering those C structures.

Natives (signatures from the SDK dex):
```
create(Ljava/lang/Object;)I                      destroy()I
createClient(Ljava/lang/Object;)I                destroyClient()I
algoInit(ApsInitParameter;Ljava/lang/Object;)I   algoInit([String;[Object;[String;[String;)I
unint(I[String;[String;Object)I                  unint([String;[Object;[String;)I
attachPreviewSurface(ILandroid/view/Surface;I)V  detachPreviewSurface(I)V
addPreviewFrameBuff(ApsPreviewParam;ApsWatermarkParam;)I
addFrameBuff(ApsCaptureParam;Object)I            addFrameBuff([String;[Object;[String;)I
processImages([String;[String;ApsWatermarkParam;Object)I   processImages([String;[Object;[String;[B)I
previewDecision(ApsPreviewDecisionParam;Object)ApsAdapterDecision$DecisionResult
previewDecision(ApsPreviewDecisionParam;[String;CameraMetadata)[String
releaseBuffer(String;HardwareBuffer;Object)I     exchangeBuffer(Surface;Surface;IIJ)I
setParameters([String;[Object;[String;)I         getParameters([String;[Object;[String;)[String
setRequestMetadata(ApsCaptureRequestParam;)V     setEnableAPSAlgoNode(String;ZObject)I
setEnableAPSPipeline(String;ZObject)I            setBufferQAllocEnable(Surface;Z)I
stop(ILjava/lang/Object;)I                       clear(Ljava/lang/Object;)I
getRuntimeInfo(Object)APSClient$APSRuntimeInfo   getAPSVersion()Ljava/lang/String;
roiTranslate([Landroid/graphics/Rect;)[Landroid/graphics/Rect;
transact(ILjava/util/Map;Ljava/util/Map;)I
```
Callback to Java: `APSClient.postEventFromNative(Object client, Object ApsResult)`.

Preview data: `ApsPreviewParam.mImageBufferArray` -> `ApsResult$ImageBuffer` with `mHardwareBuffer`, `mImage`,
`mImageReader`, `mFormat`, `mTimestamp`. Frames are YUV_420_888 (format 35) 1440x1080.

Phase 1 (preview): create/createClient/algoInit return 0; attachPreviewSurface keeps an ANativeWindow per id;
addPreviewFrameBuff locks the frame's AHardwareBuffer, converts YUV to RGBA into the window, and releases the frame
(how Java expects the release - return code, releaseBuffer or an ApsResult event - is the next thing to read in
FullApsImpl/ApsPreviewAdapterImpl). Force APS mode 1 (patch `AlgoSwitchConfig.getApsMode`).
Phase 2 (photos): addFrameBuff/processImages -> JPEG from the capture YUV, delivered as an ApsResult event.

Build: own C code with the NDK (`~/build/android-ndk-r29`), installed as /product/lib64/libAPSClient-jni.so
(replacing OPPO's copy that fix_boot.sh copies from /my_product/lib64).
