import CrosstuneDesign
import CrosstuneRecordingActivity
import CrosstuneStore
import SwiftUI

/// The recording at one scale with a time ruler, centered on a fixed playhead. A drag scrolls
/// the audio under the playhead, which is the seek, and coasts on when let go; a tap selects
/// the loop under it or deselects, and a long press or right-click on a loop opens its menu.
/// Every loop shows as a tint with a name tab, the others fading while one is selected, and the
/// selected loop has range handles: a drag on an edge, the arrow keys, and VoiceOver move that
/// edge, and a drag inside the loop scrubs. Before the start and after the end the view stays blank
/// rather than clamping. Until the recording's length is known, a plain timeline bar shows
/// instead.
struct PracticeWaveform: View {
    let model: PracticeModel
    let peaks: ShownPeaks?
    var accessibilityFocus: AccessibilityFocusState<Bool>.Binding

    /// Whether a ruler label centered on `x` stays within the waveform's `width`. A label cut by
    /// either edge would read as a different time, so it is left off and only its tick shows.
    nonisolated static func rulerLabelFits(atX x: Double, labelWidth: Double, width: Double) -> Bool {
        x - labelWidth / 2 >= 0 && x + labelWidth / 2 <= width
    }

    var body: some View {
        let player = model.player
        // The player reports its position only a few times a second, so while it plays the view
        // redraws every frame and runs the playhead on in between. A momentum scroll's position
        // comes from the clock, so it redraws every frame too.
        let still = model.momentumScroll == nil && (!model.isPlaying || model.draggedMs != nil)
        TimelineView(.animation(paused: still)) { _ in
            if let view = model.zoomedWaveformView {
                ZoomedPracticeWaveform(model: model, peaks: peaks, view: view, accessibilityFocus: accessibilityFocus)
            } else {
                timelineBar
            }
        }
        // Takes the width offered. The loops' layers lay out at the width the model last
        // measured, and a narrower window, as after turning the phone, must not keep them at it.
        .frame(minWidth: 0, maxWidth: .infinity)
        .onGeometryChange(for: Double.self) {
            Double($0.size.width)
        } action: {
            model.setWidth($0)
        }
        .onChange(of: player.audio.elapsed, initial: true) { _, elapsed in model.noteElapsed(elapsed) }
        .onChange(of: model.lengthMs) { _, _ in model.ensureZoom() }
    }

    private var timelineBar: some View {
        WaveformView(
            size: .strip, levels: nil, position: .zero, duration: .zero, played: Wave.quiet, unplayed: Wave.quiet
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
    }
}

/// One frame of the zoomed waveform: the ruler over the waveform, its loops, and the selected
/// loop's handles, which a pinch zooms.
private struct ZoomedPracticeWaveform: View {
    let model: PracticeModel
    let peaks: ShownPeaks?
    let view: ZoomedWaveformView
    var accessibilityFocus: AccessibilityFocusState<Bool>.Binding

    @GestureState private var isPinching = false

    var body: some View {
        // Read once per frame and shared by the canvas, the menus, and the name tabs.
        let placed = model.placedLoops
        let rows = model.rowsByID
        VStack(spacing: 4) {
            PracticeRuler(view: view, lengthMs: model.lengthMs)
            WaveformStage { washesSpan in
                PracticeWaveformSurface(
                    model: model, peaks: peaks, view: view, placed: placed, rows: rows, washesSelected: washesSpan,
                    accessibilityFocus: accessibilityFocus)
            } marks: {
                LoopNameTabs(model: model, view: view, placed: placed, rows: rows)
            } handles: {
                SelectedLoopHandles(model: model, view: view)
            } playhead: {
                WaveformPlayhead(fraction: 0.5)
            }
            .frame(maxHeight: .infinity)
        }
        .simultaneousGesture(
            MagnifyGesture()
                .updating($isPinching) { _, pinching, _ in pinching = true }
                .onChanged { value in model.pinch(value.magnification) }
        )
        #if os(macOS)
            .background { ControlScrollZoom(isEnabled: true) { factor, _ in model.zoom(by: factor) } }
        #endif
        .onChange(of: isPinching) { _, pinching in
            if !pinching { model.endPinch() }
        }
    }
}

/// The time ruler over the zoomed waveform.
private struct PracticeRuler: View {
    let view: ZoomedWaveformView
    let lengthMs: Int64

    /// Laying out a label is the ruler's costliest step, and the same labels show frame after
    /// frame while the audio plays or scrolls.
    @State private var rulerLabels = ResolvedCache<String, TextEnvironment, GraphicsContext.ResolvedText>(limit: 64)

    /// Tick spacings the ruler picks from, in ms.
    private static let tickSteps: [Double] = [
        100, 200, 500, 1000, 2000, 5000, 10_000, 15_000, 30_000, 60_000, 120_000,
    ]
    /// The least room a ruler label gets.
    private static let minTickPoints: Double = 56

