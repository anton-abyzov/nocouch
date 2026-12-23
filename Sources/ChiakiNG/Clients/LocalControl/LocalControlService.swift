#if os(macOS)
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
        }

        /// Turns local control off and waits until its socket is gone, for when the app quits.
        func stop() {
            enabled = false
            input.setEnabled(false)
            server?.stopAndWait()
        }
    }
#endif
