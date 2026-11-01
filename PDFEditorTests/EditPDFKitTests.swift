@testable import PDFEditor
import PDFKit
import XCTest

final class EditPDFKitTests: XCTestCase {
    private func document(_ texts: [String], orphan: Bool = false) -> PDFDocument {
        var objects = ["<< /Type /Catalog /Pages 2 0 R >>", "", "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"]
        var kids: [String] = []
        for text in texts {
            let content = "BT /F1 24 Tf 72 700 Td (\(text)) Tj ET"
            kids.append("\(objects.count + 1) 0 R")
            objects
                .append(
                    "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 3 0 R >> >> /Contents \(objects.count + 2) 0 R >>"
                )
            objects.append("<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream")
        }
        objects[1] = "<< /Type /Pages /Kids [\(kids.joined(separator: " "))] /Count \(texts.count) >>"
        if orphan { objects.append("<< /Length 6 >>\nstream\nORPHAN\nendstream") }
        return PDFDocument(data: EditFixture.pdf(objects))!
    }

    private func contains(_ data: Data, _ text: String) -> Bool {
        data.range(of: Data(text.utf8)) != nil
    }

    func testAnnotationOnlyChangesKeepStreamBytesAndOrphans() throws {
        let pdf = document(["KEPT"], orphan: true)
        pdf.page(at: 0)?.addAnnotation(PDFAnnotation(
            bounds: CGRect(x: 1, y: 1, width: 5, height: 5),
            forType: .square,
            withProperties: nil
        ))

        let data = try XCTUnwrap(pdf.dataRepresentation())

        XCTAssertTrue(contains(data, "BT /F1 24 Tf 72 700 Td (KEPT) Tj ET"))
        XCTAssertTrue(contains(data, "ORPHAN"))
    }

    func testPageReplacementRegeneratesEveryPageAndDropsRemovedContent() throws {
        let pdf = document(["FIRST", "SECRET"], orphan: true)
        let fresh = try XCTUnwrap(document(["CLEAN"]).page(at: 0))
        pdf.removePage(at: 1)
        pdf.insert(fresh, at: 1)

        let data = try XCTUnwrap(pdf.dataRepresentation())

        XCTAssertFalse(contains(data, "BT /F1 24 Tf 72 700 Td (FIRST) Tj ET"))
        XCTAssertFalse(contains(data, "ORPHAN"))
        XCTAssertFalse(try EditFixture.decodedStreams(data).contains("SECRET"))
        let reloaded = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(reloaded.page(at: 0)?.string, "FIRST")
        XCTAssertEqual(reloaded.page(at: 1)?.string, "CLEAN")
        XCTAssertFalse(reloaded.string?.contains("SECRET") ?? true)
    }

    func testPageDataIsOnePageWithAnnotationsKeptSeparate() throws {
        let pdf = document(["ONE", "TWO"])
        let page = try XCTUnwrap(pdf.page(at: 1))
        page.addAnnotation(PDFAnnotation(bounds: CGRect(x: 1, y: 1, width: 5, height: 5), forType: .square, withProperties: nil))

        let content = try PageContent(data: XCTUnwrap(page.dataRepresentation))

        XCTAssertEqual(content.reader.pages.count, 1)
        XCTAssertEqual(content.glyphs.map(\.text).joined(), "TWO")
        XCTAssertNotNil(content.page["Annots"])
        XCTAssertTrue(content.paints.isEmpty)
    }

    func testSerializerWritesNewGoToLinksWithoutPageReference() throws {
        let pdf = document(["ONE", "TWO"])
        let link = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 50, height: 20), forType: .link, withProperties: nil)
        link.action = try PDFActionGoTo(destination: PDFDestination(page: XCTUnwrap(pdf.page(at: 1)), at: CGPoint(x: 30, y: 40)))
        try XCTUnwrap(pdf.page(at: 0)).addAnnotation(link)

        let reloaded = try XCTUnwrap(PDFDocument(data: XCTUnwrap(pdf.dataRepresentation())))
        XCTAssertNil((reloaded.page(at: 0)?.annotations.first?.action as? PDFActionGoTo)?.destination.page)

        pdf.insert(PDFPage(), at: 2)
        pdf.removePage(at: 2)
        let regenerated = try XCTUnwrap(PDFDocument(data: XCTUnwrap(pdf.dataRepresentation())))
        let target = try XCTUnwrap((regenerated.page(at: 0)?.annotations.first?.action as? PDFActionGoTo)?.destination.page)
        XCTAssertEqual(regenerated.index(for: target), 1)
    }
}
