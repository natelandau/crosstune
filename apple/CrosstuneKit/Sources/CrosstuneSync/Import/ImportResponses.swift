import CrosstuneAPI
import CrosstuneCommands
import CrosstuneVocabulary
import Foundation

// The values of an import, from the types of the API. The conversion is here because this is the
// one target that knows both.

extension ReadAllowance {
    init(_ allowance: Components.Schemas.ReadAllowance) {
        self.init(
            used: allowance.used, limit: allowance.limit, photoPagesThisMonth: allowance.photoPagesThisMonth,
            photoPagesPerMonth: allowance.photoPagesPerMonth,
            monthResetsOn: allowance.monthResetsOn.flatMap {
                try? Date($0, strategy: Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day())
            })
    }
}

extension PlaylistPart {
    init(_ part: Components.Schemas.PlaylistResponse) {
        self.init(name: part.name, tunes: part.tracks.map(FoundTune.init(track:)), nextPosition: part.nextPosition)
    }
}

extension FoundTune {
    /// A tune from a photo or a text. A newer API can send a mode or a status that this build does
    /// not know. It becomes a note, as a value that no tune can hold does.
    init(_ found: Components.Schemas.FoundTune, page: Int? = nil) {
        let modes = found.modes.filter(Vocabulary.modes.contains)
        let status = found.status.flatMap { Vocabulary.statuses.contains($0) ? $0 : nil }
        var notes = found.notImported
        notes += found.modes.filter { !modes.contains($0) }.map { "Mode \($0)" }
        if let written = found.status, status == nil { notes.append("Status \(written)") }

        self.init(
            title: found.title, key: found.key, modes: modes, looseTuning: found.tuning.flatMap(cellValue),
            status: status,
            genre: found.genre, tuneType: found.tuneType, learnedFromNames: found.learnedFromNames,
            performer: found.performer, links: found.url.map { [FoundLink(url: $0)] } ?? [],
            hardToRead: found.hardToRead, page: page,
            position: found.position.map {
                PagePosition(left: $0.left, top: $0.top, right: $0.right, bottom: $0.bottom)
            },
            notImported: notes)
    }

    /// A tune from a track of a playlist. Its link keeps the title that the service gives, which
    /// names the recording.
    init(track: Components.Schemas.FoundTune) {
        self.init(track)
        title = cleanTrackTitle(track.title)
        links = track.url.map { [FoundLink(url: $0, title: track.title)] } ?? []
    }
}
