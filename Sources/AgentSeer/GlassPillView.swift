import AgentSeerCore
import AppKit
import SwiftUI

/// One bubble of Liquid Glass, tinted by state, with its hover card. Sits
/// inside a `GlassEffectContainer` (the stack provides one) so it melts into
/// its neighbours.
struct GlassPillView: View {
    let state: AgentState
    /// Place in the stack, so neighbours don't move in step.
    var index: Int = 0
    /// The "no agents running" bubble: grey.
    var noAgent: Bool = false
    /// Hovered: grow into a pill that says this.
    var label: HoverLabel? = nil
    /// Size: the big bubble by default; the small ones around it are smaller.
    var radius: Double = GlassConfig.radius
    /// No breathing or other motion (the small bubbles: cheaper, calmer).
    var still: Bool = false
    /// Tucked away to nothing (small bubbles while the big one is hovered).
    var shrink: Double = 1
    /// SF Symbol shown in the middle when not hovered (the kind of agent).
    var icon: String? = nil
    /// Which corner it sits in: the hover card opens towards the window's middle.
    var spot: WindowCornerSpot = .bottomRight
    /// Bumped when the docked run merges back in: a faint ripple off its edge.
    var rejoinPulse = 0
    /// The last label, kept while the pill shrinks back so the text can fade.
    @State private var shownLabel: HoverLabel?
    /// How much of the hover text has been typed in, 0...1.
    @State private var typed: Double = 1
    /// Growing in or bursting: resizes the real glass shape (the system glass
    /// ignores a scaleEffect), set per frame by `BubbleEffect`.
    @Environment(\.bubbleScale) private var bubbleScale
    /// Light or dark mode: the card looks different in each.
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How strong the dim behind text on clear glass is (none without text).
    private func legibilityDim(light: Bool, clear: Bool) -> Double {
        guard label != nil, clear else { return 0 }
        let base = light ? GlassConfig.legibilityDimLight : GlassConfig.legibilityDimDark
        return base * (contrast == .increased ? GlassConfig.legibilityContrastBoost : 1)
    }

    /// The move in progress: from one pose to the next. nil = sitting still.
    @State private var from = GlassPose()
    @State private var to = GlassPose()
    @State private var move: GlassMove?
    @State private var moveStart = Date()

