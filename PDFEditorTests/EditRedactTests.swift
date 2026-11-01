import AppKit
@testable import PDFEditor
import PDFKit
import XCTest

extension EditFixture {
    static func pixel(_ data: Data, at point: CGPoint) throws -> [Int] {
        let page = try XCTUnwrap(CGPDFDocument(CGDataProvider(data: data as CFData)!)?.page(at: 1))
        let box = page.getBoxRect(.mediaBox)
        let context = try XCTUnwrap(ImageCodec.canvas(width: Int(box.width), height: Int(box.height)))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(box)
        context.drawPDFPage(page)
        let pixels = try XCTUnwrap(context.data?.assumingMemoryBound(to: UInt8.self))
        let offset = (context.height - 1 - Int(point.y)) * context.bytesPerRow + Int(point.x) * 4
        return (0 ..< 3).map { Int(pixels[offset + $0]) }
    }

    static func decodedStreams(_ data: Data) throws -> String {
        let reader = try PDFFileReader(data: data)
        return reader.objects.values.compactMap { value -> String? in
            guard case .stream = value, let decoded = try? reader.decoded(value) else { return nil }
            return String(decoding: decoded, as: UTF8.self)
        }.joined(separator: "\n")
    }

    static func image(width: Int, height: Int, color: CGColor) -> CGImage {
        let context = ImageCodec.canvas(width: width, height: height)!
        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }
}

final class EditRedactTests: XCTestCase {
    private let secret = EditFixture.page("BT /F1 20 Tf 100 700 Td (secret word) Tj ET")

    func testBlackoutRemovesCoveredCharactersAndDrawsBox() throws {
        let content = try PageContent(data: secret)
        let area = content.glyphs[2].bounds.union(content.glyphs[3].bounds).insetBy(dx: 1, dy: 1)

        let output = try XCTUnwrap(Redactor.redact(content, areas: [area], style: .blackout))

        XCTAssertEqual(try PageContent(data: output).glyphs.map(\.text).joined(), "seet word")
        let streams = try EditFixture.decodedStreams(output)
        XCTAssertFalse(streams.contains("secret"))
        XCTAssertEqual(try EditFixture.pixel(output, at: CGPoint(x: area.midX, y: area.midY)), [0, 0, 0])
    }

    func testEraseRemovesWithoutBox() throws {
        let content = try PageContent(data: secret)
        let area = content.glyphs[0].bounds.union(content.glyphs[5].bounds)

        let output = try XCTUnwrap(Redactor.redact(content, areas: [area], style: .erase))

        XCTAssertEqual(try PageContent(data: output).glyphs.map(\.text).joined(), " word")
        XCTAssertEqual(try EditFixture.pixel(output, at: CGPoint(x: area.midX, y: area.midY)), [255, 255, 255])
    }

    func testNothingUnderAreaIsNoChange() throws {
        XCTAssertNil(try Redactor.redact(PageContent(data: secret), areas: [CGRect(x: 10, y: 10, width: 20, height: 20)], style: .blackout))
    }

    func testSmallPathsAreDroppedAndBackgroundsClippedAround() throws {
        let data = EditFixture.page("0 0 1 rg 0 0 612 792 re f 1 0 0 rg 100 100 20 20 re f", resources: "<< >>")
        let area = CGRect(x: 90, y: 90, width: 50, height: 50)

        let output = try XCTUnwrap(Redactor.redact(PageContent(data: data), areas: [area], style: .erase))

        let stream = try EditFixture.contents(output)
        XCTAssertFalse(stream.contains("100 100 20 20 re"))
        XCTAssertTrue(stream.contains("W* n"))
        XCTAssertEqual(try EditFixture.pixel(output, at: CGPoint(x: 110, y: 110)), [255, 255, 255])
        XCTAssertEqual(try EditFixture.pixel(output, at: CGPoint(x: 300, y: 300)), [0, 0, 255])
    }

    func testImagePixelsAreBurnedAndOriginalDataDropped() throws {
        let data = EditFixture.quartz { context in
            context.draw(
                EditFixture.image(width: 100, height: 100, color: CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)),
                in: CGRect(x: 100, y: 100, width: 200, height: 200)
            )
        }
        let content = try PageContent(data: data)
        XCTAssertEqual(content.images.count, 1)

        let output = try XCTUnwrap(Redactor.redact(content, areas: [CGRect(x: 50, y: 50, width: 150, height: 300)], style: .blackout))

        let after = try PageContent(data: output)
        XCTAssertEqual(after.reader.resolve(after.images.first?.ref)["Filter"], .name("DCTDecode"))
        let images = after.reader.objects.values.filter { $0["Subtype"] == .name("Image") }
        XCTAssertEqual(images.count, 1, "\(images.map { $0.dict ?? [:] })")
        let left = try EditFixture.pixel(output, at: CGPoint(x: 150, y: 200))
        let right = try EditFixture.pixel(output, at: CGPoint(x: 250, y: 200))
        XCTAssertTrue(left.allSatisfy { $0 < 30 })
        XCTAssertGreaterThan(right[0], 220)
        XCTAssertLessThan(right[1], 40)
    }

    func testTextModeLeavesImagesBelowText() throws {
        let data = EditFixture.quartz { context in
            context.draw(
                EditFixture.image(width: 10, height: 10, color: CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)),
                in: CGRect(x: 0, y: 0, width: 400, height: 400)
            )
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: "hidden",
                attributes: [.font: NSFont(name: "Helvetica", size: 30)!]
            ))
            context.textPosition = CGPoint(x: 50, y: 200)
            CTLineDraw(line, context)
        }
        let content = try PageContent(data: data)
        let area = content.glyphs.reduce(CGRect.null) { $0.union($1.bounds) }

        let output = try XCTUnwrap(Redactor.redact(content, areas: [area], style: .erase, text: true))

        let after = try PageContent(data: output)
        XCTAssertTrue(after.glyphs.isEmpty)
        XCTAssertEqual(
            after.images.first?.ref,
            after.reader.dict(after.reader.dict(after.page["Resources"])["XObject"])[after.images[0].name]
        )
        XCTAssertEqual(try EditFixture.pixel(output, at: CGPoint(x: area.midX, y: area.midY))[1], 255)
    }

    func testActualTextIsStripped() throws {
        let data = EditFixture.page("/Span <</ActualText (secret) /Lang (en)>> BDC BT /F1 20 Tf 100 700 Td (xy) Tj ET EMC")
        let content = try PageContent(data: data)
        XCTAssertEqual(content.glyphs.map(\.text).joined(), "secret")

        let output = try XCTUnwrap(Redactor.redact(content, areas: [content.glyphs[0].bounds], style: .blackout))

        let stream = try EditFixture.contents(output)
        XCTAssertFalse(stream.contains("ActualText"))
        XCTAssertTrue(stream.contains("/Lang"))
    }
}
