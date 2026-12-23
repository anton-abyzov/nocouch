import ChiakiClients
import ChiakiModels
import ComposableArchitecture
import DesignSystem
import MenuFocus
import PlatformUI
import SwiftUI

/// The application's view: one screen for ``RootFeature/State/route`` with ``RootFeature/State/destination``
/// presented over it.
public struct RootView: View {
    /// The root.
    let store: StoreOf<RootFeature>

    @Environment(\.menuNavigator) private var navigator
    @Environment(\.controllerNavigation) private var controllerNavigation
    @Environment(\.screenLayout) private var layout
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var topControlsLayout = TopControlsLayout()
    @State private var hostWindow: PlatformWindow?

    /// Creates the application's view.
    ///
    /// - Parameter store: The root.
    public init(store: StoreOf<RootFeature>) {
        self.store = store
    }

    private var animation: Animation? {
        AppMotion.animation(reduced: reduceMotion)
    }

    private var settings: StoreOf<SettingsFeature> {
        store.scope(state: \.settings, action: \.settings)
    }

    /// The view.
    public var body: some View {
        GeometryReader { geometry in
            ZStack {
                screen(size: geometry.size)
            }
            .disabled(editorPresented)
            .overlay {
                if let editor = store.scope(
                    state: \.destination?.consoleEditor,
                    action: \.destination.consoleEditor
                ) {
                    ConsoleEditorModal(store: editor, size: geometry.size)
                        .transition(AppMotion.transition(reduced: reduceMotion))
                }
            }
            .overlay {
                if let signIn = store.scope(state: \.route.signIn, action: \.route.signIn) {
                    AccountSignInPanel(store: signIn, size: geometry.size)
                }
            }
            .animation(animation, value: store.route)
            .animation(animation, value: editorPresented)
            .overlay(alignment: .topTrailing) {
                if store.settings.logSettings.showLiveLogButton {
                    LiveLogControl(
                        store: store.scope(state: \.liveLog, action: \.liveLog),
                        failure: playbackFailure,
                        size: geometry.size,
                        trailingInset: liveLogTrailingInset,
                        inStream: store.route.is(\.stream),
                        allowsQuit: showsQuitControl,
                        showsButton: liveLogButtonVisible
                    )
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if showsCornerLogo {
                    RootCornerLogo(library: store.route == .library, version: AppVersion.display())
                }
            }
        }
        .modifier(SettingsPanelPresentation(showsQuit: showsQuitControl, root: store))
        .modifier(AppAlertPresentation(
            alert: alert,
            systemImage: AppIcon.quit.rawValue,
            send: alertChosen
        ))
        .appConfirmation(confirmation?.request, confirm: confirm, cancel: cancel)
        .environment(\.liveLogButtonShown, store.settings.logSettings.showLiveLogButton)
        .environment(\.quitControlShown, showsQuitControl)
        .environment(\.libraryRailEdge, railEdge)
        .environment(\.topControlsLayout, topControlsLayout)
        .environment(\.streamMenuShortcut, store.settings.controls.configuration.streamMenuShortcut)
        .environment(\.padKeyHints, PadKeyHints(store.settings.controls.configuration))
        .environment(\.requestQuit, RequestQuitAction { origin in
            store.send(.view(.quitRequested(origin)))
        })
        .modifier(StreamChromePresentation(
            store: store.scope(state: \.streamChrome, action: \.streamChrome),
            live: store.streamPlaying
        ))
        .ambientMotion(streaming: store.streamPlaying)
        .menuFocusSection()
        .onChange(of: store.route) { _, current in
            routeChanged(to: current)
        }
        .onChange(of: store.settings.controls.configuration, initial: true) { _, configuration in
            controllerNavigation?.applyControls(configuration)
        }
        .ignoresSafeArea(.container, edges: [.top, .horizontal])
        #if os(iOS) && DEBUG
            .modifier(VirtualGamepadPreview())
            .modifier(StreamMenuPreview())
            .modifier(TrophiesPreview())
        #endif
            .background(WindowAccessor { hostWindow = $0 })
            .task {
                store.send(.view(.appeared))
            }
            .task(id: RootFeature.alertsWatch(in: store.state)) {
                await store.send(.library(.alerts(.watch(RootFeature.alertsWatch(in: store.state).profile))))
                    .finish()
            }
            .task(id: RootFeature.alertsProfile(in: store.state)) {
                // Asked once a signed-in account is in the app; later launches find it answered
                if RootFeature.alertsProfile(in: store.state) != nil {
                    store.send(.library(.alerts(.systemAlertsRequested)))
                }
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active {
                    store.send(.view(.sceneActivated))
                } else {
                    store.send(.view(.sceneDeactivated))
                }
            }
            .onDisappear {
                store.send(.view(.disappeared))
            }
            .environment(\.virtualGamepad, store.scope(state: \.virtualGamepad, action: \.virtualGamepad))
        #if os(iOS)
            .mobileTextEntryStage()
        #endif
            // Outermost, so anything the modifiers above draw also sees streamer mode
            .environment(\.streamerMode, store.settings.logSettings.streamerMode)
    }

    @ViewBuilder private func screen(size: CGSize) -> some View {
        switch store.route {
        case .stream:
            ZStack {
                StreamView(store: store.scope(state: \.stream, action: \.stream), voiceChat: voiceChat) {
                    ConsoleStartingView(store: store)
                }
                if store.stream.status == .idle, store.state.loadingStage != nil {
                    ConsoleStartingView(store: store)
                }
            }
            .ignoresSafeArea(.container)
            .modifier(StreamSystemChrome())
            .transition(AppMotion.transition(reduced: reduceMotion))
        case .kakusanGuest:
            AmbientBackground(quiet: false, paused: false)
                .ignoresSafeArea()
            if let guest = store.scope(state: \.route.kakusanGuest, action: \.route.kakusanGuest) {
                KakusanGuestView(store: guest, voiceChat: voiceChat)
                    .transition(AppMotion.transition(reduced: reduceMotion))
            }
        case .library:
            AmbientBackground(quiet: true, paused: false)
                .ignoresSafeArea()
            RootLibraryScreen(store: store, size: size)
                .transition(AppMotion.transition(reduced: reduceMotion))
        case .launching, .welcome, .signIn, .accountIDEntry, .addConsole, .pairing:
            AmbientBackground(quiet: store.route.is(\.addConsole), paused: false)
                .ignoresSafeArea()
            EntryScreen(store: store, height: size.height)
        }
    }

    private var voiceChat: StreamVoiceChat {
        StreamVoiceChat(
            store: store.scope(state: \.library.alerts, action: \.library.alerts),
            consoles: store.library.partyConsoles
        )
    }

    private var alert: AlertState<RootFeature.Destination.Alert>? {
        if case .alert(let alert) = store.destination {
            return alert
        }
        return nil
    }

    private var editorPresented: Bool {
        if case .consoleEditor = store.destination {
            return true
        }
        return false
    }

    private var railEdge: LibraryRailEdge {
        store.settings.interface.draft.railEdge
    }

    private var showsQuitControl: Bool {
        #if os(macOS)
            store.route == .library
        #else
            false
        #endif
    }

    private var showsCornerLogo: Bool {
        guard !layout.isCompact else {
            return false
        }
        switch store.route {
        case .stream, .kakusanGuest:
            return false
        case .library:
            return !touchLibraryShown || touchLibraryAtHome
        case .launching, .welcome, .signIn, .accountIDEntry, .addConsole, .pairing:
            return true
        }
    }

    private var touchLibraryShown: Bool {
        TouchLayout.shown(on: layout, mode: navigator?.inputMode.mode)
    }

    /// Whether the touch library shows its consoles home, the one page whose content stops short of the corner;
    /// the others scroll under it, where the mark would cover their last rows.
    private var touchLibraryAtHome: Bool {
        guard case .home = store.library.mobile.page else {
            return false
        }
        return store.library.section == .consoles
    }

    private var liveLogButtonVisible: Bool {
        if store.streamPlaying {
            return false
        }
        return store.route != .library || layout.isCompact
    }

    private var liveLogTrailingInset: CGFloat {
        if !layout.isCompact, topControlsLayout.settingsHost == .libraryBar {
            return 0
        }
        return showsQuitControl
            ? 114
            : 58
    }

    private var playbackFailure: String? {
        store.stream.failureMessage.map { String(localized: $0) }
    }

    private var confirmation: RootConfirmation? {
        let editor: ConsoleEditFlow? =
            if case .consoleEditor(let editor) = store.destination {
                editor.flow
            } else {
                nil
            }
        return RootConfirmation.current(
            accounts: store.accounts.operation,
            editor: editor,
            autoConnect: store.autoConnection.machine
        )
    }

    private func confirm() {
        if let action = confirmation?.confirmAction {
            store.send(action)
        }
    }

    private func cancel() {
        if let action = confirmation?.cancelAction {
            store.send(action)
        }
    }

    private func alertChosen(_ action: RootFeature.Destination.Alert?) {
        guard let action else {
            store.send(.destination(.dismiss))
            return
        }
        store.send(.destination(.presented(.alert(action))))
        guard action == .stay(.button) else {
            return
        }
        let window = hostWindow
        Task { @MainActor in
            for _ in 0..<4 {
                await Task.yield()
            }
            NotificationCenter.default.post(name: .focusQuitControl, object: window)
        }
    }

    private func routeChanged(to current: RootFeature.Route.State) {
        if current == .stream, store.stream.kind == .cloud, let window = WindowFocus.keyWindow {
            navigator?.resignFocus(in: window)
        }
    }
}

/// The one confirmation card the root shows over its screens, chosen by priority.
///
/// An account deletion or a reset waiting for confirmation comes first, then a failed reset, then the console
/// editor's deletion question or failure, then the automatic connection's progress or failure.
public enum RootConfirmation: Equatable {
    /// An account deletion waits for confirmation.
    case deleteAccount

