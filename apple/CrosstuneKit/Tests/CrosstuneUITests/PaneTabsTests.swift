import SwiftUI
import Testing

struct PaneTabsTests {
    /// On the Mac the tabs are one focus stop that VoiceOver reads as a tab bar.
    @Test func macTabsAreOneFocusStopReadAsATabBar() throws {
        let text = SourceScan.withoutComments(try SourceScan.text(at: SourceScan.url(of: "Mac/MacTabBar.swift")))
        for token in [".macFocusable()", ".isTabBar"] {
            #expect(text.contains(token), "MacTabBar is missing \(token)")
        }
        let tabs = SourceScan.macCompiled(
            SourceScan.withoutComments(try SourceScan.text(at: SourceScan.url(of: "Phone/Controls/PaneTabs.swift"))))
        #expect(tabs.contains("MacTabBar("))
    }
}
