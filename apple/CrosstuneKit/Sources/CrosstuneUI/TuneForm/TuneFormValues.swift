import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import CrosstuneVocabulary
import Foundation

/// One instrument's tuning and capo as the tune form holds them.
public struct TuningValues: Hashable, Sendable {
    /// Empty when unset.
    public var tuning: String
    public var capo: Int64?

    public init(tuning: String = "", capo: Int64? = nil) {
        self.tuning = tuning
        self.capo = capo
    }
}

/// Everything the tune form edits, as its controls hold it: text empty when unset, one mode row
/// per part with an empty row for a part with no mode yet.
public struct TuneFormValues: Hashable, Sendable {
    public var title = ""
    /// The other names, comma separated.
    public var alternateTitles = ""
    public var key = ""
    public var modes: [String] = []
    public var composerNames: [String] = []
    /// Per instrument; an instrument missing here is unset.
    public var tunings: [String: TuningValues] = [:]
    public var genre = ""
    public var tuneType = ""
    public var partStructure = ""
    /// A new tune starts in 4/4; empty is not set.
    public var timeSignature = "4/4"
    /// A stored time signature this build does not offer, which `timeSignature` reads as empty.
    /// Kept so a save that leaves the field alone keeps it, and cleared only by
    /// ``clearTimeSignature()``.
    public private(set) var unknownTimeSignature: String?
    /// The stored modes as the tune held them, which keep the places of the ones this build does
    /// not know and cannot show. A save writes the form's modes around them.
    public internal(set) var storedModes: [String] = []
    public var isCrooked = false
    public var lyrics = ""
    public var status = "want_to_learn"
    public var learnedFromNames: [String] = []
    /// A calendar date, `YYYY-MM-DD`, or empty.
    public var learnedOn = ""
    public var notes = ""

    /// A new tune: want to learn, in 4/4, and nothing else set.
    public init() {}

    /// The form's values for a stored tune and the musician's own row for it. A mode, time
    /// signature, or status this build does not know reads as unset rather than as one of the
    /// form's own choices.
    public init(tune: Tune, userTune: UserTune) {
        title = tune.title
        alternateTitles = tune.alternateTitles.joined(separator: ", ")
        key = tune.key ?? ""
        storedModes = tune.modes
        modes = tune.modes.filter(Vocabulary.modes.contains)
        composerNames = tune.composerNames
        tunings = Dictionary(
            uniqueKeysWithValues: Vocabulary.instruments.map { instrument in
                let entry = tuningEntry(tune.tunings, instrument: instrument)
                return (instrument, TuningValues(tuning: entry.tuning ?? "", capo: entry.capo))
            })
        genre = tune.genre ?? ""
        tuneType = tune.tuneType ?? ""
        partStructure = tune.partStructure ?? ""
        timeSignature = Self.timeSignature(tune.timeSignature)
        if timeSignature.isEmpty, tune.timeSignature?.isEmpty == false { unknownTimeSignature = tune.timeSignature }
        isCrooked = tune.isCrooked
        lyrics = tune.lyrics ?? ""
        status = StatusStyle.normalized(userTune.status)
        learnedFromNames = userTune.learnedFromNames
        learnedOn = userTune.learnedOn ?? ""
        notes = userTune.notes ?? ""
    }

    /// A time signature the form offers, or empty for one it does not.
    public static func timeSignature(_ value: String?) -> String {
        value.flatMap { Vocabulary.timeSignatures.contains($0) ? $0 : nil } ?? ""
    }

    /// Empties the time signature, a stored one this build does not offer included.
    public mutating func clearTimeSignature() {
        timeSignature = ""
        unknownTimeSignature = nil
    }

    /// Whether no time signature is set, counting one this build does not offer as set.
    public var hasNoTimeSignature: Bool { timeSignature.isEmpty && unknownTimeSignature == nil }

    /// The form's mode rows: one per part, and one empty row for a tune with no mode.
    public var modeRows: [String] { modes.isEmpty ? [""] : modes }

