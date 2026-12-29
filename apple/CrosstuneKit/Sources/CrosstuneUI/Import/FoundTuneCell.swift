import CrosstuneCommands
import CrosstuneDesign
import SwiftUI

/// One value of a tune in the review's table. The title, the key, and the status change in place.
struct FoundTuneCell: View {
    let target: ColumnTarget
    /// The column's name, for a screen reader.
    let columnName: String
    /// What the table's cell says.
    let written: String
    let shown: ShownTune
    let review: ReviewSession
    /// Nil takes the room that is left.
    let width: CGFloat?

    var body: some View {
        switch target {
        case .title:
            FoundTitleField(shown: shown, review: review)
                .submitLabel(.done)
                .frame(width: width)
                .frame(minHeight: WrittenCell.minHeight)
        case .key:
            let key = KeyModeText.row(key: shown.row.tune.key, modes: shown.row.tune.modes)
            ValueMenu(
                label: ImportCopy.key(of: shown.name), value: Self.keyValue(of: shown.row.tune),
                isSet: key != nil, spokenValue: key?.spoken, width: width
            ) {
                KeyChoices(shown: shown, review: review)
            }
            .frame(minHeight: WrittenCell.minHeight)
        case .status:
            ValueMenu(
                label: ImportCopy.status(of: shown.name), value: StatusStyle.label(shown.status), width: width
            ) {
                StatusChoices(shown: shown, review: review)
            }
            .frame(minHeight: WrittenCell.minHeight)
        default:
            WrittenCell(
                text: FoundTuneText.value(of: shown.tune, under: target, written: written), columnName: columnName,
                isImported: target.isImported, width: width)
        }
    }

    /// What the menu of a tune's key shows.
    static func keyValue(of tune: FoundTune) -> String {
        let key = KeyModeText.row(key: tune.key, modes: tune.modes)
        return key?.pill?.shown ?? key?.text ?? TuneFieldLabels.notSet
    }
}

/// A value of the table that the row only shows.
struct WrittenCell: View {
    let text: String
    let columnName: String
    let isImported: Bool
    let width: CGFloat?

    var body: some View {
        Text(text)
            .contentMask()
            .font(PageStyle.body)
            .foregroundStyle(Palette.color(isImported ? .textPrimary : .textSecondary))
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: width, alignment: .leading)
            .frame(minHeight: Self.minHeight)
            .accessibilityLabel(columnName)
            .accessibilityValue(spokenText)
            .contentMask()
            .accessibilityHidden(text.isEmpty)
    }

    /// The start of the text. A cell can hold a page of notes, which would keep a screen reader on it.
    private var spokenText: String {
        let start = text.prefix(Self.longestSpokenText)
        return start.endIndex == text.endIndex ? text : "\(start)…"
    }

    private static let longestSpokenText = 120

    /// The height of the controls beside it, so its first line is level with their text.
    static var minHeight: CGFloat {
        #if os(macOS)
            MacControl.regularHeight
        #else
            minimumTapTarget
        #endif
    }
}
