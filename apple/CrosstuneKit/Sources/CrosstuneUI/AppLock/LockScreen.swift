#if os(iOS)
    import CrosstuneDesign
    import SwiftUI

    /// What covers the app while it is locked: the mark, that the app is locked, and Unlock.
    struct LockScreen: View {
        /// Whether the system prompt is up. Unlock hides then and keeps its place, so nothing moves.
        let isChecking: Bool
        let unlock: () -> Void

        @Environment(\.spacing) private var spacing

        var body: some View {
            CenteredColumnPage {
                VStack(spacing: spacing(24)) {
                    BrandMarkHeader(headline: AppLockText.lockedTitle, entersInPlace: true)
                    Button(AppLockText.unlock, action: unlock)
                        .buttonStyle(.filled)
                        .controlSize(.large)
                        .opacity(isChecking ? 0 : 1)
                        .disabled(isChecking)
                        .accessibilityHidden(isChecking)
                }
            }
        }
    }

    /// The mark alone, which the app switcher shows in place of the app.
    struct AppSwitcherCover: View {
        @ScaledMetric(relativeTo: .title2) private var markHeight = WalkthroughLayout.welcomeMarkHeight

        var body: some View {
            Mark()
                .frame(height: markHeight)
                .foregroundStyle(Palette.brandSecondary)
                .accessibilityHidden(true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .pageBackground()
        }
    }
#endif
