import Testing

@testable import CrosstuneUI

struct AttributeRowTextTests {
    private typealias Row = AttributeColumnRow<String>

    private static let rows = [
        Row(id: "name", label: "Name", text: "Morning reel"),
        Row(id: "players", label: "Players", text: nil),
        Row(id: "added", label: "Added", text: "Today"),
        Row(id: "location", label: "Location", text: "Brooklyn"),
    ]

    @Test func anEmptyRowShowsItsEmptyText() {
        let players = Self.rows.first { $0.id == "players" }!
        let name = Self.rows.first { $0.id == "name" }!
        #expect(players.value(emptyText: "Not Set") == "Not Set")
        #expect(players.accessibilityLabel(emptyText: "Not Set") == "Players, Not Set")
        #expect(name.value(emptyText: "Not Set") == "Morning reel")
    }

    @Test func aCompactWidthOrHeightPresentsAsASheet() {
        #expect(AttributeEditorPresentation.presentsAsSheet(compactWidth: false, compactHeight: false) == false)
        #expect(AttributeEditorPresentation.presentsAsSheet(compactWidth: true, compactHeight: false))
        #expect(AttributeEditorPresentation.presentsAsSheet(compactWidth: false, compactHeight: true))
    }
}
