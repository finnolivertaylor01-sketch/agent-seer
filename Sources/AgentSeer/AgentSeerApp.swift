import AgentSeerCore
import AppKit
import SwiftUI

@main
enum Entry {
    static func main() {
        #if DEBUG
        setvbuf(stdout, nil, _IOLBF, 0)  // so debug logs show up live when piped
        #endif
        let args = CommandLine.arguments
        if let command = args.dropFirst().first, let exitCode = runHookCommand(command) {
            exit(exitCode)
        }
        AgentSeerApp.main()
    }

    /// `--install-hooks`, `--uninstall-hooks`, `--hooks-status`. Returns nil if not one of those.
    private static func runHookCommand(_ command: String) -> Int32? {
        do {
            switch command {
            case "--install-hooks":
                try HookInstaller.install()
                print("Installed. Backup: \(HookInstaller.backupURL.path)")
            case "--uninstall-hooks":
                try HookInstaller.uninstall()
                print("Removed. Backup: \(HookInstaller.backupURL.path)")
            case "--hooks-status":
                print(HookInstaller.isInstalled() ? "installed" : "not installed")
            default:
                return nil
            }
            return 0
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            return 1
        }
    }
}

struct AgentSeerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Bindable private var model = AppModel.shared
    @AppStorage(GlassConfig.devMenuKey) private var devMenu = false

    var body: some Scene {
        // What a user would see: a quiet icon, the runs and a few settings.
        MenuBarExtra {
            UserMenu(model: model)
        } label: {
            MenuIcon(model: model)
        }

        // Everything, for trying things out. Only on the developer's Mac:
        // defaults write dev.agenthands.AgentHands devMenu -bool true
        MenuBarExtra("Agent Seer (dev)", systemImage: "wrench.and.screwdriver", isInserted: $devMenu) {
            DevMenu(model: model)
        }
    }
}

/// The menu bar icon: its own view, so only it redraws when the combined
/// state changes (not the whole menu bar on every session update).
private struct MenuIcon: View {
    let model: AppModel
    @AppStorage(UserMenu.iconKey) private var userIcon = UserMenu.defaultIcon
    var body: some View {
        let icon = UserMenu.icon(userIcon, state: AgentGroup.combined(model.visibleSlots.map(\.state)))
        if icon == SeerMenuIcon.name {
            Image(nsImage: SeerMenuIcon.image)
        } else {
            Image(systemName: icon)
        }
    }
}

/// The dev menu's contents: its own view, so session updates don't redraw
/// the menu bar items.
private struct DevMenu: View {
    @Bindable var model: AppModel
    @AppStorage(GlassConfig.gradientPaletteKey) private var paletteIndex = GlassConfig.gradientPalette
    @AppStorage(UserMenu.iconKey) private var userIcon = UserMenu.defaultIcon

