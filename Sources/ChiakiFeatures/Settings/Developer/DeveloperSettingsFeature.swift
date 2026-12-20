import ChiakiClients
import ChiakiDiagnostics
import ChiakiModels
import ComposableArchitecture
import Foundation

/// The Developer tab beyond logging: Takion versions, the log's health and the error report.
@Reducer
public struct DeveloperSettingsFeature {
    /// Whether the log file can be written.
    public enum LogHealth: Equatable, Sendable {
        /// Not checked yet.
        case unchecked

        /// Being checked by the operation with this id.
        case checking(OperationID)

        /// The last check found the log and capture files writable.
        case healthy

        /// The last check found a file that could not be written.
        case unwritable
    }

    /// Where building the error report is.
    public enum ReportExport: Equatable, Sendable {
        /// Nothing is being built.
        case idle

        /// The report is being built by the operation with this id.
        case building(OperationID)

        /// The last report could not be built.
        case failed
    }

    /// The error report as a file to share.
    public struct SharedReport: Equatable, Identifiable, Sendable {
        /// The file.
        public let file: URL

        /// The file, which identifies the sheet showing it.
        public var id: URL {
            file
        }
    }

    /// The tab's state.
    @ObservableState
    public struct State: Equatable, Sendable {
        /// The saved Takion version settings.
        public var takion = PersistedSettingFeature<DeveloperSettings>.State()

        /// The Takion versions this build negotiates when a target is automatic.
        public internal(set) var buildTakionVersions: [TakionTarget: UInt32] = [:]

        /// Whether the log can be written.
        public internal(set) var logHealth = LogHealth.unchecked

        /// Where building the error report is.
        public internal(set) var report = ReportExport.idle

        /// The error report written to a file for the share sheet, while the sheet is open.
        public internal(set) var sharedReport: SharedReport?

        /// Whether the report being built is for the share sheet rather than for showing.
        public internal(set) var buildingShare = false

        /// Creates the tab with nothing loaded.
        public init() {
        }

        /// The versions a target can be pinned to, automatic first.
        ///
        /// - Parameter target: The connection kind.
        /// - Returns: The versions to offer.
        public func choices(for target: TakionTarget) -> [UInt32] {
            [DeveloperSettings.automaticTakionVersion] + DeveloperSettings.takionVersions(for: target)
        }

        /// The version this build negotiates for a target left automatic.
        ///
        /// - Parameter target: The connection kind.
        /// - Returns: The build's version.
        public func buildTakionVersion(for target: TakionTarget) -> UInt32 {
            buildTakionVersions[target] ?? DeveloperSettings.automaticTakionVersion
        }
    }

    /// Everything the Developer tab reacts to.
    public enum Action: Equatable, Sendable {
        /// The saved Takion version settings.
        case takion(PersistedSettingFeature<DeveloperSettings>.Action)

        /// The tab appeared.
        case appeared

        /// The log health check finished.
        case logHealthChecked(OperationID, healthy: Bool)

        /// Build the error report.
        case exportReport

        /// Building the error report finished.
        case reportBuilt(OperationID, String?)

        /// Build the error report and write it to a file to share.
        case shareReport

        /// The error report to share was written, or `nil` when it could not be built or written.
        case reportShareReady(OperationID, URL?)

        /// The share sheet closed.
        case shareDismissed

        /// Reset every sign-in and pairing, which asks first.
        case resetSignIns

        /// What the parent is told.
        case delegate(Delegate)

        /// What the Developer tab reports to its parent.
        @CasePathable
        public enum Delegate: Equatable, Sendable {
            /// An error report was built and should be shown.
            case reportReady(String)

            /// The user wants to reset every sign-in and pairing and has not confirmed it yet.
            case resetRequested
        }
    }

    @Dependency(\.date.now) private var now
    @Dependency(\.logSettings) private var logging
    @Dependency(\.settings) private var settings
    @Dependency(\.uuid) private var uuid

    /// Creates the reducer.
    public init() {
    }

    /// The reducer.
    public var body: some ReducerOf<Self> {
        Scope(state: \.takion, action: \.takion) {
            PersistedSettingFeature<DeveloperSettings>()
        }
        Reduce { state, action in
            switch action {
            case .takion, .delegate:
                return .none
            case .resetSignIns:
                return .send(.delegate(.resetRequested))
            case .appeared:
                // A share started before the page closed is not shown when the page opens again
                state.sharedReport = nil
                if state.buildingShare {
                    state.report = .idle
                    state.buildingShare = false
                }
                let id = OperationID(uuid: uuid())
                state.logHealth = .checking(id)
                state.buildTakionVersions = Dictionary(
                    uniqueKeysWithValues: TakionTarget.allCases.map { target in
                        (target, settings.buildTakionVersion(target))
                    }
                )
                return .merge(
                    .send(.takion(.appeared)),
                    .run { [logging] send in
                        await send(.logHealthChecked(id, healthy: logging.health()))
                    }
                )
            case let .logHealthChecked(id, healthy):
                guard state.logHealth == .checking(id) else {
                    return .none
                }
                state.logHealth = healthy
                    ? .healthy
                    : .unwritable
                return .none
            case .exportReport:
                if case .building = state.report {
                    return .none
                }
                let id = OperationID(uuid: uuid())
                state.report = .building(id)
                return .run { [logging] send in
                    let text = try? await logging.exportReport()
                    await send(.reportBuilt(id, text))
                }
            case .shareReport:
                if case .building = state.report {
                    return .none
                }
                let id = OperationID(uuid: uuid())
                state.report = .building(id)
                state.buildingShare = true
                let name = ErrorReport.suggestedFileName(now: now)
                return .run { [logging] send in
                    guard let text = try? await logging.exportReport() else {
                        await send(.reportShareReady(id, nil))
                        return
                    }
                    let folder = FileManager.default.temporaryDirectory
                        .appending(path: "Shared error reports", directoryHint: .isDirectory)
                    let file = folder.appending(path: name)
                    do {
                        try? FileManager.default.removeItem(at: folder)
                        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        try Data(text.utf8).write(to: file, options: .atomic)
                        await send(.reportShareReady(id, file))
                    } catch {
                        await send(.reportShareReady(id, nil))
                    }
                }
            case let .reportShareReady(id, file):
                guard state.report == .building(id) else {
                    return .none
                }
                state.buildingShare = false
                guard let file else {
                    state.report = .failed
                    return .none
                }
                state.report = .idle
                state.sharedReport = SharedReport(file: file)
                return .none
            case .shareDismissed:
                state.sharedReport = nil
                return .none
            case let .reportBuilt(id, text):
                guard state.report == .building(id) else {
                    return .none
                }
                guard let text else {
                    state.report = .failed
                    return .none
                }
                state.report = .idle
                return .send(.delegate(.reportReady(text)))
            }
        }
    }
}
