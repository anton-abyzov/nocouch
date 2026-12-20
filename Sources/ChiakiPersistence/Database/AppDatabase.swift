import ChiakiModels
import Foundation
import GRDB

/// The app's one SQLite database: a single GRDB queue, migrated on open, with the cipher for its secrets.
///
/// Every repository works through the same ``AppDatabase``, so writes are serialised by one queue. Opening
/// runs every bundled migration; a database that cannot be migrated is not returned.
public final class AppDatabase: Sendable {
    /// The serial queue every read and write goes through.
    package let queue: DatabaseQueue

    /// Seals and opens the secrets stored in this database.
    public let cipher: CredentialCipher

    /// Holds the key ``cipher`` uses.
    public let keys: KeychainKeyStore

    /// What opening found about the key that sealed the stored secrets.
    public let lostKeyCheck: LostKeyCheck

    /// Opens a database file, or an in-memory database, and migrates it.
    ///
    /// - Parameters:
    ///   - path: The file path, or `nil` for a private in-memory database.
    ///   - keys: Where the encryption key is held.
    ///   - migrations: The steps to apply; the bundled steps by default.
    ///   - ownsKey: Whether `keys` is the only key that sealed this file, so a missing key means the secrets
    ///     are lost; a database another build sealed under its own key must not lose them.
    /// - Throws: ``PersistenceError`` when the file cannot be opened or migrated.
    public init(
        path: String?,
        keys: KeychainKeyStore,
        migrations: [Migration]? = nil,
        ownsKey: Bool = true
    ) throws(PersistenceError) {
        var configuration = Configuration()
        configuration.busyMode = .timeout(5)
        configuration.publicStatementArguments = false
        configuration.foreignKeysEnabled = true
        let queue = try Self.mapping {
            if let path {
                try DatabaseQueue(path: path, configuration: configuration)
            } else {
                try DatabaseQueue(configuration: configuration)
            }
        }
        let steps = if let migrations {
            migrations
        } else {
            try MigrationRunner.bundled()
        }
        let cipher = CredentialCipher(keys: keys)
        try MigrationRunner.apply(steps, to: queue, cipher: cipher)
        lostKeyCheck = ownsKey
            ? try Self.forgetSecretsOfALostKey(in: queue, keys: keys)
            : .notOwned
        self.queue = queue
        self.keys = keys
        self.cipher = cipher
    }

