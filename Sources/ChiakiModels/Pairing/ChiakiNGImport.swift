import Foundation

/// What chiaki-ng's settings offer to import, without any key or account id.
public struct ChiakiNGImportPreview: Equatable, Sendable {
    /// Whether chiaki-ng's settings name the PSN account the pairings belong to.
    public enum Account: Hashable, Sendable {
        /// The settings hold a valid account id.
        case found

        /// The settings hold no account id.
        case missing

        /// The settings hold an account id that is damaged.
        case invalid
    }

    /// What importing a console would do.
    public enum Standing: Hashable, Sendable {
        /// The console would be added.
        case new

        /// The same pairing is saved already, so nothing would change.
        case alreadyImported

        /// The account holds a different pairing with the console, which would be kept.
        case keepsExisting

        /// The console is saved as the other PlayStation generation, so it would be skipped.
        case differentKind
    }

    /// One console that can be read from chiaki-ng's settings.
    public struct Console: Equatable, Identifiable, Sendable {
        /// The console's hardware id.
        public let id: HardwareID

        /// The console's nickname, or its generation when it has none.
        public let name: String

        /// The console's generation.
        public let kind: ConsoleKind

        /// What importing it would do.
        public let standing: Standing

        /// Describes a console.
        ///
        /// - Parameters:
        ///   - id: The console's hardware id.
        ///   - name: The console's nickname.
        ///   - kind: The console's generation.
        ///   - standing: What importing it would do.
        public init(id: HardwareID, name: String, kind: ConsoleKind, standing: Standing) {
            self.id = id
            self.name = name
            self.kind = kind
            self.standing = standing
        }
    }

    /// The consoles that can be read, in the order chiaki-ng lists them.
    public let consoles: [Console]

    /// What cannot be imported, and why.
    public let problems: [ChiakiNGImportProblem]

    /// Whether the settings name the account.
    public let account: Account

    /// Describes what was found.
    ///
    /// - Parameters:
    ///   - consoles: The consoles that can be read.
    ///   - problems: What cannot be imported, and why.
    ///   - account: Whether the settings name the account.
    public init(consoles: [Console], problems: [ChiakiNGImportProblem], account: Account) {
        self.consoles = consoles
        self.problems = problems
        self.account = account
    }

    /// Whether the settings hold any console, readable or not, or keep some in other profiles, so that there is
    /// something to import or to explain.
    public var isWorthShowing: Bool {
        !consoles.isEmpty || problems.contains(where: \.concernsConsole)
    }
}

/// Something in chiaki-ng's settings that is not imported.
public enum ChiakiNGImportProblem: Hashable, Sendable {
    /// Why one console cannot be imported.
    public enum ConsoleReason: Hashable, Sendable {
        /// The console type is missing or not one this app knows.
        case unknownType

        /// The hardware id is missing or has the wrong length.
        case hardwareID

        /// A pairing key or its type is missing, blank or has the wrong length.
        case pairingKeys

        /// A later entry for the same console replaces this one, as it does in chiaki-ng.
        case replaced
    }

    /// A console, by nickname when it has one, that cannot be imported.
    case console(name: String?, reason: ConsoleReason)

    /// More consoles were listed than are read.
    case tooManyConsoles(ignored: Int)

    /// The console's login passcode, which is not imported.
    case loginPasscode(name: String)

    /// Addresses added by hand that belong to no console that can be imported, or are not usable.
    case addresses(count: Int)

    /// Other chiaki-ng profiles, which keep their consoles in files that are not read.
    case otherProfiles(count: Int)

    /// Whether consoles are, or can be, left out because of the problem.
    public var concernsConsole: Bool {
        switch self {
        case .console, .tooManyConsoles, .otherProfiles:
            true
        case .loginPasscode, .addresses:
            false
        }
    }
}

/// A confirmed import from chiaki-ng's settings.
public struct ChiakiNGImportRequest: Equatable, Sendable {
    /// The consoles the user saw before confirming.
    public let consoles: Set<HardwareID>

