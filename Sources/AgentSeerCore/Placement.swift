import CoreGraphics

/// Where the bubble goes.
public enum PlacementMode: Equatable, Sendable {
    /// Front app is Claude, or a terminal running Claude Code.
    case hidden
    /// Mode A: screen corner (bottom-right).
    case corner
    /// Mode B: sitting on the active window's top edge.
    case edgeTop
    /// Mode B, flipped: no room above the window, so hanging under its bottom edge.
    case edgeBottom
    /// Glass: inside the active window's bottom-right corner, stacking leftwards.
    case windowCorner
    /// Expanded: the card stays open in the middle of the screen.
    case centre
}

/// Which way Mode B works.
public enum PlacementStyle: Equatable, Sendable {
    /// On the window's top edge (or under its bottom edge).
    case windowEdge
    /// Inside the window's bottom-right corner.
    case windowBottomRight
}

/// Which corner of the window the bubble sits on. Bottom right unless you drag it.
public enum WindowCornerSpot: CaseIterable, Equatable, Sendable {
    case bottomRight, bottomLeft, topRight, topLeft

    public var isRight: Bool { self == .bottomRight || self == .topRight }
    public var isBottom: Bool { self == .bottomRight || self == .bottomLeft }

    /// The window corner nearest a point (a drop).
    public static func nearest(to point: CGPoint, in window: CGRect) -> WindowCornerSpot {
        let right = point.x >= window.midX, bottom = point.y <= window.midY
        switch (right, bottom) {
        case (true, true): return .bottomRight
        case (false, true): return .bottomLeft
        case (true, false): return .topRight
        case (false, false): return .topLeft
        }
    }
}

public struct PlacementInput: Equatable, Sendable {
    /// Visible frame (minus menu bar and Dock) of the screen to use. AppKit coordinates.
    public var screen: CGRect
    /// Active window's frame in AppKit coordinates, or nil if there is none.
    public var window: CGRect?
    public var windowIsFullScreen = false
    public var hideForClaude = false
    public var accessibilityGranted = true
    /// Size of the bubble, in points.
    public var bubbleSize: CGSize
    /// How far the bubble overlaps the window edge in Mode B, in points.
    public var edgeOverlap: Double = 0
    /// Where the bubble was for this same window, if anything. Leaving it takes
    /// `Config.flipHysteresisPoints` of extra room, so it doesn't flicker.
    public var previousMode: PlacementMode?
    public var style: PlacementStyle = .windowEdge
    /// Window-corner style: which corner.
    public var cornerSpot: WindowCornerSpot = .bottomRight

    public init(
        screen: CGRect,
        window: CGRect? = nil,
        windowIsFullScreen: Bool = false,
        hideForClaude: Bool = false,
        accessibilityGranted: Bool = true,
        bubbleSize: CGSize,
        edgeOverlap: Double = 0,
        previousMode: PlacementMode? = nil,
        style: PlacementStyle = .windowEdge,
        cornerSpot: WindowCornerSpot = .bottomRight
    ) {
        self.style = style
        self.cornerSpot = cornerSpot
        self.screen = screen
        self.window = window
        self.windowIsFullScreen = windowIsFullScreen
        self.hideForClaude = hideForClaude
        self.accessibilityGranted = accessibilityGranted
        self.bubbleSize = bubbleSize
        self.edgeOverlap = edgeOverlap
        self.previousMode = previousMode
    }
}

public struct Placement: Equatable, Sendable {
    public var mode: PlacementMode
    /// Frame of the panel that holds the first bubble. AppKit coordinates. Meaningless when hidden.
    public var panelFrame: CGRect
    /// Which way more bubbles stack from the first: -1 left, +1 right.
    /// Corner: left (into the screen). Window edge: towards the window's middle.
    public var stackDirection: Double

    public init(mode: PlacementMode, panelFrame: CGRect, stackDirection: Double = -1) {
        self.mode = mode
        self.panelFrame = panelFrame
        self.stackDirection = stackDirection
    }
}

