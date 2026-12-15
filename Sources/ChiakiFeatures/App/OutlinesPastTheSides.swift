import SwiftUI

extension View {
    /// Lets a vertical scroll view or page draw focus outlines a little past its sides, where its full-width rows
    /// put their outlines, while still cutting what scrolls past its top and bottom.
    ///
    /// - Parameter room: How far past each side the outlines may draw.
    /// - Returns: The view, clipped only at its top and bottom.
    func outlinesDrawnPastTheSides(room: CGFloat) -> some View {
        scrollClipDisabled()
            .mask {
                Rectangle()
                    .padding(.horizontal, -room)
            }
    }
}