    /// The saved profile the user agreed to import under when chiaki-ng's settings name no account.
    public let fallbackProfile: UUID?

    /// The id a new profile is saved under when the account has none.
    public let newProfile: UUID

    /// The display name of that new profile.
    public let newProfileName: String

    /// Describes a confirmed import.
    ///
    /// - Parameters:
    ///   - consoles: The consoles the user saw before confirming.
    ///   - fallbackProfile: The profile to use when the settings name no account.
    ///   - newProfile: The id of a new profile.
    ///   - newProfileName: The display name of a new profile.
    public init(consoles: Set<HardwareID>, fallbackProfile: UUID?, newProfile: UUID, newProfileName: String) {
        self.consoles = consoles
        self.fallbackProfile = fallbackProfile
        self.newProfile = newProfile
        self.newProfileName = newProfileName
    }
}

/// What an import from chiaki-ng's settings did.
public struct ChiakiNGImportReport: Equatable, Sendable {
    /// What happened to one console.
    public enum Outcome: Hashable, Sendable {
        /// The console and its pairing were saved.
        case imported

        /// The same pairing was saved already; nothing changed.
        case alreadyImported

        /// The account holds a different pairing with the console, which was kept.
        case keptExisting

        /// The console is saved as the other PlayStation generation, so it was skipped.
        case differentKind

        /// The console could not be saved.
        case failed
    }

    /// Whose account the consoles were imported under.
    public enum Owner: Hashable, Sendable {
        /// The account chiaki-ng's settings name.
        case accountInFile

        /// The profile the user agreed to, because the settings name no account.
        case chosenProfile
    }

    /// One console and what happened to it.
    public struct Console: Equatable, Identifiable, Sendable {
        /// The console's hardware id.
        public let id: HardwareID

        /// The console's nickname, or its generation when it has none.
        public let name: String

        /// The console's generation.
        public let kind: ConsoleKind

        /// What happened to it.
        public let outcome: Outcome

        /// Describes what happened to a console.
        ///
        /// - Parameters:
        ///   - id: The console's hardware id.
        ///   - name: The console's nickname.
        ///   - kind: The console's generation.
        ///   - outcome: What happened to it.
        public init(id: HardwareID, name: String, kind: ConsoleKind, outcome: Outcome) {
            self.id = id
            self.name = name
            self.kind = kind
            self.outcome = outcome
        }
    }

    /// The profile that holds the imported pairings, or `nil` when nothing was imported.
    public let profile: AccountProfile?

    /// Whose account the profile is.
    public let owner: Owner

    /// Every console that could be read, and what happened to it.
    public let consoles: [Console]

    /// What was not imported, and why.
    public let problems: [ChiakiNGImportProblem]

    /// Describes a finished import.
    ///
    /// - Parameters:
    ///   - profile: The profile that holds the imported pairings.
    ///   - owner: Whose account the profile is.
    ///   - consoles: What happened to each console.
    ///   - problems: What was not imported, and why.
    public init(
        profile: AccountProfile?,
        owner: Owner,
        consoles: [Console],
        problems: [ChiakiNGImportProblem]
    ) {
        self.profile = profile
        self.owner = owner
        self.consoles = consoles
        self.problems = problems
    }

    /// How many consoles were imported.
    public var importedCount: Int {
        consoles.count { $0.outcome == .imported }
    }
}

/// Why chiaki-ng's settings could not be read or imported.
public enum ChiakiNGImportFailure: Error, Hashable, Sendable {
    /// chiaki-ng has no settings file for this user.
    case notFound

    /// The file exists but cannot be read, or is not an ordinary file of a plausible size.
    case unreadable

    /// The file is not a property list.
    case malformed

    /// The consoles in the file changed after the user saw them.
    case changed

    /// The settings name no usable account and no profile was chosen instead.
    case accountNeeded

    /// This app's database could not be read or written.
    case storage
}
