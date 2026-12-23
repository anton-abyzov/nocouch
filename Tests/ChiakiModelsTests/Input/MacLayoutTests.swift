import Testing
@testable import ChiakiModels

@Test func theMacLayoutReachesEveryButtonAndStickWithOneKeyEach() {
    let keys = InputPreset.mac.bindings.filter { $0.source == .macKey }
    let extras: Set<PlayStationControl> = [.touchpadLeft, .touchpadRight, .gyroHold]
    #expect(Set(keys.map(\.target)) == Set(PlayStationControl.allCases).subtracting(extras))
    #expect(Set(keys.map(\.code)).count == keys.count)
    // Insert, Forward Delete, Home, End, Page Up and Page Down are missing on Mac laptops
    #expect(Set(keys.map(\.code)).isDisjoint(with: [114, 117, 115, 119, 116, 121]))
}

@Test func theMacLayoutKeepsTheStandardControllerBindings() {
    let pad = { (preset: InputPreset) in preset.bindings.filter { $0.source == .gamepadButton } }
    #expect(pad(.mac) == pad(.standard))
}

#if os(macOS)
    @Test func aNewMacInstallationPlaysWithTheMacLayoutAndAValidConfiguration() throws {
        let configuration = try ControlsConfiguration.settingKey.defaultValue.validated()
        #expect(configuration.keyboardPreset == .mac)
        #expect(configuration.keyboardControlsController)
        #expect(configuration.virtualGamepad == .hidden)
    }
#endif

@Test func aTapShorterThanTheMinimumLastsThatLong() {
    var mapper = InputMapper()
    mapper.minimumHold = 0.06
    let cross = PlayStationControl.cross.bit
    mapper.press(source: .macKey, code: 49, down: true, preset: .mac, at: 10)
    mapper.press(source: .macKey, code: 49, down: false, preset: .mac, at: 10.004)
    mapper.settle(at: 10.05)
    #expect(mapper.state.buttons == cross)
    mapper.settle(at: 10.061)
    #expect(mapper.state == ControllerState())
}

@Test func aLongerPressEndsWhenTheKeyDoes() {
    var mapper = InputMapper()
    mapper.minimumHold = 0.06
    mapper.press(source: .macKey, code: 7, down: true, preset: .mac, at: 1)
    mapper.press(source: .macKey, code: 46, down: true, preset: .mac, at: 1.1)
    let both = (PlayStationControl.leftStickButton.bit ?? 0) | (PlayStationControl.rightStickButton.bit ?? 0)
    #expect(mapper.state.buttons == both)
    mapper.press(source: .macKey, code: 7, down: false, preset: .mac, at: 2)
    #expect(mapper.state.buttons == PlayStationControl.rightStickButton.bit)
    mapper.reset()
    #expect(mapper.state == ControllerState())
}

@Test func pressingAgainDuringTheMinimumKeepsTheKeyDown() {
    var mapper = InputMapper()
    mapper.minimumHold = 0.06
    mapper.press(source: .macKey, code: 49, down: true, preset: .mac, at: 0)
    mapper.press(source: .macKey, code: 49, down: false, preset: .mac, at: 0.01)
    mapper.press(source: .macKey, code: 49, down: true, preset: .mac, at: 0.03)
    mapper.settle(at: 1)
    #expect(mapper.state.buttons == PlayStationControl.cross.bit)
}

@Test func aMouseButtonIsHeldFromItsPressToItsRelease() {
    var preset = InputPreset.mac
    preset.bindings.append(InputBinding(source: .mouseButton, code: 0, label: "", target: .rightTrigger))
    var mapper = InputMapper()
    mapper.minimumHold = 0.06
    #expect(!mapper.holds(source: .mouseButton, code: 0))
    mapper.press(source: .mouseButton, code: 0, down: true, preset: preset, at: 1)
    #expect(mapper.holds(source: .mouseButton, code: 0))
    #expect(!mapper.holds(source: .macKey, code: 0))
    mapper.press(source: .mouseButton, code: 0, down: false, preset: preset, at: 1.01)
    #expect(!mapper.holds(source: .mouseButton, code: 0))
    #expect(mapper.state.rightTrigger == 255)
    mapper.settle(at: 1.07)
    #expect(mapper.state == ControllerState())
}
