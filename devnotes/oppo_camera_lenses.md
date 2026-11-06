# OPPO Camera on the Pixel: ultra-wide, zoom animation, 60 fps video (findings, v36)

## What the Pixel 8 offers (dumpsys media.camera)
- Logical rear camera "0": physical ids [2 4 3], `android.control.zoomRatioRange` = 0.549 .. 8.0, fps ranges up to [60 60].
  The HAL switches to the ultra-wide by itself when the zoom ratio is below 1.
- Physical "3": the ultra-wide (focal length 1.95 mm, sensor 5.04 x 3.77 mm). "2" is the main sensor, "4" the main
  sensor's second (cropped) mode. Front logical "1": zoom 0.896 .. 10.
- OPPO Camera sees ids 0-5 (camera_id_list).

## How OPPO Camera decides lenses
- SDK `CameraCharacteristicsHelper.initialize()` gives each camera id an OPPO role (`getCameraTypeByTypeId`):
  0 rear_main, 1 front_main, 2 rear_wide (ultra-wide), 3 front_wide, 6 rear_tele, 8 rear_portrait, 12 rear_sat, ...
  On the Find X9 the role comes from the HAL tag com.oplus.supported.cameraid.type; the port derives it from the id
  (dexpatch camconfig: only ids 0 and 1).
- App zoom bar (`ZoomUIManager` r2, `BaseMode.D7()` -> cb/b): min zoom 1.0 for the rear because the ultra-wide is only
  offered through SAT (role rear_sat, multi-lens logical camera) or the "none SAT" ultra-wide path, both gated by
  feature flags (`com.oplus.feature.ultra.wide.angle.support`, `pref_none_sat_ultra_wide_angle_key`, ...).
- Feature flags: `CameraConfig` -> SDK `FeatureApi/CameraConfigure.getProjectSupportFeatureValue()` -> `sVendorTagMap`.
  That map is only filled from a "version 2" config file `oplus_camera_feature_config` (big-endian ints: version,
  count, then {tag, length, bytes}; tag 1 = "key:value|key:value", tag 2 = feature protobuf). Version 1
  (`camera_unit_feature_config.protobuf`, present) wins when it exists and does not fill the map. On the Find X9 the
  values come from the HAL's static vendor tags (`CameraUnitUtils.getVendorTagConfig`), which the Pixel does not have.
- Stream fps per camera: `CameraCharacteristicsWrapper.KEY_AVAILABLE_STREAM_FPS_RANGES` (OPPO HAL tag) ->
  `sCameraTypeStreamFpsRangesMap`; null on the Pixel ("availableStreamFpsRanges: null") -> likely why there is no
  60 fps video option.

## Tried
- `ultrawide_role_experiment.diff`: role = id ^ (id >> 1) (0 rear_main, 1 front_main, 3 rear_wide). The SDK then lists
  [rear_main, rear_wide], but the zoom bar is unchanged (feature flags / SAT still missing). Not committed.

## Options
1. SAT: give Pixel "0" the role rear_sat (12) and the physical cameras their roles, so OPPO's SAT zoom (smooth zoom
   animation, 0.6x point) drives CONTROL_ZOOM_RATIO on the logical camera. Needs a role lookup that does not fit the
   current 9-unit patch, and SAT probably reads more OPPO vendor tags.
2. Feature map: ship an `oplus_camera_feature_config` (version 2) with the protobuf as tag 2 and a key:value list as
   tag 1 (ultra-wide support, 60 fps, ...), and drop the version-1 file. Needs the list of keys/values OPPO Camera
   expects; the Find X9 HAL's values are unknown.
3. Stream fps: synthesize KEY_AVAILABLE_STREAM_FPS_RANGES from android.control.aeAvailableTargetFpsRanges.
