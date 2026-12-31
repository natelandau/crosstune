import CrosstuneAnalytics
import CrosstuneStore
import CrosstuneTestSupport
import CrosstuneWidgetIntents
import Testing

@testable import CrosstuneUI

/// A widget tap reaches the shell action it asks for, and a recording tap the plan holds back
/// shows the plans instead.
@MainActor
@Suite struct WidgetRequestRouterTests {
    enum Call: Equatable {
        case startRecording(ActionSource)
        case openRecordingPage(id: String, source: ActionSource)
        case playRecording(id: String, source: ActionSource)
        case playList(id: String, shuffled: Bool, fromTune: String?)
        case openList(id: String)
        case showTuner
        case showPlan(recordingID: String)
    }

    @MainActor final class ShellLog: WidgetShellActions {
        var calls: [Call] = []

        func startRecording(source: ActionSource) { calls.append(.startRecording(source)) }
        func openRecordingPage(id: String, source: ActionSource) {
            calls.append(.openRecordingPage(id: id, source: source))
        }
        func playRecording(id: String, source: ActionSource) { calls.append(.playRecording(id: id, source: source)) }
        func playList(id: String, shuffled: Bool, fromTune: String?) {
            calls.append(.playList(id: id, shuffled: shuffled, fromTune: fromTune))
        }
        func openList(id: String) { calls.append(.openList(id: id)) }
        func showTuner() { calls.append(.showTuner) }
        func showPlan(forRecording id: String) { calls.append(.showPlan(recordingID: id)) }
    }

    private static func routed(_ request: WidgetRequest, playing: PlayingRecordings) -> [Call] {
        let shell = ShellLog()
        WidgetRequestRouter.route(request, playing: playing, to: shell)
        return shell.calls
    }

    @Test(
        arguments: [
            (WidgetRequest.record, [Call.startRecording(.widget)]),
            (
                .playRecording(id: "rec_1"),
                [.openRecordingPage(id: "rec_1", source: .widget), .playRecording(id: "rec_1", source: .widget)]
            ),
            (
                .playList(id: "list_1", shuffled: false),
                [.playList(id: "list_1", shuffled: false, fromTune: nil)]
            ),
            (
                .playList(id: "list_1", shuffled: true),
                [.playList(id: "list_1", shuffled: true, fromTune: nil)]
            ),
            (
                .playListFromTune(id: "list_1", tuneID: "tune_2"),
                [.playList(id: "list_1", shuffled: false, fromTune: "tune_2")]
            ),
            (.openList(id: "list_1"), [.openList(id: "list_1")]),
            (.openTuner, [.showTuner]),
            (.openApp, []),
        ] as [(WidgetRequest, [Call])])
    func eachRequestRunsItsShellAction(request: WidgetRequest, expected: [Call]) {
        #expect(Self.routed(request, playing: .unknown) == expected)
    }

    @Test func aRecordingThePlanHoldsBackOpensThePlanSheet() {
        #expect(
            Self.routed(.playRecording(id: "rec_1"), playing: .none) == [.showPlan(recordingID: "rec_1")])
    }

    /// Starting a recording holds the gate, so the widget's request never judges the room itself.
    @Test func recordingStartsThroughTheShellAtTheLimit() {
        #expect(Self.routed(.record, playing: .none) == [.startRecording(.widget)])
    }

    /// The plan never held it back, so a Premium account is not offered Premium.
    @Test func aDeletedRecordingDoesNotOpenThePlan() {
        let playing = PlayingRecordings.from([deleted(acceptedRecordings(1)[0])], limit: nil)
        #expect(
            Self.routed(.playRecording(id: "r1"), playing: playing) == [
                .openRecordingPage(id: "r1", source: .widget), .playRecording(id: "r1", source: .widget),
            ])
    }

    /// A tap that opens a locked app runs once the person unlocks it.
    @Test func aRequestWaitsWhileTheAppIsLocked() {
        let inbox = WidgetRequestInbox()
        inbox.post(.openTuner)
        func take(isLocked: Bool) -> WidgetRequest? {
            let phase = AppLockPhase.beneath(.active, isLocked: isLocked)
            return WidgetRequestRouter.takeRequest(from: inbox, planLoaded: true, sceneActive: phase == .active)
        }
        #expect(take(isLocked: true) == nil)
        #expect(take(isLocked: false) == .openTuner)
        #expect(take(isLocked: false) == nil)
    }

    /// Every window's shell watches the one inbox, so only the window in front takes a request.
    @Test func aRequestWaitsForTheLoadedPlanAndTheWindowInFront() {
        let inbox = WidgetRequestInbox()
        inbox.post(.record)
        #expect(WidgetRequestRouter.takeRequest(from: inbox, planLoaded: false, sceneActive: true) == nil)
        #expect(WidgetRequestRouter.takeRequest(from: inbox, planLoaded: true, sceneActive: false) == nil)
        #expect(WidgetRequestRouter.takeRequest(from: inbox, planLoaded: true, sceneActive: true) == .record)
        #expect(inbox.pending == nil)
    }

    /// The app's playability rules decide what a list plays on every plan.
    @Test func aListPlaysWithoutPremium() {
        #expect(
            Self.routed(.playList(id: "list_1", shuffled: false), playing: .none) == [
                .playList(id: "list_1", shuffled: false, fromTune: nil)
            ])
    }
}
