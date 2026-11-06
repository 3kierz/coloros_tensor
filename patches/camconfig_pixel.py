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

def strip_front_raw(s):
    s = _drop(s, "raw_output", r"front_[a-z_]*")
    out, pos = [], 0
    for m in re.finditer(r'"front_[a-z0-9_]*case"\s*:\s*\[', s):
        if m.start() < pos: continue
        i = m.end() - 1; depth = 0
        for j in range(i, len(s)):
            depth += {"[": 1, "]": -1}.get(s[j], 0)
            if depth == 0: break
        out.append(s[pos:i]); out.append(_drop(s[i:j + 1], "raw_output", r'[^"]*')); pos = j + 1
    out.append(s[pos:])
    return "".join(out)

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
out = zero_modes(strip_front_raw(strip_streams(src)))
json.loads(out)
open(sys.argv[2], "w", encoding="utf-8").write(out)
print("  %s: %d tuning/raw16/front RAW streams removed, operation modes set to 0" % (sys.argv[1].rsplit("/", 1)[-1],
      sum(src.count(k) - out.count(k) for k in ("tuning_data_yuv", "tuning_data_raw", "raw16_output", "raw_output"))))
