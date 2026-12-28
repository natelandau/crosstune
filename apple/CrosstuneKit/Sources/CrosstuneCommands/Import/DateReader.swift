import CrosstuneVocabulary
import Foundation

/// Which of two numbers in a date such as `5/13/2019` is the day.
enum DayOrder {
    case dayFirst
    case monthFirst

    /// The order that every date readable in one order only has, or nil when they differ or there
    /// are none.
    ///
    /// - Throws: `CancellationError` once the task is cancelled.
    init?(onlyOneIn texts: some Sequence<String>) throws {
        var only: DayOrder?
        var check = CancellationCheck()
        for text in texts {
            try check.step()
            guard let order = NumericDate(Array(text.unicodeScalars)[...])?.onlyOrder else { continue }
            if let only, only != order { return nil }
            only = order
        }
        guard let only else { return nil }
        self = only
    }
}

/// Reads the dates of one column into `YYYY-MM-DD`.
struct DateReader {
    /// The order of day and month in the column, for a date that can be read both ways.
    let dayOrder: DayOrder?
    /// Whether a number of days counts from 1904.
    let date1904: Bool

    /// The date that the whole text gives, or nil when it gives none from 1900 to 2099.
    func date(_ text: ScalarText) -> String? {
        if let numeric = NumericDate(text) {
            guard let order = numeric.onlyOrder ?? (numeric.first == numeric.second ? .dayFirst : dayOrder) else {
                return nil
            }
            return numeric.date(order)?.text
        }
        return (yearFirstDate(text) ?? namedMonthDate(text) ?? serialDate(text))?.text
    }

    /// A number of days, as spreadsheets store a date. The part after the point is the time.
    private func serialDate(_ text: ScalarText) -> CalendarDate? {
        var scanner = DateScanner(text)
        guard let days = scanner.number(digits: 5...5) else { return nil }
        if scanner.take(["."]) != nil {
            guard scanner.rest.allSatisfy(\.isASCIIDigit), !scanner.rest.isEmpty else { return nil }
        } else if !scanner.rest.isEmpty {
            return nil
        }
        return CalendarDate(daysSince1970: days - (date1904 ? 24_107 : 25_569))
    }
}

/// Two numbers and a year with the same sign between them, in either order.
private struct NumericDate {
    let first: Int
    let second: Int
    private let year: Int

    init?(_ text: ScalarText) {
        var scanner = DateScanner(text)
        guard let first = scanner.number(digits: 1...2), let sign = scanner.take(dateSigns),
            let second = scanner.number(digits: 1...2), scanner.take([sign]) != nil,
            let year = scanner.number(digits: 4...4), scanner.rest.isEmpty
        else { return nil }
        self.first = first
        self.second = second
        self.year = year
    }

    func date(_ order: DayOrder) -> CalendarDate? {
        switch order {
        case .dayFirst: CalendarDate(year: year, month: second, day: first)
        case .monthFirst: CalendarDate(year: year, month: first, day: second)
        }
    }

    /// The order that the numbers allow, or nil when both or neither give a date.
    var onlyOrder: DayOrder? {
        switch (date(.dayFirst), date(.monthFirst)) {
        case (.some, nil): .dayFirst
        case (nil, .some): .monthFirst
        default: nil
        }
    }
}

private let dateSigns: [Unicode.Scalar] = ["/", "-", "."]

/// `2019-05-13`, with the same sign twice.
private func yearFirstDate(_ text: ScalarText) -> CalendarDate? {
    var scanner = DateScanner(text)
    guard let year = scanner.number(digits: 4...4), let sign = scanner.take(dateSigns),
        let month = scanner.number(digits: 1...2), scanner.take([sign]) != nil,
        let day = scanner.number(digits: 1...2), scanner.rest.isEmpty
    else { return nil }
    return CalendarDate(year: year, month: month, day: day)
}

/// `13 May 2019`, `13-May-2019`, or `May 13, 2019`.
private func namedMonthDate(_ text: ScalarText) -> CalendarDate? {
    var scanner = DateScanner(text)
    if let day = scanner.number(digits: 1...2) {
        let hasHyphens = scanner.take(["-"]) != nil
        guard hasHyphens || scanner.takeSpaces(), let month = scanner.month(),
            hasHyphens ? scanner.take(["-"]) != nil : scanner.takeSpaces(),
            let year = scanner.number(digits: 4...4), scanner.rest.isEmpty
        else { return nil }
        return CalendarDate(year: year, month: month, day: day)
    }
    guard let month = scanner.month(), scanner.takeSpaces(), let day = scanner.number(digits: 1...2) else { return nil }
    let hasSpaces = scanner.takeSpaces()
    let hasComma = scanner.take([","]) != nil
    if hasComma { _ = scanner.takeSpaces() }
    guard hasSpaces || hasComma, let year = scanner.number(digits: 4...4), scanner.rest.isEmpty else { return nil }
    return CalendarDate(year: year, month: month, day: day)
}

/// Takes the pieces of a date from the start of a text.
private struct DateScanner {
    private static let months = [
        "january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november",
        "december",
    ]

    private(set) var rest: ScalarText

    init(_ text: ScalarText) { rest = text }

    /// A number with this many digits, and not only the first digits of a longer one.
    mutating func number(digits: ClosedRange<Int>) -> Int? {
        let written = rest.prefix(while: \.isASCIIDigit)
        guard digits.contains(written.count) else { return nil }
        rest = rest[written.endIndex...]
        return Int(String(scalars: written))
    }

    mutating func take(_ signs: [Unicode.Scalar]) -> Unicode.Scalar? {
        guard let first = rest.first, signs.contains(first) else { return nil }
        rest = rest.dropFirst()
        return first
    }

    mutating func takeSpaces() -> Bool {
        let start = rest.skippingSpaces(from: rest.startIndex)
        defer { rest = rest[start...] }
        return start > rest.startIndex
    }

    /// The number of a month from its name, its first three letters, or `Sept`.
    mutating func month() -> Int? {
        let letters = rest.prefix { ("a"..."z").contains($0.asciiLowercased) }
        let word = letters.normalizedPhrase().text
        guard word.count >= 3,
            let index = Self.months.firstIndex(where: {
                $0 == word || $0.prefix(3) == word || (word == "sept" && $0 == "september")
            })
        else { return nil }
        rest = rest[letters.endIndex...]
        if word.count == 3 { _ = take(["."]) }
        return index + 1
    }
}

/// A day from 1900 to 2099.
private struct CalendarDate {
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    private let year: Int
    private let month: Int
    private let day: Int

    init?(year: Int, month: Int, day: Int) {
        let isLeapYear = year.isMultiple(of: 4) && (!year.isMultiple(of: 100) || year.isMultiple(of: 400))
        let monthLengths = [31, isLeapYear ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard (1900...2099).contains(year), (1...12).contains(month), (1...monthLengths[month - 1]).contains(day)
        else { return nil }
        self.year = year
        self.month = month
        self.day = day
    }

    init?(daysSince1970 days: Int) {
        let date = Date(timeIntervalSince1970: TimeInterval(days) * 86_400)
        let parts = Self.calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        self.init(year: year, month: month, day: day)
    }

    var text: String { String(format: "%04d-%02d-%02d", year, month, day) }
}
