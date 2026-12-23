@testable import ChiakiFeatures
import CoreGraphics
import Testing

/// The single console's card on a compact screen keeps the recently played caption in view, and tightens when
/// that brings the tiles into view too.
@Suite struct CompactShelfHeightTests {
    /// The gap and the caption under the card.
    private let caption: CGFloat = 16 + 18
    /// The height of a tile.
    private let tile: CGFloat = 72

    @Test func keepsTheFullCardWhenTheTilesFitUnderIt() {
        #expect(CompactConsoleShelfView.singleForm(in: 600, recent: true) == .full)
        #expect(CompactConsoleShelfView.singleForm(in: 230 + caption + tile, recent: true) == .full)
    }

    /// An iPhone 18 Pro Max in landscape, whose shelf is 314 points tall, shows the tiles under the tight card.
    @Test func tightensTheCardWhenThatBringsTheTilesIntoView() {
        #expect(CompactConsoleShelfView.singleForm(in: 314, recent: true) == .tight)
        #expect(CompactConsoleShelfView.singleForm(in: 194 + caption + tile, recent: true) == .tight)
    }

    /// An iPhone 18 Pro in landscape, whose shelf is 276 points tall, keeps the full card with the caption under
    /// it.
    @Test func keepsTheFullCardWhileTheCaptionShowsUnderIt() {
        #expect(CompactConsoleShelfView.singleForm(in: 276, recent: true) == .full)
        #expect(CompactConsoleShelfView.singleForm(in: 230 + caption, recent: true) == .full)
    }

    /// A shelf too short to show the caption under the full card, such as an iPhone SE's, tightens the card.
    @Test func tightensTheCardWhenTheFullCardWouldHideTheCaption() {
        #expect(CompactConsoleShelfView.singleForm(in: 229 + caption, recent: true) == .tight)
        #expect(CompactConsoleShelfView.singleForm(in: 240, recent: true) == .tight)
    }

    @Test func keepsTheFullCardWithoutARecentlyPlayedRowOrBeforeMeasuring() {
        #expect(CompactConsoleShelfView.singleForm(in: 240, recent: false) == .full)
        #expect(CompactConsoleShelfView.singleForm(in: 0, recent: true) == .full)
    }
}
