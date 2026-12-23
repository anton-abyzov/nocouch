import ChiakiModels
import ComposableArchitecture
import Foundation
import SwiftUI

/// The on-screen gamepad for touch play: which controls are held, whether the gamepad and its secondary
/// controls are visible, and whether the stream menu or an overlay takes touches instead.
///
/// The gamepad rests as a faint outline ``restDelay`` after its last use and the secondary controls fade
/// ``secondaryLinger`` after theirs, each timed by a cancellable clock effect that waits again while a control
/// still holds it. Every change to the pad is published into the ``VirtualGamepadLink`` as it is reduced, where
/// the stream's input takes it each frame.
///
/// ```
/// attention: awake --rest elapsed while idle--> resting --any use--> awake
/// secondary: hidden --reveal or a secondary control--> lit --linger elapsed while none is held--> hidden
/// ```
@Reducer
public struct VirtualGamepadFeature {
    /// Whether the secondary controls, such as shoulders, triggers, the D-pad and system buttons, are shown.
    public enum Secondary: Equatable, Sendable {
        /// The secondary controls are faded out.
        case hidden
        /// The secondary controls are visible after recent use.
        case lit
    }

    /// Whether the gamepad is drawn in full or rests as a faint outline after a spell without touches.
    public enum Attention: Equatable, Sendable {
        /// The gamepad is drawn in full.
        case awake
        /// The gamepad has faded to a faint outline and still takes touches, which wake it.
        case resting
    }

    /// How much of the stream menu is open, which decides whether the gamepad gives way to it.
    public enum StreamMenu: Equatable, Sendable {
        /// The stream menu is closed.
        case closed
        /// A full stream menu panel is open.
        case panel
    }

    /// The on-screen gamepad's state.
    @ObservableState
    public struct State: Equatable {
        /// The held buttons and stick positions.
        public var pad = VirtualGamepad()
        /// Whether the secondary controls are currently visible.
        public var secondary = Secondary.hidden
        /// Whether the gamepad is drawn in full or resting.
        public var attention = Attention.awake
        /// When the gamepad is shown now: the saved choice, or the stream's own toggle once used.
        public var presence = VirtualGamepadPresence.automatic
        /// The saved presence, which replaces ``presence`` only when it changes.
        public var preferred = VirtualGamepadPresence.automatic
        /// How much of the stream menu is open.
        public var streamMenu = StreamMenu.closed
        /// Whether a panel, sheet or other presentation holds the menu input gate.
        public var overlayBlocking = false
        /// Whether the stream's input has lent the gamepad a virtual touchpad.
        public var touchpadAttached = false
        /// Whether the gamepad was used within the last ``VirtualGamepadFeature/recentUse``.
        public var usedJustNow = false
        /// Whether a debug build shows the gamepad over a dimmed screen for previews and test scripts.
        public var previewing = false

        /// The controls the pointer or a finger holds down now.
        public var pointerHeld = Set<PlayStationControl>()

        /// The controls locked down until they are pressed again, so one pointer can hold a chord.
        public var locked = Set<PlayStationControl>()

        /// The sticks left at a position until they are moved again.
        public var lockedSticks = Set<VirtualGamepad.Stick>()

        /// The controls a timed press holds, each with the number of the press that ends it.
        public var timed: [PlayStationControl: Int] = [:]

        /// How many timed presses have started.
        public var timedPresses = 0

        /// Whether a stream shows the layer the gamepad lives in, so menu commands can reach it.
        public var isMounted = false

        /// Whether the pointer is over the gamepad.
        public var pointerOver = false

        /// Creates a gamepad with nothing held, in the automatic presence and awake.
        public init() {
        }

        /// Whether a press or a drag counts. A pointer can still reach the gamepad while it fades away.
        var takesInput: Bool {
            presence != .hidden && !yieldsToOverlay
        }

        /// Whether the gamepad gives way to an open stream menu panel or a blocking overlay.
        public var yieldsToOverlay: Bool {
            switch streamMenu {
            case .closed:
                overlayBlocking
            case .panel:
                true
            }
        }
    }

