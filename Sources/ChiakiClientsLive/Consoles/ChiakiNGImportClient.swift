import ChiakiClients
import ChiakiCoreBridge
import ChiakiDiagnostics
import ChiakiModels
import ChiakiPersistence
import ComposableArchitecture
import Foundation

extension ChiakiNGImportClient {
    /// The import over ``AccountService``, reading the settings file of this user's chiaki-ng.
    ///
    /// Only counts and outcomes are logged, never a name, an id or a key.
    ///
    /// - Parameters:
    ///   - service: The service that owns the open database and core.
    ///   - file: chiaki-ng's settings file.
    /// - Returns: The live client.
    public static func live(
        _ service: AccountService,
        file: URL = ChiakiNGSettingsReader.defaultFile
    ) -> ChiakiNGImportClient {
        let importer = ChiakiNGImporter(service: service, file: file)
        return ChiakiNGImportClient(
            preview: { fallback in
                do throws(ChiakiNGImportFailure) {
                    let preview = try await importer.preview(fallback: fallback)
                    await log(.info, "\(preview.consoles.count) console(s) can be read, "
                        + "\(preview.problems.count) note(s)")
                    return .success(preview)
                } catch {
                    if error != .notFound {
                        await log(.warning, "the settings could not be offered (\(error))")
                    }
                    return .failure(error)
                }
            },
            importConsoles: { request in
                do throws(ChiakiNGImportFailure) {
                    let report = try await importer.run(request)
                    let (imported, all) = (report.importedCount, report.consoles.count)
                    await log(.info, "imported \(imported) of \(all) console(s)")
                    return .success(report)
                } catch {
                    await log(.error, "nothing was imported (\(error))")
                    return .failure(error)
                }
            }
        )
    }

    private static func log(_ level: LogLevel, _ message: String) async {
        @Dependency(\.logger) var logger
        await logger.log(.diagnostic(.registration, level, "Import from chiaki-ng: \(message)"))
    }
}

/// Reads chiaki-ng's settings file without ever opening it for writing.
public enum ChiakiNGSettingsReader {
    /// The largest file read, in bytes. The settings are a few kilobytes.
    static let maximumSize = 4 * 1024 * 1024

    /// Where chiaki-ng keeps its settings for this user.
    ///
    /// `UserDefaults(suiteName:)` is not used: it could make this app a writer of the other app's domain.
    public static var defaultFile: URL {
        URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Library/Preferences/com.chiaki.Chiaki.plist", isDirectory: false)
    }

