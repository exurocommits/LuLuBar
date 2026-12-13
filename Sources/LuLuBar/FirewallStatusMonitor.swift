import Foundation
import AppKit

@MainActor
final class FirewallStatusMonitor: ObservableObject {
    @Published private(set) var snapshot = FirewallSnapshot()
    @Published var launchAtLogin: Bool = false

    private var timer: Timer?
    private var isRefreshing: Bool = false
    private let launchAgentURL: URL = {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/io.github.exurocommits.lulubar.plist")
    }()

    func start() {
        launchAtLogin = FileManager.default.fileExists(atPath: launchAgentURL.path)
        refresh()
        let t = Timer.scheduledTimer(withTimeInterval: 10.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
            }
        }
        timer = t
        RunLoop.main.add(t, forMode: .common)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        Task.detached(priority: .utility) {
            let result = Self.probe()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.snapshot = result
                self.isRefreshing = false
            }
        }
    }

    func openLuLu() {
        let luluURL = URL(fileURLWithPath: "/Applications/LuLu.app")
        if FileManager.default.fileExists(atPath: luluURL.path) {
            NSWorkspace.shared.openApplication(at: luluURL, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    func openSystemExtensionsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        let fm = FileManager.default
        if enabled {
            let defaultAppExec = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Applications/LuLuBar.app/Contents/MacOS/LuLuBar").path
            let execPath = Bundle.main.executablePath ?? defaultAppExec
            let plist: [String: Any] = [
                "Label": "io.github.exurocommits.lulubar",
                "ProgramArguments": [execPath],
                "RunAtLoad": true,
                "KeepAlive": false,
                "ProcessType": "Interactive"
            ]
            do {
                try fm.createDirectory(at: launchAgentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                try data.write(to: launchAgentURL, options: .atomic)
                launchAtLogin = true
            } catch {
                launchAtLogin = false
            }
        } else {
            try? fm.removeItem(at: launchAgentURL)
            launchAtLogin = false
        }
    }

    nonisolated private static func probe() -> FirewallSnapshot {
        var snap = FirewallSnapshot()
        snap.lastChecked = Date()
        snap.luluAppInstalled = FileManager.default.fileExists(atPath: "/Applications/LuLu.app")

        // Check if LuLu GUI app is running
        let runningApps = NSWorkspace.shared.runningApplications
        snap.luluAppRunning = runningApps.contains { $0.bundleIdentifier == "com.objective-see.lulu.app" }

        // Probe systemextensionsctl list
        let extOutput = runCommand("/usr/bin/systemextensionsctl", args: ["list"])
        var luluState: FirewallState = snap.luluAppInstalled ? .luluInstalledNotActive : .luluNotInstalled

        for line in extOutput.split(separator: "\n") {
            let s = String(line)
            if s.contains("com.objective-see.lulu.extension") {
                let version = extractVersion(from: s) ?? ""
                if s.contains("[activated enabled]") {
                    luluState = .luluActive(version: version)
                } else if s.contains("waiting for user") {
                    luluState = .luluWaitingApproval(version: version)
                }
            } else if s.contains("at.obdev.littlesnitch.networkextension") && s.contains("[activated enabled]") {
                snap.littleSnitchExtensionLoaded = true
            } else if s.contains("io.tailscale.ipn.macsys.network-extension") && s.contains("[activated enabled]") {
                snap.tailscaleActive = true
            }
        }
        snap.state = luluState

        // Read LuLu preferences / rules if user-readable
        if let prefs = UserDefaults(suiteName: "com.objective-see.lulu.app") {
            if prefs.object(forKey: "passiveMode") != nil {
                snap.passiveMode = prefs.bool(forKey: "passiveMode")
            }
        }
        let rulesPath = "/Library/Objective-See/LuLu/rules.plist"
        if FileManager.default.isReadableFile(atPath: rulesPath),
           let data = try? Data(contentsOf: URL(fileURLWithPath: rulesPath)),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            var count = 0
            for (_, v) in plist {
                if let arr = v as? [Any] { count += arr.count }
                else { count += 1 }
            }
            snap.ruleCount = count
        }

        return snap
    }

    nonisolated private static func extractVersion(from line: String) -> String? {
        guard let open = line.firstIndex(of: "("),
              let close = line.firstIndex(of: ")"),
              open < close else { return nil }
        let inner = String(line[line.index(after: open)..<close])
        return inner.split(separator: "/").first.map(String.init)
    }

    nonisolated private static func runCommand(_ path: String, args: [String]) -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return ""
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }
}