    /// What touches, the stream's input and the clock do to the gamepad.
    public enum Action: Equatable, Sendable {
        /// A control was pressed or released.
        case pressed(PlayStationControl, down: Bool)
        /// A stick moved to a position from -1 to 1 on each axis.
        case moved(VirtualGamepad.Stick, x: Double, y: Double)
        /// A stick returned to centre.
        case released(VirtualGamepad.Stick)
        /// The gamepad was touched without pressing a control, which wakes it.
        case touched
        /// The secondary controls were asked for, which shows them and restarts their linger.
        case secondaryRevealed
        /// The stream's toggle flipped the gamepad's visibility.
        case presenceToggled(controllerConnected: Bool)
        /// The saved presence was loaded; it replaces the stream's toggle only when it changed.
        case preferred(VirtualGamepadPresence)
        /// Every held control and stick should be released.
        case releasedAll
        /// Every locked control and stick should be released, and what the pointer or a quick action holds kept.
        case unlockedAll
        /// The stream's input lent the gamepad its virtual touchpad.
        case touchpadAttached
        /// The stream's input took its virtual touchpad back, which returns the gamepad to the saved presence.
        case touchpadDetached
        /// The stream menu opened a panel or closed.
        case streamMenuChanged(StreamMenu)
        /// The menu input gate started or stopped blocking.
        case overlayBlockingChanged(Bool)
        /// A debug build turned the preview on or off.
        case previewToggled
        /// The gamepad's layer appeared, which starts its rest timer.
        case appeared
        /// The gamepad's layer went away, which releases everything and stops its timers.
        case disappeared
        /// The rest timer elapsed.
        case restElapsed
        /// The secondary controls' linger elapsed.
        case lingerElapsed
        /// The recent use window elapsed.
        case recentUseElapsed
        /// Locks a control down, or lets a locked one go.
        case lockToggled(PlayStationControl)
        /// Leaves a stick where it is until it is moved again.
        case stickLocked(VirtualGamepad.Stick)
        /// Presses controls together for a set time.
        case pressedFor([PlayStationControl], Duration)
        /// The timed press with this number ended.
        case timedPressElapsed(Int)
        /// The pointer moved onto the gamepad or away from it.
        case pointerOverChanged(Bool)
    }

    /// How long the gamepad stays fully drawn after its last use.
    public static let restDelay: Duration = .seconds(10)
    /// How long the secondary controls stay visible after their last use.
    public static let secondaryLinger: Duration = .seconds(4)
    /// How long a quick action presses its controls. Shorter taps can fall between two frames of a 30 fps game.
    public static let quickPress: Duration = .milliseconds(150)

    /// How long the PS button is held to open the console's control centre or home screen.
    public static let longPress: Duration = .milliseconds(1200)

    /// How long a use counts as just now, so a touch on the gamepad does not also reveal the stream chrome.
    public static let recentUse: Duration = .milliseconds(400)

    /// The controls whose use reveals the secondary controls and keeps them visible while held.
    public static let secondaryControls: [PlayStationControl] = [
        .leftTrigger, .leftShoulder, .rightTrigger, .rightShoulder,
        .dpadUp, .down, .left, .right, .share, .options, .system, .touchpad
    ]

    private enum CancelID: Hashable {
        case rest
        case linger
        case recentUse
        case timed(Int)
    }

    /// The clock that times the rest, the linger and the recent use window.
    @Dependency(\.continuousClock) var clock
    /// Where the pad state is published for the stream's input.
    @Dependency(\.virtualGamepadLink) var link

    /// Creates the reducer.
    public init() {
    }

