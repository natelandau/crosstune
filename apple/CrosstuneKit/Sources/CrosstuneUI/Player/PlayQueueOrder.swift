import CrosstuneAnalytics

/// What a list does when a tune ends.
public enum RepeatMode: String, CaseIterable, Sendable {
    case off, list, one
}

extension CrosstuneAnalytics.RepeatMode {
    init(_ mode: CrosstuneUI.RepeatMode) {
        self =
            switch mode {
            case .off: .off
            case .list: .list
            case .one: .tune
            }
    }
}

/// What a queue plays from: a list's tunes, or the sources on a tune page.
public enum QueueSource: Hashable, Sendable {
    case list(id: String)
    case tune(id: String)

    /// Whether the source takes the musician's shuffle and repeat. A tune page's sources play
    /// once, in page order.
    var hasShuffleAndRepeat: Bool {
        if case .list = self { true } else { false }
    }

    /// The kind of queue analytics names the source.
    var analyticsQueue: CrosstuneAnalytics.PlaybackQueue {
        if case .list = self { .playlist } else { .tune }
    }

    /// Where analytics says a play of the source was started.
    var analyticsSource: ActionSource {
        if case .list = self { .list } else { .tune }
    }
}

/// One item of a queue, in the format the web client writes. A list's key is the tune's ID; a
/// tune page's key names the recording or link, as ``TuneSourceKey`` builds it.
public typealias QueueKey = String

/// A tune page source as a queue key names it: `recording:<id>` or `link:<id>`.
public enum TuneSourceKey: Hashable, Sendable {
    case recording(id: String)
    case link(id: String)

    private static let recordingPrefix = "recording:"
    private static let linkPrefix = "link:"

    /// Nil for a key that names neither a recording nor a link.
    public init?(_ key: QueueKey) {
        if key.hasPrefix(Self.recordingPrefix) {
            self = .recording(id: String(key.dropFirst(Self.recordingPrefix.count)))
        } else if key.hasPrefix(Self.linkPrefix) {
            self = .link(id: String(key.dropFirst(Self.linkPrefix.count)))
        } else {
            return nil
        }
    }

    /// The key of the source `item` loads.
    public init(_ item: PlayerItem) {
        switch item.kind {
        case .recording: self = .recording(id: item.id)
        case .link: self = .link(id: item.id)
        }
    }

    public var key: QueueKey {
        switch self {
        case .recording(let id): Self.recordingPrefix + id
        case .link(let id): Self.linkPrefix + id
        }
    }
}

/// The order a queue's items play in, where playback is in it, and how it moves on repeat and
/// shuffle and when its source changes. It holds keys only, each at most once; what each key
/// plays is the caller's concern.
struct PlayQueueOrder {
    /// The source's order, with a current item the source dropped still in its old place.
    private var sourceOrder: [QueueKey]
    private var queue: [QueueKey]
    private var index: Int
    private var shuffled: Bool
    /// The current item after its source dropped it. It stays, counted, until playback moves
    /// off it, so the item playing never jumps place.
    private var removedCurrent: QueueKey?

    /// The item that is playing, or nil for an empty queue.
    var current: QueueKey? { queue.indices.contains(index) ? queue[index] : nil }
    /// The current item's place in the queue, counting from 1. Zero for an empty queue.
    var position: Int { queue.isEmpty ? 0 : index + 1 }
    var count: Int { queue.count }
    /// The items after the current one, in play order, without a repeat's wrap.
    var ahead: [QueueKey] { queue.indices.contains(index) ? Array(queue[(index + 1)...]) : [] }

    /// Starts at `startAt` when the source holds it. Otherwise an unshuffled queue starts at the
    /// first item and a shuffled one at a random item. A key listed twice plays once, where it
    /// first appears.
    init(keys: [QueueKey], shuffled: Bool, startAt: QueueKey?, using rng: inout some RandomNumberGenerator) {
        var seen = Set<QueueKey>()
        let keys = keys.filter { seen.insert($0).inserted }
        sourceOrder = keys
        self.shuffled = shuffled
        index = 0
        queue = keys
        let start = startAt.flatMap { keys.contains($0) ? $0 : nil }
        if shuffled {
            queue = Self.shuffle(keys, using: &rng)
            if let start, let at = queue.firstIndex(of: start) { queue.swapAt(0, at) }
        } else if let start, let at = keys.firstIndex(of: start) {
            index = at
        }
    }

    /// The item after the current one ends on its own. Repeat one replays it, unless the source
    /// dropped it, when playback moves on as a skip does.
    mutating func afterFinish(repeat mode: RepeatMode, using rng: inout some RandomNumberGenerator) -> QueueKey? {
        mode == .one && removedCurrent == nil ? current : next(repeat: mode, using: &rng)
    }

    /// The item after a skip. A skip leaves the item, so repeat one moves on as repeat list does.
    /// Nil at the end of the queue with repeat off, leaving the position on the last item.
    mutating func next(repeat mode: RepeatMode, using rng: inout some RandomNumberGenerator) -> QueueKey? {
        guard !queue.isEmpty else { return nil }
        if index + 1 < queue.count {
            index += 1
            forgetRemovedCurrent()
            return current
        }
        guard mode != .off, let left = current else { return nil }
        index = 0
        forgetRemovedCurrent()
        guard !queue.isEmpty else { return nil }
        if shuffled {
            queue = Self.shuffle(queue, avoidingFirst: left, using: &rng)
        }
        return current
    }

