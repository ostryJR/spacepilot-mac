#!/usr/bin/env python3
"""Decode a USB HID report descriptor into readable items and a report layout.

Usage:
  hidparse.py --hex "05 01 09 08 ..."       decode a hex string
  hidparse.py --file desc.hex|desc.bin      decode a file (hex text or raw bytes)
  hidparse.py --ioreg [--vid 0x046d --pid 0xc629]
                                            pull every matching ReportDescriptor
                                            straight from the IORegistry

Written from the public USB HID 1.11 spec and HID Usage Tables; stdlib only.
"""
import argparse
import plistlib
import re
import subprocess
import sys

USAGE_PAGES = {
    0x01: "Generic Desktop", 0x02: "Simulation", 0x05: "Game", 0x06: "Generic Device",
    0x07: "Keyboard/Keypad", 0x08: "LED", 0x09: "Button", 0x0A: "Ordinal",
    0x0C: "Consumer", 0x0D: "Digitizer", 0x0F: "PID", 0x14: "Auxiliary Display",
    0x20: "Sensor", 0x80: "Monitor", 0x84: "Power", 0x85: "Battery",
}
GENERIC_DESKTOP = {
    0x01: "Pointer", 0x02: "Mouse", 0x04: "Joystick", 0x05: "Game Pad", 0x06: "Keyboard",
    0x07: "Keypad", 0x08: "Multi-axis Controller", 0x30: "X", 0x31: "Y", 0x32: "Z",
    0x33: "Rx", 0x34: "Ry", 0x35: "Rz", 0x36: "Slider", 0x37: "Dial", 0x38: "Wheel",
    0x39: "Hat Switch", 0x3A: "Counted Buffer", 0x3B: "Byte Count", 0x3C: "Motion Wakeup",
    0x3D: "Start", 0x3E: "Select", 0x40: "Vx", 0x41: "Vy", 0x42: "Vz", 0x80: "System Control",
}
LED = {0x01: "Num Lock", 0x02: "Caps Lock", 0x03: "Scroll Lock", 0x4B: "Generic Indicator"}
CONSUMER = {0x01: "Consumer Control", 0xE9: "Volume Up", 0xEA: "Volume Down", 0xE2: "Mute"}

MAIN = {0x8: "Input", 0x9: "Output", 0xB: "Feature", 0xA: "Collection", 0xC: "End Collection"}
GLOBAL = {0x0: "Usage Page", 0x1: "Logical Minimum", 0x2: "Logical Maximum",
          0x3: "Physical Minimum", 0x4: "Physical Maximum", 0x5: "Unit Exponent",
          0x6: "Unit", 0x7: "Report Size", 0x8: "Report ID", 0x9: "Report Count",
          0xA: "Push", 0xB: "Pop"}
LOCAL = {0x0: "Usage", 0x1: "Usage Minimum", 0x2: "Usage Maximum", 0x3: "Designator Index",
         0x4: "Designator Minimum", 0x5: "Designator Maximum", 0x7: "String Index",
         0x8: "String Minimum", 0x9: "String Maximum", 0xA: "Delimiter"}
COLLECTION_TYPES = {0: "Physical", 1: "Application", 2: "Logical", 3: "Report",
                    4: "Named Array", 5: "Usage Switch", 6: "Usage Modifier"}
SIGNED_GLOBALS = {0x1, 0x2, 0x3, 0x4, 0x5}


def page_name(page):
    if page in USAGE_PAGES:
        return USAGE_PAGES[page]
    if 0xFF00 <= page <= 0xFFFF:
        return f"Vendor-defined 0x{page:04X}"
    return f"Page 0x{page:04X}"


def usage_name(page, usage):
    if page == 0x01 and usage in GENERIC_DESKTOP:
        return GENERIC_DESKTOP[usage]
    if page == 0x09:
        return f"Button {usage}"
    if page == 0x08 and usage in LED:
        return LED[usage]
    if page == 0x0C and usage in CONSUMER:
        return CONSUMER[usage]
    return f"0x{usage:02X}"


def main_flags(tag, value):
    f = []
    f.append("Constant" if value & 0x01 else "Data")
    f.append("Variable" if value & 0x02 else "Array")
    f.append("Relative" if value & 0x04 else "Absolute")
    if value & 0x08: f.append("Wrap")
    if value & 0x10: f.append("NonLinear")
    if value & 0x20: f.append("NoPreferred")
    if value & 0x40: f.append("NullState")
    if tag != 0x8 and value & 0x80: f.append("Volatile")
    if value & 0x100: f.append("BufferedBytes")
    return ",".join(f)


