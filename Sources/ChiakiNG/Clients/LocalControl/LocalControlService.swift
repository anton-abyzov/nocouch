#if os(macOS)
    import AppKit
    import ChiakiModels
    import FarstickControl
    import Foundation

    /// Local control as the app's settings see it: the socket server and the input it feeds, both off until the
    /// person turns them on.
    @MainActor
    final class LocalControlService {
        /// The controls the clients hold, which the stream's input merges.
        let input: LocalControlInput

        private let socket: @MainActor () -> URL
        private var server: LocalControlServer?
        private var enabled = false
        private var activation: (any NSObjectProtocol)?

        /// Creates the service, turned off.
        ///
        /// - Parameters:
        ///   - input: The input the clients' requests reach.
        ///   - socket: Where to listen once turned on.
        init(
            input: LocalControlInput,
            socket: @escaping @MainActor () -> URL = {
                LocalControlSocket.location(in: UserData.current.support)
            }
        ) {
            self.input = input
            self.socket = socket
        }

        /// Turns local control on or off; off closes the socket and lets go of everything it held.
        ///
        /// - Parameter enabled: The saved choice.
        func apply(enabled: Bool) {
            guard enabled != self.enabled else {
                retry()
                return
            }
            self.enabled = enabled
            input.setEnabled(enabled)
            guard enabled else {
                server?.stop()
                return
            }
            // One server for good, whose queue keeps a quick off and on in order
            let server = server ?? LocalControlServer(socket: socket(), sink: input)
            self.server = server
            server.start()
            guard activation == nil else {
                return
            }
            activation = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.retry()
                }
            }
        }

        /// Listens again after a start that failed or a socket that was lost, such as to another copy of the app.
        /// Does nothing while the server is listening or local control is off.
        func retry() {
            if enabled {
                server?.start()
            }
        }

        /// Turns local control off and waits until its socket is gone, for when the app quits.
        func stop() {
            enabled = false
            input.setEnabled(false)
            server?.stopAndWait()
        }
    }
#endif
