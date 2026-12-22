import CrosstuneAnalytics
import CrosstuneDesign
import CrosstuneVocabulary
import SwiftUI

/// The status field's choices, one per word, which are what a musician chooses by.
enum StatusField {
    static var segments: [(value: String, label: String)] {
        Vocabulary.statuses.map { ($0, StatusStyle.label($0)) }
    }

    /// The segment shown as chosen. A stored status this build cannot read shows as want to learn.
    static func chosen(_ status: String) -> String {
        StatusStyle.normalized(status)
    }
}

/// The tune form's status field: a menu row in a form, and the segments in an editor of its
/// own, where one press sets it.
struct StatusPicker: View {
    @Binding var status: String

    #if !os(macOS)
        @Environment(\.rowsOutsideForm) private var outsideForm
    #endif

    var body: some View {
        #if os(macOS)
            MacSegmentedPicker(
                TuneFieldLabels.status,
                selection: Binding {
                    StatusField.chosen(status)
                } set: {
                    if let chosen = $0 { status = chosen }
                },
                options: StatusField.segments)
        #else
            picker
        #endif
    }

    #if !os(macOS)
        private var picker: some View {
            Picker(
                TuneFieldLabels.status,
                selection: Binding {
                    StatusField.chosen(status)
                } set: {
                    status = $0
                }
            ) {
                ForEach(StatusField.segments, id: \.value) { segment in
                    Text(segment.label).tag(segment.value)
                }
            }
            .statusPickerStyle(outsideForm: outsideForm)
        }
    #endif
}

#if !os(macOS)
    extension View {
        @ViewBuilder fileprivate func statusPickerStyle(outsideForm: Bool) -> some View {
            if outsideForm {
                pickerStyle(.segmented).labelsHidden()
            } else {
                pickerStyle(.menu)
            }
        }
    }
#endif

/// The bulk edit sheet's status row. It shows the status every tune shares, and no segment when
/// they disagree or none holds one. Only a segment that changes a tune touches the row.
enum BulkStatusField {
    static func chosen(_ form: BulkEditForm) -> String? {
        if case .text(let status) = form.value(.status) { status } else { nil }
    }

    static func choose(_ choice: String, in form: inout BulkEditForm) {
        form.touch(.status, .text(choice))
    }
}

struct BulkStatusPicker: View {
    @Binding var form: BulkEditForm

    var body: some View {
        #if os(macOS)
            MacSegmentedPicker(
                TuneFieldLabels.status,
                selection: Binding<String?> {
                    BulkStatusField.chosen(form)
                } set: { choice in
                    if let choice { BulkStatusField.choose(choice, in: &form) }
                },
                options: StatusField.segments)
        #else
            picker
        #endif
    }

