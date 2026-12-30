import SwiftUI
import Testing

@testable import CrosstuneUI

@MainActor struct OneLineTextTests {
    struct Change {
        var before = ""
        let typed: String
        let stored: String
        let returns: Int
    }

    nonisolated static let changes = [
        Change(typed: "Sally Ann", stored: "Sally Ann", returns: 0),
        Change(typed: "Sally Ann\n", stored: "Sally Ann", returns: 1),
        Change(typed: "Sally\r\n Ann\u{2028}", stored: "Sally Ann", returns: 1),
        Change(typed: "Sally\n\nAnn", stored: "Sally Ann", returns: 1),
        // Return with the cursor inside a word.
        Change(before: "Sally Ann", typed: "Sal\nly Ann", stored: "Sally Ann", returns: 1),
    ]

    @Test(arguments: changes)
    func aWrappingFieldStoresNoNewline(_ change: Change) {
        var text = change.before
        var returnCount = 0
        let field = Binding(get: { text }, set: { text = $0 }).oneLine { returnCount += 1 }

        field.wrappedValue = change.typed
        #expect(text == change.stored)
        #expect(returnCount == change.returns)
    }
}
