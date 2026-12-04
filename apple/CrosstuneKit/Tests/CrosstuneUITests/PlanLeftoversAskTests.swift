import CrosstuneAuth
import CrosstuneStore
import Testing

@testable import CrosstuneUI

/// Sign-out with only recordings and scans the plan has no room for asks before it deletes them,
/// and asks again after Export first.
@MainActor
struct PlanLeftoversAskTests {
    let leftovers = PlanLeftovers(recordings: 3, scans: 2)

    @Test func signOutWithOnlyPlanLeftoversAsks() throws {
        let ask = PlanLeftoversAsk()

        #expect(ask.signOutRefused(AccountSession.LeaveError.onlyPlanLeftovers(leftovers)))

        #expect(ask.isAsking)
        #expect(
            PlanLeftoversText.title(try #require(ask.leftovers), device: "iPhone")
                == "Delete 3 recordings and 2 scans from this iPhone?")
    }

    @Test func otherRefusalsAreNotAsked() {
        let ask = PlanLeftoversAsk()

        #expect(!ask.signOutRefused(AccountSession.LeaveError.unsyncedChanges))

        #expect(!ask.isAsking)
        #expect(ask.leftovers == nil)
    }

    @Test func exportFirstOpensTheExportThenAsksAgain() {
        let ask = PlanLeftoversAsk()
        _ = ask.signOutRefused(AccountSession.LeaveError.onlyPlanLeftovers(leftovers))

        ask.exportFirst()
        #expect(ask.isExporting)
        #expect(!ask.isAsking)

        ask.exportClosed()
        #expect(!ask.isExporting)
        #expect(ask.isAsking)
        #expect(ask.leftovers == leftovers)
    }

    @Test func deleteAndSignOutPassesTheLeftoversTheAskShowed() {
        let ask = PlanLeftoversAsk()
        _ = ask.signOutRefused(AccountSession.LeaveError.onlyPlanLeftovers(leftovers))

        #expect(ask.deleteAndSignOut() == leftovers)

        #expect(!ask.isAsking)
        #expect(ask.leftovers == nil)
    }

    @Test func cancelForgetsTheAsk() {
        let ask = PlanLeftoversAsk()
        _ = ask.signOutRefused(AccountSession.LeaveError.onlyPlanLeftovers(leftovers))

        ask.cancel()
        ask.exportClosed()

        #expect(!ask.isAsking)
    }
}
