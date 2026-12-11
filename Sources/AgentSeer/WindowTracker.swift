import AgentSeerCore
import AppKit
import ApplicationServices
import QuartzCore

/// Private but long-stable API (used by most window managers): the window server
/// id of an AX window, so its live frame can be read from the window server.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

/// Follows the focused window of one app: its frame (AppKit coordinates),
/// whether it's full screen, and moves/resizes.
///
/// Sources, fastest first:
/// 1. During a title-bar drag the window moves exactly with the mouse, so the
///    frame is predicted from the mouse every display frame (no lag).
/// 2. Otherwise, while anything is moving, the window server's frame is read
///    every display frame (current even when the app's own record lags).
/// 3. The Accessibility API finds the window, full screen and minimised state,
///    and is the fallback for the frame.
@MainActor
final class WindowTracker: NSObject {
    struct Snapshot: Equatable {
        var frame: CGRect?
        var isFullScreen = false
        /// Window title (e.g. Claude shows the Code session's title).
        var title: String?
        /// Changes when the focused window is a different window.
        var windowToken = 0
        /// The window server's id for the window: stable while the window exists.
        var windowID: CGWindowID = 0
    }

    private(set) var snapshot = Snapshot()
    var onChange: (() -> Void)?

    private var pid: pid_t?
    private var observer: AXObserver?
    private var app: AXUIElement?
    private var window: AXUIElement?
    private var windowCounter = 0
    private var windowID: CGWindowID = 0
    private var isMinimized = false
    private var displayLink: CADisplayLink?
    private var stillFrames = 0
    private var mouseMonitor: Any?

    /// A mouse press that may turn into a window drag.
    private struct Press {
        var startMouse: CGPoint
        var startFrame: CGRect
        /// The window is moving with the mouse: predict from the mouse.
        var engaged = false
        /// Frames in a row where the window server disagrees with the prediction.
        var mismatches = 0
    }
    private var press: Press?

