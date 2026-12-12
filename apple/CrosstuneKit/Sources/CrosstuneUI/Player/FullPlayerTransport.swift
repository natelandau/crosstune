/// What the full player's transport offers for what plays.
enum FullPlayerTransport: Equatable {
    /// Shuffle, previous, play and pause, next, and repeat: a list of more than one tune.
    case list
    /// Previous, play and pause, and next: a tune page of more than one source.
    case tune
    /// Previous, Stop and Play, and next: an embed in a list or tune page of more than one item.
    case embedQueue
    /// Play and pause alone, or Stop and Play for an embed, with the 15-second skips when `skips`:
    /// one item.
    case single(skips: Bool)

    /// The transport for what `player` plays from `playback`.
    @MainActor static func of(_ player: PlayerModel, _ playback: PlaybackQueue?) -> FullPlayerTransport {
        let source = playback.flatMap { $0.isActive && $0.count > 1 ? $0.source : nil }
        if player.playsInEmbed { return source == nil ? .single(skips: false) : .embedQueue }
        switch source {
        case .list?: return .list
        case .tune?: return .tune
        case nil: return .single(skips: player.item?.kind == .recording)
        }
    }
}
