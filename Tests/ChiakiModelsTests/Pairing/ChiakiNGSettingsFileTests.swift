import ChiakiModels
import Foundation
import Testing

@Suite struct ChiakiNGSettingsFileTests {
    private let account = AccountID(value: 0x0102_0304_0506_0708)

    private func host(
        _ index: Int,
        target: Any = 1_000_100,
        name: Any = "Den",
        mac: Any = Data([0x0A, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F]),
        registration: Any = Data(repeating: 0x31, count: 16),
        remotePlay: Any = Data(repeating: 0x5A, count: 16),
        keyType: Any = 2,
        pin: Any = "0"
    ) -> [String: Any] {
        let prefix = "registered_hosts.\(index)."
        return [
            prefix + "target": target, prefix + "ap_ssid": "", prefix + "ap_bssid": "", prefix + "ap_key": "",
            prefix + "ap_name": "PS5", prefix + "server_nickname": name, prefix + "server_mac": mac,
            prefix + "rp_regist_key": registration, prefix + "rp_key_type": keyType,
            prefix + "rp_key": remotePlay, prefix + "console_pin": pin
        ]
    }

    private func parse(
        _ parts: [String: Any]...,
        size: Any = 1,
        accountID: Any? = "CAcGBQQDAgE=",
        format: PropertyListSerialization.PropertyListFormat = .binary
    ) throws -> ChiakiNGSettingsFile {
        var values: [String: Any] = ["registered_hosts.size": size, "version": 2]
        values["settings.psn_account_id"] = accountID
        for part in parts {
            values.merge(part) { _, new in
                new
            }
        }
        return try ChiakiNGSettingsFile(parsing: PropertyListSerialization.data(
            fromPropertyList: values, format: format, options: 0
        ))
    }

    private func pairing(
        registration: UInt8,
        remotePlay: UInt8,
        keyType: UInt32 = 2
    ) throws -> StoredPairing {
        var first = [UInt8](repeating: registration, count: 16)
        var second = [UInt8](repeating: remotePlay, count: 16)
        guard let credentials = PairingCredentials(
            registrationKey: SecretBytes(wiping: &first), remotePlayKey: SecretBytes(wiping: &second),
            keyType: keyType
        ) else {
            throw CancellationError()
        }
        return try StoredPairing(
            account: account, console: #require(HardwareID(hex: "0a0b0c0d0e0f")), credentials: credentials,
            deviceUID: nil
        )
    }