    override init() {
        super.init()
        // Global monitors need the Accessibility permission, which we need anyway.
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            let type = event.type
            MainActor.assumeIsolated { self?.mouse(type) }
        }
    }

    private func mouse(_ type: NSEvent.EventType) {
        switch type {
        case .leftMouseDown:
            guard window != nil, let frame = serverFrame() ?? snapshot.frame else { return }
            press = Press(startMouse: NSEvent.mouseLocation, startFrame: frame)
            startFollowing()
        case .leftMouseUp:
            endPress()
        default:
            startFollowing()
        }
    }

    private func endPress() {
        guard press != nil else { return }
        press = nil
        // Snap to the truth (e.g. the window was clamped or tiled on drop).
        readWindow(full: true)
        startFollowing()
    }

    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt that sends the user to Privacy & Security > Accessibility.
    static func requestTrust() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// Opens System Settings at Privacy & Security > Accessibility.
    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Start following `pid`'s focused window. nil stops tracking.
    func track(pid newPID: pid_t?) {
        guard newPID != pid || observer == nil else { refresh(); return }
        stop()
        pid = newPID
        guard let newPID, Self.isTrusted else { refresh(); return }

        let callback: AXObserverCallback = { _, _, notification, refcon in
            guard let refcon else { return }
            let tracker = Unmanaged<WindowTracker>.fromOpaque(refcon).takeUnretainedValue()
            MainActor.assumeIsolated { tracker.handle(notification as String) }
        }
        var created: AXObserver?
        guard AXObserverCreate(newPID, callback, &created) == .success, let created else { refresh(); return }
        observer = created
        app = AXUIElementCreateApplication(newPID)
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .defaultMode)
        for name in [kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification] {
            add(name, to: app)
        }
        refresh()
    }

    func stop() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        observer = nil
        app = nil
        window = nil
        pid = nil
        stopFollowing()
    }

    private func startFollowing() {
        stillFrames = 0
        guard displayLink == nil, window != nil else { return }
        let link = (NSScreen.main ?? NSScreen.screens.first)?.displayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopFollowing() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func tick() {
        let pressed = NSEvent.pressedMouseButtons & 1 != 0
        if !pressed, press != nil { endPress() }  // in case the mouse-up was missed

        if pressed, var current = press {
            let server = serverFrame()
            if !current.engaged, let server, server.size == current.startFrame.size, server.origin != current.startFrame.origin {
                current.engaged = true  // moving, not resizing: it's a drag
                #if DEBUG
                print("[drag] following the mouse")
                #endif
            }
            if current.engaged {
                let predicted = predictedFrame(current)
                // If the window stops following the mouse (clamped, snapped), trust the server.
                if let server, abs(server.minX - predicted.minX) + abs(server.minY - predicted.minY) > Config.dragMismatchPoints {
                    current.mismatches += 1
                } else {
                    current.mismatches = 0
                }
                if current.mismatches >= Config.dragMismatchFrames {
                    current.engaged = false
                    #if DEBUG
                    print("[drag] window stopped following the mouse; using real frame")
                    #endif
                }
            }
            press = current
            if current.engaged {
                publish(frame: predictedFrame(current))
                stillFrames = 0
                return
            }
        }

        if readWindow(full: false) || pressed {
            stillFrames = 0
        } else {
            stillFrames += 1
            if stillFrames >= Config.followStillFrames { stopFollowing() }
        }
    }

    /// Where the window is during a drag: its start frame moved by the mouse,
    /// kept below the menu bar like macOS does.
    private func predictedFrame(_ press: Press) -> CGRect {
        let mouse = NSEvent.mouseLocation
        var frame = press.startFrame.offsetBy(dx: mouse.x - press.startMouse.x, dy: mouse.y - press.startMouse.y)
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        if let top = screen?.visibleFrame.maxY, frame.maxY > top {
            frame.origin.y = top - frame.height
        }
        return frame
    }

    private func handle(_ notification: String) {
        switch notification {
        case kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification, kAXUIElementDestroyedNotification:
            refresh()
        default:
            if press?.engaged != true { readWindow(full: true) }
            startFollowing()
        }
    }

    /// Re-find the focused window and re-subscribe to its moves and resizes.
    func refresh() {
        let focused: AXUIElement? = app.flatMap { Self.attribute($0, kAXFocusedWindowAttribute) }
        if !Self.same(focused, window) {
            for name in Self.windowNotifications { remove(name, from: window) }
            window = focused
            windowID = 0
            if let focused { _ = _AXUIElementGetWindow(focused, &windowID) }
            press = nil
            windowCounter += 1
            for name in Self.windowNotifications { add(name, to: window) }
        }
        readWindow(full: true)
    }

    /// Reads the window's frame. `full` also asks the app (via AX) about full
    /// screen and minimised state; per-frame reads skip that. Returns true if
    /// anything changed.
    @discardableResult
    private func readWindow(full: Bool) -> Bool {
        var next = Snapshot(isFullScreen: snapshot.isFullScreen, title: snapshot.title, windowToken: windowCounter, windowID: windowID)
        if let window {
            if full {
                isMinimized = (Self.attribute(window, kAXMinimizedAttribute) as Bool?) == true
                next.isFullScreen = (Self.attribute(window, "AXFullScreen") as Bool?) == true
                next.title = Self.attribute(window, kAXTitleAttribute)
            }
            if !isMinimized {
                next.frame = serverFrame() ?? axFrame(window)
            }
        }
        if window == nil { next.title = nil }
        if next.frame == nil { next.isFullScreen = false }
        return publish(next)
    }

    @discardableResult
    private func publish(frame: CGRect) -> Bool {
        var next = snapshot
        next.frame = frame
        next.windowToken = windowCounter
        next.windowID = windowID
        return publish(next)
    }

    @discardableResult
    private func publish(_ next: Snapshot) -> Bool {
        guard next != snapshot else { return false }
        snapshot = next
        onChange?()
        return true
    }

    /// The window server's current frame for the window, in AppKit coordinates.
    private func serverFrame() -> CGRect? {
        guard windowID != 0,
              let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[String: Any]],
              let bounds = info.first?[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: bounds)
        else { return nil }
        return Self.appKitRect(rect)
    }

    private func axFrame(_ window: AXUIElement) -> CGRect? {
        guard let position: CGPoint = Self.value(window, kAXPositionAttribute, .cgPoint),
              let size: CGSize = Self.value(window, kAXSizeAttribute, .cgSize)
        else { return nil }
        return Self.appKitRect(CGRect(origin: position, size: size))
    }

    private static let windowNotifications = [
        kAXMovedNotification,
        kAXResizedNotification,
        kAXUIElementDestroyedNotification,
        kAXWindowMiniaturizedNotification,
        kAXWindowDeminiaturizedNotification,
        kAXTitleChangedNotification,
    ]

    private func add(_ name: String, to element: AXUIElement?) {
        guard let observer, let element else { return }
        AXObserverAddNotification(observer, element, name as CFString, Unmanaged.passUnretained(self).toOpaque())
    }

    private func remove(_ name: String, from element: AXUIElement?) {
        guard let observer, let element else { return }
        AXObserverRemoveNotification(observer, element, name as CFString)
    }

    // MARK: AX helpers

    private static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? T
    }

    private static func value<T>(_ element: AXUIElement, _ name: String, _ type: AXValueType) -> T? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXValueGetTypeID()
        else { return nil }
        let axValue = raw as! AXValue
        let pointer = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { pointer.deallocate() }
        return AXValueGetValue(axValue, type, pointer) ? pointer.pointee : nil
    }

    private static func same(_ a: AXUIElement?, _ b: AXUIElement?) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case let (a?, b?): CFEqual(a, b)
        default: false
        }
    }

    /// AX uses a top-left origin on the primary screen; AppKit uses bottom-left.
    static func appKitRect(_ ax: CGRect) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        return CGRect(x: ax.minX, y: primaryHeight - ax.maxY, width: ax.width, height: ax.height)
    }
}
