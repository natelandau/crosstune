#if os(iOS)
    import SwiftUI

    /// Presents Settings over a compact window. It stays above the switch between the shells, so an
    /// import open over Settings lives on while the window widens.
    struct SettingsSheetPresentation: ViewModifier {
        let place: ShellPlace

        func body(content: Content) -> some View {
            content
                .sheet(isPresented: isShown) {
                    SettingsSheet(place: place)
                }
        }

        private var isShown: Binding<Bool> {
            Binding {
                place.settingsSheetShown
            } set: {
                place.settingsSheetChanged(shown: $0)
            }
        }
    }
#endif
