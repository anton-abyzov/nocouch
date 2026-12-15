import ChiakiModels
import ComposableArchitecture
import DesignSystem
import MenuFocus
import PlatformUI
import SwiftUI

/// The console editor sheet: rename the console, change its local address, set it to connect at launch,
/// forget its saved login PIN, pick the Takion version it streams with, delete it, or save the draft.
public struct ConsoleEditor: View {
    /// Routes controller moves to the handler this sheet registers.
    @Environment(\.menuNavigator) var navigator
    /// A controller focus stop of the editor.
    public enum Field: Hashable {
        /// The Close button, the name and address fields, the connect-at-launch toggle, the Forget PIN
        /// button, the Takion version picker, and the Delete, Cancel and Save buttons.
        case close, name, address, connectAtLaunch, forgetLoginPIN, takionVersion, delete, cancel, save
    }
    /// The focused stop.
    @MenuFocusState var focusedField: Field?
    @Environment(\.streamerMode) private var streamerMode
    /// The window hosting the sheet, so the focus handler only acts on controller input aimed at it.
    @State var hostWindow: PlatformWindow?
    /// The registration of the controller focus-move handler, removed when the sheet disappears.
    @State var focusHandlerID: MenuHandlerID?
    /// The edited values, as the editor feature holds them.
    public let draft: ConsoleDraft
    /// Reports a typed name.
    public let nameChanged: (String) -> Void
    /// Reports a typed address.
    public let addressChanged: (String) -> Void
    /// Reports a change of the connect-at-launch toggle.
    public let connectAtLaunchChanged: (Bool) -> Void
    /// Reports a change of the Takion version; automatic lets the build choose.
    public var takionVersionChanged: (UInt32) -> Void = { _ in }
    /// Marks the saved login PIN to be forgotten on save.
    public let forgetLoginPIN: () -> Void
    /// Closes the editor without saving.
    public let cancel: () -> Void
    /// Saves the draft.
    public let save: () -> Void
    /// Asks to delete the console.
    public let delete: () -> Void

