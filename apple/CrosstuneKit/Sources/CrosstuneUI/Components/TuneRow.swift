import CrosstuneAnalytics
import CrosstuneDesign
import CrosstuneStore
import SwiftUI

/// The one tune row, wherever tunes are listed. On iPhone and iPad it is one line: status glyph,
/// title, and the key at the trailing edge, with a second line only for tunings, capos,
/// archived, or a note from its screen. A long title or second line wraps rather than truncating. At
/// the accessibility text sizes the key moves under the title so nothing clips. An archived row's title is in secondary text. In a list the row speaks its position but never draws it.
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

    private var phoneRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: spacing(12)) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: spacing.rowLineGap) {
                    titleLine
                    secondLine
                    keyPill
                }
            } else {
                titleLine
                    .frame(maxWidth: .infinity, alignment: .leading)
                keyPill
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text.accessibilityLabel(position: position))
    }

    private var titleLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: spacing(8)) {
            if showsStatus { StatusGlyph(text.status).opacity(fade) }
            VStack(alignment: .leading, spacing: spacing.rowLineGap) {
                Text(text.title)
                    .contentMask()
                    .font(.platform(.body))
                    .foregroundStyle(text.isArchived ? .textSecondary : .textPrimary)
                    .opacity(fade)
                if !dynamicTypeSize.isAccessibilitySize { secondLine }
            }
        }
    }

    @ViewBuilder private var secondLine: some View {
        if dynamicTypeSize.isAccessibilitySize {
            ForEach(text.tuningParts.enumerated(), id: \.offset) { _, part in
                detailLine(Text(part))
                    .opacity(fade)
            }
            noteLine(text.stateLine, beforeNote: text.archivedLine)
        } else {
            noteLine(text.secondLine, beforeNote: text.secondLineBeforeNote)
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

    @ViewBuilder private var keyPill: some View {
        if let key = text.key {
            KeyPill(key.key, suffix: key.suffix, size: .compact)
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
            listRowBackground(isSelected ? nil : Color.clear)
                .selectedRowProminence(isSelected: isSelected)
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
