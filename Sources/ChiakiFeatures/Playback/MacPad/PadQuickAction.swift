import ChiakiModels
import SwiftUI

/// A one-click action for controls that are hard to reach from a Mac.
public enum PadQuickAction: CaseIterable, Sendable {
    /// Presses the PS button.
    case system
    /// Holds the PS button.
    case systemHold
    /// Presses Create, or Share on a PS4.
    case create
    /// Presses Options.
    case options
    /// Clicks the touchpad.
    case touchpad
    /// Clicks both sticks together.
    case bothSticks

    /// What the action is called.
    public var title: LocalizedStringResource {
        switch self {
        case .system:
            .playbackPadPressPs
        case .systemHold:
            .playbackPadHoldPs
        case .create:
            .playbackPadPressCreate
        case .options:
            .playbackPadPressOptions
        case .touchpad:
            .playbackPadClickTouchpad
        case .bothSticks:
            .playbackPadClickSticks
        }
    }

    /// The controls the action presses together.
    public var controls: [PlayStationControl] {
        switch self {
        case .system, .systemHold:
            [.system]
        case .create:
            [.share]
        case .options:
            [.options]
        case .touchpad:
            [.touchpad]
        case .bothSticks:
            [.leftStickButton, .rightStickButton]
        }
    }

    /// How long the action holds them.
    public var hold: Duration {
        self == .systemHold
            ? VirtualGamepadFeature.longPress
            : VirtualGamepadFeature.quickPress
    }

    /// The action as the gamepad takes it.
    public var press: VirtualGamepadFeature.Action {
        .pressedFor(controls, hold)
    }

    /// The menu shortcut's letter, pressed with Command and Shift.
    var shortcut: KeyEquivalent {
        switch self {
        case .system:
            "p"
        case .systemHold:
            "h"
        case .create:
            "c"
        case .options:
            "o"
        case .touchpad:
            // Command-Shift-T already shows the on-screen touchpad
            "y"
        case .bothSticks:
            "r"
        }
    }

    /// The symbol on the quick action's button, or `nil` for a text one.
    var symbol: String? {
        switch self {
        case .system:
            "playstation.logo"
        case .systemHold:
            "house"
        case .create:
            "square.and.arrow.up"
        case .options:
            "line.3.horizontal"
        case .touchpad:
            "hand.tap"
        case .bothSticks:
            nil
        }
    }
}
