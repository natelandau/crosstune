import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import CrosstuneVocabulary
import SwiftUI

#if os(iOS)
    /// One tune of the import, on a page of its own. Each change applies at once.
    struct EditFoundTunePage: View {
        let review: ReviewSession
        let row: String

        @FocusState private var genreFocused: Bool

        var body: some View {
            GroupedForm {
                if let row = review.rows.first(where: { $0.key == row }) {
                    let shown = review.shownTune(row)
                    Section {
                        if let line = PhotoLine(row.tune) { WrittenLine(line: line, showsWholePage: true) }
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(ColumnTarget.title.label)
                                .foregroundStyle(.textPrimary)
                                .accessibilityHidden(true)
                            FoundTitleField(shown: shown, review: review) { genreFocused = true }
                                .returnFocuses($genreFocused)
                        }
                        FoundTuneNotes(
                            details: "",
                            notes: FoundTuneText.notes(row, notImported: shown.notImported, saysHardToRead: true))
                    }
                    Section(TuneFieldLabels.status) {
                        StatusPicker(
                            status: Binding {
                                shown.status
                            } set: { status in
                                review.change(row: row.key) { $0.status = status }
                            }
                        )
                        // As segments, so the heading alone names the field.
                        .environment(\.rowsOutsideForm, true)
                    }
                    Section(TuneFieldLabels.key) {
                        KeyChooser(
                            key: Binding {
                                row.tune.key ?? ""
                            } set: { key in
                                review.change(row: row.key) { $0.key = key.isEmpty ? nil : key }
                            }
                        )
                        .chipRowInsets()
                        .listRowBackground(Color.clear)
                    }
                    Section(TuneFieldLabels.details) {
                        FoundTuneFields(shown: shown, review: review, genreFocus: $genreFocused)
                    }
                }
            }
        }
    }
#endif

/// The rows for Mode, Genre, Type, Tuning, and Learned From of a found tune. They show and change
/// the row's own values, not what merges into it.
struct FoundTuneFields: View {
    let shown: ShownTune
    let review: ReviewSession
    let genreFocus: FocusState<Bool>.Binding

    @Environment(\.store) private var store
    @FocusState private var typeFocused: Bool
    @State private var learnedFromEditor = NameListEditorModel.editing(.learnedFrom)
    /// The mode rows, whose empty one for a new part is a step that no tune stores.
    @State private var modeValues: TuneFormValues
    @State private var tuningFields: TuningFields

    init(shown: ShownTune, review: ReviewSession, genreFocus: FocusState<Bool>.Binding) {
        self.shown = shown
        self.review = review
        self.genreFocus = genreFocus
        var values = TuneFormValues()
        values.modes = shown.row.tune.modes
        _modeValues = State(initialValue: values)
        _tuningFields = State(initialValue: TuningFields(shown))
    }

    var body: some View {
        let tune = shown.row.tune
        ModeRows(values: $modeValues)
            .onChange(of: modeValues.modes) { _, modes in
                review.change(row: shown.id) { $0.modes = modes.filter { !$0.isEmpty } }
            }
        SuggestionField(
            TuneFieldLabels.genre, value: text(\.genre), suggestions: Vocabulary.genres,
            maxLength: Vocabulary.Limits.Tune.genre, focus: genreFocus
        )
        .returnFocuses($typeFocused)
        SuggestionField(
            TuneFieldLabels.tuneType, value: text(\.tuneType),
            suggestions: TuneSuggestions.types(genre: tune.genre ?? "", catalogTypes: review.tuneTypes),
            maxLength: Vocabulary.Limits.Tune.tuneType, focus: $typeFocused
        )
        .submitLabel(.done)
        if tuningFields.showsLooseTuning {
            SuggestionField(
                TuneFieldLabels.tuning,
                value: Binding {
                    tune.looseTuning ?? ""
                } set: {
                    tuningFields.setLooseTuning($0, row: shown.id, in: review)
                },
                suggestions: [],
                maxLength: Vocabulary.Limits.Tune.tuning)
        }
        TuningRows(instruments: tuningFields.instruments, played: review.played, values: tunings)
        NameListFormRow(
            label: TuneFieldLabels.learnedFrom,
            names: Binding {
                tune.learnedFromNames
            } set: { names in
                review.change(row: shown.id) { $0.learnedFromNames = names }
            },
            editor: learnedFromEditor, field: .learnedFrom, onChangedEverywhere: review.renameLearnedFrom
        )
        .task { await learnedFromEditor.loadIndex(from: store) }
        // On this row because there can be no tuning row.
        .onChange(of: shown.tuningChoices) { tuningFields.follow(shown) }
    }

