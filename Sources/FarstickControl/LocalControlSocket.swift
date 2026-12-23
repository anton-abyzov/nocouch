import Darwin
import Foundation

/// Why a socket could not be used.
public struct LocalControlSocketError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The reason, as a sentence.
    public let description: String

    /// Creates an error.
    ///
    /// - Parameter description: The reason, as a sentence.
    public init(_ description: String) {
        self.description = description
    }

    /// Describes a failed system call by its `errno`.
    ///
    /// - Parameter call: What failed.
    /// - Returns: The error.
    public static func system(_ call: String) -> Self {
        Self("\(call) failed: \(String(cString: strerror(errno))).")
    }
}

/// Where the app's control socket lives and how both sides open it.
public enum LocalControlSocket {
    /// The bundle identifier of the released app.
    public static let releaseIdentifier = "io.github.anton-abyzov.farstick"

    /// The longest socket path in bytes: a Unix address holds 104, one of them for the terminating zero.
    public static let longestPath = MemoryLayout.size(ofValue: sockaddr_un().sun_path) - 1

    /// The socket inside an app's data folder, in a folder of its own that only the user can open.
    ///
    /// - Parameter support: The app's Application Support folder.
    /// - Returns: The socket.
    public static func location(in support: URL) -> URL {
        support.appendingPathComponent("control", isDirectory: true)
            .appendingPathComponent("socket", isDirectory: false)
    }

    /// The socket of the app with a bundle identifier, under the user's Application Support folder.
    ///
    /// - Parameter identifier: The app's bundle identifier.
    /// - Returns: The socket.
    public static func location(identifier: String) -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return location(in: support.appendingPathComponent(identifier, isDirectory: true))
    }

    /// The bundle identifier of the app a tool inside its `Contents/Helpers` belongs to, so the debug app's
    /// tool talks to the debug app.
    ///
    /// - Parameter executable: The running tool; links to it are followed.
    /// - Returns: The identifier, or ``releaseIdentifier`` when the tool is not inside an app.
    public static func identifier(forTool executable: URL) -> String {
        let contents = executable.resolvingSymlinksInPath().deletingLastPathComponent()
            .deletingLastPathComponent()
        guard let data = try? Data(contentsOf: contents.appendingPathComponent("Info.plist")),
              let values = try? PropertyListSerialization.propertyList(from: data, format: nil)
              as? [String: Any],
              let identifier = values["CFBundleIdentifier"] as? String else {
            return releaseIdentifier
        }
        return identifier
    }

    /// Runs a system call with a socket's Unix address.
    ///
    /// - Parameters:
    ///   - path: The socket's path.
    ///   - body: The call, given the address and its length.
    /// - Returns: What `body` returns.
    /// - Throws: ``LocalControlSocketError`` when the path is longer than ``longestPath``.
    public static func withAddress(
        _ path: String,
        _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32
    ) throws(LocalControlSocketError) -> Int32 {
        let bytes = Array(path.utf8)
        guard bytes.count <= longestPath else {
            throw LocalControlSocketError(
                "The socket path is \(bytes.count) bytes long and macOS allows \(longestPath)."
            )
        }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let length = socklen_t(MemoryLayout<sockaddr_un>.size)
        address.sun_len = UInt8(length)
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, length)
            }
        }
    }

    /// Opens a Unix stream socket that closes on `exec` and reports a vanished peer as an error, not a signal.
    ///
    /// - Returns: The descriptor.
    /// - Throws: ``LocalControlSocketError`` when the system refuses.
    public static func open() throws(LocalControlSocketError) -> Int32 {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else {
            throw LocalControlSocketError.system("Opening a socket")
        }
        prepare(descriptor)
        return descriptor
    }

    /// Makes a socket close on `exec` and report a vanished peer as an error, not a signal.
    ///
    /// - Parameter descriptor: The socket.
    public static func prepare(_ descriptor: Int32) {
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        var on: Int32 = 1
        _ = setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    /// The user at the other end of a connected socket.
    ///
    /// - Parameter descriptor: The connected socket.
    /// - Returns: The user's id, or `nil` when the system cannot tell.
    public static func peer(of descriptor: Int32) -> uid_t? {
        var user = uid_t.max
        var group = gid_t.max
        guard getpeereid(descriptor, &user, &group) == 0 else {
            return nil
        }
        return user
    }
}

/// A connection to the app that sends one request at a time and waits for each answer.
///
/// Closing it, or ending the process, lets go of whatever its last request holds.
public final class LocalControlConnection {
    private let descriptor: Int32

    /// How long past its hold an answer may take, in seconds.
    public static let patience = 5

    /// Connects to the app.
    ///
    /// - Parameter path: The app's socket.
    /// - Throws: A ``LocalControlError`` with the code `notReachable` when nobody answers there.
    public init(path: String) throws {
        do {
            descriptor = try LocalControlSocket.open()
        } catch {
            throw Self.unreachable("\(error)")
        }
        do {
            let connected = try LocalControlSocket.withAddress(path) { connect(descriptor, $0, $1) }
            guard connected == 0 else {
                throw Self.unreachable(
                    "Farstick is not answering. Start it and turn on \"Allow local control\" in "
                        + "Settings > Controls."
                )
            }
        } catch let error as LocalControlSocketError {
            // A throwing class initialiser that has set every property still runs deinit, which closes the socket
            throw Self.unreachable(error.description)
        }
    }

    deinit {
        close(descriptor)
    }

    /// Sends a request and waits for its answer, which comes when the action is over.
    ///
    /// - Parameter request: The request.
    /// - Returns: The answer.
    /// - Throws: A ``LocalControlError`` with the code `notReachable` when no answer comes.
    public func send(_ request: LocalControlRequest) throws -> LocalControlResponse {
        var wait = timeval(tv_sec: request.holdMilliseconds / 1000 + Self.patience, tv_usec: 0)
        let size = socklen_t(MemoryLayout<timeval>.size)
        _ = setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &wait, size)
        _ = setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &wait, size)
        // The app may have answered and hung up already, as when too many clients are connected, so a failed
        // write still reads the answer
        write(try LocalControlLine.encode(request))
        guard let line = readLine(),
              let response = try? JSONDecoder().decode(LocalControlResponse.self, from: line) else {
            throw Self.unreachable("Farstick closed the connection or did not answer.")
        }
        return response
    }

    private func write(_ line: Data) {
        line.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = Darwin.write(descriptor, bytes.baseAddress! + sent, bytes.count - sent)
                if count < 0, errno == EINTR {
                    continue
                }
                guard count > 0 else {
                    return
                }
                sent += count
            }
        }
    }

    private func readLine() -> Data? {
        var line = Data()
        var byte: UInt8 = 0
        while line.count <= LocalControlLimits.lineBytes {
            let count = read(descriptor, &byte, 1)
            if count < 0, errno == EINTR {
                continue
            }
            guard count == 1 else {
                return nil
            }
            guard byte != 0x0A else {
                return line
            }
            line.append(byte)
        }
        return nil
    }

    private static func unreachable(_ reason: String) -> LocalControlError {
        LocalControlError(.notReachable, reason)
    }
}
