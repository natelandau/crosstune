import SwiftUI

/// Back, play and pause, and forward as one control, with previous and next track at its ends
/// where a screen plays a list. `.feature` is the large transport; `.inline` is the small one
/// for a bar. Play and pause are plain glyphs, larger than the 15-second arrows, which are larger
/// than previous and next. Sides `.hidden` leaves play and pause alone, for a
/// bar with room for one control. No play action draws no play button, for a group whose play
/// is elsewhere on the screen, or `playPlaceholder` in its place. A player that can only stop
/// and start again shows Stop in place of Pause.
package struct Transport<Placeholder: View>: View {
    package let isPlaying: Bool
    /// Whether the play button shows Stop while playing, in place of Pause.
    package let stopsInsteadOfPausing: Bool
    package let size: TransportSize
    package let sides: TransportSides
    /// The play button's name while paused, for a screen whose play button names its scope.
    package let pausedPlayName: String
    /// The play button's glyph while paused, for a screen whose play repeats a part.
    package let pausedPlayGlyph: String
    package let canPlay: Bool
    package let canGoBack: Bool
    package let canGoForward: Bool
    /// Nil draws no play button.
    package let onPlayPause: (() -> Void)?
    package let onBack: () -> Void
    package let onForward: () -> Void
    /// Nil draws no previous track button.
    package let onPrevious: (() -> Void)?
    /// Nil draws no next track button.
    package let onNext: (() -> Void)?
    package let canGoPrevious: Bool
    package let canGoNext: Bool
    package let previousName: String
    package let nextName: String
    fileprivate let placeholder: Placeholder?

    /// - Parameter placeholder: What shows where play would be while there is no play action,
    ///   such as a spinner while the audio loads.
    package init(
        isPlaying: Bool, stopsInsteadOfPausing: Bool = false, size: TransportSize, sides: TransportSides = .skip15,
        playName: String = Transport<EmptyView>.playName, playGlyph: String = Transport<EmptyView>.defaultPlayGlyph,
        canPlay: Bool = true, canGoBack: Bool = true, canGoForward: Bool = true, onPlayPause: (() -> Void)?,
        onBack: @escaping () -> Void = {}, onForward: @escaping () -> Void = {}, onPrevious: (() -> Void)? = nil,
        onNext: (() -> Void)? = nil, canGoPrevious: Bool = true, canGoNext: Bool = true,
        previousName: String = Transport<EmptyView>.previousName, nextName: String = Transport<EmptyView>.nextName,
        @ViewBuilder playPlaceholder placeholder: () -> Placeholder
    ) {
        self.isPlaying = isPlaying
        self.stopsInsteadOfPausing = stopsInsteadOfPausing
        self.size = size
        self.sides = sides
        self.pausedPlayName = playName
        self.pausedPlayGlyph = playGlyph
        self.canPlay = canPlay
        self.canGoBack = canGoBack
        self.canGoForward = canGoForward
        self.onPlayPause = onPlayPause
        self.onBack = onBack
        self.onForward = onForward
        self.onPrevious = onPrevious
        self.onNext = onNext
        self.canGoPrevious = canGoPrevious
        self.canGoNext = canGoNext
        self.previousName = previousName
        self.nextName = nextName
        self.placeholder = placeholder()
    }

    /// The same transport with `placeholder` where play would be while there is no play action,
    /// such as a spinner while the audio loads.
    package func playPlaceholder<Shown: View>(@ViewBuilder _ placeholder: () -> Shown) -> Transport<Shown> {
        Transport<Shown>(
            isPlaying: isPlaying, stopsInsteadOfPausing: stopsInsteadOfPausing, size: size, sides: sides,
            playName: pausedPlayName, playGlyph: pausedPlayGlyph, canPlay: canPlay, canGoBack: canGoBack,
            canGoForward: canGoForward, onPlayPause: onPlayPause, onBack: onBack, onForward: onForward,
            onPrevious: onPrevious, onNext: onNext, canGoPrevious: canGoPrevious, canGoNext: canGoNext,
            previousName: previousName, nextName: nextName, playPlaceholder: placeholder)
    }

    private typealias Names = Transport<EmptyView>

    fileprivate var hasSides: Bool { sides != .hidden }
    fileprivate var skips: Bool { sides == .skip15 }
    fileprivate var backLabel: String { skips ? Names.backName : Names.startName }
    fileprivate var forwardLabel: String { skips ? Names.forwardName : Names.endName }
    fileprivate var backGlyph: String { skips ? Names.symbols.back : TransportSymbols.start }
    fileprivate var forwardGlyph: String { skips ? Names.symbols.forward : TransportSymbols.end }
    fileprivate var playLabel: String {
        guard isPlaying else { return pausedPlayName }
        return stopsInsteadOfPausing ? Names.stopName : Names.pauseName
    }
    fileprivate var playGlyph: String {
        guard isPlaying else { return pausedPlayGlyph }
        return stopsInsteadOfPausing ? Names.symbols.stop : Names.symbols.pause
    }

    package var body: some View {
        #if os(macOS)
            MacTransport(transport: self)
        #else
            PhoneTransport(transport: self)
        #endif
    }

}

