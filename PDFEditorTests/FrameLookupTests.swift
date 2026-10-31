import CoreGraphics
@testable import PDFEditor
import XCTest

final class FrameLookupTests: XCTestCase {
    func testIntersectingFramesMatchesLinearFilteringForVariableHeightDocuments() {
        let frames = makeFrames(count: 4_000)
        let lastY = frames.last?.rect.maxY ?? 0
        var regions = boundaryRegions(frames: frames, lastY: lastY)
        regions.append(contentsOf: sampledRegions())

        for region in regions {
            let expected = frames.filter { $0.rect.intersects(region) }.map(\.index)
            let actual = PageLayout.intersectingFrames(frames, region: region).map(\.index)
            XCTAssertEqual(actual, expected, "region: \(region)")
        }
    }

    func testFrameIndexMatchesLinearLookupAtPagesGapsAndDocumentBoundaries() {
        let frames = makeFrames(count: 4_000)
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

    private func boundaryRegions(frames: [PageFrame], lastY: CGFloat) -> [CGRect] {
        let page20 = frames[20].rect
        let page40 = frames[40].rect
        return [
            CGRect.null,
            CGRect.zero,
            CGRect(x: 0, y: -1_000, width: 500, height: 100),
            CGRect(x: 0, y: lastY + 100, width: 500, height: 100),
            CGRect(x: 0, y: 0, width: 10_000, height: lastY + 100),
            CGRect(x: 100, y: page20.maxY, width: 100, height: 0),
            CGRect(x: 100, y: page20.minY, width: 100, height: -20),
            CGRect(x: 500, y: page20.minY, width: -100, height: 20),
            CGRect(x: 10.125, y: page40.minY - 0.5, width: 175.75, height: 1.25),
            CGRect(x: 0, y: page40.maxY, width: 1_000, height: 0.001),
            CGRect(x: 0, y: page40.maxY - 0.001, width: 1_000, height: 0.001),
        ]
    }

    private func sampledRegions() -> [CGRect] {
        var regions: [CGRect] = []
        regions.reserveCapacity(300)
        for index in 0 ..< 300 {
            let x = CGFloat((index * 29) % 500) - 20.25
            let y = CGFloat(index) * 137.125 - 50
            let width = CGFloat((index * 43) % 700) + 0.5
            let height = CGFloat((index * 71) % 600) / 7
            regions.append(CGRect(x: x, y: y, width: width, height: height))
        }
        return regions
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