    /// Reads the file.
    ///
    /// - Parameter file: The settings file.
    /// - Returns: Its bytes.
    /// - Throws: `ChiakiNGImportFailure/notFound` when there is no file and
    ///   `ChiakiNGImportFailure/unreadable` when it cannot be read, is not an ordinary file or is too large.
    static func read(_ file: URL) throws(ChiakiNGImportFailure) -> Data {
        let descriptor = open(file.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else {
            throw errno == ENOENT || errno == ENOTDIR
                ? .notFound
                : .unreadable
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var status = stat()
        guard fstat(descriptor, &status) == 0, status.st_mode & S_IFMT == S_IFREG,
              status.st_size <= maximumSize,
              let data = try? handle.read(upToCount: maximumSize + 1), data.count <= maximumSize
        else {
            throw .unreadable
        }
        return data
    }
}

/// Imports the pairings of a chiaki-ng settings file into the database and the open core.
///
/// The settings hold one account id, which can differ from the account that paired a console. That does not
/// matter on the home network: a home session and a wake packet carry only the pairing keys, and the core
/// uses the account only to look the keys up. The account matters for playing over the internet, which needs a
/// PlayStation sign-in and the console's PSN device id, and neither is imported.
struct ChiakiNGImporter: Sendable {
    /// The service that owns the open database and core.
    let service: AccountService

    /// chiaki-ng's settings file.
    let file: URL

    /// Reads what could be imported, compared with what is saved.
    ///
    /// - Parameter fallback: The profile the consoles go to when the settings name no account.
    /// - Returns: The consoles, the problems and whether the settings name the account.
    /// - Throws: Why the settings or this app's database could not be read.
    func preview(fallback: UUID? = nil) async throws(ChiakiNGImportFailure) -> ChiakiNGImportPreview {
        let settings = try settings()
        let account: ChiakiNGImportPreview.Account
        let owner: AccountID?
        switch settings.account {
        case .found(let found):
            (account, owner) = (.found, found)
        case .missing:
            (account, owner) = (.missing, try await accountID(of: fallback))
        case .invalid:
            (account, owner) = (.invalid, try await accountID(of: fallback))
        }
        guard !settings.consoles.isEmpty else {
            return ChiakiNGImportPreview(consoles: [], problems: settings.problems, account: account)
        }
        let saved = try await saved()
        return ChiakiNGImportPreview(
            consoles: settings.consoles.map { console in
                ChiakiNGImportPreview.Console(
                    id: console.facts.hardwareID, name: console.facts.name, kind: console.facts.kind,
                    standing: Self.standing(of: console, for: owner, in: saved)
                )
            },
            problems: settings.problems,
            account: account
        )
    }

    /// Saves the confirmed consoles that are new, each with its pairing, and hands them to the core.
    ///
    /// The account's profile is used when there is one, whether it signed in or not, and is otherwise created
    /// the way the account id screen creates it. A profile made for this import is removed again when no
    /// console could be saved.
    ///
    /// - Parameter request: What the user confirmed.
    /// - Returns: What happened to each console.
    /// - Throws: Why nothing was imported.
    func run(_ request: ChiakiNGImportRequest) async throws(ChiakiNGImportFailure) -> ChiakiNGImportReport {
        let settings = try settings()
        guard Set(settings.consoles.map(\.facts.hardwareID)) == request.consoles else {
            throw .changed
        }
        let profiles = try await profiles()
        let account: AccountID
        let owner: ChiakiNGImportReport.Owner
        switch settings.account {
        case .found(let found):
            (account, owner) = (found, .accountInFile)
        case .missing, .invalid:
            guard let chosen = profiles.first(where: { $0.id == request.fallbackProfile }) else {
                throw .accountNeeded
            }
            (account, owner) = (chosen.accountID, .chosenProfile)
        }
        let saved = try await saved()
        let standings = settings.consoles.map {
            Self.standing(of: $0, for: account, in: saved)
        }
        guard standings.contains(.new) else {
            return report(settings, standings.map(Self.outcome), profile: nil, owner: owner)
        }
        let existing = profiles.first { $0.accountID == account }
        let profile: AccountProfile
        if let existing {
            profile = existing
        } else {
            profile = try await createProfile(for: account, request: request)
        }
        var outcomes: [ChiakiNGImportReport.Outcome] = []
        for (console, standing) in zip(settings.consoles, standings) {
            guard standing == .new else {
                outcomes.append(Self.outcome(standing))
                continue
            }
            await outcomes.append(save(console, for: account, saved: saved)
                ? .imported
                : .failed)
        }
        guard outcomes.contains(.imported) else {
            if existing == nil {
                try? await service.delete(profile.id)
            }
            return report(settings, outcomes, profile: nil, owner: owner)
        }
        return report(settings, outcomes, profile: profile, owner: owner)
    }

    private func settings() throws(ChiakiNGImportFailure) -> ChiakiNGSettingsFile {
        var data = try ChiakiNGSettingsReader.read(file)
        defer {
            data.withUnsafeMutableBytes {
                SecretBytes.wipe($0)
            }
        }
        return try ChiakiNGSettingsFile(parsing: data)
    }

    private func saved() async throws(ChiakiNGImportFailure) -> SavedConsoles {
        do {
            return try await service.storage().consoles.savedConsoles()
        } catch {
            throw .storage
        }
    }

    private func profiles() async throws(ChiakiNGImportFailure) -> [AccountProfile] {
        do {
            return try await service.storage().accounts.list()
        } catch {
            throw .storage
        }
    }

    private func accountID(of profile: UUID?) async throws(ChiakiNGImportFailure) -> AccountID? {
        guard let profile else {
            return nil
        }
        return try await profiles().first { $0.id == profile }?.accountID
    }

    private func createProfile(
        for account: AccountID,
        request: ChiakiNGImportRequest
    ) async throws(ChiakiNGImportFailure) -> AccountProfile {
        do {
            return try await service.addAccountID(
                profile: request.newProfile, name: request.newProfileName, account: account
            )
        } catch {
            throw .storage
        }
    }

    /// Saves one console and its pairing, and checks that the core took both.
    ///
    /// A console that is saved already keeps its name and firmware, and only learns an address it lacks. When
    /// a step fails, what this call added is removed again.
    private func save(
        _ console: ChiakiNGSettingsFile.Console,
        for account: AccountID,
        saved: SavedConsoles
    ) async -> Bool {
        let id = console.facts.hardwareID
        guard let pairing = console.pairing(for: account),
              let repository = try? await service.storage().consoles
        else {
            return false
        }
        let known = saved.consoles.first { $0.hardwareID == id }
        do {
            if let known {
                if known.address == nil, let address = console.facts.address {
                    try repository.save(StoredConsole(
                        hardwareID: id, firmware: known.firmware, name: known.name,
                        nameSource: known.nameSource, address: address
                    ))
                }
            } else {
                try repository.save(console.facts)
            }
            try repository.save(pairing)
            guard try await service.rememberSavedConsoles(), Self.coreHolds(id, for: account) else {
                throw ConsoleStoreFailure.unavailable
            }
            if let known, known.address == nil, let address = console.facts.address {
                // The core keeps a console it knows as it is, so it learns the address on its own
                _ = ConsoleBridge().move(id, to: address)
            }
            return true
        } catch {
            try? repository.removePairing(account: account, console: id)
            if known == nil {
                try? repository.removeConsole(id)
            }
            return false
        }
    }

    /// Whether the core holds the pairing, or does not hold the account, whose pairings it then cannot show.
    private static func coreHolds(_ console: HardwareID, for account: AccountID) -> Bool {
        ConsoleBridge().isPaired(console, with: account) || UsersBridge().find(account) == nil
    }

    /// Compares a console with what is saved.
    ///
    /// - Parameters:
    ///   - console: The console in chiaki-ng's settings.
    ///   - account: The account it would be imported under, if known.
    ///   - saved: What is saved.
    /// - Returns: What importing it would do.
    static func standing(
        of console: ChiakiNGSettingsFile.Console,
        for account: AccountID?,
        in saved: SavedConsoles
    ) -> ChiakiNGImportPreview.Standing {
        let id = console.facts.hardwareID
        if let known = saved.consoles.first(where: { $0.hardwareID == id }),
           known.kind != console.facts.kind {
            return .differentKind
        }
        let pairings = saved.pairings.filter { $0.console == id }
        if pairings.contains(where: console.matches) {
            return .alreadyImported
        }
        return pairings.contains { $0.account == account }
            ? .keepsExisting
            : .new
    }

    private static func outcome(_ standing: ChiakiNGImportPreview.Standing) -> ChiakiNGImportReport.Outcome {
        switch standing {
        case .new:
            .failed
        case .alreadyImported:
            .alreadyImported
        case .keepsExisting:
            .keptExisting
        case .differentKind:
            .differentKind
        }
    }

    private func report(
        _ settings: ChiakiNGSettingsFile,
        _ outcomes: [ChiakiNGImportReport.Outcome],
        profile: AccountProfile?,
        owner: ChiakiNGImportReport.Owner
    ) -> ChiakiNGImportReport {
        ChiakiNGImportReport(
            profile: profile,
            owner: owner,
            consoles: zip(settings.consoles, outcomes).map { console, outcome in
                ChiakiNGImportReport.Console(
                    id: console.facts.hardwareID, name: console.facts.name, kind: console.facts.kind,
                    outcome: outcome
                )
            },
            problems: settings.problems
        )
    }
}
