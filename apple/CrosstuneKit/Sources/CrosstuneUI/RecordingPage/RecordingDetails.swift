import CrosstuneCommands
import CrosstuneDesign
import CrosstuneVocabulary
import SwiftUI

/// What a recording's page shows of its facts, top to bottom: Link to Tune… while the recording
/// has no tune, the details box, the location box or Add Location…, the notes, and the day the
/// recording was added. The Details tab and the wide page's Details section both show it.
struct RecordingDetails: View {
    let rows: ScreenRows
    /// The details box's rows, made as the rows are read rather than on each redraw, since they
    /// format dates.
    let detailRows: [AttributeColumnRow<RecordingAttributeID>]
    let fields: RecordingAttributeModel
    /// Opens the recording's tune; nil, as for an unfiled recording, leaves Go to Tune out.
    let onGoToTune: (() -> Void)?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editingTune = false
    @State private var editingLocation = false
    /// The detail whose editor Add Detail… opened. Held until the editor closes, so the editor
    /// outlives its detail leaving the menu as it saves.
    @State private var adding: RecordingAttributeID?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if rows.tuneID == nil { linkToTune }
            detailsBox
            if let failure = fields.failure(at: .details) { FailureText(failure) }
            location
            notes
            AddedOn(date: rows.recording.addedAt.date)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(RecordingPageCopy.attributesLabel)
        // Both editors sit at the root: filing a tune removes Link to Tune…, which would end a sheet
        // attached to it.
        .recordingEditor(
            for: .tune, rows: rows, isPresented: $editingTune, label: RecordingPageCopy.tune, model: fields,
            onGoToTune: onGoToTune
        )
        .recordingEditor(
            for: .location, rows: rows, isPresented: $editingLocation, label: RecordingPageCopy.location,
            model: fields, onGoToTune: onGoToTune)
    }

    private var linkToTune: some View {
        Button {
            editingTune = true
        } label: {
            DashedAddButtonLabel(title: RecordingPageCopy.linkToTune)
        }
        .labelMenuAppearance(ring: .surface)
    }

    private var detailsBox: some View {
        let arrangement = AttributeRowArrangement.arrangement(
            .beside, accessibilitySize: dynamicTypeSize.isAccessibilitySize)
        let addable = RecordingPageRows.addable(rows.recording, instruments: rows.instruments)
        return AttributesGroup(outlined: true) {
            ForEach(detailRows) { row in
                if row.id == .tune {
                    // Opens the page's Tune editor, which sits at the root.
                    AttributeRowButton(
                        row: row, layout: .card, arrangement: arrangement, emptyText: RecordingPageCopy.notSet,
                        showsChevron: true
                    ) { editingTune = true }
                } else {
                    switch row.id {
                    case .tuning(let instrument), .capo(let instrument):
                        TuningMenu(
                            instrument: instrument, played: rows.instruments, tunings: rows.recording.tunings,
                            style: .row, name: row.label,
                            value: row.text, write: writeTuning
                        ) {
                            AttributeRowLabel(
                                row: row, layout: .card, arrangement: arrangement, emptyText: RecordingPageCopy.notSet)
                        }
                        .attributeRowMargin(column: false)
                    default:
                        RecordingDetailRow(row: row, rows: rows, fields: fields, arrangement: arrangement)
                    }
                }
            }
            if !addable.isEmpty || adding != nil {
                addDetailRow(addable)
            }
        }
        .font(PageStyle.body)
        // A detail Add Detail… sets slides into its place, the rows below making room.
        .animation(Motion.stateChange(phone: Motion.state, reduceMotion: reduceMotion), value: detailRows.map(\.id))
    }

    private func writeTuning(_ change: TuningChange) -> Task<Bool, Never> {
        Task { await fields.setTuning(change) }
    }

    /// Add Detail… as the box's last row, the whole row taking the tap: a menu of the empty
    /// details, each of which opens its editor anchored on the row.
    private func addDetailRow(_ addable: [RecordingAttributeID]) -> some View {
        LabelMenu(ring: .rounded) {
            ForEach(addable, id: \.self) { id in
                Button(id.label(played: rows.instruments)) { adding = id }
            }
        } label: {
            Text(TuneDetails.addDetail)
                .foregroundStyle(Palette.accent)
                .attributeRowInsets(column: false)
                .contentShape(.rect)
        }
        .background {
            if let id = adding {
                Color.clear
                    .recordingEditor(
                        for: id, rows: rows, isPresented: .presenting(id, in: $adding),
                        label: id.label(played: rows.instruments),
                        model: fields, onGoToTune: nil)
            }
        }
        .attributeRowMargin(column: false)
    }

    @ViewBuilder private var location: some View {
        if RecordingPageRows.hasPlace(rows) {
            PageSection(RecordingPageCopy.location) {
                RecordingLocationBox(
                    point: RecordingPageRows.mapPoint(rows), name: rows.shownPlace,
                    address: RecordingPageRows.placeAddress(rows)
                ) { editingLocation = true }
            }
        } else {
            Button {
                editingLocation = true
            } label: {
                DashedAddButtonLabel(title: RecordingPageCopy.addLocation, systemImage: "mappin")
            }
            .labelMenuAppearance(ring: .surface)
        }
    }

    private var notes: some View {
        PageSection(RecordingPageCopy.notes) {
            NotesField(model: fields, stored: rows.recording.notes, limit: Vocabulary.Limits.Recording.notes)
        }
    }
}

/// One row of the details box, which opens its editor.
private struct RecordingDetailRow: View {
    let row: AttributeColumnRow<RecordingAttributeID>
    let rows: ScreenRows
    let fields: RecordingAttributeModel
    let arrangement: AttributeRowArrangement

    @State private var editing = false

    var body: some View {
        AttributeRowButton(
            row: row, layout: .card, arrangement: arrangement, emptyText: RecordingPageCopy.notSet
        ) {
            editing = true
        }
        .recordingEditor(
            for: row.id, rows: rows, isPresented: $editing, label: row.label, model: fields, onGoToTune: nil)
    }
}
