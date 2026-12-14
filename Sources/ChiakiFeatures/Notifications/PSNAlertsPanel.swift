import ChiakiClients
import ChiakiModels
import ComposableArchitecture
import DesignSystem
import Foundation
import MenuFocus
import PlatformUI
import SwiftUI

/// The Notifications panel the library's bell opens: the game and party invitations and messages PSN told the
/// account about, with Reply on each message and Mute on each sender, a Join button for each of the account's PS5s
/// under a party invitation or a joinable game invitation, a Play button once a PS5 joined a game, the switches for
/// which kinds raise an alert, and the muted senders. A party invitation also offers to join its voice chat on this
/// device; once joined, the entry lists the party's members, each other member with a Mute or Unmute button once
/// live and a note when they muted the person, then Mute, Leave and, once live, Invite in one row, with the Party or
/// Game chat switch on its own row below.
/// Below the Messages row, Start a party starts a new party with its voice chat on this device, and Rejoin your
/// party joins the last one started again; while in it, that section lists its members with the same controls.
/// A Messages row opens the account's conversations, Reply opens a message's conversation, and Invite opens the
/// friend picker, each in place of the list.
///
/// Refresh and Clear all share the top row, Start a party and Rejoin your party share theirs, an entry's Reply and
/// Mute share theirs, an invitation's Join buttons share theirs, and the voice chat's Mute, Leave and Invite share
/// theirs; every other control, the chat switch, each member's Mute and the Messages row included, is a row of its own. Up and Down
/// move between rows, Left and Right along a row, Back closes the panel and focus starts on Refresh, or on the
/// control that opened a conversation or the friend picker when the panel comes back from it.
struct PSNAlertsPanel: View {
    /// A focus stop of the panel.
    enum Focus: Hashable {
        /// The Messages button, which opens the conversations.
        case conversations
        /// The Refresh button.
        case refresh
        /// The Clear all button.
        case clearAll
        /// The Mute or Unmute button of the entry with this id.
        case mute(String)
        /// The Reply button of the message entry with this id.
        case reply(String)
        /// The Join button of the party or game invitation entry with this id for this console.
        case joinHome(String, HardwareID)
        /// The Play button of the game invitation entry with this id, which starts Remote Play to the console that
        /// joined it.
        case playOn(String, HardwareID)
        /// The Play in the cloud button of the game invitation entry with this id.
        case playInCloud(String)
        /// The Join voice chat button of the party entry with this id.
        case joinVoice(String)
        /// The Mute or Unmute button of the voice chat member with this account id, which mutes them for the
        /// person only.
        case memberMute(String)
        /// The Mute or Unmute button of the party voice chat.
        case voiceMute
        /// The party voice chat's switch between Party chat and Game chat, which picks where the microphone goes.
        case voiceChannel
        /// The Leave button of the party voice chat.
        case voiceLeave
        /// The Invite button of the party voice chat, which opens the friend picker.
        case voiceInvite
        /// The Start a party button.
        case startParty
        /// The Rejoin your party button.
        case rejoinParty
        /// The game invitation alerts switch.
        case invitations
        /// The message alerts switch.
        case messages
        /// The Unmute button of this muted sender.
        case unmute(String)
    }

    /// The account's alerts.
    let store: StoreOf<PSNAlertsFeature>
    /// The account's PS5s that can join a party or a game.
    var consoles: [PSNAlertsFeature.PartyConsole] = []
    /// The game invitation entries whose game the account can play in the cloud, which offer Play in the cloud.
    var cloudPlayable: Set<String> = []
    /// Closes the panel.
    let close: () -> Void
    @MenuFocusState private var focus: Focus?
    @Environment(\.menuNavigator) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hostWindow: PlatformWindow?
    @State private var listHeight: CGFloat = Self.listLimit
    @State private var returnFocus: Focus?
    @State private var voiceHandoff: Focus?

    /// The tallest the list grows before it scrolls.
    static let listLimit: CGFloat = 360

    /// The scroll id of the voice chat's Mute and Leave row.
    static let voiceControlsID = "voice-controls"

    /// The scroll id of a voice chat member's row.
    ///
    /// - Parameter member: The member's account id.
    /// - Returns: The id.
    static func memberRowID(_ member: String) -> String {
        "voice-member-\(member)"
    }

    var body: some View {
        Group {
            if let invite = store.scope(
                state: \.destination?.inviteFriends,
                action: \.destination.inviteFriends
            ) {
                PartyInvitePicker(store: invite) {
                    store.send(.destination(.dismiss))
                }
            } else if let conversation = store.scope(
                state: \.destination?.conversation,
                action: \.destination.conversation
            ) {
                ConversationView(store: conversation) {
                    store.send(.destination(.dismiss))
                }
            } else if let conversations = store.scope(
                state: \.destination?.conversations,
                action: \.destination.conversations
            ) {
                ConversationsView(store: conversations) {
                    store.send(.destination(.dismiss))
                }
            } else {
                alerts
            }
        }
        .padding(20)
        .background(WindowAccessor { hostWindow = $0 })
        .onChange(of: hostWindow) { old, window in
            if let old {
                WindowFocus(old).releaseInput()
            }
            if let window {
                WindowFocus(window).claimInput()
            }
        }
        .onDisappear {
            if let hostWindow {
                WindowFocus(hostWindow).releaseInput()
            }
        }
        .menuHandlers(back: { window in
            guard window === hostWindow else {
                return false
            }
            stepOut()
            return true
        })
    }

