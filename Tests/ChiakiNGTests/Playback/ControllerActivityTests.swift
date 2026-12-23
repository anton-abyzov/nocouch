@testable import ChiakiNG
import Foundation
import Testing

/// Controller input is passed on as the person being active, but only now and then.
@Suite struct ControllerActivityTests {
    /// Returns which of the given input times are passed on.
    private func declared(_ times: [TimeInterval]) -> [Bool] {
        var activity = ControllerActivity()
        return times.map { activity.declares(at: $0) }
    }

    @Test func passesOnTheFirstInput() {
        #expect(declared([100]) == [true])
    }

    @Test func holdsBackInputSoonAfterTheLastOnePassedOn() {
        #expect(declared([100, 100.5, 104.9]) == [true, false, false])
    }

    @Test func passesOnInputOnceTheIntervalHasGone() {
        #expect(declared([100, 103, 105, 109, 110]) == [true, false, true, false, true])
    }

    @Test func passesOnInputWhenTheClockGoesBack() {
        #expect(declared([100, 50]) == [true, true])
    }

    @Test func keepsTheIOSScreenAwakeLongerThanItPassesInputOn() {
        #expect(ControllerActivity.grace > ControllerActivity.interval)
    }
}
