import AgentSeerCore
import AppKit
import SwiftUI

/// App-wide state.
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    let store = SessionStore()
    /// Which Code session you last opened in the Claude app.
    let claudeFocus = ClaudeFocus()
    /// Claude chats and Design runs, read from Claude's window.
    let claudeWeb = ClaudeWebWatcher()
    /// Claude's "finished" notification banners, which end chat and Design runs.
    let claudeBanners = ClaudeBanners()
    /// Set at launch. Decides corner vs window edge.
    var placer: PlacementController?
    /// Debug override from the menu. nil = live state from Claude Code.
    var previewState: AgentState?
    var bubbleVisible = true
    var hooksInstalled = HookInstaller.isInstalled()
    var lastError: String?
    /// Debug: pretend agents, for trying mitosis and stacking from the menu.
    var fakeSessions: [Session] = []
    /// Test agents made branches of other test agents (child → original).
    var fakeParents: [String: String] = [:]
    /// The clickable bubble under the mouse, if any (hover state).
    var hoveredBubbleID: String? {
        didSet {
            guard hoveredBubbleID != oldValue, notice != nil else { return }
            // A notice under the mouse stays put; once you leave, it goes a
            // moment later.
            if hoveredBubbleID == BubblesView.bigID { noticeTask?.cancel() }
            else if oldValue == BubblesView.bigID { dismissNotice(after: GlassConfig.noticeLeaveSeconds) }
        }
    }
    /// The run row under the mouse in the hover card, if any.
    var hoveredRowID: String?
    /// Expanded: the card is open in the middle of the screen until minimised.
    var expanded = false {
        didSet { if expanded { clearNotice() } }
    }
    /// The width you dragged the open card at the corner to; nil = fits.
    var openWidth: Double? = UserDefaults.standard.object(forKey: GlassConfig.openWidthKey) as? Double {
        didSet {
            guard openWidth != oldValue else { return }
            if let openWidth { UserDefaults.standard.set(openWidth, forKey: GlassConfig.openWidthKey) }
            else { UserDefaults.standard.removeObject(forKey: GlassConfig.openWidthKey) }
        }
    }
    /// The open card's stage: 0 everything, 1 no run times, 2 no names.
    var openLevel: Int = UserDefaults.standard.integer(forKey: GlassConfig.openLevelKey) {
        didSet { if openLevel != oldValue { UserDefaults.standard.set(openLevel, forKey: GlassConfig.openLevelKey) } }
    }
    /// Mid-drag, pushed past a stage that hasn't given yet: how far the card
    /// gives (narrower than it fits). Not saved.
    var openSquash: Double = 0
    /// The width you dragged the expanded card to; nil = fits its contents.
    /// Remembered between launches.
    var expandedWidth: Double? = UserDefaults.standard.object(forKey: GlassConfig.expandedWidthKey) as? Double {
        didSet {
            guard expandedWidth != oldValue else { return }
            if let expandedWidth { UserDefaults.standard.set(expandedWidth, forKey: GlassConfig.expandedWidthKey) }
            else { UserDefaults.standard.removeObject(forKey: GlassConfig.expandedWidthKey) }
        }
    }
    /// Bumped each time the docked run's strip merges back into the bubble.
    var rejoinPulse = 0
    /// The big bubble is being pressed (it dips until let go).
    var pressingBig = false
    /// The bubble whose card is showing: the hovered one, or the big one while
    /// expanded.
    var shownBubbleID: String? {
        expanded || open ? BubblesView.bigID : hoveredBubbleID ?? (notice != nil ? BubblesView.bigID : nil)
    }
    /// A run that just finished, errored or needs you: shown on the bubble for
    /// a moment, like a notification (session id).
    var notice: String?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    /// Each run's state at the last check, to see it change.
    @ObservationIgnored private var lastStates: [String: AgentState] = [:]

    /// Pops the bubble open with a run that just finished, errored or needs
    /// you. Not while you have the card open (you can see it there).
    private func noticeChanges() {
        var changed: String?
        var now: [String: AgentState] = [:]
        for slot in roster.slots {
            guard let id = slot.sessionID else { continue }
            now[id] = slot.state
            let was = lastStates[id]
            if was != nil, was != slot.state, [.finished, .error, .needsInput].contains(slot.state) { changed = id }
            // The badge counts runs, not changes: one that finished, errored or
            // needs you while you weren't looking. Working again, it's off.
            if was != nil, was != slot.state {
                if [.finished, .error, .needsInput].contains(slot.state) { if !open, !expanded { unseenIDs.insert(id) } }
                else { unseenIDs.remove(id) }
            }
        }
        lastStates = now
        // Cleared, opened or gone from the bubble: not waiting on you any more.
        unseenIDs.formIntersection(now.keys)
        if let notice, now[notice] == nil { self.notice = nil }  // it left
        guard let changed, !open, !expanded, previewState == nil else { return }
        notice = changed
        // Under the mouse already: it stays until you leave.
        if hoveredBubbleID == BubblesView.bigID { noticeTask?.cancel() } else { dismissNotice(after: GlassConfig.noticeSeconds) }
    }

    /// Lets the notice go after a while (not if it's under the mouse by then).
    private func dismissNotice(after seconds: Double) {
        let shown = notice
        noticeTask?.cancel()
        noticeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, self.notice == shown, self.hoveredBubbleID != BubblesView.bigID else { return }
            self.notice = nil
        }
    }
    /// Clicked open: the card stays open where the bubble is until clicked again.
    var open = false {
        didSet {
            // Clicked open: the full card takes over from any notice.
            if open { clearNotice() }
        }
    }
    /// Runs that finished, errored or need you since you last opened the card.
    private var unseenIDs: Set<String> = []
    /// The badge: how many of those (never more than there are runs).
    var unseenCount: Int { unseenIDs.count }

    private func clearNotice() {
        unseenIDs = []
        notice = nil
        noticeTask?.cancel()
    }
    /// Which bubbles are on screen. Kept in step with the sessions by `syncRoster`.
    private(set) var roster = Roster()
    @ObservationIgnored private var fakeCounter = 0

    var allSessions: [Session] { store.sessions + claudeWeb.sessions + fakeSessions }
    /// Every session by id, for lookups in loops.
    private var sessionsByID: [String: Session] {
        Dictionary(allSessions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// The run on screen in the front window, if any: while the big bubble's
    /// card is clicked open (not just hovered), its row breaks out and docks on its window. Closed, or
    /// opened into the full centre view, it's back in.
    var dockedRun: BubbleSlot? {
        // Only one run: it stays in (nothing to tell apart). Count real runs
        // only, so the bubble is never left with none.
        let runs = visibleSlots.filter { $0.sessionID != nil }
        guard previewState == nil, GlassConfig.dockEnabled, !expanded, open,
              Set(runs.compactMap(\.sessionID)).count > 1 else { return nil }
        return runs.first { $0.sessionID.map(isViewed) ?? false }
    }

    /// The big bubble's card rows: every run but the docked one.
    private var cardSlots: [BubbleSlot] {
        guard let docked = dockedRun else { return visibleSlots }
        return visibleSlots.filter { $0.id != docked.id }
    }

    /// The run is open in the window you're on (it docks on that window).
    func isViewed(_ sessionID: String) -> Bool {
        // Claude showing a chat or Design page: that's the one you're on (not
        // the Code session Claude last had open).
        if let page = claudeWeb.viewedID {
            if ClaudeWebWatcher.kind(of: page) != nil { return sessionID == page }
            // A Code page: its address ends in Claude's own id for the session.
            if let local = page.split(separator: "/").last, local.hasPrefix("local_") {
                return claudeFocus.desktopIDs[sessionID] == String(local)
            }
        }
        return viewedSessionIDs.contains(sessionID)
    }

    /// The style menu's key for the bare desktop (no window under the bubble).
    static let desktopStyleID = "desktop"

    /// "Figma", "Desktop": the name for a style setting's app.
    static func styleTargetName(_ id: String) -> String {
        if id == desktopStyleID { return "Desktop" }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return id }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    /// Sessions the front window is showing (e.g. the Code session open in Claude).
    var viewedSessionIDs: Set<String> = []

    /// Light or dark per app, for apps with their own theme (Figma dark on a
    /// light Mac). Apps not listed match the Mac. Kept between launches.
    var appStyles: [String: String] = UserDefaults.standard.dictionary(forKey: GlassConfig.appStylesKey) as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(appStyles, forKey: GlassConfig.appStylesKey) }
    }

    func style(for bundleID: String?) -> AppStyle {
        bundleID.flatMap { appStyles[$0] }.flatMap(AppStyle.init(rawValue:)) ?? .auto
    }

    func setStyle(_ style: AppStyle, for bundleID: String) {
        appStyles[bundleID] = style == .auto ? nil : style.rawValue
    }

    /// Runs pinned to the top of the list (session ids). Kept between launches.
    var pinnedIDs: Set<String> = Set(UserDefaults.standard.stringArray(forKey: GlassConfig.pinnedRunsKey) ?? []) {
        didSet { UserDefaults.standard.set(Array(pinnedIDs), forKey: GlassConfig.pinnedRunsKey) }
    }
    /// Past runs removed from history: session id -> the state time it was
    /// removed at. It comes back if it runs and finishes again.
    var forgotten: [String: Double] = [:]

    /// The bubbles to draw, first (anchor) bubble first.
    var visibleSlots: [BubbleSlot] {
        guard let previewState else {
            // Every run shows, even the one open in the front window: its row in
            // the hover card is tagged instead (see `viewedSessionIDs`).
            return roster.slots
        }
        // Preview: one bubble in the chosen state.
        return [BubbleSlot(displayID: roster.slots.first?.displayID ?? "home", sessionID: "preview", state: previewState)]  // not the grey no-agents bubble
    }

    /// What a bubble says when hovered: the run's name and its status.
    func hoverLabel(for slot: BubbleSlot, style: HoverTextStyle, small: Bool = false) -> HoverLabel {
        let status = slot.state.menuTitle
        guard let id = slot.sessionID else { return HoverLabel(name: GlassConfig.emptyTitle, status: nil, style: style) }
        let session = session(id)
        let name = previewState != nil ? "Preview" : session?.folderName ?? "Agent"
        let time = session.flatMap { Self.timeText($0, now: Date().timeIntervalSince1970) }
        return HoverLabel(name: name, status: status, state: slot.state, style: style, small: small, time: time)
    }

    /// A row's time, to the minute: how long it's been running while it
    /// works ("for 4 min"), else how long ago it got there ("2 hr ago").
    static func timeText(_ session: Session, now: TimeInterval) -> String? {
        if session.state == .working, let start = session.runStartedAt ?? session.stateSince {
            let m = minutes(now - start)
            return m < 1 ? "just started" : "for \(span(m))"
        }
        let at = session.state == .finished ? session.runEndedAt ?? session.stateSince : session.stateSince
        guard let at else { return nil }
        let m = minutes(now - at)
        return m < 1 ? "now" : "\(span(m)) ago"
    }

    private static func minutes(_ seconds: Double) -> Int { Int(max(seconds, 0)) / 60 }
    private static func span(_ m: Int) -> String {
        if m < 60 { return "\(m) min" }
        if m < 60 * 24 { return "\(m / 60) hr" }
        let d = m / (60 * 24)
        return d == 1 ? "1 day" : "\(d) days"
    }

    /// What the bubble under the mouse says: a small one says its agent; the
    /// big one says its agent, or with several, how many and the top status.
    func hoverLabel(forBubble id: String?, style: HoverTextStyle, icons: Bool = false) -> HoverLabel? {
        let slots = cardSlots
        guard let id else { return nil }
        // A notice (nothing hovered or open): just that run.
        // (Hovering it holds it as it is.)
        if id == BubblesView.bigID, hoveredBubbleID == nil || hoveredBubbleID == BubblesView.bigID, !open, !expanded,
           let notice, let slot = visibleSlots.first(where: { $0.sessionID == notice }) {
            // Shown as the open card would show it: one row, on its own. No
            // time: it's just happened.
            var row = cardRow(slot, session: slot.sessionID.flatMap(session), kinds: kindIcons(), now: Date().timeIntervalSince1970)
            row.time = nil
            return HoverLabel(name: "1 agent", status: nil, state: slot.state, style: style,
                              rows: [row],
                              hoveredRow: hoveredRowID, level: openLevel)
        }
        if id != BubblesView.bigID {
            return slots.first { $0.id == id }.map { hoverLabel(for: $0, style: style, small: true) }
        }
        // Runs you've already opened once finished: not on the bubble any more,
        // but listed under "Past runs" when expanded.
        let past = expanded ? Array(pastRows().prefix(GlassConfig.maxPastRuns)) : []
        // The grey "no agents" bubble has no run behind it: no row for it.
        let live = slots.filter { $0.sessionID != nil }
        // A card with a row per agent (even just one), latest change first.
        let kinds = kindIcons()
        let now = Date().timeIntervalSince1970
        let byID = sessionsByID
        let order: [AgentState] = [.needsInput, .finished, .error, .working, .idle]
        let since = { (slot: BubbleSlot) -> Double in
            slot.sessionID.flatMap { byID[$0]?.stateSince } ?? 0
        }
        let sorted = live
            .sorted {
                // Pinned first, then whichever changed most recently.
                let pa = pinnedIDs.contains($0.sessionID ?? ""), pb = pinnedIDs.contains($1.sessionID ?? "")
                if pa != pb { return pa }
                let ta = since($0), tb = since($1)
                if ta != tb { return ta > tb }
                return (order.firstIndex(of: $0.state) ?? 9) < (order.firstIndex(of: $1.state) ?? 9)
            }
        // A branch sits just under the run it came from (when that's listed too).
        let ordered = Self.branchOrdered(sorted, parents: claudeFocus.parents.merging(fakeParents) { a, _ in a })
        let rows = ordered.enumerated().map { i, pair in
            var row = cardRow(pair.0, session: pair.0.sessionID.flatMap { byID[$0] }, kinds: kinds, now: now)
            row.branch = pair.1
            // The last of a run's branches: its tree line turns the corner there.
            row.lastBranch = pair.1 && (i + 1 == ordered.count || !ordered[i + 1].1)
            row.firstBranch = pair.1 && (i == 0 || !ordered[i - 1].1)
            return row
        }
        // Nothing running: one quiet row saying so, so the bubble still opens.
        let shown = rows.isEmpty ? [HoverLabel.Row(
            id: HoverLabel.emptyID, name: GlassConfig.emptyTitle, status: "", time: nil,
            colour: GlassPillView.cardColour(.idle), icon: nil)] : rows
        return finishCard(shown: shown, rows: rows, past: past, slots: slots, style: style)
    }

    /// Each run, with its branches straight after it (in the same order as
    /// before among themselves). A branch whose original isn't listed stays put.
    static func branchOrdered(_ slots: [BubbleSlot], parents: [String: String]) -> [(BubbleSlot, Bool)] {
        let listed = Set(slots.compactMap(\.sessionID))
        let isBranch = { (s: BubbleSlot) in s.sessionID.flatMap { parents[$0] }.map(listed.contains) ?? false }
        var out: [(BubbleSlot, Bool)] = []
        var placed = Set<String>()
        func add(_ slot: BubbleSlot, branch: Bool) {
            guard placed.insert(slot.id).inserted else { return }
            out.append((slot, branch))
            guard let sid = slot.sessionID else { return }
            for child in slots where child.sessionID.flatMap({ parents[$0] }) == sid { add(child, branch: true) }
        }
        for slot in slots where !isBranch(slot) { add(slot, branch: false) }
        for slot in slots { add(slot, branch: isBranch(slot)) }  // only loops
        return out
    }

    /// A run's row in the card.
    private func cardRow(_ slot: BubbleSlot, session: Session?, kinds: [String: String], now: TimeInterval) -> HoverLabel.Row {
        HoverLabel.Row(
            id: slot.id,
            // The run's title, as Claude shows it; else its folder.
            name: session.map(displayName) ?? "Agent",
            status: Self.cardStatus(slot.state),
            time: session.flatMap { Self.timeText($0, now: now) },
            colour: GlassPillView.cardColour(slot.state),
            icon: kinds[slot.id] ?? AgentKind.code.symbol,
            company: company(of: slot),
            pinned: slot.sessionID.map(pinnedIDs.contains) ?? false
        )
    }

    /// The big bubble's card around its rows.
    private func finishCard(shown: [HoverLabel.Row], rows: [HoverLabel.Row], past: [HoverLabel.Row],
                            slots: [BubbleSlot], style: HoverTextStyle) -> HoverLabel {
        let top = AgentGroup.combined(slots.map(\.state))
        return HoverLabel(name: "\(slots.count) agents", status: nil, state: top, style: style, rows: shown, hoveredRow: hoveredRowID, expanded: expanded,
                          // Just hovered: only the agents' icons. Open: the card.
                          // Nothing running: the sentence, even just hovered.
                          compact: !(open || expanded) && !rows.isEmpty,
                          // The open card under the mouse, but not on a run.
                          boxHovered: (open || expanded) && hoveredBubbleID == BubblesView.bigID && (hoveredRowID == nil || hoveredRowID!.hasPrefix("line:")),
                          lightHover: !(open || expanded) && hoveredBubbleID == BubblesView.bigID,
                          pastRows: past, userWidth: expanded ? expandedWidth : open ? openWidth : nil,
                          level: !expanded && open ? openLevel : 0, squash: !expanded && open ? openSquash : 0,
                          // Its resize grabbers: while the open card is under the mouse.
                          grabbers: (open || expanded) && hoveredBubbleID == BubblesView.bigID)
    }

    /// The agent a click on the big bubble acts on: the one in its colour's state.
    func bigBubbleSlot() -> BubbleSlot? {
        let slots = visibleSlots
        let top = AgentGroup.combined(slots.map(\.state))
        return slots.first { $0.state == top }
    }

    /// Finished runs you've opened (so they left the bubble), newest first,
    /// for the expanded view. Row ids are "past:" + the session id.
    func pastRows() -> [HoverLabel.Row] {
        let now = Date().timeIntervalSince1970
        return allSessions
            .filter { roster.dismissed[$0.id] != nil && !isForgotten($0) }
            .sorted { ($0.runEndedAt ?? 0) > ($1.runEndedAt ?? 0) }
            .map { session in
                let slot = BubbleSlot(displayID: "past:" + session.id, sessionID: session.id, state: session.state)
                return HoverLabel.Row(
                    id: "past:" + session.id,
                    name: displayName(session),
                    status: Self.cardStatus(session.state),
                    time: Self.timeText(session, now: now),
                    colour: GlassPillView.cardColour(session.state),
                    icon: kind(of: session.id).symbol,
                    company: company(of: slot),
                    pinned: false  // past runs don't show a pin
                )
            }
    }

    private func isForgotten(_ session: Session) -> Bool {
        guard let at = forgotten[session.id] else { return false }
        return at == (session.stateSince ?? 0)
    }

    // MARK: Run options (the "⋯" menu in the expanded view)

    func session(_ id: String) -> Session? { allSessions.first { $0.id == id } }

    func togglePin(_ sessionID: String) {
        if pinnedIDs.contains(sessionID) { pinnedIDs.remove(sessionID) } else { pinnedIDs.insert(sessionID) }
    }

    /// A finished or errored run leaves the bubble for "Past runs".
    func moveToPast(_ sessionID: String) {
        guard let slot = visibleSlots.first(where: { $0.sessionID == sessionID }) else { return }
        dismiss(slot)
    }

    /// From "Past runs" back into the bubble, still finished: a reminder.
    func moveToActive(_ sessionID: String) {
        roster.restore(sessionID: sessionID, sessions: allSessions)
    }

    /// Off the "Past runs" list (until it runs and finishes again).
    func removeFromHistory(_ sessionID: String) {
        guard let session = session(sessionID) else { return }
        forgotten[sessionID] = session.stateSince ?? 0
        pinnedIDs.remove(sessionID)
    }

    func clearHistory() {
        for row in pastRows() { removeFromHistory(String(row.id.dropFirst("past:".count))) }
    }

    /// A run's name as Claude shows it (following renames there); else its
    /// title from the hooks; else its folder.
    func displayName(_ session: Session) -> String {
        Self.forkFirst(claudeFocus.titles[session.id] ?? session.title.flatMap { $0.isEmpty ? nil : $0 } ?? session.folderName)
    }

    /// Claude names a branch "… (fork)": say so first, "(fork) …", so it reads
    /// as a branch before the name is cut off.
    static func forkFirst(_ name: String) -> String {
        let tag = "(fork)"
        guard name.hasSuffix(tag) else { return name }
        let rest = name.dropLast(tag.count).trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? name : "\(tag) \(rest)"
    }

    /// Who makes a run's agent. Every real run is Claude Code; test agents
    /// cycle through the companies to show the grouping.
    func company(of slot: BubbleSlot) -> AgentCompany {
        guard let id = slot.sessionID, let i = fakeSessions.firstIndex(where: { $0.id == id }) else { return .claude }
        return AgentCompany.allCases[i % AgentCompany.allCases.count]
    }

    /// Agent-type icon for each small bubble. Every real run is Claude Code;
    /// fake test agents cycle through the kinds to show the idea.
    func kindIcons() -> [String: String] {
        var icons: [String: String] = [:]
        for slot in visibleSlots {
            guard let id = slot.sessionID else { continue }
            icons[slot.id] = kind(of: id).symbol
        }
        return icons
    }

    /// Code, chat or Design. Fake test agents cycle through the kinds.
    func kind(of sessionID: String) -> AgentKind {
        if let i = fakeSessions.firstIndex(where: { $0.id == sessionID }) {
            return fakeKinds[sessionID] ?? AgentKind.allCases[i % AgentKind.allCases.count]
        }
        return ClaudeWebWatcher.kind(of: sessionID) ?? .code
    }

    /// Status words in the hover card: lowercase, as in the design.
    static func cardStatus(_ state: AgentState) -> String {
        switch state {
        case .idle: "idle"
        case .working: "working"
        case .needsInput: "input needed"
        case .finished: "finished"
        case .error: "error"
        }
    }

    var displayedState: AgentState { visibleSlots.first?.state ?? .idle }

    /// Keep the roster in step with sessions. Call once at launch.
    func syncRoster() {
        withObservationTracking {
            // Only touch the roster when it really changes: everything that
            // watches it (bubbles, menu icon) would otherwise redraw each time.
            var next = roster
            next.update(sessions: allSessions)
            if next != roster { roster = next }
        } onChange: { [weak self] in
            Task { @MainActor in self?.syncRoster() }
        }
        noticeChanges()
    }

    /// Bubbles that were clicked away and are popping like a bubble as they go.
    var poppingIDs: Set<String> = []
    var hop: HopPhase = .shown

    /// A run's ×: off the bubble whatever its state, until that state changes.
    func clear(_ slot: BubbleSlot) {
        guard let id = slot.sessionID else { return }
        poppingIDs.insert(slot.id)
        DispatchQueue.main.async { [self] in
            roster.clear(sessionID: id, sessions: allSessions)
            DispatchQueue.main.asyncAfter(deadline: .now() + GlassConfig.popSeconds + 0.3) { [self] in
                poppingIDs.remove(slot.id)
            }
        }
    }

    func dismiss(_ slot: BubbleSlot) {
        guard slot.isDismissible, let id = slot.sessionID else { return }
        // Mark it first, so it leaves with the pop instead of merging back.
        poppingIDs.insert(slot.id)
        DispatchQueue.main.async { [self] in
            roster.dismiss(sessionID: id, sessions: allSessions)
            DispatchQueue.main.asyncAfter(deadline: .now() + GlassConfig.popSeconds + 0.3) { [self] in
                poppingIDs.remove(slot.id)
            }
        }
    }

    func addFakeAgent() {
        fakeCounter += 1
        var session = Session(id: "fake-\(fakeCounter)")
        session.cwd = "/fake/agent \(fakeCounter)"
        session.state = .working
        session.lastEventTime = Date().timeIntervalSince1970 - Double(fakeCounter * 47)
        session.stateSince = session.lastEventTime
        session.runStartedAt = session.lastEventTime  // so the demo shows a run time
        fakeSessions.append(session)
    }

    /// One fake agent in each state (named after it), to see every colour at once.
    var hasEveryStateAgents: Bool { fakeSessions.contains { $0.id.hasPrefix(Self.everyStatePrefix) } }
    private static let everyStatePrefix = "fake-state-"

    func toggleEveryStateAgents() {
        if hasEveryStateAgents {
            fakeSessions.removeAll { $0.id.hasPrefix(Self.everyStatePrefix) }
            return
        }
        let now = Date().timeIntervalSince1970
        for (i, state) in AgentState.runStates.enumerated() {
            var session = Session(id: Self.everyStatePrefix + state.rawValue)
            session.cwd = "/fake/" + state.menuTitle
            session.state = state
            session.lastEventTime = now - Double(i * 60)
            session.stateSince = session.lastEventTime
            session.runStartedAt = now - Double(i * 60 + 300)
            if state == .finished || state == .error { session.runEndedAt = session.stateSince }
            fakeSessions.append(session)
        }
    }

    // MARK: One fake agent at a time (dev menu, for demos)

    /// Kinds picked for fake agents (otherwise they cycle Code, chat, Design).
    var fakeKinds: [String: AgentKind] = [:]

    private func editFake(_ id: String, _ change: (inout Session) -> Void) {
        guard let i = fakeSessions.firstIndex(where: { $0.id == id }) else { return }
        change(&fakeSessions[i])
    }

    /// Its status, starting now (a finished or failed run ends now).
    func setFake(_ id: String, state: AgentState) {
        if state != .working { fakeRuns[id]?.cancel(); fakeRuns[id] = nil }
        let now = Date().timeIntervalSince1970
        editFake(id) { s in
            if state == .working && s.state != .working { s.runStartedAt = now }
            s.state = state
            s.stateSince = now
            s.lastEventTime = now
            s.runEndedAt = state == .finished || state == .error ? now : nil
        }
    }

    /// As if its status began this long ago (the card's time follows).
    func setFake(_ id: String, age: Double) {
        let then = Date().timeIntervalSince1970 - age
        editFake(id) { s in
            s.stateSince = then
            s.lastEventTime = then
            if s.state == .working {
                s.runStartedAt = then
            } else {
                s.runStartedAt = min(s.runStartedAt ?? then, then)
                if s.state == .finished || s.state == .error { s.runEndedAt = then }
            }
        }
    }

    func setFake(_ id: String, kind: AgentKind) { fakeKinds[id] = kind }

    /// Scripted runs for demos: working now, then `then` after `seconds`.
    @ObservationIgnored private var fakeRuns: [String: Task<Void, Never>] = [:]

    func runFake(_ id: String, for seconds: Double, then end: AgentState) {
        fakeRuns[id]?.cancel()
        setFake(id, state: .working)
        fakeRuns[id] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.fakeRuns[id] = nil
            self.setFake(id, state: end)
        }
    }

    /// The name on its card (empty: back to its folder name).
    func renameFake(_ id: String, to name: String) {
        editFake(id) { $0.title = name.isEmpty ? nil : name }
    }

    func removeFake(_ id: String) {
        fakeRuns[id]?.cancel(); fakeRuns[id] = nil
        fakeSessions.removeAll { $0.id == id }
        fakeKinds[id] = nil
        fakeParents[id] = nil
        fakeParents = fakeParents.filter { $0.value != id }
    }

    func removeFakeAgent() {
        guard let last = fakeSessions.last else { return }
        removeFake(last.id)
    }

    func removeAllFakeAgents() {
        fakeSessions.removeAll()
        fakeKinds.removeAll()
        fakeParents.removeAll()
    }

    /// - Parameter age: Pretend the state began this many seconds ago (to see escalation).
    func setFakeAgents(to state: AgentState, age: Double = 0) {
        let since = Date().timeIntervalSince1970 - age
        for i in fakeSessions.indices {
            fakeSessions[i].state = state
            fakeSessions[i].stateSince = since
        }
    }

    func setHooks(installed: Bool) {
        do {
            if installed { try HookInstaller.install() } else { try HookInstaller.uninstall() }
            lastError = nil
        } catch {
            lastError = "\(error)"
        }
        hooksInstalled = HookInstaller.isInstalled()
    }
}

/// How the bubble looks over one app: like the Mac, or always light or dark.
enum AppStyle: String, CaseIterable {
    case auto, light, dark

    var title: String {
        switch self {
        case .auto: "Match my Mac"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// nil follows the Mac.
    var appearance: NSAppearance? {
        switch self {
        case .auto: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}
