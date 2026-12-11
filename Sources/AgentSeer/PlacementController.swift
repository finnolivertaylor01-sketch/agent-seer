import AgentSeerCore
import AppKit

/// Works out where the bubble goes: watches the front app (debounced), its focused
/// window, Accessibility permission and live sessions, then asks `Placer`.
@MainActor
@Observable
final class PlacementController {
    /// Observed. Changes rarely.
    private(set) var mode: PlacementMode = .corner
    /// Observed: which way the stack grows. Changes rarely.
    private(set) var stackDirection: Double = -1
    private(set) var accessibilityGranted = WindowTracker.isTrusted

    /// Not observed: changes every frame during a drag. Read it in `onPlacementChange`.
    @ObservationIgnored private(set) var placement = Placement(mode: .corner, panelFrame: .zero)
    /// Called synchronously whenever `placement` changes. `hop` is true when the bubble
    /// should slide to a different window rather than stick to the current one.
    @ObservationIgnored var onPlacementChange: ((_ hop: Bool) -> Void)?
    /// The front window moved or resized (even if the bubble stays put).
    @ObservationIgnored var onWindowChange: (() -> Void)?
    /// You switched to another app or window: fires at once, before the
    /// (debounced) re-placement.
    @ObservationIgnored var onFrontSwitch: (() -> Void)?
    /// Between switching apps and following the new one.
    @ObservationIgnored private(set) var switchingApp = false
    /// Live sessions running inside the front app (found via the process tree).
    @ObservationIgnored private var hostedSessionIDs: Set<String> = []

    @ObservationIgnored private let windows = WindowTracker()
    @ObservationIgnored private var frontApp: NSRunningApplication? {
        didSet {
            if frontAppID != frontApp?.bundleIdentifier { frontAppID = frontApp?.bundleIdentifier }
            if frontAppName != frontApp?.localizedName { frontAppName = frontApp?.localizedName }
        }
    }
    /// Observed: the app the bubble sits on (its light/dark choice applies).
    private(set) var frontAppID: String?
    private(set) var frontAppName: String?
    /// No window under the bubble (it sits in the screen corner): the desktop.
    private(set) var onDesktop = false

    /// What the style menu applies to here: the desktop, or the front app.
    var styleTarget: (id: String, name: String)? {
        if onDesktop { return (AppModel.desktopStyleID, "Desktop") }
        guard let id = frontAppID, let name = frontAppName else { return nil }
        return (id, name)
    }
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var lastWindowToken = 0
    @ObservationIgnored private var lastPID: pid_t?
    @ObservationIgnored private let model: AppModel

