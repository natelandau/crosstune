@testable import CrosstuneUI

extension ImportModel {
    /// Presses Continue once the page has shown long enough to take a press.
    func pressContinue() async {
        readyMainButton(after: mainButtonWait)
        await continueToNextPage()
    }
}
