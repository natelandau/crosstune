import CrosstuneAnalytics
import CrosstuneRecording
import CrosstuneRecordingActivity
import CrosstuneStore
import Foundation
import Observation
import SwiftUI

/// The state of the record sheet's recording, read off its ``Recorder``.
public enum RecordPhase: Equatable, Sendable {
    /// Waiting on microphone permission and the capture file.
    case starting
    case recording
    /// A call or another app took the microphone; the recording so far is kept.
    case interrupted
    case saving
    /// Saved with something to say about it, such as reaching the size limit.
    case saved
    /// Permission was refused, or the recording could not start or be saved.
    case notRecording
}

/// One recording in the record sheet: starts it when the sheet opens, and turns Stop and Cancel
/// into what the recorder does, as the web's record modal does.
@MainActor
@Observable
public final class RecordSheetModel {
    public static let title = "New recording"
    public static let startingMicrophone = "Starting the microphone"
    public static let interrupted = RecordingActivityText.interrupted
    public static let saving = RecordingActivityText.saving
    public static let saved = RecordingActivityText.saved
    public static let notRecording = RecordingActivityText.notRecording
    public static let interruptedMessage = """
        Recording interrupted. A call or another app took the microphone. Stop to keep what you \
        have, or resume when it is free.
        """
    public static let stop = RecordingActivityText.stop
    public static let resume = RecordingActivityText.resume
    public static let cancel = "Cancel"
    public static let done = "Done"
    public static let openSettings = "Open Settings"
    public static let discardTitle = "Discard this recording?"
    public static let discardMessage = "The recording is not saved."
    public static let discard = "Discard"
    public static let locationNoteTitle = "Save where you record"
    public static let locationNoteBody = "Crosstune adds the location to each recording, so you can find it later."
    public static let continueToLocation = "Continue"

    /// How a recording ended, once the sheet should close.
    public enum Outcome: Equatable, Sendable {
        /// Saved as this recording.
        case saved(recordingID: String)
        /// Discarded, or never started.
        case dropped
    }

    public let recorder: Recorder
    public let tuneID: String?
    /// Where the recording was asked for.
    public let source: ActionSource
    private let analytics: AnalyticsClient
    private let locationAccess: LocationAccess?
    private let places: RecordingPlaces?
    /// True while the sheet says why it will ask for location, before the system prompt does.
    /// Shown only while the device has never been asked.
    public private(set) var asksLocation = false
    /// Set once Continue is pressed, so a second press asks nothing more.
    public private(set) var isContinuing = false
    /// Set once the sheet has gone, so an answer to the prompt that comes later starts nothing.
    private var isGone = false
    /// Set once the recording's save or discard is reported, so a recording is reported ending once.
    private var reportedEnd = false
    /// The saved recording's report to the window's places, which a test waits for.
    @ObservationIgnored private(set) var placesReport: Task<Void, Never>?
    /// The title of the tune the recording is filed under, once read; nil for an unfiled recording.
    public private(set) var tuneTitle: String?
    private let recentRecording: RecentRecording?
    /// Set once the sheet should close.
    public private(set) var outcome: Outcome?
    /// True while the discard confirmation is up.
    public var confirmsDiscard = false

    /// True once the sheet has shown and taken the recorder. A sheet that never showed, as
    /// when another sheet was already up, holds nothing to give back.
    public private(set) var holdsRecorder = false
    private var hasAppeared = false
    private var hasBegun = false
    private var startEnded = false
    /// Set by the first Stop or Cancel, so a second press in the same moment does nothing.
    private var ending = false

    #if DEBUG
        /// Shows the sheet in this phase with the recorder idle, for looking at a layout that
        /// otherwise needs a microphone or a phone call.
        var samplePhase: RecordPhase?
    #endif

