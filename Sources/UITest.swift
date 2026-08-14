import AppKit
import CoreGraphics
import Foundation

@MainActor
enum UITest {
    static let outputDir = URL(fileURLWithPath: "/tmp/sideload-ui")

    static func run(delegate: AppDelegate) async {
        try? FileManager.default.removeItem(at: outputDir)
        try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        var failed: [String] = []
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            if ok {
                print("PASS  \(name)")
            } else {
                print("FAIL  \(name)\(detail.isEmpty ? "" : " — \(detail)")")
                failed.append(name)
            }
        }

        check("status item installed", delegate.isStatusItemInstalled)

        delegate.showPopover()
        await delegate.model.refresh()
        try? await Task.sleep(for: .milliseconds(250))
        check("popover visible", delegate.isPopoverShown)
        check("devices loaded", !delegate.model.devices.isEmpty, "count=\(delegate.model.devices.count)")
        if let height = delegate.popoverWindow?.frame.height {
            check("popover hugs content", height < 320, "height=\(Int(height))")
        }

        if let image = screenshotPopover(delegate) {
            let url = outputDir.appendingPathComponent("popover.png")
            writePNG(image, to: url)
            print("INFO  popover screenshot \(url.path)")
        } else {
            check("popover screenshot", false, "no window image")
        }

        delegate.hidePopover()
        try? await Task.sleep(for: .milliseconds(300))
        check("popover closed", !delegate.isPopoverShown)
        check("status item survived close", delegate.isStatusItemInstalled)

        if failed.isEmpty {
            print("ALL UI PASSED")
            Darwin.exit(0)
        } else {
            print("FAILED \(failed.count): \(failed.joined(separator: ", "))")
            Darwin.exit(1)
        }
    }

    private static func viewTree(_ view: NSView?) -> String {
        guard let view else { return "" }
        var lines: [String] = []
        func walk(_ view: NSView, depth: Int) {
            let pad = String(repeating: "  ", count: depth)
            var desc = "\(pad)\(type(of: view))"
            if let button = view as? NSButton {
                desc += " title=\(button.title) alt=\(button.alternateTitle)"
            }
            if let text = view as? NSTextField {
                desc += " string=\(text.stringValue)"
            }
            if let label = view.accessibilityLabel(), !label.isEmpty {
                desc += " ax=\(label)"
            }
            if let value = view.accessibilityValue() as? String, !value.isEmpty {
                desc += " value=\(value)"
            }
            let help = view.accessibilityHelp() ?? ""
            if !help.isEmpty {
                desc += " help=\(help)"
            }
            lines.append(desc)
            for sub in view.subviews {
                walk(sub, depth: depth + 1)
            }
        }
        walk(view, depth: 0)
        return lines.joined(separator: "\n")
    }

    private static func popupButtons(in view: NSView?) -> [NSView] {
        guard let view else { return [] }
        var result: [NSView] = []
        if String(describing: type(of: view)).contains("PopupButton") {
            result.append(view)
        }
        for sub in view.subviews {
            result.append(contentsOf: popupButtons(in: sub))
        }
        return result
    }

    private static func screenshotPopover(_ delegate: AppDelegate) -> CGImage? {
        guard let window = delegate.popoverView?.window else { return nil }
        let id = CGWindowID(window.windowNumber)
        return CGWindowListCreateImage(
            .null,
            .optionIncludingWindow,
            id,
            [.boundsIgnoreFraming, .bestResolution]
        )
    }

    private static func screenshotAroundPopover(_ delegate: AppDelegate, extraHeight: CGFloat) -> CGImage? {
        guard let window = delegate.popoverView?.window else { return screenshotPopover(delegate) }
        let frame = window.frame.insetBy(dx: -16, dy: -extraHeight / 2)
        return CGDisplayCreateImage(CGMainDisplayID(), rect: frame)
    }

    private static func writePNG(_ image: CGImage, to url: URL) {
        let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)
        guard let dest else { return }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }
}
