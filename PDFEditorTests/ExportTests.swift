import AppKit
import ImageIO
@testable import PDFEditor
import PDFKit
import XCTest

@MainActor
final class ExportTests: XCTestCase {
    func testTextExportWritesPagesJoinedByBlankLinesInUTF8() throws {
        let url = try temp("out.txt")
        try Exporter.write(makePDF(pages: ["alpha", "beta"]), as: .text, to: url)

        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertEqual(text, "alpha\r\n\r\nbeta\r\n\r\n")
    }

    func testRichTextFormatsCarryEveryPage() throws {
        let data = makePDF(pages: ["alpha", "beta"])
        for (format, type) in [(ExportFormat.rtf, NSAttributedString.DocumentType.rtf), (.html, .html), (.word, .officeOpenXML)] {
            let url = try temp("out.\(format.rawValue)")
            try Exporter.write(data, as: format, to: url)

            let text = try NSAttributedString(url: url, options: [.documentType: type], documentAttributes: nil).string
            XCTAssertTrue(text.contains("alpha") && text.contains("beta"), "\(format): \(text)")
            if format == .word {
                XCTAssertEqual(try Array(Data(contentsOf: url).prefix(2)), Array("PK".utf8))
            }
        }
    }

    func testTextExportRefusesDocumentWithoutText() throws {
        XCTAssertThrowsError(try Exporter.write(makePDF(pages: [""]), as: .text, to: temp("blank.txt")))
    }

