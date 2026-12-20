import ChiakiModels
@testable import ChiakiPersistence
import Foundation
import Testing

@Suite struct AppDatabaseTests {
    @Test func aScratchLocationOpensMigratedWithOwnerOnlyPermissions() throws {
        let data = UserData.scratch()
        defer {
            try? FileManager.default.removeItem(at: data.support.deletingLastPathComponent())
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        #expect(!data.database.resolvingSymlinksInPath().path.hasPrefix("\(home)/Library"))
        let database = try AppDatabase.open(data)
        let version: Int? = try database.read { database in
            try Int.fetchOne(database, sql: "PRAGMA user_version")
        }
        #expect(version == 19)
        let attributes = try FileManager.default.attributesOfItem(atPath: data.database.path)
        #expect((attributes[.posixPermissions] as? Int) == 0o600)
    }

    @Test func reopeningAScratchLocationReadsWhatTheFirstOpenSealed() throws {
        let data = UserData.scratch()
        defer {
            try? FileManager.default.removeItem(at: data.support.deletingLastPathComponent())
        }
        var plaintext = Array("synthetic".utf8)
        let envelope = try AppDatabase.open(data).cipher.seal(
            SecretBytes(wiping: &plaintext),
            context: "test",
            allowKeyCreation: true
        )
        let opened = try AppDatabase.open(data).cipher.open(envelope, context: "test").withUnsafeBytes {
            Data($0)
        }
        #expect(opened == Data("synthetic".utf8))
    }

    @Test func aLostKeyForgetsTheSecretsItSealedButKeepsTheConsoles() throws {
        let file = TestDatabase.scratchFile()
        defer {
            try? FileManager.default.removeItem(at: file)
        }
        let account = AccountID(value: 0x0102_0304_0506_0708)
        let console = try #require(HardwareID(hex: "0a0b0c0d0e0f"))
        let fixture = try TestDatabase(path: file.path)
        try fixture.addProfile(account)
        try ConsoleRepository(database: fixture.database).save(StoredConsole(
            hardwareID: console, firmware: .ps5, name: "Living room", nameSource: .pairing, address: nil
        ))
        try ConsoleRepository(database: fixture.database).save(
            try #require(fixture.pairing(account: account, console: console, keys: (0x31, 0x5A)))
        )

        let sameKey = try TestDatabase(path: file.path, keys: fixture.database.keys)
        #expect(try sameKey.scalar("SELECT count(*) FROM registrations") == 1)
        #expect(sameKey.database.lostKeyCheck == .keyPresent)

        let refused = PersistenceError.keyUnavailable(status: -25308)
        let locked = KeySource(
            read: { () throws(PersistenceError) -> SecretBytes? in throw refused },
            create: { (_: borrowing SecretBytes) throws(PersistenceError) -> SecretBytes in throw refused }
        )
        let unreadable = try TestDatabase(path: file.path, keys: KeychainKeyStore(source: locked))
        #expect(unreadable.database.lostKeyCheck == .keyUnreadable(refused))
        #expect(try unreadable.scalar("SELECT count(*) FROM registrations") == 1)

        let restored = try TestDatabase(path: file.path)
        #expect(restored.database.lostKeyCheck == .secretsForgotten)
        #expect(try restored.scalar("SELECT count(*) FROM registrations") == 0)
        #expect(try restored.scalar("SELECT count(*) FROM consoles") == 1)
        #expect(try restored.scalar("SELECT count(*) FROM profiles") == 1)
        let repository = ConsoleRepository(database: restored.database)
        try repository.save(try #require(restored.pairing(
            account: account,
            console: console,
            keys: (0x41, 0x6A)
        )))
        #expect(try repository.savedConsoles().pairings.count == 1)
    }

    @Test func aResetRemovesSecretsAWrongKeyCannotOpenAndMakesANewKey() throws {
        let file = TestDatabase.scratchFile()
        defer {
            try? FileManager.default.removeItem(at: file)
        }
        let account = AccountID(value: 0x0102_0304_0506_0708)
        let console = try #require(HardwareID(hex: "0a0b0c0d0e0f"))
        let fixture = try TestDatabase(path: file.path)
        try fixture.addProfile(account)
        try ConsoleRepository(database: fixture.database).save(StoredConsole(
            hardwareID: console, firmware: .ps5, name: "Living room", nameSource: .pairing, address: nil
        ))
        try ConsoleRepository(database: fixture.database).save(
            try #require(fixture.pairing(account: account, console: console, keys: (0x31, 0x5A)))
        )
        let wrong = KeychainKeyStore(source: .memory())
        let old = try wrong.withKey(creatingIfMissing: true) { Data($0) }
        let mismatched = try TestDatabase(path: file.path, keys: wrong)
        let repository = ConsoleRepository(database: mismatched.database)
        #expect(mismatched.database.lostKeyCheck == .keyPresent)
        #expect(try repository.savedConsoles().pairings.count == 0)
        #expect(try mismatched.scalar("SELECT count(*) FROM registrations") == 1)

        try mismatched.database.resetSecrets()
        #expect(try mismatched.scalar("SELECT count(*) FROM registrations") == 0)
        #expect(try mismatched.scalar("SELECT count(*) FROM consoles") == 1)
        #expect(throws: PersistenceError.missingKey) {
            try wrong.withKey(creatingIfMissing: false) { _ in }
        }
        try repository.save(try #require(mismatched.pairing(
            account: account,
            console: console,
            keys: (0x41, 0x6A)
        )))
        #expect(try repository.savedConsoles().pairings.count == 1)
        #expect(try wrong.withKey(creatingIfMissing: false) { Data($0) } != old)
    }

    @Test func aResetKeepsTheKeyOfADatabaseAnotherBuildMayOwn() throws {
        let keys = KeychainKeyStore(source: .memory())
        let key = try keys.withKey(creatingIfMissing: true) { Data($0) }
        let database = try AppDatabase(path: nil, keys: keys, ownsKey: false)
        try database.resetSecrets()
        #expect(try keys.withKey(creatingIfMissing: false) { Data($0) } == key)
    }

    @Test func aDatabaseAnotherBuildSealedKeepsItsSecrets() throws {
        let file = TestDatabase.scratchFile()
        defer {
            try? FileManager.default.removeItem(at: file)
        }
        let account = AccountID(value: 0x0102_0304_0506_0708)
        let console = try #require(HardwareID(hex: "0a0b0c0d0e0f"))
        let fixture = try TestDatabase(path: file.path)
        try fixture.addProfile(account)
        try ConsoleRepository(database: fixture.database).save(StoredConsole(
            hardwareID: console, firmware: .ps5, name: "Living room", nameSource: .pairing, address: nil
        ))
        try ConsoleRepository(database: fixture.database).save(
            try #require(fixture.pairing(account: account, console: console, keys: (0x31, 0x5A)))
        )
        let other = try AppDatabase(
            path: file.path,
            keys: KeychainKeyStore(source: .memory()),
            ownsKey: false
        )
        let count: Int? = try other.read { database in
            try Int.fetchOne(database, sql: "SELECT count(*) FROM registrations")
        }
        #expect(count == 1)
        #expect(other.lostKeyCheck == .notOwned)
    }

    @Test func aWriteThatThrowsRollsBack() throws {
        let fixture = try TestDatabase()
        #expect(fixture.database.lostKeyCheck == .nothingSealed)
        #expect(throws: PersistenceError.database(code: 19)) {
            try fixture.database.write { database in
                try database.execute(sql: "INSERT INTO settings(key, value_json) VALUES ('kept', '1')")
                try database.execute(sql: "INSERT INTO settings(key, value_json) VALUES ('kept', '2')")
            }
        }
        let count: Int? = try fixture.scalar("SELECT count(*) FROM settings")
        #expect(count == 0)
    }
}
