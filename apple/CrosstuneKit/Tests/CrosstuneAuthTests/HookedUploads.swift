import CrosstuneSync
import Foundation

/// A transport that runs its hooks, counts the handlers attached, and does nothing else.
@MainActor
final class HookedUploads: RecordingUploadTransport {
    /// Runs when leaving cancels the user's uploads, which is after Clerk ended the session and
    /// before the folder is checked.
    var onCancelAll: () async throws -> Void = {}
    /// Runs with the users whose uploads stay when every other user's are cancelled.
    var onCancelOthers: (Set<String>) -> Void = { _ in }
    private(set) var hookFailure: (any Error)?
    private(set) var attachCount = 0

    func startPut(_ tag: UploadTaskTag, file: URL, contentType: String) {}
    func startConfirm(_ tag: UploadTaskTag, token: String) {}
    func runningRecordingIDs(userID: String) async -> Set<String> { [] }
    func cancel(recordingIDs: Set<String>, userID: String) async {}
    func cancelAll(userID: String) async {
        do { try await onCancelAll() } catch { hookFailure = error }
    }
    func cancelAll(exceptUserIDs userIDs: Set<String>) async { onCancelOthers(userIDs) }
    func attach(
        userID: String, handler: @escaping @MainActor (UploadEvent) async -> Void
    ) -> UploadHandlerAttachment {
        attachCount += 1
        return UploadHandlerAttachment(userID: userID)
    }
    func detach(_ attachment: UploadHandlerAttachment) {}
}
