import AgentSeerCore
import AppKit
import SwiftUI

/// First-run setup: what the bubble is, then two permissions (the Claude Code
/// hook, and Accessibility). Shows once on first launch; the menu opens it
/// again. A preview shows it as on a fresh Mac without changing anything.
@MainActor
final class OnboardingWindow {
    static let doneKey = "onboardingShown"
    private var window: NSWindow?

    func showIfFirstLaunch(model: AppModel) {
        guard !UserDefaults.standard.bool(forKey: Self.doneKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.doneKey)
        show(model: model)
    }

    /// `preview`: every step starts undone and its button only ticks it off.
    func show(model: AppModel, preview: Bool = false) {
        window?.close()
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = preview ? "Welcome to Agent Seer (preview)" : "Welcome to Agent Seer"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: OnboardingView(model: model, preview: preview) { [weak window] in
            window?.close()
        })
        window.center()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}

private struct OnboardingView: View {
    let model: AppModel
    let preview: Bool
    let close: () -> Void
    /// Preview only: steps ticked off by their buttons.
    @State private var previewDone: Set<Int> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                GlassPillView(state: .working)
                    .frame(width: 64, height: 56)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Agent Seer").font(.title2.bold())
                    Text("A bubble that shows what your Claude runs are doing, so you know when it's your turn.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            ColourKey()

            Text("Click the bubble to see your runs, and a run to jump to it. Drag the bubble to any corner, or a card's edge to resize it.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)

            // Re-check once a second, so granting a permission shows up here.
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                VStack(alignment: .leading, spacing: 16) {
                    Step(number: 1, title: "Connect Claude Code",
                         detail: "Adds a small hook to ~/.claude/settings.json. It notes only when a run starts, waits or finishes, never your prompts or replies.",
                         done: done(1, real: model.hooksInstalled)) {
                        Button("Connect") { act(1) { model.setHooks(installed: true) } }
                    }
                    if !preview, let error = model.lastError {
                        Text(error).font(.callout).foregroundStyle(.red)
                    }
                    Step(number: 2, title: "Allow Accessibility",
                         detail: "Lets it see your Claude chats and Design runs, and sit on the window you're using. Without it, only Claude Code shows, in the screen corner.",
                         done: done(2, real: AXIsProcessTrusted())) {
                        Button("Open Settings…") { act(2) { WindowTracker.openAccessibilitySettings() } }
                    }
                }
            }

            AppThemesStep(model: model, preview: preview)

            HStack {
                Label("Everything stays on your Mac.", systemImage: "lock")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 440)
    }

    private func done(_ step: Int, real: Bool) -> Bool { preview ? previewDone.contains(step) : real }

    private func act(_ step: Int, _ real: () -> Void) {
        if preview { withAnimation { _ = previewDone.insert(step) } } else { real() }
    }
}

/// Step 3, optional: apps that keep their own theme (Figma dark on a light
/// Mac), so the bubble matches them there. Same as right-clicking it later.
private struct AppThemesStep: View {
    let model: AppModel
    let preview: Bool
    @Environment(\.colorScheme) private var colorScheme
    /// Preview only: apps added (bundle id → name), nothing saved.
    @State private var previewApps: [String: String] = [:]

    /// The style these apps need: the opposite of the Mac's.
    private var style: AppStyle { colorScheme == .dark ? .light : .dark }

    private var chosen: [(id: String, name: String)] {
        let ids = preview ? Array(previewApps.keys) : model.appStyles.filter { $0.value == style.rawValue }.map(\.key)
        return ids.map { ($0, previewApps[$0] ?? Self.name(of: $0)) }.sorted { $0.name < $1.name }
    }

    /// Open apps you could add (not ours, not already added).
    private var running: [NSRunningApplication] {
        let added = Set(chosen.map(\.id))
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier.map { !added.contains($0) && $0 != Bundle.main.bundleIdentifier } == true }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "3.circle")
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Step 3")
            VStack(alignment: .leading, spacing: 6) {
                Text("Apps that stay \(style == .dark ? "dark" : "light")").font(.headline)
                Text("Some apps keep their own theme, like Figma in dark mode. Add them, or your Desktop for a \(style == .dark ? "dark" : "light") wallpaper, so the Seer matches there. You can change this later by right-clicking the Seer.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !chosen.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(chosen, id: \.id) { app in
                            HStack(spacing: 4) {
                                Text(app.name).font(.callout)
                                Button { remove(app.id) } label: { Image(systemName: "xmark").font(.caption2.bold()) }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Remove \(app.name)")
                            }
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(.quaternary))
                        }
                    }
                }
            }
            Spacer(minLength: 8)
            Menu("Add App") {
                if !chosen.contains(where: { $0.id == AppModel.desktopStyleID }) {
                    Button("Desktop") { add(id: AppModel.desktopStyleID, name: "Desktop") }
                    Divider()
                }
                ForEach(running, id: \.processIdentifier) { app in
                    if let id = app.bundleIdentifier { Button(app.localizedName ?? "App") { add(id: id, name: app.localizedName ?? id) } }
                }
            }
            .fixedSize()
        }
    }

    private func add(id: String, name: String) {
        if preview { previewApps[id] = name } else { model.setStyle(style, for: id) }
    }

    private func remove(_ id: String) {
        if preview { previewApps[id] = nil } else { model.setStyle(.auto, for: id) }
    }

    private static func name(of bundleID: String) -> String { AppModel.styleTargetName(bundleID) }
}

/// What the colours mean, in a row.
private struct ColourKey: View {
    private let keys: [(AgentState, String)] = [
        (.working, "Working"), (.needsInput, "Needs you"), (.finished, "Done"), (.error, "Error"),
    ]

    var body: some View {
        HStack(spacing: 16) {
            ForEach(keys, id: \.1) { state, name in
                HStack(spacing: 6) {
                    Circle().fill(GlassPillView.cardColour(state)).frame(width: 8, height: 8)
                    Text(name).font(.callout)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct Step<Action: View>: View {
    let number: Int
    let title: String
    let detail: String
    let done: Bool
    @ViewBuilder let action: () -> Action

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "\(number).circle")
                .font(.title2)
                .foregroundStyle(done ? Color.green : Color.secondary)
                .accessibilityLabel(done ? "Done" : "Step \(number)")
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if !done { action() }
        }
    }
}
