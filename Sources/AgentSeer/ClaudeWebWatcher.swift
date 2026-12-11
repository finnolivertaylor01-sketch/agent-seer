import AgentSeerCore
import AppKit
import ApplicationServices

/// Claude chats and Claude Design runs, which send no hooks: read from the
/// Claude app's window through Accessibility (the permission Agent Seer
/// already has; no screen recording, nothing over the network).
///
/// What's read, and only this:
/// - the address of the page Claude is showing (chat, Design or Code),
/// - whether that page has a Stop button (a reply is being written),
/// - sidebar links' names and whether Claude marks them "Running".
/// Button labels are compared in memory and dropped; no message text is
/// read, kept or logged.
///
/// Cost: Claude is only looked at while it's running, every few seconds,
/// skipping text and other leaves; faster only while a run is working.
@MainActor
@Observable
final class ClaudeWebWatcher {
    /// One session per chat or Design run seen working. Ids are "claude.ai" +
    /// the page's path, e.g. "claude.ai/chat/…", which is also how it's opened.
    private(set) var sessions: [Session] = ClaudeWebWatcher.saved() {
        // Kept between launches: a chat left working can't be found again
        // until it's back on screen.
        didSet { Self.save(sessions) }
    }

    private static let savedKey = "claudeWebRuns"
    private struct Saved: Codable {
        var id: String, title: String?, state: AgentState
        var stateSince: Double?, runStartedAt: Double?, runEndedAt: Double?
    }
    private static func save(_ sessions: [Session]) {
        let list = sessions.map { Saved(id: $0.id, title: $0.title, state: $0.state, stateSince: $0.stateSince,
                                        runStartedAt: $0.runStartedAt, runEndedAt: $0.runEndedAt) }
        UserDefaults.standard.set(try? JSONEncoder().encode(list), forKey: savedKey)
    }
    private static func saved() -> [Session] {
        guard let data = UserDefaults.standard.data(forKey: savedKey),
              let list = try? JSONDecoder().decode([Saved].self, from: data) else { return [] }
        let now = Date().timeIntervalSince1970
        return list
            // Finished a day ago or more: let it go.
            .filter { $0.state == .working || now - ($0.stateSince ?? 0) < 24 * 3600 }
            .map { s in
                var session = Session(id: s.id)
                session.title = s.title; session.state = s.state; session.stateSince = s.stateSince
                session.runStartedAt = s.runStartedAt; session.runEndedAt = s.runEndedAt
                session.lastEventTime = s.stateSince
                return session
            }
    }

    /// Checks in a row its page showed no Stop button, per run.
    @ObservationIgnored private var stoppedChecks: [String: Int] = [:]
    /// The run on screen in Claude, while Claude is the front app.
    private(set) var viewedID: String?

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var enabledPID: pid_t?

    nonisolated static let idPrefix = "claude.ai"

