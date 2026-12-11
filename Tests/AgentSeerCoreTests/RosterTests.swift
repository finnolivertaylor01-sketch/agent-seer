import Testing
@testable import AgentSeerCore

private func session(_ id: String, _ state: AgentState, t: Double = 0) -> Session {
    var s = Session(id: id)
    s.state = state
    s.lastEventTime = t
    return s
}

@Suite struct RosterTests {
    @Test func startsAsTheEmptyBubble() {
        let r = Roster(maxVisible: 3)
        #expect(r.slots.count == 1)
        #expect(r.slots[0].sessionID == nil)
        #expect(r.slots[0].state == .idle)
    }

    @Test func aRunReportedTwiceShowsOnce() {
        var r = Roster(maxVisible: 3)
        r.update(sessions: [session("a", .working), session("a", .working)])
        #expect(r.slots.map(\.sessionID) == ["a"])
    }

    @Test func idleSessionsGetNoBubble() {
        var r = Roster(maxVisible: 3)
        r.update(sessions: [session("a", .finished), session("b", .idle)])
        #expect(r.slots.map(\.sessionID) == ["a"])
        r.update(sessions: [session("b", .idle)])
        #expect(r.slots.map(\.sessionID) == [nil])  // just the empty bubble
    }

    @Test func emptyBubbleBecomesFirstAgentAndBack() {
        var r = Roster(maxVisible: 3)
        let emptyID = r.slots[0].displayID
        r.update(sessions: [session("a", .working)])
        #expect(r.slots.map(\.sessionID) == ["a"])
        #expect(r.slots[0].displayID == emptyID)  // same bubble, new state

        r.update(sessions: [])
        #expect(r.slots[0].sessionID == nil)
        #expect(r.slots[0].displayID == emptyID)  // turns back into the empty bubble
    }

    @Test func secondAgentSplitsOutAsANewBubble() {
        var r = Roster(maxVisible: 3)
        let emptyID = r.slots[0].displayID
        r.update(sessions: [session("a", .working, t: 1)])
        r.update(sessions: [session("a", .working, t: 1), session("b", .working, t: 2)])
        #expect(r.slots.map(\.sessionID) == ["a", "b"])
        #expect(r.slots.map(\.displayID) == [emptyID, "b"])
    }

    @Test func lastBubbleLeftBecomesTheEmptyBubble() {
        var r = Roster(maxVisible: 3)
        r.update(sessions: [session("a", .working, t: 1)])
        r.update(sessions: [session("a", .working, t: 1), session("b", .working, t: 2)])
        r.update(sessions: [session("b", .working, t: 2)])
        #expect(r.slots.map(\.displayID) == ["b"])
        r.update(sessions: [])
        #expect(r.slots.map(\.displayID) == ["b"])
        #expect(r.slots[0].sessionID == nil)
        // A later agent takes over that empty bubble again, and the next empty bubble gets a fresh id.
        r.update(sessions: [session("c", .working)])
        #expect(r.slots.map(\.displayID) == ["b"])
        r.update(sessions: [])
        #expect(r.slots.map(\.displayID) == ["b"])
    }

    @Test func orderIsStableByArrival() {
        var r = Roster(maxVisible: 3)
        r.update(sessions: [session("a", .working, t: 1), session("b", .working, t: 2)])
        // State changes and list order don't reshuffle the stack.
        r.update(sessions: [session("b", .needsInput, t: 9), session("a", .finished, t: 8)])
        #expect(r.slots.map(\.sessionID) == ["a", "b"])
        #expect(r.slots.map(\.state) == [.finished, .needsInput])
    }

    @Test func onlyFinishedAndErrorCanBeDismissed() {
        var r = Roster(maxVisible: 3)
        let all = [session("w", .working, t: 1), session("n", .needsInput, t: 2),
                   session("f", .finished, t: 3), session("e", .error, t: 4)]
        r.update(sessions: all)
        for id in ["w", "n", "f", "e"] { r.dismiss(sessionID: id, sessions: all) }
        #expect(r.slots.map(\.sessionID) == ["w", "n"])
        #expect(r.slots.allSatisfy { !$0.isDismissible })
    }

    @Test func clearingHidesAnyRunUntilItsStateChanges() {
        var r = Roster(maxVisible: 3)
        var sessions = [session("w", .working, t: 1), session("n", .needsInput, t: 2)]
        r.update(sessions: sessions)
        r.clear(sessionID: "w", sessions: sessions)
        r.clear(sessionID: "n", sessions: sessions)
        #expect(r.slots.map(\.sessionID) == [nil])  // just the empty bubble

        sessions[0].state = .working  // still working: stays cleared
        r.update(sessions: sessions)
        #expect(r.slots.map(\.sessionID) == [nil])

        sessions[0].state = .finished  // it finished: back
        r.update(sessions: sessions)
        #expect(r.slots.map(\.sessionID) == ["w"])
    }

    @Test func dismissedBubbleReturnsWhenStateChanges() {
        var r = Roster(maxVisible: 3)
        var sessions = [session("a", .working, t: 1), session("b", .finished, t: 2)]
        r.update(sessions: sessions)
        r.dismiss(sessionID: "b", sessions: sessions)
        #expect(r.slots.map(\.sessionID) == ["a"])

        sessions[1].state = .finished  // same state: stays away
        r.update(sessions: sessions)
        #expect(r.slots.map(\.sessionID) == ["a"])

        sessions[1].state = .working  // new prompt: back
        r.update(sessions: sessions)
        #expect(r.slots.map(\.sessionID) == ["a", "b"])

        sessions[1].state = .finished  // finished again: shows (not still dismissed)
        r.update(sessions: sessions)
        #expect(r.slots.map(\.sessionID) == ["a", "b"])
    }

    @Test func dismissingTheOnlyBubbleShowsTheEmptyBubble() {
        var r = Roster(maxVisible: 3)
        let sessions = [session("a", .finished)]
        r.update(sessions: sessions)
        let id = r.slots[0].displayID
        r.dismiss(sessionID: "a", sessions: sessions)
        #expect(r.slots.count == 1)
        #expect(r.slots[0].sessionID == nil)
        #expect(r.slots[0].displayID == id)  // the bubble turns into the empty one
    }

    @Test func capShowsTheMostUrgent() {
        var r = Roster(maxVisible: 3)
        var sessions = (0..<7).map { session("s\($0)", .working, t: Double($0)) }
        sessions[6].state = .needsInput
        sessions[5].state = .error
        r.update(sessions: sessions)
        #expect(r.slots.count == 3)
        let shown = Set(r.slots.compactMap(\.sessionID))
        #expect(shown.contains("s6") && shown.contains("s5"))
        #expect(r.overflow.count == 7 - 3)
        // Shown bubbles stay in arrival order.
        #expect(r.slots.compactMap(\.sessionID) == r.slots.compactMap(\.sessionID).sorted())
    }
}

@Suite struct StackLayoutTests {
    @Test func cornerAndHiddenUseAColumnEdgesUseARow() {
        #expect(StackAxis(mode: .corner, direction: -1) == .column)
        #expect(StackAxis(mode: .edgeTop, direction: 1) == .row(direction: 1))
        #expect(StackAxis(mode: .edgeBottom, direction: -1) == .row(direction: -1))
    }

}
