import AppKit
@testable import PDFEditor
import SwiftUI
import XCTest

@MainActor
final class DocumentDrawingTests: XCTestCase {
    func testPageShowsUpright() async throws {
        let view = try await hosted()
        defer { view.close() }
        let page = try XCTUnwrap(view.pages.first)
        XCTAssertNotNil(page.thumbnail)
        XCTAssertNotNil(page.detailKey)
        let image = try render(page)

        for y: CGFloat in [40, 300] {
            let color = try color(of: image, atYFraction: y / page.bounds.height)
            XCTAssertGreaterThan(color.red, color.blue + 40, "y=\(y) was \(color), expected red")
        }
        for y: CGFloat in [500, 800] {
            let color = try color(of: image, atYFraction: y / page.bounds.height)
            XCTAssertGreaterThan(color.blue, color.red + 40, "y=\(y) was \(color), expected blue")
        }
    }

    func testZoomLaysPagesOutAtNewScaleAndRendersDetailForIt() async throws {
        let view = try await hosted()
        defer { view.close() }
        view.model.setZoom(2)
        await view.settle()

        let page = try XCTUnwrap(view.pages.first)
        XCTAssertEqual(page.frame.size, CGSize(width: 1190, height: 1684))
        XCTAssertEqual(view.scroll.magnification, 1)
        guard case let .detail(_, zoomMillis, scaleTag, _) = page.detailKey else { return XCTFail("no detail") }
        XCTAssertEqual(zoomMillis, 2000)
        XCTAssertEqual(scaleTag, Int((view.window.backingScaleFactor * 100).rounded()))
    }

    func testPinchEndBakesMagnificationAndKeepsCenterStill() async throws {
        let view = try await hosted()
        defer { view.close() }
        view.model.setZoom(2)
        await view.settle()
        let before = try pdfPointAtCenter(view)

        let clip = view.scroll.contentView.bounds
        view.scroll.setMagnification(1.5, centeredAt: CGPoint(x: clip.midX, y: clip.midY))
        view.document.magnifyEnded()
        await view.settle()

        XCTAssertEqual(view.model.zoom, 3, accuracy: 0.0001)
        XCTAssertEqual(view.scroll.magnification, 1)
        XCTAssertEqual(try XCTUnwrap(view.pages.first).frame.width, 595 * 3, accuracy: 0.001)
        let after = try pdfPointAtCenter(view)
        XCTAssertEqual(after.x, before.x, accuracy: 0.5)
        XCTAssertEqual(after.y, before.y, accuracy: 0.5)
    }

    func testFitWidthFillsViewportWidth() async throws {
        let view = try await hosted()
        defer { view.close() }
        view.model.fitWidth()
        await view.settle()

        XCTAssertEqual(view.document.frame.width, view.scroll.contentSize.width, accuracy: 1)
    }

