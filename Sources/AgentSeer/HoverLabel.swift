import AgentSeerCore
import AppKit
import SwiftUI

/// What the bubble says when you hover it.
@MainActor struct HoverLabel: Equatable {
    var name: String
    var status: String?

    /// Its state, for the status dot.
    var state: AgentState = .idle
    /// How the text is laid out (picked in the menu).
    var style: HoverTextStyle = .twoLines
    /// A small bubble's label: one short line whatever the style.
    var small = false
    /// Several agents: one row each, in a card.
    var rows: [Row] = []
    /// The row under the mouse: highlighted, so you can see it's clickable.
    var hoveredRow: String? = nil
    /// Open in the middle of the screen: the first row's icon minimises instead
    /// of expanding.
    var expanded = false
    /// Just hovered (not clicked open): only the agents' icons, side by side.
    var compact = false
    /// Every row the card measures for its columns (current and past).
    private var allRows: [Row] { rows + pastRows }
    /// Rows that are runs (not the "No agents running" line): what the
    /// columns are sized for.
    private var runRows: [Row] { allRows.filter { $0.id != Self.emptyID } }
    /// The open card is under the mouse (not on a run): a faint lift, to show
    /// it can be dragged or clicked.
    var boxHovered = false
    /// Under the mouse but not clicked open: a softer lift.
    var lightHover = false
    /// Expanded: finished runs you've already opened, under "Past runs".
    var pastRows: [Row] = []
    /// Open: the width you dragged it to (never narrower than it needs).
    var userWidth: Double? = nil
    /// Open at the corner: 0 everything, 1 without run times, 2 without names too.
    var level = 0
    /// Pushed past its stage, resisting before the next one gives: how far it
    /// gives (positive narrower, negative wider).
    var squash: Double = 0
    /// Show the glass grabbers on its resizable edges (hovered).
    var grabbers = false
    /// Hover/click id of the resize edges (and their grabbers).
    static let resizeID = "resize"
    /// A grabber is under the mouse or being dragged.
    var grabberHot: Bool { hoveredRow == Self.resizeID }
    /// How far this card is shrunk (only the open card at the corner shrinks).
    private var stage: Int { isCard && !expanded ? level : 0 }
    /// Shown as the card (rounded corners, smoked): open, not just hovered.
    var isCard: Bool { isList && !compact }

    /// What the card's shape depends on: animate when this changes, not when
    /// only the text (e.g. a run time) does.
    struct ShapeKey: Equatable {
        var width: Double, height: Double, card: Bool, boxHovered: Bool, lightHover: Bool
    }
    var shapeKey: ShapeKey {
        ShapeKey(width: listWidth, height: listHeight, card: isCard, boxHovered: boxHovered, lightHover: lightHover)
    }
    /// Letters in the longest piece of text on the card (what typing takes longest on).
    var longestText: Int { allRows.map { max($0.name.count, $0.status.count, $0.time?.count ?? 0) }.max() ?? 0 }

    struct Row: Equatable {
        var id: String
        var name: String
        var status: String
        var time: String?
        var colour: Color
        var icon: String?
        /// Who makes the agent (Claude, ChatGPT, …): the expanded view groups by it.
        var company: AgentCompany = .claude
        /// Pinned to the top of the list from its options menu.
        var pinned = false
        /// Branched from the row above: indented, with an arrow.
        var branch = false
        /// The last branch under its run (the tree line's rounded corner).
        var lastBranch = false
        /// The first branch under its run (its line starts under the run's icon).
        var firstBranch = false
        var detail: String { time.map { "\(status) · \($0)" } ?? status }
    }

