import ChiakiModels
import ComposableArchitecture
import DesignSystem
import MenuFocus
import PlatformUI
import SwiftUI

/// Settings on a touch screen, laid out like the system Settings app: on a phone, the settings categories or one
/// category's page, filling the screen over the library or a stream; on a wider screen such as an iPad, the
/// categories as a sidebar beside the chosen category's page.
///
/// It stands in for the wide settings panel on touch screens, whichever way Settings was opened. Touch
/// and a controller both drive it. The controller moves between rows by their position on screen, Confirm
/// activates the focused row, and Back steps out of a slider adjustment, then the button mapping, then the page,
/// and finally closes Settings.
struct MobileSettingsPanel: View {
    /// How far past the panel's sides a focused row's outline may draw.
    static let outlineRoom: CGFloat = 6

    /// The settings.
    @Bindable var settings: StoreOf<SettingsFeature>

    /// The window the panel is shown in, or `nil` while it is not yet known.
    let window: PlatformWindow?

    /// Closes Settings.
    let close: () -> Void

    @Environment(\.menuNavigator) private var navigator
    @Environment(\.screenLayout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var horizontalSize
        @Environment(\.verticalSizeClass) private var verticalSize
    #endif
    @State private var page: SettingsRoute?
    @State private var forward = true
    @State private var sliders = MobileSliderAdjustment()
    @State private var hostWindow: PlatformWindow?
    @State private var headerBottom: CGFloat = 0
    @State private var detailFrame: CGRect = .zero
    @State private var panelWidth: CGFloat = 0
    /// The header's Back and Close buttons, kept out of moves through the page so Up walks every row first.
    @State private var headerControls: [HeaderControl: CGRect] = [:]
    /// Whether the controller moved since the layout last became split, so settling does not take focus back.
    @State private var movedSinceSplit = false
    @MenuFocusState private var focusedCategory: SettingsRoute?
    @MenuFocusState private var headerFocus: HeaderControl?

    /// A control in the panel's header.
    private enum HeaderControl: Hashable {
        case back
        case close
    }

    var body: some View {
        Group {
            if split {
                splitLayout
            } else {
                VStack(spacing: 0) {
                    header
                    ZStack {
                        content
                            .id(page)
                            .transition(pageTransition)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    // Rows span the full width, so their focus outlines reach past the sides
                    .outlinesDrawnPastTheSides(room: Self.outlineRoom)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            panelWidth = width
        }
        .padding(.horizontal, max(16, layout.sideInset))
        .background(Palette.windowBackground.ignoresSafeArea())
        .background(WindowAccessor { hostWindow = $0 })
        .environment(\.mobileSliderAdjustment, sliders)
        .animation(AppMotion.animation(reduced: reduceMotion), value: page)
        .menuHandlers(
            move: { window, direction in
                move(direction, in: window)
            },
            back: { window in
                back(in: window)
            }
        )
        .onAppear {
            if split, page == nil {
                showPage(startPage)
            }
            if let start = page ?? startPage {
                restoreCategoryFocus(start)
            }
        }
        .task(id: split) {
            // Opening on a wide screen settles into the split a moment after the panel appears, and focus can
            // land in the page as the sidebar is built; the chosen category takes it once the layout is still,
            // unless the controller moved meanwhile
            guard split, (try? await Task.sleep(for: .milliseconds(400))) != nil, split,
                  !movedSinceSplit else {
                return
            }
            if let page, headerFocus == nil, focusedCategory == nil {
                restoreCategoryFocus(page)
            }
        }
        .onChange(of: split) { _, isSplit in
            movedSinceSplit = false
            // The width is measured after the panel appears, so the sidebar usually arrives just after it; the
            // rebuilt rows take the focus back
            if isSplit, page == nil {
                showPage(startPage)
            }
            if isSplit, let page, headerFocus == nil {
                restoreCategoryFocus(page)
            }
        }
        .onChange(of: settings.tabs) { _, tabs in
            // A category that left the list, such as a PSN-only one after signing out, gives way to the first
            if let page, !tabs.contains(page) {
                if split {
                    showPage(startPage)
                } else {
                    self.page = nil
                }
                if split, let start = startPage {
                    restoreCategoryFocus(start)
                }
            }
        }
        .onMenuCommand([.previous]) { event in
            stepCategory(by: -1, event: event)
        }
        .onMenuCommand([.next]) { event in
            stepCategory(by: 1, event: event)
        }
        .onChange(of: page) {
            sliders.leave()
        }
    }

    private var owner: PlatformWindow? {
        window ?? hostWindow
    }

    /// Whether the categories stay beside the chosen page, as on an iPad in either orientation, rather than
    /// replacing it as on a phone, including a large phone turned sideways. A window too narrow for both, such
    /// as half of an iPad's Split View, shows one at a time.
    private var split: Bool {
        // Before the width is measured the size classes decide, so an iPad does not flash the phone layout
        guard panelWidth == 0 || panelWidth >= Self.sidebarWidth + 20 + Self.narrowestDetail else {
            return false
        }
        #if os(iOS)
            return horizontalSize == .regular && verticalSize == .regular
        #else
            return !layout.isCompact
        #endif
    }

    /// The narrowest a page beside the sidebar may be: an iPad mini held upright still splits, half of a
    /// larger iPad's Split View does not.
    private static let narrowestDetail: CGFloat = 360

    /// The category a split panel opens on: the one last chosen, or the first.
    private var startPage: SettingsRoute? {
        let order = MobileSettingsCategories.order(settings.tabs)
        return order.contains(settings.route)
            ? settings.route
            : order.first
    }

    /// Steps the chosen category with the shoulder buttons in a split panel.
    private func stepCategory(by offset: Int, event: MenuCommandEvent) {
        let order = MobileSettingsCategories.order(settings.tabs)
        // Not while typing, which the page change would cut off, nor under a confirmation such as clearing a cache
        guard split, let window = owner, event.window === window, let page,
              let index = order.firstIndex(of: page), let navigator,
              !navigator.isEditingText(in: window), !navigator.inputGate.isPrompting
        else {
            return
        }
        movedSinceSplit = true
        open(order[(index + offset + order.count) % order.count])
    }

    /// Shows a category's page beside the sidebar and makes it the chosen settings route, as opening it does.
    private func showPage(_ route: SettingsRoute?) {
        guard let route else {
            return
        }
        if settings.route != route {
            settings.send(.select(route))
        }
        page = route
    }

    /// The sidebar's width beside the page.
    private static let sidebarWidth: CGFloat = 320

    /// The categories as a sidebar beside the chosen category's page, each with its own title bar.
    private var splitLayout: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(spacing: 0) {
                Text(.commonSettings)
                    .font(.title2.bold())
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, layout.topChromeInset)
                    .padding(.bottom, 4)
                ScrollView {
                    MobileSettingsCategories(
                        settings: settings,
                        focus: $focusedCategory,
                        selected: page,
                        open: open
                    )
                    // Level with the page's first group beside it
                    .padding(.top, MobilePageTitle.topPadding(layout))
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
                .outlinesDrawnPastTheSides(room: Self.outlineRoom)
            }
            .frame(width: Self.sidebarWidth)
            VStack(spacing: 0) {
                header
                ZStack {
                    if let page {
                        MobileSettingsPage(settings: settings, route: page)
                            .id(page)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .outlinesDrawnPastTheSides(room: Self.outlineRoom)
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                detailFrame = frame
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            if let page, !split {
                FocusButton {
                    leave(page)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .frame(width: 24, height: 24)
                }
                .glassControlStyle()
                .focusBorderShape(.circle)
                .menuFocused($headerFocus, equals: .back)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                    headerControls[.back] = frame
                }
                .onDisappear {
                    headerControls[.back] = nil
                }
                .accessibilityLabel(Text(.commonBack))
                .transition(.opacity)
            }
            Text(page?.title ?? .commonSettings)
                .font(.title2.bold())
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            FocusButton(action: close) {
                Image(systemName: "xmark")
                    .frame(width: 24, height: 24)
            }
            .glassControlStyle()
            .focusBorderShape(.circle)
            .menuFocused($headerFocus, equals: .close)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                headerControls[.close] = frame
            }
            .accessibilityLabel(Text(.mobileSettingsCloseSettings))
        }
        .padding(.top, layout.topChromeInset)
        .padding(.bottom, 4)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { bottom in
            headerBottom = bottom
        }
    }

    @ViewBuilder private var content: some View {
        if let page {
            MobileSettingsPage(settings: settings, route: page)
        } else {
            ScrollView {
                MobileSettingsCategories(settings: settings, focus: $focusedCategory, open: open)
                    .padding(.top, 12)
                    .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
    }

    private var pageTransition: AnyTransition {
        guard !reduceMotion else {
            return .opacity
        }
        return .asymmetric(
            insertion: .move(edge: forward
                ? .trailing
                : .leading).combined(with: .opacity),
            removal: .move(edge: forward
                ? .leading
                : .trailing).combined(with: .opacity)
        )
    }

    private func open(_ route: SettingsRoute) {
        navigator?.endEditing()
        settings.send(.select(route))
        forward = true
        page = route
        if split {
            // The sidebar keeps focus, as in the system Settings app; Right moves into the page
            restoreCategoryFocus(route)
            return
        }
        let target = owner
        #if os(iOS)
            // The chosen row keeps focus as it slides away with the categories, so the page takes it whenever
            // nothing on screen below the header has it, until the categories are gone
            focusedCategory = nil
            Task { @MainActor [navigator, headerBottom] in
                for delay in [80, 170, 200, 250] {
                    try? await Task.sleep(for: .milliseconds(delay))
                    // Focus the user moved to the header since stays there, while a category row that took focus
                    // as it fades away, with Reduce Motion on, gives it up
                    guard let navigator, let target, page == route, headerFocus == nil,
                          focusedCategory != nil || !Self.holdsPageFocus(
                              navigator.focusFrame(in: target),
                              below: headerBottom,
                              in: target
                          )
                    else {
                        continue
                    }
                    // Only rows on screen, as the categories' rows are still registered while they slide away
                    let rows = CGRect(
                        x: 0,
                        y: headerBottom,
                        width: target.bounds.width,
                        height: max(0, target.bounds.height - headerBottom)
                    )
                    _ = navigator.focusEntry(within: rows, in: target)
                }
            }
        #else
            navigator?.ensureFocus(in: target) {} apply: { [navigator, headerBottom] in
                guard let target else {
                    return
                }
                navigator?.focusEntry(belowGlobalY: headerBottom, in: target)
            }
        #endif
    }

    #if os(iOS)
        /// Whether focus is on a page row: on screen and below the header.
        ///
        /// - Parameters:
        ///   - frame: The focused control's global frame, if any.
        ///   - headerBottom: The header's bottom edge in global coordinates.
        ///   - window: The window.
        /// - Returns: `true` when a row on screen below the header has focus.
        static func holdsPageFocus(_ frame: CGRect?, below headerBottom: CGFloat,
                                   in window: UIWindow) -> Bool {
            guard let frame else {
                return false
            }
            return frame.midY > headerBottom && window.bounds.contains(CGPoint(x: frame.midX, y: frame.midY))
        }
    #endif

    private func leave(_ route: SettingsRoute) {
        navigator?.endEditing()
        if split {
            restoreCategoryFocus(route)
            return
        }
        forward = false
        page = nil
        restoreCategoryFocus(route)
    }

    private func restoreCategoryFocus(_ route: SettingsRoute) {
        focusedCategory = route
        navigator?.ensureFocus(in: owner) {
            focusedCategory = nil
        } apply: {
            focusedCategory = route
        }
    }

    private func move(_ direction: MenuMoveDirection, in window: PlatformWindow) -> Bool {
        guard window === owner, let navigator, !navigator.isEditingText(in: window) else {
            return false
        }
        if split, !movedSinceSplit, focusedCategory == nil, headerFocus == nil, let page {
            // The first press after the split appears starts in the sidebar on the chosen category, wherever
            // focus landed as the panel opened over the screen behind it
            movedSinceSplit = true
            restoreCategoryFocus(page)
            return true
        }
        movedSinceSplit = true
        if sliders.isAdjusting {
            if direction == .left || direction == .right {
                return false
            }
            sliders.leave()
        }
        if let control = headerFocus {
            moveFromHeader(control, direction: direction, in: window)
            return true
        }
        guard navigator.hasControlFocus(in: window) else {
            if split, let page {
                // The first press focuses the chosen category, as the system Settings app's sidebar does
                restoreCategoryFocus(page)
            } else {
                navigator.focusEntry(belowGlobalY: headerBottom, in: window)
            }
            return true
        }
        #if os(iOS)
            if split {
                moveInSplit(direction, in: window, navigator: navigator)
            } else {
                moveInPage(direction, in: window, navigator: navigator)
            }
            return true
        #else
            moveOnMac(direction, in: window, navigator: navigator)
            return true
        #endif
    }

    /// Whether a stop is one of the header's buttons, which moves through the page pass over.
    private func isHeaderControl(_ frame: CGRect) -> Bool {
        headerControls.values.contains { FocusGeometry.isSameControl($0, frame) }
    }

    /// The touch panel never shows on a Mac; its moves there follow the page by position.
    private func moveOnMac(
        _ direction: MenuMoveDirection,
        in window: PlatformWindow,
        navigator: PlatformMenuNavigator
    ) {
        switch direction {
        case .up:
            let moved = navigator.moveGeometric(
                .up,
                in: window,
                belowGlobalY: headerBottom,
                allowUnaligned: true
            )
            if !moved {
                headerFocus = page == nil || split
                    ? .close
                    : .back
            }
        case .down:
            navigator.moveGeometric(
                .down,
                in: window,
                belowGlobalY: headerBottom,
                allowUnaligned: true
            )
        case .left, .right:
            navigator.moveGeometric(direction, in: window, belowGlobalY: headerBottom)
        @unknown default:
            break
        }
    }

    #if os(iOS)
        /// Moves through a page shown on its own, as on a phone: Up and Down keep to the focused column, reach rows
        /// scrolled under the header and pass over the header's buttons, which Up reaches once no row lies above.
        private func moveInPage(
            _ direction: MenuMoveDirection,
            in window: PlatformWindow,
            navigator: PlatformMenuNavigator
        ) {
            switch direction {
            case .up:
                let moved = navigator.moveGeometric(.up, in: window, reach: .keepingColumn) { frame in
                    !isHeaderControl(frame)
                }
                if !moved {
                    headerFocus = page == nil
                        ? .close
                        : .back
                }
            case .down:
                navigator.moveGeometric(.down, in: window, reach: .keepingColumn) { frame in
                    frame.midY > headerBottom && !isHeaderControl(frame)
                }
            case .left, .right:
                navigator.moveGeometric(direction, in: window, belowGlobalY: headerBottom)
            @unknown default:
                break
            }
        }
    #endif

    /// Focuses the page's first control beside the sidebar, below the header.
    private func enterDetail(in window: PlatformWindow) {
        #if os(iOS)
            let page = CGRect(
                x: detailFrame.minX,
                y: max(detailFrame.minY, headerBottom),
                width: detailFrame.width,
                height: 100_000
            )
            if navigator?.focusEntry(within: page, in: window) != true {
                // A page with nothing to focus, such as one still loading, leaves Close as the way on
                headerFocus = .close
            }
        #endif
    }

    #if os(iOS)
        /// Moves within the sidebar or the page, never across by Up or Down; Left and Right cross between them, and
        /// Up from the top of the page reaches the Close button.
        private func moveInSplit(
            _ direction: MenuMoveDirection,
            in window: PlatformWindow,
            navigator: PlatformMenuNavigator
        ) {
            let inSidebar = focusedCategory != nil
            // Each pane's column, open upwards and downwards so rows scrolled out of sight either way still count;
            // a move only ever considers the stops of the pane it starts in
            let reach: CGFloat = 100_000
            let page = CGRect(x: detailFrame.minX, y: -reach, width: detailFrame.width, height: 2 * reach)
            let sidebar = CGRect(x: 0, y: -reach, width: max(0, detailFrame.minX), height: 2 * reach)
            let pane = inSidebar
                ? sidebar
                : page
            switch direction {
            case .left:
                guard !inSidebar else {
                    break
                }
                // Left moves within the page; at its edge it returns to the chosen category, not whichever
                // category happens to sit level with the control
                if !navigator.moveGeometric(.left, in: window, within: page), let current = self.page {
                    restoreCategoryFocus(current)
                }
            case .right:
                if inSidebar {
                    enterDetail(in: window)
                } else {
                    navigator.moveGeometric(.right, in: window, within: page)
                }
            case .up, .down:
                // Only the pane's own stops count, without the header's Close button, so Up walks every row of
                // the page before reaching Close
                let moved = navigator.moveGeometric(direction, in: window, reach: .keepingColumn) { frame in
                    pane.contains(CGPoint(x: frame.midX, y: frame.midY)) && !isHeaderControl(frame)
                }
                if direction == .up, !moved, !inSidebar {
                    headerFocus = .close
                }
            @unknown default:
                break
            }
        }
    #endif

    private func moveFromHeader(
        _ control: HeaderControl,
        direction: MenuMoveDirection,
        in window: PlatformWindow
    ) {
        switch (control, direction) {
        case (.back, .right):
            headerFocus = .close
        case (.close, .left) where page != nil && !split:
            headerFocus = .back
        case (.close, .left) where split:
            if let page {
                restoreCategoryFocus(page)
            }
        case (_, .down) where split:
            enterDetail(in: window)
        case (_, .down):
            navigator?.focusEntry(belowGlobalY: headerBottom, in: window)
        default:
            break
        }
    }

    private func back(in window: PlatformWindow) -> Bool {
        guard window === owner else {
            return false
        }
        if sliders.cancel() {
            return true
        }
        guard navigator?.isEditingText(in: window) != true else {
            return false
        }
        if page == .controls, !split || focusedCategory == nil, unwindControls(in: window) {
            return true
        }
        if split, let page, focusedCategory == nil {
            leave(page)
        } else if let page, !split {
            leave(page)
        } else {
            close()
        }
        return true
    }

    private func unwindControls(in window: PlatformWindow) -> Bool {
        if settings.controls.capture != nil {
            settings.send(.controls(.cancelCapture))
            return true
        }
        guard settings.controls.showsMapping else {
            return false
        }
        settings.send(.controls(.closeMapping))
        navigator?.ensureFocus(in: window) {} apply: { [navigator, headerBottom] in
            navigator?.focusEntry(belowGlobalY: headerBottom, in: window)
        }
        return true
    }
}

/// The settings categories as grouped rows, each opening its page: About on its own, the everyday categories,
/// then the developer tools under Advanced.
struct MobileSettingsCategories: View {
    /// The settings, whose tabs decide which categories are listed.
    let settings: StoreOf<SettingsFeature>

    /// The controller focus of the rows, or `nil` where no controller drives them.
    var focus: MenuFocusState<SettingsRoute?>.Binding?

    /// The category whose page shows beside the list, marked in it, or `nil` when the list replaces the page.
    var selected: SettingsRoute?

    /// Opens a category's page.
    let open: (SettingsRoute) -> Void

    var body: some View {
        let routes = settings.tabs
        let everyday = routes.filter { !$0.isDeveloperTool && $0 != .about }
        let tools = routes.filter(\.isDeveloperTool)
        VStack(alignment: .leading, spacing: 20) {
            if routes.contains(.about) {
                MobileGroup(title: nil) {
                    row(.about)
                }
            }
            MobileGroup(title: .commonSettings) {
                ForEach(everyday, id: \.self, content: row)
            }
            if !tools.isEmpty {
                MobileGroup(title: .mobileSettingsAdvanced) {
                    ForEach(tools, id: \.self, content: row)
                }
            }
        }
    }

    /// The categories in the order the list shows them.
    ///
    /// - Parameter routes: The settings tabs.
    /// - Returns: About first, then the everyday categories, then the developer tools.
    static func order(_ routes: [SettingsRoute]) -> [SettingsRoute] {
        routes.filter { $0 == .about }
            + routes.filter { !$0.isDeveloperTool && $0 != .about }
            + routes.filter(\.isDeveloperTool)
    }

    @ViewBuilder private func row(_ route: SettingsRoute) -> some View {
        let row = MobileRow(route.title, chevron: selected == nil, selected: selected == route) {
            MobileRowIcon(symbol: route.symbol, color: Self.color(for: route))
        } action: {
            open(route)
        }
        if let focus {
            row.menuFocused(focus, equals: route)
        } else {
            row
        }
    }

    private static func color(for route: SettingsRoute) -> Color {
        switch route {
        case .picture, .accessibility:
            .blue
        case .sound:
            .pink
        case .controls:
            .green
        case .interface:
            .indigo
        case .network:
            .teal
        case .remotePlayers:
            .orange
        case .developer, .entitlements, .caches, .requests, .tokens, .about:
            .gray
        }
    }
}
