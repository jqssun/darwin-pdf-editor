import AppKit
@testable import PDFEditor
import PDFKit
import XCTest

@MainActor
final class EditLinkTests: XCTestCase {
    private func document(pages: Int) -> PDFDocument {
        let document = PDFDocument()
        for index in 0 ..< pages {
            let page = PDFDocument(data: EditFixture.text("page \(index + 1)", at: CGPoint(x: 72, y: 700)))!.page(at: 0)!
            document.insert(page, at: index)
        }
        return PDFDocument(data: document.dataRepresentation()!)!
    }

    private func destination(_ data: Data, link: Int) throws -> [String] {
        let reader = try PDFFileReader(data: data)
        let annots = reader.resolve(reader.pages[0]["Annots"]).array ?? []
        let action = reader.dict(reader.dict(annots[link])["A"])
        let target = reader.resolve(action["D"]).array ?? []
        return target.map { item in
            if case let .ref(num, _) = item { return reader.pageRefs.firstIndex(of: num).map { "page \($0)" } ?? "ref" }
            return item.name ?? item.number.map { PDFValue.format($0) } ?? "null"
        }
    }

    func testRepairRestoresGoToPageReferencesWrittenByPDFKit() throws {
        let pdf = document(pages: 3)
        let pointed = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 50, height: 20), forType: .link, withProperties: nil)
        pointed.action = try PDFActionGoTo(destination: PDFDestination(page: XCTUnwrap(pdf.page(at: 2)), at: CGPoint(x: 30, y: 40)))
        let fitted = PDFAnnotation(bounds: CGRect(x: 100, y: 10, width: 50, height: 20), forType: .link, withProperties: nil)
        fitted.action = try PDFActionGoTo(destination: PDFDestination(page: XCTUnwrap(pdf.page(at: 1)), at: LinkEditing.unspecified))
        try XCTUnwrap(pdf.page(at: 0)).addAnnotation(pointed)
        try XCTUnwrap(pdf.page(at: 0)).addAnnotation(fitted)
        let broken = try XCTUnwrap(pdf.dataRepresentation())
        XCTAssertNotNil(broken.range(of: Data("/#23233".utf8)))

        let data = LinkRepair.repaired(broken)

        XCTAssertEqual(try destination(data, link: 0), ["page 2", "XYZ", "30", "40", "0"])
        XCTAssertEqual(try destination(data, link: 1), ["page 1", "FitB"])
        let reloaded = try XCTUnwrap(PDFDocument(data: data))
        let target = try XCTUnwrap((reloaded.page(at: 0)?.annotations.first?.action as? PDFActionGoTo)?.destination.page)
        XCTAssertEqual(reloaded.index(for: target), 2)
        XCTAssertEqual(reloaded.page(at: 2)?.string, "page 3")
    }

    func testRepairLeavesCleanFilesAlone() throws {
        let data = try XCTUnwrap(document(pages: 1).dataRepresentation())
        XCTAssertEqual(LinkRepair.repaired(data), data)
    }

    func testSavingDocumentRepairsLinks() throws {
        let file = PDFFileDocument()
        let page = try XCTUnwrap(file.pdf.page(at: 0))
        let link = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 50, height: 20), forType: .link, withProperties: nil)
        link.action = PDFActionGoTo(destination: PDFDestination(page: page, at: CGPoint(x: 5, y: 6)))
        page.addAnnotation(link)

        XCTAssertEqual(try destination(file.snapshot(contentType: .pdf), link: 0), ["page 0", "XYZ", "5", "6", "0"])
    }

    func testRepairedLinksSurviveReopenAndResave() throws {
        let pdf = document(pages: 3)
        let link = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 50, height: 20), forType: .link, withProperties: nil)
        link.action = try PDFActionGoTo(destination: PDFDestination(page: XCTUnwrap(pdf.page(at: 2)), at: CGPoint(x: 30, y: 40)))
        try XCTUnwrap(pdf.page(at: 0)).addAnnotation(link)

        let resaved = try XCTUnwrap(PDFDocument(data: XCTUnwrap(pdf.fileData))?.dataRepresentation())

        XCTAssertNil(resaved.range(of: Data("/#2323".utf8)))
        XCTAssertEqual(try destination(resaved, link: 0), ["page 2", "XYZ", "30", "40", "0"])
    }
}