/// Decides Mode A vs B and where the panel goes. Pure.
///
/// The bubble is drawn bottom-centred in its panel, so a panel frame follows
/// from where the bubble's bottom-centre should be.
public enum Placer {
    public static func place(_ input: PlacementInput) -> Placement {
        if input.hideForClaude {
            return Placement(mode: .hidden, panelFrame: corner(input.screen))
        }
        guard input.accessibilityGranted,
              let window = input.window,
              !input.windowIsFullScreen,
              window.width >= Config.minEdgeWindowWidth
        else {
            if input.style == .windowBottomRight {
                let margin = input.windowIsFullScreen ? Config.fullScreenCornerMargin : Config.cornerMargin
                return Placement(mode: .corner, panelFrame: screenCorner(input.screen, bubbleSize: input.bubbleSize, spot: input.cornerSpot, margin: margin), stackDirection: -1)
            }
            return Placement(mode: .corner, panelFrame: corner(input.screen))
        }

        if input.style == .windowBottomRight {
            return windowCorner(window: window, screen: input.screen, bubbleSize: input.bubbleSize, spot: input.cornerSpot)
        }

        let preferredX = anchorX(window: window, screen: input.screen)
        let direction: Double = preferredX > window.midX ? -1 : 1
        let x = keepStackInside(x: preferredX, direction: direction, window: window, screen: input.screen)
        let overlap = input.edgeOverlap
        // Moving to a different spot than last time needs extra room (dead zone).
        func slack(_ mode: PlacementMode) -> Double {
            guard let previous = input.previousMode, previous != .hidden else { return 0 }
            return previous == mode ? 0 : Config.flipHysteresisPoints
        }
        // Only the bubble (plus its jump) has to fit on screen; the rest of the panel
        // is transparent and may hang off the edge.
        let bubbleReach = input.bubbleSize.height + Config.bubbleHeadroom

        // Sit on the top edge, overlapping it, if the bubble fits below the screen's top.
        let topBottom = window.maxY - overlap
        if topBottom + bubbleReach + slack(.edgeTop) <= input.screen.maxY, topBottom >= input.screen.minY {
            return Placement(mode: .edgeTop, panelFrame: panel(bubbleBottomCentre: CGPoint(x: x, y: topBottom)), stackDirection: direction)
        }

        // Otherwise hang under the bottom edge, overlapping it, if the bubble fits on screen.
        let bottomBottom = window.minY + overlap - input.bubbleSize.height
        if bottomBottom - slack(.edgeBottom) >= input.screen.minY, window.minY <= input.screen.maxY {
            return Placement(mode: .edgeBottom, panelFrame: panel(bubbleBottomCentre: CGPoint(x: x, y: bottomBottom)), stackDirection: direction)
        }

        // No room either side (e.g. a maximised window): corner.
        return Placement(mode: .corner, panelFrame: corner(input.screen))
    }

    /// Mode A: bottom-right corner of the screen.
    /// A corner of the screen (full screen, or no window), the bubble
    /// `cornerMargin` in from both edges.
    static func screenCorner(_ screen: CGRect, bubbleSize: CGSize, spot: WindowCornerSpot, margin: Double = Config.cornerMargin) -> CGRect {
        let body = GlassConfig.pillSize
        let below = (bubbleSize.height - body.height) / 2
        let m = margin
        let x = spot.isRight ? screen.maxX - m - body.width / 2 : screen.minX + m + body.width / 2
        let bubbleBottom = spot.isBottom ? screen.minY + m : screen.maxY - m - body.height
        return panel(bubbleBottomCentre: CGPoint(x: x, y: bubbleBottom - below))
    }

    static func corner(_ screen: CGRect) -> CGRect {
        let size = Config.panelSize
        return CGRect(
            x: screen.maxX - size - Config.cornerMargin,
            y: screen.minY + Config.cornerMargin,
            width: size,
            height: size
        )
    }

