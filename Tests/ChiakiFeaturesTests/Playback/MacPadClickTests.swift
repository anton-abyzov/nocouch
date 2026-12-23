#if os(macOS)
    import AppKit
    import ChiakiModels
    import ChiakiTestSupport
    import ComposableArchitecture
    import SwiftUI
    import Testing
    @testable import ChiakiFeatures

    /// The Mac's on-screen controller in a real window that takes real mouse events.
    @MainActor private struct ClickablePad {
        let link = VirtualGamepadLink()
        let store: StoreOf<VirtualGamepadFeature>
        let window: NSWindow

        init(size: CGSize = CGSize(width: 1280, height: 720)) async {
            let link = link
            var state = VirtualGamepadFeature.State()
            state.presence = .shown
            store = Store(initialState: state) {
                VirtualGamepadFeature()
            } withDependencies: {
                $0.continuousClock = ContinuousClock()
                $0.virtualGamepadLink = link
            }
            var configuration = ControlsConfiguration()
            configuration.presets = [.mac]
            configuration.selectedPresetID = InputPreset.macID
            configuration.keyboardMode = .controller
            window = HeadlessWindow(
                contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered,
                defer: false
            )
            let defaults = UserDefaults(suiteName: "farstick.tests.\(UUID().uuidString)")
            window.contentView = NSHostingView(rootView: ZStack {
                LinearGradient(colors: [.indigo, .black], startPoint: .top, endPoint: .bottom)
                MacPadLayer()
            }
            .environment(\.virtualGamepad, store)
            .environment(\.padKeyHints, PadKeyHints(configuration))
            .defaultAppStorage(defaults ?? .standard)
            .frame(width: size.width, height: size.height))
            window.orderFrontRegardless()
            await settle()
        }

        func settle() async {
            window.contentView?.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(120))
        }

        func part(_ name: String) throws -> PadPointerView {
            func search(_ view: NSView) -> PadPointerView? {
                if let pad = view as? PadPointerView, pad.identifier?.rawValue == name {
                    return pad
                }
                return view.subviews.lazy.compactMap(search).first
            }
            return try #require(window.contentView.flatMap(search), "No \(name) on the controller")
        }

        func event(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
        }

        /// Sends an event through the window, as the system does, to the middle of a part plus an offset.
        func send(_ type: NSEvent.EventType, to name: String, offset: CGPoint = .zero) throws {
            let view = try part(name)
            let middle = CGPoint(x: view.bounds.midX + offset.x, y: view.bounds.midY + offset.y)
            window.sendEvent(try event(type, at: view.convert(middle, to: nil)))
        }
    }

    @Suite(.requiresWindowServer, .serialized) @MainActor struct MacPadClickTests {
        @Test func everyButtonIsClickableAndSendsOnlyItself() async throws {
            let pad = await ClickablePad()
            for control in PlayStationControl.allCases.prefix(18) {
                let view = try pad.part(control.rawValue)
                let down = try pad.event(
                    .leftMouseDown, at: view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
                )
                #expect(PadPointerView.takes(down), "\(control) is covered by another view")
                try pad.send(.leftMouseDown, to: control.rawValue)
                var expected = ControllerState()
                switch control {
                case .leftTrigger:
                    expected.leftTrigger = .max
                case .rightTrigger:
                    expected.rightTrigger = .max
                default:
                    expected.buttons = try #require(control.bit)
                }
                #expect(pad.link.pad == expected, "\(control)")
                try pad.send(.leftMouseUp, to: control.rawValue)
                #expect(pad.link.pad == ControllerState(), "\(control)")
            }
            pad.window.close()
        }

        @Test func rightClicksHoldBothStickClicksDownTogether() async throws {
            let pad = await ClickablePad()
            for name in ["l3", "r3"] {
                try pad.send(.rightMouseDown, to: name)
                try pad.send(.rightMouseUp, to: name)
            }
            let both = try #require(PlayStationControl.leftStickButton.bit)
                | #require(PlayStationControl.rightStickButton.bit)
            #expect(pad.link.pad.buttons == both)
            for name in ["l3", "r3"] {
                try pad.send(.leftMouseDown, to: name)
                try pad.send(.leftMouseUp, to: name)
            }
            #expect(pad.link.pad == ControllerState())
            pad.window.close()
        }

        @Test func aStickFollowsTheDragPastItsEdgeAndReturns() async throws {
            let pad = await ClickablePad()
            try pad.send(.leftMouseDown, to: "leftStick")
            try pad.send(.leftMouseDragged, to: "leftStick", offset: CGPoint(x: 0, y: -300))
            #expect(pad.link.pad.leftY == -.max)
            #expect(pad.link.pad.leftX == 0)
            try pad.send(.leftMouseUp, to: "leftStick", offset: CGPoint(x: 0, y: -300))
            #expect(pad.link.pad == ControllerState())
            pad.window.close()
        }

        @Test func aPressEndsWhenTheControllerIsHiddenUnderIt() async throws {
            let pad = await ClickablePad()
            try pad.send(.leftMouseDown, to: "cross")
            pad.store.send(.presenceToggled(controllerConnected: false))
            await pad.settle()
            #expect(pad.link.pad == ControllerState())
            pad.window.close()
        }

        @Test(arguments: [CGSize(width: 1280, height: 720), CGSize(width: 640, height: 480)])
        func theWholeControllerFitsTheWindow(_ size: CGSize) async throws {
            let pad = await ClickablePad(size: size)
            for name in ["l2", "r2", "up", "circle", "l3", "r3", "leftStick", "rightStick"] {
                let view = try pad.part(name)
                #expect(CGRect(origin: .zero, size: size).contains(view.convert(view.bounds, to: nil)), "\(name)")
            }
            if let folder = ProcessInfo.processInfo.environment["FARSTICK_SHOTS"] {
                try pad.send(.rightMouseDown, to: "l3")
                try pad.send(.rightMouseUp, to: "l3")
                try pad.send(.leftMouseDown, to: "cross")
                await pad.settle()
                let content = try #require(pad.window.contentView)
                try await WindowCapture.of(pad.window, view: content).png()
                    .write(to: URL(fileURLWithPath: folder).appendingPathComponent("pad-\(Int(size.width)).png"))
                try pad.send(.leftMouseUp, to: "cross")
            }
            pad.window.close()
        }
    }
#endif
