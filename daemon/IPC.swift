// spp-daemon: Unix-socket server that sends frames to our 3DconnexionClient.framework running inside
// apps, and frontmost-app tracking (only the active app gets motion).
//
// Wire format (our own; little-endian, 32 bytes per message, daemon → framework only):
//   0  u32 magic 'SPP1' (bytes "SPP1")    4  u16 type (1 = motion, 2 = buttons)   6  u16 size (32)
//   8  i16 axes[6] (tx ty tz rx ry rz, device frame)   20  u32 buttons   24  u64 time (ms since boot)

import AppKit
import Foundation

enum Wire {
    static let size = 32
    static let magic: UInt32 = 0x3150_5053  // "SPP1" read as little-endian u32
    static let motion: UInt16 = 1, buttons: UInt16 = 2

    static var defaultSocketPath: String { NSHomeDirectory() + "/Library/Application Support/spp/daemon.sock" }

    static func encode(type: UInt16, frame: Frame) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: size)
        func put(_ v: UInt64, _ at: Int, _ n: Int) { for i in 0..<n { b[at + i] = UInt8(truncatingIfNeeded: v >> (8 * UInt64(i))) } }
        put(UInt64(magic), 0, 4)
        put(UInt64(type), 4, 2)
        put(UInt64(size), 6, 2)
        for i in 0..<6 { put(UInt64(UInt16(bitPattern: Int16(clamping: frame.axes[i]))), 8 + 2 * i, 2) }
        put(UInt64(frame.buttons), 20, 4)
        put(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1_000_000, 24, 8)
        return b
    }
}

final class IPCServer {
    struct Client {
        let fd: Int32
        let pid: pid_t
        let name: String
        let source: DispatchSourceRead
    }

    let path: String
    var sendToAll = false            // testing: ignore the frontmost-app rule
    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private(set) var clients: [Int32: Client] = [:]
    private(set) var frontPID: pid_t = 0
    private var frontName = "?"
    private(set) var frontBundleID: String?
    /// Called on every app activation: (app name, bundle ID).
    var onFocus: ((String, String?) -> Void)?
    private var lastTargets = Set<Int32>()
    private var lastFrameWasZero = true

    init(path: String) { self.path = path }

    func start() throws -> String {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        unlink(path)
        listenFD = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listenFD >= 0 else { throw err("socket") }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { throw err("socket path too long") }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (i, c) in bytes.enumerated() { raw[i] = c }
            raw[bytes.count] = 0
        }
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listenFD, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard ok == 0 else { throw err("bind \(path)") }
        chmod(path, 0o600)
        guard listen(listenFD, 16) == 0 else { throw err("listen") }
        _ = fcntl(listenFD, F_SETFL, O_NONBLOCK)
        let src = DispatchSource.makeReadSource(fileDescriptor: listenFD, queue: .main)
        src.setEventHandler { [weak self] in self?.acceptClients() }
        src.resume()
        acceptSource = src
        trackFrontmostApp()
        return "IPC listening on \(path)\(sendToAll ? " (sending to all clients)" : "")"
    }

    private func err(_ what: String) -> NSError {
        NSError(domain: "spp", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "\(what): \(String(cString: strerror(errno)))"])
    }

    private func trackFrontmostApp() {
        if let app = NSWorkspace.shared.frontmostApplication { setFront(app) }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] n in
            if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication { self?.setFront(app) }
        }
    }

    private func setFront(_ app: NSRunningApplication) {
        frontPID = app.processIdentifier
        frontName = app.localizedName ?? "?"
        frontBundleID = app.bundleIdentifier
        onFocus?(frontName, frontBundleID)
        if clients.values.contains(where: { $0.pid == frontPID }) { log("focus → client \(frontName) [\(frontPID)]") }
    }

    private func acceptClients() {
        while true {
            let fd = accept(listenFD, nil, nil)
            if fd < 0 { return }
            _ = fcntl(fd, F_SETFL, O_NONBLOCK)
            var one: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            var pid: pid_t = 0
            var len = socklen_t(MemoryLayout<pid_t>.size)
            getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &len)
            let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "pid \(pid)"
            let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
            src.setEventHandler { [weak self] in
                var buf = [UInt8](repeating: 0, count: 256)
                if read(fd, &buf, buf.count) <= 0 { self?.drop(fd, "disconnected") }  // clients send nothing yet
            }
            src.resume()
            clients[fd] = Client(fd: fd, pid: pid, name: name, source: src)
            log("client connected: \(name) [\(pid)]\(pid == frontPID ? " (frontmost)" : "")")
        }
    }

    private func drop(_ fd: Int32, _ why: String) {
        guard let c = clients.removeValue(forKey: fd) else { return }
        c.source.cancel()
        close(fd)
        lastTargets.remove(fd)
        log("client \(why): \(c.name) [\(c.pid)]")
    }

    /// Motion goes only to the frontmost app's clients. A client that loses focus mid-motion gets a
    /// zero frame so the app stops moving.
    func send(motion f: Frame) {
        let targets = Set(clients.values.filter { sendToAll || $0.pid == frontPID }.map(\.fd))
        // At rest the device keeps sending small noise that the deadzone turns into zeros. Apps (Fusion shows its
        // orbit cursor while "navigating") must get exactly one zero frame after motion, then nothing.
        if f.isZero && lastFrameWasZero && targets == lastTargets { return }
        if !lastFrameWasZero {
            for fd in lastTargets.subtracting(targets) { write(fd, Wire.encode(type: Wire.motion, frame: Frame())) }
        }
        let msg = Wire.encode(type: Wire.motion, frame: f)
        for fd in targets { write(fd, msg) }
        lastTargets = targets
        lastFrameWasZero = f.isZero
    }

    func send(buttons f: Frame) {
        let msg = Wire.encode(type: Wire.buttons, frame: f)
        for c in clients.values where sendToAll || c.pid == frontPID { write(c.fd, msg) }
    }

    private func write(_ fd: Int32, _ msg: [UInt8]) {
        let n = msg.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, msg.count) }
        if n == msg.count { return }
        if n < 0 && errno == EAGAIN { return }   // the app isn't reading right now: drop this frame
        drop(fd, "write failed (\(n < 0 ? String(cString: strerror(errno)) : "short write"))")
    }
}
