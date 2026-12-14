import ChiakiClients
@testable import ChiakiFeatures
import ChiakiModels
import ChiakiTestSupport
import ComposableArchitecture
import Foundation
import MenuFocus
import PlatformUI
import SwiftUI
import Testing

private final class PanelCloses: @unchecked Sendable {
    var count = 0
}

private func panelState() -> PSNAlertsFeature.State {
    var state = PSNAlertsFeature.State()
    state.items = [
        PSNAlertsFeature.Item(
            id: "invitation:s-1",
            kind: .invitation(CloudGameInvitation(
                id: "s-1",
                inviter: "Friend",
                sessionName: "Lobby",
                titleIDs: ["PPSA01234_00"],
                sent: nil,
                unread: true,
                players: 1,
                maxPlayers: 4,
                joining: .joinable
            )),
            arrived: Date(timeIntervalSince1970: 0)
        )
    ]
    return state
}

private struct PartyPanel {
    let store: StoreOf<PSNAlertsFeature>
    let consoles: [PSNAlertsFeature.PartyConsole]
    let asked: LockIsolated<[HardwareID?]>
}

@MainActor private func partyPanel() -> PartyPanel {
    var state = PSNAlertsFeature.State()
    state.items = [
        PSNAlertsFeature.Item(
            id: "party:p-1",
            kind: .party(PSNPartyAlert(sender: "Host", sessionID: "p-1")),
            arrived: Date(timeIntervalSince1970: 0)
        )
    ]
    state.watch = .watching(ProfileID(uuid: UUID(1)), UUID(0))
    let asked = LockIsolated<[HardwareID?]>([])
    let store = Store(initialState: state) {
        PSNAlertsFeature()
    } withDependencies: {
        $0.uuid = .incrementing
        $0.settings = .inMemory()
        $0.platform.notificationPermission = {
            .allowed
        }
        $0.streamSession.joinParty = { _, _, console throws(CloudInvitationFailure) in
            asked.withValue {
                $0.append(console)
            }
        }
    }
    store.send(.settings(.appeared))
    let consoles = [
        PSNAlertsFeature.PartyConsole(hardwareID: HardwareID(hex: "0123456789ab")!, name: "Den"),
        PSNAlertsFeature.PartyConsole(hardwareID: HardwareID(hex: "ba9876543210")!, name: "Attic")
    ]
    return PartyPanel(store: store, consoles: consoles, asked: asked)
}

@MainActor private func joinOnceTheStreamPlays(
    _ target: HomeJoinMachine.Target,
    store: StoreOf<PSNAlertsFeature>,
    harness: MenuFocusHarness
) async {
    await waitUntil(harness) {
        store.homeJoin.phase.isPending
    }
    #expect(store.homeJoin.phase.target == target)
    store.send(.streamChanged(.playing(target.console)))
    await waitUntil(harness) {
        store.homeJoin.phase == .joined(target)
    }
}

extension MenuFocusTests {
    @Test func theNotificationsPanelStartsOnRefreshWalksDownAndBackCloses() async {
        let store = Store(initialState: panelState()) {
            PSNAlertsFeature()
        } withDependencies: {
            $0.uuid = .incrementing
            $0.settings = .inMemory()
            $0.platform.notificationPermission = {
                .allowed
            }
        }
        store.send(.settings(.appeared))
        let closes = PanelCloses()
        let harness = MenuFocusHarness(width: 600, height: 700) { _ in
            MenuFocusHostingView(rootView: PSNAlertsPanel(store: store) {
                closes.count += 1
            })
        }
        defer {
            _ = testNavigator.inputMode.pointerAction()
            harness.close()
        }
        await harness.open()
        _ = testNavigator.inputMode.controllerInput()
        await harness.pause(300)
        let refresh = harness.focusedFrame
        await harness.send(.down)
        let messagesRow = harness.focusedFrame
        #expect(messagesRow != refresh)
        #expect(messagesRow.maxY < refresh.minY)
        await harness.send(.down)
        let mute = harness.focusedFrame
        #expect(mute != refresh)
        await harness.send(.down)
        let invitations = harness.focusedFrame
        #expect(invitations.maxY < mute.minY)
        await harness.send(.confirm)
        await waitUntil(harness) {
            !store.alertSettings.invitations
        }
        #expect(!store.alertSettings.invitations)
        await harness.send(.down)
        #expect(harness.focusedFrame.maxY < invitations.minY)
        await harness.send(.up)
        await harness.send(.up)
        await harness.send(.up)
        #expect(harness.focusedFrame == messagesRow)
        await harness.send(.up)
        #expect(harness.focusedFrame == refresh)
        await harness.send(.up)
        #expect(harness.focusedFrame == refresh)
        await harness.send(.back)
        await waitUntil(harness) {
            closes.count == 1
        }
        #expect(closes.count == 1)
    }