    /// Sets one part's mode, or empties it for a value this build does not know.
    public mutating func setMode(_ mode: String, part index: Int) {
        var rows = modeRows
        guard rows.indices.contains(index) else { return }
        rows[index] = Vocabulary.modes.contains(mode) ? mode : ""
        modes = rows
    }

    /// Sets one part's mode from a tune page edit, adding the rows up to it, or takes the part's
    /// mode away for nil, as the form's Remove does.
    public mutating func setPartMode(_ mode: String?, part index: Int) {
        guard let mode else {
            removeModeRow(at: index)
            return
        }
        while modeRows.count <= index { addModeRow() }
        setMode(mode, part: index)
    }

    /// Adds an empty row for the next part.
    public mutating func addModeRow() {
        modes = modeRows + [""]
    }

    /// Takes one part's row away, leaving at least the first.
    public mutating func removeModeRow(at index: Int) {
        var rows = modeRows
        guard rows.indices.contains(index) else { return }
        rows.remove(at: index)
        modes = rows
    }

    /// Whether another part's mode row can be added: the parts the API allows are not all used,
    /// and the last row holds a mode.
    public var canAddModeRow: Bool {
        let rows = modeRows
        return rows.count + unknownModeCount < Vocabulary.Limits.Tune.modes && rows.last != ""
    }

    /// The stored modes this build does not know, which take part places too.
    private var unknownModeCount: Int { storedModes.filter { !Vocabulary.modes.contains($0) }.count }

    /// The modes a save writes: the form's modes, in order, in the stored places that hold a mode
    /// this build knows, then any the form adds. A stored mode this build does not know keeps its
    /// place.
    private var savedModes: [String] {
        let shown = modes.filter { !$0.isEmpty }
        var next = 0
        let kept = storedModes.flatMap { mode -> [String] in
            if !Vocabulary.modes.contains(mode) { return [mode] }
            defer { next += 1 }
            return next < shown.count ? [shown[next]] : []
        }
        return Array((kept + shown.dropFirst(next)).prefix(Vocabulary.Limits.Tune.modes))
    }

    /// Sets the type. The type's own time signature fills an empty one; a time signature already
    /// set stays.
    public mutating func setType(_ type: String) {
        tuneType = type
        if hasNoTimeSignature, let fill = TuneSuggestions.timeSignature(for: type) { timeSignature = fill }
    }

    /// The instrument's tuning and capo, empty when unset.
    public func tuning(_ instrument: String) -> TuningValues {
        tunings[instrument] ?? TuningValues()
    }

    /// The tune fields as the form holds them, trimmed, for comparing against what is stored.
    public var tuneInput: TuneInput {
        TuneInput(
            title: trimmed(title), alternateTitles: splitTitles(alternateTitles), genre: genre.nilIfBlank,
            lyrics: lyrics.nilIfBlank, key: key.nilIfBlank, tuneType: tuneType.nilIfBlank,
            modes: savedModes, composerNames: Names.tidy(composerNames),
            tunings: tuningsMap(stored: [:]),
            partStructure: partStructure.nilIfBlank,
            timeSignature: timeSignature.isEmpty ? unknownTimeSignature : timeSignature, isCrooked: isCrooked)
    }

    /// The musician's own row fields as the form holds them, trimmed.
    public var userTuneInput: UserTuneInput {
        UserTuneInput(
            status: status, learnedFromNames: Names.tidy(learnedFromNames),
            learnedOn: learnedOn.isEmpty ? nil : learnedOn,
            notes: notes.nilIfBlank)
    }

    /// The stored map with each instrument the form changed written over it. A key this build
    /// does not know, and every entry the form left as stored, survives unchanged.
    public func tuningsMap(stored: JSONObject) -> JSONObject {
        var map = stored
        for instrument in Vocabulary.instruments {
            guard let entry = tunings[instrument] else { continue }
            let tuning = entry.tuning.nilIfBlank
            let current = tuningEntry(stored, instrument: instrument)
            if tuning == current.tuning && entry.capo == current.capo { continue }
            map = setTuning(map, instrument: instrument, tuning: tuning, capo: entry.capo)
        }
        return map
    }

