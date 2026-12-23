import ChiakiModels
import Darwin
import FarstickControl
import Foundation
import Testing
@testable import ChiakiNG

/// Answers status at once and keeps every hold until the test ends it.
@MainActor private final class FakeSink: LocalControlSink {
    var requests: [LocalControlRequest] = []
    var clients: [UUID] = []
    var disconnected: [UUID] = []
    var pending: [UUID: @MainActor (LocalControlResponse) -> Void] = [:]

    func handle(
        _ request: LocalControlRequest,
        from client: UUID,
        answer: @escaping @MainActor (LocalControlResponse) -> Void
    ) {
        requests.append(request)
        clients.append(client)
        if request.holdMilliseconds == 0 {
            answer(LocalControlResponse())
        } else {
            pending[client] = answer
        }
    }

    func disconnected(_ client: UUID) {
        disconnected.append(client)
        pending[client] = nil
    }
}

/// A bare client whose calls a test makes one by one.
private final class RawClient: @unchecked Sendable {
    let descriptor: Int32
    private var open = true

    init(_ path: String) throws {
        descriptor = try LocalControlSocket.open()
        let connected = try LocalControlSocket.withAddress(path) { connect(descriptor, $0, $1) }
        guard connected == 0 else {
            // Thrown and not required, because a test may fill the queue of waiting clients on purpose
            let reason = errno
            close(descriptor)
            throw POSIXError(POSIXErrorCode(rawValue: reason) ?? .EIO)
        }
        var wait = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
    }

    func send(_ text: String) {
        _ = text.withCString { write(descriptor, $0, strlen($0)) }
    }

    /// Reads one answer off the main thread, or `nil` when the server hung up.
    func answer() async -> LocalControlResponse? {
        await offMain { [self] in
            var line = Data()
            var byte: UInt8 = 0
            while read(descriptor, &byte, 1) == 1 {
                guard byte != 0x0A else {
                    return try? JSONDecoder().decode(LocalControlResponse.self, from: line)
                }
                line.append(byte)
            }
            return nil
        }
    }

    func hangUp() {
        if open {
            open = false
            close(descriptor)
        }
    }

    deinit {
        hangUp()
    }
}

private func offMain<Value: Sendable>(_ body: @escaping @Sendable () -> Value) async -> Value {
    await withCheckedContinuation { continuation in
        DispatchQueue.global().async {
            continuation.resume(returning: body())
        }
    }
}

