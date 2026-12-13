import Testing

@testable import CrosstuneUI

struct AttributesColumnTests {
    private typealias Row = AttributeColumnRow<String>
    private typealias Entry = AttributeColumnEntry<String>

    private static let rows = [
        Row(id: "name", label: "Name", text: "Morning reel", group: "Details"),
        Row(id: "players", label: "Players", text: nil, group: "Details"),
        Row(id: "added", label: "Added", text: "Today", group: "Details"),
        Row(id: "location", label: "Location", text: "Brooklyn", group: "Place"),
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

    @Test func belowContentFollowsItsRow() throws {
        let entries = Entry.entries(groups: ["Details", "Place"], rows: Self.rows)
        for row in Self.rows {
            let index = try #require(entries.firstIndex(of: .row(row)))
            #expect(entries[index + 1] == .below(row.id), "\(row.id)")
        }
    }

    @Test func eachGroupHeadsItsRowsInOrder() {
        let entries = Entry.entries(groups: ["Place", "Details", "Empty"], rows: Self.rows)
        let byID = Dictionary(uniqueKeysWithValues: Self.rows.map { ($0.id, $0) })
        #expect(
            entries == [
                .heading("Place", isFirst: true), .row(byID["location"]!), .below("location"),
                .heading("Details", isFirst: false), .row(byID["name"]!), .below("name"),
                .row(byID["players"]!), .below("players"), .row(byID["added"]!), .below("added"),
            ])
    }

    // MARK: Card

    @Test func eachGroupIsACardHeadedAfterTheFirst() {
        let sections = AttributeCardSection.sections(groups: ["Details", "Empty", "Place"], rows: Self.rows)
        #expect(sections.map(\.heading) == [nil, "Place"])
        #expect(sections[0].rows.map(\.id) == ["name", "players", "added"])
        #expect(sections[1].rows.map(\.id) == ["location"])
    }
}
