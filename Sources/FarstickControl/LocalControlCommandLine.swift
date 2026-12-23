import Foundation

/// What a `farstickctl` command line asks for.
public struct LocalControlCommandLine: Equatable, Sendable {
    /// The thing to do.
    public enum Command: Equatable, Sendable {
        /// Print ``LocalControlCommandLine/usage``.
        case help
        /// Send a request to the app.
        case send(LocalControlRequest)
    }

    /// The thing to do.
    public let command: Command

    /// Whether the answer is printed as JSON.
    public let json: Bool

    /// The socket to use instead of the app's usual one.
    public let socket: String?

    /// Reads the arguments that follow the program's name.
    ///
    /// Only words starting with `--` are options, so a stick axis may be negative.
    ///
    /// - Parameter arguments: The arguments.
    /// - Throws: A ``LocalControlError`` with the code `usage`, or the limit a value broke.
    public init(_ arguments: [String]) throws {
        var words: [String] = []
        var json = false
        var help = arguments.isEmpty
        var hold: Int?
        var socket: String?
        var remaining = arguments[...]
        while let argument = remaining.popFirst() {
            switch argument {
            case "--help", "-h":
                help = true
            case "--json":
                json = true
            case "--hold":
                guard let value = remaining.popFirst(), let milliseconds = Int(value) else {
                    throw Self.misuse("--hold needs a whole number of milliseconds.")
                }
                hold = milliseconds
            case "--socket":
                guard let path = remaining.popFirst(), !path.isEmpty else {
                    throw Self.misuse("--socket needs a path.")
                }
                socket = path
            case _ where argument.hasPrefix("--"):
                throw Self.misuse("There is no option \(argument).")
            default:
                words.append(argument)
            }
        }
        self.json = json
        self.socket = socket
        command = help
            ? .help
            : .send(try Self.request(words, hold: hold))
    }

    private static func request(_ words: [String], hold: Int?) throws -> LocalControlRequest {
        let values = Array(words.dropFirst())
        let milliseconds = hold ?? LocalControlLimits.defaultHoldMilliseconds
        switch words.first {
        case "status", "release":
            guard values.isEmpty, hold == nil else {
                throw misuse("\(words[0]) takes no controls and no --hold.")
            }
            return words[0] == "status"
                ? .status
                : .release
        case "press":
            return try .press(LocalControlPress(values, holdMilliseconds: milliseconds))
        case "stick":
            guard values.count == 3, let x = Double(values[1]), let y = Double(values[2]) else {
                throw misuse("stick needs left or right and two numbers from -1 to 1.")
            }
            return try .stick(LocalControlStick(values[0], x: x, y: y, holdMilliseconds: milliseconds))
        case let word?:
            throw misuse("There is no command \(word).")
        case nil:
            throw misuse("Name a command: status, press, stick or release.")
        }
    }

    private static func misuse(_ reason: String) -> LocalControlError {
        LocalControlError(.usage, reason)
    }

    /// The help text.
    public static let usage = """
    farstickctl presses controller buttons in the Farstick stream that is playing on this Mac.
    Turn on "Allow local control" in Farstick's Settings > Controls first.

    Usage:
      farstickctl status
      farstickctl press CONTROL... [--hold MS]
      farstickctl stick left|right X Y [--hold MS]
      farstickctl release

    Controls (1 to \(LocalControlLimits.controlsPerPress), pressed together):
      \(LocalControlButton.allCases.map(\.rawValue).joined(separator: " "))

    X and Y go from -1 to 1. X 1 is right and Y 1 is up.
    A hold is \(LocalControlLimits.holdMilliseconds.lowerBound) to \
    \(LocalControlLimits.holdMilliseconds.upperBound) ms, \
    \(LocalControlLimits.defaultHoldMilliseconds) ms when not given.
    The command returns when the hold is over. Stopping it lets go at once.

    Options:
      --hold MS      How long to hold.
      --json         Print the answer as one line of JSON.
      --socket PATH  Use this socket, for an app started with its own data folder.
      --help         Print this text.

    Exit codes: 0 done, 1 refused or cut short, 2 wrong usage, 3 Farstick not reachable.
    """
}
