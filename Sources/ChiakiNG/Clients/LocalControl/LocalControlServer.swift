#if os(macOS)
    import ChiakiDiagnostics
    import ChiakiModels
    import Darwin
    import Dependencies
    import FarstickControl
    import Foundation

    /// Listens on the control socket and hands each client's requests to a ``LocalControlSink``.
    ///
    /// Only processes of the same user are served: the socket is mode 0600 inside a folder of mode 0700, and the
    /// user at the other end of every connection is checked. A connection has one request at a time and gets one
    /// answer for each; sending more before the answer, staying silent for too long or sending a line that is too
    /// long ends it. When a connection ends, the sink is told, so nothing it held stays pressed.
    ///
    /// Everything here runs on one serial queue and no call on it blocks. The sink is reached through the main
    /// queue, which keeps a client's request ahead of its disconnection.
    final class LocalControlServer: @unchecked Sendable {
        /// The bounds on the clients.
        struct Limits: Sendable {
            /// The most connections served at once.
            var connections = 4

            /// How long a connection may go without completing a request.
            var silence = DispatchTimeInterval.seconds(5)
        }

        private final class Client {
            let id = UUID()
            let descriptor: Int32
            let source: DispatchSourceRead
            var line = Data()
            var deadline: DispatchSourceTimer?
            /// Whether a request was handed to the sink and not answered yet.
            var waiting = false

            init(descriptor: Int32, source: DispatchSourceRead) {
                self.descriptor = descriptor
                self.source = source
            }
        }

        private struct Listener {
            let descriptor: Int32
            let source: DispatchSourceRead
            let file: FileIdentity
            let lock: Int32
        }

        private struct FileIdentity: Equatable {
            let device: dev_t
            let inode: ino_t
        }

        /// How many clients may wait to be accepted. macOS answers a full queue as if nobody were listening, so it
        /// is longer than the connection limit, whose own refusal gives a reason.
        private static let backlog: Int32 = 16

        private let path: String
        private let folder: String
        private let limits: Limits
        private let user: uid_t
        private let sink: any LocalControlSink
        private let queue = DispatchQueue(label: "io.github.anton-abyzov.farstick.local-control")
        private var listener: Listener?
        private var clients: [UUID: Client] = [:]

        /// Creates a server that is not listening yet.
        ///
        /// - Parameters:
        ///   - socket: Where to listen; its folder is the server's own.
        ///   - sink: Carries out the requests.
        ///   - user: The only user served, which tests replace.
        ///   - limits: The bounds on the clients.
        init(socket: URL, sink: any LocalControlSink, user: uid_t = geteuid(), limits: Limits = Limits()) {
            path = socket.path
            folder = socket.deletingLastPathComponent().path
            self.sink = sink
            self.user = user
            self.limits = limits
        }

        /// Starts listening, unless it already is, and logs why when it cannot.
        ///
        /// - Parameter started: Called on the server's queue with the reason it cannot listen, or `nil`.
        func start(_ started: (@Sendable (LocalControlSocketError?) -> Void)? = nil) {
            queue.async { [self] in
                var failure: LocalControlSocketError?
                if listener == nil {
                    do throws(LocalControlSocketError) {
                        try listen()
                        log(.info, "Local control is on")
                    } catch {
                        failure = error
                        log(.warning, "Local control could not start. \(error)")
                    }
                }
                started?(failure)
            }
        }

        /// Stops listening, ends every connection and removes the socket.
        func stop() {
            queue.async { [self] in
                shut()
            }
        }

        /// Stops as ``stop()`` does and returns once the socket is gone, for when the app quits.
        func stopAndWait() {
            queue.sync { shut() }
        }

        private func shut() {
            guard let listener else {
                return
            }
            self.listener = nil
            listener.source.cancel()
            for client in clients.values {
                end(client)
            }
            // Another copy of the app may have put its own socket here since
            if Self.identity(of: path) == listener.file {
                unlink(path)
            }
            close(listener.lock)
            log(.info, "Local control is off")
        }

        private func listen() throws(LocalControlSocketError) {
            guard path.utf8.count <= LocalControlSocket.longestPath else {
                throw LocalControlSocketError(
                    "The socket path is \(path.utf8.count) bytes long and macOS allows "
                        + "\(LocalControlSocket.longestPath)."
                )
            }
            try prepareFolder()
            let lock = try takeLock()
            do throws(LocalControlSocketError) {
                try listen(holding: lock)
            } catch {
                close(lock)
                throw error
            }
        }

        /// Takes the lock that only one copy of the app holds, from before it looks for an old socket until its own
        /// is gone. The system drops it when a copy crashes; the file stays.
        private func takeLock() throws(LocalControlSocketError) -> Int32 {
            let lock = open(folder + "/lock", O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard lock >= 0 else {
                throw LocalControlSocketError.system("Opening the socket's lock")
            }
            guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
                close(lock)
                throw LocalControlSocketError("Another copy of the app already has the socket.")
            }
            return lock
        }

        private func listen(holding lock: Int32) throws(LocalControlSocketError) {
            try removeStaleSocket()
            let descriptor = try LocalControlSocket.open()
            Self.unblock(descriptor)
            var bound = false
            do throws(LocalControlSocketError) {
                guard try LocalControlSocket.withAddress(path, { bind(descriptor, $0, $1) }) == 0 else {
                    throw LocalControlSocketError.system("Creating the socket")
                }
                bound = true
                // Nobody can connect before listen(), so the mode is in place before the first client
                guard chmod(path, 0o600) == 0, let file = Self.identity(of: path) else {
                    throw LocalControlSocketError.system("Protecting the socket")
                }
                guard Darwin.listen(descriptor, Self.backlog) == 0 else {
                    throw LocalControlSocketError.system("Listening on the socket")
                }
                let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
                source.setEventHandler { [weak self] in
                    self?.accept()
                }
                source.setCancelHandler {
                    close(descriptor)
                }
                listener = Listener(descriptor: descriptor, source: source, file: file, lock: lock)
                source.activate()
            } catch {
                close(descriptor)
                if bound {
                    unlink(path)
                }
                throw error
            }
        }

        private func prepareFolder() throws(LocalControlSocketError) {
            do {
                try FileManager.default.createDirectory(
                    atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
                )
            } catch {
                throw LocalControlSocketError("The socket's folder could not be created.")
            }
            var info = stat()
            guard lstat(folder, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == geteuid() else {
                throw LocalControlSocketError("The socket's folder is not a folder of this user.")
            }
            guard chmod(folder, 0o700) == 0 else {
                throw LocalControlSocketError.system("Protecting the socket's folder")
            }
        }

        /// Removes a socket left by a copy of the app that is gone, and nothing else.
        private func removeStaleSocket() throws(LocalControlSocketError) {
            var info = stat()
            guard lstat(path, &info) == 0 else {
                guard errno == ENOENT else {
                    throw LocalControlSocketError.system("Looking for an old socket")
                }
                return
            }
            guard info.st_mode & S_IFMT == S_IFSOCK else {
                throw LocalControlSocketError("Something that is not a socket is in the socket's place.")
            }
            let probe = try LocalControlSocket.open()
            Self.unblock(probe)
            defer {
                close(probe)
            }
            let answered = try LocalControlSocket.withAddress(path) { connect(probe, $0, $1) } == 0
            guard !answered, errno == ECONNREFUSED else {
                throw LocalControlSocketError("Another copy of the app already has the socket.")
            }
            guard unlink(path) == 0 else {
                throw LocalControlSocketError.system("Removing an old socket")
            }
        }

        private func accept() {
            guard let listener else {
                return
            }
            while true {
                let descriptor = Darwin.accept(listener.descriptor, nil, nil)
                guard descriptor >= 0 else {
                    switch errno {
                    case EAGAIN:
                        return
                    case EINTR, ECONNABORTED:
                        continue
                    default:
                        // Left alone, the source would fire again at once and spin
                        log(.warning, "\(LocalControlSocketError.system("Accepting a client"))")
                        shut()
                        return
                    }
                }
                serve(descriptor)
            }
        }

        private func serve(_ descriptor: Int32) {
            LocalControlSocket.prepare(descriptor)
            Self.unblock(descriptor)
            guard LocalControlSocket.peer(of: descriptor) == user else {
                log(.warning, "Local control refused a client of another user")
                close(descriptor)
                return
            }
            guard clients.count < limits.connections else {
                _ = Self.send(LocalControlResponse(error: LocalControlError(
                    .busy, "Too many local control clients are connected."
                )), to: descriptor)
                close(descriptor)
                return
            }
            let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
            let client = Client(descriptor: descriptor, source: source)
            clients[client.id] = client
            source.setEventHandler { [weak self, id = client.id] in
                self?.read(id)
            }
            source.setCancelHandler {
                close(descriptor)
            }
            awaitRequest(from: client)
            source.activate()
        }

        private func awaitRequest(from client: Client) {
            client.deadline?.cancel()
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + limits.silence)
            timer.setEventHandler { [weak self, id = client.id] in
                guard let self, let client = clients[id] else {
                    return
                }
                end(client)
            }
            timer.activate()
            client.deadline = timer
        }

        private func read(_ id: UUID) {
            guard let client = clients[id] else {
                return
            }
            // One byte over a full line with its newline is enough to tell that a line is too long
            var bytes = [UInt8](repeating: 0, count: LocalControlLimits.lineBytes + 2)
            let count = Darwin.read(client.descriptor, &bytes, bytes.count)
            guard count > 0 else {
                if count == 0 || (errno != EAGAIN && errno != EINTR) {
                    end(client)
                }
                return
            }
            guard !client.waiting else {
                refuse(client, .busy, "A request came before the last one was answered.")
                return
            }
            client.line.append(contentsOf: bytes[..<count])
            guard let newline = client.line.firstIndex(of: 0x0A) else {
                if client.line.count > LocalControlLimits.lineBytes {
                    refuse(
                        client,
                        .malformed,
                        "A request may be at most \(LocalControlLimits.lineBytes) bytes long."
                    )
                }
                return
            }
            let line = Data(client.line[..<newline])
            guard client.line.index(after: newline) == client.line.endIndex else {
                refuse(client, .busy, "Send one request at a time and wait for its answer.")
                return
            }
            client.line = Data()
            take(line, from: client)
        }

        private func take(_ line: Data, from client: Client) {
            let request: LocalControlRequest
            do {
                request = try LocalControlRequest(line: line)
            } catch {
                answer(client.id, LocalControlResponse(
                    error: error as? LocalControlError ?? LocalControlError(.malformed, "Not a request.")
                ))
                return
            }
            client.waiting = true
            client.deadline?.cancel()
            client.deadline = nil
            onMain { [weak self, id = client.id] sink in
                sink.handle(request, from: id) { [weak self] response in
                    self?.queue.async { [weak self] in
                        self?.answer(id, response)
                    }
                }
            }
        }

        private func answer(_ id: UUID, _ response: LocalControlResponse) {
            guard let client = clients[id] else {
                return
            }
            client.waiting = false
            guard Self.send(response, to: client.descriptor) else {
                end(client)
                return
            }
            awaitRequest(from: client)
        }

        private func refuse(_ client: Client, _ code: LocalControlError.Code, _ reason: String) {
            _ = Self.send(
                LocalControlResponse(error: LocalControlError(code, reason)), to: client.descriptor
            )
            end(client)
        }

        private func end(_ client: Client) {
            guard clients.removeValue(forKey: client.id) != nil else {
                return
            }
            client.deadline?.cancel()
            client.source.cancel()
            onMain { [id = client.id] sink in
                sink.disconnected(id)
            }
        }

        private func onMain(_ body: @escaping @MainActor @Sendable (any LocalControlSink) -> Void) {
            DispatchQueue.main.async { [sink] in
                MainActor.assumeIsolated {
                    body(sink)
                }
            }
        }

        private func log(_ level: LogLevel, _ message: String) {
            @Dependency(\.logger) var logger
            logger.enqueue(.diagnostic(.controller, level, message))
        }

        /// Sends a response in one write. An answer always fits an idle connection's buffer, so a client that
        /// leaves its answers unread is dropped instead of waited for.
        private static func send(_ response: LocalControlResponse, to descriptor: Int32) -> Bool {
            guard let line = try? LocalControlLine.encode(response) else {
                return false
            }
            return line.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) } == line.count
        }

        private static func unblock(_ descriptor: Int32) {
            _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        }

        private static func identity(of path: String) -> FileIdentity? {
            var info = stat()
            guard lstat(path, &info) == 0 else {
                return nil
            }
            return FileIdentity(device: info.st_dev, inode: info.st_ino)
        }
    }
#endif
