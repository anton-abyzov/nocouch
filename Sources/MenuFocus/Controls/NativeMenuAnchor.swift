import DesignSystem
import PlatformUI
import SwiftUI

/// Opens a list of choices from a view so a controller can pick one.
///
/// Attach it to a view with ``SwiftUICore/View/nativeMenuAnchor(_:)``. On macOS the choices open as a native menu
/// with the current choice marked and positioned under the pointer; on iOS they open as an ``AppChoiceList``
/// over the screen, which a controller walks, and focus comes back to the view when it closes.
@MainActor
public final class NativeMenuAnchorReference {
    fileprivate weak var view: PlatformView?
    #if os(iOS)
        /// The focus engine of the view's screen, which the list's controller focus joins.
        fileprivate weak var navigator: PlatformMenuNavigator?
        /// The list open on screen, from any dropdown, so a second press cannot open another over it.
        private static weak var openList: UIViewController?
        /// Closes this dropdown's list without a choice, while it is open.
        fileprivate var closeList: (() -> Void)?
    #endif

    /// Creates a reference that is not yet attached to a view.
    public init() {}

    #if os(macOS)
        /// Opens the choices as a native menu at the attached view.
        ///
        /// - Parameters:
        ///   - titles: The choice titles, in order.
        ///   - selected: The index of the current choice, which is marked and positioned under the pointer.
        ///   - select: Called with the index of the chosen item.
        /// - Returns: `false` when the view is not in a window or is hidden, so nothing opened.
        @discardableResult
        public func presentMenu(titles: [String], selected: Int?, select: @escaping (Int) -> Void) -> Bool {
            guard let view, view.window != nil, !view.isHiddenOrHasHiddenAncestor else {
                return false
            }
            let menu = NSMenu()
            menu.autoenablesItems = false
            let target = NativeMenuAnchorTarget(select: select)
            for (index, title) in titles.enumerated() {
                let item = NSMenuItem(
                    title: title,
                    action: #selector(NativeMenuAnchorTarget.choose(_:)),
                    keyEquivalent: ""
                )
                item.target = target
                item.tag = index
                item.state = index == selected
                    ? .on
                    : .off
                menu.addItem(item)
            }
            let positioned = menu.item(at: selected ?? 0)
            return withExtendedLifetime(target) {
                menu.popUp(positioning: positioned, at: .zero, in: view)
            }
        }
    #else
        /// Opens the choices as a list over the screen, with the current choice marked and focused.
        ///
        /// - Parameters:
        ///   - titles: The choice titles, in order.
        ///   - selected: The index of the current choice.
        ///   - select: Called with the index of the chosen item.
        /// - Returns: `false` when there is no controller that can present the list.
        @discardableResult
        public func presentMenu(titles: [String], selected: Int?, select: @escaping (Int) -> Void) -> Bool {
            guard let view, !view.isHidden, let window = view.window,
                  var presenter = window.rootViewController else {
                return false
            }
            while let presented = presenter.presentedViewController {
                presenter = presented
            }
            guard Self.openList == nil, !presenter.isBeingDismissed, !presenter.isBeingPresented,
                  !(presenter is UIAlertController) else {
                return false
            }
            let opened = view.convert(view.bounds, to: nil)
            let navigator = navigator
            let animated = !UIAccessibility.isReduceMotionEnabled
            weak var host: UIViewController?
            // Closes the list, then puts focus back on the dropdown before the caller acts on the choice
            let close: (@escaping () -> Void) -> Void = { then in
                host?.dismiss(animated: animated) { [weak view] in
                    // Where the dropdown is now, which moves if the screen rotated while the list was open
                    let anchor = view.map { $0.convert($0.bounds, to: nil) } ?? opened
                    navigator?.focusNearest(to: anchor, in: window)
                    then()
                }
            }
            let list = AppChoiceList(titles: titles, selected: selected) { [weak self] index in
                self?.closeList = nil
                close {
                    select(index)
                }
            } cancel: { [weak self] in
                self?.closeList = nil
                close {}
            }
            closeList = { [weak self] in
                self?.closeList = nil
                host?.dismiss(animated: false)
            }
            // The list is hosted apart from the app's views, so it takes the app's look and focus engine itself
            let styled = list
                .screenLayout()
                .tint(Palette.accent)
                .environment(\.colorScheme, .dark)
            let controller = UIHostingController(rootView: AnyView(
                navigator.map { AnyView(styled.menuNavigator($0)) } ?? AnyView(styled)
            ))
            controller.view.backgroundColor = .clear
            controller.view.accessibilityViewIsModal = true
            controller.overrideUserInterfaceStyle = .dark
            controller.modalPresentationStyle = .overFullScreen
            controller.modalTransitionStyle = .crossDissolve
            host = controller
            Self.openList = controller
            presenter.present(controller, animated: animated)
            return true
        }
    #endif
}

#if os(macOS)
    private final class NativeMenuAnchorTarget: NSObject {
        let select: (Int) -> Void

        init(select: @escaping (Int) -> Void) {
            self.select = select
        }

        @objc func choose(_ sender: NSMenuItem) {
            select(sender.tag)
        }
    }
#endif

/// The invisible view a ``NativeMenuAnchorReference`` opens its choices from.
public struct NativeMenuAnchor: PlatformViewRepresentable {
    /// The platform view type the anchor uses.
    public typealias PlatformViewType = PlatformView

    private let reference: NativeMenuAnchorReference

    /// Creates the anchor for a reference.
    ///
    /// - Parameter reference: The reference that opens menus from this view.
    public init(reference: NativeMenuAnchorReference) {
        self.reference = reference
    }

    /// Makes the anchor view and attaches it to the reference.
    ///
    /// - Parameter context: The representable context.
    /// - Returns: A view that ignores pointer input.
    public func makePlatformView(context: Context) -> PlatformView {
        let view = AnchorView()
        reference.view = view
        #if os(iOS)
            reference.navigator = context.environment.menuNavigator
            // A list left open over a screen that closed would choose for a view that is gone
            view.leftWindow = { [weak reference, weak view] in
                // A view SwiftUI replaced leaving its window does not close the list its successor opened
                guard let reference, reference.view == nil || reference.view === view else {
                    return
                }
                reference.closeList?()
            }
        #endif
        return view
    }

    /// Keeps the reference attached to the current view.
    ///
    /// - Parameters:
    ///   - view: The anchor view.
    ///   - context: The representable context.
    public func updatePlatformView(_ view: PlatformView, context: Context) {
        reference.view = view
        #if os(iOS)
            reference.navigator = context.environment.menuNavigator
        #endif
    }

    #if os(macOS)
        private final class AnchorView: NSView {
            override var isFlipped: Bool {
                true
            }

            override func hitTest(_ point: CGPoint) -> NSView? {
                nil
            }
        }
    #else
        private final class AnchorView: UIView {
            /// Runs when the view leaves its window, as when the screen it is on closes.
            var leftWindow: (() -> Void)?

            override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
                nil
            }

            override func didMoveToWindow() {
                super.didMoveToWindow()
                if window == nil {
                    leftWindow?()
                }
            }
        }
    #endif
}

extension View {
    /// Places an invisible anchor behind the view so the reference can open a choice list from it.
    ///
    /// - Parameter reference: The reference that opens the list.
    /// - Returns: The view with the anchor in its background.
    public func nativeMenuAnchor(_ reference: NativeMenuAnchorReference) -> some View {
        background(NativeMenuAnchor(reference: reference))
    }
}
