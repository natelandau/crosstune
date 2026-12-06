#if os(iOS)
    import CrosstuneAnalytics
    import CrosstuneAuth
    import CrosstuneDesign
    import SwiftUI

    /// The first-run walkthrough on iPhone and iPad, for a signed-out device that has not seen it.
    /// Start opens the app with no account, and Sign in opens Clerk's flow.
    public struct WalkthroughView: View {
        private let history: WalkthroughHistory

        @Environment(\.analytics) private var analytics
        @Environment(AccountSession.self) private var session: AccountSession?

        /// `history` records the walkthrough as seen on Start.
        public init(history: WalkthroughHistory) {
            self.history = history
        }

        public var body: some View {
            WalkthroughFrame(analytics: analytics, history: history) { [session] in session?.start() }
                .screenView(.welcome)
        }
    }

    /// Skip and Sign in, the page, the dots, and Continue or Start, in one column. A swipe pages
    /// as Continue and a swipe back do.
    private struct WalkthroughFrame: View {
        /// Kept from the first init for as long as the frame is on screen, so the walkthrough never
        /// restarts under the sign-in sheet.
        @State private var model: WalkthroughModel

        @Namespace private var cardNamespace
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @Environment(\.spacing) private var spacing
        @Environment(\.horizontalSizeClass) private var sizeClass
        /// How far the page follows a swipe in progress.
        @State private var dragOffset: CGFloat = 0
        /// The page whose arrival has finished, so its illustration's pieces may enter.
        @State private var landedPage: WalkthroughPage?
        /// Counts page changes, so only the latest change's arrival marks its page landed.
        @State private var pageChanges = 0

        /// How far a swipe must travel, or be thrown, to change the page.
        private static let swipeDistance: CGFloat = 60
        /// How much of a swipe's travel the page follows, so it reads as a pull rather than a move.
        private static let dragShare: CGFloat = 0.4

        /// - Parameter start: Opens the app with no account.
        init(analytics: AnalyticsClient, history: WalkthroughHistory, start: @escaping () -> Void) {
            _model = State(initialValue: WalkthroughModel(analytics: analytics, history: history, start: start))
        }

        var body: some View {
            ZStack {
                switch model.step {
                case .welcome:
                    WalkthroughWelcome()
                        .transition(.opacity)
                case .page:
                    walkthrough
                        .transition(.opacity)
                }
            }
            .pageBackground()
            .task { await playWelcome() }
            .sheet(item: $model.authMode, content: SignInSheet.init)
            #if DEBUG
                .opensForSample(.signIn) { model.signIn() }
            #endif
        }

        /// Hold the welcome screen, then cross-fade to the first page. The first page lands, starts
        /// its illustration, and is reported only once the fade has finished. A run that restarts
        /// after a cancelled fade still lands the page.
        private func playWelcome() async {
            if await model.holdWelcome() {
                let fade = reduceMotion ? Motion.reducedFade : Motion.welcomeFade
                guard await animateToEnd(fade, model.endWelcome) else { return }
            }
            guard model.step == .page, landedPage == nil else { return }
            landedPage = model.page
            model.appeared()
            // The welcome screen's one element is gone, so VoiceOver moves to the first page's
            // headline, first in the page's reading order.
            AccessibilityNotification.ScreenChanged(nil).post()
        }

        private var walkthrough: some View {
            GeometryReader { window in
                ScrollView {
                    // VoiceOver reads the page's words, then its illustration, then the controls.
                    VStack(spacing: 0) {
                        topBar
                            .accessibilityElement(children: .contain)
                            .accessibilitySortPriority(1)
                        page
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            .accessibilityElement(children: .contain)
                            .accessibilitySortPriority(2)
                        bottom
                            .accessibilityElement(children: .contain)
                    }
                    .accessibilityElement(children: .contain)
                    .environment(\.walkthroughLandedPage, landedPage)
                    // At regular width the column is a centered block, so a tall window such as
                    // an iPad's does not spread the page into empty bands. Accessibility text
                    // sizes take whatever height they need, so the buttons stay reachable.
                    .frame(maxWidth: WalkthroughLayout.columnMaxWidth, maxHeight: columnMaxHeight)
                    .padding(.horizontal, WalkthroughLayout.margin)
                    .padding(.bottom, spacing(16))
                    .frame(maxWidth: .infinity, minHeight: window.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .pageBackground()
            }
            .contentShape(.rect)
            .simultaneousGesture(swipe)
            // VoiceOver's three-finger swipe pages as a swipe does.
            .accessibilityScrollAction { edge in
                switch edge {
                case .trailing: changePage { model.next() }
                case .leading: changePage { model.previous() }
                default: break
                }
            }
            .task(id: model.page) { await model.pageShown() }
            // The page's controls stay where they are, and Skip can leave, so VoiceOver would
            // not reach the new page on its own.
            .onChange(of: model.page) {
                AccessibilityNotification.Announcement(model.page.headline).post()
            }
        }

        private var columnMaxHeight: CGFloat {
            sizeClass == .regular && !dynamicTypeSize.isAccessibilitySize
                ? WalkthroughLayout.columnMaxHeightRegular : .infinity
        }

        /// Skip and Sign in on one line, or stacked when the text size leaves no room for both, so
        /// neither breaks inside a word.
        private var topBar: some View {
            ViewThatFits(in: .horizontal) {
                HStack {
                    skipButton
                    Spacer(minLength: spacing(16))
                    signInButton
                }
                VStack(alignment: .leading, spacing: 0) {
                    skipButton
                    signInButton
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: minimumTapTarget)
        }

        @ViewBuilder private var skipButton: some View {
            if model.showsSkip {
                Button(WalkthroughCopy.skip, action: model.skip)
                    .buttonStyle(.text)
                    .transition(.opacity)
            }
        }

        private var signInButton: some View {
            Button(WalkthroughCopy.signIn, action: model.signIn)
                .buttonStyle(.text)
        }

        private var page: some View {
            ZStack(alignment: .top) {
                WalkthroughPageContent(
                    page: model.page, cardNamespace: cardNamespace, reduceMotion: reduceMotion,
                    // The illustrations are drawings of a fixed layout, so at the accessibility
                    // sizes they give their room to the words and buttons.
                    showsIllustration: !dynamicTypeSize.isAccessibilitySize
                )
                .id(model.page)
                .transition(pageTransition)
            }
            .offset(x: dragOffset)
            .padding(.vertical, spacing(16))
        }

        /// Going forward, the page slides in as the illustration's shared pieces carry across;
        /// going back, it cross-fades.
        private var pageTransition: AnyTransition {
            if reduceMotion { return .opacity.animation(Motion.reducedFade) }
            let arrival: AnyTransition =
                model.movedBack ? .opacity : .opacity.combined(with: .offset(x: Motion.pageSlide))
            return .asymmetric(
                insertion: arrival.animation(Motion.entrance), removal: .opacity.animation(Motion.exit))
        }

        private var bottom: some View {
            VStack(spacing: spacing.stackGap) {
                PageDots(
                    pages: WalkthroughPage.allCases, current: model.page, label: WalkthroughCopy.pagePosition
                )
                .padding(.bottom, spacing.stackGap)
                if model.page == .start {
                    Button(WalkthroughCopy.start) { model.start() }
                        .buttonStyle(.filled)
                        .controlSize(.large)
                    Text(WalkthroughCopy.noAccountNeeded)
                        .font(.subheadline)
                        .foregroundStyle(.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                } else {
                    Button(WalkthroughCopy.continueLabel) { changePage { model.next() } }
                        .buttonStyle(.filled)
                        .controlSize(.large)
                }
            }
        }

        private var swipe: some Gesture {
            DragGesture(minimumDistance: 24)
                .onChanged { value in
                    guard !reduceMotion,
                        abs(value.translation.width) > abs(value.translation.height)
                    else { return }
                    dragOffset = value.translation.width * Self.dragShare
                }
                .onEnded { value in
                    let travel = value.predictedEndTranslation.width
                    let isHorizontal = abs(value.translation.width) > abs(value.translation.height)
                    if isHorizontal, travel < -Self.swipeDistance {
                        changePage { model.next() }
                    } else if isHorizontal, travel > Self.swipeDistance {
                        changePage { model.previous() }
                    }
                    withAnimation(reduceMotion ? nil : Motion.spring) { dragOffset = 0 }
                }
        }

        /// Changes the page in one animated transaction, so the dots, the button's title, and any
        /// matched illustration pieces move together. A change mid-animation starts from where
        /// the last one reached.
        ///
        /// The page counts as landed when the change's animation finishes, unless a newer change
        /// has started since.
        private func changePage(_ change: () -> Void) {
            // The first page reports its view once the welcome screen's fade lands it, so a change
            // during the fade would report the wrong page or none.
            guard landedPage != nil else { return }
            pageChanges += 1
            let thisChange = pageChanges
            withAnimation(
                reduceMotion ? Motion.reducedFade : Motion.entrance, completionCriteria: .logicallyComplete, change
            ) {
                if pageChanges == thisChange { landedPage = model.page }
            }
        }
    }

    /// One page: the illustration over the headline and body, or on the start page, the headline
    /// over the feature list.
    private struct WalkthroughPageContent: View {
        let page: WalkthroughPage
        let cardNamespace: Namespace.ID
        let reduceMotion: Bool
        let showsIllustration: Bool

        @Environment(\.spacing) private var spacing
        @Environment(\.walkthroughLandedPage) private var landedPage

        var body: some View {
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
                    Text(page.body)
                        .font(.body)
                        .foregroundStyle(.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilitySortPriority(1)
                }
                .accessibilityElement(children: .contain)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }

        private var headline: some View {
            Text(page.headline)
                .font(.title2.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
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

    extension EnvironmentValues {
        /// The walkthrough page whose arrival has finished, or nil before the first appears.
        @Entry var walkthroughLandedPage: WalkthroughPage?
        /// Whether this illustration's page has finished arriving. Each page's own pieces wait
        /// for it, so they enter after the page lands. True outside the walkthrough frame.
        @Entry var walkthroughPageLanded = true
    }

    extension View {
        /// Advance `step` through `timeline` once the page has landed, so an illustration's beats
        /// play from its arrival and stop when it leaves. Reduce Motion goes straight to the last
        /// step.
        func runsTimeline(_ timeline: WalkthroughTimeline, reduceMotion: Bool, step: Binding<Int>) -> some View {
            modifier(TimelineRunner(timeline: timeline, reduceMotion: reduceMotion, step: step))
        }

        /// Reads the illustration as one image named `label`, since its drawn parts mean nothing
        /// to VoiceOver one by one.
        func illustrationImage(_ label: String) -> some View {
            accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityAddTraits(.isImage)
        }

        /// Set `entered` once the page has landed, so a piece's entrance plays after its page
        /// arrives. Reduce Motion callers start `entered` true.
        func entersWhenLanded(_ entered: Binding<Bool>) -> some View {
            modifier(LandedEntrance(entered: entered))
        }
    }

    private struct LandedEntrance: ViewModifier {
        @Binding var entered: Bool

        @Environment(\.walkthroughPageLanded) private var landed

        func body(content: Content) -> some View {
            content.onChange(of: landed, initial: true) {
                if landed { entered = true }
            }
        }
    }

    private struct TimelineRunner: ViewModifier {
        let timeline: WalkthroughTimeline
        let reduceMotion: Bool
        @Binding var step: Int

        @Environment(\.walkthroughPageLanded) private var landed

        func body(content: Content) -> some View {
            content.task(id: landed) {
                guard landed else { return }
                guard !reduceMotion else {
                    step = timeline.steps.count
                    return
                }
                step = 0
                let start = ContinuousClock.now
                for (index, offset) in timeline.steps.enumerated() {
                    // A false return means the page left the screen.
                    guard await motionPause(until: start + offset) else { return }
                    step = index + 1
                }
            }
        }
    }

    #Preview("Walkthrough") {
        WalkthroughView(history: WalkthroughHistory(defaults: UserDefaults()))
    }
#endif