    init(
        recorder: Recorder, tuneID: String?, recentRecording: RecentRecording? = nil, source: ActionSource = .anyScreen,
        analytics: AnalyticsClient = .noop, locationAccess: LocationAccess? = nil, places: RecordingPlaces? = nil
    ) {
        self.recorder = recorder
        self.tuneID = tuneID
        self.recentRecording = recentRecording
        self.source = source
        self.analytics = analytics
        self.locationAccess = locationAccess
        self.places = places
    }

    /// Reads the title of the tune the recording is filed under, for the sheet's "Filing under" line.
    public func loadTuneTitle(from store: CrosstuneStore) async {
        guard let tuneID else { return }
        let title = try? await store.read { db in
            try Tune.fetchOne(db, key: tuneID).flatMap { $0.deletedAt == nil ? $0.title : nil }
        }
        tuneTitle = title
    }

    /// Marks the saved recording as the one to highlight where it landed. Nothing when none saved.
    public func markRecent() {
        guard phase == .saved, let id = recorder.savedRecordingID else { return }
        recentRecording?.mark(id)
    }

    public var phase: RecordPhase {
        #if DEBUG
            if let samplePhase { return samplePhase }
        #endif
        // Until this sheet's start runs, the recorder still describes the last recording.
        guard hasBegun else { return .starting }
        if recorder.isStarting { return .starting }
        switch recorder.state {
        case .recording: return .recording
        case .paused: return .interrupted
        case .finishing: return .saving
        case .idle:
            if recorder.savedRecordingID != nil { return .saved }
            return startEnded || recorder.errorMessage != nil ? .notRecording : .starting
        }
    }

    public var status: String {
        switch phase {
        case .starting: Self.startingMicrophone
        case .recording: RecordingText.recording
        case .interrupted: Self.interrupted
        case .saving: Self.saving
        case .saved: Self.saved
        case .notRecording: Self.notRecording
        }
    }

    /// True while there is a recording to lose: the sheet refuses a swipe away and Cancel asks first.
    public var isLive: Bool {
        [.starting, .recording, .interrupted].contains(phase)
    }

    /// True while a swipe away would lose a recording or a save. The location note holds no recording yet,
    /// so it leaves nothing to lose.
    public var blocksSwipeDismiss: Bool {
        !asksLocation && (isLive || phase == .saving)
    }

    /// True once audio is being captured, so a discard has something to ask about.
    public var hasStarted: Bool {
        phase == .recording || phase == .interrupted
    }

    public var showsTimer: Bool {
        hasStarted || phase == .saving || phase == .saved
    }

    /// Whole milliseconds captured, for the timer.
    public var elapsedMilliseconds: Int64 {
        Int64((recorder.elapsed * 1000).rounded())
    }

    /// What went wrong, or what a saved recording has to say. Nil while all is well.
    public var message: String? {
        guard hasBegun else { return nil }
        return recorder.errorMessage
    }

    public var canResume: Bool {
        phase == .interrupted && recorder.resumeAvailable
    }

    /// Takes the recorder with `claim` and starts, once the sheet shows. Closes at once when
    /// another window's sheet got the recorder first. A device never asked for location shows
    /// the location note instead, and starts on Continue. With Location Services off for the
    /// whole device there is no prompt to lead to, so the recording starts at once.
    public func open(claim: @MainActor () -> Bool) async {
        guard !hasAppeared else { return }
        hasAppeared = true
        guard claim() else {
            outcome = .dropped
            return
        }
        holdsRecorder = true
        // Allowed access never shows the note, so only another status waits on the device-wide
        // switch before the recording starts.
        if let locationAccess, locationAccess.status != .allowed {
            await locationAccess.refresh()
            guard outcome == nil, !isGone else { return }
            if locationAccess.status == .notDetermined {
                asksLocation = true
                return
            }
        }
        await begin()
    }

