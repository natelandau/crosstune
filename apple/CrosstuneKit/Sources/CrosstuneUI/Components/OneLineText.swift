import SwiftUI

extension Binding where Value == String {
    /// The text on one line, for a wrapping field that holds one. Such a field types Return as a
    /// newline, so `onReturn` runs for one that is typed or pasted.
    @MainActor func oneLine(onReturn: @escaping @MainActor () -> Void) -> Binding<String> {
        Binding {
            wrappedValue
        } set: { @MainActor typed in
            guard typed.contains(where: \.isNewline) else {
                wrappedValue = typed
                return
            }
            let withoutNewlines = typed.filter { !$0.isNewline }
            // Return typed inside a word commits and must not split it.
            wrappedValue = withoutNewlines == wrappedValue ? withoutNewlines : typed.joinedLines
            onReturn()
        }
    }
}

extension String {
    /// The lines as one, with a space for each newline between two words.
    fileprivate var joinedLines: String {
        split(whereSeparator: \.isNewline).reduce(into: "") { joined, line in
            if let last = joined.last, let first = line.first, !last.isWhitespace, !first.isWhitespace {
                joined.append(" ")
            }
            joined.append(contentsOf: line)
        }
    }
}
