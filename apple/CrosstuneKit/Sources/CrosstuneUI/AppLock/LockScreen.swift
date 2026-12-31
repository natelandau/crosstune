#if os(iOS)
    import CrosstuneDesign
    import SwiftUI

    /// What covers the app while it is locked: the mark, that the app is locked, and Unlock.
    struct LockScreen: View {
        /// Whether Unlock shows. It keeps its place while hidden, so nothing moves.
        let offersUnlock: Bool
        let unlock: () -> Void

        @Environment(\.spacing) private var spacing

        var body: some View {
            CenteredColumnPage {
                VStack(spacing: spacing(24)) {
                    BrandMarkHeader(headline: AppLockText.lockedTitle, entrance: .inPlace)
                    Button(AppLockText.unlock, action: unlock)
                        .buttonStyle(.filled)
                        .controlSize(.large)
                        .opacity(offersUnlock ? 1 : 0)
                        .disabled(!offersUnlock)
                        .accessibilityHidden(!offersUnlock)
                }
            }
        }
    }

    /// The mark alone, which the app switcher shows in place of the app.
    struct AppSwitcherCover: View {
        var body: some View {
            BrandMark()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .pageBackground()
        }
    }
#endif
