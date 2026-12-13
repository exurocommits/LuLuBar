import AppKit
import SwiftUI
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private var statusBarView: StatusBarView!
    private var popover: NSPopover!
    private var eventMonitor: Any?

    private let networkMonitor = NetworkMonitor()
    private let firewallMonitor = FirewallStatusMonitor()
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        statusItem = NSStatusBar.system.statusItem(withLength: 88)
        let frame = NSRect(x: 0, y: 0, width: 88, height: NSStatusBar.system.thickness)
        statusBarView = StatusBarView(frame: frame) { [weak self] in
            self?.togglePopover()
        }
        statusItem.button?.title = ""
        statusItem.button?.addSubview(statusBarView)
        statusBarView.frame = statusItem.button?.bounds ?? frame
        statusBarView.autoresizingMask = [.width, .height]

        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.appearance = NSAppearance(named: .darkAqua)
        let hostingController = NSHostingController(
            rootView: PopoverView(
                network: networkMonitor,
                firewall: firewallMonitor,
                onQuit: { NSApp.terminate(nil) }
            )
        )
        hostingController.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hostingController

        networkMonitor.start()
        firewallMonitor.start()

        Publishers.CombineLatest4(
            networkMonitor.$currentUpRate,
            networkMonitor.$currentDownRate,
            networkMonitor.$isPaused,
            firewallMonitor.$snapshot
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] up, down, paused, fw in
            let warning: Bool
            if case .luluActive = fw.state {
                warning = false
            } else {
                warning = true
            }
            self?.statusBarView.update(upRate: up, downRate: down, filterWarning: warning, isPaused: paused)
        }
        .store(in: &cancellables)
    }

    func applicationWillTerminate(_ notification: Notification) {
        networkMonitor.stop()
        firewallMonitor.stop()
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    private func togglePopover() {
        if popover.isShown {
            closePopover()
        } else {
            openPopover()
        }
    }

    private func openPopover() {
        guard let button = statusItem.button else { return }
        firewallMonitor.refresh()
        networkMonitor.setPopoverVisible(true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)

        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.closePopover()
        }
    }

    private func closePopover() {
        popover.performClose(nil)
        networkMonitor.setPopoverVisible(false)
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }

    func popoverDidClose(_ notification: Notification) {
        networkMonitor.setPopoverVisible(false)
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }
}
