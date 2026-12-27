import CrosstuneVocabulary

/// A tune on one line of a list.
struct LineTune {
    /// The title without the key and tuning at its end. Empty for a link with no title.
    let title: ScalarText
    var values: LineTuneValues
    /// Indexes into the line's addresses.
    var addresses: Set<Int>
}

/// The key and the tuning that a line gives for a tune.
struct LineTuneValues: Hashable {
    var key: WrittenKey?
    var tuning: String?
}

extension ListLine {
    /// The tunes on the line, in order.
    func tunes() -> [LineTune] {
        var tunes: [LineTune] = []
        var earlierTunes: [[Unicode.Scalar]: SameTitleTunes] = [:]
        for piece in pieces() {
            let firstOfPiece = tunes.count
            for tune in self.tunes(in: piece) {
                if !tune.title.isEmpty, let index = earlierTunes[Array(tune.title)]?.join(tune.values) {
                    tunes[index].values.fill(from: tune.values)
                    tunes[index].addresses.formUnion(tune.addresses)
                } else {
                    tunes.append(tune)
                }
            }
            // Only now, since two tunes of one piece stay apart
            for index in firstOfPiece..<tunes.count {
                earlierTunes[Array(tunes[index].title), default: SameTitleTunes()]
                    .add(index, values: tunes[index].values)
            }
        }
        return tunes
    }

    /// The links of a tune in the order they are on the line, each address once.
    func links(of tune: LineTune) -> [FoundLink] {
        var seen: Set<[Unicode.Scalar]> = []
        return tune.addresses.map { addresses[$0] }
            .sorted { $0.place < $1.place }
            .filter { seen.insert(Array($0.url)).inserted }
            .map { FoundLink(url: String(scalars: $0.url)) }
    }

    private func tunes(in piece: LinePiece) -> [LineTune] {
        let parts = parts(of: piece)
        let titles = parts.map { withoutAddresses($0).compactMap(\.character) }
        let titled = titles.indices.filter { titles[$0].hasLetterOrNumber }

        guard let firstTitled = titled.first else {
            var seen: Set<[Unicode.Scalar]> = []
            // A Markdown link whose text lost its title with the marker is still an address
            return piece.flatMap { [$0.markdownLink, $0.address].compactMap(\.self) }
                .filter { seen.insert(Array(addresses[$0].url)).inserted }
                .map { LineTune(title: [], values: LineTuneValues(), addresses: [$0]) }
        }

        var addressesByPart = parts.map { Set($0.compactMap(\.markdownLink)) }
        if let address = onlyAddressBesideText(in: piece) {
            for part in titled { addressesByPart[part].insert(address) }
        } else {
            let linksWithTitle = titled.reduce(into: Set<Int>()) { $0.formUnion(addressesByPart[$1]) }
            var nearestTitled = firstTitled
            for (index, part) in parts.enumerated() {
                if titles[index].hasLetterOrNumber {
                    nearestTitled = index
                } else {
                    addressesByPart[nearestTitled].formUnion(addressesByPart[index].subtracting(linksWithTitle))
                }
                addressesByPart[nearestTitled].formUnion(part.compactMap(\.address))
            }
        }

        return titled.map { index in
            let written = TitleAndEndings(titles[index][...])
            return LineTune(
                title: written.title, values: LineTuneValues(key: written.key, tuning: written.tuning?.letters),
                addresses: addressesByPart[index])
        }
    }

    /// The address of a piece that holds one and no other link, when the words are all on one side
    /// of it. It then belongs to every tune of the piece.
    private func onlyAddressBesideText(in piece: LinePiece) -> Int? {
        let places = piece.indices.filter { piece[$0].isAddress }
        guard places.count == 1, let place = places.first, !piece.contains(where: { $0.markdownLink != nil }),
            !piece[..<place].contains(where: \.isWordCharacter) || !piece[place...].contains(where: \.isWordCharacter)
        else { return nil }
        return piece[place].address
    }

