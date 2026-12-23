import ChiakiClients
@testable import ChiakiFeatures
import ChiakiModels
import ComposableArchitecture
import Foundation
import Testing

@MainActor
@Suite struct ChiakiNGImportFeatureTests {
    private let console = HardwareID(hex: "0a0b0c0d0e0f")!
    private let profile = AccountProfile(
        id: UUID(uuidString: "00000000-0000-0000-0000-0000000000AA")!, name: "PSN account",
        method: .accountID, accountID: AccountID(value: 7)
    )

    private func uuid(_ value: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012X", value))!
    }

    private func preview(
        account: ChiakiNGImportPreview.Account = .found,
        standing: ChiakiNGImportPreview.Standing = .new
    ) -> ChiakiNGImportPreview {
        ChiakiNGImportPreview(
            consoles: [.init(id: console, name: "Den", kind: .ps5, standing: standing)], problems: [],
            account: account
        )
    }

    private func report(imported: Bool = true) -> ChiakiNGImportReport {
        ChiakiNGImportReport(
            profile: imported
                ? profile
                : nil,
            owner: .accountInFile,
            consoles: [.init(id: console, name: "Den", kind: .ps5, outcome: imported
                    ? .imported
                    : .alreadyImported)],
            problems: []
        )
    }

    private func reviewing(_ preview: ChiakiNGImportPreview) -> ChiakiNGImportFeature.State {
        var state = ChiakiNGImportFeature.State()
        state.preview = preview
        state.phase = .reviewing
        return state
    }

    @Test func nothingIsOfferedWithoutASettingsFileOrConsoles() async {
        let store = TestStore(initialState: ChiakiNGImportFeature.State()) {
            ChiakiNGImportFeature()
        }
        await store.send(.check)
        await store.receive(.checked(.failure(.notFound)))
        #expect(!store.state.isOffered)
        await store.send(.view(.open))
        let empty = ChiakiNGImportPreview(consoles: [], problems: [.addresses(count: 1)], account: .found)
        await store.send(.checked(.success(empty))) {
            $0.preview = empty
        }
        #expect(!store.state.isOffered)
        let elsewhere = ChiakiNGImportPreview(
            consoles: [], problems: [.otherProfiles(count: 1)], account: .found
        )
        await store.send(.checked(.success(elsewhere))) {
            $0.preview = elsewhere
        }
        #expect(store.state.isOffered)
        let broken = ChiakiNGImportPreview(
            consoles: [], problems: [.console(name: "Den", reason: .pairingKeys)], account: .found
        )
        await store.send(.checked(.success(broken))) {
            $0.preview = broken
        }
        #expect(store.state.isOffered)
    }

    @Test(arguments: [ChiakiNGImportFailure.unreadable, .malformed])
    func settingsThatCannotBeReadAreExplained(_ failure: ChiakiNGImportFailure) async {
        let store = TestStore(initialState: ChiakiNGImportFeature.State()) {
            ChiakiNGImportFeature()
        }
        await store.send(.checked(.failure(failure))) {
            $0.checkFailure = failure
        }
        #expect(store.state.isOffered)
        #expect(!store.state.canConfirm)
        await store.send(.view(.open)) {
            $0.phase = .failed(failure)
        }
        await store.send(.view(.close)) {
            $0.phase = .closed
        }
        await store.receive(.check)
        await store.receive(.checked(.failure(.notFound))) {
            $0.checkFailure = nil
        }
        #expect(!store.state.isOffered)
    }

