import AppKit
import Observation
import SwiftUI

@main
enum Sideload {
    static func main() {
        if CommandLine.arguments.contains("--self-test") {
            SelfTest.run()
            return
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = MainActor.assumeIsolated { AppDelegate.shared }
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    static let shared = AppDelegate()

    let model = AppModel()
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var globalMouseMonitor: Any?
    private var localKeyMonitor: Any?

    var isStatusItemInstalled: Bool { statusItem?.button != nil }
    var isPopoverShown: Bool { popover?.isShown ?? false }
    var popoverWindow: NSWindow? { popover?.contentViewController?.view.window }
    var popoverView: NSView? { popover?.contentViewController?.view }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = StatusIcon.image(running: false)
            button.target = self
            button.action = #selector(togglePopover)
            button.setAccessibilityTitle("Sideload")
            button.setAccessibilityIdentifier("sideload-status")
        }
        statusItem = item
        observeDeviceState()
        Task { @MainActor in
            while true {
                if !self.model.isBusy {
                    await self.model.refresh()
                }
                try? await Task.sleep(for: .seconds(4))
            }
        }

        let hosting = NSHostingController(rootView: PopoverView().environment(model))
        hosting.sizingOptions = [.intrinsicContentSize, .preferredContentSize]

        let popover = NSPopover()
        popover.behavior = .semitransient
        popover.animates = false
        popover.delegate = self
        popover.contentViewController = hosting
        self.popover = popover

        if CommandLine.arguments.contains("--ui-test") {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                await UITest.run(delegate: self)
            }
        } else if CommandLine.arguments.contains("--screenshots") {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                await Screenshots.run(delegate: self)
            }
        } else {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                self.model.checkForUpdates(automatic: true)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillResignActive(_ notification: Notification) {
        if NSApp.modalWindow != nil { return }
        hidePopover()
    }

    func popoverDidShow(_ notification: Notification) {
        installDismissMonitors()
    }

    func popoverDidClose(_ notification: Notification) {
        removeDismissMonitors()
    }

    @objc func togglePopover() {
        guard let popover, let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func showPopover() {
        guard let popover, let button = statusItem?.button, !popover.isShown else { return }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func hidePopover() {
        popover?.performClose(nil)
    }

    private func installDismissMonitors() {
        removeDismissMonitors()
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            DispatchQueue.main.async {
                self?.dismissIfClickOutside()
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }
            guard let self else { return event }
            if self.hasNestedWindow() { return event }
            self.hidePopover()
            return nil
        }
    }

    private func removeDismissMonitors() {
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }

    private func dismissIfClickOutside() {
        guard popover?.isShown == true else { return }
        if NSApp.modalWindow != nil { return }
        if isMouseInsideSideloadUI() { return }
        hidePopover()
    }

    private func isMouseInsideSideloadUI() -> Bool {
        let point = NSEvent.mouseLocation
        if let button = statusItem?.button, let window = button.window {
            let inWindow = button.convert(button.bounds, to: nil)
            if window.convertToScreen(inWindow).contains(point) {
                return true
            }
        }
        let statusWindow = statusItem?.button?.window
        for window in NSApp.windows where window.isVisible && window !== statusWindow {
            if window.frame.contains(point) {
                return true
            }
        }
        return false
    }

    private func hasNestedWindow() -> Bool {
        let statusWindow = statusItem?.button?.window
        let popoverWindow = popover?.contentViewController?.view.window
        return NSApp.windows.contains { window in
            window.isVisible && window !== statusWindow && window !== popoverWindow
        }
    }

    func fitPopover(to size: CGSize) {
        guard let popover else { return }
        let fitted = NSSize(width: ceil(size.width), height: ceil(size.height))
        if popover.contentSize.width != fitted.width || popover.contentSize.height != fitted.height {
            popover.contentSize = fitted
        }
        popover.contentViewController?.preferredContentSize = fitted
    }

    func updateStatusIcon() {
        statusItem?.button?.image = StatusIcon.image(running: model.isAnyDeviceRunning)
        statusItem?.button?.toolTip = model.isAnyDeviceRunning ? "Sideload — device running" : "Sideload"
    }

    private func observeDeviceState() {
        withObservationTracking {
            _ = model.isAnyDeviceRunning
        } onChange: {
            Task { @MainActor in
                self.updateStatusIcon()
                self.observeDeviceState()
            }
        }
        updateStatusIcon()
    }
}