extension Transport where Placeholder == EmptyView {
    package typealias Size = TransportSize
    package typealias Sides = TransportSides

    package static var playName: String { "Play" }
    package static var pauseName: String { "Pause" }
    package static var stopName: String { "Stop" }
    package static var backName: String { "Back 15 seconds" }
    package static var forwardName: String { "Forward 15 seconds" }
    package static var startName: String { "Go to Start" }
    package static var endName: String { "Go to End" }
    nonisolated package static var previousName: String { "Previous Tune" }
    nonisolated package static var nextName: String { "Next Tune" }
    package static var defaultPlayGlyph: String { symbols.play }

    /// The glyph for each play action. Every play control draws its glyphs from here.
    nonisolated package static var symbols: TransportSymbols { TransportSymbols() }

    /// A transport with no placeholder where play would be.
    package init(
        isPlaying: Bool, stopsInsteadOfPausing: Bool = false, size: TransportSize, sides: TransportSides = .skip15,
        playName: String = Self.playName, playGlyph: String = Self.defaultPlayGlyph, canPlay: Bool = true,
        canGoBack: Bool = true, canGoForward: Bool = true, onPlayPause: (() -> Void)?,
        onBack: @escaping () -> Void = {},
        onForward: @escaping () -> Void = {}, onPrevious: (() -> Void)? = nil, onNext: (() -> Void)? = nil,
        canGoPrevious: Bool = true, canGoNext: Bool = true, previousName: String = Self.previousName,
        nextName: String = Self.nextName
    ) {
        self.init(
            isPlaying: isPlaying, stopsInsteadOfPausing: stopsInsteadOfPausing, size: size, sides: sides,
            playName: playName, playGlyph: playGlyph, canPlay: canPlay, canGoBack: canGoBack,
            canGoForward: canGoForward, onPlayPause: onPlayPause, onBack: onBack, onForward: onForward,
            onPrevious: onPrevious, onNext: onNext, canGoPrevious: canGoPrevious, canGoNext: canGoNext,
            previousName: previousName, nextName: nextName, playPlaceholder: { EmptyView() })
    }

    #if os(macOS)
        /// The Mac transport's play button and its glyph, its side buttons and their skip and track
        /// glyphs, and the gap between buttons.
        package static func macMetrics(_ size: TransportSize) -> (
            play: CGFloat, glyph: CGFloat, side: CGFloat, skipGlyph: CGFloat, trackGlyph: CGFloat, spacing: CGFloat
        ) {
            switch size {
            case .feature: (MacStyle.transportPlayFrame, 42, 36, 24, 16, 4)
            case .inline: (MacStyle.dockPlayFrame, 18, 28, 15, 11, 6)
            }
        }
    #endif
}

/// `.feature` is the large transport; `.inline` is the small one for a bar.
package enum TransportSize: Sendable { case feature, inline }

