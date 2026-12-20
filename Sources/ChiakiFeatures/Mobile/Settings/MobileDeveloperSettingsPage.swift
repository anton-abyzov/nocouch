import ChiakiModels
import ComposableArchitecture
import MenuFocus
import SwiftUI
#if canImport(UIKit)
    import UIKit
#endif

/// The Developer page in the touch library: logging, API capture, the log folder and the error report, with
/// developer previews, sample consoles and Takion versions in debug builds.
struct MobileDeveloperSettingsPage: View {
    @Bindable private var logging: StoreOf<PersistedSettingFeature<LogSettings>>
    private let developer: StoreOf<DeveloperSettingsFeature>
    #if DEBUG
        @Bindable private var takion: StoreOf<PersistedSettingFeature<DeveloperSettings>>
    #endif

    @AppStorage(DeveloperPreviewSetting.samplePreorders) private var samplePreorders = false
    @AppStorage(DeveloperPreviewSetting.layeredConsoleCards) private var layeredConsoleCards = true
    @AppStorage(DeveloperPreviewSetting.sampleConsoles) private var samples = SampleConsoleList()

    /// Creates the page.
    ///
    /// - Parameter settings: The settings, scoped to the log settings and the Developer tab feature.
    init(settings: StoreOf<SettingsFeature>) {
        let developer = settings.scope(state: \.developer, action: \.developer)
        logging = settings.scope(state: \.logging, action: \.logging)
        self.developer = developer
        #if DEBUG
            takion = developer.scope(state: \.takion, action: \.takion)
        #endif
    }

    var body: some View {
        form
            .onAppear {
                logging.send(.appeared)
                developer.send(.appeared)
            }
        #if canImport(UIKit)
            .sheet(item: Binding(
                get: { developer.sharedReport },
                set: { shared in
                    if shared == nil {
                        developer.send(.shareDismissed)
                    }
                }
            )) { shared in
                ReportShareSheet(file: shared.file) {
                    developer.send(.shareDismissed)
                }
                .presentationDetents([.medium, .large])
                // Asked before the page underneath: moves and Confirm stay off the page while the sheet is up,
                // and Back closes the sheet
                .menuHandlers(
                    move: { _, _ in true },
                    activate: { _ in true },
                    back: { _ in
                        developer.send(.shareDismissed)
                        return true
                    }
                )
            }
        #endif
    }

    @ViewBuilder
    private var form: some View {
        #if DEBUG
            MobileSettingsForm {
                loggingGroup
                folderGroup
                loggingBanner
                troubleshootingGroup
                previewsGroup
            } trailing: {
                sampleConsoleGroups
                Group {
                    takionGroup
                    if CloudBuild.included {
                        libraryGroup
                    }
                    SettingsPersistenceBanner(takion.setting, subject: .mobileDeveloperPersistenceSubject) {
                        takion.send(.retry)
                    }
                }
                .disabled(!takion.isEditable)
            }
        #else
            MobileSettingsForm {
                loggingGroup
                folderGroup
                loggingBanner
                troubleshootingGroup
            }
        #endif
    }

    private var loggingGroup: some View {
        MobileSettingsGroup(
            .mobileDeveloperLogging,
            footer: .mobileDeveloperLoggingFooter
        ) {
            MobileToggleRow(.mobileDeveloperShowLiveLog, isOn: $logging.draft.showLiveLogButton)
            MobileToggleRow(.mobileDeveloperCaptureAPI, isOn: $logging.draft.captureAPI)
            MobileToggleRow(.mobileDeveloperRedactIdentifiers, isOn: $logging.draft.redactIdentifiers)
            MobilePickerRow(
                .mobileDeveloperVerbosity,
                selection: $logging.draft.level,
                choices: LogLevel.allCases,
                verbatimLabel: { level in
                    level.rawValue.capitalized
                }
            )
        }
        .disabled(!logging.isEditable)
    }

