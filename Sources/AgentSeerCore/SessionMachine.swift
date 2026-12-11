import Foundation

/// One line the hook script writes: which event fired, never what was said.
public struct HookEvent: Codable, Equatable, Sendable {
    /// Unix time in seconds.
    public var t: Double?
    /// Claude Code hook event name, e.g. "PreToolUse".
    public var event: String
    /// Notification type, for Notification events only, e.g. "permission_prompt".
    public var type: String?
    /// Process id of the Claude Code process that ran the hook.
    public var pid: Int32?
    /// Session's working directory.
    public var cwd: String?
    /// Session's title, when the event carries one.
    public var title: String?

    public init(t: Double? = nil, event: String, type: String? = nil, pid: Int32? = nil, cwd: String? = nil, title: String? = nil) {
        self.t = t
        self.event = event
        self.type = type
        self.pid = pid
        self.cwd = cwd
        self.title = title
    }
}

/// One agent = one Claude Code session.
public struct Session: Equatable, Sendable, Identifiable {
    public let id: String
    public var state: AgentState = .idle
    /// True once SessionEnd arrives. The bubble should leave.
    public var ended = false
    public var cwd: String?
    public var pid: Int32?
    public var lastEventTime: Double?
    /// Unix time the current state began (nil if the events carry no times).
    public var stateSince: Double?
    /// Title shown in Claude's window and in terminal titles, e.g. "agent build".
    public var title: String?
    /// Unix time the current run began (your last prompt), and when it stopped
    /// (finished or failed). nil = not known / still going.
    public var runStartedAt: Double?
    public var runEndedAt: Double?

    public init(id: String) {
        self.id = id
    }

    /// Last path component of the working directory, for the menu list.
    public var folderName: String {
        guard let cwd, !cwd.isEmpty else { return "Session \(id.prefix(6))" }
        return URL(fileURLWithPath: cwd).lastPathComponent
    }
}

/// Turns hook events into a session state. Pure: no files, no clocks.
public enum SessionMachine {
    /// Notification types that mean "Claude is blocked on me".
    public static let needsInputNotifications: Set<String> = [
        "permission_prompt",
        "elicitation_dialog",
        "elicitation_url_dialog",
        "agent_needs_input",
    ]

    /// The hook events the installer registers. Anything else is ignored.
    public static let handledEvents: [String] = [
        "SessionStart",
        "UserPromptSubmit",
        "PreToolUse",
        "PostToolUse",
        "PostToolUseFailure",
        "PermissionRequest",
        "Elicitation",
        "Notification",
        "Stop",
        "StopFailure",
        "SessionEnd",
    ]

    public static func apply(_ event: HookEvent, to session: Session) -> Session {
        var s = advance(event, session)
        if s.state != session.state || session.stateSince == nil { s.stateSince = event.t ?? session.stateSince }
        // A prompt starts a run; finishing or failing ends it.
        if event.event == "UserPromptSubmit", let t = event.t {
            s.runStartedAt = t
            s.runEndedAt = nil
        } else if s.state != session.state, s.state == .finished || s.state == .error, s.runEndedAt == nil {
            s.runEndedAt = event.t ?? s.runEndedAt
        }
        return s
    }

    private static func advance(_ event: HookEvent, _ session: Session) -> Session {
        var s = session
        if let pid = event.pid, pid > 1 { s.pid = pid }
        if let cwd = event.cwd, !cwd.isEmpty { s.cwd = cwd }
        if let title = event.title, !title.isEmpty { s.title = title }
        if let t = event.t { s.lastEventTime = t }

        switch event.event {
        case "SessionStart":
            s.ended = false
            s.state = .idle

        case "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure":
            // Tool failures are normal agent work, not an agent error.
            s.ended = false
            s.state = .working

        case "PermissionRequest", "Elicitation":
            s.state = .needsInput

        case "Notification":
            if let type = event.type, needsInputNotifications.contains(type) {
                s.state = .needsInput
            } else if event.type == "idle_prompt", s.state == .working || s.state == .needsInput {
                // Claude is sitting at the prompt but we never saw Stop: the user
                // interrupted it (Stop doesn't fire on Esc). Treat as finished.
                s.state = .finished
            }

        case "Stop":
            s.state = .finished

        case "StopFailure":
            s.state = .error

        case "SessionEnd":
            s.ended = true

        default:
            break
        }
        return s
    }

    public static func replay(id: String, events: [HookEvent]) -> Session {
        events.reduce(Session(id: id)) { apply($1, to: $0) }
    }

    /// Parses the hook's JSON Lines file. Bad lines are skipped.
    public static func parse(jsonl: String) -> [HookEvent] {
        let decoder = JSONDecoder()
        return jsonl.split(whereSeparator: \.isNewline).compactMap { line in
            try? decoder.decode(HookEvent.self, from: Data(line.utf8))
        }
    }
}
