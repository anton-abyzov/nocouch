import DesignSystem
import MenuFocus

/// Decides whether a touch screen shows the touch library, welcome and sign-in screens or the same layout as the
/// Mac.
///
/// iPhone and iPad use the Mac's layout whatever the input: it fills a wide screen and answers both touch and a
/// controller, and keeping one layout means a change of input never swaps the screen and loses the page you were
/// on. Setting ``enabled`` brings the touch layout back, shown again only while there is no controller input.
enum TouchLayout {
    /// Whether touch screens may show the touch layout at all.
    static let enabled = false

    /// Returns whether the touch layout is shown.
    ///
    /// - Parameters:
    ///   - layout: The screen layout.
    ///   - mode: The current input mode, or `nil` without a navigator.
    /// - Returns: `true` only when the touch layout is enabled, on a touch screen, without controller input.
    static func shown(on layout: ScreenLayout, mode: InputMode?) -> Bool {
        enabled && layout.touch && mode != .controller
    }
}
