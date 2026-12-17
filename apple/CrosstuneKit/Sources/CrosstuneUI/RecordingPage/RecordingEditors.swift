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

/// What each of a recording's row editors opens on, read from the recording as stored.
enum RecordingEdit {
    /// The players as names. A name still typed in `editor`'s field when the editor closes is
    /// added on a save and dropped on Escape.
    @MainActor
    static func players(_ recording: Recording, editor: NameListEditorModel) -> AttributeEditSession<[String]> {
        AttributeEditSession(
            stored: recording.playerNames,
            willEnd: { names, saves in
                if saves { editor.commitPending(names: &names) } else { editor.discardPending() }
            })
    }

    static func key(_ recording: Recording) -> AttributeEditSession<String> { .text(recording.key ?? "") }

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
                content, RecordingEdit.key(recording), layout: .choices, commit: { await $0.setKey($1) },
                body: { controls in RecordingKeyEditor(controls: controls) })
        case .source:
            editing(
                content, RecordingEdit.source(recording), commit: { await $0.setSource($1) },
                body: { controls in RecordingSourceEditor(recordingID: recording.id, controls: controls) })
        case .recorded:
            editing(
                content, RecordingEdit.recorded(recording), layout: RecordingDateEditor.layout,
                commit: { await $0.setRecorded($1) },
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
        commit: @escaping @MainActor (RecordingAttributeModel, Value) async -> Void,
        @ViewBuilder body: @escaping (AttributeEditorControls<Value>) -> Body
    ) -> some View {
        let model = model
        return content.attributeEditor(
            isPresented: $isPresented, label: label, session: session, layout: layout,
            onCommit: { value in Task { await commit(model, value) } },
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
            onCommit: { names in Task { await model.setPlayerNames(names) } },
            content: { controls in
                AttributeEditorStack {
                    NameListEditor(label: label, names: controls.draft, model: editor, onRenamed: model.reportRename)
                }
            })
    }
}

/// The key as the tune's key grid: a pick saves and closes, and pressing the key held clears it.
private struct RecordingKeyEditor: View {
    let controls: AttributeEditorControls<String>

    var body: some View {
        KeyChooser(
            key: Binding {
                controls.draft.wrappedValue
            } set: {
                controls.pick($0)
            }
        )
        .openingFocus(controls.firstField)
    }
}

/// Where the recording came from, suggested from the sources on the other recordings, and the
/// web address the Source row opens. Enter in either field saves and closes.
private struct RecordingSourceEditor: View {
    let recordingID: String
    let controls: AttributeEditorControls<RecordingSourceDraft>

    @Environment(\.store) private var store
    @State private var suggestions: [String] = []

    var body: some View {
        let link = controls.draft.link
        VStack(alignment: .leading, spacing: 4) {
            SuggestionField(
                RecordingPageCopy.source, value: controls.draft.name, suggestions: suggestions,
                maxLength: Vocabulary.Limits.Recording.sourceName, focus: controls.firstField)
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
            } label: {
                Text(RecordingPageCopy.link)
            }
            Text(RecordingPageCopy.sourceHelp)
                .font(.platform(.footnote))
                .foregroundStyle(.textSecondary)
        }
        .onSubmit { controls.done() }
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