    /// Horizontal position on the window edge. If it would put the panel off-screen,
    /// mirror to the other end of the window; then clamp to the screen.
    static func anchorX(window: CGRect, screen: CGRect) -> Double {
        let half = Config.panelSize / 2
        let lo = screen.minX + half, hi = screen.maxX - half
        guard lo <= hi else { return screen.midX }
        let preferred = window.minX + window.width * Config.edgeAnchorFraction
        if (lo...hi).contains(preferred) { return preferred }
        let mirrored = window.minX + window.width * (1 - Config.edgeAnchorFraction)
        if (lo...hi).contains(mirrored) { return mirrored }
        return min(max(preferred, lo), hi)
    }

    /// Glass: the first bubble sits on the window's bottom-right corner (see
    /// `GlassConfig.cornerInsetRight/Bottom`); more stack leftwards along the
    /// bottom edge. Always kept fully on screen.
    static func windowCorner(window: CGRect, screen: CGRect, bubbleSize: CGSize, spot: WindowCornerSpot = .bottomRight) -> Placement {
        let body = GlassConfig.pillSize
        // The body box is centred on the bubble; its bottom sits this far below the bubble's.
        let below = (bubbleSize.height - body.height) / 2
        // Where the bubble's centre-x and bottom go, then pulled fully onto the screen.
        let cornerX = spot.isRight
            ? window.maxX - GlassConfig.cornerInsetRight - body.width / 2
            : window.minX + GlassConfig.cornerInsetRight + body.width / 2
        let cornerBottom = spot.isBottom
            ? window.minY + GlassConfig.cornerInsetBottom
            : window.maxY - GlassConfig.cornerInsetBottom - body.height
        // Kept on screen, as far in from its edges as in a screen corner: a window
        // that reaches the screen's edge (maximised, or tiled) gets the bubble
        // inside it, just as in full screen.
        let m = Config.cornerMargin
        var x = min(max(cornerX, screen.minX + m + body.width / 2), screen.maxX - m - body.width / 2)
        var bubbleBottom = min(max(cornerBottom, screen.minY + m), screen.maxY - m - body.height)

        // Bottom right with the right and bottom edges both really off screen (not
        // just touching its edge): jump onto a border that's still visible, the
        // left or the top, whichever lands nearer the screen corner.
        let slack = GlassConfig.offScreenSlack
        if spot == .bottomRight, window.maxX > screen.maxX + slack, window.minY < screen.minY - slack {
            let leftOK = window.minX >= screen.minX
            let topOK = window.maxY <= screen.maxY
            // Left border, at the bottom of the screen.
            let leftX = window.minX
            let leftDistance = screen.maxX - leftX
            // Top border, at the right of the screen.
            let topBottom = min(window.maxY - body.height / 2, screen.maxY - body.height)
            let topDistance = topBottom - screen.minY
            if leftOK, !topOK || leftDistance <= topDistance {
                x = leftX
            } else if topOK {
                bubbleBottom = topBottom
            }
        }
        let right = x
        let bottom = bubbleBottom - below
        return Placement(
            mode: .windowCorner,
            panelFrame: panel(bubbleBottomCentre: CGPoint(x: right, y: bottom)),
            stackDirection: -1
        )
    }

    /// Slides the anchor so the whole row (at its fullest) stays inside the
    /// window and the screen, when there's room for it.
    static func keepStackInside(x: Double, direction: Double, window: CGRect, screen: CGRect) -> Double {
        let half = Config.panelSize / 2
        let extent = StackLayout.maxExtent(.row(direction: direction))
        let lo = max(window.minX, screen.minX), hi = min(window.maxX, screen.maxX)
        // The stack covers [x - half, x + half] plus `extent` in `direction`.
        let minX = direction < 0 ? lo + half + extent : lo + half
        let maxX = direction < 0 ? hi - half : hi - half - extent
        guard minX <= maxX else { return x }
        return min(max(x, minX), maxX)
    }

    static func panel(bubbleBottomCentre p: CGPoint) -> CGRect {
        let size = Config.panelSize
        return CGRect(x: p.x - size / 2, y: p.y - Config.bubbleBottomPadding, width: size, height: size)
    }
}