    @Test func aPartysJoinButtonsFollowItsMuteButtonAndJoinOnTheChosenConsole() async {
        let panel = partyPanel()
        let store = panel.store
        let consoles = panel.consoles
        let asked = panel.asked
        let attic = consoles[1].hardwareID
        let closes = PanelCloses()
        let harness = MenuFocusHarness(width: 600, height: 700) { _ in
            MenuFocusHostingView(rootView: PSNAlertsPanel(store: store, consoles: consoles) {
                closes.count += 1
            })
        }
        defer {
            _ = testNavigator.inputMode.pointerAction()
            harness.close()
        }
        await harness.open()
        _ = testNavigator.inputMode.controllerInput()
        await harness.pause(300)
        let refresh = harness.focusedFrame
        await harness.send([.down, .down])
        let mute = harness.focusedFrame
        #expect(mute != refresh)
        await harness.send(.down)
        let joinDen = harness.focusedFrame
        #expect(joinDen.maxY < mute.minY)
        await harness.send(.right)
        let joinAttic = harness.focusedFrame
        #expect(joinAttic.minX > joinDen.maxX)
        await harness.send(.right)
        #expect(harness.focusedFrame == joinAttic)
        await harness.send(.confirm)
        await joinOnceTheStreamPlays(.party("p-1", on: attic), store: store, harness: harness)
        #expect(asked.value == [attic])
        await harness.pause(100)
        let joinedAttic = harness.focusedFrame
        await harness.send(.left)
        let joinedDen = harness.focusedFrame
        #expect(joinedDen.maxX < joinedAttic.minX)
        #expect(joinedDen.midY == joinedAttic.midY)
        await harness.send(.down)
        let invitations = harness.focusedFrame
        #expect(invitations != joinedDen)
        await harness.send(.up)
        #expect(harness.focusedFrame == joinedDen)
        await harness.send(.up)
        #expect(harness.focusedFrame.minX == mute.minX)
        #expect(harness.focusedFrame.minY > joinedDen.maxY)
        await harness.send([.up, .up])
        let top = harness.focusedFrame
        #expect(top.minX == refresh.minX)
        #expect(top.size == refresh.size)
        await harness.send(.up)
        #expect(harness.focusedFrame == top)
        await harness.send(.back)
        await waitUntil(harness) {
            closes.count == 1
        }
        #expect(closes.count == 1)
    }
}

private let cloudMarker = HardwareID(hex: "ffffffffffff")!

@MainActor private func gameInvitationPanel(
    session: String,
    joins: LockIsolated<[String]>,
    plays: LockIsolated<[HardwareID]>,
    starts: LockIsolated<[HardwareID]> = LockIsolated([])
) -> StoreOf<PSNAlertsFeature> {
    var state = PSNAlertsFeature.State()
    state.items = [
        PSNAlertsFeature.Item(
            id: "invitation:\(session)",
            kind: .invitation(CloudGameInvitation(
                id: session,
                inviter: "Friend",
                sessionName: "Lobby",
                titleIDs: ["PPSA01234_00"],
                sent: nil,
                unread: true,
                players: 1,
                maxPlayers: 4,
                joining: .joinable
            )),
            arrived: Date(timeIntervalSince1970: 0)
        )
    ]
    state.watch = .watching(ProfileID(uuid: UUID(1)), UUID(0))
    let store = Store(initialState: state) {
        PSNAlertsFeature()
        Reduce { _, action in
            if case .delegate(.playOn(let console)) = action {
                plays.withValue {
                    $0.append(console)
                }
            }
            if case .delegate(.playInCloud) = action {
                plays.withValue {
                    $0.append(cloudMarker)
                }
            }
            if case .delegate(.startStreamToJoin(let console, _)) = action {
                starts.withValue {
                    $0.append(console)
                }
            }
            return .none
        }
    } withDependencies: {
        $0.uuid = .incrementing
        $0.settings = .inMemory()
        $0.platform.notificationPermission = {
            .allowed
        }
        $0.streamSession.joinOn = { _, joined, _ throws(CloudInvitationFailure) in
            joins.withValue {
                $0.append(joined)
            }
        }
    }
    store.send(.settings(.appeared))
    return store
}

extension MenuFocusTests {
    @Test func aGameInvitationStartsRemotePlayToJoinOnAPS5AndThenOffersPlay() async {
        let session = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
        let den = HardwareID(hex: "0123456789ab")!
        let joins = LockIsolated<[String]>([])
        let plays = LockIsolated<[HardwareID]>([])
        let starts = LockIsolated<[HardwareID]>([])
        let store = gameInvitationPanel(session: session, joins: joins, plays: plays, starts: starts)
        let consoles = [PSNAlertsFeature.PartyConsole(hardwareID: den, name: "Den")]
        let harness = MenuFocusHarness(width: 600, height: 760) { _ in
            MenuFocusHostingView(rootView: PSNAlertsPanel(store: store, consoles: consoles) {
            })
        }
        defer {
            _ = testNavigator.inputMode.pointerAction()
            harness.close()
        }
        await harness.open()
        _ = testNavigator.inputMode.controllerInput()
        await harness.pause(300)
        await harness.send([.down, .down, .down, .confirm])
        await joinOnceTheStreamPlays(.game(session, on: den), store: store, harness: harness)
        #expect(starts.value == [den])
        #expect(joins.value == [session])
        await harness.pause(200)
        await harness.send([.down, .confirm])
        await waitUntil(harness) {
            plays.value == [den]
        }
        #expect(plays.value == [den])
    }
}

