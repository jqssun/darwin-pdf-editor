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

    func testOrientationPutsTheTopOfThePhotoUp() throws {
        let stored = ScanFixtures.image(200, 100) { context in
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 100))
        }
        let data = try XCTUnwrap(ImagePDF.make([source(encode(stored, as: .png, properties: [kCGImagePropertyOrientation: 6]))]))

        let raster = try XCTUnwrap(PageRaster.render(XCTUnwrap(PageRaster.open(data)), dpi: 72))
        XCTAssertLessThan(ScanFixtures.gray(raster, at: CGPoint(x: 50, y: 190)), 10)
        XCTAssertGreaterThan(ScanFixtures.gray(raster, at: CGPoint(x: 50, y: 10)), 245)
    }

    func testPasteboardGivesPDFAsIsOrImagesAsPages() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("scan-tests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let pdf = ScanFixtures.pdf(CGSize(width: 100, height: 100))
        pasteboard.clearContents()
        pasteboard.setData(pdf, forType: .pdf)
        XCTAssertEqual(ImagePDF.make(from: pasteboard), pdf)

        pasteboard.clearContents()
        pasteboard.setData(encode(ScanFixtures.image(50, 40), as: .png), forType: .png)
        XCTAssertTrue(ImagePDF.canMake(from: pasteboard))
        let made = try XCTUnwrap(ImagePDF.make(from: pasteboard))
        XCTAssertEqual(PDFDocument(data: made)?.page(at: 0)?.bounds(for: .mediaBox), CGRect(x: 0, y: 0, width: 50, height: 40))

        pasteboard.clearContents()
        pasteboard.setString("text", forType: .string)
        XCTAssertFalse(ImagePDF.canMake(from: pasteboard))
        XCTAssertNil(ImagePDF.make(from: pasteboard))
    }

    func testContinuityCameraJoinsKeyWindowsAndOpensPhotosAndScans() throws {
        let camera = ContinuityCamera.shared
        let previous = camera.open
        defer { camera.open = previous }
        var opened: Data?
        camera.open = { opened = $0 }
        let windows = (0 ..< 2).map { _ in
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                styleMask: [.titled],
                backing: .buffered,
                defer: true
            )
            window.isReleasedWhenClosed = false
            window.contentView = NSView(frame: window.contentLayoutRect)
            return window
        }
        defer { windows.forEach { $0.close() } }
        XCTAssertNil(windows[0].contentView?.validRequestor(forSendType: nil, returnType: .tiff))

        for window in windows {
            NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        }
        camera.attach(to: windows[0])

        let view = try XCTUnwrap(windows[0].contentView)
        let requestor = try XCTUnwrap(view.validRequestor(forSendType: nil, returnType: .tiff) as? NSServicesMenuRequestor & NSResponder)
        XCTAssertTrue(requestor.nextResponder === windows[0])
        XCTAssertNotNil(view.validRequestor(forSendType: nil, returnType: .pdf))
        XCTAssertNil(view.validRequestor(forSendType: nil, returnType: .string))
        XCTAssertTrue(windows[1].contentView?.validRequestor(forSendType: nil, returnType: .pdf) as AnyObject !== requestor)

        let pasteboard = NSPasteboard(name: NSPasteboard.Name("scan-tests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setData(encode(ScanFixtures.image(30, 30), as: .jpeg), forType: NSPasteboard.PasteboardType(UTType.jpeg.identifier))
        XCTAssertTrue(requestor.readSelection?(from: pasteboard) == true)
        XCTAssertEqual(try PDFDocument(data: XCTUnwrap(opened))?.pageCount, 1)
        let file = NSApp.mainMenu?.items.dropFirst().first?.submenu
        XCTAssertTrue(file?.items.contains { $0.identifier == NSMenuItem.importFromDeviceIdentifier } == true)
    }

    func testNewDocumentFromDataKeepsThePages() {
        let document = PDFFileDocument(data: ScanFixtures.pdf(CGSize(width: 10, height: 20)))
        XCTAssertEqual(document.pdf.page(at: 0)?.bounds(for: .mediaBox), CGRect(x: 0, y: 0, width: 10, height: 20))
    }
}
