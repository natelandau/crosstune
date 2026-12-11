import CrosstuneAudio
import CrosstuneCommands
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneUI

private struct Input: Decodable, Sendable {
    struct Step: Decodable, Sendable {
        let op: String
        let at: String?
        let elapsedMs: Int?
        let to: String?
        let items: [String]?
    }

    let source: String
    let items: [String]
    let `repeat`: String
    let steps: [Step]
}

private struct Expected: Decodable, Sendable {
    let after: [QueueState]
}

/// Where a queue stands after one step, as the shared cases write it.
private struct QueueState: Decodable, Equatable, Sendable, CustomStringConvertible {
    let current: String?
    let position: Int
    let count: Int
    let ended: Bool
    var restart: Bool?

    var description: String {
        "\(current ?? "nil") \(position)/\(count)\(ended ? " ended" : "")\(restart == true ? " restart" : "")"
    }
}

private struct CaseError: Error, CustomStringConvertible {
    let description: String
}

/// Offers nothing to the system, since no case presses a remote command.
@MainActor
private final class SilentCommands: TrackCommands {
    func enable(
        nextAvailable: Bool, previousAvailable: Bool, next: @escaping @MainActor () -> Void,
        previous: @escaping @MainActor () -> Void
    ) {}
    func setAvailable(next: Bool, previous: Bool) {}
    func disable() {}
}

/// Reads fixtures/play-queue, which the web client also reads, and runs every case through the
/// play order with the queue's rules, then through the queue itself.
@Suite struct SharedPlayQueueCases {
    fileprivate static let cases: [SharedCase<Input, Expected>] = SharedCases.loadOrTrap(
        "play-queue", platform: .apple, minimum: 22)

    private static func source(_ input: Input) throws -> QueueSource {
        switch input.source {
        case "list": return .list(id: "list1")
        case "tune": return .tune(id: "tune1")
        default:
            throw CaseError(description: "source \(input.source) is not one of [list, tune]")
        }
    }

    private static func repeatMode(_ input: Input) throws -> RepeatMode {
        guard let mode = RepeatMode(rawValue: input.repeat) else {
            throw CaseError(description: "repeat \(input.repeat) is not one of [off, list, one]")
        }
        return mode
    }