extension MenuFocusTests {
    @Test func aGameInvitationIsPlayedInTheCloudWithTheController() async {
        let session = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
        let plays = LockIsolated<[HardwareID]>([])
        let store = gameInvitationPanel(session: session, joins: LockIsolated([]), plays: plays)
        let consoles = [PSNAlertsFeature.PartyConsole(
            hardwareID: HardwareID(hex: "0123456789ab")!,
            name: "Den"
        )]
        let harness = MenuFocusHarness(width: 600, height: 760) { _ in
            MenuFocusHostingView(rootView: PSNAlertsPanel(
                store: store,
                consoles: consoles,
                cloudPlayable: ["invitation:\(session)"]
            ) {
            })
        }
        defer {
            _ = testNavigator.inputMode.pointerAction()
            harness.close()
        }
        await harness.open()
        _ = testNavigator.inputMode.controllerInput()
        await harness.pause(300)
        await harness.send([.down, .down, .down, .down, .confirm])
        await waitUntil(harness) {
            plays.value == [cloudMarker]
        }
        #expect(plays.value == [cloudMarker])
    }
}

@MainActor private func voicePanel(left: LockIsolated<Int>, mutes: LockIsolated<[Bool]>)
    -> StoreOf<PSNAlertsFeature> {
    var state = PSNAlertsFeature.State()
    state.items = [
        PSNAlertsFeature.Item(
            id: "party:p-1",
            kind: .party(PSNPartyAlert(sender: "Host", sessionID: "p-1")),
            arrived: Date(timeIntervalSince1970: 0)
        )
    ]
    state.watch = .watching(ProfileID(uuid: UUID(1)), UUID(0))
    state.voiceAvailable = true
    let status = PartyVoiceStatus(stage: .live, members: [
        PartyVoiceMember(id: "1", onlineID: "me", isYou: true, heard: true, talking: false, muted: false),
        PartyVoiceMember(id: "42", onlineID: "Host", isYou: false, heard: true, talking: true, muted: false)
    ])
    let store = Store(initialState: state) {
        PSNAlertsFeature()
    } withDependencies: {
        $0.uuid = .incrementing
        $0.settings = .inMemory()
        $0.platform.notificationPermission = {
            .allowed
        }
        $0.partyVoice = PartyVoiceClient(
            available: {
                true
            },
            requestMicrophone: {
                true
            },
            start: { _, _, _ in
                AsyncStream { continuation in
                    continuation.yield(.status(status))
                }
            },
            leave: { _ in
                left.withValue {
                    $0 += 1
                }
            },
            setMuted: { _, muted in
                mutes.withValue {
                    $0.append(muted)
                }
            }
        )
    }
    store.send(.settings(.appeared))
    return store
}

extension MenuFocusTests {
    @Test func aPartysVoiceChatIsJoinedMutedAndLeftWithTheController() async {
        let left = LockIsolated(0)
        let mutes = LockIsolated<[Bool]>([])
        let store = voicePanel(left: left, mutes: mutes)
        let closes = PanelCloses()
        let harness = MenuFocusHarness(width: 600, height: 1100) { _ in
            MenuFocusHostingView(rootView: PSNAlertsPanel(store: store) {
                closes.count += 1
            })
        }
        defer {
            _ = testNavigator.inputMode.pointerAction()
            harness.close()
        }
        await harness.open()
        _ = testNavigator.inputMode.controllerInput()
        await harness.pause(300)
        await harness.send([.down, .down, .down, .down, .confirm])
        await waitUntil(harness) {
            store.voice.phase.status?.stage == .live
        }
        #expect(store.voice.phase.status?.stage == .live)
        await harness.pause(300)
        await harness.send(.confirm)
        await waitUntil(harness) {
            mutes.value == [true]
        }
        #expect(mutes.value == [true])
        #expect(left.value == 0)
        await harness.send([.right, .confirm])
        await waitUntil(harness) {
            left.value == 1
        }
        #expect(left.value == 1)
        #expect(mutes.value == [true])
        await harness.send(.back)
        await waitUntil(harness) {
            closes.count == 1
        }
        #expect(closes.count == 1)
    }

