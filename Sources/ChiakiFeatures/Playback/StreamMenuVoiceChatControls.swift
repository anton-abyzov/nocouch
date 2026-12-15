import ChiakiModels
import ComposableArchitecture
import DesignSystem
import MenuFocus
import SwiftUI

/// The party voice chat on this device as the stream menu's Voice chat panel sees it: the account's alerts, which
/// hold the voice chat, and the account's PS5s, of which the one Remote Play plays can take the voice chat over.
struct StreamVoiceChat {
    /// The account's alerts, scoped from the root, so the panel reads and changes the same voice chat as the
    /// Notifications panel.
    let store: StoreOf<PSNAlertsFeature>
    /// The account's PS5s that can join a party.
    var consoles: [PSNAlertsFeature.PartyConsole] = []

    /// Whether the panel shows: while the voice chat on this device joins or is live.
    var shown: Bool {
        Self.shown(store.voice.phase)
    }

    /// The controls the panel offers controller focus now, in navigation order.
    var controls: [StreamMenuControl] {
        StreamMenuVoiceChatControls.controls(for: store.state, consoles: consoles)
    }

    /// Whether the Voice chat panel shows for a voice chat in this phase.
    ///
    /// - Parameter phase: Where the voice chat on this device is.
    /// - Returns: `true` while it joins or is live.
    static func shown(_ phase: PartyVoiceMachine.Phase) -> Bool {
        switch phase {
        case .joining, .live:
            true
        case .off, .requestingPermission, .leaving, .ended:
            false
        }
    }
}

/// The stream menu's Voice chat panel, shown while the voice chat on this device joins or is live: where the voice
/// chat is, which channel the microphone goes to, each member with a Mute button for each other member once live,
/// then Mute, the Party or Game chat switch, Leave and, once live, Invite, each a full-width button of its own.
/// During Remote Play to a home PS5 of the account, Move voice chat to that console comes last. Invite swaps the
/// panel for the friend picker in place, and Back closes it with focus on Invite.
struct StreamMenuVoiceChatControls: View {
    /// The voice chat.
    let voiceChat: StreamVoiceChat
    /// The stream menu focus binding, or `nil` when the panel is shown outside controller navigation.
    let focus: MenuFocusState<StreamMenuFocusTarget?>.Binding?
    /// The stream menu control that holds focus.
    let focusedControl: StreamMenuControl?

    private var store: StoreOf<PSNAlertsFeature> {
        voiceChat.store
    }

    /// The controls a controller moves through: the voice chat's stops in the Notifications panel's order, then Move
    /// voice chat when it is offered; or, while the friend picker is open, its Back and Send buttons and a row for
    /// each friend.
    ///
    /// - Parameters:
    ///   - state: The account's alerts.
    ///   - consoles: The account's PS5s that can join a party.
    /// - Returns: The controls in navigation order, none when no voice chat joins or is live on this device.
    static func controls(
        for state: PSNAlertsFeature.State,
        consoles: [PSNAlertsFeature.PartyConsole]
    ) -> [StreamMenuControl] {
        if case .inviteFriends(let invite)? = state.destination {
            return [.inviteBack, .inviteSend] + invite.listed.map {
                StreamMenuControl.inviteFriend($0.id)
            }
        }
        var stops = PSNAlertsPanel.controlRows(state.voice.phase).joined().compactMap(control(for:))
        // Notifications gives the Party/Game switch a row of its own; this panel stacks it under Mute.
        if let channel = stops.firstIndex(of: .voiceChannel), let mute = stops.firstIndex(of: .voiceMute) {
            stops.remove(at: channel)
            stops.insert(.voiceChannel, at: mute + 1)
        }
        guard !stops.isEmpty else {
            return []
        }
        return stops + (PSNAlertsFeature.voiceMoveConsole(state, among: consoles) == nil
            ? []
            : [.voiceMove])
    }

    /// The panel control that stands for a stop of the Notifications panel's voice chat.
    ///
    /// - Parameter stop: The Notifications panel's stop.
    /// - Returns: The control, or `nil` for a stop that is not one of the voice chat's own controls.
    static func control(for stop: PSNAlertsPanel.Focus) -> StreamMenuControl? {
        switch stop {
        case .memberMute(let member):
            .voiceMember(member)
        case .voiceMute:
            .voiceMute
        case .voiceChannel:
            .voiceChannel
        case .voiceLeave:
            .voiceLeave
        case .voiceInvite:
            .voiceInvite
        default:
            nil
        }
    }

    /// The Notifications panel's stop a panel control stands for.
    ///
    /// - Parameter control: The panel control.
    /// - Returns: The stop, or `nil` for Move voice chat and the friend picker's controls, which have none.
    static func stop(for control: StreamMenuControl) -> PSNAlertsPanel.Focus? {
        switch control {
        case .voiceMember(let member):
            .memberMute(member)
        case .voiceMute:
            .voiceMute
        case .voiceChannel:
            .voiceChannel
        case .voiceLeave:
            .voiceLeave
        case .voiceInvite:
            .voiceInvite
        default:
            nil
        }
    }

