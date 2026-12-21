import SwiftUI

/// A tune's status as an SF symbol shape, or the archive symbol for an archived tune, whose
/// tooltip still names the status.
public struct StatusGlyph: View {
    /// What the glyph draws.
    private struct Content: Equatable {
        let status: String
        let archived: Bool
    }

    private let content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ status: String, archived: Bool = false) {
        content = Content(status: status, archived: archived)
        #if !os(macOS)
            _settled = State(initialValue: content)
        #endif
    }

    public var body: some View {
        #if os(macOS)
            glyph(for: content)
        #else
            phoneBody
        #endif
    }

    private func glyph(for content: Content) -> some View {
        let label = StatusStyle.label(content.status)
        let symbol = content.archived ? Self.archiveSymbol : Self.symbol(for: content.status)

        // Every symbol takes the circle's space, so the titles down a list line up.
        return Image(systemName: "circle")
            .hidden()
            .overlay {
                Image(systemName: symbol)
                    .foregroundStyle(
                        content.archived
                            ? AnyShapeStyle.textSecondary : AnyShapeStyle(StatusGlyphStyle(status: content.status))
                    )
                    .contentTransition(
                        reduceMotion ? .identity : .symbolEffect(.replace)
                    )
                    // A content transition plays only inside an animated change.
                    .animation(reduceMotion ? nil : .default, value: symbol)
                    .fixedSize()
                    .help(label)
                    .accessibilityLabel(label)
            }
            .font(PageStyle.body)
    }

    private static let archiveSymbol = "archivebox"

    /// Whether a change draws the arc closed before the glyph fills: only progress to known.
    nonisolated package static func drawsOnChange(from old: String, to new: String) -> Bool {
        StatusStyle.normalized(new) == "known" && StatusStyle.normalized(old) != "known"
    }

    #if !os(macOS)
        /// The last content drawn in full. While it differs from `content` and the change draws,
        /// the glyph keeps showing it under the closing arc.
        @State private var settled: Content
        @State private var arc = 0.0
        @State private var drawing: Task<Void, Never>?

        private var isDrawing: Bool {
            // The archive symbol has no ring for the arc to close.
            guard !reduceMotion, !settled.archived, !content.archived else { return false }
            return Self.drawsOnChange(from: settled.status, to: content.status)
        }

        private var phoneBody: some View {
            glyph(for: isDrawing ? settled : content)
                // Mounted at rest, so the arc's first change animates from its drawn start.
                .overlay {
                    Circle()
                        .trim(from: 0, to: arc)
                        .stroke(
                            StatusGlyphStyle(status: content.status),
                            style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .padding(1.5)
                        .opacity(isDrawing ? 1 : 0)
                }
                // A row that settled on appear starts no work.
                .onAppear(perform: settle)
                .onChange(of: content) { settle() }
                .onDisappear {
                    drawing?.cancel()
                    drawing = nil
                }
        }

        /// Shows `content`, drawing the arc closed first when the change draws. A newer change
        /// cancels the draw in flight and takes over.
        private func settle() {
            drawing?.cancel()
            drawing = nil
            guard settled != content else { return }
            guard isDrawing else {
                settled = content
                arc = 0
                return
            }
            arc = 0
            withAnimation(Motion.draw) { arc = 1 }
            drawing = Task {
                do { try await Task.sleep(for: Motion.drawDuration) } catch { return }
                settled = content
                arc = 0
            }
        }
    #endif

    /// The SF symbol name for a status.
    public static func symbol(for status: String) -> String {
        switch StatusStyle.normalized(status) {
        case "known":
            "checkmark.circle.fill"
        case "learning":
            "circle.lefthalf.filled"
        default:
            "circle"
        }
    }
}

/// How a status glyph draws: its status color, darkened for the ring where it sits on a fill,
/// and white on an emphasized accent selection, where green, orange, and the ring's gray each
/// fall under 3:1. The check, the half fill, and the ring still carry the status.
package struct StatusGlyphStyle: ShapeStyle {
    package let status: String

    package init(status: String) {
        self.status = status
    }

    package enum Coloring: Equatable {
        case onAccentFill
        case status(Color)
        case ring(UnknownRing.Placement)
    }

    package func resolve(in environment: EnvironmentValues) -> Color {
        switch Self.coloring(status, in: environment) {
        case .onAccentFill: Palette.color(.onAccentFill)
        case .status(let color): color
        case .ring(let placement): Palette.color(hex: UnknownRing.hex(placement, scheme: environment.colorScheme))
        }
    }

    package static func coloring(_ status: String, in environment: EnvironmentValues) -> Coloring {
        if environment.backgroundProminence == .increased { return .onAccentFill }
        switch StatusStyle.dot(status) {
        case .filled(let color): return .status(color)
        case .ring: return .ring(UnknownRing.placement(in: environment))
        }
    }
}
