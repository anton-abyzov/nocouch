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
    #if DEBUG
        @AppStorage(DeveloperPreviewSetting.sampleConsoles) private var sampleConsoles = SampleConsoleList()
        @Environment(\.sampleArtStudio) private var sampleArt
    #endif

    var body: some View {
        let consoles = MobileConsoleStatus.all(in: store.state) + samples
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

    /// The developer preview consoles, ready on the home network, in debug builds only.
    private var samples: [MobileConsoleStatus] {
        #if DEBUG
            sampleConsoles.displayed().map { MobileConsoleStatus(console: $0.target, presence: .ready) }
        #else
            []
        #endif
    }

    /// Whether a console is a developer preview console, which starts nothing.
    ///
    /// - Parameter console: The console.
    /// - Returns: Whether it is a preview console.
    private func isSample(_ console: RegistrationFlow.ConsoleTarget) -> Bool {
        console.address == SampleConsoleList.address
    }

    /// The made-up games of a developer preview console, its last played first, in debug builds only.
    ///
    /// - Parameter console: The preview console.
    /// - Returns: The games, none for a console without them or in release builds.
    private func sampleTitles(_ console: RegistrationFlow.ConsoleTarget) -> [RecentTitle] {
        #if DEBUG
            guard let index = sampleConsoles.displayed().firstIndex(where: { $0.target == console }) else {
                return []
            }
            return sampleConsoles.recentTitles(at: index, now: Date())
        #else
            []
        #endif
    }

    /// The made-up art of a game a developer preview console played, in debug builds only.
    ///
    /// - Parameter title: The game.
    /// - Returns: The drawn art, or `nil` in release builds.
    private func sampleArt(for title: RecentTitle) -> GameArtLayers? {
        #if DEBUG
            sampleArt.layers(named: title.name)
        #else
            nil
        #endif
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
    @ViewBuilder private func recentRows(_ consoles: [MobileConsoleStatus]) -> some View {
        ForEach(RecentlyPlayedSection.rows(store.recentlyPlayed, consoles: consoles.map(\.console))) { row in
            if let titles = row.titles, !titles.isEmpty {
                MobileRecentRow(
                    titles: titles,
                    heading: heading(row.console),
                    disabled: store.consolesBusy || store.recentlyPlayed.launch != .idle
                ) { title in
                    store.send(.requested(.playTitle(row.consoleID, title)))
                }
            }
        }
        ForEach(consoles.map(\.console).filter(isSample), id: \.self) { console in
            sampleRow(console, heading: heading(console))
        }
    }

    /// The heading of a console's recently played row.
    ///
    /// - Parameter console: The console.
    /// - Returns: The heading, naming the console.
    private func heading(_ console: RegistrationFlow.ConsoleTarget) -> LocalizedStringResource {
        .libraryRecentHeading(console: StreamerMode.consoleName(
            console.name, address: console.address, kind: console.kind.rawValue, enabled: streamerMode
        ))
    }

    /// The made-up recently played row of a developer preview console, whose games start nothing.
    ///
    /// - Parameters:
    ///   - console: The preview console.
    ///   - heading: The row's heading.
    /// - Returns: The row, or nothing when the console has no games.
    @ViewBuilder private func sampleRow(
        _ console: RegistrationFlow.ConsoleTarget,
        heading: LocalizedStringResource
    ) -> some View {
        let titles = sampleTitles(console)
        if !titles.isEmpty {
            MobileRecentRow(titles: titles, heading: heading, disabled: false, art: sampleArt(for:)) { _ in }
        }
    }

    private func card(_ status: MobileConsoleStatus, large: Bool) -> some View {
        MobileConsoleCard(
            status: status,
            large: large,
            art: isSample(status.console)
                ? sampleTitles(status.console).first.flatMap(sampleArt(for:))
                : lastPlayed(status.console).flatMap { store.consoleArt.layers(for: $0.conceptID) },
            busy: store.consolesBusy,
            start: {
                guard !isSample(status.console) else {
                    return
                }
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
        if isSample(console) {
            sampleRow(console, heading: .mobileConsolesRecentlyPlayed)
        } else if let id = console.id, let titles = store.recentlyPlayed.rail(for: id)?.titles, !titles.isEmpty {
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

    /// Drawn art for a game in place of its store artwork, as the developer preview consoles have.
    var art: ((RecentTitle) -> GameArtLayers?)?

    /// Starts a game.
    let play: (RecentTitle) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(heading)
                .font(.title3.bold())
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(titles) { title in
                        MobileRecentTile(title: title, size: 100, art: art?(title)) {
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

    /// Drawn art shown in place of the store artwork, if any.
    var art: GameArtLayers?

    /// Starts the game.
    let play: () -> Void

    var body: some View {
        FocusButton(action: play) {
            VStack(alignment: .leading, spacing: 5) {
                artwork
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

extension MobileRecentTile {
    /// The game's square artwork: drawn art when there is some, else the store artwork.
    @ViewBuilder fileprivate var artwork: some View {
        if let art {
            ZStack {
                Image(decorative: art.backdrop, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                if let logo = art.logo {
                    Image(decorative: logo, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .padding(10)
                        .shadow(color: .black.opacity(0.5), radius: 4, y: 2)
                }
            }
            .clipped()
            .allowsHitTesting(false)
        } else {
            CloudArtworkView(url: .secureArtwork(title.imageURL))
        }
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
