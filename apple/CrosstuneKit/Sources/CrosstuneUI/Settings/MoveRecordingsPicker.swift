import CrosstuneAnalytics
import CrosstuneDesign
import SwiftUI

/// Picks the saved location that another one's recordings move to, then asks whether to delete the
/// emptied one too. A sheet on iPhone and iPad; on the Mac, a second step of the location's own sheet.
struct MoveRecordingsPicker: View {
    let model: SavedLocationsModel
    let source: SavedLocationRow
    /// Leaves without moving anything.
    let onCancel: @MainActor () -> Void
    /// Runs once the recordings have moved, with whether the old location was deleted.
    let onMoved: @MainActor (_ deletedSource: Bool) -> Void

    @State private var asking: SavedLocationRow?
    @State private var isMoving = false

    /// The name now, since a rename typed just before the picker opened is saved as it opens.
    private var sourceName: String {
        model.rows?.first { $0.id == source.id }?.place.name ?? source.place.name
    }

    /// Every other location, still listed once the recordings have moved, while the picker closes.
    private var destinations: [SavedLocationRow] { model.rows?.filter { $0.id != source.id } ?? [] }

    #if os(iOS)
        var body: some View {
            NavigationStack {
                GroupedForm {
                    Section {
                        ForEach(destinations) { destinationButton($0).foregroundStyle(.textPrimary) }
                    } header: {
                        SettingsHelp(SavedLocationsText.chooseHelp(source.recordings))
                    } footer: {
                        SettingsFailure(model.failure)
                    }
                }
                .navigationTitle(SavedLocationsText.moveTitle(source.recordings))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(TuneFormSheet.cancel, action: onCancel).disabled(isMoving)
                    }
                }
            }
            .interactiveDismissDisabled(isMoving)
            .partHeightSheet()
        }
    #else
        var body: some View {
            MacSheet(
                title: SavedLocationsText.moveTitle(source.recordings), size: SavedLocationDetail.macSize,
                cancel: .cancel(FindRecordingsSheet.back, isEnabled: !isMoving, action: onCancel), primary: nil
            ) {
                MacFormScroll {
                    MacFormSection(
                        subtitle: SavedLocationsText.chooseHelp(source.recordings), failure: model.failure, card: false
                    ) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(destinations) { destinationButton($0) }
                        }
                    }
                }
            }
            .interactiveDismissDisabled(isMoving)
        }
    #endif

    private func destinationButton(_ destination: SavedLocationRow) -> some View {
        Button {
            asking = destination
        } label: {
            LocationRow(name: destination.place.name, address: destination.place.address, isCurrent: false)
        }
        .buttonStyle(.formPickRow)
        .disabled(isMoving)
        .coversShell(asking?.id == destination.id)
        .confirmationDialog(
            SavedLocationsText.moveQuestion(source.recordings, to: destination.place.name),
            item: $asking.matching(destination.id), titleVisibility: .visible
        ) { destination in
            Button(SavedLocationsText.moveAndDelete, role: .destructive) {
                move(to: destination, deletingSource: true)
            }
            Button(SavedLocationsText.moveOnly) { move(to: destination, deletingSource: false) }
        } message: { destination in
            Text(
                SavedLocationsText.moveMessage(
                    source.recordings, from: sourceName, to: destination.place.name)
            )
            .contentMask()
        }
    }

    private func move(to destination: SavedLocationRow, deletingSource: Bool) {
        isMoving = true
        Task {
            let moved = await model.moveRecordings(
                from: source.id, to: destination.id, deletingSource: deletingSource)
            isMoving = false
            if moved { onMoved(deletingSource) }
        }
    }
}
