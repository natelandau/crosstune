import Testing

@testable import CrosstuneUI

extension FailureAlerts {
    /// The messages of every alert asked for, each closed in turn as the musician would.
    func takeAll() -> [String] {
        var messages: [String] = []
        while hasNext {
            showNext()
            guard let shown else { break }
            messages.append(shown.message)
            close(shown)
        }
        return messages
    }
}

@MainActor
struct FailureAlertsTests {
    @Test func aFailureWaitsForTheOneShownAndIsNeverLost() throws {
        let failures = FailureAlerts()
        failures.report("First")
        failures.showNext()

        failures.report("Second")
        failures.showNext()
        #expect(failures.shown?.message == "First")

        failures.close(try #require(failures.shown))
        #expect(failures.takeAll() == ["Second"])
    }

    /// The system can report an alert gone before or after the press of OK that closed it.
    @Test(arguments: [true, false])
    func onlyOKEndsAFailure(reportedGoneFirst: Bool) throws {
        let failures = FailureAlerts()
        failures.report("First")
        failures.report("Second")
        failures.showNext()
        failures.showAgain()
        failures.showNext()
        let first = try #require(failures.shown)
        #expect(first.message == "First")

        if reportedGoneFirst { failures.showAgain() }
        failures.close(first)
        if !reportedGoneFirst { failures.showAgain() }

        #expect(failures.takeAll() == ["Second"])
    }

    @Test func aFailureStillToBeClosedIsNotSaidTwice() throws {
        let failures = FailureAlerts()
        failures.report("Same")
        failures.showNext()
        failures.report("Same")
        #expect(failures.hasNext == false)
        failures.close(try #require(failures.shown))
        #expect(failures.hasNext == false)

        failures.report("Same")
        #expect(failures.hasNext)
    }
}
