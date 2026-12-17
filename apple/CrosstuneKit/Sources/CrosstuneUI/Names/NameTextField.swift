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
        /// Lets a press elsewhere in the editor keep this field focused through its action.
        let focusHold: NameFieldFocusHold
        /// Takes each edit and returns the text the field holds after it, so a comma that became a
        /// name, or text cut to a name's length, shows at once.
        let onChange: (String) -> String
        /// A paste: the pasted text, then the field's text with it in place. Returns the text the
        /// field holds after it, or nil for the field to insert the paste as it would typed text.
        let onPaste: (_ pasted: String, _ fieldText: String) -> String?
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
            field.onPaste = onPaste
            focusHold.field = field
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

    /// The editor's way to keep its Name field focused through a press on a suggestion. The field
    /// registers itself as it updates.
    @MainActor final class NameFieldFocusHold {
        fileprivate weak var field: BackspaceTextField?

        /// Call from a press's action: a focused Name field keeps focus through the press. One
        /// without focus stays so, leaving a closed keyboard closed.
        func hold() {
            field?.holdFocus()
        }

        /// The top of the keyboard a keyboard notification reports, in the field's window, as
        /// SwiftUI's global frames are. Nil while the field is in no window or the notification
        /// has no frame.
        func keyboardTop(_ notification: Notification) -> CGFloat? {
            guard let window = field?.window,
                let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
            else { return nil }
            // The notification's frame is in screen coordinates, which differ from the window's
            // in a window that does not fill the screen, as with Stage Manager.
            return window.convert(frame, from: window.screen.coordinateSpace).minY
        }
    }

    /// A text field that reports a Backspace on its empty text, which `UITextField` otherwise
    /// swallows, and a paste as a paste, which its change events report as any other edit.
    final class BackspaceTextField: UITextField {
        var onDeleteBackwardWhenEmpty: (() -> Bool)?
        var onPaste: ((_ pasted: String, _ fieldText: String) -> String?)?

        override func deleteBackward() {
            if text?.isEmpty ?? true, onDeleteBackwardWhenEmpty?() == true { return }
            super.deleteBackward()
        }

        /// True for a moment after a suggestion's press, while the field refuses to give up focus.
        private var holdsFocus = false
        private var holdRelease: Task<Void, any Error>?

        override var canResignFirstResponder: Bool {
            !holdsFocus && super.canResignFirstResponder
        }

        /// Keeps focus through the rest of a press whose action is running, when the field has
        /// it. Once that action has changed the suggestions, SwiftUI hands first responder to the
        /// editor around the pressed row, which closes the keyboard and, on iPhone, lowers the
        /// sheet.
        func holdFocus() {
            guard isFirstResponder else { return }
            holdsFocus = true
            holdRelease?.cancel()
            // Long enough for the press and the update it causes to end, short enough that a
            // deliberate tap elsewhere, such as on a capsule to rename it, still moves focus.
            holdRelease = Task { @MainActor [weak self] in
                try await Task.sleep(for: Self.holdDuration)
                self?.holdsFocus = false
            }
        }

        private static let holdDuration = Duration.milliseconds(400)

        override func willMove(toWindow newWindow: UIWindow?) {
            // A field on its way out never keeps focus, so the keyboard closes with the editor.
            if newWindow == nil {
                holdRelease?.cancel()
                holdsFocus = false
            }
            super.willMove(toWindow: newWindow)
        }

        override func paste(_ sender: Any?) {
            guard let onPaste, let pasted = UIPasteboard.general.string, let selection = selectedTextRange else {
                return super.paste(sender)
            }
            // Offsets in a text field count UTF-16 units, as `NSString` does.
            let start = offset(from: beginningOfDocument, to: selection.start)
            let end = offset(from: beginningOfDocument, to: selection.end)
            let fieldText = ((text ?? "") as NSString).replacingCharacters(
                in: NSRange(location: start, length: end - start), with: pasted)
            guard let kept = onPaste(pasted, fieldText) else { return super.paste(sender) }
            text = kept
        }
    }
#endif
