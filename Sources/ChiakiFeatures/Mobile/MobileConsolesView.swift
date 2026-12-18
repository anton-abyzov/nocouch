import ChiakiModels
import ComposableArchitecture
import DesignSystem
import MenuFocus
import SwiftUI

/// The touch library's Consoles section: one console with its recently played games beside it, or a grid of
/// compact cards when there are several with each console's recently played games below. A console is added
/// from beside the title, or from a card while none is paired.
struct MobileConsolesView: View {
    /// The library.
    let store: StoreOf<LibraryFeature>

    @Environment(\.screenLayout) private var layout
    @Environment(\.streamerMode) private var streamerMode

    var body: some View {
        let consoles = MobileConsoleStatus.all(in: store.state)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .center, spacing: 16) {
                    MobilePageTitle(.mobileConsolesTitle)
                    if !consoles.isEmpty {
                        AddConsoleButton(style: .pill, action: addConsole)
                            .controlSize(.large)
                    }
                    Spacer(minLength: 0)
                }
                if consoles.count == 1, let only = consoles.first {
                    single(only)
                } else {
                    grid(consoles)
                }
            }
            .padding(.top, MobilePageTitle.topPadding(layout))
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .refreshable {
            store.send(.requested(.refreshAccounts))
        }
        .onChange(of: artRequests(consoles), initial: true) { _, requests in
            store.send(.requested(.showConsoleArt(requests)))
        }
    }

    /// The last played game of a console, which its card draws the key art of.
    ///
    /// - Parameter console: The console.
    /// - Returns: The game, or `nil` when none is listed.
    private func lastPlayed(_ console: RegistrationFlow.ConsoleTarget) -> RecentTitle? {
        console.id.flatMap { store.recentlyPlayed.rail(for: $0)?.titles.first }
    }

    /// The key art to fetch for the consoles' last played games.
    ///
    /// - Parameter consoles: The consoles shown.
    /// - Returns: One request for each last played game with a concept id, once an account is selected.
    private func artRequests(_ consoles: [MobileConsoleStatus]) -> [ConsoleArtRequest] {
        guard let account = store.selectedAccount else {
            return []
        }
        return consoles.compactMap { status in
            guard let title = lastPlayed(status.console), !title.conceptID.isEmpty else {
                return nil
            }
            return ConsoleArtRequest(accountID: account, conceptID: title.conceptID)
        }
    }

    /// One console: its card across the page, so its key art has room in every orientation, then its recently
    /// played games.
    private func single(_ status: MobileConsoleStatus) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            card(status, large: true)
            recent(for: status.console)
        }
    }

    @ViewBuilder private func grid(_ consoles: [MobileConsoleStatus]) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 280), spacing: 12, alignment: .top)],
            spacing: 12
        ) {
            ForEach(consoles, id: \.console) { status in
                card(status, large: false)
            }
            if consoles.isEmpty {
                MobileAddConsoleCard(add: addConsole)
                    .frame(minHeight: 124)
            }
        }
        recentRows(consoles)
    }

    /// The recently played games of every console that has some, one row each, named after its console.
    ///
    /// - Parameter consoles: The consoles shown, in order.
    /// - Returns: The rows.
    private func recentRows(_ consoles: [MobileConsoleStatus]) -> some View {
        ForEach(RecentlyPlayedSection.rows(store.recentlyPlayed, consoles: consoles.map(\.console))) { row in
            if let titles = row.titles, !titles.isEmpty {
                MobileRecentRow(
                    titles: titles,
                    heading: .libraryRecentHeading(console: StreamerMode.consoleName(
                        row.console.name, address: row.console.address, kind: row.console.kind.rawValue,
                        enabled: streamerMode
                    )),
                    disabled: store.consolesBusy || store.recentlyPlayed.launch != .idle
                ) { title in
                    store.send(.requested(.playTitle(row.consoleID, title)))
                }
            }
        }
    }

    private func card(_ status: MobileConsoleStatus, large: Bool) -> some View {
        MobileConsoleCard(
            status: status,
            large: large,
            art: lastPlayed(status.console).flatMap { store.consoleArt.layers(for: $0.conceptID) },
            busy: store.consolesBusy,
            start: {
                store.send(.requested(.startConsole(status.console, status.route)))
            },
            open: {
                if let id = status.console.id {
                    store.send(.mobile(.consoleOpened(id)))
                }
            }
        )
    }

    @ViewBuilder private func recent(for console: RegistrationFlow.ConsoleTarget) -> some View {
        if let id = console.id, let titles = store.recentlyPlayed.rail(for: id)?.titles, !titles.isEmpty {
            MobileRecentRow(
                titles: titles,
                disabled: store.consolesBusy || store.recentlyPlayed.launch != .idle
            ) { title in
                store.send(.requested(.playTitle(id, title)))
            }
        }
    }

    private func addConsole() {
        store.send(.requested(.addConsole))
    }
}

/// A console's recently played games in one horizontal row, each started on that console when tapped.
struct MobileRecentRow: View {
    /// The games, most recent first.
    let titles: [RecentTitle]

    /// The row's heading.
    var heading: LocalizedStringResource = .mobileConsolesRecentlyPlayed

    /// Whether the games cannot be started now.
    let disabled: Bool

    /// Starts a game.
    let play: (RecentTitle) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(heading)
                .font(.title3.bold())
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(titles) { title in
                        MobileRecentTile(title: title, size: 100) {
                            play(title)
                        }
                        .disabled(disabled)
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }
}

/// One recently played game: its square art, its name on up to two lines and when it was played.
struct MobileRecentTile: View {
    /// The game.
    let title: RecentTitle

    /// The side of the art, or `nil` to fill the column.
    var size: CGFloat?

    /// Starts the game.
    let play: () -> Void

    var body: some View {
        FocusButton(action: play) {
            VStack(alignment: .leading, spacing: 5) {
                CloudArtworkView(url: .secureArtwork(title.imageURL))
                    .aspectRatio(1, contentMode: .fit)
                    .frame(width: size, height: size)
                    .clipShape(.rect(cornerRadius: 14))
                Text(title.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                if let played = title.lastPlayed {
                    Text(played.formatted(.relative(presentation: .named)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(width: size, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// The title at the top of a touch library page.
struct MobilePageTitle: View {
    /// The title.
    let title: LocalizedStringResource

    /// Creates a page title.
    ///
    /// - Parameter title: The title.
    init(_ title: LocalizedStringResource) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.title.bold())
            .accessibilityAddTraits(.isHeader)
    }

    /// The space above a page's title, clear of the status bar where there is one.
    ///
    /// - Parameter layout: The screen's layout.
    /// - Returns: The padding in points.
    static func topPadding(_ layout: ScreenLayout) -> CGFloat {
        layout.isShort
            ? 28
            : layout.topChromeInset + 16
    }
}