    /// Steps out one level for the controller's Back: from a conversation to the list it came from or to the
    /// panel, from the list to the panel, and from the panel closes it. A popover closes itself on Escape, so
    /// Back is answered here rather than left to become one.
    private func stepOut() {
        switch store.destination {
        case .conversations(let list) where list.conversation != nil:
            store.send(.destination(.presented(.conversations(.conversation(.dismiss)))))
        case .conversations, .conversation, .inviteFriends:
            store.send(.destination(.dismiss))
        case nil:
            close()
        }
    }

    private var alerts: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            conversationsButton
            ownPartySection
            if let note = Self.systemAlertsNote(store.systemAlerts) {
                Label(note, systemImage: "bell.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            entries
            Divider()
            switches
            if !store.muted.isEmpty {
                mutedSenders
            }
        }
        .frame(width: 400, alignment: .leading)
        .onAppear {
            let initial = returnFocus.flatMap { stop in
                rows.joined().contains(stop)
                    ? stop
                    : nil
            } ?? .refresh
            let returning = returnFocus != nil
            returnFocus = nil
            focus = initial
            if returning {
                FocusRestore.settle(initial) {
                    focus
                } write: { stop in
                    focus = stop
                }
            }
            navigator?.ensureFocus(
                in: { hostWindow },
                reset: {},
                apply: {
                    guard focus == nil else {
                        return
                    }
                    focus = initial
                }
            )
        }
        .onMenuExitCommand {
            close()
        }
        .onChange(of: store.voice.phase) { old, new in
            var moved = false
            if new.visit != nil,
               let next = Self.memberFocus(
                   focused: focus,
                   from: Self.controlRows(old),
                   to: Self.controlRows(new)
               ) {
                moved = true
                focus = next
                FocusRestore.settle(next) {
                    focus
                } write: { stop in
                    focus = stop
                }
            }
            guard old.status == nil && new.status != nil || old.visit != nil && new.visit == nil else {
                if !moved {
                    keepFocusOnAShownStop(new)
                }
                return
            }
            let next = Self.voiceFocus(
                from: old,
                to: new,
                focused: focus,
                handoff: voiceHandoff,
                rejoinOffered: store.voiceAvailable && store.voice.startedParty != nil,
                joinStop: joinStop(for: old.party)
            )
            voiceHandoff = nil
            guard let next else {
                return
            }
            focus = next
            refocusOnceDrawn(next)
        }
    }

    /// Moves focus off a stop the voice chat just took away, such as Start a party while the microphone is asked
    /// for and before the chat reports: to the stop the pressed button handed over once it is shown, otherwise to
    /// the voice chat's first control, otherwise to the first stop of the party's section, otherwise to Refresh.
    /// The handed over stop is kept, so focus still moves to it when the chat reports.
    ///
    /// - Parameter phase: Where the voice chat is now.
    private func keepFocusOnAShownStop(_ phase: PartyVoiceMachine.Phase) {
        let shown = rows.joined()
        guard let focused = focus, !shown.contains(focused) else {
            return
        }
        let next = voiceHandoff.flatMap { shown.contains($0) ? $0 : nil }
            ?? Self.controlRows(phase).first?.first.flatMap { shown.contains($0) ? $0 : nil }
            ?? ownPartyRows.first?.first
            ?? .refresh
        focus = next
        refocusOnceDrawn(next)
    }

    /// Focuses a stop again once the update that draws it has finished: focus set on a button in the same update
    /// that removes the focused one stays with the panel, so nothing is highlighted.
    ///
    /// - Parameter stop: The stop to focus.
    private func refocusOnceDrawn(_ stop: Focus) {
        Task { @MainActor in
            for delay in [80, 250] {
                try? await Task.sleep(for: .milliseconds(delay))
                guard focus == stop || focus == nil else {
                    return
                }
                focus = nil
                await Task.yield()
                focus = stop
            }
        }
    }

    /// Where focus goes when the voice chat starts reporting or ends.
    ///
    /// Once a visit reports, focus takes the stop its button handed over, Mute. When a visit of a party the person
    /// started or rejoined ends as asked, focus lands on Rejoin your party, or on Refresh when it is not offered;
    /// when such a visit ends with a problem, including before it reported anything, focus returns to the button
    /// that started it. When a visit joined from an invitation ends before it reported anything, as when the
    /// microphone was denied, focus returns to its Join voice chat; once it had reported, focus inside its controls
    /// moves to Refresh.
    ///
    /// - Parameters:
    ///   - old: The phase before.
    ///   - new: The phase now.
    ///   - focused: The focused stop.
    ///   - handoff: The stop a Join, Start or Rejoin button handed focus to, if any.
    ///   - rejoinOffered: Whether Rejoin your party is shown now.
    ///   - joinStop: The Join voice chat shown now for the party the visit was for, if any.
    /// - Returns: The stop to focus, or `nil` when focus stays.
    static func voiceFocus(
        from old: PartyVoiceMachine.Phase,
        to new: PartyVoiceMachine.Phase,
        focused: Focus?,
        handoff: Focus?,
        rejoinOffered: Bool,
        joinStop: Focus? = nil
    ) -> Focus? {
        if old.status == nil, new.status != nil {
            return handoff
        }
        guard old.visit != nil, new.visit == nil else {
            return nil
        }
        if case .ended(let problem, let party) = new, party.isOwn {
            guard problem != nil else {
                return rejoinOffered
                    ? .rejoinParty
                    : .refresh
            }
            if case .rejoin = party, rejoinOffered {
                return .rejoinParty
            }
            return .startParty
        }
        guard old.status != nil else {
            return joinStop
        }
        switch focused {
        case .voiceMute, .voiceChannel, .voiceLeave, .voiceInvite, .memberMute, nil:
            return .refresh
        default:
            return handoff == nil
                ? nil
                : .refresh
        }
    }

