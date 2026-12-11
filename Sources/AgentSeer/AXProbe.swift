#if DEBUG
import AppKit
import ApplicationServices

/// Debug only, one-off: undoes the accessibility switches the earlier probe turned
/// on in Claude (they also reset when Claude restarts).
@MainActor
enum AXProbe {
    static func resetIfAsked() {
        guard ProcessInfo.processInfo.environment["AGENTSEER_AXRESET"] != nil,
              let claude = NSRunningApplication.runningApplications(withBundleIdentifier: "com.anthropic.claudefordesktop").first
        else { return }
        let app = AXUIElementCreateApplication(claude.processIdentifier)
        let a = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanFalse)
        let b = AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse)
        print("[ax] reset manual:", a.rawValue, "enhanced:", b.rawValue)
    }
}
#endif
