import SwiftUI

extension Binding where Value == String {
    /// The text with every newline taken out, for a wrapping field that holds one line. Such a field
    /// types Return as a newline, so `onReturn` runs for one that is typed or pasted.
    @MainActor func oneLine(onReturn: @escaping @MainActor () -> Void) -> Binding<String> {
        Binding {
            wrappedValue
        } set: { @MainActor typed in
            guard typed.contains(where: \.isNewline) else {
                wrappedValue = typed
                return
            }
            wrappedValue = typed.filter { !$0.isNewline }
            onReturn()
        }
    }
}