    @Environment(\.screenLayout) private var screenLayout
    @Environment(\.inputMode) private var inputMode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder private var layout: some View {
        if screenLayout.isCompact {
            VStack(alignment: .leading, spacing: 14) {
                heading
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 16) {
                            identity
                            connections
                            launch
                            streaming
                            details
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    // A controller's moves bring the focused row into view
                    .onChange(of: focusedField) { _, field in
                        guard inputMode == .controller, let field, column.contains(field) else {
                            return
                        }
                        withAnimation(AppMotion.animation(reduced: reduceMotion)) {
                            proxy.scrollTo(field, anchor: .center)
                        }
                    }
                }
                actions
            }
            .padding(18)
        } else {
            VStack(alignment: .leading, spacing: 24) {
                heading
                identity
                connections
                launch
                streaming
                details
                actions
            }
            .padding(30)
        }
    }

    public var body: some View {
        layout
            .background(WindowAccessor { hostWindow = $0 })
            .onAppear {
                registerFocusHandler()
                focusInitialField()
            }
            .onDisappear {
                if let focusHandlerID {
                    navigator?.handlers.unregister(focusHandlerID)
                    self.focusHandlerID = nil
                }
            }
    }

    private var heading: some View {
        return HStack(spacing: 18) {
            ConsoleArtwork(height: 82, kind: consoleKind)
                .frame(width: 70)
            VStack(alignment: .leading, spacing: 4) {
                Text(.consolesEditorTitle)
                    .font(.title2.bold())
                Text(consoleKind == .ps5
                    ? .consolesKindPs5
                    : .consolesKindPs4)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            FocusButton(action: cancel) {
                Image(systemName: "xmark")
                    .frame(width: 24, height: 24)
            }
            .glassControlStyle()
            .focusBorderShape(.circle)
            .menuFocused($focusedField, equals: .close)
            .keyboardShortcut(.cancelAction)
            .help(.consolesEditorClose)
            .accessibilityLabel(.consolesEditorClose)
        }
    }

    private var identity: some View {
        editorSection(.consolesEditorIdentity) {
            editorField(
                .consolesEditorName,
                value: draft.name,
                prompt: .consolesEditorNamePrompt,
                focus: .name,
                changed: nameChanged
            )
        }
    }

    private var connections: some View {
        editorSection(.consolesEditorConnections) {
            VStack(spacing: 12) {
                editorField(
                    .consolesEditorLocalAddress,
                    value: draft.address,
                    prompt: .consolesEditorAddressPrompt,
                    focus: .address,
                    changed: addressChanged
                )
                HStack(spacing: 10) {
                    capability(.consolesEditorLocal, icon: "wifi", available: true)
                    capability(.consolesEditorRemote, icon: "globe", available: draft.remoteAvailable)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
    }

    @ViewBuilder private var details: some View {
        if let hardwareID = draft.hardwareID {
            editorSection(.consolesEditorDetails) {
                editorRow(.consolesEditorHardwareID) {
                    Text(StreamerMode.identifier(hardwareID, enabled: streamerMode))
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: screenLayout.controlSpacing) {
            FocusButton(
                .consolesCardDeleteConsole,
                systemImage: AppIcon.deleteAccount.rawValue,
                role: .destructive
            ) {
                delete()
            }
            .glassControlStyle()
            .menuFocused($focusedField, equals: .delete)
            Spacer()
            FocusButton(.commonCancel, action: cancel)
                .glassControlStyle()
                .menuFocused($focusedField, equals: .cancel)
                .keyboardShortcut(.cancelAction)
            FocusButton(.consolesEditorSaveChanges, action: save)
                .glassProminentControlStyle()
                .menuFocused($focusedField, equals: .save)
                .keyboardShortcut(.defaultAction)
                .disabled(!valid)
        }
    }

    /// The width of the label column beside a field when the row has room for it.
    static let labelWidth: CGFloat = 120

    /// A labelled editor row: the label in its column beside the content when that fits, and above it
    /// otherwise.
    ///
    /// - Parameters:
    ///   - label: The row's caption.
    ///   - content: The field, status or value the row holds.
    /// - Returns: The row.
    func editorRow<Content: View>(
        _ label: LocalizedStringResource,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let content = content()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) {
                Text(label)
                    .foregroundStyle(.secondary)
                    .frame(width: Self.labelWidth, alignment: .leading)
                content
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 18) {
                    content
                }
            }
        }
    }

    /// A titled, rounded group of editor rows.
    ///
    /// - Parameters:
    ///   - title: The caption above the group.
    ///   - content: The rows.
    /// - Returns: The section.
    public func editorSection<Content: View>(
        _ title: LocalizedStringResource,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
            content()
                .background(.primary.opacity(0.055), in: .rect(cornerRadius: 14))
                .overlay {
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(.primary.opacity(0.09), lineWidth: 1)
                }
        }
    }

    private func editorField(
        _ label: LocalizedStringResource,
        value: String,
        prompt: LocalizedStringResource,
        focus focusTarget: Field,
        changed: @escaping (String) -> Void
    ) -> some View {
        let binding = Binding(
            get: { value },
            set: { changed($0) }
        )
        return editorRow(label) {
            TextField(
                prompt,
                text: binding
            )
            .textFieldStyle(.plain)
            .frame(idealWidth: Self.fieldIdealWidth)
            .streamerHiddenField(value, active: focusTarget == .address)
            .menuFocusBinding($focusedField, equals: focusTarget)
            .controllerKeyboard(
                title: label,
                text: binding,
                isFocused: focusedField == focusTarget
            )
        }
        .padding(12)
        .overlay {
            if inputMode.shows(focusedField == focusTarget) {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Palette.accent, lineWidth: 2)
            }
        }
        .id(focusTarget)
    }

    /// The width a field asks for beside its label, so the row stacks only when the card is narrower than
    /// both, not when the typed text grows.
    static let fieldIdealWidth: CGFloat = 220

    private func capability(_ label: LocalizedStringResource, icon: String, available: Bool) -> some View {
        HStack(spacing: 10) {
            Label(label, systemImage: icon)
                .fontWeight(.medium)
            Spacer()
            Text(capabilityStatus(available))
                .font(.caption.weight(.semibold))
                .foregroundStyle(capabilityColor(available))
            Image(systemName: capabilityIcon(available))
                .foregroundStyle(capabilityColor(available))
        }
        .padding(12)
        .background(.white.opacity(0.08), in: .rect(cornerRadius: 11))
    }

    private var consoleKind: RegistrationFlow.ConsoleKind {
        if draft.generation == RegistrationFlow.ConsoleKind.ps4.rawValue {
            return .ps4
        }
        return .ps5
    }

    private func capabilityStatus(_ available: Bool) -> LocalizedStringResource {
        if available {
            return .consolesDiscoveredReady
        }
        return .consolesEditorCapabilityNotSetUp
    }

    private func capabilityIcon(_ available: Bool) -> String {
        if available {
            return "checkmark.circle.fill"
        }
        return "minus.circle"
    }

    private func capabilityColor(_ available: Bool) -> Color {
        if available {
            return .green
        }
        return .secondary
    }

    /// Whether the draft can be saved: a name of up to 100 characters and an address of up to 253 bytes
    /// without
    /// whitespace.
    public var valid: Bool {
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = draft.address.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && name.count <= 100 && !address.isEmpty
            && address.utf8.count <= 253
            && !address.contains(where: {
                $0.isWhitespace
            })
    }
}

