import SwiftUI
import AppKit

struct PopoverView: View {
    @ObservedObject var network: NetworkMonitor
    @ObservedObject var firewall: FirewallStatusMonitor
    let onQuit: () -> Void

    @State private var expandedProcessId: String? = nil
    @State private var copiedEndpoint: String? = nil
    @State private var activityContentHeight: CGFloat = 0

    private let maxActivityHeight: CGFloat = 230
    private let uploadPurple = Color(red: 0.77, green: 0.50, blue: 1.0)
    private let downloadBlue = Color(red: 0.24, green: 0.56, blue: 1.0)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            topControlRow
                .fixedSize(horizontal: false, vertical: true)
            trafficGraphCard
                .fixedSize(horizontal: false, vertical: true)
            activitySection
            Divider().overlay(Color.white.opacity(0.10))
            footerMenu
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(width: 336)
        .fixedSize(horizontal: false, vertical: true)
        .background(VisualEffectBackground())
        .preferredColorScheme(.dark)
    }

    // MARK: - Top Control Row
    private var topControlRow: some View {
        HStack(spacing: 8) {
            // Status badge button (green check if LuLu active, amber warning otherwise)
            Button(action: handleStatusTap) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(Color.white.opacity(0.10), lineWidth: 1)
                        )
                    Circle()
                        .fill(isFirewallActive ? Color.green : Color.orange)
                        .frame(width: 22, height: 22)
                    Image(systemName: isFirewallActive ? "checkmark" : "exclamationmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                }
                .frame(width: 36, height: 34)
            }
            .buttonStyle(.plain)
            .help(isFirewallActive ? "LuLu Network Filter is Active" : "Click to open LuLu or System Extensions")

            // Pause / Resume live sampling button
            Button(action: { network.togglePause() }) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(Color.white.opacity(0.10), lineWidth: 1)
                        )
                    Circle()
                        .fill(network.isPaused ? Color.gray.opacity(0.6) : downloadBlue)
                        .frame(width: 22, height: 22)
                    Image(systemName: network.isPaused ? "play.fill" : "waveform")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                }
                .frame(width: 36, height: 34)
            }
            .buttonStyle(.plain)
            .help(network.isPaused ? "Resume live capture" : "Pause live graph")

            // Main Network Filter status pill
            Button(action: handleStatusTap) {
                HStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(Color.white.opacity(0.10))
                            .frame(width: 24, height: 24)
                        Image(systemName: isFirewallActive ? "shield.lefthalf.filled" : "shield.slash")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(isFirewallActive ? .green : .white.opacity(0.75))
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("LuLu Filter")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.62))
                        Text(firewallHeadline)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if !isFirewallActive {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(.yellow)
                    } else if let rules = firewall.snapshot.ruleCount {
                        Text("\(rules)")
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.75))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.10), in: Capsule())
                    }
                }
                .padding(.horizontal, 9)
                .frame(height: 34)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(Color.white.opacity(0.10), lineWidth: 1)
                        )
                )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - 5-Minute Dual Upload / Download Graph Card
    private var trafficGraphCard: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.black.opacity(0.28))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.white.opacity(0.08), lineWidth: 1)
                    )

                VStack(spacing: 4) {
                    GeometryReader { geo in
                        let maxUp = max(Double(network.buckets.map(\.upBytes).max() ?? 1), 1024)
                        let maxDown = max(Double(network.buckets.map(\.downBytes).max() ?? 1), 1024)
                        let sharedMax = max(maxUp, maxDown)
                        let midY = geo.size.height * 0.48
                        let maxBarUp = max(8, midY - 12)
                        let maxBarDown = max(8, geo.size.height - midY - 12)
                        let count = max(1, network.buckets.count)
                        let step = geo.size.width / CGFloat(count)
                        let barW = max(1.8, step * 0.56)

                        Canvas { ctx, size in
                            for (idx, bucket) in network.buckets.enumerated() {
                                let x = CGFloat(idx) * step + (step - barW) / 2.0

                                // Subtle vertical rail
                                let railRect = CGRect(x: x, y: 6, width: barW, height: size.height - 12)
                                ctx.fill(
                                    Path(roundedRect: railRect, cornerRadius: barW / 2),
                                    with: .color(Color.white.opacity(0.055))
                                )

                                // Upload bar (purple, rising upward from center)
                                let upRatio = bucket.upBytes > 0 ? pow(Double(bucket.upBytes) / sharedMax, 0.45) : 0
                                let upH = bucket.upBytes > 0 ? max(2.5, CGFloat(upRatio) * maxBarUp) : 1.5
                                let upRect = CGRect(x: x, y: midY - upH - 1, width: barW, height: upH)
                                ctx.fill(
                                    Path(roundedRect: upRect, cornerRadius: barW / 2),
                                    with: .color(uploadPurple.opacity(bucket.upBytes > 0 ? 0.95 : 0.30))
                                )

                                // Download bar (blue, extending downward from center)
                                let downRatio = bucket.downBytes > 0 ? pow(Double(bucket.downBytes) / sharedMax, 0.45) : 0
                                let downH = bucket.downBytes > 0 ? max(2.5, CGFloat(downRatio) * maxBarDown) : 1.5
                                let downRect = CGRect(x: x, y: midY + 1, width: barW, height: downH)
                                ctx.fill(
                                    Path(roundedRect: downRect, cornerRadius: barW / 2),
                                    with: .color(downloadBlue.opacity(bucket.downBytes > 0 ? 0.95 : 0.30))
                                )
                            }
                        }
                        .overlay(alignment: .topLeading) {
                            Text("↑ \(ByteFormatter.total(network.totalUp5m))")
                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(Color(red: 0.36, green: 0.24, blue: 0.44).opacity(0.92))
                                )
                                .padding(.top, 8)
                                .padding(.leading, 8)
                        }
                        .overlay(alignment: .bottomLeading) {
                            Text("↓ \(ByteFormatter.total(network.totalDown5m))")
                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(Color(red: 0.16, green: 0.30, blue: 0.50).opacity(0.92))
                                )
                                .padding(.bottom, 8)
                                .padding(.leading, 8)
                        }
                        .overlay(alignment: .topTrailing) {
                            if firewall.snapshot.tailscaleActive {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(Color.cyan)
                                        .frame(width: 5, height: 5)
                                    Text("TS \(ByteFormatter.speed(network.currentTailscaleRate))")
                                        .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                                        .foregroundStyle(.white.opacity(0.85))
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(Color.black.opacity(0.45), in: Capsule())
                                .padding(.top, 8)
                                .padding(.trailing, 8)
                            }
                        }
                    }
                    .frame(height: 112)
                    .padding(.horizontal, 6)
                    .padding(.top, 4)

                    HStack {
                        Text("5 minutes ago")
                        Spacer()
                        Text("\(ByteFormatter.speed(network.currentUpRate)) ↑  ·  \(ByteFormatter.speed(network.currentDownRate)) ↓")
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.55))
                        Spacer()
                        Text("now")
                    }
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.45))
                    .padding(.horizontal, 10)
                    .padding(.bottom, 7)
                }
            }

            if firewall.snapshot.littleSnitchExtensionLoaded {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                    Text("Little Snitch Network Extension is also active.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.72))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    // MARK: - Recent Network Activity
    private var activitySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Recent Network Activity")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
                Spacer()
                Text("last 5m")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.38))
            }
            .padding(.horizontal, 4)

            if network.recentProcesses.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Sampling live per-process traffic…")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 6)
            } else {
                let visibleCount = min(network.recentProcesses.count, 8)
                let fallbackHeight = min(CGFloat(visibleCount) * 40 + (expandedProcessId != nil ? 90 : 0), maxActivityHeight)
                let resolvedHeight = activityContentHeight > 1 ? min(activityContentHeight, maxActivityHeight) : fallbackHeight

                ScrollView(.vertical, showsIndicators: activityContentHeight > maxActivityHeight) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(network.recentProcesses.prefix(8)) { proc in
                            processRow(proc)
                        }
                    }
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(key: ActivityHeightKey.self, value: geo.size.height)
                        }
                    )
                }
                .frame(height: resolvedHeight)
                .clipped()
                .onPreferenceChange(ActivityHeightKey.self) { height in
                    let rounded = ceil(height)
                    if abs(rounded - activityContentHeight) > 0.5 {
                        activityContentHeight = rounded
                    }
                }
            }
        }
    }

    private func processRow(_ proc: ProcessActivity) -> some View {
        let isExpanded = expandedProcessId == proc.id
        let eps = isExpanded ? network.endpoints(for: proc) : []

        return VStack(alignment: .leading, spacing: 4) {
            Button(action: {
                withAnimation(.easeInOut(duration: 0.14)) {
                    expandedProcessId = isExpanded ? nil : proc.id
                }
            }) {
                HStack(spacing: 8) {
                    if let icon = proc.icon {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 18, height: 18)
                    } else {
                        Image(systemName: "network")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.7))
                            .frame(width: 18, height: 18)
                    }

                    Text(proc.displayName)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.94))
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    VStack(alignment: .trailing, spacing: 1) {
                        let liveSum = proc.currentInRate + proc.currentOutRate
                        if liveSum > 128 {
                            Text(ByteFormatter.speed(liveSum))
                                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(downloadBlue)
                        } else {
                            Text(ByteFormatter.total(proc.totalBytes5m))
                                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.65))
                        }
                        HStack(spacing: 4) {
                            Text("↑\(ByteFormatter.total(proc.bytesOut5m))")
                                .foregroundStyle(uploadPurple.opacity(0.85))
                            Text("↓\(ByteFormatter.total(proc.bytesIn5m))")
                                .foregroundStyle(downloadBlue.opacity(0.85))
                        }
                        .font(.system(size: 9).monospacedDigit())
                    }

                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.38))
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isExpanded ? Color.white.opacity(0.08) : Color.clear)
                )
            }
            .buttonStyle(.plain)

            if isExpanded {
                VStack(alignment: .leading, spacing: 3) {
                    if !proc.executablePath.isEmpty {
                        Text(proc.executablePath)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.45))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if eps.isEmpty {
                        Text("No active remote sockets right now")
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.45))
                    } else {
                        ForEach(eps.prefix(6)) { ep in
                            HStack(spacing: 6) {
                                Text(ep.routeTag.rawValue)
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(tagColor(ep.routeTag))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(tagColor(ep.routeTag).opacity(0.16), in: Capsule())

                                Text("\(ep.proto) \(ep.remote)")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.82))
                                    .lineLimit(1)

                                Spacer()

                                Button(action: {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(ep.remote, forType: .string)
                                    copiedEndpoint = ep.id
                                }) {
                                    Image(systemName: copiedEndpoint == ep.id ? "checkmark" : "doc.on.doc")
                                        .font(.system(size: 9))
                                        .foregroundStyle(.white.opacity(0.5))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        if eps.count > 6 {
                            Text("+ \(eps.count - 6) more endpoints")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.white.opacity(0.45))
                        }
                    }
                }
                .padding(.leading, 26)
                .padding(.trailing, 8)
                .padding(.bottom, 5)
            }
        }
    }

    // MARK: - Footer Menu
    private var footerMenu: some View {
        VStack(alignment: .leading, spacing: 2) {
            menuRow(title: "Open LuLu Rules & Settings…", icon: "shield.lefthalf.filled") {
                firewall.openLuLu()
            }
            menuRow(title: "macOS Network Extensions…", icon: "gearshape") {
                firewall.openSystemExtensionsSettings()
            }
            Toggle(isOn: Binding(
                get: { firewall.launchAtLogin },
                set: { firewall.setLaunchAtLogin($0) }
            )) {
                HStack(spacing: 8) {
                    Image(systemName: "power")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.70))
                        .frame(width: 16)
                    Text("Launch LuLuBar at Login")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white.opacity(0.92))
                }
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)

            Divider().overlay(Color.white.opacity(0.08)).padding(.vertical, 2)

            menuRow(title: "Quit LuLuBar", icon: "xmark.circle") {
                onQuit()
            }
        }
    }

    private func menuRow(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.70))
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.92))
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.32))
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Helpers
    private var isFirewallActive: Bool {
        if case .luluActive = firewall.snapshot.state { return true }
        return false
    }

    private var firewallHeadline: String {
        switch firewall.snapshot.state {
        case .luluActive(let version):
            if firewall.snapshot.passiveMode == true {
                return version.isEmpty ? "Passive" : "Passive (\(version))"
            }
            return version.isEmpty ? "Active" : "Active (\(version))"
        case .luluWaitingApproval:
            return "Approve in Settings"
        case .luluInstalledNotActive:
            return "Launch LuLu to Enable"
        case .luluNotInstalled:
            return "Not Installed"
        }
    }

    private func handleStatusTap() {
        switch firewall.snapshot.state {
        case .luluWaitingApproval:
            firewall.openSystemExtensionsSettings()
        default:
            firewall.openLuLu()
        }
    }

    private func tagColor(_ tag: SocketEndpoint.RouteTag) -> Color {
        switch tag {
        case .tailscale: return .cyan
        case .lan: return .green
        case .wan: return .orange
        case .local: return .gray
        }
    }
}

struct ActivityHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct VisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