    #if os(macOS)
        private static let rulerHeight: CGFloat = 20
    #else
        private static let rulerHeight: CGFloat = 16
    #endif

    var body: some View {
        Canvas { context, size in
            draw(in: &context, size: size)
        }
        // The ruler has a fixed height and tick spacing, so its labels stop growing at the
        // default size.
        .dynamicTypeSize(...DynamicTypeSize.large)
        .frame(height: Self.rulerHeight)
        .accessibilityHidden(true)
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let step = Self.tickSteps.first { $0 / 1000 * view.pointsPerSecond >= Self.minTickPoints } ?? 300_000
        let last = min(view.endMs, Double(lengthMs))
        let environment = TextEnvironment(context.environment)
        var tick = max(0, (view.startMs / step).rounded(.up) * step)
        while tick <= last {
            let x = (tick - view.startMs) / 1000 * view.pointsPerSecond
            let label =
                step < 1000
                ? RecordingScreenText.preciseTime(milliseconds: Int64(tick))
                : RecordingActivityText.duration(of: Int64(tick))
            #if os(macOS)
                // A short tick at the ruler's foot with its label centered over it.
                context.fill(
                    Path(CGRect(x: x - 0.5, y: size.height - MacWave.tickHeight, width: 1, height: MacWave.tickHeight)),
                    with: .color(MacWave.tick))
                let text = rulerLabels.value(for: label, in: environment) {
                    context.resolve(
                        Text(label).font(MacStyle.secondary).monospacedDigit().foregroundStyle(Palette.textSecondary))
                }
                let labelWidth = Double(text.measure(in: size).width)
                if PracticeWaveform.rulerLabelFits(atX: x, labelWidth: labelWidth, width: Double(size.width)) {
                    context.draw(text, at: CGPoint(x: x, y: 0), anchor: .top)
                }
            #else
                context.fill(
                    Path(CGRect(x: x, y: 0, width: 1, height: size.height)),
                    with: .rulerTick)
                let text = rulerLabels.value(for: label, in: environment) {
                    context.resolve(
                        Text(label).font(.platform(.caption2)).monospacedDigit().foregroundStyle(.textSecondary))
                }
                context.draw(text, at: CGPoint(x: x + 3, y: 0), anchor: .topLeading)
            #endif
            tick += step
        }
    }
}

/// The waveform under the playhead with each loop's tint and menu: a tap selects the loop under
/// it, and a drag scrubs.
private struct PracticeWaveformSurface: View {
    let model: PracticeModel
    let peaks: ShownPeaks?
    let view: ZoomedWaveformView
    let placed: [PlacedLoop]
    let rows: [String: RecordingLoop]
    /// Whether the selected loop takes its tint here, where its handles draw no wash.
    let washesSelected: Bool
    var accessibilityFocus: AccessibilityFocusState<Bool>.Binding

    @Environment(\.colorScheme) private var colorScheme
    /// Whether the drag under way has begun scrubbing, so its first move holds playback.
    @State private var isScrubbing = false
    /// Reset however a gesture ends, cancelled included, so each always lets go.
    @GestureState private var scrubPressed = false

