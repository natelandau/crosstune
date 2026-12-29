import CrosstuneCommands
import CrosstuneDesign
import CrosstuneVocabulary
import SwiftUI

/// All that a row of the review shows, by value. A change to one tune then redraws its row alone,
/// however long the list is.
struct ShownTune: Equatable, Identifiable, Sendable {
    let row: ReviewRow
    let accessibleName: ReviewRowName
    let notImported: [String]
    let tuningChoices: TuningChoices
    let status: String

    var id: String { row.key }
    /// What the row's controls call it.
    var name: String { accessibleName.row }
    /// The row's own values, with its tuning at the instrument that it goes to.
    var tune: FoundTune { tuningChoices.settle(row.tune).tune }
    /// The line of a photo to compare the tune with, when it was hard to read.
    var lineToCheck: PhotoLine? { row.tune.hardToRead ? PhotoLine(row.tune) : nil }

    /// The line about the tune in a row that shows some of its values itself: the ones of `targets`,
    /// or the title, the key, and the status when that is nil.
    func details(besides targets: [ColumnTarget]?) -> String {
        guard let targets else { return FoundTuneText.otherDetails(tune, played: tuningChoices.played) }
        return FoundTuneText.details(tune, status: row.tune.status, played: tuningChoices.played, besides: Set(targets))
    }
}

extension ReviewSession {
    func shownTune(_ row: ReviewRow) -> ShownTune {
        ShownTune(
            row: row,
            accessibleName: names[row.key]
                ?? ReviewRowName(row: row.shownName, titleField: TuneFieldLabels.title),
            notImported: notImported(row),
            tuningChoices: tuningChoices, status: status(of: row))
    }
}

/// What a tune holds that its row has no control for, and what is wrong with it.
struct FoundTuneNotes: View {
    let details: String
    let notes: String
    /// The line of a photo that shows over the notes.
    var line: PhotoLine?

