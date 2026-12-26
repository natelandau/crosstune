import Foundation
import StoreKit
import Testing

@testable import CrosstuneUI

struct UpdateRequiredTests {
    private let appStore = URL(string: "https://apps.apple.com/app/id123")
    private let testFlight = URL(string: "itms-beta://beta.example/app")

    @MainActor @Test func wordsAreTheWebs() throws {
        try expectMatchesWeb(
            "web/src/features/account/keptDataCopy.ts",
            [
                ("UPDATE_TITLE", UpdateRequiredView.title), ("UPDATE_BODY", UpdateRequiredView.message),
                ("UPDATE", UpdatePromptText.update),
            ])
    }

    @Test(arguments: [
        (isTestFlight: true, expected: "itms-beta://beta.example/app"),
        (isTestFlight: false, expected: "https://apps.apple.com/app/id123"),
    ])
    @MainActor func updateOpensTheStoreTheBuildCameFrom(isTestFlight: Bool, expected: String) {
        let url = UpdateRequiredView.destination(
            isTestFlight: isTestFlight, appStoreURL: appStore, testFlightURL: testFlight)
        #expect(url?.absoluteString == expected)
    }

    @MainActor @Test func updateGoesNowhereUntilTheBuildsStoreIsKnown() {
        let url = UpdateRequiredView.destination(isTestFlight: nil, appStoreURL: appStore, testFlightURL: testFlight)
        #expect(url == nil)
    }

    @MainActor @Test func aTestFlightBuildWithoutATestFlightLinkUsesTheAppStore() {
        let url = UpdateRequiredView.destination(isTestFlight: true, appStoreURL: appStore, testFlightURL: nil)
        #expect(url == appStore)
    }

    private struct Unreadable: Error {}

    @Test(arguments: [
        (AppStore.Environment.sandbox, true), (.production, false), (.xcode, false),
    ])
    func onlyASandboxBuildIsTestFlight(environment: AppStore.Environment, expected: Bool) async {
        #expect(await UpdateRequiredView.isTestFlightBuild { environment } == expected)
    }

    @Test func anUnreadableTransactionFallsBackToTheAppStore() async {
        #expect(await UpdateRequiredView.isTestFlightBuild { throw Unreadable() } == false)
    }
}
