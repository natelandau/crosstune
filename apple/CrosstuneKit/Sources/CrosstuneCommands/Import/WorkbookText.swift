import Foundation

/// The text without the escapes that Excel writes for characters XML cannot hold, such as
/// `_x000D_`, and with one kind of line break. The null character, which the server cannot store,
/// becomes U+FFFD.
func withoutEscapes(_ text: String) -> String {
    // Read as bytes, which costs nothing for the ordinary text that has neither
    let bytes = text.utf8
    guard bytes.contains(UInt8(ascii: "\r")) || bytes.contains(UInt8(ascii: "_")) else { return text }

    let units = Array(text.utf16)
    var unescaped: [UInt16] = []
    var index = 0
    while index < units.count {
        if let unit = escapedUnit(units[index...]) {
            unescaped.append(unit == 0 ? 0xFFFD : unit)
            index += 7
        } else {
            unescaped.append(units[index])
            index += 1
        }
    }

    let carriageReturn = UInt16(UInt8(ascii: "\r"))
    let lineFeed = UInt16(UInt8(ascii: "\n"))
    var result: [UInt16] = []
    for (index, unit) in unescaped.enumerated() {
        if unit == lineFeed, index > 0, unescaped[index - 1] == carriageReturn { continue }
        result.append(unit == carriageReturn ? lineFeed : unit)
    }
    return String(decoding: result, as: UTF16.self)
}

/// The character that `_xHHHH_` at the start of the text stands for.
private func escapedUnit(_ units: ArraySlice<UInt16>) -> UInt16? {
    let start = units.startIndex
    guard units.count >= 7, units[start] == 0x5F, units[start + 1] == 0x78, units[start + 6] == 0x5F else { return nil }
    var value: UInt16 = 0
    for unit in units[(start + 2)..<(start + 6)] {
        guard let scalar = Unicode.Scalar(unit), scalar.isASCII, let digit = Character(scalar).hexDigitValue else {
            return nil
        }
        value = value << 4 | UInt16(digit)
    }
    return value
}

/// A stored number as a person sees it: 15 significant digits, and never an exponent. Excel stores
/// `0.3` as `0.30000000000000004`. Text that is not a number stays as it is.
func displayedNumber(_ text: String) -> String {
    guard isDecimalNumber(text), let number = Double(text), number.isFinite else { return text }
    if number == 0 { return "0" }
    if abs(number) < 1e15, let whole = Int(exactly: number) { return String(whole) }

    // Enough digits that the 16th is never itself a rounded one
    let written = String(format: "%.60e", abs(number)).split(separator: "e")
    guard written.count == 2, var exponent = Int(written[1]) else { return text }
    var digits = written[0].utf8.filter { $0 != UInt8(ascii: ".") }.map { $0 - UInt8(ascii: "0") }
    let isRoundedUp = digits[15] >= 5
    digits.removeSubrange(15...)
    if isRoundedUp {
        while digits.last == 9 { digits.removeLast() }
        if digits.isEmpty {
            digits = [1]
            exponent += 1
        } else {
            digits[digits.count - 1] += 1
        }
    }
    while digits.last == 0 { digits.removeLast() }

    let zeros = max(0, -exponent)
    var characters = Array(repeating: UInt8(0), count: zeros) + digits
    let wholeCount = max(exponent, 0) + 1
    if characters.count < wholeCount {
        characters += Array(repeating: 0, count: wholeCount - characters.count)
    }
    let decimal = characters.map(String.init).joined()
    let fraction = decimal.dropFirst(wholeCount)
    return (number < 0 ? "-" : "") + decimal.prefix(wholeCount) + (fraction.isEmpty ? "" : ".\(fraction)")
}

/// Whether the text is digits with an optional sign, point, and exponent. `Double` also reads
/// words such as `nan`, and hexadecimal.
private func isDecimalNumber(_ text: String) -> Bool {
    var rest = text.utf8[...]
    func takeSign() {
        if let first = rest.first, first == UInt8(ascii: "-") || first == UInt8(ascii: "+") { rest = rest.dropFirst() }
    }
    func takeDigits() -> Int {
        let digits = rest.prefix { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }
        rest = rest[digits.endIndex...]
        return digits.count
    }
    takeSign()
    var digitCount = takeDigits()
    if rest.first == UInt8(ascii: ".") {
        rest = rest.dropFirst()
        digitCount += takeDigits()
    }
    guard digitCount > 0 else { return false }
    if let first = rest.first, first == UInt8(ascii: "e") || first == UInt8(ascii: "E") {
        rest = rest.dropFirst()
        takeSign()
        guard takeDigits() > 0 else { return false }
    }
    return rest.isEmpty
}
