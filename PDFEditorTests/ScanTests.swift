import AppKit
import CoreText
@testable import PDFEditor
import PDFKit
import XCTest

@MainActor
enum ScanFixtures {
    static func pdf(_ size: CGSize, rotation: Int = 0, draw: (CGContext) -> Void = { _ in }) -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        draw(context)
        context.endPDFPage()
        context.closePDF()
        guard rotation != 0, let document = PDFDocument(data: data as Data) else { return data as Data }
        document.page(at: 0)?.rotation = rotation
        return document.dataRepresentation()!
    }

    static func image(_ width: Int, _ height: Int, gray: CGFloat = 1, draw: (CGContext) -> Void = { _ in }) -> CGImage {
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        )!
        context.setFillColor(gray: gray, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        draw(context)
        return context.makeImage()!
    }

    static func text(_ string: String, size: CGFloat, at point: CGPoint, in context: CGContext) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: string,
            attributes: [.font: NSFont.boldSystemFont(ofSize: size)]
        ))
        context.textPosition = point
        CTLineDraw(line, context)
    }

    static func editor(_ data: Data) -> DocumentEditor {
        let undo = UndoManager()
        undo.groupsByEvent = false
        return DocumentEditor(document: PDFDocument(data: data)!, undoManager: undo)
    }

    static func finish(_ session: ScanSession) async throws {
        for _ in 0 ..< 2400 where session.job != nil {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertNil(session.job)
    }

    static func gray(_ image: CGImage, at point: CGPoint) -> UInt8 {
        let context = CGContext(
            data: nil,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: image.width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        )!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        return bytes[(image.height - 1 - Int(point.y)) * image.width + Int(point.x)]
    }

    static func assertRect(_ rect: CGRect, _ expected: CGRect, accuracy: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(rect.minX, expected.minX, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(rect.minY, expected.minY, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(rect.width, expected.width, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(rect.height, expected.height, accuracy: accuracy, file: file, line: line)
    }
}

@MainActor
final class ScanOCRTests: XCTestCase {
    private typealias F = ScanFixtures

    func testTextLayerMakesWordsSearchableAndSelectableWhereTheyWereRecognized() throws {
        let size = CGSize(width: 612, height: 792)
        let boxes = [
            ("Hello", CGRect(x: 72, y: 700, width: 60, height: 14)),
            ("brave", CGRect(x: 140, y: 700, width: 55, height: 14)),
            ("world", CGRect(x: 203, y: 700, width: 58, height: 14)),
            ("Second", CGRect(x: 72, y: 680, width: 70, height: 14)),
            ("line.", CGRect(x: 150, y: 680, width: 40, height: 14))
        ]
        let words = boxes.map { RecognizedWord(
            text: $0.0,
            box: CGRect(
                x: $0.1.minX / size.width,
                y: $0.1.minY / size.height,
                width: $0.1.width / size.width,
                height: $0.1.height / size.height
            )
        ) }
        let source = try XCTUnwrap(PageRaster.open(F.pdf(size)))

        let data = try XCTUnwrap(TextLayer.write(words, on: source))

        let page = try XCTUnwrap(PDFDocument(data: data)?.page(at: 0))
        let text = try XCTUnwrap(page.string)
        XCTAssertEqual(text, "Hello brave world\nSecond line.")
        for (word, box) in boxes {
            let selection = try XCTUnwrap(page.selection(for: (text as NSString).range(of: word)))
            F.assertRect(selection.bounds(for: page), box, accuracy: 0.5)
        }
        let raster = try XCTUnwrap(PageRaster.render(XCTUnwrap(PageRaster.open(data)), dpi: 72))
        XCTAssertEqual(F.gray(raster, at: CGPoint(x: 100, y: 706)), 255)
    }

    func testPageRanges() {
        XCTAssertEqual(PageRange.all.pages(count: 3, current: 1, from: 1, to: 1), [0, 1, 2])
        XCTAssertEqual(PageRange.current.pages(count: 3, current: 1, from: 1, to: 1), [1])
        XCTAssertEqual(PageRange.custom.pages(count: 5, current: 0, from: 2, to: 4), [1, 2, 3])
        XCTAssertEqual(PageRange.custom.pages(count: 5, current: 0, from: 4, to: 9), [3, 4])
        XCTAssertEqual(PageRange.custom.pages(count: 5, current: 0, from: 4, to: 2), [])
    }
}

@MainActor
final class ScanPageToolsTests: XCTestCase {
    private typealias F = ScanFixtures

    private func spread() -> Data {
        F.pdf(CGSize(width: 800, height: 600)) { context in
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(CGRect(x: 60, y: 100, width: 280, height: 400))
            context.fill(CGRect(x: 470, y: 100, width: 280, height: 400))
        }
    }

    func testDetectsContentAndBookFold() throws {
        let page = try XCTUnwrap(PageRaster.open(spread()))
        let content = try XCTUnwrap(ContentDetector.contentRect(of: page))
        F.assertRect(content, CGRect(x: 60, y: 100, width: 690, height: 400).insetBy(dx: -12, dy: -12), accuracy: 2.5)
        let cut = try XCTUnwrap(ContentDetector.splitCut(of: page))
        XCTAssertGreaterThan(cut, 340)
        XCTAssertLessThan(cut, 470)
        XCTAssertNil(try ContentDetector.splitCut(of: XCTUnwrap(PageRaster.open(F.pdf(CGSize(width: 600, height: 800))))))
        XCTAssertNil(try ContentDetector.contentRect(of: XCTUnwrap(PageRaster.open(F.pdf(CGSize(width: 600, height: 800))))))
    }

    func testSplitFollowsRotation() throws {
        let page = try XCTUnwrap(PageRaster.open(F.pdf(CGSize(width: 600, height: 800), rotation: 90)))
        let halves = PageEdits.split(page, at: 300).compactMap { PDFDocument(data: $0)?.page(at: 0) }
        XCTAssertEqual(
            halves.map { $0.bounds(for: .mediaBox) },
            [CGRect(x: 0, y: 0, width: 600, height: 300), CGRect(x: 0, y: 300, width: 600, height: 500)]
        )
    }

    private func hit(_ page: PDFPage, _ point: CGPoint, clicks: Int = 1) -> PageHit {
        let event = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: clicks,
            pressure: 1
        )!
        return PageHit(page: page, index: 0, point: point, zoom: 1, event: event)
    }
}