    private var folderGroup: some View {
        MobileSettingsGroup(.mobileDeveloperLogFolder) {
            MobileValueRow(.mobileDeveloperLocation, verbatim: logging.draft.directory)
            MobileButtonRow(.mobileDeveloperShareReport) {
                developer.send(.shareReport)
            }
            .overlay(alignment: .trailing) {
                if case .building = developer.report, developer.buildingShare {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.trailing, 16)
                }
            }
            MobileButtonRow(.mobileDeveloperExportReport) {
                developer.send(.exportReport)
            }
            .overlay(alignment: .trailing) {
                if case .building = developer.report, !developer.buildingShare {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.trailing, 16)
                }
            }
            if developer.report == .failed {
                errorRow(.mobileDeveloperReportFailed)
            }
            if developer.logHealth == .unwritable {
                errorRow(.mobileDeveloperLogUnwritable)
            }
        }
    }

    private var troubleshootingGroup: some View {
        MobileSettingsGroup(
            .mobileDeveloperTroubleshooting,
            footer: .mobileDeveloperResetSignInsFooter
        ) {
            MobileButtonRow(.mobileDeveloperResetSignIns, destructive: true) {
                developer.send(.resetSignIns)
            }
            .accessibilityIdentifier("reset-sign-ins")
        }
    }

    private var loggingBanner: some View {
        SettingsPersistenceBanner(
            logging.setting,
            subject: .mobileDeveloperLoggingPersistenceSubject,
            invalid: .mobileDeveloperLoggingInvalid
        ) {
            logging.send(.retry)
        }
    }

    private func errorRow(_ message: LocalizedStringResource) -> some View {
        Text(message)
            .font(.caption)
            .foregroundStyle(.red)
            .frame(maxWidth: .infinity, alignment: .leading)
            .mobileRowPadding()
    }

    #if DEBUG
        private var previewsGroup: some View {
            MobileSettingsGroup(.mobileDeveloperPreviews) {
                MobileToggleRow(.mobileDeveloperSamplePreorders, isOn: $samplePreorders)
                MobileToggleRow(.mobileDeveloperLayeredCards, isOn: $layeredConsoleCards)
            }
        }

        @ViewBuilder
        private var sampleConsoleGroups: some View {
            ForEach(Array(samples.consoles.enumerated()), id: \.offset) { index, sample in
                MobileSettingsGroup(verbatim: samples.name(at: index)) {
                    MobilePickerRow(.mobileDeveloperModel, selection: Binding(
                        get: { sample.model },
                        set: { samples.setModel($0, at: index) }
                    ),
                    choices: SampleConsole.Model.allCases) { model in
                        model.title
                    }
                    .accessibilityIdentifier("sample-console-model-\(index)")
                    MobilePickerRow(.mobileDeveloperRecentlyPlayed, selection: Binding(
                        get: { sample.shownRecentlyPlayed },
                        set: { samples.setRecentlyPlayed($0, at: index) }
                    ),
                    choices: SampleConsole.RecentlyPlayed.allCases) { state in
                        state.title
                    }
                    .disabled(sample.model == .ps4)
                    .accessibilityIdentifier("sample-console-recently-played-\(index)")
                    MobileButtonRow(.commonRemove, destructive: true) {
                        samples.remove(at: index)
                    }
                    .accessibilityLabel(Text(.mobileDeveloperRemoveSample(name: samples.name(at: index))))
                    .accessibilityIdentifier("sample-console-remove-\(index)")
                }
            }
            MobileSettingsGroup(
                samples.consoles.isEmpty
                    ? .mobileDeveloperSampleConsoles
                    : nil
            ) {
                MobileButtonRow(.mobileDeveloperAddSample) {
                    samples.add()
                }
                .disabled(samples.isFull)
                .accessibilityIdentifier("sample-console-add")
            }
        }

        private var takionGroup: some View {
            MobileSettingsGroup(.mobileDeveloperTakionVersion) {
                ForEach(TakionTarget.allCases, id: \.self) { target in
                    MobilePickerRow(
                        target.title,
                        selection: $takion.draft[target],
                        choices: developer.state.choices(for: target)
                    ) { version in
                        DeveloperSettings.versionTitle(
                            for: version,
                            build: developer.state.buildTakionVersion(for: target)
                        )
                    }
                    MobileToggleRow(
                        .mobileDeveloperNegotiateVersion,
                        detail: target.title,
                        isOn: $takion.draft[negotiation: target]
                    )
                }
            }
        }

        private var libraryGroup: some View {
            MobileSettingsGroup(.mobileDeveloperCloudLibrary) {
                MobilePickerRow(
                    .mobileDeveloperRefreshCooldown,
                    selection: $takion.draft.libraryRefreshCooldownMinutes,
                    choices: DeveloperSettings.libraryRefreshCooldownChoices
                ) { minutes in
                    DeveloperSettings.libraryRefreshCooldownTitle(minutes: minutes)
                }
            }
        }
    #endif
}

#if canImport(UIKit)
    /// The system share sheet for the error report, which closes itself once the report is shared or the sheet
    /// is cancelled.
    private struct ReportShareSheet: UIViewControllerRepresentable {
        /// The report file.
        let file: URL

        /// Runs when the sheet finishes.
        let finished: () -> Void

        func makeUIViewController(context: Context) -> UIActivityViewController {
            let controller = UIActivityViewController(activityItems: [file], applicationActivities: nil)
            controller.completionWithItemsHandler = { _, _, _, _ in
                finished()
            }
            return controller
        }

        func updateUIViewController(_ controller: UIActivityViewController, context: Context) {
        }
    }
#endif
