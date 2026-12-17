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

    /// Reads both editors' suggestions again. Call it after a Change Everywhere, so neither
    /// offers the old spelling.
    func reloadIndexes(from store: CrosstuneStore?) async {
        await composer.loadIndex(from: store)
        await learnedFrom.loadIndex(from: store)
    }
}