    /// Resetting every sign-in and pairing waits for confirmation.
    case resetSignIns

    /// The sign-ins and pairings could not be reset.
    case resetFailed

    /// The console editor asks to confirm a deletion or reports a failure.
    case consoleEditor(ConsoleEditFlow)

    /// The automatic connection runs or failed.
    case autoConnect(AutoConnect)

    /// The confirmation for the root's state.
    ///
    /// - Parameters:
    ///   - accounts: The running or last account operation.
    ///   - editor: The console editor's flow, while it is presented.
    ///   - autoConnect: The automatic connection.
    /// - Returns: The confirmation, or `nil` when there is none.
    public static func current(
        accounts: AccountsOperation,
        editor: ConsoleEditFlow?,
        autoConnect: AutoConnect
    ) -> RootConfirmation? {
        switch accounts {
        case .confirmingDeletion:
            return .deleteAccount
        case .confirmingReset:
            return .resetSignIns
        case .failed(.resetFailed):
            return .resetFailed
        case .idle, .loading, .saving, .deleting, .resetting, .failed:
            break
        }
        switch editor {
        case .confirmingDeletion, .failed:
            return editor.map(RootConfirmation.consoleEditor)
        case .closed, .loading, .editing, .saving, .deleting, nil:
            break
        }
        return AutoConnectPresentation.confirmation(for: autoConnect) == nil
            ? nil
            : .autoConnect(autoConnect)
    }

