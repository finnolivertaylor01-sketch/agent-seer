import AppKit

/// The menu bar icon: the app icon's bubble as a template image (black and
/// clear, so macOS tints it for a light or dark menu bar).
enum SeerMenuIcon {
    /// What the icon setting stores for it (it isn't an SF Symbol).
    static let name = "seer"

    static let image: NSImage = {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { _ in
            let ink = NSColor.black
            // The bubble: a soft body inside a clear rim.
            let body = NSRect(x: 1.75, y: 1.75, width: 14.5, height: 14.5)
            ink.withAlphaComponent(0.28).setFill()
            NSBezierPath(ovalIn: body).fill()
            let rim = NSBezierPath(ovalIn: body)
            rim.lineWidth = 1.5
            ink.setStroke()
            rim.stroke()
            // Its shine, top left, as on the app icon.
            ink.setFill()
            NSBezierPath(ovalIn: NSRect(x: 4.6, y: 4.6, width: 4.2, height: 3.4)).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Agent Seer"
        return image
    }()
}
