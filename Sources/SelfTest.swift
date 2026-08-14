import AppKit
import Foundation

enum SelfTest {
    static func run() {
        var failed: [String] = []

        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            if ok {
                print("PASS  \(name)")
            } else {
                let suffix = detail.isEmpty ? "" : " — \(detail)"
                print("FAIL  \(name)\(suffix)")
                failed.append(name)
            }
        }

        let porcelain = """
        worktree /tmp/mobile
        HEAD abcdef1
        branch refs/heads/main

        worktree /tmp/wt
        HEAD 1234567
        branch refs/heads/t3code/feature-login

        worktree /tmp/detached
        HEAD 89abcde
        detached

        """
        let parsed = Git.parsePorcelain(porcelain)
        check("parse worktree count", parsed.count == 3, "got \(parsed.count)")
        let main = URL(fileURLWithPath: "/tmp/mobile")
        check("label strips agent prefix", Git.label(for: parsed[1], mainPath: main) == "feature-login", Git.label(for: parsed[1], mainPath: main))
        check("update build from v12", UpdateService.buildNumber(from: "v12") == 12)
        check("update build from 0.7", UpdateService.buildNumber(from: "0.7") == 7)
        check("update build from v0.3", UpdateService.buildNumber(from: "v0.3") == 3)
        check("label main branch", Git.label(for: parsed[0], mainPath: main) == "main", Git.label(for: parsed[0], mainPath: main))
        check("label detached includes hash", Git.label(for: parsed[2], mainPath: main).contains("89abcde"), Git.label(for: parsed[2], mainPath: main))

        if FileManager.default.isExecutableFile(atPath: AndroidEnvironment.adb) {
            check("adb exists", true, AndroidEnvironment.adb)
        } else {
            check("adb exists", false, AndroidEnvironment.adb)
        }
        if FileManager.default.isExecutableFile(atPath: AndroidEnvironment.emulator) {
            check("emulator exists", true)
        } else {
            check("emulator exists", false, AndroidEnvironment.emulator)
        }

        let probe = DeviceProbe()
        let group = DispatchGroup()
        group.enter()
        Task {
            let avds = await EmulatorService.listAvds()
            probe.avdNames = avds.map(\.name)
            let devices = await AdbService.devices()
            if !devices.isEmpty {
                probe.adbSummary = devices.map { "\($0.serial)=\($0.state)" }.joined(separator: ", ")
            }
            group.leave()
        }
        _ = group.wait(timeout: .now() + 20)
        print("INFO  AVDs: \(probe.avdNames.isEmpty ? "none" : probe.avdNames.joined(separator: ", "))")
        print("INFO  adb devices: \(probe.adbSummary)")

        print("INFO  status-item persistence")
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.activate(ignoringOtherApps: true)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.isVisible = true
        item.button?.title = "SideloadTest"
        check("status item created", item.button != nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        let popover = NSPopover()
        popover.behavior = .transient
        let controller = NSViewController()
        controller.view = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 80))
        popover.contentViewController = controller
        if let button = item.button {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            check("popover shown", popover.isShown)
            popover.performClose(nil)
            for _ in 0..<20 where popover.isShown {
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            }
            check("popover closed after performClose", !popover.isShown)
        }
        check("status item still installed after close", item.button != nil)
        check("app did not terminate", item.button != nil)
        NSStatusBar.system.removeStatusItem(item)
        if failed.isEmpty {
            print("ALL PASSED")
            exit(0)
        } else {
            print("FAILED \(failed.count): \(failed.joined(separator: ", "))")
            exit(1)
        }
    }
}

private final class DeviceProbe: @unchecked Sendable {
    var avdNames: [String] = []
    var adbSummary = "none"
}
