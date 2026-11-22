#!/usr/bin/env python3
"""camalgo_x9.py - OPPO Camera's APS algorithm list (oplus_camera_algo_switch_config) for a Pixel (v41).
usage: camalgo_x9.py <x9 algo switch json (decoded, devtools/decode_camera_config.sh)> <out.json> [algo,algo,...]

The camera SDK reads, per camera mode, which algorithms OPPO's image processor (APS) runs on a picture, and OPPO Camera
offers a feature only when its algorithm is listed (the filter button needs aps_algo_filter). The Find X9's file is
encrypted and failed to parse here, so the list was empty: no filters. The port's APS replacement
(native/apsclient) does only what it implements, so every algorithm is switched off except the given ones
(default aps_algo_filter: the replacement applies the filter LUT). aps_version 2 / aps_mode 1 keep what the
patched SDK already used (camconfig: getApsMode() = 1); the capture lists are only parsed with APS mode 1 or 2.
No preview configs: the preview needs none (camconfig: getSupportApsPreview() = true).
aps_algo_watermark is left out on purpose: OPPO's APS draws the photo watermark itself from a style id, which the
replacement cannot - OPPO Camera would frame the quick thumbnail but save the photo without the watermark.
"""
import json, re, sys

def main():
    if len(sys.argv) not in (3, 4): sys.exit(__doc__)
    j = json.loads(re.sub(r"//[^\n]*", "", open(sys.argv[1]).read()), strict=False)
    keep = set((sys.argv[3] if len(sys.argv) == 4 else "aps_algo_filter").split(","))
    out = {"file_version": j["file_version"], "aps_version": 2, "aps_mode": 1, "aps_capture_configs": []}
    on = 0
    for c in j["aps_capture_configs"]:
        ents = []
        for e in c["entity"]:
            n = {k: (v if k in ("id", "enable") or k in keep else 0) for k, v in e.items()}
            on += sum(1 for k in keep if n.get(k))
            ents.append(n)
        out["aps_capture_configs"].append({**{k: v for k, v in c.items() if k != "entity"}, "entity": ents})
    json.dump(out, open(sys.argv[2], "w"), indent=1)
    print(f"  {len(out['aps_capture_configs'])} modes, {on} algorithm entries on ({', '.join(sorted(keep))})")

if __name__ == "__main__":
    main()
