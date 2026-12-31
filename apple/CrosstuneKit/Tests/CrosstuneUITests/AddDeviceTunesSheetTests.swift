import CrosstuneStore
import Testing

@testable import CrosstuneUI

/// The choice on signing in with tunes on both sides names everything the account holds, only
/// the kinds the device holds, and singular for one. The second ask names only what the device
/// would lose.
struct AddDeviceTunesSheetTests {
    @Test(arguments: [
        (CatalogContentCounts(tunes: 40, recordings: 1, scans: 2), "40 tunes, 1 recording, and 2 scans"),
        (CatalogContentCounts(tunes: 1, recordings: 0, scans: 1), "1 tune, 0 recordings, and 1 scan"),
    ])
    func theAccountLineNamesEveryKind(counts: CatalogContentCounts, listed: String) {
        #expect(AddDeviceTunesText.accountLine(counts).contains(listed))
    }

    @Test(arguments: [
        (CatalogContentCounts(tunes: 9, recordings: 3, scans: 0), "9 tunes and 3 recordings", "49 tunes"),
        (CatalogContentCounts(tunes: 1, recordings: 0, scans: 0), "1 tune", "41 tunes"),
        (
            CatalogContentCounts(tunes: 12, recordings: 4, scans: 3), "12 tunes, 4 recordings, and 3 scans",
            "52 tunes"
        ),
        (CatalogContentCounts(tunes: 1, recordings: 0, scans: 2), "1 tune and 2 scans", "41 tunes"),
        (CatalogContentCounts(tunes: 0, recordings: 1, scans: 0), "1 recording", "40 tunes"),
    ])
    func theChoicesNameOnlyTheKindsTheDeviceHolds(device: CatalogContentCounts, held: String, total: String) {
        let account = CatalogContentCounts(tunes: 40, recordings: 1, scans: 2)
        let add = AddDeviceTunesText.addBody(device: device, account: account, device: "iPhone")
        #expect(add.contains(total))
        for text in [
            add, AddDeviceTunesText.deleteChoiceBody(device, device: "iPhone"),
            AddDeviceTunesText.deleteTitle(device, device: "iPhone"),
        ] {
            #expect(text.contains(held))
            #expect(text.contains(" 0 ") == false)
        }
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
        #expect(ask.isShown == false)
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
