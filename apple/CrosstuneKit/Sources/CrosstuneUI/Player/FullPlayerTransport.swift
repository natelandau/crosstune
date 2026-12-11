/// What the full player's transport offers for what plays.
enum FullPlayerTransport: Equatable {
    /// Shuffle, previous, play and pause, next, and repeat: a list of more than one tune.
    case list
    /// Previous, play and pause, and next: a tune page of more than one source.
    case tune
    /// Previous and next alone, beside an embed whose own player plays, pauses, and seeks.
    case embedQueue
    /// Play and pause alone, with the 15-second skips when `skips`: one item.
    case single(skips: Bool)

    /// The transport for what `player` plays from `playback`, or nil for an embed played alone,
    /// whose own player holds every control.
    @MainActor static func of(_ player: PlayerModel, _ playback: PlaybackQueue?) -> FullPlayerTransport? {
        let source = playback.flatMap { $0.isActive && $0.count > 1 ? $0.source : nil }
        if player.embed != nil { return source == nil ? nil : .embedQueue }
        switch source {
        case .list?: return .list
        case .tune?: return .tune
        case nil: return .single(skips: player.item?.kind == .recording)
        }
    }
}
