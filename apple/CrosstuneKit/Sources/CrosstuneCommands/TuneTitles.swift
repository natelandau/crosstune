import CrosstuneVocabulary

/// True when the folded title names one of the folded titles, as `sameText` compares them. A
/// title that folds to nothing names no tune.
public func titlesInclude(_ titles: some Sequence<FoldedText>, _ title: FoldedText) -> Bool {
    !title.isEmpty && titles.contains { sameText($0, title) }
}
