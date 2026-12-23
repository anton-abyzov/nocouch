#if os(macOS)
    import ChiakiModels
    import ComposableArchitecture
    import DesignSystem
    import SwiftUI

    /// A card with a toggle that lets `farstickctl` and other programs of the same Mac user press controls in the
    /// stream, disabled when the controls draft is not editable.
    struct LocalControlCard: View {
        /// The controls settings feature whose draft the toggle edits.
        let store: StoreOf<ControlsSettingsFeature>

        private var enabled: Binding<Bool> {
            Binding(
                get: {
                    store.draft.localControl
                },
                set: { value in
                    var draft = store.draft
                    draft.localControl = value
                    store.send(.edit(draft))
                }
            )
        }

        /// The card.
        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                Toggle(.settingsControlsLocalControl, isOn: enabled)
                Text(.settingsControlsLocalControlFooter)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background(.quaternary.opacity(0.3), in: .rect(cornerRadius: 18))
            .disabled(!store.isEditable)
        }
    }
#endif
