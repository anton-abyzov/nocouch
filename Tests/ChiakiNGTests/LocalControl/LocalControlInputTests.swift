import ChiakiClients
import ChiakiClientsLive
import ChiakiFeatures
import ChiakiModels
import FarstickControl
import Foundation
import Testing
@testable import ChiakiNG

@MainActor private final class Stream {
}

/// An input over a clock the test moves, with a stream attached and the answers each client got.
@MainActor private final class Bench {
    var instant = ContinuousClock.Instant.now
    var reason = "a settings panel is open"
    var answers: [LocalControlResponse] = []
    let stream = Stream()
    let first = UUID()
    let second = UUID()
    private(set) lazy var input = LocalControlInput(
        pauseReason: { [unowned self] in reason },
        now: { [unowned self] in instant }
    )

    init(playing: Bool = true) {
        input.setEnabled(true)
        if playing {
            input.attach(ObjectIdentifier(stream))
            input.follow(ObjectIdentifier(stream), active: true)
        }
    }

    func press(_ names: [String], hold: Int = 120, from client: UUID? = nil) throws {
        send(.press(try LocalControlPress(names, holdMilliseconds: hold)), from: client)
    }

    func send(_ request: LocalControlRequest, from client: UUID? = nil) {
        input.handle(request, from: client ?? first) { [weak self] in
            self?.answers.append($0)
        }
    }

    func take(after milliseconds: Int = 0) -> ControllerState {
        instant = instant.advanced(by: .milliseconds(milliseconds))
        return input.take()
    }

    func status() -> LocalControlStatus? {
        var status: LocalControlStatus?
        input.handle(.status, from: second) {
            status = $0.status
        }
        return status
    }

    var codes: [LocalControlError.Code?] {
        answers.map { $0.error?.code }
    }
}

private func bits(_ controls: PlayStationControl...) -> UInt32 {
    controls.reduce(0) { $0 | ($1.bit ?? 0) }
}

@MainActor @Suite struct LocalControlInputTests {
    @Test func l3AndR3AreHeldTogetherAndReachTheLane() throws {
        let bench = Bench()
        try bench.press(["l3", "r3"], hold: 200)
        let state = bench.take()
        #expect(state.buttons == bits(.leftStickButton, .rightStickButton))
        #expect(bench.input.activity.held == [.leftStickButton, .rightStickButton])
        var lane = GameInputLane(GameInputLane.Assignment(
            device: nil, name: "", preset: .standard, preferences: ControllerPreferences(), chord: nil,
            ownsMicrophone: false, blocksStreamMenuChord: true
        ))
        lane.overlay = GameInputLane.Overlay(keys: state)
        #expect(lane.state().buttons == bits(.leftStickButton, .rightStickButton))
    }

    @Test func everyControlNameHasItsOwnControl() throws {
        #expect(Set(LocalControlButton.allCases.map(\.control)).count == LocalControlButton.allCases.count)
        #expect(LocalControlButton.create.control == .share)
        for button in LocalControlButton.allCases where button != .create {
            #expect(button.control.rawValue == button.rawValue)
        }
        let bench = Bench()
        try bench.press(["l2", "r2", "create"])
        let state = bench.take()
        #expect(state.leftTrigger == 255 && state.rightTrigger == 255)
        #expect(state.buttons == bits(.share))
    }

    @Test func aHoldStartsWithItsFirstFrameAndAnswersOnceItIsOver() throws {
        let bench = Bench()
        try bench.press(["cross"])
        // A main thread that was busy for a second still sends the whole press
        #expect(bench.take(after: 1000).buttons == bits(.cross))
        #expect(bench.take(after: 119).buttons == bits(.cross))
        #expect(bench.answers.isEmpty)
        #expect(bench.take(after: 1).buttons == 0)
        #expect(bench.input.activity.held.isEmpty)
        #expect(bench.answers.isEmpty)
        #expect(bench.take(after: 40).buttons == 0)
        #expect(bench.codes == [nil])
        #expect(bench.take(after: 1000) == ControllerState())
        #expect(bench.answers.count == 1)
    }