    /// The Join voice chat shown now under the invitation to a party, if any.
    ///
    /// - Parameter party: The party.
    /// - Returns: The stop, or `nil` when no listed invitation offers it.
    private func joinStop(for party: PartyVoiceParty?) -> Focus? {
        guard case .existing(let session) = party,
              let item = store.items.first(where: { item in
                  if case .party(let invitation) = item.kind {
                      return invitation.sessionID == session
                  }
                  return false
              }) else {
            return nil
        }
        let stop = Focus.joinVoice(item.id)
        return rows.joined().contains(stop)
            ? stop
            : nil
    }

    /// Where focus goes when the focused member's Mute or Invite leaves the voice chat's rows while the voice chat
    /// runs, as when the member left or the voice chat dropped from live to connecting.
    ///
    /// From a member's Mute, focus moves to the next member's Mute in the old order that is still shown, else the
    /// previous one, else the voice chat's own Mute; from Invite, it moves to Mute. A member moving within the list
    /// keeps focus.
    ///
    /// - Parameters:
    ///   - focused: The focused stop.
    ///   - old: The voice chat's rows before.
    ///   - new: The voice chat's rows now.
    /// - Returns: The stop to focus, or `nil` when focus stays or the voice chat's own Mute is gone too.
    static func memberFocus(focused: Focus?, from old: [[Focus]], to new: [[Focus]]) -> Focus? {
        let shown = Set(new.joined())
        guard let focused, !shown.contains(focused), shown.contains(.voiceMute) else {
            return nil
        }
        switch focused {
        case .voiceInvite:
            return .voiceMute
        case .memberMute:
            break
        default:
            return nil
        }
        let members = old.joined().filter { stop in
            if case .memberMute = stop {
                return true
            }
            return false
        }
        guard let index = members.firstIndex(of: focused) else {
            return .voiceMute
        }
        return members[(index + 1)...].first(where: shown.contains)
            ?? members[..<index].last(where: shown.contains)
            ?? .voiceMute
    }

    /// The panel's stops, row by row.
    var rows: [[Focus]] {
        let muteEntries = Set(Self.muteEntries(in: store.items))
        let entries = store.items.flatMap { item -> [[Focus]] in
            var rows: [[Focus]] = []
            var row: [Focus] = []
            if Self.replies(item) {
                row.append(.reply(item.id))
            }
            if muteEntries.contains(item.id) {
                row.append(.mute(item.id))
            }
            if !row.isEmpty {
                rows.append(row)
            }
            if Self.joinsOnHome(item), !consoles.isEmpty {
                rows.append(consoles.map {
                    .joinHome(item.id, $0.hardwareID)
                })
                if let console = playable(item) {
                    rows.append([.playOn(item.id, console)])
                }
            }
            if cloudPlayable.contains(item.id) {
                rows.append([.playInCloud(item.id)])
            }
            rows += voiceRows(item)
            return rows
        }
        return [[.refresh] + (store.items.isEmpty
                ? []
                : [.clearAll]), [.conversations]] + ownPartyRows + entries + [[.invitations], [.messages]]
            + store.muted
            .map {
                [.unmute($0)]
            }
    }

    /// The voice chat stops under an entry: Mute and Leave while this device is in the party's voice chat, Join
    /// voice chat for any other party when voice chat can be joined.
    ///
    /// - Parameter item: The entry.
    /// - Returns: The entry's voice rows.
    private func voiceRows(_ item: PSNAlertsFeature.Item) -> [[Focus]] {
        guard case .party(let party) = item.kind else {
            return []
        }
        if !voiceIsOwn, store.voice.phase.party == .existing(party.sessionID) {
            return Self.controlRows(store.voice.phase)
        }
        guard store.voiceAvailable, store.voice.phase.visit == nil else {
            return []
        }
        return [[.joinVoice(item.id)]]
    }

    /// The stops of the section below the Messages row: the voice chat's controls while this device is in a
    /// party it started or rejoined, otherwise Start a party and, once one was started, Rejoin your party.
    private var ownPartyRows: [[Focus]] {
        let phase = store.voice.phase
        if voiceIsOwn, phase.visit != nil {
            return Self.controlRows(phase)
        }
        guard store.voiceAvailable, phase.visit == nil else {
            return []
        }
        return [[.startParty] + (store.voice.startedParty == nil
                ? []
                : [.rejoinParty])]
    }

    /// The voice chat's rows: Mute and Leave while it joins; once it is live, each other member's Mute in a row of
    /// its own, in the members' order, then Mute, Leave and Invite. The chat switch has the last row to itself, so
    /// its label is never cut short.
    ///
    /// - Parameter phase: Where the voice chat is.
    /// - Returns: The rows.
    static func controlRows(_ phase: PartyVoiceMachine.Phase) -> [[Focus]] {
        switch phase {
        case .joining:
            [[.voiceMute, .voiceLeave], [.voiceChannel]]
        case .live(_, _, let status):
            status.members.filter { !$0.isYou }.map { [.memberMute($0.id)] }
                + [[.voiceMute, .voiceLeave, .voiceInvite], [.voiceChannel]]
        case .off, .requestingPermission, .leaving, .ended:
            []
        }
    }