    var isList: Bool { !rows.isEmpty || !pastRows.isEmpty }
    static let rowHeight: Double = GlassConfig.cardRowHeight
    static let rowGap: Double = GlassConfig.cardRowGap
    static let listPadV: Double = GlassConfig.cardPadding
    static let listPadH: Double = GlassConfig.cardPadding
    /// Run names, cut off with "…" past `cardNameMaxWidth`.
    private var nameColumn: Double {
        if stage >= 2 { return 0 }
        // Expanded: room for whole names.
        let fit = min(ceil(runRows.map { Self.width($0.name, GlassConfig.cardTextSize, .medium) }.max() ?? 0) + 2,
                      expanded ? GlassConfig.cardExpandedNameMaxWidth : GlassConfig.cardNameMaxWidth)
        // Pushing towards the stage where names go: they give way first.
        if stage == 1 { return max(fit - give, 0) }
        // Dragged wider: the names get the extra room.
        guard isCard, let w = resizedWidth else { return fit }
        return max(fit, w - give - 2 * Self.listPadH - otherColumns)
    }
    /// Pushed past the stage (not yet given): how much narrower. The column
    /// that goes next takes it, so you can see what's about to go.
    private var give: Double { expanded ? 0 : max(squash, 0) }
    /// How far through the push it is (0…1), to fade what's going.
    var giveFraction: Double { min(give / max(GlassConfig.shrinkPushDistance * GlassConfig.shrinkResistance, 1), 1) }
    /// The dragged width, kept between the automatic width and the maximum.
    private var resizedWidth: Double? {
        // Shrunk a stage or more: it hugs what's left, whatever was dragged.
        stage > 0 ? nil : userWidth.map { min(max($0, expanded ? GlassConfig.expandedMinWidth : stage > 0 ? 0 : GlassConfig.cardMinWidth), GlassConfig.expandedMaxWidth) }
    }
    /// A run row's columns other than the name.
    private var otherColumns: Double {
        GlassConfig.cardIconSize + iconGap + GlassConfig.cardNameGap
            + GlassConfig.cardDotSize + GlassConfig.cardDotGap
            + statusColumn + timeGap + timeColumn + moreColumn
    }
    /// Gaps that go with the name and time columns (gone when they are).
    private var iconGap: Double { stage >= 2 ? 0 : GlassConfig.cardIconGap }
    private var timeGap: Double { stage >= 1 ? 0 : GlassConfig.cardTimeGap }
    /// How wide the card's name column is (wider when dragged wider).
    var nameColumnWidth: Double { nameColumn }
    /// Width of one row's name as shown (cut off past the name column).
    func nameWidth(_ row: Row) -> Double {
        min(ceil(Self.width(row.name, GlassConfig.cardTextSize, .medium)) + 2, nameColumn - branchIndent(row))
    }
    /// How much further in a branch's name starts than other names (taken
    /// from its name column). Collapsed (no names) there's none: the tree line
    /// fits in the icon's place, so the statuses stay lined up.
    func branchIndent(_ row: Row) -> Double {
        row.branch && stage < 2 ? GlassConfig.branchIndent - GlassConfig.cardIconSize : 0
    }
    /// The width of a branch's tree line, in the icon's place.
    func branchSlot(_ row: Row) -> Double { GlassConfig.cardIconSize + branchIndent(row) }
    /// A row's clickable part, the icon and name (what highlights on hover):
    /// its left edge and width, from the card's left edge.
    func rowHitSpan(_ row: Row) -> (x: Double, width: Double) {
        let pad = GlassConfig.cardRowHighlightPadH
        // A branch: just its name (its tree line isn't part of it).
        // Collapsed (no names), the line is all there is: it's the clickable part.
        let skip = row.branch && stage < 2 ? branchSlot(row) + GlassConfig.cardIconGap : 0
        return (Self.listPadH + skip - pad, GlassConfig.cardIconSize + GlassConfig.cardIconGap + branchIndent(row) - skip + nameWidth(row) + 2 * pad)
    }
    private var statusColumn: Double {
        ceil(runRows.map {
            Self.width($0.status, GlassConfig.cardTextSize, .regular)
                + ($0.pinned ? GlassConfig.pinIconGap + GlassConfig.pinIconSize : 0)
        }.max() ?? 0) + 2
    }
    /// Expanded: room for each row's "⋯" options button at the right end.
    private var moreColumn: Double { expanded ? GlassConfig.moreButtonGap + GlassConfig.moreButtonSize : 0 }
    /// A whole row, edge to edge: its left edge and width.
    func lineHitSpan() -> (x: Double, width: Double) {
        let pad = GlassConfig.cardRowHighlightPadH
        return (Self.listPadH - pad, listWidth - 2 * Self.listPadH + 2 * pad)
    }
    /// A row's ×, where its time is: its left edge and width.
    func clearHitSpan() -> (x: Double, width: Double) {
        let pad = GlassConfig.cardRowHighlightPadH
        return (listWidth - Self.listPadH - moreColumn - GlassConfig.clearButtonSize - pad, GlassConfig.clearButtonSize + 2 * pad)
    }
    /// A row's "⋯" button: its left edge and width, from the card's left edge.
    func moreHitSpan() -> (x: Double, width: Double) {
        let pad = GlassConfig.cardRowHighlightPadH
        return (listWidth - Self.listPadH - GlassConfig.moreButtonSize - pad, GlassConfig.moreButtonSize + 2 * pad)
    }
    private var timeColumn: Double {
        // Sized for the widest time, not the current one, so the ticking
        // seconds never resize the card (resizing the glass costs CPU).
        guard stage < 1, runRows.contains(where: { $0.time != nil }) else { return 0 }
        // Pushing towards the stage where times go: they give way first.
        return max(ceil(Self.width(Self.timeTemplate, GlassConfig.cardTextSize, .regular)) + 6 - give, 0)
    }
    /// The card's size.
    var listWidth: Double {
        if compact {
            let n = Double(rows.count)
            return 2 * Self.listPadH + n * GlassConfig.cardIconSize + max(n - 1, 0) * GlassConfig.compactIconGap
        }
        // "No agents running": room for the whole sentence (no icon), and for
        // any past runs listed under it.
        var sentence = 0.0
        if isEmptyState, let row = rows.first {
            sentence = ceil(Self.width(row.name, GlassConfig.cardTextSize, .medium)) + 2
        }
        let inner = max(sentence, runsInner)
        // Just "No agent activity": hug the sentence, no spare room.
        let quiet = isEmptyState && pastRows.isEmpty
        let fit = max(2 * Self.listPadH + inner, expanded ? GlassConfig.expandedMinWidth : stage > 0 || quiet ? 0 : GlassConfig.cardMinWidth - give)
        guard isCard else { return fit }
        // Pushed in: the going column already took it. Pulled out: a touch wider.
        if quiet && !expanded { return fit }
        if give > 0 { return max(fit, (resizedWidth ?? 0) - give) }
        return max(fit, resizedWidth ?? 0) - (expanded ? 0 : squash)
    }
    /// Width inside the padding a run row needs (icon, name, status, time, ⋯).
    private var runsInner: Double {
        if isEmptyState && pastRows.isEmpty { return 0 }
        return nameColumn + otherColumns
    }
    var listHeight: Double {
        if compact { return 2 * Self.listPadV + Self.rowHeight }
        if expanded { return layoutY().end + Self.listPadV }
        return 2 * Self.listPadV + Double(rows.count) * Self.rowHeight + Double(max(rows.count - 1, 0)) * Self.rowGap
    }

