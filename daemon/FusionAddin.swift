import Foundation

/// Sends view commands to the SpacePilot add-in in Fusion (fusion/SpacePilot/SpacePilot.py), one datagram each, on
/// the Unix socket the add-in creates while Fusion runs.
enum FusionAddin {
    static let socketPath = NSHomeDirectory() + "/Library/Application Support/spp/fusion-addin.sock"

    static func send(_ command: String) -> String {
        let fd = socket(AF_UNIX, SOCK_DGRAM, 0)
        guard fd >= 0 else { return "Fusion add-in: no socket (\(String(cString: strerror(errno))))" }
        defer { close(fd) }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let path = Array(socketPath.utf8)
        guard path.count < MemoryLayout.size(ofValue: addr.sun_path) else { return "Fusion add-in: socket path too long" }
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for (i, b) in path.enumerated() { buf[i] = b }
            buf[path.count] = 0
        }
        let bytes = Array(command.utf8)
        let sent = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(fd, bytes, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if sent < 0 {
            return "Fusion add-in not reachable (\(String(cString: strerror(errno)))): is Fusion running with the SpacePilot "
                + "add-in? (SpacePilot Settings → Setup installs it)"
        }
        return "Fusion: \(command)"
    }
}
