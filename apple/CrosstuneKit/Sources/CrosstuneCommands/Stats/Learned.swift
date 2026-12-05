import CrosstuneStore
import CrosstuneVocabulary
import Foundation

/// The local date each live user-tune was learned, by user-tune ID: its `learned_on` when the
/// musician set one, whatever its status is today, else its first change into known from another
/// status. A change with no `from_status` stamps a tune's status when it was created, so a tune
/// created as known, as from an imported catalog, is never learned.
func learnedDates(_ input: StatsInput, calendar: Calendar) -> [TextKey: String] {
    var firstKnown: [TextKey: StatsInput.StatusChange] = [:]
    for change in input.statusChanges {
        guard change.toStatus == "known", isSet(change.fromStatus), let userTuneID = present(change.userTuneID)
        else { continue }
        let key = TextKey(userTuneID)
        guard let held = firstKnown[key] else {
            firstKnown[key] = change
            continue
        }
        // As JavaScript's `Date.parse` difference: an unreadable instant falls through to the ID.
        let changedAt = Timestamp(iso: change.changedAt)?.milliseconds
        let heldAt = Timestamp(iso: held.changedAt)?.milliseconds
        let isEarlier =
            if let changedAt, let heldAt, changedAt != heldAt {
                changedAt < heldAt
            } else {
                precedes(change.id, held.id)
            }
        if isEarlier { firstKnown[key] = change }
    }
    var dates: [TextKey: String] = [:]
    for userTune in input.userTunes where !isSet(userTune.deletedAt) {
        let key = TextKey(userTune.id)
        if let learnedOn = present(userTune.learnedOn) {
            dates[key] = learnedOn
        } else if let change = firstKnown[key], let date = localDate(change.changedAt, in: calendar) {
            dates[key] = date
        }
    }
    return dates
}
