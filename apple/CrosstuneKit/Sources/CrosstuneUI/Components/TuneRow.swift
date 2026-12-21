import CrosstuneAnalytics
import CrosstuneDesign
import CrosstuneStore
import SwiftUI

/// The one tune row, wherever tunes are listed. On iPhone and iPad it is one line: status glyph,
/// title, and the key at the trailing edge, with a second line only for tunings, capos, or a note
/// from its screen. An archived row draws the archive symbol, a title in secondary text, an
/// Archived badge before the key, and a key with no hue. A long title or second line wraps rather
/// than truncating. The key moves under the title at the accessibility text sizes, and an archived
/// row's badge and key move there from ``archivedStackingSize`` up, so nothing clips. In a list the
/// row speaks its position but never draws it.
/// The Mac shows the same row on one line, as ``MacTuneRow``.
public struct TuneRow: View {
    private let text: TuneRowText
    private let position: Int?
    private let stacked: Bool
    private let showsStatus: Bool
    private let isDimmed: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.spacing) private var spacing

    /// `instruments` are the ones the musician plays, whose tunings the row names.
    public init(tune: Tune, userTune: UserTune, instruments: Set<String>, position: Int? = nil) {
        self.init(tune: tune, userTune: userTune, instruments: instruments, position: position, stacked: false)
    }

    /// `stacked` draws the iPhone and iPad row on every platform, for a snapshot of those screens
    /// rendered on a Mac. `note` ends the second line, as ``TuneRowText/note`` says. `dimmed`
    /// fades a row that cannot act now, all but its note, which says why and so stays readable.
    init(
        tune: Tune, userTune: UserTune, instruments: Set<String>, position: Int? = nil, stacked: Bool = false,
        note: String? = nil, showsStatus: Bool = true, dimmed: Bool = false
    ) {
        text = TuneRowText(tune: tune, userTune: userTune, instruments: instruments, note: note)
        self.position = position
        self.stacked = stacked
        self.showsStatus = showsStatus
        isDimmed = dimmed
    }

    private var fade: Double { isDimmed ? MediaRow.dimmedOpacity : 1 }

    public var body: some View {
        #if os(macOS)
            if stacked {
                phoneRow
            } else {
                MacTuneRow(text: text, position: position, showsStatus: showsStatus, dimmed: isDimmed)
            }
        #else
            phoneRow
        #endif
    }

    /// The smallest text size at which every archived row moves its badge and key under the title.
    /// From here up, they can leave too little room beside them for a whole word.
    private static let archivedStackingSize = DynamicTypeSize.xLarge

    /// Whether the badge and key sit under the title. The text size alone decides, so all the
    /// archived rows in a list look the same.
    private static func stacksKey(isArchived: Bool, at textSize: DynamicTypeSize) -> Bool {
        textSize.isAccessibilitySize || (isArchived && textSize >= archivedStackingSize)
    }

    private var phoneRow: some View {
        let stacksKey = Self.stacksKey(isArchived: text.isArchived, at: dynamicTypeSize)
        // The status glyph stays in one place for both layouts, so it animates when a tune is
        // archived.
        return HStack(alignment: .firstTextBaseline, spacing: spacing(12)) {
            titleLine(stacksKey: stacksKey)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !stacksKey { badgeAndKey }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text.accessibilityLabel(position: position))
    }

    private func titleLine(stacksKey: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: spacing(8)) {
            if showsStatus { StatusGlyph(text.status, archived: text.isArchived).opacity(fade) }
            VStack(alignment: .leading, spacing: spacing.rowLineGap) {
                Text(text.title)
                    .contentMask()
                    .font(.platform(.body))
                    .foregroundStyle(text.isArchived ? .textSecondary : .textPrimary)
                    .opacity(fade)
                secondLine
                if stacksKey, text.isArchived || text.key != nil {
                    FlowLayout(spacing: spacing(8), lineSpacing: spacing.rowLineGap) { badgeAndKey }
                }
            }
        }
    }

    @ViewBuilder private var secondLine: some View {
        if dynamicTypeSize.isAccessibilitySize {
            ForEach(text.tuningParts.enumerated(), id: \.offset) { _, part in
                detailLine(Text(part))
                    .opacity(fade)
            }
            noteLine(text.note, beforeNote: nil)
        } else {
            noteLine(text.secondLine, beforeNote: text.tunings)
        }
    }

    /// `line`, which ends in the row's note. A faded row fades `beforeNote` and keeps the note at
    /// full strength.
    @ViewBuilder private func noteLine(_ line: String?, beforeNote: String?) -> some View {
        if isDimmed, let note = text.note {
            let faded = Text(beforeNote.map { $0 + TuneRowText.separator } ?? "")
                .foregroundStyle(AnyShapeStyle.textSecondary.opacity(MediaRow.dimmedOpacity))
            detailLine(Text("\(faded)\(note)"))
        } else if let line {
            detailLine(Text(line))
                .opacity(fade)
        }
    }

    private func detailLine(_ line: Text) -> some View {
        line
            .font(.platform(.subheadline))
            .monospacedDigit()
            .foregroundStyle(.textSecondary)
    }

    @ViewBuilder private var badgeAndKey: some View {
        if text.isArchived {
            Badge(TuneRowText.archived, size: .row)
                .fixedSize()
                .opacity(fade)
        }
        if let key = text.key {
            KeyPill(key.key, suffix: key.suffix, size: .compact, quiet: text.isArchived)
                .fixedSize()
                .opacity(fade)
        }
    }
}

extension View {
    /// A list row's background on the page background: clear, so the page shows through, unless
    /// the list selects the row, which keeps the system's selection fill.
    func unselectedRowBackground(isSelected: Bool) -> some View {
        #if os(macOS)
            self
        #else
            tintedColumnSelection(isSelected: isSelected, fallback: isSelected ? nil : Color.clear)
        #endif
    }
}

#if DEBUG
    #Preview("Tune rows") {
        List {
            ForEach(SampleCatalog.entries, id: \.tune.id) { entry in
                TuneRow(tune: entry.tune, userTune: entry.userTune, instruments: SampleCatalog.instruments)
            }
        }
    }

    #Preview("List rows") {
        List {
            ForEach(SampleCatalog.entries.prefix(4).enumerated(), id: \.element.tune.id) { index, entry in
                TuneRow(
                    tune: entry.tune, userTune: entry.userTune, instruments: ["violin"], position: index + 1)
            }
        }
    }
#endif
