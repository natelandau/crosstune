import CrosstuneStore
import CrosstuneTestSupport
import Testing

@Suite struct PlayingRecordingsTests {
    @Test(arguments: [
        (limit: Int?.none, deletes: true, holdsBack: false), (limit: 0, deletes: true, holdsBack: false),
        (limit: nil, deletes: false, holdsBack: false), (limit: 1, deletes: false, holdsBack: false),
        (limit: 0, deletes: false, holdsBack: true),
    ])
    func thePlanHoldsBackOnlyALiveRecordingPastTheLimit(limit: Int?, deletes: Bool, holdsBack: Bool) {
        let recording = acceptedRecordings(1)[0]
        let playing = PlayingRecordings.from([deletes ? deleted(recording) : recording], limit: limit)
        #expect(playing.holdsBack("r1") == holdsBack)
    }

    /// Of three recordings on a plan that plays one, the player holds `r2`, then `r3`, deleted.
    @Test func theLoadedRecordingPlaysPastTheLimitUnlessItIsDeleted() {
        var rows = acceptedRecordings(3)
        rows[2] = deleted(rows[2])
        let playing = PlayingRecordings.from(rows, limit: 1)
        let kept = playing.keeping(loaded: "r2")
        #expect(kept.plays("r2"))
        #expect(kept.holdsBack("r2") == false)
        #expect(kept.room == playing.room)
        #expect(playing.keeping(loaded: "r3").plays("r3") == false)
    }

    /// The limit comes from the server.
    @Test func aNegativeLimitPlaysNothing() {
        let playing = PlayingRecordings.from(acceptedRecordings(2), limit: -1)
        #expect(playing.plays("r1") == false)
        #expect(playing.room == 0)
    }

    /// Beside five recordings that fill the limit.
    @Test(arguments: [
        (splitFromID: String?.none, serverSeq: Int64(9), holdsBack: false),
        (splitFromID: nil, serverSeq: 0, holdsBack: false),
        (splitFromID: "r1", serverSeq: 0, holdsBack: true),
    ])
    func aFailedImportIsNotHeldBackUnlessItIsAHeldPiece(splitFromID: String?, serverSeq: Int64, holdsBack: Bool) {
        let failed = Recording(
            id: "failed", createdAt: noon, serverSeq: serverSeq, tuneID: nil, source: "microphone", state: "failed",
            splitFromID: splitFromID)
        #expect(PlayingRecordings.from(acceptedRecordings(5) + [failed], limit: 5).holdsBack("failed") == holdsBack)
    }
}
