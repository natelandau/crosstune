import CrosstuneAnalytics
import CrosstuneDesign
import CrosstuneStore
import CrosstuneVocabulary
import Foundation
import SwiftUI

/// The words a recording's row editors show.
public enum RecordingEditorText {
    public static let nameLabel = "Recording name"
    public static let year = "Year"
    public static let month = "Month"
    public static let day = "Day"
    /// The Day, Month, and Year choice, for VoiceOver.
    static let precisionChoice = "Date precision"

    /// `Recorded at <time>`: a recording's time, which it keeps whatever day is picked.
    public static func recordedAtNote(
        _ at: Timestamp, locale: Locale = .current, timeZone: TimeZone = .current
    ) -> String {
        "Recorded at \(at.date.formatted(Date.FormatStyle(time: .shortened, locale: locale, timeZone: timeZone)))"
    }
}

/// A recording's source and the link its row opens, as the Source editor edits them.
struct RecordingSourceDraft: Equatable, Sendable {
    var name: String
    var link: String

    /// As a save compares and writes it: each field trimmed.
    var trimmed: RecordingSourceDraft {
        RecordingSourceDraft(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            link: link.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// A recording's key and its one mode, as the Key editor edits them. Empty means not set.
struct RecordingKeyDraft: Equatable, Sendable {
    var key: String
    var mode: String

    init(key: String, mode: String) {
        self.key = key
        self.mode = mode
    }

    init(_ recording: Recording) {
        self.init(key: recording.key ?? "", mode: recording.mode ?? "")
    }

    /// Values for the tune form's mode rows, which read only the modes. A mode this build does
    /// not know shows as unset, as on a tune, and stays in the draft until a mode is picked.
    /// A pick in the rows sets the one mode and keeps the key.
    var modeRows: TuneFormValues {
        get {
            var values = TuneFormValues()
            values.modes = Vocabulary.modes.contains(mode) ? [mode] : []
            return values
        }
        set { mode = newValue.modeRows.first ?? "" }
    }
}

/// What each of a recording's row editors opens on, read from the recording as stored.
enum RecordingEdit {
    /// The players as names. A name still typed in `editor`'s field when the editor closes is
    /// added on a save and dropped on Escape.
    @MainActor
    static func players(_ recording: Recording, editor: NameListEditorModel) -> AttributeEditSession<[String]> {
        editor.session(stored: recording.playerNames)
    }

    static func key(_ recording: Recording) -> AttributeEditSession<RecordingKeyDraft> {
        AttributeEditSession(stored: RecordingKeyDraft(recording))
    }

    static func tuning(_ recording: Recording, instrument: String) -> AttributeEditSession<TuningValues> {
        AttributeEditSession(stored: TuningValues(recording.tunings, instrument: instrument))
    }

    static func source(_ recording: Recording) -> AttributeEditSession<RecordingSourceDraft> {
        AttributeEditSession(
            stored: RecordingSourceDraft(name: recording.sourceName ?? "", link: recording.sourceURL ?? ""),
            normalize: \.trimmed)
    }

    /// `timeZone` reads a recording's day.
    static func recorded(_ recording: Recording, timeZone: TimeZone = .current)
        -> AttributeEditSession<RecordingDateDraft>
    {
        AttributeEditSession(stored: RecordingDateDraft(recording: recording, timeZone: timeZone))
    }
}

extension View {
    /// Edits one of a recording's fields from its row, saving through `model`: a popover or a
    /// part-height sheet as the tune page's rows do, and for Tune and Location a sheet of their
    /// own.
    ///
    /// - Parameters:
    ///   - rows: The recording as stored now, which each opening starts from.
    ///   - onGoToTune: Opens the recording's tune; nil, as for an unfiled recording, leaves Go to
    ///     tune out of the Tune sheet.
    func recordingEditor(
        for id: RecordingAttributeID, rows: ScreenRows, isPresented: Binding<Bool>, label: String,
        model: RecordingAttributeModel, onGoToTune: (() -> Void)?
    ) -> some View {
        modifier(
            RecordingEditing(
                id: id, rows: rows, isPresented: isPresented, label: label, model: model, onGoToTune: onGoToTune))
    }
}

private struct RecordingEditing: ViewModifier {
    let id: RecordingAttributeID
    let rows: ScreenRows
    @Binding var isPresented: Bool
    let label: String
    let model: RecordingAttributeModel
    let onGoToTune: (() -> Void)?

    @ViewBuilder func body(content: Content) -> some View {
        let recording = rows.recording
        switch id {
        case .tune:
            content
                .sheet(isPresented: $isPresented) {
                    RecordingTuneSheet(title: label, tuneID: rows.tuneID, model: model, onGoToTune: onGoToTune)
                }
        case .players:
            content.modifier(
                PlayersEditing(recording: recording, isPresented: $isPresented, label: label, model: model))
        case .key:
            editing(
                content, RecordingEdit.key(recording), layout: .choices,
                commit: { model, key, _ in await model.setKey(key) },
                body: { controls in RecordingKeyEditor(controls: controls) })
        case .tuning(let instrument):
            editing(
                content, RecordingEdit.tuning(recording, instrument: instrument),
                commit: { await $0.setTuning($1.change(from: $2, instrument: instrument)) },
                body: { controls in
                    TuningEditor(instrument: instrument, played: rows.instruments, controls: controls)
                })
        case .capo:
            // A capo opens its tuning's menu, never an editor.
            content
        case .source:
            editing(
                content, RecordingEdit.source(recording), commit: { model, source, _ in await model.setSource(source) },
                body: { controls in RecordingSourceEditor(recordingID: recording.id, controls: controls) })
        case .recorded:
            editing(
                content, RecordingEdit.recorded(recording), layout: RecordingDateEditor.layout,
                commit: { model, date, _ in await model.setRecorded(date) },
                body: { controls in RecordingDateEditor(controls: controls) })
        case .location:
            content
                .sheet(isPresented: $isPresented) {
                    LocationEditor(recordingID: recording.id, onFailure: model.report)
                }
        }
    }

    private func editing<Value: Equatable & Sendable, Body: View>(
        _ content: Content, _ session: AttributeEditSession<Value>, layout: AttributeEditorLayout = .textField,
        commit: @escaping @MainActor (RecordingAttributeModel, _ value: Value, _ stored: Value) async -> Void,
        @ViewBuilder body: @escaping (AttributeEditorControls<Value>) -> Body
    ) -> some View {
        let model = model
        return content.attributeEditor(
            isPresented: $isPresented, label: label, session: session, layout: layout,
            onCommit: { value, stored in Task { await commit(model, value, stored) } },
            content: { controls in AttributeEditorStack { body(controls) } })
    }
}

/// The players' editor, which owns the name editor's model for as long as the row shows, so the
/// session can add or drop a name still typed in its field as the editor closes.
private struct PlayersEditing: ViewModifier {
    let recording: Recording
    @Binding var isPresented: Bool
    let label: String
    let model: RecordingAttributeModel

    @State private var editor = NameListEditorModel()

    func body(content: Content) -> some View {
        let model = model
        content.attributeEditor(
            isPresented: $isPresented, label: label, session: RecordingEdit.players(recording, editor: editor),
            onCommit: { names, _ in Task { await model.setPlayerNames(names) } },
            content: { controls in
                AttributeEditorStack {
                    NameListEditor(label: label, names: controls.draft, model: editor, onRenamed: model.reportRename)
                }
            })
    }
}

/// The key and its one mode, with the tune Key editor's key grid and first mode row. Picks stay
/// in the draft, so every way the editor closes but Escape saves them, and pressing the key held
/// clears it.
private struct RecordingKeyEditor: View {
    let controls: AttributeEditorControls<RecordingKeyDraft>

    var body: some View {
        // A key pick keeps the mode, even one this build does not know, as a tune's Key editor
        // does.
        KeyChooser(key: controls.draft.key)
            .openingFocus(controls.firstField)
        ModeRows(values: controls.draft.modeRows, addsParts: false)
    }
}

/// Where the recording came from, suggested from the sources on the other recordings, and the
/// web address the Source row opens. Return in Link saves and closes. Return in Source moves to
/// Link on iPhone and iPad, and saves and closes on the Mac, which moves between fields with Tab.
private struct RecordingSourceEditor: View {
    let recordingID: String
    let controls: AttributeEditorControls<RecordingSourceDraft>

    @Environment(\.store) private var store
    @State private var suggestions: [String] = []
    @FocusState private var linkFocused: Bool

    var body: some View {
        let link = controls.draft.link
        VStack(alignment: .leading, spacing: 4) {
            SuggestionField(
                RecordingPageCopy.source, value: controls.draft.name, suggestions: suggestions,
                maxLength: Vocabulary.Limits.Recording.sourceName, focus: controls.firstField
            )
            .returnFocuses($linkFocused)
            #if os(macOS)
                .onSubmit { controls.done() }
            #endif
            LabeledContent {
                TextField(RecordingPageCopy.link, text: link, prompt: linkPrompt)
                    .contentMask()
                    .textEntry(.url)
                    .autocorrectionDisabled()
                    #if os(macOS)
                        // The row's own label names the field, so the field draws only its value.
                        .labelsHidden()
                        .textFieldStyle(.macField)
                    #else
                        .multilineTextAlignment(.trailing)
                    #endif
                    .characterLimit(Vocabulary.Limits.Recording.sourceUrl, text: link)
                    .focused($linkFocused)
                    .onSubmit { controls.done() }
            } label: {
                Text(RecordingPageCopy.link)
            }
            #if os(iOS)
                .contentShape(.rect)
                .onTapGesture { linkFocused = true }
                .keyboardFieldArea()
            #endif
            Text(RecordingPageCopy.sourceHelp)
                .font(.platform(.footnote))
                .foregroundStyle(.textSecondary)
        }
        #if os(iOS)
            .labeledContentStyle(EditorFieldRowStyle())
        #endif
        .task {
            suggestions = await AttributeCatalog.load(from: store, fallback: []) { [recordingID] db in
                RecordingSuggestions.sources(try Recording.fetchAll(db), excluding: recordingID)
            }
        }
    }

    /// The Mac's field hides its own label, so an empty one says Not Set, as the Source field
    /// does; iOS shows none.
    private var linkPrompt: Text? {
        #if os(macOS)
            Text(TuneFieldLabels.notSet)
        #else
            nil
        #endif
    }
}

#if os(iOS)
    /// A field row in an editor outside a form: the label, then the field, apart by the gap the
    /// Name field keeps, so long text that fills the field never runs into the label.
    private struct EditorFieldRowStyle: LabeledContentStyle {
        func makeBody(configuration: Configuration) -> some View {
            EditorFieldRow(configuration: configuration)
        }
    }

    private struct EditorFieldRow: View {
        let configuration: LabeledContentStyleConfiguration

        @Environment(\.spacing) private var spacing

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: spacing(12)) {
                configuration.label.layoutPriority(1)
                configuration.content
            }
        }
    }
#endif

/// The recorded date: a Day, Month, or Year choice on top, and under it the calendar, the month
/// grid, or the year grid. Picking a day, month, or year keeps the editor open; every way it
/// closes but Escape saves.
struct RecordingDateEditor: View {
    static let layout = AttributeEditorLayout.calendar