    @Test func aVoiceChatKeepsItsControlsWhenItsInvitationIsCleared() async {
        let left = LockIsolated(0)
        let mutes = LockIsolated<[Bool]>([])
        let store = voicePanel(left: left, mutes: mutes)
        let harness = MenuFocusHarness(width: 600, height: 1100) { _ in
            MenuFocusHostingView(rootView: PSNAlertsPanel(store: store) {})
        }
        defer {
            _ = testNavigator.inputMode.pointerAction()
            harness.close()
        }
        await harness.open()
        _ = testNavigator.inputMode.controllerInput()
        await harness.pause(300)
        await harness.send([.down, .down, .down, .down, .confirm])
        await waitUntil(harness) {
            store.voice.phase.status?.stage == .live
        }
        #expect(store.voice.phase.status?.stage == .live)
        await harness.pause(300)
        await harness.send([.up, .up, .up, .up, .right, .confirm])
        await waitUntil(harness) {
            store.items.isEmpty
        }
        #expect(store.items.isEmpty)
        await harness.pause(300)
        await harness.send([.down, .down, .down, .confirm])
        await waitUntil(harness) {
            mutes.value == [true]
        }
        #expect(mutes.value == [true])
        await harness.send([.right, .confirm])
        await waitUntil(harness) {
            left.value == 1
        }
        #expect(left.value == 1)
    }
}

private final class StartedParty: Sendable {
    let events: AsyncStream<PartyVoiceEvent>
    let continuation: AsyncStream<PartyVoiceEvent>.Continuation
    let joined = LockIsolated<[String]>([])
    let left = LockIsolated(0)
    let invited = LockIsolated<[InvitationTarget]>([])

    init() {
        (events, continuation) = AsyncStream.makeStream()
    }
}

private let startedPartyStatus = PartyVoiceStatus(stage: .live, members: [
    PartyVoiceMember(id: "1", onlineID: "me", isYou: true, heard: true, talking: false, muted: false)
], partyID: "p-new")

@MainActor private func startedPartyPanel(
    _ party: StartedParty,
    reportsAtOnce: Bool = true
) -> StoreOf<PSNAlertsFeature> {
    var state = PSNAlertsFeature.State()
    state.watch = .watching(ProfileID(uuid: UUID(1)), UUID(0))
    state.voiceAvailable = true
    let status = startedPartyStatus
    let store = Store(initialState: state) {
        PSNAlertsFeature()
    } withDependencies: {
        $0.uuid = .incrementing
        $0.settings = .inMemory()
        $0.platform.notificationPermission = {
            .allowed
        }
        $0.streamSession = StreamSessionClient(
            invitations: { _ throws(CloudInvitationFailure) in
                []
            },
            friends: { _ throws(CloudInvitationFailure) in
                [PSNFriend(id: "222", onlineID: "Friend", online: true)]
            },
            inviteFriends: { _, target, _ throws(CloudInvitationFailure) in
                party.invited.withValue {
                    $0.append(target)
                }
            }
        )
        $0.partyVoice = PartyVoiceClient(
            available: {
                true
            },
            requestMicrophone: {
                true
            },
            start: { _, _, joined in
                party.joined.withValue {
                    $0.append(joined)
                }
                return AsyncStream { _ in
                }
            },
            startParty: { _, _ in
                if reportsAtOnce {
                    party.continuation.yield(.status(status))
                }
                return party.events
            },
            leave: { _ in
                party.left.withValue {
                    $0 += 1
                }
                party.continuation.yield(.ended(nil))
                party.continuation.finish()
            },
            setMuted: { _, _ in
            }
        )
    }
    store.send(.settings(.appeared))
    return store
}

extension MenuFocusTests {
    @Test func focusStaysOnAShownStopWhileAStartedPartyIsSlowToReport() async {
        let party = StartedParty()
        let store = startedPartyPanel(party, reportsAtOnce: false)
        let harness = MenuFocusHarness(width: 600, height: 1000) { _ in
            MenuFocusHostingView(rootView: PSNAlertsPanel(store: store) {
            })
        }
        defer {
            _ = testNavigator.inputMode.pointerAction()
            harness.close()
        }
        await harness.open()
        _ = testNavigator.inputMode.controllerInput()
        await harness.pause(300)
        await harness.send([.down, .down, .confirm])
        await waitUntil(harness) {
            store.voice.phase.visit != nil
        }
        await harness.pause(400)
        party.continuation.yield(.status(startedPartyStatus))
        await waitUntil(harness) {
            store.voice.phase.status?.stage == .live
        }
        await harness.pause(300)
        await harness.send([.right, .right, .confirm])
        await waitUntil(harness) {
            store.destination?.inviteFriends != nil
        }
        #expect(store.destination?.inviteFriends != nil)
    }