    /// Opens the database at a user data location, creating its folder with owner-only permissions.
    ///
    /// - Parameter data: The location; its `ChiakiModels/UserData/keys` choose the Keychain or memory.
    /// - Returns: The open, migrated database.
    /// - Throws: ``PersistenceError/location`` when the folder or file cannot be created or protected,
    ///   ``PersistenceError/refusedLiveData`` when a harness asks for the Keychain, or a migration error.
    public static func open(_ data: UserData) throws(PersistenceError) -> AppDatabase {
        let files = FileManager.default
        do {
            try files.createDirectory(
                at: data.support, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
            )
        } catch {
            throw .location
        }
        let database = try AppDatabase(
            path: data.database.path, keys: KeychainKeyStore(source: keySource(of: data)),
            ownsKey: ownsKey(data)
        )
        do {
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: data.database.path)
        } catch {
            throw .location
        }
        return database
    }

    /// Deletes the key of a database that cannot be opened because its key cannot be read, so the next open
    /// starts without one. The key of a folder that may belong to another build is kept.
    ///
    /// - Parameter data: The location.
    /// - Throws: ``PersistenceError/keyUnavailable(status:)`` when the key is not this folder's or cannot be
    ///   deleted.
    public static func forgetKey(of data: UserData) throws(PersistenceError) {
        guard ownsKey(data) else {
            throw .keyUnavailable(status: nil)
        }
        try keySource(of: data).delete()
    }

    private static func keySource(of data: UserData) throws(PersistenceError) -> KeySource {
        switch data.keys {
        case .keychain:
            try KeySource.keychain()
        case .memory:
            KeySource.memory(scope: data.support.path)
        }
    }

    /// Whether a location is known to be sealed by this build's key.
    ///
    /// The Keychain entry is per build, so only the build's own folder is; a folder given with --user-data may
    /// hold another build's database.
    private static func ownsKey(_ data: UserData) -> Bool {
        data.keys == .memory
            || data.support.standardizedFileURL == (try? UserData.live().support.standardizedFileURL)
    }

    /// Removes every sealed secret and the key that sealed them, whether or not they can be opened. Profiles,
    /// consoles and settings stay, and the next secret saved makes a new key.
    ///
    /// The key is kept when the database may belong to another build, whose own database needs it.
    ///
    /// - Throws: ``PersistenceError`` when the database cannot be written or the key cannot be deleted.
    public func resetSecrets() throws(PersistenceError) {
        try write { database in
            try database.execute(sql: Self.forgetSecrets)
        }
        if lostKeyCheck != .notOwned {
            try keys.forget()
        }
    }

    /// The statements that remove every sealed secret: sign-in tokens, pairings, saved login PINs and the
    /// remote play identity. Profiles, consoles and settings stay.
    static let forgetSecrets = """
    DELETE FROM profile_tokens;
    DELETE FROM profile_npsso;
    DELETE FROM registrations;
    DELETE FROM kakusan_identity;
    UPDATE consoles SET encrypted_login_pin = NULL, login_pin_profile_id = NULL
        WHERE encrypted_login_pin IS NOT NULL;
    """

    /// Removes the sealed secrets when the key that sealed them is gone, as after restoring a backup on another
    /// or a reset device: the database comes back but the key never leaves the device. Nothing can open them,
    /// and while they are kept no new key may be made, so every sign-in and pairing would fail; removing them
    /// asks for a new sign-in and pairing instead. A key that exists but cannot be read now, such as on a
    /// locked device, is not lost and changes nothing.
    ///
    /// - Parameters:
    ///   - queue: The migrated database.
    ///   - keys: Where the key is held.
    /// - Returns: What the check found.
    /// - Throws: ``PersistenceError`` when the database cannot be written.
    static func forgetSecretsOfALostKey(
        in queue: DatabaseQueue,
        keys: KeychainKeyStore
    ) throws(PersistenceError) -> LostKeyCheck {
        do {
            try keys.withKey(creatingIfMissing: false) { _ in }
            return .keyPresent
        } catch .missingKey {
        } catch {
            return .keyUnreadable(error)
        }
        return try mapping {
            var check = LostKeyCheck.nothingSealed
            try queue.inTransaction(.immediate) { database in
                if try Row.fetchOne(database, sql: PairingRow.anyCredential) != nil
                    || Row.fetchOne(
                        database,
                        sql: "SELECT 1 FROM consoles WHERE encrypted_login_pin IS NOT NULL"
                    )
                    != nil {
                    try database.execute(sql: forgetSecrets)
                    check = .secretsForgotten
                }
                return .commit
            }
            return check
        }
    }

    /// Reads inside a deferred transaction.
    ///
    /// - Parameter body: The read.
    /// - Returns: What `body` returns.
    /// - Throws: ``PersistenceError`` for a SQLite failure or the persistence error `body` throws.
    package func read<Result>(_ body: (GRDB.Database) throws -> Result) throws(PersistenceError) -> Result {
        try Self.mapping {
            try queue.read(body)
        }
    }

    /// Writes inside an immediate transaction that rolls back when `body` throws.
    ///
    /// - Parameter body: The write.
    /// - Returns: What `body` returns.
    /// - Throws: ``PersistenceError`` for a SQLite failure or the persistence error `body` throws.
    package func write<Result>(_ body: (GRDB.Database) throws -> Result) throws(PersistenceError) -> Result {
        try Self.mapping {
            try queue.writeWithoutTransaction { database in
                var result: Result?
                try database.inTransaction(.immediate) {
                    result = try body(database)
                    return .commit
                }
                guard let result else {
                    throw PersistenceError.corruptData
                }
                return result
            }
        }
    }

    /// Runs GRDB work and maps its failures to ``PersistenceError``, keeping the SQLite result code.
    ///
    /// - Parameter body: The work.
    /// - Returns: What `body` returns.
    /// - Throws: The ``PersistenceError`` `body` throws, ``PersistenceError/database(code:)`` for a SQLite
    ///   error, or ``PersistenceError/corruptData`` for anything else.
    package static func mapping<Result>(_ body: () throws -> Result) throws(PersistenceError) -> Result {
        do {
            return try body()
        } catch let error as PersistenceError {
            throw error
        } catch let error as DatabaseError {
            throw .database(code: error.resultCode.primaryResultCode.rawValue)
        } catch {
            throw .corruptData
        }
    }
}