    private func text(_ field: WritableKeyPath<FoundTune, String?>) -> Binding<String> {
        Binding {
            shown.row.tune[keyPath: field] ?? ""
        } set: { typed in
            review.change(row: shown.id) { $0[keyPath: field] = typed.isEmpty ? nil : typed }
        }
    }

    /// The tunings as the tune form's rows hold them. A write goes out for the one instrument that
    /// it changes.
    private var tunings: Binding<TuneFormValues> {
        let settled = shown.tuningChoices.settle(shown.row.tune)
        let tune = tuningFields.showsLooseTuning || settled.given == .dontImport ? shown.row.tune : settled.tune
        var values = TuneFormValues()
        for instrument in tuningFields.instruments {
            values.tunings[instrument] = TuningValues(
                tuning: tune.tunings[instrument] ?? "", capo: tune.capos[instrument])
        }
        return Binding {
            values
        } set: { changed in
            for instrument in tuningFields.instruments
            where changed.tuning(instrument) != values.tuning(instrument) {
                tuningFields.set(changed.tuning(instrument), instrument: instrument, row: shown.id, in: review)
            }
        }
    }
}

/// The tuning fields that one tune shows. They follow the answers about tunings and the instruments
/// in Settings, but a field that the person edited stays, also when it is empty.
struct TuningFields {
    private(set) var instruments: [String]
    /// Whether a field shows the tuning that names no instrument.
    private(set) var showsLooseTuning: Bool
    private var editedInstruments: Set<String> = []
    /// True from an edit of that tuning until an answer sends it to another field.
    private var hasEditedLooseTuning = false
    /// The answers that the fields followed last.
    private var tuningChoices: TuningChoices

    init(_ shown: ShownTune) {
        tuningChoices = shown.tuningChoices
        (instruments, showsLooseTuning) = Self.fields(shown, edited: [], hasEditedLooseTuning: false)
    }

    private static func fields(
        _ shown: ShownTune, edited: Set<String>, hasEditedLooseTuning: Bool
    ) -> (instruments: [String], showsLooseTuning: Bool) {
        let settled = shown.tuningChoices.settle(shown.row.tune)
        let shownAlways = settled.isWaiting ? [] : shown.tuningChoices.played
        let instruments = Vocabulary.instruments.filter { instrument in
            shownAlways.contains(instrument) || settled.tune.tunings[instrument] != nil
                || settled.tune.capos[instrument] != nil || edited.contains(instrument)
        }
        // A person who imports no tunings gets no field whose text Add would leave out.
        let showsLooseTuning =
            settled.isWaiting || (instruments.isEmpty && settled.given != .dontImport) || hasEditedLooseTuning
        return (instruments, showsLooseTuning)
    }

    /// Writes one field to the review.
    @MainActor
    mutating func set(_ values: TuningValues, instrument: String, row: String, in review: ReviewSession) {
        review.setTuning(values, instrument: instrument, row: row, keepsLooseTuning: showsLooseTuning)
        editedInstruments.insert(instrument)
    }

    /// Writes the tuning that names no instrument to the review.
    @MainActor
    mutating func setLooseTuning(_ tuning: String, row: String, in review: ReviewSession) {
        review.change(row: row) { $0.looseTuning = tuning.isEmpty ? nil : tuning }
        hasEditedLooseTuning = true
    }

    mutating func follow(_ shown: ShownTune) {
        if shown.tuningChoices.hasNewAnswer(since: tuningChoices, for: shown.row.tune) { hasEditedLooseTuning = false }
        tuningChoices = shown.tuningChoices
        (instruments, showsLooseTuning) = Self.fields(
            shown, edited: editedInstruments, hasEditedLooseTuning: hasEditedLooseTuning)
    }
}
