// usbdesc: dump a USB device's descriptors (device, configuration, interfaces,
// endpoints, HID class descriptors) plus its position in the USB tree.
//
//   usbdesc                      SpacePilot Pro (046d:c629)
//   usbdesc --vid 0x046d --pid 0xc629
//   usbdesc --all                every USB device, summary only
//   usbdesc --hid-report         also fetch each HID interface's report descriptor
//                                with a standard GET_DESCRIPTOR control request
//
// Read-only: it never opens the device for exclusive use and only issues
// standard GET_DESCRIPTOR requests. The serial-number string is never read.
// Uses Apple's public IOKit / IOUSBLib API.

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/usb/IOUSBLib.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static long want_vid = 0x046d, want_pid = 0xc629;
static int list_all = 0, want_hid_report = 0;

static int int_prop(io_registry_entry_t e, const char *key, long *out) {
    CFStringRef k = CFStringCreateWithCString(NULL, key, kCFStringEncodingUTF8);
    CFTypeRef v = IORegistryEntryCreateCFProperty(e, k, NULL, 0);
    CFRelease(k);
    if (!v) return 0;
    int ok = CFGetTypeID(v) == CFNumberGetTypeID() && CFNumberGetValue(v, kCFNumberLongType, out);
    CFRelease(v);
    return ok;
}

static void str_prop(io_registry_entry_t e, const char *key, char *buf, size_t n) {
    buf[0] = 0;
    CFStringRef k = CFStringCreateWithCString(NULL, key, kCFStringEncodingUTF8);
    CFTypeRef v = IORegistryEntryCreateCFProperty(e, k, NULL, 0);
    CFRelease(k);
    if (!v) return;
    if (CFGetTypeID(v) == CFStringGetTypeID()) CFStringGetCString(v, buf, (CFIndex)n, kCFStringEncodingUTF8);
    CFRelease(v);
}

static const char *speed_name(UInt8 s) {
    switch (s) {
    case kUSBDeviceSpeedLow: return "low-speed (1.5 Mb/s)";
    case kUSBDeviceSpeedFull: return "full-speed (12 Mb/s)";
    case kUSBDeviceSpeedHigh: return "high-speed (480 Mb/s)";
    case kUSBDeviceSpeedSuper: return "SuperSpeed (5 Gb/s)";
    case kUSBDeviceSpeedSuperPlus: return "SuperSpeed+ (10 Gb/s)";
    default: return "unknown";
    }
}

static const char *class_name(UInt8 c) {
    switch (c) {
    case 0x00: return "per-interface";
    case 0x01: return "Audio";
    case 0x02: return "CDC";
    case 0x03: return "HID";
    case 0x08: return "Mass Storage";
    case 0x09: return "Hub";
    case 0x0A: return "CDC-Data";
    case 0xEF: return "Miscellaneous";
    case 0xFE: return "Application-specific";
    case 0xFF: return "Vendor-specific";
    default: return "other";
    }
}

static void hexline(const UInt8 *p, int n) {
    for (int i = 0; i < n; i++) printf("%02x%s", p[i], i + 1 < n ? " " : "");
}

// Standard GET_DESCRIPTOR on the default control pipe.
static IOReturn get_descriptor(IOUSBDeviceInterface **dev, UInt8 recipient, UInt8 type, UInt8 index,
                               UInt16 wIndex, void *buf, UInt16 len, UInt32 *got) {
    IOUSBDevRequest req;
    req.bmRequestType = USBmakebmRequestType(kUSBIn, kUSBStandard, recipient);
    req.bRequest = kUSBRqGetDescriptor;
    req.wValue = (UInt16)((type << 8) | index);
    req.wIndex = wIndex;
    req.wLength = len;
    req.pData = buf;
    req.wLenDone = 0;
    IOReturn r = (*dev)->DeviceRequest(dev, &req);
    if (got) *got = req.wLenDone;
    return r;
}

static void string_desc(IOUSBDeviceInterface **dev, UInt8 idx, char *out, size_t n) {
    out[0] = 0;
    if (!idx) return;
    UInt8 buf[256];
    UInt32 got = 0;
    if (get_descriptor(dev, kUSBDevice, kUSBStringDesc, idx, 0x0409, buf, sizeof buf, &got) != kIOReturnSuccess || got < 2) {
        snprintf(out, n, "<string %u unreadable>", idx);
        return;
    }
    size_t j = 0;
    for (UInt32 i = 2; i + 1 < got && i + 1 < buf[0] && j + 1 < n; i += 2) {
        UInt16 c = (UInt16)(buf[i] | (buf[i + 1] << 8));
        out[j++] = c < 0x80 ? (char)c : '?';
    }
    out[j] = 0;
}

