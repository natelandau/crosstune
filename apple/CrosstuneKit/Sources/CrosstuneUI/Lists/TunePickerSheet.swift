import CrosstuneAnalytics
import CrosstuneDesign
import CrosstuneStore
import SwiftUI

/// Searches the catalog and adds tunes to one list, several in one visit. Its presenter holds
/// `model`, so it can close the model once the sheet has gone.
struct TunePickerSheet: View {
    static let title = "Add Tunes"

    let model: TunePickerModel

    var body: some View {
        TunePicker(title: Self.title, selection: .many, model: model)
    }
}

extension View {
    /// Presents Add Tunes for the list `listID` holds while it is set, and clears it once the
    /// sheet is dismissed.
    /// - Parameter onLateFailure: A pick or create failed after the sheet closed.
    func tunePickerSheet(
        addingTo listID: Binding<String?>, onLateFailure: @escaping @MainActor (String) -> Void
    ) -> some View {
        modifier(TunePickerSheets(listID: listID, onLateFailure: onLateFailure))
    }
}

/// Makes the picker as the sheet opens and closes it once the sheet is dismissed, so a change
/// still running reports its failure through `onLateFailure`.
private struct TunePickerSheets: ViewModifier {
    @Binding var listID: String?
    let onLateFailure: @MainActor (String) -> Void

    @Environment(\.store) private var store
    @Environment(\.analytics) private var analytics

    func body(content: Content) -> some View {
        // Read during the body: the environment reads its default once the body has returned.
        let store = store
        let analytics = analytics
        content
            .pickerSheet(
                request: $listID,
                makeModel: { listID in
                    store.map {
                        TunePickerModel(store: $0, listID: listID, analytics: analytics, onLateFailure: onLateFailure)
                    }
                },
                close: { $0.close() },
                sheet: { TunePickerSheet(model: $0) })
    }
}
