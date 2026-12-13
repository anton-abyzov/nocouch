import ChiakiModels
import ComposableArchitecture
import DesignSystem
import MenuFocus
import PlatformUI
import SwiftUI

/// The friend picker the Notifications panel shows in place of its list while this device is in a party's voice
/// chat: Back, Send invitations, then the account's friends, online friends first, each picked or unpicked with
/// Confirm.
///
/// Every control is a row of its own. Up and Down move between rows, focus starts on Send invitations, and Back
/// returns to the panel.
struct PartyInvitePicker: View {
    /// A focus stop of the picker.
    enum Focus: Hashable {
        /// The Back button.
        case back
        /// The Send invitations button.
        case send
        /// The friend with this account id.
        case friend(String)
    }

    /// The picker's store.
    let store: StoreOf<InviteFriendsFeature>
    /// Returns to the panel.
    let close: () -> Void
    @MenuFocusState private var focus: Focus?
    @Environment(\.menuNavigator) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hostWindow: PlatformWindow?
    /// The height of the friend rows, so the list asks for their height: a popover sizes itself to what its
    /// content asks for, and a scroll view with only a height limit asks for almost none.
    @State private var listContentHeight: CGFloat = 0

    /// The tallest the friends list grows before it scrolls.
    static let listHeight: CGFloat = 360

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            FocusButton {
                store.send(.send)
            } label: {
                Label(InviteFriendsPicker.sendTitle(store.state), systemImage: "paperplane")
                    .frame(maxWidth: .infinity)
            }
            .glassProminentControlStyle()
            .controlSize(.large)
            .focusBorderShape(.capsule)
            .menuFocused($focus, equals: .send)
            .environment(\.menuMove) { direction in
                move(from: .send, direction)
            }
            if let note = InviteFriendsPicker.sendNote(store.state) {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            friends
        }
        .frame(width: 400, alignment: .leading)
        .background(WindowAccessor { hostWindow = $0 })
        .onAppear {
            focus = .send
            FocusRestore.settle(Focus.send) {
                focus
            } write: { stop in
                focus = stop
            }
            navigator?.ensureFocus(
                in: { hostWindow },
                reset: {},
                apply: {
                    guard focus == nil else {
                        return
                    }
                    focus = .send
                }
            )
        }
        .onMenuExitCommand {
            close()
        }
    }

    /// The picker's stops, row by row.
    var rows: [[Focus]] {
        Self.rows(for: store.listed)
    }

    /// The stops of a picker, row by row: Back, Send invitations, then each friend.
    ///
    /// - Parameter friends: The friends listed.
    /// - Returns: The rows.
    static func rows(for friends: [PSNFriend]) -> [[Focus]] {
        [[.back], [.send]] + friends.map {
            [.friend($0.id)]
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            stopButton(.back, action: close) {
                Label(.commonBack, systemImage: "chevron.left")
                    .labelStyle(.iconOnly)
                    .font(.callout.weight(.semibold))
                    .frame(width: 22, height: 22)
            }
            .focusBorderShape(.circle)
            .accessibilityLabel(.notificationsConversationBackToNotifications)
            Text(.playbackInviteTitleParty).font(.title3.weight(.semibold))
        }
    }

    @ViewBuilder private var friends: some View {
        if let note = InviteFriendsPicker.friendsNote(store.friends) {
            InviteFriendsNote(note, loading: store.friends.isLoading)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(store.listed) { friend in
                            row(friend).id(friend.id)
                        }
                    }
                    .padding(6)
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.height
                    } action: {
                        listContentHeight = $0
                    }
                }
                .selfManagedFocusScrolling()
                .frame(height: min(listContentHeight, Self.listHeight))
                .onChange(of: focus) { _, focused in
                    guard case .friend(let id) = focused else {
                        return
                    }
                    withAnimation(reduceMotion
                        ? nil
                        : .easeInOut(duration: 0.2)) {
                            proxy.scrollTo(id)
                        }
                }
            }
        }
    }

    private func row(_ friend: PSNFriend) -> some View {
        let stop = Focus.friend(friend.id)
        let picked = store.selected.contains(friend.id)
        return FocusButton {
            store.send(.toggled(friend.id))
        } label: {
            InviteFriendLabel(friend: friend, picked: picked)
        }
        .buttonStyle(.plain)
        .focusWithoutGrowth()
        .focusHighlightShape(.roundedRectangle(10))
        .menuFocused($focus, equals: stop)
        .environment(\.menuMove) { direction in
            move(from: stop, direction)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(picked
            ? .isSelected
            : [])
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
        if let next = FocusRows.move(from: current, in: rows, direction) {
            focus = next
        }
    }
}