    var body: some View {
        // The menus sit in the surface, under its tap and drag, so a press on a loop still taps
        // and scrubs.
        ZStack(alignment: .leading) {
            WaveformView(
                size: view.waveformSize, peaks: peaks, position: .milliseconds(model.centerMs),
                duration: .milliseconds(model.lengthMs), played: Wave.played, unplayed: Wave.unplayed,
                bands: bands, showsPlayhead: false
            )
            LoopMenus(model: model, items: loopMenuItems)
                // Rebuilt only when a loop's place or name changes, not on every frame.
                .equatable()
        }
        .contentShape(.rect)
        .onTapGesture { location in model.tap(atX: Double(location.x)) }
        .simultaneousGesture(
            DragGesture(minimumDistance: LoopModel.dragThreshold)
                .updating($scrubPressed) { _, pressed, _ in pressed = true }
                .onChanged { value in
                    if !isScrubbing {
                        isScrubbing = true
                        model.beginScrub()
                    }
                    model.scrub(dx: Double(value.translation.width))
                }
                .onEnded { value in endScrub(predictedDx: Double(value.predictedEndTranslation.width)) }
        )
        .accessibilityElement()
        .accessibilityLabel(PracticeText.waveform)
        .accessibilityValue(model.positionText)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: model.seek(byMs: PracticeModel.arrowStepMs)
            case .decrement: model.seek(byMs: -PracticeModel.arrowStepMs)
            @unknown default: break
            }
        }
        .accessibilityFocused(accessibilityFocus)
        .onChange(of: scrubPressed) { _, pressed in
            if !pressed { endScrub(predictedDx: nil) }
        }
    }

    /// Each loop's stretch in view, for its menu.
    private var loopMenuItems: [LoopMenus.Item] {
        placed.compactMap { loop in
            let start = max(0, view.x(ofSourceMs: Double(loop.span.startMs)))
            let end = min(view.width, view.x(ofSourceMs: Double(loop.span.endMs)))
            guard end > start else { return nil }
            return LoopMenus.Item(
                id: loop.id, left: start, width: end - start, name: rows[loop.id].map(model.name) ?? "",
                color: loop.color)
        }
    }

    /// Lets go of the scrub: to where it was headed, or for a drag the system took away, to
    /// where it was.
    private func endScrub(predictedDx: Double?) {
        guard isScrubbing else { return }
        isScrubbing = false
        if let predictedDx { model.endScrub(predictedDx: predictedDx) } else { model.cancelScrub() }
    }

    /// Each loop's tint, the others quieter than the selected one. The selected loop's tint
    /// only where its handles draw no wash.
    private var bands: [WaveformBand] {
        let selectedID = model.selectedID
        let trimStartMs = model.trimStartMs
        return placed.compactMap { loop in
            let isSelected = loop.id == selectedID
            if isSelected, !washesSelected { return nil }
            return WaveformBand(
                startMs: Double(loop.span.startMs - trimStartMs), endMs: Double(loop.span.endMs - trimStartMs),
                color: isSelected
                    ? Palette.loopTint(loop.color, scheme: colorScheme)
                    : Palette.loopTintUnselected(loop.color, scheme: colorScheme))
        }
    }
}

/// Each loop's name tab over its stretch of the waveform.
private struct LoopNameTabs: View {
    let model: PracticeModel
    let view: ZoomedWaveformView
    let placed: [PlacedLoop]
    let rows: [String: RecordingLoop]

    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        let selectedID = model.selectedID
        ForEach(placed, id: \.id) { loop in
            let start = max(0, view.x(ofSourceMs: Double(loop.span.startMs)))
            let end = min(view.width, view.x(ofSourceMs: Double(loop.span.endMs)))
            // Inset by half a handle, so a tab never sits under its loop's start handle.
            let left = start + PracticeModel.handleReach
            if end > start {
                LoopNameTab(
                    model: model, loop: loop, row: rows[loop.id], isSelected: loop.id == selectedID,
                    maxWidth: max(0, end - PracticeModel.handleReach - left),
                    tabLeft: left, waveformWidth: view.width
                )
                .opacity(model.fades(loop.id) ? 0.5 : 1)
                .offset(
                    x: model.renaming == loop.id && !LoopNameField.opensInBar(verticalSizeClass: verticalSizeClass)
                        ? LoopNameField.offset(tabLeft: left, waveformWidth: view.width) : left
                )
                // Over the handles, so a short loop's tab keeps its whole tap area.
                .zIndex(loop.id == selectedID ? 1 : 0)
            }
        }
    }
}

/// The selected loop's range handles, in seconds on the trimmed timeline.
private struct SelectedLoopHandles: View {
    let model: PracticeModel
    let view: ZoomedWaveformView

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let row = model.selected, let span = model.shownSpan(row.id) {
            let start = model.handleSeconds(span.startMs)
            let end = model.handleSeconds(span.endMs)
            let x = { (seconds: Double) in view.x(ofSourceMs: Double(model.trimStartMs) + seconds * 1000) }
            let name = model.name(row)
            let spanOf = { (start: Double, end: Double) in
                LoopSpan(startMs: model.sourceMs(handleSeconds: start), endMs: model.sourceMs(handleSeconds: end))
            }
            RangeHandles(
                start: start, end: end, duration: Double(model.lengthMs) / 1000,
                color: Palette.loop(row.color, scheme: colorScheme),
                wash: Palette.loopTint(row.color, scheme: colorScheme),
                scale: { CGFloat(x($0)) },
                time: { (view.sourceMs(atX: Double($0)) - Double(model.trimStartMs)) / 1000 },
                snapPoints: model.handleSnapPointsMs.map(model.handleSeconds),
                playhead: Double(model.centerMs) / 1000,
                minimumLength: Double(LoopModel.minLoopMs) / 1000, movesSpan: false,
                insertionID: model.insertedID == row.id ? row.id : nil,
                startLabel: PracticeText.loopStart, endLabel: PracticeText.loopEnd,
                // Each edge's value names its loop and its side; the start is the lesser time.
                valueText: {
                    PracticeModel.handleValue(
                        $0 == start ? .start : .end, of: name, atMs: model.sourceMs(handleSeconds: $0),
                        from: model.trimStartMs)
                },
                onEdgeScroll: { model.scrollUnderHandle(depth: $0) },
                // The target reaches past the loop's edge, so a tap on it is a tap on the waveform.
                onTap: { model.tap(atX: x($0)) },
                onReveal: { model.reveal(model.sourceMs(handleSeconds: $0)) },
                onKeyStep: { start, end in model.moveHandles(to: spanOf(start, end), byKeyStep: true) },
                onChange: { start, end in model.moveHandles(to: spanOf(start, end)) },
                onCommit: { start, end in model.commitHandles(spanOf(start, end)) }
            )
            // A new loop gets new handles, so no drag, snap, or key step carries over.
            .id(row.id)
            // The opening plays once; a rebuilt view never replays it.
            .onAppear { model.insertedID = nil }
        }
    }
}