    @Test func aPartyIsStartedFriendsAreInvitedAndItIsRejoinedWithTheController() async {
        let party = StartedParty()
        let store = startedPartyPanel(party)
        let closes = PanelCloses()
        let harness = MenuFocusHarness(width: 600, height: 1000) { _ in
            MenuFocusHostingView(rootView: PSNAlertsPanel(store: store) {
                closes.count += 1
            })
        }
        defer {
            _ = testNavigator.inputMode.pointerAction()
            harness.close()
        }
        await harness.open()
        _ = testNavigator.inputMode.controllerInput()
        await harness.pause(300)
        let refresh = harness.focusedFrame
        await harness.send([.down, .down])
        let start = harness.focusedFrame
        #expect(start.maxY < refresh.minY)
        await harness.send(.confirm)
        await waitUntil(harness) {
            store.voice.phase.status?.stage == .live
        }
        #expect(store.voice.startedParty == "p-new")
        await harness.pause(300)
        await harness.send([.right, .right, .right, .confirm])
        await waitUntil(harness) {
            store.destination?.inviteFriends?.listed.isEmpty == false
        }
        #expect(party.left.value == 0)
        await harness.pause(300)
        await harness.send([.down, .confirm])
        await waitUntil(harness) {
            store.destination?.inviteFriends?.selected == ["222"]
        }
        #expect(store.destination?.inviteFriends?.selected == ["222"])
        await harness.send([.up, .confirm])
        await waitUntil(harness) {
            party.invited.value == [.party("p-new")]
        }
        #expect(party.invited.value == [.party("p-new")])
        await harness.send(.back)
        await waitUntil(harness) {
            store.destination == nil
        }
        #expect(closes.count == 0)
        await harness.pause(300)
        await harness.send(.confirm)
        await waitUntil(harness) {
            store.destination != nil
        }
        #expect(store.destination?.inviteFriends != nil)
        await harness.send(.back)
        await waitUntil(harness) {
            store.destination == nil
        }
        await harness.pause(300)
        await harness.send([.left, .confirm])
        await waitUntil(harness) {
            store.voice.phase.visit == nil
        }
        #expect(party.left.value == 1)
        #expect(party.joined.value.isEmpty)
        await harness.pause(300)
        await harness.send(.confirm)
        await waitUntil(harness) {
            party.joined.value == ["p-new"]
        }
        #expect(party.joined.value == ["p-new"])
        await harness.send(.back)
        await waitUntil(harness) {
            closes.count == 1
        }
        #expect(closes.count == 1)
    }
}

private final class StartAttempts: Sendable {
    let asked = LockIsolated(0)
    let started = LockIsolated(0)
}

@MainActor private func failingStartPanel(
    _ attempts: StartAttempts,
    microphone: Bool,
    invited: Bool = false
) -> StoreOf<PSNAlertsFeature> {
    var state = PSNAlertsFeature.State()
    if invited {
        state.items = [
            PSNAlertsFeature.Item(
                id: "party:p-1",
                kind: .party(PSNPartyAlert(sender: "Host", sessionID: "p-1")),
                arrived: Date(timeIntervalSince1970: 0)
            )
        ]
    }
    state.watch = .watching(ProfileID(uuid: UUID(1)), UUID(0))
    state.voiceAvailable = true
    let store = Store(initialState: state) {
        PSNAlertsFeature()
    } withDependencies: {
        $0.uuid = .incrementing
        $0.settings = .inMemory()
        $0.platform.notificationPermission = {
            .allowed
        }
        $0.partyVoice = PartyVoiceClient(
            available: {
                true
            },
            requestMicrophone: {
                attempts.asked.withValue {
                    $0 += 1
                }
                return microphone
            },
            start: { _, _, _ in
                AsyncStream { _ in
                }
            },
            startParty: { _, _ in
                attempts.started.withValue {
                    $0 += 1
                }
                return AsyncStream { continuation in
                    continuation.yield(.ended(.startRefused))
                    continuation.finish()
                }
            },
            leave: { _ in
            },
            setMuted: { _, _ in
            }
        )
    }
    store.send(.settings(.appeared))
    return store
}

extension MenuFocusTests {
    @Test func aDeniedMicrophoneReturnsFocusToStartAParty() async {
        let attempts = StartAttempts()
        let store = failingStartPanel(attempts, microphone: false)
        let harness = MenuFocusHarness(width: 600, height: 800) { _ in
            MenuFocusHostingView(rootView: PSNAlertsPanel(store: store) {
            })
        }
        defer {
            _ = testNavigator.inputMode.pointerAction()
            harness.close()
        }
        await harness.open()
        _ = testNavigator.inputMode.controllerInput()
        await harness.pause(300)
        await harness.send([.down, .down, .confirm])
        await waitUntil(harness) {
            store.voice.phase == .ended(.microphoneDenied, party: .new)
        }
        #expect(attempts.asked.value == 1)
        await harness.pause(300)
        await harness.send(.confirm)
        await waitUntil(harness) {
            attempts.asked.value == 2
        }
        #expect(attempts.asked.value == 2)
        #expect(attempts.started.value == 0)
    }

    @Test func aDeniedMicrophoneReturnsFocusToJoinVoiceChat() async {
        let attempts = StartAttempts()
        let store = failingStartPanel(attempts, microphone: false, invited: true)
        let harness = MenuFocusHarness(width: 600, height: 800) { _ in
            MenuFocusHostingView(rootView: PSNAlertsPanel(store: store) {
            })
        }
        defer {
            _ = testNavigator.inputMode.pointerAction()
            harness.close()
        }
        await harness.open()
        _ = testNavigator.inputMode.controllerInput()
        await harness.pause(300)
        await harness.send([.down, .down, .down, .down, .confirm])
        await waitUntil(harness) {
            store.voice.phase == .ended(.microphoneDenied, party: .existing("p-1"))
        }
        #expect(attempts.asked.value == 1)
        await harness.pause(300)
        await harness.send(.confirm)
        await waitUntil(harness) {
            attempts.asked.value == 2
        }
        #expect(attempts.asked.value == 2)
        #expect(store.voice.phase == .ended(.microphoneDenied, party: .existing("p-1")))
    }

