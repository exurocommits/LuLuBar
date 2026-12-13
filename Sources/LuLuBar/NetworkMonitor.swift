import Foundation
import AppKit
import Darwin

private struct NettopSample {
    let pid: Int32
    let rawName: String
    let bytesIn: UInt64
    let bytesOut: UInt64
}

private struct ProcessIdentity {
    let key: String
    let displayName: String
    let executablePath: String
    let icon: NSImage?
}

@MainActor
final class NetworkMonitor: ObservableObject {
    @Published private(set) var currentUpRate: Double = 0
    @Published private(set) var currentDownRate: Double = 0
    @Published private(set) var currentTailscaleRate: Double = 0
    @Published private(set) var buckets: [TrafficBucket] = (0..<60).map { TrafficBucket(id: $0, upBytes: 0, downBytes: 0) }
    @Published private(set) var totalUp5m: UInt64 = 0
    @Published private(set) var totalDown5m: UInt64 = 0
    @Published private(set) var recentProcesses: [ProcessActivity] = []
    @Published private(set) var endpointsByPid: [Int32: [SocketEndpoint]] = [:]
    @Published var isPaused: Bool = false

    private var timer: Timer?
    private var lsofTimer: Timer?
    private var lastPhysicalBytes: (inBytes: UInt64, outBytes: UInt64, time: TimeInterval)?
    private var lastTunnelBytes: (inBytes: UInt64, outBytes: UInt64, time: TimeInterval)?
    private var bucketElapsedSeconds: Int = 0
    private var currentBucketUp: UInt64 = 0
    private var currentBucketDown: UInt64 = 0

    // Per-process rolling history: key -> ring of (timestamp, bytesIn, bytesOut)
    private struct ProcDelta {
        let time: Date
        let bytesIn: UInt64
        let bytesOut: UInt64
        let pid: Int32
    }
    private var procHistory: [String: [ProcDelta]] = [:]
    private var procMeta: [String: ProcessIdentity] = [:]
    private var pidCache: [Int32: ProcessIdentity] = [:]

    private let nettopController = NettopStreamController()
    private var popoverVisible: Bool = false
    private var isRefreshingConnections: Bool = false

