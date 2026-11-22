#!/usr/bin/env python3
"""thermal_polling.py - teozazaa's "Tensor G3 Thermal Tweak v5.1" for the Pixel thermal HAL config (v42).

usage: thermal_polling.py <thermal_info_config.json> <out.json>
       exit 0 = written, 3 = already patched, 1 = not a config this script knows

Pixel 8 (shiba) stock polls the skin-temperature virtual sensors only every 300 s (60 s for the charging
ones) while they are below their first threshold, so a fast heat-up (gaming, charging + load) is noticed late
and then throttled hard. Poll them every 5 s. Only PollingDelay changes: HotThreshold / HotHysteresis /
PassiveDelay and everything else stay as Google shipped them (the script checks that). VIRTUAL-SKIN-HINT
(a UI hint, 300 s on every Pixel) and VIRTUAL-SKIN-SPEAKER are left alone, as in Teo's module.
Same 8 changes as his module's file; applied by sensor name, so it follows vendor updates.
"""
import json, re, sys

SENSORS = {  # name: new PollingDelay (ms)
    "VIRTUAL-SKIN": 5000, "VIRTUAL-SKIN-CPU-LIGHT-ODPM": 5000, "VIRTUAL-SKIN-CPU-MID": 5000,
    "VIRTUAL-SKIN-CPU-HIGH": 5000, "VIRTUAL-SKIN-SOC": 5000, "VIRTUAL-SKIN-GPU": 5000,
    "VIRTUAL-SKIN-CHARGE-WIRED": 5000, "VIRTUAL-SKIN-CHARGE-PERSIST": 5000,
}

def main():
    if len(sys.argv) != 3: sys.exit(__doc__)
    text = open(sys.argv[1]).read()
    orig = json.loads(text)
    names = {s.get("Name"): s for s in orig.get("Sensors", [])}
    missing = [n for n in SENSORS if n not in names]
    if missing: print("  sensors not in this config: " + ", ".join(missing)); sys.exit(1)
    changed = 0
    for name, ms in SENSORS.items():
        # the sensor's own object: from its "Name" to the next "Name" (sensor or sub-object) - PollingDelay is a
        # top-level key of each sensor in Pixel configs
        m = re.search(r'"Name"\s*:\s*"%s"' % re.escape(name), text)
        nxt = re.search(r'"Name"\s*:', text[m.end():])
        end = m.end() + (nxt.start() if nxt else len(text) - m.end())
        seg = text[m.end():end]
        pm = list(re.finditer(r'("PollingDelay"\s*:\s*)(\d+)', seg))
        if len(pm) != 1: print("  %s: %d PollingDelay keys - unknown layout" % (name, len(pm))); sys.exit(1)
        old = int(pm[0].group(2))
        if old == ms: continue
        a, b = m.end() + pm[0].start(2), m.end() + pm[0].end(2)
        text = text[:a] + str(ms) + text[b:]; changed += 1
        print("  %s PollingDelay %d -> %d ms" % (name, old, ms))
    new = json.loads(text)
    # nothing else may differ
    for s in new["Sensors"]:
        o = dict(names[s["Name"]]); n = dict(s)
        if s["Name"] in SENSORS: o.pop("PollingDelay"); n.pop("PollingDelay")
        if o != n: print("  %s: unexpected change - not written" % s["Name"]); sys.exit(1)
    if {k: v for k, v in new.items() if k != "Sensors"} != {k: v for k, v in orig.items() if k != "Sensors"}:
        print("  unexpected change outside Sensors - not written"); sys.exit(1)
    if not changed: sys.exit(3)
    open(sys.argv[2], "w").write(text)

if __name__ == "__main__":
    main()
