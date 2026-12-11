import AgentSeerCore
import AppKit
import SwiftUI

/// The menu bar menu a user would see: open all agents, a few settings, the
/// per-app styles, privacy, setup and quit. The dev menu next to it has the rest.
struct UserMenu: View {
    let model: AppModel

    static let iconKey = "userMenuIcon"
    static let defaultIcon = SeerMenuIcon.name
    /// "Status" isn't a symbol: the icon changes with the most urgent run.
    static let statusIcon = "status"

    /// Icons to try in the menu bar (picked in the dev menu).
    static let iconOptions: [(name: String, symbol: String)] = [
        ("Seer (app icon)", SeerMenuIcon.name),
        ("Bubble", "circle.circle"),
        ("Filled bubble", "circle.inset.filled"),
        ("Dotted ring", "circle.dotted"),
        ("Sparkles", "sparkles"),
        ("Hexagon grid", "circle.hexagongrid"),
        ("Stack", "square.stack.3d.up"),
        ("Pulse", "waveform.path.ecg"),
        ("Hand", "hand.raised"),
        ("Changes with status", statusIcon),
    ]

    /// The symbol to show: the chosen one, or one for the most urgent run.
    static func icon(_ chosen: String, state: AgentState) -> String {
        guard chosen == statusIcon else { return chosen }
        switch state {
        case .needsInput: return "exclamationmark.circle.fill"
        case .error: return "xmark.circle"
        case .working: return "circle.dotted"
        case .finished: return "checkmark.circle"
        case .idle: return "circle"
        }
    }

    var body: some View {
        Button(model.expanded ? "Hide All Agents" : "See All Agents") {
            model.placer?.toggleExpanded()
        }
        Toggle("Show bubble", isOn: Binding(get: { model.bubbleVisible }, set: { model.bubbleVisible = $0 }))
        Toggle("Open at login", isOn: Binding(get: { LoginItem.isOn }, set: { LoginItem.set($0) }))
        Divider()
        // Apps with their own theme (Figma dark on a light Mac): one style
        // picker per app set up, plus the app you're on.
        Menu("App style customization") {
            ForEach(styleApps, id: \.id) { app in
                Picker(app.name, selection: Binding(get: { model.style(for: app.id) }, set: { model.setStyle($0, for: app.id) })) {
                    ForEach(AppStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            if styleApps.isEmpty {
                Text("Right-click the Seer over an app to set its style")
            }
        }
        Divider()
        Button("Privacy and security…") { HelpNote.show() }
        Button("Set up Agent Seer…") { AppDelegate.shared?.onboarding.show(model: model) }
        Button("Quit Agent Seer") { NSApp.terminate(nil) }
    }

    /// Apps with a custom style, and the one you're on (to add it).
    private var styleApps: [(id: String, name: String)] {
        var apps = model.appStyles.keys.map { ($0, AppModel.styleTargetName($0)) }
        if let here = model.placer?.styleTarget, !apps.contains(where: { $0.0 == here.id }) {
            apps.append((here.id, here.name))
        }
        return apps.map { (id: $0.0, name: $0.1) }.sorted { $0.name < $1.name }
    }
}