    let controls: AttributeEditorControls<RecordingDateDraft>

    @Environment(\.spacing) private var spacing

    var body: some View {
        let draft = controls.draft.wrappedValue
        VStack(alignment: .leading, spacing: spacing(12)) {
            SegmentedControl(
                RecordingEditorText.precisionChoice, selection: controls.draft.precisionChoice,
                options: RecordingDateDraft.PrecisionChoice.allCases, label: Self.label)
            switch draft.precisionChoice {
            case .day: dayView(draft)
            case .month: monthGrid(draft)
            case .year: yearGrid(draft)
            }
        }
    }

    private static func label(_ choice: RecordingDateDraft.PrecisionChoice) -> String {
        switch choice {
        case .day: RecordingEditorText.day
        case .month: RecordingEditorText.month
        case .year: RecordingEditorText.year
        }
    }

    private func dayView(_ draft: RecordingDateDraft) -> some View {
        DateCalendar(
            selection: draft.dayDate, showing: draft.periodStart, latest: DateCalendar.latest(),
            onPick: { controls.draft.wrappedValue.pickDay($0) },
            onClear: { controls.draft.wrappedValue.clear() },
            accessory: {
                if let time = draft.keptTime {
                    Text(RecordingEditorText.recordedAtNote(time))
                        .font(.platform(.footnote))
                        .foregroundStyle(.textSecondary)
                }
            })
    }

    private func monthGrid(_ draft: RecordingDateDraft) -> some View {
        let latest = CalendarMonth.latest()
        let selection = draft.year.flatMap { year in draft.month.map { CalendarMonth(year: year, month: $0) } }
        return MonthGrid(
            selection: selection, showing: draft.year, latest: latest,
            onPick: { controls.draft.wrappedValue.pickMonth($0, latest: latest) },
            onClear: { controls.draft.wrappedValue.clear() })
    }

    private func yearGrid(_ draft: RecordingDateDraft) -> some View {
        let latest = CalendarMonth.latest().year
        return YearGrid(
            selection: draft.year, latest: latest,
            onPick: { controls.draft.wrappedValue.pickYear($0, latest: latest) },
            onClear: { controls.draft.wrappedValue.clear() })
    }
}
