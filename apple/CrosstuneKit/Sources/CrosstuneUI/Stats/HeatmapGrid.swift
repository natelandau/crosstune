import CrosstuneDesign
import SwiftUI

/// Equal cells with a fixed gap, filled a row at a time or a column at a time, so a point maps to
/// a cell and a cell to its frame without a view per cell taking taps.
struct HeatmapLayout: Equatable {
    let columns: Int
    let rows: Int
    let gap: CGFloat
    /// Whether cells fill each column top to bottom before the next, as weeks do in a year grid.
    let byColumns: Bool

    /// The cell under `point` in a grid of `size`, or nil outside it. A point in a gap belongs to
    /// the cell before it.
    func cell(at point: CGPoint, in size: CGSize) -> Int? {
        guard columns > 0, rows > 0, CGRect(origin: .zero, size: size).contains(point) else { return nil }
        let column = min(Int(point.x / ((size.width + gap) / CGFloat(columns))), columns - 1)
        let row = min(Int(point.y / ((size.height + gap) / CGFloat(rows))), rows - 1)
        return byColumns ? column * rows + row : row * columns + column
    }

    /// Where `cell` sits in a grid of `size`.
    func frame(of cell: Int, in size: CGSize) -> CGRect {
        let column = byColumns ? cell / rows : cell % columns
        let row = byColumns ? cell % rows : cell / columns
        let width = max((size.width - gap * CGFloat(columns - 1)) / CGFloat(columns), 0)
        let height = max((size.height - gap * CGFloat(rows - 1)) / CGFloat(rows), 0)
        return CGRect(
            x: CGFloat(column) * (width + gap), y: CGFloat(row) * (height + gap), width: width, height: height)
    }
}

/// One cell of a heatmap.
struct HeatmapCell: Equatable {
    /// 0 for nothing, 1 through 4 for a step of the heatmap ramp.
    let level: Int
    /// Shown for the calendar's shape and never chosen, such as a day after the period's end.
    var isDimmed = false
}

/// A heatmap whose cells are too small to be tap targets: the grid takes the tap and the pointer
/// itself and reports the cell under them. `cells` follow the layout's order; nil is a blank slot.
/// The chosen cell carries a ring, drawn over the grid so a move redraws the ring alone.
struct HeatmapGrid: View {
    let layout: HeatmapLayout
    let cells: [HeatmapCell?]
    let selected: Int?
    /// What VoiceOver reads for a cell; nil hides it.
    let label: (Int) -> String?
    let tap: (Int) -> Void
    let hover: (Int?) -> Void

    @State private var size = CGSize.zero

    var body: some View {
        HeatmapCells(layout: layout, cells: cells, label: label)
            .equatable()
            .onGeometryChange(for: CGSize.self) {
                $0.size
            } action: {
                size = $0
            }
            .overlay(alignment: .topLeading) { ring }
            .contentShape(.rect)
            .gesture(
                SpatialTapGesture().onEnded { tap in
                    if let cell = choosable(at: tap.location) { self.tap(cell) }
                }
            )
            .onContinuousHover { phase in
                switch phase {
                case .active(let location): hover(choosable(at: location))
                case .ended: hover(nil)
                }
            }
    }

    private func choosable(at point: CGPoint) -> Int? {
        guard let cell = layout.cell(at: point, in: size), cells.indices.contains(cell),
            let entry = cells[cell], !entry.isDimmed
        else { return nil }
        return cell
    }

    @ViewBuilder private var ring: some View {
        if let selected, cells.indices.contains(selected) {
            let frame = layout.frame(of: selected, in: size)
            RoundedRectangle(cornerRadius: 2)
                .stroke(.textPrimary, lineWidth: 1.5)
                .frame(width: frame.width, height: frame.height)
                .offset(x: frame.minX, y: frame.minY)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// The cells, equal for equal cells, so their VoiceOver labels are made once per heatmap rather
/// than on every move of the pointer.
private struct HeatmapCells: View, Equatable {
    let layout: HeatmapLayout
    let cells: [HeatmapCell?]
    let label: (Int) -> String?

    @Environment(\.colorScheme) private var scheme

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.layout == rhs.layout && lhs.cells == rhs.cells
    }

    var body: some View {
        if layout.byColumns {
            HStack(alignment: .top, spacing: layout.gap) {
                ForEach(0..<layout.columns, id: \.self) { column in
                    VStack(spacing: layout.gap) {
                        ForEach(0..<layout.rows, id: \.self) { row in
                            cell(column * layout.rows + row)
                        }
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: layout.gap) {
                ForEach(0..<layout.rows, id: \.self) { row in
                    HStack(spacing: layout.gap) {
                        ForEach(0..<layout.columns, id: \.self) { column in
                            cell(row * layout.columns + column)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func cell(_ index: Int) -> some View {
        let shape = RoundedRectangle(cornerRadius: 2)
        if let entry = cells.indices.contains(index) ? cells[index] : nil {
            Group {
                if entry.level > 0 {
                    shape.fill(Palette.heatmap(entry.level, scheme: scheme))
                } else {
                    // An empty cell is blank: a hairline ring keeps its slot without reading as a step.
                    shape.strokeBorder(Palette.border, lineWidth: 1)
                }
            }
            .opacity(entry.isDimmed ? StatsStyle.afterEndOpacity : 1)
            .aspectRatio(1, contentMode: .fit)
            .accessibilityHeatmapCell(label(index))
        } else {
            Color.clear.aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
        }
    }
}

extension View {
    @ViewBuilder fileprivate func accessibilityHeatmapCell(_ label: String?) -> some View {
        if let label {
            accessibilityElement().accessibilityLabel(label)
        } else {
            accessibilityHidden(true)
        }
    }

    /// Makes a heatmap one focus stop that the arrow keys, Home, and End walk. `move` returns the
    /// detail of the cell it moved to, which VoiceOver reads, or nil for a key it left alone.
    func heatmapKeyboard(_ move: @escaping (KeyEquivalent) -> String?) -> some View {
        modifier(HeatmapKeyboard(move: move))
    }
}

private struct HeatmapKeyboard: ViewModifier {
    let move: (KeyEquivalent) -> String?

    #if !os(macOS)
        @FocusState private var focused: Bool
    #endif
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    func body(content: Content) -> some View {
        content
            #if os(macOS)
                .macFocusStop(shape: .rect)
            #else
                .focusable()
                .focused($focused)
            #endif
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end]) { press in
                guard let detail = move(press.key) else { return .ignored }
                // The detail changes in place, which VoiceOver would not otherwise read.
                if voiceOverEnabled {
                    // High priority cuts off the last detail, so held arrow keys read only the latest.
                    var text = AttributedString(detail)
                    text.accessibilitySpeechAnnouncementPriority = .high
                    AccessibilityNotification.Announcement(text).post()
                }
                return .handled
            }
    }
}

/// How far an arrow key moves through cells in reading order, for a grid `length` cells across.
enum HeatmapStep {
    /// Rows of `length` cells: a month calendar's weeks, or a day's hours.
    static func byRows(_ key: KeyEquivalent, length: Int) -> Int? {
        switch key {
        case .leftArrow: -1
        case .rightArrow: 1
        case .upArrow: -length
        case .downArrow: length
        default: nil
        }
    }

    /// A week per column: the year grid, where a column away is a week away.
    static func byWeekColumns(_ key: KeyEquivalent) -> Int? {
        switch key {
        case .leftArrow: -7
        case .rightArrow: 7
        case .upArrow: -1
        case .downArrow: 1
        default: nil
        }
    }
}