    /// Whether a skip moves to another item: one follows, or repeat wraps to another.
    func hasNext(repeat mode: RepeatMode) -> Bool {
        index + 1 < queue.count || (mode != .off && queue.count > 1)
    }

    /// The item a skip moves to, without moving. Nil at the end with repeat off, and at the end
    /// of a shuffled queue, which reshuffles only when it gets there.
    func upcoming(repeat mode: RepeatMode) -> QueueKey? {
        if index + 1 < queue.count { return queue[index + 1] }
        guard mode != .off, !shuffled else { return nil }
        return queue.first { $0 != removedCurrent }
    }

    /// The previous item, or the first item again when already there.
    mutating func previous() -> QueueKey? {
        if index > 0 {
            index -= 1
            forgetRemovedCurrent()
        }
        return current
    }

    /// Moves to an item in the queue. False, and no move, when the queue lacks it.
    mutating func jump(to key: QueueKey) -> Bool {
        guard let at = queue.firstIndex(of: key) else { return false }
        if at != index {
            index = at
            forgetRemovedCurrent()
        }
        return true
    }

    /// Shuffling keeps the items already played and the current one where they are, and
    /// shuffles only the items still to come. Unshuffling returns to source order from the
    /// current item.
    mutating func setShuffled(_ on: Bool, using rng: inout some RandomNumberGenerator) {
        guard on != shuffled else { return }
        let playing = current
        shuffled = on
        if on {
            guard !queue.isEmpty else { return }
            let ahead = index + 1
            queue = Array(queue[..<ahead]) + Self.shuffle(Array(queue[ahead...]), using: &rng)
        } else {
            queue = sourceOrder
            index = playing.flatMap { queue.firstIndex(of: $0) } ?? 0
        }
    }

    /// Takes the source's new order of `keys`, every item it holds. The current item keeps
    /// playing. An item already queued stays while the source holds it, playable now or not, and
    /// is passed over when its turn comes; an added item joins only when it is in `playable`.
    /// Unshuffled, the queue takes the source's order. Shuffled, a removed item leaves, an added
    /// one goes to a random place after the current item, and a reorder changes nothing. A
    /// current item the source dropped stays where it was until playback moves off it.
    mutating func follow(
        _ keys: [QueueKey], playable: Set<QueueKey>, using rng: inout some RandomNumberGenerator
    ) {
        let queued = Set(queue)
        var seen = Set<QueueKey>()
        let keys = keys.filter { (queued.contains($0) || playable.contains($0)) && seen.insert($0).inserted }
        let playing = current
        if let playing, !seen.contains(playing) {
            removedCurrent = playing
            sourceOrder = Self.insert(playing, into: keys, keepingPlaceIn: sourceOrder)
        } else {
            removedCurrent = nil
            sourceOrder = keys
        }
        guard shuffled else {
            queue = sourceOrder
            index = playing.flatMap { queue.firstIndex(of: $0) } ?? 0
            return
        }
        let known = Set(queue)
        queue.removeAll { !seen.contains($0) && $0 != removedCurrent }
        index = playing.flatMap { queue.firstIndex(of: $0) } ?? 0
        for key in keys where !known.contains(key) {
            let after = queue.isEmpty ? 0 : index + 1
            queue.insert(key, at: Int.random(in: after...queue.count, using: &rng))
        }
    }

    /// Drops the item the source removed once playback has moved off it.
    private mutating func forgetRemovedCurrent() {
        guard let removed = removedCurrent, current != removed || queue.count == 1 else { return }
        removedCurrent = nil
        sourceOrder.removeAll { $0 == removed }
        guard let at = queue.firstIndex(of: removed) else { return }
        queue.remove(at: at)
        if at < index { index -= 1 }
    }

    /// `keys` with `key` put back before the first item that followed it in `old` and is still
    /// in `keys`, or at the end when none is.
    private static func insert(_ key: QueueKey, into keys: [QueueKey], keepingPlaceIn old: [QueueKey]) -> [QueueKey] {
        var keys = keys
        let present = Set(keys)
        let following = old.firstIndex(of: key).map { old[($0 + 1)...] } ?? []
        if let next = following.first(where: present.contains), let at = keys.firstIndex(of: next) {
            keys.insert(key, at: at)
        } else {
            keys.append(key)
        }
        return keys
    }

    /// A Fisher-Yates shuffle. With `avoidingFirst`, a queue of two or more items never opens
    /// with that item; it swaps into a random later slot, so the result is bounded.
    private static func shuffle(
        _ keys: [QueueKey], avoidingFirst last: QueueKey? = nil, using rng: inout some RandomNumberGenerator
    ) -> [QueueKey] {
        var keys = keys
        for i in keys.indices.reversed() where i > 0 {
            keys.swapAt(i, Int.random(in: 0...i, using: &rng))
        }
        if let last, keys.count > 1, keys[0] == last {
            keys.swapAt(0, Int.random(in: 1..<keys.count, using: &rng))
        }
        return keys
    }
}
