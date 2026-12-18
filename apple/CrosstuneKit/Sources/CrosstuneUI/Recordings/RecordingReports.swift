import CrosstuneAnalytics
import CrosstuneAudio
import CrosstuneStore
import CrosstuneSync
import Foundation

extension FailureReason {
    /// The reason an error maps to. Never carries the error's own text.
    init(_ error: any Error) {
        switch error {
        case is URLError: self = .network
        case let error as CocoaError where error.code == .fileWriteOutOfSpace: self = .storageFull
        case let error as POSIXError where error.code == .ENOSPC: self = .storageFull
        default: self = .other
        }
    }
}

extension AnalyticsClient {
    /// A recording put under `tuneID`, after the write lands. `recording` is how it was before.
    func recordingFiled(_ recording: Recording, under tuneID: String) {
        send(
            .recordingFiled(
                from: recording.tuneID == nil ? .unfiled : .otherTune, origin: RecordingOrigin(recording),
                recordingID: recording.id, tuneID: tuneID))
    }

    func recordingUnfiled(_ recording: Recording) {
        send(.recordingUnfiled(origin: RecordingOrigin(recording), recordingID: recording.id))
    }

    func recordingRenamed(_ recording: Recording) {
        send(.recordingRenamed(origin: RecordingOrigin(recording), recordingID: recording.id))
    }

    /// The details an edit changed, by name only. An edit that changed none reports nothing.
    func recordingDetailsEdited(_ recording: Recording, fields: [RecordingDetailField]) {
        guard !fields.isEmpty else { return }
        send(
            .recordingDetailsEdited(
                fieldsChanged: fields, origin: RecordingOrigin(recording), recordingID: recording.id))
    }

    func recordingLocationSet(_ recording: Recording, method: LocationMethod, replaced: Bool) {
        send(.recordingLocationSet(recordingID: recording.id, method: method, replaced: replaced))
    }

    func recordingLocationCleared(_ recording: Recording) {
        send(.recordingLocationCleared(recordingID: recording.id))
    }

    /// Never the location's name or point.
    func savedLocationCreated(_ method: SavedLocationMethod) {
        send(.savedLocationCreated(method: method))
    }

    func locationOpenedInMaps() {
        send(.locationOpenedInMaps)
    }

    func recordingDeleted(_ recording: Recording) {
        send(.recordingDeleted(origin: RecordingOrigin(recording), recordingID: recording.id))
    }

    /// A link followed out to its provider's own site.
    func linkOpened(_ link: RecordingLink) {
        linkOpened(provider: link.provider, linkID: link.id)
    }

    /// A link stored with `provider` followed out to its provider's own site.
    func linkOpened(provider: String, linkID: String) {
        send(.linkOpenedExternally(service: LinkService(provider: provider), linkID: linkID))
    }

    /// The answer to Apple Music's access prompt. A prompt still unanswered reports nothing.
    func appleMusicAnswered(_ state: AppleMusicAccessState) {
        guard state != .notAsked else { return }
        send(.appleMusicAuthorized(granted: state != .declined))
    }
}
