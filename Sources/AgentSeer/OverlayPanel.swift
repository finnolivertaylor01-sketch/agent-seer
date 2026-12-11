import AgentSeerCore
import AppKit
import SwiftUI

/// Borderless, transparent panel that floats over everything, full-screen apps included.
final class OverlayPanel: NSPanel {
    init(size: CGFloat) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: size, height: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        // Clicks pass through, except over a bubble that can be clicked away
        // (OverlayController switches this as the mouse moves).
        ignoresMouseEvents = true
        acceptsMouseMovedEvents = true
    }

    // The panel is never the active window (it must not take focus), and macOS
    // draws glass in inactive windows without its tint. AppKit asks these
    // private methods whether to use the active look; always say yes. If a
    // future macOS stops asking, the pills just lose their colour.
    @objc func _hasActiveAppearance() -> Bool { true }
    @objc func _hasActiveAppearanceIgnoringKeyFocus() -> Bool { true }
    @objc func _hasKeyAppearance() -> Bool { true }

    /// Left button down, dragged and up, with the mouse location (screen
    /// coordinates). Handled here rather than by SwiftUI gestures, which don't
    /// reliably get clicks in a panel that never becomes key.
    var onMouseDown: ((CGPoint) -> Void)?
    var onMouseDragged: ((CGPoint) -> Void)?
    var onMouseUp: ((CGPoint) -> Void)?
    var onRightMouseDown: ((CGPoint) -> Void)?

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown: onMouseDown?(NSEvent.mouseLocation)
        case .leftMouseDragged: onMouseDragged?(NSEvent.mouseLocation)
        case .leftMouseUp: onMouseUp?(NSEvent.mouseLocation)
        case .rightMouseDown where onRightMouseDown != nil: onRightMouseDown?(NSEvent.mouseLocation)
        default: super.sendEvent(event)
        }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    // Allow placement partly over the menu bar area etc. without AppKit nudging it.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Lets the first click on a bubble count even though the panel never activates.
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Owns the bubbles' panel and moves it where `PlacementController` says.
