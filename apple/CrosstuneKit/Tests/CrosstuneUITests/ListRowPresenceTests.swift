import Testing

@testable import CrosstuneUI

@MainActor
struct ListRowPresenceTests {
    @Test(arguments: [
        // A screen opens as it is: the first known value never moves.
        (old: nil as Bool?, new: true as Bool?, presence: ListRowPresence.hidden, step: ListRowPresence.Step.appear),
        (old: nil, new: false, presence: .hidden, step: .none),
        // A change seen on screen moves.
        (old: false, new: true, presence: .hidden, step: .insert),
        (old: true, new: false, presence: .shown, step: .leave),
        // A value that reads nil for a moment while the screen reloads moves nothing.
        (old: true, new: nil, presence: .shown, step: .none),
        (old: true, new: true, presence: .shown, step: .none),
        // A row caught partway, as when its screen left during the motion, finishes at once.
        (old: true, new: true, presence: .arriving, step: .appear),
        (old: false, new: true, presence: .leaving, step: .appear),
        (old: false, new: false, presence: .leaving, step: .remove),
        (old: true, new: false, presence: .arriving, step: .remove),
    ])
    func eachChangeTakesItsStep(old: Bool?, new: Bool?, presence: ListRowPresence, step: ListRowPresence.Step) {
        #expect(ListRowPresence.step(from: old, to: new, presence: presence) == step)
    }
}