    /// The parts of a piece between `" / "`. A part that is only a key or a tuning, as in
    /// `Lost Girl / A`, joins its neighbor.
    private func parts(of piece: LinePiece) -> [LinePiece] {
        var parts: [LinePiece] = []
        var start = piece.startIndex
        var index = piece.startIndex
        func endPart(at end: Int) {
            let part = piece[start..<end]
            guard let first = part.firstIndex(where: { !$0.isSpace }), let last = part.lastIndex(where: { !$0.isSpace })
            else { return }
            parts.append(part[first...last])
        }
        let slashesInEndings = slashesInBracketedEndings(of: piece)
        while index + 2 < piece.endIndex {
            if piece[index].character == " ", piece[index + 1].character == "/", piece[index + 2].character == " ",
                !slashesInEndings.contains(index + 1)
            {
                endPart(at: index)
                index += 3
                start = index
            } else {
                index += 1
            }
        }
        endPart(at: piece.endIndex)
        guard parts.count > 1 else { return parts }

        var joined: [LinePiece] = []
        let separator = [" ", "/", " "].map { LineElement(content: .character($0), markdownLink: nil) }
        // The last part that is more than an address, which takes the endings after it
        var target: Int?
        var isTargetOnlyEndings = false
        for part in parts {
            let text = withoutAddresses(part).compactMap(\.character)
            if !text.hasLetterOrNumber, part.contains(where: \.isAddress) {
                joined.append(part)
                continue
            }
            let isOnlyEndings = LeadingEndings(text[...], isBeforeLink: false).isWholeText
            if let target, isOnlyEndings || isTargetOnlyEndings {
                joined[target] += separator + part
                isTargetOnlyEndings = isTargetOnlyEndings && isOnlyEndings
            } else {
                target = joined.count
                isTargetOnlyEndings = isOnlyEndings
                joined.append(part)
            }
        }
        return joined
    }

    /// The slashes between a key and a tuning in brackets, as in `Lost Girl (A / AEAE)`.
    private func slashesInBracketedEndings(of piece: LinePiece) -> Set<Int> {
        guard piece.contains(where: { $0.character == "/" }) else { return [] }
        var slashes: Set<Int> = []
        // For each kind of bracket, how deep the closed pairs since each open bracket are
        var openRound: [(index: Int, depth: Int)] = []
        var openSquare: [(index: Int, depth: Int)] = []

        func close(_ open: inout [(index: Int, depth: Int)], at closing: Int) {
            guard let opening = open.popLast() else { return }
            if let outer = open.indices.last { open[outer].depth = max(open[outer].depth, opening.depth + 1) }
            // An ending has one pair inside at most, so a deeper one is not read again and again
            guard opening.depth <= 1 else { return }
            let inside = piece[(opening.index + 1)..<closing]
            let places = inside.indices.filter { inside[$0].character == "/" }
            guard !places.isEmpty else { return }
            let text = withoutAddresses(inside).compactMap(\.character)
            if TitleAndEndings.keyAndTuning(inBrackets: text[...]) != nil { slashes.formUnion(places) }
        }

        for index in piece.indices {
            switch piece[index].character {
            case "(": openRound.append((index, 0))
            case "[": openSquare.append((index, 0))
            case ")": close(&openRound, at: index)
            case "]": close(&openSquare, at: index)
            default: break
            }
        }
        return slashes
    }
}

/// The tunes of a line that have one title, by their values. A line can repeat a title thousands of
/// times but has few different values, so finding the first tune that agrees stays quick.
private struct SameTitleTunes {
    /// Indexes of tunes, in order.
    private var indexes: [LineTuneValues: [Int]] = [:]

    /// Adds a tune that comes after every tune here.
    mutating func add(_ index: Int, values: LineTuneValues) {
        indexes[values, default: []].append(index)
    }

    /// The first tune that agrees with these values, which then holds them too.
    mutating func join(_ values: LineTuneValues) -> Int? {
        let agreeing = indexes.compactMap { held, indexes in
            held.agrees(with: values) ? indexes.first.map { (held: held, index: $0) } : nil
        }
        guard let first = agreeing.min(by: { $0.index < $1.index }) else { return nil }
        var filled = first.held
        filled.fill(from: values)
        if filled != first.held {
            indexes[first.held]?.removeFirst()
            let place = indexes[filled]?.firstIndex { $0 > first.index } ?? indexes[filled]?.count ?? 0
            indexes[filled, default: []].insert(first.index, at: place)
        }
        return first.index
    }
}

extension LineTuneValues {
    private var modes: [String] { key?.modes ?? [] }

    /// Whether each value is equal or is missing on one side.
    fileprivate func agrees(with other: LineTuneValues) -> Bool {
        (key == nil || other.key == nil || key?.key == other.key?.key)
            && (modes.isEmpty || other.modes.isEmpty || modes == other.modes)
            && (tuning == nil || other.tuning == nil || tuning == other.tuning)
    }

    fileprivate mutating func fill(from other: LineTuneValues) {
        if let otherKey = other.key {
            key = WrittenKey(key: key?.key ?? otherKey.key, modes: modes.isEmpty ? otherKey.modes : modes)
        }
        tuning = tuning ?? other.tuning
    }
}
