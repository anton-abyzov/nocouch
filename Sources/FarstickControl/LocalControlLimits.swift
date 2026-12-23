/// The bounds every local control request has to stay inside.
///
/// One request is one bounded action. There is no way to ask for a loop, a sequence or an open-ended hold.
public enum LocalControlLimits {
    /// The protocol version this build speaks.
    public static let version = 1

    /// The shortest and longest hold, in milliseconds.
    public static let holdMilliseconds = 40...5000

    /// The hold used when a request names none, in milliseconds. Shorter taps can get lost on the way to the
    /// console.
    public static let defaultHoldMilliseconds = 120

    /// The most controls one press may hold together.
    public static let controlsPerPress = 6

    /// The longest line either side accepts, in bytes, without its newline.
    public static let lineBytes = 4096

    /// Checks a hold against ``holdMilliseconds``.
    ///
    /// - Parameter milliseconds: The requested hold.
    /// - Returns: The hold unchanged.
    /// - Throws: A ``LocalControlError`` with the code `invalidRequest` when it is out of range.
    static func checked(hold milliseconds: Int) throws -> Int {
        guard holdMilliseconds.contains(milliseconds) else {
            throw LocalControlError(
                .invalidRequest,
                "A hold must be \(holdMilliseconds.lowerBound) to \(holdMilliseconds.upperBound) ms, "
                    + "not \(milliseconds)."
            )
        }
        return milliseconds
    }
}

/// A controller button, by the name the protocol and `farstickctl` use for it.
public enum LocalControlButton: String, Codable, CaseIterable, Sendable {
    /// The face buttons.
    case cross, circle, square, triangle
    /// The D-pad.
    case up, down, left, right
    /// The left shoulder, trigger and stick press.
    case l1, l2, l3
    /// The right shoulder, trigger and stick press.
    case r1, r2, r3
    /// The system buttons and the touchpad click.
    case options, create, ps, touchpad
}

/// Buttons held together for a bounded time.
public struct LocalControlPress: Equatable, Sendable {
    /// The buttons, each once, in the order they were named.
    public let controls: [LocalControlButton]

    /// How long they are held, in milliseconds.
    public let holdMilliseconds: Int

    /// Checks and creates a press.
    ///
    /// - Parameters:
    ///   - names: The buttons' names; a repeated name counts once.
    ///   - holdMilliseconds: How long they are held.
    /// - Throws: A ``LocalControlError`` naming the unknown button or the limit that was exceeded.
    public init(
        _ names: [String],
        holdMilliseconds: Int = LocalControlLimits.defaultHoldMilliseconds
    ) throws {
        var controls: [LocalControlButton] = []
        for name in names {
            guard let control = LocalControlButton(rawValue: name) else {
                let known = LocalControlButton.allCases.map(\.rawValue).joined(separator: ", ")
                // Scalars, not characters: one character can be kilobytes of combining marks, and the answer has
                // to stay inside `lineBytes`
                let shown = String(name.unicodeScalars.prefix(40))
                throw LocalControlError(
                    .invalidRequest,
                    "There is no control called \"\(shown)\". The controls are \(known)."
                )
            }
            if !controls.contains(control) {
                controls.append(control)
            }
        }
        guard (1...LocalControlLimits.controlsPerPress).contains(controls.count) else {
            throw LocalControlError(
                .invalidRequest,
                "A press needs 1 to \(LocalControlLimits.controlsPerPress) controls, not \(controls.count)."
            )
        }
        self.controls = controls
        self.holdMilliseconds = try LocalControlLimits.checked(hold: holdMilliseconds)
    }
}

/// One stick pushed for a bounded time.
public struct LocalControlStick: Equatable, Sendable {
    /// One of the two sticks.
    public enum Side: String, Codable, Sendable {
        /// The left stick.
        case left
        /// The right stick.
        case right
    }

    /// Which stick.
    public let side: Side

    /// The horizontal deflection, from -1 for left to 1 for right.
    public let x: Double

    /// The vertical deflection, from -1 for down to 1 for up.
    public let y: Double

    /// How long it is held, in milliseconds.
    public let holdMilliseconds: Int

    /// Checks and creates a stick push.
    ///
    /// - Parameters:
    ///   - side: `left` or `right`.
    ///   - x: The horizontal deflection, -1 to 1.
    ///   - y: The vertical deflection, -1 to 1, up being positive.
    ///   - holdMilliseconds: How long it is held.
    /// - Throws: A ``LocalControlError`` naming the value that is out of range.
    public init(
        _ side: String,
        x: Double,
        y: Double,
        holdMilliseconds: Int = LocalControlLimits.defaultHoldMilliseconds
    ) throws {
        guard let side = Side(rawValue: side) else {
            throw LocalControlError(.invalidRequest, "The stick must be left or right.")
        }
        guard x.isFinite, y.isFinite, (-1...1).contains(x), (-1...1).contains(y) else {
            throw LocalControlError(.invalidRequest, "Both stick axes must be numbers from -1 to 1.")
        }
        self.side = side
        self.x = x
        self.y = y
        self.holdMilliseconds = try LocalControlLimits.checked(hold: holdMilliseconds)
    }
}
