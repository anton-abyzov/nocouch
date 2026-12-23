import ChiakiModels
import ComposableArchitecture
import Testing
@testable import ChiakiFeatures

@MainActor private func mountedPad(
    _ clock: TestClock<Duration> = TestClock(),
    link: VirtualGamepadLink = VirtualGamepadLink()
) async -> TestStoreOf<VirtualGamepadFeature> {
    let store = TestStore(initialState: VirtualGamepadFeature.State()) {
        VirtualGamepadFeature()
    } withDependencies: {
        $0.continuousClock = clock
        $0.virtualGamepadLink = link
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.appeared)
    return store
}

/// Every control a DualSense has as a button, with the bit or trigger the console reads for it.
private let buttons: [PlayStationControl] = [
    .cross, .circle, .square, .triangle, .left, .right, .dpadUp, .down, .leftShoulder, .rightShoulder,
    .leftStickButton, .rightStickButton, .options, .share, .touchpad, .system
]

@MainActor @Test(arguments: buttons) func clickingAButtonSendsItsOwnBitAndLetsItGo(
    _ control: PlayStationControl
) async throws {
    let link = VirtualGamepadLink()
    let store = await mountedPad(link: link)
    let bit = try #require(control.bit)
    await store.send(.pressed(control, down: true))
    #expect(link.pad.buttons == bit)
    await store.send(.pressed(control, down: false))
    #expect(link.pad == ControllerState())
    await store.skipInFlightEffects(strict: false)
}

@MainActor @Test func theTriggersPressFully() async {
    let link = VirtualGamepadLink()
    let store = await mountedPad(link: link)
    await store.send(.pressed(.leftTrigger, down: true))
    await store.send(.pressed(.rightTrigger, down: true))
    #expect(link.pad.leftTrigger == .max)
    #expect(link.pad.rightTrigger == .max)
    await store.skipInFlightEffects(strict: false)
}

@MainActor @Test func theStickClicksQuickActionPressesBothTogetherAndEnds() async throws {
    let clock = TestClock()
    let link = VirtualGamepadLink()
    let store = await mountedPad(clock, link: link)
    let both = try #require(PlayStationControl.leftStickButton.bit) | #require(PlayStationControl.rightStickButton.bit)
    await store.send(PadQuickAction.bothSticks.press)
    #expect(link.pad.buttons == both)
    await clock.advance(by: VirtualGamepadFeature.quickPress - .milliseconds(1))
    #expect(link.pad.buttons == both)
    await clock.advance(by: .milliseconds(1))
    await store.receive(\.timedPressElapsed)
    #expect(link.pad == ControllerState())
    await store.skipInFlightEffects(strict: false)
}

@MainActor @Test func aLockHoldsAControlUntilItIsClickedAgain() async {
    let store = await mountedPad()
    await store.send(.lockToggled(.leftStickButton))
    await store.send(.pressed(.rightStickButton, down: true))
    #expect(store.state.pad.holds(.leftStickButton))
    #expect(store.state.pad.holds(.rightStickButton))
    await store.send(.pressed(.rightStickButton, down: false))
    #expect(store.state.pad.holds(.leftStickButton))
    await store.send(.pressed(.leftStickButton, down: true))
    await store.send(.pressed(.leftStickButton, down: false))
    #expect(store.state.pad.isIdle)
    #expect(store.state.locked.isEmpty)
    await store.send(.lockToggled(.cross))
    await store.send(.lockToggled(.cross))
    #expect(store.state.pad.isIdle)
    await store.skipInFlightEffects(strict: false)
}

@MainActor @Test func aTimedPressDoesNotCutAHeldControlShort() async {
    let clock = TestClock()
    let store = await mountedPad(clock)
    await store.send(.pressed(.system, down: true))
    await store.send(PadQuickAction.system.press)
    await clock.advance(by: VirtualGamepadFeature.quickPress)
    await store.receive(\.timedPressElapsed)
    #expect(store.state.pad.holds(.system))
    await store.send(.pressed(.system, down: false))
    #expect(store.state.pad.isIdle)
    await store.skipInFlightEffects(strict: false)
}

@MainActor @Test func aSecondTimedPressOfAControlDecidesWhenItEnds() async {
    let clock = TestClock()
    let store = await mountedPad(clock)
    await store.send(PadQuickAction.system.press)
    await clock.advance(by: .milliseconds(100))
    await store.send(PadQuickAction.systemHold.press)
    await clock.advance(by: .milliseconds(100))
    await store.receive(\.timedPressElapsed)
    #expect(store.state.pad.holds(.system))
    await clock.advance(by: VirtualGamepadFeature.longPress)
    await store.receive(\.timedPressElapsed)
    #expect(store.state.pad.isIdle)
    await store.skipInFlightEffects(strict: false)
}

/// The ways a held controller must let everything go.
private let releases: [VirtualGamepadFeature.Action] = [
    .releasedAll, .disappeared, .overlayBlockingChanged(true), .streamMenuChanged(.panel),
    .presenceToggled(controllerConnected: false), .preferred(.hidden)
]

