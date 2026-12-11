import AppKit

/// The short privacy note, from the menu bar menu.
@MainActor
enum HelpNote {
    static let title = "Privacy and security"
    static let body = """
    Everything happens on your Mac: nothing is sent anywhere and there's no \
    account. Agent Seer only notes each run's name and whether it's working. \
    It never saves or sends your messages, prompts or files.
    """

    static func show() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = body
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Got it")
        alert.runModal()
    }
}
