import CrosstuneAnalytics
import CrosstuneAuth
import CrosstuneDesign
import Observation
import SwiftUI

/// The first screen with no one signed in: a carousel of what Crosstune does over Start, which
/// opens the app with no account, and a way in for anyone who has one. A narrow or short window
/// takes one column, Start at the bottom; a wide one splits, carousel left and Start right, as
/// the Mac window does under a window bar with no title.
public struct WelcomeView: View {
    private let notice: String?

    @Environment(\.analytics) private var analytics
    @Environment(AccountSession.self) private var session: AccountSession?

    /// `notice` shows above Start and is announced to VoiceOver.
    public init(notice: String?) {
        self.notice = notice
    }

    public var body: some View {
        WelcomeContent(analytics: analytics, notice: notice) { [session] in session?.start() }
            .screenView(.welcome)
    }
}

/// Which slide shows, and what each of the welcome screen's controls opens.
@MainActor
@Observable
final class WelcomeModel {
    var carousel = WelcomeCarousel()
    /// The shown slide, writable so a swipe moves the carousel.
    var currentSlide: WelcomeSlide {
        get { carousel.current }
        set { carousel.show(newValue) }
    }
    /// Clerk's flow, while it is open over the screen.
    var authMode: AuthMode?

    private let analytics: AnalyticsClient
    private let startWithoutAccount: () -> Void

    /// - Parameter start: Opens the app with no account.
    init(analytics: AnalyticsClient, start: @escaping () -> Void) {
        self.analytics = analytics
        self.startWithoutAccount = start
    }

    /// Reports that the welcome screen offered an account, once for each time it appears.
    func reportOfferShown() {
        analytics.send(.accountOfferShown(place: .welcome))
    }

    /// Opens the app with no account. The session's change of phase replaces this screen.
    func start() {
        analytics.send(.accountOfferAnswered(place: .welcome, answer: .notNow))
        startWithoutAccount()
    }

    func signIn() {
        authMode = .signIn
    }
}

private struct WelcomeContent: View {
    @State private var model: WelcomeModel
    /// The notice the app hands in, such as an account just deleted.
    let notice: String?

    /// Builds the model here rather than on appear, so the first frame draws the screen.
    init(analytics: AnalyticsClient, notice: String?, start: @escaping () -> Void) {
        _model = State(initialValue: WelcomeModel(analytics: analytics, start: start))
        self.notice = notice
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.spacing) private var spacing
    /// How far below its pane's top the carousel starts, which the account pane matches so both
    /// panes start at one height.
    @State private var slidesTop: CGFloat = 0
    #if os(macOS)
        @FocusState private var carouselFocused: Bool
    #else
        /// The phone column's lockup height, and the height of everything under it but the
        /// stage, which together leave the stage its height. Unmeasured, the stage draws at its
        /// least.
        @State private var columnLockupHeight: CGFloat = 0
        @State private var columnBlockRest: CGFloat = .infinity
    #endif

    var body: some View {
        layout
            .onAppear { model.reportOfferShown() }
            .sheet(item: $model.authMode) { mode in
                SignInSheet(mode: mode)
            }
            #if DEBUG
                .opensForSample(.signIn) { model.signIn() }
            #endif
    }

    private var showsPicture: Bool { WelcomeLayout.showsPicture(dynamicTypeSize) }