@MainActor @Test(arguments: releases) func everyWayOutReleasesHoldsLocksSticksAndTimedPresses(
    _ release: VirtualGamepadFeature.Action
) async {
    let clock = TestClock()
    let link = VirtualGamepadLink()
    let store = await mountedPad(clock, link: link)
    await store.send(.pressed(.cross, down: true))
    await store.send(.lockToggled(.leftStickButton))
    await store.send(.moved(.left, x: 0, y: -1))
    await store.send(.stickLocked(.left))
    await store.send(PadQuickAction.systemHold.press)
    #expect(!store.state.pad.isIdle)
    await store.send(release)
    #expect(link.pad == ControllerState())
    #expect(store.state.locked.isEmpty)
    #expect(store.state.lockedSticks.isEmpty)
    // The timer of the press that was cut short must not touch a later one
    await clock.advance(by: VirtualGamepadFeature.longPress)
    #expect(store.state.pad.isIdle)
    await store.skipInFlightEffects(strict: false)
}

@MainActor @Test func aLockedStickStaysTiltedUntilItIsMovedAgain() async {
    let store = await mountedPad()
    await store.send(.moved(.left, x: 0, y: -1))
    await store.send(.stickLocked(.left))
    #expect(store.state.pad.state.leftY == -.max)
    #expect(store.state.lockedSticks == [.left])
    await store.send(.moved(.left, x: 0.2, y: 0))
    #expect(store.state.lockedSticks.isEmpty)
    await store.send(.released(.left))
    #expect(store.state.pad.isIdle)
    await store.send(.stickLocked(.left))
    #expect(store.state.lockedSticks.isEmpty)
    await store.skipInFlightEffects(strict: false)
}

@MainActor @Test func quickActionsDoNothingWithoutAStreamOrUnderTheMenu() async {
    let store = await mountedPad()
    await store.send(.streamMenuChanged(.panel))
    await store.send(PadQuickAction.system.press)
    await store.send(.lockToggled(.cross))
    #expect(store.state.pad.isIdle)
    await store.send(.streamMenuChanged(.closed))
    await store.send(.disappeared)
    await store.send(PadQuickAction.system.press)
    #expect(store.state.pad.isIdle)
    await store.skipInFlightEffects(strict: false)
}

@MainActor @Test func aPressMissedWhileNoStreamTookInputDoesNotReachALaterOne() async {
    let link = VirtualGamepadLink()
    let store = await mountedPad(link: link)
    await store.send(.pressed(.cross, down: true))
    await store.send(.pressed(.cross, down: false))
    link.discardMissed()
    #expect(link.take() == ControllerState())
    await store.skipInFlightEffects(strict: false)
}

@MainActor @Test func keyLabelsFollowTheLayoutAndTheKeyboardMode() {
    var configuration = ControlsConfiguration()
    configuration.presets = [.mac, .standard]
    configuration.selectedPresetID = InputPreset.macID
    configuration.keyboardMode = .controller
    #expect(PadKeyHints(configuration)[.leftStickButton] == "X")
    #expect(PadKeyHints(configuration)[.rightStickButton] == "M")
    configuration.keyboardMode = .typeOnConsole
    #expect(PadKeyHints(configuration) == .none)
}

@MainActor @Test func aDragThatOutlastsTheControllerDoesNotLeaveAStickTilted() async {
    let link = VirtualGamepadLink()
    let store = await mountedPad(link: link)
    await store.send(.moved(.left, x: 0, y: -1))
    await store.send(.preferred(.hidden))
    #expect(link.pad == ControllerState())
    await store.send(.moved(.left, x: 0, y: -1))
    await store.send(.stickLocked(.left))
    #expect(link.pad == ControllerState())
    #expect(store.state.lockedSticks.isEmpty)
    await store.skipInFlightEffects(strict: false)
}

@Test func noQuickActionSharesItsShortcutWithAnotherOrWithTheTouchpads() {
    let letters = PadQuickAction.allCases.map { String($0.shortcut.character).uppercased() }
    #expect(Set(letters).count == letters.count)
    #expect(!letters.contains(TouchpadShortcut.standard.key?.label ?? ""))
    // Show or hide the controller, and Release Everything
    #expect(!letters.contains("K") && !letters.contains("0"))
}

@MainActor @Test func aFadingControllerTakesNoPressOrLock() async {
    let link = VirtualGamepadLink()
    let store = await mountedPad(link: link)
    await store.send(.preferred(.hidden))
    await store.send(.pressed(.cross, down: true))
    await store.send(.lockToggled(.leftStickButton))
    #expect(link.pad == ControllerState())
    #expect(store.state.locked.isEmpty && store.state.pointerHeld.isEmpty)
    await store.skipInFlightEffects(strict: false)
}

@MainActor @Test func regainingInputDropsLocksAndKeepsTheClickThatBroughtItBack() async {
    let link = VirtualGamepadLink()
    let store = await mountedPad(link: link)
    await store.send(.lockToggled(.leftStickButton))
    await store.send(.moved(.right, x: 1, y: 0))
    await store.send(.stickLocked(.right))
    await store.send(.pressed(.cross, down: true))
    await store.send(.unlockedAll)
    #expect(store.state.locked.isEmpty && store.state.lockedSticks.isEmpty)
    #expect(store.state.pad.holds(.cross) && !store.state.pad.holds(.leftStickButton))
    #expect(link.pad.rightX == 0)
    await store.skipInFlightEffects(strict: false)
}

@MainActor @Test func aPressLetGoOnPauseDoesNotComeBackForItsMinimumHold() async {
    let clock = ContinuousClock.now
    let link = VirtualGamepadLink { clock }
    let store = await mountedPad(link: link)
    await store.send(.pressed(.cross, down: true))
    #expect(link.take().buttons != 0)
    await store.send(.releasedAll)
    link.discardMissed()
    #expect(link.take() == ControllerState())
    await store.skipInFlightEffects(strict: false)
}