    func start() {
        sampleInterfaces()
        let t = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tickSecond()
            }
        }
        timer = t
        RunLoop.main.add(t, forMode: .common)

        nettopController.start { [weak self] samples in
            Task { @MainActor in
                self?.ingestNettop(samples: samples)
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        lsofTimer?.invalidate()
        lsofTimer = nil
        nettopController.stop()
    }

    func setPopoverVisible(_ visible: Bool) {
        popoverVisible = visible
        if visible {
            refreshConnections()
            lsofTimer?.invalidate()
            let lt = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.refreshConnections()
                }
            }
            lsofTimer = lt
            RunLoop.main.add(lt, forMode: .common)
        } else {
            lsofTimer?.invalidate()
            lsofTimer = nil
        }
    }

    func togglePause() {
        isPaused.toggle()
        if !isPaused {
            lastPhysicalBytes = nil
            lastTunnelBytes = nil
        }
    }

    func endpoints(for activity: ProcessActivity) -> [SocketEndpoint] {
        var seen = Set<String>()
        var result: [SocketEndpoint] = []
        for pid in activity.pids {
            for ep in endpointsByPid[pid] ?? [] {
                let dedup = "\(ep.proto):\(ep.remote)"
                if seen.insert(dedup).inserted {
                    result.append(ep)
                }
            }
        }
        return result.sorted { $0.remote < $1.remote }
    }

    private func tickSecond() {
        if isPaused { return }
        sampleInterfaces()
    }

    private func sampleInterfaces() {
        var addrsPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addrsPtr) == 0, let first = addrsPtr else { return }
        defer { freeifaddrs(addrsPtr) }

        var physIn: UInt64 = 0
        var physOut: UInt64 = 0
        var tunIn: UInt64 = 0
        var tunOut: UInt64 = 0

        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let ifa = current.pointee
            if let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK), let dataPtr = ifa.ifa_data {
                let name = String(cString: ifa.ifa_name)
                let flags = Int32(ifa.ifa_flags)
                let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
                if isUp {
                    let data = dataPtr.assumingMemoryBound(to: if_data.self).pointee
                    let ibytes = UInt64(data.ifi_ibytes)
                    let obytes = UInt64(data.ifi_obytes)
                    if name.hasPrefix("en") {
                        physIn &+= ibytes
                        physOut &+= obytes
                    } else if name.hasPrefix("utun") {
                        tunIn &+= ibytes
                        tunOut &+= obytes
                    }
                }
            }
            cursor = ifa.ifa_next
        }

        let now = Date().timeIntervalSinceReferenceDate
        if let prev = lastPhysicalBytes {
            let dt = max(0.2, now - prev.time)
            let dIn = physIn >= prev.inBytes ? (physIn - prev.inBytes) : 0
            let dOut = physOut >= prev.outBytes ? (physOut - prev.outBytes) : 0
            currentDownRate = Double(dIn) / dt
            currentUpRate = Double(dOut) / dt

            var next = buckets
            if bucketElapsedSeconds >= 5 {
                if !next.isEmpty {
                    next.removeFirst()
                }
                let nextId = (next.last?.id ?? 0) + 1
                next.append(TrafficBucket(id: nextId, upBytes: 0, downBytes: 0))
                currentBucketUp = 0
                currentBucketDown = 0
                bucketElapsedSeconds = 0
            }

            currentBucketDown &+= dIn
            currentBucketUp &+= dOut
            bucketElapsedSeconds += 1

            // Keep last bucket live-updated and rotate every 5 seconds (60 * 5s = 5 min)
            if !next.isEmpty {
                let lastIdx = next.count - 1
                next[lastIdx].upBytes = currentBucketUp
                next[lastIdx].downBytes = currentBucketDown
                buckets = next
            }

            totalUp5m = buckets.reduce(0) { $0 &+ $1.upBytes }
            totalDown5m = buckets.reduce(0) { $0 &+ $1.downBytes }
        }
        lastPhysicalBytes = (physIn, physOut, now)

        if let prevTun = lastTunnelBytes {
            let dt = max(0.2, now - prevTun.time)
            let dIn = tunIn >= prevTun.inBytes ? (tunIn - prevTun.inBytes) : 0
            let dOut = tunOut >= prevTun.outBytes ? (tunOut - prevTun.outBytes) : 0
            currentTailscaleRate = Double(dIn &+ dOut) / dt
        }
        lastTunnelBytes = (tunIn, tunOut, now)
    }

    private func ingestNettop(samples: [NettopSample]) {
        if isPaused { return }
        let now = Date()
        let cutoff = now.addingTimeInterval(-300) // 5-minute window

        var currentRates: [String: (inBytes: UInt64, outBytes: UInt64)] = [:]

        for s in samples {
            if s.bytesIn == 0 && s.bytesOut == 0 { continue }
            let identity = resolveProcess(pid: s.pid, fallbackName: s.rawName)
            procMeta[identity.key] = identity
            procHistory[identity.key, default: []].append(
                ProcDelta(time: now, bytesIn: s.bytesIn, bytesOut: s.bytesOut, pid: s.pid)
            )
            let prev = currentRates[identity.key] ?? (0, 0)
            currentRates[identity.key] = (prev.inBytes &+ s.bytesIn, prev.outBytes &+ s.bytesOut)
        }

        // Prune stale history older than 5 minutes and rebuild sorted activity list
        var activities: [ProcessActivity] = []
        for (key, deltas) in procHistory {
            let fresh = deltas.filter { $0.time >= cutoff }
            if fresh.isEmpty {
                procHistory.removeValue(forKey: key)
                procMeta.removeValue(forKey: key)
                continue
            }
            procHistory[key] = fresh
            var sumIn: UInt64 = 0
            var sumOut: UInt64 = 0
            var pids = Set<Int32>()
            var lastActive = Date.distantPast
            for d in fresh {
                sumIn &+= d.bytesIn
                sumOut &+= d.bytesOut
                pids.insert(d.pid)
                if d.time > lastActive { lastActive = d.time }
            }
            guard let meta = procMeta[key] else { continue }
            let live = currentRates[key] ?? (0, 0)
            activities.append(
                ProcessActivity(
                    id: key,
                    displayName: meta.displayName,
                    executablePath: meta.executablePath,
                    icon: meta.icon,
                    pids: pids,
                    bytesIn5m: sumIn,
                    bytesOut5m: sumOut,
                    currentInRate: Double(live.inBytes) / 2.0,
                    currentOutRate: Double(live.outBytes) / 2.0,
                    lastActive: lastActive
                )
            )
        }

        activities.sort { lhs, rhs in
            let lLive = lhs.currentInRate + lhs.currentOutRate
            let rLive = rhs.currentInRate + rhs.currentOutRate
            if abs(lLive - rLive) > 1024 {
                return lLive > rLive
            }
            if lhs.totalBytes5m != rhs.totalBytes5m {
                return lhs.totalBytes5m > rhs.totalBytes5m
            }
            return lhs.lastActive > rhs.lastActive
        }

        recentProcesses = Array(activities.prefix(20))

        // Keep pidCache bounded
        if pidCache.count > 400 {
            pidCache.removeAll()
        }
    }

    private func resolveProcess(pid: Int32, fallbackName: String) -> ProcessIdentity {
        if let cached = pidCache[pid] {
            return cached
        }

        var pathBuf = [UInt8](repeating: 0, count: 4096)
        let pathLen = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
        let execPath = pathLen > 0 ? String(decoding: pathBuf.prefix(Int(pathLen)), as: UTF8.self) : ""

        // Check if it belongs to a .app or .systemextension bundle
        if let running = NSRunningApplication(processIdentifier: pid),
           let bundleURL = running.bundleURL {
            let appName = running.localizedName ?? bundleURL.deletingPathExtension().lastPathComponent
            let icon = running.icon ?? NSWorkspace.shared.icon(forFile: bundleURL.path)
            let id = ProcessIdentity(key: bundleURL.path, displayName: appName, executablePath: execPath.isEmpty ? bundleURL.path : execPath, icon: icon)
            pidCache[pid] = id
            return id
        }

        if !execPath.isEmpty {
            // Walk up to outer .app (skip nested Helper .apps so Brave Browser Helper groups under Brave Browser)
            let components = (execPath as NSString).pathComponents
            if let firstAppIdx = components.firstIndex(where: { $0.hasSuffix(".app") }) {
                let appPath = NSString.path(withComponents: Array(components[0...firstAppIdx]))
                let appName = ((appPath as NSString).lastPathComponent as NSString).deletingPathExtension
                let icon = NSWorkspace.shared.icon(forFile: appPath)
                let id = ProcessIdentity(key: appPath, displayName: appName, executablePath: execPath, icon: icon)
                pidCache[pid] = id
                return id
            }
            if let extIdx = components.firstIndex(where: { $0.hasSuffix(".systemextension") }) {
                let extPath = NSString.path(withComponents: Array(components[0...extIdx]))
                let rawExt = ((extPath as NSString).lastPathComponent as NSString).deletingPathExtension
                let pretty = Self.prettifySystemExtension(rawExt)
                let icon = NSWorkspace.shared.icon(forFile: extPath)
                let id = ProcessIdentity(key: extPath, displayName: pretty, executablePath: execPath, icon: icon)
                pidCache[pid] = id
                return id
            }
            let baseName = (execPath as NSString).lastPathComponent
            let prettyName = Self.prettifyBinaryName(baseName, fallback: fallbackName)
            let icon = NSWorkspace.shared.icon(forFile: execPath)
            let id = ProcessIdentity(key: execPath, displayName: prettyName, executablePath: execPath, icon: icon)
            pidCache[pid] = id
            return id
        }

        let prettyFallback = Self.prettifyBinaryName(fallbackName, fallback: fallbackName)
        let id = ProcessIdentity(key: "raw:\(prettyFallback)", displayName: prettyFallback, executablePath: "", icon: nil)
        pidCache[pid] = id
        return id
    }

    private static func prettifySystemExtension(_ name: String) -> String {
        if name.localizedCaseInsensitiveContains("tailscale") {
            return "Tailscale Network Extension"
        }
        if name.localizedCaseInsensitiveContains("littlesnitch") {
            return "Little Snitch Network Extension"
        }
        if name.localizedCaseInsensitiveContains("lulu") {
            return "LuLu Network Extension"
        }
        return name
    }

    private static func prettifyBinaryName(_ name: String, fallback: String) -> String {
        let lower = name.lowercased()
        if lower.hasPrefix("io.tailscale") { return "Tailscale Network Extension" }
        if lower.hasPrefix("python") { return "Python" }
        if lower == "mDNSResponder".lowercased() { return "mDNSResponder (DNS)" }
        if lower == "sshd-session" { return "SSH Daemon" }
        if lower == "ssh" { return "SSH Client" }
        if lower.contains("brave") { return "Brave Browser" }
        return name.isEmpty ? fallback : name
    }

    private func refreshConnections() {
        guard !isRefreshingConnections else { return }
        isRefreshingConnections = true
        Task.detached(priority: .utility) {
            let parsed = Self.runLsofSnapshot()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.endpointsByPid = parsed
                self.isRefreshingConnections = false
            }
        }
    }

    nonisolated private static func runLsofSnapshot() -> [Int32: [SocketEndpoint]] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        proc.arguments = ["-i", "-n", "-P", "-F", "pPn"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return [:]
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard let output = String(data: data, encoding: .utf8) else { return [:] }

        var byPid: [Int32: [SocketEndpoint]] = [:]
        var currentPid: Int32 = 0
        var currentProto = "TCP"

        for line in output.split(separator: "\n") {
            guard let first = line.first else { continue }
            let value = String(line.dropFirst())
            switch first {
            case "p":
                currentPid = Int32(value) ?? 0
            case "P":
                currentProto = value
            case "n":
                guard currentPid > 0 else { continue }
                guard let arrowRange = value.range(of: "->") else { continue }
                let remote = String(value[arrowRange.upperBound...])
                if remote.hasPrefix("127.") || remote.hasPrefix("[::1]") { continue }
                let tag = classifyRemote(remote)
                let ep = SocketEndpoint(
                    id: "\(currentPid)-\(currentProto)-\(remote)",
                    pid: currentPid,
                    proto: currentProto,
                    remote: remote,
                    routeTag: tag
                )
                byPid[currentPid, default: []].append(ep)
            default:
                break
            }
        }
        return byPid
    }

    nonisolated private static func classifyRemote(_ remote: String) -> SocketEndpoint.RouteTag {
        let host: String
        if remote.hasPrefix("[") {
            host = remote.split(separator: "]").first.map { String($0.dropFirst()) } ?? remote
        } else {
            host = remote.split(separator: ":").first.map(String.init) ?? remote
        }
        if host.hasPrefix("127.") || host == "::1" {
            return .local
        }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        if parts.count == 4 {
            if parts[0] == 100 && parts[1] >= 64 && parts[1] <= 127 {
                return .tailscale
            }
            if parts[0] == 10 || (parts[0] == 192 && parts[1] == 168) || (parts[0] == 172 && parts[1] >= 16 && parts[1] <= 31) {
                return .lan
            }
        }
        return .wan
    }
}

