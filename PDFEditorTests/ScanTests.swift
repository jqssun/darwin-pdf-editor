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

    static func scan(_ size: CGSize, image: CGImage) -> Data {
        pdf(size) { $0.draw(image, in: CGRect(origin: .zero, size: size)) }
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

    func testTextLayerFollowsPageRotation() throws {
        let source = try XCTUnwrap(PageRaster.open(F.pdf(CGSize(width: 612, height: 792), rotation: 90)))
        let display = CGRect(x: 100, y: 500, width: 120, height: 20)

        let data = try XCTUnwrap(TextLayer.write(
            [RecognizedWord(
                text: "Turned",
                box: CGRect(x: display.minX / 792, y: display.minY / 612, width: display.width / 792, height: display.height / 612)
            )],
            on: source
        ))

        let page = try XCTUnwrap(PDFDocument(data: data)?.page(at: 0))
        XCTAssertEqual(page.string, "Turned")
        let bounds = try XCTUnwrap(page.selection(for: NSRange(location: 0, length: 6))).bounds(for: page)
        F.assertRect(bounds, CGRect(x: 612 - display.maxY, y: display.minX, width: display.height, height: display.width), accuracy: 0.5)
    }

    func testRecognizeTextOnScanIsUndoableAndKeepsAnnotations() async throws {
        let image = F.image(1275, 417) { context in
            context.setFillColor(gray: 0, alpha: 1)
            F.text("HELLO SCANNED WORLD", size: 80, at: CGPoint(x: 80, y: 170), in: context)
        }
        let editor = F.editor(F.scan(CGSize(width: 612, height: 200), image: image))
        let original = try XCTUnwrap(editor.document.page(at: 0))
        let note = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 20, height: 20), forType: .square, withProperties: nil)
        original.addAnnotation(note)
        let session = ScanSession(editor: editor)
        let stored = UserDefaults.standard.object(forKey: ScanSession.languagesKey)
        defer { UserDefaults.standard.set(stored, forKey: ScanSession.languagesKey) }
        session.languages = ["en-US"]
        XCTAssertFalse(session.recognizer.hasText(original))

        session.run(.recognize, on: [0])
        try await F.finish(session)

        let page = try XCTUnwrap(editor.document.page(at: 0))
        XCTAssertFalse(page === original)
        XCTAssertTrue(try XCTUnwrap(page.string).uppercased().contains("SCANNED"))
        XCTAssertTrue(page.annotations.contains(note))
        XCTAssertEqual(page.bounds(for: .cropBox), original.bounds(for: .cropBox))
        editor.undoManager.undo()
        XCTAssertTrue(editor.document.page(at: 0) === original)
        XCTAssertTrue(original.annotations.contains(note))
    }

    func testRecognizeSkipsPagesThatAlreadyHaveText() async throws {
        let editor = F.editor(F.pdf(CGSize(width: 400, height: 200)) { F.text("digital", size: 24, at: CGPoint(x: 20, y: 100), in: $0) })
        let original = editor.document.page(at: 0)
        let session = ScanSession(editor: editor)

        session.run(.recognize, on: [0])
        try await F.finish(session)

        XCTAssertTrue(editor.document.page(at: 0) === original)
        XCTAssertNotNil(session.notice)
        XCTAssertFalse(editor.undoManager.canUndo)
    }

    func testCancellingStopsWithoutChangingTheDocument() async throws {
        let editor = F.editor(F.scan(CGSize(width: 612, height: 792), image: F.image(1275, 1650) { context in
            context.setFillColor(gray: 0, alpha: 1)
            F.text("CANCEL ME", size: 90, at: CGPoint(x: 100, y: 800), in: context)
        }))
        let original = editor.document.page(at: 0)
        let session = ScanSession(editor: editor)

        session.run(.recognize, on: [0])
        session.job?.cancel()
        try await F.finish(session)

        XCTAssertTrue(editor.document.page(at: 0) === original)
        XCTAssertFalse(editor.undoManager.canUndo)
    }

    func testVisionLanguagesAreListedPerLevel() {
        let accurate = TextRecognizer.languages(for: .accurate)
        let fast = TextRecognizer.languages(for: .fast)
        XCTAssertTrue(accurate.contains("en-US"))
        XCTAssertFalse(fast.isEmpty)
        XCTAssertTrue(Set(fast).isSubset(of: Set(accurate)))
        XCTAssertFalse(TextRecognizer.name(of: "fr-FR").isEmpty)
    }

    func testDominantImageGivesNativeResolution() throws {
        let full = try XCTUnwrap(PageRaster.open(F.scan(CGSize(width: 612, height: 792), image: F.image(1275, 1650))))
        let small = try XCTUnwrap(PageRaster.open(F.pdf(CGSize(width: 612, height: 792)) { $0.draw(
            F.image(100, 100),
            in: CGRect(x: 10, y: 10, width: 100, height: 100)
        ) }))

        XCTAssertEqual(try XCTUnwrap(PageImages.dominant(on: full)).dpi, 150, accuracy: 0.01)
        XCTAssertNil(PageImages.dominant(on: small))
        XCTAssertEqual(PageImages.all(on: small).first?.frame, CGRect(x: 10, y: 10, width: 100, height: 100))
    }

    func testRasterIsGrayAtRequestedResolution() throws {
        let page = try XCTUnwrap(PageRaster.open(F.pdf(CGSize(width: 72, height: 144), rotation: 90)))
        let image = try XCTUnwrap(PageRaster.render(page, dpi: 300))
        XCTAssertEqual(image.width, 600)
        XCTAssertEqual(image.height, 300)
        XCTAssertEqual(image.colorSpace?.model, .monochrome)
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

    func testSplitTurnsSpreadIntoTwoPagesWithUndo() async throws {
        let editor = F.editor(spread())
        let original = try XCTUnwrap(editor.document.page(at: 0))
        let right = PDFAnnotation(bounds: CGRect(x: 600, y: 300, width: 20, height: 20), forType: .square, withProperties: nil)
        original.addAnnotation(right)
        let session = ScanSession(editor: editor)
        session.splitter.cuts.set(400, for: original)

        session.run(.split, on: [0])
        try await F.finish(session)

        XCTAssertEqual(editor.document.pageCount, 2)
        let pages = try (0 ..< 2).map { try XCTUnwrap(editor.document.page(at: $0)) }
        XCTAssertEqual(pages[0].bounds(for: .mediaBox), CGRect(x: 0, y: 0, width: 400, height: 600))
        XCTAssertEqual(pages[1].bounds(for: .mediaBox), CGRect(x: 400, y: 0, width: 400, height: 600))
        XCTAssertTrue(pages[1].annotations.contains(right))
        editor.undoManager.undo()
        XCTAssertEqual(editor.document.pageCount, 1)
        XCTAssertTrue(editor.document.page(at: 0) === original)
        XCTAssertTrue(original.annotations.contains(right))
        editor.undoManager.redo()
        XCTAssertEqual(editor.document.pageCount, 2)
    }

    func testSplitFollowsRotation() throws {
        let page = try XCTUnwrap(PageRaster.open(F.pdf(CGSize(width: 600, height: 800), rotation: 90)))
        let halves = PageEdits.split(page, at: 300).compactMap { PDFDocument(data: $0)?.page(at: 0) }
        XCTAssertEqual(
            halves.map { $0.bounds(for: .mediaBox) },
            [CGRect(x: 0, y: 0, width: 600, height: 300), CGRect(x: 0, y: 300, width: 600, height: 500)]
        )
    }

    func testCropSetsCropBoxWithUndo() async throws {
        let editor = F.editor(spread())
        let page = try XCTUnwrap(editor.document.page(at: 0))
        let session = ScanSession(editor: editor)
        let frame = CGRect(x: 50, y: 90, width: 300, height: 420)
        session.content.set(frame, for: page)

        session.run(.crop, on: [0])
        try await F.finish(session)

        XCTAssertEqual(page.bounds(for: .cropBox), frame)
        editor.undoManager.undo()
        XCTAssertEqual(page.bounds(for: .cropBox), CGRect(x: 0, y: 0, width: 800, height: 600))
    }

    func testClearMarginsFillsOutsideContentOnScans() async throws {
        let image = F.image(612, 792, gray: 0.5) { context in
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(CGRect(x: 200, y: 300, width: 200, height: 200))
        }
        let editor = F.editor(F.scan(CGSize(width: 612, height: 792), image: image))
        let session = ScanSession(editor: editor)
        try session.content.set(CGRect(x: 190, y: 290, width: 220, height: 220), for: XCTUnwrap(editor.document.page(at: 0)))

        session.run(.margins, on: [0])
        try await F.finish(session)

        let raster = try XCTUnwrap(PageRaster.render(
            XCTUnwrap(PageRaster.open(XCTUnwrap(editor.document.page(at: 0)?.dataRepresentation))),
            dpi: 72
        ))
        XCTAssertGreaterThan(F.gray(raster, at: CGPoint(x: 50, y: 50)), 250)
        XCTAssertLessThan(F.gray(raster, at: CGPoint(x: 300, y: 400)), 5)
        XCTAssertEqual(F.gray(raster, at: CGPoint(x: 195, y: 400)), 127, accuracy: 3)
        XCTAssertTrue(editor.undoManager.canUndo)
    }

    func testClearMarginsRefusesPagesThatAreNotImages() async throws {
        let editor = F.editor(spread())
        let original = editor.document.page(at: 0)
        let session = ScanSession(editor: editor)

        session.run(.margins, on: [0])
        try await F.finish(session)

        XCTAssertTrue(editor.document.page(at: 0) === original)
        XCTAssertEqual(session.notice, ScanError.notImage.localizedDescription)
    }

    func testBlackAndWhiteEvensOutPaperAndKeepsInk() throws {
        let image = F.image(512, 256) { context in
            context.setFillColor(gray: 0.55, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
            context.setFillColor(gray: 0.1, alpha: 1)
            context.fill(CGRect(x: 100, y: 100, width: 40, height: 40))
            context.fill(CGRect(x: 356, y: 100, width: 40, height: 40))
        }

        let result = try XCTUnwrap(ScanFilter.apply(.blackAndWhite, to: image))

        XCTAssertEqual(result.colorSpace?.model, .monochrome)
        XCTAssertEqual(F.gray(result, at: CGPoint(x: 30, y: 30)), 255)
        XCTAssertEqual(F.gray(result, at: CGPoint(x: 480, y: 30)), 255)
        XCTAssertLessThan(F.gray(result, at: CGPoint(x: 120, y: 120)), 40)
        XCTAssertLessThan(F.gray(result, at: CGPoint(x: 376, y: 120)), 40)
    }

    func testColorScanKeepsColor() throws {
        let context = try XCTUnwrap(try CGContext(
            data: nil,
            width: 256,
            height: 256,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 0.8, green: 0.8, blue: 0.75, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
        context.setFillColor(red: 0.7, green: 0.1, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: 100, y: 100, width: 60, height: 60))

        let result = try XCTUnwrap(try ScanFilter.apply(.colorScan, to: XCTUnwrap(context.makeImage())))
        let pixels = try XCTUnwrap(try CGContext(
            data: nil,
            width: 256,
            height: 256,
            bitsPerComponent: 8,
            bytesPerRow: 1024,
            space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        pixels.draw(result, in: CGRect(x: 0, y: 0, width: 256, height: 256))
        let bytes = try XCTUnwrap(pixels.data?.assumingMemoryBound(to: UInt8.self))
        let paper = Array(UnsafeBufferPointer(start: bytes + (250 * 256 + 5) * 4, count: 3))
        let red = Array(UnsafeBufferPointer(start: bytes + (126 * 256 + 130) * 4, count: 3))

        XCTAssertTrue(paper.allSatisfy { $0 > 245 })
        XCTAssertGreaterThan(Int(red[0]), Int(red[1]) + 100)
    }

    func testEnhanceReplacesScanWithFilteredImageWithUndo() async throws {
        let editor = F.editor(F.scan(CGSize(width: 300, height: 300), image: F.image(300, 300, gray: 0.6)))
        let original = editor.document.page(at: 0)
        let session = ScanSession(editor: editor)
        session.filter = .blackAndWhite

        session.run(.enhance, on: [0])
        try await F.finish(session)

        let page = try XCTUnwrap(editor.document.page(at: 0))
        XCTAssertFalse(page === original)
        let raster = try XCTUnwrap(PageRaster.render(XCTUnwrap(PageRaster.open(XCTUnwrap(page.dataRepresentation))), dpi: 72))
        XCTAssertEqual(F.gray(raster, at: CGPoint(x: 150, y: 150)), 255)
        editor.undoManager.undo()
        XCTAssertTrue(editor.document.page(at: 0) === original)
    }

    func testDraggingCropFrameMovesItInsideThePage() throws {
        let editor = F.editor(spread())
        let page = try XCTUnwrap(editor.document.page(at: 0))
        let tool = ContentTool(.crop, rects: PageAnalysis {
            _ in nil
        } changed: {
            _ in
        })
        tool.rects.set(CGRect(x: 100, y: 100, width: 200, height: 200), for: page)

        tool.begin(hit(page, CGPoint(x: 150, y: 150)), editor: editor)
        tool.drag(hit(page, CGPoint(x: 900, y: 150)), editor: editor)
        tool.end(hit(page, CGPoint(x: 900, y: 150)), editor: editor)
        XCTAssertEqual(tool.rects.known(page), CGRect(x: 600, y: 100, width: 200, height: 200))

        tool.begin(hit(page, CGPoint(x: 600, y: 100)), editor: editor)
        tool.drag(hit(page, CGPoint(x: 550, y: 50)), editor: editor)
        XCTAssertEqual(tool.rects.known(page), CGRect(x: 550, y: 50, width: 250, height: 250))
    }

    func testDoubleClickTogglesManualSplit() throws {
        let editor = F.editor(F.pdf(CGSize(width: 600, height: 800)))
        let page = try XCTUnwrap(editor.document.page(at: 0))
        let tool = SplitTool(cuts: PageAnalysis {
            _ in nil
        } changed: {
            _ in
        })
        tool.cuts.set(nil, for: page)

        tool.begin(hit(page, CGPoint(x: 100, y: 100), clicks: 2), editor: editor)
        XCTAssertEqual(tool.cuts.known(page), 300)
        tool.begin(hit(page, CGPoint(x: 300, y: 100)), editor: editor)
        tool.drag(hit(page, CGPoint(x: 350, y: 100)), editor: editor)
        XCTAssertEqual(tool.cuts.known(page), 350)
        tool.begin(hit(page, CGPoint(x: 100, y: 100), clicks: 2), editor: editor)
        XCTAssertEqual(tool.cuts.known(page), .some(nil))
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