    /// Continue on the location note: shows the system prompt, waits for its answer, then starts
    /// the recording whatever the answer was. The note offers no way past the prompt, since App
    /// Review requires a message shown before it to lead to it.
    public func continueFromLocationNote() async {
        guard asksLocation, !isContinuing else { return }
        isContinuing = true
        await locationAccess?.requestAccess()
        asksLocation = false
        guard outcome == nil, !isGone else { return }
        await begin()
    }

    /// Gives up the recorder once the sheet has gone. True when this sheet held it, so the
    /// caller releases it exactly once.
    public func releaseRecorder() -> Bool {
        guard holdsRecorder else { return false }
        holdsRecorder = false
        return true
    }

    /// True while the sheet was asked for but has not shown, as when another sheet was up;
    /// asking again replaces it.
    public var isPending: Bool { !hasAppeared }

    /// True when the sheet closed on a saved recording with no tune. A recording started from a tune is
    /// saved under the tune whose screen is already open, so only an unfiled one moves the
    /// musician, to the recordings where it landed. A sheet swiped away after a save with a
    /// note counts, since the recording is saved all the same.
    public var landsOnRecordings: Bool {
        guard tuneID == nil else { return false }
        if case .saved = outcome { return true }
        return outcome == nil && phase == .saved
    }

    /// Starts the recording, filed under the sheet's tune. Call once, when the sheet opens.
    func begin() async {
        guard !hasBegun else { return }
        hasBegun = true
        await recorder.start(tuneID: tuneID)
        startEnded = true
        if recorder.state == .recording { analytics.send(.recordingStarted(source: source)) }
        if recorder.permissionDenied { analytics.send(.microphoneDenied(source: source)) }
    }

    /// Stops and saves the recording. The sheet closes unless the save has something to say.
    public func stop() async {
        guard !ending, hasStarted else { return }
        ending = true
        await recorder.stop()
        ending = false
        settle()
    }

    /// Reads a recording the recorder ended on its own, as at the size limit.
    public func settle() {
        reportSaved()
        guard outcome == nil, phase == .saved, let id = recorder.savedRecordingID else { return }
        if recorder.errorMessage == nil { outcome = .saved(recordingID: id) }
    }

    public func resume() async {
        await recorder.resume()
    }

    /// Cancel: asks first once audio is captured; before that there is nothing to lose.
    public func cancel() async {
        guard !ending, isLive else { return }
        if hasStarted {
            confirmsDiscard = true
        } else {
            await discard()
        }
    }

    /// Throws the recording away and closes, or keeps the sheet open to say the discard failed.
    public func discard() async {
        guard !ending else { return }
        ending = true
        let captured = hasStarted
        await recorder.discard()
        ending = false
        // Before the recording begins, the recorder's message is an earlier recording's.
        guard recorder.errorMessage == nil || !hasBegun else { return }
        outcome = .dropped
        if captured, !reportedEnd {
            reportedEnd = true
            analytics.send(.recordingDiscarded(seconds: recorder.elapsed))
        }
    }

    /// Done, once there is nothing live left: closes on what the recording came to.
    public func finish() {
        guard !isLive, phase != .saving else { return }
        reportSaved()
        if let id = recorder.savedRecordingID, phase == .saved {
            outcome = .saved(recordingID: id)
        } else {
            outcome = .dropped
        }
    }

    /// The sheet went away without Stop or Cancel, as when its window closed. A live recording is
    /// kept rather than lost.
    public func abandon() async {
        isGone = true
        guard outcome == nil else { return }
        if isLive { await recorder.stop() }
        reportSaved()
    }

    private func reportSaved() {
        guard !reportedEnd, phase == .saved, let recordingID = recorder.savedRecordingID else { return }
        reportedEnd = true
        analytics.send(.recordingSaved(seconds: recorder.elapsed, recordingID: recordingID, tuneID: tuneID))
        // Apart from the sheet, which closes on the save whatever the plan says.
        if let places { placesReport = Task { await places.saved([recordingID]) } }
    }
}
