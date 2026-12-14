import Foundation
import Testing

/// The system's swipe actions draw round buttons on iPhone and iPad, so an iOS row swipes with
/// the library's `swipeRow`. The only system swipe iOS keeps is the sidebar's, which a custom
/// swipe cannot reach.
struct SwipeActionsSourceTests {
    @Test func onlyTheSidebarCallsSwipeActionsOnIOS() throws {
        for file in SourceScan.appProcessFiles() {
            let source = SourceScan.iOSCompiled(SourceScan.withoutComments(try SourceScan.text(at: file)))
            guard source.contains("swipeActions(") else { continue }
            // Each extension, with its head: the text before its first brace.
            for part in source.components(separatedBy: "extension ") where part.contains("swipeActions(") {
                let head = part.prefix { $0 != "{" }
                #expect(
                    head.hasPrefix("TabContent"),
                    "\(SourceScan.relative(file)) calls swipeActions on iOS outside the sidebar")
            }
        }
    }
}