/// The buttons beside play: 15-second skips, the start and end, or none.
package enum TransportSides: Sendable { case skip15, edges, hidden }

/// The glyph for each play action.
package struct TransportSymbols: Sendable {
    package let back = "gobackward.15"
    package let forward = "goforward.15"
    package let previous = "backward.fill"
    package let next = "forward.fill"
    package let play = "play.fill"
    package let pause = "pause.fill"
    package let stop = "stop.fill"
    package let shuffle = "shuffle"
    package let repeatList = "repeat"
    package let repeatOne = "repeat.1"

    #if os(macOS)
        fileprivate static let start = "arrow.left.to.line"
        fileprivate static let end = "arrow.right.to.line"
    #else
        fileprivate static let start = "backward.end.fill"
        fileprivate static let end = "forward.end.fill"
    #endif
}

/// A side or track button for a platform to draw.
private struct TransportSide {
    enum Kind { case skip, track }
    let label: String
    let glyph: String
    /// Whether the glyph is a 15-second skip or a previous or next tune, which draw at their own sizes.
    var kind = Kind.skip
    var isEnabled = true
    /// How many times a skip has turned its arrow; nil for a button that never turns.
    var turns: Int?
    var clockwise = true
    let action: () -> Void
}

/// How many times each skip arrow has turned. Each platform's transport holds it, so a key
/// press it handles turns the arrow as a tap does.
private struct SkipTurns {
    var back = 0
    var forward = 0
}

extension Transport {
    /// Skips back, turning the arrow unless Reduce Motion is on.
    fileprivate func skipBack(_ turns: inout SkipTurns, reduceMotion: Bool) {
        if !reduceMotion, skips { turns.back += 1 }
        onBack()
    }

    /// Skips forward, turning the arrow unless Reduce Motion is on.
    fileprivate func skipForward(_ turns: inout SkipTurns, reduceMotion: Bool) {
        if !reduceMotion, skips { turns.forward += 1 }
        onForward()
    }
}

/// Previous track, back, play, forward, and next track in that order, each only where the
/// transport offers it. Each platform draws the side buttons and play.
private struct TransportRow<Placeholder: View, Side: View, Play: View>: View {
    let transport: Transport<Placeholder>
    let spacing: CGFloat
    @Binding var turns: SkipTurns
    @ViewBuilder let side: (TransportSide) -> Side
    @ViewBuilder let play: (_ onPlayPause: @escaping () -> Void) -> Play

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: spacing) {
            if let onPrevious = transport.onPrevious {
                side(
                    TransportSide(
                        label: transport.previousName, glyph: Transport<EmptyView>.symbols.previous, kind: .track,
                        isEnabled: transport.canGoPrevious, action: onPrevious))
            }
            if transport.hasSides {
                side(
                    TransportSide(
                        label: transport.backLabel, glyph: transport.backGlyph, isEnabled: transport.canGoBack,
                        turns: transport.skips ? turns.back : nil, clockwise: false
                    ) { transport.skipBack(&turns, reduceMotion: reduceMotion) })
            }
            if let onPlayPause = transport.onPlayPause {
                play(onPlayPause)
            } else if let placeholder = transport.placeholder {
                placeholder
                    .dynamicTypeSize(...DynamicTypeSize.large)
            }
            if transport.hasSides {
                side(
                    TransportSide(
                        label: transport.forwardLabel, glyph: transport.forwardGlyph,
                        isEnabled: transport.canGoForward, turns: transport.skips ? turns.forward : nil,
                        clockwise: true
                    ) { transport.skipForward(&turns, reduceMotion: reduceMotion) })
            }
            if let onNext = transport.onNext {
                side(
                    TransportSide(
                        label: transport.nextName, glyph: Transport<EmptyView>.symbols.next, kind: .track,
                        isEnabled: transport.canGoNext, action: onNext))
            }
        }
    }
}

/// Turns a skip's arrow a short way and back each time `turns` grows.
private struct SkipTurn: ViewModifier {
    let turns: Int?
    let clockwise: Bool

