import Foundation

/// Every tunable for the glass look, named as in the handoff's tunables.json.
/// Units: points and seconds. Tweak by eye.
public enum GlassConfig {
    // MARK: Body

    /// Base size of an agent's glass, r. Everything else scales from it.
    /// Just tall enough for one row of the hover card (padding, row, padding),
    /// so hovering one agent only stretches sideways. More rows grow it upward.
    public static let radius: Double = (2 * cardPadding + cardRowHeight) / 2
    /// Body half width, as a multiple of r. (Prototype pill: 1.45; rounder by eye.)
    public static let pillHalfWidth: Double = 1.0
    /// Body half height, as a multiple of r. (Prototype pill: 0.72.)
    public static let pillHalfHeight: Double = 1.0
    /// The first bubble sits on the active window's bottom-right corner, its
    /// right and bottom edges this far in from the window's. Negative hangs
    /// outside: minus half the bubble centres it on the corner, so it straddles
    /// the window and what's beside it (prototype: 8 and 6, fully inside).
    public static let cornerInsetRight: Double = -pillHalfWidth * radius + cornerTuckIn
    public static let cornerInsetBottom: Double = -pillHalfHeight * radius + cornerTuckIn
    /// How far the bubble's centre sits inside the window from its corner, in points
    /// (0 = centred on the corner). Most of the bubble over the window, some over the edge.
    public static let cornerTuckIn: Double = 0.4 * radius
    /// How far the pill's bottom dips into the window it sits on (window-edge style only).
    public static let edgeInset: Double = 56  // sits well over the window, to show off the glass (prototype: 6)

    /// Pill size at rest.
    public static var pillSize: CGSize {
        CGSize(width: 2 * pillHalfWidth * radius, height: 2 * pillHalfHeight * radius)
    }

    /// Box everything an agent draws fits in (pill, breathing, working droplets),
    /// centred on the pill. Placement and layout treat this as the agent's size.
    public static var bodyBox: CGSize {
        let grow = max(finishedSwell, 1 + needsInputBreathAmount)
        let orbit = satelliteCount == 0 ? 0 : (satelliteOrbitBase + satelliteOrbitSwing) * (1 + workingBreathAmount)
        let droplet = satelliteCount == 0 ? 0 : (satelliteSizeBase + satelliteSizeSwing) * (1 + workingBreathAmount)
        let halfW = max(pillHalfWidth * grow, orbit + droplet)
        let halfH = max(pillHalfHeight * grow, orbit * satelliteOrbitVerticalSquash + droplet)
        return CGSize(width: (2 * halfW * radius).rounded(.up), height: (2 * halfH * radius).rounded(.up))
    }

    // MARK: Glass

    /// Apple's glass comes in two kinds: regular (frosted, more legible) and
    /// clear (more see-through, bending shows more). These are the only two.
    public static let useClearGlass: Bool = true
    /// How strongly the status colour tints the glass (0...1).
    public static let statusTintStrength: Double = 0  // 0 = clear glass, no state colours (prototype: 0.8)

    // MARK: Gradient (so the bubble shows on white)

    /// Colour stops (red, green, blue, 0...1), swept around the bubble.
    public static let gradientPalettes: [[(Double, Double, Double)]] = [
        [(0.55, 0.35, 1.0), (0.2, 0.75, 1.0), (1.0, 0.45, 0.75), (0.55, 0.35, 1.0)],  // 0 iridescent
        [(1.0, 0.55, 0.2), (1.0, 0.3, 0.5), (0.65, 0.3, 1.0), (1.0, 0.55, 0.2)],     // 1 sunset
        [(0.1, 0.85, 0.75), (0.2, 0.5, 1.0), (0.5, 1.0, 0.6), (0.1, 0.85, 0.75)],    // 2 ocean
        [(0.6, 0.6, 0.65), (0.85, 0.85, 0.9), (0.45, 0.45, 0.5), (0.6, 0.6, 0.65)],  // 3 grey (no colour)
    ]
    /// Status gradients, used instead of the chosen palette in these states.
    public static let errorGradient: [(Double, Double, Double)] =
        [(1.0, 0.25, 0.3), (1.0, 0.5, 0.45), (0.85, 0.15, 0.35), (1.0, 0.25, 0.3)]
    public static let finishedGradient: [(Double, Double, Double)] =
        [(0.2, 0.85, 0.45), (0.55, 1.0, 0.6), (0.1, 0.7, 0.55), (0.2, 0.85, 0.45)]
    public static let needsInputGradient: [(Double, Double, Double)] =
        [(1.0, 0.6, 0.15), (1.0, 0.8, 0.35), (1.0, 0.45, 0.2), (1.0, 0.6, 0.15)]
    /// No agents running: the grey palette.
    public static let noAgentPalette: Int = 3

