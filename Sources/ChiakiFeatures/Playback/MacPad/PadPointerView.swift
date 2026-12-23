#if os(macOS)
    import AppKit
    import SwiftUI

    /// What the pointer does on a part of the on-screen controller, in that part's own coordinates with the
    /// origin at the top.
    struct PadPointerHandlers {
        /// The main button went down.
        var pressed: @MainActor (CGPoint) -> Void = { _ in }

        /// The pointer moved with a button down.
        var dragged: @MainActor (CGPoint, CGSize) -> Void = { _, _ in }

        /// The main button came up, wherever the pointer is by then.
        var released: @MainActor () -> Void = {
        }

        /// The secondary button went down, or the main one with Control held.
        var locked: @MainActor (CGPoint) -> Void = { _ in }

        /// The button that locks came up.
        var lockReleased: @MainActor () -> Void = {
        }
    }

    /// Takes the mouse for a part of the on-screen controller.
    ///
    /// AppKit delivers the end of a press to the view it began on, so a control is always let go, even when
    /// the pointer has left it. The view never takes keyboard focus, so keys keep reaching the stream.
    public final class PadPointerView: NSView {
        private enum Tracking {
            case none
            case pressing
            case locking
        }

        var handlers = PadPointerHandlers()
        private var tracking = Tracking.none

        /// Matches SwiftUI's coordinates.
        override public var isFlipped: Bool {
            true
        }

        /// Keeps the keyboard with the stream.
        override public var acceptsFirstResponder: Bool {
            false
        }

        /// Presses on the click that brings the window forward, so a press is never lost to it.
        override public func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            true
        }

        /// Dragging a control must not move the window.
        override public var mouseDownCanMoveWindow: Bool {
            false
        }

        /// Whether a mouse event lands on the on-screen controller, so a mouse button bound to a control does
        /// not also fire.
        ///
        /// - Parameter event: A mouse event.
        /// - Returns: `true` when the topmost view under the pointer is part of the on-screen controller.
        public static func takes(_ event: NSEvent) -> Bool {
            guard let content = event.window?.contentView else {
                return false
            }
            let point = content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
            return content.hitTest(point) is PadPointerView
        }

        private func location(_ event: NSEvent) -> CGPoint {
            convert(event.locationInWindow, from: nil)
        }

        override public func mouseDown(with event: NSEvent) {
            if event.modifierFlags.contains(.control) {
                tracking = .locking
                handlers.locked(location(event))
            } else {
                tracking = .pressing
                handlers.pressed(location(event))
            }
        }

        override public func mouseDragged(with event: NSEvent) {
            handlers.dragged(location(event), CGSize(width: event.deltaX, height: event.deltaY))
        }

        override public func mouseUp(with event: NSEvent) {
            finish()
        }

        override public func rightMouseDown(with event: NSEvent) {
            guard case .none = tracking else {
                return
            }
            tracking = .locking
            handlers.locked(location(event))
        }

        override public func rightMouseDragged(with event: NSEvent) {
            guard case .locking = tracking else {
                return
            }
            handlers.dragged(location(event), CGSize(width: event.deltaX, height: event.deltaY))
        }

        override public func rightMouseUp(with event: NSEvent) {
            guard case .locking = tracking else {
                return
            }
            finish()
        }

        /// Ends a press whose view goes away before the button comes up.
        override public func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil {
                finish()
            }
            super.viewWillMove(toWindow: newWindow)
        }

        private func finish() {
            let ended = tracking
            tracking = .none
            switch ended {
            case .none:
                break
            case .pressing:
                handlers.released()
            case .locking:
                handlers.lockReleased()
            }
        }
    }

    /// Lays a ``PadPointerView`` over a part of the on-screen controller.
    struct PadPointerSurface: NSViewRepresentable {
        /// The tooltip.
        var help: LocalizedStringResource?

        /// The name of the control, which tests find the view by.
        var name: String?

        /// What the pointer does.
        let handlers: PadPointerHandlers

        func makeNSView(context: Context) -> PadPointerView {
            let view = PadPointerView()
            updateNSView(view, context: context)
            return view
        }

        func updateNSView(_ view: PadPointerView, context: Context) {
            view.handlers = handlers
            view.identifier = name.map { NSUserInterfaceItemIdentifier($0) }
            view.toolTip = help.map { String(localized: $0) }
        }
    }
#endif
