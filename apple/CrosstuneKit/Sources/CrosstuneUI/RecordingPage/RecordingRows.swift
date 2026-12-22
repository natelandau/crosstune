import CrosstuneStore
import CrosstuneVocabulary
import Foundation

/// A recording's attributes on its page.
enum RecordingAttributeID: Hashable, Sendable {
    case tune
    case players
    case recorded
    case key
    /// One instrument's tuning name.
    case tuning(String)
    /// One instrument's capo fret.
    case capo(String)
    case source
    /// The location box's editor. Location is not a row.
    case location
}

extension RecordingAttributeID {
    nonisolated init(_ kind: TuningRow.Kind) {
        switch kind {
        case .tuning(let instrument): self = .tuning(instrument)
        case .capo(let instrument): self = .capo(instrument)
        }
    }

    /// The detail's label: its row's, its editor's title, and its item in Add Detail….
    nonisolated func label(played: Set<String>) -> String {
        switch self {
        case .tune: RecordingPageCopy.tune
        case .players: RecordingPageCopy.players
        case .recorded: RecordingPageCopy.recorded
        case .key: TuneFieldLabels.key
        case .tuning(let instrument): TuneFieldLabels.tuning(instrument, played: played)
        case .capo(let instrument): TuneFieldLabels.capo(instrument, played: played)
        case .source: RecordingPageCopy.source
        case .location: RecordingPageCopy.location
        }
    }
}

/// The rows of the Details box, in order: the linked tune while there is one, then when the
/// recording was made and who played, set or not, then the key, tunings, and source once set.
/// Location and notes have parts of their own. Every row opens its editor.
enum RecordingPageRows {
    nonisolated static func rows(
        _ rows: ScreenRows, locale: Locale = .current, timeZone: TimeZone = .current
    ) -> [AttributeColumnRow<RecordingAttributeID>] {
        let recording = rows.recording
        let recorded = recording.knownRecordedDate.map {
            RecordingText.recordedDate($0.at, precision: $0.precision, locale: locale, timeZone: timeZone)
        }
        var result: [AttributeColumnRow<RecordingAttributeID>] = []
        if rows.tuneID != nil {
            result.append(
                AttributeColumnRow(
                    id: .tune, label: RecordingAttributeID.tune.label(played: rows.instruments), text: rows.tuneTitle))
        }
        result.append(
            AttributeColumnRow(
                id: .recorded, label: RecordingAttributeID.recorded.label(played: rows.instruments), text: recorded))
        result.append(
            AttributeColumnRow(
                id: .players, label: RecordingAttributeID.players.label(played: rows.instruments), text: nil,
                names: recording.playerNames))
        if let key = keyRow(recording) {
            result.append(
                AttributeColumnRow(
                    id: .key, label: RecordingAttributeID.key.label(played: rows.instruments), text: key.text,
                    spokenText: key.spoken,
                    keyPill: key.pill))
        }
        result += TuningDetailRows.set(recording.tunings, played: rows.instruments).map {
            AttributeColumnRow(id: RecordingAttributeID($0.kind), label: $0.label, text: $0.text)
        }
        if let source = shownSource(recording) {
            result.append(
                AttributeColumnRow(
                    id: .source, label: RecordingAttributeID.source.label(played: rows.instruments), text: source,
                    link: sourceLink(recording, shown: source)))
        }
        return result
    }

    /// The details Add Detail… offers: those the recording leaves empty, with a tuning for each
    /// instrument played or holding a capo. A capo is set from its tuning's menu.
    nonisolated static func addable(_ recording: Recording, instruments: Set<String>) -> [RecordingAttributeID] {
        let key: [RecordingAttributeID] = keyRow(recording) == nil ? [.key] : []
        let tunings = TuningDetailRows.addable(recording.tunings, instruments: instruments)
            .map(RecordingAttributeID.tuning)
        let source: [RecordingAttributeID] = shownSource(recording) == nil ? [.source] : []
        return key + tunings + source
    }

    /// What the Key row reads, as a tune's Key row does.
    private nonisolated static func keyRow(_ recording: Recording) -> KeyModeText.Row? {
        KeyModeText.row(key: recording.key, mode: recording.mode)
    }

    /// What the Source row reads: the source's name, else its link, so a link set alone still
    /// shows.
    private nonisolated static func shownSource(_ recording: Recording) -> String? {
        recording.sourceName?.nilIfBlank ?? recording.sourceURL?.nilIfBlank
    }

    /// The page the Source row's button opens, nil when the link is no web address, so the row
    /// shows no button.
    private nonisolated static func sourceLink(_ recording: Recording, shown: String) -> AttributeRowLink? {
        guard let typed = recording.sourceURL?.nilIfBlank, let url = WebLink.url(typed) else { return nil }
        return AttributeRowLink(url: url, label: RecordingPageCopy.openSource(shown))
    }

    /// Whether the recording has a place to show: a name, or a point on a map.
    nonisolated static func hasPlace(_ rows: ScreenRows) -> Bool {
        rows.shownPlace != nil || mapPoint(rows) != nil
    }

    /// The point the location box's map shows: the recording's own, else its saved
    /// location's. Nil for a recording with no place.
    nonisolated static func mapPoint(_ rows: ScreenRows) -> Coordinate? {
        let recording = rows.recording
        if let lat = recording.placeLat, let lon = recording.placeLon {
            return Coordinate(lat: lat, lon: lon, accuracyM: recording.placeAccuracyM)
        }
        return rows.linkedPlace.map { Coordinate(lat: $0.lat, lon: $0.lon) }
    }

    /// The line under the map: the saved location's address, when the location has a name of
    /// its own that the address does not repeat.
    nonisolated static func placeAddress(_ rows: ScreenRows) -> String? {
        guard let address = rows.linkedPlace?.address, !address.isEmpty, address != rows.shownPlace else {
            return nil
        }
        return address
    }

    /// The page header's second line: the recorded date, else the day it was added, and the
    /// trimmed length. The title already shows the date for an unnamed recording, so the line is
    /// then the length alone.
    nonisolated static func subtitle(
        _ rows: ScreenRows, locale: Locale = .current, timeZone: TimeZone = .current
    ) -> String {
        let titleIsDate = RecordingText.titleIsDate(rows.recording, tuneTitle: rows.tuneTitle, tuneNamedAbove: true)
        return [
            titleIsDate ? nil : RecordingText.date(rows.recording, locale: locale, timeZone: timeZone),
            RecordingText.duration(milliseconds: rows.trimmedLengthMs),
        ]
        .compactMap { $0 }
        .joined(separator: " · ")
    }
}