    var body: some View {
        if let line { WrittenLine(line: line) }
        ForEach([details, notes].filter { !$0.isEmpty }, id: \.self) { line in
            Text(line)
                .contentMask()
                .font(PageStyle.secondary)
                .foregroundStyle(.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One tune in a narrow window: its check, and a link to the page that edits it.
struct FoundTuneRow: View, Equatable {
    let shown: ShownTune
    /// False where the details show under the row already. Such a row also says that it is hard to
    /// read, as no group heading does.
    var showsDetails = true
    let review: ReviewSession
    /// The key of the row whose check VoiceOver is on.
    let focusedCheck: AccessibilityFocusState<String?>.Binding

    nonisolated static func == (before: Self, after: Self) -> Bool {
        before.shown == after.shown && before.showsDetails == after.showsDetails && before.review === after.review
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            IncludedCheck(shown: shown, review: review)
                .accessibilityFocused(focusedCheck, equals: shown.id)
            NavigationLink(value: ImportPage.editTune(row: shown.id)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(shown.row.shownName)
                        .contentMask()
                        .font(PageStyle.body)
                        .foregroundStyle(.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    FoundTuneNotes(
                        details: showsDetails
                            ? FoundTuneText.details(
                                shown.tune, status: shown.status, played: shown.tuningChoices.played)
                            : "",
                        notes: FoundTuneText.notes(
                            shown.row, notImported: shown.notImported, saysHardToRead: !showsDetails),
                        line: shown.lineToCheck)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityLabel(ImportCopy.editTune(shown.name))
            .accessibilityValue(spokenValue)
            .contentMask()
        }
    }

    private var spokenValue: String {
        [
            showsDetails
                ? FoundTuneText.details(shown.tune, status: shown.status, played: shown.tuningChoices.played) : "",
            FoundTuneText.notes(shown.row, notImported: shown.notImported, saysHardToRead: true),
        ].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// Whether a tune is added: the Mac's checkbox, or a selection mark in a full touch target.
struct IncludedCheck: View {
    let shown: ShownTune
    let review: ReviewSession

    var body: some View {
        let isOn = Binding {
            shown.row.included
        } set: {
            review.setIncluded($0, row: shown.id)
        }
        let label = ImportCopy.include(shown.name)
        #if os(macOS)
            Toggle(label, isOn: isOn)
                .contentMask()
                .labelsHidden()
                .toggleStyle(.macCheckbox)
        #else
            Button {
                isOn.wrappedValue.toggle()
            } label: {
                ZStack {
                    // Gives the mark the body text's baseline, so it lines up with the title.
                    Text(verbatim: " ").hidden()
                    SelectionMark(.multiple(isOn: shown.row.included))
                }
                .frame(minWidth: minimumTapTarget, minHeight: minimumTapTarget)
                .contentShape(.rect)
            }
            .buttonStyle(.labelOnly)
            .accessibilityRepresentation {
                Toggle(label, isOn: isOn).contentMask()
            }
            .contentMask()
        #endif
    }
}

/// The title of a tune, to edit where it shows.
struct FoundTitleField: View {
    let shown: ShownTune
    let review: ReviewSession
    /// What Return does on iPhone and iPad. Nil ends the edit.
    var onReturn: (() -> Void)?

    @Environment(PhotoPanelPlace.self) private var photoPlace: PhotoPanelPlace?
    @FocusState private var isFocused: Bool
    #if os(iOS)
        @Environment(TunesPlace.self) private var tunesPlace: TunesPlace?
    #endif

    var body: some View {
        let title = Binding {
            shown.row.tune.title
        } set: {
            review.setTitle($0, row: shown.id)
        }
        .oneLine { if let onReturn { onReturn() } else { isFocused = false } }
        TextField(TuneFieldLabels.title, text: title, prompt: Text(TuneFieldLabels.title), axis: Self.axis)
            .contentMask()
            .textEntry(.name)
            .characterLimit(Vocabulary.Limits.Tune.title, text: title)
            // Under its heading in a right-to-left layout too, whatever script the title is in.
            .multilineTextAlignment(strategy: .layoutBased)
            .accessibilityLabel(shown.accessibleName.titleField)
            .focused($isFocused)
            #if os(macOS)
                .labelsHidden()
                .textFieldStyle(.macField)
            #else
                .frame(minHeight: minimumTapTarget)
                // The field alone takes a tap only on its text.
                .contentShape(.rect)
                .onTapGesture { isFocused = true }
                .keyboardFieldArea()
            #endif
            .onChange(of: isFocused) {
                #if os(iOS)
                    if isFocused {
                        tunesPlace?.titleTookFocus(row: shown.id)
                    } else {
                        tunesPlace?.titleLostFocus(row: shown.id)
                    }
                #endif
                if isFocused { photoPlace?.show(shown.row.tune) }
            }
    }

    private static var axis: Axis {
        #if os(macOS)
            .horizontal
        #else
            // A long title wraps.
            .vertical
        #endif
    }
}

/// The choices of a tune's key, as the items of a menu.
struct KeyChoices: View {
    let shown: ShownTune
    let review: ReviewSession

    var body: some View {
        let key = shown.row.tune.key ?? ""
        choice("", keyLabel: TuneFieldLabels.notSet, current: key)
        ForEach(SuggestionPicker.choices(Vocabulary.allKeys, value: key), id: \.self) { option in
            choice(option, keyLabel: option, current: key)
                .accessibilityLabel(KeyModeText.spokenKey(option))
        }
    }

    // Not masked: the keys are the app's own words, and a mask doubles the height of a menu item.
    private func choice(_ key: String, keyLabel: String, current: String) -> some View {
        Toggle(
            keyLabel,
            isOn: Binding {
                key == current
            } set: { _ in
                review.change(row: shown.id) { $0.key = key.isEmpty ? nil : key }
            })
    }
}

/// The choices of a tune's status, as the items of a menu.
struct StatusChoices: View {
    let shown: ShownTune
    let review: ReviewSession

    var body: some View {
        ForEach(StatusField.segments, id: \.value) { choice($0.value, statusLabel: $0.label) }
    }

    private func choice(_ status: String, statusLabel: String) -> some View {
        Toggle(
            statusLabel,
            isOn: Binding {
                StatusField.chosen(shown.status) == status
            } set: { _ in
                review.change(row: shown.id) { $0.status = status }
            })
    }
}
