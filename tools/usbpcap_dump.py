#!/usr/bin/env python3
"""Summarise a Windows USBPcap capture (.pcapng) for one USB device, stdlib only.

Usage: python3 tools/usbpcap_dump.py CAPTURE.pcapng [--vid 0x046d --pid 0xc629] [--address N] [--all-bulk]

Finds the device address from its device descriptor (or uses --address), then prints in time order:
  - every CONTROL transfer (setup packet decoded + data), which is where an initialisation usually is
  - every INTERRUPT IN with data (button reports on 0x83, LCD keys on 0x81, ...)
  - BULK OUT transfers are summarised (LCD frames are ~154 KB each) unless --all-bulk
Black-box analysis of our own device's traffic (docs/clean-room.md).
"""
import argparse
import struct
import sys

XFER = {0: "ISO", 1: "INT", 2: "CTRL", 3: "BULK"}
STD_REQ = {0: "GET_STATUS", 1: "CLEAR_FEATURE", 3: "SET_FEATURE", 5: "SET_ADDRESS", 6: "GET_DESCRIPTOR",
           7: "SET_DESCRIPTOR", 8: "GET_CONFIGURATION", 9: "SET_CONFIGURATION", 10: "GET_INTERFACE",
           11: "SET_INTERFACE", 12: "SYNCH_FRAME"}
HID_REQ = {1: "GET_REPORT", 2: "GET_IDLE", 3: "GET_PROTOCOL", 9: "SET_REPORT", 10: "SET_IDLE", 11: "SET_PROTOCOL"}


def blocks(data):
    off = 0
    while off + 12 <= len(data):
        btype, blen = struct.unpack_from("<II", data, off)
        if blen < 12:
            break
        yield btype, data[off + 8: off + blen - 4]
        off += blen


def packets(path):
    data = open(path, "rb").read()
    if data[:4] != b"\x0a\x0d\x0d\x0a":
        sys.exit("not a pcapng file (save as .pcapng in Wireshark)")
    tsres = {}
    iface = 0
    for btype, body in blocks(data):
        if btype == 1:      # interface description
            tsres[iface] = 1e-6
            iface += 1
        elif btype == 6:    # enhanced packet
            if_id, ts_hi, ts_lo, cap_len, _ = struct.unpack_from("<IIIII", body, 0)
            t = ((ts_hi << 32) | ts_lo) * tsres.get(if_id, 1e-6)
            yield if_id, t, body[20:20 + cap_len]


def parse_usbpcap(p):
    if len(p) < 27:
        return None
    hlen, irp, status, func, info, bus, dev, ep, xfer, dlen = struct.unpack_from("<HQIHBHHBBI", p, 0)
    r = {"hlen": hlen, "status": status, "func": func, "to_host": bool(info & 1), "bus": bus, "dev": dev,
         "ep": ep, "xfer": xfer, "dlen": dlen, "stage": None, "data": p[hlen:hlen + dlen]}
    if xfer == 2 and hlen >= 28:
        r["stage"] = p[27]   # 0 setup, 1 data, 2 status, 3 complete
    return r


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("capture")
    ap.add_argument("--vid", type=lambda s: int(s, 0), default=0x046d)
    ap.add_argument("--pid", type=lambda s: int(s, 0), default=0xc629)
    ap.add_argument("--address", type=int, default=None)
    ap.add_argument("--all-bulk", action="store_true")
    a = ap.parse_args()

    pkts = [(i, t, parse_usbpcap(p)) for i, t, p in packets(a.capture)]
    pkts = [(i, t, r) for i, t, r in pkts if r]
    if not pkts:
        sys.exit("no USBPcap packets found")
    t0 = pkts[0][1]

    # find the device: a device descriptor (18 bytes, type 1) with our VID/PID
    addr = a.address
    if addr is None:
        for _, _, r in pkts:
            d = r["data"]
            if r["xfer"] == 2 and len(d) >= 18 and d[0] == 18 and d[1] == 1:
                vid, pid = struct.unpack_from("<HH", d, 8)
                if vid == a.vid and pid == a.pid:
                    addr = r["dev"]
                    print(f"device {vid:04x}:{pid:04x} = bus {r['bus']} address {addr}")
                    break
    if addr is None:
        devs = sorted({(r["bus"], r["dev"]) for _, _, r in pkts})
        sys.exit(f"device not found by descriptor; addresses in capture: {devs}. Re-run with --address N")

    bulk_bytes = 0
    bulk_count = 0
    for _, t, r in pkts:
        if r["dev"] != addr:
            continue
        ts = f"{t - t0:9.3f}"
        d = r["data"]
        hexd = d[:64].hex(" ") + (" …" if len(d) > 64 else "")
        if r["xfer"] == 2:
            if r["stage"] == 0 and len(d) >= 8:
                bm, req, val, idx, ln = struct.unpack_from("<BBHHH", d, 0)
                kind = (bm >> 5) & 3
                rcpt = ["dev", "if", "ep", "other"][bm & 3] if (bm & 3) < 4 else "?"
                name = (STD_REQ if kind == 0 else HID_REQ if kind == 1 else {}).get(req, f"req 0x{req:02x}")
                dirn = "IN " if bm & 0x80 else "OUT"
                kind_s = ["std", "class", "VENDOR", "rsvd"][kind]
                extra = d[8:].hex(" ")
                print(f"{ts} CTRL {dirn} {kind_s:6} {rcpt:3} {name:15} wValue=0x{val:04x} wIndex=0x{idx:04x} wLength={ln}"
                      + (f"  data: {extra}" if extra else ""))
            elif d and r["stage"] in (1, 3):
                print(f"{ts}      ↳ data ({len(d)} B): {hexd}")
        elif r["xfer"] == 3:
            if r["to_host"] or a.all_bulk:
                print(f"{ts} BULK {'IN ' if r['to_host'] else 'OUT'} ep 0x{r['ep']:02x} {len(d)} B: {d[:16].hex(' ')}")
            elif d:
                bulk_count += 1
                bulk_bytes += len(d)
        elif r["xfer"] == 1:
            if d:
                print(f"{ts} INT  {'IN ' if r['to_host'] else 'OUT'} ep 0x{r['ep']:02x} ({len(d)} B): {hexd}")
        else:
            print(f"{ts} {XFER.get(r['xfer'], r['xfer'])} ep 0x{r['ep']:02x} {len(d)} B")
    print(f"\nbulk OUT summary: {bulk_count} transfers, {bulk_bytes} bytes (LCD frames); use --all-bulk to list them")


if __name__ == "__main__":
    main()