    @Test(arguments: [PropertyListSerialization.PropertyListFormat.binary, .xml])
    func aPairedPS5IsReadWithItsKeysAndAccount(format: PropertyListSerialization.PropertyListFormat) throws {
        let file = try parse(host(1), format: format)
        #expect(file.account == .found(account))
        #expect(file.problems.isEmpty)
        let console = try #require(file.consoles.first)
        #expect(file.consoles.count == 1)
        #expect(try console.facts == StoredConsole(
            hardwareID: #require(HardwareID(hex: "0a0b0c0d0e0f")), firmware: .ps5, name: "Den",
            nameSource: .pairing, address: nil
        ))
        #expect(try console.matches(pairing(registration: 0x31, remotePlay: 0x5A)))
        #expect(try !console.matches(pairing(registration: 0x5A, remotePlay: 0x31)))
        #expect(try !console.matches(pairing(registration: 0x31, remotePlay: 0x5A, keyType: 1)))
        let made = try #require(console.pairing(for: account))
        #expect(made.account == account)
        #expect(console.matches(made))
    }

    @Test func twoConsolesKeepTheirOrderAndTheirOwnAddresses() throws {
        let second = Data([1, 2, 3, 4, 5, 6])
        let file = try parse(
            host(1), host(2, target: 1000, name: "Attic", mac: second),
            [
                "manual_hosts.size": 3,
                "manual_hosts.1.host": "192.0.2.7", "manual_hosts.1.registered": true,
                "manual_hosts.1.registered_mac": second,
                "manual_hosts.2.host": "192.0.2.8", "manual_hosts.2.registered": false,
                "manual_hosts.2.registered_mac": Data(count: 6),
                "manual_hosts.3.host": "192.0.2.9; rm", "manual_hosts.3.registered": true,
                "manual_hosts.3.registered_mac": Data([0x0A, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F])
            ],
            size: 2
        )
        #expect(file.consoles.map(\.facts.name) == ["Den", "Attic"])
        #expect(file.consoles.map(\.facts.address) == [nil, "192.0.2.7"])
        #expect(file.manualAddresses.map(\.address.text) == ["192.0.2.7"])
        #expect(file.problems == [.addresses(count: 2)])
    }

    @Test(arguments: [(800, ConsoleFirmware.ps4_8), (900, .ps4_9), (1000, .ps4_10), (1_000_100, .ps5)])
    func everyKnownTargetKeepsItsFirmwareFamily(target: Int, firmware: ConsoleFirmware) throws {
        #expect(try parse(host(1, target: target)).consoles.map(\.facts.firmware) == [firmware])
    }

    @Test(arguments: [0, 1_000_000, 1_000_200, -1]) func anUnknownTargetIsNotGuessed(target: Int) throws {
        let file = try parse(host(1, target: target))
        #expect(file.consoles.isEmpty)
        #expect(file.problems == [.console(name: "Den", reason: .unknownType)])
    }

    @Test func anIPv6AddressIsKeptForAPS5Only() throws {
        let mac = Data([0x0A, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F])
        let manual: [String: Any] = [
            "manual_hosts.size": 1, "manual_hosts.1.host": "2001:db8::7", "manual_hosts.1.registered": true,
            "manual_hosts.1.registered_mac": mac
        ]
        #expect(try parse(host(1), manual).consoles.first?.facts.address == "2001:db8::7")
        let ps4 = try parse(host(1, target: 1000), manual)
        #expect(ps4.consoles.first?.facts.address == nil)
        #expect(ps4.problems == [.addresses(count: 1)])
    }

    @Test(arguments: [0, 15, 17, 32]) func aKeyOfTheWrongLengthRefusesTheConsole(length: Int) throws {
        let wrong = Data(repeating: 1, count: length)
        for bad in [host(1, registration: wrong), host(1, remotePlay: wrong)] {
            let file = try parse(bad)
            #expect(file.consoles.isEmpty)
            #expect(file.problems == [.console(name: "Den", reason: .pairingKeys)])
        }
    }

    @Test func aBlankKeyRefusesTheConsole() throws {
        let file = try parse(host(1, registration: Data(count: 16)))
        #expect(file.problems == [.console(name: "Den", reason: .pairingKeys)])
    }

    @Test(arguments: [Data(), Data([1, 2, 3, 4, 5]), Data([1, 2, 3, 4, 5, 6, 7]), Data(count: 6)])
    func aDamagedHardwareIDRefusesTheConsole(mac: Data) throws {
        let file = try parse(host(1, mac: mac))
        #expect(file.consoles.isEmpty)
        #expect(file.problems == [.console(name: "Den", reason: .hardwareID)])
    }

    @Test func aBadConsoleDoesNotHideAGoodOne() throws {
        let file = try parse(
            host(1, name: "Broken", remotePlay: Data()), host(2, name: "Good", mac: Data([1, 2, 3, 4, 5, 6])),
            size: 2
        )
        #expect(file.consoles.map(\.facts.name) == ["Good"])
        #expect(file.problems == [.console(name: "Broken", reason: .pairingKeys)])
    }

    @Test func aMissingOrDamagedAccountIsReportedNotGuessed() throws {
        #expect(try parse(host(1), accountID: nil).account == .missing)
        #expect(try parse(host(1), accountID: "").account == .missing)
        #expect(try parse(host(1), accountID: "AQ==").account == .invalid)
        #expect(try parse(host(1), accountID: "AAAAAAAAAAA=").account == .invalid)
        #expect(try parse(host(1), accountID: 42).account == .invalid)
        #expect(try parse(host(1), accountID: nil).consoles.count == 1)
    }

    @Test func valuesOfTheWrongTypeAreRefused() throws {
        #expect(try parse(host(1, target: "1000100")).consoles.isEmpty)
        #expect(try parse(host(1, target: true)).consoles.isEmpty)
        #expect(try parse(host(1, target: 1000.0)).consoles.isEmpty)
        #expect(try parse(host(1, mac: "0a0b0c0d0e0f")).consoles.isEmpty)
        #expect(try parse(host(1, registration: ["a": 1])).consoles.isEmpty)
        #expect(try parse(host(1, remotePlay: Array(repeating: 1, count: 16))).consoles.isEmpty)
        #expect(try parse(host(1, keyType: -1)).consoles.isEmpty)
        #expect(try parse(host(1, keyType: Int64(UInt32.max) + 1)).consoles.isEmpty)
        #expect(try parse(host(1, keyType: Date())).consoles.isEmpty)
        #expect(try parse(host(1), size: "1").consoles.isEmpty)
        #expect(try parse(host(1), size: -1).problems.isEmpty)
    }

    @Test func aNameThatIsNotTextFallsBackToTheGeneration() throws {
        let file = try parse(host(1, name: Data([1])))
        #expect(file.consoles.first?.facts.name == "PS5")
        #expect(file.consoles.first?.facts.nameSource == .generation)
    }

    @Test func aHostileNameIsCleanedAndCut() throws {
        let hidden = try parse(host(1, name: " De\u{0}n\n\u{202E} "))
        #expect(hidden.consoles.first?.facts.name == "Den")
        let long = try #require(try parse(host(1, name: String(repeating: "主", count: 500)))
            .consoles.first?.facts.name)
        #expect(long.count <= ChiakiNGSettingsFile.maximumNameLength)
        #expect(long.utf8.count <= 255)
    }

    @Test func aHugeListIsReadOnlyUpToTheLimit() throws {
        let file = try parse(host(1), size: Int64.max)
        #expect(file.consoles.count == 1)
        #expect(file.problems.count == ChiakiNGSettingsFile.maximumEntries)
        #expect(file.problems.contains(
            .tooManyConsoles(ignored: Int.max - ChiakiNGSettingsFile.maximumEntries)
        ))
    }

    @Test func aLaterEntryReplacesAnEarlierOneForTheSameConsole() throws {
        let file = try parse(host(1, name: "Old"), host(2, name: "New"), size: 2)
        #expect(file.consoles.map(\.facts.name) == ["New"])
        #expect(file.problems == [.console(name: "Old", reason: .replaced)])
    }

    @Test func aLoginPasscodeAndOtherProfilesAreMentioned() throws {
        let file = try parse(host(1, pin: "0000"), ["profiles.size": 2])
        #expect(file.problems == [.loginPasscode(name: "Den"), .otherProfiles(count: 2)])
    }

    @Test func bytesThatAreNoDictionaryAreMalformed() throws {
        for data in try [Data(), Data("not a plist".utf8), PropertyListSerialization.data(
            fromPropertyList: ["a"], format: .binary, options: 0
        )] {
            #expect(throws: ChiakiNGImportFailure.malformed) {
                try ChiakiNGSettingsFile(parsing: data)
            }
        }
    }
}
