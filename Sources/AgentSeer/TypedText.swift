import AgentSeerCore
import AppKit
import SwiftUI

/// The small dot before a run's status. Working breathes, needing you blinks,
/// everything else holds still.
struct StatusDot: View {
    let status: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Motion { case still, pulse, blink }
    private var motion: Motion {
        if reduceMotion { return .still }
        switch status {
        case "working": return .pulse
        case "input needed": return .blink
        default: return .still
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: motion == .still)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let (scale, alpha): (Double, Double) = switch motion {
            case .still: (1, 1)
            // A slow swell, 1.6s round.
            case .pulse: { let w = (1 - cos(t * .pi * 2 / 1.6)) / 2; return (1 + 0.7 * w, 1 - 0.55 * w) }()
            // On, off, once a second.
            case .blink: (1, t.truncatingRemainder(dividingBy: 1) < 0.5 ? 1 : 0.25)
            }
            Circle()
                .frame(width: GlassConfig.cardDotSize, height: GlassConfig.cardDotSize)
                .scaleEffect(scale)
                .opacity(alpha)
        }
        .frame(width: GlassConfig.cardDotSize, height: GlassConfig.cardDotSize)
    }
}

/// Text that types itself in: shows its first `chars` characters, animating
/// as `chars` grows.
struct TypedText: View, Animatable {
    var text: String
    var chars: Double = .greatestFiniteMagnitude
    /// Set by a `TypeMask` around it (a row arriving or leaving): this share
    /// of the text shows.
    @Environment(\.typeFraction) private var fraction

    nonisolated var animatableData: Double {
        get { chars }
        set { chars = newValue }
    }

    var body: some View {
        let n = Int(min(chars, Double(text.count) * fraction).rounded(.down))
        Text(n >= text.count ? text : String(text.prefix(max(n, 0))))
    }
}

extension EnvironmentValues {
    @Entry var typeFraction: Double = 1
}

/// Types every `TypedText` inside it in or out (0 = none shown, 1 = all).
/// Only animates while it changes.
struct TypeMask: ViewModifier, Animatable {
    var fraction: Double
    nonisolated var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }
    func body(content: Content) -> some View { content.environment(\.typeFraction, fraction) }
}

extension AnyTransition {
    /// Arrives typing in, leaves typing out.
    static var typing: AnyTransition { .modifier(active: TypeMask(fraction: 0), identity: TypeMask(fraction: 1)) }
}

extension AnyTransition {
    /// A card row: types in as it arrives; leaving, it pops away fast
    /// (shrinks and fades) so it's gone before the rows below move up.
    static var rowInOut: AnyTransition {
        .asymmetric(
            insertion: .typing.animation(.linear(duration: GlassConfig.typeRowSeconds)),
            removal: AnyTransition.scale(scale: GlassConfig.rowPopScale, anchor: .leading)
                .combined(with: .opacity)
                .animation(.easeIn(duration: GlassConfig.rowPopSeconds)))
    }
}

/// A circle that stretches sideways into a capsule, centred in its frame.
/// At `stretch` 0 it's the round bubble.
struct PillShape: Shape {
    var radius: Double
    var stretch: Double
    /// Extra height, for a card (grows up from the round end).
    var lift: Double = 0
    /// Corner radius; nil = fully round ends (the radius).
    var corner: Double? = nil

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>> {
        get { AnimatablePair(AnimatablePair(radius, cornerValue), AnimatablePair(stretch, lift)) }
        set { radius = newValue.first.first; corner = newValue.first.second; stretch = newValue.second.first; lift = newValue.second.second }
    }
    private var cornerValue: Double { corner ?? radius }

    func path(in rect: CGRect) -> Path {
        let body = CGRect(x: rect.midX - radius - stretch / 2, y: rect.midY - radius - lift / 2,
                          width: 2 * radius + stretch, height: 2 * radius + lift)
        return Path(roundedRect: body, cornerRadius: min(cornerValue, radius), style: .continuous)
    }
}


/// A run's name: types in with the card, and types itself in again when it
/// changes (e.g. renamed in Claude) instead of just swapping.
struct RetypedText: View {
    var text: String
    /// How far the card's own typing-in has got.
    var chars: Double = .greatestFiniteMagnitude
    /// What's showing: the old text while it types out.
    @State private var shown: String?
    @State private var own = Double.greatestFiniteMagnitude

    var body: some View {
        TypedText(text: shown ?? text, chars: min(chars, own))
            .onChange(of: text) { old, _ in
                // Out with the old (from however much shows), then in with the new.
                let from = Double((shown ?? old).count)
                shown = shown ?? old
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) { own = min(own, from) }
                let out = min(from * GlassConfig.typeSecondsPerLetter * 0.5, GlassConfig.typeOutSeconds)
                withAnimation(.linear(duration: out)) { own = 0 } completion: {
                    shown = nil
                    let count = Double(text.count)
                    let seconds = min(count * GlassConfig.typeSecondsPerLetter, GlassConfig.typeMaxSeconds)
                    withAnimation(.linear(duration: seconds)) { own = count } completion: {
                        own = .greatestFiniteMagnitude
                    }
                }
            }
    }
}

/// A soft halo around text in the opposite colour, so it reads over any
/// page showing through clear glass (white text on a white page, say).
struct LegibilityHalo: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        // Dark only: a dark halo under light text. Light mode has none (a white
        // glow under the text looked off).
        let o = colorScheme == .dark ? GlassConfig.haloOpacity * (contrast == .increased ? GlassConfig.legibilityContrastBoost : 1) : 0
        let halo = Color.black.opacity(min(o, 1))
        content
            .shadow(color: halo, radius: GlassConfig.haloTightRadius)
            .shadow(color: halo, radius: GlassConfig.haloWideRadius)
    }
}
