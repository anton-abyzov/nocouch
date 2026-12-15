#if os(iOS) && DEBUG
    import ComposableArchitecture
    import SwiftUI

    /// Shows the stream menu over a stand-in picture, without a stream, when the `CHIAKI_STREAM_MENU_PREVIEW`
    /// environment variable is set, so its layout can be checked in the simulator in debug builds.
    struct StreamMenuPreview: ViewModifier {
        /// Whether the preview was asked for.
        static var requested: Bool {
            ProcessInfo.processInfo.environment["CHIAKI_STREAM_MENU_PREVIEW"] != nil
        }

        func body(content: Content) -> some View {
            if Self.requested {
                content.overlay {
                    StreamMenuPreviewScreen()
                }
            } else {
                content
            }
        }
    }

    /// The stand-in picture with the stream menu open over it. The menu edits and saves the simulator's real
    /// console stream settings.
    private struct StreamMenuPreviewScreen: View {
        @State private var store = Store(initialState: StreamMenuReducer.State(context: .console(.local))) {
            StreamMenuReducer()
        }

        var body: some View {
            ZStack {
                LinearGradient(colors: [.indigo, .teal, .orange], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .ignoresSafeArea()
                StreamMenuOverlay(store: store, stopTitle: .playbackExitLeaveGame)
            }
            .environment(\.streamDock, .expanded)
            .task {
                store.send(.load)
                try? await Task.sleep(for: .milliseconds(600))
                store.send(.open)
            }
        }
    }
#endif
