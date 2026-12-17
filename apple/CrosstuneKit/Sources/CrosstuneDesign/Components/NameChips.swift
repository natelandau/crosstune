import SwiftUI

/// A list of names on a page: the name editor's capsules without their remove buttons, on one
/// line when they fit and wrapping when they do not, a name never broken across lines. Display
/// only, so the row around it takes the press.
package struct NameChips: View {
    package let names: [String]

    package init(names: [String]) {
        self.names = names
    }

    package var body: some View {
        FlowLayout {
            // A list of names never holds two that differ only in case, so each name is unique.
            ForEach(names, id: \.self) { name in
                ChipLabel(name, kind: .removable)
            }
        }
        // The row reads the names in its own accessible name.
        .accessibilityHidden(true)
    }
}

#Preview("Name chips") {
    NameChips(names: ["Bruce Molsky", "Rayna Gellert", "Tommy Jarrell", "Alice Gerrard"])
        .padding()
        .frame(width: 260)
}
