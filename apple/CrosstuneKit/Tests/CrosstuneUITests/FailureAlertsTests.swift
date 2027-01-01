import Testing

@testable import CrosstuneUI

extension FailureAlerts {
    /// The messages of every alert asked for, each closed in turn as the musician would.
    func takeAll() -> [String] {
        var messages: [String] = []
        while hasNext {
            showNext()
            if let shown { messages.append(shown.message) }
            close()
        }
        return messages
    }
}

@MainActor
struct FailureAlertsTests {
    @Test func aFailureWaitsForTheOneShownAndIsNeverLost() {
        let failures = FailureAlerts()
        failures.report("First")
        failures.showNext()

        failures.report("Second")
        failures.showNext()
        #expect(failures.shown?.message == "First")

        failures.close()
        #expect(failures.takeAll() == ["Second"])
    }

    @Test func aFailureStillToBeClosedIsNotSaidTwice() {
        let failures = FailureAlerts()
        failures.report("Same")
        failures.showNext()
        failures.report("Same")
        #expect(failures.hasNext == false)
        failures.close()
        #expect(failures.hasNext == false)

        failures.report("Same")
        #expect(failures.hasNext)
    }
}
