import AgentSeerCore
import AppKit
import SwiftUI

@MainActor
final class OverlayController {
    private let model: AppModel
    private let placer: PlacementController
    private let panel = OverlayPanel(size: Config.panelSize)
    private var monitors: [Any] = []
    private let hints = DragHints()

    init(model: AppModel, placer: PlacementController) {
        self.model = model
        self.placer = placer
        panel.contentView = FirstClickHostingView(rootView: OverlayRoot(model: model, placer: placer))
        // Moves arrive here synchronously, in the same frame they were read.
        placer.onPlacementChange = { [weak self] hop in self?.apply(hop: hop) }
        placer.onWindowChange = { [weak self] in self?.updateDock() }
        // Switching window: the strip goes at once rather than following.
        placer.onFrontSwitch = { [weak self] in self?.dock.vanish() }
        dock.onRejoin = { [weak self] in
            // Into the bubble only, not the open centre view.
            guard let self, !self.model.expanded else { return }
            self.model.rejoinPulse += 1
        }
        panel.onMouseDown = { [weak self] point in self?.mouseDown(at: point) }
        panel.onMouseDragged = { [weak self] point in self?.mouseDragged(to: point) }
        panel.onMouseUp = { [weak self] point in self?.mouseUp(at: point) }
        panel.onRightMouseDown = { [weak self] point in self?.showStyleMenu(at: point) }
        apply(hop: false)
        observe()
        observeStyle()

        // Only bubbles you can click away catch clicks; everything else passes through.
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.updateClickThrough() }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.updateClickThrough() }
            return event
        }) { monitors.append(local) }
    }

    /// The panel around the bubble's cell, with room for its card.
    private func panelFrame(for placement: Placement) -> CGRect {
        let p = placement.panelFrame
        let axis = StackAxis(mode: placement.mode, direction: placement.stackDirection)
        let size = BubblesView.size
        return CGRect(x: p.minX - BubblesView.anchorPanelX(axis), y: p.minY - GlassConfig.cardRoomBelow, width: size.width, height: size.height)
    }

    private func apply(hop: Bool) {
        let placement = placer.placement
        guard model.bubbleVisible, placement.mode != .hidden else {
            panel.orderOut(nil)
            updateDock()
            return
        }
        let frame = panelFrame(for: placement)
        if hop, panel.isVisible, panel.frame != frame {
            startHop()
        } else if hopping {
            // Mid-hop: the bubble lands wherever the window is once the pop is done.
        } else if frame == snapTarget {
            // Mid-snap to this very spot: let the bounce play out.
        } else if panel.frame != frame, placer.frontWindow.fullScreen, press == nil {
            // Full screen (the window can't be dragged): glide, don't jump,
            // e.g. as the menu and title bars slide in.
            snapTarget = frame
            snapMotion = (GlassConfig.menuBarGlideSeconds, GlassConfig.menuBarGlideCurve)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = GlassConfig.menuBarGlideSeconds
                let c = GlassConfig.menuBarGlideCurve
                context.timingFunction = CAMediaTimingFunction(controlPoints: Float(c.0), Float(c.1), Float(c.2), Float(c.3))
                panel.animator().setFrame(frame, display: true)
            } completionHandler: {
                MainActor.assumeIsolated { if self.snapTarget == frame { self.snapTarget = nil } }
            }
        } else if panel.frame != frame {
            // Same window moving or resizing: stick to it, no animation.
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                panel.setFrame(frame, display: false)
            }
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
        updateClickThrough()
        updateDock()
    }

    /// The run you're on, ripped out of the bubble's card onto its window.
    private let dock = DockBadge()
    private func updateDock() {
        let run = model.bubbleVisible && placer.placement.mode != .hidden && !placer.switchingApp ? model.dockedRun : nil
        let front = placer.frontWindow
        // Where the main bubble is (or is gliding to): the strip flies from
        // and back into here.
        let frame = snapTarget ?? panel.frame
        // Opened into the full centre view: back into the card in the middle.
        var origin = CGPoint(x: frame.minX + BubblesView.anchorPanelX(.column) + Config.panelSize / 2,
                             y: frame.minY + GlassConfig.cardRoomBelow + Config.bubbleBottomPadding + GlassConfig.bodyBox.height / 2)
        if model.expanded, let label = model.hoverLabel(forBubble: BubblesView.bigID, style: .twoLines) {
            // The open card grows left and up from the bubble: its middle.
            origin.x -= label.stretch(radius: GlassConfig.radius) / 2
            origin.y += label.lift(radius: GlassConfig.radius) / 2
        }
        guard let run, let sid = run.sessionID, let window = front.frame else {
            dock.update(runID: nil, row: nil, target: nil, pin: .trailing, origin: origin)
            return
        }
        // On the window's top-right corner (top left if the bubble's there),
        // sitting on the top edge; inside it, kept on screen.
        let row = DockBadge.Row(icon: model.kind(of: sid).symbol,
                                name: model.session(sid).map(model.displayName) ?? "",
                                status: AppModel.cardStatus(run.state),
                                colour: GlassPillView.cardColour(run.state))
        if front.fullScreen {
            // Full screen: no free window edge (it would cover the app's own
            // buttons), so beside the bubble: just past the open card's far
            // edge, lined up with the bubble's outer side.
            let spot = placer.cardSpot
            let lift = model.hoverLabel(forBubble: BubblesView.bigID, style: .twoLines)?.lift(radius: GlassConfig.radius) ?? 0
            let half = GlassConfig.pillSize.height / 2
            let reach = half + lift + GlassConfig.dockBesideGap + GlassConfig.dockStripHeight / 2
            let edge = GlassConfig.pillSize.width / 2
            let target = CGPoint(x: spot.isRight ? origin.x + edge : origin.x - edge,
                                 y: spot.isBottom ? origin.y + reach : origin.y - reach)
            dock.update(runID: run.id, row: row, target: target, pin: spot.isRight ? .trailing : .leading, origin: origin,
                        glide: snapTarget == nil ? nil : snapMotion, level: model.openLevel, nameMax: dockNameMax)
            return
        }
        let left = placer.cornerSpot == .topRight
        let screen = NSScreen.screens.first { $0.frame.intersects(window) } ?? NSScreen.main
        let half = GlassConfig.dockStripHeight / 2
        let inset = GlassConfig.dockCornerInset
        var y = window.maxY
        if let top = screen?.visibleFrame.maxY {
            y = min(y, top - half - 2)
        }
        let target = CGPoint(x: left ? window.minX + inset : window.maxX - inset, y: y)
        dock.update(runID: run.id, row: row, target: target, pin: left ? .leading : .trailing, origin: origin,
                    level: model.openLevel, nameMax: dockNameMax)
    }

    /// The strip's name can be as wide as the card's name column (wider
    /// when you drag the card wider), never narrower than usual.
    private var dockNameMax: Double {
        let column = model.hoverLabel(forBubble: BubblesView.bigID, style: .twoLines)?.nameColumnWidth ?? 0
        return max(GlassConfig.cardNameMaxWidth, column)
    }

    private var hopping = false
    private var hopToken = 0

    /// Pop off the old window, jump, then grow back on the new one.
    private func startHop() {
        hopToken += 1
        let token = hopToken
        #if DEBUG
        print(String(format: "%.3f", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1000)), "[hop] start", token, "phase was", model.hop)
        #endif
        hopping = true
        withAnimation(.easeOut(duration: GlassConfig.popSeconds)) { model.hop = .popped }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(GlassConfig.popSeconds))
            guard let self, token == self.hopToken else { return }
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { self.model.hop = .waiting }
            self.hopping = false
            self.apply(hop: false)  // jump to wherever the new window is now
            try? await Task.sleep(for: .milliseconds(30))  // drawn small before it grows
            guard token == self.hopToken else { return }
            withAnimation(.spring(response: GlassConfig.growSpringResponse, dampingFraction: GlassConfig.growSpringDamping)) {
                self.model.hop = .shown
            }
        }
    }

    /// Screen rects of the bubbles (the big one and any small ones), by hover
    /// id, front-most first. A hovered bubble's rect covers its whole pill.
    private func hoverableBubbles() -> [(id: String, rect: CGRect)] {
        let slots = model.visibleSlots
        let frame = panel.frame
        let cx = frame.minX + BubblesView.anchorPanelX(.column) + Config.panelSize / 2
        let cy = frame.minY + GlassConfig.cardRoomBelow + Config.bubbleBottomPadding + GlassConfig.bodyBox.height / 2
        // The card opens towards the window's middle.
        let spot = placer.cardSpot
        let hovered = model.shownBubbleID
        let label = model.hoverLabel(forBubble: hovered, style: textStyle,
                                     icons: UserDefaults.standard.object(forKey: GlassConfig.showKindIconsKey) as? Bool ?? true)
        func rect(_ id: String, centre: CGPoint, radius r: Double) -> (id: String, rect: CGRect) {
            let stretch = id == hovered ? label?.stretch(radius: r) ?? 0 : 0
            return (id, CGRect(x: centre.x - r - stretch, y: centre.y - r, width: 2 * r + stretch, height: 2 * r))
        }
        _ = slots
        let r = GlassConfig.radius
        let stretch = hovered == BubblesView.bigID ? label?.stretch(radius: r) ?? 0 : 0
        let lift = hovered == BubblesView.bigID ? label?.lift(radius: r) ?? 0 : 0
        let left = spot.isRight ? cx - r - stretch : cx - r
        let bottom = spot.isBottom ? cy - r : cy - r - lift
        var out = [(id: BubblesView.bigID, rect: CGRect(x: left, y: bottom, width: 2 * r + stretch, height: 2 * r + lift))]
        // The card's rows, on top, so a click picks that agent.
        if hovered == BubblesView.bigID, let label, label.isCard {
            let top = bottom + 2 * r + lift
            // Rows where they're drawn (under the header and company labels when expanded).
            let tops = label.layoutY().rowTops
            for (i, row) in label.displayRows.enumerated() where i < tops.count {
                // "No agents running" isn't a run: nothing to click.
                if row.id == HoverLabel.emptyID { continue }
                let pitch = HoverLabel.rowHeight + HoverLabel.rowGap
                let y = top - tops[i] - HoverLabel.rowHeight - HoverLabel.rowGap / 2
                // Only the icon and name go to the run; the rest of the card
                // expands or minimises it like the bubble.
                // The whole row first (lowest): hovering anywhere on it shows its ×.
                if label.canClear(row) {
                    let line = label.lineHitSpan()
                    out.insert((id: "row:" + HoverLabel.lineID(row.id),
                                rect: CGRect(x: left + line.x, y: y, width: line.width, height: pitch)), at: 0)
                }
                let span = label.rowHitSpan(row)
                out.insert((id: "row:" + row.id, rect: CGRect(x: left + span.x, y: y, width: span.width, height: pitch)), at: 0)
                if label.canClear(row) {
                    let clear = label.clearHitSpan()
                    out.insert((id: "row:" + HoverLabel.clearID(row.id),
                                rect: CGRect(x: left + clear.x, y: y, width: clear.width, height: pitch)), at: 0)
                }
                // Expanded: the row's "⋯" options button at the right end.
                if label.expanded {
                    let more = label.moreHitSpan()
                    out.insert((id: "row:" + HoverLabel.moreID(row.id),
                                rect: CGRect(x: left + more.x, y: y, width: more.width, height: pitch)), at: 0)
                }
            }
            // Its side edges resize it, grabber included: both when expanded
            // (it stays centred), else the far one (the bubble's side stays put).
            let right = left + 2 * r + stretch
            let edges: [(x: Double, out: Double)] = label.expanded ? [(left, -1), (right, 1)]
                : spot.isRight ? [(left, -1)] : [(right, 1)]
            let inside = GlassConfig.resizeHitInside
            let reach = GlassConfig.resizeHitWidth - inside
            for e in edges {
                let x0 = e.out < 0 ? e.x - reach : e.x - inside
                out.insert((id: "row:" + Self.resizeID,
                            rect: CGRect(x: x0, y: bottom, width: reach + inside, height: 2 * r + lift)), at: 0)
            }
        }
        return out
    }
    /// Hover id of the card's side edges.
    private static let resizeID = HoverLabel.resizeID


    private var textStyle: HoverTextStyle {
        HoverTextStyle(rawValue: UserDefaults.standard.integer(forKey: GlassConfig.hoverTextStyleKey)) ?? .twoLines
    }

    /// Hover: which bubble is under the mouse. Only then does the panel catch
    /// clicks; everywhere else they go to the window behind.
    private func updateClickThrough() {
        guard press == nil else { return }  // mid-press or drag: keep hold of the mouse
        let mouse = NSEvent.mouseLocation
        // Full screen: move with the menu bar as it slides down and back up.
        if !sliding, placer.wouldMoveForMenuBar(mouse: mouse) {
            if placer.menuBarIsDown {
                // Going back up: macOS keeps the bars a moment after the mouse
                // leaves, so wait as long; stay down if the mouse comes back.
                if barsUpTask == nil {
                    barsUpTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .seconds(GlassConfig.menuBarUpDelay))
                        guard let self, !Task.isCancelled else { return }
                        self.barsUpTask = nil
                        let now = NSEvent.mouseLocation
                        guard self.placer.wouldMoveForMenuBar(mouse: now) else { return }
                        self.sliding = true
                        self.slide(glide: true) { _ = self.placer.menuBar(mouse: now) }
                        self.sliding = false
                    }
                }
            } else {
                sliding = true
                slide(glide: true) { _ = placer.menuBar(mouse: mouse) }
                sliding = false
            }
        } else if barsUpTask != nil, placer.menuBarIsDown {
            // Back on the bars before they went: stay down.
            barsUpTask?.cancel()
            barsUpTask = nil
        }
        let under = panel.isVisible && model.hop == .shown
            ? hoverableBubbles().first { $0.rect.contains(mouse) }?.id : nil
        // Over a row in the card still counts as the big bubble: the card stays open.
        let hovered = under.map { $0.hasPrefix("row:") ? BubblesView.bigID : $0 }
        let row = under.flatMap { $0.hasPrefix("row:") ? String($0.dropFirst(4)) : nil }
        let rowChanged = row != model.hoveredRowID
        if rowChanged { model.hoveredRowID = row }
        if hovered != model.hoveredBubbleID || rowChanged {
            model.hoveredBubbleID = hovered
            // A run: pointing hand (click to go there). The open card itself:
            // open hand (drag it, or click to close).
            let open = model.open || model.expanded
            // A row's empty space (around its ×) is the card itself, not a run.
            let onRun = row != nil && row?.hasPrefix("line:") == false
            (hovered == nil ? NSCursor.arrow : row == Self.resizeID ? NSCursor.resizeLeftRight
                : !onRun && open ? NSCursor.openHand : NSCursor.pointingHand).set()
            #if DEBUG
            print("[hover]", hovered ?? "none")
            #endif
        }
        // On a grabber: keep the resize arrow (the app behind may set its own).
        if row == Self.resizeID { NSCursor.resizeLeftRight.set() }
        if panel.ignoresMouseEvents == (hovered != nil) { panel.ignoresMouseEvents = hovered == nil }
    }

    /// A press on a bubble: a click if the mouse stays put, a drag if it moves.
    private struct Press {
        let id: String
        let start: CGPoint
        var last: CGPoint
        var dragging = false
        /// Recent mouse positions while dragging, for the flick's speed.
        var samples: [(point: CGPoint, time: TimeInterval)] = []
        /// The spot the hints last showed, to tick when it changes.
        var target: Int?
        /// Resizing the card: the x it's measured from (its middle when
        /// expanded, it grows both ways; else its bubble-side edge).
        var resizeCentre: CGFloat?

        /// Mouse speed over the last moment, in points per second.
        func velocity(now: TimeInterval) -> CGVector {
            let recent = samples.filter { now - $0.time <= GlassConfig.flickSampleSeconds }
            guard let first = recent.first, let last = recent.last, last.time - first.time > 0.005 else { return .zero }
            let dt = last.time - first.time
            return CGVector(dx: (last.point.x - first.point.x) / dt, dy: (last.point.y - first.point.y) / dt)
        }

        /// Where a flick would carry the bubble: the mouse plus its speed times
        /// `flickProjectionSeconds`. A slow drop lands where the mouse is.
        func projected(_ point: CGPoint, now: TimeInterval) -> CGPoint {
            let v = velocity(now: now)
            let t = GlassConfig.flickProjectionSeconds
            return CGPoint(x: point.x + v.dx * t, y: point.y + v.dy * t)
        }
    }
    private var press: Press?
    private var sliding = false

    private func mouseDown(at point: CGPoint) {
        let bubbles = hoverableBubbles()
        guard let bubble = bubbles.first(where: { $0.rect.contains(point) }) else { return }
        press = Press(id: bubble.id, start: point, last: point)
        if bubble.id == BubblesView.bigID { model.pressingBig = true }
        if bubble.id == "row:" + Self.resizeID, let card = bubbles.first(where: { $0.id == BubblesView.bigID })?.rect {
            press?.resizeCentre = model.expanded ? card.midX : placer.cardSpot.isRight ? card.maxX : card.minX
        }
    }
    /// Drags the open card's far edge to this width. Wider than it fits, it
    /// just follows. Narrower, it goes in stages (run times go, then names):
    /// it resists a push past each, then gives with a pop and a tick.
    private func resizeOpenCard(to want: Double) {
        guard var label = model.hoverLabel(forBubble: BubblesView.bigID, style: .twoLines) else { return }
        label.userWidth = nil
        label.squash = 0
        // The width each stage fits in.
        let fits: [Double] = (0...2).map { l in label.level = l; return label.listWidth }
        let push = GlassConfig.shrinkPushDistance
        var level = min(max(model.openLevel, 0), 2)
        let was = level
        // Push in past a stage to drop to the next; pull out past it to come back.
        while level < 2, want < fits[level] - push { level += 1 }
        while level > 0, want >= min(fits[level - 1], fits[level] + push) { level -= 1 }
        let fit = fits[level]
        // Full stage: follows the mouse. Shrunk stages hug their contents.
        let width = level == 0 ? min(max(want, fit), GlassConfig.expandedMaxWidth) : fit
        // Pushing or pulling against the stage: give a little, the rest resists.
        let over = level == 0 ? min(want - fit, 0) : want - fit
        let squash = -max(min(over, push), -push) * GlassConfig.shrinkResistance
        if level != was {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            withAnimation(.spring(response: GlassConfig.shrinkPopResponse, dampingFraction: GlassConfig.shrinkPopDamping)) {
                model.openLevel = level
                if level == 0 { model.openWidth = width }
                model.openSquash = 0
            }
            model.rejoinPulse += 1  // the pop: a soft swell and ripple
        } else {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) {
                if level == 0 { model.openWidth = width }
                model.openSquash = squash
            }
        }
    }

    /// When an edge was last clicked (a double click puts the width back to automatic).
    private var lastEdgeClick: TimeInterval = 0

    private func mouseDragged(to point: CGPoint) {
        guard var p = press else { return }
        if let centre = p.resizeCentre {
            NSCursor.resizeLeftRight.set()
            p.dragging = true
            press = p
            if model.expanded {
                // Live, no springs: the card follows the mouse exactly.
                let width = min(max(2 * abs(point.x - centre), GlassConfig.expandedMinWidth), GlassConfig.expandedMaxWidth)
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) { model.expandedWidth = width }
                placer.recompute()
            } else {
                resizeOpenCard(to: abs(point.x - centre))
            }
            return
        }
        if !p.dragging, placer.canDrag, hypot(point.x - p.start.x, point.y - p.start.y) >= GlassConfig.dragThreshold {
            p.dragging = true
            model.pressingBig = false
            NSCursor.closedHand.set()
            if let targets = placer.dragTargets() {
                // Round silhouettes, the bubble's own size.
                hints.show(spots: targets.spots, on: targets.screen)
                panel.orderFrontRegardless()  // the bubble stays above the outlines
            }
        }
        if p.dragging {
            let now = ProcessInfo.processInfo.systemUptime
            p.samples.append((point, now))
            p.samples.removeAll { now - $0.time > GlassConfig.flickSampleSeconds }
            placer.drag(by: CGVector(dx: point.x - p.last.x, dy: point.y - p.last.y))
            // Highlight where it would land, flick included; tick as that changes.
            let target = placer.dropIndex(at: p.projected(point, now: now))
            defer { hints.approach(point) }
            if target != p.target {
                if p.target != nil { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
                p.target = target
                hints.highlight(target)
            }
            p.last = point
        }
        press = p
    }

    private func mouseUp(at point: CGPoint) {
        guard let p = press else { return }
        press = nil
        model.pressingBig = false
        if p.resizeCentre != nil {
            // Let go mid-push: spring back out to the stage's width.
            if model.openSquash != 0 {
                withAnimation(.spring(response: GlassConfig.shrinkPopResponse, dampingFraction: GlassConfig.shrinkPopDamping)) {
                    model.openSquash = 0
                }
            }
            let now = ProcessInfo.processInfo.systemUptime
            if !p.dragging {
                if now - lastEdgeClick < NSEvent.doubleClickInterval {
                    if model.expanded { model.expandedWidth = nil; placer.recompute() } else {
                        withAnimation(.spring(response: GlassConfig.shrinkPopResponse, dampingFraction: GlassConfig.shrinkPopDamping)) {
                            model.openWidth = nil
                            model.openLevel = 0
                        }
                    }
                }
                lastEdgeClick = now
            }
            updateClickThrough()
            return
        } else if p.dragging {
            hints.hide()
            // Snap to where the flick carries it, springing into place.
            let drop = p.projected(point, now: ProcessInfo.processInfo.systemUptime)
            slide { placer.endDrag(at: drop) }
        } else {
            click(p.id)
            showMoveSpotsOnce()
        }
        NSCursor.arrow.set()
        model.hoveredBubbleID = nil
        model.hoveredRowID = nil
        updateClickThrough()
    }

    /// The very first click on the bubble: a glimpse of the spots it can be
    /// dragged to, so you know it moves.
    private func showMoveSpotsOnce() {
        let key = GlassConfig.seenMoveSpotsKey
        guard !UserDefaults.standard.bool(forKey: key), placer.canDrag, let targets = placer.dragTargets() else { return }
        UserDefaults.standard.set(true, forKey: key)
        hints.show(spots: targets.spots, on: targets.screen)
        panel.orderFrontRegardless()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(GlassConfig.firstClickSpotsSeconds))
            guard let self, self.press?.dragging != true else { return }
            self.hints.hide()
        }
    }

    /// Makes a placement change and slides the bubble there, overshooting a
    /// touch and settling, with a haptic click as it lands.
    /// Waiting to follow the bars back up (full screen).
    private var barsUpTask: Task<Void, Never>?

    /// Where a corner snap is heading, while it plays.
    private var snapTarget: CGRect?
    /// How it's getting there (the strip moves the same way).
    private var snapMotion: DockBadge.Glide = (0, (0, 0, 1, 1))

    /// `glide`: a soft ease with no bounce or haptic (moving with the menu bar).
    private func slide(glide: Bool = false, _ change: () -> Void) {
        let from = panel.frame
        change()
        let to = panel.frame
        guard from != to else {
            if !glide { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
            return
        }
        panel.setFrame(from, display: false)
        snapTarget = to
        snapMotion = glide ? (GlassConfig.menuBarGlideSeconds, GlassConfig.menuBarGlideCurve)
                           : (GlassConfig.cornerSnapSeconds, GlassConfig.cornerSnapCurve)
        updateDock()  // the strip heads for where the bubble lands
        NSAnimationContext.runAnimationGroup { context in
            context.duration = glide ? GlassConfig.menuBarGlideSeconds : GlassConfig.cornerSnapSeconds
            let c = glide ? GlassConfig.menuBarGlideCurve : GlassConfig.cornerSnapCurve
            context.timingFunction = CAMediaTimingFunction(controlPoints: Float(c.0), Float(c.1), Float(c.2), Float(c.3))
            panel.animator().setFrame(to, display: true)
        } completionHandler: {
            MainActor.assumeIsolated {
                if self.snapTarget == to { self.snapTarget = nil }
            }
            if !glide { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
        }
    }

    /// A click: the bubble or the card opens or closes the card (closing an
    /// expanded one minimises it); a run's icon or name brings that run to the front.
    private func click(_ id: String) {
        #if DEBUG
        print("[click]", id)
        #endif
        // The bubble or the card itself (not a row): open it up larger in the
        // middle of the screen, or back down.
        // The bubble or the card (not a run's icon or name): open the card, or
        // close it. Closing an expanded card minimises it too.
        // Anywhere else on a row: the same as the card.
        if id.hasPrefix("row:line:") { click(BubblesView.bigID); return }
        // A row's ×: stop tracking it (to past runs, back if it runs again).
        if id.hasPrefix("row:clear:") {
            let rowID = String(id.dropFirst("row:clear:".count))
            if let slot = model.visibleSlots.first(where: { $0.id == rowID }) {
                model.hoveredRowID = nil
                model.clear(slot)
                DispatchQueue.main.asyncAfter(deadline: .now() + GlassConfig.typeRowSeconds + 0.1) { [weak self] in
                    self?.updateClickThrough()
                }
            }
            return
        }
        if id == BubblesView.bigID {
            if model.expanded {
                model.open = false
                slide { placer.toggleExpanded() }  // back to its corner
            } else {
                model.open.toggle()
            }
            return
        }
        let slots = model.visibleSlots
        // A row in the card: that agent.
        let rowID = id.hasPrefix("row:") ? String(id.dropFirst(4)) : nil
        // A row's "⋯": its options menu, under the button.
        if let rowID, rowID.hasPrefix("more:"),
           let rect = hoverableBubbles().first(where: { $0.id == id })?.rect {
            let target = String(rowID.dropFirst("more:".count))
            DispatchQueue.main.async { [self] in showOptions(forRow: target, below: rect) }
            return
        }
        // A past run (expanded view): just open it.
        if let rowID, rowID.hasPrefix("past:") {
            let sid = String(rowID.dropFirst("past:".count))
            if let session = model.session(sid) {
                SessionJumper.jump(to: session, desktopID: model.claudeFocus.desktopIDs[session.id])
            }
            return
        }
        let isBig = id == BubblesView.bigID
        guard let slot = isBig ? model.bigBubbleSlot() : slots.first(where: { $0.id == (rowID ?? id) }) else { return }
        // A click always goes to the run (finished ones too).
        if let sid = slot.sessionID, let session = model.session(sid) {
            SessionJumper.jump(to: session, desktopID: model.claudeFocus.desktopIDs[session.id])
            // A finished or errored run you've now looked at leaves the bubble
            // (it stays under "Past runs" in the expanded view, until it runs again).
            if slot.state == .finished || slot.state == .error {
                // The row under the mouse is leaving: drop its hover now, and
                // look again once the card has settled (no stale highlight).
                model.hoveredRowID = nil
                model.dismiss(slot)
                DispatchQueue.main.asyncAfter(deadline: .now() + GlassConfig.typeRowSeconds + 0.1) { [weak self] in
                    self?.updateClickThrough()
                }
            }
        }
    }

    /// The "⋯" menu for a run in the expanded view. Kept short: open it, pin
    /// it, show its folder, and tidy it away (to past runs / out of history).
    private func showOptions(forRow rowID: String, below rect: CGRect) {
        let past = rowID.hasPrefix("past:")
        let sid = past ? String(rowID.dropFirst("past:".count))
            : model.visibleSlots.first { $0.id == rowID }?.sessionID
        guard let sid, let session = model.session(sid) else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ symbol: String, _ action: @escaping () -> Void) {
            let item = NSMenuItem(title: title, action: #selector(MenuAction.run), keyEquivalent: "")
            let target = MenuAction(action)
            item.target = target
            item.representedObject = target  // keeps the target alive
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(item)
        }
        add("Open run", "arrow.up.forward.app") { [self] in click("row:" + rowID) }
        if !past {
            let pinned = model.pinnedIDs.contains(sid)
            add(pinned ? "Unpin" : "Pin to top", pinned ? "pin.slash" : "pin") { [self] in model.togglePin(sid) }
        }
        if let cwd = session.cwd, FileManager.default.fileExists(atPath: cwd) {
            add("Show folder in Finder", "folder") {
                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: cwd)
            }
        }
        if !past, session.state == .finished || session.state == .error {
            menu.addItem(.separator())
            add("Move to past runs", "tray.and.arrow.down") { [self] in model.moveToPast(sid) }
        }
        if past {
            menu.addItem(.separator())
            add("Back to active", "arrow.uturn.backward") { [self] in model.moveToActive(sid) }
            add("Remove from history", "trash") { [self] in model.removeFromHistory(sid) }
            add("Clear all past runs", "clear") { [self] in model.clearHistory() }
        }
        // Open just under the button, its left edge lined up with it.
        menu.popUp(positioning: nil, at: CGPoint(x: rect.minX, y: rect.minY - 4), in: nil)
    }

    /// The front app's light/dark choice, on everything the bubble draws.
    private func observeStyle() {
        let appearance = withObservationTracking {
            model.style(for: placer.styleTarget?.id).appearance
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeStyle() }
        }
        if panel.appearance != appearance {
            panel.appearance = appearance
            dock.appearance = appearance
            hints.appearance = appearance
        }
    }

    /// Right-click on the bubble: light or dark over this app.
    private func showStyleMenu(at point: CGPoint) {
        guard let (id, name) = placer.styleTarget else { return }
        let menu = NSMenu()
        let header = NSMenuItem(title: id == AppModel.desktopStyleID ? "Style on Desktop" : "Style in \(name)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        let current = model.style(for: id)
        for style in AppStyle.allCases {
            let item = NSMenuItem(title: style.title, action: #selector(MenuAction.run), keyEquivalent: "")
            let target = MenuAction { [weak self] in self?.model.setStyle(style, for: id) }
            item.target = target
            item.representedObject = target  // keeps the action alive while the menu is up
            item.state = style == current ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: point, in: nil)
    }

    private func observe() {
        withObservationTracking {
            _ = model.bubbleVisible
            _ = model.visibleSlots
            _ = model.dockedRun?.id
            _ = model.dockedRun?.state
            _ = model.openLevel  // the strip mirrors the card's stage
            _ = model.openWidth  // and its width (longer names)
            _ = model.dockedRun?.sessionID.flatMap(model.session).map(model.displayName)  // renamed in Claude
            // Full screen it sits just past the card: follow the card's size.
            if model.dockedRun != nil, placer.frontWindow.fullScreen {
                _ = model.hoverLabel(forBubble: BubblesView.bigID, style: .twoLines)?.shapeKey
            }
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.apply(hop: false)
                self?.observe()
            }
        }
    }
}

