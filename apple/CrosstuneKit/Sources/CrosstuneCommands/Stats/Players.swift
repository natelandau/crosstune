import CrosstuneVocabulary
import Foundation

private let maxPlayers = 5

/// The five names on the most recordings, ties by name in UTF-16 code unit order. Names the
/// catalog filter calls the same merge and show their most common spelling; a name counts once
/// per recording.
func playerCounts(_ recordings: [StatsInput.Recording]) -> [PeriodStats.PlayerCount] {
    let mentions = recordings.flatMap { recording in
        var seen: Set<TextKey> = []
        return Names.split(recording.players).filter { seen.insert(TextKey(foldText($0))).inserted }
    }
    let counts = groupByFold(mentions) { $0 }
        .map { PeriodStats.PlayerCount(name: $0.shown, count: $0.members.count) }
        .sorted { a, b in a.count != b.count ? a.count > b.count : precedes(a.name, b.name) }
    return Array(counts.prefix(maxPlayers))
}