    /// Menu names for the palettes, in the same order.
    public static let gradientPaletteNames = ["Iridescent", "Sunset", "Ocean", "Grey"]
    /// Default palette; the menu bar menu can pick another (saved under this key).
    public static let gradientPalette: Int = 0
    public static let gradientPaletteKey = "gradientPalette"
    /// Soft colour inside the bubble, under the glass, so the glass bends it.
    public static let gradientFillOpacity: Double = 0.14  // mostly clear glass; a faint status tint
    /// Blur on that colour, as a fraction of the radius.
    public static let gradientFillBlur: Double = 0.25
    /// Gradient outline on the rim.
    public static let gradientRimOpacity: Double = 0.35
    public static let gradientRimWidth: Double = 1.5

    // MARK: Hover (the bubble grows into a pill with the run's name and status)

    /// Name and status text sizes, in points.
    public static let hoverNameSize: Double = 13
    public static let hoverStatusSize: Double = 11
    /// Longest the text may be before the name is cut off with "…".
    public static let hoverMaxTextWidth: Double = 220
    /// Space from the pill's left end to the text, as a fraction of the radius.
    public static let hoverTextLeading: Double = 0.65
    /// Where the text stops: this many radii short of the round end's centre.
    public static let hoverTextIntoBubble: Double = 0.45
    /// Spring of the grow into a pill and back.
    public static let hoverSpringResponse: Double = 0.4
    public static let hoverSpringDamping: Double = 0.8
    /// Room kept to the left of the bubble in its panel for the pill, in points.
    public static let hoverRoom: Double = 700
    /// Room kept below the bubble in its panel, for a card opening downwards
    /// (bubble in a top corner), in points.
    public static let cardRoomBelow: Double = 220
    /// Room in the panel above the bubble's cell, so a tall open card (and its
    /// shadow) isn't cut off at the top.
    public static let cardRoomAbove: Double = 300
    /// An open card's shadow, against the bubble's (softer: it's big).
    public static let cardShadowStrength: Double = 0.5
    /// Dropped after a drag: time to slide into the nearest window corner.
    public static let cornerSnapSeconds: Double = 0.38
    /// The snap's easing (cubic bezier control points): overshoots slightly
    /// past the corner and settles, so it clicks into place.
    public static let cornerSnapCurve = (0.3, 1.35, 0.55, 1.0)
    /// A flick carries the drop this far ahead: mouse speed x this, in seconds.
    public static let flickProjectionSeconds: Double = 0.18
    /// How much recent mouse movement counts towards the flick's speed, in seconds.
    public static let flickSampleSeconds: Double = 0.08
    /// Mouse travel before a press counts as a drag, in points.
    public static let dragThreshold: Double = 4

    /// How far past the screen's edge a window edge must be to count as off
    /// screen (less is "touching the edge", e.g. a maximised window), in points.
    public static let offScreenSlack: Double = 40

    /// Open card under the mouse (not on a run): white wash and edge on it.
    public static let cardHoverWash: Double = 0.04
    public static let cardHoverEdge: Double = 0.18
    /// Hovered but not clicked open: the same, softer (so a click shows).
    public static let hoverWashLight: Double = 0.02
    public static let hoverEdgeLight: Double = 0.08
    /// Pressing the bubble: it dips to this scale, and springs back on release.
    public static let pressScale: Double = 0.95
    /// Hovered (not open): gap between the agents' icons.
    public static let compactIconGap: Double = 8

    // MARK: Expanded (the card in the middle of the screen)

    /// Dropping the bubble this close to the screen's middle expands it, in points.
    public static let centreSnapRadius: Double = 160

    // MARK: Drag hints (outlines of where the bubble can land, while dragging)

