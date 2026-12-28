#if os(macOS)
    import CrosstuneCommands
    import CrosstuneDesign
    import SwiftUI

    /// The Mac's review of an import: the questions, then a table of the tunes whose values change
    /// in place.
    struct MacReview: View {
        let review: ReviewSession

        var body: some View {
            MacFormScroll {
                ReviewNotes(review: review)
                SameNameQuestions(review: review)
                TuningQuestion(review: review)
                if !review.rows.isEmpty {
                    MacFormSection(
                        ImportCopy.tunesFound(review.rows.count), subtitle: ImportCopy.clickToChange, card: false
                    ) {
                        table
                    }
                }
            }
        }

        /// A form card draws all of its rows at once, which is slow for hundreds of tunes, so the
        /// table is a lazy stack in the card's own look.
        private var table: some View {
            LazyVStack(spacing: 0) {
                ForEach(review.rows) { row in
                    VStack(spacing: 0) {
                        if row.key != review.rows.first?.key {
                            Rectangle()
                                .fill(Palette.border)
                                .frame(height: 1)
                                .padding(.horizontal, MacForm.rowInset)
                        }
                        MacFoundTuneRow(shown: review.shownTune(row), review: review)
                            .equatable()
                    }
                }
            }
            .padding(MacForm.cardPadding)
            .background(Palette.surface, in: .rect(cornerRadius: MacForm.cardRadius))
            .macSurfaceContainer()
        }
    }

    /// One tune of the table. Its arrow opens the fields that the table has no column for.
    private struct MacFoundTuneRow: View, Equatable {
        private static let keyWidth: CGFloat = 88
        private static let statusWidth: CGFloat = 132

        let shown: ShownTune
        let review: ReviewSession

        @State private var isOpen = false
        @FocusState private var genreFocused: Bool

        nonisolated static func == (before: Self, after: Self) -> Bool { before.shown == after.shown }

        var body: some View {
            HStack(alignment: .top, spacing: 8) {
                IncludedCheck(shown: shown, review: review)
                    .frame(height: MacControl.regularHeight)
                VStack(alignment: .leading, spacing: 4) {
                    values
                    FoundTuneNotes(
                        details: FoundTuneText.otherDetails(shown.tune, played: shown.tuningChoices.played),
                        notes: FoundTuneText.notes(
                            shown.row, notImported: shown.notImported, saysHardToRead: true))
                    if isOpen {
                        MacFormSection {
                            FoundTuneFields(shown: shown, review: review, genreFocus: $genreFocused)
                        }
                    }
                }
            }
            .padding(MacForm.rowPadding)
        }

        private var values: some View {
            HStack(spacing: 8) {
                FoundTitleField(shown: shown, review: review)
                keyMenu
                    .frame(width: Self.keyWidth, alignment: .leading)
                MacPullDown(
                    ImportCopy.status(of: shown.name), value: StatusStyle.label(shown.status), kind: .value
                ) {
                    StatusChoices(shown: shown, review: review)
                }
                .labelsHidden()
                .frame(width: Self.statusWidth, alignment: .leading)
                Button {
                    isOpen.toggle()
                } label: {
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                }
                .buttonStyle(.icon)
                .accessibilityLabel(ImportCopy.moreDetails(of: shown.name))
                .accessibilityAddTraits(isOpen ? .isSelected : [])
                .contentMask()
            }
        }

        private var keyMenu: some View {
            let key = KeyModeText.row(key: shown.row.tune.key, modes: shown.row.tune.modes)
            return MacPullDown(
                ImportCopy.key(of: shown.name), value: key?.pill?.shown ?? key?.text ?? TuneFieldLabels.notSet,
                spokenValue: key?.spoken, isSet: key != nil, kind: .value
            ) {
                KeyChoices(shown: shown, review: review)
            }
            .labelsHidden()
        }
    }
#endif
