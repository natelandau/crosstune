import CrosstuneDesign
import SwiftUI

/// Every screen where the player is the screen: the header, the waveform area, the readout, the
/// transport, and the tool row, top to bottom, in one order and spacing. Trim and Split edit the
/// recording itself, so they leave out the tools that change how it plays.
/// The page scrolls as one when the window is too short for it all. Inside a page's own scroll,
/// given as ``View/playerViewport(height:)``, it takes only the height its content needs and
/// leaves the scrolling to the page. On a phone the tool row
/// stays at the bottom, above the app's tab bar; elsewhere it follows the transport. A waveform
/// in the stage that takes ``View/fillsPlayerStage()`` grows into the height the rest leaves.
/// A stage that stands in for the page's main one keeps the transport and the tool row where the
/// main stage left them.
struct PlayerLayout<
    HeaderView: View, StageView: View, ReadoutView: View, TransportView: View, ToolsView: View
>: View {
    let header: HeaderView
    let stage: StageView
    let readout: ReadoutView
    let transport: TransportView
    let tools: ToolsView
    /// Whether the stage stands in for the page's main one, as loop mode does for Listen.
    let replacesMainStage: Bool

    @Environment(\.spacing) private var spacing
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass
        @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif
    @Environment(\.playerViewportHeight) private var outerViewportHeight
    @State private var viewportHeight: CGFloat?
    /// The page's height, and on iOS its width, which only a stand-in stage's held fit reads.
    /// The Mac never holds a fit, so a resize there writes only a changed height.
    @State private var contentSize: CGSize?
    @State private var noticesHeight: CGFloat = 0
    @State private var measuredStageHeight: CGFloat?
    @State private var measuredGapHeight: CGFloat = 0
    /// The main stage's page height without its waveform and notices, and the layout it was
    /// measured in, kept while a stand-in stage shows.
    @State private var mainStageMeasurement: PracticeLayout.MainStageMeasurement?

    init(
        replacesMainStage: Bool = false, @ViewBuilder header: () -> HeaderView, @ViewBuilder stage: () -> StageView,
        @ViewBuilder readout: () -> ReadoutView, @ViewBuilder transport: () -> TransportView,
        @ViewBuilder tools: () -> ToolsView
    ) {
        self.header = header()
        self.stage = stage()
        self.readout = readout()
        self.transport = transport()
        self.tools = tools()
        self.replacesMainStage = replacesMainStage
    }

    /// Whether the tool row stays at the bottom of the screen rather than following the transport.
    private func pinsTools(freeHeight: CGFloat?) -> Bool {
        #if os(iOS)
            Self.pinsTools(
                compactWidth: horizontalSizeClass == .compact,
                compactHeight: verticalSizeClass == .compact, freeHeight: freeHeight)
        #else
            false
        #endif
    }

    /// Whether the tool row stays at the bottom of a phone's screen. Held sideways, a page too
    /// tall for the screen scrolls the row with it: pinned, the row would leave too little height
    /// to scroll to the transport. Moving the row in or out changes the page and the room it has
    /// by the same height, so the choice holds still.
    static func pinsTools(compactWidth: Bool, compactHeight: Bool, freeHeight: CGFloat?) -> Bool {
        guard compactWidth else { return false }
        return !(compactHeight && (freeHeight ?? 0) < 0)
    }

    var body: some View {
        // Fitted once per body: every part below reads this one fit.
        let fit = stageFit
        let toolsPinned = pinsTools(freeHeight: fit.map { CGFloat($0.freeHeight) })
        VStack(spacing: 0) {
            if outerViewportHeight != nil {
                content(fit: fit, pinsTools: toolsPinned)
            } else {
                ScrollView {
                    content(fit: fit, pinsTools: toolsPinned)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: {
                    viewportHeight = $0
                }
            }
            if toolsPinned {
                tools
                    .controlsColumn()
                    .padding(.horizontal, 16)
                    .padding(.vertical, spacing.stackGap)
            }
        }
        .environment(\.playerStageHeight, fit.map { CGFloat($0.waveformHeight) })
        // The keyboard covers the controls rather than squeezing the waveform, so opening a name
        // field leaves the waveform as it is.
        .ignoresSafeArea(.keyboard)
    }

    private func content(fit: PracticeLayout.StageFit?, pinsTools: Bool) -> some View {
        // Room above the transport that keeps it where the main stage left it.
        let gapHeight = CGFloat(fit?.gapHeight ?? 0)
        return VStack(spacing: spacing.stackGap) {
            header
            stage
            VStack(spacing: spacing.stackGap) {
                readout
                transport
                    .padding(.top, gapHeight)
                    .background(alignment: .top) {
                        Color.clear
                            .frame(height: gapHeight)
                            .onGeometryChange(for: CGFloat.self) {
                                $0.size.height
                            } action: {
                                measuredGapHeight = $0
                            }
                    }
                if !pinsTools {
                    tools
                        .padding(.top, toolsGap)
                }
            }
            .controlsColumn()
        }
        .padding(pagePadding)
        .onGeometryChange(for: CGSize.self) {
            #if os(iOS)
                $0.size
            #else
                CGSize(width: 0, height: $0.size.height)
            #endif
        } action: {
            contentSize = $0
        }
        .onPreferenceChange(PlayerNoticesHeight.self) { noticesHeight = $0 }
        .onPreferenceChange(PlayerStageHeight.self) { measuredStageHeight = $0 }
        .onChange(of: mainStageMeasurement(fit), initial: true) { _, measurement in
            if let measurement { mainStageMeasurement = measurement }
        }
    }

    /// The room above the tool row, beyond the column's own gap. On the Mac a wider gap sets the
    /// tools apart from the transport while both stay one centered group.
    private var toolsGap: CGFloat {
        #if os(macOS)
            MacStyle.sectionGap
        #else
            spacing.stackGap
        #endif
    }

    private var pagePadding: EdgeInsets {
        #if os(macOS)
            EdgeInsets(
                top: MacStyle.headingGap, leading: MacStyle.pageMargin, bottom: MacStyle.pageMargin,
                trailing: MacStyle.pageMargin)
        #else
            EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16)
        #endif
    }

    /// The page's height without its waveform, its notices, and the gap under a stand-in
    /// stage's controls; nil until the layout is measured.
    private var otherHeight: CGFloat? {
        guard let contentSize, let measuredStageHeight else { return nil }
        return contentSize.height - noticesHeight - measuredStageHeight - measuredGapHeight
    }

    /// The layout of the window a page height is measured in, given the height left over.
    private func windowLayout(freeHeight: Double) -> PracticeLayout.PlayerWindowLayout? {
        guard let contentSize else { return nil }
        return PracticeLayout.PlayerWindowLayout(
            width: Double(contentSize.width), isCompactHeight: isCompactHeight,
            pinsTools: pinsTools(freeHeight: CGFloat(freeHeight)))
    }

    /// The main stage's page height and its layout as measured under `fit`; nil while a stand-in
    /// stage shows or the layout is not yet measured.
    private func mainStageMeasurement(_ fit: PracticeLayout.StageFit?) -> PracticeLayout.MainStageMeasurement? {
        guard !replacesMainStage, let otherHeight, let fit, let layout = windowLayout(freeHeight: fit.freeHeight)
        else { return nil }
        return PracticeLayout.MainStageMeasurement(otherHeight: Double(otherHeight), layout: layout)
    }

    /// The stage waveform's height and the room around the page. The waveform's own height and
    /// the window's free height trade point for point, so their sum holds still as the waveform
    /// settles and the layout never loops. A notice pushes the page down rather than taking the
    /// waveform's height, so the waveform holds still as one comes and goes.
    private var stageFit: PracticeLayout.StageFit? {
        guard let viewportHeight = outerViewportHeight ?? viewportHeight, let otherHeight else { return nil }
        return PracticeLayout.stageFit(
            viewportHeight: Double(viewportHeight), otherHeight: Double(otherHeight),
            mainStage: replacesMainStage ? mainStageMeasurement : nil, isCompactHeight: isCompactHeight
        ) { windowLayout(freeHeight: $0.freeHeight) }
    }

    private var isCompactHeight: Bool {
        #if os(iOS)
            verticalSizeClass == .compact
        #else
            false
        #endif
    }
}