    /// The card to show.
    public var request: AppConfirmation? {
        switch self {
        case .deleteAccount:
            AppConfirmation(
                title: .appDeleteAccountTitle,
                message: .appDeleteAccountMessage,
                systemImage: AppIcon.deleteAccount.rawValue,
                confirmTitle: .appDeleteAccountConfirm,
                tone: .destructive
            )
        case .resetSignIns:
            AppConfirmation(
                title: .appResetSignInsTitle,
                message: .appResetSignInsMessage,
                systemImage: "key.slash",
                confirmTitle: .appResetSignInsConfirm,
                tone: .destructive
            )
        case .resetFailed:
            AppConfirmation(title: .accountsFailureResetFailed, cancelTitle: .commonOk)
        case .consoleEditor(let flow):
            Self.editorRequest(flow)
        case .autoConnect(let autoConnect):
            AutoConnectPresentation.confirmation(for: autoConnect)
        }
    }

    /// What the root does when the card is confirmed.
    public var confirmAction: RootFeature.Action? {
        switch self {
        case .deleteAccount:
            .accounts(.view(.confirmDeletion))
        case .resetSignIns:
            .accounts(.view(.confirmReset))
        case .resetFailed:
            nil
        case .consoleEditor:
            .destination(.presented(.consoleEditor(.view(.confirm))))
        case .autoConnect:
            nil
        }
    }

    /// What the root does when the card is cancelled.
    public var cancelAction: RootFeature.Action {
        switch self {
        case .deleteAccount:
            .accounts(.view(.cancelDeletion))
        case .resetSignIns:
            .accounts(.view(.cancelReset))
        case .resetFailed:
            .accounts(.view(.dismissResetFailure))
        case .consoleEditor:
            .destination(.presented(.consoleEditor(.view(.cancel))))
        case .autoConnect(let autoConnect):
            .autoConnect(
                autoConnect.isActive
                    ? .cancel
                    : .dismiss
            )
        }
    }

