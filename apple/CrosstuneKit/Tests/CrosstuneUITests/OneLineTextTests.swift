import SwiftUI
import Testing

@testable import CrosstuneUI

@MainActor struct OneLineTextTests {
    @Test(arguments: [
        ("Sally Ann", "Sally Ann", 0), ("Sally Ann\n", "Sally Ann", 1), ("Sally\r\n Ann\u{2028}", "Sally Ann", 1),
    ])
    func aWrappingFieldStoresNoNewline(typed: String, stored: String, returns: Int) {
        var text = ""
        var returnCount = 0
        let field = Binding(get: { text }, set: { text = $0 }).oneLine { returnCount += 1 }

        field.wrappedValue = typed
        #expect(text == stored)
        #expect(returnCount == returns)
    }
}
