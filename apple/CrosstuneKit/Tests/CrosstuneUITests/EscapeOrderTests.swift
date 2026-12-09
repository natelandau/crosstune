import CrosstuneDesign
import Foundation
import Testing

/// The cases the web player passes too, so Escape undoes the same layer first on both clients.
private let casesURL = URL(filePath: #filePath)
    .deletingLastPathComponent()  // CrosstuneUITests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // CrosstuneKit
    .deletingLastPathComponent()  // apple
    .deletingLastPathComponent()  // repository root
    .appending(path: "fixtures/player/escape-order.json")

struct EscapeCase: Decodable, CustomTestStringConvertible {
    var renaming: Bool
    var editingLoops: Bool
    var repeating: Bool
    var expect: String

    var testDescription: String {
        "renaming \(renaming), editing loops \(editingLoops), repeating \(repeating)"
    }
}

private let cases: [EscapeCase] = {
    let data = try! Data(contentsOf: casesURL)
    return try! JSONDecoder().decode([EscapeCase].self, from: data)
}()

@Suite struct EscapeOrderTests {
    @Test func casesAreNotEmpty() {
        #expect(!cases.isEmpty)
    }

    @Test(arguments: cases)
    func actionMatchesSharedCase(_ shared: EscapeCase) {
        let action = EscapeOrder.action(
            renaming: shared.renaming, editingLoops: shared.editingLoops, repeating: shared.repeating)
        #expect(action.rawValue == shared.expect)
    }
}
