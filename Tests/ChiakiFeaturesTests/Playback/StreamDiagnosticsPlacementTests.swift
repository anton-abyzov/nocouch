@testable import ChiakiFeatures
import SwiftUI
import Testing

@Suite struct StreamDiagnosticsPlacementTests {
    /// An iPhone in landscape: a 852 by 393 point screen, 59 point side insets, a 16 point margin and an 18
    /// point top inset, with the panel starting 92 points down.
    let room = CGSize(width: 852 - 2 * (16 + 59), height: 393 - 92 - 16)
    let reach = EdgeInsets(top: 56 + 10, leading: 67, bottom: 8, trailing: 67)
    let panel = CGSize(width: 240, height: 44)

    @Test func thePanelReachesTheBarsBesideThePictureButStaysOnScreen() {
        let left = StreamDiagnosticsOverlay.clamped(
            CGSize(width: -500, height: -500), room: room, panel: panel, reach: reach
        )
        #expect(left == CGSize(width: -67, height: -66))
        // 8 points from the screen's left and top edges
        #expect(16 + 59 + left.width == 8)
        #expect(92 + left.height == 26)
        let right = StreamDiagnosticsOverlay.clamped(
            CGSize(width: 2000, height: 2000), room: room, panel: panel, reach: reach
        )
        // The panel's far edges stop 8 points inside the screen's right and bottom edges
        let screen = CGSize(width: 852, height: 393)
        #expect(16 + 59 + right.width + panel.width == screen.width - 8)
        #expect(92 + right.height + panel.height == screen.height - 8)
    }

    @Test func anOffsetInsideTheReachIsKept() {
        let offset = CGSize(width: -30, height: 100)
        #expect(StreamDiagnosticsOverlay.clamped(offset, room: room, panel: panel, reach: reach) == offset)
    }

    @Test func aPanelLargerThanTheScreenStaysWhereItStarts() {
        let huge = CGSize(width: 2000, height: 2000)
        let held = StreamDiagnosticsOverlay.clamped(
            CGSize(width: -40, height: 300), room: room, panel: huge, reach: reach
        )
        #expect(held == .zero)
    }
}