    /// Reduces each action and publishes the pad state whenever it changed, before the next action can reduce.
    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            let before = state.pad.state
            let effect = apply(action, to: &state)
            guard state.pad.state != before else {
                return effect
            }
            publish(state.pad.state)
            return effect
        }
    }

    private func apply(_ action: Action, to state: inout State) -> Effect<Action> {
        switch action {
        case .pressed(let control, let down):
            guard !down || state.takesInput else {
                return .none
            }
            var effects = [use(&state)]
            if Self.secondaryControls.contains(control) {
                effects.append(reveal(&state))
            }
            if down {
                state.pointerHeld.insert(control)
            } else {
                state.pointerHeld.remove(control)
                state.locked.remove(control)
            }
            settle(control, in: &state)
            return .merge(effects)
        case .moved(let stick, let x, let y):
            guard state.takesInput else {
                return .none
            }
            state.lockedSticks.remove(stick)
            state.pad.move(stick, x: x, y: y)
            return use(&state)
        case .released(let stick):
            state.lockedSticks.remove(stick)
            state.pad.release(stick)
            return use(&state)
        case .touched:
            return use(&state)
        case .secondaryRevealed:
            return reveal(&state)
        case .presenceToggled(let controllerConnected):
            state.presence = state.presence.toggled(controllerConnected: controllerConnected)
            if !state.presence.isVisible(controllerConnected: controllerConnected) {
                releaseEverything(&state)
            }
            return use(&state)
        case .preferred(let saved):
            guard saved != state.preferred else {
                return .none
            }
            state.preferred = saved
            state.presence = saved
            if !saved.isVisible(controllerConnected: false) {
                releaseEverything(&state)
            }
            return .none
        case .releasedAll:
            releaseEverything(&state)
            return .none
        case .unlockedAll:
            for stick in state.lockedSticks {
                state.pad.release(stick)
            }
            state.lockedSticks.removeAll()
            let locked = state.locked
            state.locked.removeAll()
            for control in locked {
                settle(control, in: &state)
            }
            return .none
        case .touchpadAttached:
            state.touchpadAttached = true
            return .none
        case .touchpadDetached:
            guard state.touchpadAttached else {
                return .none
            }
            state.touchpadAttached = false
            state.presence = state.preferred
            return .none
        case .streamMenuChanged(let menu):
            state.streamMenu = menu
            return yield(&state)
        case .overlayBlockingChanged(let blocking):
            state.overlayBlocking = blocking
            return yield(&state)
        case .previewToggled:
            state.previewing.toggle()
            return .none
        case .appeared:
            state.isMounted = true
            return .merge(rest(), state.secondary == .lit ? linger() : .none)
        case .disappeared:
            state.isMounted = false
            state.pointerOver = false
            releaseEverything(&state)
            return .merge(.cancel(id: CancelID.rest), .cancel(id: CancelID.linger))
        case .restElapsed:
            guard state.attention == .awake else {
                return .none
            }
            guard state.pad.isIdle, !state.pointerOver else {
                return rest()
            }
            state.attention = .resting
            return .none
        case .lingerElapsed:
            guard state.secondary == .lit else {
                return .none
            }
            let pad = state.pad
            guard !Self.secondaryControls.contains(where: pad.holds) else {
                return linger()
            }
            state.secondary = .hidden
            return .none
        case .recentUseElapsed:
            state.usedJustNow = false
            return .none
        case .lockToggled(let control):
            guard state.takesInput else {
                return .none
            }
            if state.locked.remove(control) == nil {
                state.locked.insert(control)
            }
            settle(control, in: &state)
            return use(&state)
        case .stickLocked(let stick):
            guard state.takesInput else {
                return .none
            }
            let pad = state.pad.state
            let moved = stick == .left
                ? pad.leftX != 0 || pad.leftY != 0
                : pad.rightX != 0 || pad.rightY != 0
            if moved {
                state.lockedSticks.insert(stick)
            }
            return use(&state)
        case .pressedFor(let controls, let hold):
            guard state.isMounted, !state.yieldsToOverlay else {
                return .none
            }
            state.timedPresses += 1
            let number = state.timedPresses
            for control in controls {
                state.timed[control] = number
                settle(control, in: &state)
            }
            return .merge(use(&state), .run { [clock] send in
                try await clock.sleep(for: hold)
                await send(.timedPressElapsed(number))
            }
            .cancellable(id: CancelID.timed(number)))
        case .timedPressElapsed(let number):
            // A later press of the same control owns it now and ends it itself
            for control in state.timed.keys where state.timed[control] == number {
                state.timed[control] = nil
                settle(control, in: &state)
            }
            return .none
        case .pointerOverChanged(let over):
            state.pointerOver = over
            return use(&state)
        }
    }

    /// Holds a control while the pointer, a lock or a timed press wants it down, and lets it go when none does.
    private func settle(_ control: PlayStationControl, in state: inout State) {
        let down = state.pointerHeld.contains(control)
            || state.locked.contains(control)
            || state.timed[control] != nil
        if state.pad.holds(control) != down {
            state.pad.press(control, down: down)
        }
    }

    private func releaseEverything(_ state: inout State) {
        state.pointerHeld.removeAll()
        state.locked.removeAll()
        state.lockedSticks.removeAll()
        state.timed.removeAll()
        state.pad.releaseAll()
    }

    private func use(_ state: inout State) -> Effect<Action> {
        state.attention = .awake
        state.usedJustNow = true
        return .merge(rest(), recentUse())
    }

    private func reveal(_ state: inout State) -> Effect<Action> {
        state.secondary = .lit
        return linger()
    }

    private func yield(_ state: inout State) -> Effect<Action> {
        if state.yieldsToOverlay {
            releaseEverything(&state)
        }
        return .none
    }

    private func rest() -> Effect<Action> {
        .run { [clock] send in
            try await clock.sleep(for: Self.restDelay)
            await send(.restElapsed)
        }
        .cancellable(id: CancelID.rest, cancelInFlight: true)
    }

    private func linger() -> Effect<Action> {
        .run { [clock] send in
            try await clock.sleep(for: Self.secondaryLinger)
            await send(.lingerElapsed)
        }
        .cancellable(id: CancelID.linger, cancelInFlight: true)
    }

    private func recentUse() -> Effect<Action> {
        .run { [clock] send in
            try await clock.sleep(for: Self.recentUse)
            await send(.recentUseElapsed)
        }
        .cancellable(id: CancelID.recentUse, cancelInFlight: true)
    }

    private func publish(_ pad: ControllerState) {
        let link = link
        MainActor.assumeIsolated {
            link.publish(pad)
        }
    }
}

extension EnvironmentValues {
    /// The on-screen gamepad's store, which the root view supplies to the stream's views.
    @Entry public var virtualGamepad: StoreOf<VirtualGamepadFeature>? = nil
}