    @Test func aRefusedStartReturnsFocusToStartAParty() async {
        let attempts = StartAttempts()
        let store = failingStartPanel(attempts, microphone: true)
        let harness = MenuFocusHarness(width: 600, height: 800) { _ in
            MenuFocusHostingView(rootView: PSNAlertsPanel(store: store) {
            })
        }
        defer {
            _ = testNavigator.inputMode.pointerAction()
            harness.close()
        }
        await harness.open()
        _ = testNavigator.inputMode.controllerInput()
        await harness.pause(300)
        await harness.send([.down, .down, .confirm])
        await waitUntil(harness) {
            store.voice.phase == .ended(.startRefused, party: .new)
        }
        #expect(attempts.started.value == 1)
        await harness.pause(300)
        await harness.send(.confirm)
        await waitUntil(harness) {
            attempts.started.value == 2
        }
        #expect(attempts.started.value == 2)
    }
}

private let mutedSelf = PartyVoiceMember(
    id: "1", onlineID: "me", isYou: true, heard: true, talking: false, muted: false
)

private func guest(_ id: String, _ name: String, mutedByYou: Bool = false) -> PartyVoiceMember {
    PartyVoiceMember(
        id: id, onlineID: name, isYou: false, heard: true, talking: false, muted: false,
        mutedByYou: mutedByYou, mutedYou: id == "42"
    )
}

private final class MutedMembers: Sendable {
    let events: AsyncStream<PartyVoiceEvent>
    let continuation: AsyncStream<PartyVoiceEvent>.Continuation
    let roster: LockIsolated<[PartyVoiceMember]>
    let members = LockIsolated<[String: Bool]>([:])
    let microphone = LockIsolated<[Bool]>([])

    init(_ others: [PartyVoiceMember] = [guest("42", "Host")]) {
        (events, continuation) = AsyncStream.makeStream()
        roster = LockIsolated([mutedSelf] + others)
    }

    func report(_ stage: PartyVoiceStage = .live, others: [PartyVoiceMember]? = nil) {
        if let others {
            roster.setValue([mutedSelf] + others)
        }
        continuation.yield(.status(PartyVoiceStatus(stage: stage, members: roster.value, partyID: "p-new")))
    }

    func mute(_ member: String, _ muted: Bool) {
        members.withValue {
            $0[member] = muted
        }
        roster.withValue { roster in
            roster = roster.map { listed in
                listed.id == member
                    ? guest(listed.id, listed.onlineID, mutedByYou: muted)
                    : listed
            }
        }
        report()
    }
}

@MainActor private func memberMutePanel(_ script: MutedMembers,
                                        invited: Bool = true) -> StoreOf<PSNAlertsFeature> {
    var state = PSNAlertsFeature.State()
    if invited {
        state.items = [
            PSNAlertsFeature.Item(
                id: "party:p-1",
                kind: .party(PSNPartyAlert(sender: "Host", sessionID: "p-1")),
                arrived: Date(timeIntervalSince1970: 0)
            )
        ]
    }
    state.watch = .watching(ProfileID(uuid: UUID(1)), UUID(0))
    state.voiceAvailable = true
    let store = Store(initialState: state) {
        PSNAlertsFeature()
    } withDependencies: {
        $0.uuid = .incrementing
        $0.settings = .inMemory()
        $0.platform.notificationPermission = {
            .allowed
        }
        $0.partyVoice = PartyVoiceClient(
            available: {
                true
            },
            requestMicrophone: {
                true
            },
            start: { _, _, _ in
                script.report()
                return script.events
            },
            startParty: { _, _ in
                script.report()
                return script.events
            },
            leave: { _ in
            },
            setMuted: { _, muted in
                script.microphone.withValue {
                    $0.append(muted)
                }
            },
            setMemberMuted: { _, member, muted in
                script.mute(member, muted)
            }
        )
    }
    store.send(.settings(.appeared))
    return store
}

@MainActor private func openMemberPanel(_ store: StoreOf<PSNAlertsFeature>) -> MenuFocusHarness {
    MenuFocusHarness(width: 600, height: 1100) { _ in
        MenuFocusHostingView(rootView: PSNAlertsPanel(store: store) {
        })
    }
}

extension MenuFocusTests {
    private func joinLive(_ harness: MenuFocusHarness, _ store: StoreOf<PSNAlertsFeature>, downs: Int) async {
        await harness.open()
        _ = testNavigator.inputMode.controllerInput()
        await harness.pause(300)
        await harness.send(Array(repeating: .down, count: downs) + [.confirm])
        await waitUntil(harness) {
            store.voice.phase.status?.stage == .live
        }
        await harness.pause(300)
    }

