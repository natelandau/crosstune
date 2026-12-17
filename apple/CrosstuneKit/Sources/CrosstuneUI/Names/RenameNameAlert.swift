import CrosstuneAnalytics
import CrosstuneDesign
import SwiftUI

extension View {
    /// Asks how to rename the name `model` is renaming: a Name field, where the name is used, and
    /// Change Everywhere, the default, Change Here Only, and Cancel. Both changes are disabled
    /// while the typed text is not one name.
    ///
    /// - Parameters:
    ///   - canChangeEverywhere: False when there is no store to rename in.
    func renameNameAlert(
        model: NameListEditorModel, canChangeEverywhere: Bool, onChangeEverywhere: @escaping () -> Void,
        onChangeHereOnly: @escaping () -> Void
    ) -> some View {
        #if os(iOS)
            // SwiftUI's alert never redraws its message while it is up, and the note changes as
            // the person types, such as to say the new spelling merges into another name.
            background {
                RenameAlertPresenter(
                    draft: model.renaming, model: model, canChangeEverywhere: canChangeEverywhere,
                    onChangeEverywhere: onChangeEverywhere, onChangeHereOnly: onChangeHereOnly)
            }
        #else
            modifier(
                RenameNameAlert(
                    model: model, canChangeEverywhere: canChangeEverywhere, onChangeEverywhere: onChangeEverywhere,
                    onChangeHereOnly: onChangeHereOnly))
        #endif
    }
}

#if os(iOS)
    import UIKit

    /// Presents the Rename alert as a `UIAlertController` from inside the current presentation,
    /// which updates its message and buttons with each edit of its field.
    private struct RenameAlertPresenter: UIViewControllerRepresentable {
        /// Read here so each change to the draft updates the alert.
        let draft: NameRenameDraft?
        let model: NameListEditorModel
        let canChangeEverywhere: Bool
        let onChangeEverywhere: () -> Void
        let onChangeHereOnly: () -> Void

        func makeUIViewController(context: Context) -> Controller { Controller() }

        func updateUIViewController(_ controller: Controller, context: Context) {
            controller.model = model
            controller.canChangeEverywhere = canChangeEverywhere
            controller.onChangeEverywhere = onChangeEverywhere
            controller.onChangeHereOnly = onChangeHereOnly
            controller.show(draft)
        }

        static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
            controller.tearDown()
        }

        final class Controller: UIViewController {
            var model: NameListEditorModel?
            var canChangeEverywhere = false
            var onChangeEverywhere: () -> Void = {}
            var onChangeHereOnly: () -> Void = {}

            private weak var alert: UIAlertController?
            private weak var changeEverywhere: UIAlertAction?
            private weak var changeHereOnly: UIAlertAction?
            /// True while a rename waits for this controller to reach a window to present in.
            private var waitsForWindow = false

            /// Presents the alert for `draft`, updates the one up, or closes it once the rename
            /// has ended some other way.
            func show(_ draft: NameRenameDraft?) {
                guard let draft else {
                    waitsForWindow = false
                    closeAlert()
                    return
                }
                // An alert no longer presented, as one a button closed, is gone.
                if let alert, alert.presentingViewController != nil {
                    if !alert.isBeingDismissed { refresh(alert, for: draft) }
                } else {
                    present(draft)
                }
            }

            /// Closes the alert as SwiftUI removes this controller, and stops it acting for the
            /// editor it belonged to.
            func tearDown() {
                model = nil
                waitsForWindow = false
                closeAlert()
            }

            override func viewDidAppear(_ animated: Bool) {
                super.viewDidAppear(animated)
                if waitsForWindow, let draft = model?.renaming { show(draft) }
            }

            private func closeAlert() {
                guard let alert, !alert.isBeingDismissed, alert.presentingViewController != nil else { return }
                alert.dismiss(animated: true) { [weak self] in
                    guard let self else { return }
                    self.alert = nil
                    // A rename begun while this one closed opens once it has gone.
                    if let draft = model?.renaming { show(draft) }
                }
            }

            private func present(_ draft: NameRenameDraft) {
                guard viewIfLoaded?.window != nil else {
                    waitsForWindow = true
                    return
                }
                waitsForWindow = false
                let alert = UIAlertController(title: draft.title, message: draft.note, preferredStyle: .alert)
                // The title, the note, and the field all show a name.
                alert.view.maskContent()
                alert.addTextField { [weak self] field in
                    field.text = draft.text
                    field.accessibilityLabel = NamesCopy.nameLabel
                    // A name, as `TextEntryKind.name` types a SwiftUI field.
                    field.autocapitalizationType = .words
                    field.autocorrectionType = .no
                    field.spellCheckingType = .no
                    field.addTarget(self, action: #selector(Self.textChanged(_:)), for: .editingChanged)
                }
                // Each button ends the rename itself, as the model's change methods do.
                let everywhere = UIAlertAction(title: NamesCopy.changeEverywhere, style: .default) { [weak self] _ in
                    self?.onChangeEverywhere()
                }
                let hereOnly = UIAlertAction(title: NamesCopy.changeHereOnly, style: .default) { [weak self] _ in
                    self?.onChangeHereOnly()
                }
                let cancel = UIAlertAction(title: NamesCopy.cancel, style: .cancel) { [weak self] _ in
                    self?.model?.renaming = nil
                }
                alert.addAction(everywhere)
                alert.addAction(hereOnly)
                alert.addAction(cancel)
                alert.preferredAction = everywhere
                self.alert = alert
                changeEverywhere = everywhere
                changeHereOnly = hereOnly
                refresh(alert, for: draft)
                present(alert, animated: true)
                if alert.presentingViewController == nil {
                    // UIKit refused, as it does while another presentation is up. End the rename
                    // rather than leave it open with no alert, after this SwiftUI update.
                    Task { @MainActor [weak self] in self?.model?.renaming = nil }
                }
            }

            private func refresh(_ alert: UIAlertController, for draft: NameRenameDraft) {
                if alert.message != draft.note { alert.message = draft.note }
                changeEverywhere?.isEnabled = draft.canChange && canChangeEverywhere
                changeHereOnly?.isEnabled = draft.canChange
            }

            @objc private func textChanged(_ field: UITextField) {
                guard let model, model.renaming != nil else { return }
                model.renaming?.text = field.text ?? ""
                if let alert, let draft = model.renaming { refresh(alert, for: draft) }
            }
        }
    }