    init(model: AppModel) {
        self.model = model
        windows.onChange = { [weak self] in self?.recompute() }

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.frontAppChanged(app) }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.recompute() }
        }
        // Posted when any app's Accessibility permission changes.
        DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("com.apple.accessibility.api"), object: nil, queue: .main) { [weak self] _ in
            // The trust list updates just after the notification.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                self?.accessibilityChanged()
            }
        }

        frontApp = NSWorkspace.shared.frontmostApplication
        #if DEBUG
        AXProbe.resetIfAsked()
        #endif
        updateHosted()
        windows.track(pid: frontApp?.processIdentifier)
        observeInputs()
        recompute()
    }

    func requestAccessibility() {
        WindowTracker.requestTrust()
    }

    private func accessibilityChanged() {
        accessibilityGranted = WindowTracker.isTrusted
        windows.stop()
        windows.track(pid: frontApp?.processIdentifier)
        recompute()
    }

    private func frontAppChanged(_ app: NSRunningApplication?) {
        // Clicking our own menu bar icon activates us; keep following the previous app.
        guard let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        if app.processIdentifier != frontApp?.processIdentifier {
            switchingApp = true
            onFrontSwitch?()
        }
        debounce?.cancel()
        debounce = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Config.appSwitchDebounceSeconds))
            guard !Task.isCancelled, let self else { return }
            self.switchingApp = false
            self.frontApp = app
            self.updateHosted()
            self.windows.track(pid: app.processIdentifier)
            self.recompute()
        }
    }

    /// Re-place when state or sessions (Claude hosts) change.
    private func observeInputs() {
        withObservationTracking {
            _ = model.displayedState
            _ = model.store.sessions
            _ = model.visibleSlots.count
            _ = model.claudeFocus.lastFocusedSessionID
            _ = model.expanded
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.updateHosted()
                self?.recompute()
                self?.observeInputs()
            }
        }
    }

    /// Walks the process tree, so done on app/session changes, not every frame.
    private func updateHosted() {
        hostedSessionIDs = ClaudeHosts.hostedSessionIDs(in: frontApp, sessions: model.store.sessions)
    }

    /// Hide only the bubbles of sessions the front window is showing (Claude's window
    /// title is the Code session on screen; terminal titles are the session title).
    /// Every other agent's bubble stays visible, even inside Claude.
    #if DEBUG
    @ObservationIgnored private var lastLoggedTitle: String?
    #endif

    private func updateViewed(windowTitle: String?) {
        #if DEBUG
        // Only log titles of apps hosting Claude Code (never other apps' titles).
        if !hostedSessionIDs.isEmpty, windowTitle != lastLoggedTitle {
            lastLoggedTitle = windowTitle
            print("[title]", frontApp?.localizedName ?? "-", "→", windowTitle ?? "nil")
        }
        #endif
        let hosted = model.store.sessions.filter { hostedSessionIDs.contains($0.id) }
        let viewed = ViewedSession.match(windowTitle: windowTitle, hosted: hosted)
            .union(ViewedSession.lastOpened(model.claudeFocus.lastFocusedSessionID, hosted: hosted))
        if viewed != model.viewedSessionIDs {
            model.viewedSessionIDs = viewed
            #if DEBUG
            print("[viewed]", viewed.isEmpty ? "none" : viewed.sorted().joined(separator: ","))
            #endif
        }
    }

    /// The window corner the bubble sits on. Back to bottom right on every
    /// other window (and when you come back to this one).
    private(set) var cornerSpot: WindowCornerSpot = .bottomRight
    /// No room for small bubbles past the screen edge: keep them in the
    /// quarter facing in.
    private(set) var orbitTight = false
    /// Set while a drop or expand/minimise moves it: slide there, don't pop
    /// off and grow back (that's for jumping to another window).
    private var slideNotHop = false
    /// While dragging: how far the bubble has been pulled from its corner.
    private var dragOffset: CGVector?

    /// On a window corner, or a screen corner (full screen), the bubble can be
    /// dragged to another corner.
    var canDrag: Bool { placement.mode == .windowCorner || placement.mode == .corner || placement.mode == .centre }

    /// The card opens towards the window's middle from this corner (always as
    /// from bottom right while expanded, so the card sits round the middle).
    var cardSpot: WindowCornerSpot { placement.mode == .centre ? .bottomRight : cornerSpot }

    /// Every spot a drag can land on, as bubble centres (screen coordinates):
    /// the four corners (of the window, or the screen in full screen) and the
    /// middle of the screen. Also the screen they're on.
    func dragTargets() -> (spots: [CGPoint], screen: NSScreen)? {
        let snap = windows.snapshot
        guard let screen = Self.screen(for: snap.frame) else { return nil }
        var spots: [CGPoint] = WindowCornerSpot.allCases.compactMap { spot in
            let p = place(snap: snap, screen: screen, previous: nil, spot: spot)
            guard p.mode == .windowCorner || p.mode == .corner else { return nil }
            return CGPoint(x: p.panelFrame.midX,
                           y: p.panelFrame.minY + Config.bubbleBottomPadding + GlassConfig.bodyBox.height / 2)
        }
        let area = Self.middleArea(snap: snap, screen: screen, accessibility: accessibilityGranted)
        spots.append(CGPoint(x: area.midX, y: area.midY))
        return (spots, screen)
    }

    /// Which of `dragTargets()` a drop here lands on (same rule as `endDrag`).
    func dropIndex(at point: CGPoint) -> Int {
        let snap = windows.snapshot
        let screen = Self.screen(for: snap.frame)
        let screenArea = Self.usableArea(of: screen, fullScreen: snap.isFullScreen)
        let middle = Self.middleArea(snap: snap, screen: screen, accessibility: accessibilityGranted)
        if hypot(point.x - middle.midX, point.y - middle.midY) <= GlassConfig.centreSnapRadius {
            return WindowCornerSpot.allCases.count
        }
        let useScreen = placement.mode == .corner || (model.expanded && (snap.frame == nil || snap.isFullScreen))
        let area = (useScreen ? screenArea : snap.frame) ?? screenArea
        let spot = WindowCornerSpot.nearest(to: point, in: area)
        return WindowCornerSpot.allCases.firstIndex(of: spot) ?? 0
    }

    /// Expand into the middle of the screen, or minimise back to the corner.
    func toggleExpanded() {
        slideNotHop = true
        defer { slideNotHop = false }
        model.expanded.toggle()
        if !model.expanded { cornerSpot = .bottomRight }
        dragOffset = nil
        recompute()
    }

    /// Move the bubble by this much while dragging.
    func drag(by delta: CGVector) {
        let old = dragOffset ?? .zero
        dragOffset = CGVector(dx: old.dx + delta.dx, dy: old.dy + delta.dy)
        recompute()
    }

    /// Let go: snap to the window corner nearest the mouse.
    func endDrag(at point: CGPoint) {
        slideNotHop = true
        defer { slideNotHop = false }
        dragOffset = nil
        // Dropped near the middle (of the window, or the screen in full screen): expand there.
        let middle = Self.middleArea(snap: windows.snapshot, screen: Self.screen(for: windows.snapshot.frame), accessibility: accessibilityGranted)
        if hypot(point.x - middle.midX, point.y - middle.midY) <= GlassConfig.centreSnapRadius {
            model.expanded = true
            recompute()
            return
        }
        // Dragged out of the middle: back into a corner.
        let wasExpanded = model.expanded
        model.expanded = false
        // Nearest corner of the window, or of the screen when it's in a screen corner.
        let area = placement.mode == .corner || (wasExpanded && (windows.snapshot.frame == nil || windows.snapshot.isFullScreen))
            ? Self.usableArea(of: Self.screen(for: windows.snapshot.frame), fullScreen: windows.snapshot.isFullScreen)
            : windows.snapshot.frame
        if let area { cornerSpot = WindowCornerSpot.nearest(to: point, in: area) }
        recompute()
    }

    func recompute() {
        let snap = windows.snapshot
        updateViewed(windowTitle: snap.title)
        let screen = Self.screen(for: snap.frame)
        let pid = frontApp?.processIdentifier
        let sameWindow = snap.windowToken == lastWindowToken && pid == lastPID
        // The dead zone only applies while it's the same window.
        let previous: PlacementMode? = sameWindow ? placement.mode : nil
        if !sameWindow {
            if lastPID != nil { onFrontSwitch?() }
            // Another window (or back to this one): bottom right again.
            cornerSpot = .bottomRight
            dragOffset = nil
        }

        var result = place(snap: snap, screen: screen, previous: previous)

        // Expanded: the card sits in the middle of the screen.
        if model.expanded, result.mode != .hidden {
            result = centred(on: Self.middleArea(snap: snap, screen: screen, accessibility: accessibilityGranted))
        }

        if let nudge = dragOffset, result.mode == .windowCorner || result.mode == .corner || result.mode == .centre {
            result.panelFrame = result.panelFrame.offsetBy(dx: nudge.dx, dy: nudge.dy)
        }

        // Would the small bubbles' arc run off the screen's top or bottom?
        if let screen = screen?.visibleFrame {
            let cy = result.panelFrame.minY + Config.bubbleBottomPadding + GlassConfig.bodyBox.height / 2
            let reach = GlassConfig.smallOrbitRadius + GlassConfig.smallRadius
            let tight = result.mode == .corner
                || (cornerSpot.isBottom ? cy - reach < screen.minY : cy + reach > screen.maxY)
            if tight != orbitTight { orbitTight = tight }
        }

        lastWindowToken = snap.windowToken
        lastPID = pid
        // Without Accessibility it always sits in the corner: no telling then.
        // Full screen also sits in the corner, but over an app: only with no
        // window at all is it the desktop.
        let desktop = result.mode == .corner && accessibilityGranted && snap.frame == nil && !snap.isFullScreen
        if desktop != onDesktop { onDesktop = desktop }
        guard result != placement else { onWindowChange?(); return }
        // Another window, or the same one going full screen or back: pop and grow
        // on the new spot rather than slide.
        // (Open in the middle: no pop, it just moves to the new window's middle.)
        let jumped = !slideNotHop && !model.expanded && (!sameWindow || result.mode != placement.mode)
        placement = result
        if mode != result.mode { mode = result.mode }
        if stackDirection != result.stackDirection { stackDirection = result.stackDirection }
        onPlacementChange?(jumped)
        #if DEBUG
        let f = result.panelFrame
        print(String(format: "%.3f", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1000)), "[placement] \(result.mode) hop=\(jumped) app=\(frontApp?.localizedName ?? "-") panel=(\(Int(f.minX)),\(Int(f.minY))) window=\(snap.frame.map { "(\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height)))" } ?? "none")")
        #endif
    }

    private func place(snap: WindowTracker.Snapshot, screen: NSScreen?, previous: PlacementMode?, spot: WindowCornerSpot? = nil) -> Placement {
        // The pill's bottom dips into the window by `edgeInset`.
        let pillGap = (GlassConfig.bodyBox.height - GlassConfig.pillSize.height) / 2
        return Placer.place(PlacementInput(
            screen: Self.usableArea(of: screen, fullScreen: snap.isFullScreen),
            window: snap.frame,
            windowIsFullScreen: snap.isFullScreen,
            // Nothing left to show here (e.g. in Claude, viewing your only agent).
            hideForClaude: model.visibleSlots.isEmpty,
            accessibilityGranted: accessibilityGranted,
            bubbleSize: GlassConfig.bodyBox,
            edgeOverlap: pillGap + GlassConfig.edgeInset,
            previousMode: previous,
            style: .windowBottomRight,
            cornerSpot: spot ?? cornerSpot
        ))
    }

    /// Expanded: places the bubble so its open card is centred on the screen.
    /// The card reaches left and up from the bubble's round end.
    private func centred(on area: CGRect) -> Placement {
        let r = GlassConfig.radius
        let label = model.hoverLabel(forBubble: BubblesView.bigID, style: .twoLines)
        let stretch = label?.stretch(radius: r) ?? 0
        let lift = label?.lift(radius: r) ?? 0
        let cx = area.midX + stretch / 2, cy = area.midY - lift / 2
        let cell = CGRect(x: cx - Config.panelSize / 2,
                          y: cy - GlassConfig.bodyBox.height / 2 - Config.bubbleBottomPadding,
                          width: Config.panelSize, height: Config.panelSize)
        return Placement(mode: .centre, panelFrame: cell, stackDirection: -1)
    }

    /// Where the bubble may go. Normally the visible frame (no menu bar or Dock).
    /// In full screen the menu bar is hidden but the visible frame still leaves
    /// room for it, which put the top corners further in than the bottom ones:
    /// use the whole screen there, less only the camera notch, so all four
    /// corners sit the same distance from the edges.
    /// What "the middle" is when expanded: the window you're on, or the screen
    /// in full screen (or with no window). Only the window's part that's on
    /// screen counts, so the card stays visible.
    private static func middleArea(snap: WindowTracker.Snapshot, screen: NSScreen?, accessibility: Bool) -> CGRect {
        let screenArea = usableArea(of: screen, fullScreen: snap.isFullScreen)
        guard accessibility, !snap.isFullScreen, let window = snap.frame else { return screenArea }
        let visible = window.intersection(screenArea)
        return visible.isNull || visible.isEmpty ? screenArea : visible
    }

    private static func usableArea(of screen: NSScreen?, fullScreen: Bool) -> CGRect {
        guard let screen else { return .zero }
        guard fullScreen else { return screen.visibleFrame }
        var area = screen.frame
        area.size.height -= screen.safeAreaInsets.top
        // The menu bar slid down over the top: make room under it (where it
        // doesn't already sit in the notch's strip).
        if menuBarDown {
            // The menu bar and, under it, the window's title bar slid down.
            area.size.height -= max(NSStatusBar.system.thickness - screen.safeAreaInsets.top, 0) + GlassConfig.fullScreenTitleBarHeight
        }
        return area
    }

    /// The front window's frame (AppKit coordinates) and whether it's full screen.
    var frontWindow: (frame: CGRect?, fullScreen: Bool) { (windows.snapshot.frame, windows.snapshot.isFullScreen) }

    /// Full screen: the menu bar has slid down (the mouse went to the top edge).
    private static var menuBarDown = false
    var menuBarIsDown: Bool { Self.menuBarDown }
    /// On this screen, its very top row included (where the mouse goes to
    /// bring the menu bar down; a plain `contains` leaves that row out).
    private static func onScreen(_ mouse: CGPoint, _ screen: NSScreen) -> Bool {
        let f = screen.frame
        return mouse.x >= f.minX && mouse.x <= f.maxX && mouse.y >= f.minY && mouse.y <= f.maxY
    }
    /// How far down from the screen's top the slid-down bars reach.
    private static func barsDepth(_ screen: NSScreen) -> Double {
        max(NSStatusBar.system.thickness, screen.safeAreaInsets.top) + GlassConfig.fullScreenTitleBarHeight
    }

    /// Mouse moved: in full screen, the menu bar shows while the mouse is at the
    /// top edge or on the bar, and hides once it leaves. Returns true if that
    /// changed where the bubble goes (it's already been recomputed).
    func wouldMoveForMenuBar(mouse: CGPoint) -> Bool {
        let snap = windows.snapshot
        guard snap.isFullScreen, !model.expanded, let screen = Self.screen(for: snap.frame), Self.onScreen(mouse, screen)
        else { return Self.menuBarDown }
        let top = screen.frame.maxY
        let down = Self.menuBarDown
            ? mouse.y >= top - Self.barsDepth(screen) - GlassConfig.menuBarSlack
            : mouse.y >= top - 1
        return down != Self.menuBarDown
    }

    @discardableResult
    func menuBar(mouse: CGPoint) -> Bool {
        let snap = windows.snapshot
        guard snap.isFullScreen, !model.expanded, let screen = Self.screen(for: snap.frame),
              Self.onScreen(mouse, screen) || Self.menuBarDown
        else {
            if Self.menuBarDown { Self.menuBarDown = false; slide(); return true }
            return false
        }
        let top = screen.frame.maxY
        let down = Self.menuBarDown
            ? mouse.y >= top - Self.barsDepth(screen) - GlassConfig.menuBarSlack
            : mouse.y >= top - 1
        guard down != Self.menuBarDown else { return false }
        Self.menuBarDown = down
        ClaudeWebWatcher.log("full screen bars \(down ? "down" : "up")")
        slide()
        return true
    }

    private func slide() {
        slideNotHop = true
        defer { slideNotHop = false }
        recompute()
    }

    /// The screen showing most of the window; else the main screen.
    private static func screen(for window: CGRect?) -> NSScreen? {
        guard let window else { return NSScreen.main }
        let best = NSScreen.screens.max {
            $0.frame.intersection(window).area < $1.frame.intersection(window).area
        }
        return (best?.frame.intersects(window) == true) ? best : NSScreen.main
    }
}

private extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
}

/// Which live Claude Code sessions run inside an app (Claude, Terminal, Ghostty,
/// ...): those with the app among their ancestor processes.
enum ClaudeHosts {
    static func hostedSessionIDs(in app: NSRunningApplication?, sessions: [Session]) -> Set<String> {
        guard let app else { return [] }
        let target = app.processIdentifier
        return Set(sessions.filter { session in
            guard let pid = session.pid else { return false }
            return ancestors(of: pid).contains(target)
        }.map(\.id))
    }

    static func ancestors(of pid: pid_t) -> [pid_t] {
        var chain: [pid_t] = []
        var current = pid
        while current > 1, chain.count < 64, let parent = parentPID(of: current) {
            chain.append(parent)
            current = parent
        }
        return chain
    }

    private static func parentPID(of pid: pid_t) -> pid_t? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }
}