extension PlayerLayout where ToolsView == EmptyView {
    init(
        @ViewBuilder header: () -> HeaderView, @ViewBuilder stage: () -> StageView,
        @ViewBuilder readout: () -> ReadoutView, @ViewBuilder transport: () -> TransportView
    ) {
        self.init(header: header, stage: stage, readout: readout, transport: transport, tools: { EmptyView() })
    }
}

/// The height of a player's notices and the gap under them, which the stage's waveform never
/// gives up its height to.
struct PlayerNoticesHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value += nextValue()
    }
}

/// Reports a notice's height and the gap under it as ``PlayerNoticesHeight``.
private struct PlayerNoticeHeightReport: ViewModifier {
    @Environment(\.spacing) private var spacing

    func body(content: Content) -> some View {
        content.background {
            GeometryReader { proxy in
                Color.clear.preference(key: PlayerNoticesHeight.self, value: proxy.size.height + spacing.stackGap)
            }
        }
    }
}

extension View {
    /// Marks this as a notice over the player, which pushes the page down as it comes and goes
    /// rather than taking the height of the stage's waveform.
    func playerNotice() -> some View {
        modifier(PlayerNoticeHeightReport())
    }
}

/// The height of the waveform that takes ``View/fillsPlayerStage()``.
private struct PlayerStageHeight: PreferenceKey {
    static let defaultValue: CGFloat? = nil

    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        value = nextValue() ?? value
    }
}

extension EnvironmentValues {
    /// The height of a ``PlayerLayout``'s stage waveform; nil until the layout is measured.
    @Entry var playerStageHeight: CGFloat?
    /// The visible height of the page scroll a ``PlayerLayout`` sits in; nil when the layout
    /// scrolls on its own.
    @Entry var playerViewportHeight: CGFloat?
}

extension View {
    /// Sets a player in a page's own scroll, `height` tall on screen: the player takes only the
    /// height its content needs, and its waveform grows into what `height` leaves, so whatever
    /// follows on the page starts right under the player's controls.
    func playerViewport(height: CGFloat) -> some View {
        environment(\.playerViewportHeight, height)
    }
}

/// Sizes a player's main waveform to the height the rest of the page leaves, between the
/// waveform's floor and its cap. Below its floor it stops shrinking and the page scrolls instead.
private struct PlayerStageFill: ViewModifier {
    @Environment(\.playerStageHeight) private var height
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    func body(content: Content) -> some View {
        content
            .frame(
                height: height
                    ?? PracticeLayout.waveformHeight(spare: nil, isCompactHeight: verticalSizeClass == .compact)
            )
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(key: PlayerStageHeight.self, value: proxy.size.height)
                }
            }
    }
}

extension View {
    /// Makes this the player's main waveform, which takes the height the rest of the page leaves.
    func fillsPlayerStage() -> some View {
        modifier(PlayerStageFill())
    }
}
