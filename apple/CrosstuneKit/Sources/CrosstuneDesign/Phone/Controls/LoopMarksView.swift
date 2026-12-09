import SwiftUI

/// A short colored mark for each loop under a whole-recording waveform, as chapter marks show in
/// a podcast player. A tap on a mark asks to repeat its loop, and a tap on the repeating loop's
/// mark asks to stop it. Each mark has a tap area of its own, as wide as the input device needs
/// where there is room, and split halfway between marks where there is not, so a tap lands on
/// the nearest mark.
package struct LoopMarksView: View, Equatable {
    /// A loop as its mark draws it, on the timeline of the waveform above.
    package struct Loop: Equatable, Sendable {
        package var id: String
        package var startMs: Int
        package var endMs: Int
        /// The loop's color slot.
        package var color: Int
        package var name: String

        package init(id: String, startMs: Int, endMs: Int, color: Int, name: String) {
            self.id = id
            self.startMs = startMs
            self.endMs = endMs
            self.color = color
            self.name = name
        }
    }

    private let loops: [Loop]
    private let lengthMs: Int
    private let repeatingID: String?
    private let onTap: (String) -> Void

    @State private var width: CGFloat = 0

    /// - Parameters:
    ///   - lengthMs: The length of the timeline the waveform above shows.
    ///   - repeatingID: The repeating loop, whose mark draws stronger and whose tap stops it.
    ///   - onTap: Called with the loop whose mark was tapped.
    package init(loops: [Loop], lengthMs: Int, repeatingID: String?, onTap: @escaping (String) -> Void) {
        self.loops = loops
        self.lengthMs = lengthMs
        self.repeatingID = repeatingID
        self.onTap = onTap
    }

    /// The marks and tap areas of `loops` across `width`, each tap area as wide as this input
    /// device's touch target where its neighbors leave room.
    package static func marks(for loops: [Loop], lengthMs: Int, width: Double) -> [LoopMarks.Mark] {
        LoopMarks.layout(
            lengthMs: lengthMs, widthPoints: width, minTargetPoints: Double(minimumTapTarget),
            loops: loops.map { LoopMarks.Loop(id: $0.id, startMs: $0.startMs, endMs: $0.endMs) })
    }

    static let rowHeight: CGFloat = 12

    /// Equal when the marks draw the same, whatever a tap calls.
    package nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.loops == rhs.loops && lhs.lengthMs == rhs.lengthMs && lhs.repeatingID == rhs.repeatingID
    }

    package var body: some View {
        let byID = Dictionary(loops.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        ZStack(alignment: .topLeading) {
            if width > 0, lengthMs > 0 {
                ForEach(Self.marks(for: loops, lengthMs: lengthMs, width: Double(width)), id: \.id) { mark in
                    if let loop = byID[mark.id] {
                        LoopMarkButton(
                            loop: loop, mark: mark, isRepeating: loop.id == repeatingID, onTap: { onTap(loop.id) })
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: Self.rowHeight, maxHeight: Self.rowHeight, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            width = $0
        }
        .accessibilityElement(children: .contain)
    }
}

/// One loop's mark and its tap area. The area reaches below the row to the device's touch target
/// height; above it is the waveform, which seeks.
private struct LoopMarkButton: View {
    let loop: LoopMarksView.Loop
    let mark: LoopMarks.Mark
    let isRepeating: Bool
    let onTap: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let name =
            isRepeating ? PlayerToolText.stopRepeatingLoop(loop.name) : PlayerToolText.repeatLoop(loop.name)
        Button(action: onTap) {
            // The repeating loop's mark is taller as well as fuller, so its state never rests on
            // color alone.
            Capsule()
                .fill(Palette.loopOverview(loop.color, scheme: colorScheme, selected: isRepeating))
                .frame(width: mark.markWidth, height: isRepeating ? 8 : 5)
                .padding(.leading, mark.markLeft - mark.targetLeft)
                .padding(.top, 2)
                .frame(
                    width: mark.targetWidth, height: LoopMarksView.rowHeight, alignment: .topLeading
                )
                .contentShape(.rect)
        }
        #if os(macOS)
            .buttonStyle(MacFocusEffectOff(LoopMarkPressStyle()))
        #else
            .buttonStyle(LoopMarkPressStyle())
        #endif
        .hitOutset(.bottom, by: max(0, minimumTapTarget - LoopMarksView.rowHeight))
        .offset(x: mark.targetLeft)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isRepeating ? .isSelected : [])
        .help(name)
    }
}

/// Dims a mark while it is held. On the Mac it rings the mark while it holds keyboard focus.
private struct LoopMarkPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        LoopMarkPressLabel(configuration: configuration)
    }
}

private struct LoopMarkPressLabel: View {
    let configuration: ButtonStyle.Configuration

    #if os(macOS)
        @Environment(\.macButtonFocused) private var isFocused
    #endif

    var body: some View {
        configuration.label
            .pressDim(configuration.isPressed)
            #if os(macOS)
                .macFocusRing(isFocused, cornerRadius: MacControl.radius)
            #endif
    }
}