    @Test func overlappingHoldsNeitherCutEachOtherShortNorStick() throws {
        let bench = Bench()
        try bench.press(["cross", "l3"], hold: 100, from: bench.first)
        _ = bench.take()
        try bench.press(["cross"], hold: 300, from: bench.second)
        #expect(bench.take(after: 50).buttons == bits(.cross, .leftStickButton))
        #expect(bench.take(after: 50).buttons == bits(.cross))
        #expect(bench.take(after: 249).buttons == bits(.cross))
        #expect(bench.take(after: 1).buttons == 0)
        _ = bench.take(after: 40)
        #expect(bench.codes == [nil, nil])
    }

    @Test func aShorterOverlappingHoldDoesNotEndALongerOne() throws {
        let bench = Bench()
        try bench.press(["cross"], hold: 500)
        _ = bench.take()
        try bench.press(["cross"], hold: 40)
        _ = bench.take()
        #expect(bench.take(after: 100).buttons == bits(.cross))
        #expect(bench.take(after: 400).buttons == 0)
    }

    @Test func aStickGoesUpForPositiveYAndCentresAgain() {
        let bench = Bench()
        bench.send(.stick(try! LocalControlStick("left", x: 0, y: 1)))
        let state = bench.take()
        #expect(state.leftY == -Int16.max && state.leftX == 0 && state.rightY == 0)
        #expect(bench.input.activity.held == [.leftStickUp])
        #expect(bench.take(after: 120) == ControllerState())
    }

    @Test func aDisconnectedClientLosesOnlyItsOwnHold() throws {
        let bench = Bench()
        try bench.press(["cross"], hold: 5000, from: bench.first)
        try bench.press(["circle"], hold: 5000, from: bench.second)
        #expect(bench.take().buttons == bits(.cross, .circle))
        bench.input.disconnected(bench.first)
        #expect(bench.take().buttons == bits(.circle))
        #expect(bench.codes == [.interrupted])
    }

    @Test func aReleaseRequestLetsEveryClientsHoldsGo() throws {
        let bench = Bench()
        try bench.press(["cross"], hold: 5000, from: bench.first)
        _ = bench.take()
        bench.send(.release, from: bench.second)
        #expect(bench.take() == ControllerState())
        #expect(bench.codes == [.interrupted, nil])
    }

    @Test func turningItOffLetsGoAndRefuses() throws {
        let bench = Bench()
        try bench.press(["cross"], hold: 5000)
        bench.input.setEnabled(false)
        #expect(bench.take() == ControllerState())
        try bench.press(["cross"])
        #expect(bench.codes == [.interrupted, .turnedOff])
        bench.input.setEnabled(true)
        #expect(bench.take() == ControllerState())
    }

    @Test func losingTheRouteLetsGoAndNothingComesBackWithIt() throws {
        let bench = Bench()
        let stream = ObjectIdentifier(bench.stream)
        try bench.press(["cross"], hold: 5000)
        _ = bench.take()
        bench.input.follow(stream, active: false)
        #expect(bench.take() == ControllerState())
        #expect(bench.input.activity.held.isEmpty)
        try bench.press(["cross"])
        #expect(bench.codes == [.interrupted, .inputPaused])
        #expect(bench.answers.last?.error?.reason.contains("a settings panel is open") == true)
        bench.input.follow(stream, active: true)
        #expect(bench.take() == ControllerState())
    }

    @Test func theEndOfTheStreamLetsGoAndRefuses() throws {
        let bench = Bench()
        try bench.press(["cross"], hold: 5000)
        bench.input.detach(ObjectIdentifier(bench.stream))
        #expect(bench.take() == ControllerState())
        try bench.press(["cross"])
        #expect(bench.codes == [.interrupted, .noStream])
    }

    @Test func aStreamThatWasReplacedNoLongerCounts() throws {
        let bench = Bench()
        let next = Stream()
        try bench.press(["cross"], hold: 5000)
        bench.input.attach(ObjectIdentifier(next))
        #expect(bench.codes == [.interrupted])
        bench.input.follow(ObjectIdentifier(bench.stream), active: true)
        #expect(bench.status()?.acceptsInput == false)
        bench.input.follow(ObjectIdentifier(next), active: true)
        bench.input.detach(ObjectIdentifier(bench.stream))
        #expect(bench.status()?.acceptsInput == true)
    }