static void print_tree_position(io_service_t s) {
    io_registry_entry_t cur = s, parent;
    IOObjectRetain(cur);
    int depth = 0;
    printf("USB tree (towards the root port):\n");
    while (IORegistryEntryGetParentEntry(cur, kIOUSBPlane, &parent) == KERN_SUCCESS) {
        IOObjectRelease(cur);
        cur = parent;
        io_name_t cls, name;
        IOObjectGetClass(cur, cls);
        IORegistryEntryGetName(cur, name);
        long v = -1, p = -1, dc = -1;
        int is_dev = int_prop(cur, "idVendor", &v);
        int_prop(cur, "idProduct", &p);
        int_prop(cur, "bDeviceClass", &dc);
        printf("  parent %d: %s <%s>", ++depth, name, cls);
        if (is_dev) printf("  %04lx:%04lx class 0x%02lx%s", v, p, dc, dc == 9 ? "  ← HUB" : "");
        printf("\n");
    }
    IOObjectRelease(cur);
    io_iterator_t it;
    if (IORegistryEntryGetChildIterator(s, kIOUSBPlane, &it) == KERN_SUCCESS) {
        io_registry_entry_t c;
        while ((c = IOIteratorNext(it))) {
            io_name_t name;
            IORegistryEntryGetName(c, name);
            long v = -1, p = -1;
            if (int_prop(c, "idVendor", &v) && int_prop(c, "idProduct", &p))
                printf("  child device: %s %04lx:%04lx  ← device has an internal hub\n", name, v, p);
            IOObjectRelease(c);
        }
        IOObjectRelease(it);
    }
}

static void dump_config(IOUSBDeviceInterface **dev, UInt8 ci) {
    IOUSBConfigurationDescriptorPtr cfg;
    IOReturn r = (*dev)->GetConfigurationDescriptorPtr(dev, ci, &cfg);
    if (r != kIOReturnSuccess) {
        printf("configuration %u: unreadable (0x%08x)\n", ci, r);
        return;
    }
    const UInt8 *p = (const UInt8 *)cfg;
    int total = USBToHostWord(cfg->wTotalLength);
    int cur_if = -1;
    char s[256];
    printf("\nConfiguration descriptor %u (%d bytes total):\n", ci, total);
    for (int off = 0; off + 2 <= total;) {
        int len = p[off], type = p[off + 1];
        if (len < 2 || off + len > total) {
            printf("  malformed descriptor at offset %d\n", off);
            break;
        }
        const UInt8 *d = p + off;
        switch (type) {
        case kUSBConfDesc:
            string_desc(dev, d[6], s, sizeof s);
            printf("  CONFIG value=%u interfaces=%u attributes=0x%02x (%s%s) maxPower=%u mA%s%s%s\n", d[5], d[4], d[7],
                   (d[7] & 0x40) ? "self-powered" : "bus-powered", (d[7] & 0x20) ? ", remote-wakeup" : "", d[8] * 2,
                   s[0] ? " \"" : "", s, s[0] ? "\"" : "");
            break;
        case kUSBInterfaceDesc:
            cur_if = d[2];
            string_desc(dev, d[8], s, sizeof s);
            printf("  INTERFACE %u alt %u: %u endpoint(s), class 0x%02x (%s) subclass 0x%02x protocol 0x%02x%s%s%s\n", d[2],
                   d[3], d[4], d[5], class_name(d[5]), d[6], d[7], s[0] ? " \"" : "", s, s[0] ? "\"" : "");
            break;
        case kUSBEndpointDesc: {
            static const char *types[] = {"control", "isochronous", "bulk", "interrupt"};
            UInt16 mps = (UInt16)(d[4] | (d[5] << 8));
            printf("    ENDPOINT 0x%02x %s %-9s maxPacket=%u interval=%u\n", d[2], (d[2] & 0x80) ? "IN " : "OUT",
                   types[d[3] & 3], mps & 0x7FF, d[6]);
            break;
        }
        case 0x21: { // HID class descriptor
            printf("    HID bcdHID=%x.%02x country=%u descriptors=%u:", d[3], d[2], d[4], d[5]);
            for (int k = 0; k < d[5] && 6 + 3 * k + 2 < len; k++) {
                UInt8 dt = d[6 + 3 * k];
                UInt16 dl = (UInt16)(d[7 + 3 * k] | (d[8 + 3 * k] << 8));
                printf(" type 0x%02x (%s) %u bytes;", dt, dt == 0x22 ? "report" : "other", dl);
                if (want_hid_report && dt == 0x22 && cur_if >= 0) {
                    UInt8 *rd = calloc(1, dl);
                    UInt32 got = 0;
                    IOReturn rr = get_descriptor(dev, kUSBInterface, 0x22, 0, (UInt16)cur_if, rd, dl, &got);
                    if (rr == kIOReturnSuccess) {
                        printf("\n      report descriptor (interface %d, %u bytes):", cur_if, got);
                        for (UInt32 b = 0; b < got; b++) printf("%s%02x", (b % 16) ? " " : "\n        ", rd[b]);
                    } else {
                        printf("\n      report descriptor: GET_DESCRIPTOR failed (0x%08x)", rr);
                    }
                    free(rd);
                }
            }
            printf("\n");
            break;
        }
        case 0x0B:
            printf("  INTERFACE ASSOCIATION first=%u count=%u class 0x%02x\n", d[2], d[3], d[4]);
            break;
        default:
            printf("  descriptor type 0x%02x, %d bytes\n", type, len);
        }
        printf("      raw: ");
        hexline(d, len);
        printf("\n");
        off += len;
    }
}

