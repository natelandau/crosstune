import CrosstuneDesign
import SwiftUI

/// What a screen of kept data shows under its own heading: the list, Export, Delete after a
/// confirmation, or the update notice when a newer build wrote the folder, and the latest failure.
struct KeptDataContents: View {
    /// The words of a screen's Delete and its confirmation.
    struct DeleteText {
        let button: String
        /// What VoiceOver calls the button, nil for the button's own text.
        var accessibilityLabel: String?
        let confirmTitle: String
        let confirmMessage: String
        let confirm: String
        let cancel: String
    }

    let model: KeptDataModel
    /// The space between the list and the controls under it.
    let listSpacing: CGFloat
    let deleteText: DeleteText
    /// Runs once the person confirmed Delete and the data is gone.
    let onDeleted: () -> Void

    @Environment(\.spacing) private var spacing

    var body: some View {
        VStack(spacing: listSpacing) {
            if !model.contents.isEmpty {
                LocalOnlyItemList(items: model.contents)
            }
            VStack(spacing: spacing.stackGap) {
                if let export = model.export {
                    ExportRecordingsButton(model: export, itemCount: model.contents.count)
                }
                if model.loadFailure == .writtenByNewerBuild {
                    UpdateRequiredView()
                } else {
                    deleteButton
                }
                if let failure = model.failure {
                    FailureText(failure)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var deleteButton: some View {
        @Bindable var model = model
        return Button(deleteText.button, role: .destructive) { model.askToDelete() }
            .buttonStyle(.tinted)
            .disabled(!model.canDelete)
            .accessibilityLabel(deleteText.accessibilityLabel ?? deleteText.button)
            // Voice Control users say the word they see, so it stays a name for the button.
            .accessibilityInputLabels([deleteText.button, deleteText.accessibilityLabel ?? deleteText.button])
            .coversShell(model.isAskingToDelete)
            .confirmationDialog(
                deleteText.confirmTitle, isPresented: $model.isAskingToDelete, titleVisibility: .visible
            ) {
                Button(deleteText.confirm, role: .destructive) {
                    Task { if await model.confirmDelete() { onDeleted() } }
                }
                Button(deleteText.cancel, role: .cancel) { model.cancelDelete() }
            } message: {
                Text(deleteText.confirmMessage)
            }
    }
}

extension View {
    /// Puts Close in the toolbar's cancellation place, for a screen of kept data.
    func keptDataCloseButton(_ onClose: @escaping () -> Void) -> some View {
        toolbar {
            ToolbarItem(placement: .cancellationAction) {
                SheetCloseButton(KeptWorkReview.close) { onClose() }
            }
        }
    }
}