    /// Where focus goes when the focused control leaves the panel while the voice chat still runs, as when a member
    /// left, the voice chat dropped back to joining or the friend picker closed: a member's Mute moves as in the
    /// Notifications panel, a closed friend picker hands focus to Invite, or to Mute once Invite is gone too, and
    /// anything else moves to Mute. While the friend picker is open, focus on a control that went, such as Invite
    /// as the picker opens or a friend no longer listed, moves to the picker's Back.
    ///
    /// - Parameters:
    ///   - focused: The focused control.
    ///   - old: The panel's controls before.
    ///   - new: The panel's controls now.
    /// - Returns: The control to focus, or `nil` when focus stays.
    static func focus(
        after focused: StreamMenuControl,
        from old: [StreamMenuControl],
        to new: [StreamMenuControl]
    ) -> StreamMenuControl? {
        guard old.contains(focused), !new.contains(focused), !new.isEmpty else {
            return nil
        }
        if new.contains(.inviteBack) {
            return .inviteBack
        }
        let fallback: StreamMenuControl? = new.contains(.voiceMute)
            ? .voiceMute
            : new.first
        if old.contains(.inviteBack) {
            return new.contains(.voiceInvite)
                ? .voiceInvite
                : fallback
        }
        if let focusedStop = stop(for: focused),
           let next = PSNAlertsPanel.memberFocus(
               focused: focusedStop,
               from: [old.compactMap(stop(for:))],
               to: [new.compactMap(stop(for:))]
           ).flatMap(control(for:)),
           new.contains(next) {
            return next
        }
        return fallback
    }

    var body: some View {
        Group {
            if let invite = store.scope(
                state: \.destination?.inviteFriends,
                action: \.destination.inviteFriends
            ) {
                InviteFriendsPicker(store: invite, focus: focus, focusedControl: focusedControl) {
                    store.send(.destination(.dismiss))
                    focus?.wrappedValue = .control(.voiceInvite)
                }
            } else {
                details
            }
        }
        .onDisappear(perform: closeInviteWhenPanelLeaves)
    }

    private func closeInviteWhenPanelLeaves() {
        if case .inviteFriends? = store.destination {
            store.send(.destination(.dismiss))
        }
    }

    private var details: some View {
        let phase = store.voice.phase
        return StreamMenuRows {
            Text(.playbackMenuPanelVoiceChat).font(.title2.weight(.semibold))
            VStack(alignment: .leading, spacing: 6) {
                Text(PSNAlertsPanel.voiceNote(phase))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if phase.status != nil {
                    Text(PSNAlertsPanel.channelNote(store.voice.voiceChannel))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let status = phase.status {
                ForEach(status.members) { member in
                    memberRow(member, mutable: PSNAlertsFeature.isLive(phase))
                }
                controlButton(.voiceMute, .mute(muted: store.voice.ownMicrophoneMuted)) {
                    store.send(.toggleVoiceMute)
                }
                .accessibilityHint(store.voice.voiceChannel == .game
                    ? .notificationsVoiceMuteHintGame
                    : .notificationsVoiceMuteHint)
                controlButton(.voiceChannel, .channel(store.voice.voiceChannel)) {
                    store.send(.chooseVoiceChannel(PSNAlertsPanel.otherChannel(store.voice.voiceChannel)))
                }
                .accessibilityLabel(.notificationsVoiceChannelLabel)
                .accessibilityValue(PartyVoiceControlLabel.channel(store.voice.voiceChannel).title)
                controlButton(.voiceLeave, .leave) {
                    store.send(.leaveVoice)
                }
                .accessibilityLabel(.notificationsVoiceLeaveLabel)
                if PSNAlertsFeature.isLive(phase) {
                    controlButton(.voiceInvite, .invite) {
                        store.send(.inviteToVoice)
                        focus?.wrappedValue = .control(.inviteBack)
                    }
                    .accessibilityLabel(.playbackInviteTitle)
                }
                moveSection
            }
        }
    }

    @ViewBuilder private var moveSection: some View {
        if let console = PSNAlertsFeature.voiceMoveConsole(store.state, among: voiceChat.consoles),
           let party = store.voice.phase.partyID {
            let target = HomeJoinMachine.Target.party(party, on: console.hardwareID)
            FocusButton {
                store.send(.moveVoice(console.hardwareID))
            } label: {
                Label(
                    PSNAlertsPanel.joinTitle(
                        console: console.name,
                        among: 1,
                        pending: store.homeJoin.phase.isPending && store.homeJoin.phase.target == target,
                        moving: true
                    ),
                    systemImage: "person.2.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .modifier(OptionalStreamMenuButtonFocus(
                focus: focus,
                target: .voiceMove,
                focused: focusedControl == .voiceMove
            ))
            .glassControlStyle()
            .controlSize(.large)
            Text((store.homeJoin.phase.target?.console == console.hardwareID
                    ? PSNAlertsPanel.joinNote(
                        store.homeJoin.phase,
                        session: party,
                        game: false,
                        consoles: voiceChat.consoles
                    )
                    : nil)
                ?? .playbackVoiceChatMoveNote(console: console.name))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func memberRow(_ member: PartyVoiceMember, mutable: Bool) -> some View {
        HStack(spacing: 8) {
            PartyVoiceMemberLabel(member: member)
            Spacer()
            if mutable, !member.isYou {
                FocusButton {
                    store.send(.toggleVoiceMember(member.id))
                } label: {
                    PartyVoiceControlLabel.member(member).label
                        .font(.callout.weight(.medium))
                }
                .modifier(OptionalStreamMenuButtonFocus(
                    focus: focus,
                    target: .voiceMember(member.id),
                    focused: focusedControl == .voiceMember(member.id)
                ))
                .glassControlStyle()
                .accessibilityLabel(PSNAlertsPanel.memberMuteLabel(member))
            }
        }
    }

    private func controlButton(
        _ target: StreamMenuControl,
        _ label: PartyVoiceControlLabel,
        action: @escaping () -> Void
    ) -> some View {
        FocusButton(action: action) {
            label.label
                .frame(maxWidth: .infinity)
        }
        .modifier(OptionalStreamMenuButtonFocus(
            focus: focus,
            target: target,
            focused: focusedControl == target
        ))
        .glassControlStyle()
        .controlSize(.large)
    }
}