    public static let dragHintFadeSeconds: Double = 0.15
    /// The first click on the bubble shows where it can be dragged, this long.
    public static let firstClickSpotsSeconds: Double = 2.5
    /// Each spot is a flat grey silhouette of the bubble's shape as it is (a
    /// gap it fits into): how strong, and the one it would snap to.
    public static let dragHintFill: Double = 0.16
    public static let dragHintNearFill: Double = 0.32
    /// A soft white glow around the spot it would snap to: how strong, and
    /// how wide (times the bubble's size).
    public static let dragHintGlow: Double = 0.3
    /// Stronger as the bubble nears it: this much more right on top of it,
    /// building up from this far away (points).
    public static let dragHintGlowClose: Double = 0.3
    public static let dragHintGlowReach: Double = 240
    /// Its light glass edge (top; the bottom is a fifth of it).
    public static let dragHintRim: Double = 0.7
    public static let dragHintGlowSize: Double = 1.7

    // MARK: Expanded view (header, groups)

    /// Header: the module's name, its size, the header's height and the gap
    /// (with a hairline in the middle) under it.
    public static let expandedTitle = "My Agents"
    public static let expandedTitleSize: Double = 13
    public static let expandedHeaderHeight: Double = 18
    public static let expandedHeaderGap: Double = 20
    /// Company label above each group: size, height, gap under it, gap between groups.
    public static let groupLabelSize: Double = 10
    public static let groupLabelHeight: Double = 12
    public static let groupLabelGap: Double = 8
    public static let groupGap: Double = 22
    /// Past runs in the expanded view: only the latest few (the menu bar
    /// menu lists them all).
    public static let maxPastRuns: Int = 3
    /// Finished runs you've opened: their section's title and how faded they are.
    public static let pastRunsTitle = "Past runs"
    public static let pastRunsOpacity: Double = 0.55
    /// Nothing running: the card's one row (no icon).
    public static let emptyTitle = "No agent activity"
    /// Narrowest the expanded card gets.
    public static let expandedMinWidth: Double = 360
    /// Widest you can drag the expanded card (its side edges resize it).
    public static let expandedMaxWidth: Double = 640
    /// The count of unseen changes on the big bubble: a purple-tinted glass
    /// pill on its top corner. Height, number size, how far round the rim it
    /// sits (0 = top, 1 = side), and the most it counts to before "+".
    public static let countBadgeHeight: Double = 18
    public static let countBadgeTextSize: Double = 11
    public static let countBadgePadH: Double = 5.5
    public static let countBadgeAngle: Double = 0.5
    public static let countBadgeMax = 99
    /// How strongly the badge's glass is tinted purple.
    public static let countBadgeTint: Double = 0.5
    /// Its soft purple glow: how strong, and how far it spreads.
    public static let countBadgeGlow: Double = 0.55
    public static let countBadgeGlowRadius: Double = 5
    /// The grab zone on each resizable edge: its whole width (grabber
    /// included, easy to hit), and how much of it is inside the card.
    public static let resizeHitWidth: Double = 24
    public static let resizeHitInside: Double = 6
    /// The little glass grabber beside a resizable card's edge (shown on hover):
    /// its size, gap from the card, and how strong it is.
    public static let resizeGrabberWidth: Double = 5
    public static let resizeGrabberHeight: Double = 26
    public static let resizeGrabberGap: Double = 4
    public static let resizeGrabberOpacity: Double = 0.7
    public static let resizeGrabberFadeSeconds: Double = 0.15
    /// Grabber under the mouse (or dragging): how strong, and how much bigger.
    public static let resizeGrabberHotOpacity: Double = 1
    public static let resizeGrabberHotScale: Double = 1.2
    public static let resizeGrabberHotFill: Double = 0.35
    /// Shrinking the open card past its natural width goes in stages (times
    /// go, then names go). Push this far past a stage before it gives, and
    /// the card follows only this fraction of the push meanwhile.
    public static let shrinkPushDistance: Double = 28
    public static let shrinkResistance: Double = 0.3
    /// The pop as it gives: a spring (response, damping).
    public static let shrinkPopResponse: Double = 0.3
    public static let shrinkPopDamping: Double = 0.62
    /// While a card or label is showing, how often its "4 min ago" times
    /// refresh (they only count minutes, so this needn't be often).
    public static let timeTickSeconds: Double = 15
    /// As a stage gives or comes back, its column fades (and slides this
    /// far) row by row, each a beat after the one above.
    public static let stageFadeSeconds: Double = 0.2
    public static let stageStaggerSeconds: Double = 0.045
    public static let stageSlide: Double = 6
    /// Dark mode: dark under the glass when expanded (0 = clear, no smoke).
    public static let expandedDarkness: Double = 0
    /// Expanded rows: the "⋯" options button at the right end. Its size, the gap
    /// before it, and how strong it is (resting / hovered).
    public static let moreButtonSize: Double = 16
    public static let moreButtonGap: Double = 10
    public static let moreButtonOpacity: Double = 0.35
    public static let moreButtonHoverOpacity: Double = 1
    /// A row's ×, shown on hover in place of its time: size and resting opacity.
    public static let clearButtonSize: Double = 16
    public static let clearButtonOpacity: Double = 0.55
    /// A branched run: the room its tree line takes in place of the agent icon
    /// (names shown). Collapsed, the line fits in the icon's own width.
    public static let branchIndent: Double = 30
    /// The tree line from a run down to its branches: as thick as the agent
    /// icon's strokes, its strength, how far it stops short of a branch's icon,
    /// and the last branch's rounded corner.
    public static let branchLineWidth: Double = 1.25
    public static let branchLineOpacity: Double = 0.55
    /// Clear space between the line and the agent icons' ink, at both ends.
    public static let branchLineGap: Double = 8
    /// The agent icon's ink as drawn (wider than its frame), to measure that space from.
    public static let cardIconInkWidth: Double = 19.5
    public static let cardIconInkHeight: Double = 13.2
    public static let branchCornerRadius: Double = 4
    /// Pinned runs: the small pin after the status, its size and the gap before it.
    public static let pinIconSize: Double = 8
    public static let pinIconGap: Double = 6

