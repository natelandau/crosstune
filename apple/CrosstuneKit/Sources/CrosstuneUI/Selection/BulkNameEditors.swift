import CrosstuneAnalytics
import CrosstuneStore

/// The batch edit sheet's name editors, one per list of names. They live apart from
/// ``BulkEditForm``, which stays a value, for as long as the sheet shows.
@MainActor
final class BulkNameEditors {
    let composer = NameListEditorModel.editing(.composer)
    let learnedFrom = NameListEditorModel.editing(.learnedFrom)

    /// The editor of a list of names, or nil for any other field.
    func editor(_ field: EditField) -> NameListEditorModel? {
        switch field {
        case .composer: composer
        case .learnedFrom: learnedFrom
        default: nil
        }
    }

    /// Limits each editor to the names the fullest selected tune can still take. Call it as the
    /// sheet opens and after a Change Everywhere, which can change the tunes' lists.
    func limitRoom(to form: BulkEditForm) {
        composer.room = Self.lastAnswerKept { form.room(.composer, editing: $0) }
        learnedFrom.room = Self.lastAnswerKept { form.room(.learnedFrom, editing: $0) }
    }

    /// `room` that answers again for the same list without asking `room`, since an editor asks
    /// several times for each list it shows and each answer reads every selected tune.
    private static func lastAnswerKept(_ room: @escaping ([String]) -> Int) -> ([String]) -> Int {
        var last: (names: [String], room: Int)?
        return { names in
            if let last, last.names == names { return last.room }
            let answer = room(names)
            last = (names, answer)
            return answer
        }
    }

    /// Reads both editors' suggestions again. Call it after a Change Everywhere, so neither
    /// offers the old spelling.
    func reloadIndexes(from store: CrosstuneStore?) async {
        await NameListEditorModel.loadIndex(from: store, into: [composer, learnedFrom])
    }
}