def to_signed(value, size):
    bits = size * 8
    if size and value & (1 << (bits - 1)):
        return value - (1 << bits)
    return value


def parse_hex(text):
    text = re.sub(r"0x", "", text, flags=re.I)
    digits = re.sub(r"[^0-9a-fA-F]", "", text)
    if len(digits) % 2:
        raise ValueError("odd number of hex digits")
    return bytes.fromhex(digits)


def decode(desc):
    """Return (lines, reports). reports: {(kind, report_id): [field, ...]}"""
    lines = []
    reports = {}
    bit_pos = {}
    g = {"page": 0, "lmin": 0, "lmax": 0, "size": 0, "count": 0, "id": 0}
    g_stack = []
    local = {"usages": [], "umin": None, "umax": None}
    depth = 0
    i = 0
    while i < len(desc):
        prefix = desc[i]
        start = i
        if prefix == 0xFE:  # long item
            size = desc[i + 1] if i + 1 < len(desc) else 0
            lines.append(f"{start:04x}: {'  ' * depth}Long item ({size} bytes)")
            i += 3 + size
            continue
        size = (0, 1, 2, 4)[prefix & 0x3]
        typ = (prefix >> 2) & 0x3
        tag = prefix >> 4
        data = desc[i + 1:i + 1 + size]
        if len(data) < size:
            lines.append(f"{start:04x}: TRUNCATED item 0x{prefix:02x}")
            break
        value = int.from_bytes(data, "little") if size else 0
        raw = " ".join(f"{b:02x}" for b in desc[i:i + 1 + size])
        i += 1 + size

        if typ == 0:  # Main
            name = MAIN.get(tag, f"Main 0x{tag:X}")
            if tag == 0xC:
                depth = max(0, depth - 1)
                text = name
            elif tag == 0xA:
                ctype = COLLECTION_TYPES.get(value, f"Vendor 0x{value:02X}")
                u = local["usages"][0] if local["usages"] else None
                uname = f" [{usage_name(*u)}]" if u else ""
                text = f"Collection ({ctype}){uname}"
            else:
                text = f"{name} ({main_flags(tag, value)})"
                kind = name
                key = (kind, g["id"])
                pos = bit_pos.get(key, 0)
                usages = list(local["usages"])
                if local["umin"] is not None and local["umax"] is not None:
                    p = local["umin"][0]
                    usages += [(p, u) for u in range(local["umin"][1], local["umax"][1] + 1)]
                reports.setdefault(key, []).append({
                    "bit": pos, "size": g["size"], "count": g["count"],
                    "usages": usages, "flags": main_flags(tag, value),
                    "lmin": g["lmin"], "lmax": g["lmax"], "page": g["page"],
                })
                bit_pos[key] = pos + g["size"] * g["count"]
            lines.append(f"{start:04x}: {raw:<15} {'  ' * depth}{text}")
            if tag == 0xA:
                depth += 1
            local = {"usages": [], "umin": None, "umax": None}
        elif typ == 1:  # Global
            name = GLOBAL.get(tag, f"Global 0x{tag:X}")
            shown = to_signed(value, size) if tag in SIGNED_GLOBALS else value
            if tag == 0x0:
                g["page"] = value
                text = f"{name} ({page_name(value)})"
            else:
                text = f"{name} ({shown})"
                if tag == 0x1: g["lmin"] = shown
                elif tag == 0x2: g["lmax"] = shown
                elif tag == 0x7: g["size"] = value
                elif tag == 0x8: g["id"] = value
                elif tag == 0x9: g["count"] = value
                elif tag == 0xA: g_stack.append(dict(g))
                elif tag == 0xB and g_stack: g = g_stack.pop()
            lines.append(f"{start:04x}: {raw:<15} {'  ' * depth}{text}")
        elif typ == 2:  # Local
            name = LOCAL.get(tag, f"Local 0x{tag:X}")
            # 4-byte usages carry their own page in the high word
            page = (value >> 16) if size == 4 else g["page"]
            u = value & 0xFFFF if size == 4 else value
            if tag == 0x0:
                local["usages"].append((page, u))
                text = f"{name} ({usage_name(page, u)})"
            elif tag == 0x1:
                local["umin"] = (page, u)
                text = f"{name} ({usage_name(page, u)})"
            elif tag == 0x2:
                local["umax"] = (page, u)
                text = f"{name} ({usage_name(page, u)})"
            else:
                text = f"{name} ({value})"
            lines.append(f"{start:04x}: {raw:<15} {'  ' * depth}{text}")
        else:
            lines.append(f"{start:04x}: {raw:<15} {'  ' * depth}Reserved item")
    return lines, reports


