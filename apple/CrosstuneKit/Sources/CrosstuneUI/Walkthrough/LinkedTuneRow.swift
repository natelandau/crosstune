#if os(iOS)
    import CrosstuneDesign
    import SwiftUI

    /// The linked tune: the followed tune's status, name, and key. Once linked it takes the
    /// accent's outline and tint, and a check mark draws itself.
    struct LinkedTuneRow: View {
        let isLinked: Bool
        let reduceMotion: Bool

        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.spacing) private var spacing

        var body: some View {
            let tune = WalkthroughSample.featured
            let shape = RoundedRectangle(cornerRadius: WalkthroughLayout.linkedTuneCornerRadius)
            VStack(alignment: .leading, spacing: spacing(6)) {
                Text(RecordingPageCopy.tune)
                    .font(.platform(.footnote))
                    .foregroundStyle(.textSecondary)
                HStack(spacing: spacing(10)) {
                    StatusGlyph(tune.status)
                    Text(tune.name)
                        .contentMask()
                        .font(.platform(.body).weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let key = KeyModeText(key: tune.key, modes: [tune.mode]) {
                        KeyPill(key.key, suffix: key.suffix, size: .compact)
                            .fixedSize()
                    }
                    checkMark
                }
                .padding(.vertical, spacing(10))
                .padding(.horizontal, spacing(12))
                .background(isLinked ? Palette.tintSubtle(colorScheme) : Palette.surface, in: shape)
                .overlay {
                    shape.strokeBorder(Palette.accent, lineWidth: WalkthroughLayout.chosenOutlineWidth)
                        .opacity(isLinked ? 1 : 0)
                }
                .animation(Motion.stateChange(phone: Motion.state, reduceMotion: reduceMotion), value: isLinked)
            }
            .padding(.top, spacing(10))
            .padding([.horizontal, .bottom], spacing(12))
        }

        /// The check in its accent disc. The disc springs in, then the check draws itself.
        private var checkMark: some View {
            CheckStroke()
                .trim(from: 0, to: isLinked ? 1 : 0)
                .stroke(
                    Palette.onAccentFill,
                    style: StrokeStyle(lineWidth: WalkthroughLayout.checkStrokeWidth, lineCap: .round, lineJoin: .round)
                )
                .animation(reduceMotion ? nil : Motion.draw.delay(Motion.stagger.seconds), value: isLinked)
                .padding(5)
                .frame(width: WalkthroughLayout.checkDiscSize, height: WalkthroughLayout.checkDiscSize)
                .background(Palette.accentFill, in: .circle)
                .scaleEffect(isLinked || reduceMotion ? 1 : Motion.checkDiscStartScale)
                .opacity(isLinked ? 1 : 0)
                .animation(Motion.stateChange(phone: Motion.spring, reduceMotion: reduceMotion), value: isLinked)
        }
    }
#endif
