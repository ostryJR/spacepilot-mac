#!/usr/bin/env python3
"""Phase 0 device inventory (read-only). Writes the SpacePilot Pro's USB/HID facts to docs/device/.

Usage: python3 tools/inventory.py [--vid 0x046d] [--pid 0xc629] [--out docs/device]

Needs build/usbdesc and build/hidraw (run `make` first). Serial numbers are redacted.
"""
import argparse
import datetime
import json
import os
import plistlib
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import hidparse  # noqa: E402

SERIAL_RE = re.compile(r"serial", re.I)


def run(cmd):
    return subprocess.run(cmd, capture_output=True, check=False)


def redact(node):
    if isinstance(node, dict):
        return {k: ("<redacted>" if SERIAL_RE.search(k) else redact(v)) for k, v in node.items()}
    if isinstance(node, list):
        return [redact(v) for v in node]
    return node


def header(cmd):
    return f"# {' '.join(cmd)}\n# captured {datetime.datetime.now().isoformat(timespec='seconds')}\n\n"


def matches(d, vid, pid):
    return d.get("idVendor") == vid and d.get("idProduct") == pid


def ioreg_text(node, depth=0):
    """Render an `ioreg -a` subtree as indented text (like ioreg -l, but only this subtree)."""
    pad = "  " * depth
    name = node.get("IORegistryEntryName", "?")
    cls = node.get("IOObjectClass", "?")
    out = [f"{pad}+-o {name}  <class {cls}>"]
    for k in sorted(node):
        if k in ("IORegistryEntryChildren",):
            continue
        v = node[k]
        if isinstance(v, (bytes, bytearray)):
            v = "<" + v.hex() + ">"
        elif isinstance(v, (dict, list)):
            v = json.dumps(v, default=lambda b: b.hex() if isinstance(b, (bytes, bytearray)) else str(b))
        out.append(f"{pad}  |   \"{k}\" = {v}")
    for c in node.get("IORegistryEntryChildren", []):
        out += ioreg_text(c, depth + 1)
    return out


def walk(node, fn):
    if isinstance(node, dict):
        fn(node)
        for c in node.get("IORegistryEntryChildren", []):
            walk(c, fn)
    elif isinstance(node, list):
        for n in node:
            walk(n, fn)


