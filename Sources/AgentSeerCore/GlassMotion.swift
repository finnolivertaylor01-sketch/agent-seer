import Foundation

/// Where one agent's glass should be after `beat` moves. The renderer animates
/// slowly from one pose to the next, then sits still until the next beat, so
/// nothing redraws between moves. Pure.
public struct GlassPose: Equatable, Sendable {
    /// Multiplies the body size.
    public var scale: Double = 1
    /// Position of the wobble pattern (formula time units).
    public var wobblePhase: Double = 0
    /// Wobble depth (0 = smooth outline).
    public var wobbleAmount: Double = 0
    /// Working droplets' angle around the body, in radians.
    public var satelliteAngle: Double = 0
    /// Working droplets' size factor (0 = melted away).
    public var satelliteWeight: Double = 0

    public init(scale: Double = 1, wobblePhase: Double = 0, wobbleAmount: Double = 0, satelliteAngle: Double = 0, satelliteWeight: Double = 0) {
        self.scale = scale
        self.wobblePhase = wobblePhase
        self.wobbleAmount = wobbleAmount
        self.satelliteAngle = satelliteAngle
        self.satelliteWeight = satelliteWeight
    }
}

/// How to get to the next pose.
public enum GlassMove: Equatable, Sendable {
    /// Slow ease in and out over this many seconds.
    case ease(seconds: Double)
    /// Soft spring.
    case spring(response: Double, damping: Double)
}

public enum GlassMotion {
    public static func pose(_ state: AgentState, beat: Int, index: Int = 0) -> GlassPose {
        let i = Double(index)
        let even = beat % 2 == 0
        var p = GlassPose()
        // Neighbours start at different points of the pattern.
        p.wobblePhase = Double(beat) * GlassConfig.wobblePhasePerBeat + i * 1.7
        p.wobbleAmount = GlassConfig.wobbleAmount(state)

        switch state {
        case .idle:
            p.scale = 1 + (even ? -1 : 1) * GlassConfig.idleBreathAmount
        case .working:
            p.scale = 1 + (even ? -1 : 1) * GlassConfig.workingBreathAmount
            p.satelliteWeight = 1
            p.satelliteAngle = Double(beat) * GlassConfig.satelliteAnglePerBeat + i
        case .needsInput:
            p.scale = 1 + (even ? -1 : 1) * GlassConfig.needsInputBreathAmount
        case .finished:
            // Beat 1 swells, beat 2 settles back; then still.
            p.scale = beat == 1 ? GlassConfig.finishedSwell : 1
            p.wobblePhase = Double(min(beat, 2)) * GlassConfig.wobblePhasePerBeat + i * 1.7
        case .error:
            // Odd beats: the wobble jumps up; even beats: it springs back.
            if !even { p.wobbleAmount = GlassConfig.errorWobbleSpike }
            p.wobblePhase = Double(beat / 2) * GlassConfig.wobblePhasePerBeat + i * 1.7
        }
        return p
    }

    /// Before moving to `beat + 1`: how long to wait, and how to move.
    /// nil: no more moves (stays still until the state changes).
    public static func next(_ state: AgentState, after beat: Int) -> (wait: Double, move: GlassMove)? {
        let move = GlassMove.ease(seconds: GlassConfig.beatSeconds)
        switch state {
        case .finished:
            switch beat {
            case 0: return (0, .ease(seconds: 0.35))
            case 1: return (0.35, .spring(response: GlassConfig.finishedSpringResponse, damping: GlassConfig.finishedSpringDamping))
            default: return nil
            }
        case .error:
            // Quick jump up, then a soft springy settle, then a long rest.
            return beat % 2 == 0
                ? (beat == 0 ? 0.3 : GlassConfig.restSeconds(.error), .ease(seconds: 0.15))
                : (0.15, .spring(response: GlassConfig.errorSpringResponse, damping: GlassConfig.errorSpringDamping))
        case .idle, .working, .needsInput:
            // The first move starts right away; then each one after the last finishes, plus a rest.
            return (beat == 0 ? 0 : GlassConfig.beatSeconds + GlassConfig.restSeconds(state), move)
        }
    }
}

extension GlassMove {
    /// Seconds until the move has visibly settled.
    public var duration: Double {
        switch self {
        case .ease(let seconds): seconds
        case .spring(let response, let damping): 4.6 / (damping * 2 * .pi / response)
        }
    }

    /// How far along the move is (0 = start, 1 = end; a spring overshoots a little).
    public func progress(at elapsed: Double) -> Double {
        let t = min(max(elapsed, 0), duration)
        switch self {
        case .ease(let seconds):
            let x = seconds > 0 ? t / seconds : 1
            return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2  // ease in and out
        case .spring(let response, let damping):
            guard elapsed < duration else { return 1 }
            let w = 2 * .pi / response, z = min(damping, 0.999)
            let wd = w * (1 - z * z).squareRoot()
            return 1 - exp(-z * w * t) * (cos(wd * t) + z * w / wd * sin(wd * t))
        }
    }
}

extension GlassPose {
    /// Part-way from `a` to `b`.
    public static func mix(_ a: GlassPose, _ b: GlassPose, _ f: Double) -> GlassPose {
        func m(_ x: Double, _ y: Double) -> Double { x + (y - x) * f }
        return GlassPose(
            scale: m(a.scale, b.scale),
            wobblePhase: m(a.wobblePhase, b.wobblePhase),
            wobbleAmount: m(a.wobbleAmount, b.wobbleAmount),
            satelliteAngle: m(a.satelliteAngle, b.satelliteAngle),
            satelliteWeight: m(a.satelliteWeight, b.satelliteWeight)
        )
    }
}
