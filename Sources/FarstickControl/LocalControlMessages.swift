import Foundation

/// Why a request was refused or cut short: a stable code for programs and a plain-English reason for people.
public struct LocalControlError: Error, Codable, Equatable, Sendable {
    /// The stable codes.
    public enum Code: String, Codable, Sendable {
        /// The line was not a request: not JSON, a missing or mistyped field, an unknown type or too long.
        case malformed = "malformed"
        /// The request speaks another protocol version.
        case unsupportedVersion = "unsupported_version"
        /// A value is unknown or outside its limits.
        case invalidRequest = "invalid_request"
        /// Local control is turned off in the app's settings.
        case turnedOff = "turned_off"
        /// No stream is playing.
        case noStream = "no_stream"
        /// A stream is playing, but the app is not passing input to it now.
        case inputPaused = "input_paused"
        /// The action started and was let go before its hold ended.
        case interrupted = "interrupted"
        /// Too many clients are connected, or the client sent a request before the last one was answered.
        case busy = "busy"
        /// The app could not be reached; only `farstickctl` reports it.
        case notReachable = "not_reachable"
        /// The command line was not understood; only `farstickctl` reports it.
        case usage = "usage"
    }

    /// The code.
    public let code: Code

    /// The reason, as a sentence.
    public let reason: String

    /// Creates an error.
    ///
    /// - Parameters:
    ///   - code: The code.
    ///   - reason: The reason, as a sentence.
    public init(_ code: Code, _ reason: String) {
        self.code = code
        self.reason = reason
    }
}

/// What the app says about itself in answer to a status request.
public struct LocalControlStatus: Codable, Equatable, Sendable {
    /// Whether a stream is playing.
    public let streaming: Bool

    /// Whether a press sent now would reach that stream.
    public let acceptsInput: Bool

    /// Why ``acceptsInput`` is `false`, or `nil` when it is `true`.
    public let reason: String?

    /// The names of the controls local control holds now.
    public let held: [String]

    /// Creates a status.
    ///
    /// - Parameters:
    ///   - streaming: Whether a stream is playing.
    ///   - acceptsInput: Whether a press sent now would reach it.
    ///   - reason: Why it would not.
    ///   - held: The names of the controls held now.
    public init(streaming: Bool, acceptsInput: Bool, reason: String?, held: [String]) {
        self.streaming = streaming
        self.acceptsInput = acceptsInput
        self.reason = reason
        self.held = held
    }
}

/// One request: a question, one bounded action, or letting everything go.
///
/// On the wire a request is one line of JSON with a `version` and a `type`.
public enum LocalControlRequest: Equatable, Sendable {
    /// Asks what the app is doing.
    case status
    /// Holds buttons together.
    case press(LocalControlPress)
    /// Pushes a stick.
    case stick(LocalControlStick)
    /// Lets go of everything local control holds, whichever client pressed it.
    case release

    /// Reads a request from one line.
    ///
    /// - Parameter line: The line, without its newline.
    /// - Throws: A ``LocalControlError`` that says what is wrong with it.
    public init(line: Data) throws {
        guard line.count <= LocalControlLimits.lineBytes else {
            throw LocalControlError(
                .malformed, "A request may be at most \(LocalControlLimits.lineBytes) bytes long."
            )
        }
        do {
            self = try JSONDecoder().decode(Self.self, from: line)
        } catch let error as LocalControlError {
            throw error
        } catch let DecodingError.keyNotFound(key, _) {
            throw LocalControlError(.malformed, "The request has no \"\(key.stringValue)\".")
        } catch let DecodingError.typeMismatch(_, context) where !context.codingPath.isEmpty {
            throw Self.mistyped(context.codingPath[0].stringValue)
        } catch let DecodingError.valueNotFound(_, context) where !context.codingPath.isEmpty {
            throw Self.mistyped(context.codingPath[0].stringValue)
        } catch {
            throw LocalControlError(.malformed, "The request is not one line of valid JSON.")
        }
    }

    private static func mistyped(_ field: String) -> LocalControlError {
        LocalControlError(.malformed, "The request's \"\(field)\" has the wrong type.")
    }

    /// How long the action holds, in milliseconds, or 0 for a request that holds nothing.
    public var holdMilliseconds: Int {
        switch self {
        case .status, .release:
            0
        case .press(let press):
            press.holdMilliseconds
        case .stick(let stick):
            stick.holdMilliseconds
        }
    }
}