@MainActor private func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<500 {
        if condition() {
            return true
        }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

private let status = "{\"version\":1,\"type\":\"status\"}\n"
private let press = "{\"version\":1,\"type\":\"press\",\"controls\":[\"l3\",\"r3\"],\"holdMilliseconds\":5000}\n"

@MainActor @Suite final class LocalControlServerTests {
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("fs-\(UUID().uuidString.prefix(8))", isDirectory: true)
    private var socket: URL {
        LocalControlSocket.location(in: folder)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    private func start(_ server: LocalControlServer) async -> LocalControlSocketError? {
        await withCheckedContinuation { continuation in
            server.start { continuation.resume(returning: $0) }
        }
    }

    private func mode(_ url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return try #require(attributes[.posixPermissions] as? Int)
    }

    @Test func aRealClientGetsAnAnswerAndTheSocketIsPrivate() async throws {
        let sink = FakeSink()
        let server = LocalControlServer(socket: socket, sink: sink)
        #expect(await start(server) == nil)
        #expect(try mode(socket) == 0o600)
        #expect(try mode(socket.deletingLastPathComponent()) == 0o700)
        let path = socket.path
        let answer = await offMain {
            try? LocalControlConnection(path: path).send(.status)
        }
        #expect(answer?.ok == true)
        #expect(sink.requests == [.status])
        server.stopAndWait()
        #expect(!FileManager.default.fileExists(atPath: path))
    }

    @Test func aPressGoesThroughTheRealInputToBothStickButtons() async throws {
        let input = LocalControlInput()
        let service = LocalControlService(input: input) { [socket] in socket }
        service.apply(enabled: true)
        let stream = ObjectIdentifier(self)
        input.attach(stream)
        input.follow(stream, active: true)
        let path = socket.path
        #expect(await eventually { FileManager.default.fileExists(atPath: path) })
        async let answer = offMain {
            try? LocalControlConnection(path: path)
                .send(.press(try LocalControlPress(["l3", "r3"], holdMilliseconds: 200)))
        }
        var seen: Set<UInt32> = []
        #expect(await eventually {
            seen.insert(input.take().buttons)
            return seen.count == 2 && input.take().buttons == 0
        })
        let both = (PlayStationControl.leftStickButton.bit ?? 0) | (PlayStationControl.rightStickButton.bit ?? 0)
        #expect(seen == [0, both])
        try await Task.sleep(for: .milliseconds(60))
        _ = input.take()
        #expect(await answer?.ok == true)
        service.stop()
        #expect(!FileManager.default.fileExists(atPath: path))
    }

    @Test func theToolReportsRefusalsAndLetsGoWhenItIsStopped() async throws {
        let sink = FakeSink()
        let server = LocalControlServer(socket: socket, sink: sink)
        #expect(await start(server) == nil)
        let done = try tool(["press", "l3", "r3", "--hold", "200"])
        #expect(await eventually { sink.pending.count == 1 })
        #expect(sink.requests == [.press(try LocalControlPress(["l3", "r3"], holdMilliseconds: 200))])
        sink.pending[sink.clients[0]]?(LocalControlResponse())
        #expect(await exit(of: done) == 0)

        let refused = try tool(["press", "cross"])
        #expect(await eventually { sink.clients.count == 2 })
        sink.pending[sink.clients[1]]?(LocalControlResponse(error: LocalControlError(.noStream, "None.")))
        #expect(await exit(of: refused) == 1)

        let stopped = try tool(["press", "cross", "--hold", "5000"])
        #expect(await eventually { sink.clients.count == 3 })
        stopped.terminate()
        #expect(await eventually { sink.disconnected.contains(sink.clients[2]) })
        server.stopAndWait()
        let late = try tool(["status"])
        #expect(await exit(of: late) == 3)
    }

    private func exit(of process: Process) async -> Int32 {
        await offMain {
            process.waitUntilExit()
            return process.terminationStatus
        }
    }

    /// Starts the built `farstickctl` against the test's socket.
    private func tool(_ arguments: [String]) throws -> Process {
        let process = Process()
        process.executableURL = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("farstickctl")
        process.arguments = arguments + ["--socket", socket.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        return process
    }

    @Test func turningTheServiceOffAndOnQuicklyLeavesItListening() async throws {
        let service = LocalControlService(input: LocalControlInput()) { [socket] in socket }
        let path = socket.path
        service.apply(enabled: false)
        #expect(!FileManager.default.fileExists(atPath: path))
        service.apply(enabled: true)
        service.apply(enabled: false)
        service.apply(enabled: true)
        #expect(await eventually { FileManager.default.fileExists(atPath: path) })
        let answer = await offMain {
            try? LocalControlConnection(path: path).send(.status)
        }
        #expect(answer?.status?.streaming == false)
        service.stop()
    }

    @Test func turningTheServiceOffMidHoldTellsTheClientWhy() async throws {
        let input = LocalControlInput()
        let service = LocalControlService(input: input) { [socket] in socket }
        service.apply(enabled: true)
        let stream = ObjectIdentifier(self)
        input.attach(stream)
        input.follow(stream, active: true)
        let path = socket.path
        #expect(await eventually { FileManager.default.fileExists(atPath: path) })
        async let answer = offMain {
            try? LocalControlConnection(path: path)
                .send(.press(try LocalControlPress(["cross"], holdMilliseconds: 5000)))
        }
        #expect(await eventually { input.take().buttons != 0 })
        service.apply(enabled: false)
        #expect(input.take() == ControllerState())
        #expect(await answer?.error?.code == .interrupted)
        #expect(await eventually { !FileManager.default.fileExists(atPath: path) })
    }

    @Test func aSecondCopyWaitsForTheFirstAndTakesOverWhenItTriesAgain() async throws {
        let first = LocalControlServer(socket: socket, sink: FakeSink())
        #expect(await start(first) == nil)
        let second = LocalControlServer(socket: socket, sink: FakeSink())
        #expect(await start(second) != nil)
        first.stopAndWait()
        #expect(await start(second) == nil)
        second.stopAndWait()
        // The lock file stays, but nobody holds it
        #expect(await start(first) == nil)
        first.stopAndWait()
    }

    @Test func clientsThatHangUpBeforeTheirAnswerDoNoHarm() async throws {
        let server = LocalControlServer(socket: socket, sink: FakeSink())
        #expect(await start(server) == nil)
        // More than the connection limit, so that both kinds of answer meet a closed socket. Without
        // SO_NOSIGPIPE on every accepted socket the first of them would end this process
        for _ in 0..<40 {
            guard let client = try? RawClient(socket.path) else {
                continue
            }
            client.send("hello\n")
            client.hangUp()
        }
        let path = socket.path
        var ok = false
        for _ in 0..<50 where !ok {
            ok = await offMain {
                (try? LocalControlConnection(path: path).send(.status))?.ok == true
            }
        }
        #expect(ok)
        server.stopAndWait()
    }

    @Test func aClientThatDisconnectsMidHoldIsReported() async throws {
        let sink = FakeSink()
        let server = LocalControlServer(socket: socket, sink: sink)
        #expect(await start(server) == nil)
        let first = try RawClient(socket.path)
        let second = try RawClient(socket.path)
        first.send(press)
        #expect(await eventually { sink.clients.count == 1 })
        second.send(press)
        #expect(await eventually { sink.clients.count == 2 })
        first.hangUp()
        #expect(await eventually { sink.disconnected == [sink.clients[0]] })
        #expect(sink.pending.count == 1)
        sink.pending[sink.clients[1]]?(LocalControlResponse())
        #expect(await second.answer()?.ok == true)
        server.stopAndWait()
    }

    @Test func stoppingEndsEveryClient() async throws {
        let sink = FakeSink()
        let server = LocalControlServer(socket: socket, sink: sink)
        #expect(await start(server) == nil)
        let client = try RawClient(socket.path)
        client.send(press)
        #expect(await eventually { sink.clients.count == 1 })
        server.stop()
        #expect(await client.answer() == nil)
        #expect(await eventually { sink.disconnected.count == 1 })
    }

    @Test func aBadLineIsAnsweredAndTheConnectionStaysUsable() async throws {
        let server = LocalControlServer(socket: socket, sink: FakeSink())
        #expect(await start(server) == nil)
        let client = try RawClient(socket.path)
        client.send("hello\n")
        #expect(await client.answer()?.error?.code == .malformed)
        client.send("{\"version\":1,")
        client.send("\"type\":\"status\"}\n")
        #expect(await client.answer()?.ok == true)
        server.stopAndWait()
    }

    @Test func aLineThatIsTooLongEndsTheConnection() async throws {
        let server = LocalControlServer(socket: socket, sink: FakeSink())
        #expect(await start(server) == nil)
        let client = try RawClient(socket.path)
        client.send(String(repeating: "x", count: 4097))
        #expect(await client.answer()?.error?.code == .malformed)
        #expect(await client.answer() == nil)
        server.stopAndWait()
    }

    @Test func aSecondRequestBeforeTheAnswerIsRefusedAndNothingIsQueued() async throws {
        let sink = FakeSink()
        let server = LocalControlServer(socket: socket, sink: sink)
        #expect(await start(server) == nil)
        let together = try RawClient(socket.path)
        together.send(press + press)
        #expect(await together.answer()?.error?.code == .busy)
        #expect(await together.answer() == nil)
        #expect(sink.requests.isEmpty)
        let early = try RawClient(socket.path)
        early.send(press)
        #expect(await eventually { sink.requests.count == 1 })
        early.send(status)
        #expect(await early.answer()?.error?.code == .busy)
        #expect(await eventually { sink.disconnected.contains(sink.clients[0]) })
        #expect(sink.requests.count == 1)
        server.stopAndWait()
    }

    @Test func connectionsAreLimitedAndSilentOnesAreDropped() async throws {
        let server = LocalControlServer(
            socket: socket,
            sink: FakeSink(),
            limits: .init(connections: 1, silence: .milliseconds(300))
        )
        #expect(await start(server) == nil)
        let silent = try RawClient(socket.path)
        silent.send("{\"version\"")
        let extra = try RawClient(socket.path)
        #expect(await extra.answer()?.error?.code == .busy)
        #expect(await silent.answer() == nil)
        let next = try RawClient(socket.path)
        next.send(status)
        #expect(await next.answer()?.ok == true)
        server.stopAndWait()
    }

    @Test func anotherUserIsHungUpOn() async throws {
        let sink = FakeSink()
        let server = LocalControlServer(socket: socket, sink: sink, user: geteuid() + 1)
        #expect(await start(server) == nil)
        let client = try RawClient(socket.path)
        client.send(press)
        #expect(await client.answer() == nil)
        #expect(sink.requests.isEmpty)
        server.stopAndWait()
    }

    @Test func aStaleSocketIsReplacedButALiveOneIsLeftAlone() async throws {
        let control = socket.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: control, withIntermediateDirectories: true)
        #expect(chmod(control.path, 0o755) == 0)
        let stale = try LocalControlSocket.open()
        #expect(try LocalControlSocket.withAddress(socket.path) { bind(stale, $0, $1) } == 0)
        close(stale)
        let server = LocalControlServer(socket: socket, sink: FakeSink())
        #expect(await start(server) == nil)
        #expect(try mode(control) == 0o700)
        let other = LocalControlServer(socket: socket, sink: FakeSink())
        #expect(await start(other) != nil)
        other.stopAndWait()
        #expect(FileManager.default.fileExists(atPath: socket.path))
        let client = try RawClient(socket.path)
        client.send(status)
        #expect(await client.answer()?.ok == true)
        server.stopAndWait()
    }

    @Test func aFileThatIsNotASocketAndALinkedFolderAreLeftAlone() async throws {
        let control = socket.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: control, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: socket)
        #expect(await start(LocalControlServer(socket: socket, sink: FakeSink())) != nil)
        #expect(try Data(contentsOf: socket) == Data("keep".utf8))
        try FileManager.default.moveItem(at: control, to: folder.appendingPathComponent("elsewhere"))
        try FileManager.default.createSymbolicLink(
            at: control, withDestinationURL: folder.appendingPathComponent("elsewhere")
        )
        #expect(await start(LocalControlServer(socket: socket, sink: FakeSink())) != nil)
    }

    @Test func aPathTooLongForASocketIsRefusedWithAReason() async {
        let long = folder.appendingPathComponent(String(repeating: "a", count: 100))
        let failure = await start(LocalControlServer(
            socket: LocalControlSocket.location(in: long), sink: FakeSink()
        ))
        #expect(failure?.description.contains("103") == true)
        #expect(!FileManager.default.fileExists(atPath: long.path))
    }
}
