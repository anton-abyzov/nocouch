import enum ChiakiBridge.chiaki_bridge
import ChiakiClients
@testable import ChiakiClientsLive
import ChiakiCoreBridge
import ChiakiDiagnostics
import ChiakiModels
import ChiakiPersistence
import Dependencies
import Foundation
import Testing

@Suite struct ChiakiNGSettingsReaderTests {
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("chiaki-ng-reader-\(UUID().uuidString)")

    @Test func anAbsentFileIsNotFound() {
        #expect(throws: ChiakiNGImportFailure.notFound) {
            try ChiakiNGSettingsReader.read(folder.appendingPathComponent("absent.plist"))
        }
    }

    @Test func aFolderAFileWithoutPermissionAndAHugeFileAreUnreadable() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: folder)
        }
        let locked = folder.appendingPathComponent("locked.plist")
        try Data([1]).write(to: locked)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        let huge = folder.appendingPathComponent("huge.plist")
        try Data().write(to: huge)
        let handle = try FileHandle(forWritingTo: huge)
        try handle.truncate(atOffset: UInt64(ChiakiNGSettingsReader.maximumSize) + 1)
        try handle.close()
        for file in [folder, locked, huge] {
            #expect(throws: ChiakiNGImportFailure.unreadable) {
                try ChiakiNGSettingsReader.read(file)
            }
        }
    }
}

/// Nested in the other suite that opens the core, because a process has room for one open core.
extension AccountServiceResetTests {
    @Suite struct ChiakiNGImportTests {
        private static let first = Data([0x0A, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F])
        private static let second = Data([1, 2, 3, 4, 5, 6])
        private static let account = AccountID(value: 0x0102_0304_0506_0708)

        /// One scratch installation with its own database, core and synthetic chiaki-ng settings.
        private struct Fixture {
            let data: UserData
            let database: AppDatabase
            let service: AccountService
            let file: URL
            let client: ChiakiNGImportClient

            func write(_ values: [String: Any]) throws {
                try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
                    .write(to: file)
            }

            func request(fallback: UUID? = nil) async throws -> ChiakiNGImportRequest {
                let preview = try await client.preview(nil).get()
                return ChiakiNGImportRequest(
                    consoles: Set(preview.consoles.map(\.id)), fallbackProfile: fallback, newProfile: UUID(),
                    newProfileName: "PSN account"
                )
            }

            func imported(fallback: UUID? = nil) async throws -> ChiakiNGImportReport {
                try await client.importConsoles(request(fallback: fallback)).get()
            }
        }

        private static func settings(
            account: AccountID? = account,
            key: UInt8 = 0x31,
            consoles: [(name: String, target: Int, mac: Data)] = [("Den", 1_000_100, first)]
        ) -> [String: Any] {
            var values: [String: Any] = ["registered_hosts.size": consoles.count]
            values["settings.psn_account_id"] = account?.base64
            for (index, console) in consoles.enumerated() {
                let prefix = "registered_hosts.\(index + 1)."
                values[prefix + "target"] = console.target
                values[prefix + "server_nickname"] = console.name
                values[prefix + "server_mac"] = console.mac
                values[prefix + "rp_regist_key"] = Data(repeating: key, count: 16)
                values[prefix + "rp_key_type"] = 2
                values[prefix + "rp_key"] = Data(repeating: 0x5A, count: 16)
            }
            return values
        }

        /// Hands out one open database, whose in-memory key would be lost if it were opened again.
        private static func opening(_ database: AppDatabase) -> AppDatabaseClient {
            AppDatabaseClient(open: { _ in
                .success(database)
            })
        }

        private static func run(_ body: @Sendable (Fixture) async throws -> Void) async throws {
            let data = UserData.scratch()
            let root = data.support.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            chiaki_bridge.CoreSession.close()
            defer {
                chiaki_bridge.CoreSession.close()
                try? FileManager.default.removeItem(at: root)
            }
            try await withDependencies {
                $0.logger = .disabled
            } operation: {
                let database = try AppDatabase.open(data)
                let service = AccountService(data: data, database: Self.opening(database))
                let file = root.appendingPathComponent("com.example.settings.plist")
                try await body(Fixture(
                    data: data, database: database, service: service, file: file,
                    client: .live(service, file: file)
                ))
            }
        }

