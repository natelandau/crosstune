#if os(iOS)
    import CrosstuneDesign
    import SwiftUI

    /// The map of where the recording was played. It settles from a slight zoom, the pin drops
    /// onto the place, a ring pulses under it a few times, and the place's label rises in.
    struct SavedRecordingMap: View {
        let isSaved: Bool
        let reduceMotion: Bool

        @Environment(\.spacing) private var spacing

        var body: some View {
            SampleMap()
                .scaleEffect(isSaved || reduceMotion ? 1 : Motion.mapSettleScale, anchor: UnitPoint(x: 0.5, y: 0.55))
                .opacity(isSaved ? 1 : 0)
                .animation(Motion.staggered(1, reduceMotion: reduceMotion), value: isSaved)
                .overlay {
                    GeometryReader { proxy in
                        let point = SampleMap.pinPoint.applying(SampleMap.fill(proxy.size))
                        ZStack {
                            ring
                                .position(point)
                            MapPinShape()
                                .fill(Palette.accent, style: FillStyle(eoFill: true))
                                .frame(width: WalkthroughLayout.pinSize.width, height: WalkthroughLayout.pinSize.height)
                                .position(x: point.x, y: point.y - WalkthroughLayout.pinSize.height / 2)
                                .offset(y: isSaved || reduceMotion ? 0 : -Motion.pinDropHeight)
                                .opacity(isSaved ? 1 : 0)
                                .animation(pinAnimation, value: isSaved)
                        }
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    placeLabel
                        .padding(spacing(10))
                        .modifier(SampleRise(order: 2, isShown: isSaved, reduceMotion: reduceMotion))
                }
                .frame(height: WalkthroughLayout.mapHeight)
                .clipShape(.rect(cornerRadius: WalkthroughLayout.cardPanelCornerRadius))
        }

        /// The pulse under the pin, which spreads and fades `Motion.pulseRepeats` times as the
        /// pin lands and then rests unseen. Under Reduce Motion it never shows.
        @ViewBuilder private var ring: some View {
            if !reduceMotion {
                Circle()
                    .fill(Palette.subtle(.accent))
                    .frame(width: WalkthroughLayout.pinRingSize, height: WalkthroughLayout.pinRingSize)
                    .scaleEffect(isSaved ? Motion.ringPulseScale : Motion.ringRestScale)
                    .opacity(isSaved ? 0 : Motion.ringRestOpacity)
                    .animation(
                        isSaved
                            ? Motion.ringPulse.delay(Self.ringDelay.seconds)
                                .repeatCount(Motion.pulseRepeats, autoreverses: false) : nil,
                        value: isSaved
                    )
                    .opacity(isSaved ? 1 : 0)
                    .animation(Motion.staggered(1, reduceMotion: reduceMotion), value: isSaved)
            }
        }

        /// The ring starts pulsing as the pin lands.
        private static let ringDelay = pinDelay * 2

        /// The pin drops once the map has begun to settle.
        private static let pinDelay = Motion.stagger * 4

        private var pinAnimation: Animation {
            reduceMotion ? Motion.reducedFade : Motion.pinDrop.delay(Self.pinDelay.seconds)
        }

        private var placeLabel: some View {
            VStack(alignment: .leading, spacing: 0) {
                Text(SampleNewRecording.place)
                    .font(.platform(.subheadline).weight(.semibold))
                Text(SampleNewRecording.time)
                    .font(.platform(.caption))
                    .foregroundStyle(.textSecondary)
            }
            .lineLimit(1)
            .padding(.vertical, spacing(6))
            .padding(.horizontal, spacing(10))
            .background(
                Palette.pageBackgroundTranslucent, in: .rect(cornerRadius: WalkthroughLayout.mapLabelCornerRadius))
        }
    }
#endif