    /// Whether the running or latest voice chat belongs in the section below the Messages row rather than under
    /// an invitation: a party the person started, the one they rejoin, or one whose invitation is no longer listed,
    /// such as after Clear all, so its controls never disappear while it runs.
    private var voiceIsOwn: Bool {
        guard let party = store.voice.phase.lastParty else {
            return false
        }
        guard case .existing(let session) = party else {
            return true
        }
        return !store.items.contains { item in
            if case .party(let invitation) = item.kind {
                return invitation.sessionID == session
            }
            return false
        }
    }

    /// Whether an entry offers Reply: a message whose push named its conversation's thread.
    ///
    /// - Parameter item: The entry.
    /// - Returns: `true` for a message that can be answered.
    static func replies(_ item: PSNAlertsFeature.Item) -> Bool {
        guard case .message(let message) = item.kind else {
            return false
        }
        return !message.groupID.isEmpty && !message.threadID.isEmpty
    }

    /// Whether an entry offers Join buttons on the account's PS5s: a party invitation, or a game invitation to a
    /// SessionManager session that can be joined.
    ///
    /// - Parameter item: The entry.
    /// - Returns: `true` for a party or a joinable PS5 game invitation.
    static func joinsOnHome(_ item: PSNAlertsFeature.Item) -> Bool {
        switch item.kind {
        case .party:
            true
        case .invitation(let invitation):
            invitation.kind == .game && invitation.joining == .joinable
                && CloudInvitationsFeature.joinsByGameIntent(invitation)
        case .message:
            false
        }
    }

    /// The console a game invitation entry offers Play on: the PS5 that joined its session.
    ///
    /// - Parameter item: The entry.
    /// - Returns: The console, or `nil` when no PS5 joined this entry's game.
    private func playable(_ item: PSNAlertsFeature.Item) -> HardwareID? {
        guard case .invitation(let invitation) = item.kind,
              case .joined(let target) = store.homeJoin.phase, target.session == invitation.id else {
            return nil
        }
        return target.console
    }

    /// The entries that carry their sender's Mute button: each sender's newest entry.
    ///
    /// - Parameter items: The entries, newest first.
    /// - Returns: The entries' ids, in list order.
    static func muteEntries(in items: [PSNAlertsFeature.Item]) -> [String] {
        var senders = Set<String>()
        return items.compactMap { item in
            guard !item.sender.isEmpty, senders.insert(item.sender).inserted else {
                return nil
            }
            return item.id
        }
    }

    /// The stop a direction moves focus to.
    ///
    /// - Parameters:
    ///   - current: The focused stop.
    ///   - rows: The panel's stops, row by row.
    ///   - direction: The direction pressed.
    /// - Returns: The next stop, or `nil` when focus stays.
    nonisolated static func move(from current: Focus, in rows: [[Focus]],
                                 _ direction: MenuMoveDirection) -> Focus? {
        FocusRows.move(from: current, in: rows, direction)
    }

    private var header: some View {
        HStack {
            Text(.notificationsPanelTitle).font(.title3.weight(.semibold))
            Spacer()
            stopButton(.refresh) {
                store.send(.refresh)
            } label: {
                Label(.commonRefresh, systemImage: "arrow.clockwise")
                    .font(.callout.weight(.medium))
            }
            .focusBorderShape(.capsule)
            if !store.items.isEmpty {
                stopButton(.clearAll) {
                    focus = .refresh
                    store.send(.clearAll)
                } label: {
                    Label(.notificationsPanelClearAll, systemImage: "trash")
                        .font(.callout.weight(.medium))
                }
                .focusBorderShape(.capsule)
            }
        }
    }

    private var conversationsButton: some View {
        stopButton(.conversations) {
            returnFocus = .conversations
            store.send(.openConversations)
        } label: {
            HStack {
                Label(.notificationsConversationsTitle, systemImage: "bubble.left.and.bubble.right")
                Spacer()
                Image(systemName: "chevron.right").accessibilityHidden(true)
            }
            .font(.callout.weight(.medium))
            .frame(maxWidth: .infinity)
        }
        .focusBorderShape(.capsule)
        .accessibilityLabel(.notificationsConversationsTitle)
    }