static void dump_device(io_service_t s) {
    IOCFPlugInInterface **plug = NULL;
    SInt32 score;
    IOReturn r = IOCreatePlugInInterfaceForService(s, kIOUSBDeviceUserClientTypeID, kIOCFPlugInInterfaceID, &plug, &score);
    if (r != kIOReturnSuccess || !plug) {
        printf("cannot create USB plug-in for this device (0x%08x)\n", r);
        return;
    }
    IOUSBDeviceInterface **dev = NULL;
    (*plug)->QueryInterface(plug, CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID), (LPVOID *)&dev);
    IODestroyPlugInInterface(plug);
    if (!dev) {
        printf("cannot get IOUSBDeviceInterface\n");
        return;
    }
    UInt16 v, p, rel;
    UInt8 cls, sub, proto, speed, ncfg;
    UInt32 loc, power;
    (*dev)->GetDeviceVendor(dev, &v);
    (*dev)->GetDeviceProduct(dev, &p);
    (*dev)->GetDeviceReleaseNumber(dev, &rel);
    (*dev)->GetDeviceClass(dev, &cls);
    (*dev)->GetDeviceSubClass(dev, &sub);
    (*dev)->GetDeviceProtocol(dev, &proto);
    (*dev)->GetDeviceSpeed(dev, &speed);
    (*dev)->GetNumberOfConfigurations(dev, &ncfg);
    (*dev)->GetLocationID(dev, &loc);
    (*dev)->GetDeviceBusPowerAvailable(dev, &power);

    UInt8 dd[18] = {0};
    UInt32 got = 0;
    IOReturn dr = get_descriptor(dev, kUSBDevice, kUSBDeviceDesc, 0, 0, dd, sizeof dd, &got);
    char mfr[256] = "", prod[256] = "";
    if (dr == kIOReturnSuccess && got >= 18) {
        string_desc(dev, dd[14], mfr, sizeof mfr);
        string_desc(dev, dd[15], prod, sizeof prod);
    }
    printf("Device %04x:%04x  \"%s\" / \"%s\"\n", v, p, mfr, prod);
    printf("  bcdDevice=%x.%02x  class 0x%02x (%s) sub 0x%02x proto 0x%02x\n", rel >> 8, rel & 0xFF, cls, class_name(cls), sub, proto);
    printf("  speed: %s\n  locationID: 0x%08x\n  configurations: %u\n  bus power available: %u mA\n", speed_name(speed),
           (unsigned)loc, ncfg, (unsigned)power * 2);
    if (dr == kIOReturnSuccess && got >= 18) {
        printf("  device descriptor: bcdUSB=%x.%02x maxPacket0=%u iManufacturer=%u iProduct=%u iSerial=%u (serial not read)\n",
               dd[3], dd[2], dd[7], dd[14], dd[15], dd[16]);
        printf("      raw: ");
        hexline(dd, 18);
        printf("\n");
    } else {
        printf("  device descriptor via control request failed (0x%08x); strings unavailable\n", dr);
    }
    // High-speed devices must describe how they behave at the other speed (USB 2.0 §9.6.2, §9.6.4).
    if (dr == kIOReturnSuccess && got >= 18 && ((dd[3] << 8) | dd[2]) >= 0x0200) {
        UInt8 q[10] = {0};
        UInt32 qn = 0;
        IOReturn qr = get_descriptor(dev, kUSBDevice, 0x06, 0, 0, q, sizeof q, &qn);
        if (qr == kIOReturnSuccess && qn >= 10) {
            printf("  device qualifier (other speed): bcdUSB=%x.%02x class 0x%02x maxPacket0=%u configurations=%u\n      raw: ",
                   q[3], q[2], q[4], q[7], q[8]);
            hexline(q, (int)qn);
            printf("\n");
            UInt8 os[1024] = {0};
            UInt32 on = 0;
            IOReturn orr = get_descriptor(dev, kUSBDevice, 0x07, 0, 0, os, sizeof os, &on);
            if (orr == kIOReturnSuccess && on >= 9) {
                printf("  other-speed configuration (%u bytes), endpoints as they would be at full speed:\n", on);
                for (UInt32 off = 0; off + 2 <= on && os[off] >= 2;) {
                    const UInt8 *d = os + off;
                    if (d[1] == kUSBInterfaceDesc && off + 9 <= on)
                        printf("    INTERFACE %u class 0x%02x, %u endpoint(s)\n", d[2], d[5], d[4]);
                    else if (d[1] == kUSBEndpointDesc && off + 7 <= on)
                        printf("      ENDPOINT 0x%02x %s type %u maxPacket=%u interval=%u\n", d[2], (d[2] & 0x80) ? "IN " : "OUT",
                               d[3] & 3, (d[4] | (d[5] << 8)) & 0x7FF, d[6]);
                    off += d[0];
                }
            } else {
                printf("  other-speed configuration: not provided (0x%08x)\n", orr);
            }
        } else {
            printf("  device qualifier: not provided (0x%08x) → device is not high-speed capable or stalls the request\n", qr);
        }
    }
    print_tree_position(s);
    for (UInt8 c = 0; c < ncfg; c++) dump_config(dev, c);
    (*dev)->Release(dev);
}