    func start() {
        schedule(GlassConfig.claudeWatchIdleSeconds)
        // Switching to Claude, or clicking or typing in it (often a different
        // chat): look again in a moment rather than at the next regular check,
        // so the run you're on breaks out of the bubble promptly.
        activation = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let pid = app?.processIdentifier
            let isClaude = app?.bundleIdentifier == SessionJumper.claudeBundleID
            MainActor.assumeIsolated {
                if isClaude { self?.poke(); return }
                // Left Claude (not for our own menu): no page on screen any more,
                // at once, so its run doesn't dock on the next app's window.
                guard pid != ProcessInfo.processInfo.processIdentifier, self?.viewedID != nil else { return }
                self?.viewedID = nil
            }
        }
        inputMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp, .keyUp]) { [weak self] _ in
            guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == SessionJumper.claudeBundleID else { return }
            MainActor.assumeIsolated { self?.poke() }
        }
    }
    @ObservationIgnored private var activation: NSObjectProtocol?
    @ObservationIgnored private var inputMonitor: Any?
    @ObservationIgnored private var lastPoke: TimeInterval = 0

    /// Check again shortly (at most every `claudeWatchPokeSeconds`).
    private func poke() {
        let now = ProcessInfo.processInfo.systemUptime
        guard !scanning, now - lastPoke >= GlassConfig.claudeWatchPokeSeconds else { return }
        lastPoke = now
        schedule(GlassConfig.claudeWatchPokeDelay)
    }

    private func schedule(_ seconds: Double) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    @ObservationIgnored private var scanning = false
    /// Runs Claude's "finished" notification has ended since the last check.
    @ObservationIgnored private var notifiedDone: Set<String> = []

    private func tick() {
        guard !scanning else { return }
        guard AXIsProcessTrusted(),
              let claude = NSRunningApplication.runningApplications(withBundleIdentifier: SessionJumper.claudeBundleID).first
        else {
            update(working: [], names: [:], page: nil, front: false)
            reschedule()
            return
        }
        let pid = claude.processIdentifier
        if enabledPID != pid {
            // Claude's window content is only in its accessibility tree once asked
            // for. Once per Claude launch; Claude builds it over the next moment.
            // Only if it's off: switching it again makes Claude rebuild its tree.
            let app = AXUIElementCreateApplication(pid)
            var on: CFTypeRef?
            AXUIElementCopyAttributeValue(app, "AXManualAccessibility" as CFString, &on)
            if (on as? Bool) != true {
                AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            }
            enabledPID = pid
            reschedule()
            return
        }
        let front = NSWorkspace.shared.frontmostApplication == claude
        // Claude in the background with no chat or Design run working: nothing
        // to find (a new one only starts while you're in Claude). Don't read it.
        if !front, !sessions.contains(where: { $0.state == .working }) {
            if viewedID != nil { viewedID = nil }
            reschedule()
            return
        }
        // Reading the window waits on Claude: off the main thread, so a slow
        // Claude never stalls the bubble.
        scanning = true
        Task.detached(priority: .utility) {
            let app = AXUIElementCreateApplication(pid)
            // A busy Claude can take seconds to answer: give up on a slow part
            // instead of waiting (the next check tries again).
            AXUIElementSetMessagingTimeout(app, Float(GlassConfig.claudeWatchTimeoutSeconds))
            let scan = Self.scan(app)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.scanning = false
                var working = Set(scan.running)
                if let page = scan.page, scan.stopButton, Self.kind(of: page) != nil { working.insert(page) }
                self.update(working: working, names: scan.names, page: scan.page, front: front, complete: scan.complete && scan.nodes < GlassConfig.claudeWatchNodeBudget)
                Self.log("page=\(scan.page.map { Self.kind(of: $0).map { "\($0)" } ?? "other" } ?? "none") stop=\(scan.stopButton) named=\(scan.pageName != nil) titled=\(scan.pageTitle != nil) winErr=\(scan.windowsError.map(String.init) ?? "-") sidebarRunning=\(scan.running.count) nodes=\(scan.nodes) secs=\(String(format: "%.3f", scan.secs)) | " + self.sessions.map { "\(Self.kind(of: $0.id).map { "\($0)" } ?? "?"):\($0.state)" }.joined(separator: ","))
                self.reschedule()
            }
        }
    }

    private func reschedule() {
        let busy = sessions.contains { $0.state == .working }
        schedule(busy ? GlassConfig.claudeWatchBusySeconds : GlassConfig.claudeWatchIdleSeconds)
    }

    /// Claude posted a notification (its words, read once and dropped). Ends
    /// the working chat or Design run it names; if it names none, and exactly
    /// one is working off screen, that one.
    func claudeNotified(_ texts: [String]) {
        let working = sessions.filter { $0.state == .working }
        let named = working.filter { s in
            guard let title = s.title, title.count > 2 else { return false }
            return texts.contains { $0.localizedCaseInsensitiveContains(title) }
        }
        let codeNamed = AppModel.shared.store.sessions.contains { s in
            guard let title = s.title, title.count > 2 else { return false }
            return texts.contains { $0.localizedCaseInsensitiveContains(title) }
        }
        let offScreen = working.filter { $0.id != lastPage }
        let done = !named.isEmpty ? named : (!codeNamed && offScreen.count == 1 ? offScreen : [])
        Self.log("banner from Claude: matched \(done.count) (named \(named.count), code \(codeNamed))")
        guard !done.isEmpty else { return }
        notifiedDone.formUnion(done.map(\.id))
        update(working: [], names: [:], page: lastPage, front: false, keepOthers: true)
    }

    /// Test only: with AGENTSEER_WEBLOG set, a line per check (kinds and
    /// states, no names or text) appended to that file.
    /// The line is only built when logging is on.
    static func log(_ line: @autoclosure () -> String) {
        guard let path = logPath else { return }
        let text = "\(Date().formatted(date: .omitted, time: .standard)) \(line())\n"
        if let h = FileHandle(forWritingAtPath: path) { h.seekToEndOfFile(); h.write(Data(text.utf8)); try? h.close() }
        else { try? text.write(toFile: path, atomically: true, encoding: .utf8) }
    }

    private static let logPath = ProcessInfo.processInfo.environment["AGENTSEER_WEBLOG"]

    @ObservationIgnored private var lastPage: String?
    @ObservationIgnored private var lastWorking: Set<String> = []

    /// - Parameter keepOthers: a notification: only end the runs it named, keep
    ///   the rest as the last check saw them.
    private func update(working fresh: Set<String>, names: [String: String], page: String?, front: Bool, keepOthers: Bool = false, complete: Bool = false) {
        let working = keepOthers ? lastWorking : fresh
        if !keepOthers { lastPage = page; lastWorking = fresh }
        let now = Date().timeIntervalSince1970
        var next = sessions
        for i in next.indices {
            let id = next[i].id
            if let name = names[id], name != next[i].title {
                next[i].title = name
                next[i].lastEventTime = now
            }
            let done = notifiedDone.contains(id)
            if next[i].state == .working {
                // Left while working: Claude only shows the page you're on, so it
                // stays working until it's seen stopped (back on its page with no
                // Stop button), Claude's notification says so, or it's been far
                // too long.
                // On its page with no Stop button, in several complete checks in a
                // row (one check can miss it: Claude busy, a part timed out).
                let stoppedNow = !working.contains(id) && page == id && complete
                stoppedChecks[id] = stoppedNow ? (stoppedChecks[id] ?? 0) + 1 : 0
                let seenStopped = (stoppedChecks[id] ?? 0) >= GlassConfig.claudeWatchStoppedChecks
                let tooLong = now - (next[i].stateSince ?? now) > GlassConfig.claudeWatchMaxWorkingSeconds
                if done || seenStopped || tooLong {
                    next[i].state = .finished
                    next[i].stateSince = now
                    next[i].runEndedAt = now
                    next[i].lastEventTime = now
                }
            } else if working.contains(id) && !done {
                // You sent it something new.
                next[i].state = .working
                next[i].stateSince = now
                next[i].runStartedAt = now
                next[i].runEndedAt = nil
                next[i].lastEventTime = now
            }
        }
        // A "done" mark lasts only while a stale Stop button might still show.
        // (After a notification, `working` is the last check's list.)
        notifiedDone = notifiedDone.filter(working.contains)
        for id in working where !notifiedDone.contains(id) && !next.contains(where: { $0.id == id }) {
            var s = Session(id: id)
            s.state = .working
            s.stateSince = now
            s.runStartedAt = now
            s.lastEventTime = now
            s.title = names[id] ?? (Self.kind(of: id) == .design ? "Claude Design" : "Claude chat")
            next.append(s)
        }
        if next != sessions { sessions = next }
        // Checked again now: you may have left Claude while it was being read.
        let frontNow = NSWorkspace.shared.frontmostApplication
        let stillFront = frontNow?.bundleIdentifier == SessionJumper.claudeBundleID
            || frontNow?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        let viewed = front && stillFront ? page : nil
        if viewed != viewedID { viewedID = viewed }
    }

    /// Chat or Design, from a run's id or page; nil for Code (hooks cover it)
    /// and pages that aren't runs.
    nonisolated static func kind(of id: String) -> AgentKind? {
        if id.contains("/epitaxy/") || id.contains("/code") { return nil }
        if id.contains("design") { return .design }
        if id.contains("/chat/") || id.contains("/project/") { return .chat }
        return nil
    }

    // MARK: Reading the window

    private struct Scan: Sendable {
        var page: String?
        var stopButton = false
        var running: [String] = []
        var names: [String: String] = [:]
        /// Rename buttons seen: the name, and what it renames (" session", " chat"…).
        var renames: [(name: String, what: String)] = []
        var pageName: String?
        var pageTitle: String?
        var nodes = 0
        var secs = 0.0
        /// Every part of the window answered (none timed out or failed).
        var complete = true
        /// Reading Claude's window list failed with this (test log).
        var windowsError: Int?
    }

    nonisolated private static let attributes = ["AXRole", "AXChildren", "AXDescription", "AXTitle", "AXURL"]
    /// Leaves and text: nothing below them is needed.
    nonisolated private static let skipped: Set<String> = ["AXStaticText", "AXImage", "AXTextArea", "AXTextField"]

    nonisolated private static func scan(_ app: AXUIElement) -> Scan {
        var result = Scan()
        var windows: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows)
        guard err == .success, var windows = windows as? [AXUIElement]
        else { result.complete = false; result.windowsError = Int(err.rawValue); return result }
        // Sometimes Claude lists no windows while one is plainly open: ask for
        // its focused and main windows instead.
        if windows.isEmpty {
            for name in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
                var w: CFTypeRef?
                if AXUIElementCopyAttributeValue(app, name as CFString, &w) == .success, let w,
                   CFGetTypeID(w) == AXUIElementGetTypeID() {
                    windows = [w as! AXUIElement]
                    break
                }
            }
            if windows.isEmpty { result.windowsError = -1 }
        }
        let started = Date()
        var budget = GlassConfig.claudeWatchNodeBudget
        var stack = windows
        while let element = stack.popLast(), budget > 0 {
            budget -= 1
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, attributes as CFArray, [], &values) == .success,
                  let v = values as? [Any], v.count == 5
            else { result.complete = false; continue }
            let role = v[0] as? String ?? ""
            switch role {
            case "AXWebArea":
                if result.page == nil, let url = v[4] as? URL {
                    result.page = id(for: url)
                    // The page's own title (as a browser tab shows it), e.g.
                    // "Name - Claude": there whether or not the sidebar is open.
                    result.pageTitle = (v[3] as? String).map(pageName(fromTitle:)) ?? nil
                }
            case "AXButton":
                let label = v[2] as? String ?? ""
                if label == "Stop" || label == "Stop response" || label == "Stop generating" { result.stopButton = true }
                // Rename buttons ("Name, rename …"): one of them is the page's own.
                if let r = label.range(of: ", rename", options: .backwards) {
                    let name = String(label[..<r.lowerBound])
                    if !name.isEmpty {
                        result.renames.append((name, String(label[r.upperBound...])))
                    }
                }
                continue
            case "AXLink":
                // Sidebar runs: "Name" plus status words, e.g. "Name Running".
                if let url = v[4] as? URL, let title = v[3] as? String, !title.isEmpty {
                    let runID = id(for: url)
                    if kind(of: runID) != nil {
                        result.names[runID] = title
                        let desc = v[2] as? String ?? ""
                        if desc.hasPrefix(title), desc.dropFirst(title.count).contains("Running") {
                            result.running.append(runID)
                        }
                    }
                }
                continue
            default:
                if skipped.contains(role) { continue }
            }
            if let kids = v[1] as? [AXUIElement] { stack.append(contentsOf: kids.reversed()) }
        }
        // The page's name: its sidebar link if that's showing; else the rename
        // button for its kind. Code ("rename session") buttons belong to Code
        // sessions (named from Claude's records), never to a chat or Design page.
        if let page = result.page, kind(of: page) != nil {
            result.pageName = result.names[page]
                ?? result.pageTitle
                ?? result.renames.first { !$0.what.hasPrefix(" session") }?.name
            if let name = result.pageName { result.names[page] = name }
        }
        result.secs = Date().timeIntervalSince(started)
        result.nodes = GlassConfig.claudeWatchNodeBudget - budget
        return result
    }

    /// "Name - Claude" -> "Name"; nil for a bare "Claude" or nothing.
    nonisolated private static func pageName(fromTitle title: String) -> String? {
        var name = title.trimmingCharacters(in: .whitespaces)
        for suffix in [" - Claude", " | Claude", " — Claude", " – Claude"] where name.hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
        }
        return name.isEmpty || name == "Claude" ? nil : name
    }

    nonisolated private static func id(for url: URL) -> String { idPrefix + url.path }
}
