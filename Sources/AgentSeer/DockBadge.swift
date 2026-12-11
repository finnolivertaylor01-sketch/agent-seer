import AgentSeerCore
import AppKit
import SwiftUI

/// The run you're viewing, ripped out of the bubble's card: a small glass
/// strip (its icon and status) hanging on its window's top corner. It flies
/// out of the bubble when you arrive and glides back in when you leave.
/// Clicks pass through.
@MainActor
final class DockBadge {
    struct Row: Equatable {
        var icon: String
        var name: String
        var status: String
        var colour: Color
    }

    /// Which end of the strip sits on the point it's placed at.
    enum Pin { case leading, trailing, centre }

    @Observable final class State {
        var row = Row(icon: AgentKind.code.symbol, name: "", status: "", colour: .clear)
        var pin = Pin.trailing
        var scale: Double = GlassConfig.dockFlyStartScale
        var opacity: Double = 0
        /// How much of its status shows (types in as it lands, out as it leaves).
        var typed: Double = 0
        /// Folded into a little round bubble (on its way back in).
        var round = false
        /// Mirrors the open card's stage: 2 and up, the name goes.
        var level = 0
        /// Widest the name gets: grows with the card dragged wider (the strip
        /// stops once the whole name shows).
        var nameMax = GlassConfig.cardNameMaxWidth
    }

    /// Light or dark (nil: like the Mac), as the bubble.
    var appearance: NSAppearance? {
        didSet { panel.appearance = appearance }
    }

    /// It has merged back into the big bubble (for its ripple).
    var onRejoin: (() -> Void)?

    private let state = State()
    private var dockedID: String?
    private var flight = 0
    private var inFlight = false
    /// Where it should be now (kept up to date mid-flight, applied on landing).
    private var latest: (target: CGPoint, pin: Pin)?
    /// Where it's gliding to alongside the bubble (full screen, menu bar).
    private var glideTarget: CGRect?
    typealias Glide = (seconds: Double, curve: (Double, Double, Double, Double))

    /// Room around the strip on every side, so its blurred shadow fades out
    /// before the panel's edge (no hard cut).
    static let shadowRoom = 3 * GlassConfig.shadowRadius + GlassConfig.shadowOffsetY
    private static let size = CGSize(width: GlassConfig.dockPanelWidth + 2 * shadowRoom,
                                     height: GlassConfig.dockStripHeight + 2 * shadowRoom)
    private lazy var panel: OverlayPanel = {
        let p = OverlayPanel(size: Self.size.width)
        p.setContentSize(Self.size)
        p.ignoresMouseEvents = true
        p.contentView = NSHostingView(rootView: DockStripView(state: state))
        return p
    }()

    /// - Parameters:
    ///   - target: where it docks (the `pin` end of the strip, its middle).
    ///     nil if there's no window.
    ///   - origin: the main bubble's centre, where it flies from and back to.
    ///   - glide: the bubble is gliding there: glide along, the same way.
    func update(runID: String?, row: Row?, target: CGPoint?, pin: Pin, origin: CGPoint, glide: Glide? = nil, level: Int = 0,
                nameMax: Double = GlassConfig.cardNameMaxWidth) {
        if state.nameMax != nameMax { state.nameMax = nameMax }
        if state.level != level {
            withAnimation(.spring(response: GlassConfig.shrinkPopResponse, dampingFraction: GlassConfig.shrinkPopDamping)) {
                state.level = level
            }
        }
        guard let runID, let row, let target else { latest = nil; flyBack(to: origin); return }
        latest = (target, pin)
        if runID != dockedID {
            let next: () -> Void = { [weak self] in self?.flyOut(runID: runID, row: row, from: origin, to: target, pin: pin) }
            if dockedID != nil { flyBack(to: origin, then: next) } else { next() }
            return
        }
        if state.row != row { withAnimation(.easeOut(duration: 0.25)) { state.row.colour = row.colour; state.row.icon = row.icon }; state.row.status = row.status; state.row.name = row.name }
        guard !inFlight else { return }
        let frame = Self.frame(at: target, pin: pin)
        if state.pin != pin {
            slide(to: frame, pin: pin)
            return
        }
        guard panel.frame != frame, frame != glideTarget else { return }
        if let glide {
            glideTarget = frame
            animateFrame(to: frame, seconds: glide.seconds, curve: glide.curve) { [weak self] in
                if self?.glideTarget == frame { self?.glideTarget = nil }
            }
        } else {
            glideTarget = nil
            panel.setFrame(frame, display: false)
        }
    }

