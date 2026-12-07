import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneUI

@MainActor
struct DeleteAccountSheetTests {
    /// Only what can still be saved is listed before the delete clears it.
    @Test func theSheetListsTheAudioOnThisDevice() async throws {
        let root = TemporaryRoot()
        let store = try await storeWithAudioOnDevice(root)

        let items = await DeleteAccountSheet.itemsOnDevice(in: store)

        #expect(items.map(\.id) == ["r1"])
    }

    @Test func confirmationMatchesIgnoringCaseAndSpaces() {
        #expect(DeleteAccountSheet.confirmationMatches(" delete "))
        #expect(DeleteAccountSheet.confirmationMatches("DELETE"))
        #expect(DeleteAccountSheet.confirmationMatches("Delete"))
        #expect(DeleteAccountSheet.confirmationMatches(String(DeleteAccountSheet.confirmationText.dropLast())) == false)
        #expect(DeleteAccountSheet.confirmationMatches("\(DeleteAccountSheet.confirmationText) IT") == false)
        #expect(DeleteAccountSheet.confirmationMatches("") == false)
    }

    @Test func countLinesOmitZerosAndPluralize() {
        let lines = DeleteAccountSheet.countLines(AccountCounts(tunes: 1, lists: 0, recordings: 3))
        #expect(lines == ["1 tune", "3 recordings and their audio"])
    }

    @Test func countLinesPinSingularWording() {
        let lines = DeleteAccountSheet.countLines(AccountCounts(tunes: 0, lists: 1, recordings: 1))
        #expect(lines == ["1 list", "1 recording and its audio"])
    }

    @Test func theListIsOmittedWhileLoadingOrUnavailable() {
        #expect(DeleteAccountSheet.listLines(.loading) == [])
        #expect(DeleteAccountSheet.listLines(.unavailable) == [])
    }

    @Test func theListEndsWithSettingsOnceCountsAreAvailable() {
        let state = DeleteAccountSheet.CountsState.available(AccountCounts(tunes: 2, lists: 0, recordings: 0))
        #expect(DeleteAccountSheet.listLines(state) == ["2 tunes", DeleteAccountSheet.settingsLine])
    }

    @Test func theUnsyncedLineHidesOnlyWhileLoading() {
        #expect(DeleteAccountSheet.showsUnsyncedLine(.loading) == false)
        #expect(DeleteAccountSheet.showsUnsyncedLine(.unavailable))
        let state = DeleteAccountSheet.CountsState.available(AccountCounts(tunes: 0, lists: 0, recordings: 0))
        #expect(DeleteAccountSheet.showsUnsyncedLine(state))
    }

    @Test func deleteIsDisabledWhileCountsAreLoading() {
        #expect(DeleteAccountSheet.deleteEnabled(.loading, text: "DELETE", pending: false) == false)
    }

    @Test func deleteIsEnabledOnceConfirmedEvenWithUnavailableCounts() {
        #expect(DeleteAccountSheet.deleteEnabled(.unavailable, text: "DELETE", pending: false))
    }

    @Test func deleteIsEnabledOnceConfirmedWithAvailableCounts() {
        let state = DeleteAccountSheet.CountsState.available(AccountCounts(tunes: 0, lists: 0, recordings: 0))
        #expect(DeleteAccountSheet.deleteEnabled(state, text: "DELETE", pending: false))
    }