    @Test func statusSaysWhetherAPressWouldLand() throws {
        let idle = Bench(playing: false)
        #expect(idle.status()
            == LocalControlStatus(streaming: false, acceptsInput: false, reason: "No stream is playing.", held: []))
        let bench = Bench()
        try bench.press(["l3", "r3"])
        try bench.press(["r3"])
        #expect(bench.status()
            == LocalControlStatus(streaming: true, acceptsInput: true, reason: nil, held: ["l3", "r3"]))
    }

    @Test func theStreamsPlayersDriveTheRouteAndTheOverlayTakesTheHolds() async throws {
        let services = TestComposition.scratch.input
        let native = try NativeStreamPlayer(inputs: services).native
        let players = StreamPlayers(
            environment: InputEnvironment(player: native, services: services),
            configuration: ControlsConfiguration(),
            options: StreamInputOptions()
        )
        let input = services.localControl.input
        input.setEnabled(true)
        defer {
            input.setEnabled(false)
        }
        // begin() would look for real controllers, so the attachment it makes is made here
        input.attach(ObjectIdentifier(players))
        var answers: [LocalControlError.Code?] = []
        func press(hold: Int) throws {
            input.handle(.press(try LocalControlPress(["cross"], holdMilliseconds: hold)), from: UUID()) {
                answers.append($0.error?.code)
            }
        }
        try press(hold: 40)
        #expect(answers == [.inputPaused])
        players.change(to: .active)
        try press(hold: 40)
        for _ in 0..<200 where answers.count == 1 {
            players.overlay.publish(active: true)
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(answers == [.inputPaused, nil])
        try press(hold: 5000)
        players.change(to: .suspended)
        #expect(answers == [.inputPaused, nil, .interrupted])
        players.change(to: .active)
        try press(hold: 5000)
        players.stop()
        try press(hold: 40)
        #expect(answers == [.inputPaused, nil, .interrupted, .interrupted, .noStream])
    }

    @Test func aReconnectingStreamRefusesAndEndsHoldsUntilItIsBack() throws {
        let input = LocalControlInput()
        let owner = Stream()
        let stream = ObjectIdentifier(owner)
        input.setEnabled(true)
        input.attach(stream)
        input.follow(stream, active: true)
        var answers: [LocalControlError.Code?] = []
        func press() throws {
            input.handle(.press(try LocalControlPress(["cross"], holdMilliseconds: 5000)), from: UUID()) {
                answers.append($0.error?.code)
            }
        }
        try press()
        #expect(input.take().buttons != 0)
        input.connection(stream, lost: true)
        #expect(answers == [.interrupted])
        #expect(input.take() == ControllerState())
        // Gaining focus meanwhile does not make up for the lost connection
        input.follow(stream, active: true)
        try press()
        #expect(answers == [.interrupted, .inputPaused])
        input.connection(stream, lost: false)
        try press()
        #expect(input.take().buttons != 0)
        input.detach(stream)
    }

    @Test func aQuickActionChosenJustBeforeTheStreamHasInputAgainReachesIt() throws {
        let sent = Sent()
        let services = InputServices(leases: StreamLeases()) { sent.actions.append($0) }
        let native = try NativeStreamPlayer(inputs: services).native
        let players = StreamPlayers(
            environment: InputEnvironment(player: native, services: services),
            configuration: ControlsConfiguration(),
            options: StreamInputOptions()
        )
        players.change(to: .active)
        #expect(!sent.actions.contains(.releasedAll))
        players.change(to: .suspended)
        #expect(sent.actions.filter { $0 == .releasedAll }.count == 1)
        #expect(sent.actions.last == .releasedAll)
        players.change(to: .active)
        #expect(sent.actions.filter { $0 == .releasedAll }.count == 1)
        #expect(sent.actions.last == .unlockedAll)
        players.stop()
        #expect(sent.actions.last == .releasedAll)
    }

    @MainActor private final class Sent {
        var actions: [VirtualGamepadFeature.Action] = []
    }
}
