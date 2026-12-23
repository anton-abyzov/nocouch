import ChiakiModels
import SwiftUI

/// The key that presses each control, for the labels on the on-screen controller.
public struct PadKeyHints: Equatable, Sendable {
    private var keys: [PlayStationControl: String] = [:]

    /// No labels.
    public static let none = PadKeyHints()

    private init() {
    }

    /// The labels of the keys that press controls now, or none while the keyboard types on the console.
    ///
    /// - Parameter configuration: The controls configuration in force.
    public init(_ configuration: ControlsConfiguration) {
        guard configuration.keyboardControlsController else {
            return
        }
        for binding in configuration.keyboardPreset.bindings where binding.source == .macKey {
            keys[binding.target] = String(localized: KeyCodeLabels.title(for: binding))
        }
    }

    /// The label of the key that presses a control, if one does.
    ///
    /// - Parameter control: The control.
    public subscript(control: PlayStationControl) -> String? {
        keys[control]
    }
}

extension EnvironmentValues {
    /// The key labels the on-screen controller shows.
    @Entry public var padKeyHints = PadKeyHints.none
}
