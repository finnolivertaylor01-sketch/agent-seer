import CoreGraphics
import Testing
@testable import AgentSeerCore

/// Compares geometry as Double (mixing CGFloat and Double in #expect misbehaves).
private func same(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

@Suite struct PlacementTests {
    // 1440x900 screen, menu bar 25pt, no Dock.
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)
    let bubble = CGSize(width: 96, height: 72)

    private func place(window: CGRect?, fullScreen: Bool = false, claude: Bool = false,
                       ax: Bool = true, overlap: Double = 0, previous: PlacementMode? = nil) -> Placement {
        Placer.place(PlacementInput(
            screen: screen, window: window, windowIsFullScreen: fullScreen,
            hideForClaude: claude, accessibilityGranted: ax, bubbleSize: bubble, edgeOverlap: overlap,
            previousMode: previous
        ))
    }

    @Test func middleWindowSitsOnTopEdge() {
        let window = CGRect(x: 50, y: 100, width: 1300, height: 500)  // room for the whole stack
        let p = place(window: window)
        #expect(p.mode == .edgeTop)
        // The bubble's bottom sits on the window top.
        #expect(same(p.panelFrame.minY + Config.bubbleBottomPadding, window.maxY))
        #expect(same(p.panelFrame.midX, window.minX + window.width * Config.edgeAnchorFraction))
        #expect(screen.contains(p.panelFrame))
    }

    @Test func gripOverlapHangsOverTheEdge() {
        let window = CGRect(x: 200, y: 100, width: 800, height: 500)
        let p = place(window: window, overlap: 18)
        #expect(same(p.panelFrame.minY + Config.bubbleBottomPadding, window.maxY - 18))
    }

    @Test func windowAtTopOfScreenFlipsUnder() {
        let window = CGRect(x: 200, y: 300, width: 800, height: 575)
        let p = place(window: window)
        #expect(p.mode == .edgeBottom)
        #expect(same(p.panelFrame.minY + Config.bubbleBottomPadding + bubble.height, window.minY))
        #expect(p.panelFrame.minY + Config.bubbleBottomPadding >= screen.minY)
    }

    @Test func staysOnTopWhenOnlyTheBubbleFits() {
        // The 150pt panel wouldn't fit above, but the 72pt bubble + jump does.
        let reach = bubble.height + Config.bubbleHeadroom
        let window = CGRect(x: 200, y: 100, width: 800, height: screen.maxY - 100 - reach)
        #expect(place(window: window).mode == .edgeTop)
        let tooHigh = CGRect(x: 200, y: 100, width: 800, height: screen.maxY - 100 - reach + 1)
        #expect(place(window: tooHigh).mode == .edgeBottom)
    }

    @Test func maximisedWindowUsesCorner() {
        #expect(place(window: screen).mode == .corner)
    }

    @Test(arguments: [
        (CGRect(x: 0, y: 0, width: 1440, height: 900), true, true),   // full screen
        (CGRect(x: 100, y: 100, width: 250, height: 400), false, true), // tiny
        (CGRect(x: 100, y: 100, width: 800, height: 400), false, false), // no AX
    ])
    func fallsBackToCorner(window: CGRect, fullScreen: Bool, ax: Bool) {
        let p = place(window: window, fullScreen: fullScreen, ax: ax)
        #expect(p.mode == .corner)
        #expect(p.panelFrame == Placer.corner(screen))
    }

    @Test func noWindowUsesCorner() {
        #expect(place(window: nil).mode == .corner)
    }

    @Test func claudeHidesEvenWithAWindow() {
        #expect(place(window: CGRect(x: 200, y: 100, width: 800, height: 500), claude: true).mode == .hidden)
    }

    @Test func cornerIsBottomRight() {
        let c = Placer.corner(screen)
        #expect(same(c.maxX, screen.maxX - Config.cornerMargin))
        #expect(same(c.minY, screen.minY + Config.cornerMargin))
    }

    @Test func offScreenRightMirrorsToOtherEnd() {
        // Window hangs off the right side; its 85% point is off-screen.
        let window = CGRect(x: 1000, y: 100, width: 800, height: 400)
        let p = place(window: window)
        #expect(p.mode == .edgeTop)
        #expect(same(p.panelFrame.midX, window.minX + window.width * (1 - Config.edgeAnchorFraction)))
        #expect(screen.contains(p.panelFrame))
    }

    @Test func bottomEdgeOverlapsUpIntoTheWindow() {
        let window = CGRect(x: 200, y: 300, width: 800, height: 575)
        let p = place(window: window, overlap: 12)
        #expect(p.mode == .edgeBottom)
        // Bubble top = window bottom + overlap.
        #expect(same(p.panelFrame.minY + Config.bubbleBottomPadding + bubble.height, window.minY + 12))
    }

    @Test func deadZoneStopsFlickerAtTheThreshold() {
        let reach = bubble.height + Config.bubbleHeadroom
        // Just fits on top.
        let fits = CGRect(x: 200, y: 100, width: 800, height: screen.maxY - 100 - reach)
        #expect(place(window: fits).mode == .edgeTop)
        // Was under the window: needs the extra dead zone room to come back up.
        #expect(place(window: fits, previous: .edgeBottom).mode == .edgeBottom)
        let roomy = fits.insetBy(dx: 0, dy: 0).offsetBy(dx: 0, dy: -Config.flipHysteresisPoints)
        #expect(place(window: roomy, previous: .edgeBottom).mode == .edgeTop)
        // Already on top: stays on top right up to the limit.
        #expect(place(window: fits, previous: .edgeTop).mode == .edgeTop)
    }

    @Test func stackGrowsTowardsTheMiddle() {
        #expect(place(window: nil).stackDirection == -1)  // corner: leftwards
        let window = CGRect(x: 200, y: 100, width: 800, height: 500)
        #expect(place(window: window).stackDirection == -1)  // anchor at 85%: leftwards
        let offRight = CGRect(x: 1000, y: 100, width: 800, height: 400)
        #expect(place(window: offRight).stackDirection == 1)  // mirrored to 15%: rightwards
    }
}

