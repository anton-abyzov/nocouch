import Foundation

/// The pairings in the settings file of the Qt app chiaki-ng, `com.chiaki.Chiaki.plist`.
///
/// Qt's `QSettings` writes the file as one flat dictionary with dotted keys, and counts the entries of a list
/// from 1: `registered_hosts.size`, `registered_hosts.1.rp_key` and so on. Everything in the file is
/// treated as untrusted: a value of the wrong type or length makes its entry a ``ChiakiNGImportProblem``, never a guess.
///
/// The keys are copied straight into wiping buffers. Foundation's own decoded copies cannot be wiped; they
/// are released as soon as parsing ends.
public struct ChiakiNGSettingsFile: Sendable {
    /// The most consoles, and the most manual addresses, that are read.
    public static let maximumEntries = 64

    /// The longest nickname kept, in characters.
    public static let maximumNameLength = 100

    /// The PSN account the settings name.
    public enum Account: Hashable, Sendable {
        /// A valid account id.
        case found(AccountID)

        /// No account id is saved.
        case missing

        /// The saved account id is damaged.
        case invalid
    }

    /// One console chiaki-ng is paired with.
    ///
    /// It owns secret keys, so like ``StoredPairing`` it is a reference whose keys are wiped with it.
    public final class Console: Sendable {
        /// The console's facts, with the address chiaki-ng holds for it, if any.
        public let facts: StoredConsole

        private let credentials: PairingCredentials

        /// Creates a console.
        ///
        /// - Parameters:
        ///   - facts: The console's facts.
        ///   - credentials: The keys; ownership moves into the console.
        init(facts: StoredConsole, credentials: consuming PairingCredentials) {
            self.facts = facts
            self.credentials = credentials
        }

        /// Whether a saved pairing holds the same keys.
        ///
        /// - Parameter pairing: The saved pairing.
        /// - Returns: `true` when it is with the same console and its keys and key type match.
        public func matches(_ pairing: StoredPairing) -> Bool {
            pairing.console == facts.hardwareID && pairing.credentials.isEqual(to: credentials)
        }

        /// The console's pairing, for an account to save.
        ///
        /// - Parameter account: The account the pairing is saved for.
        /// - Returns: The pairing with its own copy of the keys, or `nil` when the keys are unusable.
        public func pairing(for account: AccountID) -> StoredPairing? {
            guard let copy = PairingCredentials(
                registrationKey: credentials.registrationKey.clone(),
                remotePlayKey: credentials.remotePlayKey.clone(),
                keyType: credentials.keyType
            ) else {
                return nil
            }
            return StoredPairing(
                account: account, console: facts.hardwareID, credentials: copy, deviceUID: nil
            )
        }
    }

    /// An address the user added by hand and connected to a paired console.
    public struct ManualAddress: Hashable, Sendable {
        /// The address.
        public let address: ConsoleAddress

        /// The console it belongs to.
        public let console: HardwareID
    }

    /// The account the settings name.
    public let account: Account

    /// The consoles that can be imported, in the order they are listed.
    public let consoles: [Console]

    /// The usable addresses added by hand for a console in ``consoles``.
    public let manualAddresses: [ManualAddress]

    /// What cannot be imported, and why.
    public let problems: [ChiakiNGImportProblem]

    /// Reads the settings from the bytes of the file.
    ///
    /// - Parameter data: The property list, binary or XML.
    /// - Throws: ``ChiakiNGImportFailure/malformed`` when the bytes are not a dictionary.
    public init(parsing data: Data) throws(ChiakiNGImportFailure) {
        guard let object = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let values = object as? [String: Any]
        else {
            throw .malformed
        }
        self.init(Values(values))
    }

