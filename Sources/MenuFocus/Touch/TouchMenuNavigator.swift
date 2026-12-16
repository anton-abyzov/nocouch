#if os(iOS)
    import Foundation
    import PlatformUI
    import SwiftUI
    import UIKit

    /// The iOS focus engine, built on focus stops the views register instead of a responder chain.
    ///
    /// Each control bound with ``SwiftUI/View/menuFocused(_:equals:)`` registers a ``MenuFocusStop``.
    /// Directions that no handler takes deliver an arrow key press to the focused stop's node chain, and
    /// geometric moves pick among the registered stops with ``FocusGeometry``. A touch anywhere switches to
    /// pointer mode and hides the focus until a controller is used again.
    @MainActor
    public final class TouchMenuNavigator: MenuNavigator {
        /// The handlers views register to take part in navigation.
        public let handlers = MenuHandlerStack()

        /// The router that delivers non-navigation commands to views.
        public let commands = MenuCommandRouter()

        /// The router that reports every command performed, navigation included, to views that only watch input.
        public let performed = MenuCommandRouter()

        /// The record of presentations that own input.
        public let inputGate = MenuInputGate()

        /// Whether the user is driving the app with a controller or touch.
        public let inputMode: InputModeCenter

        /// Where a single finger is resting, for pressed control states.
        public let touchPress = TouchPress()

        /// Called when focus must be restored in a window and no remembered control is left.
        public var focusFallback: (PlatformWindow) -> Void = { _ in
        }

        /// Never true on iOS, which has no native menus that track controller input.
        public let isTrackingMenu = false

        /// The focus stops the views registered.
        let focusStops = TouchFocusStops()

        private let policy: MenuInputPolicy
        private let diagnostics: MenuFocusDiagnostics
        private let observers = TouchWindowObservers()
        private var released: MenuFocusStop?

        /// Creates a navigator.
        ///
        /// - Parameters:
        ///   - policy: The app's answers about streams and key bindings.
        ///   - inputMode: The input mode to start in.
        ///   - diagnostics: Where to report focus decisions.
        public init(
            policy: MenuInputPolicy,
            inputMode: InputModeCenter = InputModeCenter(),
            diagnostics: MenuFocusDiagnostics = .silent
        ) {
            self.policy = policy
            self.inputMode = inputMode
            self.diagnostics = diagnostics
        }

        /// The key window of the active scene.
        public var activeWindow: PlatformWindow? {
            WindowFocus.keyWindow
        }

        /// Starts watching touches in every window and, in debug builds, runs a navigation script from the
        /// `CHIAKI_NAVIGATION_SCRIPT` environment variable.
        public func start() {
            observers.start(reportingTo: self)
            #if DEBUG
                TouchNavigationScript(navigator: self, policy: policy, diagnostics: diagnostics).run()
            #endif
        }

        /// Stops watching touches and drops every handler and remembered state.
        public func stop() {
            observers.stop()
            released = nil
            handlers.removeAll()
        }

        /// Records a touch in a window, hiding the controller focus when it switches to pointer mode.
        ///
        /// - Parameter window: The window touched.
        func touched(in window: PlatformWindow?) {
            guard inputMode.pointerAction(), let window else {
                return
            }
            releaseFocus(in: [window])
        }

        /// The enabled, laid out stops of a window.
        ///
        /// - Parameter window: The window, or `nil` for every window.
        /// - Returns: The stops.
        public func stops(in window: UIWindow?) -> [MenuFocusStop] {
            focusStops.stops(in: window)
        }

        /// The focused stop of a window.
        ///
        /// - Parameter window: The window.
        /// - Returns: The stop, if one has focus.
        public func focusedStop(in window: UIWindow?) -> MenuFocusStop? {
            focusStops.focusedStop(in: window)
        }

        /// Starts text entry in the focused stop of a window, showing the software keyboard for it.
        ///
        /// - Parameter window: The window.
        public func beginEditing(in window: UIWindow?) {
            focusedStop(in: window)?.edit(true)
        }

        @discardableResult
        private func focus(_ stop: MenuFocusStop) -> Bool {
            guard stop.enabled else {
                return false
            }
            stop.claim()
            return true
        }

        private func clearFocus(in window: UIWindow?) {
            guard let stop = focusedStop(in: window) else {
                return
            }
            stop.edit(false)
            stop.release()
            focusStops.lost(stop)
        }

        @discardableResult
        private func send(_ key: KeyEquivalent, in window: UIWindow?) -> Bool {
            focusedStop(in: window)?.deliver(key) ?? false
        }

        /// Performs a command in the active window, while the app is active.
        ///
        /// - Parameter command: The controller command.
        public func perform(_ command: MenuCommand) {
            guard UIApplication.shared.applicationState == .active, let window = activeWindow else {
                return
            }
            perform(command, in: window)
        }

        /// Performs a command in a window.
        ///
        /// - Parameters:
        ///   - command: The controller command.
        ///   - window: The window to perform it in.
        public func perform(_ command: MenuCommand, in window: PlatformWindow) {
            performed.send(command, to: window)
            if command.isNavigation {
                scheduleFocusReveal(in: window)
            }
            if !command.isNavigation {
                commands.send(command, to: window)
            } else if let direction = command.direction {
                move(direction, in: window)
            } else if command == .confirm {
                confirm(in: window)
            } else if !handlers.back(in: window), !send(.escape, in: window), !inputGate.isPrompting {
                // Back first ends typing in a field, as the keyboard's own dismissal does, and cancels the screen next
                if let stop = focusedStop(in: window), stop.isEditing() {
                    stop.edit(false)
                } else {
                    _ = performCancelShortcut(in: window)
                }
            }
        }

        /// Runs the Escape key command of the topmost screen, which SwiftUI makes from a button's
        /// `keyboardShortcut(.cancelAction)`, so a controller's Back cancels a screen that offers no Back handler
        /// of its own, as Escape does on a keyboard.
        ///
        /// - Parameter window: The window whose topmost screen is searched.
        /// - Returns: Whether a cancel command ran.
        /// Whether the responder UIKit picked for a controller's key command acts for that controller, not for a
        /// parent screen further up the responder chain, which would run the command against a screen underneath.
        ///
        /// - Parameters:
        ///   - target: The responder.
        ///   - controller: The controller whose key command it is.
        /// - Returns: Whether the target is the controller, a view in its view, or a helper of its own, such as
        ///   SwiftUI's shortcut bridge.
        private static func belongs(_ target: Any, to controller: UIViewController) -> Bool {
            switch target {
            case let other as UIViewController:
                other === controller
            case let view as UIView:
                controller.viewIfLoaded.map(view.isDescendant(of:)) ?? false
            default:
                true
            }
        }

        private func performCancelShortcut(in window: UIWindow) -> Bool {
            guard var screen = window.rootViewController else {
                return false
            }
            while let presented = screen.presentedViewController {
                // Back during a dismissal goes nowhere, so a quick second press does not close what is underneath
                guard !presented.isBeingDismissed else {
                    return false
                }
                screen = presented
            }
            // SwiftUI keeps a screen's shortcuts on its hosting controller, which may be a child of the screen
            var controllers = [screen]
            while !controllers.isEmpty {
                let controller = controllers.removeFirst()
                // The command goes to the responder UIKit finds can perform it, as a key press would
                let escape = controller.keyCommands?.first { $0.input == UIKeyCommand.inputEscape }
                if let escape, let action = escape.action,
                   let target = controller.viewIfLoaded?.target(forAction: action, withSender: escape),
                   Self.belongs(target, to: controller) {
                    return UIApplication.shared.sendAction(action, to: target, from: escape, for: nil)
                }
                controllers.append(contentsOf: controller.children)
            }
            return false
        }

        private func move(_ direction: MenuMoveDirection, in window: PlatformWindow) {
            if performFocusMove(direction, in: window) {
                return
            }
            guard hasControlFocus(in: window) else {
                _ = restoreFocus(in: window)
                return
            }
            send(direction.key, in: window)
        }

        private func confirm(in window: PlatformWindow) {
            if handlers.activateModal(in: window) {
                diagnostics.log("Confirm: taken by a modal")
                return
            }
            if handlers.activate(in: window) {
                diagnostics.log("Confirm: taken by the screen")
                return
            }
            guard let stop = focusedStop(in: window) else {
                diagnostics.log("Confirm: nothing has focus")
                return
            }
            let owner = switch stop.window {
            case .none:
                "no window"
            case .some(let held) where held === window:
                "this window"
            case .some:
                "another window"
            }
            let place = "\(stop.frame.integral), \(owner)"
            if stop.isEditing() {
                diagnostics.log("Confirm: ends text entry at \(place)")
                send(.return, in: window)
                return
            }
            if send(.space, in: window) {
                diagnostics.log("Confirm: pressed the control at \(place)")
                return
            }
            if !handlers.activateText(in: window) {
                diagnostics.log("Confirm: no handler at \(place), starts text entry")
                stop.edit(true)
            }
        }

        /// Asks the registered focus move handlers about a direction.
        ///
        /// - Parameters:
        ///   - direction: The direction pressed.
        ///   - window: The window it belongs to.
        /// - Returns: Whether a handler moved focus.
        public func performFocusMove(_ direction: MenuMoveDirection, in window: PlatformWindow) -> Bool {
            handlers.performFocusMove(direction, in: window)
        }

        /// Moves focus to the next or previous stop in reading order, wrapping at the ends.
        ///
        /// - Parameters:
        ///   - backward: Whether to move to the previous stop.
        ///   - window: The window to move focus in.
        public func move(backward: Bool, in window: PlatformWindow) {
            if let target = focusStops.sequential(backward: backward, in: window) {
                focus(target)
            }
        }

        /// Moves focus to the nearest stop in a direction.
        ///
        /// - Parameters:
        ///   - direction: The direction pressed.
        ///   - window: The window to move focus in.
        ///   - belowGlobalY: Only stops below this global y position count, when given.
        ///   - allowUnaligned: Whether a vertical move may reach stops out of line with the focused one.
        ///   - horizontalWeight: How much sideways distance counts against a vertical move.
        /// - Returns: Whether focus moved.
        @discardableResult
        public func moveGeometric(
            _ direction: MenuMoveDirection,
            in window: PlatformWindow,
            belowGlobalY: CGFloat? = nil,
            allowUnaligned: Bool = false,
            horizontalWeight: CGFloat = 0.1
        ) -> Bool {
            let geometry = focusStops.geometry
            let target = focusStops.geometric(
                direction,
                in: window,
                reach: allowUnaligned
                    ? .unaligned
                    : .aligned,
                horizontalWeight: horizontalWeight
            ) { frame in
                belowGlobalY.map { geometry.isBelow(frame, limit: $0) } ?? true
            }
            return target.map(focus) ?? false
        }

        /// Whether a control-sized stop has focus in a window.
        ///
        /// - Parameter window: The window to check.
        /// - Returns: `true` when the focused stop is smaller than a container.
        public func hasControlFocus(in window: PlatformWindow) -> Bool {
            guard let stop = focusedStop(in: window) else {
                return false
            }
            return stop.frame.height < FocusGeometry.maximumStopHeight
        }

        /// The focused stop's frame.
        ///
        /// - Parameter window: The window to check.
        /// - Returns: The frame in global coordinates, if a stop has focus.
        public func focusFrame(in window: PlatformWindow) -> CGRect? {
            focusedStop(in: window)?.frame
        }

        /// Moves focus to the first stop unless a control already has it.
        ///
        /// - Parameter window: The window to check.
        public func ensureControlFocused(in window: PlatformWindow) {
            if let frame = focusFrame(in: window), frame.height < 120 {
                return
            }
            move(backward: false, in: window)
        }

        /// Focuses the first control below a global y position in reading order.
        ///
        /// - Parameters:
        ///   - globalY: The y position in global coordinates.
        ///   - window: The window to move focus in.
        public func focusEntry(belowGlobalY globalY: CGFloat, in window: PlatformWindow) {
            if let entry = focusStops.entry(belowGlobalY: globalY, in: window) {
                focus(entry)
            }
        }

        /// Moves focus to the nearest stop in a direction among the stops inside a region, such as one pane of a
        /// split layout, so the move never leaves it.
        ///
        /// - Parameters:
        ///   - direction: The direction pressed.
        ///   - window: The window to move focus in.
        ///   - region: The global rectangle the target's centre must lie in.
        ///   - reach: How far a vertical move may reach beyond the stops in line with the focused one.
        /// - Returns: Whether focus moved.
        @discardableResult
        public func moveGeometric(
            _ direction: MenuMoveDirection,
            in window: PlatformWindow,
            within region: CGRect,
            reach: FocusGeometry.Reach = .aligned
        ) -> Bool {
            let target = focusStops
                .geometric(direction, in: window, reach: reach, horizontalWeight: 0.1) { frame in
                    region.contains(CGPoint(x: frame.midX, y: frame.midY))
                }
            return target.map(focus) ?? false
        }

        /// Moves focus to the nearest stop in a direction among the stops a filter accepts, such as those below a
        /// header and not the header's own buttons.
        ///
        /// - Parameters:
        ///   - direction: The direction pressed.
        ///   - window: The window to move focus in.
        ///   - reach: How far a vertical move may reach beyond the stops in line with the focused one.
        ///   - accepts: Whether a stop's global frame may be chosen.
        /// - Returns: Whether focus moved.
        @discardableResult
        public func moveGeometric(
            _ direction: MenuMoveDirection,
            in window: PlatformWindow,
            reach: FocusGeometry.Reach,
            accepts: (CGRect) -> Bool
        ) -> Bool {
            let target = focusStops.geometric(
                direction,
                in: window,
                reach: reach,
                horizontalWeight: 0.1,
                accepts: accepts
            )
            return target.map(focus) ?? false
        }

        /// Focuses the first control-sized stop, in reading order, inside a region of the window, such as one
        /// pane of a split layout.
        ///
        /// - Parameters:
        ///   - region: The global rectangle the stop's centre must lie in.
        ///   - window: The window to move focus in.
        /// - Returns: Whether a stop took focus.
        @discardableResult
        public func focusEntry(within region: CGRect, in window: PlatformWindow) -> Bool {
            focusStops.entry(within: region, in: window).map(focus) ?? false
        }

        /// Focuses the stop nearest to a rectangle.
        ///
        /// - Parameters:
        ///   - target: The global rectangle focus should land near.
        ///   - window: The window to move focus in.
        /// - Returns: Whether a stop took focus.
        @discardableResult
        public func focusNearest(to target: CGRect, in window: PlatformWindow) -> Bool {
            focusStops.nearest(to: target, in: window).map(focus) ?? false
        }

        /// Whether the focused stop is in text entry.
        ///
        /// - Parameter window: The window to check.
        /// - Returns: `true` while the user is typing into the focused field.
        public func isEditingText(in window: PlatformWindow) -> Bool {
            focusedStop(in: window)?.isEditing() ?? false
        }

        /// Scrolls the focused stop into view now and again after the focus change settles.
        ///
        /// - Parameter window: The window whose focus to reveal.
        public func scheduleFocusReveal(in window: PlatformWindow) {
            Task { @MainActor in
                await Task.yield()
                reveal(in: window)
                try? await Task.sleep(for: .milliseconds(140))
                reveal(in: window)
            }
        }

        private func reveal(in window: PlatformWindow) {
            let others = stops(in: window).filter { stop in
                stop.enabled && FocusGeometry.isStopSized(stop.frame)
            }
            TouchScrollReveal.reveal(focusFrame(in: window), in: window, others: others.map(\.frame))
        }

        /// Hides the controller focus because the user touched the screen, remembering the focused stop.
        ///
        /// - Parameter windows: The windows to release.
        public func releaseFocus(in windows: [PlatformWindow]) {
            for window in windows {
                guard let stop = focusedStop(in: window), !stop.isEditing() else {
                    continue
                }
                released = stop
                clearFocus(in: window)
            }
        }

        /// Shows the controller focus again: the released stop, or the first sensible one.
        ///
        /// - Parameter window: The window to restore focus in.
        /// - Returns: `false` when the window hosts a stream and focus stays with the game.
        @discardableResult
        public func restoreFocus(in window: PlatformWindow) -> Bool {
            inputMode.controllerInput()
            guard !hasControlFocus(in: window) else {
                scheduleFocusReveal(in: window)
                return true
            }
            if let stop = released, stops(in: window).contains(where: { $0 === stop }) {
                released = nil
                focus(stop)
                scheduleFocusReveal(in: window)
                return true
            }
            if policy.hostsStream(window) {
                return false
            }
            focusFallback(window)
            Task { @MainActor in
                await Task.yield()
                if !hasControlFocus(in: window) {
                    move(backward: false, in: window)
                }
                scheduleFocusReveal(in: window)
            }
            return true
        }

        /// Whether the focused stop is in text entry.
        ///
        /// - Parameter window: The window to check.
        /// - Returns: `true` while the user is typing.
        public func acceptsTextInput(in window: PlatformWindow) -> Bool {
            isEditingText(in: window)
        }

        /// Whether any stop has focus, which can open the on-screen keyboard.
        ///
        /// - Parameter window: The window to check.
        /// - Returns: `true` when a stop has focus.
        public func focusAcceptsControllerKeyboard(in window: PlatformWindow) -> Bool {
            focusedStop(in: window) != nil
        }

        /// The focused stop.
        ///
        /// - Parameter window: The window to check.
        /// - Returns: The stop, if one has focus.
        public func focusOrigin(in window: PlatformWindow) -> FocusOrigin? {
            focusedStop(in: window)
        }

        /// The focused stop.
        ///
        /// - Parameter window: The window to check.
        /// - Returns: The stop, if one has focus.
        public func editingFocusOrigin(in window: PlatformWindow) -> FocusOrigin? {
            focusedStop(in: window)
        }

        /// Returns focus to a remembered stop if it is still registered.
        ///
        /// - Parameters:
        ///   - origin: The stop to focus.
        ///   - window: The window it is in.
        ///   - advance: Whether to move to the next stop afterwards.
        public func restoreFocus(to origin: FocusOrigin, in window: PlatformWindow, advance: Bool) async {
            guard WindowFocus(window).isOnScreen, stops(in: window).contains(where: { $0 === origin }) else {
                return
            }
            focus(origin)
            if advance {
                try? await Task.sleep(for: .milliseconds(60))
                move(backward: false, in: window)
            }
        }

        /// Removes focus from every stop in a window and ends text entry.
        ///
        /// - Parameter window: The window to clear.
        public func resignFocus(in window: PlatformWindow) {
            clearFocus(in: window)
            window.endEditing(true)
        }

        /// Removes focus in the key window without animating, ending text entry.
        public func endEditing() {
            guard let window = activeWindow else {
                return
            }
            UIView.performWithoutAnimation {
                resignFocus(in: window)
            }
        }
    }

    /// The focus stops the views of an iOS app registered, the stop that has focus in each window, and the
    /// stops focus moves to.
    ///
    /// Moves pick among the enabled, laid out stops of a window with ``FocusGeometry/touch``.
    @MainActor
    final class TouchFocusStops {
        /// Every registered stop, in registration order.
        private(set) var registered = [MenuFocusStop]()

        /// The geometry moves are measured in.
        let geometry = FocusGeometry.touch
        private var focused = [ObjectIdentifier?: MenuFocusStop]()

        /// Registers a focus stop.
        ///
        /// - Parameter stop: The stop.
        func register(_ stop: MenuFocusStop) {
            guard !registered.contains(where: { $0 === stop }) else {
                return
            }
            registered.append(stop)
        }

        /// Removes a focus stop.
        ///
        /// - Parameter stop: The stop.
        func unregister(_ stop: MenuFocusStop) {
            registered.removeAll { $0 === stop }
            lost(stop)
        }

        /// Records that a stop took focus, unfocusing the previous stop in its window.
        ///
        /// - Parameter stop: The stop.
        func gained(_ stop: MenuFocusStop) {
            let window = stop.window.map(ObjectIdentifier.init)
            // Any other stop holding focus in the same window, including one filed under no window because it
            // took focus before its window was known, so only one stop answers for each window
            let others = focused.filter { key, held in
                held !== stop && (key == window || (stop.window != nil && held.window === stop.window))
            }
            for key in others.keys {
                focused[key] = nil
            }
            focused[window] = stop
            for previous in others.values {
                previous.edit(false)
                previous.release()
            }
        }

        /// Records that a stop lost focus.
        ///
        /// - Parameter stop: The stop.
        func lost(_ stop: MenuFocusStop) {
            for (window, current) in focused where current === stop {
                focused[window] = nil
            }
        }

        /// The enabled, laid out stops of a window.
        ///
        /// - Parameter window: The window, or `nil` for every window.
        /// - Returns: The stops.
        func stops(in window: UIWindow?) -> [MenuFocusStop] {
            registered.filter { stop in
                stop.enabled && !stop.frame
                    .isEmpty && (stop.window == nil || window == nil || stop.window === window)
            }
        }

        /// The focused stop of a window.
        ///
        /// - Parameter window: The window.
        /// - Returns: The stop, if one has focus.
        func focusedStop(in window: UIWindow?) -> MenuFocusStop? {
            forgetDeparted()
            // By the window the stop is in now: a stop can take focus before its window is known, as when the
            // library comes back after a stream, and is then filed under no window
            if let window, let stop = focused.values.first(where: { $0.window === window }) {
                return stop
            }
            if let stop = focused[window.map(ObjectIdentifier.init)] {
                return stop
            }
            return focused.values.first { stop in
                stop.window == nil || window == nil
            }
        }

        /// Forgets focus held in a window that has gone, such as a stream's: its stops never disappear
        /// normally, and one left behind would otherwise answer for a window that has no focused stop of
        /// its own.
        private func forgetDeparted() {
            for (window, stop) in focused where window != nil && stop.window == nil {
                focused[window] = nil
            }
        }

        /// The next or previous stop in reading order, wrapping at the ends.
        ///
        /// - Parameters:
        ///   - backward: Whether to take the previous stop.
        ///   - window: The window.
        /// - Returns: The stop, or `nil` when there is no other stop.
        func sequential(backward: Bool, in window: UIWindow) -> MenuFocusStop? {
            let current = focusedStop(in: window)
            let candidates = stops(in: window).filter { stop in
                stop !== current
            }
            let index = geometry.sequentialTarget(
                after: current?.frame,
                among: candidates.map(\.frame),
                backward: backward
            )
            return index.map { candidates[$0] }
        }

        /// The nearest stop in a direction from the focused stop.
        ///
        /// - Parameters:
        ///   - direction: The direction pressed.
        ///   - window: The window.
        ///   - reach: How far a vertical move may reach beyond the stops in line with the focused one.
        ///   - horizontalWeight: How much sideways distance counts against a vertical move.
        ///   - accepts: Whether a stop's global frame may be chosen, such as lying below the header or in a pane.
        /// - Returns: The stop, or `nil` when nothing has focus or no stop lies that way.
        func geometric(
            _ direction: MenuMoveDirection,
            in window: UIWindow,
            reach: FocusGeometry.Reach,
            horizontalWeight: CGFloat,
            accepts: (CGRect) -> Bool
        ) -> MenuFocusStop? {
            guard let current = focusedStop(in: window) else {
                return nil
            }
            let origin = current.frame
            let candidates = stops(in: window).filter { stop in
                stop !== current
                    && FocusGeometry.isStopSized(stop.frame)
                    && !FocusGeometry.isSameControl(stop.frame, origin)
                    && accepts(stop.frame)
            }
            let index = geometry.target(
                toward: direction,
                from: origin,
                among: candidates.map(\.frame),
                reach: reach,
                horizontalWeight: horizontalWeight
            )
            return index.map { candidates[$0] }
        }

        /// The first control-sized stop below a global y position in reading order.
        ///
        /// - Parameters:
        ///   - globalY: The y position in global coordinates.
        ///   - window: The window.
        /// - Returns: The stop, or `nil` when none lies below.
        func entry(belowGlobalY globalY: CGFloat, in window: UIWindow) -> MenuFocusStop? {
            stops(in: window)
                .filter { stop in
                    stop.frame.height < 120 && geometry.isBelow(stop.frame, limit: globalY)
                }
                .min { first, second in
                    geometry.precedes(first.frame, second.frame)
                }
        }

        /// The first control-sized stop, in reading order, whose centre lies inside a region.
        ///
        /// - Parameters:
        ///   - region: The global rectangle.
        ///   - window: The window.
        /// - Returns: The stop, or `nil` when none lies inside.
        func entry(within region: CGRect, in window: UIWindow) -> MenuFocusStop? {
            stops(in: window)
                .filter { stop in
                    FocusGeometry.isStopSized(stop.frame)
                        && region.contains(CGPoint(x: stop.frame.midX, y: stop.frame.midY))
                }
                .min { first, second in
                    geometry.precedes(first.frame, second.frame)
                }
        }

        /// The stop nearest to a rectangle.
        ///
        /// - Parameters:
        ///   - target: The global rectangle focus should land near.
        ///   - window: The window.
        /// - Returns: The stop, or `nil` when the window has none.
        func nearest(to target: CGRect, in window: UIWindow) -> MenuFocusStop? {
            let candidates = stops(in: window).filter { stop in
                FocusGeometry.isStopSized(stop.frame)
            }
            return FocusGeometry.nearest(to: target, among: candidates.map(\.frame)).map { candidates[$0] }
        }
    }

    /// Scrolls the innermost scroll view holding the focused stop, and the scroll views enclosing it, so the stop
    /// is not cut off.
    ///
    /// Only scroll views that can scroll, hold the stop in their content, are not text views and do not manage
    /// their own focus scrolling (``SelfManagedFocusScrolling``) are moved. The stop is kept
    /// ``FocusGeometry/revealMargin`` points from the edge, and the scroll animates unless Reduce Motion is on.
    /// When no other stop in a scroll view lies above the focused one, the reveal reaches the top of its content,
    /// and likewise the bottom, so titles and cards that take no focus above the first stop or below the last are
    /// shown too.
    @MainActor
    enum TouchScrollReveal {
        /// Reveals a focused stop's frame in a window.
        ///
        /// - Parameters:
        ///   - frame: The focused stop's frame in global coordinates, or `nil` when nothing has focus.
        ///   - window: The window.
        ///   - others: The global frames of the window's stops, which may include the focused one.
        static func reveal(_ frame: CGRect?, in window: UIWindow, others: [CGRect] = []) {
            guard let frame, frame.height < window.bounds.height else {
                return
            }
            var candidates = [(scrollView: UIScrollView, depth: Int)]()
            collectScrollViews(in: window, depth: 0, containing: frame, into: &candidates)
            // The innermost scroll view holding the stop, then only the scroll views that enclose it, so a stop in
            // a shelf below the fold is brought into view on both axes while a scroll view elsewhere, such as the
            // library behind Settings, is left alone; every target is worked out before any scroll moves the stop
            let chain = revealChain(among: candidates.map(\.scrollView), depths: candidates.map(\.depth),
                                    toward: frame, in: window)
            let margin = FocusGeometry.revealMargin
            let targets = chain.map { scrollView in
                let target = scrollView.convert(frame, from: nil).insetBy(dx: -margin, dy: -margin)
                return (scrollView, reachingEnds(target, of: frame, in: scrollView, others: others))
            }
            for (scrollView, target) in targets {
                scrollView.scrollRectToVisible(target, animated: !UIAccessibility.isReduceMotionEnabled)
            }
        }

        /// A reveal target stretched to the top of a scroll view's content when no other stop in it lies above the
        /// stop, and to the bottom when none lies below, as far as the stretched target still fits the visible area.
        ///
        /// - Parameters:
        ///   - target: The stop's frame with its margin, in the scroll view's coordinates.
        ///   - frame: The stop's frame in global coordinates.
        ///   - scrollView: The scroll view.
        ///   - others: The global frames of the window's stops.
        /// - Returns: The target to reveal.
        private static func reachingEnds(
            _ target: CGRect,
            of frame: CGRect,
            in scrollView: UIScrollView,
            others: [CGRect]
        ) -> CGRect {
            let inside = others.filter { other in
                other != frame && holds(other, in: scrollView) && isScrolled(other, in: scrollView)
            }
            let inset = scrollView.adjustedContentInset
            let visibleHeight = scrollView.bounds.height - inset.top - inset.bottom
            guard scrollView.contentSize.height > visibleHeight else {
                // A scroll view that only scrolls sideways, such as a shelf, has no top or bottom to reach
                return target
            }
            var result = target
            if !inside.contains(where: { $0.maxY <= frame.minY }) {
                let top = target.union(CGRect(x: target.minX, y: 0, width: target.width, height: 0))
                if top.height <= visibleHeight {
                    result = result.union(top)
                }
            }
            if !inside.contains(where: { $0.minY >= frame.maxY }) {
                let end = max(scrollView.contentSize.height, target.maxY)
                let bottom = target.union(CGRect(x: target.minX, y: end, width: target.width, height: 0))
                if bottom.height <= visibleHeight, result.union(bottom).height <= visibleHeight {
                    result = result.union(bottom)
                }
            }
            return result
        }

        /// Whether a stop scrolls with a scroll view rather than standing beside it, such as a header above a page
        /// or a toolbar below it, whose frame can fall within the content scrolled out of sight.
        ///
        /// - Parameters:
        ///   - frame: The stop's frame in global coordinates.
        ///   - scrollView: The scroll view.
        /// - Returns: `true` when the stop shows in the scroll view, is scrolled off screen, or a touch at its
        ///   centre lands in the scroll view.
        private static func isScrolled(_ frame: CGRect, in scrollView: UIScrollView) -> Bool {
            guard let window = scrollView.window else {
                return false
            }
            // The area the content shows in, without the insets a bar the scroll view runs under covers
            let visible = scrollView.convert(
                scrollView.bounds.inset(by: scrollView.adjustedContentInset),
                to: nil
            )
            let center = CGPoint(x: frame.midX, y: frame.midY)
            if visible.intersects(frame) || !window.bounds.contains(center) {
                return true
            }
            return window.hitTest(center, with: nil)?.isDescendant(of: scrollView) ?? false
        }

        /// The scroll views to move, innermost first: the deepest one inside the tree that is in front where the
        /// stop shows, and the scroll views enclosing it. When no tree can be told in front, every scroll view
        /// holding the stop moves, as one alone could be the wrong one.
        ///
        /// - Parameters:
        ///   - scrollViews: The scroll views holding the stop.
        ///   - depths: Each one's depth in the window.
        ///   - frame: The stop's frame in global coordinates.
        ///   - window: The window.
        /// - Returns: The scroll views, innermost first.
        private static func revealChain(
            among scrollViews: [UIScrollView],
            depths: [Int],
            toward frame: CGRect,
            in window: UIWindow
        ) -> [UIScrollView] {
            let byDepth = zip(scrollViews, depths).sorted { $0.1 > $1.1 }.map(\.0)
            // Only the outermost scroll views are tested, so an overlay at a nested shelf's edge cannot rule it out
            let outermost = scrollViews.filter { scrollView in
                !scrollViews.contains { $0 !== scrollView && scrollView.isDescendant(of: $0) }
            }
            let inFront = outermost.filter { isInFront($0, toward: frame, in: window) }
            guard let innermost = byDepth.first(where: { scrollView in
                inFront.contains { scrollView.isDescendant(of: $0) }
            }) else {
                return byDepth
            }
            return byDepth.filter { innermost.isDescendant(of: $0) }
        }

        /// Whether a scroll view is the one in front where the stop shows or will show, so a scroll view covered
        /// by another, such as the library behind the Settings panel, is not taken for the stop's own.
        ///
        /// - Parameters:
        ///   - scrollView: The scroll view.
        ///   - frame: The stop's frame in global coordinates.
        ///   - window: The window.
        /// - Returns: `true` when a touch at the stop's centre, brought inside the scroll view's visible area,
        ///   lands in the scroll view.
        private static func isInFront(_ scrollView: UIScrollView, toward frame: CGRect,
                                      in window: UIWindow) -> Bool {
            let visible = scrollView.convert(
                scrollView.bounds.inset(by: scrollView.adjustedContentInset),
                to: nil
            )
            .intersection(window.bounds)
            .insetBy(dx: 1, dy: 1)
            guard !visible.isNull, !visible.isEmpty else {
                return false
            }
            let point = CGPoint(
                x: min(max(frame.midX, visible.minX), visible.maxX),
                y: min(max(frame.midY, visible.minY), visible.maxY)
            )
            return window.hitTest(point, with: nil)?.isDescendant(of: scrollView) ?? false
        }

        private static func collectScrollViews(
            in view: UIView,
            depth: Int,
            containing frame: CGRect,
            into candidates: inout [(scrollView: UIScrollView, depth: Int)]
        ) {
            for subview in view.subviews where !subview.isHidden {
                if let scrollView = subview as? UIScrollView,
                   scrollView.isScrollEnabled,
                   holds(frame, in: scrollView),
                   !scrollView.subviews.contains(where: { $0 is SelfManagedFocusScrolling.Marker }),
                   !(scrollView is UITextView) {
                    candidates.append((scrollView, depth))
                }
                collectScrollViews(in: subview, depth: depth + 1, containing: frame, into: &candidates)
            }
        }

        /// Whether a stop lies in a scroll view's content, visible or scrolled out of sight. Testing only the
        /// visible area would miss a stop that focus moved to entirely off screen, which most needs revealing.
        ///
        /// - Parameters:
        ///   - frame: The stop's frame in global coordinates.
        ///   - scrollView: The scroll view.
        /// - Returns: `true` when the stop is inside the scroll view's content.
        private static func holds(_ frame: CGRect, in scrollView: UIScrollView) -> Bool {
            // On screen, the scroll view must cover the stop across the axis it cannot scroll along, which rules
            // out unrelated scroll views elsewhere on screen whose content happens to extend under the stop
            let visible = scrollView.convert(scrollView.bounds, to: nil)
            let inset = scrollView.adjustedContentInset
            let scrollsVertically = scrollView.contentSize.height + inset.top + inset.bottom
                > scrollView.bounds.height
            let scrollsHorizontally = scrollView.contentSize.width + inset.left + inset.right
                > scrollView.bounds.width
            guard scrollsVertically || scrollsHorizontally else {
                return false
            }
            if !scrollsHorizontally, min(visible.maxX, frame.maxX) - max(visible.minX, frame.minX) <= 0 {
                return false
            }
            if !scrollsVertically, min(visible.maxY, frame.maxY) - max(visible.minY, frame.minY) <= 0 {
                return false
            }
            let local = scrollView.convert(frame, from: nil)
            let content = CGRect(
                x: -inset.left,
                y: -inset.top,
                width: max(scrollView.contentSize.width, scrollView.bounds.width) + inset.left + inset.right,
                height: max(scrollView.contentSize.height, scrollView.bounds.height)
                    + inset.top + inset.bottom
            )
            return content.intersects(local)
        }
    }

    #if DEBUG
        /// Drives the touch navigator from the `CHIAKI_NAVIGATION_SCRIPT` environment variable in debug builds.
        ///
        /// The script is a comma-separated list of steps, one a second: a controller command (`up`, `confirm`,
        /// `back` and the like), `dump` to log every stop, `edit` to start text entry in the focused stop,
        /// `type:` followed by text to insert, or any other step the app's policy performs. After each command the
        /// focused frame is logged.
        @MainActor
        struct TouchNavigationScript {
            /// The navigator the script drives.
            unowned let navigator: TouchMenuNavigator

            /// The app's answers about steps the navigator does not know.
            let policy: MenuInputPolicy

            /// Where to log the focus after each step.
            let diagnostics: MenuFocusDiagnostics

            /// Runs the script in the environment, if there is one.
            func run() {
                guard let script = ProcessInfo.processInfo.environment["CHIAKI_NAVIGATION_SCRIPT"] else {
                    return
                }
                let commands: [String: MenuCommand] = [
                    "up": .up, "down": .down, "left": .left, "right": .right, "confirm": .confirm,
                    "back": .back, "alternate": .alternate, "previous": .previous, "next": .next,
                    "toolbar": .focusToolbar, "settings": .settings
                ]
                Task { @MainActor in
                    for step in script.split(separator: ",").map(String.init) {
                        try? await Task.sleep(for: .seconds(1))
                        guard runStep(step, commands: commands) else {
                            continue
                        }
                        try? await Task.sleep(for: .milliseconds(300))
                        let window = navigator.activeWindow
                        let frame = window.flatMap(navigator.focusFrame(
                            in:
                        )).map { "\($0.integral)" } ?? "none"
                        diagnostics
                            .log(
                                "Script \(step): focus \(frame) of \(navigator.stops(in: window).count) stops"
                            )
                    }
                }
            }

            private func runStep(_ step: String, commands: [String: MenuCommand]) -> Bool {
                if step == "dump" {
                    let lines = navigator.focusStops.registered.map { stop in
                        "\(stop.frame.integral) \(stop.enabled)"
                    }
                    diagnostics.log("Stops " + lines.joined(separator: " | "))
                    return false
                }
                if step == "edit" {
                    navigator.focusedStop(in: navigator.activeWindow)?.edit(true)
                    return false
                }
                if step.hasPrefix("type:") {
                    ScriptedTextEntry.insert(String(step.dropFirst(5)))
                    return false
                }
                guard let command = commands[step] else {
                    _ = policy.performScriptStep(step)
                    return false
                }
                navigator.inputMode.controllerInput()
                navigator.perform(command)
                return true
            }
        }
    #endif

    #if DEBUG
        /// Types text into whichever responder has focus, for debug navigation scripts.
        @MainActor
        final class ScriptedTextEntry: NSObject {
            private static weak var responder: UIResponder?

            /// Inserts text into the first responder.
            ///
            /// - Parameter text: The text to type.
            static func insert(_ text: String) {
                responder = nil
                UIApplication.shared.sendAction(
                    #selector(UIResponder.chiakiCaptureResponder(_:)),
                    to: nil,
                    from: nil,
                    for: nil
                )
                (responder as? UIKeyInput)?.insertText(text)
            }

            /// Records the responder that answered the capture action.
            ///
            /// - Parameter found: The first responder.
            static func note(_ found: UIResponder) {
                responder = found
            }
        }

        extension UIResponder {
            /// Answers the capture action sent by ``ScriptedTextEntry`` so the first responder can be found.
            ///
            /// - Parameter sender: The action's sender.
            @objc func chiakiCaptureResponder(_ sender: Any?) {
                ScriptedTextEntry.note(self)
            }
        }
    #endif
#endif
