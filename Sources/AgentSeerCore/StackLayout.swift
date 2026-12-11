/// Which way a stack of bubbles grows from the first bubble.
public enum StackAxis: Equatable, Sendable {
    /// In a row: -1 leftwards, +1 rightwards. Used on a window edge.
    case row(direction: Double)
    /// In a column going up. Used in the screen corner.
    case column

    public init(mode: PlacementMode, direction: Double) {
        self = mode == .corner || mode == .hidden ? .column : .row(direction: direction)
    }
}

/// How much room a stack of bubbles needs beside the first one. Pure.
public enum StackLayout {
    /// Distance between neighbouring bubbles, in points.
    static func step(_ axis: StackAxis) -> Double {
        switch axis {
        case .row: Config.stackRowSpacing
        case .column: Config.stackColumnSpacing
        }
    }

    /// How far a full stack reaches beyond the first bubble's panel, in points.
    public static func maxExtent(_ axis: StackAxis) -> Double {
        let n = Double(max(Config.maxVisibleBubbles - 1, 0))
        switch axis {
        case .row: return n * step(axis) + Config.stackNudge
        case .column: return n * step(axis)
        }
    }
}
