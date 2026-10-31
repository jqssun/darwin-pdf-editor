import AppKit
@testable import PDFEditor
import SwiftUI
import XCTest

@MainActor
final class DocumentDrawingTests: XCTestCase {
    func testPageStaysUprightAcrossTileRows() async throws {
        let view = try await hosted()
        defer { view.close() }
        let page = try XCTUnwrap(view.model.frames.first)
        let image = try snapshot(view.document, page.rect)

        for y: CGFloat in [40, 300] {
            let color = try color(of: image, atYFraction: y / page.rect.height)
            XCTAssertGreaterThan(color.red, color.blue + 40, "y=\(y) was \(color), expected red")
        }
        for y: CGFloat in [500, 800] {
            let color = try color(of: image, atYFraction: y / page.rect.height)
            XCTAssertGreaterThan(color.blue, color.red + 40, "y=\(y) was \(color), expected blue")
        }
    }

    func testZoomRendersTilesAtMagnifiedResolution() async throws {
        let view = try await hosted()
        defer { view.close() }
        view.model.setZoom(2)
        await view.settle()

        XCTAssertEqual(view.scroll.magnification, 2, accuracy: 0.001)
        let tiles = visibleTiles(view)
        XCTAssertFalse(tiles.isEmpty)
        for tile in tiles {
            let image = try XCTUnwrap(view.model.cache.image(forExact: tile.key))
            XCTAssertEqual(CGFloat(image.width), (tile.rect.width * tile.pixelsPerPoint).rounded())
        }
    }

    func testPinchMagnificationIsReportedToModel() async throws {
        let view = try await hosted()
        defer { view.close() }
        view.scroll.magnification = 1.7
        await view.settle()

        XCTAssertEqual(view.model.zoom, 1.7, accuracy: 0.0001)
        XCTAssertEqual(view.scroll.magnification, 1.7, accuracy: 0.0001)
    }

    func testFitWidthFillsViewportWidth() async throws {
        let view = try await hosted()
        defer { view.close() }
        view.model.fitWidth()
        await view.settle()

        XCTAssertEqual(view.document.visibleRect.width, view.document.frame.width, accuracy: 1)
    }

    func testDrawingDoesNotRenderTiles() async throws {
        let view = try await hosted()
        defer { view.close() }
        view.model.cache.removeLevels(except: [])
        for _ in 0 ..< 3 {
            _ = try snapshot(view.document, view.document.visibleRect)
        }
        await view.settle()

        let tiles = visibleTiles(view)
        XCTAssertFalse(tiles.isEmpty)
        XCTAssertTrue(tiles.allSatisfy { view.model.cache.image(for: $0.key) == nil })
    }

    @MainActor
    private struct Hosted {
        let model: ReaderModel
        let window: NSWindow
        let scroll: DocumentScrollView
        let document: DocumentView
        let url: URL
        let storedZoom: Any?

        func settle() async {
            await pump()
            await model.scheduler?.waitForIdle()
            await pump()
        }

        func close() {
            window.close()
            try? FileManager.default.removeItem(at: url)
            UserDefaults.standard.set(storedZoom, forKey: AppSettings.zoomKey)
        }
    }

    private func hosted() async throws -> Hosted {
        let storedZoom = UserDefaults.standard.object(forKey: AppSettings.zoomKey)
        UserDefaults.standard.set(1.0, forKey: AppSettings.zoomKey)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("drawing-\(UUID().uuidString).pdf")
        try makeTopRedPDF(at: url, size: CGSize(width: 595, height: 842))
        let model = ReaderModel()
        await model.open(url: url).value

        let host = NSHostingView(rootView: DocumentScrollRepresentable(model: model))
        host.frame = NSRect(x: 0, y: 0, width: 800, height: 700)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
        for _ in 0 ..< 40 {
            if let scroll = find(DocumentScrollView.self, in: host), let document = scroll.documentView as? DocumentView {
                let view = Hosted(model: model, window: window, scroll: scroll, document: document, url: url, storedZoom: storedZoom)
                await view.settle()
                return view
            }
            await pump()
        }
        window.close()
        return try XCTUnwrap(Hosted?.none, "SwiftUI never created the document view")
    }

    private func visibleTiles(_ view: Hosted) -> [TileRequest] {
        let level = TileLevel(zoom: view.scroll.magnification, backingScale: view.window.backingScaleFactor)
        return TileGrid.requests(frames: view.model.frames, viewport: view.document.visibleRect, level: level, outset: 0)
    }

    private func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let match = view as? T { return match }
        return view.subviews.lazy.compactMap { self.find(type, in: $0) }.first
    }

    private func snapshot(_ view: NSView, _ rect: CGRect) throws -> CGImage {
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: rect))
        view.cacheDisplay(in: rect, to: rep)
        return try XCTUnwrap(rep.cgImage)
    }

    private func makeTopRedPDF(at url: URL, size: CGSize) throws {
        var box = CGRect(origin: .zero, size: size)
        let consumer = try XCTUnwrap(CGDataConsumer(url: url as CFURL))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(box)
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: size.height / 2, width: size.width, height: size.height / 2))
        context.endPDFPage()
        context.closePDF()
    }

    private func color(of image: CGImage, atYFraction fraction: CGFloat) throws -> (red: Int, green: Int, blue: Int) {
        let data = try XCTUnwrap(image.dataProvider?.data)
        let bytes = CFDataGetBytePtr(data)
        let row = min(image.height - 1, max(0, Int((CGFloat(image.height) * fraction).rounded(.down))))
        let column = image.width / 2
        let offset = row * image.bytesPerRow + column * 4
        XCTAssertGreaterThanOrEqual(CFDataGetLength(data), offset + 3)
        let pointer = try XCTUnwrap(bytes).advanced(by: offset)
        return (red: Int(pointer[0]), green: Int(pointer[1]), blue: Int(pointer[2]))
    }
}

@MainActor
private func pump() async {
    try? await Task.sleep(nanoseconds: 50_000_000)
}
