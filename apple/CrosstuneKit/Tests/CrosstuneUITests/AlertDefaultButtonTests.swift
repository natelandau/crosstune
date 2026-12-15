import Foundation
import Testing

/// An alert with a default button goes through `.alertWithDefaultButton`, so iPhone and iPad draw
/// the button's label readable on its accent fill rather than in the app's primary-text tint.
struct AlertDefaultButtonTests {
    /// How many lines after an alert's call its actions are read for a default button, stopping
    /// sooner at its message.
    private static let actionLines = 15

    @Test func everyAlertWithADefaultButtonUsesTheSharedModifier() throws {
        var bare: [String] = []
        for file in SourceScan.files() {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            for (index, line) in lines.enumerated() where line.contains(".alert(") {
                var actions: [String] = []
                for next in lines[index..<min(index + Self.actionLines, lines.count)] {
                    if next.contains("} message") { break }
                    actions.append(next)
                }
                guard actions.contains(where: { $0.contains(".keyboardShortcut(.defaultAction)") }) else { continue }
                let previous = lines[..<index].last { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                if previous?.trimmingCharacters(in: .whitespaces).hasPrefix(".alertWithDefaultButton") != true {
                    bare.append("\(SourceScan.relative(file)):\(index + 1)")
                }
            }
        }
        #expect(bare.isEmpty, "Attach these alerts through .alertWithDefaultButton: \(bare)")
    }
}
