/// Why a text was refused. No case holds anything from the text.
public enum ImportTextError: Error, Equatable, Sendable {
    /// A table with too many cells or too much text, or a list with too many lines or tunes, or with a line
    /// that is too long.
    case tooLarge
}

/// How large a table is as far as it was read. A small file can hold a very large number of cells, so
/// each reader counts them before it stores them. The limits are in `fixtures/import/README.md`.
struct TableSize {
    /// Also the limit of a line in a list. Cleaning a long text full of Markdown marks takes a very
    /// large amount of memory.
    static let characterLimitOfCell = 50_000
    private static let cellLimit = 1_000_000
    private static let characterLimit = 20_000_000

    private(set) var isTooLarge = false
    private var cells = 0
    private var characters = 0

    /// Adds the text of a cell that is not empty. `count` is how many times the table holds it.
    mutating func addText(_ text: String, count: Int = 1) {
        let characters = text.utf16.count
        self.characters += characters * count
        if characters > Self.characterLimitOfCell || self.characters > Self.characterLimit { isTooLarge = true }
    }

    /// Counts a new text in place of one that was added.
    mutating func replaceText(_ old: String, with new: String) {
        characters -= old.utf16.count
        addText(new)
    }

    /// Whether these cells of a row that is not added yet are too many.
    func isTooLarge(withCells count: Int) -> Bool { cells + count > Self.cellLimit }

    /// Adds cells of a row. The empty ones after its last text do not count.
    mutating func addCells(_ count: Int) {
        cells += count
        if cells > Self.cellLimit { isTooLarge = true }
    }
}
