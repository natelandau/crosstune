import Foundation
import Testing

@testable import CrosstuneUI

@MainActor
struct RecordPulseHistoryTests {
    @Test func theRecordControlPulsesOnlyTheFirstTimeOnTheDevice() throws {
        let name = "RecordPulseHistoryTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(RecordPulseHistory(defaults: defaults).claimFirstPulse())
        #expect(RecordPulseHistory(defaults: defaults).claimFirstPulse() == false)
    }
}
