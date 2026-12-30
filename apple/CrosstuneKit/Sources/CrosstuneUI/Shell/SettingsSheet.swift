#if os(iOS)
    import CrosstuneDesign
    import SwiftUI

    /// Settings over a compact window, opened from the account button. Its stack lives in the
    /// shell's place, so the sheet reopens on the page it was left on.
    struct SettingsSheet: View {
        @Bindable var place: ShellPlace

        @Environment(\.dismiss) private var dismiss
        @Environment(\.premium) private var premium
        @Environment(\.purchase) private var purchase

        var body: some View {
            NavigationStack(path: $place.settingsPath) {
                SettingsRoot()
                    .environment(\.settingsPageShown, SettingsPageRecorder(place: place))
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            SheetCloseButton { dismiss() }
                        }
                    }
            }
            .modifier(ShellPresentedSheets(place: place, host: .settingsSheet))
            .modifier(PlanSheets(presenter: premium, purchase: purchase, host: .settingsSheet, place: place))
            .shellSheet()
        }
    }
#endif
