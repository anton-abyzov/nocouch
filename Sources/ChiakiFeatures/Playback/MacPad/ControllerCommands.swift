#if os(macOS)
    import ComposableArchitecture
    import SwiftUI

    /// The Controller menu: shows the on-screen controller and presses the buttons a Mac has no key for.
    public struct ControllerCommands: Commands {
        private let gamepad: StoreOf<VirtualGamepadFeature>

        /// Creates the menu.
        ///
        /// - Parameter gamepad: The on-screen gamepad.
        public init(gamepad: StoreOf<VirtualGamepadFeature>) {
            self.gamepad = gamepad
        }

        /// The menu, whose items work while a stream is open.
        public var body: some Commands {
            CommandMenu(Text(.playbackPadMenu)) {
                Button(gamepad.presence == .hidden
                    ? .playbackGamepadShowController
                    : .playbackGamepadHideController) {
                        gamepad.send(.presenceToggled(controllerConnected: false))
                    }
                    .keyboardShortcut("k", modifiers: [.command, .shift])
                    .disabled(!gamepad.isMounted)
                Divider()
                ForEach(PadQuickAction.allCases, id: \.self) { action in
                    Button(action.title) {
                        gamepad.send(action.press)
                    }
                    .keyboardShortcut(action.shortcut, modifiers: [.command, .shift])
                    .disabled(!gamepad.isMounted)
                }
                Divider()
                Button(.playbackPadReleaseAll) {
                    gamepad.send(.releasedAll)
                }
                .keyboardShortcut("0", modifiers: [.command, .shift])
                .disabled(!gamepad.isMounted)
            }
        }
    }
#endif