    /// Expanded: the runs grouped by company, groups in a fixed order, each
    /// group keeping the runs' order (most urgent first).
    var groups: [(company: AgentCompany, rows: [Row])] {
        AgentCompany.allCases.compactMap { company in
            let these = rows.filter { $0.company == company }
            return these.isEmpty ? nil : (company, these)
        }
    }
    /// The rows in the order they're drawn (grouped when expanded).
    var displayRows: [Row] { expanded ? groups.flatMap(\.rows) + pastRows : rows }

    /// Expanded layout, top down from the card's top edge: where each drawn
    /// row's top is, and where the content ends.
    func layoutY() -> (rowTops: [Double], end: Double) {
        var y = Self.listPadV
        var tops: [Double] = []
        if expanded {
            y += GlassConfig.expandedHeaderHeight + GlassConfig.expandedHeaderGap
            for (i, group) in groups.enumerated() {
                if i > 0 { y += GlassConfig.groupGap }
                if !isEmptyState { y += GlassConfig.groupLabelHeight + GlassConfig.groupLabelGap }
                for (j, _) in group.rows.enumerated() {
                    if j > 0 { y += Self.rowGap }
                    tops.append(y)
                    y += Self.rowHeight
                }
            }
            if !pastRows.isEmpty {
                if !groups.isEmpty { y += GlassConfig.groupGap }
                y += GlassConfig.groupLabelHeight + GlassConfig.groupLabelGap
                for (j, _) in pastRows.enumerated() {
                    if j > 0 { y += Self.rowGap }
                    tops.append(y)
                    y += Self.rowHeight
                }
            }
        } else {
            for i in rows.indices {
                if i > 0 { y += Self.rowGap }
                tops.append(y)
                y += Self.rowHeight
            }
        }
        return (tops, y)
    }