    @ViewBuilder private var entries: some View {
        if store.items.isEmpty {
            Text(emptyText)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            let muteEntries = Set(Self.muteEntries(in: store.items))
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(store.items) { item in
                            row(item, mutes: muteEntries.contains(item.id))
                                .id(item.id)
                        }
                    }
                    .padding(6)
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.height
                    } action: { height in
                        listHeight = height
                    }
                }
                .selfManagedFocusScrolling()
                .frame(height: min(listHeight, Self.listLimit))
                .onChange(of: focus) { _, focused in
                    let target: String?
                    switch focused {
                    case .mute(let id), .reply(let id), .joinHome(let id, _), .playOn(let id, _),
                         .playInCloud(let id), .joinVoice(let id):
                        target = id
                    case .voiceMute, .voiceChannel, .voiceLeave, .voiceInvite:
                        target = voiceIsOwn
                            ? nil
                            : Self.voiceControlsID
                    case .memberMute(let member):
                        target = voiceIsOwn
                            ? nil
                            : Self.memberRowID(member)
                    case .refresh:
                        target = store.items.first?.id
                    default:
                        target = nil
                    }
                    guard let target else {
                        return
                    }
                    withAnimation(reduceMotion
                        ? nil
                        : .easeInOut(duration: 0.2)) {
                            proxy.scrollTo(target)
                        }
                }
            }
        }
    }

    private var emptyText: LocalizedStringResource {
        switch store.listing {
        case .loading:
            .notificationsPanelLoading
        case .failed:
            .notificationsPanelLoadFailed
        case .idle:
            .notificationsPanelEmpty
        }
    }

    private func row(_ item: PSNAlertsFeature.Item, mutes: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            entry(item, mutes: mutes)
            if Self.joinsOnHome(item), !consoles.isEmpty {
                switch item.kind {
                case .party(let party):
                    homeJoin(item.id, session: party.sessionID, game: false)
                case .invitation(let invitation):
                    homeJoin(item.id, session: invitation.id, game: true)
                case .message:
                    EmptyView()
                }
            }
            if case .party(let party) = item.kind {
                voiceSection(item.id, session: party.sessionID)
            }
            if cloudPlayable.contains(item.id) {
                stopButton(.playInCloud(item.id)) {
                    store.send(.playInCloud(item.id))
                } label: {
                    Label(.notificationsPanelPlayInCloud, systemImage: AppIcon.cloud.rawValue)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                }
                .focusBorderShape(.capsule)
                .padding(.leading, 44)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func homeJoin(_ id: String, session: String, game: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if consoles.count > 1 {
                Text(game
                    ? LocalizedStringResource.notificationsPanelJoinGameOn
                    : (movesVoice(session)
                        ? .notificationsPanelMoveVoiceTo
                        : .notificationsPanelJoinPartyOn))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                ForEach(consoles) { console in
                    stopButton(.joinHome(id, console.hardwareID)) {
                        store.send(game
                            ? .joinGame(session, console.hardwareID)
                            : .joinParty(session, console.hardwareID))
                    } label: {
                        Label(Self.joinTitle(
                            console: console.name,
                            among: consoles.count,
                            pending: joinPending(session: session, console: console),
                            moving: !game && movesVoice(session)
                        ), systemImage: game
                            ? "gamecontroller.fill"
                            : "person.2.fill")
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                    }
                    .focusBorderShape(.capsule)
                }
            }
            if let note = Self.joinNote(
                store.homeJoin.phase,
                session: session,
                game: game,
                consoles: consoles
            ) {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if game, case .joined(let target) = store.homeJoin.phase, target.session == session {
                let console = target.console
                stopButton(.playOn(id, console)) {
                    store.send(.playOn(console))
                } label: {
                    Label(playOnTitle(console), systemImage: "play.fill")
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                }
                .focusBorderShape(.capsule)
            }
        }
        .padding(.leading, 44)
    }

    @ViewBuilder private func voiceSection(_ id: String, session: String) -> some View {
        let phase = store.voice.phase
        VStack(alignment: .leading, spacing: 6) {
            if !voiceIsOwn, phase.party == .existing(session) {
                voiceDetails(phase, scrollID: Self.voiceControlsID)
            } else if store.voiceAvailable, phase.visit == nil {
                if case .ended(let problem?, _) = phase, !voiceIsOwn,
                   phase.lastParty == .existing(session) {
                    Text(Self.problemNote(problem))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                stopButton(.joinVoice(id)) {
                    voiceHandoff = .voiceMute
                    store.send(.joinVoice(session))
                } label: {
                    Label(.notificationsVoiceJoinOnMac, systemImage: "headphones")
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                }
                .focusBorderShape(.capsule)
            }
        }
        .padding(.leading, 44)
    }

    @ViewBuilder private var ownPartySection: some View {
        let phase = store.voice.phase
        if voiceIsOwn, phase.visit != nil {
            VStack(alignment: .leading, spacing: 6) {
                    Text(phase.lastParty?.isOwn == true
                        ? .notificationsVoiceYourParty
                        : .notificationsVoiceTitle)
                        .font(.callout.weight(.semibold))
                    voiceDetails(phase, scrollID: nil)
                }
            } else if store.voiceAvailable, phase.visit == nil {
                VStack(alignment: .leading, spacing: 6) {
                    if case .ended(let problem?, _) = phase, voiceIsOwn {
                        Text(Self.problemNote(problem))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 8) {
                        stopButton(.startParty) {
                            voiceHandoff = .voiceMute
                            store.send(.startParty)
                        } label: {
                            Label(.notificationsVoiceStartParty, systemImage: "person.2.wave.2.fill")
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                        }
                        .focusBorderShape(.capsule)
                        .accessibilityHint(.notificationsVoiceStartPartyHint)
                        if store.voice.startedParty != nil {
                            stopButton(.rejoinParty) {
                                voiceHandoff = .voiceMute
                                store.send(.rejoinParty)
                            } label: {
                                Label(.notificationsVoiceRejoinParty, systemImage: "arrow.uturn.backward")
                                    .font(.callout.weight(.medium))
                                    .lineLimit(1)
                            }
                            .focusBorderShape(.capsule)
                        }
                    }
                }
            }
        }

        /// A running voice chat: the line about where it is, its members, and its control row.
        ///
        /// - Parameters:
        ///   - phase: Where the voice chat is.
        ///   - scrollID: The scroll id of the control row, when it sits in the scrolling list.
        /// - Returns: The voice chat's views.
        @ViewBuilder private func voiceDetails(_ phase: PartyVoiceMachine.Phase, scrollID: String?) -> some View {
            Text(Self.voiceNote(phase))
                .font(.caption)
                .foregroundStyle(.secondary)
            if phase.status != nil {
                Text(Self.channelNote(store.voice.voiceChannel))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let status = phase.status {
                ForEach(status.members) { member in
                    voiceMember(member, mutable: PSNAlertsFeature.isLive(phase))
                        .id(scrollID.map { _ in
                            Self.memberRowID(member.id)
                        })
                }
                VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    stopButton(.voiceMute) {
                        store.send(.toggleVoiceMute)
                    } label: {
                        PartyVoiceControlLabel.mute(muted: store.voice.ownMicrophoneMuted).label
                            .font(.callout.weight(.medium))
                    }
                    .focusBorderShape(.capsule)
                    .accessibilityHint(store.voice.voiceChannel == .game
                        ? .notificationsVoiceMuteHintGame
                        : .notificationsVoiceMuteHint)
                    stopButton(.voiceLeave) {
                        focus = .refresh
                        store.send(.leaveVoice)
                    } label: {
                        PartyVoiceControlLabel.leave.label
                            .font(.callout.weight(.medium))
                    }
                    .focusBorderShape(.capsule)
                    .accessibilityLabel(.notificationsVoiceLeaveLabel)
                    if case .live = phase {
                        stopButton(.voiceInvite) {
                            returnFocus = .voiceInvite
                            store.send(.inviteToVoice)
                        } label: {
                            PartyVoiceControlLabel.invite.label
                                .font(.callout.weight(.medium))
                        }
                        .focusBorderShape(.capsule)
                        .accessibilityLabel(.playbackInviteTitle)
                    }
                }
                channelButton
            }
            .id(scrollID)
        }
    }

    /// The switch between Party chat and Game chat, which picks where the microphone goes.
    private var channelButton: some View {
        stopButton(.voiceChannel) {
            store.send(.chooseVoiceChannel(Self.otherChannel(store.voice.voiceChannel)))
        } label: {
            PartyVoiceControlLabel.channel(store.voice.voiceChannel).label
                .font(.callout.weight(.medium))
        }
        .focusBorderShape(.capsule)
        .accessibilityLabel(.notificationsVoiceChannelLabel)
        .accessibilityValue(PartyVoiceControlLabel.channel(store.voice.voiceChannel).title)
        .accessibilityHint(store.voice.voiceChannel == .party
            ? .notificationsVoiceSwitchToGame
            : .notificationsVoiceSwitchToParty)
            .help(.notificationsVoiceChannelHelp)
    }

    /// One member's row: their state, their name, a note when they muted the person and, for another member
    /// while the voice chat is live, the button that mutes them for the person.
    ///
    /// - Parameters:
    ///   - member: The member.
    ///   - mutable: Whether another member's Mute button is shown.
    /// - Returns: The row.
    private func voiceMember(_ member: PartyVoiceMember, mutable: Bool) -> some View {
        HStack(spacing: 8) {
            PartyVoiceMemberLabel(member: member)
            Spacer()
            if mutable, !member.isYou {
                stopButton(.memberMute(member.id)) {
                    store.send(.toggleVoiceMember(member.id))
                } label: {
                    PartyVoiceControlLabel.member(member).label
                        .font(.caption.weight(.medium))
                }
                .focusBorderShape(.capsule)
                .accessibilityLabel(Self.memberMuteLabel(member))
            }
        }
    }

    /// The name a member's row shows.
    ///
    /// - Parameter member: The member.
    /// - Returns: "You", their online id, or "Party member" when PSN named none.
    static func memberName(_ member: PartyVoiceMember) -> String {
        member.isYou
            ? String(localized: .notificationsVoiceYou)
            : (member.onlineID.isEmpty
                ? String(localized: .notificationsVoiceMember)
                : member.onlineID)
    }

    /// What a member's Mute button says to assistive technologies.
    ///
    /// - Parameter member: The member.
    /// - Returns: "Mute" or "Unmute" with the member's name.
    static func memberMuteLabel(_ member: PartyVoiceMember) -> String {
        String(localized: member.mutedByYou
            ? .notificationsVoiceUnmuteMember(name: memberName(member))
            : .notificationsVoiceMuteMember(name: memberName(member)))
    }

    /// What a member's voice row says to assistive technologies.
    ///
    /// - Parameter member: The member.
    /// - Returns: Their state in words, then whether the person muted them and whether they muted the person.
    static func memberState(_ member: PartyVoiceMember) -> String {
        let state: LocalizedStringResource = if member.muted {
            .notificationsVoiceStateMuted
        } else if member.talking {
            .notificationsVoiceStateTalking
        } else if member.heard {
            .notificationsVoiceStateConnected
        } else {
            .notificationsVoiceStateNotConnected
        }
        return ([state]
            + (member.mutedByYou
                ? [.notificationsVoiceMutedByYou]
                : [])
                + (member.mutedYou
                    ? [.notificationsVoiceMutedYou]
                    : []))
            .map { String(localized: $0) }
            .joined(separator: ", ")
    }

    /// The line above the voice chat's members.
    ///
    /// - Parameter phase: Where the voice chat is.
    /// - Returns: The line.
    static func voiceNote(_ phase: PartyVoiceMachine.Phase) -> String {
        switch phase {
        case .requestingPermission:
            return String(localized: .notificationsVoiceNoteWaiting)
        case .joining(_, let party, let status):
            if status.stage == .connecting {
                return String(localized: .notificationsVoiceNoteConnecting)
            }
            switch party {
            case .new:
                return String(localized: .notificationsVoiceNoteStarting)
            case .rejoin:
                return String(localized: .notificationsVoiceNoteRejoining)
            case .existing:
                return String(localized: .notificationsVoiceNoteJoining)
            }
        case .live:
            return String(localized: .notificationsVoiceNoteLive)
        case .leaving:
            return String(localized: .notificationsVoiceNoteLeaving)
        case .off, .ended:
            return ""
        }
    }

    /// The channel the switch goes to from this one.
    ///
    /// - Parameter channel: The channel picked now.
    /// - Returns: The other channel.
    static func otherChannel(_ channel: VoiceChannel) -> VoiceChannel {
        switch channel {
        case .party:
            .game
        case .game:
            .party
        }
    }

    /// The line that says where the microphone goes on the channel picked.
    ///
    /// - Parameter channel: The channel picked.
    /// - Returns: The line.
    static func channelNote(_ channel: VoiceChannel) -> LocalizedStringResource {
        switch channel {
        case .party:
            .notificationsVoiceChannelNoteParty
        case .game:
            .notificationsVoiceChannelNoteGame
        }
    }

    /// Why the last voice chat ended, in words.
    ///
    /// - Parameter problem: The problem.
    /// - Returns: The line.
    static func problemNote(_ problem: PartyVoiceProblem) -> LocalizedStringResource {
        switch problem {
        case .unavailable:
            .notificationsVoiceProblemUnavailable
        case .signedOut:
            .notificationsVoiceProblemSignedOut
        case .microphoneDenied:
            .notificationsVoiceProblemMicrophoneDenied
        case .joinRefused:
            .notificationsVoiceProblemJoinRefused
        case .startRefused:
            .notificationsVoiceProblemStartRefused
        case .partyUnreadable, .bridgeRefused, .connectionFailed:
            .notificationsVoiceProblemConnectFailed
        case .connectionLost:
            .notificationsVoiceProblemConnectionLost
        case .timeout:
            .notificationsVoiceProblemTimeout
        case .partyEnded:
            .notificationsVoiceProblemPartyEnded
        case .removed:
            .notificationsVoiceProblemRemoved
        case .leaveIncomplete:
            .notificationsVoiceProblemLeaveIncomplete
        }
    }

    /// Whether a join on a home PS5 of this party moves this Mac's voice chat to it, as for the party the Mac is
    /// in.
    ///
    /// - Parameter session: The party's session id.
    /// - Returns: Whether the Mac leaves its voice chat once the PS5 joined.
    private func movesVoice(_ session: String) -> Bool {
        store.voice.handsOver(toConsoleJoining: session)
    }

    private func joinPending(session: String, console: PSNAlertsFeature.PartyConsole) -> Bool {
        let pending = store.homeJoin.phase
        return pending.isPending && pending.target?.session == session
            && pending.target?.console == console.hardwareID
    }

    /// The title of a Join button for one home PS5.
    ///
    /// - Parameters:
    ///   - console: The console's name.
    ///   - among: How many consoles are offered; with more than one, a line above names the action.
    ///   - pending: Whether this console's join is under way.
    ///   - moving: Whether the join moves this Mac's voice chat to the console.
    /// - Returns: The title.
    static func joinTitle(console: String, among: Int, pending: Bool, moving: Bool) -> String {
        if pending {
            return String(localized: moving
                ? .notificationsPanelMoving
                : .notificationsPanelJoining)
        }
        if among > 1 {
            return console
        }
        return String(localized: moving
            ? .notificationsPanelMoveVoiceOn(console: console)
            : .notificationsPanelJoinOn(console: console))
    }

    private func playOnTitle(_ console: HardwareID) -> LocalizedStringResource {
        guard let name = consoles.first(where: { $0.hardwareID == console })?.name else {
            return .notificationsPanelPlayOnYourConsole
        }
        return .notificationsPanelPlayOn(console: name)
    }

    /// The line under an invitation's Join buttons about its latest join on a PS5.
    ///
    /// - Parameters:
    ///   - join: Where the latest home PS5 join stands.
    ///   - session: The party or game session shown.
    ///   - game: Whether the invitation is to a game rather than a party.
    ///   - consoles: The consoles offered.
    /// - Returns: The line, or `nil` when the latest join is about another session or none was asked for.
    static func joinNote(
        _ join: HomeJoinMachine.Phase,
        session: String,
        game: Bool,
        consoles: [PSNAlertsFeature.PartyConsole]
    ) -> LocalizedStringResource? {
        guard let target = join.target, target.session == session else {
            return nil
        }
        let name = { (console: HardwareID) in
            consoles.first { $0.hardwareID == console }?.name
                ?? String(localized: .notificationsPanelYourConsole)
        }
        let console = target.console
        switch join {
        case .idle, .awaitingStream, .sending:
            return nil
        case .joined:
            return game
                ? .notificationsHomeJoinJoinedGame(console: name(console))
                : .notificationsHomeJoinJoinedParty(console: name(console))
        case .failed(_, let failure):
            switch failure {
            case .sessionEnded, .cannotJoin, .full, .alreadyJoined:
                return game
                    ? .notificationsHomeJoinCannotJoinGame
                    : .notificationsHomeJoinCannotJoinParty
            case .rejected:
                return game
                    ? .notificationsHomeJoinRejectedGame(console: name(console))
                    : .notificationsHomeJoinRejectedParty(console: name(console))
            case .failed:
                return game
                    ? .notificationsHomeJoinFailedGame(console: name(console))
                    : .notificationsHomeJoinFailedParty(console: name(console))
            case .noCloudConsole, .consoleUnavailable:
                return .notificationsHomeJoinUnreachable(console: name(console))
            case .timedOut:
                return .notificationsHomeJoinTimedOut(console: name(console))
            case .signedOut, .auth:
                return .notificationsHomeJoinSignedOut
            case .unavailable, .cancelled:
                return .notificationsHomeJoinUnavailable
            }
        }
    }

    private func entry(_ item: PSNAlertsFeature.Item, mutes: Bool) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: Self.symbol(of: item))
                .font(.body.weight(.semibold))
                .frame(width: 32, height: 32)
                .background(Palette.accent.opacity(0.22), in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.notice.title).font(.headline).lineLimit(2)
                ForEach(Self.details(of: item), id: \.self) { line in
                    Text(line)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if Self.replies(item) {
                stopButton(.reply(item.id)) {
                    returnFocus = .reply(item.id)
                    store.send(.reply(item.id))
                } label: {
                    Text(.notificationsPanelReply).font(.callout.weight(.medium))
                }
                .focusBorderShape(.capsule)
                .accessibilityLabel(.notificationsPanelReplyTo(sender: item.sender))
            }
            if mutes {
                let muted = store.alertSettings.isMuted(item.sender)
                stopButton(.mute(item.id)) {
                    store.send(.setMuted(item.sender, !muted))
                } label: {
                    Text(muted
                        ? LocalizedStringResource.notificationsPanelUnmute
                        : .notificationsPanelMute)
                        .font(.callout.weight(.medium))
                }
                .focusBorderShape(.capsule)
                .accessibilityLabel(muted
                    ? LocalizedStringResource.notificationsPanelUnmuteSender(sender: item.sender)
                    : .notificationsPanelMuteSender(sender: item.sender))
            }
        }
    }

    /// The symbol beside an entry.
    ///
    /// - Parameter item: The entry.
    /// - Returns: The SF Symbol name.
    static func symbol(of item: PSNAlertsFeature.Item) -> String {
        switch item.kind {
        case .invitation:
            "person.badge.plus"
        case .party:
            "person.2.fill"
        case .message:
            "message.fill"
        }
    }

    /// The line about macOS notifications: why the app asks, or how to turn them back on.
    ///
    /// - Parameter permission: Whether macOS shows the app's alerts, or `nil` before it was checked.
    /// - Returns: The line, or `nil` when there is nothing to say.
    static func systemAlertsNote(
        _ permission: PlatformClient.NotificationPermission?
    ) -> LocalizedStringResource? {
        switch permission {
        case .notAsked:
            .notificationsPanelSystemAlertsNotAsked
        case .denied:
            .notificationsPanelSystemAlertsDenied
        case .allowed, nil:
            nil
        }
    }

    /// The lines under an entry's title: the session's name, how many times its sender asked, and when.
    ///
    /// - Parameter item: The entry.
    /// - Returns: The lines.
    static func details(of item: PSNAlertsFeature.Item) -> [String] {
        var lines: [String] = []
        if !item.notice.detail.isEmpty {
            lines.append(item.notice.detail)
        }
        if item.repeats > 1 {
            lines.append(String(localized: item.isInvitation
                    ? .notificationsPanelInvitedTimes(count: item.repeats)
                    : .notificationsPanelSentMessages(count: item.repeats)))
        }
        lines.append(item.arrived.formatted(.relative(presentation: .named)))
        return lines
    }

    private var switches: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(.notificationsPanelAlertMeAbout).font(.callout.weight(.semibold))
            switchRow(
                .notificationsPanelInvitations,
                isOn: store.alertSettings.invitations,
                stop: .invitations
            ) {
                store.send(.setInvitations(!store.alertSettings.invitations))
            }
            switchRow(.notificationsPanelMessages, isOn: store.alertSettings.messages, stop: .messages) {
                store.send(.setMessages(!store.alertSettings.messages))
            }
        }
    }

    private var mutedSenders: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(.notificationsPanelMuted).font(.callout.weight(.semibold))
            ForEach(store.muted, id: \.self) { sender in
                HStack {
                    Text(sender).font(.callout)
                    Spacer()
                    stopButton(.unmute(sender)) {
                        store.send(.setMuted(sender, false))
                    } label: {
                        Text(.notificationsPanelUnmute).font(.callout.weight(.medium))
                    }
                    .focusBorderShape(.capsule)
                    .accessibilityLabel(.notificationsPanelUnmuteSender(sender: sender))
                }
            }
        }
    }

    private func switchRow(
        _ title: LocalizedStringResource,
        isOn: Bool,
        stop: Focus,
        action: @escaping () -> Void
    ) -> some View {
        FocusButton(action: action) {
            HStack(spacing: 8) {
                PSNAlertsCheckbox(isOn: isOn)
                Text(title)
            }
            .padding(.vertical, 2)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusHighlightShape(.roundedRectangle(6))
        .menuFocused($focus, equals: stop)
        .environment(\.menuMove) { direction in
            move(from: stop, direction)
        }
        .accessibilityLabel(title)
        .accessibilityValue(isOn
            ? LocalizedStringResource.commonOn
            : .commonOff)
            .accessibilityAddTraits(.isToggle)
    }

    private func stopButton(
        _ stop: Focus,
        action: @escaping () -> Void,
        @ViewBuilder label: () -> some View
    ) -> some View {
        let content = label()
        return FocusButton(action: action) {
            content
        }
        .glassControlStyle()
        .menuFocused($focus, equals: stop)
        .environment(\.menuMove) { direction in
            move(from: stop, direction)
        }
    }

    private func move(from current: Focus, _ direction: MenuMoveDirection) {
        if let next = Self.move(from: current, in: rows, direction) {
            focus = next
        }
    }
}

/// The checkbox drawn in a Notifications panel switch row: the app's accent box, filled when on.
private struct PSNAlertsCheckbox: View {
    /// Whether the switch is on.
    let isOn: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(
                    isOn
                        ? Palette.accent
                        : Color.primary.opacity(0.08)
                )
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(
                    isOn
                        ? Color.clear
                        : Color.primary.opacity(0.3),
                    lineWidth: 1
                )
            if isOn {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.black)
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }
}
