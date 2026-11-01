import CoreGraphics
@testable import PDFEditor
import XCTest

final class FrameLookupTests: XCTestCase {
    func testFrameIndexMatchesLinearLookupAtPagesGapsAndDocumentBoundaries() {
        let frames = makeFrames(count: 4000)
        var probes: [CGFloat] = [-100, -0.001, 0, 16, 16.001]
        for index in stride(from: 0, to: frames.count, by: 97) {
            let frame = frames[index].rect
            probes.append(contentsOf: [frame.minY, frame.midY, frame.maxY, frame.maxY + 0.001])
        }
        probes.append(contentsOf: [(frames.last?.rect.maxY ?? 0) + 100, .infinity])

        for y in probes {
            let expected = frames.firstIndex { $0.rect.maxY >= y }
            XCTAssertEqual(PageLayout.frameIndex(containingY: y, frames: frames), expected, "y: \(y)")
        }
        XCTAssertNil(PageLayout.frameIndex(containingY: 10, frames: []))
    }

    private func makeFrames(count: Int) -> [PageFrame] {
        var frames: [PageFrame] = []
        frames.reserveCapacity(count)
        var y: CGFloat = 16
        for index in 0 ..< count {
            let width = CGFloat(300 + (index * 31) % 250) + 0.5
            let height = CGFloat(40 + (index * 37) % 180) + 0.25
            let rect = CGRect(x: CGFloat((index * 7) % 40), y: y, width: width, height: height)
            frames.append(PageFrame(index: index, rect: rect))
            y += height + CGFloat(8 + index % 5) + 0.5
        }
        return frames
    }
}
