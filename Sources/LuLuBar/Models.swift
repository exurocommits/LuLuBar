import Foundation
import AppKit

enum ByteFormatter {
    static func speed(_ bytesPerSec: Double) -> String {
        if bytesPerSec < 1024 {
            return String(format: "%.0f B/s", max(0, bytesPerSec))
        } else if bytesPerSec < 1024 * 1024 {
            let kb = bytesPerSec / 1024.0
            return kb < 100 ? String(format: "%.1f KB/s", kb) : String(format: "%.0f KB/s", kb)
        } else if bytesPerSec < 1024 * 1024 * 1024 {
            let mb = bytesPerSec / (1024.0 * 1024.0)
            return mb < 100 ? String(format: "%.1f MB/s", mb) : String(format: "%.0f MB/s", mb)
        } else {
            return String(format: "%.2f GB/s", bytesPerSec / (1024.0 * 1024.0 * 1024.0))
        }
    }

    static func total(_ bytes: UInt64) -> String {
        let d = Double(bytes)
        if d < 1024 {
            return "\(bytes) B"
        } else if d < 1024 * 1024 {
            return String(format: "%.1f KB", d / 1024.0)
        } else if d < 1024 * 1024 * 1024 {
            return String(format: "%.1f MB", d / (1024.0 * 1024.0))
        } else {
            return String(format: "%.2f GB", d / (1024.0 * 1024.0 * 1024.0))
        }
    }
}

struct TrafficBucket: Identifiable, Sendable {
    let id: Int
    var upBytes: UInt64
    var downBytes: UInt64
}

struct ProcessActivity: Identifiable {
    let id: String // bundlePath or executable path or raw name
    var displayName: String
    var executablePath: String
    var icon: NSImage?
    var pids: Set<Int32>
    var bytesIn5m: UInt64
    var bytesOut5m: UInt64
    var currentInRate: Double
    var currentOutRate: Double
    var lastActive: Date

    var totalBytes5m: UInt64 { bytesIn5m + bytesOut5m }
}

struct SocketEndpoint: Identifiable, Hashable, Sendable {
    let id: String
    let pid: Int32
    let proto: String
    let remote: String
    let routeTag: RouteTag

    enum RouteTag: String, Sendable {
        case tailscale = "Tailscale"
        case lan = "LAN"
        case wan = "WAN"
        case local = "Local"
    }
}

enum FirewallState: Equatable {
    case luluActive(version: String)
    case luluWaitingApproval(version: String)
    case luluInstalledNotActive
    case luluNotInstalled
}

struct FirewallSnapshot: Equatable {
    var state: FirewallState = .luluNotInstalled
    var luluAppInstalled: Bool = false
    var luluAppRunning: Bool = false
    var littleSnitchExtensionLoaded: Bool = false
    var tailscaleActive: Bool = false
    var ruleCount: Int? = nil
    var passiveMode: Bool? = nil
    var lastChecked: Date = .distantPast
}