    func testImageExportRendersAt300DPIWithAnnotations() throws {
        let document = try XCTUnwrap(PDFDocument(data: makePDF(pages: [""], size: CGSize(width: 100, height: 200))))
        let square = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 50, height: 50), forType: .square, withProperties: nil)
        square.color = .red
        square.interiorColor = .red
        try XCTUnwrap(document.page(at: 0)).addAnnotation(square)
        let data = try XCTUnwrap(document.dataRepresentation())

        for format in [ExportFormat.png, .jpg] {
            let url = try temp("page.\(format.rawValue)")
            try Exporter.write(data, as: format, to: url)

            let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            XCTAssertEqual(CGImageSourceGetType(source) as String?, format.type.identifier)
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(image.width, 417)
            XCTAssertEqual(image.height, 834)
            let inside = try rgb(of: image, at: CGPoint(x: 125, y: 834 - 125))
            XCTAssertGreaterThan(inside.red, 200)
            XCTAssertLessThan(inside.green, 60)
            let outside = try rgb(of: image, at: CGPoint(x: 300, y: 100))
            XCTAssertGreaterThan(outside.green, 240)
        }
    }

    func testRotatedPageImageSwapsAxes() throws {
        let document = try XCTUnwrap(PDFDocument(data: makePDF(pages: [""], size: CGSize(width: 100, height: 200))))
        try XCTUnwrap(document.page(at: 0)).rotation = 90

        let size = try Exporter.pixelSize(of: XCTUnwrap(document.page(at: 0)))
        XCTAssertEqual(size.width, 834)
        XCTAssertEqual(size.height, 417)
    }

    func testMultiPageImageExportWritesFolderOfNumberedPages() throws {
        let url = try temp("pages")
        try Exporter.write(makePDF(pages: ["one", "two"]), as: .png, to: url)

        let files = try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
        XCTAssertEqual(files, ["page 1.png", "page 2.png"])
    }

    func testFlattenBurnsAnnotationsButKeepsLinksAndNotes() throws {
        let document = try XCTUnwrap(PDFDocument(data: makeLinkedPDF()))
        let page = try XCTUnwrap(document.page(at: 0))
        let square = PDFAnnotation(bounds: CGRect(x: 150, y: 150, width: 50, height: 50), forType: .square, withProperties: nil)
        square.color = .red
        square.interiorColor = .red
        page.addAnnotation(square)
        let highlight = PDFAnnotation(bounds: CGRect(x: 30, y: 110, width: 60, height: 30), forType: .highlight, withProperties: nil)
        highlight.contents = "comment"
        page.addAnnotation(highlight)
        let note = PDFAnnotation(bounds: CGRect(x: 250, y: 250, width: 20, height: 20), forType: .text, withProperties: nil)
        note.contents = "note"
        page.addAnnotation(note)
        let field = PDFAnnotation(bounds: CGRect(x: 30, y: 30, width: 150, height: 30), forType: .widget, withProperties: nil)
        field.widgetFieldType = .text
        field.fieldName = "name"
        field.widgetStringValue = "FIELDVALUE"
        page.addAnnotation(field)

        let flat = try XCTUnwrap(Flattener.flatten(XCTUnwrap(document.dataRepresentation())))

        let jump = try XCTUnwrap(flat.page(at: 0)?.annotations.first { $0.action is PDFActionGoTo }?.action as? PDFActionGoTo)
        XCTAssertEqual(try flat.index(for: XCTUnwrap(jump.destination.page)), 1)
        let output = try XCTUnwrap(flat.dataRepresentation().flatMap(PDFDocument.init(data:)))
        let first = try XCTUnwrap(output.page(at: 0))
        XCTAssertEqual(first.annotations.compactMap(\.type).sorted(), ["Link", "Link", "Text", "Text"])
        XCTAssertEqual(Set(first.annotations.compactMap(\.contents)), ["note", "comment"])
        XCTAssertEqual(first.annotations.compactMap { ($0.action as? PDFActionURL)?.url }, [URL(string: "https://example.com")])
        XCTAssertTrue(first.string?.contains("FIELDVALUE") == true)
        first.displaysAnnotations = false
        let pixel = try rgb(of: render(first), at: CGPoint(x: 175, y: 300 - 175))
        XCTAssertGreaterThan(pixel.red, 200)
        XCTAssertLessThan(pixel.green, 60)
    }

    func testReduceDownsamplesImagesToTargetDPI() throws {
        let data = makeImagePDF()

        let low = try XCTUnwrap(FileSizeReducer.reduce(data, to: .low))
        let medium = try XCTUnwrap(FileSizeReducer.reduce(data, to: .medium))

        XCTAssertLessThan(low.count, medium.count)
        XCTAssertLessThan(medium.count, data.count)
        XCTAssertEqual(imageWidths(in: data), [100, 2000])
        XCTAssertEqual(imageWidths(in: low), [100, 200])
        XCTAssertEqual(try XCTUnwrap(imageWidths(in: medium).last), 417, accuracy: 1)
    }

    func testReduceKeepsNothingWhenNotSmaller() throws {
        let data = try XCTUnwrap(PDFDocument(data: makePDF(pages: ["alpha"]))?.dataRepresentation())

        XCTAssertNil(FileSizeReducer.reduce(data, to: .lossless))
    }

    func testReduceQualityDefaultsToMediumAndRemembersDPI() {
        let defaults = UserDefaults.standard
        let stored = defaults.object(forKey: ReduceQuality.key)
        defer { defaults.set(stored, forKey: ReduceQuality.key) }

        defaults.removeObject(forKey: ReduceQuality.key)
        XCTAssertEqual(ReduceQuality.saved, .medium)
        XCTAssertEqual(ReduceQuality.medium.dpi, 150)
        defaults.set(72, forKey: ReduceQuality.key)
        XCTAssertEqual(ReduceQuality.saved, .low)
        defaults.set(0, forKey: ReduceQuality.key)
        XCTAssertEqual(ReduceQuality.saved, .lossless)
    }

    func testSetPasswordEncryptsDocument() throws {
        let locked = try XCTUnwrap(Exporter.encrypted(makePDF(pages: ["alpha", "beta"]), password: "secret"))

        let document = try XCTUnwrap(PDFDocument(data: locked))
        XCTAssertTrue(document.isEncrypted)
        XCTAssertTrue(document.isLocked)
        XCTAssertFalse(document.unlock(withPassword: "wrong"))
        XCTAssertTrue(document.unlock(withPassword: "secret"))
        XCTAssertEqual(document.pageCount, 2)
    }

    func testMergeConcatenatesPagesInOrder() throws {
        let first = try XCTUnwrap(PDFDocument(data: makePDF(pages: ["a1", "a2"])))
        let second = try XCTUnwrap(PDFDocument(data: makePDF(pages: ["b1", "b2", "b3"])))

        let merged = try XCTUnwrap(PDFDocument(data: XCTUnwrap(Exporter.merged([first, second]))))

        XCTAssertEqual(merged.pageCount, 5)
        XCTAssertEqual((0 ..< 5).map { merged.page(at: $0)?.string }, ["a1", "a2", "b1", "b2", "b3"])
        XCTAssertEqual(Exporter.mergedName("Report"), "Report (Merged).pdf")
    }

    func testAnnotationSummaryFormats() throws {
        let document = try XCTUnwrap(PDFDocument(data: makePDF(
            pages: ["hello brave world", "next"],
            size: CGSize(width: 400, height: 300)
        )))
        let page = try XCTUnwrap(document.page(at: 0))
        let word = try XCTUnwrap(try page.selection(for: (XCTUnwrap(page.string) as NSString).range(of: "brave"))).bounds(for: page)
        let highlight = PDFAnnotation(bounds: word, forType: .highlight, withProperties: nil)
        highlight.quadrilateralPoints = [
            CGPoint(x: 0, y: word.height), CGPoint(x: word.width, y: word.height), CGPoint(x: 0, y: 0), CGPoint(x: word.width, y: 0)
        ].map { NSValue(point: $0) }
        highlight.contents = "a <comment>"
        page.addAnnotation(highlight)
        let note = PDFAnnotation(bounds: CGRect(x: 300, y: 250, width: 20, height: 20), forType: .text, withProperties: nil)
        note.contents = "remember"
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let stamp = date.formatted(date: .abbreviated, time: .shortened)
        for annotation in [highlight, note] {
            annotation.userName = "Ann"
            annotation.modificationDate = date
        }
        try XCTUnwrap(document.page(at: 1)).addAnnotation(note)
        page.addAnnotation(PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 20, height: 20), forType: .square, withProperties: nil))
        let outline = PDFOutline()
        let chapter = PDFOutline()
        chapter.label = "Chapter"
        chapter.destination = try PDFDestination(page: XCTUnwrap(document.page(at: 1)), at: .zero)
        outline.insertChild(chapter, at: 0)
        document.outlineRoot = outline

        let summary = try XCTUnwrap(AnnotationSummary(document: document, name: "Doc"))

        XCTAssertEqual(summary.groups.map(\.title), [nil, "Chapter"])
        XCTAssertEqual(summary.render(.text), """
        Annotation Summary of Doc.

        brave
        a <comment>
        page 1 · Ann, \(stamp)

        Chapter

        remember
        page 2 · Ann, \(stamp)

        """)
        let markdown = summary.render(.markdown)
        XCTAssertTrue(markdown.hasPrefix("# Annotation Summary of Doc.\n"))
        XCTAssertTrue(markdown.contains("\n## Chapter\n"))
        XCTAssertTrue(markdown.contains("\n> brave\n"))
        XCTAssertTrue(markdown.contains(" *page 2 · Ann, \(stamp)* "))
        let html = summary.render(.html)
        XCTAssertTrue(html.contains("<h1>Annotation Summary of Doc.</h1>"))
        XCTAssertTrue(html.contains("<span class=\"highlight\">brave</span>"))
        XCTAssertTrue(html.contains("a &lt;comment&gt;"))
        XCTAssertTrue(html.contains("<h2>Chapter</h2>"))

        XCTAssertNil(try AnnotationSummary(document: XCTUnwrap(PDFDocument(data: makePDF(pages: ["plain"]))), name: "Empty"))
    }

    func testPrintLayoutScalesToFitAndAutoRotates() {
        let fit = PrintLayout(page: CGSize(width: 200, height: 100), area: CGRect(x: 0, y: 0, width: 100, height: 200), scale: nil)
        XCTAssertTrue(fit.rotated)
        XCTAssertEqual(fit.scale, 1)
        assertEqual(CGPoint.zero.applying(fit.transform), CGPoint(x: 0, y: 200))
        assertEqual(CGPoint(x: 200, y: 100).applying(fit.transform), CGPoint(x: 100, y: 0))

        let custom = PrintLayout(page: CGSize(width: 100, height: 100), area: CGRect(x: 0, y: 0, width: 200, height: 200), scale: 0.5)
        XCTAssertFalse(custom.rotated)
        assertEqual(CGPoint.zero.applying(custom.transform), CGPoint(x: 75, y: 75))
    }

    func testPrintOperationPrintsEveryPage() throws {
        let document = try XCTUnwrap(PDFDocument(data: makePDF(pages: ["alpha", "beta"])))
        let url = try temp("printed.pdf")
        let operation = try XCTUnwrap(PrintSettings.operation(for: document, name: "Doc"))
        operation.printInfo.jobDisposition = .save
        operation.printInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false

        XCTAssertTrue(operation.run())

        let printed = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertEqual(printed.pageCount, 2)
        XCTAssertEqual(printed.page(at: 1)?.string, "beta")
    }

    private func assertEqual(_ point: CGPoint, _ expected: CGPoint, line: UInt = #line) {
        XCTAssertEqual(point.x, expected.x, accuracy: 0.001, line: line)
        XCTAssertEqual(point.y, expected.y, accuracy: 0.001, line: line)
    }

    private func temp(_ name: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "export-\(name)-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent(name)
    }

    private func makePDF(pages: [String], size: CGSize = CGSize(width: 240, height: 240)) -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        for text in pages {
            context.beginPDFPage(nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: text,
                attributes: [.font: NSFont(name: "Helvetica", size: 18)!]
            ))
            context.textPosition = CGPoint(x: 20, y: 120)
            CTLineDraw(line, context)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    private func makeLinkedPDF() -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 300, height: 300)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        context.setDestination("target" as CFString, for: CGRect(x: 10, y: 250, width: 80, height: 20))
        context.setURL(URL(string: "https://example.com")! as CFURL, for: CGRect(x: 10, y: 200, width: 80, height: 20))
        context.endPDFPage()
        context.beginPDFPage(nil)
        context.addDestination("target" as CFString, at: CGPoint(x: 0, y: 300))
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    private func makeImagePDF() -> Data {
        func image(_ side: Int) -> CGImage {
            let context = CGContext(
                data: nil,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )!
            for index in 0 ..< 200 {
                context.setFillColor(CGColor(
                    red: CGFloat(index % 7) / 7,
                    green: CGFloat(index % 5) / 5,
                    blue: CGFloat(index % 3) / 3,
                    alpha: 1
                ))
                context.fillEllipse(in: CGRect(x: (index * 37) % side, y: (index * 53) % side, width: side / 5, height: side / 7))
            }
            return context.makeImage()!
        }
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 600, height: 600)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        context.draw(image(2000), in: CGRect(x: 0, y: 0, width: 200, height: 200))
        context.draw(image(100), in: CGRect(x: 300, y: 300, width: 200, height: 200))
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    private func imageWidths(in data: Data) -> [Int] {
        guard let document = CGDataProvider(data: data as CFData).flatMap(CGPDFDocument.init),
              let page = document.page(at: 1)?.dictionary else { return [] }
        var widths: [Int] = []
        func visit(_ resources: CGPDFDictionaryRef) {
            var objects: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects else { return }
            CGPDFDictionaryApplyBlock(objects, { _, object, _ in
                var stream: CGPDFStreamRef?
                guard CGPDFObjectGetValue(object, .stream, &stream), let stream,
                      let info = CGPDFStreamGetDictionary(stream) else { return true }
                var width = 0
                var nested: CGPDFDictionaryRef?
                if CGPDFDictionaryGetInteger(info, "Width", &width) {
                    widths.append(width)
                } else if CGPDFDictionaryGetDictionary(info, "Resources", &nested), let nested {
                    visit(nested)
                }
                return true
            }, nil)
        }
        var resources: CGPDFDictionaryRef?
        withExtendedLifetime(document) {
            if CGPDFDictionaryGetDictionary(page, "Resources", &resources), let resources { visit(resources) }
        }
        return widths.sorted()
    }

    private func render(_ page: PDFPage) throws -> CGImage {
        let size = page.displaySize
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: Int(size.width),
            height: Int(size.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(.white)
        context.fill(CGRect(origin: .zero, size: size))
        page.draw(with: .cropBox, to: context)
        return try XCTUnwrap(context.makeImage())
    }

    private func rgb(of image: CGImage, at point: CGPoint) throws -> (red: Int, green: Int, blue: Int) {
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        let offset = Int(point.y) * image.width * 4 + Int(point.x) * 4
        return (Int(bytes[offset]), Int(bytes[offset + 1]), Int(bytes[offset + 2]))
    }
}