    /// Out of the bubble: seen the whole way, growing as it goes, landing
    /// with a little overshoot.
    private func flyOut(runID: String, row: Row, from origin: CGPoint, to target: CGPoint, pin: Pin) {
        flight += 1
        let mine = flight
        dockedID = runID
        state.row = row
        state.pin = pin
        panel.setFrame(Self.frame(at: origin, pin: pin == .leading ? .leading : .trailing, centredOn: true), display: false)
        state.scale = GlassConfig.dockFlyStartScale
        state.opacity = 0
        state.round = false
        panel.orderFrontRegardless()
        inFlight = true
        let t = GlassConfig.dockFlySeconds
        withAnimation(.easeOut(duration: 0.1)) { state.opacity = 1 }
        state.typed = 0
        // Types as it grows, done by the time it lands, so the text keeps up
        // with the strip instead of trailing empty glass.
        withAnimation(.linear(duration: min(Double(row.name.count + row.status.count) * GlassConfig.typeSecondsPerLetter,
                                            t * GlassConfig.dockTypeFraction))
            .delay(t * GlassConfig.dockTypeDelayFraction)) { state.typed = 1 }
        withAnimation(.spring(response: t, dampingFraction: 0.72)) { state.scale = 1 }
        animateFrame(to: Self.frame(at: target, pin: pin), seconds: t, curve: GlassConfig.dockFlyCurve) { [weak self] in
            guard let self, mine == self.flight else { return }
            self.inFlight = false
            // The window moved or resized on the way: catch up.
            if let latest = self.latest {
                self.state.pin = latest.pin
                let frame = Self.frame(at: latest.target, pin: latest.pin)
                if self.panel.frame != frame {
                    self.animateFrame(to: frame, seconds: 0.15, curve: (0.25, 0.1, 0.25, 1)) {}
                }
            }
        }
    }

    /// To the window's other corner: the panel moves and the strip crosses it
    /// on the same curve, so the strip travels in one smooth line.
    private func slide(to frame: CGRect, pin: Pin) {
        flight += 1
        let mine = flight
        inFlight = true
        let t = GlassConfig.dockSlideSeconds
        let c = GlassConfig.dockSlideCurve
        withAnimation(.timingCurve(c.0, c.1, c.2, c.3, duration: t)) { state.pin = pin }
        animateFrame(to: frame, seconds: t, curve: c) { [weak self] in
            guard let self, mine == self.flight else { return }
            self.inFlight = false
            if let latest = self.latest {
                let frame = Self.frame(at: latest.target, pin: latest.pin)
                if latest.pin != self.state.pin { self.slide(to: frame, pin: latest.pin) }
                else if self.panel.frame != frame { self.panel.setFrame(frame, display: false) }
            }
        }
    }

    /// Gone at once, no flight back (you switched window).
    func vanish() {
        guard dockedID != nil || panel.isVisible else { return }
        flight += 1
        dockedID = nil
        inFlight = false
        latest = nil
        glideTarget = nil
        panel.orderOut(nil)
    }

    /// Back into the bubble: a smooth glide, shrinking as it goes, fading only
    /// at the very end as it merges.
    private func flyBack(to origin: CGPoint, then next: (() -> Void)? = nil) {
        guard dockedID != nil else { next?(); return }
        flight += 1
        let mine = flight
        dockedID = nil
        inFlight = true
        let t = GlassConfig.dockReturnSeconds
        // Fold: the words type out as it rounds into a little bubble…
        withAnimation(.linear(duration: GlassConfig.typeOutSeconds)) { state.typed = 0 }
        withAnimation(.spring(response: GlassConfig.dockFoldSeconds, dampingFraction: 0.85)) {
            state.round = true
            state.scale = GlassConfig.dockFoldScale
        }
        // …which glides down into the big bubble, shrinking into it, and fades
        // only as it merges.
        withAnimation(.easeIn(duration: t * 0.5).delay(t * 0.5)) { state.scale = GlassConfig.dockFlyStartScale }
        withAnimation(.easeIn(duration: t * 0.2).delay(t * 0.8)) { state.opacity = 0 }
        let pin: Pin = state.pin == .leading ? .leading : .trailing
        animateFrame(to: Self.frame(at: origin, pin: pin, round: true), seconds: t, curve: GlassConfig.dockReturnCurve) { [weak self] in
            guard let self, mine == self.flight else { return }
            self.inFlight = false
            self.onRejoin?()
            if let next { next() } else { self.panel.orderOut(nil) }
        }
    }

