#!/usr/bin/env python3
"""Summarise a `hidraw guided` JSONL capture as Markdown tables (axes + buttons).

Usage: python3 tools/analyze_capture.py captures/capture-YYYYmmdd-HHMMSS.jsonl > out.md

Motion fields are interpreted as little-endian int16 slots after the report-ID byte;
the table shows the peak (largest |value|) per slot so the dominant axis and its sign
stand out. Raw hex stays in the capture file if this interpretation turns out wrong.
"""
import collections
import json
import sys


def int16s(p):
    return [int.from_bytes(p[i:i + 2], "little", signed=True) for i in range(0, len(p) - 1, 2)]


def main(path):
    reports = collections.defaultdict(list)       # step -> [(t, key, payload)]
    buttons = []
    all_reports = []
    descriptors = {}
    for line in open(path):
        line = line.strip()
        if not line:
            continue
        e = json.loads(line)
        if e.get("event") == "attach":
            descriptors[e["dev"]] = e.get("descriptor", "")
        elif e.get("event") == "button":
            buttons.append(e)
        elif "hex" in e:
            b = bytes.fromhex(e["hex"])
            p = b[1:] if e["id"] and b and b[0] == e["id"] else b
            key = f"{e['dev']}#{e['id']}"
            all_reports.append((e["t"], key, p))
            if "step" in e:
                reports[e["step"]].append((e["t"], key, p))

    out = [f"# Capture analysis: `{path}`", ""]
    out.append(f"Devices: {', '.join(descriptors) or 'none attached'}; total reports: {len(all_reports)}")
    out.append("")

    out += ["## Axes", "",
            "| step | report | n | rate (Hz) | peak per int16 slot | dominant |",
            "|---|---|---|---|---|---|"]
    order = ["rest", "slide_right", "slide_left", "slide_away", "slide_toward", "pull_up", "push_down",
             "tilt_away", "tilt_toward", "tilt_right", "tilt_left", "twist_cw", "twist_ccw"]
    steps = order + sorted(s for s in reports if s not in order)
    for step in steps:
        rows = reports.get(step, [])
        if not rows:
            out.append(f"| {step} | – | 0 | – | – | – |")
            continue
        by_key = collections.defaultdict(list)
        for t, k, p in rows:
            by_key[k].append((t, p))
        best = None
        for k in sorted(by_key):
            rs = by_key[k]
            span = rs[-1][0] - rs[0][0]
            rate = f"{(len(rs) - 1) / span:.0f}" if span > 0 else "–"
            if len(rs[0][1]) % 2:
                out.append(f"| {step} | {k} | {len(rs)} | {rate} | (odd length {len(rs[0][1])}) | |")
                continue
            peak = [0] * (len(rs[0][1]) // 2)
            for _, p in rs:
                for i, v in enumerate(int16s(p)[:len(peak)]):
                    if abs(v) > abs(peak[i]):
                        peak[i] = v
            dom = max(range(len(peak)), key=lambda i: abs(peak[i])) if peak else None
            if dom is not None and (best is None or abs(peak[dom]) > abs(best[2])):
                best = (k, dom, peak[dom])
            out.append(f"| {step} | {k} | {len(rs)} | {rate} | {' '.join(f'{v:+d}' for v in peak)} | |")
        if best and abs(best[2]) > 20:
            out[-1] = out[-1][:-2] + f" **{best[0]} slot {best[1]} {'+' if best[2] > 0 else '−'}** |"

    peaks = collections.defaultdict(int)
    for _, k, p in all_reports:
        if len(p) % 2 == 0:
            for v in int16s(p):
                peaks[k] = max(peaks[k], abs(v))
    out += ["", "Largest |int16| seen per report over the whole capture: "
            + ", ".join(f"{k}: {v}" for k, v in sorted(peaks.items())), ""]

    out += ["## Buttons", "", "| label | report | byte | bit | payload bit # |", "|---|---|---|---|---|"]
    for b in buttons:
        # byte 0 is the report-ID byte; older hidraw builds wrongly counted it on the first report
        b["hits"] = [h for h in b.get("hits", []) if h["byte"] >= 1]
        for h in b["hits"]:
            payload_bit = (h["byte"] - 1) * 8 + h["bit"]
            out.append(f"| {b['label']} | {h['key']} | {h['byte']} | {h['bit']} | {payload_bit} |")
    seen = collections.Counter((h["key"], h["byte"], h["bit"]) for b in buttons for h in b.get("hits", []))
    dups = [k for k, n in seen.items() if n > 1]
    if dups:
        out += ["", f"⚠ bits claimed by more than one label: {dups}"]
    print("\n".join(out))


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