    private init(_ values: Values) {
        var problems: [ChiakiNGImportProblem] = []
        var entries: [Entry] = []
        let listed = values.count(of: "registered_hosts")
        for index in 0 ..< min(listed, Self.maximumEntries) {
            let row = values.row("registered_hosts", index)
            switch Self.entry(row) {
            case .success(let entry):
                if let earlier = entries.firstIndex(where: { $0.hardwareID == entry.hardwareID }) {
                    problems.append(.console(name: entries[earlier].name, reason: .replaced))
                    entries.remove(at: earlier)
                }
                entries.append(entry)
            case .failure(let refusal):
                problems.append(.console(name: Self.name(row), reason: refusal.reason))
            }
        }
        if listed > Self.maximumEntries {
            problems.append(.tooManyConsoles(ignored: listed - Self.maximumEntries))
        }
        let (addresses, unused) = Self.addresses(values, for: entries)
        manualAddresses = addresses
        consoles = entries.compactMap { entry in
            entry.console(at: addresses.first { $0.console == entry.hardwareID }?.address)
        }
        problems += entries.filter(\.hasPasscode).map {
            .loginPasscode(name: $0.shownName)
        }
        if unused > 0 {
            problems.append(.addresses(count: unused))
        }
        let profiles = values.count(of: "profiles")
        if profiles > 0 {
            problems.append(.otherProfiles(count: profiles))
        }
        self.problems = problems
        account = Self.account(values)
    }

    private static func account(_ values: Values) -> Account {
        guard let value = values["settings.psn_account_id"] else {
            return .missing
        }
        guard let text = value as? String else {
            return .invalid
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .missing
        }
        guard let account = AccountID(typed: text), account.value != 0 else {
            return .invalid
        }
        return .found(account)
    }

    private static func entry(_ row: Row) -> Result<Entry, Refusal> {
        guard let firmware = firmware(row.integer("target")) else {
            return .failure(Refusal(reason: .unknownType))
        }
        guard let bytes = row["server_mac"] as? Data, let hardwareID = HardwareID(bytes: bytes),
              hardwareID.bytes.contains(where: { $0 != 0 })
        else {
            return .failure(Refusal(reason: .hardwareID))
        }
        guard let registration = key(row["rp_regist_key"]), let remotePlay = key(row["rp_key"]),
              let keyType = row.integer("rp_key_type").flatMap({ UInt32(exactly: $0) })
        else {
            return .failure(Refusal(reason: .pairingKeys))
        }
        return .success(Entry(
            hardwareID: hardwareID, firmware: firmware, name: name(row), registrationKey: registration,
            remotePlayKey: remotePlay, keyType: keyType, hasPasscode: hasPasscode(row)
        ))
    }

    /// The firmware family of a `ChiakiTarget` number.
    private static func firmware(_ target: Int64?) -> ConsoleFirmware? {
        switch target {
        case 800:
            .ps4_8
        case 900:
            .ps4_9
        case 1000:
            .ps4_10
        case 1_000_100:
            .ps5
        default:
            nil
        }
    }

    /// A key of exactly the right length that is not blank, which is how chiaki-ng writes one it never had.
    private static func key(_ value: Any?) -> Data? {
        guard let data = value as? Data, data.count == PairingCredentials.keyLength,
              data.contains(where: { $0 != 0 })
        else {
            return nil
        }
        return data
    }

    /// The nickname without control and formatting characters, or `nil` when nothing is left of it.
    private static func name(_ row: Row) -> String? {
        guard let text = row["server_nickname"] as? String else {
            return nil
        }
        let visible = text.unicodeScalars.filter {
            $0.properties.generalCategory != .control && $0.properties.generalCategory != .format
        }
        var name = String(String(String.UnicodeScalarView(visible)).prefix(maximumNameLength))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while name.utf8.count > 255 {
            name.removeLast()
        }
        return name.isEmpty
            ? nil
            : name
    }

