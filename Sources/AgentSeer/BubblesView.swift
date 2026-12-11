import AgentSeerCore
import SwiftUI

/// The agents: one bubble for all of them, in the most important state.
/// Hovering it shows each agent (a pill for one, a card listing several).
struct BubblesView: View {
    let slots: [BubbleSlot]
    /// Which window corner it's on: the small bubbles sit on the side facing in.
    var spot: WindowCornerSpot = .bottomRight
    /// Near the screen edge: small bubbles stay in the quarter facing in.
    var tight = false
    /// The bubble under the mouse: `BubblesView.bigID` or a slot id.
    var hoveredID: String? = nil
    /// Popping off one window and growing back on the next.
    var hop: HopPhase = .shown
    /// What the hovered bubble says.
    var hoverLabel: HoverLabel? = nil
    /// Each small bubble's agent-type icon, by slot id (none = no icons).
    var icons: [String: String] = [:]
    /// Bumped when the docked run merges back in: one soft pulse and ripple.
    var rejoinPulse = 0
    /// Changes since the card was last opened: the badge's number.
    var unseen = 0
    /// Being pressed: dips a little.
    var pressed = false

    /// Hover/click id of the big bubble.
    static let bigID = "group"

    /// Size of the panel: one cell, plus room on both sides and below for the
    /// hover card, which opens towards the window's middle (left or right, up
    /// or down, depending on the corner).
    static var size: CGSize {
        CGSize(width: 2 * GlassConfig.hoverRoom + Config.panelSize,
               height: GlassConfig.cardRoomAbove + Config.panelSize + GlassConfig.cardRoomBelow)
    }

    /// What VoiceOver reads for the bubble: "Agent Seer, 3 runs: 1 needs input, 2 working".
    static func spokenSummary(_ slots: [BubbleSlot]) -> String {
        let runs = slots.filter { $0.sessionID != nil }
        guard !runs.isEmpty else { return "Agent Seer, \(GlassConfig.emptyTitle.lowercased())" }
        let order: [AgentState] = [.needsInput, .error, .finished, .working, .idle]
        let parts = order.compactMap { state -> String? in
            let n = runs.filter { $0.state == state }.count
            return n == 0 ? nil : "\(n) \(state.menuTitle.lowercased())"
        }
        return "Agent Seer, \(runs.count) run\(runs.count == 1 ? "" : "s"): " + parts.joined(separator: ", ")
    }

    /// x of the bubble's cell inside the panel.
    static func anchorPanelX(_ axis: StackAxis) -> Double { GlassConfig.hoverRoom }

    var body: some View {
        let bigState = AgentGroup.combined(slots.map(\.state))
        let bigHovered = hoveredID == Self.bigID

        // No GlassEffectContainer: in one, macOS morphs the bubbles' glass into
        // each other when a pill changes shape, which drew ghost shapes.
        Group {
            ZStack {
                GlassPillView(
                    state: bigState,
                    noAgent: slots.allSatisfy { $0.sessionID == nil },
                    label: bigHovered ? hoverLabel : nil,
                    spot: spot,
                    rejoinPulse: rejoinPulse
                )
                .zIndex(bigHovered ? 20 : 1)
                CountBadge(count: unseen)
                    .offset(x: CountBadge.spot.x, y: CountBadge.spot.y)
                    .opacity(unseen > 0 && !bigHovered ? 1 : 0)
                    .scaleEffect(unseen > 0 && !bigHovered ? 1 : 0.5)
                    .animation(.spring(response: 0.3, dampingFraction: 0.7), value: unseen > 0 && !bigHovered)
                    .allowsHitTesting(false)
                    .zIndex(30)
            }
            .scaleEffect(pressed ? GlassConfig.pressScale : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.6), value: pressed)
            .modifier(BubbleEffect(grow: hop.grow, pop: hop.pop))
            // Lift it off the panel's bottom edge, centred in its cell.
            .padding(.bottom, Config.bubbleBottomPadding)
            .frame(width: Config.panelSize, height: Config.panelSize, alignment: .bottom)
            .offset(x: Self.anchorPanelX(.column))
        }
        .padding(.top, GlassConfig.cardRoomAbove)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spokenSummary(slots))
        .accessibilityHint("The Agent Seer menu in the menu bar lists every run.")
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .animation(.spring(response: GlassConfig.growSpringResponse, dampingFraction: GlassConfig.growSpringDamping), value: slots.map(\.id))
        .animation(.spring(response: GlassConfig.growSpringResponse, dampingFraction: GlassConfig.growSpringDamping), value: spot)
        .animation(.spring(response: GlassConfig.growSpringResponse, dampingFraction: GlassConfig.growSpringDamping), value: tight)
    }
}

/// Moving to another window: pop off the old one, then grow back on the new one.
enum HopPhase {
    case shown, popped, waiting
    var grow: Double { self == .waiting ? 0 : 1 }
    var pop: Double { self == .popped ? 1 : 0 }
}

/// Growing in and bursting, as one animatable effect. `grow` 0 is tiny, 1 full
/// size (a spring may overshoot); it shows itself in the first part of the grow,
/// so you see it growing rather than fading. `pop` 0 is whole, 1 burst.
struct BubbleEffect: ViewModifier, Animatable {
    var grow: Double
    var pop: Double

    nonisolated var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(grow, pop) }
        set { grow = newValue.first; pop = newValue.second }
    }

    func body(content: Content) -> some View {
        let from = GlassConfig.growFromScale
        let scale = (from + (1 - from) * grow) * (1 + (GlassConfig.popScale - 1) * pop)
        let appear = min(max(grow / GlassConfig.growAppearFraction, 0), 1)
        content
            .environment(\.bubbleScale, max(scale, 0.01))
            .opacity(appear * (1 - pop))
            .blur(radius: 4 * pop)
    }
}

/// Unseen changes on the big bubble: the number in a purple-tinted glass
/// pill on its top corner.
private struct CountBadge: View {
    let count: Int

    /// Where it sits from the bubble's middle: on the rim, up and to the right.
    static var spot: CGPoint {
        let r = GlassConfig.pillSize.width / 2
        let a = GlassConfig.countBadgeAngle * .pi / 2
        return CGPoint(x: r * sin(a), y: -r * cos(a))
    }

    private var purple: Color { Color(nsColor: .systemPurple) }

    var body: some View {
        let text = count > GlassConfig.countBadgeMax ? "\(GlassConfig.countBadgeMax)+" : "\(count)"
        Text(text)
            .font(.system(size: GlassConfig.countBadgeTextSize, weight: .bold).monospacedDigit())
            .foregroundStyle(.white)
            .contentTransition(.numericText())
            .animation(.snappy, value: count)
            .padding(.horizontal, GlassConfig.countBadgePadH)
            .frame(minWidth: GlassConfig.countBadgeHeight, minHeight: GlassConfig.countBadgeHeight)
            .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)  // keeps the white number crisp on clear glass
            .glassEffect(.clear.tint(purple.opacity(GlassConfig.countBadgeTint)), in: Capsule())
            // A light edge, brighter at the top, like the bubble's rim.
            .overlay {
                Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.08)],
                                                      startPoint: .top, endPoint: .bottom), lineWidth: 0.75)
            }
            // A soft purple glow around it.
            .shadow(color: purple.opacity(GlassConfig.countBadgeGlow), radius: GlassConfig.countBadgeGlowRadius)
            .fixedSize()
    }
}