    @Test func aMemberIsMutedAndUnmutedForThePersonWithTheController() async {
        let script = MutedMembers()
        let store = memberMutePanel(script)
        let harness = openMemberPanel(store)
        defer {
            _ = testNavigator.inputMode.pointerAction()
            harness.close()
        }
        await joinLive(harness, store, downs: 4)
        #expect(store.voice.phase.status?.members.last?.mutedYou == true)
        await harness.send([.up, .confirm])
        await waitUntil(harness) {
            store.voice.phase.status?.members.last?.mutedByYou == true
        }
        #expect(script.members.value == ["42": true])
        #expect(script.microphone.value.isEmpty)
        await harness.pause(200)
        await harness.send(.confirm)
        await waitUntil(harness) {
            store.voice.phase.status?.members.last?.mutedByYou == false
        }
        #expect(script.members.value == ["42": false])
        await harness.send([.down, .confirm])
        await waitUntil(harness) {
            script.microphone.value == [true]
        }
        #expect(script.microphone.value == [true])
        #expect(script.members.value == ["42": false])
    }

    @Test func focusFollowsAMemberWhoMovesAndMovesOnWhenTheirMuteGoes() async {
        let script = MutedMembers([guest("42", "Host"), guest("43", "Guest")])
        let store = memberMutePanel(script)
        let harness = openMemberPanel(store)
        defer {
            _ = testNavigator.inputMode.pointerAction()
            harness.close()
        }
        await joinLive(harness, store, downs: 4)
        await harness.send([.up, .up])
        script.report(others: [guest("43", "Guest"), guest("42", "Host")])
        await waitUntil(harness) {
            store.voice.phase.status?.members[1].id == "43"
        }
        await harness.pause(200)
        await harness.send(.confirm)
        await waitUntil(harness) {
            script.members.value["42"] == true
        }
        #expect(script.members.value == ["42": true])
        await harness.pause(200)
        script.report(others: [guest("43", "Guest")])
        await waitUntil(harness) {
            store.voice.phase.status?.members.count == 2
        }
        await harness.pause(300)
        await harness.send(.confirm)
        await waitUntil(harness) {
            script.members.value["43"] == true
        }
        #expect(script.members.value == ["42": true, "43": true])
        #expect(script.microphone.value.isEmpty)
    }

    @Test func focusMovesToMuteWhenTheVoiceChatDropsBackToConnecting() async {
        let script = MutedMembers()
        let store = memberMutePanel(script)
        let harness = openMemberPanel(store)
        defer {
            _ = testNavigator.inputMode.pointerAction()
            harness.close()
        }
        await joinLive(harness, store, downs: 4)
        await harness.send(.up)
        script.report(.connecting)
        await waitUntil(harness) {
            store.voice.phase.status?.stage == .connecting
        }
        await harness.pause(300)
        await harness.send(.confirm)
        await waitUntil(harness) {
            script.microphone.value == [true]
        }
        #expect(script.microphone.value == [true])
        #expect(script.members.value.isEmpty)
    }

    @Test func focusMovesFromInviteToMuteWhenTheVoiceChatDropsBackToConnecting() async {
        let script = MutedMembers()
        let store = memberMutePanel(script)
        let harness = openMemberPanel(store)
        defer {
            _ = testNavigator.inputMode.pointerAction()
            harness.close()
        }
        await joinLive(harness, store, downs: 4)
        await harness.send([.right, .right, .right])
        await harness.pause(200)
        script.report(.connecting)
        await waitUntil(harness) {
            store.voice.phase.status?.stage == .connecting
        }
        await harness.pause(300)
        await harness.send(.confirm)
        await waitUntil(harness) {
            script.microphone.value == [true]
        }
        #expect(script.microphone.value == [true])
        #expect(store.destination == nil)
    }

    @Test func aMemberOfAStartedPartyIsMutedWithTheController() async {
        let script = MutedMembers()
        let store = memberMutePanel(script, invited: false)
        let harness = openMemberPanel(store)
        defer {
            _ = testNavigator.inputMode.pointerAction()
            harness.close()
        }
        await joinLive(harness, store, downs: 2)
        #expect(store.voice.phase.party == .new)
        await harness.send([.up, .confirm])
        await waitUntil(harness) {
            script.members.value == ["42": true]
        }
        #expect(script.members.value == ["42": true])
        await harness.send([.confirm, .confirm])
        await harness.pause(200)
        await waitUntil(harness) {
            store.voice.phase.status?.members.last?.mutedByYou == true
        }
        #expect(script.members.value == ["42": true])
    }
}

