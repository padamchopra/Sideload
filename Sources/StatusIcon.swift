import AppKit

enum StatusIcon {
    static func image(running: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.black.set()

            let body = NSRect(x: 5.2, y: 1.4, width: 7.6, height: 15.2)
            let outline = NSBezierPath(roundedRect: body, xRadius: 1.85, yRadius: 1.85)
            outline.lineWidth = 1.4
            outline.stroke()

            let speaker = NSRect(x: 7.6, y: 14.35, width: 2.8, height: 0.85)
            NSBezierPath(roundedRect: speaker, xRadius: 0.4, yRadius: 0.4).fill()

            if running {
                let screen = NSRect(x: 6.55, y: 3.3, width: 4.9, height: 10.2)
                NSBezierPath(roundedRect: screen, xRadius: 0.55, yRadius: 0.55).fill()
            }

            return true
        }
        image.isTemplate = true
        return image
    }
}
