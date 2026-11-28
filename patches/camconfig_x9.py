#!/usr/bin/env python3
"""camconfig_x9.py - OPPO Camera's feature list (oplus_camera_config) for a Pixel, from the Find X9's own list (v41).
usage: camconfig_x9.py <x9.json (decoded, devtools/decode_camera_config.sh)> <pixel.json> <out.json>

The Find X9 list (633 entries) is what makes OPPO Camera the Find X9 camera (EV control, 0.6/1/2/3/6 zoom points,
HI-RES, film filters, Hasselblad style and watermark, ...). Some of it only works with OPPO's image processor (APS) or
the Find X9's MediaTek camera hardware, and breaks the Pixel (live tests 2026-11-21/22):
  decision    capture.surface.decision.support: the shutter waits for an APS capture decision -> no photo is saved
  previewhdr  preview/capture HDR, SDR->HDR display boost: harsh, over-contrasted preview (front and rear)
  aps         work handed to APS (preview of high-fps video, faces, flash, gestures): no preview in MASTER/XPAN/Night
  eis         OPPO's EIS runs in APS -> no stabilization; the Pixel's EIS is used instead (dexpatch cameis + below)
  raw         RAW10 / turbo RAW / MIPI capture streams the Pixel HAL refuses (portrait, MASTER)
  mtk         MediaTek-only keys
Those groups are left out; the Pixel's own tested values (patches/oplus_camera_config.pixel.json: zoom range, picture
sizes, 60 fps, XPAN, ...) replace the Find X9 values; com.oplus.feature.video.super.eis.only.wide.support makes the
camera SDK set Android's CONTROL_VIDEO_STABILIZATION_MODE (the Pixel's EIS); com.oplus.surround.record.ozo.none.support
makes OPPO Camera record AAC audio instead of OPPO's OZO surround audio, which has no encoder on the Pixel.
"""
import json, re, sys

DROP = {
    "decision": r"^com\.oplus\.capture\.surface\.decision\.support$",
    "previewhdr": r"preview\.hdr|sdr\.to\.hdr|capture\.hdr|liveshot\.hdr|hdr\.cap\.mode|merge\.hdr",
    "aps": r"\.aps\b|in\.aps|by\.aps|to\.aps|aps\.(both|support|capture)|oscene\.aps",
    "eis": r"eis",
    "raw": r"raw10|turboraw|turbo\.raw|\.raw\.10bit|hq\.raw|mipi",
    "mtk": r"\.mtk\.|mtk\.",
}
ADD = [{"VendorTag": "com.oplus.feature.video.super.eis.only.wide.support", "Type": "Byte", "Count": "1", "Value": "1"},
       # v42 video recording: Util.K0() in OPPO Camera picks OPPO's OZO surround audio unless this key is set, or the
       # audio HAL answers "surround_record" with another value. The Pixel answers nothing -> OZO -> the audio/ozoaudio
       # encoder doesn't exist -> recording stops after ~0.1 s ("hold for longer to record a video"). With it: AAC.
       {"VendorTag": "com.oplus.surround.record.ozo.none.support", "Type": "Byte", "Count": "1", "Value": "1"}]

def main():
    if len(sys.argv) != 4: sys.exit(__doc__)
    x9 = json.load(open(sys.argv[1])); px = json.load(open(sys.argv[2]))
    pk = {d["VendorTag"]: d for d in px}
    out, dropped, seen = [], {}, set()
    for d in x9:
        k = d["VendorTag"]; seen.add(k)
        if k in pk: out.append(pk[k]); continue
        g = next((n for n, r in DROP.items() if re.search(r, k)), None)
        if g: dropped[g] = dropped.get(g, 0) + 1; continue
        out.append(d)
    out += [d for d in px if d["VendorTag"] not in seen]
    have = {d["VendorTag"] for d in out}
    out += [d for d in ADD if d["VendorTag"] not in have]
    json.dump(out, open(sys.argv[3], "w"), indent=1)
    print(f"  {len(out)} entries (Find X9 {len(x9)}, left out: " + ", ".join(f"{g} {n}" for g, n in dropped.items()) + ")")

if __name__ == "__main__":
    main()