    // MARK: Docked run (the run you're on, attached to its window)

    /// The run you're viewing leaves the bubble and docks on its window, as a
    /// strip (icon and status) on its top corner.
    public static let dockEnabled = true
    /// The strip: height, side padding, gap between its parts, edge strength,
    /// and the (invisible) room its panel has to grow into.
    public static let dockStripHeight: Double = 26
    public static let dockStripPadH: Double = 14
    public static let dockStripGap: Double = 8
    public static let dockStripEdgeOpacity: Double = 0.35
    public static let dockPanelWidth: Double = 700
    /// It hangs on the window's top corner, centred on the top edge, this far
    /// in from the side.
    public static let dockCornerInset: Double = 16
    /// Full screen: the strip sits beside the bubble instead, this far past
    /// the open card's far edge.
    public static let dockBesideGap: Double = 10
    /// Flying out of the bubble to the window, and back: time, curve (a
    /// small overshoot, like the corner snap) and the size it starts/ends at.
    public static let dockFlySeconds: Double = 0.6
    /// The strip's words start typing this far into its flight out…
    public static let dockTypeDelayFraction: Double = 0.1
    /// …and finish within this much of the flight (so they keep up with the glass).
    public static let dockTypeFraction: Double = 0.8
    public static let dockFlyCurve: (Double, Double, Double, Double) = (0.3, 1.25, 0.5, 1.0)
    /// Gliding back in: time and curve (smooth in and out, no overshoot).
    public static let dockReturnSeconds: Double = 0.6
    public static let dockReturnCurve: (Double, Double, Double, Double) = (0.45, 0, 0.2, 1)
    /// A run finishing, erroring or needing you: the bubble opens with just
    /// that run for this long, like a notification, then folds back.
    public static let noticeSeconds: Double = 4
    /// Hovered a notice then left it: how long it stays after.
    public static let noticeLeaveSeconds: Double = 1.2
    /// Moving to the window's other top corner (the bubble moved): a slide
    /// along the top edge, this long, on this curve.
    public static let dockSlideSeconds: Double = 0.5
    public static let dockSlideCurve: (Double, Double, Double, Double) = (0.4, 0, 0.2, 1)
    /// On the way back it first folds into a little round bubble over this.
    public static let dockFoldSeconds: Double = 0.28
    /// The round bubble's size on the way back, against the strip's height.
    public static let dockFoldScale: Double = 0.85
    /// Rejoining: the big bubble swells this much and back, and a faint light
    /// edge ripples out from it (this many points, from this opacity).
    public static let rejoinSwell: Double = 0.025
    public static let rejoinSeconds: Double = 0.6
    public static let rejoinRingGrow: Double = 7
    public static let rejoinRingOpacity: Double = 0.22
    public static let dockFlyStartScale: Double = 0.4

