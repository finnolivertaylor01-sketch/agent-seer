import Foundation

/// Several agents at once: one big bubble for the group, small ones around it.
public enum AgentGroup {
    /// The state the big bubble shows: needs input (orange), then finished
    /// (green), then error (red), then working, then idle.
    public static func combined(_ states: [AgentState]) -> AgentState {
        let order: [AgentState] = [.needsInput, .finished, .error, .working, .idle]
        return order.first { states.contains($0) } ?? .idle
    }

    /// Where each small bubble's centre sits, from the big bubble's centre, in
    /// points (+x right, +y up). They sit on an arc on the side facing into the
    /// window, so they stay over it.
    /// `tight`: no room past the screen edge (a screen corner, or a window
    /// corner near the edge), so they stay in the quarter facing in, in rows.
    public static func orbit(count: Int, spot: WindowCornerSpot, tight: Bool = false) -> [CGVector] {
        guard count > 0 else { return [] }
        if tight { return quarterRows(count: count, spot: spot) }
        let r = GlassConfig.smallOrbitRadius
        let start = GlassConfig.smallOrbitStartDegrees
        let span = GlassConfig.smallOrbitSpanDegrees
        let step = count > 1 ? min(GlassConfig.smallOrbitStepDegrees, span / Double(count - 1)) : 0
        // The arc is laid out for bottom right (into the window = up and left);
        // other corners mirror it.
        let sx: Double = spot.isRight ? 1 : -1
        let sy: Double = spot.isBottom ? 1 : -1
        return (0..<count).map { i in
            let a = (start + step * Double(i)) * .pi / 180
            return CGVector(dx: sx * r * cos(a), dy: sy * r * sin(a))
        }
    }

    /// Rows of small bubbles in the quarter facing into the screen (up and
    /// left for bottom right), each row further out, filled inner first.
    static func quarterRows(count: Int, spot: WindowCornerSpot) -> [CGVector] {
        let sx: Double = spot.isRight ? 1 : -1
        let sy: Double = spot.isBottom ? 1 : -1
        let from = GlassConfig.smallQuarterFromDegrees * .pi / 180
        let to = GlassConfig.smallQuarterToDegrees * .pi / 180
        let spacing = 2 * GlassConfig.smallRadius + GlassConfig.smallRowGap
        var out: [CGVector] = []
        var radius = GlassConfig.smallOrbitRadius
        while out.count < count {
            // How many fit on this row's arc, at least one.
            let fit = max(Int((to - from) * radius / spacing) + 1, 1)
            let n = min(fit, count - out.count)
            for i in 0..<n {
                let a = n == 1 ? (from + to) / 2 : from + (to - from) * Double(i) / Double(n - 1)
                out.append(CGVector(dx: sx * radius * cos(a), dy: sy * radius * sin(a)))
            }
            radius += spacing
        }
        return out
    }
}