        @Test func twoConsolesReachTheDatabaseAndTheCoreAndSurviveARestart() async throws {
            try await Self.run { fixture in
                var values = Self.settings(consoles: [
                    ("Den", 1_000_100, Self.first), ("Attic", 900, Self.second)
                ])
                values["manual_hosts.size"] = 1
                values["manual_hosts.1.host"] = "192.0.2.7"
                values["manual_hosts.1.registered"] = true
                values["manual_hosts.1.registered_mac"] = Self.first
                try fixture.write(values)
                let before = try Data(contentsOf: fixture.file)

                let preview = try await fixture.client.preview(nil).get()
                #expect(preview.account == .found)
                #expect(preview.consoles.map(\.name) == ["Den", "Attic"])
                #expect(preview.consoles.map(\.kind) == [.ps5, .ps4])
                #expect(preview.consoles.map(\.standing) == [.new, .new])
                #expect(try await fixture.service.storage().accounts.list().isEmpty)

                let report = try await fixture.imported()
                #expect(report.consoles.map(\.outcome) == [.imported, .imported])
                #expect(report.owner == .accountInFile)
                #expect(report.profile?.accountID == Self.account)
                #expect(report.profile?.method == .accountID)
                #expect(try Data(contentsOf: fixture.file) == before)

                let settings = try ChiakiNGSettingsFile(parsing: before)
                let saved = try await fixture.service.storage().consoles.savedConsoles()
                #expect(saved.consoles == settings.consoles.map(\.facts))
                #expect(saved.pairings.count == 2)
                for console in settings.consoles {
                    #expect(saved.pairings.contains { $0.account == Self.account && console.matches($0) })
                    #expect(ConsoleBridge().isPaired(console.facts.hardwareID, with: Self.account))
                }

                chiaki_bridge.CoreSession.close()
                let restarted = AccountService(data: fixture.data, database: Self.opening(fixture.database))
                #expect(try await restarted.storage().consoles.registeredConsoles().count == 2)
                for console in settings.consoles {
                    #expect(ConsoleBridge().isPaired(console.facts.hardwareID, with: Self.account))
                }
            }
        }

        @Test func importingAgainChangesNothing() async throws {
            try await Self.run { fixture in
                try fixture.write(Self.settings())
                _ = try await fixture.imported()
                let seen = try await fixture.client.preview(nil).get()
                #expect(seen.consoles.map(\.standing) == [.alreadyImported])
                let again = try await fixture.imported()
                #expect(again.consoles.map(\.outcome) == [.alreadyImported])
                #expect(again.profile == nil)
                let repositories = try await fixture.service.storage()
                #expect(try repositories.accounts.list().count == 1)
                #expect(try repositories.consoles.registeredConsoles().count == 1)
            }
        }

        @Test func aDifferentPairingIsKeptAndSaid() async throws {
            try await Self.run { fixture in
                try fixture.write(Self.settings())
                _ = try await fixture.imported()
                let original = try ChiakiNGSettingsFile(parsing: Data(contentsOf: fixture.file))
                try fixture.write(Self.settings(key: 0x32))
                #expect(try await fixture.client.preview(nil).get().consoles.map(\.standing) == [.keepsExisting])
                #expect(try await fixture.imported().consoles.map(\.outcome) == [.keptExisting])
                let pairings = try await fixture.service.storage().consoles.savedConsoles().pairings
                #expect(pairings.count == 1)
                #expect(try original.consoles[0].matches(#require(pairings.first)))
            }
        }

        @Test func aSavedConsoleKeepsItsNameAndASignedInAccountStaysSignedIn() async throws {
            try await Self.run { fixture in
                let repositories = try await fixture.service.storage()
                var npsso = Array("not-a-real-npsso".utf8)
                try repositories.credentials.save(StoredSignIn(
                    account: Self.account, onlineID: "player_one", npsso: SecretBytes(wiping: &npsso)
                ))
                let known = try StoredConsole(
                    hardwareID: #require(HardwareID(bytes: Self.first)), firmware: .ps5, name: "My name",
                    nameSource: .renamed, address: "192.0.2.4"
                )
                try repositories.consoles.save(known)
                try fixture.write(Self.settings())
                let report = try await fixture.imported()
                #expect(report.consoles.map(\.outcome) == [.imported])
                #expect(report.profile?.method == .npsso)
                #expect(try repositories.accounts.list().count == 1)
                #expect(try repositories.credentials.savedSignIns().count == 1)
                #expect(try repositories.consoles.savedConsoles().consoles == [known])
            }
        }

