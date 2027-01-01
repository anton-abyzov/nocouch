#if os(macOS)
    import ChiakiModels
    import DesignSystem
    import Observation
    import SwiftUI

    /// What a local control client, such as `nocouchctl`, is pressing in the stream now, for the badge that shows
    /// it.
    ///
    /// The stream's input writes it and ``LocalControlBadge`` reads it; it never feeds input itself.
    @MainActor @Observable public final class LocalControlActivity {
        /// The activity the views see when the app has not supplied one, such as in a preview.
        public nonisolated static let unsupplied = LocalControlActivity()

        /// The controls held now, each once; empty while no client is acting.
        public private(set) var held: [PlayStationControl] = []

        /// The controls of the latest action, kept after they are let go.
        public private(set) var latest: [PlayStationControl] = []

        /// Counts the changes, so a view notices an action that repeats the last one.
        public private(set) var changes = 0

        /// Creates an activity with nothing held.
        public nonisolated init() {
        }

        /// The client reports directions, not travel. Show a bounded direction cue
        /// and leave the manual stick alone as soon as the client releases it.
        func direction(for stick: VirtualGamepad.Stick) -> CGPoint? {
            let left = stick == .left
            let x = left
                ? axis(.leftStickRight, .leftStickLeft)
                : axis(.rightStickRight, .rightStickLeft)
            let y = left
                ? axis(.leftStickDown, .leftStickUp)
                : axis(.rightStickDown, .rightStickUp)
            guard x != 0 || y != 0 else {
                return nil
            }
            let distance = hypot(x, y)
            return CGPoint(x: x / distance, y: y / distance)
        }

        private func axis(_ positive: PlayStationControl, _ negative: PlayStationControl) -> CGFloat {
            let forward: CGFloat = held.contains(positive)
                ? 1
                : 0
            let backward: CGFloat = held.contains(negative)
                ? 1
                : 0
            return forward - backward
        }

        /// Replaces the controls held now.
        ///
        /// - Parameter controls: The controls.
        public func show(_ controls: [PlayStationControl]) {
            guard controls != held else {
                return
            }
            held = controls
            if !controls.isEmpty {
                latest = controls
            }
            changes += 1
        }
    }

    /// A glass capsule that names the controls a local control client is pressing, and lingers briefly so that a
    /// short press can be read. It ignores the pointer.
    struct LocalControlBadge: View {
        @Environment(\.localControlActivity) private var activity
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var visible = false
        @State private var seen: Int?

        /// How long the badge stays after the last control is let go.
        static let linger = Duration.milliseconds(1500)

        /// The badge, at the top centre under where the packet loss warning shows.
        var body: some View {
            ZStack(alignment: .top) {
                if visible {
                    Label {
                        Text(.playbackLocalControlBadge(controls: Self.names(activity.latest)))
                    } icon: {
                        Image(systemName: "terminal")
                    }
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .glassEffect(AppGlass.control, in: .capsule)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("stream-local-control")
                    .transition(.opacity)
                }
            }
            .padding(.top, 78)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .allowsHitTesting(false)
            .animation(AppMotion.animation(reduced: reduceMotion), value: visible)
            .task(id: activity.changes) {
                // A press can start and end between two updates of the view; the count still tells that it was there
                let acted = !activity.held.isEmpty || (seen != nil && seen != activity.changes)
                seen = activity.changes
                if acted {
                    visible = true
                }
                if activity.held.isEmpty, visible {
                    try? await Task.sleep(for: Self.linger)
                    if !Task.isCancelled {
                        visible = false
                    }
                }
            }
        }

        /// Joins the controls' labels.
        ///
        /// - Parameter controls: The controls.
        /// - Returns: The labels, such as `L3 + R3`.
        static func names(_ controls: [PlayStationControl]) -> String {
            controls.map { String(localized: $0.label) }.joined(separator: " + ")
        }
    }

    extension EnvironmentValues {
        /// What local control is pressing, which the app supplies at its root.
        @Entry public var localControlActivity = LocalControlActivity.unsupplied
    }
#endif