def find_in_profiler(node, vid, pid, path=()):
    hits = []
    if isinstance(node, dict):
        blob = json.dumps(node.get("_name", "")) + " " + " ".join(
            str(v) for k, v in node.items() if not isinstance(v, (dict, list)))
        vid_s, pid_s = f"0x{vid:04x}", f"0x{pid:04x}"
        if (vid_s in blob.lower() and pid_s in blob.lower()) or "spacepilot" in blob.lower():
            hits.append((path, node))
        for k, v in node.items():
            if isinstance(v, (list, dict)):
                hits += find_in_profiler(v, vid, pid, path + (node.get("_name", k),))
    elif isinstance(node, list):
        for v in node:
            hits += find_in_profiler(v, vid, pid, path)
    return hits


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--vid", type=lambda s: int(s, 0), default=0x046d)
    ap.add_argument("--pid", type=lambda s: int(s, 0), default=0xc629)
    ap.add_argument("--out", default=os.path.join(ROOT, "docs", "device"))
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    summary = [f"# Device inventory {a.vid:04x}:{a.pid:04x}",
               f"captured {datetime.datetime.now().isoformat(timespec='seconds')} by tools/inventory.py", ""]

    # 1. system_profiler
    for dtype in ("SPUSBHostDataType", "SPUSBDataType"):
        cmd = ["system_profiler", "-json", "-detailLevel", "full", dtype]
        r = run(cmd)
        try:
            data = json.loads(r.stdout or b"{}")
        except json.JSONDecodeError:
            continue
        hits = find_in_profiler(data, a.vid, a.pid)
        if hits:
            out = [{"path_from_root": list(p), "entry": redact(n)} for p, n in hits]
            with open(os.path.join(a.out, "system_profiler.json"), "w") as f:
                json.dump({"command": " ".join(cmd), "matches": out}, f, indent=2, default=str)
            summary.append(f"- system_profiler ({dtype}): {len(hits)} matching entr{'y' if len(hits) == 1 else 'ies'}"
                           " → `system_profiler.json`")
            for p, n in hits:
                summary.append(f"  - path: {' › '.join(p)} › {n.get('_name')}")
            break
    else:
        summary.append("- system_profiler: device not listed")

    # 2. IORegistry subtree (IOService plane: shows which driver owns each interface)
    cmd = ["ioreg", "-a", "-l", "-r", "-c", "IOUSBHostDevice"]
    r = run(cmd)
    roots = plistlib.loads(r.stdout) if r.stdout.strip() else []
    devs = []
    # interfaces carry idVendor/idProduct too, so require the device class
    walk(roots, lambda n: devs.append(n)
         if matches(n, a.vid, a.pid) and n.get("IOObjectClass") == "IOUSBHostDevice" else None)
    if devs:
        text = []
        for d in devs:
            text += ioreg_text(redact(d)) + [""]
        with open(os.path.join(a.out, "ioreg-service-subtree.txt"), "w") as f:
            f.write(header(cmd) + "\n".join(text))
        summary.append(f"- IORegistry: {len(devs)} IOUSBHostDevice node(s) → `ioreg-service-subtree.txt`")
        owners = []
        walk(devs, lambda n: owners.append(f"{n.get('IORegistryEntryName')} <{n.get('IOObjectClass')}>")
             if n.get("IOObjectClass") not in (None, "IOUSBHostDevice") else None)
        summary.append("  - objects under the device (interfaces / drivers / HID services):")
        summary += [f"    - {o}" for o in owners]
    else:
        summary.append("- IORegistry: no IOUSBHostDevice with that VID/PID (plugged in?)")

    # 3. HID report descriptors (from the IORegistry)
    hid_nodes = []
    walk(roots, lambda n: hid_nodes.append(n) if "ReportDescriptor" in n and matches(n, a.vid, a.pid) else None)
    walk(devs, lambda n: hid_nodes.append(n) if "ReportDescriptor" in n and n not in hid_nodes else None)
    unique = {}
    for n in hid_nodes:  # the same descriptor shows up on AppleUserHIDDevice and IOHIDInterface
        unique.setdefault(bytes(n["ReportDescriptor"]), n)
    for i, (desc, n) in enumerate(unique.items()):
        title = (f"{n.get('IORegistryEntryName')} <{n.get('IOObjectClass')}> "
                 f"usage {n.get('PrimaryUsagePage', 0):#x}:{n.get('PrimaryUsage', 0):#x}")
        name = f"report-descriptor-{i}.txt"
        with open(os.path.join(a.out, name), "w") as f:
            f.write(hidparse.render(desc, title))
        summary.append(f"- HID report descriptor {i}: {len(desc)} bytes, {title} → `{name}`")
    if not hid_nodes:
        summary.append("- HID report descriptor: none in the IORegistry (a driver may own the raw USB interface)")

    # 4. usbdesc / hidraw
    for tool, args, name in (("usbdesc", ["--hid-report"], "usb-descriptors.txt"),
                             ("hidraw", ["list", "--vid", hex(a.vid), "--pid", hex(a.pid)], "hid-devices.txt")):
        path = os.path.join(ROOT, "build", tool)
        if not os.path.exists(path):
            summary.append(f"- {tool}: not built (run `make`)")
            continue
        cmd = [path] + args + (["--vid", hex(a.vid), "--pid", hex(a.pid)] if tool == "usbdesc" else [])
        r = run(cmd)
        txt = r.stdout.decode(errors="replace") + r.stderr.decode(errors="replace")
        with open(os.path.join(a.out, name), "w") as f:
            f.write(header(["build/" + tool] + cmd[1:]) + txt)
        summary.append(f"- {tool}: → `{name}`")
        if tool == "usbdesc":
            keep = [l.strip() for l in txt.splitlines()
                    if re.match(r"\s*(Device |speed:|bus power|device qualifier|other-speed|parent|child|CONFIG|INTERFACE|ENDPOINT|HID )", l)]
            summary += ["", "```"] + keep + ["```", ""]

    with open(os.path.join(a.out, "inventory.md"), "w") as f:
        f.write("\n".join(summary) + "\n")
    print("\n".join(summary))


if __name__ == "__main__":
    main()