    // MARK: Claude chats and Design (read from Claude's window)

    /// How often Claude's window is looked at: while nothing is working, and
    /// while a chat or Design run is (to catch it finishing).
    public static let claudeWatchIdleSeconds: Double = 4
    public static let claudeWatchBusySeconds: Double = 2
    /// After you switch to, click or type in Claude: check again this soon
    /// (Claude needs a moment to show the new page), at most this often.
    public static let claudeWatchPokeDelay: Double = 0.3
    public static let claudeWatchPokeSeconds: Double = 0.6
    /// Most window elements looked at per check (a cap on the cost).
    public static let claudeWatchNodeBudget = 4000
    /// Longest one question to Claude's window may take before it's skipped.
    public static let claudeWatchTimeoutSeconds: Double = 0.5
    /// A chat or Design run on screen counts as finished once this many
    /// complete checks in a row show no Stop button.
    public static let claudeWatchStoppedChecks = 3

    /// Full screen: how far below the slid-down menu bar the mouse can go
    /// before the bar (and the bubble with it) goes back up.
    /// Full screen: the window's title bar (close / full-screen buttons) that
    /// slides down under the menu bar. The bubble keeps clear of it too.
    public static let fullScreenTitleBarHeight: Double = 32
    /// Full screen: gliding down with the bars (and back up), this long, on
    /// this curve (eased like the bars themselves, no bounce).
    public static let menuBarGlideSeconds: Double = 0.35
    public static let menuBarGlideCurve: (Double, Double, Double, Double) = (0.25, 0.1, 0.25, 1)
    /// Full screen: how long after the mouse leaves the bars before the bubble
    /// goes back up (macOS keeps them a moment too).
    public static let menuBarUpDelay: Double = 0.5
    public static let menuBarSlack: Double = 4
    /// A chat or Design run you left while working counts as finished after
    /// this long with no word (in case its notification was missed).
    public static let claudeWatchMaxWorkingSeconds: Double = 30 * 60

    // MARK: Hover card (several agents), as in the Figma design

    /// Opening the card types its text in: time per letter, and how long after
    /// the card starts opening it begins, in seconds.
    public static let typeSecondsPerLetter: Double = 0.035
    /// Longest the typing may take, however long the text, in seconds.
    public static let typeMaxSeconds: Double = 1.2
    public static let typeDelaySeconds: Double = 0.12
    /// Typing out (text leaving): quicker than in, at most this long.
    public static let typeOutSeconds: Double = 0.18
    /// A row arriving in or leaving an open card types in / out over this.
    public static let typeRowSeconds: Double = 0.3
    /// A row leaving the card pops away this fast, shrinking to this size,
    /// while the rows below move up on a spring this long.
    public static let rowPopSeconds: Double = 0.12
    public static let rowPopScale: Double = 0.6
    public static let rowMoveSpring: Double = 0.35

