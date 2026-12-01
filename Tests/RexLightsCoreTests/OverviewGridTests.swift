import CoreGraphics
import Testing
@testable import RexLightsCore

@Suite("Overview grid")
struct OverviewGridTests {
    // A 1536 × 960 screen, less margins and the header.
    private let width: CGFloat = 1424, height: CGFloat = 810

    @Test func oneOrTwoTilesAreBig() {
        #expect(OverviewGrid.layout(count: 1, width: width, height: height) == .init(columns: 1, tileWidth: 720, fits: true))
        let two = OverviewGrid.layout(count: 2, width: width, height: height)
        #expect(two.columns == 2)
        #expect(two.fits)
    }

    @Test func picksTheColumnsThatMakeTheBiggestTilesOnOneScreen() {
        for count in [3, 7, 9, 12] {
            let grid = OverviewGrid.layout(count: count, width: width, height: height)
            #expect(grid.fits, "\(count) tiles")
            #expect(fits(count, columns: grid.columns, tile: grid.tileWidth))
            // No other column count fits bigger tiles.
            for columns in 1...count where columns != grid.columns {
                #expect(!fits(count, columns: columns, tile: grid.tileWidth + 1), "\(count) tiles in \(columns) columns")
            }
        }
        // Seven tiles: three columns of three rows beat four columns of two.
        #expect(OverviewGrid.layout(count: 7, width: width, height: height).columns == 3)
    }

    private func fits(_ count: Int, columns: Int, tile: CGFloat) -> Bool {
        let rows = (count + columns - 1) / columns
        let w = CGFloat(columns) * tile + OverviewGrid.gap * CGFloat(columns - 1)
        let h = CGFloat(rows) * OverviewGrid.tileHeight(width: tile) + OverviewGrid.gap * CGFloat(rows - 1)
        return w <= width && h <= height && tile <= OverviewGrid.maxWidth
    }

    @Test func tooManyScrollAtTheSmallestSize() {
        let grid = OverviewGrid.layout(count: 60, width: width, height: height)
        #expect(!grid.fits)
        #expect(grid.tileWidth >= OverviewGrid.minWidth)
        #expect(grid.columns == 5)
    }

    @Test func columnsForTheArrowKeys() {
        #expect(OverviewGrid.columns(count: 7, columns: 3) == [[0, 3, 6], [1, 4], [2, 5]])
    }
}
