@testable import PDFEditor
import XCTest

final class TileLevelsTests: XCTestCase {
    private let one = TileLevel(zoomMillis: 1000, scaleTag: 200)
    private let two = TileLevel(zoomMillis: 2000, scaleTag: 200)
    private let three = TileLevel(zoomMillis: 3000, scaleTag: 200)

    func testSharpLevelBecomesBackdrop() {
        var levels = TileLevels()
        levels.move(to: one, currentIsSharp: false)
        levels.move(to: two, currentIsSharp: true)
        XCTAssertEqual(levels.current, two)
        XCTAssertEqual(levels.backdrop, one)
        XCTAssertEqual(levels.kept, [one, two])
    }

    func testUnfinishedLevelDoesNotReplaceBackdrop() {
        var levels = TileLevels()
        levels.move(to: one, currentIsSharp: false)
        levels.move(to: two, currentIsSharp: true)
        levels.move(to: three, currentIsSharp: false)
        XCTAssertEqual(levels.current, three)
        XCTAssertEqual(levels.backdrop, one)
        XCTAssertEqual(levels.kept, [one, three])
    }

    func testReturningToBackdropLevelClearsBackdrop() {
        var levels = TileLevels()
        levels.move(to: one, currentIsSharp: false)
        levels.move(to: two, currentIsSharp: true)
        levels.move(to: one, currentIsSharp: false)
        XCTAssertEqual(levels.current, one)
        XCTAssertNil(levels.backdrop)
    }
}
