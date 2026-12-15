import DesignSystem
import PlatformUI
import SwiftUI

/// A list of choices opened from a dropdown, which a controller walks like the rest of the app.
///
/// The app shows this card instead of a system menu or action sheet, which a controller cannot reach. Focus
/// starts on the current choice; up and down move through the choices, confirm picks the focused one, and back
/// or a tap outside the card closes it without a choice. While shown the card owns controller input as a
/// prompt, and it releases input the moment a choice is made rather than when it finishes closing.
public struct AppChoiceList: View {
    private enum Phase: Equatable {
        case open
        case answered
    }

    private let titles: [String]
    private let selected: Int?
    private let choose: (Int) -> Void
    private let cancel: () -> Void
    @Environment(\.menuNavigator) private var navigator
    @State private var hostWindow: PlatformWindow?
    @State private var phase = Phase.open
    @State private var presentation = UUID()
    @MenuFocusState private var choice: Int?

    /// Creates the list.
    ///
    /// - Parameters:
    ///   - titles: The choices' titles, in order.
    ///   - selected: The index of the current choice, which is marked and focused first.
    ///   - choose: Runs with the index of the picked choice.
    ///   - cancel: Runs when the list closes without a choice.
    public init(
        titles: [String],
        selected: Int?,
        choose: @escaping (Int) -> Void,
        cancel: @escaping () -> Void
    ) {
        self.titles = titles
        self.selected = selected
        self.choose = choose
        self.cancel = cancel
    }

    /// The dimmed backdrop and the card.
    public var body: some View {
        ZStack {
            // Only the dimming reaches under the bars and notch; the card keeps to the safe area
            Dimming.standard.color
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    finish(cancel)
                }
                .accessibilityLabel(.confirmationDismiss)
            card
        }
        .background(WindowAccessor { hostWindow = $0 })
        .menuHandlers(
            enabled: phase == .open,
            move: { window, direction in
                guard window === hostWindow, phase == .open else {
                    return false
                }
                move(direction)
                return true
            },
            back: { window in
                guard window === hostWindow, phase == .open else {
                    return false
                }
                finish(cancel)
                return true
            }
        )
        .onAppear {
            if phase == .open {
                navigator?.inputGate.block(presentation, prompt: true)
            }
            navigator?.endEditing()
            focusCurrent()
        }
        .onDisappear {
            navigator?.inputGate.release(presentation)
        }
    }

    private var card: some View {
        // A short list sits at its own height; a long one scrolls, and moving focus scrolls the focused row into
        // view
        ViewThatFits(in: .vertical) {
            rows
            ScrollView {
                rows
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(minWidth: 260, maxWidth: 380)
        .modalCard(.app)
        .padding(24)
        .menuFocusSection()
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) {
            finish(cancel)
        }
    }

    private var rows: some View {
        VStack(spacing: 4) {
            ForEach(Array(titles.enumerated()), id: \.offset) { index, title in
                row(title, at: index)
            }
        }
        // Room for the focused row's outline, which is drawn past the row
        .padding(12)
    }

    private func row(_ title: String, at index: Int) -> some View {
        FocusButton {
            finish {
                choose(index)
            }
        } label: {
            HStack(spacing: 12) {
                Text(verbatim: title)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if index == selected {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Palette.accent)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .focusHighlightShape(.roundedRectangle(12))
        .menuFocused($choice, equals: index)
        .environment(\.menuMove, move)
        .accessibilityAddTraits(index == selected
            ? .isSelected
            : [])
    }

    private func finish(_ action: () -> Void) {
        guard phase == .open else {
            return
        }
        phase = .answered
        navigator?.inputGate.release(presentation)
        action()
    }

    private func focusCurrent() {
        Task { @MainActor in
            for _ in 0 ..< 10 {
                await Task.yield()
                guard phase == .open, choice == nil, !titles.isEmpty else {
                    return
                }
                choice = startingChoice
                // A long list opens scrolled to the current choice
                if let hostWindow {
                    navigator?.scheduleFocusReveal(in: hostWindow)
                }
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
    }

    /// The current choice when it is one of the titles, otherwise the first.
    private var startingChoice: Int {
        guard let selected, titles.indices.contains(selected) else {
            return 0
        }
        return selected
    }

    private func move(_ direction: MenuMoveDirection) {
        guard !titles.isEmpty else {
            return
        }
        let current = choice ?? selected ?? 0
        switch direction {
        case .up:
            choice = max(0, current - 1)
        case .down:
            choice = min(titles.count - 1, current + 1)
        default:
            if choice == nil {
                choice = current
            }
        }
    }
}