    /// Corner radius of the card.
    public static let cardCornerRadius: Double = 15
    /// Padding inside the card, in points.
    public static let cardPadding: Double = 12
    /// Height of a row and the gap between rows.
    public static let cardRowHeight: Double = 16
    public static let cardRowGap: Double = 10
    /// Icon size and gap after it.
    public static let cardIconSize: Double = 16
    public static let cardIconGap: Double = 10
    /// Run name (its title, as in Claude): longest before "…", and gap after it.
    public static let cardNameMaxWidth: Double = 105
    /// Expanded (in the middle of the screen): names this wide before "…".
    public static let cardExpandedNameMaxWidth: Double = 320
    public static let cardNameGap: Double = 12
    /// Status dot size and gap after it.
    public static let cardDotSize: Double = 3
    public static let cardDotGap: Double = 6
    /// Gap between the status and the time.
    public static let cardTimeGap: Double = 16
    /// Narrowest the card gets.
    public static let cardMinWidth: Double = 200
    /// Text size of the rows.
    public static let cardTextSize: Double = 12
    /// Hovered row: a soft wash of its colour behind it.
    public static let cardRowHighlightOpacity: Double = 0.18
    public static let cardRowHighlightCorner: Double = 7
    public static let cardRowHighlightPadH: Double = 6
    public static let cardRowHighlightPadV: Double = 4
    /// Light mode: row colours this much darker, for contrast on light glass.
    public static let cardLightColourDarken: Double = 0.22
    /// Light mode: a little more shadow, so the bubble stands off white pages.
    public static let lightShadowOpacity: Double = 0.32
    /// How dark the card's smoked glass is (black under the glass).
    public static let cardDarkness: Double = 0.45
    /// Row colours are Apple's system colours (their light, dark and
    /// high-contrast versions come with them); idle is system grey
    /// (opaque, so it stays readable). One exception: dark mode's working purple, lighter so it reads.
    public static let cardWorkingColourDark = (0.76, 0.66, 1.0)
    /// Run times: the row's colour, a little quieter than its status.
    public static let cardTimeOpacity: Double = 0.8
    /// Text on clear glass gets a soft dim behind it (Apple's rule for clear
    /// glass): dark mode darkens, light mode lightens, this much. With
    /// Increase Contrast on, this many times as strong.
    public static let legibilityDimDark: Double = 0.22
    public static let legibilityDimLight: Double = 0.35
    public static let legibilityContrastBoost: Double = 1.6
    /// A soft halo around text, in the opposite colour (dark mode: dark),
    /// so it reads over whatever shows through the clear glass: a tight one
    /// for the letters' edges and a wider one to settle busy pages. Unseen
    /// where the background already contrasts.
    public static let haloOpacity: Double = 0.55
    public static let haloTightRadius: Double = 1
    public static let haloWideRadius: Double = 4

    // MARK: Several agents (a small bubble each, around the big one)

    /// Small bubble radius, in points.
    public static let smallRadius: Double = 0.44 * radius
    /// Gap between the big bubble's edge and the small ones.
    public static let smallOrbitGap: Double = 7
    /// Distance from the big bubble's centre to each small one's.
    public static var smallOrbitRadius: Double { radius + smallOrbitGap + smallRadius }
    /// Where the arc starts (degrees; 90 = straight up, 180 = left, for the
    /// bottom-right corner) and how far round it may go.
    public static let smallOrbitStartDegrees: Double = 100
    public static let smallOrbitSpanDegrees: Double = 180
    /// Near the screen edge: the quarter they stay in (degrees, for bottom
    /// right) and the gap between them and between rows.
    public static let smallQuarterFromDegrees: Double = 95
    public static let smallQuarterToDegrees: Double = 175
    public static let smallRowGap: Double = 5
    /// Spacing between small bubbles on the arc, at most.
    public static let smallOrbitStepDegrees: Double = 36
    /// Small bubbles' hover text, in points (one line), and its longest width.
    public static let smallHoverTextSize: Double = 10.5
    public static let smallHoverMaxTextWidth: Double = 160
    /// Menu settings, saved under these keys.
    public static let hoverTextStyleKey = "hoverTextStyle"
    public static let showKindIconsKey = "showKindIcons"
    /// The width you dragged the expanded card to (absent: automatic).
    public static let expandedWidthKey = "expandedWidth"
    /// The width you dragged the open (corner) card to.
    public static let openWidthKey = "openWidth"
    public static let pinnedRunsKey = "pinnedRuns"
    /// Light or dark per app (bundle id → style), for apps with their own theme.
    public static let appStylesKey = "appStyles"
    /// Shows the dev menu (only set on the developer's Mac).
    public static let devMenuKey = "devMenu"
    /// The first click on the bubble has shown where it can be dragged.
    public static let seenMoveSpotsKey = "seenMoveSpots"
    /// How far the open card is shrunk: 0 all, 1 no run times, 2 no names.
    public static let openLevelKey = "openLevel"
    /// Agent-type icon size, as a fraction of the bubble's radius.
    public static let iconSizeFraction: Double = 0.8

    // MARK: Shadow (like the Figma bubble)

    /// A cool deep violet rather than black, so it doesn't look muddy.
    public static let shadowColour: (Double, Double, Double) = (0.22, 0.18, 0.42)
    public static let shadowOpacity: Double = 0.22
    public static let shadowRadius: Double = 10
    public static let shadowOffsetY: Double = 6

    // MARK: Motion

    /// Ongoing breathing and wobble in every state. Off: only short motion
    /// that something sets off (finishing, popping, growing, hover), to save CPU.
    public static let continuousMotion: Bool = false


    // Pill tilt, in radians before `pillTiltFactor`.
    public static let pillTiltFactor: Double = 0.15

