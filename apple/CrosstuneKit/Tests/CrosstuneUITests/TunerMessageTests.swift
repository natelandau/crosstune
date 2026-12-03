#if os(macOS)
    import SwiftUI
    import Testing

    @testable import CrosstuneUI

    /// The tuner's message for a denied microphone at the accessibility text sizes.
    @MainActor
    struct TunerMessageTests {
        private func drawn(_ size: CGSize, textSize: DynamicTypeSize) async throws -> DrawnView {
            let input = FakeTunerInput()
            input.permission = false
            let model = TunerModel(input: input, recorders: RecorderHost(makeInput: { ToneInput() }))
            await model.update(client: UUID(), shown: true, foreground: true, covered: false, playing: false, a4: 440)
            try #require(model.status == .denied)
            let display = TunerDisplay(model: model, lastReading: TunerLastReading(), motion: nil)
                .environment(\.dynamicTypeSize, textSize)
                .environment(\.colorScheme, .dark)
                .background(.black)
            return try DrawnView(display, size: size)
        }

        @Test func aMessageTallerThanItsRoomIsNotCut() async throws {
            let text = try await drawn(CGSize(width: 190, height: 70), textSize: .accessibility5).text()
            #expect(text.contains("hear you"))
            #expect(!text.contains("..."))
            #expect(!text.contains("\u{2026}"))
        }

        @Test func aMessageThatFitsStaysInTheMiddle() async throws {
            let size = CGSize(width: 400, height: 400)
            let scrolling = try await drawn(size, textSize: .accessibility5).bounds(of: .white)
            let plain = try await drawn(size, textSize: .large).bounds(of: .white)
            #expect(try #require(scrolling) == #require(plain))
        }
    }
#endif
