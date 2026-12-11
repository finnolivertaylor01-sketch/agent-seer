/// One bubble on screen.
public struct BubbleSlot: Equatable, Sendable, Identifiable {
    /// Identity for animation. Stays the same when the "no agents" bubble turns into
    /// the first agent's bubble (and back), so it changes rather than being replaced.
    public let displayID: String
    /// nil for the "no agents" bubble.
    public let sessionID: String?
    public let state: AgentState
    /// Unix time the state began, for escalation. nil if unknown.
    public let stateSince: Double?

    public var id: String { displayID }

    public init(displayID: String, sessionID: String?, state: AgentState, stateSince: Double? = nil) {
        self.displayID = displayID
        self.sessionID = sessionID
        self.state = state
        self.stateSince = stateSince
    }

    /// Finished and error bubbles can be clicked away. Working and waving can't,
    /// so you can't hide something that's waiting on you.
    public var isDismissible: Bool {
        sessionID != nil && (state == .finished || state == .error)
    }
}

/// Decides which bubbles are on screen, in a stable order. Pure, keeps memory
/// between updates (arrival order, dismissals, identities).
public struct Roster: Equatable, Sendable {
    /// Session ids in the order they arrived. Bubbles keep their place in the stack.
    private(set) var order: [String] = []
    /// Dismissed sessions, and the state they were dismissed in. A bubble comes back
    /// when its session's state changes.
    public private(set) var dismissed: [String: AgentState] = [:]
    /// Session id -> display id, for sessions that took over the empty bubble's identity.
    private(set) var aliases: [String: String] = [:]
    /// Display id of the "no agents" bubble.
    private(set) var homeID = "home"
    private var homeCounter = 0

    public private(set) var slots: [BubbleSlot] = []
    /// Sessions that are running but not shown (over the cap). Most urgent first.
    public private(set) var overflow: [String] = []

    /// Most bubbles shown at once.
    let maxVisible: Int

    public init(maxVisible: Int = Config.maxVisibleBubbles) {
        self.maxVisible = maxVisible
        slots = [BubbleSlot(displayID: homeID, sessionID: nil, state: .idle)]
    }

    /// Hide a finished or error bubble until its state changes.
    public mutating func dismiss(sessionID: String, sessions: [Session]) {
        guard let session = sessions.first(where: { $0.id == sessionID }),
              session.state == .finished || session.state == .error
        else { return }
        dismissed[sessionID] = session.state
        update(sessions: sessions)
    }

    /// Stop tracking a run (its row's ×), whatever its state, until that state
    /// changes: a working run you don't care about comes back when it finishes.
    public mutating func clear(sessionID: String, sessions: [Session]) {
        guard let session = sessions.first(where: { $0.id == sessionID }), session.state != .idle else { return }
        dismissed[sessionID] = session.state
        update(sessions: sessions)
    }

    /// Back from "Past runs" to the bubble, as it is (e.g. dismissed by
    /// accident: kept as a reminder).
    public mutating func restore(sessionID: String, sessions: [Session]) {
        guard dismissed.removeValue(forKey: sessionID) != nil else { return }
        update(sessions: sessions)
    }

    public mutating func update(sessions: [Session]) {
        let byID = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        // Forget dismissals once the state moves on, and sessions that are gone.
        dismissed = dismissed.filter { id, state in byID[id]?.state == state }
        aliases = aliases.filter { byID[$0.key] != nil }

        // Stable arrival order.
        order.removeAll { byID[$0] == nil }
        // Each session once, even if two sources report it.
        let newcomers = byID.values
            .filter { !order.contains($0.id) }
            .sorted { ($0.lastEventTime ?? 0, $0.id) < ($1.lastEventTime ?? 0, $1.id) }
        order += newcomers.map(\.id)

        // Idle isn't a run (a session opened, nothing asked yet): no bubble.
        // Idle shows only as the empty bubble, when nothing else is going on.
        var candidates = order.filter { dismissed[$0] == nil && byID[$0]?.state != .idle }
        if candidates.count > maxVisible {
            // Over the cap: show the most urgent, keep the rest in the menu.
            let ranked = candidates.enumerated().sorted { a, b in
                let pa = byID[a.element]!.state.priority, pb = byID[b.element]!.state.priority
                return pa != pb ? pa > pb : a.offset < b.offset
            }.map(\.element)
            let shown = Set(ranked.prefix(maxVisible))
            overflow = ranked.filter { !shown.contains($0) }
            candidates = candidates.filter(shown.contains)
        } else {
            overflow = []
        }

        let previous = slots
        if candidates.isEmpty {
            // Back to the empty bubble. It takes over the last bubble's identity, so
            // that bubble turns into it rather than vanishing.
            if let first = previous.first, first.sessionID != nil {
                homeID = first.displayID
            }
            slots = [BubbleSlot(displayID: homeID, sessionID: nil, state: .idle)]
            return
        }

        // From the empty bubble to agents: the empty bubble becomes the first agent's.
        if previous.count == 1, previous[0].sessionID == nil, aliases[candidates[0]] == nil {
            aliases[candidates[0]] = previous[0].displayID
            homeCounter += 1
            homeID = "home-\(homeCounter)"
        }

        slots = candidates.map { id in
            BubbleSlot(displayID: aliases[id] ?? id, sessionID: id, state: byID[id]!.state, stateSince: byID[id]!.stateSince)
        }
    }
}