@Suite struct WindowCornerTests {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)
    private let box = GlassConfig.bodyBox
    private let body = GlassConfig.pillSize

    private func place(_ window: CGRect) -> Placement {
        Placer.place(PlacementInput(screen: screen, window: window, bubbleSize: box, style: .windowBottomRight))
    }

    /// Screen rect of the first bubble.
    private func bubble(_ p: Placement) -> CGRect {
        let bottom = p.panelFrame.minY + Config.bubbleBottomPadding + (box.height - body.height) / 2
        return CGRect(x: p.panelFrame.midX - body.width / 2, y: bottom, width: body.width, height: body.height)
    }

    @Test func straddlesTheWindowsBottomRightCorner() {
        let window = CGRect(x: 200, y: 150, width: 900, height: 600)
        let p = place(window)
        #expect(p.mode == .windowCorner)
        #expect(p.stackDirection == -1)
        let b = bubble(p)
        #expect(abs(window.maxX - b.maxX - GlassConfig.cornerInsetRight) < 0.5)
        #expect(abs(b.minY - window.minY - GlassConfig.cornerInsetBottom) < 0.5)
        // Part over the window, part outside it.
        #expect(b.contains(CGPoint(x: window.maxX, y: window.minY)))
    }

    @Test func windowAtTheScreenEdgeKeepsTheBubbleOnScreen() {
        let b = bubble(place(CGRect(x: 540, y: 0, width: 900, height: 600)))
        #expect(b.maxX <= screen.maxX + 0.5 && b.minY >= screen.minY - 0.5)
    }

    @Test func staysOnScreenWhenTheCornerIsOff() {
        let window = CGRect(x: 1000, y: -200, width: 900, height: 600)  // hangs off right and bottom
        let b = bubble(place(window))
        #expect(b.maxX <= screen.maxX + b.width / 2 && b.minY >= screen.minY)
    }

    @Test func offTheRightItPinsToTheScreenEdgeAndFollowsTheWindowUpAndDown() {
        for y in [100.0, 300.0] {
            let window = CGRect(x: 1000, y: y, width: 900, height: 400)
            let b = bubble(place(window))
            #expect(abs(b.maxX - (screen.maxX - Config.cornerMargin)) < 0.5)                                   // pinned on x
            #expect(abs(b.minY - window.minY - GlassConfig.cornerInsetBottom) < 0.5)  // follows y
        }
    }

    @Test func offTheBottomItPinsToTheScreenEdgeAndFollowsTheWindowSideways() {
        for x in [100.0, 300.0] {
            let window = CGRect(x: x, y: -300, width: 700, height: 600)
            let b = bubble(place(window))
            #expect(abs(b.minY - (screen.minY + Config.cornerMargin)) < 0.5)                                    // pinned on y
            #expect(abs(window.maxX - b.maxX - GlassConfig.cornerInsetRight) < 0.5)     // follows x
        }
    }

    @Test func fullScreenCornersSitFurtherIn() {
        let b = bubble(Placer.place(PlacementInput(screen: screen, window: screen, windowIsFullScreen: true,
                                                   bubbleSize: GlassConfig.bodyBox, style: .windowBottomRight)))
        #expect(abs(b.maxX - (screen.maxX - Config.fullScreenCornerMargin)) < 0.5)
        #expect(abs(b.minY - (screen.minY + Config.fullScreenCornerMargin)) < 0.5)
    }

    @Test func maximisedWindowKeepsTheBubbleInsideLikeFullScreen() {
        let b = bubble(place(screen))  // fills the visible screen exactly
        #expect(abs(b.maxX - (screen.maxX - Config.cornerMargin)) < 0.5)
        #expect(abs(b.minY - (screen.minY + Config.cornerMargin)) < 0.5)
    }

    @Test func rightAndBottomOffItJumpsToTheLeftBorder() {
        let window = CGRect(x: 1100, y: -300, width: 900, height: 900)  // left edge near the corner
        let b = bubble(place(window))
        #expect(abs(b.midX - window.minX) < 0.5)
        #expect(abs(b.minY - (screen.minY + Config.cornerMargin)) < 0.5)
    }

    @Test func rightAndBottomOffItJumpsToTheTopBorder() {
        let window = CGRect(x: 300, y: -500, width: 1400, height: 700)  // top edge near the corner
        let b = bubble(place(window))
        #expect(abs(b.midY - window.maxY) < 0.5)
        #expect(abs(b.maxX - (screen.maxX - Config.cornerMargin)) < 0.5)
    }

    @Test func otherCornersMirrorTheBottomRight() {
        let window = CGRect(x: 200, y: 150, width: 900, height: 600)
        for spot in WindowCornerSpot.allCases {
            let b = bubble(Placer.place(PlacementInput(screen: screen, window: window, bubbleSize: box, style: .windowBottomRight, cornerSpot: spot)))
            let corner = CGPoint(x: spot == .bottomRight || spot == .topRight ? window.maxX : window.minX,
                                 y: spot == .bottomRight || spot == .bottomLeft ? window.minY : window.maxY)
            #expect(b.contains(corner))  // still straddles its corner
            #expect(window.contains(CGPoint(x: b.midX, y: b.midY)))  // centre tucked inside
        }
    }

    @Test func dropPicksTheNearestCorner() {
        let window = CGRect(x: 0, y: 0, width: 100, height: 100)
        #expect(WindowCornerSpot.nearest(to: CGPoint(x: 90, y: 10), in: window) == .bottomRight)
        #expect(WindowCornerSpot.nearest(to: CGPoint(x: 10, y: 90), in: window) == .topLeft)
    }

    @Test func noWindowUsesTheScreenCorner() {
        #expect(Placer.place(PlacementInput(screen: screen, window: nil, bubbleSize: box, style: .windowBottomRight)).mode == .corner)
    }
}