    #if !os(macOS)
        private var picker: some View {
            Picker(
                TuneFieldLabels.status,
                selection: Binding<String?> {
                    BulkStatusField.chosen(form)
                } set: { choice in
                    // Every segment is tagged with a status, so the picker never sets none.
                    if let choice { BulkStatusField.choose(choice, in: &form) }
                }
            ) {
                ForEach(StatusField.segments, id: \.value) { segment in
                    Text(segment.label).tag(Optional(segment.value))
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    #endif
}

/// One mode row per part, closed to the modes the API knows, with a row to add the next part's.
/// A part's row is removed by swiping it or from its menu; the first always stays. Without
/// `addsParts`, as for a recording's one mode, only the first row shows.
struct ModeRows: View {
    @Binding var values: TuneFormValues
    var addsParts = true

    var body: some View {
        let rows = addsParts ? values.modeRows : Array(values.modeRows.prefix(1))
        ForEach(rows.indices, id: \.self) { index in
            SuggestionPicker(
                TuneFieldLabels.partMode(index),
                value: Binding {
                    values.modeRows.indices.contains(index) ? values.modeRows[index] : ""
                } set: { mode in
                    values.setMode(mode, part: index)
                },
                options: Vocabulary.modes
            )
            .contextMenu {
                if index > 0 {
                    Button(TuneFieldLabels.removePartMode, systemImage: "minus.circle", role: .destructive) {
                        values.removeModeRow(at: index)
                    }
                }
            }
            .deleteDisabled(index == 0)
        }
        .onDelete { offsets in
            for index in offsets.sorted(by: >) where index > 0 { values.removeModeRow(at: index) }
        }
        if addsParts, values.canAddModeRow {
            Button(TuneFieldLabels.addPartMode, systemImage: "plus") {
                values.addModeRow()
            }
            .buttonStyle(.accentWords)
        }
    }
}

/// A tuning row per instrument, and a capo row for each that takes one.
struct TuningRows: View {
    /// The instruments to show rows for.
    let instruments: [String]
    /// The instruments the musician plays, which decide how each row names its own.
    let played: Set<String>
    @Binding var values: TuneFormValues
    /// The tuning field's focus, for a single instrument's rows whose caller moves it.
    var focus: FocusState<Bool>.Binding?
    /// Runs with a chosen tuning suggestion in place of setting it.
    var onPickTuning: ((_ instrument: String, _ tuning: String) -> Void)?

    #if !os(macOS)
        @Environment(\.rowsOutsideForm) private var outsideForm
    #endif

    nonisolated static func takesCapo(_ instrument: String) -> Bool {
        Vocabulary.capoInstruments.contains(instrument)
    }

    var body: some View {
        ForEach(instruments, id: \.self) { instrument in
            SuggestionField(
                TuneFieldLabels.tuning(instrument, played: played),
                rowLabel: Vocabulary.instrumentName(instrument, played: played),
                value: Binding {
                    values.tuning(instrument).tuning
                } set: { tuning in
                    values.tunings[instrument, default: TuningValues()].tuning = tuning
                },
                suggestions: Vocabulary.tuningSuggestions[instrument] ?? [],
                maxLength: Vocabulary.Limits.Tune.tuning, focus: focus,
                onPick: onPickTuning.map { pick in { pick(instrument, $0) } })
            // The Tuning header does not name the instrument, so the capo row keeps its full name.
            if Self.takesCapo(instrument) {
                let capo = Binding {
                    values.tuning(instrument).capo
                } set: { capo in
                    values.tunings[instrument, default: TuningValues()].capo = capo
                }
                #if os(macOS)
                    MacPopUp(
                        TuneFieldLabels.capo(instrument, played: played), selection: capo,
                        choices: Vocabulary.capoFrets,
                        label: { $0.map { "\($0)" } ?? PropertyMenuCopy.none })
                #else
                    if outsideForm {
                        LabeledContent(TuneFieldLabels.capo(instrument, played: played)) {
                            capoPicker(instrument, capo).labelsHidden()
                        }
                    } else {
                        capoPicker(instrument, capo)
                    }
                #endif
            }
        }
    }

    #if !os(macOS)
        private func capoPicker(_ instrument: String, _ capo: Binding<Int64?>) -> some View {
            Picker(TuneFieldLabels.capo(instrument, played: played), selection: capo) {
                Text(PropertyMenuCopy.none).tag(Int64?.none)
                ForEach(Vocabulary.capoFrets, id: \.self) { fret in
                    Text("\(fret)").tag(Int64?.some(fret))
                }
            }
        }
    #endif
}

/// The day the musician learned the tune, or Not Set.
struct LearnedOnRow: View {
    @Binding var day: String

    var body: some View {
        DateValueRow(
            label: TuneFieldLabels.learnedOn, day: day, placeholder: TuneFieldLabels.notSet,
            onSet: { day = $0 }, onClear: { day = "" })
    }
}

/// A calendar day as a form row: the day, or a placeholder, where one tap opens the calendar in
/// the same editor the tune page opens. A tap on a day, Today, or Clear Date sets the row and
/// closes the calendar.
struct DateValueRow: View {
    let label: String
    /// The stored `YYYY-MM-DD` day, empty when not set. Nil where the row stands for days that
    /// differ, so Clear Date still empties them though the row holds no day.
    let day: String?
    let placeholder: String
    let onSet: (String) -> Void
    let onClear: () -> Void

    @Environment(\.locale) private var locale
    @State private var isEditing = false

    var body: some View {
        let shown = shownValue
        LabeledContent {
            Button(shown) { isEditing = true }
                .formValueButtonStyle()
                .contentMask()
                .accessibilityLabel(label)
                .accessibilityValue(shown)
        } label: {
            // The button carries the name, so VoiceOver reads it once.
            Text(label)
                .accessibilityHidden(true)
        }
        .attributeEditor(
            isPresented: $isEditing, label: label, session: AttributeEditSession(stored: day),
            layout: CalendarDayEditor.layout, onCommit: { day, _ in Self.commit(day, onSet: onSet, onClear: onClear) },
            content: { controls in
                AttributeEditorStack { CalendarDayEditor(day: controls.draft.wrappedValue) { controls.pick($0) } }
            })
    }

    private var shownValue: String {
        guard let day, !day.isEmpty else { return placeholder }
        return TuneDetail.learnedOn(day, locale: locale)
    }

    /// Hands a saved value to the row's owner: a day sets the row, empty text clears it.
    nonisolated static func commit(_ value: String?, onSet: (String) -> Void, onClear: () -> Void) {
        guard let value else { return }
        if value.isEmpty { onClear() } else { onSet(value) }
    }
}

/// A calendar day's editor: the calendar, where a tap on a day, Today, or Clear Date saves and
/// closes. The tune page and the form rows both edit a day through it.
struct CalendarDayEditor: View {
    nonisolated static let layout = AttributeEditorLayout.calendar

    /// The stored `YYYY-MM-DD` day. Empty or nil, as for a row of days that differ, opens on no
    /// day.
    let day: String?
    /// Saves the picked day as stored text, or empty text for Clear Date, and closes.
    let onClose: (String) -> Void

    var body: some View {
        DateCalendar(
            selection: day.flatMap { CalendarDay.date($0) }, latest: DateCalendar.latest(),
            onPick: { onClose(CalendarDay.day($0)) },
            onClear: { onClose("") })
    }
}