    // MARK: Breathing (radius x (1 + amount * sin(speed * T)))

    public static let idleBreathAmount: Double = 0.025
    public static let workingBreathAmount: Double = 0.02
    public static let needsInputBreathAmount: Double = 0.05

    // MARK: Working droplets

    public static let satelliteCount: Int = 0  // working droplets off (prototype: 2)
    /// Orbit radius = r * (base + swing * sin(1.4t + 2.3k)).
    public static let satelliteOrbitBase: Double = 0.95
    public static let satelliteOrbitSwing: Double = 0.18
    public static let satelliteOrbitVerticalSquash: Double = 0.85
    /// Droplet radius = r * (base + swing * sin(2.1t + k)).
    public static let satelliteSizeBase: Double = 0.36
    public static let satelliteSizeSwing: Double = 0.08

    // MARK: Finished: one soft bounce


    // MARK: Error: a short soft tremble every few seconds


    // MARK: Surface wobble (prototype formula), drawn as a slow morph per beat

    /// Wobble depth by state (prototype's amplitude_by_state).
    public static func wobbleAmount(_ state: AgentState) -> Double {
        switch state {
        case .idle: 0.45
        case .working: 0.7
        case .needsInput: 0.9
        case .finished: 0.55
        case .error: 0.75
        }
    }
    /// How far the wobble pattern moves on per beat (in the formula's time units).
    public static let wobblePhasePerBeat: Double = 1.6

    // MARK: Bursts: still most of the time, then one slow, eased move

    /// Length of one move, in seconds. Slow and soft.
    public static let beatSeconds: Double = 2.4
    /// Rest between moves, by state, in seconds.
    public static func restSeconds(_ state: AgentState) -> Double {
        switch state {
        case .idle: 8
        case .working: 4
        case .needsInput: 2
        case .finished: 0
        case .error: 3
        }
    }
    /// Working droplets move this far around the body per beat, in radians.
    public static let satelliteAnglePerBeat: Double = 2.2
    /// Error: wobble jumps to this amount, then springs back softly.
    public static let errorWobbleSpike: Double = 2.2
    /// Error tremble spring (response s, damping fraction).
    public static let errorSpringResponse: Double = 0.7
    public static let errorSpringDamping: Double = 0.35
    /// Finished: one swell to this scale, then a soft spring back, then still.
    public static let finishedSwell: Double = 1.14
    public static let finishedSpringResponse: Double = 0.9
    public static let finishedSpringDamping: Double = 0.45
    /// Clicked away: the bubble swells to this scale as it vanishes.
    public static let popScale: Double = 1.4
    /// Length of the pop, in seconds.
    public static let popSeconds: Double = 0.28
    /// Switching windows: the bubble pops, then grows back on the new window
    /// from this scale, on a spring of this response and damping.
    public static let growFromScale: Double = 0.1
    /// It's fully visible by this fraction of the grow, so you see it grow, not fade.
    public static let growAppearFraction: Double = 0.15
    public static let growSpringResponse: Double = 0.55
    public static let growSpringDamping: Double = 0.6
    /// Status colour fade, in seconds.
    public static let colourFadeSeconds: Double = 1

    // MARK: Rendering

    /// Frame-rate cap while anything moves.
    public static let maxFramesPerSecond: Double = 30

    // MARK: State colours (sRGB 0...1) and how much each tints the glass

    public struct Tint: Equatable, Sendable {
        public var red, green, blue, amount: Double
    }

    /// The prototype's colours. The app draws the matching system colours, which
    /// adapt to light and dark mode; these are used where a fixed value is needed.
    public static func tint(_ state: AgentState) -> Tint {
        switch state {
        case .idle:       Tint(red: 0.60, green: 0.64, blue: 0.70, amount: 0)     // #9AA0A8, clear
        case .working:    Tint(red: 0.04, green: 0.52, blue: 1.00, amount: 0.55)  // systemBlue
        case .needsInput: Tint(red: 1.00, green: 0.62, blue: 0.04, amount: 0.75)  // systemOrange
        case .finished:   Tint(red: 0.19, green: 0.82, blue: 0.35, amount: 0.6)   // systemGreen
        case .error:      Tint(red: 1.00, green: 0.27, blue: 0.23, amount: 0.7)   // systemRed
        }
    }
}