/// A menu over each loop's stretch, opened by a long press or a right-click.
private struct LoopMenus: View, Equatable {
    /// A loop's stretch of the waveform in view, and what its menu's preview shows.
    struct Item: Equatable {
        let id: String
        let left: Double
        let width: Double
        let name: String
        let color: Int
    }

    let model: PracticeModel
    let items: [Item]

    @Environment(\.colorScheme) private var colorScheme

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.items == rhs.items
    }

    var body: some View {
        ZStack(alignment: .leading) {
            ForEach(items, id: \.id) { item in
                Color.clear
                    .contentShape(.rect)
                    .frame(width: item.width)
                    .frame(maxHeight: .infinity)
                    .contextMenu {
                        LoopMenu(model: model, id: item.id)
                    } preview: {
                        LoopNameLabel(name: item.name, color: Palette.loop(item.color, scheme: colorScheme))
                    }
                    .padding(.leading, item.left)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// What sits over the waveform's bottom corners: the readout at the left, unless it sits under
/// the waveform, and the zoom control at the right. Each blocks the waveform under it, so a
/// press here never scrubs, taps, or grabs a handle; the gap between them stays the waveform's.
struct WaveformOverlay: View {
    let model: PracticeModel
    /// Why the waveform, transport, and modes cannot be used yet, shown in place of the readout.
    let disabledReason: String?
    /// False where the readout sits under the waveform instead.
    var showsReadout = true

    @Environment(\.spacing) private var spacing

    var body: some View {
        HStack(alignment: .bottom, spacing: spacing(8)) {
            if showsReadout {
                PracticeReadout(model: model, disabledReason: disabledReason)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .modifier(Backing())
            }
            Spacer(minLength: 0)
            ZoomControl(model)
                .disabled(disabledReason != nil)
        }
        .padding(4)
    }
}

/// The playhead's time to the tenth of a second, or why the screen cannot be used yet.
struct PracticeReadout: View {
    let model: PracticeModel
    let disabledReason: String?

    var body: some View {
        if let disabledReason {
            Text(disabledReason)
                .font(.platform(.subheadline).weight(.semibold))
                .foregroundStyle(.textSecondary)
                .lineLimit(2)
        } else {
            TimelineView(
                .animation(minimumInterval: 0.1, paused: !model.isPlaying && model.momentumScroll == nil)
            ) { _ in
                Text(RecordingScreenText.preciseTime(milliseconds: Int64(model.shownCenterMs(at: model.clock()))))
                    #if os(macOS)
                        .font(MacStyle.readout)
                        .foregroundStyle(Palette.textPrimary)
                    #else
                        .font(.platform(.title3).weight(.semibold))
                        .monospacedDigit()
                    #endif
            }
            .accessibilityHidden(true)
        }
    }
}

/// The page's background, mostly opaque on iOS and fully on the Mac, so text and buttons read
/// over bars and loop tints. Its shape takes every press, so none falls through to the waveform.
private struct Backing: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
            // Nearly opaque, so a loop's tint and handle lines all but stop at its edge, and
            // lifted by a soft shadow rather than outlined.
            content
                .background {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Palette.surfaceRaised)
                        .elevation(.control)
                }
                .contentShape(.rect(cornerRadius: 8))
        #else
            content
                .background(Palette.pageBackgroundTranslucent, in: .rect(cornerRadius: 8))
                .contentShape(.rect(cornerRadius: 8))
        #endif
    }
}

#if os(macOS)
    /// The Mac waveform's own marks on the practice stage.
    enum MacWave {
        static var tick: Color { Palette.textTertiary }
        static let tickHeight: CGFloat = 5
    }
#endif

/// A waveform's colors: what has played, left of the playhead, in the text color, and what is to
/// come faint, in both appearances. Quiet is for a waveform with no playhead.
enum Wave {
    static var played: Color { Palette.textPrimary }
    static var unplayed: Color { Palette.textTertiary }
    static var quiet: Color { Palette.textSecondary }
}

extension GraphicsContext.Shading {
    /// Ruler ticks, in secondary text.
    static var rulerTick: Self { .color(Palette.textSecondary) }
}
