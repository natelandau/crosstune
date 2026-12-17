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
        modifier(
            RenameNameAlert(
                model: model, canChangeEverywhere: canChangeEverywhere, onChangeEverywhere: onChangeEverywhere,
                onChangeHereOnly: onChangeHereOnly))
    }
}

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
            .alertWithDefaultButton { presenter in
                presenter.alert(model.renaming?.title ?? "", isPresented: isPresented) {
                    TextField(NamesCopy.nameLabel, text: text)
                        .contentMask()
                        .textEntry(.name)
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
