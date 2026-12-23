#if os(macOS)
    import ChiakiModels
    import ComposableArchitecture
    import DesignSystem
    import MenuFocus
    import PlatformUI
    import SwiftUI

    /// Looks for chiaki-ng's consoles while an entry screen can offer them, and shows the card over it.
    struct ChiakiNGImportPresentation: ViewModifier {
        /// The import.
        let store: StoreOf<ChiakiNGImportFeature>

        /// Whether the shown screen offers the import.
        let offered: Bool

        /// Shows the card over the screen, which takes no input meanwhile.
        ///
        /// - Parameter content: The entry screen.
        /// - Returns: The screen with the card over it while the import is presented.
        func body(content: Content) -> some View {
            content
                .disabled(store.isPresented)
                .overlay {
                    if store.isPresented {
                        ZStack {
                            Dimming.light.color
                                .contentShape(Rectangle())
                                .accessibilityHidden(true)
                            ChiakiNGImportCard(store: store)
                                .frame(maxWidth: 560)
                                .menuFocusSection()
                                .modalCard(.app)
                        }
                        .ignoresSafeArea(.container)
                    }
                }
                .task(id: offered) {
                    if offered {
                        store.send(.check)
                    }
                }
        }
    }

    /// The import card: the consoles found, what cannot be imported, and the result once the user confirmed.
    ///
    /// A console is shown by nickname and generation only.
    struct ChiakiNGImportCard: View {
        /// A button of the card.
        enum Stop: Hashable {
            /// Closes the card.
            case close

            /// Imports the consoles or goes to the account id screen.
            case primary
        }

        /// The import.
        let store: StoreOf<ChiakiNGImportFeature>

        @Environment(\.menuNavigator) private var navigator
        @MenuFocusState private var focus: Stop?
        @State private var hostWindow: PlatformWindow?

        /// The card.
        var body: some View {
            VStack(alignment: .leading, spacing: 18) {
                Text(title).font(.title2.bold())
                ScrollView(.vertical) {
                    details
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 420)
                .fixedSize(horizontal: false, vertical: true)
                buttons
            }
            .padding(28)
            .background(WindowAccessor { hostWindow = $0 })
            .onAppear {
                focus = .close
            }
            .menuHandlers(
                move: { window, direction in
                    guard window === hostWindow else {
                        return false
                    }
                    move(direction)
                    return true
                },
                back: { window in
                    guard window === hostWindow else {
                        return false
                    }
                    store.send(.view(.close))
                    return true
                }
            )
        }

        private var title: LocalizedStringResource {
            switch store.phase {
            case .closed, .reviewing, .importing, .failed:
                .consolesChiakiImportAction
            case .finished(let report):
                report.importedCount == 0
                    ? .consolesChiakiImportNothingImported
                    : .consolesChiakiImportImported(count: report.importedCount)
            }
        }

        @ViewBuilder private var details: some View {
            switch store.phase {
            case .closed:
                EmptyView()
            case .reviewing, .importing:
                if let preview = store.preview {
                    review(preview)
                }
            case .finished(let report):
                result(report)
            case .failed(let failure):
                note(ChiakiNGImportMessage.text(for: failure))
            }
        }

        private func review(_ preview: ChiakiNGImportPreview) -> some View {
            VStack(alignment: .leading, spacing: 14) {
                note(.consolesChiakiImportReadsOnly)
                ForEach(preview.consoles) { console in
                    row(console.name, console.kind, ChiakiNGImportMessage.text(for: console.standing))
                }
                if store.needsAccountID {
                    note(.consolesChiakiImportNeedsAccount)
                } else if let profile = store.fallbackProfile {
                    note(.consolesChiakiImportFallback(profile: profile.name))
                }
                problems(preview.problems)
            }
        }

        private func result(_ report: ChiakiNGImportReport) -> some View {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(report.consoles) { console in
                    row(console.name, console.kind, ChiakiNGImportMessage.text(for: console.outcome))
                }
                if let profile = report.profile {
                    note(report.owner == .accountInFile
                        ? .consolesChiakiImportOwnerInFile(profile: profile.name)
                        : .consolesChiakiImportOwnerChosen(profile: profile.name))
                    note(.consolesChiakiImportReach)
                }
                problems(report.problems)
            }
        }

        @ViewBuilder private func problems(_ problems: [ChiakiNGImportProblem]) -> some View {
            if !problems.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(.consolesChiakiImportNotImported)
                        .font(.callout.weight(.semibold))
                    ForEach(problems.indices, id: \.self) { index in
                        note(ChiakiNGImportMessage.text(for: problems[index]))
                    }
                }
            }
        }

        private func row(
            _ name: String,
            _ kind: ConsoleKind,
            _ status: LocalizedStringResource
        ) -> some View {
            HStack(spacing: 14) {
                ConsoleArtwork(
                    height: 44,
                    kind: kind == .ps5
                        ? .ps5
                        : .ps4
                )
                .frame(width: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: name).font(.headline).lineLimit(1)
                    Text(kind == .ps5
                        ? .consolesKindPs5
                        : .consolesKindPs4)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                Text(status)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .background(.primary.opacity(0.055), in: .rect(cornerRadius: 14))
            .accessibilityElement(children: .combine)
        }

        private func note(_ text: LocalizedStringResource) -> some View {
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        private var buttons: some View {
            HStack(spacing: 12) {
                if case .importing = store.phase {
                    ProgressView().controlSize(.small)
                }
                Spacer()
                FocusButton(closeTitle) {
                    store.send(.view(.close))
                }
                .glassControlStyle()
                .menuFocused($focus, equals: .close)
                .keyboardShortcut(.cancelAction)
                .disabled(isImporting)
                if store.phase == .reviewing, store.needsAccountID {
                    FocusButton(.consolesChiakiImportEnterAccount) {
                        store.send(.view(.enterAccountID))
                    }
                    .glassProminentControlStyle()
                    .menuFocused($focus, equals: .primary)
                } else if store.canConfirm {
                    FocusButton(.consolesChiakiImportConfirm) {
                        store.send(.view(.confirm))
                    }
                    .glassProminentControlStyle()
                    .menuFocused($focus, equals: .primary)
                }
            }
            .controlSize(.large)
        }

        private var closeTitle: LocalizedStringResource {
            store.canConfirm || store.needsAccountID && store.phase == .reviewing
                ? .commonCancel
                : .commonDone
        }

        private var isImporting: Bool {
            if case .importing = store.phase {
                return true
            }
            return false
        }

        private func move(_ direction: MenuMoveDirection) {
            let hasPrimary = store.canConfirm || store.needsAccountID && store.phase == .reviewing
            switch direction {
            case .right where hasPrimary:
                focus = .primary
            default:
                focus = focus == .primary && direction != .left
                    ? .primary
                    : .close
            }
        }
    }

    /// The import's standings, outcomes, problems and failures in words.
    enum ChiakiNGImportMessage {
        /// What importing a console would do.
        ///
        /// - Parameter standing: The console's standing.
        /// - Returns: The text.
        static func text(for standing: ChiakiNGImportPreview.Standing) -> LocalizedStringResource {
            switch standing {
            case .new:
                .consolesChiakiImportReady
            case .alreadyImported:
                .consolesChiakiImportAlready
            case .keepsExisting:
                .consolesChiakiImportKeepsExisting
            case .differentKind:
                .consolesChiakiImportDifferentKind
            }
        }

        /// What happened to a console.
        ///
        /// - Parameter outcome: The outcome.
        /// - Returns: The text.
        static func text(for outcome: ChiakiNGImportReport.Outcome) -> LocalizedStringResource {
            switch outcome {
            case .imported:
                .consolesChiakiImportDone
            case .alreadyImported:
                .consolesChiakiImportAlready
            case .keptExisting:
                .consolesChiakiImportKeepsExisting
            case .differentKind:
                .consolesChiakiImportDifferentKind
            case .failed:
                .consolesChiakiImportFailed
            }
        }

        /// What is not imported, and why.
        ///
        /// - Parameter problem: The problem.
        /// - Returns: The text.
        static func text(for problem: ChiakiNGImportProblem) -> LocalizedStringResource {
            switch problem {
            case let .console(name, reason):
                text(for: reason, name: name ?? String(localized: .consolesChiakiImportUnnamed))
            case .tooManyConsoles(let ignored):
                .consolesChiakiImportTooMany(count: ignored)
            case .loginPasscode(let name):
                .consolesChiakiImportPasscode(name: name)
            case .addresses(let count):
                .consolesChiakiImportAddresses(count: count)
            case .otherProfiles(let count):
                .consolesChiakiImportOtherProfiles(count: count)
            }
        }

        /// Why nothing was imported.
        ///
        /// - Parameter failure: The failure.
        /// - Returns: The text.
        static func text(for failure: ChiakiNGImportFailure) -> LocalizedStringResource {
            switch failure {
            case .notFound:
                .consolesChiakiImportFailureNotFound
            case .unreadable:
                .consolesChiakiImportFailureUnreadable
            case .malformed:
                .consolesChiakiImportFailureMalformed
            case .changed:
                .consolesChiakiImportFailureChanged
            case .accountNeeded:
                .consolesChiakiImportNeedsAccount
            case .storage:
                .consolesChiakiImportFailureStorage
            }
        }

        private static func text(
            for reason: ChiakiNGImportProblem.ConsoleReason,
            name: String
        ) -> LocalizedStringResource {
            switch reason {
            case .unknownType:
                .consolesChiakiImportUnknownType(name: name)
            case .hardwareID:
                .consolesChiakiImportHardware(name: name)
            case .pairingKeys:
                .consolesChiakiImportKeys(name: name)
            case .replaced:
                .consolesChiakiImportReplaced(name: name)
            }
        }
    }
#endif
