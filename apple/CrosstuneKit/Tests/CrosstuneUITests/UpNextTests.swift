import CrosstuneAudio
import CrosstuneCommands
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

import struct CrosstuneAnalytics.AnalyticsClient

@testable import CrosstuneUI

private let session = SampleCatalog.lists[0]
/// The session list's tunes, in stored order.
private let sessionTunes = [0, 1, 2, 5, 6].map { SampleCatalog.entries[$0].tune }
private let soldiersJoy = SampleCatalog.entries[0].tune
/// Soldier's Joy's page: its recording, then its two links.
private let soldiersJoySources = [
    TuneSourceKey.recording(id: SampleCatalog.recordings[0].recording.id).key,
    TuneSourceKey.link(id: SampleCatalog.links[0].id).key,
    TuneSourceKey.link(id: SampleCatalog.links[1].id).key,
]

private final class QuietTrackCommands: TrackCommands {
    func enable(
        nextAvailable: Bool, previousAvailable: Bool, next: @escaping @MainActor () -> Void,
        previous: @escaping @MainActor () -> Void
    ) {}
    func setAvailable(next: Bool, previous: Bool) {}
    func disable() {}
}

@MainActor
@Suite final class UpNextTests {
    private let root = TemporaryRoot()
    private let suite = TemporaryDefaults("UpNextTests")

    /// A player whose recordings load and play, and a queue whose every key is recording r<key>.
    /// With `store`, the queue follows its playing list there, which Up Next shows.
    private func playingQueue(following store: CrosstuneStore? = nil) -> (PlayerModel, PlaybackQueue) {
        let player = PlayerModel(audio: FakeAudio())
        player.audioSource = {
            RecordingAudioFile(
                url: URL(filePath: "/tmp/\($0).m4a"), file: RecordingFile(id: $0, localState: .downloaded))
        }
        let playback = PlaybackQueue(player: player, commands: QuietTrackCommands(), defaults: suite.defaults)
        if let store { playback.attach(to: store, online: { true }) }
        playback.resolve = { _, key in
            PlaybackQueue.Turn(title: key, item: PlayerItem(kind: .recording, id: "r\(key)", title: key))
        }
        return (player, playback)
    }

    /// The session list playing `keys` from its tune at `start`, shuffled or not, and Up Next over
    /// it once it has read the list.
    private func playingSession(
        _ store: CrosstuneStore, keys: [QueueKey] = sessionTunes.map(\.id), shuffled: Bool = false, at start: Int = 0,
        analytics: AnalyticsClient = .noop, sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> (PlaybackQueue, UpNextModel) {
        let (player, playback) = playingQueue(following: store)
        playback.startList(
            listID: session.id, name: session.name, keys: keys, shuffled: shuffled, at: sessionTunes[start].id)
        try await eventually(sourceLocation: sourceLocation) { player.item?.id == "r\(sessionTunes[start].id)" }
        let model = UpNextModel(
            playback: playback, source: .list(id: session.id), store: store, analytics: analytics)
        try await eventually(sourceLocation: sourceLocation) { model.nowPlaying != nil && !model.upcoming.isEmpty }
        return (playback, model)
    }

    private func storedTitles(_ store: CrosstuneStore) async throws -> [String] {
        try await store.read { db in try ListContents.fetch(db, listID: session.id)?.entries.map(\.tune.title) ?? [] }
    }

    private func titles(_ items: [UpNextModel.Item]) -> [String] {
        items.map { item in
            if case .tune(let entry) = item.content { entry.tune.title } else { item.key }
        }
    }

    /// A drag lands among the Up Next rows, which start after the playing tune and hold the
    /// tunes the queue passes over, and a screen reader hears the place among those rows.
    @Test(
        arguments: [
            // From the first tune, the first row to the bottom.
            (0, nil, 0, 4, [0, 2, 3, 4, 1], "Moved Cluck Old Hen to position 4 of 4"),
            // From the second tune, with Tam Lin passed over, the last row to the top.
            (1, 3, 2, 0, [0, 1, 4, 2, 3], "Moved Blackberry Blossom to position 1 of 3"),
        ] as [(Int, Int?, Int, Int, [Int], String)])
    func draggingInUpNextReordersTheList(
        start: Int, passedOver: Int?, from: Int, offset: Int, order: [Int], announcement: String
    ) async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let keys = sessionTunes.indices.filter { $0 != passedOver }.map { sessionTunes[$0].id }
        let (playback, model) = try await playingSession(store, keys: keys, at: start)
        #expect(titles(model.upcoming) == sessionTunes[(start + 1)...].map(\.title))

        model.move(fromOffsets: [from], toOffset: offset)

        let expected = order.map { sessionTunes[$0].title }
        #expect(titles(model.upcoming) == Array(expected[(start + 1)...]), "shown before the write lands")
        #expect(model.announcement?.text == announcement)
        try await eventually { try await storedTitles(store) == expected }
        playback.end(.closed)
    }

    @Test func removeFromListInUpNextRemovesTheTune() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let (playback, model) = try await playingSession(store)

        await model.remove(try #require(model.upcoming.first))

        try await eventually {
            try await storedTitles(store) == ["Soldier's Joy", "Kitchen Girl", "Tam Lin", "Blackberry Blossom"]
        }
        try await eventually { titles(model.upcoming) == ["Kitchen Girl", "Tam Lin", "Blackberry Blossom"] }
        playback.end(.closed)
    }

    /// A reorder or a removal made in Up Next reports the player as where it was made.
    @Test func editsInUpNextReportThePlayerAsTheirSource() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let sink = RecordingAnalyticsSink()
        let (playback, model) = try await playingSession(store, analytics: sink.client)

