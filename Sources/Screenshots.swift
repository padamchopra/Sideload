import AppKit
import CoreGraphics
import Foundation

@MainActor
enum Screenshots {
    static func run(delegate: AppDelegate) async {
        let dir = outputDirectory()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        delegate.model.lastRunFailed = false
        delegate.model.log = ""
        delegate.model.logExpanded = false
        delegate.model.status = nil
        delegate.model.updatePhase = .idle
        delegate.model.screenshotWorktreesOpen = false

        await delegate.model.refresh()
        NSApp.activate(ignoringOtherApps: true)
        delegate.showPopover()
        try? await Task.sleep(for: .milliseconds(500))

        guard let popoverImage = screenshot(window: delegate.popoverWindow) else {
            fputs("failed to capture popover\n", stderr)
            Darwin.exit(1)
        }
        let popoverURL = dir.appendingPathComponent("popover.png")
        writePNG(popoverImage, to: popoverURL)
        print("wrote \(popoverURL.path)")

        let project = delegate.model.projects.first
        let worktrees = project.map { delegate.model.extraWorktrees(for: $0) } ?? []
        if !worktrees.isEmpty {
            delegate.model.screenshotWorktreesOpen = true
            try? await Task.sleep(for: .milliseconds(500))
            if let nested = nestedWindow(besides: delegate.popoverWindow),
               let image = screenshot(window: nested) {
                let url = dir.appendingPathComponent("worktrees.png")
                writePNG(image, to: url)
                print("wrote \(url.path)")
            }
            delegate.model.screenshotWorktreesOpen = false
            try? await Task.sleep(for: .milliseconds(200))
        }

        delegate.hidePopover()
        Darwin.exit(0)
    }

    private static func outputDirectory() -> URL {
        let args = CommandLine.arguments
        if let flag = args.firstIndex(of: "--screenshots"),
           args.indices.contains(flag + 1),
           !args[flag + 1].hasPrefix("-") {
            return URL(fileURLWithPath: args[flag + 1])
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("docs/screenshots", isDirectory: true)
    }

    private static func nestedWindow(besides popover: NSWindow?) -> NSWindow? {
        let status = popover?.parent
        return NSApp.windows.first { window in
            window.isVisible
                && window !== popover
                && window !== status
                && window.contentView != nil
                && window.frame.width > 200
        }
    }

    private static func screenshot(window: NSWindow?) -> CGImage? {
        guard let window else { return nil }
        return CGWindowListCreateImage(
            .null,
            .optionIncludingWindow,
            CGWindowID(window.windowNumber),
            [.boundsIgnoreFraming, .bestResolution]
        )
    }

    private static func writePNG(_ image: CGImage, to url: URL) {
        let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)
        guard let dest else { return }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }
}
