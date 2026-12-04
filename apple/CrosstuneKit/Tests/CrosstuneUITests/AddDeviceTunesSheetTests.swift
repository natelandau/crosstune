import CrosstuneStore
import Testing

@testable import CrosstuneUI

/// The choice on signing in with tunes on both sides names each side's counts, and the second ask
/// names only what the device would lose.
struct AddDeviceTunesSheetTests {
    @Test(arguments: [
        (
            CatalogContentCounts(tunes: 12, recordings: 4, scans: 3),
            "This iPhone: 12 tunes, 4 recordings, 3 scans", "Your account: 12 tunes, 4 recordings, 3 scans"
        ),
        (
            CatalogContentCounts(tunes: 1, recordings: 0, scans: 1),
            "This iPhone: 1 tune, 0 recordings, 1 scan", "Your account: 1 tune, 0 recordings, 1 scan"
        ),
    ])
    func countLinesNameEveryKind(counts: CatalogContentCounts, device: String, account: String) {
        #expect(AddDeviceTunesText.deviceCounts(counts, device: "iPhone") == device)
        #expect(AddDeviceTunesText.accountCounts(counts) == account)
    }

    @Test(arguments: [
        (
            CatalogContentCounts(tunes: 12, recordings: 4, scans: 3),
            "Delete 12 tunes, 4 recordings, and 3 scans from this iPhone?"
        ),
        (CatalogContentCounts(tunes: 1, recordings: 0, scans: 2), "Delete 1 tune and 2 scans from this iPhone?"),
        (CatalogContentCounts(tunes: 0, recordings: 1, scans: 0), "Delete 1 recording from this iPhone?"),
    ])
    func deleteFromThisDeviceAsksAgain(counts: CatalogContentCounts, title: String) {
        #expect(AddDeviceTunesText.deleteTitle(counts, device: "iPhone") == title)
    }
}

/// Delete from this device deletes nothing until the person confirms the second ask.
@MainActor
struct DeleteDeviceTunesAskTests {
    @Test func deletesOnlyOnceConfirmed() async {
        var deletes = 0
        let ask = DeleteDeviceTunesAsk { deletes += 1 }

        ask.show()
        #expect(ask.isShown)
        #expect(deletes == 0)

        await ask.confirm()
        #expect(!ask.isShown)
        #expect(deletes == 1)
    }

    /// Cancel closes the dialog, which clears what it shows from.
    @Test func cancelDeletesNothing() {
        var deletes = 0
        let ask = DeleteDeviceTunesAsk { deletes += 1 }

        ask.show()
        ask.isShown = false

        #expect(deletes == 0)
    }
}