    private static func editorRequest(_ flow: ConsoleEditFlow) -> AppConfirmation? {
        switch flow {
        case .confirmingDeletion:
            AppConfirmation(
                title: .appDeleteConsoleTitle,
                message: .appDeleteConsoleMessage,
                systemImage: AppIcon.deleteAccount.rawValue,
                confirmTitle: .appDeleteConsoleConfirm,
                tone: .destructive
            )
        case .failed(.saveFailed, _):
            AppConfirmation(
                title: .appConsoleEditorSaveFailedTitle,
                message: .appConsoleEditorSaveFailedMessage,
                cancelTitle: .commonOk
            )
        case .failed(.deleteFailed, _):
            AppConfirmation(
                title: .appConsoleEditorDeleteFailedTitle,
                message: .appConsoleEditorDeleteFailedMessage,
                cancelTitle: .commonOk
            )
        case .failed(.loadFailed, _):
            AppConfirmation(
                title: .appConsoleEditorLoadFailedTitle,
                message: .appConsoleEditorLoadFailedMessage,
                cancelTitle: .commonOk
            )
        case .closed, .loading, .editing, .saving, .deleting:
            nil
        }
    }
}

/// The chiaki-ng mark with the version under it in the bottom-right corner of the home screens, wherever the
/// library rail is docked.
///
/// Entering the Konami code's directions with a controller in this window spins the mark.
struct RootCornerLogo: View {
    /// The width of the mark and its version line.
    static let width: CGFloat = 150

    /// The gap between the mark and the window's trailing and bottom edges, before the screen's side inset.
    static let margin: CGFloat = 18

    /// How far from the window's trailing edge the mark reaches, so a bar along the bottom edge can stop
    /// short of it.
    ///
    /// - Parameter layout: The screen's layout traits.
    /// - Returns: The width in points.
    static func trailingExtent(for layout: ScreenLayout) -> CGFloat {
        width + margin + layout.sideInset
    }

    /// Whether the library is shown.
    let library: Bool

    /// The app's version.
    let version: String

    @State private var code = MenuCommandCode.konami
    @State private var spins = 0
    @State private var hostWindow: PlatformWindow?
    @Environment(\.screenLayout) private var layout

    /// The view.
    var body: some View {
        mark
            .background(WindowAccessor { hostWindow = $0 })
            .onPerformedMenuCommand { event in
                guard event.targets(hostWindow, keyWindow: WindowFocus.keyWindow),
                      code.advance(event.command) else {
                    return
                }
                spins += 1
            }
    }

    private var mark: some View {
        VStack(spacing: 9) {
            ChiakiLogo(
                size: library
                    ? 38
                    : 48,
                spins: spins
            )
            Text(version)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .fixedSize()
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .frame(width: Self.width)
        .opacity(
            library
                ? 0.75
                : 1
        )
        .padding(.trailing, Self.margin + layout.sideInset)
        .padding(.bottom, Self.margin)
        .streamChromeCorner(.bottomTrailing)
    }
}

/// The library screen of the root, with the last registration or account failure below it and the notice that
/// a console refused rest mode over it.
private struct RootLibraryScreen: View {
    /// The root.
    let store: StoreOf<RootFeature>

    /// The size of the window.
    let size: CGSize

    @Environment(\.screenLayout) private var layout
    @Environment(\.menuNavigator) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The library with the registration and account failures below it.
    var body: some View {
        // A real container, not a Group, so the lifecycle runs once for the library rather than for each layout
        ZStack {
            if TouchLayout.shown(on: layout, mode: navigator?.inputMode.mode) {
                MobileLibraryView(
                    store: store.scope(state: \.library, action: \.library),
                    settings: store.scope(state: \.settings, action: \.settings)
                )
                .transition(AppMotion.transition(reduced: reduceMotion))
            } else {
                classic
                    .transition(AppMotion.transition(reduced: reduceMotion))
            }
        }
        .modifier(LibraryLifecycle(store: store.scope(state: \.library, action: \.library)))
    }

