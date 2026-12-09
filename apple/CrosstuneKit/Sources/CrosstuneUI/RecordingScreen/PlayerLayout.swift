import CrosstuneDesign
import SwiftUI

/// Every screen where the player is the screen: the header, the waveform area, the readout, the
/// Repeating line, the transport, and the tool row, top to bottom, in one order and spacing.
/// Trim and Split edit the recording itself, so they leave out the Repeating line and the tools
/// that change how it plays.
/// The page scrolls as one when the window is too short for it all. On a phone the tool row
/// stays at the bottom, above the app's tab bar; elsewhere it follows the transport. A waveform
/// in the stage that takes ``View/fillsPlayerStage()`` grows into the height the rest leaves.
struct PlayerLayout<
    HeaderView: View, StageView: View, ReadoutView: View, RepeatingView: View, TransportView: View, ToolsView: View
>: View {
    let header: HeaderView
    let stage: StageView
    let readout: ReadoutView
    let repeating: RepeatingView
    let transport: TransportView
    let tools: ToolsView

    @Environment(\.spacing) private var spacing
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass
        @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif
    @State private var viewportHeight: CGFloat?
    @State private var contentHeight: CGFloat?
    @State private var noticesHeight: CGFloat = 0
    @State private var measuredStageHeight: CGFloat?

    init(
        @ViewBuilder header: () -> HeaderView, @ViewBuilder stage: () -> StageView,
        @ViewBuilder readout: () -> ReadoutView, @ViewBuilder repeating: () -> RepeatingView,
        @ViewBuilder transport: () -> TransportView, @ViewBuilder tools: () -> ToolsView
    ) {
        self.header = header()
        self.stage = stage()
        self.readout = readout()
        self.repeating = repeating()
        self.transport = transport()
        self.tools = tools()
    }

    /// Whether the tool row stays at the bottom of the screen rather than following the transport.
    private var pinsTools: Bool {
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
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: spacing.stackGap) {
                    header
                    stage
                    VStack(spacing: spacing.stackGap) {
                        readout
                        repeating
                        transport
                        if !pinsTools {
                            tools
                                .padding(.top, toolsGap)
                        }
                    }
                    .controlsColumn()
                }
                .padding(pagePadding)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: {
                    contentHeight = $0
                }
                .onPreferenceChange(PlayerNoticesHeight.self) { noticesHeight = $0 }
                .onPreferenceChange(PlayerStageHeight.self) { measuredStageHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                viewportHeight = $0
            }
            .environment(\.playerStageHeight, stageHeight)
            if pinsTools {
                tools
                    .controlsColumn()
                    .padding(.horizontal, 16)
                    .padding(.vertical, spacing.stackGap)
            }
        }
        // The keyboard covers the controls rather than squeezing the waveform, so opening a name
        // field leaves the waveform as it is.
        .ignoresSafeArea(.keyboard)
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

    /// The height the window has beyond everything on the page but its notices, negative when
    /// the page is taller and scrolls. A notice pushes the page down rather than taking the
    /// waveform's height, so the waveform holds still as one comes and goes.
    private var freeHeight: CGFloat? {
        guard let viewportHeight, let contentHeight else { return nil }
        return viewportHeight - (contentHeight - noticesHeight)
    }

    /// The stage waveform's height, between its floor and its cap: its own height and the
    /// window's free height, which trade point for point, so their sum holds still as the
    /// waveform settles and the layout never loops. Held to the floor and cap here, so a resize
    /// past either changes nothing below.
    private var stageHeight: CGFloat? {
        guard let freeHeight, let measuredStageHeight else { return nil }
        let floor = PracticeLayout.waveformFloor(isCompactHeight: isCompactHeight)
        return CGFloat(
            PracticeLayout.waveformHeight(
                spare: Double(freeHeight + measuredStageHeight) - floor, isCompactHeight: isCompactHeight))
    }

    private var isCompactHeight: Bool {
        #if os(iOS)
            verticalSizeClass == .compact
        #else
            false
        #endif
    }
}

extension PlayerLayout where RepeatingView == EmptyView, ToolsView == EmptyView {
    init(
        @ViewBuilder header: () -> HeaderView, @ViewBuilder stage: () -> StageView,
        @ViewBuilder readout: () -> ReadoutView, @ViewBuilder transport: () -> TransportView
    ) {
        self.init(
            header: header, stage: stage, readout: readout, repeating: { EmptyView() }, transport: transport,
            tools: { EmptyView() })
    }
}

extension PlayerLayout where RepeatingView == EmptyView {
    init(
        @ViewBuilder header: () -> HeaderView, @ViewBuilder stage: () -> StageView,
        @ViewBuilder readout: () -> ReadoutView, @ViewBuilder transport: () -> TransportView,
        @ViewBuilder tools: () -> ToolsView
    ) {
        self.init(
            header: header, stage: stage, readout: readout, repeating: { EmptyView() }, transport: transport,
            tools: tools)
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
