import CrosstuneStore
import Foundation
import Testing

@testable import CrosstuneUI

private let pageURL = "https://slippery-hill.com/r/42"

private func link(provider: String = "slippery_hill", ref: String? = "42") -> RecordingLink {
    RecordingLink(tuneID: "t1", url: pageURL, provider: provider, providerRef: ref, position: 0)
}

private func saved(url: String?, deleted: Bool = false) -> Recording {
    Recording(
        deletedAt: deleted ? Timestamp.now : nil, tuneID: "t1", source: "import", origin: "slippery_hill",
        originURL: url, addedAt: Timestamp.now)
}

@MainActor
struct AddToRecordingsTests {
    struct OfferCase: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let link: RecordingLink
        var recordings: [Recording] = []
        let offered: Bool
    }

    @Test(arguments: [
        OfferCase(testDescription: "an importable link with a ref", link: link(), offered: true),
        OfferCase(
            testDescription: "a provider that is not importable", link: link(provider: "youtube"), offered: false),
        OfferCase(testDescription: "a link without a ref", link: link(ref: nil), offered: false),
        OfferCase(
            testDescription: "a link already saved", link: link(), recordings: [saved(url: pageURL)], offered: false),
        OfferCase(
            testDescription: "a link whose saved recording is deleted", link: link(),
            recordings: [saved(url: pageURL, deleted: true)], offered: true),
        OfferCase(
            testDescription: "a link beside other recordings", link: link(),
            recordings: [saved(url: "https://slippery-hill.com/r/7"), saved(url: nil)], offered: true),
    ])
    func offersALinkThatCanBeImportedAndIsNotSaved(_ offer: OfferCase) {
        #expect(canAddToRecordings(link: offer.link, recordings: offer.recordings) == offer.offered)
    }
}