    @Test func theSubscriptionLinesFollowEveryPaidSource() {
        #expect(
            DeleteAccountSheet.subscriptionLines(Plan(kind: .premium, source: .apple))
                == [DeleteAccountSheet.appleSubscriptionLine])
        #expect(
            DeleteAccountSheet.subscriptionLines(Plan(kind: .premium, source: .stripe))
                == [DeleteAccountSheet.stripeSubscriptionLine])
        #expect(
            DeleteAccountSheet.subscriptionLines(Plan(kind: .premium, source: .comp, paidSources: [.apple, .stripe]))
                == [DeleteAccountSheet.appleSubscriptionLine, DeleteAccountSheet.stripeSubscriptionLine])
    }

    @Test(arguments: [
        Plan(kind: .free), Plan(kind: .premium, source: .trial), Plan(kind: .premium, source: .comp), .unknown,
    ])
    func aPlanWithNoPaidSourceHasNoSubscriptionLines(plan: Plan) {
        #expect(DeleteAccountSheet.subscriptionLines(plan).isEmpty)
    }

    @Test func onlyAnAppStoreSubscriberIsSentToAppStoreSettings() {
        let apple = Plan(kind: .premium, source: .apple)
        #expect(DeleteAccountSheet.appStoreSettings(apple, hasClient: true) == .button)
        // A build with no purchase client still links to Apple's subscription settings.
        #expect(
            DeleteAccountSheet.appStoreSettings(apple, hasClient: false)
                == .link(URL(string: "https://apps.apple.com/account/subscriptions")!))
        #expect(DeleteAccountSheet.appStoreSettings(Plan(kind: .premium, source: .stripe), hasClient: true) == nil)
        #expect(DeleteAccountSheet.appStoreSettings(Plan(kind: .free), hasClient: true) == nil)
        let compOverApple = Plan(kind: .premium, source: .comp, paidSources: [.apple])
        #expect(DeleteAccountSheet.appStoreSettings(compOverApple, hasClient: true) == .button)
    }

    @Test func theButtonNamesTheStepUnderWay() {
        #expect(
            DeleteAccountSheet.buttonLabel(pending: false, isConfirmingWithApple: false) == DeleteAccountSheet.title)
        #expect(
            DeleteAccountSheet.buttonLabel(pending: true, isConfirmingWithApple: true)
                == DeleteAccountSheet.confirmingWithApple)
        #expect(
            DeleteAccountSheet.buttonLabel(pending: true, isConfirmingWithApple: false) == DeleteAccountSheet.deleting)
    }

    @Test func theAppleLineShowsOnlyForAnAccountLinkedToApple() {
        #expect(DeleteAccountSheet.appleLines(hasAppleSignIn: true) == [DeleteAccountSheet.appleLine])
        #expect(DeleteAccountSheet.appleLines(hasAppleSignIn: false) == [])
    }

    @Test func theCopyMatchesTheWeb() throws {
        let web = try webCopy("web/src/features/settings/deleteAccountCopy.ts")
        let shared: [(String, String)] = [
            ("DELETE_ACCOUNT", DeleteAccountSheet.title),
            ("DELETE_ACCOUNT_TITLE", DeleteAccountSheet.heading),
            ("DELETE_ACCOUNT_LEAD", DeleteAccountSheet.lead),
            ("SETTINGS_LINE", DeleteAccountSheet.settingsLine),
            ("UNSYNCED_LINE", DeleteAccountSheet.unsyncedLine),
            ("CANNOT_UNDO", DeleteAccountSheet.cannotUndo),
            ("NO_RECOVERY", DeleteAccountSheet.noRecovery),
            ("DELETE_CONFIRMATION_TEXT", DeleteAccountSheet.confirmationText),
            ("STRIPE_SUBSCRIPTION_LINE", DeleteAccountSheet.stripeSubscriptionLine),
            ("APPLE_SUBSCRIPTION_LINE", DeleteAccountSheet.appleSubscriptionLine),
        ]
        for (name, value) in shared {
            let expected = try #require(web[name], "deleteAccountCopy.ts has no constant \(name)")
            #expect(value == expected, "\(name)")
        }
    }

    /// Delete waits for the export of what only this device holds, which it would clear under the
    /// zip, and for the zip's hand-off.
    @Test func deleteStaysDisabledWithoutConfirmationWhilePendingOrWhileExporting() {
        #expect(DeleteAccountSheet.deleteEnabled(.unavailable, text: "", pending: false) == false)
        #expect(DeleteAccountSheet.deleteEnabled(.unavailable, text: "DELETE", pending: true) == false)
        #expect(
            DeleteAccountSheet.deleteEnabled(.unavailable, text: "DELETE", pending: false, isExporting: true) == false)
    }

    #if os(macOS)
        /// The final confirm of an irreversible delete: filled danger, and never pressed by Return.
        @Test func theMacDeleteIsFilledDangerAndNeverTheDefault() {
            let action = DeleteAccountSheet.macDelete(title: DeleteAccountSheet.title, isEnabled: false) {}
            #expect(action.role == .destructiveFilled)
            #expect(action.isDefault == false)
            #expect(action.isEnabled == false)
            #expect(MacSheetAction.keyboardRoles(cancel: nil, primary: action).primary == nil)
        }

        /// The counts read as one block of text, a line each, settings last, as the list did.
        @Test func theMacCountsReadAsOneBlock() {
            let counts = AccountCounts(tunes: 2, lists: 1, recordings: 0)
            #expect(
                DeleteAccountSheet.countsBlock(.available(counts))
                    == "2 tunes\n1 list\n\(DeleteAccountSheet.settingsLine)")
            #expect(DeleteAccountSheet.countsBlock(.loading) == nil)
            #expect(DeleteAccountSheet.countsBlock(.unavailable) == nil)
        }
    #endif
}
