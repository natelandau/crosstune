#if os(iOS)
    import SwiftUI

    /// A one-time tip on the inverse surface, so it stands apart from the page's cards: its icon
    /// on a faint disc of the inverse accent, its title and any line, and a round close button.
    package struct TipCard: View {
        let systemImage: String
        let title: String
        let message: String?
        let onClose: () -> Void

        @Environment(\.spacing) private var spacing
        @ScaledMetric(relativeTo: .subheadline) private var iconDiameter: CGFloat = 32
        @ScaledMetric(relativeTo: .subheadline) private var closeDiameter: CGFloat = 28

        package init(systemImage: String, title: String, message: String?, onClose: @escaping () -> Void) {
            self.systemImage = systemImage
            self.title = title
            self.message = message
            self.onClose = onClose
        }

        package var body: some View {
            HStack(alignment: .top, spacing: spacing(12)) {
                Image(systemName: systemImage)
                    .font(.platform(.subheadline).weight(.semibold))
                    .foregroundStyle(Palette.inverseAccent)
                    .frame(width: iconDiameter, height: iconDiameter)
                    .background(Palette.subtle(.inverseAccent), in: .circle)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: spacing(2)) {
                    Text(title)
                        .font(.platform(.subheadline).weight(.semibold))
                        .foregroundStyle(Palette.onInverseSurface)
                    if let message {
                        Text(message)
                            .font(.platform(.subheadline))
                            .foregroundStyle(Palette.onInverseSurfaceSecondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                closeButton
            }
            .padding(.leading, spacing(16))
            .padding(.vertical, spacing(14))
            .background(Palette.inverseSurface, in: .rect(cornerRadius: ControlMetrics.containerRadius))
        }

        /// A faint disc drawn inside a full-size tap target, at the tip's top trailing corner.
        private var closeButton: some View {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.platform(.footnote).weight(.semibold))
                    .foregroundStyle(Palette.onInverseSurface)
                    .frame(width: closeDiameter, height: closeDiameter)
                    .background(Palette.subtle(.pageBackground), in: .circle)
                    .frame(width: minimumTapTarget, height: minimumTapTarget)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(SheetCloseButton.close)
            // The target reaches past the disc into the padding, so the disc sits in the corner.
            .padding(.top, -spacing(10))
        }
    }
#endif