    @Test(arguments: cases)
    fileprivate func theOrderMovesLikeTheSharedCase(sharedCase: SharedCase<Input, Expected>) throws {
        let input = sharedCase.input
        let source = try Self.source(input)
        var mode = try Self.repeatMode(input)
        var rng = SplitMix64(seed: 1)
        var order = PlayQueueOrder(keys: [], shuffled: false, startAt: nil, using: &rng)
        var states: [QueueState] = []
        for step in input.steps {
            var ended = false
            var restart = false
            let playedRepeat = PlaybackQueue.playedRepeat(mode, for: source)
            switch step.op {
            case "start":
                order = PlayQueueOrder(keys: input.items, shuffled: false, startAt: step.at, using: &rng)
            case "next":
                ended = order.next(repeat: playedRepeat, using: &rng) == nil
            case "ended":
                ended = order.afterFinish(repeat: playedRepeat, using: &rng) == nil
            case "previous":
                let elapsed = TimeInterval(try #require(step.elapsedMs)) / 1000
                if PlaybackQueue.previousRestarts(elapsed: elapsed, position: order.position) {
                    restart = true
                } else {
                    _ = order.previous()
                }
            case "jump":
                #expect(order.jump(to: try #require(step.to)))
            case "follow":
                let items = try #require(step.items)
                order.follow(items, playable: Set(items), using: &rng)
            case "cycleRepeat":
                mode = PlaybackQueue.cycledRepeat(mode, for: source)
            case "endedByEmbed":
                break
            default:
                Issue.record("Unknown op \(step.op)")
            }
            states.append(
                QueueState(
                    current: order.current, position: order.position, count: order.count, ended: ended,
                    restart: restart ? true : nil))
        }
        #expect(states == sharedCase.expected.after, "\(sharedCase.name)")
    }

    @MainActor
    @Test(arguments: cases)
    fileprivate func theQueuePlaysLikeTheSharedCase(sharedCase: SharedCase<Input, Expected>) async throws {
        let input = sharedCase.input
        // A case about an embed plays every item as a link. A list keys its items by tune ID,
        // and a tune page keys a link as `link:<id>`.
        let playsEmbeds = input.steps.contains { $0.op == "endedByEmbed" }
        let source = try Self.source(input)
        let keysLinks: Bool = if case .tune = source { playsEmbeds } else { false }
        func queued(_ item: String) -> QueueKey { keysLinks ? TuneSourceKey.link(id: item).key : item }
        func item(_ key: QueueKey?) -> String? {
            guard case .link(let id)? = key.flatMap(TuneSourceKey.init) else { return key }
            return id
        }
        let defaults = TemporaryDefaults("SharedPlayQueueCases-\(sharedCase.name)")
        defaults.defaults.set(try Self.repeatMode(input).rawValue, forKey: PlaybackQueue.repeatKey)
        let audio = FakeAudio()
        // A length above zero, so each finish counts as an item that played.
        audio.duration = 60
        let player = PlayerModel(audio: audio)
        player.audioSource = { id in
            RecordingAudioFile(
                url: URL(filePath: "/tmp/\(id).m4a"), file: RecordingFile(id: id, localState: .downloaded))
        }
        let queue = PlaybackQueue(player: player, commands: SilentCommands(), defaults: defaults.defaults)
        queue.resolve = { _, key in
            if playsEmbeds, let id = item(key) {
                let url = "https://www.youtube.com/watch?v=dQw4w9WgXcQ"
                let link = RecordingLink(
                    id: id, tuneID: "tune1", url: url, provider: "youtube", providerRef: detectProvider(url).providerRef
                )
                return PlayerItem.link(link).map { PlaybackQueue.Turn(title: "Item \(id)", item: $0) }
            }
            let row = Recording(
                id: key, tuneID: "tune1", source: "microphone", addedAt: noon, label: "Recording \(key)",
                state: "ready")
            return PlaybackQueue.Turn(title: "Item \(key)", item: .recording(row, tuneTitle: nil))
        }

        func settled() async throws {
            try await eventually {
                !queue.isActive
                    || (queue.isSettled && (player.transport?.isPlaying == true || player.linkAudio == .embed))
            }
        }

        var states: [QueueState] = []
        for step in input.steps {
            var restart = false
            switch step.op {
            case "start":
                switch source {
                case .list(let id):
                    queue.startList(
                        listID: id, name: "Session", keys: input.items.map(queued), shuffled: false,
                        at: step.at.map(queued))
                case .tune(let id):
                    queue.startTune(
                        tuneID: id, title: "The Silver Spear", keys: input.items.map(queued),
                        at: step.at.map(queued))
                }
            case "next":
                queue.next()
            case "ended":
                audio.end(.finished)
            case "previous":
                audio.elapsed = TimeInterval(try #require(step.elapsedMs)) / 1000
                queue.previous()
                restart = audio.calls.last == "seek"
            case "jump":
                #expect(await queue.jump(to: queued(try #require(step.to))))
            case "follow":
                let items = try #require(step.items).map(queued)
                queue.follow(items, playable: Set(items))
            case "cycleRepeat":
                queue.cycleRepeat()
            case "endedByEmbed":
                #expect(player.linkAudio == .embed)
                // An embed's end never reaches the device's player. Should the player report an
                // end while the embed shows, the queue still holds.
                audio.end(.finished)
            default:
                Issue.record("Unknown op \(step.op)")
            }
            try await settled()
            if queue.isActive {
                states.append(
                    QueueState(
                        current: item(queue.currentKey), position: queue.position, count: queue.count, ended: false,
                        restart: restart ? true : nil))
            } else {
                // An ended queue lets go of its place and leaves the player on the item it ended on.
                let last = states.last
                states.append(
                    QueueState(
                        current: player.item?.id, position: last?.position ?? 0, count: last?.count ?? 0,
                        ended: true))
            }
        }
        #expect(states == sharedCase.expected.after, "\(sharedCase.name)")
    }
}
