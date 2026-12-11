import AppKit
import ApplicationServices

/// Notices Claude's own notification banners ("Claude finished responding"),
/// through Accessibility (no new permission). Event-driven: macOS tells us
/// when Notification Center shows something; nothing is polled.
///
/// Banners from other apps are passed over: only one from Claude is read,
/// its words handed to `onClaudeBanner` and not kept.
@MainActor
final class ClaudeBanners {
    var onClaudeBanner: (([String]) -> Void)?

    private static let centreBundleID = "com.apple.notificationcenterui"
    private var observer: AXObserver?
    private var observedPID: pid_t?
    private var retry: Timer?
    private var pending = false
    /// Banners already handled (by their words), so one isn't counted twice.
    private var seen: [String: Date] = [:]

    func start() {
        attach()
        // Notification Center restarts now and then: re-attach if it has.
        retry = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.attach() }
        }
    }

    private func attach() {
        guard AXIsProcessTrusted(),
              let centre = NSRunningApplication.runningApplications(withBundleIdentifier: Self.centreBundleID).first,
              centre.processIdentifier != observedPID
        else { return }
        let pid = centre.processIdentifier
        var made: AXObserver?
        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            let me = Unmanaged<ClaudeBanners>.fromOpaque(refcon).takeUnretainedValue()
            MainActor.assumeIsolated { me.changed() }
        }
        guard AXObserverCreate(pid, callback, &made) == .success, let made else { return }
        // Notification Center restarted: stop listening to the old one.
        if let old = observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(old), .defaultMode)
        }
        let app = AXUIElementCreateApplication(pid)
        let me = Unmanaged.passUnretained(self).toOpaque()
        for note in [kAXWindowCreatedNotification, kAXCreatedNotification, kAXLayoutChangedNotification] {
            AXObserverAddNotification(made, app, note as CFString, me)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(made), .defaultMode)
        observer = made
        observedPID = pid
        ClaudeWebWatcher.log("banners: watching Notification Center")
    }

    /// Something appeared: look once things settle (a banner builds in steps).
    private func changed() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            pending = false
            look()
        }
    }

    private func look() {
        guard let pid = observedPID else { return }
        let now = Date()
        seen = seen.filter { now.timeIntervalSince($0.value) < 120 }
        for banner in Self.banners(in: AXUIElementCreateApplication(pid)) {
            let key = banner.joined(separator: "|")
            guard seen[key] == nil else { continue }
            seen[key] = now
            // Its app's name leads (in the description or as the first text).
            let fromClaude = banner.first.map { $0 == "Claude" || $0.hasPrefix("Claude,") } ?? false
            ClaudeWebWatcher.log("banner seen, fromClaude=\(fromClaude), parts=\(banner.count)")
            if fromClaude { onClaudeBanner?(banner) }
        }
    }

    /// Each banner's words: its description first, then its texts, in order.
    private static func banners(in app: AXUIElement) -> [[String]] {
        var out: [[String]] = []
        func attr(_ e: AXUIElement, _ a: String) -> CFTypeRef? {
            var v: CFTypeRef?
            AXUIElementCopyAttributeValue(e, a as CFString, &v)
            return v
        }
        func texts(_ e: AXUIElement, into list: inout [String], budget: inout Int) {
            guard budget > 0 else { return }
            budget -= 1
            if (attr(e, "AXRole") as? String) == "AXStaticText", let v = attr(e, "AXValue") as? String, !v.isEmpty { list.append(v) }
            for kid in attr(e, "AXChildren") as? [AXUIElement] ?? [] { texts(kid, into: &list, budget: &budget) }
        }
        var budget = 400
        func walk(_ e: AXUIElement) {
            guard budget > 0 else { return }
            budget -= 1
            let subrole = attr(e, "AXSubrole") as? String ?? ""
            if subrole.contains("Notification") && subrole != "AXNotificationCenterAlertStack" {
                var list: [String] = []
                if let d = attr(e, "AXDescription") as? String, !d.isEmpty { list.append(d) }
                var inner = 60
                texts(e, into: &list, budget: &inner)
                if !list.isEmpty { out.append(list) }
                return
            }
            for kid in attr(e, "AXChildren") as? [AXUIElement] ?? [] { walk(kid) }
        }
        for window in attr(app, "AXWindows") as? [AXUIElement] ?? [] { walk(window) }
        return out
    }
}