int main(int argc, char **argv) {
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--vid") && i + 1 < argc) want_vid = strtol(argv[++i], NULL, 0);
        else if (!strcmp(argv[i], "--pid") && i + 1 < argc) want_pid = strtol(argv[++i], NULL, 0);
        else if (!strcmp(argv[i], "--all")) list_all = 1;
        else if (!strcmp(argv[i], "--hid-report")) want_hid_report = 1;
        else {
            fprintf(stderr, "usage: usbdesc [--vid V --pid P] [--all] [--hid-report]\n");
            return 2;
        }
    }
    io_iterator_t it;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &it) != KERN_SUCCESS) {
        fprintf(stderr, "IOServiceGetMatchingServices failed\n");
        return 1;
    }
    io_service_t s;
    int found = 0, seen = 0;
    while ((s = IOIteratorNext(it))) {
        long v = -1, p = -1, loc = 0;
        int_prop(s, "idVendor", &v);
        int_prop(s, "idProduct", &p);
        int_prop(s, "locationID", &loc);
        char name[256];
        str_prop(s, "USB Product Name", name, sizeof name);
        seen++;
        if (list_all) {
            printf("%04lx:%04lx  loc 0x%08lx  %s\n", v, p, loc, name);
        } else if (v == want_vid && p == want_pid) {
            if (found++) printf("\n────────────────────────────────────────\n");
            dump_device(s);
        }
        IOObjectRelease(s);
    }
    IOObjectRelease(it);
    if (list_all && !seen) printf("no USB devices attached\n");
    if (!list_all && !found) {
        fprintf(stderr, "no USB device %04lx:%04lx found (plugged in? try --all)\n", want_vid, want_pid);
        return 1;
    }
    return 0;
}
