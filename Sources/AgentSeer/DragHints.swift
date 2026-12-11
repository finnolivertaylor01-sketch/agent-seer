import AgentSeerCore
import AppKit
import SwiftUI

/// While you drag the bubble: faint outlines on the screen at every spot it
/// can land (the corners, and the middle), the one it would snap to a little
/// brighter. Its own click-through panel over the screen, shown only during a
/// drag, so it costs nothing the rest of the time.
@MainActor
final class DragHints {
    @Observable final class State {
        /// Spots, in the panel's own coordinates (top-left origin).
        var spots: [CGPoint] = []
        var nearest: Int?
        var shown = false
        /// How close the bubble is to the snap spot: 0 far … 1 on it.
        var closeness: Double = 0
    }

    private let state = State()
    /// Light or dark (nil: like the Mac), as the bubble.
    var appearance: NSAppearance? {
        didSet { panel.appearance = appearance }
    }
    private lazy var panel: OverlayPanel = {
        let p = OverlayPanel(size: 10)
        p.ignoresMouseEvents = true
        p.contentView = NSHostingView(rootView: DragHintsView(state: state))
        return p
    }()

    /// Show the spots (bubble centres, screen coordinates) on `screen`.
    func show(spots: [CGPoint], on screen: NSScreen) {
        let frame = screen.frame
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        screenFrame = frame
        state.closeness = 0
        state.spots = spots.map { CGPoint(x: $0.x - frame.minX, y: frame.maxY - $0.y) }
        state.nearest = nil
        panel.orderFrontRegardless()
        withAnimation(.easeOut(duration: GlassConfig.dragHintFadeSeconds)) { state.shown = true }
    }

    private var screenFrame = CGRect.zero

    /// The bubble is here (screen coordinates): the nearer the snap spot, the
    /// stronger its glow.
    func approach(_ point: CGPoint) {
        guard let i = state.nearest, i < state.spots.count else { return }
        let p = CGPoint(x: point.x - screenFrame.minX, y: screenFrame.maxY - point.y)
        let s = state.spots[i]
        let c = 1 - min(hypot(p.x - s.x, p.y - s.y) / GlassConfig.dragHintGlowReach, 1)
        if abs(c - state.closeness) > 0.01 { state.closeness = c }
    }

    /// Brighten the spot a drop would land on.
    func highlight(_ i: Int?) {
        if i != state.nearest { withAnimation(.easeOut(duration: 0.2)) { state.nearest = i } }
    }

    func hide() {
        guard state.shown else { return }
        withAnimation(.easeOut(duration: GlassConfig.dragHintFadeSeconds)) { state.shown = false }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(GlassConfig.dragHintFadeSeconds))
            guard let self, !self.state.shown else { return }
            self.panel.orderOut(nil)
        }
    }
}

private struct DragHintsView: View {
    let state: DragHints.State

    var body: some View {
        let d = 2 * GlassConfig.radius
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(state.spots.enumerated()), id: \.offset) { i, p in
                let near = i == state.nearest
                // The spot it will snap to: a soft glow around it.
                RadialGradient(colors: [Color.white.opacity(GlassConfig.dragHintGlow + GlassConfig.dragHintGlowClose * state.closeness), .clear],
                               center: .center, startRadius: d / 2 * 0.6,
                               endRadius: d * GlassConfig.dragHintGlowSize / 2)
                    .frame(width: d * GlassConfig.dragHintGlowSize, height: d * GlassConfig.dragHintGlowSize)
                    .opacity(near ? 1 : 0)
                    .scaleEffect(near ? 1 : 0.7)
                    .position(p)
                Circle()
                    .fill(Color(nsColor: .systemGray).opacity(near ? GlassConfig.dragHintNearFill : GlassConfig.dragHintFill))
                    // The snap spot: a glassy light edge, brighter at the top.
                    .overlay {
                        Circle()
                            .strokeBorder(LinearGradient(colors: [.white.opacity(GlassConfig.dragHintRim), .white.opacity(GlassConfig.dragHintRim * 0.2)],
                                                         startPoint: .top, endPoint: .bottom), lineWidth: 1)
                            .opacity(near ? 1 : 0)
                    }
                    .frame(width: d, height: d)
                    .position(p)
            }
        }
        .opacity(state.shown ? 1 : 0)
        .allowsHitTesting(false)
    }
}
