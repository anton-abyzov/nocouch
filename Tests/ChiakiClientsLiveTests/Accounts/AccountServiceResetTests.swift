@testable import ChiakiClientsLive
import ChiakiCoreBridge
import ChiakiDiagnostics
import ChiakiModels
import ChiakiPersistence
import Dependencies
import Foundation
import Testing

@Suite(.serialized) struct AccountServiceResetTests {
    @Test func aResetSignsOutButKeepsAccountsAddedByIDAndTheConsoles() async throws {
        let data = UserData.scratch()
        defer {
            try? FileManager.default.removeItem(at: data.support.deletingLastPathComponent())
        }
        try await withDependencies {
            $0.logger = .disabled
        } operation: {
            let service = AccountService(data: data, database: .liveValue)
            let repositories = try await service.storage()
            let signedIn = AccountID(value: 0x0102_0304_0506_0708)
            let local = AccountID(value: 0x1112_1314_1516_1718)
            let console = try #require(HardwareID(hex: "0a0b0c0d0e0f"))
            var npsso = Array("not-a-real-npsso".utf8)
            try repositories.credentials.save(StoredSignIn(
                account: signedIn, onlineID: "player_one", npsso: SecretBytes(wiping: &npsso)
            ))
            let kept = try await service.addAccountID(profile: UUID(), name: "Local", account: local)
            try repositories.consoles.save(StoredConsole(
                hardwareID: console, firmware: .ps5, name: "Living room", nameSource: .pairing, address: nil
            ))
            for account in [signedIn, local] {
                var registration = [UInt8](repeating: 1, count: 16)
                var remotePlay = [UInt8](repeating: 2, count: 16)
                guard let credentials = PairingCredentials(
                    registrationKey: SecretBytes(wiping: &registration),
                    remotePlayKey: SecretBytes(wiping: &remotePlay),
                    keyType: 2
                ) else {
                    Issue.record("The pairing keys were refused")
                    return
                }
                try repositories.consoles.save(StoredPairing(
                    account: account, console: console, credentials: credentials, deviceUID: nil
                ))
            }
            #expect(try repositories.consoles.registeredConsoles().count == 2)

            try await service.resetSecrets()

            #expect(try repositories.credentials.savedSignIns().count == 0)
            #expect(try repositories.consoles.registeredConsoles().isEmpty)
            #expect(try repositories.consoles.savedConsoles().consoles.count == 1)
            let left = try repositories.accounts.list()
            #expect(left.map(\.id) == [kept.id])
            #expect(left.map(\.name) == ["Local"])
        }
    }
}
