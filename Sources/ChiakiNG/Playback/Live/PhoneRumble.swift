#if os(iOS)
    import AVFoundation
    import ChiakiDiagnostics
    import ChiakiModels
    import CoreHaptics
    import Dependencies

    /// Plays the console's rumble on the iPhone's own haptic engine, using one looping continuous pattern
    /// whose intensity and sharpness follow the two motor levels. The engine runs from the first burst until the
    /// stream ends; silence pauses the pattern rather than stopping the engine.
    @MainActor final class PhoneRumble {
        /// The length in seconds of the looping haptic pattern.
        static let loop: TimeInterval = 30

        private enum Phase {
            case idle
            case rumbling(CHHapticEngine, CHHapticAdvancedPatternPlayer)
            case unsupported
        }

        /// A haptic intensity and sharpness derived from the console's heavy and light motor levels.
        struct Level: Equatable {
            /// The exponent lifting weak levels so the phone's motor can be felt, leaving full strength unchanged.
            static let curve = 0.5

            /// The haptic intensity from 0 to 1.
            let intensity: Float
            /// The haptic sharpness from 0 to 1, higher when the light motor dominates.
            let sharpness: Float

            /// The sharpness of rumble made from the console's haptics, the same for both sides: their left and
            /// right are the two hands rather than a heavy and a light motor, and the phone's motor feels far weaker
            /// at a low sharpness, so one trigger would otherwise rumble much more softly than the other.
            static let hapticSharpness: Float = 0.5

            /// Derives a haptic level from motor values scaled by the user's rumble strength.
            /// - Parameters:
            ///   - left: The heavy motor level from 0 to 255.
            ///   - right: The light motor level from 0 to 255.
            ///   - strength: The rumble strength setting, clamped to 0 through 1.
            ///   - fromHaptics: Whether the levels come from the console's haptics rather than its rumble.
            init(left: UInt8, right: UInt8, strength: Double, fromHaptics: Bool = false) {
                let heavy = Double(left) / 255
                let light = Double(right) / 255
                let scale = min(1, max(0, strength))
                // The phone has one motor, so either side drives it fully, and the level is curved up because the
                // motor cannot be felt at low intensities: a right trigger's light haptics would otherwise never
                // reach it, while the left's heavier ones did
                let level = min(1, max(heavy, light))
                intensity = level > 0
                    ? Float(pow(level, Self.curve) * scale)
                    : 0
                let total = heavy + light
                sharpness = total <= 0
                    ? 0
                    : fromHaptics
                    ? Self.hapticSharpness
                    : Float(0.2 + 0.6 * light / total)
            }

            /// Whether the level produces no vibration.
            var isSilent: Bool {
                intensity <= 0
            }
        }

        private var phase = Phase.idle
        private var level = Level(left: 0, right: 0, strength: 0)
        /// The strongest left and right motor levels of the burst playing, logged when it ends.
        private var burstPeak: (left: UInt8, right: UInt8) = (0, 0)
        /// Whether the player is paused because the level fell silent; the engine keeps running so the next
        /// burst starts without the delay of starting the engine again.
        private var paused = false
        /// When a failed start may be tried again, so a failing engine is not rebuilt for every level.
        private var retryAfter: ContinuousClock.Instant?
        /// Whether this stream already logged that the engine started.
        private var loggedStart = false
        /// Whether this stream already logged that the engine could not start.
        private var loggedFailure = false
        /// Whether a stream is playing. Rumble reaches the phone on main-actor tasks that can arrive after the
        /// stream ended, so levels are ignored from ``stop()`` until the next ``begin()``, rather than starting an
        /// engine nothing would stop.
        private var open = false

        /// How long to wait before starting the engine again after it could not start.
        static let retryDelay = Duration.seconds(2)

        /// Updates the rumble to the given motor levels, starting the haptic engine when needed and pausing the
        /// pattern when the level is silent.
        /// - Parameters:
        ///   - left: The heavy motor level from 0 to 255.
        ///   - right: The light motor level from 0 to 255.
        ///   - strength: The rumble strength setting from 0 to 1.
        ///   - fromHaptics: Whether the levels come from the console's haptics rather than its rumble.
        func play(left: UInt8, right: UInt8, strength: Double, fromHaptics: Bool = false) {
            let next = Level(left: left, right: right, strength: strength, fromHaptics: fromHaptics)
            // Silence that stays silent, such as motor levels at zero strength, changes nothing and logs nothing
            guard open, next != level, !(next.isSilent && level.isSilent) else {
                return
            }
            if !next.isSilent {
                burstPeak = (max(burstPeak.left, left), max(burstPeak.right, right))
            }
            level = next
            if next.isSilent {
                quiet()
                return
            }
            guard let player = runningPlayer() else {
                // Forget the level, so the same level tries again once a failed start may be retried
                level = Level(left: 0, right: 0, strength: 0)
                return
            }
            if paused {
                try? player.resume(atTime: CHHapticTimeImmediate)
                paused = false
            }
            try? player.sendParameters(
                [
                    CHHapticDynamicParameter(
                        parameterID: .hapticIntensityControl, value: next.intensity, relativeTime: 0
                    ),
                    CHHapticDynamicParameter(
                        parameterID: .hapticSharpnessControl, value: next.sharpness - 0.5, relativeTime: 0
                    )
                ],
                atTime: CHHapticTimeImmediate
            )
        }

        /// Silences the rumble while the stream goes on, keeping the haptic engine running for the next burst.
        func quiet() {
            level = Level(left: 0, right: 0, strength: 0)
            if burstPeak != (0, 0) {
                Self.log(
                    .debug,
                    "Phone rumble burst peaked at left \(burstPeak.left), right \(burstPeak.right)"
                )
                burstPeak = (0, 0)
            }
            guard case .rumbling(_, let player) = phase, !paused else {
                return
            }
            try? player.pause(atTime: CHHapticTimeImmediate)
            paused = true
        }

        /// Lets rumble play for the stream that is starting.
        func begin() {
            open = true
        }

        /// Silences the rumble and stops the haptic engine, when the stream ends.
        func stop() {
            open = false
            level = Level(left: 0, right: 0, strength: 0)
            burstPeak = (0, 0)
            retryAfter = nil
            loggedStart = false
            loggedFailure = false
            guard case .rumbling(let engine, let player) = phase else {
                if case .unsupported = phase {
                    return
                }
                phase = .idle
                return
            }
            try? player.stop(atTime: CHHapticTimeImmediate)
            engine.stop()
            paused = false
            phase = .idle
        }

        private func runningPlayer() -> CHHapticAdvancedPatternPlayer? {
            switch phase {
            case .rumbling(_, let player):
                return player
            case .unsupported:
                return nil
            case .idle:
                if let retryAfter, ContinuousClock.now < retryAfter {
                    return nil
                }
                return start()
            }
        }

        private func start() -> CHHapticAdvancedPatternPlayer? {
            guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
                phase = .unsupported
                Self.log(
                    .warning,
                    "Phone rumble: this device reports no haptics, so rumble cannot play on it"
                )
                return nil
            }
            var started: CHHapticEngine?
            do {
                try? AVAudioSession.sharedInstance().setAllowHapticsAndSystemSoundsDuringRecording(true)
                let engine = try CHHapticEngine()
                started = engine
                engine.playsHapticsOnly = true
                engine.stoppedHandler = { [weak self, weak engine] _ in
                    Task { @MainActor in
                        self?.engineStopped(engine)
                    }
                }
                engine.resetHandler = { [weak self, weak engine] in
                    Task { @MainActor in
                        self?.engineStopped(engine)
                    }
                }
                try engine.start()
                let event = CHHapticEvent(
                    eventType: .hapticContinuous,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5)
                    ],
                    relativeTime: 0,
                    duration: Self.loop
                )
                let player = try engine.makeAdvancedPlayer(with: CHHapticPattern(
                    events: [event],
                    parameters: []
                ))
                player.loopEnabled = true
                try player.start(atTime: CHHapticTimeImmediate)
                phase = .rumbling(engine, player)
                paused = false
                retryAfter = nil
                loggedFailure = false
                if !loggedStart {
                    loggedStart = true
                    Self.log(.info, "Phone rumble: the haptic engine started")
                }
                return player
            } catch {
                // The engine may have started before the player failed; stop it rather than leave it running
                started?.stop()
                phase = .idle
                retryAfter = ContinuousClock.now + Self.retryDelay
                if !loggedFailure {
                    loggedFailure = true
                    Self.log(.warning, "Phone rumble: the haptic engine could not start: \(error)")
                }
                return nil
            }
        }

        /// Writes a controller log line about the phone's haptics.
        ///
        /// - Parameters:
        ///   - level: The line's level.
        ///   - message: The line.
        private static func log(_ level: LogLevel, _ message: String) {
            @Dependency(\.logger) var logger
            logger.enqueue(.diagnostic(.controller, level, message))
        }

        /// Forgets the running engine when it stopped or reset, unless a newer engine has replaced it since.
        private func engineStopped(_ stopped: CHHapticEngine?) {
            guard case .rumbling(let current, _) = phase, let stopped, current === stopped else {
                return
            }
            phase = .idle
            paused = false
            level = Level(left: 0, right: 0, strength: 0)
        }
    }
#endif
