import CrosstuneAnalytics
import CrosstuneDesign
import SwiftUI

/// The walkthrough's pages and their controls. On iPhone and iPad: Skip and Sign in, the page, the
/// dots, and Continue or Start, in one column, where a swipe left pages forward, as Continue does,
/// and a swipe right pages back. On the Mac: the page above a control bar along the window's
/// bottom, paged by its buttons and dots, the arrow keys, and a two-finger trackpad swipe.
struct WalkthroughFrame: View {
    /// Kept from the first init for as long as the frame is on screen, so the walkthrough never
    /// restarts under the sign-in sheet.
    @State private var model: WalkthroughModel

    @Namespace private var cardNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.spacing) private var spacing
    @Environment(\.horizontalSizeClass) private var sizeClass
    #if os(macOS)
        /// Whether the page holds key focus, so the arrow keys reach it. Mac buttons take focus
        /// only under Full Keyboard Access, so without the page nothing would hold it.
        @FocusState private var pagerFocused: Bool
    #endif
    #if os(iOS)
        /// How far the page follows a swipe in progress.
        @State private var dragOffset: CGFloat = 0
    #endif
    /// The page whose arrival has finished, so its illustration's pieces may enter.
    @State private var landedPage: WalkthroughPage?
    /// Counts page changes, so only the latest change's arrival marks its page landed.
    @State private var pageChanges = 0

    #if os(iOS)
        /// How far a swipe must travel, or be thrown, to change the page.
        private static let swipeDistance: CGFloat = 60
        /// How much of a swipe's travel the page follows, so it reads as a pull rather than a move.
        private static let dragShare: CGFloat = 0.4
    #endif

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
        .walkthroughWindow()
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
        // VoiceOver reads the page's words, then its illustration, then the controls.
        VStack(spacing: 0) {
            GeometryReader { window in
                ScrollView {
                    VStack(spacing: 0) {
                        #if os(iOS)
                            topBar
                                .accessibilityElement(children: .contain)
                                .accessibilitySortPriority(1)
                        #endif
                        page
                            // The page sits at the top of its room on iPhone and iPad, and centers
                            // in it on the Mac.
                            #if os(macOS)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            #else
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            #endif
                            .accessibilityElement(children: .contain)
                            .accessibilitySortPriority(2)
                        #if os(iOS)
                            WalkthroughControls(page: model.page, start: model.start, showNextPage: showNextPage)
                                .accessibilityElement(children: .contain)
                        #endif
                    }
                    .accessibilityElement(children: .contain)
                    .environment(\.walkthroughLandedPage, landedPage)
                    // At regular width the column is a centered block, so a tall window such as
                    // an iPad's does not spread the page into empty bands. Accessibility text
                    // sizes take whatever height they need, so the buttons stay reachable.
                    .frame(maxWidth: WalkthroughLayout.walkthroughColumnMaxWidth, maxHeight: columnMaxHeight)
                    .padding(.horizontal, WalkthroughLayout.margin)
                    .padding(.bottom, spacing(16))
                    .frame(maxWidth: .infinity, minHeight: window.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .pageBackground()
            }
            #if os(macOS)
                WalkthroughControlBar(
                    page: model.page, showsSkip: model.showsSkip, showsBack: model.showsBack,
                    showPage: showPage, skip: model.skip,
                    signIn: model.signIn, showPreviousPage: showPreviousPage, showNextPage: showNextPage,
                    start: model.start
                )
                .accessibilityElement(children: .contain)
            #endif
        }
        #if os(macOS)
            .accessibilityElement(children: .contain)
        #endif
        .contentShape(.rect)
        #if os(iOS)
            .simultaneousGesture(swipe)
        #else
            // The page takes the keys as one surface, with no focus ring of its own.
            .keySurface($pagerFocused)
            .onKeyPress(.rightArrow) {
                showNextPage()
                return .handled
            }
            .onKeyPress(.leftArrow) {
                showPreviousPage()
                return .handled
            }
            // The page appears after the welcome screen, once the window's opening focus is set,
            // so `defaultFocus` alone never gives it focus.
            .onAppear { pagerFocused = true }
            // Focus goes back to the page when the sign-in sheet closes, so the arrow keys still
            // page it.
            .onChange(of: model.authMode) { if model.authMode == nil { pagerFocused = true } }
            // Back leaves on the first page, and Skip and Continue on the start page, so under Full
            // Keyboard Access the focus a leaving button held would drop and the arrow keys would
            // stop paging. On every other page the focused button stays, and keeps its focus.
            .onChange(of: model.page) {
                if model.page == .opening || model.page == .start { pagerFocused = true }
            }
            .onHorizontalSwipe { direction in
                // The sign-in sheet sits on this window, so a swipe over the window's uncovered
                // part would otherwise page under it.
                guard model.authMode == nil else { return }
                switch direction {
                case .forward: showNextPage()
                case .back: showPreviousPage()
                }
            }
        #endif
        // VoiceOver's three-finger swipe pages as a swipe does.
        .accessibilityScrollAction { edge in
            switch edge {
            case .trailing: showNextPage()
            case .leading: showPreviousPage()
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
        WalkthroughLayout.columnMaxHeight(
            isRegularWidth: sizeClass == .regular, isAccessibilityTextSize: dynamicTypeSize.isAccessibilitySize)
    }

    /// Skip and Sign in on one line, or stacked when the text size leaves no room for both, so
    /// neither breaks inside a word. iPhone and iPad only: the Mac shows them in its control bar.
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
        // The illustrations are drawings of a fixed layout, so at the accessibility sizes they
        // give their room to the words and buttons.
        let showsIllustration = !dynamicTypeSize.isAccessibilitySize
        #if os(iOS)
            return ZStack(alignment: .top) {
                WalkthroughPageContent(
                    page: model.page, cardNamespace: cardNamespace, reduceMotion: reduceMotion,
                    showsIllustration: showsIllustration
                )
                .id(model.page)
                .transition(pageTransition)
            }
            .offset(x: dragOffset)
            .padding(.vertical, spacing(16))
        #else
            // The page applies the transition inside the drawing's card, so the card stays
            // still while the page changes.
            return WalkthroughPageContent(
                page: model.page, cardNamespace: cardNamespace, reduceMotion: reduceMotion,
                showsIllustration: showsIllustration, pageTransition: pageTransition
            )
            .padding(.vertical, spacing(16))
        #endif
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

    #if os(iOS)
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
                        showNextPage()
                    } else if isHorizontal, travel > Self.swipeDistance {
                        showPreviousPage()
                    }
                    withAnimation(reduceMotion ? nil : Motion.spring) { dragOffset = 0 }
                }
        }
    #endif

    private func showNextPage() {
        changePage { model.next() }
    }

    private func showPreviousPage() {
        changePage { model.previous() }
    }

    private func showPage(_ page: WalkthroughPage) {
        changePage { model.show(page) }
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