extension ConsoleEditor {
    /// The bottom row of buttons, left to right; Save is left out while the draft is invalid.
    public var actionRow: [Field] {
        valid
            ? [.delete, .cancel, .save]
            : [.delete, .cancel]
    }

    /// Registers the handler that moves focus on controller input aimed at the editor's window, unless text
    /// is
    /// being edited.
    public func registerFocusHandler() {
        guard focusHandlerID == nil else {
            return
        }
        focusHandlerID = navigator?.handlers.registerFocusMove { window, direction in
            guard window === hostWindow,
                  !(navigator?.inputGate.isBlocking ?? false),
                  !(navigator?.isTrackingMenu ?? false),
                  !(navigator?.isEditingText(in: window) ?? false) else {
                return false
            }
            move(direction)
            return true
        }
    }

    /// Focuses the name field once the sheet is on screen, retrying briefly until focus sticks.
    public func focusInitialField() {
        Task { @MainActor in
            for attempt in 0..<20 {
                await Task.yield()
                guard focusHandlerID != nil, hostWindow.map({ WindowFocus($0).isOnScreen }) != false else {
                    return
                }
                if attempt == 0 {
                    focusedField = .name
                } else if focusedField != nil {
                    return
                } else {
                    if let window = hostWindow {
                        navigator?.resignFocus(in: window)
                    }
                    focusedField = .name
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    private func move(_ direction: MenuMoveDirection) {
        guard let current = focusedField else {
            focusedField = .name
            return
        }
        switch direction {
        case .up, .down:
            moveVertically(from: current, down: direction == .down)
        case .left, .right:
            moveHorizontally(from: current, right: direction == .right)
        @unknown default:
            break
        }
    }

    /// The vertical column of stops above the button row; Forget PIN is included only while a PIN is saved,
    /// and the Takion version only for a console whose hardware id is known.
    public var column: [Field] {
        (draft.loginPIN == .saved
            ? [.close, .name, .address, .connectAtLaunch, .forgetLoginPIN]
            : [.close, .name, .address, .connectAtLaunch])
            + (draft.hardwareID == nil
                ? []
                : [.takionVersion])
    }

    private func moveVertically(from current: Field, down: Bool) {
        if actionRow.contains(current) {
            if !down {
                focusedField = column.last
            }
            return
        }
        guard let index = column.firstIndex(of: current) else {
            return
        }
        if down {
            focusedField = index + 1 < column.count
                ? column[index + 1]
                : actionRow.last
        } else if index > 0 {
            focusedField = column[index - 1]
        }
    }

    private func moveHorizontally(from current: Field, right: Bool) {
        if current == .takionVersion {
            takionVersionChanged(Self.takionVersion(after: draft.takionVersion, forward: right))
            return
        }
        guard let index = actionRow.firstIndex(of: current) else {
            return
        }
        let next = right
            ? index + 1
            : index - 1
        if actionRow.indices.contains(next) {
            focusedField = actionRow[next]
        }
    }
}

extension ConsoleEditor {
    /// The Launch section: the connect-at-launch toggle and the login PIN status with its Forget PIN button.
    public var launch: some View {
        editorSection(.consolesEditorLaunch) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(.consolesEditorConnectAtLaunch, isOn: Binding(
                        get: { draft.connectAtLaunch },
                        set: { connectAtLaunchChanged($0) }
                    ))
                    .toggleStyle(AccentCheckboxToggleStyle(focusable: false))
                    .menuFocusable()
                    .menuFocusBinding($focusedField, equals: .connectAtLaunch)
                    .focusEffectDisabled()
                    .onMenuKeyPress(keys: [.return, .space], phases: .down) { _ in
                        connectAtLaunchChanged(!draft.connectAtLaunch)
                        return .handled
                    }
                    .environment(\.menuItemFocused, focusedField == .connectAtLaunch)
                    .id(Field.connectAtLaunch)
                    Text(.consolesEditorConnectAtLaunchDetail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 23)
                }
                editorRow(.consolesEditorLoginPIN) {
                    Text(loginPINStatus)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if draft.loginPIN == .saved {
                        FocusButton(.consolesEditorForgetPIN) {
                            focusedField = .connectAtLaunch
                            forgetLoginPIN()
                        }
                        .glassControlStyle()
                        .controlSize(.small)
                        .menuFocused($focusedField, equals: .forgetLoginPIN)
                        .id(Field.forgetLoginPIN)
                        .accessibilityHint(.consolesEditorForgetPINHint)
                    }
                }
            }
            .padding(12)
        }
    }

    /// The Takion versions the picker offers, Automatic first.
    static let takionVersionChoices = [ConsoleTakionVersions.automatic] + ConsoleTakionVersions.choices

    /// The version Left or Right moves the picker to, stopping at either end.
    ///
    /// - Parameters:
    ///   - version: The version picked now.
    ///   - forward: Whether to move to the next version rather than the one before.
    /// - Returns: The version to pick.
    static func takionVersion(after version: UInt32, forward: Bool) -> UInt32 {
        let index = takionVersionChoices.firstIndex(of: version) ?? 0
        let next = min(max(index + (forward
                ? 1
                : -1), 0), takionVersionChoices.count - 1)
        return takionVersionChoices[next]
    }

    /// The Streaming section: the Takion version this console streams with, kept by its hardware id, so it is
    /// left out for a console never reached.
    @ViewBuilder public var streaming: some View {
        if draft.hardwareID != nil {
            streamingSection
        }
    }

    private var streamingSection: some View {
        editorSection(.consolesEditorStreaming) {
            VStack(alignment: .leading, spacing: 4) {
                editorRow(.consolesEditorTakionVersion) {
                    Picker(selection: Binding(
                        get: { draft.takionVersion },
                        set: { takionVersionChanged($0) }
                    )) {
                        ForEach(Self.takionVersionChoices, id: \.self) { version in
                            Text(Self.takionVersionTitle(version)).tag(version)
                        }
                    } label: {
                        Text(.consolesEditorTakionVersion)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .menuFocusable()
                    .focusEffectDisabled()
                    .menuFocusBinding($focusedField, equals: .takionVersion)
                    .onMenuKeyPress(keys: [.return, .space], phases: .down) { _ in
                        let next = Self.takionVersion(after: draft.takionVersion, forward: true)
                        takionVersionChanged(next == draft.takionVersion
                            ? ConsoleTakionVersions.automatic
                            : next)
                        return .handled
                    }
                    .environment(\.menuItemFocused, focusedField == .takionVersion)
                    .id(Field.takionVersion)
                }
                Text(.consolesEditorTakionVersionDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .overlay {
                if inputMode.shows(focusedField == .takionVersion) {
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(Palette.accent, lineWidth: 2)
                }
            }
        }
    }

    /// A Takion version as the picker names it.
    ///
    /// - Parameter version: The version, or automatic.
    /// - Returns: The title.
    static func takionVersionTitle(_ version: UInt32) -> LocalizedStringResource {
        version == ConsoleTakionVersions.automatic
            ? .consolesEditorTakionAutomatic
            : .consolesEditorTakionVersionNumber(version: Int(version))
    }

    private var loginPINStatus: LocalizedStringResource {
        switch draft.loginPIN {
        case .none:
            .consolesEditorPinNotSaved
        case .saved:
            .consolesEditorPinSaved
        case .forgotten:
            .consolesEditorPinForgotten
        }
    }
}

/// The console editor presented as the root's `consoleEditor` destination, over a dimmed screen.
///
/// It shows the editor card while there is a draft; the deletion question and failures are shown by the
/// root's confirmation card.
public struct ConsoleEditorModal: View {
    /// The presented editor.
    public let store: StoreOf<ConsoleEditorFeature>

    /// The size of the window the modal is centred in.
    public let size: CGSize

    @Environment(\.screenLayout) private var layout

    /// Creates a console editor modal.
    ///
    /// - Parameters:
    ///   - store: The presented editor.
    ///   - size: The size of the window the modal is centred in.
    public init(store: StoreOf<ConsoleEditorFeature>, size: CGSize) {
        self.store = store
        self.size = size
    }

    /// The view.
    public var body: some View {
        if let draft = store.flow.draft {
            ZStack {
                Dimming.light.color
                    .contentShape(Rectangle())
                    .onTapGesture {
                        store.send(.view(.cancel))
                    }
                    .accessibilityLabel(.consolesEditorDismiss)
                ConsoleEditor(
                    draft: draft,
                    nameChanged: {
                        store.send(.view(.setName($0)))
                    },
                    addressChanged: {
                        store.send(.view(.setAddress($0)))
                    },
                    connectAtLaunchChanged: {
                        store.send(.view(.setConnectAtLaunch($0)))
                    },
                    takionVersionChanged: {
                        store.send(.view(.setTakionVersion($0)))
                    },
                    forgetLoginPIN: {
                        store.send(.view(.forgetLoginPIN))
                    },
                    cancel: {
                        store.send(.view(.cancel))
                    },
                    save: {
                        store.send(.view(.confirm))
                    },
                    delete: {
                        store.send(.view(.delete))
                    }
                )
                .frame(maxWidth: cardWidth)
                .menuFocusSection()
                .modalCard(.app)
            }
            .ignoresSafeArea(.container)
        }
    }

    /// The margin a card that spans the window keeps from its sides.
    static let fillMargin: CGFloat = 16

    private var cardWidth: CGFloat {
        if layout.sheetsFillWidth {
            return max(0, size.width - 2 * max(Self.fillMargin, layout.sideInset))
        }
        return min(620, max(0, size.width - 40))
    }
}