        model.move(fromOffsets: [0], toOffset: 2)
        try await eventually { sink.captures.contains { $0.name == "list_reordered" } }
        await model.remove(try #require(model.upcoming.last))

        #expect(
            sink.captures == [
                .init(
                    name: "list_reordered", properties: ["list_id": .string(session.id), "source": .string("player")]),
                .init(
                    name: "tunes_removed_from_list",
                    properties: [
                        "list_id": .string(session.id), "count_bucket": .string("1-9"), "source": .string("player"),
                    ]),
            ])
        playback.end(.closed)
    }

    /// A shuffled list shows its play order, and a tune page its sources in page order, neither
    /// of which Up Next may change: the list or the tune page owns it.
    @Test(arguments: [true, false])
    func upNextIsReadOnlyWithShuffleOnAndForATune(shuffledList: Bool) async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let playback: PlaybackQueue
        let model: UpNextModel
        if shuffledList {
            (playback, model) = try await playingSession(store, shuffled: true)
        } else {
            let player: PlayerModel
            (player, playback) = playingQueue()
            playback.startTune(tuneID: soldiersJoy.id, title: soldiersJoy.title, keys: soldiersJoySources)
            try await eventually { player.item?.id == "r\(soldiersJoySources[0])" }
            model = UpNextModel(playback: playback, source: .tune(id: soldiersJoy.id), store: store)
            try await eventually { model.nowPlaying != nil && model.upcoming.count == 2 }
            #expect(model.upcoming.map(\.key) == Array(soldiersJoySources.dropFirst()))
        }
        #expect(model.upcoming.map(\.key) == playback.upcomingKeys)
        let shown = model.upcoming.map(\.key)

        #expect(model.isEditable == false)
        model.move(fromOffsets: [0], toOffset: model.upcoming.count)
        #expect(model.upcoming.map(\.key) == shown)
        playback.end(.closed)
    }

    @Test func aTapJumps() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let (playback, model) = try await playingSession(store)
        let tapped = model.upcoming[1]

        await model.jump(to: tapped)

        #expect(playback.currentKey == tapped.key)
        try await eventually { model.nowPlaying?.key == tapped.key }
        #expect(titles(model.upcoming) == ["Tam Lin", "Blackberry Blossom"])
        playback.end(.closed)
    }

    /// The playing tune stays under Now Playing once the list drops it, whether Up Next was open
    /// before the drop or opened after it.
    @Test(arguments: [true, false])
    func nowPlayingKeepsATuneTheListDropped(openedBefore: Bool) async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let playing = sessionTunes[0].id
        let (player, playback) = playingQueue(following: store)
        playback.startList(listID: session.id, name: session.name, keys: sessionTunes.map(\.id), shuffled: false)
        try await eventually { player.item?.id == "r\(playing)" }
        var model: UpNextModel?
        if openedBefore {
            let opened = UpNextModel(playback: playback, source: .list(id: session.id), store: store)
            try await eventually { opened.nowPlaying != nil }
            model = opened
        }

        // The playing tune and the one after it, in one write, so a read shows both gone.
        try await store.write { writer in
            try writer.removeFromList("sample_item_session_0")
            try writer.removeFromList("sample_item_session_1")
        }
        let upNext = model ?? UpNextModel(playback: playback, source: .list(id: session.id), store: store)

        try await eventually { titles(upNext.upcoming) == ["Kitchen Girl", "Tam Lin", "Blackberry Blossom"] }
        #expect(upNext.nowPlaying?.key == playing)
        playback.end(.closed)
    }

    /// Shuffled, the play order. Otherwise the list from after the playing tune, or, once the
    /// list has dropped the playing tune, from the first tune still to play that it holds.
    @Test(
        arguments: [
            (["a", "b", "c", "d"], ["d", "c"], "b", true, ["d", "c"]),
            (["a", "b", "c", "d"], ["d"], "b", false, ["c", "d"]),
            (["a", "c", "d"], ["c", "d"], "b", false, ["c", "d"]),
            (["a", "c", "d"], ["e"], "b", false, []),
        ] as [([QueueKey], [QueueKey], QueueKey, Bool, [QueueKey])])
    func listsWhatComesNext(
        source: [QueueKey], ahead: [QueueKey], current: QueueKey, shuffled: Bool, upcoming: [QueueKey]
    ) {
        #expect(
            UpNextModel.upcomingKeys(source: source, ahead: ahead, current: current, shuffled: shuffled) == upcoming)
    }

    /// Up Next shows for a source of more than one item, counting one the queue passes over.
    @Test func offersUpNextForASourceOfMoreThanOneItem() async throws {
        let (player, playback) = playingQueue()
        #expect(playback.offersUpNext == false)
        playback.startList(listID: session.id, name: session.name, keys: ["a"], shuffled: false)
        try await eventually { player.item?.id == "ra" }
        #expect(playback.offersUpNext == false)

        playback.follow(["a", "b"], playable: ["a"])

        #expect(playback.count == 1)
        #expect(playback.offersUpNext)
        playback.end(.closed)
        #expect(playback.offersUpNext == false)
    }

    /// A tune the queue passes over still shows in its place in the list, marked as not playing.
    /// Tam Lin has nothing this device can play.
    @Test func showsATuneThatCannotPlayAsPassedOver() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let cannotPlay = sessionTunes[3].id
        let (playback, model) = try await playingSession(store)
        try await eventually { model.upcoming.contains(where: \.isPassedOver) }

        #expect(model.upcoming.map(\.key) == Array(sessionTunes.map(\.id).dropFirst()))
        #expect(model.upcoming.filter(\.isPassedOver).map(\.key) == [cannotPlay])
        playback.end(.closed)
    }
}
