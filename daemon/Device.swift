// spp-daemon: owns the SpacePilot Pro through IOHIDManager (seized, hot-plug aware).

import Foundation
import IOKit.hid

final class SpaceDevice {
    static let vendorID = 0x046d
    static let productID = 0xc629

    /// Called on the main run loop for every input report (report ID, raw bytes incl. ID byte).
    var onReport: ((UInt32, [UInt8]) -> Void)?
    var onAttach: ((String) -> Void)?
    var onDetach: (() -> Void)?

    // Must stay alive for the whole process: releasing the manager closes the device
    // (that was the Phase 0 "buttons gets 0 reports" bug).
    private let manager: IOHIDManager
    private let seize: Bool
    private var retryTimer: Timer?
    private(set) var connected = 0
    private var hidDevice: IOHIDDevice?   // for output reports (puck LED ring)

    init(seize: Bool) {
        self.seize = seize
        manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let match: [String: Any] = [kIOHIDVendorIDKey: Self.vendorID, kIOHIDProductIDKey: Self.productID]
        IOHIDManagerSetDeviceMatching(manager, match as CFDictionary)
    }

    /// Opens the manager; it then opens all current and future matching devices with the same options.
    func start() -> String {
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { ctx, _, _, dev in
            let me = Unmanaged<SpaceDevice>.fromOpaque(ctx!).takeUnretainedValue()
            me.connected += 1
            me.hidDevice = dev
            let v = (IOHIDDeviceGetProperty(dev, kIOHIDVersionNumberKey as CFString) as? NSNumber)?.intValue ?? 0
            me.onAttach?(String(format: "046d:c629 bcdDevice %x.%02x", v >> 8, v & 0xff))
        }, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { ctx, _, _, _ in
            let me = Unmanaged<SpaceDevice>.fromOpaque(ctx!).takeUnretainedValue()
            me.connected = max(0, me.connected - 1)
            if me.connected == 0 { me.hidDevice = nil }
            me.onDetach?()
        }, ctx)
        IOHIDManagerRegisterInputReportWithTimeStampCallback(manager, { ctx, _, _, _, id, report, len, _ in
            let me = Unmanaged<SpaceDevice>.fromOpaque(ctx!).takeUnretainedValue()
            me.onReport?(id, Array(UnsafeBufferPointer(start: report, count: len)))
        }, ctx)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        return open()
    }

    private func open() -> String {
        let opts = IOOptionBits(seize ? kIOHIDOptionsTypeSeizeDevice : kIOHIDOptionsTypeNone)
        let r = IOHIDManagerOpen(manager, opts)
        if r == kIOReturnSuccess { return "HID manager open (\(seize ? "seize" : "shared"))" }
        // e.g. another process has the device seized: keep retrying instead of exiting
        retryTimer?.invalidate()
        retryTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            guard let self else { return }
            log("retrying open: \(self.open())")
        }
        return "open failed \(String(format: "0x%08x", UInt32(bitPattern: r)))\(explain(r)); retrying in 5 s"
    }

    /// Blue LED ring under the puck: HID output report 4 (LED page "Generic Indicator", 1 bit).
    /// 3DxWare on Windows sends `04 01` every 5 s; `04 00` clears the bit.
    @discardableResult
    func setPuckLight(_ on: Bool) -> IOReturn {
        guard let d = hidDevice else { return kIOReturnNotOpen }
        var r: [UInt8] = [0x04, on ? 1 : 0]
        return IOHIDDeviceSetReport(d, kIOHIDReportTypeOutput, 0x04, &r, 2)
    }

    private func explain(_ r: IOReturn) -> String {
        switch UInt32(bitPattern: r) {
        case 0xe000_02c5: return " (exclusive access: another program, e.g. 3DconnexionHelper or hidraw, has it seized)"
        case 0xe000_02e2: return " (not permitted: allow spp-daemon under System Settings → Privacy & Security → Input Monitoring)"
        default: return ""
        }
    }
}
