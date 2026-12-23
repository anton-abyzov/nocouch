#if os(macOS)
    import ChiakiFeatures
    import ChiakiModels
    import FarstickControl
    import Foundation

    /// Carries out the requests the ``LocalControlServer`` reads from its clients.
    @MainActor
    protocol LocalControlSink: AnyObject, Sendable {
        /// Carries out a request.
        ///
        /// - Parameters:
        ///   - request: The request, already checked against its limits.
        ///   - client: The connection that sent it.
        ///   - answer: Called once: at once for a refusal, otherwise when the action is over.
        func handle(
            _ request: LocalControlRequest,
            from client: UUID,
            answer: @escaping @MainActor (LocalControlResponse) -> Void
        )

        /// Lets go of whatever a client still holds, because its connection ended.
        ///
        /// - Parameter client: The connection that ended.
        func disconnected(_ client: UUID)
    }

    /// The controls local control clients hold in the stream, kept apart from the on-screen gamepad's.
    ///
    /// ``KeyboardTouchOverlay`` merges ``take()`` into pad `0` on every poll while the stream has input. Each
    /// request adds a hold of its own, so two overlapping holds of one control last until the later one ends. A
    /// hold's time starts with the first take that carries it, so a busy main thread cannot swallow a press.
    ///
    /// Nothing is ever kept for later: when the stream loses input, through its menu, a panel, another window or
    /// its end, or when local control is turned off, every hold ends at once and its client is told why.
    @MainActor
    final class LocalControlInput: LocalControlSink {
        /// How long a client waits for its answer after its hold ended, so that two presses of one button in a row
        /// reach the console as two.
        static let settle = Duration.milliseconds(40)

        /// What the clients press now, for the stream's badge.
        let activity = LocalControlActivity()

        private enum Route: Equatable {
            /// No stream is attached.
            case none
            /// A stream is attached but its input goes elsewhere.
            case paused(ObjectIdentifier)
            /// Input reaches the stream.
            case active(ObjectIdentifier)

            var stream: ObjectIdentifier? {
                switch self {
                case .none:
                    nil
                case .paused(let stream), .active(let stream):
                    stream
                }
            }
        }

        private struct Hold {
            let client: UUID
            let names: [String]
            let controls: [PlayStationControl]
            let state: ControllerState
            let duration: Duration
            let answer: @MainActor (LocalControlResponse) -> Void
            var ends: ContinuousClock.Instant?

            func isPressed(at now: ContinuousClock.Instant) -> Bool {
                ends.map { now < $0 } ?? true
            }
        }

        private let now: @MainActor () -> ContinuousClock.Instant
        private let pauseReason: @MainActor () -> String
        private var enabled = false
        private var route = Route.none
        private var connectionLost = false
        private var holds: [Hold] = []

        /// Creates an input that refuses everything until it is enabled and a stream has input.
        ///
        /// - Parameters:
        ///   - pauseReason: Says, as part of a sentence, why an attached stream has no input.
        ///   - now: Reads the time each take happens at, which tests replace.
        init(
            pauseReason: @escaping @MainActor () -> String = { "" },
            now: @escaping @MainActor () -> ContinuousClock.Instant = { .now }
        ) {
            self.pauseReason = pauseReason
            self.now = now
        }

        /// Allows or refuses every request, letting everything go when refusing.
        ///
        /// - Parameter enabled: Whether local control is turned on.
        func setEnabled(_ enabled: Bool) {
            self.enabled = enabled
            if !enabled {
                releaseAll("Local control was turned off.")
            }
        }

        /// Starts serving a stream, which has no input yet.
        ///
        /// - Parameter stream: The stream's players.
        func attach(_ stream: ObjectIdentifier) {
            releaseAll("Another stream started.")
            route = .paused(stream)
            connectionLost = false
        }

        /// Follows the connection to the console, letting everything go when it is lost. A stream other than the
        /// attached one is ignored.
        ///
        /// - Parameters:
        ///   - stream: The stream's players.
        ///   - lost: Whether the stream is reconnecting.
        func connection(_ stream: ObjectIdentifier, lost: Bool) {
            guard route.stream == stream else {
                return
            }
            connectionLost = lost
            if lost {
                releaseAll(Self.reconnecting.reason)
            }
        }

        /// Follows a stream gaining or losing input, letting everything go when it loses it. A stream other than
        /// the attached one is ignored.
        ///
        /// - Parameters:
        ///   - stream: The stream's players.
        ///   - active: Whether input reaches the stream.
        func follow(_ stream: ObjectIdentifier, active: Bool) {
            guard route.stream == stream else {
                return
            }
            route = active
                ? .active(stream)
                : .paused(stream)
            if !active {
                releaseAll(pausedError.reason)
            }
        }

        /// Stops serving a stream that ended and lets everything go. A stream other than the attached one is
        /// ignored.
        ///
        /// - Parameter stream: The stream's players.
        func detach(_ stream: ObjectIdentifier) {
            guard route.stream == stream else {
                return
            }
            route = .none
            connectionLost = false
            releaseAll("The stream ended.")
        }

        /// Reads the held controls for one frame and ends the holds whose time is up.
        ///
        /// - Returns: Every hold's controls merged.
        func take() -> ControllerState {
            var merged = ControllerState()
            guard !holds.isEmpty else {
                return merged
            }
            let at = now()
            var done: [Hold] = []
            holds = holds.compactMap { hold in
                var hold = hold
                if let ends = hold.ends, at >= ends + Self.settle {
                    done.append(hold)
                    return nil
                }
                hold.ends = hold.ends ?? at + hold.duration
                if hold.isPressed(at: at) {
                    merged.merge(hold.state)
                }
                return hold
            }
            showActivity(at: at)
            for hold in done {
                hold.answer(LocalControlResponse())
            }
            return merged
        }

        /// Refuses a request at once, or holds its controls and answers when the hold is over.
        ///
        /// - Parameters:
        ///   - request: The request, already checked against its limits.
        ///   - client: The connection that sent it.
        ///   - answer: Called once with the result.
        func handle(
            _ request: LocalControlRequest,
            from client: UUID,
            answer: @escaping @MainActor (LocalControlResponse) -> Void
        ) {
            guard enabled else {
                answer(LocalControlResponse(error: LocalControlError(
                    .turnedOff, "Local control is turned off in Settings > Controls."
                )))
                return
            }
            switch request {
            case .status:
                answer(LocalControlResponse(status: status))
            case .release:
                releaseAll("A release request let everything go.")
                answer(LocalControlResponse())
            case .press(let press):
                let controls = press.controls.map(\.control)
                var pad = VirtualGamepad()
                for control in controls {
                    pad.press(control, down: true)
                }
                hold(
                    pad.state,
                    names: press.controls.map(\.rawValue),
                    controls: controls,
                    milliseconds: press.holdMilliseconds,
                    client: client,
                    answer: answer
                )
            case .stick(let push):
                var pad = VirtualGamepad()
                // The console counts down as positive, the protocol up
                pad.move(push.side == .left
                    ? .left
                    : .right, x: push.x, y: -push.y)
                hold(
                    pad.state,
                    names: ["\(push.side.rawValue) stick"],
                    controls: push.directions,
                    milliseconds: push.holdMilliseconds,
                    client: client,
                    answer: answer
                )
            }
        }

        /// Ends the holds of a client whose connection ended, and no other client's.
        ///
        /// - Parameter client: The connection that ended.
        func disconnected(_ client: UUID) {
            release("The client disconnected.") { $0.client == client }
        }

        private func hold(
            _ state: ControllerState,
            names: [String],
            controls: [PlayStationControl],
            milliseconds: Int,
            client: UUID,
            answer: @escaping @MainActor (LocalControlResponse) -> Void
        ) {
            if let refusal {
                answer(LocalControlResponse(error: refusal))
                return
            }
            holds.append(Hold(
                client: client,
                names: names,
                controls: controls,
                state: state,
                duration: .milliseconds(milliseconds),
                answer: answer
            ))
            showActivity(at: now())
        }

        private var refusal: LocalControlError? {
            switch route {
            case .none:
                LocalControlError(.noStream, "No stream is playing.")
            case .paused:
                pausedError
            case .active:
                connectionLost
                    ? Self.reconnecting
                    : nil
            }
        }

        private static let reconnecting = LocalControlError(
            .inputPaused, "The stream is reconnecting to the console. Wait until the picture is back."
        )

        private var pausedError: LocalControlError {
            let detail = pauseReason()
            let because = detail.isEmpty
                ? ""
                : " because \(detail)"
            return LocalControlError(
                .inputPaused,
                "The stream is not taking input\(because). Bring its window to the front and close any menu, "
                    + "or turn on background input in Settings > Controls."
            )
        }

        private var status: LocalControlStatus {
            let at = now()
            var held: [String] = []
            for name in holds.filter({ $0.isPressed(at: at) }).flatMap(\.names) where !held.contains(name) {
                held.append(name)
            }
            return LocalControlStatus(
                streaming: route != .none,
                acceptsInput: refusal == nil,
                reason: refusal?.reason,
                held: held
            )
        }

        private func releaseAll(_ reason: String) {
            release(reason) { _ in true }
        }

        private func release(_ reason: String, where ends: (Hold) -> Bool) {
            let ending = holds.filter(ends)
            guard !ending.isEmpty else {
                return
            }
            let at = now()
            holds.removeAll(where: ends)
            showActivity(at: at)
            for hold in ending {
                hold.answer(hold.isPressed(at: at)
                    ? LocalControlResponse(error: LocalControlError(.interrupted, reason))
                    : LocalControlResponse())
            }
        }

        private func showActivity(at time: ContinuousClock.Instant) {
            var shown: [PlayStationControl] = []
            for control in holds.filter({ $0.isPressed(at: time) }).flatMap(\.controls)
                where !shown.contains(control) {
                shown.append(control)
            }
            activity.show(shown)
        }
    }

    extension LocalControlButton {
        /// The controller's own name for the button.
        var control: PlayStationControl {
            switch self {
            case .cross:
                .cross
            case .circle:
                .circle
            case .square:
                .square
            case .triangle:
                .triangle
            case .up:
                .dpadUp
            case .down:
                .down
            case .left:
                .left
            case .right:
                .right
            case .l1:
                .leftShoulder
            case .l2:
                .leftTrigger
            case .l3:
                .leftStickButton
            case .r1:
                .rightShoulder
            case .r2:
                .rightTrigger
            case .r3:
                .rightStickButton
            case .options:
                .options
            case .create:
                .share
            case .ps:
                .system
            case .touchpad:
                .touchpad
            }
        }
    }

    extension LocalControlStick {
        /// The directions the stick is pushed in, for the badge; both for a diagonal and none for a centred stick.
        var directions: [PlayStationControl] {
            let (left, right, up, down): (
                PlayStationControl, PlayStationControl, PlayStationControl, PlayStationControl
            ) = switch side {
            case .left:
                (.leftStickLeft, .leftStickRight, .leftStickUp, .leftStickDown)
            case .right:
                (.rightStickLeft, .rightStickRight, .rightStickUp, .rightStickDown)
            }
            var directions: [PlayStationControl] = []
            if y != 0 {
                directions.append(y > 0
                    ? up
                    : down)
            }
            if x != 0 {
                directions.append(x > 0
                    ? right
                    : left)
            }
            return directions
        }
    }
#endif
