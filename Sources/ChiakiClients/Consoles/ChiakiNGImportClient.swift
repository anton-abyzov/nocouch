import ChiakiModels
import ComposableArchitecture
import Foundation

/// Imports the consoles paired in the Qt app chiaki-ng from its settings file.
///
/// The live value, in `ChiakiClientsLive`, only ever reads the file. Nothing it returns holds a pairing key,
/// and nothing is saved before ``importConsoles`` is called with what the user confirmed.
public struct ChiakiNGImportClient: Sendable {
    /// Reads what could be imported. The profile is the one used when the settings name no account.
    public var preview: @Sendable (_ fallbackProfile: UUID?) async -> Result<ChiakiNGImportPreview, ChiakiNGImportFailure>

    /// Reads the file again and saves the consoles the user confirmed. A saved pairing is never replaced.
    public var importConsoles: @Sendable (
        _ request: ChiakiNGImportRequest
    ) async -> Result<ChiakiNGImportReport, ChiakiNGImportFailure>

    /// Creates a client from its operations.
    ///
    /// - Parameters:
    ///   - preview: Reads what could be imported.
    ///   - importConsoles: Saves the confirmed consoles.
    public init(
        preview: @escaping @Sendable (UUID?) async -> Result<ChiakiNGImportPreview, ChiakiNGImportFailure>,
        importConsoles: @escaping @Sendable (
            ChiakiNGImportRequest
        ) async -> Result<ChiakiNGImportReport, ChiakiNGImportFailure>
    ) {
        self.preview = preview
        self.importConsoles = importConsoles
    }
}

extension ChiakiNGImportClient: TestDependencyKey {
    /// Finds no chiaki-ng settings, and reports an issue when a test imports without overriding it.
    public static let testValue = ChiakiNGImportClient(
        preview: { _ in
            .failure(.notFound)
        },
        importConsoles: { _ in
            reportIssue("ChiakiNGImportClient.importConsoles is unimplemented")
            return .failure(.notFound)
        }
    )
}

extension DependencyValues {
    /// Imports consoles from chiaki-ng's settings.
    public var chiakiNGImport: ChiakiNGImportClient {
        get {
            self[ChiakiNGImportClient.self]
        }
        set {
            self[ChiakiNGImportClient.self] = newValue
        }
    }
}
