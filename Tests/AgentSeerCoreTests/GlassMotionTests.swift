import Testing
@testable import AgentSeerCore

@Suite struct GlassMotionTests {
    @Test func calmStatesKeepMovingSlowly() {
        for state in [AgentState.idle, .working, .needsInput] {
            let step = GlassMotion.next(state, after: 3)
            #expect(step?.move == .ease(seconds: GlassConfig.beatSeconds))
            #expect((step?.wait ?? 0) >= GlassConfig.beatSeconds)  // never piles moves on top of each other
            #expect(GlassMotion.pose(state, beat: 3) != GlassMotion.pose(state, beat: 4))
        }
    }

    @Test func finishedBouncesOnceThenStill() {
        #expect(GlassMotion.pose(.finished, beat: 1).scale > 1)
        #expect(GlassMotion.pose(.finished, beat: 2).scale == 1)
        #expect(GlassMotion.next(.finished, after: 2) == nil)
    }

    @Test func errorSpikesThenSpringsBack() {
        #expect(GlassMotion.pose(.error, beat: 1).wobbleAmount > GlassMotion.pose(.error, beat: 2).wobbleAmount)
        if case .spring = GlassMotion.next(.error, after: 1)!.move {} else { Issue.record("expected a spring") }
        #expect(GlassMotion.next(.error, after: 2)!.wait == GlassConfig.restSeconds(.error))
    }

    @Test func onlyWorkingHasDroplets() {
        for state in AgentState.allCases {
            #expect((GlassMotion.pose(state, beat: 5).satelliteWeight > 0) == (state == .working))
        }
    }

    @Test func breathingIsGentle() {
        for state in AgentState.allCases where state != .finished {
            #expect(abs(GlassMotion.pose(state, beat: 7).scale - 1) <= 0.06)
        }
    }

    @Test func idleIsClearOthersTinted() {
        #expect(GlassConfig.tint(.idle).amount == 0)
        for state in [AgentState.working, .needsInput, .finished, .error] { #expect(GlassConfig.tint(state).amount > 0.5) }
    }
}

@Suite struct GlassMoveTests {
    @Test(arguments: [GlassMove.ease(seconds: 2.4), .spring(response: 0.7, damping: 0.35)])
    func startsAtZeroEndsAtOne(move: GlassMove) {
        #expect(abs(move.progress(at: 0)) < 1e-9)
        #expect(move.progress(at: move.duration + 1) == 1)
    }

    @Test func easeIsSlowAtBothEnds() {
        let m = GlassMove.ease(seconds: 2)
        #expect(m.progress(at: 0.2) < 0.05)
        #expect(m.progress(at: 1) == 0.5)
        #expect(m.progress(at: 1.8) > 0.95)
    }
}