    var body: some View {
        // Redraws only during a move, at most 30 times a second.
        TimelineView(.animation(minimumInterval: 1 / GlassConfig.maxFramesPerSecond, paused: move == nil)) { context in
            let f = move.map { $0.progress(at: context.date.timeIntervalSince(moveStart)) } ?? 1
            shape(GlassPose.mix(from, to, f))
        }
        .frame(width: GlassConfig.bodyBox.width, height: GlassConfig.bodyBox.height)
        // Spring only when the shape changes (opening, closing, more rows), not
        // on every tick of the run times: a spring restarted each second never
        // settles, and kept redrawing the card.
        .animation(.spring(response: GlassConfig.hoverSpringResponse, dampingFraction: GlassConfig.hoverSpringDamping), value: label?.shapeKey)
        .animation(.spring(response: GlassConfig.hoverSpringResponse, dampingFraction: GlassConfig.hoverSpringDamping), value: shrink)
        .onChange(of: label, initial: true) { old, new in
            if let new { shownLabel = new }
            // Closed: type out as it goes.
            if new == nil, old != nil {
                withAnimation(.linear(duration: GlassConfig.typeOutSeconds)) { typed = 0 }
            }
            // Just opened (a card, or a small bubble's label): type the text in,
            // once it has started to open.
            if let new, old == nil || new.isCard != old?.isCard {
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) { typed = 0 }
                // A steady pace per letter, so longer text takes longer to type.
                let seconds = min(Double(max(new.longestText, 12)) * GlassConfig.typeSecondsPerLetter, GlassConfig.typeMaxSeconds)
                withAnimation(.linear(duration: seconds).delay(GlassConfig.typeDelaySeconds)) { typed = 1 }
            }
        }
        .task(id: state) {
            // Each state runs its own sequence of slow moves; a new state restarts it
            // from wherever the glass is now.
            if still { return }
            // Only short motion set off by something happening (finishing: one
            // swell and back). No ongoing breathing: it costs CPU all the time.
            guard !reduceMotion, GlassConfig.continuousMotion || state == .finished else {
                if move != nil || to != GlassPose() { go(to: GlassPose(), by: .ease(seconds: GlassConfig.colourFadeSeconds)) }
                try? await Task.sleep(for: .seconds(GlassConfig.colourFadeSeconds))
                if !Task.isCancelled { move = nil }
                return
            }
            var beat = 0
            go(to: GlassMotion.pose(state, beat: 0, index: index), by: .ease(seconds: GlassConfig.colourFadeSeconds))
            while let step = GlassMotion.next(state, after: beat) {
                try? await Task.sleep(for: .seconds(max(step.wait, GlassConfig.colourFadeSeconds * (beat == 0 ? 1 : 0))))
                if Task.isCancelled { return }
                beat += 1
                go(to: GlassMotion.pose(state, beat: beat, index: index), by: step.move)
                try? await Task.sleep(for: .seconds(step.move.duration))
                if Task.isCancelled { return }
                move = nil  // settled: stop redrawing
            }
        }
    }

    private func go(to pose: GlassPose, by newMove: GlassMove) {
        let now = Date()
        // Start from where it is right now, even mid-move.
        let current = move.map { GlassPose.mix(from, to, $0.progress(at: now.timeIntervalSince(moveStart))) } ?? to
        from = current
        to = pose
        moveStart = now
        move = newMove
    }

    /// Which gradient palette, picked from the menu bar menu.
    @AppStorage(GlassConfig.gradientPaletteKey) private var paletteIndex = GlassConfig.gradientPalette

    /// Status colours win; otherwise the palette from the menu (grey with no agents).
    private var palette: [Color] {
        let all = GlassConfig.gradientPalettes
        let stops: [(Double, Double, Double)] = switch state {
        case .error: GlassConfig.errorGradient
        case .finished: GlassConfig.finishedGradient
        case .needsInput: GlassConfig.needsInputGradient
        default: all[min(max(noAgent ? GlassConfig.noAgentPalette : paletteIndex, 0), all.count - 1)]
        }
        return stops.map { Color(red: $0.0, green: $0.1, blue: $0.2) }
    }

    private func shape(_ p: GlassPose) -> some View {
        let light = colorScheme == .light
        let card = label?.isCard == true
        let expandedCard = card && label?.expanded == true
        // Clear in light and dark (the text's halo keeps it legible). Frosted
        // glass changes shade with the page behind it, but the text colour
        // can't, so it's only used with Reduce Transparency on.
        let clearGlass = GlassConfig.useClearGlass && !reduceTransparency
        let glass = (clearGlass ? Glass.clear : Glass.regular).tint(Self.tint(state))
        let r = radius * bubbleScale * max(shrink, 0.01)
        let box = GlassConfig.bodyBox
        // Hovered, the round bubble stretches left into a pill around the text.
        // With a list of agents it also grows upward into a card.
        let stretch = label?.stretch(radius: radius) ?? 0
        let lift = label?.lift(radius: radius) ?? 0
        let width = box.width + stretch
        let height = box.height + lift
        let pillR = GlassConfig.pillHalfWidth * r * p.scale
        let pill = PillShape(radius: pillR, stretch: stretch, lift: lift, corner: card ? GlassConfig.cardCornerRadius : pillR)
        // The gradient turns around the round end, not the middle of the pill.
        // Which way it opens: away from the corner (x: -1 left, y: -1 up).
        let dx: Double = spot.isRight ? -1 : 1
        let dy: Double = spot.isBottom ? -1 : 1
        let endX = box.width / 2 / width, endY = box.height / 2 / height
        let colours = AngularGradient(colors: palette, center: UnitPoint(x: spot.isRight ? 1 - endX : endX, y: spot.isBottom ? 1 - endY : endY))
        let pad = GlassConfig.shadowRadius * 3 + GlassConfig.shadowOffsetY
        let c = GlassConfig.shadowColour
        return ZStack {
            // Soft shadow below, so the bubble stands off a white page. Only the
            // outside shows: the inside is cut away so it doesn't darken the glass.
            // Drawn in a bigger box so the blur isn't clipped.
            pill.fill(Color(red: c.0, green: c.1, blue: c.2))
                .blur(radius: GlassConfig.shadowRadius)
                .offset(y: GlassConfig.shadowOffsetY)
                .opacity((light ? GlassConfig.lightShadowOpacity : GlassConfig.shadowOpacity) * (card ? GlassConfig.cardShadowStrength : 1))
                .frame(width: width + 2 * pad, height: height + 2 * pad)
                .mask(Rectangle().overlay(pill.blendMode(.destinationOut)).compositingGroup())
                .drawingGroup()  // drawn on the GPU, not by the CPU each frame
                .frame(width: width, height: height)
            // Colour under the glass: the glass refracts and lights it.
            pill.fill(colours)
                .opacity(GlassConfig.gradientFillOpacity)
                .blur(radius: r * GlassConfig.gradientFillBlur)
                .mask(pill)
                // The swirl (a conic gradient) is slow to draw on the CPU: GPU.
                .drawingGroup()
            // The card is smoked glass, as in the design: dark under the glass.
            pill.fill(Color.black.opacity(card && !light ? (expandedCard ? GlassConfig.expandedDarkness : GlassConfig.cardDarkness) : 0))
            // Text on clear glass: a soft dim behind it, so it reads over busy
            // pages (dark mode darkens, light mode lightens).
            pill.fill((light ? Color.white : Color.black).opacity(legibilityDim(light: light, clear: clearGlass)))
            // The glass. The text and icon go on top of it (below), not inside,
            // so the glass doesn't frost them.
            Color.clear
                .frame(width: width, height: height)
                .glassEffect(glass, in: pill)
            // Hovered: a faint brightening and a clearer edge, stronger once
            // clicked open.
            let wash = label?.boxHovered == true ? GlassConfig.cardHoverWash : label?.lightHover == true ? GlassConfig.hoverWashLight : 0
            let edge = label?.boxHovered == true ? GlassConfig.cardHoverEdge : label?.lightHover == true ? GlassConfig.hoverEdgeLight : 0
            pill.fill(Color.white.opacity(wash))
            pill.stroke(Color.white.opacity(edge), lineWidth: 1)
            pill.stroke(colours, lineWidth: GlassConfig.gradientRimWidth)
                .opacity(GlassConfig.gradientRimOpacity)
                .drawingGroup()
            // Rejoin: a faint light edge rippling out from the shape it has now
            // (round, stretched or a card). Runs once per merge; idle otherwise.
            pill.stroke(Color.white, lineWidth: 1)
                .keyframeAnimator(initialValue: 0.0, trigger: rejoinPulse) { ring, t in
                    // The same few points out on every side, whatever its size.
                    let out = 2 * GlassConfig.rejoinRingGrow * t
                    ring
                        .scaleEffect(x: 1 + out / max(2 * pillR + stretch, 1), y: 1 + out / max(2 * pillR + lift, 1))
                        .opacity(GlassConfig.rejoinRingOpacity * (1 - t) * min(t * 8, 1))
                } keyframes: { _ in
                    CubicKeyframe(1.0, duration: GlassConfig.rejoinSeconds)
                }
            ZStack {
                labelText(r: radius)
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: radius * GlassConfig.iconSizeFraction, weight: .medium))
                        .foregroundStyle(.primary)
                        .offset(x: -dx * stretch / 2, y: -dy * lift / 2)
                        .opacity(label == nil ? shrink : 0)
                        .animation(.easeOut(duration: 0.15), value: label == nil)
                }
            }
            .frame(width: width, height: height)
            // Inside the bubble's outline as it is right now: text typing out
            // while the card shrinks never shows outside it.
            .clipShape(pill)
            // Resizable card: small glass grabbers just past its side edges
            // (both when expanded, it grows both ways; else the far one).
            if card, let label {
                let reach = pillR + stretch / 2 + GlassConfig.resizeGrabberGap + GlassConfig.resizeGrabberWidth / 2
                ForEach(label.expanded ? [-1.0, 1.0] : [dx], id: \.self) { side in
                    let hot = label.grabberHot
                    Capsule()
                        .fill(Color.white.opacity(hot ? GlassConfig.resizeGrabberHotFill : 0.12))
                        .glassEffect(.regular, in: Capsule())
                        .frame(width: GlassConfig.resizeGrabberWidth, height: GlassConfig.resizeGrabberHeight)
                        .scaleEffect(hot ? GlassConfig.resizeGrabberHotScale : 1)
                        .offset(x: side * reach)
                        .opacity(label.grabbers ? (hot ? GlassConfig.resizeGrabberHotOpacity : GlassConfig.resizeGrabberOpacity) : 0)
                        .animation(.easeOut(duration: GlassConfig.resizeGrabberFadeSeconds), value: label.grabbers)
                        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hot)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(width: width, height: height)
        .keyframeAnimator(initialValue: 0.0, trigger: rejoinPulse) { view, t in
            view.scaleEffect(1 + GlassConfig.rejoinSwell * sin(t * .pi))
        } keyframes: { _ in
            CubicKeyframe(1.0, duration: GlassConfig.rejoinSeconds)
        }
        // Keep the round end where the bubble is; the card grows towards the
        // window's middle.
        .offset(x: dx * stretch / 2, y: dy * lift / 2)
        .animation(.easeInOut(duration: GlassConfig.colourFadeSeconds), value: state)
    }

    /// Name and status, left-aligned inside the pill. Fades in once the pill has
    /// opened and out as it closes.
    private func labelText(r: Double) -> some View {
        let box = GlassConfig.bodyBox
        let list = shownLabel?.isList == true
        let leading: Double = box.width / 2 - r + (list ? HoverLabel.listPadH : GlassConfig.hoverTextLeading * r)
        let top: Double = list ? box.height / 2 - r + HoverLabel.listPadV : 0
        let fade: Animation = label == nil ? .easeOut(duration: 0.1).delay(GlassConfig.typeOutSeconds) : .easeIn(duration: 0.05)
        return ZStack(alignment: list ? .topLeading : .leading) {
            Color.clear
            if let text = shownLabel {
                text.content(typed: typed)
                // A small bubble's label types in and out as a whole.
                .modifier(TypeMask(fraction: text.isCard ? 1 : typed))
                .modifier(LegibilityHalo())
                .frame(width: text.textWidth, alignment: .leading)
                .padding(.leading, leading)
                .padding(.top, top)
                .opacity(label == nil ? 0 : 1)
                // Shows at once: the typing-in is the reveal.
                // Closing: gone once it has typed out.
                .animation(fade, value: label == nil)
            }
        }
    }

    /// A row's colour in the hover card.
    static func cardColour(_ state: AgentState) -> Color {
        // Apple's system colours: each has light, dark and high-contrast
        // versions, picked for whatever the Mac is set to.
        let base: NSColor = switch state {
        case .working: .systemPurple
        case .needsInput: .systemOrange
        case .finished: .systemGreen
        case .error: .systemRed
        case .idle: .systemGray
        }
        return Color(nsColor: NSColor(name: nil) { appearance in
            let light = [.aqua, .accessibilityHighContrastAqua].contains(
                appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]))
            if !light, state == .working {
                let c = GlassConfig.cardWorkingColourDark
                return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
            }
            var resolved = base
            appearance.performAsCurrentDrawingAppearance { resolved = base.usingColorSpace(.sRGB) ?? base }
            // Light mode: a touch darker, so the colours read on light glass.
            guard light, state != .idle else { return resolved }
            return resolved.blended(withFraction: GlassConfig.cardLightColourDarken, of: .black) ?? resolved
        })
    }

    /// Status colour at its tint strength. nil = clear glass.
    static func tint(_ state: AgentState) -> Color? {
        let amount = GlassConfig.tint(state).amount * GlassConfig.statusTintStrength
        guard amount > 0 else { return nil }
        return colour(state).opacity(amount)
    }

    /// System colours, so they adapt to light and dark mode.
    static func colour(_ state: AgentState) -> Color {
        switch state {
        case .idle: Color(red: GlassConfig.tint(.idle).red, green: GlassConfig.tint(.idle).green, blue: GlassConfig.tint(.idle).blue)
        case .working: Color(nsColor: .systemBlue)
        case .needsInput: Color(nsColor: .systemOrange)
        case .finished: Color(nsColor: .systemGreen)
        case .error: Color(nsColor: .systemRed)
        }
    }
}

extension EnvironmentValues {
    @Entry var bubbleScale: Double = 1
}