    private func animateFrame(to frame: CGRect, seconds: Double, curve: (Double, Double, Double, Double),
                              done: @escaping @MainActor () -> Void) {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.setFrame(frame, display: true)
            done()
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = seconds
            context.timingFunction = CAMediaTimingFunction(controlPoints: Float(curve.0), Float(curve.1), Float(curve.2), Float(curve.3))
            panel.animator().setFrame(frame, display: true)
        } completionHandler: {
            MainActor.assumeIsolated { done() }
        }
    }

    /// The panel's frame so the strip's `pin` end sits on `point`. With
    /// `centredOn`, the (shrunken) strip's middle sits on it instead, roughly:
    /// at its small start scale it's about a short strip's half width in.
    /// With `round`, the folded round bubble's middle sits on it.
    private static func frame(at point: CGPoint, pin: Pin, centredOn: Bool = false, round: Bool = false) -> CGRect {
        let nudge = round ? GlassConfig.dockStripHeight / 2 : centredOn ? 30.0 : 0
        let x = switch pin {
        case .leading: point.x - nudge - shadowRoom
        case .trailing: point.x - size.width + nudge + shadowRoom
        case .centre: point.x - size.width / 2
        }
        return CGRect(x: x, y: point.y - size.height / 2, width: size.width, height: size.height)
    }
}

private struct DockStripView: View {
    let state: DockBadge.State
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    /// The strip's full width (to fold from and unfold to).
    @State private var natural: Double = 0

    var body: some View {
        let row = state.row
        let strip = HStack(spacing: GlassConfig.dockStripGap) {
            Image(systemName: row.icon)
                .font(.system(size: GlassConfig.cardIconSize * 0.7))
            // The card shrunk past names: so does the strip.
            if state.level < 2 {
                RetypedText(text: row.name)
                    .font(.system(size: GlassConfig.cardTextSize, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: state.nameMax, alignment: .leading)
                    .transition(.opacity.combined(with: .offset(x: -GlassConfig.stageSlide)))
            }
            HStack(spacing: GlassConfig.cardDotGap) {
                StatusDot(status: row.status)
                RetypedText(text: row.status)
            }
        }
        .font(.system(size: GlassConfig.cardTextSize))
        .foregroundStyle(row.colour)
        .modifier(TypeMask(fraction: state.typed))
        .modifier(LegibilityHalo())
        .fixedSize()
        .padding(.horizontal, GlassConfig.dockStripPadH)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { natural = $0 }
        // Folding: narrows to a circle (the words have typed out by then).
        .frame(width: state.round ? GlassConfig.dockStripHeight : (natural > 0 ? natural : nil),
               alignment: state.pin == .leading ? .leading : .trailing)
        .frame(height: GlassConfig.dockStripHeight)
        .clipShape(Capsule())
        // Glass behind the text (not around it), so the text stays crisp.
        // Clear, like the bubble (frosted only with Reduce Transparency).
        .background {
            let clear = !reduceTransparency
            ZStack {
                // Soft shadow below, like the bubble's: only the outside shows.
                let c = GlassConfig.shadowColour
                Capsule().fill(Color(red: c.0, green: c.1, blue: c.2))
                    .blur(radius: GlassConfig.shadowRadius)
                    .offset(y: GlassConfig.shadowOffsetY)
                    .opacity(colorScheme == .dark ? GlassConfig.shadowOpacity : GlassConfig.lightShadowOpacity)
                    .mask {
                        Rectangle().padding(-3 * GlassConfig.shadowRadius)
                            .overlay(Capsule().blendMode(.destinationOut)).compositingGroup()
                    }
                Color.clear.glassEffect(clear ? .clear : .regular, in: Capsule())
                // Clear glass: a soft dim behind the text, as on the bubble
                // (dark mode darkens, light mode lightens).
                if clear {
                    let dark = colorScheme == .dark
                    Capsule().fill((dark ? Color.black : Color.white).opacity(
                        (dark ? GlassConfig.legibilityDimDark : GlassConfig.legibilityDimLight)
                        * (contrast == .increased ? GlassConfig.legibilityContrastBoost : 1)))
                }
            }
        }
        .overlay { Capsule().stroke(row.colour.opacity(GlassConfig.dockStripEdgeOpacity), lineWidth: 1) }
        .scaleEffect(state.scale, anchor: anchor)
        .opacity(state.opacity)

        // Lined up by its pinned end; changing it glides across.
        strip.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Alignment(horizontal: anchor.x == 0 ? .leading : anchor.x == 1 ? .trailing : .center, vertical: .center))
            .padding(.horizontal, DockBadge.shadowRoom)
    }

    private var anchor: UnitPoint {
        switch state.pin {
        case .leading: .leading
        case .trailing: .trailing
        case .centre: .center
        }
    }
}
