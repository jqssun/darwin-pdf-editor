import AppKit
import ImageIO
@testable import PDFEditor
import PDFKit
import UniformTypeIdentifiers
import XCTest

@MainActor
final class ScanImportTests: XCTestCase {
    private func encode(_ image: CGImage, as type: UTType, properties: [CFString: Any] = [:]) -> Data {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    private func source(_ data: Data) -> CGImageSource {
        CGImageSourceCreateWithData(data as CFData, nil)!
    }

    func testImagesBecomePagesSizedByDPIAndOrientation() throws {
        let png = encode(
            ScanFixtures.image(288, 144),
            as: .png,
            properties: [kCGImagePropertyDPIWidth: 144, kCGImagePropertyDPIHeight: 144]
        )
        let jpeg = encode(ScanFixtures.image(200, 100, gray: 0.5), as: .jpeg, properties: [kCGImagePropertyOrientation: 6])

        let data = try XCTUnwrap(ImagePDF.make([source(png), source(jpeg)]))

        let document = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(document.pageCount, 2)
        XCTAssertEqual(document.page(at: 0)?.bounds(for: .mediaBox), CGRect(x: 0, y: 0, width: 144, height: 72))
        XCTAssertEqual(document.page(at: 1)?.bounds(for: .mediaBox), CGRect(x: 0, y: 0, width: 100, height: 200))
        XCTAssertNotNil(String(data: data, encoding: .isoLatin1)?.range(of: "/DCTDecode"))
    }

    func testNewDocumentFromDataKeepsThePages() {
        let document = PDFFileDocument(data: ScanFixtures.pdf(CGSize(width: 10, height: 20)))
        XCTAssertEqual(document.pdf.page(at: 0)?.bounds(for: .mediaBox), CGRect(x: 0, y: 0, width: 10, height: 20))
    }
}
