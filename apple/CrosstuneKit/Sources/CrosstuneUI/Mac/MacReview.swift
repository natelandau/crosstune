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
                    // Another review can hold another tune under the key of a row that is open.
                    .id(review.id)
                }
            }
        }

        private var table: some View {
            MacLazyCard(review.rows) { row in
                MacFoundTuneRow(shown: review.shownTune(row), review: review)
                    .equatable()
            } heading: {
                MacFoundTuneHeading()
            }
        }
    }

    /// Rows in the look of a form card, under a heading row. A form card draws all of its rows at
    /// once, which is slow for hundreds of tunes.
    struct MacLazyCard<Item: Identifiable, Row: View, Heading: View>: View {
        private let items: [Item]
        private let dividesHeading: Bool
        private let row: (Item) -> Row
        private let heading: Heading

        init(
            _ items: [Item], dividesHeading: Bool = false, @ViewBuilder row: @escaping (Item) -> Row,
            @ViewBuilder heading: () -> Heading
        ) {
            self.items = items
            self.dividesHeading = dividesHeading
            self.row = row
            self.heading = heading()
        }

        var body: some View {
            LazyVStack(alignment: .leading, spacing: 0) {
                heading
                    .padding(MacForm.rowPadding)
                ForEach(items) { item in
                    VStack(spacing: 0) {
                        if dividesHeading || item.id != items.first?.id {
                            Rectangle()
                                .fill(Palette.border)
                                .frame(height: 1)
                                .padding(.horizontal, MacForm.rowInset)
                        }
                        row(item)
                            .padding(MacForm.rowPadding)
                    }
                }
            }
            .padding(MacForm.cardPadding)
            .background(Palette.surface, in: .rect(cornerRadius: MacForm.cardRadius))
            .macSurfaceContainer()
        }
    }

    /// The widths that the headings and every row of the table share, so the columns line up.
    private enum MacFoundTuneColumns {
        static let key: CGFloat = 88
        static let status: CGFloat = 132
        static let spacing: CGFloat = 8
    }

    /// The names of the columns. VoiceOver leaves them out, since each control has its own name.
    private struct MacFoundTuneHeading: View {
        var body: some View {
            HStack(spacing: MacFoundTuneColumns.spacing) {
                // Hidden copies of a row's controls hold the columns that have no name.
                Toggle(isOn: .constant(false)) { EmptyView() }
                    .labelsHidden()
                    .toggleStyle(.macCheckbox)
                    .hidden()
                Text(ColumnTarget.title.label)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(TuneFieldLabels.key)
                    .frame(width: MacFoundTuneColumns.key, alignment: .leading)
                Text(TuneFieldLabels.status)
                    .frame(width: MacFoundTuneColumns.status, alignment: .leading)
                Button {
                } label: {
                    Image(systemName: "chevron.down")
                }
                .buttonStyle(.icon)
                .hidden()
            }
            .font(MacStyle.secondary)
            .foregroundStyle(Palette.textSecondary)
            .accessibilityHidden(true)
        }
    }

    /// One tune of the table. Its arrow opens the fields that the table has no column for.
    private struct MacFoundTuneRow: View, Equatable {
        let shown: ShownTune
        let review: ReviewSession

        @State private var isOpen = false
        @FocusState private var genreFocused: Bool

        nonisolated static func == (before: Self, after: Self) -> Bool { before.shown == after.shown }

        var body: some View {
            HStack(alignment: .top, spacing: MacFoundTuneColumns.spacing) {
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
        }

        private var values: some View {
            HStack(spacing: MacFoundTuneColumns.spacing) {
                FoundTitleField(shown: shown, review: review)
                keyMenu
                    .frame(width: MacFoundTuneColumns.key, alignment: .leading)
                MacPullDown(
                    ImportCopy.status(of: shown.name), value: StatusStyle.label(shown.status), kind: .value
                ) {
                    StatusChoices(shown: shown, review: review)
                }
                .labelsHidden()
                .frame(width: MacFoundTuneColumns.status, alignment: .leading)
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
