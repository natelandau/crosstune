import SwiftUI

extension EnvironmentValues {
    /// The walkthrough page whose arrival has finished, or nil before the first appears.
    @Entry var walkthroughLandedPage: WalkthroughPage?
    /// Whether this illustration's page has finished arriving. Each page's own pieces wait
    /// for it, so they enter after the page lands. True outside the walkthrough frame.
    @Entry var walkthroughPageLanded = true
}
