import Foundation

/// A connected controller, or the keyboard and mouse, and what it can do.
public struct ControllerDevice: Equatable, Sendable, Identifiable {
    /// The id reserved for the keyboard and mouse.
    public static let keyboardID = UInt32.max

    /// The keyboard and mouse as a device.
    public static let keyboard = ControllerDevice(
        id: keyboardID, preferenceKey: "keyboard", name: String(localized: .controlsDeviceKeyboardName),
        transport: String(localized: .controlsDeviceKeyboardTransport),
        individual: true, rumble: false, lights: false, motion: false, touchpad: false, family: .generic
    )

    /// The input layer's id for the connection.
    public let id: UInt32

    /// The key the device's saved preferences are stored under.
    public let preferenceKey: String

    /// The device's name.
    public let name: String

    /// How it is connected, such as USB or Bluetooth.
    public let transport: String

    /// Whether the device can be told apart from other devices of the same model.
    public let individual: Bool

    /// Whether it has rumble motors.
    public let rumble: Bool

    /// Whether it has a light bar.
    public let lights: Bool

    /// Whether it reports motion.
    public let motion: Bool

    /// Whether it has a touchpad.
    public let touchpad: Bool

    /// Whether the controller holds the phone, as a Backbone, Razer Kishi or GameSir G8 does, so the phone's own
    /// vibration and motion sensors are in the player's hands. The system does not report it, so it is told by
    /// the controller's name.
    public var holdsPhone: Bool {
        #if os(iOS)
            // Names vary in separators, such as "GameSir-G8 Galileo", so hyphens and underscores count as spaces
            let lowered = name.lowercased()
                .replacingOccurrences(of: "-", with: " ")
                .replacingOccurrences(of: "_", with: " ")
            return ["backbone", "kishi", "gamesir g8"].contains { lowered.contains($0) }
        #else
            return false
        #endif
    }

    /// Whether it plays waveform haptics.
    public let waveform: Bool

    /// Whether it has adaptive triggers.
    public let adaptiveTriggers: Bool

    /// The maker family.
    public let family: ControllerFamily

    /// Whether it plays HD rumble.
    public let hdRumble: Bool

    /// Creates a device.
    ///
    /// - Parameters:
    ///   - id: The connection id.
    ///   - preferenceKey: The preference key.
    ///   - name: The name.
    ///   - transport: The connection kind.
    ///   - individual: Whether the device is individually identifiable.
    ///   - rumble: Whether it has rumble.
    ///   - lights: Whether it has a light bar.
    ///   - motion: Whether it reports motion.
    ///   - touchpad: Whether it has a touchpad.
    ///   - waveform: Whether it plays waveform haptics.
    ///   - adaptiveTriggers: Whether it has adaptive triggers.
    ///   - family: The maker family.
    ///   - hdRumble: Whether it plays HD rumble.
    public init(id: UInt32, preferenceKey: String, name: String, transport: String,
                individual: Bool, rumble: Bool, lights: Bool, motion: Bool, touchpad: Bool,
                waveform: Bool = false, adaptiveTriggers: Bool = false,
                family: ControllerFamily = .playStation, hdRumble: Bool = false) {
        self.id = id
        self.preferenceKey = preferenceKey
        self.name = name
        self.transport = transport
        self.individual = individual
        self.rumble = rumble
        self.lights = lights
        self.motion = motion
        self.touchpad = touchpad
        self.waveform = waveform
        self.adaptiveTriggers = adaptiveTriggers
        self.family = family
        self.hdRumble = hdRumble
    }

    /// Whether this is the keyboard and mouse.
    public var isKeyboard: Bool {
        id == Self.keyboardID
    }

    /// A short code that tells this controller apart from others of the same model: the last characters of
    /// the hashed identity in its preference key, or `nil` when the model shares one key for every unit.
    public var shortIdentity: String? {
        guard individual, preferenceKey.hasPrefix(Self.unitKeyPrefix) else {
            return nil
        }
        return String(preferenceKey.suffix(4)).uppercased()
    }

    private static let unitKeyPrefix = "unit:"

    /// Whether the console's haptics play natively on the device rather than as rumble.
    public var nativeHaptics: Bool {
        adaptiveTriggers
    }
}

/// The maker family of a controller, which decides its button glyphs.
public enum ControllerFamily: Int, Codable, Equatable, Sendable {
    /// Unknown or generic.
    case generic = 0

    /// A PlayStation controller.
    case playStation = 1

    /// An Xbox controller.
    case xbox = 2

    /// A Nintendo controller.
    case nintendo = 3
}