def layout(reports):
    out = []
    for (kind, rid), fields in sorted(reports.items(), key=lambda kv: (kv[0][0], kv[0][1])):
        bits = sum(f["size"] * f["count"] for f in fields)
        id_note = f"Report ID {rid} (0x{rid:02x})" if rid else "no Report ID"
        out.append(f"{kind} report, {id_note}: {bits} bits = {bits / 8:g} bytes payload"
                   + (" (+1 byte report ID on the wire)" if rid else ""))
        for f in fields:
            if f["usages"]:
                names = [usage_name(p, u) for p, u in f["usages"]]
                if len(names) > 8:
                    names = names[:3] + ["…"] + names[-2:]
                uses = ", ".join(names)
            else:
                uses = "(padding)" if "Constant" in f["flags"] else "(no usage)"
            byte = f["bit"] // 8
            out.append(
                f"    bit {f['bit']:4d} (byte {byte:3d}{'+' + str(f['bit'] % 8) if f['bit'] % 8 else ''}):"
                f" {f['count']:3d} × {f['size']:2d} bit  [{f['lmin']}..{f['lmax']}]"
                f"  {page_name(f['page']) + ': ' if f['usages'] else ''}{uses}  <{f['flags']}>")
    return out


def from_ioreg(vid, pid):
    raw = subprocess.run(["ioreg", "-a", "-l", "-r", "-c", "IOHIDDevice"],
                         check=True, capture_output=True).stdout
    found = []

    def walk(node):
        if isinstance(node, dict):
            if "ReportDescriptor" in node:
                if (vid is None or node.get("VendorID") == vid) and \
                   (pid is None or node.get("ProductID") == pid):
                    found.append(node)
            for child in node.get("IORegistryEntryChildren", []):
                walk(child)
        elif isinstance(node, list):
            for n in node:
                walk(n)

    if raw.strip():
        walk(plistlib.loads(raw))
    return found


def render(desc, title=None):
    lines, reports = decode(desc)
    out = []
    if title:
        out += [title, "=" * len(title)]
    out.append(f"{len(desc)} bytes")
    out.append("")
    out.append("Raw:")
    for off in range(0, len(desc), 16):
        out.append(f"  {off:04x}: " + " ".join(f"{b:02x}" for b in desc[off:off + 16]))
    out += ["", "Items:"] + ["  " + l for l in lines]
    out += ["", "Report layout (bit offsets exclude the report-ID byte):"] + ["  " + l for l in layout(reports)]
    return "\n".join(out) + "\n"


def num(s):
    return int(s, 0)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    src = ap.add_mutually_exclusive_group(required=True)
    src.add_argument("--hex")
    src.add_argument("--file")
    src.add_argument("--ioreg", action="store_true")
    ap.add_argument("--vid", type=num, default=None)
    ap.add_argument("--pid", type=num, default=None)
    a = ap.parse_args()

    if a.hex:
        sys.stdout.write(render(parse_hex(a.hex)))
    elif a.file:
        data = open(a.file, "rb").read()
        try:
            desc = parse_hex(data.decode("ascii"))
        except (UnicodeDecodeError, ValueError):
            desc = data
        sys.stdout.write(render(desc, a.file))
    else:
        nodes = from_ioreg(a.vid, a.pid)
        if not nodes:
            sys.exit("no matching IOHIDDevice with a ReportDescriptor in the IORegistry")
        for n in nodes:
            title = (f"{n.get('Product', '?')} {n.get('VendorID', 0):04x}:{n.get('ProductID', 0):04x}"
                     f" usage {n.get('PrimaryUsagePage', 0):#x}:{n.get('PrimaryUsage', 0):#x}"
                     f" ({n.get('IOObjectClass', n.get('IOClass', '?'))})")
            sys.stdout.write(render(bytes(n["ReportDescriptor"]), title) + "\n")


if __name__ == "__main__":
    main()
