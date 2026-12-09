import CrosstuneDesign
import SwiftUI

/// The whole trimmed recording, a band beneath it for each of its source's stretches, a line at
/// each cut, the playhead, and a box around the stretch the zoomed waveform shows. A tap moves
/// the playhead there and a drag carries it along, over `header` too. Touch and pointer only:
/// the zoomed waveform's own adjustable value is the way to the same places otherwise. Until the
/// recording's length is known, a plain timeline bar shows instead.
struct OverviewStrip<Source: OverviewSource, Header: View>: View {
    /// Practice's loops, or Split's pieces.
    enum Style {
        case practice
        case split
    }

    let source: Source
    let peaks: ShownPeaks?
    let style: Style
    let header: Header

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var width: Double = 0

    private static var bandHeight: CGFloat { 6 }

    init(source: Source, peaks: ShownPeaks?, style: Style = .practice, @ContentBuilder header: () -> Header) {
        self.source = source
        self.peaks = peaks
        self.style = style
        self.header = header()
    }

    private var waveHeight: CGFloat { style == .practice ? 24 : 40 }

    var body: some View {
        VStack(spacing: 2) {
            header
            // A momentum scroll's playhead comes from the clock, so the strip follows it frame by frame.
            TimelineView(.animation(paused: !source.overviewAnimates)) { _ in
                VStack(spacing: 0) {
                    waveform
                        .frame(height: waveHeight)
                    Canvas { context, size in
                        drawBands(in: &context, size: size)
                    }
                }
                .overlay {
                    if let view = source.overviewZoomedView, source.overviewLengthMs > 0 {
                        Canvas { context, size in
                            drawZoomBox(
                                in: &context, from: x(view.startMs, size.width), to: x(view.endMs, size.width),
                                width: size.width)
                        }
                    }
                }
            }
            .frame(height: waveHeight + Self.bandHeight + 2)
        }
        .contentShape(.rect)
        .onGeometryChange(for: Double.self) {
            Double($0.size.width)
        } action: {
            width = $0
        }
        .jumpScrub(width: CGFloat(width), isEnabled: isEnabled) { source.overviewSeek(toFraction: $0) }
        .accessibilityHidden(true)
    }

    private var waveform: some View {
        let length = source.overviewLengthMs
        #if os(macOS)
            let played = style == .practice ? Wave.played : Wave.unplayed
            let unplayed = Wave.unplayed
        #else
            let played = Wave.quiet
            let unplayed = Wave.quiet
        #endif
        return WaveformView(
            size: .strip, peaks: length > 0 ? peaks : nil, position: .milliseconds(source.overviewPlayheadMs),
            duration: .milliseconds(length), played: played, unplayed: unplayed,
            cutsMs: source.overviewCutsMs.map(Double.init)
        )
    }

    /// The x of `trimmedMs` across `width`.
    private func x(_ trimmedMs: Double, _ width: CGFloat) -> CGFloat {
        CGFloat(trimmedMs / Double(source.overviewLengthMs)) * width
    }

    /// Each stretch's band under the waveform, crossed by the cut lines.
    private func drawBands(in context: inout GraphicsContext, size: CGSize) {
        guard source.overviewLengthMs > 0 else { return }
        for band in source.overviewBands {
            let x0 = x(Double(band.startMs), size.width)
            let rect = CGRect(
                x: x0, y: size.height - Self.bandHeight, width: max(2, x(Double(band.endMs), size.width) - x0),
                height: Self.bandHeight)
            // A piece's band meets the next; a loop's stands apart.
            let path = style == .practice ? Path(roundedRect: rect, cornerRadius: Self.bandHeight / 2) : Path(rect)
            context.fill(
                path, with: .color(Palette.loopOverview(band.color, scheme: colorScheme, selected: band.selected)))
        }
        // The waveform's cut lines carry on across the bands, with no gap, which would erase them.
        for cut in source.overviewCutsMs {
            let cutX = x(Double(cut), size.width)
            context.fill(Path(CGRect(x: cutX - 1, y: 0, width: 2, height: size.height)), with: .style(.textPrimary))
        }
    }

    private func drawZoomBox(in context: inout GraphicsContext, from: CGFloat, to: CGFloat, width: CGFloat) {
        switch style {
        case .practice:
            let box = CGRect(x: from, y: 1, width: to - from, height: waveHeight - 2)
            #if os(macOS)
                let frame = Path(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 4)
                context.fill(frame, with: .color(Palette.tint(colorScheme)))
                context.stroke(frame, with: .color(Palette.accent), lineWidth: 1)
            #else
                context.stroke(Path(roundedRect: box, cornerRadius: 4), with: .color(Palette.accent), lineWidth: 2)
            #endif
        case .split:
            let from = max(0, from)
            let to = min(width, to)
            guard to > from else { return }
            context.stroke(
                Path(roundedRect: CGRect(x: from, y: 1, width: to - from, height: waveHeight - 2), cornerRadius: 4),
                with: .color(Palette.accent), lineWidth: 2)
        }
    }
}

extension OverviewStrip where Header == EmptyView {
    init(source: Source, peaks: ShownPeaks?) {
        self.init(source: source, peaks: peaks, style: .practice) { EmptyView() }
    }
}