    func body(content: Content) -> some View {
        if let turns {
            content.symbolEffect(
                clockwise ? .rotate.clockwise.byLayer : .rotate.counterClockwise.byLayer, value: turns)
        } else {
            content
        }
    }
}

#if os(macOS)
    private struct MacTransport<Placeholder: View>: View {
        let transport: Transport<Placeholder>

        // periphery:ignore - read only as a $ binding
        @State private var turns = SkipTurns()

        var body: some View {
            let metrics = Transport<EmptyView>.macMetrics(transport.size)
            TransportRow(transport: transport, spacing: metrics.spacing, turns: $turns) { side in
                MacTransportSide(side: side, size: transport.size)
            } play: { onPlayPause in
                Button(action: onPlayPause) {
                    Label(transport.playLabel, systemImage: transport.playGlyph)
                        .labelStyle(.iconOnly)
                        .font(.system(size: metrics.glyph))
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(MacFocusEffectOff(MacTransportButtonBody(diameter: metrics.play)))
                .help(transport.playLabel)
                .disabled(!transport.canPlay)
            }
        }
    }

    /// A side or track button: a glyph in a circle that takes the tint under the pointer.
    private struct MacTransportSide: View {
        let side: TransportSide
        let size: TransportSize

        var body: some View {
            let metrics = Transport<EmptyView>.macMetrics(size)
            Button(action: side.action) {
                Label(side.label, systemImage: side.glyph)
                    .labelStyle(.iconOnly)
                    .font(.system(size: side.kind == .skip ? metrics.skipGlyph : metrics.trackGlyph, weight: .medium))
                    .modifier(SkipTurn(turns: side.turns, clockwise: side.clockwise))
            }
            .buttonStyle(MacFocusEffectOff(MacTransportButtonBody(diameter: metrics.side)))
            .help(side.label)
            .disabled(!side.isEnabled)
        }
    }

    /// The transport's buttons on the Mac. A primitive style, so the system focus effect is off on
    /// the button itself.
    private struct MacTransportButtonBody: ButtonStyle {
        let diameter: CGFloat

        func makeBody(configuration: Configuration) -> some View {
            MacTransportButtonLabel(configuration: configuration, diameter: diameter)
        }
    }

    private struct MacTransportButtonLabel: View {
        let configuration: ButtonStyle.Configuration
        let diameter: CGFloat

        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.macButtonFocused) private var isFocused
        @Environment(\.colorScheme) private var scheme
        @Environment(\.macPreviewFocused) private var previewFocused
        private var pointer = MacPointer()

        var body: some View {
            configuration.label
                .foregroundStyle(glyphColor)
                .frame(width: diameter, height: diameter)
                .background { fill }
                .contentShape(.circle)
                .opacity(isEnabled ? 1 : MacControl.disabledOpacity)
                .macFocusRing(isFocused || previewFocused, shape: Circle())
                .macPointer(pointer, state: state)
        }

        private var state: MacPressState {
            pointer.state(isPressed: configuration.isPressed)
        }

        private var glyphColor: Color {
            Palette.textPrimary
        }

        @ViewBuilder private var fill: some View {
            if state != .rest {
                Circle().fill(MacControl.tintFill(state, scheme: scheme))
            }
        }
    }
#endif

