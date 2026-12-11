import AgentSeerCore
import AppKit
import ApplicationServices

/// Brings an agent's session to the front: the app it runs in (terminal, editor,
/// Claude) and, when Accessibility is on and the title says which, its window.
@MainActor
enum SessionJumper {
    /// - Returns: false if the session's app couldn't be found.
    @discardableResult
    static func jump(to session: Session, desktopID: String? = nil) -> Bool {
        // A Claude chat or Design run: Claude opens its page from a claude:// link.
        if session.id.hasPrefix(ClaudeWebWatcher.idPrefix + "/"),
           let claude = NSRunningApplication.runningApplications(withBundleIdentifier: claudeBundleID).first,
           let url = URL(string: "claude://" + session.id) {
            claude.activate()
            NSWorkspace.shared.open(url)
            return true
        }
        guard let pid = session.pid, let app = hostApp(of: pid) else { return false }
        // A Code session in the Claude app: ask Claude to open that session
        // (its own link, claude://code/continue?session=local_…).
        if app.bundleIdentifier == claudeBundleID, let desktopID, desktopID.hasPrefix("local_"),
           let url = URL(string: "claude://code/continue?session=\(desktopID)") {
            app.activate()
            NSWorkspace.shared.open(url)
            return true
        }
        if AXIsProcessTrusted() { raiseWindow(of: app, showing: session) }
        app.activate()
        return true
    }

    nonisolated static let claudeBundleID = "com.anthropic.claudefordesktop"

    /// The nearest app with a window (not a shell or helper) the session runs under.
    static func hostApp(of pid: pid_t) -> NSRunningApplication? {
        for ancestor in ClaudeHosts.ancestors(of: pid) {
            if let app = NSRunningApplication(processIdentifier: ancestor), app.activationPolicy == .regular {
                return app
            }
        }
        return nil
    }

    /// Raises the window whose title is the session's title, if exactly one is.
    /// Claude's own windows are all called "Claude", so there this does nothing
    /// and the app simply comes to the front.
    private static func raiseWindow(of app: NSRunningApplication, showing session: Session) {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement]
        else { return }
        let matching = windows.filter { window in
            var title: CFTypeRef?
            AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title)
            return !ViewedSession.match(windowTitle: title as? String, hosted: [session]).isEmpty
        }
        guard matching.count == 1, let window = matching.first else { return }
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    }
}