/// Every few seconds while `active`; otherwise one update and nothing more.
private struct SecondTicks: TimelineSchedule {
    var active: Bool

    struct Ticks: Sequence, IteratorProtocol {
        var upcoming: Date?
        let step: TimeInterval?
        mutating func next() -> Date? {
            guard let date = upcoming else { return nil }
            upcoming = step.map { date.addingTimeInterval($0) }
            return date
        }
    }

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> Ticks {
        Ticks(upcoming: startDate, step: active ? GlassConfig.timeTickSeconds : nil)
    }
}

private struct OverlayRoot: View {
    let model: AppModel
    let placer: PlacementController
    @AppStorage(GlassConfig.hoverTextStyleKey) private var textStyle = 0
    @AppStorage(GlassConfig.showKindIconsKey) private var showIcons = true

    var body: some View {
        // While something is hovered, refresh now and then so "4 min ago" moves on.
        // A plain timer, only while a card or hover is showing.
        // (The animation schedule ran at full display rate even with a minimum
        // interval, which kept the app redrawing.)
        TimelineView(SecondTicks(active: model.shownBubbleID != nil)) { _ in
            bubbles
        }
    }

    private var bubbles: some View {
        let style = HoverTextStyle(rawValue: textStyle) ?? .twoLines
        return BubblesView(
            slots: model.visibleSlots,
            spot: placer.cardSpot,
            tight: placer.orbitTight,
            hoveredID: model.shownBubbleID,
            hop: model.hop,
            hoverLabel: model.hoverLabel(forBubble: model.shownBubbleID, style: style, icons: showIcons),
            icons: showIcons ? model.kindIcons() : [:],
            rejoinPulse: model.rejoinPulse,
            unseen: model.unseenCount,
            pressed: model.pressingBig
        )
    }
}

/// Runs a closure when its menu item is chosen.
private final class MenuAction: NSObject {
    let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func run() { action() }
}