#if !os(macOS)
    private struct PhoneTransport<Placeholder: View>: View {
        let transport: Transport<Placeholder>

        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @FocusState private var containerFocused: Bool
        @State private var turns = SkipTurns()

        private var isFeature: Bool { transport.size == .feature }
        private var target: CGFloat { isFeature ? 56 : minimumTapTarget }
        private var spacing: CGFloat {
            switch transport.size {
            case .feature: 20
            case .inline: 12
            }
        }

        var body: some View {
            TransportRow(transport: transport, spacing: spacing, turns: $turns) { side in
                PhoneTransportSide(side: side, size: transport.size)
                    .dynamicTypeSize(...DynamicTypeSize.large)
            } play: { onPlayPause in
                playButton(onPlayPause)
                    .dynamicTypeSize(...DynamicTypeSize.large)
            }
            // Arrows skip only while the container itself holds focus; a focused button or field
            // inside it keeps the system's arrow handling. Without skip buttons the container
            // answers no arrows, so it is no focus stop of its own.
            .libraryFocus($containerFocused, isFocusable: transport.hasSides, shape: Capsule())
            .onKeyPress(.leftArrow) {
                guard containerFocused, transport.hasSides, transport.canGoBack else { return .ignored }
                transport.skipBack(&turns, reduceMotion: reduceMotion)
                return .handled
            }
            .onKeyPress(.rightArrow) {
                guard containerFocused, transport.hasSides, transport.canGoForward else { return .ignored }
                transport.skipForward(&turns, reduceMotion: reduceMotion)
                return .handled
            }
        }

        private func playButton(_ onPlayPause: @escaping () -> Void) -> some View {
            let frame = isFeature ? ControlMetrics.featurePlayFrame : ControlMetrics.inlinePlayFrame
            return Button(action: onPlayPause) {
                Label(transport.playLabel, systemImage: transport.playGlyph)
                    .labelStyle(.iconOnly)
                    .font(.system(size: isFeature ? ControlMetrics.featurePlayGlyph : ControlMetrics.inlinePlayGlyph))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(transport.canPlay ? Palette.textPrimary : Palette.onDisabled)
                    // A small glyph still takes a full touch target.
                    .frame(width: max(frame, target), height: max(frame, target))
                    .contentShape(.circle)
            }
            .buttonStyle(TransportButtonStyle(kind: .play))
            .disabled(!transport.canPlay)
            .accessibilityShowsLargeContentViewer()
        }
    }

    /// A side or track button: a glyph at the side's size.
    private struct PhoneTransportSide: View {
        let side: TransportSide
        let size: TransportSize

        private var isFeature: Bool { size == .feature }
        private var target: CGFloat { isFeature ? 56 : minimumTapTarget }
        private var glyphSize: CGFloat {
            switch (side.kind, isFeature) {
            case (.skip, true): ControlMetrics.featureSkipGlyph
            case (.skip, false): ControlMetrics.inlineSkipGlyph
            case (.track, true): ControlMetrics.featureTrackGlyph
            case (.track, false): ControlMetrics.inlineTrackGlyph
            }
        }

        var body: some View {
            Button(action: side.action) {
                Label(side.label, systemImage: side.glyph)
                    .labelStyle(.iconOnly)
                    .font(.system(size: glyphSize, weight: .medium))
                    .modifier(SkipTurn(turns: side.turns, clockwise: side.clockwise))
                    .frame(width: target, height: target)
            }
            .buttonStyle(TransportButtonStyle(kind: .side))
            .foregroundStyle(side.isEnabled ? Palette.textPrimary : Palette.onDisabled)
            .disabled(!side.isEnabled)
            .accessibilityShowsLargeContentViewer()
        }
    }

    /// Scales to 0.9 the moment a press starts and springs back on release; Reduce Motion leaves
    /// it still. A side button also shows a faint circle while pressed. The pointer's highlight
    /// takes the button's circle.
    private struct TransportButtonStyle: ButtonStyle {
        enum Kind { case side, play }
        let kind: Kind

        @Environment(\.colorScheme) private var colorScheme

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .background {
                    if kind == .side, configuration.isPressed {
                        Circle().fill(Palette.tintSubtle(colorScheme))
                    }
                }
                .pressScale(configuration.isPressed, to: 0.9)
                .libraryHover(.circle)
                .contentShape(.circle)
        }
    }
#endif

#Preview("Transport") {
    @Previewable @State var isPlaying = false
    VStack(spacing: 24) {
        Transport(
            isPlaying: isPlaying, size: .feature, onPlayPause: { isPlaying.toggle() }, onBack: {}, onForward: {})
        Transport(
            isPlaying: isPlaying, size: .inline, onPlayPause: { isPlaying.toggle() }, onBack: {}, onForward: {})
    }
    .padding()
}
