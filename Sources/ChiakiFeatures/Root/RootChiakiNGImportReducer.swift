import ComposableArchitecture
import Foundation

/// Carries out what the import from chiaki-ng asks of the application.
///
/// The profile the consoles were imported under is adopted the way a signed-in account is, which selects it
/// and shows the library, and the pairings are read again.
struct RootChiakiNGImportReducer: Reducer {
    /// The application's state.
    typealias State = RootFeature.State

    /// Everything the application reacts to.
    typealias Action = RootFeature.Action

    /// Reacts to the import's requests.
    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .chiakiNGImport(.delegate(.imported(let profile))):
                return .concatenate(
                    .send(.accounts(.adopt(profile))),
                    .send(.consoleCatalog(.load))
                )
            case .chiakiNGImport(.delegate(.accountIDRequested)):
                return .send(.view(.chooseAccountID))
            default:
                return .none
            }
        }
    }
}
