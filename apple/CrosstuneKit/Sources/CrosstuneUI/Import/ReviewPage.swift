import CrosstuneCommands
import CrosstuneDesign
import SwiftUI

/// Shows every tune that a source gave, to check and edit before Add, under the questions that
/// Add waits for.
struct ReviewPage: View {
    let review: ReviewSession

    var body: some View {
        content
            .onChange(of: review.leftToChoose) { _, left in
                guard left == 0 else { return }
                var text = AttributedString(ImportCopy.nothingLeftToChoose)
                // It waits for what an answer says about its own tune.
                text.accessibilitySpeechAnnouncementPriority = .low
                AccessibilityNotification.Announcement(text).post()
            }
    }

    private var content: some View {
        #if os(macOS)
            MacReview(review: review)
        #else
            PhoneReview(review: review)
        #endif
    }
}

/// What to know about the whole import, over its tunes.
struct ReviewNotes: View {
    let review: ReviewSession

    var body: some View {
        if review.rows.isEmpty || review.dropped > 0 || review.showsHelp {
            ReviewSection {
                if review.rows.isEmpty { Text(ImportCopy.noTunesFound) }
                if review.dropped > 0 {
                    Text(ImportCopy.overLimitNote)
                        .foregroundStyle(.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if review.showsHelp {
                    ImportHelp(label: ImportCopy.whatCanIPaste, destination: ImportCopy.helpURL)
                }
            }
        }
    }
}

#if os(iOS)
    private struct PhoneReview: View {
        let review: ReviewSession

        @Environment(\.windowIsRegular) private var windowIsRegular
        @Environment(\.dynamicTypeSize) private var typeSize
        @AccessibilityFocusState private var focusedCheck: String?

        var body: some View {
            GroupedForm {
                ReviewNotes(review: review)
                if review.leftToChoose > 0 {
                    Section {
                        Text(ImportCopy.leftToChoose(review.leftToChoose))
                            .foregroundStyle(.textSecondary)
                    }
                }
                SameNameQuestions(review: review, focusedCheck: windowIsRegular ? nil : $focusedCheck)
                TuningQuestion(review: review)
                if !review.rows.isEmpty {
                    if windowIsRegular { table } else { groups }
                }
            }
            .onChange(of: Set(review.rows.filter(\.included).map(\.key))) { before, now in
                // A check can send its row to another group, where it is a new element.
                let changed = before.symmetricDifference(now)
                guard changed.count == 1, let row = changed.first else { return }
                // VoiceOver leaves the old element only after this update.
                Task { focusedCheck = row }
            }
        }

        /// Every tune, with its values to change in place.
        private var table: some View {
            Section {
                // A row stacks at these sizes, so its values are in no column.
                if !typeSize.isAccessibilitySize { FoundTuneTableHeading() }
                ForEach(review.rows) { row in
                    FoundTuneTableRow(shown: review.shownTune(row), review: review)
                        .equatable()
                }
            } header: {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ImportCopy.tunesFound(review.rows.count))
                        Text(ImportCopy.tapToChange)
                            .font(PageStyle.secondary)
                            .foregroundStyle(.textSecondary)
                    }
                    Spacer(minLength: 0)
                    setForAll
                }
            }
        }

        /// The tunes that no question shows, the ones that are hard to read first.
        @ViewBuilder private var groups: some View {
            let asked = Set(review.questions.map(\.row))
            let others = review.rows.filter { !asked.contains($0.key) }
            let hardToRead = others.filter(\.tune.hardToRead)
            let tunes = others.filter { !$0.tune.hardToRead }
            if !hardToRead.isEmpty {
                ReviewSection(ImportCopy.hardToReadHeader(hardToRead.count)) {
                    ForEach(hardToRead) { row($0) }
                }
            }
            ReviewSection(tunes.isEmpty ? nil : ImportCopy.tunesHeader(tunes.count)) {
                ForEach(tunes) { row($0) }
            } accessory: {
                setForAll
            }
        }

        private func row(_ row: ReviewRow) -> some View {
            FoundTuneRow(shown: review.shownTune(row), review: review, focusedCheck: $focusedCheck)
                .equatable()
        }

        private var setForAll: some View {
            NavigationLink(ImportCopy.setForAll, value: ImportPage.setForAll)
                .buttonStyle(.text)
        }
    }

    /// The widths that the headings and every row of the table share, so the columns line up.
    private enum FoundTuneColumns {
        static let key: CGFloat = 88
        static let status: CGFloat = 148
        static let spacing: CGFloat = 12
    }

    /// The names of the columns. VoiceOver leaves them out, since each control has its own name.
    private struct FoundTuneTableHeading: View {
        @ScaledMetric private var keyWidth = FoundTuneColumns.key
        @ScaledMetric private var statusWidth = FoundTuneColumns.status

        var body: some View {
            HStack(spacing: FoundTuneColumns.spacing) {
                Color.clear.frame(width: minimumTapTarget, height: 0)
                Text(ColumnTarget.title.label)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(TuneFieldLabels.key)
                    .frame(width: keyWidth, alignment: .leading)
                Text(TuneFieldLabels.status)
                    .frame(width: statusWidth, alignment: .leading)
                Color.clear.frame(width: minimumTapTarget, height: 0)
            }
            .font(PageStyle.secondary)
            .foregroundStyle(.textSecondary)
            .accessibilityHidden(true)
        }
    }

    /// One tune in a wide window, with its values to change in place.
    private struct FoundTuneTableRow: View, Equatable {
        let shown: ShownTune
        let review: ReviewSession

        @Environment(\.dynamicTypeSize) private var typeSize
        @ScaledMetric private var keyWidth = FoundTuneColumns.key
        @ScaledMetric private var statusWidth = FoundTuneColumns.status

        nonisolated static func == (before: Self, after: Self) -> Bool { before.shown == after.shown }

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: FoundTuneColumns.spacing) {
                IncludedCheck(shown: shown, review: review)
                VStack(alignment: .leading, spacing: 2) {
                    // Large text leaves no room for the menus beside the title.
                    let layout =
                        typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                        : AnyLayout(
                            HStackLayout(alignment: .firstTextBaseline, spacing: FoundTuneColumns.spacing))
                    layout {
                        FoundTitleField(shown: shown, review: review)
                            .submitLabel(.done)
                        keyMenu
                        statusMenu
                    }
                    FoundTuneNotes(
                        details: FoundTuneText.otherDetails(shown.tune, played: shown.tuningChoices.played),
                        notes: FoundTuneText.notes(
                            shown.row, notImported: shown.notImported, saysHardToRead: true))
                }
                NavigationLink(value: ImportPage.editTune(row: shown.id)) {
                    Image(systemName: "chevron.forward")
                }
                .buttonStyle(.icon)
                // The label's own arrow is the touch target, so the list draws no second one.
                .navigationLinkIndicatorVisibility(.hidden)
                .accessibilityLabel(ImportCopy.editTune(shown.name))
                .contentMask()
            }
        }

        private var keyMenu: some View {
            let key = KeyModeText.row(key: shown.row.tune.key, modes: shown.row.tune.modes)
            return ValueMenu(
                label: ImportCopy.key(of: shown.name), value: key?.pill?.shown ?? key?.text,
                spokenValue: key?.spoken, width: typeSize.isAccessibilitySize ? nil : keyWidth
            ) {
                KeyChoices(shown: shown, review: review)
            }
        }

        private var statusMenu: some View {
            ValueMenu(
                label: ImportCopy.status(of: shown.name), value: StatusStyle.label(shown.status),
                spokenValue: nil, width: typeSize.isAccessibilitySize ? nil : statusWidth
            ) {
                StatusChoices(shown: shown, review: review)
            }
        }
    }

    /// A value of the table that a tap changes from a menu.
    private struct ValueMenu<Items: View>: View {
        let label: String
        /// Nil shows Not Set.
        let value: String?
        /// How a screen reader says the value, when it differs.
        let spokenValue: String?
        let width: CGFloat?
        @ViewBuilder let items: Items

        var body: some View {
            Menu {
                items
            } label: {
                HStack(spacing: 4) {
                    Text(value ?? TuneFieldLabels.notSet)
                        .foregroundStyle(Palette.color(value == nil ? .textSecondary : .textPrimary))
                        .multilineTextAlignment(.leading)
                    Image(systemName: "chevron.up.chevron.down")
                        .imageScale(.small)
                        .foregroundStyle(Palette.textSecondary)
                }
                .frame(width: width, alignment: .leading)
                .frame(minHeight: minimumTapTarget)
                .contentShape(.rect)
            }
            .labelMenuAppearance(ring: .rounded)
            .accessibilityLabel(label)
            .accessibilityValue(spokenValue ?? value ?? TuneFieldLabels.notSet)
            .contentMask()
        }
    }
#endif
