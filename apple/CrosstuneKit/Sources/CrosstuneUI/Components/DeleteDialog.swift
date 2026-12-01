import SwiftUI

/// The actions of a delete confirmation that can also delete more than its target.
enum DeleteDialog {
    /// Runs the delete, told whether the person chose the option button.
    typealias Action = @MainActor (_ optionChosen: Bool) -> Void

    /// The dialog's buttons. Use it in every such `confirmationDialog`, so each keeps the same
    /// order and roles: the plain delete first, the delete that takes more second, both
    /// destructive, and the system Cancel last. Neither button is the default, so Return never
    /// deletes.
    ///
    /// - Parameters:
    ///   - keepLabel: The button that deletes only the target.
    ///   - optionLabel: The button that also deletes the extra items, nil when there are none.
    ///   - onDelete: Runs the delete; see ``Action``.
    @MainActor @ViewBuilder
    static func destructiveButtons(keepLabel: String, optionLabel: String?, onDelete: @escaping Action) -> some View {
        Button(keepLabel, role: .destructive) { onDelete(false) }
        if let optionLabel {
            Button(optionLabel, role: .destructive) { onDelete(true) }
        }
    }
}
