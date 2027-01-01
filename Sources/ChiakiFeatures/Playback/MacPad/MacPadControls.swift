#if os(macOS)
    import ChiakiModels
    import ComposableArchitecture
    import DesignSystem
    import SwiftUI

    /// The shape and look shared by the parts of the Mac's on-screen controller.
    private struct PadKeycap<Outline: InsettableShape>: ViewModifier {
        let outline: Outline
        let pressed: Bool
        let locked: Bool
        @State private var hovered = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private var fill: Color {
            if pressed {
                return Palette.accent
            }
            return .white.opacity(hovered
                ? 0.2
                : 0.1)
        }

        func body(content: Content) -> some View {
            content
                .foregroundStyle(pressed
                    ? Color.black.opacity(0.85)
                    : Color.white.opacity(0.92))
                .background(fill, in: outline)
                .overlay {
                    outline.strokeBorder(locked
                        ? Color.white
                        : Color.white.opacity(0.16), lineWidth: locked
                        ? 2
                        : 1)
                }
                .overlay(alignment: .topTrailing) {
                    if locked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(4)
                            .background(.white, in: .circle)
                            .offset(x: 5, y: -5)
                    }
                }
                .scaleEffect(pressed && !reduceMotion
                    ? 0.94
                    : 1)
                .animation(reduceMotion
                    ? nil
                    : .easeOut(duration: 0.08), value: pressed)
                .onHover { hovered = $0 }
        }
    }

    /// A button of the Mac's on-screen controller: a click presses it for as long as the mouse button is down,
    /// and a secondary click locks it down until the next click.
    struct MacPadButton<Outline: InsettableShape>: View {
        let control: PlayStationControl
        var symbol: String?
        var text: LocalizedStringResource?
        let outline: Outline
        let width: CGFloat
        let height: CGFloat
        @Environment(\.virtualGamepad) private var gamepad
        @Environment(\.localControlActivity) private var localInput
        @Environment(\.padKeyHints) private var hints

        var body: some View {
            VStack(spacing: 1) {
                Group {
                    if let symbol {
                        Image(systemName: symbol)
                    } else if let text {
                        Text(text)
                    }
                }
                .font(.system(size: 15, weight: .semibold))
                if let key = hints[control] {
                    Text(verbatim: key)
                        .font(.system(size: 9.5, weight: .medium))
                        .opacity(0.72)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .padding(.horizontal, 4)
            .frame(width: width, height: height)
            .modifier(PadKeycap(
                outline: outline,
                pressed: localInput.held.contains(control) || gamepad?.pad.holds(control) == true,
                locked: gamepad?.locked.contains(control) == true
            ))
            .overlay {
                PadPointerSurface(help: .playbackPadButtonHelp(control: String(localized: control.label)), name: control.rawValue, handlers:
                    PadPointerHandlers(
                        pressed: { _ in
                            gamepad?.send(.pressed(control, down: true))
                        },
                        released: {
                            gamepad?.send(.pressed(control, down: false))
                        },
                        locked: { _ in
                            gamepad?.send(.lockToggled(control))
                        }
                    ))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(control.label))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                gamepad?.send(.pressedFor([control], VirtualGamepadFeature.quickPress))
            }
            .accessibilityIdentifier("pad-\(control.rawValue)")
        }
    }

    /// A stick of the Mac's on-screen controller: dragging tilts it, and dragging with the secondary button
    /// leaves it tilted until it is moved again.
    struct MacPadStick: View {
        static let base: CGFloat = 118
        static let knob: CGFloat = 62

        let stick: VirtualGamepad.Stick
        @Environment(\.virtualGamepad) private var gamepad
        @Environment(\.localControlActivity) private var localInput
        @Environment(\.padKeyHints) private var hints

        private var travel: CGFloat {
            (Self.base - Self.knob) / 2
        }

        private var position: CGPoint {
            let state = gamepad?.pad.state ?? ControllerState()
            let raw = stick == .left
                ? (state.leftX, state.leftY)
                : (state.rightX, state.rightY)
            return CGPoint(x: CGFloat(raw.0) / CGFloat(Int16.max), y: CGFloat(raw.1) / CGFloat(Int16.max))
        }

        var body: some View {
            let position = localInput.direction(for: stick) ?? self.position
            let locked = gamepad?.lockedSticks.contains(stick) == true
            ZStack {
                Circle()
                    .fill(.white.opacity(0.07))
                    .strokeBorder(.white.opacity(0.16))
                hint(up, x: 0, y: -1)
                hint(down, x: 0, y: 1)
                hint(left, x: -1, y: 0)
                hint(right, x: 1, y: 0)
                Circle()
                    .fill(position == .zero
                        ? Color.white.opacity(0.2)
                        : Palette.accent)
                    .strokeBorder(locked
                        ? Color.white
                        : Color.white.opacity(0.25), lineWidth: locked
                        ? 2
                        : 1)
                    .frame(width: Self.knob, height: Self.knob)
                    .overlay {
                        if locked {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.black)
                        }
                    }
                    .offset(x: position.x * travel, y: position.y * travel)
            }
            .frame(width: Self.base, height: Self.base)
            .overlay {
                PadPointerSurface(help: .playbackPadStickHelp, name: stick == .left ? "leftStick" : "rightStick", handlers: PadPointerHandlers(
                    pressed: move,
                    dragged: { point, _ in
                        move(to: point)
                    },
                    released: {
                        gamepad?.send(.released(stick))
                    },
                    locked: move,
                    lockReleased: {
                        gamepad?.send(.stickLocked(stick))
                    }
                ))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(stick == .left
                    ? .playbackGlyphsLeftStick
                    : .playbackGlyphsRightStick))
        }

        private func move(to point: CGPoint) {
            gamepad?.send(.moved(
                stick,
                x: Double((point.x - Self.base / 2) / travel),
                y: Double((point.y - Self.base / 2) / travel)
            ))
        }

        private var up: PlayStationControl {
            stick == .left
                ? .leftStickUp
                : .rightStickUp
        }

        private var down: PlayStationControl {
            stick == .left
                ? .leftStickDown
                : .rightStickDown
        }

        private var left: PlayStationControl {
            stick == .left
                ? .leftStickLeft
                : .rightStickLeft
        }

        private var right: PlayStationControl {
            stick == .left
                ? .leftStickRight
                : .rightStickRight
        }

        @ViewBuilder private func hint(_ control: PlayStationControl, x: CGFloat, y: CGFloat) -> some View {
            if let key = hints[control] {
                let reach = Self.base / 2 - 11
                Text(verbatim: key)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .offset(x: x * reach, y: y * reach)
            }
        }
    }

    /// A small button beside the controller that acts once per click.
    struct MacPadToolButton: View {
        let title: LocalizedStringResource
        var symbol: String?
        var text: LocalizedStringResource?
        var active = false
        let action: @MainActor () -> Void
        @State private var down = false

        var body: some View {
            Group {
                if let symbol {
                    Image(systemName: symbol)
                } else {
                    Text(text ?? title)
                }
            }
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, symbol == nil
                ? 10
                : 0)
                .frame(minWidth: 34)
                .frame(height: 30)
                .modifier(PadKeycap(outline: Capsule(style: .circular), pressed: down || active, locked: false))
                .overlay {
                    PadPointerSurface(help: title, handlers: PadPointerHandlers(
                        pressed: { _ in
                            down = true
                            action()
                        },
                        released: {
                            down = false
                        }
                    ))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(title))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction {
                    action()
                }
        }
    }
#endif