        @Test func aConsoleSavedAsTheOtherGenerationIsSkippedAndNoProfileIsLeft() async throws {
            try await Self.run { fixture in
                let repositories = try await fixture.service.storage()
                try repositories.consoles.save(StoredConsole(
                    hardwareID: #require(HardwareID(bytes: Self.first)), firmware: .ps4_10, name: "Den",
                    nameSource: .pairing, address: nil
                ))
                try fixture.write(Self.settings())
                #expect(try await fixture.imported().consoles.map(\.outcome) == [.differentKind])
                #expect(try repositories.accounts.list().isEmpty)
            }
        }

        @Test func withoutAnAccountOnlyAChosenProfileIsUsed() async throws {
            try await Self.run { fixture in
                try fixture.write(Self.settings(account: nil))
                #expect(try await fixture.client.preview(nil).get().account == .missing)
                let refused = try await fixture.client.importConsoles(fixture.request())
                #expect(refused == .failure(.accountNeeded))
                #expect(try await fixture.service.storage().consoles.savedConsoles().consoles.isEmpty)

                let chosen = try await fixture.service.addAccountID(
                    profile: UUID(), name: "Couch", account: AccountID(value: 7)
                )
                let report = try await fixture.imported(fallback: chosen.id)
                #expect(report.owner == .chosenProfile)
                #expect(report.profile?.id == chosen.id)
                #expect(report.consoles.map(\.outcome) == [.imported])
            }
        }

        @Test func theReviewComparesWithTheChosenProfileWhenTheFileNamesNoAccount() async throws {
            try await Self.run { fixture in
                try fixture.write(Self.settings())
                let report = try await fixture.imported()
                let profile = try #require(report.profile)
                try fixture.write(Self.settings(account: nil, key: 0x32))
                #expect(try await fixture.client.preview(nil).get().consoles.map(\.standing) == [.new])
                #expect(try await fixture.client.preview(profile.id).get().consoles.map(\.standing)
                    == [.keepsExisting])
            }
        }

        @Test func anImportedConsoleWithoutAnAddressIsFoundByItsID() async throws {
            try await Self.run { fixture in
                try fixture.write(Self.settings())
                let profile = try #require(try await fixture.imported().profile)
                let consoles = try await fixture.service.storage().consoles
                let listed = try #require(try consoles.registeredConsoles().first)
                #expect(throws: PersistenceError.self) {
                    try consoles.playTarget(profile: profile.id, address: listed.address)
                }
                let target = try consoles.playTarget(
                    profile: profile.id, address: listed.address, console: listed.id
                )
                #expect(target.hardwareID == HardwareID(bytes: Self.first))
                #expect(target.address == nil)
                #expect(throws: PersistenceError.self) {
                    try consoles.playTarget(profile: UUID(), address: listed.address, console: listed.id)
                }
                #expect(throws: PersistenceError.self) {
                    try consoles.playTarget(profile: profile.id, address: listed.address, console: UUID())
                }
            }
        }

        @Test func aFileThatChangedAfterTheReviewIsNotImported() async throws {
            try await Self.run { fixture in
                try fixture.write(Self.settings())
                let request = try await fixture.request()
                try fixture.write(Self.settings(consoles: [("Other", 1_000_100, Self.second)]))
                #expect(await fixture.client.importConsoles(request) == .failure(.changed))
                try FileManager.default.removeItem(at: fixture.file)
                #expect(await fixture.client.importConsoles(request) == .failure(.notFound))
                #expect(await fixture.client.preview(nil) == .failure(.notFound))
                #expect(try await fixture.service.storage().accounts.list().isEmpty)
            }
        }
    }
}
