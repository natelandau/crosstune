import Foundation
import SwiftUI

extension View {
    /// Presents a picker sheet while `request` is set, with a model made from the request before
    /// the sheet draws and handed to `close` once the sheet is dismissed, so a pick still running
    /// when the sheet goes can report through the model. Use it for every picker whose model
    /// outlives a row's write.
    ///
    /// - Parameters:
    ///   - request: What the picker is asked to serve. The presenter clears it once the sheet is
    ///     dismissed; clearing it dismisses the sheet.
    ///   - makeModel: Makes the model for one showing, or nil when it cannot be made, such as
    ///     with no store. With no model the sheet does not open and the request is cleared.
    ///   - close: Runs once the sheet is dismissed, with that showing's model.
    ///   - sheet: The sheet, handed the showing's model. The presenter marks it as a sheet over
    ///     the shell.
    func pickerSheet<Request, Model, Sheet: View>(
        request: Binding<Request?>, makeModel: @escaping @MainActor (Request) -> Model?,
        close: @escaping @MainActor (Model) -> Void, @ViewBuilder sheet: @escaping (Model) -> Sheet
    ) -> some View {
        modifier(PickerSheetPresenter(request: request, makeModel: makeModel, close: close, sheet: sheet))
    }
}

/// One showing of a picker sheet and its model. Each showing has its own identity, so a new
/// request always presents a fresh sheet with its own model.
private struct PickerSheetVisit<Model>: Identifiable {
    let id = UUID()
    let model: Model
}

private struct PickerSheetPresenter<Request, Model, Sheet: View>: ViewModifier {
    @Binding var request: Request?
    let makeModel: @MainActor (Request) -> Model?
    let close: @MainActor (Model) -> Void
    let sheet: (Model) -> Sheet

    /// The showing the sheet presents. The sheet clears it before it reports the dismissal.
    @State private var visit: PickerSheetVisit<Model>?
    /// The showing to close once its sheet has gone.
    @State private var shown: PickerSheetVisit<Model>?

    func body(content: Content) -> some View {
        content
            // The sheet's own disappearance is not reported on every platform; its dismissal is.
            .sheet(item: $visit, onDismiss: closed) { visit in
                sheet(visit.model)
                    .shellSheet()
            }
            .onChange(of: request != nil, initial: true) { _, requested in
                if requested { open() } else { visit = nil }
            }
    }

    private func open() {
        guard shown == nil, let request else { return }
        guard let model = makeModel(request) else {
            self.request = nil
            return
        }
        let opened = PickerSheetVisit(model: model)
        shown = opened
        visit = opened
    }

    private func closed() {
        request = nil
        guard let shown else { return }
        self.shown = nil
        close(shown.model)
    }
}
