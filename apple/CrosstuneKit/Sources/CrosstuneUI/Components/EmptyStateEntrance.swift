import CrosstuneDesign
import SwiftUI

/// The kind of row an empty screen's placeholder rows are shaped like.
enum PlaceholderRow {
    case tune, list, recording
}

#if os(iOS)
    /// Where an empty state is in its entrance, for the parts inside it to rise in turn.
    enum EmptyStatePhase: Equatable {
        /// Waiting for the screen's navigation to settle, drawn out of sight.
        case waiting
        /// Drawn, or rising into place.
        case shown
        /// Fading as the first item arrives.
        case leaving
    }

    extension EnvironmentValues {
        /// The entrance phase of the empty state around a view. Shown outside one.
        @Entry var emptyStatePhase: EmptyStatePhase = .shown
    }

    extension View {
        /// Shows an empty state's title without its icon, as the placeholder rows above take the
        /// icon's place. Apply it to the `Label` inside the `ContentUnavailableView`, which ignores
        /// a label style set from outside it.
        func emptyStateTitle() -> some View {
            labelStyle(.titleOnly)
        }

        /// Gives an empty screen's `ContentUnavailableView` its entrance: three faint rows shaped
        /// like `row` rise in one after another and pulse, then each part marked with
        /// ``emptyStatePart(_:)`` rises in under them. It plays each time the empty state is put
        /// in its list, once the screen's navigation has settled. Reduce Motion shows it all at
        /// once and still. At the accessibility text sizes the placeholder rows hide.
        /// - Parameter leaving: True while the first item arrives: the parts fade and the rows sink.
        func emptyStateEntrance(_ row: PlaceholderRow, leaving: Bool) -> some View {
            modifier(EmptyStateEntrance(row: row, leaving: leaving))
        }

        /// Makes the view one part of an empty state's entrance: it rises in after the
        /// placeholder rows and the parts before it. A button takes the full width at the
        /// accessibility text sizes, where its words wrap. Number the title 0, the description 1, and
        /// the buttons from 2, top to bottom.
        func emptyStatePart(_ index: Int) -> some View {
            modifier(EmptyStatePart(index: EmptyStateEntrance.rowCount + index))
        }
    }

    private struct EmptyStateEntrance: ViewModifier {
        let row: PlaceholderRow
        let leaving: Bool

        static let rowCount = 3
        /// Wide enough for a phone's rows, and no wider on an iPad, where the words stay narrow too.
        private static let rowsMaxWidth: CGFloat = 360

        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @Environment(\.spacing) private var spacing
        /// Set once and kept while the empty state stays in its list, so a return to the screen,
        /// such as from a pushed page, never plays the entrance again.
        @State private var entered = false
        /// Whether the screen is on view, so the rows pulse only while someone can see them, and
        /// not under another tab or a pushed page.
        @State private var isOnScreen = false

        private var phase: EmptyStatePhase {
            if leaving { return .leaving }
            return entered || reduceMotion ? .shown : .waiting
        }

        func body(content: Content) -> some View {
            VStack(spacing: spacing(24)) {
                if !dynamicTypeSize.isAccessibilitySize {
                    placeholderRows
                }
                content
                    .environment(\.emptyStatePhase, phase)
            }
            .onAppear { isOnScreen = true }
            .onDisappear { isOnScreen = false }
            .afterNavigationSettles {
                if !reduceMotion { entered = true }
            }
        }

        private var placeholderRows: some View {
            VStack(spacing: spacing(8)) {
                ForEach(0..<Self.rowCount, id: \.self) { index in
                    PlaceholderRowView(row: row)
                        // Keeps pulsing while it leaves: stopping would swap the row's view mid-fade, which
                        // cuts it out in one frame.
                        .modifier(PlaceholderPulse(isActive: entered && isOnScreen, index: index))
                        .opacity(phase == .shown ? 1 : 0)
                        .offset(y: phase == .shown ? 0 : Motion.entranceOffset)
                        .phoneAnimation(EmptyStatePart.animation(index, phase: phase), value: phase)
                }
            }
            .frame(maxWidth: Self.rowsMaxWidth)
            .padding(.horizontal, spacing(16))
            .accessibilityHidden(true)
        }
    }

    private struct EmptyStatePart: ViewModifier {
        let index: Int

        @Environment(\.emptyStatePhase) private var phase
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize

        /// The entrance in turn for the item at `index`, or the exit while the empty state leaves.
        static func animation(_ index: Int, phase: EmptyStatePhase) -> Animation {
            phase == .leaving ? Motion.exit : Motion.staggeredEntrance(index)
        }

        func body(content: Content) -> some View {
            content
                // A full-width button wraps its words, where a regular one would cut them off.
                // Set on the part: a size set outside `ContentUnavailableView` never reaches its actions.
                .controlSize(dynamicTypeSize.isAccessibilitySize ? .large : .regular)
                .opacity(phase == .shown ? 1 : 0)
                .offset(y: phase == .waiting ? Motion.entranceOffset : 0)
                .phoneAnimation(Self.animation(index, phase: phase), value: phase)
        }
    }

    /// Fades a placeholder row between faint and brighter for as long as it is active, starting
    /// `index` stagger steps late so the rows pulse in turn, and holds it faint otherwise.
    private struct PlaceholderPulse: ViewModifier {
        let isActive: Bool
        let index: Int

        @State private var started = false

        func body(content: Content) -> some View {
            Group {
                if isActive && started {
                    content.phaseAnimator([Motion.placeholderFaint, Motion.placeholderBright]) { view, opacity in
                        view.opacity(opacity)
                    } animation: { _ in
                        Motion.placeholderPulse
                    }
                } else {
                    content.opacity(Motion.placeholderFaint)
                }
            }
            .task(id: isActive) {
                started = false
                guard isActive, await motionPause(for: Motion.staggerDelay(index)) else { return }
                started = true
            }
        }
    }

    /// One placeholder row: the outline of a real row of `row`'s kind, with bars where its words go.
    private struct PlaceholderRowView: View {
        let row: PlaceholderRow

        @Environment(\.spacing) private var spacing

        private static let titleBar = CGSize(width: 150, height: 10)
        private static let shortTitleBar = CGSize(width: 120, height: 10)
        private static let detailBar = CGSize(width: 64, height: 8)
        private static let statusDiameter: CGFloat = 14
        private static let statusLineWidth: CGFloat = 1.5
        private static let keySize = CGSize(width: 26, height: 20)
        private static let keyRadius: CGFloat = 6
        private static let artworkDiameter: CGFloat = 30
        private static let artworkRadius: CGFloat = 8

        var body: some View {
            HStack(spacing: spacing(12)) {
                switch row {
                case .tune:
                    Circle()
                        .strokeBorder(Palette.textTertiary, lineWidth: Self.statusLineWidth)
                        .frame(width: Self.statusDiameter, height: Self.statusDiameter)
                    bar(Self.titleBar, fill: Palette.borderStrong)
                    RoundedRectangle(cornerRadius: Self.keyRadius)
                        .fill(Palette.field)
                        .frame(width: Self.keySize.width, height: Self.keySize.height)
                case .list:
                    RoundedRectangle(cornerRadius: Self.artworkRadius)
                        .fill(Palette.field)
                        .frame(width: Self.artworkDiameter, height: Self.artworkDiameter)
                    VStack(alignment: .leading, spacing: spacing(6)) {
                        bar(Self.titleBar, fill: Palette.borderStrong)
                        bar(Self.detailBar, fill: Palette.field)
                    }
                case .recording:
                    Circle()
                        .fill(Palette.field)
                        .frame(width: Self.artworkDiameter, height: Self.artworkDiameter)
                    VStack(alignment: .leading, spacing: spacing(6)) {
                        bar(Self.shortTitleBar, fill: Palette.borderStrong)
                        SampleSavedWaveform()
                    }
                }
            }
            .padding(.horizontal, spacing(16))
            .padding(.vertical, spacing(14))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface, in: .rect(cornerRadius: ControlMetrics.containerRadius))
        }

        /// A rounded bar where a line of words goes.
        private func bar(_ size: CGSize, fill: Color) -> some View {
            Capsule()
                .fill(fill)
                .frame(width: size.width, height: size.height)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
#endif

#if os(macOS)
    extension View {
        /// The Mac's empty states have no entrance, so the empty state draws as it is.
        func emptyStateEntrance(_: PlaceholderRow, leaving _: Bool) -> some View {
            self
        }

        /// The Mac's empty states keep their icon, so the title draws as it is.
        func emptyStateTitle() -> some View {
            self
        }

        /// The Mac's empty states have no entrance, so the part draws as it is.
        func emptyStatePart(_: Int) -> some View {
            self
        }
    }
#endif
