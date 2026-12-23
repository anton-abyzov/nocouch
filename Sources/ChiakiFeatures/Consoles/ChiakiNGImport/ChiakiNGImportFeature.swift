import ChiakiClients
import ChiakiModels
import ComposableArchitecture
import Foundation

/// Offers the consoles paired in chiaki-ng, shows them for review and imports them once the user confirms.
///
/// Nothing is saved before ``Action/View/confirm``. The state never holds a pairing key.
@Reducer
public struct ChiakiNGImportFeature {
    /// What the import shows.
    @ObservableState
    public struct State: Equatable {
        /// How far the import got.
        public enum Phase: Equatable, Sendable {
            /// The card is closed.
            case closed

            /// The consoles are shown and wait for confirmation.
            case reviewing

            /// The confirmed consoles are being saved.
            case importing(OperationID)

            /// The import ended with this report.
            case finished(ChiakiNGImportReport)

            /// Nothing was imported, for this reason.
            case failed(ChiakiNGImportFailure)
        }

        /// What chiaki-ng's settings held when they were last read, or `nil` when they could not be.
        public internal(set) var preview: ChiakiNGImportPreview?

        /// Why chiaki-ng's settings, which are there, could not be read.
        public internal(set) var checkFailure: ChiakiNGImportFailure?

        /// How far the import got.
        public internal(set) var phase = Phase.closed

        /// The known accounts.
        @SharedReader(.accounts) public var profiles

        /// The selected account.
        @SharedReader(.selectedAccount) public var selectedAccount

        /// Creates the state before chiaki-ng's settings were looked for.
        public init() {}

        /// Whether chiaki-ng is set up on this Mac, so the import is offered or can say why it is not possible.
        public var isOffered: Bool {
            preview?.isWorthShowing == true || checkFailure != nil
        }

        /// Whether the card is shown.
        public var isPresented: Bool {
            phase != .closed
        }

        /// The selected account the consoles would be added to because chiaki-ng's settings name none.
        public var fallbackProfile: RegistrationFlow.Profile? {
            guard let preview, preview.account != .found else {
                return nil
            }
            return profiles.first { $0.id == selectedAccount }
        }

        /// Whether the user must add an account id before anything can be imported.
        public var needsAccountID: Bool {
            guard let preview, hasNewConsoles else {
                return false
            }
            return preview.account != .found && fallbackProfile == nil
        }

        /// Whether confirming would import anything.
        public var canConfirm: Bool {
            phase == .reviewing && hasNewConsoles && !needsAccountID
        }

        private var hasNewConsoles: Bool {
            preview?.consoles.contains { $0.standing == .new } == true
        }
    }

    /// Everything the import reacts to.
    public enum Action: Equatable {
        /// Looks for chiaki-ng's settings, unless the card is open.
        case check

        /// chiaki-ng's settings were read.
        case checked(Result<ChiakiNGImportPreview, ChiakiNGImportFailure>)

        /// The import ended.
        case importFinished(OperationID, Result<ChiakiNGImportReport, ChiakiNGImportFailure>)

        /// Something the user did.
        case view(View)

        /// What the parent is told.
        case delegate(Delegate)

        /// What the user did.
        @CasePathable
        public enum View: Equatable {
            /// Shows the consoles that can be imported.
            case open

            /// Imports them.
            case confirm

            /// Closes the card; ignored while the consoles are being saved.
            case close

            /// Goes to the account id screen.
            case enterAccountID
        }

        /// What the import reports to its parent.
        @CasePathable
        public enum Delegate: Equatable {
            /// The user closed the report of consoles that were imported under this profile.
            case imported(AccountProfile)

            /// The user wants to add an account id first.
            case accountIDRequested
        }
    }

    private enum CancelID {
        case check
    }

    @Dependency(\.chiakiNGImport) private var client
    @Dependency(\.uuid) private var uuid

    /// Creates the reducer.
    public init() {}

    /// The reducer.
    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .check:
                guard !state.isPresented else {
                    return .none
                }
                return .run { [client, profile = state.selectedAccount] send in
                    await send(.checked(client.preview(profile)))
                }
                .cancellable(id: CancelID.check, cancelInFlight: true)
            case .checked(let result):
                guard !state.isPresented else {
                    return .none
                }
                switch result {
                case .success(let preview):
                    state.preview = preview
                    state.checkFailure = nil
                case .failure(let failure):
                    state.preview = nil
                    state.checkFailure = failure == .notFound
                        ? nil
                        : failure
                }
                return .none
            case let .importFinished(id, result):
                guard state.phase == .importing(id) else {
                    return .none
                }
                switch result {
                case .success(let report):
                    state.phase = .finished(report)
                case .failure(let failure):
                    state.phase = .failed(failure)
                }
                return .none
            case .view(let view):
                return reduce(view, state: &state)
            case .delegate:
                return .none
            }
        }
    }

    private func reduce(_ view: Action.View, state: inout State) -> Effect<Action> {
        switch view {
        case .open:
            guard state.phase == .closed, state.isOffered else {
                return .none
            }
            state.phase = state.checkFailure.map(State.Phase.failed) ?? .reviewing
            return .cancel(id: CancelID.check)
        case .confirm:
            return confirm(&state)
        case .close:
            switch state.phase {
            case .closed, .importing:
                return .none
            case .reviewing, .failed:
                state.phase = .closed
                return .send(.check)
            case .finished(let report):
                state.phase = .closed
                guard let profile = report.profile else {
                    return .send(.check)
                }
                return .concatenate(.send(.delegate(.imported(profile))), .send(.check))
            }
        case .enterAccountID:
            guard state.phase == .reviewing, state.needsAccountID else {
                return .none
            }
            state.phase = .closed
            return .send(.delegate(.accountIDRequested))
        }
    }

    private func confirm(_ state: inout State) -> Effect<Action> {
        guard state.canConfirm, let preview = state.preview else {
            return .none
        }
        let id = OperationID(uuid: uuid())
        let request = ChiakiNGImportRequest(
            consoles: Set(preview.consoles.map(\.id)),
            fallbackProfile: state.fallbackProfile?.id,
            newProfile: uuid(),
            newProfileName: String(localized: .accountsAccountIdDefaultName)
        )
        state.phase = .importing(id)
        return .run { [client] send in
            await send(.importFinished(id, client.importConsoles(request)))
        }
    }
}