    @ViewBuilder private var layout: some View {
        #if os(macOS)
            HStack(spacing: 0) {
                macCarousel
                    // The window narrows no further than the smallest drawing and its margins.
                    .frame(minWidth: 22.4 * WelcomeLayout.macMinimumUnit + 2 * 24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background { Palette.pageBackground.ignoresSafeArea() }
                Rectangle()
                    .fill(Palette.border)
                    .frame(width: 1)
                    .ignoresSafeArea()
                FillingScroll {
                    macAccount
                        .frame(maxWidth: Self.macAccountWidth, alignment: .leading)
                        .padding(.horizontal, Self.macMargin)
                        .padding(.top, max(slidesTop, Self.macMargin))
                        .padding(.bottom, Self.macMargin)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
                .frame(minWidth: 320, maxWidth: .infinity)
                .background { Palette.pageBackground.ignoresSafeArea() }
            }
            .toolbar(removing: .title)
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        #else
            GeometryReader { window in
                if WelcomeLayout.splits(window.size) {
                    split
                } else {
                    column(window.size)
                }
            }
        #endif
    }

    #if os(macOS)
        /// The height the headline and the controls under it keep clear of the drawing.
        private static let macReserved: CGFloat = 260
        /// The account column's reading width, wide enough that its buttons fill it.
        private static let macAccountWidth: CGFloat = 380
        private static let macMargin: CGFloat = 40

        /// The slide, then the arrows either side of the dots. The arrow keys page it too. Scrolls
        /// when the window is too short for the smallest drawing and its headline.
        private var macCarousel: some View {
            GeometryReader { pane in
                let unit = WelcomeLayout.pictureUnit(
                    pane: pane.size, reserved: Self.macReserved, minimum: WelcomeLayout.macMinimumUnit)
                ScrollView {
                    macSlides(unit: unit)
                        .onGeometryChange(for: CGFloat.self) {
                            $0.frame(in: .named(WelcomeLayout.slidesSpace)).minY
                        } action: {
                            slidesTop = $0
                        }
                        .frame(maxWidth: .infinity, minHeight: pane.size.height)
                        .coordinateSpace(.named(WelcomeLayout.slidesSpace))
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            // The pane takes the keys with no ring of its own; the dots draw the ring.
            .keySurface($carouselFocused)
            .onKeyPress(.leftArrow) {
                model.carousel.previous()
                return .handled
            }
            .onKeyPress(.rightArrow) {
                model.carousel.next()
                return .handled
            }
            .onAppear { carouselFocused = true }
            // Focus goes back to the carousel when a sheet closes, so the arrow keys still page it.
            .onChange(of: model.authMode) { if model.authMode == nil { carouselFocused = true } }
        }

        private func macSlides(unit: CGFloat) -> some View {
            VStack(spacing: 20) {
                ZStack(alignment: .topLeading) {
                    // Every slide laid out unseen, so the block takes the tallest headline's
                    // height and the controls never move between slides.
                    ForEach(WelcomeSlide.allCases) { slide in
                        SlidePage(slide: slide, showsPicture: showsPicture, unit: unit).hidden()
                    }
                    SlidePage(slide: model.carousel.current, showsPicture: showsPicture, unit: unit)
                        .id(model.carousel.current)
                        .transition(.opacity)
                }
                .macAnimation(MacMotion.state, value: model.carousel.current)
                HStack(spacing: 8) {
                    let current = model.carousel.current
                    arrow(WelcomeCopy.previousSlide, symbol: "chevron.left", shows: current != .intro) {
                        model.carousel.previous()
                    }
                    // The ring hugs the dots the arrow keys move, so a hidden end arrow never
                    // leaves an empty side inside it.
                    CarouselDots(current: current) { model.carousel.show($0) }
                        .padding(2)
                        .macFocusRing(carouselFocused, cornerRadius: MacButtonStyle.radius)
                    arrow(
                        WelcomeCopy.nextSlide, symbol: "chevron.right",
                        shows: current != WelcomeSlide.allCases.last
                    ) {
                        model.carousel.next()
                    }
                }
            }
            .frame(width: 22.4 * unit)
        }

        /// An arrow that keeps its place at the end it cannot pass, so the dots never shift.
        private func arrow(
            _ label: String, symbol: String, shows: Bool, action: @escaping () -> Void
        ) -> some View {
            Button {
                action()
                // An arrow that reaches its end turns off, which would drop keyboard focus.
                carouselFocused = true
            } label: {
                Label(label, systemImage: symbol)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.icon)
            .help(label)
            .opacity(shows ? 1 : 0)
            .disabled(!shows)
            .accessibilityHidden(!shows)
        }

        /// The lockup, any notice, Start, why no account is needed, then the way in for
        /// anyone with an account.
        private var macAccount: some View {
            VStack(alignment: .leading, spacing: 0) {
                Lockup()
                if let notice {
                    noticeText(notice)
                        .font(MacStyle.body.weight(.semibold))
                        .foregroundStyle(Palette.textPrimary)
                        .padding(.top, 24)
                }
                Button(WelcomeCopy.start) { model.start() }
                    .buttonStyle(.filled)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    .padding(.top, 24)
                Text(WelcomeCopy.noAccountNeeded)
                    .font(MacStyle.body)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
                Button(WelcomeCopy.alreadyHaveAccount) { model.signIn() }
                    .buttonStyle(.mac(.plain))
                    .padding(.top, 16)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    #else
        private static let margin: CGFloat = 24
        /// The height the headline and the dots under it keep clear of the drawing.
        private static let paneReserved: CGFloat = 220

        private static let columnMaxWidth: CGFloat = 480

        /// One column, the account at the bottom in thumb reach. The stage takes the height the
        /// rest leaves, so a tall phone's spare height goes to the drawing; what the stage cannot
        /// take goes under the lockup.
        private func column(_ window: CGSize) -> some View {
            let unit = WelcomeLayout.columnUnit(
                width: min(window.width - 2 * Self.margin, Self.columnMaxWidth),
                height: window.height - 2 * spacing(16),
                rest: columnLockupHeight + spacing(16) + columnBlockRest)
            let stageHeight = showsPicture ? 17 * unit : 0
            return FillingScroll {
                VStack(alignment: .leading, spacing: 0) {
                    Lockup()
                        .onGeometryChange(for: CGFloat.self) {
                            $0.size.height
                        } action: {
                            columnLockupHeight = $0
                        }
                    Spacer(minLength: spacing(16))
                    VStack(alignment: .leading, spacing: 0) {
                        phoneCarousel(unit: unit)
                        CarouselDots(current: model.carousel.current) { model.carousel.show($0) }
                            .frame(maxWidth: .infinity)
                        Spacer(minLength: spacing(16))
                            .frame(maxHeight: spacing(24))
                        account
                    }
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.height
                    } action: {
                        columnBlockRest = $0 - stageHeight
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
                .frame(maxWidth: Self.columnMaxWidth)
                .padding(.horizontal, Self.margin)
                .padding(.vertical, spacing(16))
                .frame(maxWidth: .infinity)
            }
        }

        /// The Mac's two panes: the carousel, its drawing scaled to the pane, and the
        /// account beside it.
        private var split: some View {
            HStack(spacing: 0) {
                paneCarousel
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background { Palette.pageBackground.ignoresSafeArea() }
                Rectangle()
                    .fill(Palette.border)
                    .frame(width: 1)
                    .ignoresSafeArea()
                FillingScroll {
                    VStack(alignment: .leading, spacing: spacing(24)) {
                        Lockup()
                        account
                    }
                    .frame(maxWidth: 400)
                    .padding(.horizontal, Self.margin)
                    .padding(.top, max(slidesTop, spacing(24)))
                    .padding(.bottom, spacing(24))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
                .frame(maxWidth: .infinity)
            }
        }

        /// The slides paged across the whole pane, each centered at the drawing's width, over the
        /// dots. Scrolls when the pane is too short for the smallest drawing and its headline.
        private var paneCarousel: some View {
            GeometryReader { pane in
                let unit = WelcomeLayout.pictureUnit(
                    pane: pane.size, reserved: Self.paneReserved, minimum: WelcomeLayout.phoneUnit)
                ScrollView {
                    VStack(spacing: spacing(16)) {
                        ZStack(alignment: .topLeading) {
                            ForEach(WelcomeSlide.allCases) { slide in
                                SlidePage(slide: slide, showsPicture: showsPicture, unit: unit).hidden()
                            }
                        }
                        .frame(width: 22.4 * unit)
                        .frame(maxWidth: .infinity)
                        .overlay {
                            TabView(selection: $model.currentSlide) {
                                ForEach(WelcomeSlide.allCases) { slide in
                                    SlidePage(slide: slide, showsPicture: showsPicture, unit: unit)
                                        .frame(width: 22.4 * unit)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                                        .tag(slide)
                                }
                            }
                            .tabViewStyle(.page(indexDisplayMode: .never))
                        }
                        CarouselDots(current: model.carousel.current) { model.carousel.show($0) }
                    }
                    .onGeometryChange(for: CGFloat.self) {
                        $0.frame(in: .named(WelcomeLayout.slidesSpace)).minY
                    } action: {
                        slidesTop = $0
                    }
                    .padding(.vertical, spacing(24))
                    .frame(maxWidth: .infinity, minHeight: pane.size.height)
                    .coordinateSpace(.named(WelcomeLayout.slidesSpace))
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }

        /// A paged carousel the width of the screen, sized by its tallest slide so the account
        /// under it never moves.
        private func phoneCarousel(unit: CGFloat) -> some View {
            ZStack(alignment: .topLeading) {
                ForEach(WelcomeSlide.allCases) { slide in
                    SlidePage(slide: slide, showsPicture: showsPicture, unit: unit).hidden()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay {
                TabView(selection: $model.currentSlide) {
                    ForEach(WelcomeSlide.allCases) { slide in
                        SlidePage(slide: slide, showsPicture: showsPicture, unit: unit)
                            .padding(.horizontal, Self.margin)
                            .frame(maxHeight: .infinity, alignment: .top)
                            .tag(slide)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                // Pages swipe across the whole screen rather than the column's margins.
                .padding(.horizontal, -Self.margin)
            }
        }

        /// Any notice, Start, why no account is needed, and the way in for anyone with an
        /// account, on the lockup's leading edge.
        private var account: some View {
            VStack(alignment: .leading, spacing: spacing.stackGap) {
                if let notice {
                    noticeText(notice)
                        .font(.subheadline.weight(.semibold))
                }
                Button(WelcomeCopy.start) { model.start() }
                    .buttonStyle(.filled)
                    .controlSize(.large)
                Text(WelcomeCopy.noAccountNeeded)
                    .font(.subheadline)
                    .foregroundStyle(.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                // The link keeps a full target's height, which the slides above are sized and
                // placed around.
                Button(WelcomeCopy.alreadyHaveAccount) { model.signIn() }
                    .buttonStyle(.text)
                    .multilineTextAlignment(.center)
                    .frame(minHeight: minimumTapTarget)
                    .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    #endif

    private func noticeText(_ text: String) -> some View {
        Text(text)
            .fixedSize(horizontal: false, vertical: true)
            .announced(text)
    }
}

extension View {
    /// Announces `text` to VoiceOver when it appears or changes. Nothing on the welcome screen
    /// takes first-responder focus, so VoiceOver would not reach a notice on its own the way a
    /// sighted reader does.
    fileprivate func announced(_ text: String) -> some View {
        onChange(of: text, initial: true) { AccessibilityNotification.Announcement(text).post() }
    }
}

/// One slide: its drawing over its headline, announced with its place in the carousel. The
/// drawing gives way at the accessibility text sizes and the headline still pages.
private struct SlidePage: View {
    let slide: WelcomeSlide
    let showsPicture: Bool
    let unit: CGFloat

    @Environment(\.spacing) private var spacing

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsPicture {
                // Every drawing on one stage the slide's width, so the drawings read as a set.
                art(unit: unit * WelcomeLayout.stageContentShare)
                    .frame(maxWidth: .infinity)
                    .frame(height: 17 * unit)
                    .background(Palette.surface, in: .rect(cornerRadius: unit))
                    .padding(.bottom, spacing(20))
            }
            Text(slide.headline(for: WelcomeDevice.current))
                #if os(macOS)
                    .font(MacStyle.columnTitle)
                    .tracking(MacStyle.columnTitleTracking)
                    .foregroundStyle(Palette.textPrimary)
                #else
                    .font(.title2.bold())
                #endif
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
        // Without the drawing the stack is only as wide as the headline, which a page would center.
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityValue(WelcomeCopy.slidePosition(slide))
    }

    @ViewBuilder private func art(unit: CGFloat) -> some View {
        switch slide {
        case .intro: WelcomeIllustration(unit: unit)
        case .catalog: CatalogSlideArt(unit: unit)
        case .record: RecordSlideArt(unit: unit)
        case .practice: PracticeSlideArt(unit: unit)
        case .listen: ListenSlideArt(unit: unit)
        case .tuner: TunerSlideArt(unit: unit)
        }
    }
}

/// A dot per slide, each a button that shows its slide. The current one is wider as well as
/// darker, so it never reads by color alone.
private struct CarouselDots: View {
    let current: WelcomeSlide
    let show: (WelcomeSlide) -> Void

    #if os(macOS)
        private static let target: CGFloat = 20
    #else
        private static let target: CGFloat = PageStyle.minTarget
    #endif

    var body: some View {
        HStack(spacing: 0) {
            ForEach(WelcomeSlide.allCases) { slide in
                let isCurrent = slide == current
                Button {
                    show(slide)
                } label: {
                    Capsule()
                        .fill(isCurrent ? Palette.textPrimary : Palette.textSecondary)
                        .frame(width: isCurrent ? 18 : 8, height: 8)
                        .frame(width: Self.target, height: Self.target)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(WelcomeCopy.dotLabel(slide))
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
            }
        }
    }
}

/// Scrolls its content when it runs taller than the space, and otherwise stretches it to the
/// full height, so a spacer inside can push the account to the bottom.
private struct FillingScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                content
                    .frame(minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .pageBackground()
        }
    }
}

#Preview("Welcome") {
    WelcomeView(notice: nil)
}

#Preview("Welcome, account deleted") {
    WelcomeView(notice: DeletedNotice.text)
}