@MainActor private func libraryWithAPartyInvitation(
    requests: LockIsolated<[LibraryRequest]>
) -> StoreOf<LibraryFeature> {
    let profileID = UUID()
    let den = RegistrationFlow.ConsoleTarget(
        address: "console-1",
        kind: .ps5,
        remoteDeviceID: Data([1]),
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000001"),
        name: "Den",
        hardwareID: "0123456789ab"
    )
    @Shared(.accounts) var accounts
    @Shared(.selectedAccount) var selected
    @Shared(.consoleCatalog) var catalog
    $accounts.withLock {
        $0 = [.init(id: profileID, name: "Player", kind: .npsso, accountID: nil)]
    }
    $selected.withLock {
        $0 = profileID
    }
    $catalog.withLock {
        $0 = [.init(profileID: profileID, console: den)]
    }
    var state = LibraryFeature.State(section: .consoles)
    state.alerts.watch = .watching(ProfileID(uuid: profileID), UUID(0))
    state.alerts.items = [
        PSNAlertsFeature.Item(
            id: "party:p-1",
            kind: .party(PSNPartyAlert(sender: "Host", sessionID: "p-1")),
            arrived: Date(timeIntervalSince1970: 0)
        )
    ]
    return Store(initialState: state) {
        LibraryFeature()
        Reduce { _, action in
            if case .requested(let request) = action {
                requests.withValue {
                    $0.append(request)
                }
            }
            return .none
        }
    } withDependencies: {
        $0.uuid = .incrementing
        $0.continuousClock = ContinuousClock()
        $0.settings = .inMemory()
        $0.platform.notificationPermission = {
            .allowed
        }
        $0.partyVoice.available = {
            false
        }
        $0.streamSession.invitations = { _ throws(CloudInvitationFailure) in
            []
        }
    }
}

extension MenuFocusTests {
    @Test func joiningOnAHomePS5ClosesTheNotificationsPanelAndReturnsFocusToTheBellAsPlayOnDoes() async {
        let requests = LockIsolated<[LibraryRequest]>([])
        let store = libraryWithAPartyInvitation(requests: requests)
        let harness = MenuFocusHarness(width: 1000, height: 800) { _ in
            MenuFocusHostingView(rootView: LibraryView(store: store)
                .environment(\.quitControlShown, true))
        }
        defer {
            _ = testNavigator.inputMode.pointerAction()
            harness.close()
        }
        await harness.open()
        _ = testNavigator.inputMode.controllerInput()
        await harness.pause(300)
        await harness.send(.left)
        for _ in 0..<6 where store.heldFocus != .notifications {
            await harness.send(.down)
        }
        #expect(store.heldFocus == .notifications)
        await harness.send(.confirm)
        await waitUntil(harness) {
            store.alerts.panel == .open
        }
        await harness.pause(500)
        let popover = NSApp.windows
            .first { $0 !== harness.window && $0.isVisible && $0.parent === harness.window }
            ?? NSApp.windows
            .first {
                $0 !== harness.window && $0.isVisible && NSStringFromClass(type(of: $0)).contains("Popover")
            }
        guard let popover else {
            Issue.record("The Notifications panel did not open")
            return
        }
        for command in [MenuCommand.down, .down, .down, .confirm] {
            harness.perform([command], in: popover)
            await harness.pause(200)
        }
        await waitUntil(harness) {
            store.alerts.panel == .closed
        }
        await harness.pause(600)
        #expect(store.alerts.homeJoin.phase.isPending)
        guard case .startConsoleToJoin(let console, .local, _) = requests.value.last else {
            Issue.record("Join did not ask for Remote Play to the console: \(requests.value)")
            return
        }
        #expect(console.name == "Den")
        #expect(!popover.isVisible)
        #expect(testNavigator.hasControlFocus(in: harness.window))
        #expect(store.heldFocus == .notifications)
    }
}

extension MenuFocusTests {
    @Test func theVoiceChatSwitchSitsBelowMuteOnItsOwnRowAndFlipsTheChannel() async {
        let left = LockIsolated(0)
        let mutes = LockIsolated<[Bool]>([])
        let store = voicePanel(left: left, mutes: mutes)
        let harness = MenuFocusHarness(width: 600, height: 1100) { _ in
            MenuFocusHostingView(rootView: PSNAlertsPanel(store: store) {})
        }
        defer {
            _ = testNavigator.inputMode.pointerAction()
            harness.close()
        }
        await harness.open()
        _ = testNavigator.inputMode.controllerInput()
        await harness.pause(300)
        await harness.send([.down, .down, .down, .down, .confirm])
        await waitUntil(harness) {
            store.voice.phase.status?.stage == .live
        }
        await harness.pause(300)
        await harness.send([.down, .confirm])
        await waitUntil(harness) {
            mutes.value == [true]
        }
        #expect(store.voice.voiceChannel == .game)
        #expect(store.voice.streamChannel == .game)
        await harness.send(.confirm)
        await waitUntil(harness) {
            store.voice.voiceChannel == .party
        }
        #expect(store.voice.voiceChannel == .party)
        await harness.send([.up, .right, .confirm])
        await waitUntil(harness) {
            left.value == 1
        }
        #expect(left.value == 1)
    }
}
