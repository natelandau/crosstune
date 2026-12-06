import CrosstuneDesign
import SwiftUI

/// One page: the illustration over the headline and body, or on the start page, the headline
/// over the feature list. On the Mac the illustration sits on a still card beside the headline
/// and body, and the start page's features fill a grid.
struct WalkthroughPageContent: View {
    let page: WalkthroughPage
    let cardNamespace: Namespace.ID
    let reduceMotion: Bool
    let showsIllustration: Bool
    #if os(macOS)
        /// How a page's drawing and words arrive and leave. The Mac page applies it inside the
        /// card, so the card stays still while the page changes.
        let pageTransition: AnyTransition
    #endif

    @Environment(\.spacing) private var spacing
    @Environment(\.walkthroughLandedPage) private var landedPage

    var body: some View {
        #if os(macOS)
            macPage
        #else
            if page == .start {
                VStack(alignment: .leading, spacing: spacing(24)) {
                    headline
                    StartFeatures(reduceMotion: reduceMotion)
                        .environment(\.walkthroughPageLanded, landedPage == page)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: spacing(12)) {
                    if showsIllustration {
                        illustration
                            .frame(
                                maxWidth: .infinity, minHeight: WalkthroughLayout.illustrationMinHeight,
                                maxHeight: WalkthroughLayout.illustrationMaxHeight
                            )
                            .environment(\.walkthroughPageLanded, landedPage == page)
                            .padding(.bottom, spacing(12))
                    }
                    headline
                    pageBody
                }
                .accessibilityElement(children: .contain)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        #endif
    }

    #if os(macOS)
        /// Pages 1 to 5 put the drawing's card on the left and the words on the right; the start
        /// page centers its headline over the feature grid. Each branch keeps the page's
        /// transition, so moving to or from the start page fades the card with its page.
        private var macPage: some View {
            ZStack {
                if page == .start {
                    VStack(spacing: spacing(28)) {
                        headline
                            .multilineTextAlignment(.center)
                        StartFeatures(reduceMotion: reduceMotion)
                            .environment(\.walkthroughPageLanded, landedPage == page)
                        Text(WalkthroughCopy.noAccountNeeded)
                            .font(.platform(.subheadline))
                            .foregroundStyle(.textSecondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .transition(pageTransition)
                } else {
                    HStack(spacing: WalkthroughLayout.macPageGap) {
                        if showsIllustration {
                            MacIllustrationCard {
                                ZStack {
                                    illustration
                                        .environment(\.walkthroughPageLanded, landedPage == page)
                                        .id(page)
                                        .transition(pageTransition)
                                }
                            }
                            // The card takes its size first, so the words take the room left.
                            .layoutPriority(1)
                        }
                        ZStack(alignment: .leading) {
                            VStack(alignment: .leading, spacing: spacing(12)) {
                                headline
                                pageBody
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(page)
                            .transition(pageTransition)
                        }
                        .frame(
                            minWidth: WalkthroughLayout.macTextColumnMinWidth,
                            maxWidth: WalkthroughLayout.macTextColumnMaxWidth
                        )
                        // VoiceOver reads the page's words before its drawing.
                        .accessibilitySortPriority(1)
                    }
                    .accessibilityElement(children: .contain)
                    .transition(pageTransition)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    #endif

    private var headline: some View {
        Text(page.headline)
            .walkthroughHeadlineStyle()
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilitySortPriority(1)
    }

    private var pageBody: some View {
        Text(page.body)
            .font(.platform(.body))
            .foregroundStyle(.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilitySortPriority(1)
    }

    @ViewBuilder private var illustration: some View {
        switch page {
        case .opening:
            OpeningIllustration(cardNamespace: cardNamespace, reduceMotion: reduceMotion)
        case .keyAndTuning:
            FilterIllustration(cardNamespace: cardNamespace, reduceMotion: reduceMotion)
        case .everything:
            EverythingIllustration(cardNamespace: cardNamespace, reduceMotion: reduceMotion)
        case .recording:
            RecordingIllustration(cardNamespace: cardNamespace, reduceMotion: reduceMotion)
        case .practice:
            PracticeIllustration(cardNamespace: cardNamespace, reduceMotion: reduceMotion)
        case .start:
            EmptyView()
        }
    }
}

extension View {
    /// Reads the illustration as one image named `label`, since its drawn parts mean nothing
    /// to VoiceOver one by one.
    func illustrationImage(_ label: String) -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isImage)
    }
}