    var body: some View {
        Text("Dev version")
        Picker("User menu icon", selection: $userIcon) {
            ForEach(UserMenu.iconOptions, id: \.symbol) { option in
                if option.symbol == SeerMenuIcon.name {
                    Label { Text(option.name) } icon: { Image(nsImage: SeerMenuIcon.image) }.tag(option.symbol)
                } else {
                    Label(option.name, systemImage: option.symbol).tag(option.symbol)
                }
            }
        }
        Divider()
        Section("Agents") {
            if model.allSessions.isEmpty {
                Text(GlassConfig.emptyTitle)
            }
            ForEach(model.allSessions) { session in
                let hidden = model.roster.overflow.contains(session.id) ? "  (no room on screen)" : ""
                Button("\(session.folderName) — \(session.state.menuTitle)\(hidden)") {
                    SessionJumper.jump(to: session, desktopID: model.claudeFocus.desktopIDs[session.id])
                }
            }
        }

        Button(model.hasEveryStateAgents ? "Remove agents in every state" : "Add agents in every state") {
            model.toggleEveryStateAgents()
        }
        Menu("Debug: fake agents") {
            Button("Add fake agent") { model.addFakeAgent() }
            Button("Remove fake agent") { model.removeFakeAgent() }
                .disabled(model.fakeSessions.isEmpty)
            Button("Remove all fake agents") { model.removeAllFakeAgents() }
                .disabled(model.fakeSessions.isEmpty)
            Divider()
            Group {
                ForEach(AgentState.runStates, id: \.self) { state in
                    Button("Set all to \(state.menuTitle)") { model.setFakeAgents(to: state) }
                }
            }
            .disabled(model.fakeSessions.isEmpty)
            if !model.fakeSessions.isEmpty {
                Divider()
                // Each one on its own, for demos.
                ForEach(model.fakeSessions) { session in
                    FakeAgentMenu(model: model, session: session)
                }
            }
        }

        Divider()
        Picker("Preview state", selection: $model.previewState) {
            Text("Live from Claude Code").tag(AgentState?.none)
            ForEach(AgentState.allCases, id: \.self) { state in
                Text(state.menuTitle).tag(AgentState?.some(state))
            }
        }

        Picker("Bubble colour", selection: $paletteIndex) {
            ForEach(Array(GlassConfig.gradientPaletteNames.enumerated()), id: \.offset) { i, name in
                Text(name).tag(i)
            }
        }

        Toggle("Show bubble", isOn: $model.bubbleVisible)
        if let placer = model.placer, !placer.accessibilityGranted {
            Button("Follow windows (needs Accessibility)…") { placer.requestAccessibility() }
        }

        Divider()
        if model.hooksInstalled {
            Button("Remove Claude Code hooks") { model.setHooks(installed: false) }
        } else {
            Button("Install Claude Code hooks") { model.setHooks(installed: true) }
        }
        if let error = model.lastError {
            Text(error)
        }

        Divider()
        Button("Set up Agent Seer…") { AppDelegate.shared?.onboarding.show(model: model) }
        // As a new user sees it: nothing set up yet (changes nothing).
        Button("Preview first-run setup") { AppDelegate.shared?.onboarding.show(model: model, preview: true) }
        Button("Show drag spots on next click") { UserDefaults.standard.removeObject(forKey: GlassConfig.seenMoveSpotsKey) }
        Button("Quit Agent Seer") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

/// One fake agent's settings: status, kind, how long ago, name.
private struct FakeAgentMenu: View {
    let model: AppModel
    let session: Session

    private static let runs: [(String, Double)] = [
        ("5 sec", 5), ("10 sec", 10), ("30 sec", 30), ("1 min", 60), ("2 min", 120), ("5 min", 300),
    ]

    private static let ages: [(String, Double)] = [
        ("Just now", 0), ("5 min ago", 300), ("20 min ago", 1200), ("1 hr ago", 3600),
        ("3 hr ago", 10800), ("1 day ago", 86400), ("3 days ago", 259200),
    ]

    var body: some View {
        let id = session.id
        Menu("\(model.displayName(session)) — \(session.state.menuTitle)") {
            Picker("Status", selection: Binding(get: { session.state }, set: { model.setFake(id, state: $0) })) {
                ForEach(AgentState.runStates, id: \.self) { Text($0.menuTitle).tag($0) }
            }
            Picker("Kind", selection: Binding(get: { model.kind(of: id) }, set: { model.setFake(id, kind: $0) })) {
                ForEach(AgentKind.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) }
            }
            // Demo: works for a while, then ends by itself.
            ForEach([AgentState.finished, .needsInput, .error], id: \.self) { end in
                Menu("Run, then \(end.menuTitle.lowercased())") {
                    ForEach(Self.runs, id: \.1) { run in
                        Button(run.0) { model.runFake(id, for: run.1, then: end) }
                    }
                }
            }
            Menu("Since") {
                ForEach(Self.ages, id: \.1) { age in
                    Button(age.0) { model.setFake(id, age: age.1) }
                }
            }
            Menu("Branch of") {
                Button("None") { model.fakeParents[id] = nil }
                ForEach(model.fakeSessions.filter { $0.id != id && model.fakeParents[$0.id] != id }, id: \.id) { other in
                    Button(model.displayName(other)) { model.fakeParents[id] = other.id }
                }
            }
            Button("Rename…") { rename(id) }
            Divider()
            Button("Remove") { model.removeFake(id) }
        }
    }

    private func rename(_ id: String) {
        let alert = NSAlert()
        alert.messageText = "Name this agent"
        alert.informativeText = "Shown on its card. Leave empty for its folder name."
        let field = NSTextField(string: session.title ?? "")
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn {
            model.renameFake(id, to: field.stringValue.trimmingCharacters(in: .whitespaces))
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) static weak var shared: AppDelegate?
    private var overlay: OverlayController?
    let onboarding = OnboardingWindow()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // No Dock icon, even when run outside the .app bundle.
        NSApp.setActivationPolicy(.accessory)
        let model = AppModel.shared
        model.store.start()
        model.claudeFocus.start()
        model.claudeWeb.start()
        model.claudeBanners.onClaudeBanner = { [weak model] texts in model?.claudeWeb.claudeNotified(texts) }
        model.claudeBanners.start()
        // Debug: AGENTSEER_FAKE=3 starts with that many fake agents.
        if let count = Int(ProcessInfo.processInfo.environment["AGENTSEER_FAKE"] ?? "") {
            for _ in 0..<count { model.addFakeAgent() }
            if let raw = ProcessInfo.processInfo.environment["AGENTSEER_FAKE_STATE"], let state = AgentState(rawValue: raw) {
                // AGENTSEER_FAKE_AGE=300 starts them as if in that state for 5 minutes.
                let age = Double(ProcessInfo.processInfo.environment["AGENTSEER_FAKE_AGE"] ?? "") ?? 0
                model.setFakeAgents(to: state, age: age)
            }
        }
        // AGENTSEER_FAKE_STATES=idle,working,... gives each fake agent its own state.
        if let list = ProcessInfo.processInfo.environment["AGENTSEER_FAKE_STATES"] {
            for (i, raw) in list.split(separator: ",").enumerated() where i < model.fakeSessions.count {
                if let state = AgentState(rawValue: String(raw)) { model.fakeSessions[i].state = state }
            }
        }
        #if DEBUG
        // AGENTSEER_REGULAR=1 makes it a normal app, so screen tools can see it.
        if ProcessInfo.processInfo.environment["AGENTSEER_REGULAR"] != nil { NSApp.setActivationPolicy(.regular) }
        #endif
        model.syncRoster()
        let placer = PlacementController(model: model)
        model.placer = placer
        overlay = OverlayController(model: model, placer: placer)
        Self.shared = self
        onboarding.showIfFirstLaunch(model: model)
        LoginItem.turnOnOnFirstLaunch()
    }
}

extension AgentState {
    /// What a run can be. Idle isn't one: it's the bubble with no runs at all.
    static let runStates = allCases.filter { $0 != .idle }

    var menuTitle: String {
        switch self {
        case .idle: "Idle"
        case .working: "Working"
        case .finished: "Finished"
        case .needsInput: "Needs input"
        case .error: "Error"
        }
    }
}

extension PlacementMode {
    var menuTitle: String {
        switch self {
        case .hidden: "hidden (viewing that agent)"
        case .corner: "screen corner"
        case .edgeTop: "window top edge"
        case .edgeBottom: "under window"
        case .windowCorner: "window corner"
        case .centre: "middle of the screen"
        }
    }
}