    /// How far the card reaches up past the round bubble.
    func lift(radius r: Double) -> Double { isList ? max(listHeight - 2 * r, 0) : 0 }

    private var layout: HoverTextStyle { small ? .oneLine : style }
    private var big: Double { GlassConfig.hoverNameSize }
    private var little: Double { GlassConfig.hoverStatusSize }
    private var lineSize: Double { small ? GlassConfig.smallHoverTextSize : 12 }
    /// How long the run has lasted, e.g. "3m 12s".
    var time: String? = nil

    /// Status with the run time after it.
    private var statusLine: String? {
        guard let status else { return time }
        return time.map { "\(status) · \($0)" } ?? status
    }
    /// Name with the run time after it (styles that don't show the status).
    private var nameLine: String { time.map { "\(name) · \($0)" } ?? name }
    private var oneLine: String { statusLine.map { "\(name) · \($0)" } ?? name }
    private static let dotSize: Double = 7, dotGap: Double = 5
    /// The widest a run time gets ("59m 59s"; past an hour it's "1h 04m").
    static let timeTemplate = "00 min ago"
    /// The placeholder row when nothing is running (not clickable, no options).
    static let emptyID = "empty"
    var isEmptyState: Bool { rows.count == 1 && rows[0].id == Self.emptyID }
    /// Hover/click id of a row's "⋯" button.
    static func moreID(_ rowID: String) -> String { "more:" + rowID }
    /// The whole width of a row (hovering it shows its ×), and the × itself.
    static func lineID(_ rowID: String) -> String { "line:" + rowID }
    static func clearID(_ rowID: String) -> String { "clear:" + rowID }

    /// A live run's row can be cleared (not past runs, not "no agents").
    func canClear(_ row: Row) -> Bool {
        stage < 1 && row.id != Self.emptyID && !row.id.hasPrefix("past:")
    }
    /// The pointer is somewhere on this row: its × shows instead of its time.
    private func showsClear(_ row: Row) -> Bool {
        canClear(row) && [row.id, Self.lineID(row.id), Self.clearID(row.id)].contains(hoveredRow)
    }