    func testScrollInsideRenderedAreaKeepsDetail() async throws {
        let view = try await hosted()
        defer { view.close() }
        let page = try XCTUnwrap(view.pages.first)
        let detail = page.detailKey
        XCTAssertNotNil(detail)

        let clip = view.scroll.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: clip.bounds.minY + 40))
        view.scroll.reflectScrolledClipView(clip)
        await view.settle()

        XCTAssertEqual(page.detailKey, detail)
    }

    func testPinchEndSnapsToNearbyFitWidth() async throws {
        let view = try await hosted()
        defer { view.close() }
        let fit = try XCTUnwrap(view.model.fitWidthZoom)
        let clip = view.scroll.contentView.bounds
        view.scroll.setMagnification(fit * 1.03, centeredAt: CGPoint(x: clip.midX, y: clip.midY))
        view.document.magnifyEnded()
        await pump(0.4)
        await view.settle()

        XCTAssertEqual(view.model.zoom, fit, accuracy: 0.0001)
        XCTAssertEqual(view.scroll.magnification, 1)
    }

    func testSmartMagnifyTogglesBetweenFitWidthAndDouble() async throws {
        let view = try await hosted()
        defer { view.close() }
        let fit = try XCTUnwrap(view.model.fitWidthZoom)

        view.document.smartMagnify(at: CGPoint(x: view.document.visibleRect.midX, y: view.document.visibleRect.midY))
        await pump(0.4)
        await view.settle()
        XCTAssertEqual(view.model.zoom, fit, accuracy: 0.0001)

        view.document.smartMagnify(at: CGPoint(x: view.document.visibleRect.midX, y: view.document.visibleRect.midY))
        await pump(0.4)
        await view.settle()
        XCTAssertEqual(view.model.zoom, fit * 2, accuracy: 0.0001)
    }

    func testSharpRenderWaitsBrieflyAfterPinchEnds() async throws {
        let view = try await hosted()
        defer { view.close() }
        let page = try XCTUnwrap(view.pages.first)
        let clip = view.scroll.contentView.bounds
        view.scroll.setMagnification(2, centeredAt: CGPoint(x: clip.midX, y: clip.midY))
        view.document.magnifyEnded()
        await pump(0.1)

        XCTAssertEqual(view.model.zoom, 2, accuracy: 0.0001)
        guard case let .detail(_, held, _, _) = page.detailKey else { return XCTFail("no detail") }
        XCTAssertEqual(held, 1000)

        await pump(0.3)
        await view.settle()
        guard case let .detail(_, settled, _, _) = page.detailKey else { return XCTFail("no detail") }
        XCTAssertEqual(settled, 2000)
    }

    func testMemoryPressureDropsCachedDetailsAndKeepsRendering() async throws {
        let view = try await hosted()
        defer { view.close() }
        let key = try XCTUnwrap(view.pages.first?.detailKey)
        XCTAssertNotNil(view.model.cache.image(for: key))

        view.model.relieveMemory()
        XCTAssertNil(view.model.cache.image(for: key))
        XCTAssertEqual(view.pages.first?.detailKey, key)

        view.model.setZoom(2)
        await view.settle()
        guard case let .detail(_, zoomMillis, _, _) = view.pages.first?.detailKey else { return XCTFail("no detail") }
        XCTAssertEqual(zoomMillis, 2000)
    }

    func testMomentumScrollHoldsSharpRendersUntilMovementEnds() async throws {
        let view = try await hosted(pages: 6)
        defer { view.close() }
        let source = CGEventSource(stateID: .hidSystemState)
        let momentum = try XCTUnwrap(CGEvent(
            scrollWheelEvent2Source: source,
            units: .pixel,
            wheelCount: 1,
            wheel1: 0,
            wheel2: 0,
            wheel3: 0
        ))
        momentum.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 1)
        try view.scroll.scrollWheel(with: XCTUnwrap(NSEvent(cgEvent: momentum)))
        XCTAssertTrue(view.scroll.isDecelerating)

        let clip = view.scroll.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: view.model.frames[3].rect.minY))
        view.scroll.reflectScrolledClipView(clip)
        await view.settle()
        XCTAssertNil(try XCTUnwrap(view.page(3)).detailKey)

        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: view.scroll)
        await view.settle()
        XCTAssertFalse(view.scroll.isDecelerating)
        XCTAssertNotNil(view.page(3)?.detailKey)
    }

    func testNextPageDetailIsPreloaded() async throws {
        let view = try await hosted(pages: 3)
        defer { view.close() }
        let next = try XCTUnwrap(view.page(1))
        XCTAssertFalse(view.model.frames[1].rect.intersects(view.document.visibleRect))
        XCTAssertNotNil(next.detailKey)
    }

    func testCachedDetailIsReappliedOnReturnWithoutRendering() async throws {
        let view = try await hosted(pages: 6)
        defer { view.close() }
        let detail = try XCTUnwrap(view.page(0)?.detailKey)

        let clip = view.scroll.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: view.model.frames[5].rect.minY))
        view.scroll.reflectScrolledClipView(clip)
        await view.settle()
        XCTAssertNil(view.page(0))

        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: 0))
        view.scroll.reflectScrolledClipView(clip)
        XCTAssertEqual(view.page(0)?.detailKey, detail)
    }

    @MainActor
    private struct Hosted {
        let model: ReaderModel
        let window: NSWindow
        let scroll: DocumentScrollView
        let document: DocumentView
        let url: URL
        let storedZoom: Any?

        var pages: [PageView] {
            document.subviews.compactMap { $0 as? PageView }
        }

        func page(_ index: Int) -> PageView? {
            pages.first { $0.frame == model.frames[index].rect }
        }

        func settle() async {
            for _ in 0 ..< 3 {
                await pump()
                await model.scheduler?.waitForIdle()
            }
            await pump()
        }

        func close() {
            window.close()
            try? FileManager.default.removeItem(at: url)
            UserDefaults.standard.set(storedZoom, forKey: AppSettings.zoomKey)
        }
    }

    private func hosted(pages: Int = 1) async throws -> Hosted {
        let storedZoom = UserDefaults.standard.object(forKey: AppSettings.zoomKey)
        UserDefaults.standard.set(1.0, forKey: AppSettings.zoomKey)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("drawing-\(UUID().uuidString).pdf")
        try makeTopRedPDF(at: url, size: CGSize(width: 595, height: 842), pages: pages)
        let model = ReaderModel()
        try await model.open(Data(contentsOf: url), name: "drawing").value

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

    private func pdfPointAtCenter(_ view: Hosted) throws -> CGPoint {
        let page = try XCTUnwrap(view.model.frames.first).rect
        let clip = view.scroll.contentView.bounds
        return CGPoint(x: (clip.midX - page.minX) / view.model.zoom, y: (clip.midY - page.minY) / view.model.zoom)
    }

    private func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let match = view as? T { return match }
        return view.subviews.lazy.compactMap { self.find(type, in: $0) }.first
    }

    private func render(_ view: NSView) throws -> CGImage {
        let layer = try XCTUnwrap(view.layer)
        let width = Int(view.bounds.width)
        let height = Int(view.bounds.height)
        let context = try XCTUnwrap(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        layer.render(in: context)
        return try XCTUnwrap(context.makeImage())
    }

    private func makeTopRedPDF(at url: URL, size: CGSize, pages: Int) throws {
        var box = CGRect(origin: .zero, size: size)
        let consumer = try XCTUnwrap(CGDataConsumer(url: url as CFURL))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        for _ in 0 ..< pages {
            context.beginPDFPage(nil)
            context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
            context.fill(box)
            context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: size.height / 2, width: size.width, height: size.height / 2))
            context.endPDFPage()
        }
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
private func pump(_ seconds: Double = 0.05) async {
    try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
}