extension LocalControlRequest: Codable {
    private enum Kind: String {
        case status, press, stick, release
    }

    private enum CodingKeys: String, CodingKey {
        case version, type, controls, side, x, y, holdMilliseconds
    }

    /// Decodes and checks a request.
    ///
    /// - Parameter decoder: The decoder holding the request.
    /// - Throws: A ``LocalControlError`` for a value out of bounds, or a `DecodingError`.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let version = try values.decode(Int.self, forKey: .version)
        guard version == LocalControlLimits.version else {
            throw LocalControlError(
                .unsupportedVersion,
                "This app speaks version \(LocalControlLimits.version) of the protocol, not \(version)."
            )
        }
        let type = try values.decode(String.self, forKey: .type)
        // Read as a Double, because the decoder reports a fraction in an Int field as invalid JSON
        let milliseconds = try values.decodeIfPresent(Double.self, forKey: .holdMilliseconds)
            ?? Double(LocalControlLimits.defaultHoldMilliseconds)
        guard let hold = Int(exactly: milliseconds) else {
            throw LocalControlError(
                .invalidRequest,
                "A hold must be a whole number of milliseconds from "
                    + "\(LocalControlLimits.holdMilliseconds.lowerBound) to "
                    + "\(LocalControlLimits.holdMilliseconds.upperBound)."
            )
        }
        switch Kind(rawValue: type) {
        case .status:
            self = .status
        case .press:
            self = try .press(LocalControlPress(
                values.decode([String].self, forKey: .controls), holdMilliseconds: hold
            ))
        case .stick:
            self = try .stick(LocalControlStick(
                values.decode(String.self, forKey: .side),
                x: values.decode(Double.self, forKey: .x),
                y: values.decode(Double.self, forKey: .y),
                holdMilliseconds: hold
            ))
        case .release:
            self = .release
        case nil:
            throw LocalControlError(
                .malformed, "The request type must be status, press, stick or release."
            )
        }
    }

    /// Encodes the request with its version and type.
    ///
    /// - Parameter encoder: The encoder to write to.
    /// - Throws: The encoder's error.
    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(LocalControlLimits.version, forKey: .version)
        switch self {
        case .status:
            try values.encode(Kind.status.rawValue, forKey: .type)
        case .press(let press):
            try values.encode(Kind.press.rawValue, forKey: .type)
            try values.encode(press.controls, forKey: .controls)
            try values.encode(press.holdMilliseconds, forKey: .holdMilliseconds)
        case .stick(let stick):
            try values.encode(Kind.stick.rawValue, forKey: .type)
            try values.encode(stick.side, forKey: .side)
            try values.encode(stick.x, forKey: .x)
            try values.encode(stick.y, forKey: .y)
            try values.encode(stick.holdMilliseconds, forKey: .holdMilliseconds)
        case .release:
            try values.encode(Kind.release.rawValue, forKey: .type)
        }
    }
}

/// The one answer to a request, sent once the action is over.
public struct LocalControlResponse: Codable, Equatable, Sendable {
    /// The protocol version.
    public let version: Int

    /// Whether the request was carried out in full.
    public let ok: Bool

    /// The app's status, in answer to a status request.
    public let status: LocalControlStatus?

    /// Why the request was not carried out, when ``ok`` is `false`.
    public let error: LocalControlError?

    /// Creates the answer to a request that was carried out.
    ///
    /// - Parameter status: The app's status, for a status request.
    public init(status: LocalControlStatus? = nil) {
        version = LocalControlLimits.version
        ok = true
        self.status = status
        error = nil
    }

    /// Creates the answer to a request that was refused or cut short.
    ///
    /// - Parameter error: Why.
    public init(error: LocalControlError) {
        version = LocalControlLimits.version
        ok = false
        status = nil
        self.error = error
    }
}

/// Turns messages into the lines the protocol sends.
public enum LocalControlLine {
    /// Encodes a message as one line of JSON.
    ///
    /// - Parameter message: The request or response.
    /// - Returns: The line, with its newline.
    /// - Throws: The encoder's error.
    public static func encode(_ message: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var line = try encoder.encode(message)
        line.append(0x0A)
        return line
    }
}
