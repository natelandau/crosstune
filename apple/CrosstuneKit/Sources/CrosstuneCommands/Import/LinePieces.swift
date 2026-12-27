import CrosstuneVocabulary

typealias LinePiece = ArraySlice<LineElement>

extension ListLine {
    /// The line cut so that titles with links of their own are apart, with the words that only
    /// join two titles removed.
    func pieces() -> [LinePiece] {
        var cuts: [Int] = []
        var pieceStart = elements.startIndex
        for cut in cutsBeforeMarkdownLinks() + [elements.endIndex] {
            cuts += cutsBetweenTitlesWithAddresses(in: elements[pieceStart..<cut])
            cuts.append(cut)
            pieceStart = cut
        }

        var pieces: [LinePiece] = []
        var start = elements.startIndex
        for cut in cuts {
            var piece = elements[start..<cut]
            if start != elements.startIndex { piece = piece.withoutJoinersAtStart() }
            if cut != elements.endIndex { piece = piece.withoutJoinersAtEnd() }
            pieces.append(piece)
            start = cut
        }
        return pieces
    }

    private func cutsBeforeMarkdownLinks() -> [Int] {
        var cuts: [Int] = []
        var current: Int?
        for index in elements.indices {
            guard let link = elements[index].markdownLink, link != current else { continue }
            defer { current = link }
            if current == nil { continue }
            let followsBracket = index > 0 && elements[index - 1].isPlain(["(", "["])
            cuts.append(followsBracket ? index - 1 : index)
        }
        return cuts
    }

    /// Where to cut a piece such as `Lost Girl https://a.com, Lost John https://b.com`.
    private func cutsBetweenTitlesWithAddresses(in piece: LinePiece) -> [Int] {
        let items = titlesAndLinks(in: piece)
        guard let first = items.first, items.count > 2 else { return [] }
        var cuts: [Int] = []

        if first.isTitle {
            let lastLink = items.lastIndex(where: \.isLink) ?? 0
            for (index, item) in items.enumerated().dropLast() where item.isLink {
                let next = items[index + 1]
                guard next.isTitle, next.isMarkdownLink || index + 1 < lastLink else { continue }
                var cut = item.range.upperBound
                while cut < piece.endIndex, elements[cut].isPlain([")", "]", ">"]) { cut += 1 }
                let text = elements[cut...].prefix { $0.markdownLink == nil && !$0.isAddress }
                let characters = text.compactMap(\.character)
                let endings = LeadingEndings(characters[...], isBeforeLink: text.endIndex < piece.endIndex)
                cuts.append(cut + (endings.endOfTitleBefore ?? 0))
            }
        } else {
            let lastTitle = items.lastIndex(where: \.isTitle) ?? 0
            for (index, item) in items.enumerated().dropFirst() where item.isLink {
                guard items[index - 1].isTitle, item.isMarkdownLink || index < lastTitle else { continue }
                var cut = item.range.lowerBound
                while cut > piece.startIndex, elements[cut - 1].isPlain(["(", "[", "<"]) { cut -= 1 }
                cuts.append(cut)
            }
        }
        return cuts
    }

    /// A title, a link, or a Markdown link whose text is a title, which is both.
    private struct PieceItem {
        let range: Range<Int>
        let isTitle: Bool
        let isLink: Bool
        var isMarkdownLink = false
    }

    private func titlesAndLinks(in piece: LinePiece) -> [PieceItem] {
        var items: [PieceItem] = []
        var isAfterMarkdownLink = false
        var index = piece.startIndex
        while index < piece.endIndex {
            if let link = piece[index].markdownLink {
                let end = piece[index...].firstIndex { $0.markdownLink != link } ?? piece.endIndex
                let text = piece[index..<end].map { $0.character ?? " " }
                items.append(
                    PieceItem(
                        range: index..<end, isTitle: isTitleBesideLinks(text[...]), isLink: true, isMarkdownLink: true))
                isAfterMarkdownLink = true
                index = end
            } else if piece[index].isAddress {
                items.append(PieceItem(range: index..<(index + 1), isTitle: false, isLink: true))
                index += 1
            } else {
                let end = piece[index...].firstIndex { $0.isAddress || $0.markdownLink != nil } ?? piece.endIndex
                let nextAddress = end < piece.endIndex ? piece[end].address : nil
                let isNoteOnLink = isAfterMarkdownLink && nextAddress.map { addresses[$0].isLabelLink } == true
                let characters = piece[index..<end].compactMap(\.character)
                if !isNoteOnLink, isTitleBesideLinks(characters[...]) {
                    items.append(PieceItem(range: index..<end, isTitle: true, isLink: false))
                }
                index = end
            }
        }
        return items
    }
}

/// Whether the text of a Markdown link, or the text beside a link, is a title.
private func isTitleBesideLinks(_ text: ScalarText) -> Bool {
    let text = text.trimmed(where: \.isSpaceOrSeparator)
    if isLinkTextWithNoTitle(text) || LeadingEndings(text, isBeforeLink: false).isWholeText { return false }
    let words = text.split(whereSeparator: \.isSpaceOrSeparator)
    return !words.allSatisfy { isJoiner($0) }
}

/// Whether a word only joins two titles. `&`, `+`, and the `-` of `->` are separators, which go
/// from the ends of a title in any case.
private func isJoiner(_ word: ScalarText) -> Bool {
    guard word.count <= 4 else { return false }
    return ["and", "or", "into", "then", ">", "\u{2192}"].contains(String(scalars: word))
}

extension LineElement {
    /// Whether the element is one of these characters and not in a Markdown link's text.
    fileprivate func isPlain(_ characters: Set<Unicode.Scalar>) -> Bool {
        markdownLink == nil && character.map(characters.contains) == true
    }

    fileprivate var isPlainSpaceOrSeparator: Bool { markdownLink == nil && isSpaceOrSeparator }

    /// Whether a word can end beside this element.
    fileprivate var isWordBoundary: Bool { isSpaceOrSeparator || isAddress || markdownLink != nil }
}

extension LinePiece {
    fileprivate func withoutJoinersAtStart() -> LinePiece {
        var piece = self
        while let first = piece.first {
            if first.isPlainSpaceOrSeparator || first.isPlain([".", "!", "?"]) {
                piece = piece.dropFirst()
                continue
            }
            let word = piece.prefix { !$0.isWordBoundary }
            guard isJoiner(word.compactMap(\.character)[...]) else { break }
            piece = piece.dropFirst(word.count)
        }
        return piece
    }

    fileprivate func withoutJoinersAtEnd() -> LinePiece {
        var piece = self
        while let last = piece.last {
            if last.isPlainSpaceOrSeparator {
                piece = piece.dropLast()
                continue
            }
            let word = piece.suffix(while: { !$0.isWordBoundary })
            guard isJoiner(word.compactMap(\.character)[...]), !piece.endsWithAddressInAngleBrackets else { break }
            piece = piece.dropLast(word.count)
        }
        return piece
    }

    private var endsWithAddressInAngleBrackets: Bool {
        guard count >= 3 else { return false }
        return self[endIndex - 3].isPlain(["<"]) && self[endIndex - 2].isAddress && self[endIndex - 1].isPlain([">"])
    }

    /// The elements at the end that all match.
    private func suffix(while matches: (LineElement) -> Bool) -> LinePiece {
        let start = lastIndex { !matches($0) }.map { $0 + 1 } ?? startIndex
        return self[start...]
    }
}
