#!/usr/bin/env python3
"""camconfig_pixel.py - adapt the Find X9 OPPO camera config (camera_unit_config, third_camera_unit_config) to a Pixel.
usage: camconfig_pixel.py <in> <out>
 - usecase_info: drop tuning_data_yuv / tuning_data_raw (sizes come only from OPPO's camera HAL -> "appSurfaceSize is
   null", stream surface error 10002) and raw16_output (same RAW_SENSOR surface as raw_output on a Pixel ->
   "Surface already has a stream created for it")
 - mode_operation_mode / feature_operation_mode: OPPO vendor session modes (0x8001 ...) -> 0; the Pixel HAL rejects them
   ("ConvertToHalStreamConfigurationMode: Unknown configuration mode 32769")
 - v35: front cameras: no raw_output (the Pixel 8 front camera has no RAW_SENSOR stream -> "The stream is not
   available, format: 32", session configure error 10002) - in front_* use cases and entries naming a front camera
 - v38: rear photo use cases (standard_photo_case, ...): no raw_output either. A RAW stream on the logical rear camera
   makes the Pixel HAL lock the lead camera to the main sensor ("Lock lead camera to default camera Rear due to
   logical raw configured"), so zoom 0.6 never switches to the ultra-wide. Captures use capture_yuv; only the
   professional_* (PRO mode, RAW/DNG) use cases keep it
 - v39: professional_* (PRO mode): one RAW stream. OPPO asks for RAW + RAW10 from rear_main/rear_wide/rear_tele and a
   preview on rear_sat; on the Pixel all of them are the logical rear camera -> 6 RAW streams -> the camera HAL aborts
   ("Check failed: sinfo.raw.raw_streams.size() <= 2") and every camera stops until it restarts. Use the photo case
   layout instead: preview + capture_yuv + raw_output on var_camera
 - v40: xpan_* (XPAN mode): OPPO captures two full-size RAW10 streams (capture_raw10_fullsize + capture_raw10_dol) and
   builds the picture in its APS; the port's APS replacement takes YUV frames only, so nothing was saved. Use
   preview + capture_yuv like the photo case, and vendor_tag_type_values "com.oplus.xpan.main.picturesize" (read by the
   camera SDK) 7872x2912 -> 4000x2000, the Pixel's widest YUV size (no 65:24 size on the Pixel)
The rest of the file is kept byte for byte."""
import json, re, sys

def strip_streams(s):
    for key in ("tuning_data_yuv", "tuning_data_raw", "raw16_output"):
        s = re.sub(r'\s*,\s*\{\s*"%s"\s*:\s*"[^"]*"\s*\}' % key, "", s)
        s = re.sub(r'\{\s*"%s"\s*:\s*"[^"]*"\s*\}\s*,\s*' % key, "", s)
    return s

def _drop(s, key, val):
    s = re.sub(r'\s*,\s*\{\s*"%s"\s*:\s*"%s"\s*\}' % (key, val), "", s)
    return re.sub(r'\{\s*"%s"\s*:\s*"%s"\s*\}\s*,\s*' % (key, val), "", s)

def strip_raw(s):
    s = _drop(s, "raw_output", r"front_[a-z_]*")
    out, pos = [], 0
    for m in re.finditer(r'"(?!professional)[a-z0-9_]*case"\s*:\s*\[', s):
        if m.start() < pos: continue
        i = m.end() - 1; depth = 0
        for j in range(i, len(s)):
            depth += {"[": 1, "]": -1}.get(s[j], 0)
            if depth == 0: break
        out.append(s[pos:i]); out.append(_drop(s[i:j + 1], "raw_output", r'[^"]*')); pos = j + 1
    out.append(s[pos:])
    return "".join(out)

PRO_CASE = '[{"preview": "var_camera"}, {"capture_yuv": "var_camera"}, {"raw_output": "var_camera"}]'

XPAN_CASE = '[{"preview": "var_camera"}, {"capture_yuv": "var_camera"}]'

def pro_cases(s, prefix="professional", case=PRO_CASE):
    out, pos = [], 0
    for m in re.finditer(r'"%s[a-z0-9_]*case"\s*:\s*\[' % prefix, s):
        i = m.end() - 1; depth = 0
        for j in range(i, len(s)):
            depth += {"[": 1, "]": -1}.get(s[j], 0)
            if depth == 0: break
        out.append(s[pos:i]); out.append(case); pos = j + 1
    out.append(s[pos:])
    return "".join(out)

def xpan_size(s):
    return re.sub(r'("com\.oplus\.xpan\.(?:main|wide|tele)\.picturesize"\s*:\s*)"[0-9]+x[0-9]+"', r'\1"4000x2000"', s)

def zero_modes(s):
    d = json.loads(s)
    def zero(o):
        for k, v in o.items():
            if isinstance(v, dict): zero(v)
            elif isinstance(v, str): o[k] = "0"
    for k in ("mode_operation_mode", "feature_operation_mode"):
        if not isinstance(d.get(k), dict): continue
        zero(d[k])
        m = re.search(r'"%s"\s*:\s*\{' % k, s); i = m.end() - 1; depth = 0
        for j in range(i, len(s)):
            depth += {"{": 1, "}": -1}.get(s[j], 0)
            if depth == 0: break
        s = s[:i] + json.dumps(d[k]) + s[j + 1:]
    return s

src = open(sys.argv[1], encoding="utf-8").read()
out = xpan_size(zero_modes(pro_cases(pro_cases(strip_raw(strip_streams(src))), "xpan", XPAN_CASE)))
json.loads(out)
open(sys.argv[2], "w", encoding="utf-8").write(out)
print("  %s: %d tuning/raw16/RAW streams removed, operation modes set to 0" % (sys.argv[1].rsplit("/", 1)[-1],
      sum(src.count(k) - out.count(k) for k in ("tuning_data_yuv", "tuning_data_raw", "raw16_output", "raw_output"))))