#else
    private struct RenameNameAlert: ViewModifier {
        @Bindable var model: NameListEditorModel
        let canChangeEverywhere: Bool
        let onChangeEverywhere: () -> Void
        let onChangeHereOnly: () -> Void

        /// Every button ends the rename itself, so a dismissal reported after a button's action never
        /// clears a draft the action still reads.
        private var isPresented: Binding<Bool> {
            Binding {
                model.renaming != nil
            } set: { _ in
            }
        }

        private var text: Binding<String> {
            Binding {
                model.renaming?.text ?? ""
            } set: {
                model.renaming?.text = $0
            }
        }

        func body(content: Content) -> some View {
            let canChange = model.renaming?.canChange == true
            content
                .coversShell(model.renaming != nil)
                .alertWithDefaultButton { presenter in
                    presenter.alert(model.renaming?.title ?? "", isPresented: isPresented) {
                        TextField(NamesCopy.nameLabel, text: text)
                            .contentMask()
                            .textEntry(.name)
                            .labelsHidden()
                        Button(NamesCopy.changeEverywhere, action: onChangeEverywhere)
                            .keyboardShortcut(.defaultAction)
                            .disabled(!canChange || !canChangeEverywhere)
                        Button(NamesCopy.changeHereOnly, action: onChangeHereOnly)
                            .disabled(!canChange)
                        Button(NamesCopy.cancel, role: .cancel) { model.renaming = nil }
                    } message: {
                        if let note = model.renaming?.note {
                            Text(note)
                                .contentMask()
                        }
                    }
                }
        }
    }
#endif
