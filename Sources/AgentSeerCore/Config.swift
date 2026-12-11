// Placement, stacking and session tunables. Visual tunables live in GlassConfig.
// Distances are in points.

public enum Config {
    // MARK: Size and placement

    /// Gap between the bubble's panel and the screen corner (Mode A), in points.
    public static let cornerMargin: Double = 12
    /// In full screen: further in from the edges, clear of the menu bar and
    /// toolbar that slide in at the top, the Dock at the bottom, and the Quick
    /// Note hot corner.
    public static let fullScreenCornerMargin: Double = 24
    /// Side of the transparent square panel that holds one bubble, in points.
    public static let panelSize: Double = 250
    /// Space under the bubble inside the panel, so its shadow isn't cut off.
    public static let bubbleBottomPadding: Double = 48

    // MARK: Window edge (Mode B)

    /// Where along the window's top edge the bubble sits: 0 = left end, 1 = right end.
    public static let edgeAnchorFraction: Double = 0.85
    /// Extra room needed before the bubble flips to the other edge (or back from the
    /// corner) for the same window, so it doesn't flicker at the threshold, in points.
    public static let flipHysteresisPoints: Double = 40
    /// While a window is moving, keep re-reading its frame every display frame
    /// until it has been still for this many frames.
    public static let followStillFrames: Int = 12
    /// During a drag the bubble follows the mouse. If the real window drifts this far
    /// from where the mouse says it should be (clamped, snapped), in points...
    public static let dragMismatchPoints: Double = 80
    /// ...for this many frames in a row, stop predicting and use the real frame.
    public static let dragMismatchFrames: Int = 6
    /// Windows narrower than this use corner placement (Mode A), in points.
    public static let minEdgeWindowWidth: Double = 300
    /// Wait this long after an app switch before moving, so Cmd+Tab cycling
    /// doesn't make the bubble jump to every app on the way, in seconds.
    public static let appSwitchDebounceSeconds: Double = 0.15

    // MARK: Multiple bubbles

    /// Most bubbles on screen at once. The rest are only in the menu.
    public static let maxVisibleBubbles: Int = 6
    /// Distance between neighbouring bubbles in a row along a window edge.
    public static let stackRowSpacing: Double = 96
    /// Distance between bubbles in a corner column.
    public static let stackColumnSpacing: Double = 96
    /// Extra room a row keeps at its end.
    public static let stackNudge: Double = 6
    /// Room kept above the bubble so nothing clips it at a screen edge.
    public static let bubbleHeadroom: Double = 20

    // MARK: Sessions

    /// How long the folder watcher waits to batch file changes, in seconds.
    public static let watcherLatencySeconds: Double = 0.05
    /// How often to check for sessions whose Claude Code process died without
    /// a SessionEnd (e.g. the terminal was closed), in seconds.
    public static let deadSessionCheckSeconds: Double = 30

    // MARK: Rendering

    /// Redraw rate cap for animated states, in frames per second.
    public static let maxFramesPerSecond: Double = 30
}