private final class NettopStreamController: @unchecked Sendable {
    private let queue = DispatchQueue(label: "io.github.exurocommits.lulubar.nettop", qos: .utility)
    private let stateLock = NSLock()
    private var process: Process?
    private var stdinPipe: Pipe?
    private var stopped = false

    private var isStopped: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return stopped
    }

    func start(onFrame: @escaping @Sendable ([NettopSample]) -> Void) {
        queue.async { [weak self] in
            self?.runLoop(onFrame: onFrame)
        }
    }

    func stop() {
        stateLock.lock()
        stopped = true
        let pipeToClose = stdinPipe
        stdinPipe = nil
        let procToStop = process
        process = nil
        stateLock.unlock()

        try? pipeToClose?.fileHandleForWriting.close()
        if let p = procToStop, p.isRunning {
            p.terminate()
        }
    }

    private func runLoop(onFrame: @escaping @Sendable ([NettopSample]) -> Void) {
        while true {
            if isStopped { return }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
            // -n skips DNS lookups, -c is gentle on CPU, -t external excludes loopback.
            // Keeping an open stdin Pipe prevents macOS nettop from busy-spinning on stdin EOF.
            proc.arguments = ["-P", "-x", "-n", "-c", "-t", "external", "-L", "0", "-s", "2", "-d", "-J", "bytes_in,bytes_out"]
            let inPipe = Pipe()
            let outPipe = Pipe()
            proc.standardInput = inPipe
            proc.standardOutput = outPipe
            proc.standardError = FileHandle.nullDevice

            stateLock.lock()
            if stopped {
                stateLock.unlock()
                try? inPipe.fileHandleForWriting.close()
                return
            }
            self.stdinPipe = inPipe
            self.process = proc
            stateLock.unlock()

            do {
                try proc.run()
            } catch {
                stateLock.lock()
                if self.stdinPipe === inPipe { self.stdinPipe = nil }
                if self.process === proc { self.process = nil }
                stateLock.unlock()
                try? inPipe.fileHandleForWriting.close()
                if isStopped { return }
                Thread.sleep(forTimeInterval: 3.0)
                continue
            }

            if isStopped {
                if proc.isRunning { proc.terminate() }
                try? inPipe.fileHandleForWriting.close()
                proc.waitUntilExit()
                return
            }

            let handle = outPipe.fileHandleForReading
            var buffer = Data()
            var frameIndex = 0
            var currentFrame: [NettopSample] = []

            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)

                while let nl = buffer.firstIndex(of: 0x0A) {
                    let lineData = buffer[buffer.startIndex..<nl]
                    buffer.removeSubrange(buffer.startIndex...nl)
                    guard let line = String(data: lineData, encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines),
                          !line.isEmpty else { continue }

                    if line.hasPrefix(",bytes_in,bytes_out") {
                        if frameIndex > 0 && !currentFrame.isEmpty {
                            onFrame(currentFrame)
                        }
                        frameIndex += 1
                        currentFrame.removeAll(keepingCapacity: true)
                        continue
                    }

                    // Skip initial cumulative baseline frame (frameIndex == 1)
                    if frameIndex <= 1 { continue }

                    let cols = line.split(separator: ",", omittingEmptySubsequences: false)
                    guard cols.count >= 3 else { continue }
                    let procField = String(cols[0])
                    guard let lastDot = procField.lastIndex(of: "."),
                          let pid = Int32(procField[procField.index(after: lastDot)...]) else { continue }
                    let rawName = String(procField[..<lastDot])
                    let bIn = UInt64(cols[1]) ?? 0
                    let bOut = UInt64(cols[2]) ?? 0
                    if bIn > 0 || bOut > 0 {
                        currentFrame.append(NettopSample(pid: pid, rawName: rawName, bytesIn: bIn, bytesOut: bOut))
                    }
                }
            }

            proc.waitUntilExit()
            stateLock.lock()
            if self.stdinPipe === inPipe { self.stdinPipe = nil }
            if self.process === proc { self.process = nil }
            stateLock.unlock()
            try? inPipe.fileHandleForWriting.close()
            if isStopped { return }
            Thread.sleep(forTimeInterval: 2.0)
        }
    }
}
