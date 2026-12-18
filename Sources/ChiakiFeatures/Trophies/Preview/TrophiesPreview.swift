#if os(iOS) && DEBUG
    import ChiakiClients
    import ChiakiModels
    import ComposableArchitecture
    import DesignSystem
    import SwiftUI

    /// Shows the library's trophies page with made-up games, without an account, when the
    /// `CHIAKI_TROPHIES_PREVIEW` environment variable is set, so it can be driven in the simulator in debug builds.
    struct TrophiesPreview: ViewModifier {
        /// Whether the preview was asked for.
        static var requested: Bool {
            ProcessInfo.processInfo.environment["CHIAKI_TROPHIES_PREVIEW"] != nil
        }

        func body(content: Content) -> some View {
            if Self.requested {
                // In place of the app's screen, whose controls would otherwise still take controller focus
                TrophiesPreviewScreen()
            } else {
                content
            }
        }
    }

    private struct TrophiesPreviewScreen: View {
        @State private var store = Store(initialState: LibraryFeature.State(section: .trophies)) {
            LibraryFeature()
        } withDependencies: {
            $0.psnTrophies = Self.trophies
        }

        var body: some View {
            LibraryView(store: store)
                .modifier(LibraryLifecycle(store: store))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
                .ignoresSafeArea(.container)
                .screenLayout()
                .task {
                    // After the app has loaded its own accounts: a stand-in signed-in account, kept in memory
                    // only, so the trophies section is offered
                    try? await Task.sleep(for: .seconds(3))
                    let profileID = UUID()
                    @Shared(.accounts) var accounts
                    @Shared(.selectedAccount) var selected
                    $accounts.withLock {
                        $0 = [.init(id: profileID, name: "Player", kind: .npsso, accountID: nil)]
                    }
                    $selected.withLock {
                        $0 = profileID
                    }
                    store.send(.sectionSelected(.trophies))
                }
        }

        static let trophies = PSNTrophiesClient(
            summary: { _ throws(PSNTrophiesFailure) in
                TrophySummary(level: 12, tier: 1, progress: 20, earned: TrophyCounts(bronze: 3))
            },
            titles: { _ throws(PSNTrophiesFailure) in
                (1 ... 12).map { index in
                    TrophyTitle(
                        id: String(format: "NPWR%05d_00", index),
                        name: "Game \(index)",
                        progress: index * 8
                    )
                }
            },
            trophies: { _, _ throws(PSNTrophiesFailure) in
                TitleTrophies(
                    groups: [TrophyGroup(id: "default", name: "Base")],
                    trophies: [
                        PSNTrophy(id: 0, grade: .bronze, name: "Start", earned: true),
                        PSNTrophy(id: 1, grade: .gold, name: "Secret", hidden: true)
                    ]
                )
            }
        )
    }
#endif