    private static func width(_ text: String, _ size: Double, _ weight: NSFont.Weight) -> Double {
        // Measured once per text, size and weight: the card's layout asks for
        // the same widths many times a frame and on every mouse move.
        let key = "\(size)|\(weight.rawValue)|\(text)"
        if let known = widthCache[key] { return known }
        let w = Double((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)]).width)
        if widthCache.count > 2000 { widthCache.removeAll() }
        widthCache[key] = w
        return w
    }
    /// Only used on the main thread (layout and hit-testing).
    nonisolated(unsafe) private static var widthCache: [String: Double] = [:]

    /// Width of the text block, in points (cut off with "…" past the maximum).
    var textWidth: Double {
        if isList { return listWidth - 2 * Self.listPadH }
        // Measure with the widest time, so the ticking seconds don't resize the pill.
        if time != nil, time != Self.timeTemplate {
            var fixed = self
            fixed.time = Self.timeTemplate
            return fixed.textWidth
        }
        let w: Double = switch layout {
        case .twoLines: max(Self.width(name, big, .semibold), statusLine.map { Self.width($0, little, .regular) } ?? 0)
        case .oneLine: Self.width(oneLine, lineSize, .medium)
        case .statusFirst: max(Self.width(status ?? name, big, .semibold), status == nil ? 0 : Self.width(nameLine, little, .regular))
        case .dotAndName: Self.dotSize + Self.dotGap + Self.width(nameLine, big, .semibold)
        }
        // A little spare, so the seconds ticking over doesn't nudge the pill.
        return min(ceil(w) + 6, small ? GlassConfig.smallHoverMaxTextWidth : GlassConfig.hoverMaxTextWidth)
    }

    /// How far the pill reaches left of a round bubble of this radius, in
    /// points. The text starts `hoverTextLeading` radii in from the left end and
    /// stops `hoverTextIntoBubble` radii short of the round end's centre.
    func stretch(radius r: Double) -> Double {
        if isList { return max(listWidth - 2 * r, 0) }
        return max(textWidth + (GlassConfig.hoverTextLeading - 1 + GlassConfig.hoverTextIntoBubble) * r, 0)
    }

    /// The text, laid out in this label's style.
    /// `typed` (0...1) is how far the typing-in animation has got.
    @ViewBuilder func content(typed: Double) -> some View {
        if isList {
            if compact {
                // Hovered: each agent's icon, in its colour, side by side.
                HStack(spacing: GlassConfig.compactIconGap) {
                    ForEach(rows, id: \.id) { row in
                        Image(systemName: row.icon ?? AgentKind.code.symbol)
                            .font(.system(size: GlassConfig.cardIconSize * 0.75, weight: .regular))
                            .foregroundStyle(row.colour)
                            .frame(width: GlassConfig.cardIconSize, height: GlassConfig.cardIconSize)
                    }
                }
                .frame(height: Self.rowHeight)
            } else {
            let chars = typed * Double(longestText)
            if expanded {
                VStack(alignment: .leading, spacing: 0) {
                    // Header: the module's name.
                    HStack(alignment: .firstTextBaseline) {
                        Text(GlassConfig.expandedTitle)
                            .font(.system(size: GlassConfig.expandedTitleSize, weight: .semibold))
                            .foregroundStyle(.primary)
                        Spacer(minLength: 0)
                    }
                    .frame(height: GlassConfig.expandedHeaderHeight)
                    Color.clear.frame(height: GlassConfig.expandedHeaderGap)
                    ForEach(Array(groups.enumerated()), id: \.offset) { i, group in
                        // Company label above its runs (none above "No agents running").
                        if !isEmptyState {
                        Text(group.company.title)
                            .font(.system(size: GlassConfig.groupLabelSize, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(height: GlassConfig.groupLabelHeight, alignment: .leading)
                            .padding(.top, i > 0 ? GlassConfig.groupGap : 0)
                            .padding(.bottom, GlassConfig.groupLabelGap)
                        }
                        VStack(alignment: .leading, spacing: Self.rowGap) {
                            ForEach(group.rows, id: \.id) { row in rowView(row, chars: chars) }
                        }
                        .animation(.spring(response: GlassConfig.rowMoveSpring, dampingFraction: 0.9), value: group.rows.map(\.id))
                    }
                    // Runs you've already opened once finished, quieter.
                    if !pastRows.isEmpty {
                        Text(GlassConfig.pastRunsTitle)
                            .font(.system(size: GlassConfig.groupLabelSize, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(height: GlassConfig.groupLabelHeight, alignment: .leading)
                            .padding(.top, groups.isEmpty ? 0 : GlassConfig.groupGap)
                            .padding(.bottom, GlassConfig.groupLabelGap)
                        VStack(alignment: .leading, spacing: Self.rowGap) {
                            ForEach(pastRows, id: \.id) { row in rowView(row, chars: chars) }
                        }
                        .animation(.spring(response: GlassConfig.rowMoveSpring, dampingFraction: 0.9), value: pastRows.map(\.id))
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: Self.rowGap) {
                    ForEach(rows, id: \.id) { row in rowView(row, chars: chars) }
                }
                .animation(.spring(response: GlassConfig.rowMoveSpring, dampingFraction: 0.9), value: rows.map(\.id))
            }
            }
        } else {
            single
        }
    }

    /// One run: icon and name (highlighted on hover), dot, status, tag, time.
    private func pastFaded(_ row: Row) -> Bool {
        row.id.hasPrefix("past:") && hoveredRow != row.id && hoveredRow != Self.moreID(row.id)
    }

    @ViewBuilder private func rowView(_ row: Row, chars: Double) -> some View {
        if row.id == Self.emptyID {
            // Nothing running: just the sentence, no icon or status.
            HStack(spacing: 0) {
                TypedText(text: row.name, chars: chars)
                    .font(.system(size: GlassConfig.cardTextSize, weight: .medium))
                    .foregroundStyle(.primary)
                    .fixedSize()
                Spacer(minLength: 0)
            }
            .font(.system(size: GlassConfig.cardTextSize))
            .foregroundStyle(row.colour)
            .frame(height: Self.rowHeight)
            .transition(.rowInOut)
        } else {
            runRow(row, chars: chars)
        }
    }

    @ViewBuilder private func runRow(_ row: Row, chars: Double) -> some View {
        // Shrinking or growing a stage: each row's column goes or comes back a
        // beat after the one above.
        let index = Double(rows.firstIndex { $0.id == row.id } ?? 0)
        let fade = Animation.easeOut(duration: GlassConfig.stageFadeSeconds).delay(index * GlassConfig.stageStaggerSeconds)
        HStack(spacing: 0) {
            // Icon and name: the hovered row's highlight sits behind just these.
            HStack(spacing: iconGap) {
                if row.branch {
                    // A branch is always the same kind of agent as the run it came
                    // from, so no icon: the tree line down from that run takes its place.
                    BranchLine(first: row.firstBranch, last: row.lastBranch, pitch: Self.rowHeight + Self.rowGap,
                               reach: stage >= 2 ? GlassConfig.cardNameGap : iconGap)
                        .stroke(.primary.opacity(GlassConfig.branchLineOpacity),
                                style: StrokeStyle(lineWidth: GlassConfig.branchLineWidth, lineCap: .round, lineJoin: .round))
                        .frame(width: branchSlot(row), height: GlassConfig.cardIconSize)
                        .accessibilityLabel("Branch of the run above")
                } else {
                    Image(systemName: row.icon ?? AgentKind.code.symbol)
                        .font(.system(size: GlassConfig.cardIconSize * 0.75, weight: .regular))
                        .frame(width: GlassConfig.cardIconSize, height: GlassConfig.cardIconSize)
                }
                RetypedText(text: row.name, chars: chars)
                    .font(.system(size: GlassConfig.cardTextSize, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: nameWidth(row), alignment: .leading)
                    .opacity(stage >= 2 ? 0 : stage == 1 ? 1 - 0.6 * giveFraction : 1)
                    .offset(x: stage >= 2 ? -GlassConfig.stageSlide : 0)
                    .animation(fade, value: stage >= 2)
            }
            .background {
                RoundedRectangle(cornerRadius: GlassConfig.cardRowHighlightCorner, style: .continuous)
                    .fill(row.colour.opacity(hoveredRow == row.id ? GlassConfig.cardRowHighlightOpacity : 0))
                    .padding(.horizontal, -GlassConfig.cardRowHighlightPadH)
                    .padding(.vertical, -GlassConfig.cardRowHighlightPadV)
                    // A branch: behind its name only, not its tree line.
                    // (Collapsed, no names: behind the line, the only thing there.)
                    .padding(.leading, row.branch && stage < 2 ? branchSlot(row) + iconGap : 0)
            }
            .animation(.easeOut(duration: 0.12), value: hoveredRow == row.id)
            // The same width on every row (a branch's line takes room from its name,
            // not from this), so the statuses all line up.
            .frame(width: GlassConfig.cardIconSize + iconGap + nameColumn, alignment: .leading)
            .padding(.trailing, GlassConfig.cardNameGap)
            StatusDot(status: row.status)
                .padding(.trailing, GlassConfig.cardDotGap)
            RetypedText(text: row.status, chars: chars).lineLimit(1)
            if row.pinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: GlassConfig.pinIconSize))
                    .padding(.leading, GlassConfig.pinIconGap)
            }
            Spacer(minLength: timeGap)
            TypedText(text: row.time ?? "", chars: chars).monospacedDigit().lineLimit(1)
                .foregroundStyle(row.colour.opacity(GlassConfig.cardTimeOpacity))
                .fixedSize()
                .frame(width: timeColumn, alignment: .trailing)
                .clipped()
                .opacity(stage >= 1 || showsClear(row) ? 0 : 1 - 0.6 * giveFraction)
                .offset(x: stage >= 1 ? GlassConfig.stageSlide : 0)
                .animation(fade, value: stage >= 1)
                .overlay(alignment: .trailing) {
                    // Hovering the row: an × in place of its time, to stop tracking it.
                    if canClear(row) {
                        let on = hoveredRow == Self.clearID(row.id)
                        Image(systemName: "xmark")
                            .font(.system(size: GlassConfig.cardTextSize * 0.8, weight: .semibold))
                            .foregroundStyle(.primary)
                            .opacity(showsClear(row) ? (on ? GlassConfig.moreButtonHoverOpacity : GlassConfig.clearButtonOpacity) : 0)
                            .frame(width: GlassConfig.clearButtonSize, height: GlassConfig.clearButtonSize)
                            .background {
                                RoundedRectangle(cornerRadius: GlassConfig.cardRowHighlightCorner, style: .continuous)
                                    .fill(.primary.opacity(on ? GlassConfig.cardRowHighlightOpacity * 0.6 : 0))
                                    .padding(.horizontal, -GlassConfig.cardRowHighlightPadH)
                                    .padding(.vertical, -GlassConfig.cardRowHighlightPadV)
                            }
                            .animation(.easeOut(duration: 0.12), value: showsClear(row))
                            .animation(.easeOut(duration: 0.12), value: on)
                            .accessibilityLabel("Clear \(row.name)")
                    }
                }
            if expanded, row.id != Self.emptyID {
                // Options for this run (open, pin, remove from history…).
                let on = hoveredRow == Self.moreID(row.id)
                Image(systemName: "ellipsis")
                    .font(.system(size: GlassConfig.cardTextSize, weight: .semibold))
                    .foregroundStyle(.primary)
                    .opacity(on ? GlassConfig.moreButtonHoverOpacity : GlassConfig.moreButtonOpacity)
                    .frame(width: GlassConfig.moreButtonSize, height: GlassConfig.moreButtonSize)
                    .background {
                        RoundedRectangle(cornerRadius: GlassConfig.cardRowHighlightCorner, style: .continuous)
                            .fill(.primary.opacity(on ? GlassConfig.cardRowHighlightOpacity * 0.6 : 0))
                            .padding(.horizontal, -GlassConfig.cardRowHighlightPadH)
                            .padding(.vertical, -GlassConfig.cardRowHighlightPadV)
                    }
                    .animation(.easeOut(duration: 0.12), value: on)
                    .padding(.leading, GlassConfig.moreButtonGap)
            }
        }
        .font(.system(size: GlassConfig.cardTextSize))
        .foregroundStyle(row.colour)
        .frame(height: Self.rowHeight)
        // Past runs are faded; hovered, back to full brightness.
        .opacity(pastFaded(row) ? GlassConfig.pastRunsOpacity : 1)
        .animation(.easeOut(duration: 0.15), value: pastFaded(row))
        .transition(.rowInOut)
    }

    @ViewBuilder private var single: some View {
        switch layout {
        case .twoLines:
            VStack(alignment: .leading, spacing: 1) {
                TypedText(text: name).font(.system(size: big, weight: .semibold)).lineLimit(1)
                if let statusLine { TypedText(text: statusLine).font(.system(size: little)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1) }
            }
        case .oneLine:
            TypedText(text: oneLine).font(.system(size: lineSize, weight: .medium)).monospacedDigit().lineLimit(1)
        case .statusFirst:
            VStack(alignment: .leading, spacing: 1) {
                TypedText(text: status ?? name).font(.system(size: big, weight: .semibold)).lineLimit(1)
                if status != nil { TypedText(text: nameLine).font(.system(size: little)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1) }
            }
        case .dotAndName:
            HStack(spacing: Self.dotGap) {
                Circle().fill(GlassPillView.colour(state)).frame(width: Self.dotSize, height: Self.dotSize)
                TypedText(text: nameLine).font(.system(size: big, weight: .semibold)).monospacedDigit().lineLimit(1)
            }
        }
    }
}


/// Ways to show the hover text, to compare (picked in the menu).
enum HoverTextStyle: Int, CaseIterable {
    case twoLines, oneLine, statusFirst, dotAndName

    var menuTitle: String {
        switch self {
        case .twoLines: "Name, status underneath"
        case .oneLine: "One line"
        case .statusFirst: "Status first"
        case .dotAndName: "Coloured dot and name"
        }
    }
}

/// A branch row's piece of the tree line: down from the row above (from just
/// under its icon, for the first branch), then across towards this row's icon.
/// The last branch turns a rounded corner; the others carry straight on down.
private struct BranchLine: Shape {
    var first: Bool
    var last: Bool
    /// One row plus the gap: how far up the row above's middle is.
    var pitch: Double
    /// The empty space after this shape before the row's next words (the
    /// name, or collapsed, the status dot): the line runs into it.
    var reach: Double

    func path(in rect: CGRect) -> Path {
        let x = GlassConfig.cardIconSize / 2           // under the original's icon
        let mid = rect.midY
        let top = mid - pitch                           // the row above's middle
        // Stops the same clear space short of what follows as it starts under the icon above.
        let end = max(rect.maxX + reach - GlassConfig.branchLineGap, x + GlassConfig.branchCornerRadius + 2)
        let r = GlassConfig.branchCornerRadius
        var p = Path()
        // The first starts just under the original's icon; the rest carry on
        // from the branch above's corner.
        p.move(to: CGPoint(x: x, y: first ? top + GlassConfig.cardIconInkHeight / 2 + GlassConfig.branchLineGap : top))
        if last {
            p.addLine(to: CGPoint(x: x, y: mid - r))
            p.addQuadCurve(to: CGPoint(x: x + r, y: mid), control: CGPoint(x: x, y: mid))
        } else {
            p.addLine(to: CGPoint(x: x, y: mid))
        }
        p.addLine(to: CGPoint(x: end, y: mid))
        return p
    }
}
