#if os(macOS)
    import ChiakiModels
    import ComposableArchitecture
    import DesignSystem
    import MenuFocus
    import SwiftUI

    /// The Mac's on-screen controller over the stream: the whole controller when shown, and a column of quick
    /// actions at the left edge that comes and goes with the stream's other controls.
    struct MacPadLayer: View {
        @Environment(\.virtualGamepad) private var gamepad
        @Environment(\.menuNavigator) private var navigator
        @Environment(\.streamChromeVisibleCorners) private var visibleCorners
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var quickHovered = false

        var body: some View {
            if let gamepad {
                let shown = gamepad.presence != .hidden
                let quick = !shown && (quickHovered || visibleCorners.contains(.topLeading))
                ZStack {
                    if shown {
                        MacPadDeck(gamepad: gamepad)
                            .transition(.opacity)
                    }
                    if quick {
                        MacPadQuickBar(gamepad: gamepad)
                            .onHover { quickHovered = $0 }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                            .padding(.leading, 28)
                            .transition(.opacity)
                    }
                }
                .animation(reduceMotion
                    ? nil
                    : .easeOut(duration: 0.18), value: shown)
                .animation(reduceMotion
                    ? nil
                    : .easeOut(duration: 0.18), value: quick)
                .opacity(gamepad.yieldsToOverlay
                    ? 0
                    : 1)
                .allowsHitTesting(!gamepad.yieldsToOverlay)
                .streamChromePinned(.topLeading, quickHovered)
                .onChange(of: navigator?.inputGate.isBlocking ?? false, initial: true) { _, blocking in
                    gamepad.send(.overlayBlockingChanged(blocking))
                }
                .onChange(of: quick) { _, quick in
                    if !quick {
                        quickHovered = false
                    }
                }
                .onAppear {
                    gamepad.send(.appeared)
                }
                .onDisappear {
                    gamepad.send(.disappeared)
                }
            }
        }
    }

    /// The quick actions in a column, with the button that shows the whole controller first.
    private struct MacPadQuickBar: View {
        let gamepad: StoreOf<VirtualGamepadFeature>

        var body: some View {
            VStack(spacing: 6) {
                MacPadToolButton(title: .playbackGamepadShowController, symbol: "gamecontroller.fill") {
                    gamepad.send(.presenceToggled(controllerConnected: false))
                }
                Divider()
                    .frame(width: 24)
                ForEach(PadQuickAction.allCases, id: \.self) { action in
                    MacPadToolButton(title: action.title, symbol: action.symbol, text: .playbackPadSticksShort) {
                        gamepad.send(action.press)
                    }
                }
            }
            .padding(8)
            .glassPanel(.medium)
        }
    }

    /// The whole controller on a panel that can be dragged and resized.
    struct MacPadDeck: View {
        static let size = CGSize(width: 752, height: 330)
        private static let scales = [0.8, 1, 1.25]
        @Environment(\.localControlActivity) private var localInput
        private static let restingOpacity = 0.35
        /// Leaves the stream menu's handle at the bottom edge reachable.
        private static let bottomMargin: CGFloat = 76

        let gamepad: StoreOf<VirtualGamepadFeature>
        @AppStorage("nocouch.pad.scale") private var scale = 1.0
        @AppStorage("nocouch.pad.x") private var offsetX = 0.0
        @AppStorage("nocouch.pad.y") private var offsetY = 0.0
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            GeometryReader { geometry in
                let fitted = fittedScale(in: geometry.size)
                let offset = clamped(CGSize(width: offsetX, height: offsetY), scale: fitted, in: geometry.size)
                deck(in: geometry.size, scale: fitted)
                    .frame(width: Self.size.width, height: Self.size.height)
                    .scaleEffect(fitted)
                    .frame(width: Self.size.width * fitted, height: Self.size.height * fitted)
                    .opacity(!localInput.held.isEmpty || gamepad.attention == .awake
                        ? 1
                        : Self.restingOpacity)
                    .animation(reduceMotion
                        ? nil
                        : .easeInOut(duration: 0.3), value: gamepad.attention)
                    .onHover { over in
                        gamepad.send(.pointerOverChanged(over))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, Self.bottomMargin)
                    .offset(offset)
            }
            .onDisappear {
                gamepad.send(.pointerOverChanged(false))
            }
        }

        /// The chosen size, made smaller when the window has no room for it.
        private func fittedScale(in window: CGSize) -> CGFloat {
            min(scale, max(0.4, min(
                (window.width - 24) / Self.size.width, (window.height - Self.bottomMargin - 24) / Self.size.height
            )))
        }

        /// Keeps the whole panel inside the window, wherever it was dragged in a larger one.
        private func clamped(_ offset: CGSize, scale: CGFloat, in window: CGSize) -> CGSize {
            let side = max(0, (window.width - Self.size.width * scale) / 2 - 8)
            let above = max(0, window.height - Self.size.height * scale - Self.bottomMargin - 8)
            return CGSize(
                width: min(side, max(-side, offset.width)),
                height: min(Self.bottomMargin - 8, max(-above, offset.height))
            )
        }

        private func deck(in window: CGSize, scale: CGFloat) -> some View {
            VStack(spacing: 10) {
                toolbar
                shoulders
                HStack(alignment: .center, spacing: 0) {
                    directions
                    Spacer(minLength: 0)
                    stickColumn(.left)
                    Spacer(minLength: 0)
                    middle
                    Spacer(minLength: 0)
                    stickColumn(.right)
                    Spacer(minLength: 0)
                    actions
                }
            }
            .padding(14)
            .background {
                // Under the buttons, so a click that misses one moves the panel instead of reaching the game
                PadPointerSurface(help: nil, handlers: PadPointerHandlers(dragged: { _, travel in
                    let moved = clamped(
                        CGSize(width: offsetX + travel.width, height: offsetY + travel.height),
                        scale: scale, in: window
                    )
                    offsetX = moved.width
                    offsetY = moved.height
                }))
            }
            .background(.black.opacity(0.62), in: .rect(cornerRadius: 28))
            .overlay {
                RoundedRectangle(cornerRadius: 28)
                    .strokeBorder(.white.opacity(0.14))
                    .allowsHitTesting(false)
            }
            .environment(\.colorScheme, .dark)
        }

        private var toolbar: some View {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(.white.opacity(0.4))
                    .allowsHitTesting(false)
                Text(.playbackPadLockHint)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.6))
                    .allowsHitTesting(false)
                Spacer(minLength: 0)
                MacPadToolButton(title: PadQuickAction.bothSticks.title, text: .playbackPadSticksShort) {
                    gamepad.send(PadQuickAction.bothSticks.press)
                }
                MacPadToolButton(title: PadQuickAction.systemHold.title, text: .playbackPadHoldPsShort) {
                    gamepad.send(PadQuickAction.systemHold.press)
                }
                MacPadToolButton(
                    title: .playbackPadReleaseAll, symbol: "lock.open.fill",
                    active: !gamepad.locked.isEmpty || !gamepad.lockedSticks.isEmpty
                ) {
                    gamepad.send(.releasedAll)
                }
                MacPadToolButton(title: .playbackPadResize, symbol: "arrow.up.left.and.arrow.down.right") {
                    let next = Self.scales.firstIndex(of: scale).map { ($0 + 1) % Self.scales.count } ?? 1
                    scale = Self.scales[next]
                }
                MacPadToolButton(title: .playbackGamepadHideController, symbol: "xmark") {
                    gamepad.send(.presenceToggled(controllerConnected: false))
                }
            }
        }

        private var shoulders: some View {
            HStack(spacing: 8) {
                shoulder(.leftTrigger, .playbackGlyphsL2)
                shoulder(.leftShoulder, .playbackGlyphsL1)
                Spacer(minLength: 0)
                MacPadButton(
                    control: .share, symbol: "square.and.arrow.up",
                    outline: Capsule(style: .circular), width: 62, height: 38
                )
                MacPadButton(
                    control: .touchpad, symbol: "hand.tap",
                    outline: .rect(cornerRadius: 12), width: 150, height: 44
                )
                MacPadButton(
                    control: .options, symbol: "line.3.horizontal",
                    outline: Capsule(style: .circular), width: 62, height: 38
                )
                Spacer(minLength: 0)
                shoulder(.rightShoulder, .playbackGlyphsR1)
                shoulder(.rightTrigger, .playbackGlyphsR2)
            }
        }

        private func shoulder(_ control: PlayStationControl, _ text: LocalizedStringResource) -> some View {
            MacPadButton(control: control, text: text, outline: .rect(cornerRadius: 12), width: 84, height: 44)
        }

        private func stickColumn(_ stick: VirtualGamepad.Stick) -> some View {
            VStack(spacing: 8) {
                MacPadStick(stick: stick)
                MacPadButton(
                    control: stick == .left
                        ? .leftStickButton
                        : .rightStickButton,
                    text: stick == .left
                        ? .playbackGlyphsL3
                        : .playbackGlyphsR3,
                    outline: Capsule(style: .circular), width: 92, height: 40
                )
            }
        }

        private var middle: some View {
            MacPadButton(control: .system, symbol: "playstation.logo", outline: .circle, width: 54, height: 54)
        }

        private var directions: some View {
            cluster(
                up: MacPadButton(
                    control: .dpadUp, symbol: "arrowtriangle.up.fill",
                    outline: .rect(cornerRadius: 12), width: 52, height: 52
                ),
                down: MacPadButton(
                    control: .down, symbol: "arrowtriangle.down.fill",
                    outline: .rect(cornerRadius: 12), width: 52, height: 52
                ),
                left: MacPadButton(
                    control: .left, symbol: "arrowtriangle.left.fill",
                    outline: .rect(cornerRadius: 12), width: 52, height: 52
                ),
                right: MacPadButton(
                    control: .right, symbol: "arrowtriangle.right.fill",
                    outline: .rect(cornerRadius: 12), width: 52, height: 52
                )
            )
        }

        private var actions: some View {
            cluster(
                up: MacPadButton(control: .triangle, symbol: "triangle", outline: .circle, width: 54, height: 54),
                down: MacPadButton(control: .cross, symbol: "xmark", outline: .circle, width: 54, height: 54),
                left: MacPadButton(control: .square, symbol: "square", outline: .circle, width: 54, height: 54),
                right: MacPadButton(control: .circle, symbol: "circle", outline: .circle, width: 54, height: 54)
            )
        }

        private func cluster(up: some View, down: some View, left: some View, right: some View) -> some View {
            let reach: CGFloat = 55
            return ZStack {
                up.offset(y: -reach)
                down.offset(y: reach)
                left.offset(x: -reach)
                right.offset(x: reach)
            }
            .frame(width: 168, height: 168)
        }
    }
#endif
