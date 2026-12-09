import CrosstuneDesign
import SwiftUI

/// The steps Practice, Trim, and Split move and zoom a waveform by.
enum WaveformSteps {
    /// An arrow press or a VoiceOver adjustment.
    static let nudgeMs: Int64 = 100
    /// A Shift-arrow press.
    static let largeNudgeMs: Int64 = 1000
    /// A zoom button press.
    static let zoomStep = 2.0
}

/// A screen's model whose waveform the zoom control zooms.
@MainActor
protocol ZoomableWaveform: AnyObject {
    var canZoomOut: Bool { get }
    var canZoomIn: Bool { get }
    /// Whether Fit would change what the waveform shows.
    var canFit: Bool { get }
    func zoom(by factor: Double)
    func fit()
}

extension ZoomControl {
    /// The zoom control for `model`, zooming by the shared step.
    @MainActor
    init(_ model: some ZoomableWaveform) {
        self.init(
            canZoomOut: model.canZoomOut, canZoomIn: model.canZoomIn, canFit: model.canFit,
            onZoomOut: { model.zoom(by: 1 / WaveformSteps.zoomStep) }, onFit: model.fit,
            onZoomIn: { model.zoom(by: WaveformSteps.zoomStep) })
    }

    /// The zoom control for `model` around the readouts it zooms, zooming by the shared step.
    @MainActor
    init<Readouts: View>(
        _ model: some ZoomableWaveform, spacing: CGFloat? = nil, @ViewBuilder aroundReadouts: () -> Readouts
    ) {
        self.init(
            canZoomOut: model.canZoomOut, canZoomIn: model.canZoomIn, canFit: model.canFit, spacing: spacing,
            onZoomOut: { model.zoom(by: 1 / WaveformSteps.zoomStep) }, onFit: model.fit,
            onZoomIn: { model.zoom(by: WaveformSteps.zoomStep) }, aroundReadouts: aroundReadouts)
    }
}