    /// Whether a login passcode is saved; chiaki-ng writes "0" for none.
    private static func hasPasscode(_ row: Row) -> Bool {
        guard let text = row["console_pin"] as? String else {
            return false
        }
        return text.count == 4 && text.utf8.allSatisfy {
            (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains($0)
        }
    }

    private static func addresses(_ values: Values, for entries: [Entry]) -> ([ManualAddress], unused: Int) {
        var found: [ManualAddress] = []
        let listed = values.count(of: "manual_hosts")
        for index in 0 ..< min(listed, maximumEntries) {
            let row = values.row("manual_hosts", index)
            guard row["registered"] as? Bool == true, let bytes = row["registered_mac"] as? Data,
                  let owner = entries.first(where: { $0.hardwareID.bytes == Array(bytes) }),
                  let address = address(row["host"], for: owner.firmware.kind),
                  !found.contains(where: { $0.console == owner.hardwareID })
            else {
                continue
            }
            found.append(ManualAddress(address: address, console: owner.hardwareID))
        }
        return (found, listed - found.count)
    }

    /// An address made only of the characters of host names and IP addresses; a PS4 has no IPv6 Remote Play.
    private static func address(_ value: Any?, for kind: ConsoleKind) -> ConsoleAddress? {
        guard let text = value as? String, let address = ConsoleAddress(text),
              address.text.unicodeScalars.allSatisfy({
                  $0.isASCII && ($0.properties.isAlphabetic || $0.properties.numericType != nil
                      || ".-_:[]%".unicodeScalars.contains($0))
              }),
              kind == .ps5 || !address.text.contains(":")
        else {
            return nil
        }
        return address
    }
}

/// Why an entry of the settings is refused.
private struct Refusal: Error {
    /// The reason.
    let reason: ChiakiNGImportProblem.ConsoleReason
}

/// A console entry whose values all have the right type and length.
private struct Entry {
    let hardwareID: HardwareID
    let firmware: ConsoleFirmware
    let name: String?
    let registrationKey: Data
    let remotePlayKey: Data
    let keyType: UInt32
    let hasPasscode: Bool

    var shownName: String {
        name ?? (firmware.kind == .ps5
            ? "PS5"
            : "PS4")
    }

    func console(at address: ConsoleAddress?) -> ChiakiNGSettingsFile.Console? {
        guard let credentials = PairingCredentials(
            registrationKey: Self.secret(registrationKey), remotePlayKey: Self.secret(remotePlayKey),
            keyType: keyType
        ) else {
            return nil
        }
        return ChiakiNGSettingsFile.Console(
            facts: StoredConsole(
                hardwareID: hardwareID, firmware: firmware, name: shownName,
                nameSource: name == nil
                    ? .generation
                    : .pairing,
                address: address?.text
            ),
            credentials: credentials
        )
    }

    private static func secret(_ data: Data) -> SecretBytes {
        SecretBytes(count: data.count) { buffer in
            _ = data.copyBytes(to: buffer)
        }
    }
}

/// The flat dictionary `QSettings` writes.
private struct Values {
    private let values: [String: Any]

    init(_ values: [String: Any]) {
        self.values = values
    }

    subscript(key: String) -> Any? {
        values[key]
    }

    /// The number of entries of a list; none when the count is missing or not a sensible number.
    func count(of list: String) -> Int {
        guard let count = integer("\(list).size"), count > 0 else {
            return 0
        }
        return Int(clamping: count)
    }

    func row(_ list: String, _ index: Int) -> Row {
        Row(values: self, prefix: "\(list).\(index + 1).")
    }

    /// A whole number. Booleans and fractions, which Foundation would convert, are refused.
    func integer(_ key: String) -> Int64? {
        guard let number = values[key] as? NSNumber, CFGetTypeID(number) == CFNumberGetTypeID(),
              !CFNumberIsFloatType(number)
        else {
            return nil
        }
        return number.int64Value
    }
}

/// One entry of a list `QSettings` wrote.
private struct Row {
    let values: Values
    let prefix: String

    subscript(key: String) -> Any? {
        values[prefix + key]
    }

    func integer(_ key: String) -> Int64? {
        values.integer(prefix + key)
    }
}
