#if os(macOS)
    import CrosstuneDesign
    import CrosstuneRecording
    import CrosstuneRecordingActivity
    import CrosstuneStore
    import CrosstuneTestSupport
    import SwiftUI
    import Testing

    @testable import CrosstuneUI

    /// The record sheet as it first shows mid-recording on a free plan. The phase is a sample one, so
    /// the recorder never starts.
    @MainActor
    @Suite struct RecordSheetLayoutTests {
        private let root = TemporaryRoot()

        private func model(_ phase: RecordPhase) async throws -> (RecordSheetModel, PlanModel) {
            let store = try root.open()
            try await storeEntitlement(store, source: nil)
            try await storeAcceptedRecordings(store, count: 2)
            let plan = PlanModel(store: store)
            try await eventually { plan.playing.counted == 2 }
            let model = RecordSheetModel(recorder: Recorder(store: store, input: ToneInput()), tuneID: nil)
            model.samplePhase = phase
            return (model, plan)
        }

        private func expectStopWhole(_ drawn: DrawnView, size: CGSize) throws {
            let stop = try #require(try drawn.bounds(of: Palette.record))
            #expect(min(stop.width, stop.height) >= 44)
            #expect(abs(stop.width - stop.height) <= 1)
            #expect(CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1).contains(stop))
        }

        /// The end of what the phase has to say, which is the first to be cut.
        private func end(_ phase: RecordPhase) -> String {
            phase == .recording ? PlanText.recordingPlace(3, 5) : String(RecordSheetModel.interruptedMessage.suffix(12))
        }

        /// At the height the sheet opens at and at its least. The title's dot is left out, so Stop is
        /// the only red.
        @Test(arguments: [RecordPhase.recording, .interrupted], [false, true])
        func theMacSheetShowsTheTimeThePlaceAndTheMessageAtOnce(phase: RecordPhase, atMinimumHeight: Bool) async throws
        {
            let idealHeight = try #require(RecordSheet.macSize.idealHeight)
            let height = atMinimumHeight ? RecordSheet.macSize.minHeight : idealHeight
            let size = CGSize(width: MacStyle.recordPanelWidth, height: height)
            let (model, plan) = try await model(phase)
            let sheet = MacSheet(
                title: model.status, size: RecordSheet.macSize, cancel: .cancel(RecordSheetModel.cancel) {},
                primary: nil
            ) {
                RecordSheetBody(model: model)
            }

            let drawn = try DrawnView(sheet.environment(\.plan, plan), size: size)

            let text = try await drawn.text()
            #expect(text.contains(RecordingActivityText.duration(of: 0)))
            #expect(text.contains(PlanText.recordingPlace(3, 5)))
            #expect(text.contains(end(phase)))
            #expect(text.contains(RecordSheetModel.stop))
            try expectStopWhole(drawn, size: size)
        }

        /// Text does not scale on the Mac, so a small sheet stands in for a large text size.
        @Test(
            arguments: [RecordPhase.recording, .interrupted],
            [CGSize(width: 150, height: 420), CGSize(width: 150, height: 300)])
        func aSheetTooSmallForTheReadoutShowsItsEndAndStop(phase: RecordPhase, size: CGSize) async throws {
            let (model, plan) = try await model(phase)

            let drawn = try DrawnView(RecordSheetBody(model: model).environment(\.plan, plan), size: size)

            let text = try await drawn.text()
            #expect(text.contains(end(phase)))
            #expect(text.contains(RecordSheetModel.stop))
            try expectStopWhole(drawn, size: size)
        }
    }
#endif
