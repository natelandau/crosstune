import CrosstuneDesign
import SwiftUI

/// How the recording screen sizes its waveform. The waveform takes the height the screen has left
/// over the controls, up to ``waveformCap``, and the page below it keeps the rest. Below its floor
/// the waveform stops shrinking and the whole page scrolls instead.
enum PracticeLayout {
    /// The least height the waveform keeps, in points. A phone on its side has little height,
    /// so its floor is lower.
    static func waveformFloor(isCompactHeight: Bool) -> Double {
        isCompactHeight ? 64 : 140
    }

    /// The most height the waveform and its time ruler take together, in points. Matches the
    /// desktop web waveform's height; a taller window leaves the extra to the page around it.
    static let waveformCap: Double = 160

    /// The waveform's height given the height the window has beyond the page's other content and
    /// the waveform's floor: the floor plus that spare height, never past the cap.
    static func waveformHeight(spare: Double?, isCompactHeight: Bool) -> Double {
        let floor = waveformFloor(isCompactHeight: isCompactHeight)
        return min(max(floor, waveformCap), floor + max(0, spare ?? 0))
    }

    /// How a player page's stage fits the window: the waveform's height, the empty room under
    /// the stage's controls, and the height left over.
    struct StageFit: Equatable {
        let waveformHeight: Double
        /// Room under a stand-in stage's controls, making up what it is shorter than the main
        /// stage, so the transport stays put. Always 0 for the main stage.
        let gapHeight: Double
        /// The window's height beyond the main stage's page, negative when that page scrolls.
        let freeHeight: Double
    }

    /// Fits a stage to a window `viewportHeight` tall, given `otherHeight`, the page's height
    /// without the waveform and its notices. A stage that stands in for the page's main one, as
    /// loop mode does for Listen, passes the main stage's `mainOtherHeight`: it then ends where
    /// the main stage's page ends, so the transport and the tool row never move, unless its
    /// waveform would have to pass its floor or cap to do so.
    static func stageFit(
        viewportHeight: Double, otherHeight: Double, mainOtherHeight: Double?, isCompactHeight: Bool
    ) -> StageFit {
        let floor = waveformFloor(isCompactHeight: isCompactHeight)
        func waveform(room: Double, other: Double) -> Double {
            waveformHeight(spare: room - other - floor, isCompactHeight: isCompactHeight)
        }
        guard let mainOtherHeight else {
            let height = waveform(room: viewportHeight, other: otherHeight)
            return StageFit(
                waveformHeight: height, gapHeight: 0, freeHeight: viewportHeight - otherHeight - height)
        }
        let mainPage = mainOtherHeight + waveform(room: viewportHeight, other: mainOtherHeight)
        let height = waveform(room: mainPage, other: otherHeight)
        return StageFit(
            waveformHeight: height, gapHeight: max(0, mainPage - otherHeight - height),
            freeHeight: viewportHeight - mainPage)
    }

    /// The parts of a window's layout that decide the main stage's page height: its width, which
    /// sets how the controls wrap, whether it is short, and whether the tool row sits at the
    /// bottom of the screen rather than in the page.
    struct PlayerWindowLayout: Equatable {
        let width: Double
        let isCompactHeight: Bool
        let pinsTools: Bool
    }

    /// The main stage's page height without its waveform and notices, and the layout it was
    /// measured in.
    struct MainStageMeasurement: Equatable {
        let otherHeight: Double
        let layout: PlayerWindowLayout
    }

    /// Fits a stand-in stage, as loop mode is for Listen, to the main stage's last
    /// `mainStage` measurement, so the transport and the tool row stay where the main stage
    /// left them. `layout` gives the window's layout under a fit. A measurement from another
    /// layout, as after a rotation or a resize, would misplace them, so the stage then takes
    /// its own fit until the main stage shows again.
    static func stageFit(
        viewportHeight: Double, otherHeight: Double, mainStage: MainStageMeasurement?, isCompactHeight: Bool,
        layout: (StageFit) -> PlayerWindowLayout?
    ) -> StageFit {
        let ownFit = stageFit(
            viewportHeight: viewportHeight, otherHeight: otherHeight, mainOtherHeight: nil,
            isCompactHeight: isCompactHeight)
        guard let mainStage else { return ownFit }
        let heldFit = stageFit(
            viewportHeight: viewportHeight, otherHeight: otherHeight, mainOtherHeight: mainStage.otherHeight,
            isCompactHeight: isCompactHeight)
        // Where the tool row sits hangs on the fit, so the layout to match is the held fit's.
        return layout(heldFit) == mainStage.layout ? heldFit : ownFit
    }

    /// The least side of a control's press target: a fingertip on iOS, a pointer on the Mac.
    #if os(macOS)
        static let target: CGFloat = 28
    #else
        static let target = minimumTapTarget
    #endif

    /// The widest a player screen's controls grow, at the default text size. Matches the web's
    /// rem-based cap, so it grows with the text.
    static let controlsMaxWidth: CGFloat = 576
}

/// Holds a group of controls to ``PracticeLayout/controlsMaxWidth``, scaled with the text size
/// and centered, so on a wide window they stay near what they act on while a waveform above them
/// takes the full width. A phone on its side keeps the full width: its height is scarce, and
/// narrower controls wrap taller.
private struct ControlsColumn: ViewModifier {
    @ScaledMetric(relativeTo: .body) private var maxWidth = PracticeLayout.controlsMaxWidth
    #if os(iOS)
        @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif

    private var cap: CGFloat {
        #if os(iOS)
            if verticalSizeClass == .compact { return .infinity }
        #endif
        return maxWidth
    }

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: cap)
            .frame(maxWidth: .infinity)
    }
}

extension View {
    /// Holds a group of controls in the centered controls column.
    func controlsColumn() -> some View {
        modifier(ControlsColumn())
    }
}