    @Test func nothingIsImportedBeforeTheUserConfirms() async {
        let asked = LockIsolated<[ChiakiNGImportRequest]>([])
        let found = preview()
        let done = report()
        let (saving, saved) = AsyncStream<Void>.makeStream()
        let store = TestStore(initialState: ChiakiNGImportFeature.State()) {
            ChiakiNGImportFeature()
        } withDependencies: {
            $0.uuid = .incrementing
            $0.chiakiNGImport.preview = { _ in
                .success(found)
            }
            $0.chiakiNGImport.importConsoles = { request in
                asked.withValue {
                    $0.append(request)
                }
                for await _ in saving {}
                return .success(done)
            }
        }
        await store.send(.check)
        await store.receive(.checked(.success(found))) {
            $0.preview = found
        }
        await store.send(.view(.confirm))
        await store.send(.view(.open)) {
            $0.phase = .reviewing
        }
        #expect(asked.value.isEmpty)
        await store.send(.view(.confirm)) {
            $0.phase = .importing(OperationID(uuid: uuid(0)))
        }
        await store.send(.view(.close))
        saved.finish()
        await store.receive(.importFinished(OperationID(uuid: uuid(0)), .success(done))) {
            $0.phase = .finished(done)
        }
        #expect(asked.value == [ChiakiNGImportRequest(
            consoles: [console], fallbackProfile: nil, newProfile: uuid(1), newProfileName: "PSN account"
        )])
        await store.send(.view(.close)) {
            $0.phase = .closed
        }
        await store.receive(.delegate(.imported(profile)))
        await store.receive(.check)
        await store.receive(.checked(.success(found)))
    }

    @Test func closingAReportWithoutNewConsolesTellsTheParentNothing() async {
        var state = reviewing(preview(standing: .alreadyImported))
        #expect(!state.canConfirm)
        state.phase = .finished(report(imported: false))
        let store = TestStore(initialState: state) {
            ChiakiNGImportFeature()
        }
        await store.send(.view(.close)) {
            $0.phase = .closed
        }
        await store.receive(.check)
        await store.receive(.checked(.failure(.notFound))) {
            $0.preview = nil
        }
    }

    @Test func withoutAnAccountTheUserIsSentToTheAccountIDScreen() async {
        let store = TestStore(initialState: reviewing(preview(account: .missing))) {
            ChiakiNGImportFeature()
        }
        #expect(store.state.needsAccountID)
        await store.send(.view(.confirm))
        await store.send(.view(.enterAccountID)) {
            $0.phase = .closed
        }
        await store.receive(.delegate(.accountIDRequested))
    }

    @Test func withoutAnAccountTheSelectedProfileIsNamedAndUsed() async {
        @Shared(.accounts) var accounts
        @Shared(.selectedAccount) var selected
        $accounts.withLock {
            $0 = [RegistrationFlow.Profile(profile)]
        }
        $selected.withLock {
            $0 = profile.id
        }
        let asked = LockIsolated<UUID?>(nil)
        let store = TestStore(initialState: reviewing(preview(account: .missing))) {
            ChiakiNGImportFeature()
        } withDependencies: {
            $0.uuid = .incrementing
            $0.chiakiNGImport.importConsoles = { request in
                asked.setValue(request.fallbackProfile)
                return .failure(.changed)
            }
        }
        #expect(store.state.fallbackProfile?.name == "PSN account")
        #expect(!store.state.needsAccountID)
        await store.send(.view(.confirm)) {
            $0.phase = .importing(OperationID(uuid: uuid(0)))
        }
        await store.receive(.importFinished(OperationID(uuid: uuid(0)), .failure(.changed))) {
            $0.phase = .failed(.changed)
        }
        #expect(asked.value == profile.id)
    }

    @Test func theImportedProfileIsSelectedAndItsConsolesShownInTheLibrary() async {
        var state = RootFeature.State(route: .welcome)
        state.catalogStatus = .loaded
        let registered = RegisteredConsole(
            hardwareID: console.hex, id: uuid(500), name: "Den", accountID: profile.id, address: "Den",
            ps5: true, remoteDeviceID: nil
        )
        let store = TestStore(initialState: state) {
            RootFeature()
        } withDependencies: {
            $0.uuid = .incrementing
            $0.date = .constant(Date(timeIntervalSince1970: 0))
            $0.continuousClock = ImmediateClock()
            $0.logger = .disabled
            $0.accounts.refresh = {
                .failure(.refreshFailed)
            }
            $0.consoles.pairings = {
                .success([registered])
            }
        }
        store.exhaustivity = .off
        await store.send(.chiakiNGImport(.delegate(.imported(profile))))
        await store.receive(\.consoleCatalog.delegate.loaded)
        #expect(store.state.route == .library)
        #expect(store.state.selectedAccount == profile.id)
        #expect(store.state.registrations.count == 1)
    }

    @Test func askingForAnAccountIDOpensTheExistingScreen() async {
        let store = TestStore(initialState: RootFeature.State(route: .welcome)) {
            RootFeature()
        }
        store.exhaustivity = .off
        await store.send(.chiakiNGImport(.delegate(.accountIDRequested)))
        await store.receive(\.view.chooseAccountID)
        #expect(store.state.route.is(\.accountIDEntry))
    }

    #if os(macOS)
        @Test func theImportIsAFocusStopOnlyWhenOffered() {
            let plain = EntryFocusGraph.Conditions()
            let offering = EntryFocusGraph.Conditions(offersChiakiNGImport: true)
            let stop = EntryFocusGraph.Stop.action("Import from chiaki-ng")
            for screen in [EntryFocusGraph.Screen.welcome, .addConsoleByAddress] {
                #expect(EntryFocusGraph.stops(on: screen, plain)?.contains(stop) == false)
                #expect(EntryFocusGraph.stops(on: screen, offering)?.contains(stop) == true)
            }
        }
    #endif
}
