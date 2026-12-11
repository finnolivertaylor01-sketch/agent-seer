import Foundation
import Testing
@testable import AgentSeerCore

@Suite struct AgentStateTests {
    @Test func priorityOrder() {
        let ordered: [AgentState] = [.needsInput, .finished, .error, .working, .idle]
        #expect(AgentState.allCases.sorted { $0.priority > $1.priority } == ordered)
    }

}

@Suite struct AgentGroupTests {
    @Test func needsInputBeatsEverything() {
        #expect(AgentGroup.combined([.finished, .error, .working, .needsInput]) == .needsInput)
    }

    @Test func thenFinishedThenErrorThenWorking() {
        #expect(AgentGroup.combined([.finished, .working, .error]) == .finished)
        #expect(AgentGroup.combined([.working, .error]) == .error)
        #expect(AgentGroup.combined([.finished, .working, .idle]) == .finished)
        #expect(AgentGroup.combined([.working, .idle]) == .working)
    }

    @Test func finishedBeatsIdle() {
        #expect(AgentGroup.combined([.finished, .idle]) == .finished)
        #expect(AgentGroup.combined([.finished, .finished]) == .finished)
    }

    @Test func smallBubblesSitInsideTheWindowSideAndDontOverlap() {
        for spot in WindowCornerSpot.allCases {
            let o = AgentGroup.orbit(count: 5, spot: spot)
            #expect(o.count == 5)
            // Bottom right: they lean up and left (into the window).
            let meanX = o.map(\.dx).reduce(0, +) / 5, meanY = o.map(\.dy).reduce(0, +) / 5
            #expect(spot.isRight ? meanX < 0 : meanX > 0)
            #expect(spot.isBottom ? meanY > 0 : meanY < 0)
            for (a, b) in zip(o, o.dropFirst()) {
                #expect(hypot(a.dx - b.dx, a.dy - b.dy) > 2 * GlassConfig.smallRadius)
            }
        }
    }

    @Test func nearTheEdgeTheyStayInTheQuarterFacingIn() {
        for count in 1...6 {
            let o = AgentGroup.orbit(count: count, spot: .bottomRight, tight: true)
            #expect(o.count == count)
            #expect(o.allSatisfy { $0.dy > 0 && $0.dx < 0 })  // up and left only
            for (i, a) in o.enumerated() {
                for b in o.dropFirst(i + 1) {
                    #expect(hypot(a.dx - b.dx, a.dy - b.dy) >= 2 * GlassConfig.smallRadius)
                }
            }
        }
    }
}

@Suite struct RunTimeTests {
    private func event(_ name: String, _ t: Double) -> HookEvent {
        var e = HookEvent(event: name)
        e.t = t
        return e
    }

    @Test func runEndsWhenItFinishes() {
        var s = Session(id: "a")
        s = SessionMachine.apply(event("UserPromptSubmit", 100), to: s)
        s = SessionMachine.apply(event("PreToolUse", 130), to: s)
        #expect(s.runStartedAt == 100 && s.runEndedAt == nil)  // still going
        s = SessionMachine.apply(event("Stop", 190), to: s)
        #expect(s.state == .finished)
        #expect(s.runEndedAt == 190)
        s = SessionMachine.apply(event("UserPromptSubmit", 600), to: s)
        #expect(s.runStartedAt == 600 && s.runEndedAt == nil)  // a new run
    }
}

@Suite struct RosterRestoreTests {
    @Test func restoredRunComesBackFinished() {
        var s = Session(id: "a")
        s.state = .finished
        var roster = Roster()
        roster.update(sessions: [s])
        roster.dismiss(sessionID: "a", sessions: [s])
        #expect(roster.slots.allSatisfy { $0.sessionID != "a" })
        roster.restore(sessionID: "a", sessions: [s])
        #expect(roster.slots.contains { $0.sessionID == "a" && $0.state == .finished })
    }
}

@Suite struct StateSinceTests {
    @Test func stateSinceTracksStateChanges() {
        let s = SessionMachine.replay(id: "x", events: [
            HookEvent(t: 100, event: "PreToolUse"),
            HookEvent(t: 110, event: "PermissionRequest"),
            HookEvent(t: 150, event: "Notification", type: "permission_prompt"),  // still needs input
        ])
        #expect(s.state == .needsInput && s.stateSince == 110)
    }
}