    /// The edit to save: only the fields whose saved value differs from what `opened` would
    /// save, so a save never writes over a field the musician left alone.
    public func patches(from opened: TuneFormValues, storedTunings: JSONObject) -> (
        tune: TunePatch, userTune: UserTunePatch
    ) {
        let next = tuneInput
        let before = opened.tuneInput
        var tune = TunePatch()
        tune.title = changed(next.title, before.title)
        tune.alternateTitles = changed(next.alternateTitles, before.alternateTitles)
        tune.genre = changed(next.genre, before.genre)
        tune.lyrics = changed(next.lyrics, before.lyrics)
        tune.key = changed(next.key, before.key)
        tune.tuneType = changed(next.tuneType, before.tuneType)
        tune.modes = changed(next.modes, before.modes)
        tune.composerNames = changed(next.composerNames, before.composerNames)
        tune.tunings = changed(tuningsMap(stored: storedTunings), storedTunings)
        tune.partStructure = changed(next.partStructure, before.partStructure)
        tune.timeSignature = changed(next.timeSignature, before.timeSignature)
        tune.isCrooked = changed(next.isCrooked, before.isCrooked)

        let nextUser = userTuneInput
        let beforeUser = opened.userTuneInput
        var userTune = UserTunePatch()
        userTune.status = changed(nextUser.status, beforeUser.status)
        userTune.learnedFromNames = changed(nextUser.learnedFromNames, beforeUser.learnedFromNames)
        userTune.learnedOn = changed(nextUser.learnedOn, beforeUser.learnedOn)
        userTune.notes = changed(nextUser.notes, beforeUser.notes)
        return (tune, userTune)
    }

    /// The names of the fields a save from `opened` writes, in the order ``TuneField`` lists
    /// them. A tuning and a capo count apart, whichever instrument they are for.
    public func changedFields(from opened: TuneFormValues, storedTunings: JSONObject) -> [TuneField] {
        let (tune, userTune) = patches(from: opened, storedTunings: storedTunings)
        let next = tuningsMap(stored: storedTunings)
        let entries = Vocabulary.instruments.map {
            (before: tuningEntry(storedTunings, instrument: $0), after: tuningEntry(next, instrument: $0))
        }
        var changed: Set<TuneField> = []
        if !tune.title.isKeep { changed.insert(.title) }
        if !tune.alternateTitles.isKeep { changed.insert(.alternateTitles) }
        if !userTune.status.isKeep { changed.insert(.status) }
        if !tune.key.isKeep { changed.insert(.key) }
        if !tune.modes.isKeep { changed.insert(.mode) }
        if entries.contains(where: { $0.before.tuning != $0.after.tuning }) { changed.insert(.tuning) }
        if entries.contains(where: { $0.before.capo != $0.after.capo }) { changed.insert(.capo) }
        if !tune.genre.isKeep { changed.insert(.genre) }
        if !tune.tuneType.isKeep { changed.insert(.tuneType) }
        if !tune.timeSignature.isKeep { changed.insert(.timeSignature) }
        if !tune.partStructure.isKeep { changed.insert(.partStructure) }
        if !tune.composerNames.isKeep { changed.insert(.composer) }
        if !tune.isCrooked.isKeep { changed.insert(.isCrooked) }
        if !tune.lyrics.isKeep { changed.insert(.lyrics) }
        if !userTune.notes.isKeep { changed.insert(.notes) }
        if !userTune.learnedFromNames.isKeep { changed.insert(.learnedFrom) }
        if !userTune.learnedOn.isKeep { changed.insert(.learnedOn) }
        return TuneField.allCases.filter(changed.contains)
    }
}

private func changed<Value: Equatable & Sendable>(_ next: Value, _ before: Value) -> Patch<Value> {
    next == before ? .keep : .value(next)
}

private func trimmed(_ value: String) -> String {
    value.trimmingCharacters(in: .whitespacesAndNewlines)
}

private func splitTitles(_ value: String) -> [String] {
    Array(
        value.split(separator: ",").map { trimmed(String($0)) }.filter { !$0.isEmpty }
            .prefix(Vocabulary.Limits.Tune.alternateTitlesCount))
}
