import Foundation

private let noteSemitones: [String: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
private let accidentals: [String: Int] = ["": 0, "#": 1, "♯": 1, "b": -1, "♭": -1]

/// The pitch class a stored key names, 0 for C through 11 for B, or nil when it is not one.
///
/// Call it to group keys by pitch or to color them, so every client reads a key the same way.
/// The note is the first character and the accidental the rest, so a leading `b` is the
/// note B and a trailing one a flat. Mode has its own field, so anything past an accidental
/// (`Am`, `Dm7`) is not a key and gets no result rather than a guessed one.
public func keyPitchClass(_ key: String) -> Int? {
    let text = key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let first = text.first, let note = noteSemitones[String(first).uppercased()],
        let accidental = accidentals[String(text.dropFirst())]
    else { return nil }
    return (note + accidental + 12) % 12
}
