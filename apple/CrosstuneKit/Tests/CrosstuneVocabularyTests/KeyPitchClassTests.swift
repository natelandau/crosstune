import CrosstuneVocabulary
import Testing

struct KeyPitchClassTests {
    @Test(arguments: [
        ("C", 0), ("D", 2), ("E", 4), ("F", 5), ("G", 7), ("A", 9), ("B", 11), ("F#", 6), ("Gb", 6),
        ("Bb", 10), ("A#", 10), ("bb", 10), ("b", 11), ("C♯", 1), ("E♭", 3), ("Cb", 11), (" D ", 2),
    ])
    func readsANoteAndItsAccidental(key: String, pitch: Int) {
        #expect(keyPitchClass(key) == pitch)
    }

    @Test(arguments: ["", "Am", "Dm7", "H", "C/G", "D major", "ß", "Bconstructor"])
    func refusesAnythingElse(key: String) {
        #expect(keyPitchClass(key) == nil)
    }
}
