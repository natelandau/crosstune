import CrosstuneStore
import Testing

@testable import CrosstuneUI

/// The choice on signing in with tunes on both sides names everything the account holds, only
/// the kinds the device holds, and singular for one. The second ask names only what the device
/// would lose.
struct AddDeviceTunesSheetTests {
    @Test(arguments: [
        (
            CatalogContentCounts(tunes: 40, recordings: 1, scans: 2),
            "Your account already has 40 tunes, 1 recording, and 2 scans. They stay either way."
        ),
        (
            CatalogContentCounts(tunes: 1, recordings: 0, scans: 1),
            "Your account already has 1 tune, 0 recordings, and 1 scan. They stay either way."
        ),
    ])
    func theAccountLineNamesEveryKind(counts: CatalogContentCounts, line: String) {
        #expect(AddDeviceTunesText.accountLine(counts) == line)
    }

    @Test(arguments: [
        (
            CatalogContentCounts(tunes: 9, recordings: 3, scans: 0),
            "Your account gets this iPhone's 9 tunes and 3 recordings, for 49 tunes in all. "
                + "A tune that is in both shows twice.",
            "The 9 tunes and 3 recordings on this iPhone are deleted. Your account stays as it is."
        ),
        (
            CatalogContentCounts(tunes: 1, recordings: 0, scans: 0),
            "Your account gets this iPhone's 1 tune, for 41 tunes in all. A tune that is in both shows twice.",
            "The 1 tune on this iPhone is deleted. Your account stays as it is."
        ),
    ])
    func theChoicesNameOnlyTheKindsTheDeviceHolds(device: CatalogContentCounts, add: String, delete: String) {
        let account = CatalogContentCounts(tunes: 40, recordings: 1, scans: 2)
        #expect(AddDeviceTunesText.addBody(device: device, account: account, device: "iPhone") == add)
        #expect(AddDeviceTunesText.deleteChoiceBody(device, device: "iPhone") == delete)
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
