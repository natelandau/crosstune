#if os(iOS)
    import CrosstuneDesign
    import SwiftUI
    import UIKit

    /// The name editor's Name field on iPhone and iPad: a UIKit field, since only UIKit reports a
    /// Backspace on an empty field, from the on-screen keyboard and a hardware one alike. SwiftUI's
    /// field and `onKeyPress` see neither.
    struct NameTextField: UIViewRepresentable {
        let accessibilityLabel: String
        /// Spoken after the label, or empty for none.
        let accessibilityHint: String
        let placeholder: String
        let text: String
        @Binding var isFocused: Bool
        /// Takes each edit and returns the text the field holds after it, so a comma that became a
        /// name, or text cut to a name's length, shows at once.
        let onChange: (String) -> String
        let onSubmit: () -> Void
        /// Backspace on the empty field. Returns true when it acted.
        let onDeleteBackwardWhenEmpty: () -> Bool

        func makeCoordinator() -> Coordinator { Coordinator() }

        func makeUIView(context: Context) -> BackspaceTextField {
            let field = BackspaceTextField()
            field.delegate = context.coordinator
            field.font = .preferredFont(forTextStyle: .body)
            field.adjustsFontForContentSizeCategory = true
            field.textColor = UIColor(Palette.textPrimary)
            field.textAlignment = .natural
            // A name, as `TextEntryKind.name` types a SwiftUI field.
            field.autocapitalizationType = .words
            field.autocorrectionType = .no
            field.spellCheckingType = .no
            field.setContentHuggingPriority(.defaultLow, for: .horizontal)
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
            return field
        }

        func updateUIView(_ field: BackspaceTextField, context: Context) {
            context.coordinator.parent = self
            if field.text != text { field.text = text }
            field.accessibilityLabel = accessibilityLabel
            field.accessibilityHint = accessibilityHint.isEmpty ? nil : accessibilityHint
            field.attributedPlaceholder = NSAttributedString(
                string: placeholder, attributes: [.foregroundColor: UIColor(Palette.textSecondary)])
            field.onDeleteBackwardWhenEmpty = onDeleteBackwardWhenEmpty
            if isFocused, !field.isFirstResponder {
                // Not during the update pass, which UIKit refuses to change focus in.
                Task { @MainActor in field.becomeFirstResponder() }
            } else if !isFocused, field.isFirstResponder {
                Task { @MainActor in field.resignFirstResponder() }
            }
        }

        func sizeThatFits(_ proposal: ProposedViewSize, uiView field: BackspaceTextField, context: Context) -> CGSize? {
            CGSize(width: proposal.width ?? field.intrinsicContentSize.width, height: field.intrinsicContentSize.height)
        }

        @MainActor final class Coordinator: NSObject, UITextFieldDelegate {
            var parent: NameTextField?

            @objc func changed(_ field: UITextField) {
                guard let kept = parent?.onChange(field.text ?? "") else { return }
                if field.text != kept { field.text = kept }
            }

            func textFieldShouldReturn(_ field: UITextField) -> Bool {
                parent?.onSubmit()
                // Returning false keeps the keyboard up for the next name.
                return false
            }

            func textFieldDidBeginEditing(_ field: UITextField) {
                if parent?.isFocused == false { parent?.isFocused = true }
            }

            func textFieldDidEndEditing(_ field: UITextField) {
                if parent?.isFocused == true { parent?.isFocused = false }
            }
        }
    }

    /// A text field that reports a Backspace on its empty text, which `UITextField` otherwise
    /// swallows.
    final class BackspaceTextField: UITextField {
        var onDeleteBackwardWhenEmpty: (() -> Bool)?

        override func deleteBackward() {
            if text?.isEmpty ?? true, onDeleteBackwardWhenEmpty?() == true { return }
            super.deleteBackward()
        }
    }
#endif