    private var classic: some View {
        VStack(spacing: 18) {
            LibraryView(store: store.scope(state: \.library, action: \.library))
                .environment(\.cloudLibraryHeight, max(360, size.height - 190))
            if let failure = store.registrationFailure {
                Text(RegistrationFailureMessage.text(for: failure)).font(.caption).foregroundStyle(.red)
            }
            if let failure = store.accounts.operation.failure {
                CopyableErrorMessage(message: AccountsFailureMessage.text(for: failure), font: .callout)
            }
        }
        .frame(
            maxWidth: layout.isCompact
                ? .infinity
                : 1760
        )
        .frame(maxWidth: .infinity, minHeight: max(0, size.height - 80), alignment: .top)
        .padding(
            .top,
            layout.isCompact
                ? 0
                : 16
        )
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .overlay(alignment: .bottom) {
            if case .shown = store.stream.restNotice {
                RestRefusedNotice()
                    .padding(.bottom, 24)
                    .transition(.opacity)
            }
        }
    }
}

/// What a console stream shows while it starts: the title's layered art when it launches a title, or the
/// stream's loading steps, each with a way to leave.
private struct ConsoleStartingView: View {
    /// The root.
    let store: StoreOf<RootFeature>

    @Environment(\.streamStopTrace) private var stopTrace

    /// The loading screen of the stage the console stream is at.
    var body: some View {
        if let stage = store.state.loadingStage {
            let operation = stage == .waitingForVideo
                ? store.stream.progress
                : nil
            if let layers = store.state.titleLoadingArt {
                CloudLayeredLoadingView(
                    layers: layers,
                    title: store.recentlyPlayed.launch.title?.name ?? "",
                    status: stage.status,
                    operation: operation,
                    leaving: false,
                    cancel: {
                        leave(stage)
                    }
                )
                .transition(.opacity)
                .accessibilityIdentifier("console-layered-loading")
            } else {
                StreamLoadingView(
                    status: stage.status,
                    activeStep: stage.step,
                    stepCount: 4,
                    operation: operation,
                    cancel: {
                        leave(stage)
                    }
                )
            }
        } else {
            ProgressView(.appStreamConnecting)
        }
    }

    private func leave(_ stage: ConsoleLoadingStage) {
        stopTrace.record(.console, stage.cancelledFrom)
        store.send(.view(.leaveStream))
    }
}

/// Shows an `AlertState` as the app's controller-friendly confirmation card instead of a system alert.
///
/// The first button with the cancel role becomes the card's cancel button and the first other button its
/// confirm button, destructive when its role is. Choosing a button sends its action; dismissing the card in
/// any other way sends `nil`.
public struct AppAlertPresentation<Action: Equatable>: ViewModifier {
    /// The alert to show, or `nil` for none.
    public let alert: AlertState<Action>?

    /// An SF Symbol shown above the title.
    public let systemImage: String?

    /// Receives the chosen button's action, or `nil` when the card was dismissed without one.
    public let send: (Action?) -> Void

    /// Creates an app alert presentation.
    ///
    /// - Parameters:
    ///   - alert: The alert to show, or `nil` for none.
    ///   - systemImage: An SF Symbol shown above the title.
    ///   - send: Receives the chosen button's action, or `nil` when the card was dismissed without one.
    public init(alert: AlertState<Action>?, systemImage: String?, send: @escaping (Action?) -> Void) {
        self.alert = alert
        self.systemImage = systemImage
        self.send = send
    }

    /// Applies the presentation.
    ///
    /// - Parameter content: The view it is applied to.
    /// - Returns: The view with the presentation applied.
    public func body(content: Content) -> some View {
        content.appConfirmation(confirmation, confirm: confirm, cancel: cancel)
    }

    private var cancelButton: ButtonState<Action>? {
        alert?.buttons.first {
            $0.role == .cancel
        }
    }

    private var confirmButton: ButtonState<Action>? {
        alert?.buttons.first {
            $0.role != .cancel
        }
    }

    private var confirmation: AppConfirmation? {
        guard let alert else {
            return nil
        }
        return AppConfirmation(
            title: .verbatim(String(state: alert.title)),
            message: alert.message.map { .verbatim(String(state: $0)) },
            systemImage: systemImage,
            confirmTitle: confirmButton.map { .verbatim(String(state: $0.label)) },
            cancelTitle: cancelButton.map { .verbatim(String(state: $0.label)) } ?? .commonCancel,
            tone: confirmButton?.role == .destructive
                ? .destructive
                : .standard
        )
    }

    private func confirm() {
        guard let confirmButton else {
            send(nil)
            return
        }
        confirmButton.withAction(send)
    }

    private func cancel() {
        guard let cancelButton else {
            send(nil)
            return
        }
        cancelButton.withAction(send)
    }
}
